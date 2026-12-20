#!/usr/bin/env python3
"""
Convoy Discover — evidence-based quality cleanup of a staged catalogue (no PBF read).

    .venv-discover/bin/python scripts/discover/refine_catalogue.py \
        --in data/osm/staging-261213/discover_places.json --stage data/osm/staging-261213 --out-dir data/osm/staging-261213/cleanup

Reuses: the staged catalogue + its audit, the extracted JSONL (raw tags), state/district boundaries,
and the Wikidata/Commons caches. Never touches the 490 embedded places (they are not in the input).
Every decision is logged with its evidence in <out-dir>/cleanup_log.json:
  * drop     — only when the name is a bare type word / 1–2 characters / an office or utility name,
               AND there is no Wikidata/Wikipedia link (a link is evidence the place is notable)
  * merge    — ghat-road segments: identical name, category hillRoad, forming a chain of segment
               midpoints ≤ 3 km apart (≤ 1 km for the bare name "Ghat Road"); the representative keeps
               its id/source and lists the merged OSM ids
  * reclass  — Wikidata P31 type, or OSM religion/historic tags, or an unambiguous name keyword
  * rename   — Wikidata English label for linked places (OSM name kept as "Local name")
  * add      — well-known places (Wikidata, ≥ 20 sitelinks, typed) missing from the catalogue
  * photo    — removed when the file is a montage/collage/screenshot/map/logo/diagram/non-photo
"""
import argparse, collections, json, math, os, re, sys, unicodedata, urllib.parse
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import build_catalogue as B
from shapely.geometry import Point, shape
from shapely.strtree import STRtree

TYPE_WORDS = {"pass", "mountainpass", "saddle", "col", "ground", "playground", "waterfall", "waterfalls", "falls",
              "beach", "lake", "dam", "peak", "valley", "temple", "fort", "museum", "park", "garden", "aquarium",
              "zoo", "viewpoint", "attraction", "monument", "ruins", "statue", "tower", "pond", "tank", "island",
              "mandir", "masjid", "church", "mosque", "gurudwara", "point", "religious", "religiousbuilding",
              "placeofworship", "hindutemple", "shrine", "dargah", "pool", "maingate", "gate", "entrance"}
NOT_DESTINATION = re.compile(r"\b(secretariat|telephone exchange|exchange|office|bank|atm|school|college|university|"
                             r"hospital|police|court|collectorate|municipal|panchayat|bus stand|bus stop|railway station|"
                             r"petrol|fuel|toilet|parking|gate no|sector|block [a-z0-9]|apartments?|residency|mall|"
                             r"showroom|store|shop|pvt|ltd)\b", re.I)
PASS_WORD = re.compile(r"(\bla\b|pass\b|\bgali\b|ghat\b|\bjot\b|\btop\b|\bdhar\b|kanda\b|dhura\b|khal\b|\bcol\b|\bdarra\b|\bjoth?\b)", re.I)
# Wikidata P31 → Convoy category (direct instance-of only)
P31_CAT = {"Q34038": "waterfall", "Q23397": "lake", "Q131681": "lake", "Q40080": "beach", "Q133056": "mountainPass",
           "Q46169": "nationalPark", "Q8502": "peak", "Q39816": "valley", "Q1785071": "fort", "Q57821": "fort",
           "Q23413": "fort", "Q842402": "temple", "Q44539": "temple", "Q16970": "temple", "Q32815": "temple",
           "Q16560": "historical", "Q839954": "historical", "Q4989906": "historical", "Q2393184": "hillStation"}
NAME_CAT = [(re.compile(r"\b(waterfalls?|falls)\b", re.I), "waterfall"), (re.compile(r"\bbeach\b", re.I), "beach"),
            (re.compile(r"\b(fort|qila|quila|kota|killa|durg)\b", re.I), "fort"),
            (re.compile(r"\b(view ?point|sunset point|sunrise point)\b", re.I), "viewpoint")]
NOT_PHOTO = re.compile(r"(montage|collage|screenshot|screen shot|qimg|composite|infographic|banner|poster|\bicon\b|"
                       r"\bmap\b|map\.|locator|location map|\blogo\b|\bflag\b|\bseal\b|emblem|diagram|plan of|layout)", re.I)
LANDMARK_TYPES = {"Q842402": "temple", "Q1785071": "fort", "Q34038": "waterfall", "Q23397": "lake", "Q46169": "nationalPark",
                  "Q40080": "beach", "Q133056": "mountainPass", "Q2393184": "hillStation", "Q57821": "fort"}


import difflib
NON_PLACE = {"Q5": "human", "Q4167410": "disambiguation page", "Q13406463": "Wikimedia list", "Q11424": "film",
             "Q7725634": "literary work", "Q482994": "album", "Q15632617": "fictional human",
             "Q979507": "Hindu deity", "Q477544": "religious movement", "Q15642541": "territorial entity"}
# Wikidata types that cannot be the same thing as a Discover destination (wrong OSM link).
WRONG_TYPES = {"Q654772": "hostel", "Q27686": "hotel", "Q4830453": "business", "Q783794": "company", "Q3914": "school", "Q3918": "university",
               "Q1187811": "college", "Q16917": "hospital", "Q486972": "human settlement", "Q515": "city", "Q532": "village",
               "Q3957": "town", "Q1549591": "big city", "Q15284": "municipality", "Q1093829": "city (US)",
               "Q5119": "capital", "Q1637706": "city with millions", "Q2514025": "posyandu", "Q13626398": "village (India)",
               "Q1144812": "district", "Q1149652": "district of India", "Q15201886": "tehsil", "Q12057": "post office"}
KEEP_WORDS = re.compile(r"\b(museum|gallery|zoo|palace|memorial|temple|fort|mandir|church|mosque|masjid|dargah|tomb)\b", re.I)
ABBR = [(re.compile(r"\bWLS\b", re.I), "Wildlife Sanctuary"), (re.compile(r"\bNP\b"), "National Park")]


def same_name(a, b):
    """True when two names plainly refer to the same thing (spelling variant, abbreviation, extra words)."""
    for rx, full in ABBR: a = rx.sub(full, a); b = rx.sub(full, b)
    fa, fb = B.full_norm(a), B.full_norm(b)
    if not fa or not fb: return False
    if fa in fb or fb in fa: return True
    wa, wb = words(a), words(b)
    if wa and wb and len(wa & wb) / len(wa) >= 0.5 and len(wa & wb) / len(wb) >= 0.5: return True
    return difflib.SequenceMatcher(None, fa, fb).ratio() >= 0.75


def fn_of(ph): return urllib.parse.unquote(ph.get("description_url", "").rsplit("File:", 1)[-1]).replace("_", " ")


def words(s): return {w for w in re.findall(r"[a-z]{4,}", unicodedata.normalize("NFKD", s).encode("ascii", "ignore").decode().lower())}


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--in", dest="inp", default="data/osm/staging-261213/discover_places.json")
    ap.add_argument("--stage", default="data/osm/staging-261213")
    ap.add_argument("--out-dir", default="data/osm/staging-261213/cleanup")
    ap.add_argument("--cache", default="data/osm/cache")
    a = ap.parse_args()
    os.makedirs(a.out_dir, exist_ok=True)
    raw = json.load(open(a.inp, encoding="utf-8"))
    places = raw["places"]
    feats = {f"osm-{f['osm']}": f for f in map(json.loads, open(os.path.join(a.stage, "osm_destinations.jsonl"), encoding="utf-8"))}
    seed = B.load_seed("Convoy/Services/Discover/DiscoverSeed.swift")
    seed_q = {p["id"][3:].upper() for p in seed if re.fullmatch(r"in-q\d+", p["id"])}
    log = collections.defaultdict(list)
    before = len(places)

    # Wikidata types/labels (cached from the 12:33 build; same batches → no new requests for those)
    wd = B.wikidata_entities([p.get("wikidata") for p in places], a.cache)

    # 1. rename linked places to their Wikidata English label (keeps OSM name as "Local name")
    for p in places:
        w = wd.get(p.get("wikidata") or "", {})
        lab = w.get("label")
        bad = [NON_PLACE[t] for t in w.get("p31", []) if t in NON_PLACE]
        if bad:                                     # OSM links this place to a person/list/…: drop Wikidata-derived data
            if p["photos"] and (p["photos"][0].get("matched_by") or "").startswith("wikidata"): p["photos"] = []
            log["bad_wikidata_link"].append({"id": p["id"], "name": p["name"], "wikidata": p.get("wikidata"),
                                             "wikidata_label": lab, "wikidata_type": bad[0]})
            p["fame"] = None
            p["summary"] = f"{B.LABEL.get(p['category'], 'Place')} in {p['region']}."
            p.pop("wikidata", None)
            continue
        # Does the linked Wikidata item describe THIS place? Its own coordinates must be near, and its type must not
        # be something else entirely (a hotel, a town, a school…). Otherwise the link (and all it brought) goes.
        why = None
        wt = [WRONG_TYPES[t] for t in w.get("p31", []) if t in WRONG_TYPES]
        if wt and p["category"] != "hillStation": why = f"Wikidata item is a {wt[0]}"
        elif w.get("coord"):
            area = (feats.get(p["id"]) or {}).get("area_km2") or 0
            lim = min(15.0, 1.5 + math.sqrt(area)) if area else 1.5
            if p["category"] in ("nationalPark", "lake", "valley", "hillRoad", "peak", "mountainPass"): lim = max(lim, 5.0)
            if lab and (same_name(p["name"], lab) or B.full_norm(p["name"]) == B.full_norm(lab)):   # names agree: pin may be coarse
                lim = max(lim, 30.0 if p["category"] in ("nationalPark", "lake", "valley", "hillRoad") else 10.0)
            dk = B.km(p["coord"]["lat"], p["coord"]["lon"], w["coord"][0], w["coord"][1])
            if dk > lim: why = f"Wikidata item is {dk:.1f} km away (limit {lim:.1f} km)"
        if why:
            if p["photos"] and (p["photos"][0].get("matched_by") or "").startswith("wikidata"): p["photos"] = []
            log["wrong_link_stripped"].append({"id": p["id"], "name": p["name"], "wikidata": p.get("wikidata"),
                                               "wikidata_label": lab, "reason": why})
            p["fame"] = None
            p["summary"] = f"{B.LABEL.get(p['category'], 'Place')} in {p['region']}."
            p.pop("wikidata", None)
            continue
        if lab and B.LATIN.match(lab) and B.full_norm(p["name"]) in TYPE_WORDS and B.full_norm(lab) not in TYPE_WORDS:
            p["facts"].append({"label": "Local name", "value": p["name"]})       # OSM name is only a type word
            log["rename"].append({"id": p["id"], "from": p["name"], "to": lab, "evidence": f"OSM name is a type word; wikidata:{p['wikidata']} label"})
            p["name"] = lab
            continue
        if lab and B.LATIN.match(lab) and B.full_norm(lab) != B.full_norm(p["name"]) and not re.fullmatch(r"Q\d+", lab) \
                and not same_name(p["name"], lab):
            log["name_review"].append({"id": p["id"], "osm_name": p["name"], "wikidata_label": lab, "wikidata": p.get("wikidata")})
            p["facts"].append({"label": "Also known as", "value": lab})
            continue
        expanded = any(rx.search(p["name"]) for rx, _ in ABBR)
        contains = B.full_norm(p["name"]) in B.full_norm(lab)
        if lab and B.LATIN.match(lab) and B.full_norm(lab) != B.full_norm(p["name"]) and not (expanded or contains):
            p["facts"].append({"label": "Also known as", "value": lab})   # a spelling variant: keep the signposted name
            log["also_known_as"].append({"id": p["id"], "name": p["name"], "wikidata_label": lab})
            continue
        if lab and B.LATIN.match(lab) and B.full_norm(lab) != B.full_norm(p["name"]) and not re.fullmatch(r"Q\d+", lab):
            if not any(f["label"] == "Local name" for f in p["facts"]):
                p["facts"].append({"label": "Local name", "value": p["name"]})
            log["rename"].append({"id": p["id"], "from": p["name"], "to": lab, "evidence": f"wikidata:{p['wikidata']} label"})
            p["name"] = lab

    audit0 = json.load(open(os.path.join(a.stage, "catalogue_audit.json"), encoding="utf-8"))["places"]
    _adm = json.load(open(os.path.join(a.stage, "admin_boundaries.geojson"), encoding="utf-8"))["features"]
    st_all = [shape(f["geometry"]) for f in _adm if f["properties"]["level"] == "state"]
    st_all_t = STRtree(st_all)
    BORDER_EXEMPT = {"Andaman and Nicobar Islands", "Lakshadweep", "Arunachal Pradesh"}

    # 2. drop bare type words, 1–2 character names, and office/utility names — only without a Wikidata link
    keep = []
    for p in places:
        w = wd.get(p.get("wikidata") or "", {})
        # Across a land border: snapped (not inside any state outline), > 1 km outside, not an island UT or the
        # rebuilt Arunachal outline, not marine/beach, and Wikidata does not list India as a country.
        if audit0.get(p["id"], {}).get("state_match") == "nearest" and p["region"].split(", ")[-1] not in BORDER_EXEMPT \
                and p["category"] != "beach" and "marine" not in p["name"].lower() and "Q668" not in (w.get("p17") or []):
            pt = Point(p["coord"]["lon"], p["coord"]["lat"])
            out_km = st_all[int(st_all_t.nearest(pt))].distance(pt) * 111.32 * math.cos(math.radians(p["coord"]["lat"]))
            if out_km > 1.0:
                log["drop"].append({"id": p["id"], "name": p["name"], "category": p["category"], "region": p["region"],
                                    "reason": f"outside India: {out_km:.1f} km beyond the {p['region'].split(', ')[-1]} outline (land border)"})
                continue
        concept = B.full_norm(w.get("label") or "") in TYPE_WORDS   # linked to a general concept, e.g. "mosque"
        linked = (bool(p.get("wikidata")) and not concept) or bool((feats.get(p["id"]) or {}).get("wikipedia"))
        fn = B.full_norm(p["name"])
        reason = None
        if not linked:
            if fn in TYPE_WORDS: reason = "name is only a type word"
            elif len(fn) <= 2: reason = "name has 1–2 characters"
            elif p["category"] in ("attraction", "historical") and NOT_DESTINATION.search(p["name"]) \
                    and not KEEP_WORDS.search(p["name"]): reason = "office/utility name"
        if reason:
            log["drop"].append({"id": p["id"], "name": p["name"], "category": p["category"], "region": p["region"], "reason": reason}); continue
        keep.append(p)
    places = keep

    # 3. reclassify: Wikidata P31, then OSM religion/historic, then unambiguous name keywords (attraction only)
    for p in places:
        old, new, ev = p["category"], None, None
        types = wd.get(p.get("wikidata") or "", {}).get("p31", [])
        hits = [P31_CAT[t] for t in types if t in P31_CAT]
        if hits and old in ("attraction", "historical", "mountainPass") and hits[0] != old:
            new, ev = hits[0], f"wikidata P31 {', '.join(t for t in types if t in P31_CAT)}"
        elif old == "attraction":
            f = feats.get(p["id"]) or {}
            if f.get("religion"): new, ev = "temple", f"osm religion={f['religion']}"
            elif f.get("historic"): new, ev = ("fort" if f["historic"] in ("fort", "castle") else "historical"), f"osm historic={f['historic']}"
            else:
                for rx, cat in NAME_CAT:
                    if rx.search(p["name"]): new, ev = cat, f"name contains '{rx.search(p['name']).group(0)}'"; break
        if new and new != old:
            p["category"] = new
            p["tags"] = [t for t in p["tags"] if t != B.LABEL.get(old, "").lower()] + [B.LABEL.get(new, new).lower()]
            log["reclass"].append({"id": p["id"], "name": p["name"], "from": old, "to": new, "evidence": ev})

    # 4. mountain passes: keep, but flag those without evidence of being a pass (no Wikidata pass type, no pass word)
    for p in places:
        if p["category"] == "mountainPass":
            types = wd.get(p.get("wikidata") or "", {}).get("p31", [])
            if "Q133056" not in types and not PASS_WORD.search(p["name"]):
                log["pass_unverified"].append({"id": p["id"], "name": p["name"], "region": p["region"]})

    # 5. ghat-road segments → one place per physical road (chain of segment midpoints)
    roads = collections.defaultdict(list)
    for p in places:
        if p["category"] == "hillRoad": roads[B.full_norm(p["name"])].append(p)
    drop_ids = set()
    for nn, group in roads.items():
        link = 1.0 if nn in ("ghatroad", "ghatsection") else 3.0
        comp, seen = [], set()
        for g in group:                                       # single-linkage chains
            if g["id"] in seen: continue
            stack, chain = [g], []
            seen.add(g["id"])
            while stack:
                x = stack.pop(); chain.append(x)
                for y in group:
                    if y["id"] not in seen and B.km(x["coord"]["lat"], x["coord"]["lon"], y["coord"]["lat"], y["coord"]["lon"]) <= link:
                        seen.add(y["id"]); stack.append(y)
            comp.append(chain)
        for chain in comp:
            if len(chain) < 2: continue
            clat = sum(c["coord"]["lat"] for c in chain) / len(chain); clon = sum(c["coord"]["lon"] for c in chain) / len(chain)
            rep = min(chain, key=lambda c: B.km(c["coord"]["lat"], c["coord"]["lon"], clat, clon))
            others = [c["id"] for c in chain if c is not rep]
            rep["merged_segments"] = others
            span = max(B.km(c["coord"]["lat"], c["coord"]["lon"], d["coord"]["lat"], d["coord"]["lon"]) for c in chain for d in chain)
            log["merge_road"].append({"kept": rep["id"], "name": rep["name"], "segments": len(chain), "merged": others,
                                      "span_km": round(span, 2), "link_km": link})
            drop_ids.update(others)
    places = [p for p in places if p["id"] not in drop_ids]

    # 6. photos: remove non-photographs; build the mismatch review list
    for p in places:
        if p["photos"]:
            f = fn_of(p["photos"][0])
            if NOT_PHOTO.search(f) or (f.lower().endswith(".png") and not (words(p["name"]) & words(f))):
                log["photo_removed"].append({"id": p["id"], "name": p["name"], "file": f, "reason": "png without name match" if f.lower().endswith(".png") and not NOT_PHOTO.search(f) else "non-photo filename"})
                p["photos"] = []

    # 7. missing well-known places (Wikidata, ≥ 20 sitelinks, a typed destination, in India)
    have_q = {p.get("wikidata") for p in places} | seed_q
    adm = json.load(open(os.path.join(a.stage, "admin_boundaries.geojson"), encoding="utf-8"))["features"]
    st = [(f["properties"]["name"], shape(f["geometry"])) for f in adm if f["properties"]["level"] == "state"]
    di = [(f["properties"]["name"], shape(f["geometry"])) for f in adm if f["properties"]["level"] == "district"]
    st_t, di_t = STRtree([g for _, g in st]), STRtree([g for _, g in di])
    def locate(lat, lon):
        pt = Point(lon, lat)
        def one(t, items, tol):
            h = t.query(pt, predicate="intersects")
            if len(h): return items[int(h[0])][0]
            i = t.nearest(pt); return items[int(i)][0] if i is not None and items[int(i)][1].distance(pt) <= tol else None
        return one(st_t, st, 0.1), one(di_t, di, 0.05)
    q = """SELECT ?item ?itemLabel ?type ?coord ?sl ?image ?desc WHERE {
      VALUES ?type { %s } ?item wdt:P31 ?type ; wdt:P17 wd:Q668 ; wdt:P625 ?coord ; wikibase:sitelinks ?sl .
      FILTER(?sl >= 20) OPTIONAL { ?item wdt:P18 ?image } OPTIONAL { ?item schema:description ?desc FILTER(LANG(?desc)="en") }
      SERVICE wikibase:label { bd:serviceParam wikibase:language "en". } }""" % " ".join("wd:" + t for t in LANDMARK_TYPES)
    d = B.cached_get(B.SPARQL + "?" + urllib.parse.urlencode({"query": q, "format": "json"}), a.cache, sleep=2)
    cands = {}
    for b in ((d or {}).get("results") or {}).get("bindings", []):
        qid = b["item"]["value"].rsplit("/", 1)[-1]
        m = re.match(r"Point\(([-\d.]+) ([-\d.]+)\)", b["coord"]["value"])
        if not m or qid in have_q or qid in cands: continue
        name = b["itemLabel"]["value"]
        if re.fullmatch(r"Q\d+", name) or not B.LATIN.match(name): continue
        lat, lon = float(m.group(2)), float(m.group(1))
        cat0 = LANDMARK_TYPES[b["type"]["value"].rsplit("/", 1)[-1]]
        if any(B.same_place(name, cat0, None, p["name"], p["category"], None, B.km(lat, lon, p["coord"]["lat"], p["coord"]["lon"]))
               or (same_name(name, p["name"]) and B.km(lat, lon, p["coord"]["lat"], p["coord"]["lon"]) < 3) for p in places + seed):
            continue
        cands[qid] = (name, lat, lon, LANDMARK_TYPES[b["type"]["value"].rsplit("/", 1)[-1]], int(b["sl"]["value"]),
                      b.get("image", {}).get("value", "").rsplit("/", 1)[-1] or None, b.get("desc", {}).get("value"))
    photos = B.commons_photos([urllib.parse.unquote(c[5]) for c in cands.values() if c[5]], a.cache)
    for qid, (name, lat, lon, cat, sl, img, desc) in cands.items():
        s_name, d_name = locate(lat, lon)
        if not s_name: continue
        region = f"{d_name}, {s_name}" if d_name and d_name != s_name else s_name
        ph = photos.get(urllib.parse.unquote(img).replace("_", " ")) if img else None
        if ph and NOT_PHOTO.search(urllib.parse.unquote(img)): ph = None
        places.append({"id": f"wd-{qid.lower()}", "name": name, "region": region, "category": cat,
                       "coord": {"lat": round(lat, 6), "lon": round(lon, 6)},
                       "summary": (desc[0].upper() + desc[1:]) if desc else f"{B.LABEL.get(cat, 'Place')} in {region}.",
                       "photos": [{**ph, "matched_by": f"wikidata:P18:{qid}"}] if ph else [], "facts": [],
                       "tags": [B.LABEL.get(cat, "").lower(), s_name] + ([d_name] if d_name else []),
                       "fame": B.fame_from_sitelinks(sl), "popularity": None, "isClosed": False, "source": "wikidata",
                       "source_url": f"https://www.wikidata.org/wiki/{qid}", "source_license": "CC0-1.0", "wikidata": qid})
        log["add"].append({"id": f"wd-{qid.lower()}", "name": name, "category": cat, "region": region, "sitelinks": sl,
                           "evidence": "wikidata typed destination, ≥20 sitelinks, not in catalogue"})

    # 8. second copies of a curated place: a bundled record within 2.5 km whose distinctive name words are all in the
    #    curated name (or its region), ignoring generic words such as Pass/La/Falls/Beach/View Point. Category may
    #    differ (curated passes are hillRoad, OSM has mountainPass/viewpoint). A hill-station town keeps its separate
    #    lakes/viewpoints/temples, and a peak is kept apart from the park named after it. Names with no letters go too.
    GENERIC = {"pass", "la", "col", "falls", "fall", "waterfall", "waterfalls", "beach", "viewpoint", "view", "point",
               "the", "of", "and", "park", "road", "highest", "center", "centre", "big", "m",
               "lake", "tso", "tal", "taal", "sar", "jheel"}          # lake words (Pangong Lake = Pangong Tso)
    BIG = {"lake", "nationalPark", "valley"}                           # large areas: OSM may hold several points
    def toks(n): return [t for t in re.findall(r"[a-z]+", unicodedata.normalize("NFKD", re.sub(r"\(.*?\)", " ", n)).encode("ascii", "ignore").decode().lower())]
    def core(n): return {t for t in toks(n) if t not in GENERIC}
    def compact(n): return "".join(t for t in toks(n) if t not in GENERIC - {"la"})
    keep = []
    for p in places:
        if not re.search(r"[A-Za-z\u0900-\u0DFF]", p["name"]):
            log["drop"].append({"id": p["id"], "name": p["name"], "category": p["category"], "region": p["region"],
                                "reason": "name has no letters"}); continue
        pc = core(p["name"]); dup = None
        for e in seed:
            lim = 30 if e["category"] in BIG and p["category"] in BIG | {"attraction", "viewpoint"} else 2.5
            if B.km(p["coord"]["lat"], p["coord"]["lon"], e["coord"]["lat"], e["coord"]["lon"]) > lim: continue
            if e["category"] == "hillStation" and p["category"] != "hillStation": continue
            if p["category"] == "peak" and e["category"] != "peak": continue
            if p["category"] == "waterfall" and e["category"] != "waterfall" \
                    and not {"falls", "fall", "waterfall", "waterfalls"} & set(toks(e["name"])): continue   # a fall near a pass/ghat
            ec = core(e["name"]) | {t for t in toks(e["region"])}
            if (pc and pc <= ec) or compact(p["name"]) == compact(e["name"]):
                dup = e; break
        if dup:
            log["drop"].append({"id": p["id"], "name": p["name"], "category": p["category"], "region": p["region"],
                                "reason": f"second copy of curated place {dup['id']} ({dup['name']})"}); continue
        keep.append(p)
    places = keep

    # write catalogue, audit (12:33 audit + new ids), and the log
    places.sort(key=lambda p: (p["region"].split(", ")[-1], p["category"], p["name"]))
    raw.update({"places": places, "count": len(places), "schema": "convoy.discoverPlaces/2",
                "cleanup": "refine_catalogue.py (see cleanup_log.json)"})
    json.dump(raw, open(os.path.join(a.out_dir, "discover_places.json"), "w", encoding="utf-8"), ensure_ascii=False, separators=(",", ":"))
    audit = json.load(open(os.path.join(a.stage, "catalogue_audit.json"), encoding="utf-8"))
    for e in log["add"]: audit["places"][e["id"]] = {"state_match": "wikidata-point", "district_match": None}
    audit["places"] = {k: v for k, v in audit["places"].items() if k in {p["id"] for p in places}}
    json.dump(audit, open(os.path.join(a.out_dir, "catalogue_audit.json"), "w", encoding="utf-8"), ensure_ascii=False)
    json.dump(log, open(os.path.join(a.out_dir, "cleanup_log.json"), "w", encoding="utf-8"), ensure_ascii=False, indent=1)

    # photo mismatch review list (all retained photos whose filename shares no word with the place name)
    import csv
    with open(os.path.join(a.out_dir, "PHOTO_REVIEW.csv"), "w", encoding="utf-8", newline="") as fo:
        w = csv.writer(fo); w.writerow(["id", "name", "region", "category", "file", "author", "licence", "matched_by", "url"])
        n = 0
        for p in places:
            if p["photos"] and not (words(p["name"]) & words(fn_of(p["photos"][0]))):
                x = p["photos"][0]; n += 1
                w.writerow([p["id"], p["name"], p["region"], p["category"], fn_of(x), x["credit"], x["license"], x.get("matched_by"), x["url"]])
    print(f"[refine] {before} -> {len(places)} places | " + " | ".join(f"{k}: {len(v)}" for k, v in log.items())
          + f" | photo review rows: {n}")


if __name__ == "__main__":
    main()
