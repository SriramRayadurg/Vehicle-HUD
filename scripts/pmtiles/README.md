# Generating local PMTiles extracts from OpenStreetMap

The Windshield HUD map strip renders **local `.pmtiles` packs only** (byte-range
reads, zero network per fix). This folder documents how to build a small
regional extract from live OSM data. No `.pmtiles` binaries are committed —
you generate them once, over Wi-Fi, and install via the in-app Offline Pack
Manager (or drop the file into the packs directory and register it).

## Toolchain

| Tool | Purpose |
|---|---|
| [osmium](https://wiki.openstreetmap.org/wiki/Osmium) | bbox extraction from a `.osm.pbf` |
| [Planetiler](https://github.com/bedward/planetiler) or [tippecanoe](https://github.com/mapbox/tippecanoe) | OSM → vector tiles (MVT) |
| [pmtiles CLI](https://github.com/protomaps/go-pmtiles/releases) | MBTiles → single-file `.pmtiles` archive |

Compression note: the in-app reader (`lib/core/maps/pmtiles_reader.dart`)
supports **gzip** and **none** tile compression (the two forms these tools
emit by default). If your pipeline emits zstd/brotli, the archive fails loudly
with `PmtilesUnsupportedCompression` — re-encode with gzip.

## Pipeline (example: Berlin ring region)

```bash
# 1. Download a planet extract (Geofabrik) and cut your region:
wget https://download.geofabrik.de/europe/germany/berlin-latest.osm.pbf
osmium extract -b 13.0,52.3,13.8,52.7 berlin-latest.osm.pbf -o berlin-cut.osm.pbf

# 2. Render vector tiles (Planetiler example; tippecanoe shown below it):
java -jar planetiler.jar \
  --osm-file=berlin-cut.osm.pbf \
  --output=berlin.mbtiles \
  --minzoom=0 --maxzoom=14
# tippecanoe alternative:
#   tippecanoe -z14 -Z0 -rg -o berlin.mbtiles berlin-cut.osm.pbf

# 3. Pack into a single-file PMTiles archive (tiles stay gzip):
pmtiles convert berlin.mbtiles berlin.pmtiles

# 4. Install: copy berlin.pmtiles into the app's packs directory (Wi-Fi only),
#    then in-app: Settings → Offline Packs → the new pack shows name, bounds,
#    size, last-updated; press VERIFY (sha256) and DELETE as needed.
```

`make_pmtiles.sh` in this folder automates steps 1–3 given a bbox and an
archive URL.

## Attribution & licensing

Derived map data is © OpenStreetMap contributors, ODbL. The HUD shows the
attribution in-app (MapLibre attribution control + About screen) and in the
README. Redistribution rules for pack files follow ODbL — keep attribution
with any pack you share.