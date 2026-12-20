"""Second check on photos found by find_place_photos.py (commons-geosearch matches) before they ship.

Removes a match when:
  * the photo's subject is wildlife, a plant, food or a station platform (the file is near the place but not of it);
  * it rests on ONE name word that is the place's own district/city, a state or big-city name, or an ordinary
    English word (e.g. 'bird', 'victory', 'gallery') — such a word is in many file titles nearby.
Precision over recall: a removed place falls back to satellite imagery in the app.

usage: filter_place_photos.py IN.json OUT.json REPORT.json
"""
import json, re, sys

SUBJECT = re.compile(r"(?i)(babbler|butterfl|buffalo|deer|muntjak|grebe|heron|egret|kingfisher|\bbird|eagle|owl\b|parakeet|"
                     r"plant|flower|tree\b|lychee|orchid|insect|moth\b|beetle|spider|dragonfl|frog|lizard|snake|macaque|"
                     r"langur|monkey|squirrel|mushroom|fung|vadai|food|thali|dosa|platform|railway_station|_station_|"
                     r"selfie|portrait|wedding|pookk?alam|rangoli|kolam|kept_at|exhibit|artefact|artifact|craft|street|road\b|shop|market|bazaar)")
BIG = {"india", "delhi", "mumbai", "bombay", "chennai", "madras", "kolkata", "calcutta", "bengaluru", "bangalore",
       "hyderabad", "assam", "kerala", "goa", "punjab", "bihar", "odisha", "gujarat", "rajasthan", "karnataka",
       "visakhapatnam", "bhopal", "ernakulam", "kochi", "manali", "srinagar", "jammu", "kashmir", "ladakh", "sikkim"}
try:
    ENGLISH = {w.strip().lower() for w in open("/usr/share/dict/words") if w.strip().islower()}
except OSError:
    ENGLISH = set()

def keep(p):
    ph = p["photos"][0]
    title = (ph.get("description_url") or "").rsplit("File:", 1)[-1]
    if SUBJECT.search(title): return False, "subject is not the place"
    name = set(re.findall(r"[a-z]+", p["name"].lower())) - {"of", "the", "and", "a"}
    if name and name <= set(re.findall(r"[a-z]+", title.lower())): return True, ""   # full name in the file title
    hit = re.search(r"'(.*?)'", ph.get("matched_by", "")).group(1).split(", ")
    if len(hit) == 1:
        w = hit[0]
        region = p.get("region", "").lower()
        if w in region or w in BIG: return False, f"only matched the area name '{w}'"
        if w in ENGLISH: return False, f"only matched the common word '{w}'"
    return True, ""

inp, out, rep = sys.argv[1:4]
raw = json.load(open(inp)); removed = []; kept = 0
for p in raw["places"]:
    if p.get("photos") and "commons-geosearch" in str(p["photos"][0].get("matched_by", "")):
        ok, why = keep(p)
        if ok: kept += 1
        else:
            removed.append({"id": p["id"], "name": p["name"], "file": p["photos"][0].get("description_url"), "why": why})
            p["photos"] = []
json.dump(raw, open(out, "w"), ensure_ascii=False, separators=(",", ":"))
json.dump(removed, open(rep, "w"), ensure_ascii=False, indent=1)
print(f"kept {kept} geosearch photos, removed {len(removed)}")
