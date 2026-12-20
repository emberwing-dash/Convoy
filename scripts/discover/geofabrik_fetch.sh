#!/usr/bin/env bash
# Download the Geofabrik India OSM extract once, with resume + MD5 verification.
# Stored under data/osm/ (git-ignored, never bundled into the app). Safe to re-run.
#
# "india-latest" redirects to a dated file (e.g. india-261213.osm.pbf). We resolve that
# name first and download the dated file, so a resume can never mix two different extracts.
set -euo pipefail
BASE="https://download.geofabrik.de/asia/india"
DIR="$(cd "$(dirname "$0")/../.." && pwd)/data/osm"
mkdir -p "$DIR"; cd "$DIR"

md5_of() { if command -v md5sum >/dev/null; then md5sum "$1" | awk '{print $1}'; else md5 -q "$1"; fi; }

echo "[geofabrik] target dir: $DIR"
DATED_URL="$(curl -fsSIL --max-time 30 -o /dev/null -w '%{url_effective}' "$BASE/india-latest.osm.pbf")"
PBF="$(basename "$DATED_URL")"
echo "[geofabrik] current extract: $PBF"

curl -fsSL --retry 3 --retry-delay 5 -o "$PBF.md5" "$BASE/$PBF.md5"
EXPECTED="$(awk '{print $1}' "$PBF.md5")"
echo "[geofabrik] expected md5: $EXPECTED"

if [ -f "$PBF" ] && [ "$(md5_of "$PBF")" = "$EXPECTED" ]; then
  echo "[geofabrik] already downloaded and verified."
else
  echo "[geofabrik] downloading (resumable)…"
  # Retry in this loop, NOT with curl --retry: curl's own retry reuses the resume offset computed at the
  # very first attempt and overwrites the file from there, discarding everything downloaded since.
  # Each pass here re-reads the file size (-C -) and continues from the real end.
  TOTAL="$(curl -fsSIL --max-time 30 "$BASE/$PBF" | awk 'tolower($1)=="content-length:" {v=$2} END {gsub(/\r/,"",v); print v}')"
  for attempt in $(seq 1 60); do
    have=$( [ -f "$PBF" ] && stat -f %z "$PBF" 2>/dev/null || stat -c %s "$PBF" 2>/dev/null || echo 0 )
    [ -n "$TOTAL" ] && [ "$have" -ge "$TOTAL" ] && break
    echo "[geofabrik] attempt $attempt: resuming at $((have / 1048576)) MB of $((TOTAL / 1048576)) MB"
    if curl -fL -C - -o "$PBF" "$BASE/$PBF" --progress-bar --speed-limit 10240 --speed-time 60; then break; fi
    echo "[geofabrik] connection dropped; retrying in 15 s"; sleep 15
  done
  GOT="$(md5_of "$PBF")"
  if [ "$GOT" != "$EXPECTED" ]; then
    echo "[geofabrik] CHECKSUM MISMATCH: got $GOT expected $EXPECTED" >&2; exit 1
  fi
  echo "[geofabrik] checksum OK"
fi
# Stable name for the processing scripts.
ln -sf "$PBF" india-latest.osm.pbf
echo "[geofabrik] ready: $(ls -lh "$PBF" | awk '{print $5}') -> $DIR/india-latest.osm.pbf"
