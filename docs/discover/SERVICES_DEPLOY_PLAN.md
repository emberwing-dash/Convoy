# Deploy plan — Discover nearby services (OSM) to production

Status: **planned, not executed.** Nothing below has been run against production.

## What goes live

| Item | Detail |
|---|---|
| Migration | `supabase/migrations/20261215000000_discover_services.sql`. It adds one new table, one index, a read-only policy and one read-only function. Nothing that already exists changes. |
| Table | `public.discover_services` (OSM id, category, name, lat/lon, details JSON, 0.1° grid cells) |
| Function | `public.discover_nearby_services(lat, lon, radius_km, categories, per_category)`, which the app already calls |
| Access | Signed-in riders (including Convoy's anonymous sessions) can read. `anon` is refused, and only the import can write. |
| Data | `data/osm/staging-261213/services.csv`, from the same Geofabrik India extract as the catalogue. ODbL; attribution is returned with every row. |

The data is **239,189 rows**:

| Category | Rows |
|---|---|
| Hospital | 80,779 |
| Restaurant | 41,695 |
| Hotel | 27,845 |
| Fuel | 19,609 |
| ATM | 19,278 |
| Parking | 11,382 |
| Café | 9,805 |
| Pharmacy | 8,184 |
| Toilet | 7,240 |
| Police | 4,613 |
| Service | 4,168 |
| Moto shop | 2,826 |
| Dhaba | 1,104 |
| EV charging | 656 |

## Measured beforehand

- **Production (read-only query, 15 Dec 2026):** no `discover_services` table or function. The database is 47 MB, with 19 migrations (latest `20261118034422`) and a 120 s statement timeout.
- **Local Postgres 15 rehearsal:** I applied the migration and ran the load script on the full CSV.

| Check | Result |
|---|---|
| Table plus index size | **59 MB** (production goes to about 110 MB) |
| Full load, one transaction | 5.6 s |
| Lookup around Agartala, 50 km, all categories | 2.2 ms |
| Lookup in central Delhi, 50 km, 25 per category | 20.3 ms |
| `anon` calling the function | `permission denied` (as designed) |

## Steps (each needs your go-ahead)

1. **Apply the migration.** Use the Supabase connector's `apply_migration` with the file above, unchanged.
   - Check: the table, function and policy exist.
   - Check: `anon` is denied and `authenticated` can call the function.
   - Run `get_advisors` (security) and fix anything it reports.
2. **Load the data.** You choose the method:
   - **A (recommended): I load it through the Supabase connector.** About 25 batched upserts by OSM id, each under the 2 MB query limit. No database password is involved.
     - It isn't one single transaction. The table is new and unused, and every batch is an idempotent upsert, so a failed batch is simply re-run.
     - Afterwards I check that the row count per category matches the CSV exactly.
   - **B: you run the existing script yourself, in one transaction:**
     `DATABASE_URL='…' scripts/discover/load_services.sh data/osm/staging-261213/services.csv india-261213`
     - It needs the database connection string. Only you should enter that; I won't handle the password.
3. **Smoke test from production:**
   - Call the function as an authenticated role for Agartala, Delhi, Leh and Chennai.
   - Check that results come back, sorted by distance, with OSM attribution.
   - Then open Discover › Nearby essentials in a Release simulator build with **no** `-ServicesCSV` argument, and confirm it shows real services instead of "not available".
4. **Record it:** list the migration in the Discover data docs, with the date, the source extract and the row counts.

## Rollback

Nothing depends on the new objects except Discover. If they are missing, the app already falls back to "Nearby services aren't available right now".

```sql
DROP FUNCTION IF EXISTS public.discover_nearby_services(DOUBLE PRECISION, DOUBLE PRECISION, DOUBLE PRECISION, TEXT[], INTEGER);
DROP TABLE IF EXISTS public.discover_services;
```

## Not in this deploy

- **Refreshing the data:** no scheduled refresh yet. Re-run step 2 with a newer extract; the upsert also removes closed places.
- **Reviews:** the reviews migration (`20261216000000_discover_reviews.sql`) stays undeployed until you approve it separately.
- **App:** no app release is needed. The current code calls the function already.
