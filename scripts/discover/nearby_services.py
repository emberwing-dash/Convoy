#!/usr/bin/env python3
"""
Discover Tier A — nearby-services checks against Convoy's backend function (no Overpass).

  One point:   DATABASE_URL=… python3 scripts/discover/nearby_services.py --lat 13.0827 --lon 80.2707
  Test suite:  DATABASE_URL=… python3 scripts/discover/nearby_services.py --test

Calls public.discover_nearby_services exactly as the app does (same radii: 5 → 15 → 30 → 50 km until
at least 8 results), as the `authenticated` role so row-level security is exercised too.
DATABASE_URL comes from the environment only (a local test database, or production once approved).
"""
import argparse, json, math, os, subprocess, sys, time


def haversine(lat1, lon1, lat2, lon2):
    p1, p2 = math.radians(lat1), math.radians(lat2)
    a = math.sin((p2 - p1) / 2) ** 2 + math.cos(p1) * math.cos(p2) * math.sin(math.radians(lon2 - lon1) / 2) ** 2
    return 2 * 6371 * math.asin(math.sqrt(a))

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from discover_lib import TEST_CITIES  # 15 urban / hill / rural locations

SERVICE_CATS = ["fuel", "charging", "restaurant", "cafe", "dhaba", "service", "motoShop", "hospital",
                "pharmacy", "police", "atm", "parking", "toilet", "hotel"]
RADII = [5, 15, 30, 50]


def rpc(db, lat, lon, radius, cats=None, per=25):
    arr = "NULL" if not cats else "ARRAY[" + ",".join(f"'{c}'" for c in cats) + "]"
    sql = (f"SET ROLE authenticated; SELECT public.discover_nearby_services({lat}, {lon}, {radius}, {arr}, {per});")
    out = subprocess.run(["psql", db, "-At", "-v", "ON_ERROR_STOP=1", "-c", sql], capture_output=True, text=True)
    if out.returncode != 0: raise RuntimeError(out.stderr.strip())
    return json.loads(out.stdout.strip().splitlines()[-1])


def progressive(db, lat, lon, minimum=8):
    res, used = [], RADII[-1]
    for r in RADII:
        res = rpc(db, lat, lon, r)
        if len(res) >= minimum: used = r; break
    return res, used


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--lat", type=float); ap.add_argument("--lon", type=float)
    ap.add_argument("--radius-km", type=float, default=15)
    ap.add_argument("--test", action="store_true")
    ap.add_argument("--report", default="docs/discover/COVERAGE_NEARBY.md")
    ap.add_argument("--verify-against", metavar="services.csv",
                    help="also recompute every answer by brute force (exact haversine over all rows) and compare")
    a = ap.parse_args()
    db = os.environ.get("DATABASE_URL") or sys.exit("Set DATABASE_URL in the environment")

    if not a.test:
        if a.lat is None or a.lon is None: sys.exit("give --lat and --lon, or --test")
        print(json.dumps(rpc(db, a.lat, a.lon, a.radius_km), ensure_ascii=False, indent=1)); return

    truth = None
    if a.verify_against:
        import csv
        truth = [(r["id"], r["category"], float(r["lat"]), float(r["lon"])) for r in csv.DictReader(open(a.verify_against, encoding="utf-8"))]
        print(f"[verify] brute-force reference: {len(truth)} services")
    accuracy = []
    rows, t0 = [], time.time()
    for city, (lat, lon) in TEST_CITIES.items():
        t = time.time()
        fixed = rpc(db, lat, lon, 15)                      # same 15 km circle everywhere, for comparison
        prog, used = progressive(db, lat, lon)             # what the app would show
        per = {c: 0 for c in SERVICE_CATS}
        for p in fixed: per[p["category"]] += 1
        nearest_fuel = min((p["distance_km"] for p in prog if p["category"] == "fuel"), default=None)
        if truth is not None:
            # Exact reference: every row's great-circle distance, top 25 per category within 15 km.
            exp, box_only = {}, 0
            dlat, dlon = 15 / 111.32, 15 / (111.32 * max(math.cos(math.radians(lat)), 0.2))
            for sid, cat, la, lo in truth:
                if abs(la - lat) > dlat * 1.2 or abs(lo - lon) > dlon * 1.2: continue
                d = haversine(lat, lon, la, lo)
                if d <= 15: exp.setdefault(cat, []).append((d, sid))
                elif abs(la - lat) <= dlat and abs(lo - lon) <= dlon: box_only += 1   # in the square, outside the circle
            want = {sid for cat in exp for _, sid in sorted(exp[cat])[:25]}
            got = {p["id"] for p in fixed}
            dist_err = max((abs(p["distance_km"] - haversine(lat, lon, p["coord"]["lat"], p["coord"]["lon"])) for p in fixed), default=0)
            over = sum(1 for p in fixed if p["distance_km"] > 15)
            # ties at the 25th place can legitimately differ; count only true misses
            def cut(cat): v = sorted(exp.get(cat, [])); return v[24][0] if len(v) >= 25 else None
            missing = [sid for sid in want - got if not any(abs(d - (cut(c) or -1)) < 1e-6 for c in exp for d, s2 in exp[c] if s2 == sid)]
            accuracy.append((city, len(want), len(got), len(want & got), len(missing), len(got - want), over, box_only, dist_err))
        rows.append((city, len(fixed), per, used, len(prog), nearest_fuel, (time.time() - t) * 1000))
        print(f"  {city:18} 15km:{len(fixed):4}  app radius {used:>2} km -> {len(prog):4}  "
              f"missing: {', '.join(c for c in SERVICE_CATS if per[c] == 0) or 'none'}")

    if accuracy:
        print("\n[verify] city: expected/returned/matching, missing, extra, beyond 15 km, box-only rows excluded, max distance error")
        for c in accuracy: print(f"  {c[0]:18} {c[1]}/{c[2]}/{c[3]}  missing {c[4]}  extra {c[5]}  beyond {c[6]}  box-only {c[7]}  err {c[8]:.3f} km")
    with open(a.report, "w", encoding="utf-8") as r:
        r.write("# Discover nearby services — test results\n\n")
        r.write(f"Generated {time.strftime('%Y-%m-%d %H:%M')} by `scripts/discover/nearby_services.py --test` against "
                "`public.discover_nearby_services` (role `authenticated`). Counts are real query results; "
                "each category is capped at 25 per query (the app's default).\n\n")
        r.write("## Within 15 km of each test location\n\n| Location | Total | "
                + " | ".join(SERVICE_CATS) + " |\n|---|--:|" + "--:|" * len(SERVICE_CATS) + "\n")
        for city, n, per, *_ in rows:
            r.write(f"| {city} | {n} | " + " | ".join(str(per[c]) for c in SERVICE_CATS) + " |\n")
        r.write("\n## What the app would show (radius widens 5 → 15 → 30 → 50 km until ≥ 8 results)\n\n"
                "| Location | Radius used | Results | Nearest fuel (km) | Query time (ms, local) |\n|---|--:|--:|--:|--:|\n")
        for city, _, _, used, n, fuel, ms in rows:
            r.write(f"| {city} | {used} | {n} | {fuel if fuel is not None else '—'} | {ms:.0f} |\n")
        r.write("\n## Gaps (no result of that type within 15 km)\n\n")
        for city, _, per, *_ in rows:
            miss = [c for c in SERVICE_CATS if per[c] == 0]
            if miss: r.write(f"- **{city}:** {', '.join(miss)}\n")
        r.write("\nGaps reflect what OpenStreetMap contributors have mapped, not errors in the query.\n")
        if accuracy:
            r.write("\n## Accuracy against a brute-force exact-distance check (15 km)\n\n"
                    "Reference = great-circle distance from the test point to **every** service row, top 25 per category within 15 km. "
                    "\"Box-only\" = rows inside the search square but outside the circle; none may be returned.\n\n"
                    "| Location | Expected | Returned | Matching | Missing | Extra | Returned beyond 15 km | Box-only rows (excluded) | Max distance error (km) |\n"
                    "|---|--:|--:|--:|--:|--:|--:|--:|--:|\n")
            for c in accuracy: r.write(f"| {c[0]} | {c[1]} | {c[2]} | {c[3]} | {c[4]} | {c[5]} | {c[6]} | {c[7]} | {c[8]:.3f} |\n")
    print(f"\nReport -> {a.report} ({time.time() - t0:.1f}s)")


if __name__ == "__main__":
    main()
