#!/usr/bin/env python3
"""Find a real, freely licensed photo for catalogue places that have none.

For each place without a photo, ask Wikimedia Commons for geotagged files near the place's own coordinates
(radius by kind of place) and keep a file only when:
  * its licence is free (CC0 / CC BY / CC BY-SA / public domain), it is a JPEG/PNG photo, not a map/logo/diagram;
  * its file title contains a distinctive word of the place name (not generic words like "temple" or "lake").
The best file (most name words, then nearest) is stored with credit, licence and links, and
matched_by = "commons-geosearch: …" so it can be audited or removed later. Nothing is invented: places with
no qualifying file keep photos = [] and the app shows a satellite map instead.

Requests are cached (data/osm/cache), so the script can be stopped and re-run; it is serial and rate-limited.
"""
import argparse, json, math, os, re, sys, unicodedata, urllib.parse
sys.path.insert(0, os.path.dirname(__file__))
import build_catalogue as B

GENERIC = set("""temple temples mandir mandi devi devasthanam kovil koil swamy swami sri shri shree church chapel
cathedral basilica mosque masjid dargah gurudwara gurdwara monastery gompa stupa lake lakes beach beaches fort fortress
kota durg falls fall waterfall waterfalls park national wildlife sanctuary reserve tiger forest view viewpoint point
peak hill hills mount mountain pass road ghat river dam reservoir garden gardens museum memorial palace mahal tower gate
statue cave caves island valley point tank pond kund kunda bridge old new main great little small upper lower north
south east west the and with near from india indian state district village town city top house bungalow hall
""".split())
# Kinds of thing. A file whose title names a different kind than the place ("… Park" for a prison, "… bridge" for a
# beach) shows something else nearby and is rejected.
KINDS = set("""temple mandir church chapel cathedral basilica mosque masjid dargah gurudwara gurdwara monastery gompa stupa
lake beach fort palace museum memorial park garden zoo falls waterfall dam reservoir bridge station school college
university hospital hotel resort market road street building office prison jail cave tower gate statue river island
peak pass valley sanctuary tank pond""".split())
WIDE = {"lake": 3000, "nationalPark": 5000, "peak": 3000, "valley": 5000, "waterfall": 1500, "beach": 2000,
        "hillStation": 4000, "hillRoad": 3000, "mountainPass": 2000, "fort": 1000}


def words(s):
    s = unicodedata.normalize("NFKD", s).encode("ascii", "ignore").decode().lower()
    return {w for w in re.findall(r"[a-z]{4,}", s) if w not in GENERIC}


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--in", dest="inp", required=True)
    ap.add_argument("--out", required=True)
    ap.add_argument("--cache", default="data/osm/cache")
    ap.add_argument("--sleep", type=float, default=0.5)
    ap.add_argument("--limit", type=int, default=0)
    a = ap.parse_args()
    raw = json.load(open(a.inp, encoding="utf-8"))
    places = raw["places"]
    todo = [p for p in places if not p.get("photos") and words(p["name"])]
    # Most useful first: well-known places, then scenic kinds; output is written after every chunk.
    SCENIC = {"lake", "waterfall", "beach", "peak", "valley", "viewpoint", "nationalPark", "fort", "hillStation", "temple"}
    todo.sort(key=lambda p: (-(p.get("fame") or 0), p["category"] not in SCENIC))
    if a.limit: todo = todo[:a.limit]
    if os.path.exists(a.out):                                      # resume: keep photos found by an earlier run
        prev = {q["id"]: q.get("photos") for q in json.load(open(a.out, encoding="utf-8"))["places"]}
        for p in todo:
            if prev.get(p["id"]): p["photos"] = prev[p["id"]]
        todo = [p for p in todo if not p.get("photos")]
    print(f"{len(todo)} places without a photo and with a distinctive name", flush=True)
    total_found = 0
    for c0 in range(0, len(todo), 500):
        total_found += run_chunk(todo[c0:c0 + 500], a, c0, len(todo))
        raw["places"] = places
        json.dump(raw, open(a.out, "w", encoding="utf-8"), ensure_ascii=False, separators=(",", ":"))
        print(f"  saved after {min(c0 + 500, len(todo))}/{len(todo)}: {total_found} photos found", flush=True)
    print(f"done: {total_found} photos found -> {a.out}")


def run_chunk(todo, a, offset, total):
    # Phase 1 — one light request per place: geotagged file titles near the point (no licence data yet).
    cands = {}
    for i, p in enumerate(todo):
        nw = words(p["name"]); pk = set(re.findall(r"[a-z]+", p["name"].lower())) & KINDS
        lat, lon = p["coord"]["lat"], p["coord"]["lon"]
        r = WIDE.get(p["category"], 400)
        url = B.COMMONS_API + "?" + urllib.parse.urlencode({
            "action": "query", "list": "geosearch", "gscoord": f"{lat}|{lon}", "gsradius": str(r),
            "gsnamespace": "6", "gslimit": "50", "format": "json", "maxlag": "5"})
        d = B.cached_get(url, a.cache, sleep=a.sleep, tries=4) or {}
        keep = []
        for g in (d.get("query") or {}).get("geosearch", []):
            title = g["title"].replace("File:", "")
            if B.NOT_A_PHOTO.search(title) or not re.search(r"\.(jpe?g|png)$", title, re.I): continue
            hit = nw & words(title)
            if not hit: continue
            tk = set(re.findall(r"[a-z]+", title.lower())) & KINDS
            if tk and pk and not (tk & pk): continue             # names a different kind of thing
            dist = float(g.get("dist", 0))
            if len(hit) == 1 and len(nw) > 1 and dist > r / 2: continue
            keep.append(((len(hit), -dist), title, sorted(hit), dist))
        if keep: cands[p["id"]] = sorted(keep, reverse=True)[:3]
        if (i + 1) % 100 == 0: print(f"  {offset + i + 1}/{total} searched, {len(cands)} with candidates", flush=True)
    # Phase 2 — licence, author and image URL for the candidates, 50 files per request; free licences only.
    info = B.commons_photos([t for c in cands.values() for _, t, _, _ in c], a.cache)
    found = 0
    by_id = {p["id"]: p for p in todo}
    for pid, cs in cands.items():
        for _, title, hit, dist in cs:
            ph = info.get(title)
            if not ph or re.search(r"-nc|-nd|noncommercial|noderiv", ph.get("license", ""), re.I): continue
            by_id[pid]["photos"] = [dict(ph, matched_by=f"commons-geosearch: '{', '.join(hit)}' in file title, {dist:.0f} m away")]
            found += 1; break
    return found

if __name__ == "__main__":
    main()
