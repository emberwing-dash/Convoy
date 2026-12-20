#!/usr/bin/env python3
"""Give every stop in routes_spec.json real coordinates from Wikidata (CC0).
Search Wikidata for the stop name, keep items whose own coordinates (P625) fall inside the stated state's outline
(admin_boundaries.geojson), and take the one with the most sitelinks. Unresolved stops are reported, never guessed."""
import json, sys, os, urllib.parse
sys.path.insert(0, os.path.dirname(__file__))
import build_catalogue as B
from shapely.geometry import shape, Point
spec_p, admin_p, out_p = sys.argv[1:4]
spec = json.load(open(spec_p))
states = {}
for f in json.load(open(admin_p))["features"]:
    if f["properties"].get("level") == "state" or f["properties"].get("admin_level") in (4, "4"): states[f["properties"]["name"]] = shape(f["geometry"])
names = sorted({s for r in spec["routes"] for s in r["stops"]})
hits = {}
for s in names:
    name, state = s.split("|")
    u = "https://www.wikidata.org/w/api.php?" + urllib.parse.urlencode({"action": "wbsearchentities", "search": name,
        "language": "en", "type": "item", "limit": "15", "format": "json"})
    hits[s] = [x["id"] for x in (B.cached_get(u, "data/osm/cache", sleep=0.3, tries=4) or {}).get("search", [])]
ent = B.wikidata_entities(sorted({q for v in hits.values() for q in v}), "data/osm/cache")
res, bad = {}, []
for s in names:
    name, state = s.split("|"); poly = states.get(state); best = None
    for q in hits[s]:
        e = ent.get(q) or {}
        c = e.get("coord")
        if not c or "Q668" not in (e.get("p17") or []): continue
        if poly is None or not poly.buffer(0.02).contains(Point(c[1], c[0])): continue
        sl = e.get("sitelinks") or 0
        if best is None or sl > best[2]: best = (c[0], c[1], sl, q)
    if best: res[s] = {"lat": best[0], "lon": best[1], "wikidata": best[3]}
    else: bad.append(s)
# Items checked by hand and found wrong (an item for Jammu sits at Srinagar; Kargil's item is ~60 km from the town):
# leave these to the geocoder in build_routes.swift, which checks the state.
for s in ("Jammu|Jammu and Kashmir", "Kargil|Ladakh"): res.pop(s, None)

# Second pass for short or ambiguous names: full-text search limited to items in India (P17 = Q668), exact label,
# and up to ~25 km outside our own state outline (outlines are simplified; some borders are disputed).
retry, bad = bad, []
for s in retry:
    name, state = s.split("|"); poly = states.get(state)
    u = "https://www.wikidata.org/w/api.php?" + urllib.parse.urlencode({"action": "query", "list": "search",
        "srsearch": f"{name} haswbstatement:P17=Q668", "srlimit": "20", "format": "json"})
    qs = [x["title"] for x in ((B.cached_get(u, "data/osm/cache", sleep=0.5, tries=4) or {}).get("query") or {}).get("search", [])]
    ent2 = B.wikidata_entities(qs, "data/osm/cache"); best = None
    for q in qs:
        e = ent2.get(q) or {}; c = e.get("coord")
        if not c or "Q668" not in (e.get("p17") or []): continue
        if (e.get("label") or "").lower() not in (name.lower(), name.lower() + " lake"): continue
        if poly is None or poly.distance(Point(c[1], c[0])) > 0.25: continue
        sl = e.get("sitelinks") or 0
        if best is None or sl > best[2]: best = (c[0], c[1], sl, q)
    if best: res[s] = {"lat": best[0], "lon": best[1], "wikidata": best[3]}
    else: bad.append(s)
# Third pass: Wikidata items checked by hand for stops whose common spelling differs (state check still applies),
# then exact name + state matches in our own OSM extract.
PINS = {"Drass|Ladakh": "Q4167739", "Hunder|Ladakh": "Q24911885", "Karu|Ladakh": "Q104850483",
        "Key Monastery|Himachal Pradesh": "Q1341262"}
pin_ent = B.wikidata_entities([PINS[s] for s in bad if s in PINS], "data/osm/cache")
osm = {}
for line in open(os.path.join(os.path.dirname(admin_p), "osm_destinations.jsonl")):
    d = json.loads(line); osm.setdefault(f"{d.get('name')}|{d.get('state')}", (d["lat"], d["lon"], d.get("osm")))
retry, bad = bad, []
for s in retry:
    poly = states.get(s.split("|")[1]); e = pin_ent.get(PINS.get(s, ""), {}); c = e.get("coord")
    if c and poly is not None and poly.distance(Point(c[1], c[0])) <= 0.25:
        res[s] = {"lat": c[0], "lon": c[1], "wikidata": PINS[s]}
    elif s in osm:
        res[s] = {"lat": osm[s][0], "lon": osm[s][1], "osm": osm[s][2]}
    else: bad.append(s)
json.dump(res, open(out_p, "w"), indent=1)
print(f"{len(res)} of {len(names)} stops placed; unresolved: {bad}")
