#!/usr/bin/env python3
"""
Convoy Discover — build the bundled Tier B destination catalogue.

    .venv-discover/bin/python scripts/discover/build_catalogue.py

Inputs
  data/osm/osm_destinations.jsonl     from extract_pbf.py (Geofabrik India, OSM ODbL)
  data/osm/admin_boundaries.geojson   state/district polygons from the same extract
  Convoy/Services/Discover/DiscoverSeed.swift   the original 490 curated places (kept untouched)
  Wikidata (CC0)       hill stations in India, English labels/descriptions, sitelink counts, P18 images
  Wikimedia Commons    image URLs + per-image author and licence (free licences only)

Output
  Convoy/Resources/discover_places.json   NEW places only (the app merges them after the embedded 490)
  docs/discover/COVERAGE_DESTINATIONS.md  real counts from this build

Nothing is invented: every place is a real OSM feature or Wikidata item; photos are real Commons files
with their own licence; `fame` is derived only from Wikidata sitelink counts and is null otherwise.
Network responses are cached under data/osm/cache/ so re-runs don't hit Wikimedia again.
"""
import argparse, collections, hashlib, json, math, os, re, ssl, sys, time, unicodedata
import urllib.error, urllib.parse, urllib.request
import certifi
from shapely.geometry import Point, shape
from shapely.strtree import STRtree

UA = "DiscoverDataPipeline/1.0 (offline catalogue build; batched, low request rate)"
CTX = ssl.create_default_context(cafile=certifi.where())
WD_API = "https://www.wikidata.org/w/api.php"
COMMONS_API = "https://commons.wikimedia.org/w/api.php"
SPARQL = "https://query.wikidata.org/sparql"
HILL_STATION = "Q2393184"
INDIA = "Q668"
FREE_LICENCE = re.compile(r"(cc0|cc[- ]by|public domain|^pd\b|pd-)", re.I)
LATIN = re.compile(r"^[\x00-\x7FÀ-ɏ‘’“”–—]+$")
OSM_TYPE = {"n": "node", "w": "way", "r": "relation"}
# Images that are correctly linked to a place but are not photographs of it.
NOT_A_PHOTO = re.compile(r"(\bmap\b|map\.|locator|location|\boutline|diagram|\blogo\b|\bflag\b|\bseal\b|emblem|"
                         r"coat of arms|\.svg$|\.gif$|\.tiff?$|\.pdf$|\.djvu$)", re.I)

LABEL = {"waterfall": "Waterfall", "mountainPass": "Mountain pass", "viewpoint": "Viewpoint", "beach": "Beach",
         "valley": "Valley", "peak": "Mountain", "nationalPark": "National park or sanctuary", "lake": "Lake",
         "fort": "Fort", "historical": "Heritage site", "temple": "Temple or shrine", "attraction": "Attraction",
         "hillRoad": "Ghat road", "hillStation": "Hill station"}


# ---------------------------------------------------------------- network (cached, polite)
def cached_get(url, cache_dir, sleep=1.5, tries=8):
    """GET JSON with an on-disk cache. Never caches an error: Wikimedia's API can answer HTTP 200 with
    {"error": {"code": "maxlag", "lag": …}} when its servers are busy, and HTTP 429 when we are too fast.
    Both mean "wait and retry", so we wait as long as the server asks and only cache real data."""
    key = hashlib.sha1(url.encode()).hexdigest()
    path = os.path.join(cache_dir, key + ".json")
    if os.path.exists(path):
        with open(path, encoding="utf-8") as f:
            data = json.load(f)
        if not (isinstance(data, dict) and "error" in data): return data
        os.remove(path)                                   # an error cached by an older run: fetch again
    last = None
    for i in range(tries):
        wait = 5 * (i + 1)
        try:
            req = urllib.request.Request(url, headers={"User-Agent": UA, "Accept": "application/json"})
            with urllib.request.urlopen(req, timeout=90, context=CTX) as r:
                data = json.load(r)
            if isinstance(data, dict) and "error" in data:
                err = data["error"]; last = f"API error {err.get('code')}"
                wait = max(wait, int(float(err.get("lag", 0)) + 5)) if err.get("code") == "maxlag" else wait
                time.sleep(wait); continue
            with open(path, "w", encoding="utf-8") as f: json.dump(data, f)
            time.sleep(sleep)
            return data
        except urllib.error.HTTPError as e:
            last = e
            ra = e.headers.get("Retry-After") if e.headers else None
            time.sleep(max(wait, int(ra) if ra and ra.isdigit() else 0, 30 if e.code == 429 else 0))
        except Exception as e:
            last = e; time.sleep(wait)
    print(f"  ! request failed after {tries} tries: {last} :: {url[:120]}", file=sys.stderr)
    FAILED_REQUESTS.append(url)
    return None


FAILED_REQUESTS = []


def wikidata_entities(qids, cache_dir):
    out = {}
    qids = sorted({q for q in qids if q and re.fullmatch(r"Q\d+", q)})
    for i in range(0, len(qids), 50):
        batch = qids[i:i + 50]
        url = WD_API + "?" + urllib.parse.urlencode({
            "action": "wbgetentities", "ids": "|".join(batch), "props": "labels|descriptions|claims|sitelinks",
            "languages": "en", "format": "json", "maxlag": "5"})
        d = cached_get(url, cache_dir)
        for q, e in ((d or {}).get("entities") or {}).items():
            if "missing" in e: continue
            claims = e.get("claims", {})
            img = None
            for c in claims.get("P18", []):
                v = c.get("mainsnak", {}).get("datavalue", {}).get("value")
                if v: img = v; break
            p31 = [c.get("mainsnak", {}).get("datavalue", {}).get("value", {}).get("id") for c in claims.get("P31", [])]
            p17 = [c.get("mainsnak", {}).get("datavalue", {}).get("value", {}).get("id") for c in claims.get("P17", [])]
            cv = next((c.get("mainsnak", {}).get("datavalue", {}).get("value") for c in claims.get("P625", [])
                       if c.get("mainsnak", {}).get("datavalue")), None)
            out[q] = {"p31": [x for x in p31 if x], "p17": [x for x in p17 if x],
                      "coord": (cv["latitude"], cv["longitude"]) if isinstance(cv, dict) and "latitude" in cv else None,
                      "label": (e.get("labels", {}).get("en") or {}).get("value"),
                      "description": (e.get("descriptions", {}).get("en") or {}).get("value"),
                      "sitelinks": len(e.get("sitelinks", {})), "image": img}
        if (i // 50) % 20 == 0: print(f"  wikidata {min(i + 50, len(qids))}/{len(qids)}", flush=True)
    return out


def commons_photos(files, cache_dir):
    out = {}
    files = sorted({f.replace("File:", "").strip() for f in files if f})
    for i in range(0, len(files), 50):
        batch = files[i:i + 50]
        url = COMMONS_API + "?" + urllib.parse.urlencode({
            "action": "query", "titles": "|".join("File:" + f for f in batch), "prop": "imageinfo",
            "iiprop": "url|extmetadata|mime", "iiurlwidth": "1280", "format": "json", "maxlag": "5"})
        d = cached_get(url, cache_dir)
        q = (d or {}).get("query") or {}
        norm = {n["to"]: n["from"] for n in q.get("normalized", [])}
        for page in (q.get("pages") or {}).values():
            ii = (page.get("imageinfo") or [None])[0]
            if not ii: continue
            ex = ii.get("extmetadata", {})
            lic = (ex.get("LicenseShortName") or {}).get("value") or ""
            if not FREE_LICENCE.search(lic): continue           # free licences only
            title_raw = norm.get(page["title"], page["title"])
            if NOT_A_PHOTO.search(title_raw) or not (ii.get("mime") or "image/jpeg").startswith("image/"): continue
            artist = re.sub(r"<[^>]+>", "", (ex.get("Artist") or {}).get("value") or "").strip()
            title = norm.get(page["title"], page["title"]).replace("File:", "")
            out[title] = {"url": ii.get("thumburl") or ii.get("url"), "credit": artist or "Wikimedia Commons contributor",
                          "license": lic, "license_url": (ex.get("LicenseUrl") or {}).get("value"),
                          "description_url": ii.get("descriptionurl")}
        if (i // 50) % 20 == 0: print(f"  commons {min(i + 50, len(files))}/{len(files)}", flush=True)
    return out


def hill_stations(cache_dir):
    q = """SELECT ?item ?itemLabel ?coord ?image ?sitelinks WHERE {
      ?item wdt:P31/wdt:P279* wd:%s ; wdt:P17 wd:%s ; wdt:P625 ?coord ; wikibase:sitelinks ?sitelinks .
      OPTIONAL { ?item wdt:P18 ?image }
      SERVICE wikibase:label { bd:serviceParam wikibase:language "en". } }""" % (HILL_STATION, INDIA)
    d = cached_get(SPARQL + "?" + urllib.parse.urlencode({"query": q, "format": "json"}), cache_dir, sleep=2)
    out = {}
    for b in ((d or {}).get("results") or {}).get("bindings", []):
        qid = b["item"]["value"].rsplit("/", 1)[-1]
        m = re.match(r"Point\(([-\d.]+) ([-\d.]+)\)", b["coord"]["value"])
        if not m or qid in out: continue
        out[qid] = {"qid": qid, "name": b["itemLabel"]["value"], "lon": float(m.group(1)), "lat": float(m.group(2)),
                    "image": b.get("image", {}).get("value", "").rsplit("/", 1)[-1] or None,
                    "sitelinks": int(b["sitelinks"]["value"])}
    return list(out.values())


# ---------------------------------------------------------------- helpers
def norm_name(s):
    s = unicodedata.normalize("NFKD", s or "").encode("ascii", "ignore").decode().lower()
    s = re.sub(r"\b(the|a|an|sri|shri|shree|temple|falls?|waterfalls?|lake|beach|fort|national park|sanctuary)\b", " ", s)
    return re.sub(r"[^a-z0-9]+", "", s)


def full_norm(s):
    """Whole name, all words kept (\"Sri Rama Temple\" ≠ \"Rama Lake\")."""
    s = unicodedata.normalize("NFKD", s or "").encode("ascii", "ignore").decode().lower()
    return re.sub(r"[^a-z0-9]+", "", s)


# Categories that can describe the same real place (a fort mapped as fort and as attraction, a park as forest…).
GROUP = {"waterfall": "fall", "lake": "water", "waterfront": "water", "beach": "beach", "forest": "park",
         "nationalPark": "park", "historical": "heritage", "fort": "heritage", "temple": "heritage",
         "attraction": "any", "viewpoint": "view", "peak": "summit", "mountainPass": "pass",
         "valley": "valley", "hillStation": "town", "hillRoad": "road"}
# Names this common are treated as generic (e.g. "Chorten", "Shiva Temple", "Sunset Point").
NAME_FREQ = collections.Counter()
GENERIC_MIN_COUNT = 5
GENERIC = {"viewpoint", "viewpoint", "sunsetpoint", "sunrisepoint", "beach", "waterfall", "waterfalls", "falls",
           "lake", "temple", "fort", "ruins", "monument", "pass", "peak", "valley", "shivatemple", "hanumantemple",
           "ganeshtemple", "ramtemple", "devitemple", "mosque", "church", "dargah", "gurudwara", "jainmandir", "mandir"}


def match_limit_km(a_cat, b_cat, a_area, b_area, generic):
    if generic: return 0.3                                   # "View Point", "Shiva Temple": only if almost on top
    big = max(a_area or 0, b_area or 0)
    return min(15.0, 1.5 + math.sqrt(big)) if big else 1.5   # large lakes/parks: points can be far apart


def same_place(a_name, a_cat, a_area, b_name, b_cat, b_area, d):
    """Return the rule that says these two records are one place, or None. Errs on keeping places apart:
    the kinds must be compatible (same group, or one is the catch-all 'attraction'), and common names
    only merge when almost on top of each other."""
    ga, gb = GROUP.get(a_cat, a_cat), GROUP.get(b_cat, b_cat)
    if ga != gb and "any" not in (ga, gb): return None
    fa, fb = full_norm(a_name), full_norm(b_name)
    generic = fa in GENERIC or not norm_name(a_name) or NAME_FREQ[fa] >= GENERIC_MIN_COUNT
    if d >= match_limit_km(a_cat, b_cat, a_area, b_area, generic): return None
    if fa and fa == fb: return "same full name"
    ca, cb = norm_name(a_name), norm_name(b_name)
    if ca and ca == cb: return "same core name + category group"
    return None


def km(a_lat, a_lon, b_lat, b_lon):
    dy = (a_lat - b_lat) * 111.32
    dx = (a_lon - b_lon) * 111.32 * math.cos(math.radians((a_lat + b_lat) / 2))
    return math.hypot(dx, dy)


def fame_from_sitelinks(n):
    # Real interest signal: how many Wikipedia/Wikimedia sites cover the place. log-scaled to 0…1.
    return round(min(1.0, math.log1p(n) / math.log1p(80)), 2) if n else None


def load_seed(path):
    s = open(path, encoding="utf-8").read()
    m = re.search(r'rawJson\s*=\s*#"""(.*?)"""#', s, re.S)
    if not m: sys.exit("could not find DiscoverSeed.rawJson")
    return json.loads(m.group(1))


class Grid:
    """Simple spatial hash for near-duplicate checks (0.02° cells ≈ 2 km)."""
    def __init__(self): self.cells = collections.defaultdict(list)
    def key(self, lat, lon): return (int(math.floor(lat / 0.02)), int(math.floor(lon / 0.02)))
    def add(self, lat, lon, item): self.cells[self.key(lat, lon)].append(item)
    def near(self, lat, lon):
        ky, kx = self.key(lat, lon)
        for dy in (-1, 0, 1):
            for dx in (-1, 0, 1): yield from self.cells.get((ky + dy, kx + dx), [])


# ---------------------------------------------------------------- main
def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--features", default="data/osm/osm_destinations.jsonl")
    ap.add_argument("--admin", default="data/osm/admin_boundaries.geojson")
    ap.add_argument("--seed", default="Convoy/Services/Discover/DiscoverSeed.swift")
    ap.add_argument("--out", default="Convoy/Resources/discover_places.json")
    ap.add_argument("--report", default="docs/discover/COVERAGE_DESTINATIONS.md")
    ap.add_argument("--cache", default="data/osm/cache")
    ap.add_argument("--extract-name", default=None, help="name of the PBF used, for provenance")
    ap.add_argument("--no-network", action="store_true", help="skip Wikidata/Commons (no photos, no hill stations)")
    a = ap.parse_args()
    os.makedirs(a.cache, exist_ok=True)
    stats = collections.Counter()

    seed = load_seed(a.seed)
    seed_qids = {p["id"][3:].upper() for p in seed if re.fullmatch(r"in-q\d+", p["id"])}
    seed_grid = Grid()
    for p in seed: seed_grid.add(p["coord"]["lat"], p["coord"]["lon"], p)
    print(f"[build] seed: {len(seed)} curated places ({len(seed_qids)} with Wikidata ids)")

    feats = [json.loads(l) for l in open(a.features, encoding="utf-8")]
    stats["osm_features_read"] = len(feats)
    print(f"[build] OSM features: {len(feats)}")

    # Boundaries for placing Wikidata-only items.
    adm = json.load(open(a.admin, encoding="utf-8"))["features"]
    st = [(f["properties"]["name"], shape(f["geometry"])) for f in adm if f["properties"]["level"] == "state"]
    di = [(f["properties"]["name"], shape(f["geometry"])) for f in adm if f["properties"]["level"] == "district"]
    st_tree, di_tree = STRtree([g for _, g in st]), STRtree([g for _, g in di])

    def locate(lat, lon):
        pt = Point(lon, lat)
        def one(tree, items, tol):
            hits = tree.query(pt, predicate="intersects")
            if len(hits): return items[int(hits[0])][0]
            i = tree.nearest(pt)
            return items[int(i)][0] if i is not None and items[int(i)][1].distance(pt) <= tol else None
        return one(st_tree, st, 0.1), (one(di_tree, di, 0.05) if di else None)

    # Hill stations from Wikidata (OSM has no hill-station tag).
    if not a.no_network:
        hs = hill_stations(a.cache)
        stats["wikidata_hill_stations_found"] = len(hs)
        for h in hs:
            s_name, d_name = locate(h["lat"], h["lon"])
            if not s_name: stats["hill_station_outside_india"] += 1; continue
            feats.append({"osm": None, "qid": h["qid"], "category": "hillStation", "name": h["name"], "local_name": None,
                          "lat": h["lat"], "lon": h["lon"], "area_km2": None, "wikidata": h["qid"], "commons": None,
                          "image": h["image"], "sitelinks": h["sitelinks"], "state": s_name, "district": d_name})
        print(f"[build] hill stations from Wikidata: {len(hs)}")

    # Validate coordinates.
    good = []
    for f in feats:
        lat, lon = f.get("lat"), f.get("lon")
        if not (isinstance(lat, (int, float)) and isinstance(lon, (int, float)) and 6 <= lat <= 37.5 and 68 <= lon <= 98):
            stats["invalid_coordinates_dropped"] += 1; continue
        good.append(f)
    feats = good

    NAME_FREQ.update(full_norm(f["name"]) for f in feats)
    NAME_FREQ.update(full_norm(p["name"]) for p in seed)

    # 1) Same Wikidata item mapped more than once (node + area, etc.) → keep one (nodes first: exact spot).
    rank = {"n": 0, "w": 1, "r": 2, None: 3}
    feats.sort(key=lambda f: (rank[(f.get("osm") or "x")[0] if f.get("osm") else None], -(f.get("area_km2") or 0)))
    by_q, rest = {}, []
    for f in feats:
        q = f.get("wikidata")
        q = q.strip() if isinstance(q, str) else None
        if q and re.fullmatch(r"Q\d+", q):
            f["wikidata"] = q
            if q in by_q: stats["dup_same_wikidata"] += 1; continue
            by_q[q] = f
        rest.append(f)
    feats = rest

    # 2) Already in the curated 490 → the curated record wins.
    #    Wikidata id first; otherwise a name match (indexed, then a distance/category check — see same_place).
    kept, seed_matches, merges = [], [], []
    seed_by_q = {p["id"][3:].upper(): p for p in seed if re.fullmatch(r"in-q\d+", p["id"])}
    seed_by_name = collections.defaultdict(list)
    for p in seed:
        for k in {full_norm(p["name"]), norm_name(p["name"])} - {""}: seed_by_name[k].append(p)
    for f in feats:
        if f.get("wikidata") in seed_qids:
            stats["dup_of_curated_490"] += 1
            seed_matches.append((f, seed_by_q[f["wikidata"]], "wikidata")); continue
        hit, rule = None, None
        for p in {id(x): x for k in {full_norm(f["name"]), norm_name(f["name"])} - {""} for x in seed_by_name.get(k, [])}.values():
            r = same_place(f["name"], f["category"], f.get("area_km2"), p["name"], p["category"], None,
                           km(f["lat"], f["lon"], p["coord"]["lat"], p["coord"]["lon"]))
            if r: hit, rule = p, r; break
        if hit:
            stats["dup_of_curated_490"] += 1; seed_matches.append((f, hit, rule)); continue
        kept.append(f)
    feats = kept

    # 3) The same place mapped twice in OSM (node + area, or by two mappers). Kept: the first in the
    #    node-first order above. Every merge is logged for the verification report.
    by_name, kept = collections.defaultdict(list), []
    for f in feats:
        keys = {full_norm(f["name"]), norm_name(f["name"])} - {""}
        dup = None
        for g in {id(x): x for k in keys for x in by_name.get(k, [])}.values():
            d = km(f["lat"], f["lon"], g["lat"], g["lon"])
            r = same_place(f["name"], f["category"], f.get("area_km2"), g["name"], g["category"], g.get("area_km2"), d)
            if r: dup = (g, r, d); break
        if dup:
            g, r, d = dup
            stats["dup_same_name_nearby"] += 1
            if g["category"] == "attraction" and f["category"] != "attraction":
                g["category"] = f["category"]                 # keep the more specific kind
            merges.append({"kept": g.get("osm") or g.get("qid"), "kept_name": g["name"], "kept_cat": g["category"],
                           "dropped": f.get("osm") or f.get("qid"), "dropped_name": f["name"], "dropped_cat": f["category"],
                           "km": round(d, 3), "rule": r})
            continue
        for k in keys: by_name[k].append(f)
        kept.append(f)
    feats = kept
    print(f"[build] after dedup: {len(feats)}  ({dict((k, v) for k, v in stats.items() if k.startswith('dup'))})")

    # Enrichment: Wikidata labels/descriptions/sitelinks/images, then Commons licences.
    wd = {} if a.no_network else wikidata_entities([f.get("wikidata") for f in feats], a.cache)
    files = []
    for f in feats:
        c = f.get("commons") or ""
        if isinstance(c, str) and c.startswith("File:"): files.append(c)
        elif f.get("image"): files.append(f["image"])
        elif f.get("wikidata") in wd and wd[f["wikidata"]]["image"]: files.append(wd[f["wikidata"]]["image"])
    photos = {} if a.no_network else commons_photos([urllib.parse.unquote(x) for x in files], a.cache)

    places = []
    for f in feats:
        w = wd.get(f.get("wikidata") or "", {})
        name = f["name"]
        if not LATIN.match(name):
            if w.get("label") and LATIN.match(w["label"]):
                name = w["label"]; stats["name_from_wikidata_label"] += 1
            else:
                stats["dropped_no_english_name"] += 1; continue
        state, district = f.get("state"), f.get("district")
        region = f"{district}, {state}" if district and district != state else state
        cat = f["category"]
        desc = (w.get("description") or "").strip()
        summary = (desc[0].upper() + desc[1:]) if desc else f"{LABEL.get(cat, 'Place')} in {region}."
        photo_file, matched_by = None, None
        c = f.get("commons") or ""
        if isinstance(c, str) and c.startswith("File:"): photo_file, matched_by = c.replace("File:", ""), "osm:wikimedia_commons"
        elif f.get("image"): photo_file, matched_by = f["image"], f"wikidata:P18:{f.get('wikidata')}"
        elif w.get("image"): photo_file, matched_by = w["image"], f"wikidata:P18:{f.get('wikidata')}"
        ph = photos.get(urllib.parse.unquote(photo_file).replace("_", " ")) if photo_file else None
        if not ph and photo_file: ph = photos.get(urllib.parse.unquote(photo_file))
        if ph: ph = {**ph, "matched_by": matched_by}          # audit trail; the app ignores this key
        facts = []
        if f.get("ele"): facts.append({"label": "Elevation", "value": f"{int(f['ele'])} m"})
        if f.get("area_km2") and cat in ("lake", "nationalPark"): facts.append({"label": "Area", "value": f"{f['area_km2']:.1f} km²"})
        if f.get("local_name") and f["local_name"] != name: facts.append({"label": "Local name", "value": f["local_name"]})
        if f.get("opening_hours"): facts.append({"label": "Hours", "value": f["opening_hours"]})
        if f.get("website"): facts.append({"label": "Website", "value": f["website"]})
        sitelinks = w.get("sitelinks") or f.get("sitelinks")
        if f.get("osm"):
            pid, source = f"osm-{f['osm']}", "osm"
            src_url = f"https://www.openstreetmap.org/{OSM_TYPE[f['osm'][0]]}/{f['osm'][1:]}"
            src_lic = "ODbL-1.0"
        else:
            pid, source = f"wd-{f['qid'].lower()}", "wikidata"
            src_url, src_lic = f"https://www.wikidata.org/wiki/{f['qid']}", "CC0-1.0"
        tags = [t for t in [LABEL.get(cat, "").lower(), state, district, f.get("religion"), f.get("historic"),
                            "hidden gem" if not f.get("wikidata") and cat in ("waterfall", "viewpoint", "lake", "beach", "valley", "mountainPass") else None] if t]
        places.append({"id": pid, "name": name, "region": region, "category": cat,
                       "coord": {"lat": round(f["lat"], 6), "lon": round(f["lon"], 6)},
                       "summary": summary, "photos": [ph] if ph else [], "facts": facts, "tags": tags,
                       "fame": fame_from_sitelinks(sitelinks), "popularity": None, "isClosed": False,
                       "source": source, "source_url": src_url, "source_license": src_lic,
                       **({"wikidata": f["wikidata"]} if f.get("wikidata") else {})})
        stats["with_photo"] += 1 if ph else 0

    places.sort(key=lambda p: (p["region"].split(", ")[-1], p["category"], p["name"]))

    # Audit trail for verify_catalogue.py (not shipped): how regions and photos were assigned,
    # and which OSM features matched one of the curated 490 (their states must agree).
    audit_path = os.path.join(os.path.dirname(a.features), "catalogue_audit.json")
    by_id = {}
    for f in feats:
        key = f"osm-{f['osm']}" if f.get("osm") else f"wd-{f['qid'].lower()}"
        by_id[key] = {"state_match": f.get("state_match", "wikidata-point"), "district_match": f.get("district_match")}
    with open(audit_path, "w", encoding="utf-8") as fa:
        json.dump({"places": {p["id"]: by_id.get(p["id"], {}) for p in places},
                   "seed_matches": [{"osm": m[0].get("osm") or m[0].get("qid"), "osm_name": m[0]["name"],
                                     "osm_state": m[0].get("state"), "seed_id": m[1]["id"], "seed_name": m[1]["name"],
                                     "seed_region": m[1]["region"], "how": m[2]} for m in seed_matches],
                   "merges": merges}, fa, ensure_ascii=False)
    print(f"[build] audit -> {audit_path}")
    os.makedirs(os.path.dirname(a.out), exist_ok=True)
    payload = {"schema": "convoy.discoverPlaces/2", "generated": time.strftime("%Y-%m-%d"),
               "source_extract": a.extract_name,
               "attribution": "Place data © OpenStreetMap contributors (ODbL 1.0); Wikidata (CC0); photos: Wikimedia Commons (licence per photo)",
               "count": len(places), "places": places}
    with open(a.out, "w", encoding="utf-8") as fo:
        json.dump(payload, fo, ensure_ascii=False, separators=(",", ":"))
    size_mb = os.path.getsize(a.out) / 1e6
    print(f"[build] wrote {len(places)} places -> {a.out} ({size_mb:.1f} MB)")

    # ------------------------------------------------------------ report (real numbers from this build)
    by_state = collections.Counter(p["region"].split(", ")[-1] for p in places)
    for p in seed: by_state[p["region"].split(",")[-1].strip()] += 0
    by_cat = collections.Counter(p["category"] for p in places)
    by_src = collections.Counter(p["source"] for p in places)
    districts = {p["region"] for p in places if ", " in p["region"]}
    with open(a.report, "w", encoding="utf-8") as r:
        r.write("# Discover destinations — coverage report\n\n")
        r.write(f"Generated {time.strftime('%Y-%m-%d %H:%M')} from `{a.extract_name or 'local extract'}`. "
                "All numbers below are counted from the files this build wrote.\n\n")
        r.write(f"- Curated places kept unchanged (embedded in the app): **{len(seed)}**\n")
        r.write(f"- New places in `discover_places.json`: **{len(places)}** ({size_mb:.1f} MB)\n")
        r.write(f"- Total the app can show: **{len(seed) + len(places)}**\n")
        r.write(f"- With a free-licence photo: **{stats['with_photo']}** ({100 * stats['with_photo'] // max(1, len(places))}%)\n")
        r.write(f"- Districts with at least one new place: **{len(districts)}**\n\n")
        r.write("## Pipeline counts\n\n| Step | Count |\n|---|--:|\n")
        for k in ["osm_features_read", "wikidata_hill_stations_found", "hill_station_outside_india", "invalid_coordinates_dropped",
                  "dup_same_wikidata", "dup_of_curated_490", "dup_same_name_nearby", "name_from_wikidata_label",
                  "dropped_no_english_name", "with_photo"]:
            r.write(f"| {k.replace('_', ' ')} | {stats.get(k, 0)} |\n")
        r.write("\n## By category\n\n| Category | Places |\n|---|--:|\n")
        for k, v in by_cat.most_common(): r.write(f"| {k} | {v} |\n")
        r.write("\n## By source\n\n| Source | Places |\n|---|--:|\n")
        for k, v in by_src.most_common(): r.write(f"| {k} | {v} |\n")
        r.write("\n## By state / union territory (new places)\n\n| State/UT | Places |\n|---|--:|\n")
        for k, v in sorted(by_state.items(), key=lambda kv: -kv[1]): r.write(f"| {k} | {v} |\n")
    print(f"[build] report -> {a.report}")
    if FAILED_REQUESTS:
        print(f"[build] WARNING: {len(FAILED_REQUESTS)} Wikimedia requests still failed — enrichment incomplete")
    print("[build] stats:", dict(stats))


if __name__ == "__main__":
    main()
