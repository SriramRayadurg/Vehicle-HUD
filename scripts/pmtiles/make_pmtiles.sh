#!/usr/bin/env bash
# Patch Batch 1 — build a small local .pmtiles extract from live OSM data.
# Usage: ./make_pmtiles.sh <west> <south> <east> <north> <osm-pbf-url> <out.pmtiles>
# Requires: osmium, java+planetiler.jar (or tippecanoe), pmtiles CLI.
set -euo pipefail

WEST=$1; SOUTH=$2; EAST=$3; NORTH=$4; PBF_URL=$5; OUT=$6

TMP=$(mktemp -d)
echo "[1/3] downloading $PBF_URL"
wget -q -O "$TMP/region.osm.pbf" "$PBF_URL"

echo "[2/3] cutting bbox $WEST,$SOUTH,$EAST,$NORTH"
osmium extract -b "$WEST,$SOUTH,$EAST,$NORTH" "$TMP/region.osm.pbf" -o "$TMP/cut.osm.pbf"

echo "[3/3] rendering tiles + packing"
if command -v tippecanoe >/dev/null 2>&1; then
  tippecanoe -z14 -Z0 -rg -o "$TMP/tiles.mbtiles" "$TMP/cut.osm.pbf"
else
  java -jar "${PLANETILER_JAR:-planetiler.jar}" \
    --osm-file="$TMP/cut.osm.pbf" \
    --output="$TMP/tiles.mbtiles" \
    --minzoom=0 --maxzoom=14
fi
pmtiles convert "$TMP/tiles.mbtiles" "$OUT"

echo "done: $OUT (install over Wi-Fi via Settings → Offline Packs)"
rm -rf "$TMP"