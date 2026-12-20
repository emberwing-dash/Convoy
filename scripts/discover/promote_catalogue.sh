#!/usr/bin/env bash
# Copy a staged, validated catalogue into the app. Refuses unless the staged validation passes again.
#   scripts/discover/promote_catalogue.sh data/osm/staging-261213
# Only discover_places.json goes into the app. services.csv never does (it is for the backend table).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"; cd "$ROOT"
STAGE="${1:?staging folder}"
PY="$ROOT/.venv-discover/bin/python"
"$PY" scripts/discover/validate_dataset.py --bundle "$STAGE/discover_places.json" --report "$STAGE/reports/VALIDATION.md" \
  || { echo "validation failed — not promoting"; exit 1; }
grep -q '^\*\*PASS\*\*' "$STAGE/reports/VERIFICATION.md" || { echo "verification did not pass — not promoting"; exit 1; }
mkdir -p Convoy/Resources
[ -f Convoy/Resources/discover_places.json ] && cp Convoy/Resources/discover_places.json "$STAGE/previous_discover_places.json"
cp "$STAGE/discover_places.json" Convoy/Resources/discover_places.json
cp "$STAGE"/reports/*.md docs/discover/
echo "promoted: Convoy/Resources/discover_places.json ($(du -h Convoy/Resources/discover_places.json | cut -f1)); reports -> docs/discover/"
