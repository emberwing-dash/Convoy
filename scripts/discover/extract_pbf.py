#!/usr/bin/env python3
"""
Convoy Discover — Tier B extraction from the Geofabrik India OSM extract (local, no Overpass).

    .venv-discover/bin/python scripts/discover/extract_pbf.py \
        --pbf data/osm/india-latest.osm.pbf --out data/osm/osm_destinations.jsonl

What it does (single PyOsmium pass with node locations + area assembly):
  * Reads Indian state (admin_level 4) and district (admin_level 5) boundaries from the same file.
  * Picks named, destination-worthy features from nodes, open ways and areas (closed ways +
    multipolygon relations) using conservative tag rules (see `classify`). Everyday services are
    deliberately NOT extracted — those are fetched dynamically near the rider (Tier A).
  * Gives each feature one point: the node itself, the middle of a line, or a point guaranteed to
    lie inside an area (shapely representative_point).
  * Assigns state + district by point-in-polygon. Features outside the 36 Indian states/UTs are dropped.
  * Writes one JSON object per line (raw, before dedup/enrichment). build_catalogue.py does the rest.

Data © OpenStreetMap contributors, ODbL 1.0.
"""
import argparse, json, math, os, re, sys, time
import osmium
from shapely import wkb as swkb
from shapely.geometry import Point
from shapely.strtree import STRtree

# The 36 states and union territories, as OSM names them (name:en preferred), mapped to display names.
INDIA_STATES = {
    "Andhra Pradesh": "Andhra Pradesh", "Arunachal Pradesh": "Arunachal Pradesh", "Assam": "Assam",
    "Bihar": "Bihar", "Chhattisgarh": "Chhattisgarh", "Goa": "Goa", "Gujarat": "Gujarat",
    "Haryana": "Haryana", "Himachal Pradesh": "Himachal Pradesh", "Jharkhand": "Jharkhand",
    "Karnataka": "Karnataka", "Kerala": "Kerala", "Madhya Pradesh": "Madhya Pradesh",
    "Maharashtra": "Maharashtra", "Manipur": "Manipur", "Meghalaya": "Meghalaya", "Mizoram": "Mizoram",
    "Nagaland": "Nagaland", "Odisha": "Odisha", "Punjab": "Punjab", "Rajasthan": "Rajasthan",
    "Sikkim": "Sikkim", "Tamil Nadu": "Tamil Nadu", "Telangana": "Telangana", "Tripura": "Tripura",
    "Uttar Pradesh": "Uttar Pradesh", "Uttarakhand": "Uttarakhand", "West Bengal": "West Bengal",
    "Andaman and Nicobar Islands": "Andaman and Nicobar Islands", "Chandigarh": "Chandigarh",
    "Dadra and Nagar Haveli and Daman and Diu": "Dadra and Nagar Haveli and Daman and Diu",
    "Delhi": "Delhi", "National Capital Territory of Delhi": "Delhi", "Jammu and Kashmir": "Jammu and Kashmir",
    "Ladakh": "Ladakh", "Lakshadweep": "Lakshadweep", "Puducherry": "Puducherry",
}

LATIN = re.compile(r"^[\x00-\x7FÀ-ɏ'’.,()&\- ]+$")
GHAT_ROAD = re.compile(r"\bghat\b.*\b(road|section|rd)\b|\bghat road\b|\bghats? section\b", re.I)
ROAD_HW = {"motorway", "trunk", "primary", "secondary", "tertiary", "unclassified"}


def display_name(t):
    """English/Latin name when OSM has one; otherwise the local name (never invented)."""
    en = t.get("name:en")
    name = t.get("name")
    if en: return en.strip(), (name.strip() if name and name != en else None)
    if name: return name.strip(), None
    return None, None


def has_wiki(t):
    return bool(t.get("wikidata") or t.get("wikipedia"))


def num(v):
    try: return float(str(v).split()[0].replace(",", ""))
    except Exception: return None


def classify(t, kind, area_km2=None):
    """Return a Convoy PlaceCategory raw value, or None. Conservative: noise is worse than gaps."""
    g = t.get
    wiki = has_wiki(t)
    if g("waterway") == "waterfall" or g("natural") == "waterfall": return "waterfall"
    if g("mountain_pass") == "yes" or g("natural") == "saddle": return "mountainPass"
    if g("tourism") == "viewpoint": return "viewpoint"
    if g("natural") == "beach": return "beach"
    if g("natural") == "valley": return "valley"
    # Peaks only when notable (Wikidata/Wikipedia): height alone floods the list with unreachable summits.
    if g("natural") == "peak": return "peak" if wiki else None
    if g("boundary") == "national_park" or (g("boundary") == "protected_area" and g("protect_class") in ("1", "1a", "1b", "2", "4")) \
            or g("leisure") == "nature_reserve":
        return "nationalPark"
    if g("natural") == "water" and g("water") in ("lake", "reservoir", "lagoon", "oxbow"):
        if wiki or (area_km2 is not None and area_km2 >= 1.0): return "lake"
        return None
    hist = g("historic")
    if hist in ("fort", "castle"): return "fort"
    if hist in ("monument", "archaeological_site", "palace", "city_gate", "citywalls", "stepwell", "temple"):
        return "historical"
    if hist in ("memorial", "ruins", "tomb", "building", "manor") and wiki: return "historical"
    if g("heritage") and (hist or wiki): return "historical"
    if g("amenity") == "place_of_worship":
        if wiki or g("tourism") == "attraction" or g("heritage") or hist: return "temple"
        return None
    tour = g("tourism")
    if tour in ("attraction", "museum", "theme_park", "zoo", "aquarium"): return "attraction"
    if tour == "gallery" and wiki: return "attraction"
    if kind == "way" and g("highway") in ROAD_HW:
        n = (g("name:en") or g("name") or "")
        if GHAT_ROAD.search(n): return "hillRoad"
    return None


# ---------------------------------------------------------------- Tier A: everyday services
# These go to the BACKEND table (discover_services), never into the app bundle.
SERVICE_LABEL = {"fuel": "Fuel station", "charging": "EV charging", "atm": "ATM", "parking": "Parking",
                 "toilet": "Public toilet", "police": "Police station"}
SERVICE_REQUIRES_NAME = {"restaurant", "cafe", "dhaba", "service", "motoShop", "hospital", "pharmacy", "hotel"}


def classify_service(t):
    am, sh, tu = t.get("amenity"), t.get("shop"), t.get("tourism")
    name = t.get("name:en") or t.get("name") or ""
    low = name.lower()
    if am == "fuel": return "fuel"
    if am == "charging_station": return "charging"
    if am in ("restaurant", "fast_food", "food_court"):
        return "dhaba" if ("dhaba" in low or "dhaba" in (t.get("cuisine") or "").lower()) else "restaurant"
    if am == "cafe": return "cafe"
    if sh in ("motorcycle_repair", "car_repair", "tyres") or t.get("service:vehicle:repairs") == "yes" or "puncture" in low:
        return "service"
    if sh in ("motorcycle", "motorcycle_parts", "car_parts"): return "motoShop"
    if am in ("hospital", "clinic", "doctors"): return "hospital"
    if am == "pharmacy" or sh == "chemist": return "pharmacy"
    if am == "police": return "police"
    if am == "atm" or (am == "bank" and t.get("atm") == "yes"): return "atm"
    if am in ("parking", "motorcycle_parking") and t.get("access") not in ("private", "no", "customers"): return "parking"
    if am == "toilets" and t.get("access") not in ("private", "no"): return "toilet"
    if tu in ("hotel", "guest_house", "hostel", "motel", "camp_site", "chalet"): return "hotel"
    return None


def service_row(osm, cat, t, lat, lon):
    name = (t.get("name:en") or t.get("name") or "").strip()
    brand = (t.get("brand") or t.get("operator") or "").strip()
    if not name:
        if cat in SERVICE_REQUIRES_NAME and not brand: return None
        name = f"{brand} {SERVICE_LABEL.get(cat, '')}".strip() if brand else SERVICE_LABEL.get(cat)
        if not name: return None
    d = {k: t[k] for k in ("brand", "operator", "opening_hours", "phone", "website", "cuisine",
                           "fuel:diesel", "fuel:octane_95", "socket:type2", "socket:ccs", "socket:chademo",
                           "emergency", "healthcare", "stars", "shop", "amenity", "tourism") if t.get(k)}
    if t.get("name") and t.get("name:en") and t["name"] != t["name:en"]: d["local_name"] = t["name"]
    if "puncture" in name.lower() or t.get("shop") == "tyres": d["subtype"] = "puncture/tyres"
    return [f"osm-{osm}", cat, name[:200], f"{lat:.6f}", f"{lon:.6f}", json.dumps(d, ensure_ascii=False)]


class Collector(osmium.SimpleHandler):
    INTERESTING = ("waterway", "natural", "mountain_pass", "tourism", "boundary", "leisure", "historic",
                   "heritage", "amenity", "highway")

    def __init__(self, services_writer=None):
        super().__init__()
        self.svc = services_writer
        self.svc_seen = set()
        self.wkb = osmium.geom.WKBFactory()
        self.features = []
        self.admin = []          # (level, name, geometry)
        self.counts = {"nodes": 0, "ways": 0, "areas": 0, "admin": 0, "geom_errors": 0, "services": 0}

    def _tags(self, o):
        tg = o.tags
        if "name" not in tg and "name:en" not in tg: return None
        if not any(k in tg for k in self.INTERESTING): return None
        return {k: v for k, v in tg}

    def _emit(self, osm_type, osm_id, cat, t, lat, lon, area_km2=None):
        name, local = display_name(t)
        if not name or not (-90 <= lat <= 90 and -180 <= lon <= 180): return
        self.features.append({
            "osm": f"{osm_type}{osm_id}", "category": cat, "name": name, "local_name": local,
            "lat": round(lat, 6), "lon": round(lon, 6), "area_km2": area_km2,
            "wikidata": t.get("wikidata"), "wikipedia": t.get("wikipedia"),
            "commons": t.get("wikimedia_commons"),
            "ele": num(t.get("ele")), "website": t.get("website"), "opening_hours": t.get("opening_hours"),
            "religion": t.get("religion"), "historic": t.get("historic"), "tourism": t.get("tourism"),
            "heritage": t.get("heritage"),
        })

    def _service(self, osm, tg, lat, lon):
        if self.svc is None or osm in self.svc_seen: return
        if not ("amenity" in tg or "shop" in tg or "tourism" in tg): return
        t = {k: v for k, v in tg}
        cat = classify_service(t)
        if not cat: return
        row = service_row(osm, cat, t, lat, lon)
        if row:
            self.svc.writerow(row); self.svc_seen.add(osm); self.counts["services"] += 1

    def node(self, n):
        if n.location.valid(): self._service(f"n{n.id}", n.tags, n.location.lat, n.location.lon)
        t = self._tags(n)
        if not t: return
        cat = classify(t, "node")
        if cat and n.location.valid():
            self._emit("n", n.id, cat, t, n.location.lat, n.location.lon); self.counts["nodes"] += 1

    def way(self, w):
        if w.is_closed(): return            # closed ways arrive again as areas
        t = self._tags(w)
        if not t: return
        cat = classify(t, "way")
        if not cat: return
        locs = [nd.location for nd in w.nodes if nd.location.valid()]
        if not locs: return
        mid = locs[len(locs) // 2]
        self._emit("w", w.id, cat, t, mid.lat, mid.lon); self.counts["ways"] += 1

    def area(self, a):
        tg = a.tags
        is_admin = tg.get("boundary") == "administrative" and tg.get("admin_level") in ("4", "5")
        is_svc = self.svc is not None and ("amenity" in tg or "shop" in tg or "tourism" in tg) and classify_service({k: v for k, v in tg})
        t = None if is_admin else self._tags(a)
        if not is_admin and not t and not is_svc: return
        try:
            geom = swkb.loads(self.wkb.create_multipolygon(a), hex=True)
        except Exception:
            self.counts["geom_errors"] += 1; return
        if is_admin:
            nm = tg.get("name:en") or tg.get("name")
            rel = None if a.from_way() else a.orig_id()
            if nm: self.admin.append((tg.get("admin_level"), nm, geom, rel)); self.counts["admin"] += 1
            return
        if is_svc:
            sp = geom.representative_point()
            self._service(f"{'w' if a.from_way() else 'r'}{a.orig_id()}", tg, sp.y, sp.x)
        if not t: return
        lat0 = geom.centroid.y
        area_km2 = geom.area * (111.32 ** 2) * math.cos(math.radians(lat0))
        cat = classify(t, "area", area_km2)
        if not cat: return
        p = geom.representative_point()
        oid = a.orig_id()
        self._emit("w" if a.from_way() else "r", oid, cat, t, p.y, p.x, round(area_km2, 3)); self.counts["areas"] += 1


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--pbf", default="data/osm/india-latest.osm.pbf")
    ap.add_argument("--out", default="data/osm/osm_destinations.jsonl")
    ap.add_argument("--index", default="data/osm/nodes.idx")
    ap.add_argument("--admin-out", default="data/osm/admin_boundaries.geojson",
                    help="simplified state/district polygons, reused by build_catalogue.py")
    ap.add_argument("--any-region", action="store_true", help="test only: accept any admin_level 4 area as a state")
    ap.add_argument("--services-out", default="data/osm/services.csv",
                    help="Tier A everyday services for the backend table (never bundled into the app)")
    a = ap.parse_args()
    t0 = time.time()
    import csv
    svc_file = open(a.services_out, "w", encoding="utf-8", newline="")
    svc_writer = csv.writer(svc_file)
    svc_writer.writerow(["id", "category", "name", "lat", "lon", "details"])
    h = Collector(svc_writer)
    print(f"[extract] reading {a.pbf} (locations on disk: {a.index}) …", flush=True)
    h.apply_file(a.pbf, locations=True, idx=f"sparse_file_array,{a.index}")
    svc_file.close()
    print(f"[extract] read done in {time.time()-t0:.0f}s: {h.counts}", flush=True)
    print(f"[extract] services -> {a.services_out}")

    states = [(INDIA_STATES.get(n, n), g) for lvl, n, g, _ in h.admin
              if lvl == "4" and (n in INDIA_STATES or a.any_region)]
    districts = [(n, g) for lvl, n, g, _ in h.admin if lvl == "5"]

    # A state whose own outline could not be assembled (e.g. Arunachal Pradesh: disputed border, relation
    # cut at the extract edge) is rebuilt from the district outlines its OSM relation lists as subareas.
    have = {s for s, _ in states}
    missing = {n for n in set(INDIA_STATES.values()) - have} if not a.any_region else set()
    state_build = {s: "own outline" for s in have}
    if missing:
        from shapely.ops import unary_union
        sub, names = {}, {}
        for r in osmium.FileProcessor(a.pbf, osmium.osm.RELATION):
            t = r.tags
            if t.get("boundary") == "administrative" and t.get("admin_level") == "4":
                nm = INDIA_STATES.get(t.get("name:en") or t.get("name"))
                if nm in missing:
                    sub[nm] = [m.ref for m in r.members if m.role == "subarea" and m.type == "r"]
        by_rel = {rel: g for lvl, n, g, rel in h.admin if lvl == "5" and rel}
        for nm, refs in sub.items():
            parts = [by_rel[r] for r in refs if r in by_rel]
            if parts:
                states.append((nm, unary_union(parts).buffer(0)))
                state_build[nm] = f"union of {len(parts)}/{len(refs)} district outlines (own outline failed to assemble)"
        print(f"[extract] states rebuilt from districts: " + "; ".join(f"{k}: {v}" for k, v in state_build.items() if v != "own outline"))
    still_missing = sorted(set(INDIA_STATES.values()) - {s for s, _ in states}) if not a.any_region else []
    print(f"[extract] state polygons: {len(states)} ({len({s for s, _ in states})} distinct), district polygons: {len(districts)}"
          + (f"; STILL MISSING: {still_missing}" if still_missing else ""))
    s_tree = STRtree([g for _, g in states]); d_tree = STRtree([g for _, g in districts])

    # Save simplified boundaries (~100 m tolerance) so later steps can place Wikidata items too.
    from shapely.geometry import mapping
    feats = [{"type": "Feature", "properties": {"level": "state", "name": n, "built_from": state_build.get(n, "own outline")},
              "geometry": mapping(g.simplify(0.001, preserve_topology=True))} for n, g in states]
    feats += [{"type": "Feature", "properties": {"level": "district", "name": n},
               "geometry": mapping(g.simplify(0.001, preserve_topology=True))} for n, g in districts]
    with open(a.admin_out, "w", encoding="utf-8") as fa:
        json.dump({"type": "FeatureCollection", "features": feats}, fa)
    print(f"[extract] boundaries -> {a.admin_out}")

    def locate(tree, items, pt, max_deg):
        hits = tree.query(pt, predicate="intersects")
        if len(hits): return items[int(hits[0])][0], True
        idx = tree.nearest(pt)
        if idx is not None and items[int(idx)][1].distance(pt) <= max_deg: return items[int(idx)][0], False
        return None, False

    kept, dropped = 0, 0
    with open(a.out, "w", encoding="utf-8") as f:
        for r in h.features:
            pt = Point(r["lon"], r["lat"])
            st, inside = locate(s_tree, states, pt, 0.1)      # ~10 km tolerance for coast/beach points
            if not st: dropped += 1; continue
            dist, d_inside = locate(d_tree, districts, pt, 0.05) if districts else (None, False)
            r["state"], r["district"] = st, dist
            r["state_match"] = "inside" if inside else "nearest"          # audit: how the state was assigned
            r["district_match"] = None if not dist else ("inside" if d_inside else "nearest")
            f.write(json.dumps(r, ensure_ascii=False) + "\n"); kept += 1
    os.remove(a.index) if os.path.exists(a.index) else None
    print(f"[extract] kept {kept} features in India, dropped {dropped} outside the 36 states/UTs")
    print(f"[extract] wrote {a.out} in {time.time()-t0:.0f}s total")


if __name__ == "__main__":
    main()
