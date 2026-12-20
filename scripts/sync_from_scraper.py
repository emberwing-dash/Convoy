#!/usr/bin/env python3
"""
Extract and label motorcycle brands, logos, and model images from
motorcycle-model-scrapper/brands-data.json into Convoy-dataset layout:
  - bike/<Brand>/<Brand> <Model> <Year>.<ext>
  - logo/<brand>.<ext>
  - bikes-manifest.json
"""

from __future__ import annotations

import argparse
import concurrent.futures
import json
import os
import re
import sys
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path

VALID_EXTS = {"png", "jpg", "jpeg", "webp"}

# Map scraper brand names to existing Convoy-dataset folder / label names
BRAND_FOLDER_OVERRIDES = {
    "Bajai": "Bajaj",
    "Harley-Davidson": "Harley",
}

BRAND_LABEL_OVERRIDES = {
    "Bajai": "Bajaj",
}

USER_AGENT = (
    "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) "
    "AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36"
)


def sanitize_filename(text: str, max_len: int = 160) -> str:
    """Sanitize a string for safe cross-platform / GitHub / SwiftUI path usage."""
    text = text.replace("/", " - ").replace("\\", " - ")
    text = re.sub(r'[:*?"<>|\r\n\t]+', " ", text)
    text = re.sub(r"\s+", " ", text).strip(" .-_")
    if len(text) > max_len:
        text = text[:max_len].rstrip(" .-_")
    return text


def extract_year(model: dict) -> str:
    """Extract a clean production year or short year range from model metadata."""
    for raw in (model.get("productionYear"), (model.get("specs") or {}).get("year")):
        if not raw or not isinstance(raw, str):
            continue
        raw = raw.strip()
        # Match e.g. 2021, 1961-67, 1961 - 67, 2010-2014, 1973-
        m = re.search(r"\b((?:18|19|20)\d{2}(?:\s*-\s*(?:\d{2}|\d{4}))?)\b", raw)
        if m:
            yr = re.sub(r"\s+", "", m.group(1)).rstrip("-")
            return yr
    return ""


def norm_key(s: str) -> str:
    return "".join(ch.lower() for ch in s if ch.isalnum())


def pick_image_urls(urls: list[str]) -> list[tuple[str, str]]:
    """Return all URLs with a supported image extension."""
    out: list[tuple[str, str]] = []
    for url in urls or []:
        clean = url.split("?")[0].split("#")[0]
        if "." in clean:
            ext = clean.rsplit(".", 1)[-1].lower()
            if ext in VALID_EXTS:
                out.append((url, ext))
    return out


def encode_url(url: str) -> str:
    """Percent-encode non-ASCII or unescaped characters in URL path/query."""
    parts = urllib.parse.urlsplit(url)
    path = urllib.parse.quote(urllib.parse.unquote(parts.path), safe="/:@&+$,;=-_.~*'()")
    query = urllib.parse.quote(urllib.parse.unquote(parts.query), safe="=&+$,;:/?@-_.~*'()")
    return urllib.parse.urlunsplit((parts.scheme, parts.netloc, path, query, parts.fragment))


def build_label(brand_label: str, model_name: str, year: str) -> str:
    """Build `<Brand> <Model> <Year>` without duplicating brand or year."""
    name = sanitize_filename(model_name, max_len=140)
    if not name:
        name = "Model"
    if not name.lower().startswith(brand_label.lower()):
        base = f"{brand_label} {name}"
    else:
        base = name
    if year and year not in base:
        base = f"{base} {year}"
    return sanitize_filename(base, max_len=160)


def download_file(url: str, dest: Path, timeout: float = 15.0) -> tuple[bool, str]:
    """Download url to dest atomically. Returns (ok, status_msg)."""
    if dest.exists() and dest.stat().st_size > 0:
        return True, "exists"
    dest.parent.mkdir(parents=True, exist_ok=True)
    req = urllib.request.Request(encode_url(url), headers={"User-Agent": USER_AGENT})
    tmp = dest.with_suffix(dest.suffix + ".part")
    try:
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            data = resp.read()
        if not data:
            return False, "empty"
        tmp.write_bytes(data)
        tmp.replace(dest)
        return True, "downloaded"
    except urllib.error.HTTPError as e:
        return False, f"http_{e.code}"
    except Exception as e:
        if tmp.exists():
            tmp.unlink(missing_ok=True)
        return False, type(e).__name__


def main() -> int:
    parser = argparse.ArgumentParser(description="Sync Convoy-dataset from brands-data.json")
    parser.add_argument(
        "--source",
        default="/Volumes/disk 2/University/Convoy/repo/ref/GitHub/motorcycle-model-scrapper/brands-data.json",
        help="Path to brands-data.json",
    )
    parser.add_argument(
        "--dataset-dir",
        default="/Volumes/disk 2/University/Convoy/repo/Convoy-dataset",
        help="Path to Convoy-dataset root",
    )
    parser.add_argument("--workers", type=int, default=24, help="Concurrent download threads")
    parser.add_argument("--skip-downloads", action="store_true", help="Only build manifest")
    args = parser.parse_args()

    source_path = Path(args.source)
    dataset_dir = Path(args.dataset_dir)
    bike_dir = dataset_dir / "bike"
    logo_dir = dataset_dir / "logo"

    with source_path.open("r", encoding="utf-8") as f:
        brands_data = json.load(f)

    # Index existing logos so we don't overwrite curated ones
    existing_logos = {}
    if logo_dir.exists():
        for p in logo_dir.iterdir():
            if p.is_file() and p.suffix.lstrip(".").lower() in VALID_EXTS:
                existing_logos[norm_key(p.stem)] = p

    # Track labels assigned in this run per brand folder so labels are deterministic across re-runs
    used_labels_per_brand: dict[str, set[str]] = {}

    download_tasks: list[tuple[str, Path, str]] = []  # (url, dest, kind)
    manifest_entries: list[dict] = []

    for brand in brands_data:
        raw_brand = (brand.get("name") or "").strip()
        if not raw_brand:
            continue

        brand_folder = sanitize_filename(BRAND_FOLDER_OVERRIDES.get(raw_brand, raw_brand), max_len=80)
        brand_label = sanitize_filename(BRAND_LABEL_OVERRIDES.get(raw_brand, raw_brand), max_len=80)
        used = used_labels_per_brand.setdefault(brand_folder, set())

        # Logo task
        logo_live = (brand.get("logo") or {}).get("live")
        if logo_live and norm_key(brand_folder) not in existing_logos and norm_key(brand_label) not in existing_logos:
            logo_candidates = pick_image_urls([logo_live])
            if logo_candidates:
                logo_url, logo_ext = logo_candidates[0]
                logo_dest = logo_dir / f"{brand_label.lower()}.{logo_ext}"
                existing_logos[norm_key(brand_label)] = logo_dest
                download_tasks.append(([logo_url], logo_dest, "logo"))

        for model in brand.get("models") or []:
            model_name = (model.get("name") or "").strip()
            year = extract_year(model)
            label = build_label(brand_label, model_name, year)

            # Deduplicate label within brand folder
            candidate = label
            suffix_num = 2
            while candidate.lower() in used:
                candidate = f"{label} ({suffix_num})"
                suffix_num += 1
            label = candidate
            used.add(label.lower())

            img_candidates = pick_image_urls((model.get("images") or {}).get("live") or [])
            rel_path = None
            img_url = None
            if img_candidates:
                img_url, img_ext = img_candidates[0]
                dest = bike_dir / brand_folder / f"{label}.{img_ext}"
                rel_path = f"bike/{brand_folder}/{label}.{img_ext}"
                download_tasks.append(([u for u, _ in img_candidates], dest, "bike"))

            manifest_entries.append(
                {
                    "brand": brand_label,
                    "category": brand_folder,
                    "label": label,
                    "model": model_name,
                    "year": year,
                    "image_path": rel_path,
                    "image_url": img_url,
                    "source_url": model.get("url"),
                    "specs": model.get("specs") or {},
                }
            )

    print(
        f"Prepared {len(manifest_entries)} models across {len(brands_data)} brands; "
        f"{len(download_tasks)} download tasks ({sum(1 for t in download_tasks if t[2]=='logo')} logos, "
        f"{sum(1 for t in download_tasks if t[2]=='bike')} bikes).",
        flush=True,
    )

    stats = {"downloaded": 0, "exists": 0, "failed": 0}
    failed_samples: list[tuple[str, str]] = []

    if not args.skip_downloads:
        def download_with_fallback(urls: list[str], dest: Path) -> tuple[bool, str, str]:
            last_msg = "no_urls"
            for u in urls:
                ok, msg = download_file(u, dest)
                if ok:
                    return True, msg, u
                last_msg = msg
            return False, last_msg, urls[0]

        with concurrent.futures.ThreadPoolExecutor(max_workers=args.workers) as pool:
            futures = {
                pool.submit(download_with_fallback, urls, dest): (urls[0], dest, kind)
                for urls, dest, kind in download_tasks
            }
            done_count = 0
            total = len(futures)
            for fut in concurrent.futures.as_completed(futures):
                url, dest, kind = futures[fut]
                ok, msg, _ = fut.result()
                done_count += 1
                if ok:
                    stats[msg if msg in stats else "downloaded"] += 1
                else:
                    stats["failed"] += 1
                    if len(failed_samples) < 20:
                        failed_samples.append((url, msg))
                if done_count % 500 == 0 or done_count == total:
                    print(
                        f"Progress: {done_count}/{total} "
                        f"(downloaded={stats['downloaded']}, exists={stats['exists']}, failed={stats['failed']})",
                        flush=True,
                    )

    # Mark downloaded status in manifest
    for entry in manifest_entries:
        rel = entry["image_path"]
        entry["downloaded"] = bool(rel and (dataset_dir / rel).exists() and (dataset_dir / rel).stat().st_size > 0)

    manifest_path = dataset_dir / "bikes-manifest.json"
    with manifest_path.open("w", encoding="utf-8") as f:
        json.dump(
            {
                "total_brands": len(brands_data),
                "total_models": len(manifest_entries),
                "downloaded_images": sum(1 for e in manifest_entries if e["downloaded"]),
                "bikes": manifest_entries,
            },
            f,
            indent=2,
            ensure_ascii=False,
        )
    print(f"Wrote {manifest_path}", flush=True)
    if failed_samples:
        print("Sample failures:", failed_samples[:10], flush=True)
    return 0


if __name__ == "__main__":
    sys.exit(main())
