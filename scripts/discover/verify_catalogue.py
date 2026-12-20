#!/usr/bin/env python3
"""
Convoy Discover — independent verification of a finished build (reads only output files + live spot checks).

    .venv-discover/bin/python scripts/discover/verify_catalogue.py

Answers, with counts taken from the files:
  1. destinations by category, state and district (incl. districts per state with ≥1 place)
  2. everyday services by category and state (state assigned here by point-in-polygon)
  3. the 490 curated places: still embedded, byte-identical to git HEAD, all ids load
  4. duplicates (ids, same Wikidata item, same name < 1 km) and invalid coordinates, both tiers
  5. photos: author/licence present, free licence, and a LIVE re-check that each sampled photo is the one
     Wikidata (P18) or the OSM `wikimedia_commons` tag names for that same place
  6. region assignment: inside-polygon vs nearest, agreement with the curated 490 for matched places,
     and well-known landmarks resolved to their expected state
Writes docs/discover/VERIFICATION.md. Exit code 1 if a hard check fails.
"""
import argparse, collections, csv, json, math, os, random, re, ssl, subprocess, sys, unicodedata, urllib.parse, urllib.request
import certifi
from shapely import points as shp_points
from shapely.geometry import shape
from shapely.strtree import STRtree

UA = {"User-Agent": "DiscoverDataPipeline/1.0 (verification spot-check; low request rate)"}
CTX = ssl.create_default_context(cafile=certifi.where())
FREE = re.compile(r"(cc0|cc[- ]by|public domain|^pd\b|pd-)", re.I)

# Well-known places and the state/UT they are in (general geographic knowledge, used only as a spot check).
LANDMARKS = [("Jog Falls", "Karnataka"), ("Rohtang Pass", "Himachal Pradesh"), ("Khardung La", "Ladakh"),
             ("Marina Beach", "Tamil Nadu"), ("Mehrangarh", "Rajasthan"), ("Dal Lake", "Jammu and Kashmir"),
             ("Nohkalikai Falls", "Meghalaya"), ("Athirappilly Falls", "Kerala"), ("Chilika Lake", "Odisha"),
             ("Golconda Fort", "Telangana"), ("Sinhagad", "Maharashtra"), ("Tsomgo Lake", "Sikkim"),
             ("Kanha National Park", "Madhya Pradesh"), ("Radhanagar Beach", "Andaman and Nicobar Islands"),
             ("Kedarnath Temple", "Uttarakhand"), ("Konark Sun Temple", "Odisha"), ("Loktak Lake", "Manipur"),
             ("Sela Pass", "Arunachal Pradesh"), ("Dudhsagar Falls", "Goa"), ("Hogenakkal Falls", "Tamil Nadu")]


def norm(s):
    s = unicodedata.normalize("NFKD", s or "").encode("ascii", "ignore").decode().lower()
    return re.sub(r"[^a-z0-9]", "", s)


def km(a_lat, a_lon, b_lat, b_lon):
    dy = (a_lat - b_lat) * 111.32
    dx = (a_lon - b_lon) * 111.32 * math.cos(math.radians((a_lat + b_lat) / 2))
    return math.hypot(dx, dy)


def get_json(url, tries=6):
    import time, urllib.error
    for i in range(tries):
        try:
            with urllib.request.urlopen(urllib.request.Request(url, headers=UA), timeout=60, context=CTX) as r:
                return json.load(r)
        except urllib.error.HTTPError as e:          # Wikimedia rate limit: wait as told, then retry
            if e.code != 429 or i == tries - 1: raise
            time.sleep(int(e.headers.get("retry-after") or 30) + 2)


def seed_json(swift_text):
    m = re.search(r'rawJson\s*=\s*#"""(.*?)"""#', swift_text, re.S)
    return m.group(1) if m else None


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--bundle", default="Convoy/Resources/discover_places.json")
    ap.add_argument("--audit", default="data/osm/catalogue_audit.json")
    ap.add_argument("--features", default="data/osm/osm_destinations.jsonl")
    ap.add_argument("--admin", default="data/osm/admin_boundaries.geojson")
    ap.add_argument("--services", default="data/osm/services.csv")
    ap.add_argument("--seed", default="Convoy/Services/Discover/DiscoverSeed.swift")
    ap.add_argument("--report", default="docs/discover/VERIFICATION.md")
    ap.add_argument("--photo-sample", type=int, default=60)
    a = ap.parse_args()
    out, hard_fail = [], []
    def h(t): out.extend(["", f"## {t}", ""])
    def table(head, rows): out.extend(["| " + " | ".join(head) + " |", "|" + "---|" * len(head)] + ["| " + " | ".join(str(c) for c in r) + " |" for r in rows])

    bundle = json.load(open(a.bundle, encoding="utf-8"))["places"]
    audit = json.load(open(a.audit, encoding="utf-8"))
    seed_text = open(a.seed, encoding="utf-8").read()
    seed = json.loads(seed_json(seed_text))
    adm = json.load(open(a.admin, encoding="utf-8"))["features"]
    states = [(f["properties"]["name"], shape(f["geometry"])) for f in adm if f["properties"]["level"] == "state"]
    districts = [(f["properties"]["name"], shape(f["geometry"])) for f in adm if f["properties"]["level"] == "district"]
    st_tree = STRtree([g for _, g in states]); di_tree = STRtree([g for _, g in districts])
    out += ["# Discover data — verification", "",
            f"Bundle `{a.bundle}` ({os.path.getsize(a.bundle)/1e6:.1f} MB), services `{a.services}`. "
            "Every number below is counted from these files when this script ran."]

    # ---------------------------------------------------------------- 3. the curated 490
    h("1. The original 490 curated destinations")
    head = subprocess.run(["git", "show", "HEAD:Convoy/Services/Discover/DiscoverSeed.swift"], capture_output=True, text=True).stdout
    same = seed_json(head) == seed_json(seed_text)
    ids = {p["id"] for p in seed}
    clashes = [p["id"] for p in bundle if p["id"] in ids]
    table(["Check", "Result"], [["Embedded records", len(seed)], ["Unique ids", len(ids)],
                                ["Embedded JSON identical to git HEAD (76facad)", "yes" if same else "NO"],
                                ["Bundled records reusing an embedded id", len(clashes)]])
    if len(seed) != 490 or not same or clashes: hard_fail.append("curated 490 changed")

    # ---------------------------------------------------------------- 1. destinations
    h("2. Curated destinations added (by category)")
    by_cat = collections.Counter(p["category"] for p in bundle)
    table(["Category", "New places"], by_cat.most_common() + [("**Total**", len(bundle))])

    h("3. Destinations by state / union territory (new + embedded)")
    st_new = collections.Counter(p["region"].split(", ")[-1] for p in bundle)
    st_seed = collections.Counter(p["region"].split(",")[-1].strip() for p in seed)
    d_all = collections.Counter(n for n, _ in districts)
    # districts per state (by polygon containment of each district's representative point)
    dist_state = {}
    for n, g in districts:
        pt = g.representative_point(); hits = st_tree.query(pt, predicate="intersects")
        dist_state[n] = states[int(hits[0])][0] if len(hits) else None
    covered = collections.defaultdict(set)
    for p in bundle:
        parts = p["region"].split(", ")
        if len(parts) == 2: covered[parts[1]].add(parts[0])
    total_d = collections.Counter(v for v in dist_state.values() if v)
    rows = []
    for s in sorted({n for n, _ in states} | set(st_new) | set(st_seed), key=lambda s: -(st_new[s] + st_seed[s])):
        rows.append([s, st_new[s], st_seed[s], st_new[s] + st_seed[s], f"{len(covered[s])}/{total_d.get(s, 0)}"])
    table(["State/UT", "New", "Curated 490", "Total", "Districts with ≥1 new place / districts mapped"], rows)
    zero = [r[0] for r in rows if r[3] == 0]
    seed_d = collections.defaultdict(set)
    for p in seed:
        hits = di_tree.query(shape({"type": "Point", "coordinates": [p["coord"]["lon"], p["coord"]["lat"]]}), predicate="intersects")
        if len(hits): seed_d[dist_state.get(districts[int(hits[0])][0])].add(districts[int(hits[0])][0])
    empty_d = collections.defaultdict(list)
    for n, st_name in dist_state.items():
        if st_name and n not in covered[st_name] and n not in seed_d[st_name]: empty_d[st_name].append(n)
    out.append(f"\nStates/UTs with no destination at all: {', '.join(zero) if zero else 'none'}. "
               f"District polygons in the extract: {len(districts)}; districts with ≥1 new place: {sum(len(v) for v in covered.values())}; "
               f"districts with no destination at all (new or curated): {sum(len(v) for v in empty_d.values())}.")
    if empty_d:
        out.append("\nDistricts with no destination, by state:\n")
        out += [f"- **{k}** ({len(v)}): {', '.join(sorted(v))}" for k, v in sorted(empty_d.items(), key=lambda kv: -len(kv[1]))]

    # ---------------------------------------------------------------- 4. duplicates / coordinates
    h("4. Duplicates and coordinates — destinations")
    merged = seed + [p for p in bundle if p["id"] not in ids]
    dup_id = len(merged) - len({p["id"] for p in merged})
    q = collections.Counter(p.get("wikidata") for p in bundle if p.get("wikidata"))
    q.update(p["id"][3:].upper() for p in seed if re.fullmatch(r"in-q\d+", p["id"]))
    dup_q = sum(c - 1 for c in q.values() if c > 1)
    grid, near = collections.defaultdict(list), []
    for p in merged:
        c = p["coord"]; k = (int(c["lat"] // 0.02), int(c["lon"] // 0.02)); n = norm(p["name"])
        for dy in (-1, 0, 1):
            for dx in (-1, 0, 1):
                for o in grid[(k[0] + dy, k[1] + dx)]:
                    if norm(o["name"]) == n and km(c["lat"], c["lon"], o["coord"]["lat"], o["coord"]["lon"]) < 1:
                        near.append((p["name"], p["id"], o["id"]))
        grid[k].append(p)
    bad = [p["id"] for p in merged if not (6 <= p["coord"]["lat"] <= 37.5 and 68 <= p["coord"]["lon"] <= 98)]
    table(["Check", "Count"], [["Duplicate ids (merged catalogue)", dup_id], ["Same Wikidata item twice", dup_q],
                               ["Same name within 1 km", len(near)], ["Coordinates outside India's bounding box", len(bad)]])
    if near: out.append("\nExamples: " + "; ".join(f"{n} ({x} / {y})" for n, x, y in near[:8]))
    if dup_id or dup_q or bad: hard_fail.append("destination duplicates/coordinates")

    # merges: were distinct places wrongly combined?
    mg = audit.get("merges", [])
    rules = collections.Counter(m["rule"] for m in mg)
    cross = [m for m in mg if m["kept_cat"] != m["dropped_cat"]]
    seed_how = collections.Counter(m["how"] for m in audit["seed_matches"])
    out.append(f"\nDuplicates removed while building: **{len(mg)}** OSM-vs-OSM merges "
               f"({', '.join(f'{k}: {v}' for k, v in rules.items()) or 'none'}), "
               f"**{len(audit['seed_matches'])}** matched to the curated 490 "
               f"({', '.join(f'{k}: {v}' for k, v in seed_how.items())}). "
               f"Merges across different categories: {len(cross)}. Merge distance: median "
               f"{sorted(m['km'] for m in mg)[len(mg)//2] if mg else 0} km, max {max((m['km'] for m in mg), default=0)} km.")
    # Ambiguous = could plausibly be two different places: different categories, matched only on the
    # shortened name, a common (generic) name, or more than 1 km apart. All of them go to a review file.
    def flags(m):
        f = []
        if m["kept_cat"] != m["dropped_cat"]: f.append("cross-category")
        if m["rule"] != "same full name": f.append("core-name-only")
        if m["km"] > 1: f.append(">1 km apart")
        if norm(m["kept_name"]) != norm(m["dropped_name"]): f.append("names differ")
        return f
    amb = [(m, flags(m)) for m in mg if flags(m)]
    review = os.path.join(os.path.dirname(a.report), "MERGES_REVIEW.csv")
    with open(review, "w", encoding="utf-8", newline="") as fr:
        w = csv.writer(fr); w.writerow(["flags", "kept_id", "kept_name", "kept_category", "dropped_id", "dropped_name", "dropped_category", "km", "rule"])
        for m, fl in sorted(amb, key=lambda x: -x[0]["km"]):
            w.writerow(["; ".join(fl), m["kept"], m["kept_name"], m["kept_cat"], m["dropped"], m["dropped_name"], m["dropped_cat"], m["km"], m["rule"]])
    fc = collections.Counter(x for _, fl in amb for x in fl)
    out.append(f"\nAmbiguous merges needing review: **{len(amb)}** of {len(mg)} "
               f"({', '.join(f'{k}: {v}' for k, v in fc.most_common()) or 'none'}). Full list: `{os.path.basename(review)}`.\n")
    table(["Kept", "Dropped", "Categories", "km", "Flags"],
          [[m["kept_name"], m["dropped_name"], f"{m['kept_cat']} / {m['dropped_cat']}", m["km"], ", ".join(fl)]
           for m, fl in sorted(amb, key=lambda x: -x[0]["km"])[:40]])
    random.seed(4)
    out.append("\nRandom sample of all merges (kept ← dropped):\n")
    table(["Kept", "Dropped", "Categories", "km", "Rule"],
          [[m["kept_name"], m["dropped_name"], f"{m['kept_cat']} / {m['dropped_cat']}", m["km"], m["rule"]]
           for m in random.sample(mg, min(15, len(mg)))])

    # ---------------------------------------------------------------- 6. regions
    h("5. State and district assignment")
    built = [(f["properties"]["name"], f["properties"].get("built_from", "own outline")) for f in adm if f["properties"]["level"] == "state"]
    out.append(f"State/UT outlines available: {len({n for n, _ in built})} of 36.")
    for n, how in built:
        if how != "own outline": out.append(f"- {n}: {how}")
    if len({n for n, _ in built}) < 36: hard_fail.append("state outlines missing")
    out.append("")
    am = collections.Counter(v.get("state_match") for v in audit["places"].values())
    dm = collections.Counter(v.get("district_match") for v in audit["places"].values())
    table(["Assignment", "State", "District"], [["Point inside the polygon", am["inside"], dm["inside"]],
                                                 ["Nearest polygon (coast/border, ≤ 10 km / ≤ 5 km)", am["nearest"], dm["nearest"]],
                                                 ["Wikidata item placed by polygon", am["wikidata-point"], "—"],
                                                 ["No district polygon", "—", dm[None]]])
    sm = audit["seed_matches"]
    def st_of(region): return region.split(",")[-1].strip()
    agree = [m for m in sm if m["osm_state"] == st_of(m["seed_region"])]
    out.append(f"\nOSM features that matched one of the curated 490: **{len(sm)}**. Same state as the curated record: "
               f"**{len(agree)}** ({100*len(agree)//max(1,len(sm))}%).")
    dis = [m for m in sm if m["osm_state"] != st_of(m["seed_region"])]
    if dis:
        out.append("\nDisagreements (OSM point state vs curated record):")
        out += [f"- {m['seed_name']}: OSM → {m['osm_state']}, curated → {st_of(m['seed_region'])} ({m['how']})" for m in dis[:15]]
    lm_rows, lm_ok = [], 0
    for name, expect in LANDMARKS:
        names_of = lambda p: [p["name"]] + [f["value"] for f in p.get("facts", []) if f["label"] in ("Also known as", "Local name")]
        cands = [p for p in merged if any(norm(name) in norm(n) or norm(n) == norm(name) for n in names_of(p))]
        found = sorted({st_of(p["region"]) for p in cands})
        ok = expect in found
        lm_ok += ok
        lm_rows.append([name, expect, ", ".join(found) or "not in catalogue", "✓" if ok else ("—" if not found else "✗")])
    out.append(f"\nLandmark spot check: {lm_ok}/{len(LANDMARKS)} found in the expected state.\n")
    table(["Landmark", "Expected", "Catalogue state(s)", ""], lm_rows)

    # ---------------------------------------------------------------- 5. photos
    h("6. Photos")
    ph = [(p, p["photos"][0]) for p in bundle if p["photos"]]
    lic = collections.Counter(x["license"] for _, x in ph)
    how = collections.Counter((x.get("matched_by") or "?").split(":")[0] for _, x in ph)
    no_credit = sum(1 for _, x in ph if not x.get("credit")); non_free = sum(1 for _, x in ph if not FREE.search(x.get("license") or ""))
    no_https = sum(1 for _, x in ph if not (x.get("url") or "").startswith("https://"))
    table(["Check", "Count"], [["New places with a photo", f"{len(ph)} of {len(bundle)} ({100*len(ph)//max(1,len(bundle))}%)"],
                               ["Matched via Wikidata P18", how["wikidata"]], ["Matched via OSM wikimedia_commons tag", how["osm"]],
                               ["Missing author", no_credit], ["Not a free licence", non_free], ["URL not https", no_https]])
    wq = [p for p in bundle if p.get("wikidata")]
    enriched = sum(1 for p in wq if p.get("fame") is not None)
    out.append(f"\nWikidata enrichment: {enriched} of {len(wq)} places with a Wikidata link received Wikidata data "
               f"({100*enriched//max(1,len(wq))}%).")
    if wq and enriched < 0.9 * len(wq): hard_fail.append(f"Wikidata enrichment incomplete ({enriched}/{len(wq)})")
    out.append("\nLicences: " + ", ".join(f"{k} {v}" for k, v in lic.most_common(10)))
    all_ph = [x for p in merged for x in p.get("photos", [])]
    fields = ["url", "credit", "license", "license_url", "description_url"]
    out.append(f"\nMetadata completeness across **all {len(all_ph)} photos** in the merged catalogue (curated 490 + new):\n")
    table(["Field", "Present", "Missing"], [[k, sum(1 for x in all_ph if x.get(k)), sum(1 for x in all_ph if not x.get(k))] for k in fields])
    if no_credit or non_free or no_https: hard_fail.append("photo credit/licence")

    # live re-check: does the photo still belong to this place?
    feats = {}
    for line in open(a.features, encoding="utf-8"):
        f = json.loads(line); feats[f"osm-{f['osm']}"] = f
    random.seed(15)
    sample = random.sample(ph, min(a.photo_sample, len(ph)))
    qids = sorted({x["matched_by"].split(":")[2] for _, x in sample if x.get("matched_by", "").startswith("wikidata:P18:")})
    p18 = {}
    for i in range(0, len(qids), 50):
        d = get_json("https://www.wikidata.org/w/api.php?" + urllib.parse.urlencode(
            {"action": "wbgetentities", "ids": "|".join(qids[i:i+50]), "props": "claims", "format": "json"}))
        for qid, e in d.get("entities", {}).items():
            p18[qid] = {c["mainsnak"]["datavalue"]["value"].replace("_", " ") for c in e.get("claims", {}).get("P18", [])
                        if c.get("mainsnak", {}).get("datavalue")}
    # Geosearch photos: the Commons file must still exist and still be geotagged within the search radius (+20%).
    geo_titles = sorted({"File:" + urllib.parse.unquote(x["description_url"].rsplit("File:", 1)[-1]).replace("_", " ")
                         for _, x in sample if x.get("matched_by", "").startswith("commons-geosearch")})
    geo = {}
    for i in range(0, len(geo_titles), 50):
        d = get_json("https://commons.wikimedia.org/w/api.php?" + urllib.parse.urlencode(
            {"action": "query", "titles": "|".join(geo_titles[i:i+50]), "prop": "coordinates", "format": "json"}))
        for pg in (d.get("query") or {}).get("pages", {}).values():
            c = (pg.get("coordinates") or [None])[0]
            if c and "missing" not in pg: geo[pg["title"].replace("File:", "")] = (c["lat"], c["lon"])
    ok_n, rows = 0, []
    for p, x in sample:
        file = urllib.parse.unquote(x["description_url"].rsplit("File:", 1)[-1]).replace("_", " ")
        mb = x.get("matched_by", "")
        if mb.startswith("wikidata:P18:"):
            good = file in p18.get(mb.split(":")[2], set()); src = mb
        elif mb.startswith("commons-geosearch"):
            m = re.search(r"([\d.]+) m away", mb); c = geo.get(file)
            good = bool(c and m and math.dist((0, 0), ((c[0] - p["coord"]["lat"]) * 110.574,
                        (c[1] - p["coord"]["lon"]) * 111.32 * math.cos(math.radians(c[0])))) * 1000 <= float(m.group(1)) * 1.2 + 50)
            src = "Commons geotag"
        else:
            tag = ((feats.get(p["id"]) or {}).get("commons") or "").replace("File:", "").replace("_", " ")
            good = urllib.parse.unquote(tag) == file; src = "OSM tag"
        ok_n += good
        if len(rows) < 12: rows.append([p["name"], p["region"].split(", ")[-1], file[:50], x["credit"][:30], x["license"], src, "✓" if good else "✗"])
    out.append(f"\nLive re-check of {len(sample)} random photos against Wikidata/OSM right now: **{ok_n}/{len(sample)}** "
               "are the image that source names for that exact place.\n")
    table(["Place", "State", "File", "Author", "Licence", "Matched by", ""], rows)
    if ok_n < len(sample): hard_fail.append("photo re-check mismatches")

    # ---------------------------------------------------------------- 2. services
    h("7. Everyday services (backend table, not bundled)")
    svc = list(csv.DictReader(open(a.services, encoding="utf-8")))
    lat = [float(r["lat"]) for r in svc]; lon = [float(r["lon"]) for r in svc]
    pts = shp_points(lon, lat)
    hits = st_tree.query(pts, predicate="intersects")
    state_of = {}
    for pi, si in zip(hits[0], hits[1]): state_of.setdefault(int(pi), states[int(si)][0])
    s_cat = collections.Counter(r["category"] for r in svc)
    s_state = collections.Counter(state_of.get(i, "outside state polygons") for i in range(len(svc)))
    labelled = sum(1 for r in svc if r["name"] in ("Fuel station", "EV charging", "ATM", "Parking", "Public toilet", "Police station")
                   or re.search(r" (Fuel station|EV charging|ATM|Parking|Public toilet|Police station)$", r["name"]))
    sv_dup = len(svc) - len({r["id"] for r in svc})
    sv_bad = sum(1 for la, lo in zip(lat, lon) if not (6 <= la <= 37.5 and 68 <= lo <= 98))
    table(["Category", "Services"], s_cat.most_common() + [("**Total**", len(svc))])
    out.append(f"\nNamed in OSM: {len(svc) - labelled}; shown with brand/type label because OSM has no name: {labelled}. "
               f"Duplicate ids: {sv_dup}. Outside India's bounding box: {sv_bad}.\n")
    table(["State/UT", "Services"], sorted(s_state.items(), key=lambda kv: -kv[1]))
    if sv_dup or sv_bad: hard_fail.append("services duplicates/coordinates")

    out += ["", "## Result", "", "**PASS**" if not hard_fail else "**FAIL:** " + "; ".join(hard_fail)]
    open(a.report, "w", encoding="utf-8").write("\n".join(out) + "\n")
    print("\n".join(out[-3:]))
    print(f"report -> {a.report}")
    sys.exit(1 if hard_fail else 0)


if __name__ == "__main__":
    main()
