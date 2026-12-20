#!/usr/bin/env bash
# Build everything from a verified extract into a STAGING folder. Touches nothing in the app.
#
#   scripts/discover/run_staged_build.sh [india-YYMMDD.osm.pbf]
#
# Steps: checksum → extract (destinations / services / boundaries, separate files) → catalogue build
# → validator → verification (photos, regions, merges, 490 unchanged, services by state).
# Promotion into Convoy/Resources is a separate, manual step: scripts/discover/promote_catalogue.sh
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"; cd "$ROOT"
PY="$ROOT/.venv-discover/bin/python"
PBF_NAME="${1:-$(basename "$(readlink data/osm/india-latest.osm.pbf)")}"
PBF="data/osm/$PBF_NAME"
STAGE="data/osm/staging-${PBF_NAME#india-}"; STAGE="${STAGE%.osm.pbf}"
mkdir -p "$STAGE/reports"
md5_of() { if command -v md5sum >/dev/null; then md5sum "$1" | awk '{print $1}'; else md5 -q "$1"; fi; }

echo "== 1. checksum"
EXPECTED="$(awk '{print $1}' "$PBF.md5")"; GOT="$(md5_of "$PBF")"
echo "   expected $EXPECTED"; echo "   actual   $GOT"
[ "$GOT" = "$EXPECTED" ] || { echo "CHECKSUM MISMATCH — stopping"; exit 1; }

echo "== 2. extract (one pass) -> $STAGE"
"$PY" scripts/discover/extract_pbf.py --pbf "$PBF" \
  --out "$STAGE/osm_destinations.jsonl" --services-out "$STAGE/services.csv" \
  --admin-out "$STAGE/admin_boundaries.geojson" --index "$STAGE/nodes.idx"

echo "== 3. build staged catalogue (destinations only; services stay in services.csv)"
"$PY" scripts/discover/build_catalogue.py --features "$STAGE/osm_destinations.jsonl" \
  --admin "$STAGE/admin_boundaries.geojson" --out "$STAGE/discover_places.json" \
  --report "$STAGE/reports/COVERAGE_DESTINATIONS.md" --cache data/osm/cache --extract-name "$PBF_NAME"

echo "== 4. validate"
set +e
"$PY" scripts/discover/validate_dataset.py --bundle "$STAGE/discover_places.json" --report "$STAGE/reports/VALIDATION.md"
V=$?
echo "== 5. verify (photos live re-check, regions, merges, 490 unchanged, services)"
"$PY" scripts/discover/verify_catalogue.py --bundle "$STAGE/discover_places.json" \
  --audit "$STAGE/catalogue_audit.json" --features "$STAGE/osm_destinations.jsonl" \
  --admin "$STAGE/admin_boundaries.geojson" --services "$STAGE/services.csv" \
  --report "$STAGE/reports/VERIFICATION.md" --photo-sample 100
W=$?
set -e
echo "== staged results in $STAGE  (validator exit $V, verification exit $W)"
ls -la "$STAGE" "$STAGE/reports"
[ $V -eq 0 ] && [ $W -eq 0 ] && echo "STAGED BUILD PASSED — review reports, then promote." || { echo "STAGED BUILD FAILED"; exit 1; }
