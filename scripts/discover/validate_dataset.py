#!/usr/bin/env python3
"""
Convoy Discover — catalogue validator (offline).

    python3 scripts/discover/validate_dataset.py [--bundle Convoy/Resources/discover_places.json] [--report …]

Checks the catalogue exactly as the app will see it: the 490 embedded places (DiscoverSeed.swift)
merged with the bundled file (dedup by id, embedded first).
  * decode compatibility: every key the Swift DiscoverPlace decoder requires, with the right JSON types
  * category values exist in the Swift PlaceCategory enum (read from Convoy/Models/Discover.swift)
  * coordinates valid and inside India's bounding box; duplicate ids; near-duplicates (same name < 1 km)
  * all 490 embedded places still present
  * photos: https URL, credit and licence present
Prints real counts by state, district, category, source and photo coverage, and exits non-zero on errors.
"""
import argparse, collections, json, math, os, re, sys

REQUIRED = {"id": str, "name": str, "region": str, "category": str, "coord": dict, "summary": str,
            "photos": list, "facts": list, "tags": list, "isClosed": bool, "source": str}


def swift_categories(path="Convoy/Models/Discover.swift"):
    s = open(path, encoding="utf-8").read()
    body = s[s.index("enum PlaceCategory"):]
    body = body[:body.index("var id: String")]
    cats = set()
    for line in body.splitlines():
        line = line.split("//")[0].strip()
        if line.startswith("case "): cats.update(c.strip() for c in line[5:].split(","))
    return cats


def load_seed(path="Convoy/Services/Discover/DiscoverSeed.swift"):
    s = open(path, encoding="utf-8").read()
    m = re.search(r'rawJson\s*=\s*#"""(.*?)"""#', s, re.S)
    return json.loads(m.group(1)) if m else sys.exit("could not find embedded rawJson")


def km(a, b):
    dy = (a["lat"] - b["lat"]) * 111.32
    dx = (a["lon"] - b["lon"]) * 111.32 * math.cos(math.radians((a["lat"] + b["lat"]) / 2))
    return math.hypot(dx, dy)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--bundle", default="Convoy/Resources/discover_places.json")
    ap.add_argument("--report", default="docs/discover/VALIDATION.md")
    a = ap.parse_args()

    cats = swift_categories()
    seed = load_seed()
    bundle = []
    if os.path.exists(a.bundle):
        raw = json.load(open(a.bundle, encoding="utf-8"))
        bundle = raw["places"] if isinstance(raw, dict) else raw
    else:
        print(f"(no bundle at {a.bundle} — validating the embedded catalogue only)")

    # Merge exactly like DiscoverSeed.places: embedded first, then bundle records with new ids.
    merged, ids, dup_ids = list(seed), {p["id"] for p in seed}, 0
    for p in bundle:
        if p.get("id") in ids: dup_ids += 1; continue
        ids.add(p.get("id")); merged.append(p)

    errs, samples = collections.Counter(), []
    def bad(kind, p, detail=""):
        errs[kind] += 1
        if len(samples) < 12: samples.append(f"{kind}: {p.get('id')} {p.get('name')!r} {detail}")

    invalid_coords = 0
    for p in merged:
        for k, t in REQUIRED.items():
            if k not in p: bad(f"missing_{k}", p)
            elif not isinstance(p[k], t): bad(f"wrong_type_{k}", p, type(p[k]).__name__)
        if p.get("category") not in cats: bad("unknown_category", p, p.get("category"))
        c = p.get("coord") or {}
        lat, lon = c.get("lat"), c.get("lon")
        if not (isinstance(lat, (int, float)) and isinstance(lon, (int, float)) and 6 <= lat <= 37.5 and 68 <= lon <= 98):
            invalid_coords += 1; bad("invalid_coordinate", p, f"{lat},{lon}")
        for ph in p.get("photos", []):
            u = ph.get("url") or ""
            if not u.startswith("https://"): bad("photo_bad_url", p, u[:60])
            if not ph.get("credit"): bad("photo_no_credit", p)
            if not ph.get("license"): bad("photo_no_license", p)
        for k in ("fame", "popularity"):
            v = p.get(k)
            if v is not None and not (isinstance(v, (int, float)) and 0 <= v <= 1): bad(f"bad_{k}", p, v)

    seed_missing = [p["id"] for p in seed if p["id"] not in ids]

    # Near-duplicates: same normalised name within 1 km (grid buckets keep this fast).
    grid, near_dups = collections.defaultdict(list), 0
    def nn(s): return re.sub(r"[^a-z0-9]", "", (s or "").lower())
    for p in merged:
        c = p.get("coord") or {}
        if not isinstance(c.get("lat"), (int, float)): continue
        ky, kx = int(c["lat"] // 0.02), int(c["lon"] // 0.02)
        n = nn(p.get("name"))
        if any(nn(q.get("name")) == n and km(c, q["coord"]) < 1.0
               for dy in (-1, 0, 1) for dx in (-1, 0, 1) for q in grid[(ky + dy, kx + dx)]):
            near_dups += 1
        grid[(ky, kx)].append(p)

    by_state = collections.Counter(p["region"].split(",")[-1].strip() for p in merged)
    districts = {p["region"] for p in merged if p.get("source") in ("osm", "wikidata") and ", " in p["region"]}
    by_cat = collections.Counter(p["category"] for p in merged)
    by_src = collections.Counter(p.get("source") for p in merged)
    with_photo = sum(1 for p in merged if p.get("photos"))
    with_fame = sum(1 for p in merged if p.get("fame") is not None)
    ok = not errs and not seed_missing and dup_ids == 0

    lines = [
        "# Discover catalogue — validation", "",
        f"Bundle: `{a.bundle}` ({os.path.getsize(a.bundle) / 1e6:.1f} MB)" if bundle else "Bundle: none",
        "", "| Check | Result |", "|---|--:|",
        f"| Embedded curated places | {len(seed)} |", f"| Bundled places | {len(bundle)} |",
        f"| **Total the app loads** | **{len(merged)}** |",
        f"| Embedded places missing after merge | {len(seed_missing)} |",
        f"| Bundled ids clashing with embedded ids | {dup_ids} |",
        f"| Near-duplicates (same name < 1 km) | {near_dups} |",
        f"| Invalid coordinates | {invalid_coords} |",
        f"| Decode / schema errors | {sum(errs.values())} |",
        f"| With photo | {with_photo} ({100 * with_photo // max(1, len(merged))}%) |",
        f"| With Wikidata fame signal | {with_fame} |",
        f"| States/UTs covered | {len(by_state)} |",
        f"| Districts covered (new places) | {len(districts)} |",
        f"| Categories used / in Swift enum | {len(by_cat)} / {len(cats)} |",
        f"| **Result** | **{'PASS' if ok else 'FAIL'}** |", "",
        "## By category", "", "| Category | Places |", "|---|--:|", *[f"| {k} | {v} |" for k, v in by_cat.most_common()], "",
        "## By source", "", "| Source | Places |", "|---|--:|", *[f"| {k} | {v} |" for k, v in by_src.most_common()], "",
        "## By state / union territory", "", "| State/UT | Places |", "|---|--:|",
        *[f"| {k} | {v} |" for k, v in sorted(by_state.items(), key=lambda kv: -kv[1])], "",
    ]
    if errs: lines += ["## Errors", "", *[f"- {k}: {v}" for k, v in errs.items()], "", *[f"  - {s}" for s in samples]]
    os.makedirs(os.path.dirname(a.report) or ".", exist_ok=True)
    open(a.report, "w", encoding="utf-8").write("\n".join(lines) + "\n")

    print(f"embedded {len(seed)} + bundled {len(bundle)} -> {len(merged)} places | photo {with_photo} | "
          f"states {len(by_state)} | districts {len(districts)} | near-dups {near_dups} | invalid coords {invalid_coords}")
    print(f"errors: {dict(errs) if errs else 'none'} | embedded missing: {len(seed_missing)} | id clashes: {dup_ids}")
    for s in samples: print("  ", s)
    print("RESULT:", "PASS" if ok else "FAIL", f"(report -> {a.report})")
    sys.exit(0 if ok else 1)


if __name__ == "__main__":
    main()
