#!/usr/bin/env python3
"""Builds Convoy/Resources/bike-specs.json from the team dataset's bikes-manifest.json.

The manifest (22 MB, on the `datasets` branch of emberwing-dash/Convoy) stores specs as free text
in mixed units ("41.8 kW / 56 hp", "17 Litres / 4.5 US gal"). The app only needs a few numbers, so
this keeps those, converted to one unit each, keyed by "<Brand>/<file name>" (the picture's path
without "bike/" and ".png"). Values that can't be read with confidence are left out (null); nothing
is guessed or estimated.

Usage:
    curl -o /tmp/bikes-manifest.json https://raw.githubusercontent.com/emberwing-dash/Convoy/datasets/bikes-manifest.json
    python3 scripts/build_bike_specs.py /tmp/bikes-manifest.json Convoy/Resources/bike-specs.json
"""
import json
import re
import sys

NUM = r"(\d+(?:[.,]\d+)?)"


def num(s):
    return float(s.replace(",", "."))


def first(pattern, text):
    m = re.search(pattern, text, re.IGNORECASE)
    return num(m.group(1)) if m else None


def in_range(v, lo, hi):
    return v if v is not None and lo <= v <= hi else None


def cc(t):
    return in_range(first(NUM + r"\s*(?:cc|cm3|cm³|ccm)\b", t), 40, 3000)


def power_bhp(t):
    t = t.replace(",", "")
    hp = first(NUM + r"\s*(?:b?hp|ps)\b", t)
    if hp is None:
        kw = first(NUM + r"\s*kw\b", t)
        hp = kw * 1.341 if kw is not None else None
    return in_range(hp, 2, 350)


def torque_nm(t):
    nm = first(NUM + r"\s*nm\b", t)
    if nm is None:
        kgm = first(NUM + r"\s*kgf?[\s-]*m\b", t)
        nm = kgm * 9.807 if kgm is not None else None
    if nm is None:
        lbft = first(NUM + r"\s*(?:lb[\s-]*ft|ft[\s-]*lbs?)\b", t)
        nm = lbft * 1.356 if lbft is not None else None
    return in_range(nm, 2, 350)


def weight_kg(t):
    return in_range(first(NUM + r"\s*kg\b", t), 50, 600)


def tank_l(t):
    litres = first(NUM + r"\s*(?:l|lt|ltr|litres?|liters?)\b", t)
    if litres is None:
        gal = first(NUM + r"\s*us\s*gal", t)
        litres = gal * 3.785 if gal is not None else None
    return in_range(litres, 2, 45)


def top_kmh(t):
    v = first(NUM + r"\s*km/?h\b", t)
    if v is None:
        mph = first(NUM + r"\s*mph\b", t)
        v = mph * 1.609 if mph is not None else None
    return in_range(v, 40, 420)


def kmpl(t):
    # Only units that are unambiguous: km/l or L/100 km, else US mpg. Bare "mpg" (US or Imperial?) is skipped.
    v = first(NUM + r"\s*km\s*/\s*l(?:it(?:re|er)?s?)?\b", t)
    if v is None:
        per100 = first(NUM + r"\s*l(?:itres?)?\s*/\s*100\s*km", t)
        v = 100 / per100 if per100 else None
    if v is None:
        mpg = first(NUM + r"\s*us\s*mpg", t)
        v = mpg * 0.4251 if mpg is not None else None
    return in_range(v, 8, 120)


def round1(v):
    return None if v is None else round(v, 1)


def main(src, dst):
    bikes = json.load(open(src))["bikes"]
    out = {}
    for b in bikes:
        path, s = b.get("image_path") or "", b.get("specs") or {}
        if not b.get("downloaded") or not path.startswith("bike/") or not s:
            continue
        key = path[len("bike/"):].rsplit(".", 1)[0]
        g = lambda k: s.get(k) or ""
        row = [
            cc(g("capacity")),
            power_bhp(g("max_power")),
            torque_nm(g("max_torque")),
            weight_kg(g("wet_weight")) or weight_kg(g("dry_weight")),
            tank_l(g("fuel_capacity")),
            top_kmh(g("top_speed")),
            kmpl(g("consumption_average")) or kmpl(g("fuel_consumption")),
        ]
        row = [int(round(row[0])) if row[0] else None, round1(row[1]), round1(row[2]),
               int(round(row[3])) if row[3] else None, round1(row[4]),
               int(round(row[5])) if row[5] else None, round1(row[6])]
        if any(v is not None for v in row):
            out[key] = row
    doc = {"fields": ["cc", "bhp", "nm", "kg", "tankL", "topKmh", "kmpl"],
           "source": "emberwing-dash/Convoy@datasets bikes-manifest.json", "bikes": out}
    with open(dst, "w") as f:
        json.dump(doc, f, separators=(",", ":"), ensure_ascii=False, sort_keys=True)
    filled = [sum(1 for r in out.values() if r[i] is not None) for i in range(7)]
    print(f"{len(out)} bikes; filled per field {dict(zip(doc['fields'], filled))}")


if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2])
