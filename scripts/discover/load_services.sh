#!/usr/bin/env bash
# Load (or refresh) the Tier A services table from data/osm/services.csv.
#
#   DATABASE_URL='postgresql://…' scripts/discover/load_services.sh [services.csv] [extract-name]
#
# The connection string comes from the environment only — never pass it on the command line in a
# shared terminal and never commit it. Run against production only after the migration
# 20261215000000_discover_services.sql has been approved and applied.
#
# One transaction: rows are upserted by OSM id and rows no longer in the extract are removed,
# so a failed load leaves the previous data untouched.
set -euo pipefail
: "${DATABASE_URL:?Set DATABASE_URL in the environment first}"
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
CSV="${1:-$ROOT/data/osm/services.csv}"
EXTRACT="${2:-$(basename "$(readlink "$ROOT/data/osm/india-latest.osm.pbf" 2>/dev/null || echo unknown)")}"
[ -f "$CSV" ] || { echo "missing $CSV — run extract_pbf.py first" >&2; exit 1; }
echo "[services] loading $(($(wc -l < "$CSV") - 1)) rows from $CSV (extract: $EXTRACT)"

psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -q <<SQL
BEGIN;
CREATE TEMP TABLE svc_stage (id TEXT, category TEXT, name TEXT, lat DOUBLE PRECISION,
                             lon DOUBLE PRECISION, details JSONB) ON COMMIT DROP;
\copy svc_stage FROM '$CSV' WITH (FORMAT csv, HEADER true)
INSERT INTO public.discover_services (id, category, name, lat, lon, details, source_extract, imported_at)
SELECT id, category, name, lat, lon, details, '$EXTRACT', now() FROM svc_stage
ON CONFLICT (id) DO UPDATE SET category = EXCLUDED.category, name = EXCLUDED.name, lat = EXCLUDED.lat,
    lon = EXCLUDED.lon, details = EXCLUDED.details, source_extract = EXCLUDED.source_extract,
    imported_at = EXCLUDED.imported_at;
DELETE FROM public.discover_services s WHERE NOT EXISTS (SELECT 1 FROM svc_stage t WHERE t.id = s.id);
COMMIT;
ANALYZE public.discover_services;
SQL
psql "$DATABASE_URL" -At -c "SELECT category || ': ' || count(*) FROM public.discover_services GROUP BY category ORDER BY count(*) DESC"
echo "[services] done"
