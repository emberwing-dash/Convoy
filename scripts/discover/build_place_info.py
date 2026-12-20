#!/usr/bin/env python3
"""Pack enrich_places.py output into Convoy/Resources/discover_place_info.json (compact keys, see PlaceInfo.swift).

usage: build_place_info.py <place_info_dir> <discover_places.json> <out.json>
Reads elevation.json / wiki.json / access.json when present, and climate straight from the cache so a partial
run still produces a valid file.
"""
import glob, json, os, sys

d, places_path, out = sys.argv[1:4]
def load(n):
    p = f"{d}/{n}.json"
    return json.load(open(p)) if os.path.exists(p) else {}

ids = {p["id"] for p in json.load(open(places_path))["places"]}
ele, wiki, acc = load("elevation"), load("wiki"), load("access")

climate = load("climate")

places = {}
for pid in ids:
    e = {}
    if pid in ele: e["e"] = ele[pid]
    if pid in wiki:
        w = wiki[pid]; e["w"] = {"t": w["title"], "u": w.get("url"), "l": w["lead"], **({"h": w["history"]} if w.get("history") else {})}
    if pid in acc: e["a"] = acc[pid]
    if e: places[pid] = e

doc = {"schema": 1,
       "sources": {"elevation": "Copernicus GLO-90 DEM via Open-Meteo", "climate": "NASA POWER climatology",
                   "wiki": "English Wikipedia, CC BY-SA 4.0", "access": "OurAirports (public domain); OpenStreetMap (ODbL)"},
       "climate": climate, "places": places}
json.dump(doc, open(out, "w"), ensure_ascii=False, separators=(",", ":"))
print(f"{out}: {len(places)} places ({len(ele)} elevation, {len(wiki)} wiki, {len(acc)} access), {len(climate)} climate cells, "
      f"{os.path.getsize(out) / 1e6:.1f} MB")
