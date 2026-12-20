#!/usr/bin/env python3
"""Real, sourced detail for every Discover place. No generated text, no guesses.

Stages (each cached under OUT/cache, so the run can be resumed):
  elevation  Open-Meteo elevation API (Copernicus GLO-90 DEM), 100 points per call.
  climate    NASA POWER monthly climatology (long-term averages, ~0.5 deg grid): max/min temp, rain.
  wiki       English Wikipedia lead + "History" section for places with a Wikidata/Wikipedia link (CC BY-SA 4.0).
  access     Nearest airport with scheduled service (OurAirports, public domain), nearest railway station and
             nearest city/town (OpenStreetMap via Overpass, ODbL). Straight-line distances.

usage: enrich_places.py <discover_places.json> <osm_destinations.jsonl> <out_dir> [stage ...]
"""
import urllib.error, csv, hashlib, io, json, math, os, re, sys, time, urllib.parse, urllib.request
from concurrent.futures import ThreadPoolExecutor

UA = "ConvoyDiscoverBot/1.0 (motorcycle app)"

def http(url, data=None, tries=6, timeout=120):
    last = None
    for i in range(tries):
        try:
            req = urllib.request.Request(url, data=data, headers={"User-Agent": UA})
            with urllib.request.urlopen(req, timeout=timeout) as r:
                return r.read()
        except urllib.error.HTTPError as e:
            last = e
            if e.code == 404: raise
            wait = int(e.headers.get("Retry-After") or 0) or (30 * (i + 1) if e.code == 429 else 4 * (i + 1))
            time.sleep(min(wait, 180))
        except Exception as e:
            last = e; time.sleep(4 * (i + 1))
    raise last

def cached(path, fn):
    if os.path.exists(path):
        return json.load(open(path))
    v = fn()
    tmp = path + ".tmp"; json.dump(v, open(tmp, "w")); os.replace(tmp, path)
    return v

def km(a, b, c, d):
    p = math.pi / 180
    h = math.sin((c - a) * p / 2) ** 2 + math.cos(a * p) * math.cos(c * p) * math.sin((d - b) * p / 2) ** 2
    return 12742 * math.asin(math.sqrt(h))

# ---------------------------------------------------------------- elevation
def stage_elevation(places, cache):
    out = {}
    for i in range(0, len(places), 100):
        chunk = places[i:i + 100]
        key = hashlib.sha1(",".join(p["id"] for p in chunk).encode()).hexdigest()
        path = f"{cache}/ele_{key}.json"
        if os.path.exists(path):                       # Open-Meteo (Copernicus GLO-90), fetched before its daily cap
            ele = json.load(open(path))
        else:                                          # OpenTopoData public API, SRTM 90 m
            def fetch():
                locs = "|".join(f'{p["coord"]["lat"]:.5f},{p["coord"]["lon"]:.5f}' for p in chunk)
                r = json.loads(http("https://api.opentopodata.org/v1/srtm90m?locations=" + urllib.parse.quote(locs, safe=",|")))
                time.sleep(1.2)
                return [x.get("elevation") for x in r["results"]]
            ele = cached(f"{cache}/ele2_{key}.json", fetch)
        for p, e in zip(chunk, ele):
            if e is not None and not (isinstance(e, float) and math.isnan(e)):
                out[p["id"]] = round(e)
        if i % 2000 == 0: print(f"  elevation {i}/{len(places)}", flush=True)
    return out

# ---------------------------------------------------------------- climate
def cell(lat, lon):
    return (round(lat * 2) / 2, round(lon * 2) / 2)

def stage_climate(places, cache):
    """NASA POWER regional climatology, one 5x5 degree box per call; each 0.5 degree cell takes the nearest grid point.
    T2M is the long-term monthly MEAN temperature (T2M_MAX/MIN in this endpoint are monthly extremes)."""
    cells = sorted({cell(p["coord"]["lat"], p["coord"]["lon"]) for p in places})
    M = ["JAN","FEB","MAR","APR","MAY","JUN","JUL","AUG","SEP","OCT","NOV","DEC"]
    days = [31,28.25,31,30,31,30,31,31,30,31,30,31]
    boxes = sorted({(int(la // 5) * 5, int(lo // 5) * 5) for la, lo in cells})
    print(f"  climate: {len(cells)} cells in {len(boxes)} boxes", flush=True)
    grid = []
    for n, (la, lo) in enumerate(boxes):
        def fetch():
            vals = {}
            for par in ("T2M", "PRECTOTCORR"):     # regional endpoint: one parameter per request
                u = ("https://power.larc.nasa.gov/api/temporal/climatology/regional?community=AG"
                     f"&parameters={par}&latitude-min={la}&latitude-max={la + 5}&longitude-min={lo}&longitude-max={lo + 5}&format=JSON")
                for f in json.loads(http(u, timeout=300))["features"]:
                    x, y = f["geometry"]["coordinates"][:2]
                    vals.setdefault((round(y, 3), round(x, 3)), {})[par] = [f["properties"]["parameter"][par][m] for m in M]
                time.sleep(6)
            out = []
            for (y, x), v in vals.items():
                t, r = v.get("T2M"), v.get("PRECTOTCORR")
                if t and r and all(z > -900 for z in t + r):
                    out.append([y, x, [round(z, 1) for z in t], [round(z * d) for z, d in zip(r, days)]])
            return out
        try:
            grid += cached(f"{cache}/climbox_{la}_{lo}.json", fetch)
        except Exception as e:
            print(f"   box {la},{lo} failed: {e}", flush=True)
        print(f"  climate box {n + 1}/{len(boxes)}", flush=True)
    g = Grid([(a, b, t, r) for a, b, t, r in grid], 1.0)
    res = {}
    for la, lo in cells:
        nb = g.nearest(la, lo, 2)
        if nb and nb[0] < 60: res[f"{la},{lo}"] = {"t": nb[1][2], "rain": nb[1][3]}
    return res

# ---------------------------------------------------------------- wikipedia
def enwiki_titles(places, osm, cache):
    """Wikidata QID -> English Wikipedia title (from OSM's wikipedia tag when it is English, else Wikidata sitelinks)."""
    titles, need = {}, []
    for p in places:
        o = osm.get(p.get("source_url", "").rsplit("/", 1)[-1] if False else None)
    by_qid = {}
    for p in places:
        q = p.get("wikidata")
        if q: by_qid.setdefault(q, []).append(p["id"])
    qids = sorted(by_qid)
    for i in range(0, len(qids), 50):
        chunk = qids[i:i + 50]
        key = hashlib.sha1("|".join(chunk).encode()).hexdigest()
        def fetch():
            u = ("https://www.wikidata.org/w/api.php?action=wbgetentities&props=sitelinks&sitefilter=enwiki&format=json&ids="
                 + "|".join(chunk))
            ents = json.loads(http(u)).get("entities", {})
            time.sleep(1)
            return {q: e.get("sitelinks", {}).get("enwiki", {}).get("title") for q, e in ents.items()}
        for q, t in cached(f"{cache}/sitelinks_{key}.json", fetch).items():
            if t:
                for pid in by_qid.get(q, []): titles[pid] = t
    return titles

def clean(t):
    t = re.sub(r"\s+\n", "\n", t)
    t = re.sub(r"\n{2,}", "\n\n", t).strip()
    t = re.sub(r"\(\s*[;,]?\s*\)", "", t)          # empty parens left by stripped pronunciations
    t = re.sub(r" {2,}", " ", t)
    return t

def trim(t, limit):
    if len(t) <= limit: return t
    cut = t[:limit]
    end = max(cut.rfind(". "), cut.rfind(".\n"))
    return (cut[:end + 1] if end > limit * 0.5 else cut.rsplit(" ", 1)[0] + "…").strip()

def split_sections(txt):
    parts = re.split(r"\n(={2,})\s*(.+?)\s*\1\n", "\n" + txt)
    lead, hist = clean(parts[0]), ""
    for i in range(1, len(parts) - 2, 3):
        lvl, head, body = parts[i], parts[i + 1], parts[i + 2]
        if len(lvl) == 2 and re.match(r"(history|historical background|background|legend)\b", head, re.I):
            hist = clean(body); break
    return lead, hist

def stage_wiki(places, titles, cache, out_dir):
    """Leads: 20 articles per request (exintro). History: one full article per request, slowly (Wikimedia rate limits)."""
    uniq = sorted(set(titles.values()))
    leads = {}
    for i in range(0, len(uniq), 20):
        chunk = uniq[i:i + 20]
        key = hashlib.sha1("|".join(chunk).encode()).hexdigest()
        def fetch():
            u = ("https://en.wikipedia.org/w/api.php?action=query&prop=extracts|info&inprop=url&exintro=1&explaintext=1"
                 "&exlimit=20&redirects=1&format=json&titles=" + urllib.parse.quote("|".join(chunk)))
            q = json.loads(http(u))["query"]
            back = {}
            for r in q.get("normalized", []) + q.get("redirects", []): back[r["to"]] = back.get(r["from"], r["from"])
            res = {}
            for pg in q.get("pages", {}).values():
                src = back.get(pg.get("title"), pg.get("title"))
                if pg.get("extract"): res[src] = {"title": pg["title"], "url": pg.get("fullurl"), "lead": pg["extract"]}
            time.sleep(2)
            return res
        try: leads.update(cached(f"{cache}/leads_{key}.json", fetch))
        except Exception as e: print(f"   leads chunk {i} failed: {e}", flush=True)
        if i % 400 == 0: print(f"  wiki leads {i}/{len(uniq)}", flush=True)

    def assemble(hist):
        out = {}
        for pid, t in titles.items():
            L = leads.get(t)
            if not L: continue
            lead = clean(L["lead"])
            if len(lead) < 60: continue
            e = {"title": L["title"], "url": L["url"], "lead": trim(lead, 1100)}
            h = hist.get(t)
            if h and len(h) > 80: e["history"] = trim(h, 900)
            out[pid] = e
        return out
    json.dump(assemble({}), open(f"{out_dir}/wiki.json", "w"), ensure_ascii=False)
    print(f"  wiki leads done: {len(leads)} articles", flush=True)

    # History needs one full article per request and Wikimedia throttles anonymous clients hard, so only the
    # best-known places get it (HISTORY_LIMIT, by fame); every place with an article already has its lead.
    fame = {}
    for p in places:
        t = titles.get(p["id"])
        if t: fame[t] = max(fame.get(t, 0), p.get("fame") or 0)
    order = sorted((t for t in uniq if t in leads), key=lambda t: -fame.get(t, 0))[:int(os.environ.get("HISTORY_LIMIT", "400"))]
    hist = {}
    for n, t in enumerate(order):
        path = f"{cache}/wiki_{hashlib.sha1(t.encode()).hexdigest()}.json"
        fresh = not os.path.exists(path)
        def fetch():
            u = ("https://en.wikipedia.org/w/api.php?action=query&prop=extracts&explaintext=1&exsectionformat=wiki"
                 "&redirects=1&format=json&titles=" + urllib.parse.quote(t))
            pg = next(iter(json.loads(http(u))["query"]["pages"].values()))
            return {"text": pg.get("extract") or ""}
        try:
            r = cached(path, fetch)
            _, h = split_sections(r.get("text", ""))
            if h: hist[t] = h
        except Exception as e:
            print(f"   history {t} failed: {e}", flush=True)
        if fresh: time.sleep(1.5)
        if n % 25 == 0:
            print(f"  wiki history {n}/{len(order)}", flush=True)
            json.dump(assemble(hist), open(f"{out_dir}/wiki.json", "w"), ensure_ascii=False)
    return assemble(hist)

# ---------------------------------------------------------------- access
OVERPASS = ["https://overpass.private.coffee/api/interpreter", "https://overpass.kumi.systems/api/interpreter"]

def overpass(q):
    body = ("data=" + urllib.parse.quote(f"[out:json][timeout:300];area[\"ISO3166-1\"=\"IN\"][admin_level=2]->.in;({q});out center tags;")).encode()
    for ep in OVERPASS:
        try: return json.loads(http(ep, data=body, timeout=400))["elements"]
        except Exception as e: print(f"   overpass {ep}: {e}", flush=True)
    raise RuntimeError("overpass failed")

def overpass_bbox(q):
    body = urllib.parse.urlencode({"data": f"[out:json][timeout:180];({q});out;"}).encode()
    for attempt in range(int(os.environ.get("OVERPASS_TRIES", "30"))):   # mirrors sometimes answer with an HTML error page
        for ep in OVERPASS:
            try: return json.loads(http(ep, data=body, timeout=240, tries=1))["elements"]
            except Exception as e: print(f"   overpass {ep} (try {attempt + 1}): {str(e)[:80]}", flush=True)
        time.sleep(60)
    raise RuntimeError("overpass failed")

def pts(els):
    out = []
    for e in els:
        lat = e.get("lat") or e.get("center", {}).get("lat"); lon = e.get("lon") or e.get("center", {}).get("lon")
        n = e.get("tags", {}).get("name:en") or e.get("tags", {}).get("name")
        if lat and lon and n: out.append((lat, lon, n, e.get("tags", {})))
    return out

class Grid:
    def __init__(self, items, size=1.0):
        self.s, self.g = size, {}
        for it in items: self.g.setdefault((int(it[0] // size), int(it[1] // size)), []).append(it)
    def nearest(self, lat, lon, maxring=8):
        ci, cj = int(lat // self.s), int(lon // self.s); best = None
        for r in range(maxring + 1):
            for i in range(ci - r, ci + r + 1):
                for j in range(cj - r, cj + r + 1):
                    if max(abs(i - ci), abs(j - cj)) != r: continue
                    for it in self.g.get((i, j), []):
                        d = km(lat, lon, it[0], it[1])
                        if best is None or d < best[0]: best = (d, it)
            if best and best[0] < r * self.s * 100: break
        return best

def stage_access(places, cache):
    def airports():
        raw = http("https://davidmegginson.github.io/ourairports-data/airports.csv").decode("utf-8")
        rows = []
        for r in csv.DictReader(io.StringIO(raw)):
            if r["iso_country"] == "IN" and r["scheduled_service"] == "yes" and r["type"] in ("large_airport", "medium_airport", "small_airport"):
                rows.append([float(r["latitude_deg"]), float(r["longitude_deg"]), r["name"], {"iata": r["iata_code"], "city": r["municipality"]}])
        return rows
    ap = cached(f"{cache}/airports.json", airports)
    # Stations and towns: Overpass by 5x5 degree box (a country-wide area query is too heavy for public servers),
    # then kept only if inside an Indian state outline from admin_boundaries.geojson.
    from shapely.geometry import shape, Point
    from shapely.ops import unary_union
    from shapely.prepared import prep
    bounds = os.environ.get("ADMIN_BOUNDARIES")
    india = prep(unary_union([shape(f["geometry"]) for f in json.load(open(bounds))["features"] if f["properties"].get("level") == "state"]))
    boxes = sorted({(int(p["coord"]["lat"] // 5) * 5, int(p["coord"]["lon"] // 5) * 5) for p in places})
    def gather(kind, sel, keep):
        allp = []
        for la, lo in boxes:
            def fetch():
                bb = f"({la - 1},{lo - 1},{la + 6},{lo + 6})"
                els = overpass_bbox(f'{sel}{bb};')
                time.sleep(3)
                return [list(x) for x in pts(els) if keep(x[3])]
            allp += cached(f"{cache}/{kind}_{la}_{lo}.json", fetch)
        seen, out = set(), []
        for x in allp:
            k = (round(x[0], 4), round(x[1], 4))
            if k not in seen and india.contains(Point(x[1], x[0])): seen.add(k); out.append(x)
        return out
    def safe(fn):
        try: return fn()
        except Exception as e: print(f"   skipped: {e}", flush=True); return []
    def geonames():
        # GeoNames India dump (CC BY 4.0): railway stations (RSTN) and towns (admin seats, or 5,000+ people).
        st, tw = [], []
        for line in open(os.environ["GEONAMES"], encoding="utf-8"):
            f = line.rstrip("\n").split("\t")
            la, lo, code, pop = float(f[4]), float(f[5]), f[7], int(f[14] or 0)
            if not india.contains(Point(lo, la)): continue
            name = re.sub(r"\s+(Railroad|Railway)\s+Station$", "", f[2] or f[1])
            if code == "RSTN": st.append([la, lo, name, {}])
            elif f[6] == "P" and (code in ("PPLC", "PPLA", "PPLA2", "PPLA3") or (code in ("PPL", "PPLA4") and pop >= 5000)):
                tw.append([la, lo, name, {"pop": pop}])
        return st, tw
    if os.environ.get("GEONAMES"):
        st, tw = cached(f"{cache}/geonames_access.json", geonames)
    else:
      st = safe(lambda: cached(f"{cache}/stations.json", lambda: gather("stbox", 'node["railway"="station"]["name"]',
                lambda t: t.get("usage") not in ("industrial", "military") and t.get("station") not in ("subway", "monorail", "light_rail"))))
      tw = safe(lambda: cached(f"{cache}/towns.json", lambda: gather("twbox", 'node["place"~"^(city|town)$"]["name"]', lambda t: True)))
    print(f"  access: {len(ap)} airports, {len(st)} stations, {len(tw)} towns", flush=True)
    ga, gs, gt = Grid(ap, 2.0), Grid(st or []), Grid(tw or [])
    out = {}
    for p in places:
        la, lo = p["coord"]["lat"], p["coord"]["lon"]; d = {}
        a = ga.nearest(la, lo, 6)
        if a: d["airport"] = {"name": a[1][2], "iata": a[1][3].get("iata") or None, "km": round(a[0])}
        s = gs.nearest(la, lo, 5)
        if s and s[0] < 250: d["station"] = {"name": s[1][2], "km": round(s[0])}
        t = gt.nearest(la, lo, 4)
        if t and t[0] < 150 and t[0] > 0.3: d["town"] = {"name": t[1][2], "km": round(t[0], 1)}
        if d: out[p["id"]] = d
    return out

# ---------------------------------------------------------------- main
def main():
    places_path, osm_path, out = sys.argv[1:4]
    stages = sys.argv[4:] or ["elevation", "climate", "wiki", "access"]
    cache = f"{out}/cache"; os.makedirs(cache, exist_ok=True)
    places = json.load(open(places_path))["places"]
    osm = {}
    print(f"{len(places)} places; stages {stages}", flush=True)
    for s in stages:
        t0 = time.time()
        if s == "elevation": res = stage_elevation(places, cache)
        elif s == "climate": res = stage_climate(places, cache)
        elif s == "wiki": res = stage_wiki(places, enwiki_titles(places, osm, cache), cache, out)
        elif s == "access": res = stage_access(places, cache)
        else: continue
        json.dump(res, open(f"{out}/{s}.json", "w"), ensure_ascii=False)
        print(f"{s}: {len(res)} entries in {time.time() - t0:.0f}s", flush=True)

if __name__ == "__main__":
    main()
