import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:windshield_hud/core/maps/hud_map_style.dart';
import 'package:windshield_hud/core/maps/pmtiles_pack.dart';
import 'package:windshield_hud/core/maps/pmtiles_reader.dart';
import 'package:windshield_hud/hud/renderer/hud_map_panel.dart';
import 'package:windshield_hud/hud/renderer/hud_state.dart';

// ---------------------------------------------------------------------------
// In-memory PMTiles v3 writer (test-only): builds spec-conformant archives so
// the reader is exercised end-to-end without any fabricated binaries.
// ---------------------------------------------------------------------------

Uint8List _gzip(Uint8List data) => Uint8List.fromList(gzip.encode(data));

Uint8List _buildArchive({
  required int tileCompression, // 1=none 2=gzip 4=zstd (fail path)
  required List<int> tileIds,
  required Map<int, String> payloads,
  int minZoom = 0,
  int maxZoom = 14,
}) {
  final List<int> orderedIds = List<int>.of(tileIds)..sort();
  final BytesBuilder root = BytesBuilder();
  final BytesBuilder tiles = BytesBuilder();
  final List<int> lengths = <int>[];
  final List<int> offsets = <int>[];
  int cursor = 0;
  for (final int id in orderedIds) {
    final Uint8List raw = Uint8List.fromList(utf8.encode(payloads[id]!));
    final Uint8List stored =
        tileCompression == 2 ? Uint8List.fromList(_gzip(raw)) : raw;
    lengths.add(stored.length);
    offsets.add(cursor);
    cursor += stored.length;
    tiles.add(stored);
  }
  // Directory: n, id deltas, runs, lengths, offsets.
  writeVarint(root, orderedIds.length);
  int last = 0;
  for (final int id in orderedIds) {
    writeVarint(root, id - last);
    last = id;
  }
  for (int i = 0; i < orderedIds.length; i++) {
    writeVarint(root, 1); // run length
  }
  for (final int l in lengths) {
    writeVarint(root, l);
  }
  for (int i = 0; i < orderedIds.length; i++) {
    writeVarint(root, i == 0 ? offsets[i] + 1 : 0);
  }
  final Uint8List rootBytes = root.toBytes();
  final Uint8List tileBytes = tiles.toBytes();
  const int rootOffset = 127;
  final int tileDataOffset = rootOffset + rootBytes.length;

  final Uint8List header = Uint8List(127);
  header.setAll(0, utf8.encode('PMTiles'));
  header[7] = 3;
  final ByteData bd = ByteData.sublistView(header);
  void u64(int off, int v) => bd.setUint64(off, v, Endian.little);
  u64(8, rootOffset);
  u64(16, rootBytes.length);
  u64(24, 0); // metadata offset/len unused by the reader
  u64(32, 0);
  u64(40, tileDataOffset + tileBytes.length); // leaf offset (unused)
  u64(48, 0);
  u64(56, tileDataOffset);
  u64(64, tileBytes.length);
  u64(72, orderedIds.length);
  u64(80, orderedIds.length);
  u64(88, orderedIds.length);
  header[96] = 1; // clustered
  header[97] = 1; // internal compression: none
  header[98] = tileCompression;
  header[99] = 1; // mvt
  header[100] = minZoom;
  header[101] = maxZoom;
  bd.setInt32(102, 130000000, Endian.little); // west lon 13.0
  bd.setInt32(106, 523000000, Endian.little); // south lat 52.3
  bd.setInt32(110, 138000000, Endian.little); // east lon 13.8
  bd.setInt32(114, 527000000, Endian.little); // north lat 52.7
  header[118] = 0;
  return Uint8List.fromList(<int>[...header, ...rootBytes, ...tileBytes]);
}

Map<int, String> _z1Payloads() {
  final Map<int, String> m = <int, String>{};
  for (final List<int> xy in <List<int>>[
    <int>[0, 0],
    <int>[0, 1],
    <int>[1, 1],
    <int>[1, 0],
  ]) {
    final int id = pmtilesTileId(1, xy[0], xy[1]);
    m[id] = 'payload-$id';
  }
  return m;
}

void main() {
  group('pmtiles reader (spec v3)', () {
    test('header parses: version, compression, bounds, zooms', () async {
      final PmtilesArchive archive = await PmtilesArchive.open(
        MemoryPmtilesSource(
          _buildArchive(
            tileCompression: 2,
            tileIds: _z1Payloads().keys.toList(),
            payloads: _z1Payloads(),
          ),
        ),
      );
      expect(archive.header.version, 3);
      expect(archive.header.tileCompression, PmtilesCompression.gzip);
      expect(archive.header.minZoom, 0);
      expect(archive.header.maxZoom, 14);
      expect(archive.header.bounds.westLon, closeTo(13.0, 1e-9));
      expect(archive.header.bounds.southLat, closeTo(52.3, 1e-9));
      expect(archive.header.bounds.eastLon, closeTo(13.8, 1e-9));
      expect(archive.header.bounds.northLat, closeTo(52.7, 1e-9));
      expect(archive.covers(52.5, 13.4), isTrue);
      expect(archive.covers(53.5, 14.4), isFalse);
    });

    test('gzip tiles round-trip; missing tiles return null', () async {
      final Map<int, String> payloads = _z1Payloads();
      final PmtilesArchive archive = await PmtilesArchive.open(
        MemoryPmtilesSource(
          _buildArchive(tileCompression: 2, tileIds: payloads.keys.toList(), payloads: payloads),
        ),
      );
      // z1 Hilbert order: (0,0)=1 (0,1)=2 (1,1)=3 (1,0)=4.
      expect(utf8.decode((await archive.tileBytes(1, 0, 0))!), 'payload-1');
      expect(utf8.decode((await archive.tileBytes(1, 0, 1))!), 'payload-2');
      expect(utf8.decode((await archive.tileBytes(1, 1, 1))!), 'payload-3');
      expect(utf8.decode((await archive.tileBytes(1, 1, 0))!), 'payload-4');
      // Zoom below min or absent tiles => null (Eco fallback path).
      expect(await archive.tileBytes(0, 0, 0), isNull);
      expect(await archive.tileBytes(15, 0, 0), isNull);
    });

    test('unsupported compression fails loudly, never renders blank',
        () async {
      final Map<int, String> payloads = _z1Payloads();
      final PmtilesArchive archive = await PmtilesArchive.open(
        MemoryPmtilesSource(
          _buildArchive(tileCompression: 4, tileIds: payloads.keys.toList(), payloads: payloads),
        ),
      );
      expect(
        () => archive.tileBytes(1, 0, 0),
        throwsA(isA<PmtilesUnsupportedCompression>()),
      );
    });

    test('TileID matches the spec table', () {
      expect(pmtilesTileId(1, 0, 0), 1);
      expect(pmtilesTileId(1, 0, 1), 2);
      expect(pmtilesTileId(1, 1, 1), 3);
      expect(pmtilesTileId(1, 1, 0), 4);
      expect(pmtilesTileId(2, 0, 0), 5);
      expect(pmtilesTileId(2, 1, 0), 6);
      expect(pmtilesTileId(2, 1, 1), 7);
      expect(pmtilesTileId(2, 0, 1), 8);
    });

    test('sha256 matches the FIPS 180-4 known vector and verifies packs',
        () async {
      final Directory dir = await Directory.systemTemp.createTemp('pmt');
      final File f = File('${dir.path}/abc.bin');
      await f.writeAsString('abc');
      expect(
        await sha256File(f.path),
        'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
      );
      final PmtilesPackInfo pack = PmtilesPackInfo(
        id: 'berlin',
        name: 'Berlin',
        path: f.path,
        sizeBytes: 3,
        updatedAt: DateTime.fromMillisecondsSinceEpoch(0),
        bounds: const PmtilesBounds(
          westLon: 13, southLat: 52.3, eastLon: 13.8, northLat: 52.7,
        ),
        checksumSha256:
            'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
      );
      expect(await verifyPmtilesIntegrity(pack), isTrue);
      final PmtilesPackInfo bad = PmtilesPackInfo(
        id: pack.id, name: pack.name, path: f.path, sizeBytes: 3,
        updatedAt: pack.updatedAt, bounds: pack.bounds,
        checksumSha256: '0' * 64,
      );
      expect(await verifyPmtilesIntegrity(bad), isFalse);
      await dir.delete(recursive: true);
    });
  });

  group('registry + eco fallback gating', () {
    test('covering() returns the pack only inside its bounds', () {
      final PmtilesPackRegistry registry = PmtilesPackRegistry(
        initial: <PmtilesPackInfo>[
          PmtilesPackInfo(
            id: 'berlin', name: 'Berlin', path: '/x', sizeBytes: 1,
            updatedAt: DateTime.now(),
            bounds: const PmtilesBounds(
              westLon: 13, southLat: 52.3, eastLon: 13.8, northLat: 52.7,
            ),
            checksumSha256: 'a',
          ),
        ],
      );
      expect(registry.covering(52.5, 13.4), isNotNull);
      expect(registry.covering(53.9, 13.4), isNull);
      expect(registry.sourceUrlFor(registry.packs.first), 'pmtiles:///x');
    });

    test('map renders only at Full density with pack + position + no eco',
        () {
      const PmtilesPackInfo? pack = null;
      expect(
        hudMapShouldRender(
          fullDensity: true, pack: pack, latitude: 52.5, ecoLockActive: false,
        ),
        isFalse,
      );
      // Without a pack the Eco vector strip must render (painter fallback).
      expect(
        hudMapShouldRender(
          fullDensity: false, pack: null, latitude: null, ecoLockActive: false,
        ),
        isFalse,
      );
      expect(
        hudMapShouldRender(
          fullDensity: true, pack: null, latitude: 52.5, ecoLockActive: true,
        ),
        isFalse,
      );
    });
  });

  group('HUD map style invariants', () {
    test('2D-only: no extrusion/hillshade/sky/symbol layers in any variant',
        () {
      for (final HudMapStyleVariant v in HudMapStyleVariant.values) {
        final Map<String, Object?> style = buildHudMapStyle(
          variant: v, sourceUrl: 'pmtiles:///x.pmtiles',
        );
        final List<Object?> layers = style['layers']! as List<Object?>;
        for (final Object? l in layers) {
          final String type = (l! as Map<String, Object?>)['type']! as String;
          expect(
            type,
            isNot(anyOf('fill-extrusion', 'hillshade', 'sky', 'symbol')),
            reason: '$v must stay flat 2D / label-free',
          );
        }
      }
    });

    test('night optics are pure #000000; NV ramps monochrome; colorblind pair',
        () {
      Map<String, Object?> styleFor(HudMapStyleVariant v) =>
          buildHudMapStyle(variant: v, sourceUrl: 'pmtiles:///x.pmtiles');

      String bgColor(HudMapStyleVariant v) {
        final List<Object?> layers = styleFor(v)['layers']! as List<Object?>;
        final Map<String, Object?> bg = layers.first! as Map<String, Object?>;
        return ((bg['paint']! as Map<String, Object?>)['background-color']!
            as String);
      }

      expect(bgColor(HudMapStyleVariant.nightOled), '#000000');
      expect(bgColor(HudMapStyleVariant.nightVisionAmber), '#000000');
      expect(bgColor(HudMapStyleVariant.nightVisionRed), '#000000');
      expect(bgColor(HudMapStyleVariant.colorblindSafe), '#000000');
      expect(bgColor(HudMapStyleVariant.dayHighContrast), '#ECEFF1');

      // Amber NV: every color in the amber ramp (monochrome, scotopic-safe).
      const Set<String> amberRamp = <String>{
        '#000000', '#140C00', '#7A4E00', '#FFC400',
      };
      final Map<String, Object?> amber =
          styleFor(HudMapStyleVariant.nightVisionAmber);
      for (final Object? l in amber['layers']! as List<Object?>) {
        final Object? paint = (l! as Map<String, Object?>)['paint'];
        if (paint is Map<String, Object?>) {
          for (final Object? c in <Object?>[paint['line-color'], paint['fill-color']]) {
            if (c is String) expect(amberRamp, contains(c));
          }
        }
      }

      // Colorblind-safe: amber + cyan alert pair present.
      final String json = jsonEncode(styleFor(HudMapStyleVariant.colorblindSafe));
      expect(json, contains('#FFB000'));
      expect(json, contains('#00E5FF'));

      // Attribution always carried (ODbL).
      final Map<String, Object?> sources =
          styleFor(HudMapStyleVariant.dayHighContrast)['sources']!
              as Map<String, Object?>;
      expect(
        (sources[kHudMapSourceId]! as Map<String, Object?>)['attribution'],
        kOsmAttribution,
      );
    });

    test('variant picker mirrors HUD optics', () {
      expect(
        hudMapVariantFor(nightOrMirror: true, nightVisionTint: 'none', colorblindPalette: false),
        HudMapStyleVariant.nightOled,
      );
      expect(
        hudMapVariantFor(nightOrMirror: false, nightVisionTint: 'amber', colorblindPalette: true),
        HudMapStyleVariant.nightVisionAmber,
      );
      expect(
        hudMapVariantFor(nightOrMirror: true, nightVisionTint: 'red', colorblindPalette: false),
        HudMapStyleVariant.nightVisionRed,
      );
      expect(
        hudMapVariantFor(nightOrMirror: false, nightVisionTint: 'none', colorblindPalette: true),
        HudMapStyleVariant.colorblindSafe,
      );
      expect(
        hudMapVariantFor(nightOrMirror: false, nightVisionTint: 'none', colorblindPalette: false),
        HudMapStyleVariant.dayHighContrast,
      );
    });
  });

  group('state carries position for the map strip', () {
    test('HudRenderState exposes nullable lat/lon', () {
      const HudRenderState s = HudRenderState(latitude: 52.5, longitude: 13.4);
      expect(s.latitude, 52.5);
      expect(s.longitude, 13.4);
      const HudRenderState empty = HudRenderState();
      expect(empty.latitude, isNull);
      expect(empty.longitude, isNull);
    });
  });
}