# Convoy Discover — data strategy (two tiers)

**Status (15 Dec 2026):** both tiers built from the official Geofabrik India OpenStreetMap extract, processed
locally with PyOsmium. Overpass is no longer used anywhere. The destination catalogue ships in the app; the
services table is ready for the backend but **not applied to production** (needs approval). Discover UI unchanged.

Real counts live in generated reports, never in this document:
`COVERAGE_DESTINATIONS.md` (build), `VALIDATION.md` (validator), `COVERAGE_NEARBY.md` (15-location test).

## The principle
Destinations are worth riding to from far away, so riders must be able to find them anywhere in India.
Everyday services only matter near where you are, so they are looked up around one point when needed.

| | Tier B — destinations | Tier A — everyday services |
|---|---|---|
| Examples | waterfalls, lakes, beaches, mountains, hill stations, valleys, viewpoints, passes, ghat roads, forts, monuments, temples, national parks, attractions | fuel, EV charging, restaurants, cafés, dhabas, repair, puncture, spare parts, hospitals, clinics, pharmacies, police, ATMs, parking, toilets, stays |
| Found | from anywhere (Ladakh from Chennai) | around the rider or a chosen point |
| Lives | in the app: 490 embedded + `Convoy/Resources/discover_places.json` | in Convoy's database: `public.discover_services` |
| App reads it via | `DiscoverSeed.places` → `DiscoverRepository` → `DiscoverStore` | `NearbyServicesRepository` → `discover_nearby_services` (database function) |
| Refresh | rebuild for an app release | re-import on a schedule (weekly or monthly) |

## Pipeline
```
geofabrik_fetch.sh   India extract, resumable, MD5-verified  →  data/osm/india-<date>.osm.pbf  (git-ignored)
extract_pbf.py       one PyOsmium pass (nodes, ways, multipolygons, state + district boundaries)
                       →  data/osm/osm_destinations.jsonl   (Tier B candidates)
                       →  data/osm/services.csv             (Tier A, backend only)
                       →  data/osm/admin_boundaries.geojson (states + districts)
build_catalogue.py   dedup vs the 490 + itself, Wikidata hill stations, Wikidata labels / fame / images,
                     Commons photo licences  →  Convoy/Resources/discover_places.json + COVERAGE_DESTINATIONS.md
validate_dataset.py  decode compatibility, coordinates, duplicates, 490 preserved  →  VALIDATION.md
load_services.sh     upsert services into public.discover_services (one transaction; DATABASE_URL from env)
nearby_services.py   15-location test of discover_nearby_services as role `authenticated`  →  COVERAGE_NEARBY.md
```
Python runs in `.venv-discover/` (PyOsmium, shapely, certifi). The venv's certifi bundle fixes the
`CERTIFICATE_VERIFY_FAILED` errors the system Python gave (its OpenSSL had no CA bundle installed).

## Why not Overpass, Google or Geoapify for services
- **Public Overpass:** the operators ask for roughly ≤10,000 requests a day for an app's users combined and
  point commercial users to self-hosting; bulk extraction also failed here (timeouts, 502s, SSL errors).
- **Google Places (New):** Nearby Search is billed per request after a small free allowance and Google's terms
  restrict storing results, which conflicts with a backend cache.
- **Geoapify:** OSM-based with a free daily allowance, but storage terms were not confirmed.
- **Chosen:** import the same Geofabrik extract into Convoy's database. No third-party rate limits, no per-request
  cost, same ODbL licence as the destinations, and the app only ever asks Convoy's backend.

## Location-aware lookups
`NearbyServicesRepository.nearby(center:categories:)` works for GPS or any chosen point (a planned destination).
It widens 5 → 15 → 30 → 50 km until at least 8 results, returns at most 25 per category, nearest first, each with
its straight-line distance. Errors return an empty list so Discover keeps working. No GPS → ask for a place; never
invent coordinates or distances. Offline: the bundled catalogue keeps working; services need a connection.

## Licences and attribution
- OpenStreetMap data: ODbL 1.0 — show "© OpenStreetMap contributors". Every record keeps `source_url` and
  `source_license`; the services function also returns `attribution`.
- Wikidata: CC0. Photos: Wikimedia Commons, free licences only (CC0, CC BY, CC BY-SA, public domain); each photo
  keeps its author (`credit`), licence and licence link, which the app must show with the photo.
- No API keys are used. Database credentials are read from the environment by the loader only.

## Labels that are computed, not stored as facts
- `fame` = Wikidata sitelink count, log-scaled to 0…1; `null` when there is no Wikidata item. Never invented.
- "hidden gem" tag = a scenic place (waterfall, viewpoint, lake, beach, valley, pass) with no Wikipedia/Wikidata
  presence. "Weekend destination" is not stored: it depends on the rider's start point and is computed by the ranker.
