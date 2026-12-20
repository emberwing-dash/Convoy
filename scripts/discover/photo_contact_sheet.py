#!/usr/bin/env python3
"""Contact sheets for a VISUAL photo review (a person/agent looks at them; nothing is auto-approved).
    .venv-discover/bin/python scripts/discover/photo_contact_sheet.py --dir data/osm/staging-261213/cleanup --n 50
Picks questionable photos first (place whose Wikidata name didn't match its OSM name, then photos whose filename
shares no word with the place name), then fills with random ones. Writes sheet_1.jpg, sheet_2.jpg… and
contact_sheet_index.csv (number → place, file, author, licence) next to the catalogue."""
import argparse, csv, io, json, os, random, re, ssl, sys, time, urllib.request
import certifi
from PIL import Image, ImageDraw, ImageFont

CTX = ssl.create_default_context(cafile=certifi.where())
UA = {"User-Agent": "DiscoverDataPipeline/1.0 (photo review thumbnails; low rate)"}


def thumb_url(u, w=330):
    u = u.split("?")[0]
    if "/thumb/" in u: return re.sub(r"/\d+px-", f"/{w}px-", u)
    parts = u.split("/commons/")
    if len(parts) == 2:
        name = parts[1].rsplit("/", 1)[-1]
        return f"{parts[0]}/commons/thumb/{parts[1]}/{w}px-{name}" + (".jpg" if name.lower().endswith((".tif", ".tiff")) else "")
    return u


def main():
    ap = argparse.ArgumentParser(); ap.add_argument("--dir", required=True); ap.add_argument("--n", type=int, default=50)
    a = ap.parse_args()
    places = {p["id"]: p for p in json.load(open(os.path.join(a.dir, "discover_places.json")))["places"]}
    log = json.load(open(os.path.join(a.dir, "cleanup_log.json")))
    review = list(csv.DictReader(open(os.path.join(a.dir, "PHOTO_REVIEW.csv"), encoding="utf-8")))
    random.seed(50)
    pick, seen = [], set()
    def add(pid, why):
        p = places.get(pid)
        if p and p["photos"] and pid not in seen and len(pick) < a.n: pick.append((p, why)); seen.add(pid)
    for e in random.sample(log.get("name_review", []), len(log.get("name_review", []))): add(e["id"], "Wikidata name differs")
    if len(pick) > 20: pick, seen = pick[:20], {p["id"] for p, _ in pick[:20]}
    for r in random.sample(review, len(review)): add(r["id"], "filename ≠ place name")
    if len(pick) > 40: pick, seen = pick[:40], {p["id"] for p, _ in pick[:40]}
    for p in random.sample([p for p in places.values() if p["photos"]], 400): add(p["id"], "random")

    font = ImageFont.load_default(size=13)
    cell_w, cell_h, cols = 330, 300, 5
    rows_out = []
    for s in range(0, len(pick), 25):
        chunk = pick[s:s + 25]
        sheet = Image.new("RGB", (cols * cell_w, ((len(chunk) + cols - 1) // cols) * cell_h), "white")
        d = ImageDraw.Draw(sheet)
        for i, (p, why) in enumerate(chunk):
            n = s + i + 1
            x, y = (i % cols) * cell_w, (i // cols) * cell_h
            ph = p["photos"][0]
            try:
                req = urllib.request.Request(thumb_url(ph["url"]), headers=UA)
                img = Image.open(io.BytesIO(urllib.request.urlopen(req, timeout=60, context=CTX).read())).convert("RGB")
                img.thumbnail((cell_w - 10, cell_h - 60)); sheet.paste(img, (x + 5, y + 5))
            except Exception as e:
                d.text((x + 10, y + 100), f"load failed: {str(e)[:30]}", fill="red", font=font)
            d.text((x + 5, y + cell_h - 52), f"#{n} {p['name'][:38]}", fill="black", font=font)
            d.text((x + 5, y + cell_h - 36), f"{p['category']} · {p['region'][:30]}", fill="#444", font=font)
            d.text((x + 5, y + cell_h - 20), f"[{why}]", fill="#a33" if why != "random" else "#666", font=font)
            rows_out.append([n, p["id"], p["name"], p["category"], p["region"], why, ph["description_url"].rsplit("File:", 1)[-1],
                             ph["credit"], ph["license"]])
            time.sleep(1.5)
        sheet.save(os.path.join(a.dir, f"sheet_{s // 25 + 1}.jpg"), quality=82)
    with open(os.path.join(a.dir, "contact_sheet_index.csv"), "w", encoding="utf-8", newline="") as f:
        w = csv.writer(f); w.writerow(["#", "id", "name", "category", "region", "why picked", "file", "author", "licence"]); w.writerows(rows_out)
    print(f"{len(pick)} photos on {(len(pick) + 24) // 25} sheets in {a.dir}")


if __name__ == "__main__":
    main()
