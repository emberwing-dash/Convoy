# Convoy Discover — dataset runbook

How to rebuild the Discover data from scratch on a Mac. For the why, see `DATA_STRATEGY.md`.

## One-time setup
```bash
python3 -m venv .venv-discover
.venv-discover/bin/pip install osmium shapely certifi
brew install postgresql@17          # only for the local services test
```
Needs ~5 GB free disk (1.7 GB extract + a temporary node-location index) and ~8 GB RAM.

## 1. Download the India extract (≈1.7 GB, resumable, MD5-checked)
```bash
scripts/discover/geofabrik_fetch.sh
```
Stores `data/osm/india-<YYMMDD>.osm.pbf` plus a stable `india-latest.osm.pbf` link. `data/osm/` is git-ignored.

## 2. Extract destinations, services and boundaries (one pass)
```bash
.venv-discover/bin/python scripts/discover/extract_pbf.py
```

### Tier B tag rules (named features only)
| Convoy category | OpenStreetMap tags |
|---|---|
| waterfall | `waterway=waterfall`, `natural=waterfall` |
| mountainPass | `mountain_pass=yes`, `natural=saddle` |
| viewpoint | `tourism=viewpoint` |
| beach | `natural=beach` |
| valley | `natural=valley` |
| peak | `natural=peak` with `wikidata` or `wikipedia` |
| nationalPark | `boundary=national_park`, `boundary=protected_area` (class 1, 1a, 1b, 2, 4), `leisure=nature_reserve` |
| lake | `natural=water` + `water=lake/reservoir/lagoon/oxbow`, with Wikidata/Wikipedia or ≥ 1 km² |
| fort | `historic=fort/castle` |
| historical | `historic=monument/archaeological_site/palace/city_gate/citywalls/stepwell/temple`; memorials, ruins, tombs only with Wikidata/Wikipedia; `heritage=*` with `historic` or Wikidata |
| temple | `amenity=place_of_worship` with Wikidata/Wikipedia, `tourism=attraction`, `heritage` or `historic` |
| attraction | `tourism=attraction/museum/theme_park/zoo/aquarium`; galleries with Wikidata |
| hillRoad | primary–unclassified roads named "… Ghat Road" / "Ghat section" |
| hillStation | Wikidata items that are instances of *hill station* (Q2393184) in India (OSM has no tag for it) |

Each area gets a point guaranteed inside it; each line its middle point. State and district come from the
OSM admin boundaries in the same extract (admin_level 4 and 5). Features outside the 36 states/UTs are dropped.

### Tier A tag rules (backend only)
fuel `amenity=fuel` · charging `amenity=charging_station` · restaurant `amenity=restaurant/fast_food/food_court`
· dhaba (same, name or cuisine contains "dhaba") · cafe `amenity=cafe` · service `shop=motorcycle_repair/car_repair/tyres`,
`service:vehicle:repairs=yes`, names with "puncture" · motoShop `shop=motorcycle/motorcycle_parts/car_parts`
· hospital `amenity=hospital/clinic/doctors` · pharmacy `amenity=pharmacy`, `shop=chemist` · police `amenity=police`
· atm `amenity=atm`, banks with `atm=yes` · parking `amenity=parking/motorcycle_parking` (not private)
· toilet `amenity=toilets` (not private) · hotel `tourism=hotel/guest_house/hostel/motel/camp_site/chalet`.
Unnamed fuel stations, chargers, ATMs, parking, toilets and police stations are kept with their brand or a plain
type label; other unnamed services are dropped.

## 3. Build the app catalogue
```bash
.venv-discover/bin/python scripts/discover/build_catalogue.py --extract-name india-<YYMMDD>.osm.pbf
.venv-discover/bin/python scripts/discover/validate_dataset.py      # must print PASS
```
Writes `Convoy/Resources/discover_places.json` (new places only; the app merges them after the embedded 490)
and `docs/discover/COVERAGE_DESTINATIONS.md`. Wikimedia responses are cached in `data/osm/cache/`.

Record format (what `DiscoverPlace` decodes; extra keys are ignored by the app):
```json
{"id":"osm-n123","name":"Jog Falls","region":"Shivamogga, Karnataka","category":"waterfall",
 "coord":{"lat":14.2294,"lon":74.8125},"summary":"Waterfall in Karnataka, India","photos":[{"url":"https://…",
 "credit":"…","license":"CC BY-SA 4.0","license_url":"…","description_url":"…"}],"facts":[],"tags":[],
 "fame":0.71,"popularity":null,"isClosed":false,"source":"osm",
 "source_url":"https://www.openstreetmap.org/node/123","source_license":"ODbL-1.0","wikidata":"Q…"}
```

## 4. Services backend (needs approval for production)
1. Review and apply `supabase/migrations/20261215000000_discover_services.sql` (additive; rollback at the end of the file).
2. Load: `DATABASE_URL='postgresql://…' scripts/discover/load_services.sh` — the connection string comes from your
   environment (Supabase → Project Settings → Database). One transaction; safe to re-run for refreshes.
3. Test: `DATABASE_URL='…' .venv-discover/bin/python scripts/discover/nearby_services.py --test`.

Local test without production: `initdb`, start Postgres on a spare port, create roles `anon` and `authenticated`,
apply the migration, then run steps 2–3 against `postgresql://postgres@localhost:<port>/postgres`.

## 5. Refresh
- Services: monthly (or weekly) — steps 1, 2 and 4.2. Rows that disappeared from OSM are removed by the loader.
- Catalogue: for an app release — steps 1–3, then build the app.

Superseded Overpass scripts, edge function and cache migration are kept in
`backups/discover-upgrade-20261214/superseded-overpass/` (never deployed).
