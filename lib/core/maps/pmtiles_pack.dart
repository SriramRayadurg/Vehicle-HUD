import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import '../routing/providers.dart';
import 'pmtiles_reader.dart';

/// ---------------------------------------------------------------------------
/// Patch Batch 1 — PMTiles pack metadata + registry.
///
/// Packs live on local storage (scoped storage on Android, app documents on
/// iOS) and are installed ONLY through the Wi-Fi-only Offline Pack Manager.
/// The registry answers the two questions the HUD asks every tick without
/// touching disk: "does an installed pack cover this position?" and "which
/// style source URL should the map use?" — both O(1)/in-memory.
/// ---------------------------------------------------------------------------

class PmtilesPackInfo {
  const PmtilesPackInfo({
    required this.id,
    required this.name,
    required this.path,
    required this.sizeBytes,
    required this.updatedAt,
    required this.bounds,
    required this.checksumSha256,
    this.minZoom = 0,
    this.maxZoom = 14,
  });

  final String id;
  final String name;

  /// Absolute local path of the `.pmtiles` file.
  final String path;
  final int sizeBytes;
  final DateTime updatedAt;
  final PmtilesBounds bounds;

  /// Hex sha256 of the whole archive, computed at install time; the pack
  /// manager's VERIFY action recomputes it (one-shot, never per-fix).
  final String checksumSha256;
  final int minZoom;
  final int maxZoom;
}

/// One-shot integrity check: sha256 over the file in 256 KiB chunks.
Future<bool> verifyPmtilesIntegrity(PmtilesPackInfo pack) async {
  final String actual = await sha256File(pack.path);
  return actual == pack.checksumSha256.toLowerCase();
}

class PmtilesPackRegistry {
  PmtilesPackRegistry({List<PmtilesPackInfo>? initial})
      : _packs = <String, PmtilesPackInfo>{
          for (final PmtilesPackInfo p in initial ?? const <PmtilesPackInfo>[]) p.id: p,
        };

  final Map<String, PmtilesPackInfo> _packs;
  final Map<String, PmtilesArchive> _open = <String, PmtilesArchive>{};

  List<PmtilesPackInfo> get packs => _packs.values.toList(growable: false);

  void add(PmtilesPackInfo pack) => _packs[pack.id] = pack;

  void remove(String id) {
    _packs.remove(id);
    _open.remove(id);
  }

  /// First installed pack whose bounds contain (lat, lon); null => the HUD
  /// falls back to the Eco vector-only strip (spec: missing pack = eco).
  PmtilesPackInfo? covering(double lat, double lon) {
    for (final PmtilesPackInfo p in _packs.values) {
      if (p.bounds.contains(lat, lon)) return p;
    }
    return null;
  }

  /// `pmtiles://` source URL MapLibre Native resolves against the local file.
  String sourceUrlFor(PmtilesPackInfo pack) => 'pmtiles://${pack.path}';

  /// Cached archive handle (opened lazily; byte-range reads only).
  Future<PmtilesArchive?> archiveFor(PmtilesPackInfo pack) async {
    final PmtilesArchive? cached = _open[pack.id];
    if (cached != null) return cached;
    final PmtilesArchive archive =
        await PmtilesArchive.open(FilePmtilesSource(pack.path));
    _open[pack.id] = archive;
    return archive;
  }
}

/// Bridges the PMTiles reader into the existing [MapTileProvider] interface
/// (lib/core/routing/providers.dart) with a small in-memory tile cache, so
/// any consumer that speaks MapTileProvider can use PMTiles packs.
class PmtilesMapTileProvider implements MapTileProvider {
  PmtilesMapTileProvider({required this.pack, required this.registry});

  final PmtilesPackInfo pack;
  final PmtilesPackRegistry registry;
  final Map<int, Uint8List> _cache = <int, Uint8List>{};

  @override
  String get name => 'PMTiles ${pack.name}';

  @override
  Uint8List? cachedTile({required int z, required int x, required int y}) =>
      _cache[pmtilesTileId(z, x, y)];

  /// Async warm-up for the tiles around (lat, lon) at [zoom]; called on
  /// pack install / route load — never per fix.
  Future<void> prefetch({
    required double lat,
    required double lon,
    required int zoom,
    int radiusTiles = 2,
  }) async {
    final PmtilesArchive? archive = await registry.archiveFor(pack);
    if (archive == null) return;
    final int n = 1 << zoom;
    final int tx = ((lon + 180.0) / 360.0 * n).floor();
    final double latRad = lat * math.pi / 180.0;
    final int ty = ((1.0 -
                math.log(math.tan(math.pi / 4.0 + latRad / 2.0)) / math.pi) *
            n)
        .floor();
    for (int dy = -radiusTiles; dy <= radiusTiles; dy++) {
      for (int dx = -radiusTiles; dx <= radiusTiles; dx++) {
        final int x = tx + dx;
        final int y = ty + dy;
        if (x < 0 || y < 0 || x >= n || y >= n) continue;
        final int key = pmtilesTileId(zoom, x, y);
        if (_cache.containsKey(key)) continue;
        final Uint8List? bytes = await archive.tileBytes(zoom, x, y);
        if (bytes != null) _cache[key] = bytes;
      }
    }
  }
}

/// Minimal SHA-256 (FIPS 180-4) — no third-party crypto dependency.
Future<String> sha256File(String path) async {
  final File f = File(path);
  final int len = await f.length();
  final RandomAccessFile raf = await f.open();
  final Sha256 ctx = Sha256();
  const int chunk = 256 * 1024;
  try {
    int off = 0;
    while (off < len) {
      final int n = (len - off) < chunk ? (len - off) : chunk;
      final Uint8List buf = await raf.read(n);
      ctx.update(buf);
      off += n;
    }
  } finally {
    await raf.close();
  }
  return ctx.hexDigest();
}

class Sha256 {
  Sha256() : _h = <int>[
    0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a,
    0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19,
  ];

  final List<int> _h;
  final BytesBuilder _buf = BytesBuilder();
  int _len = 0;

  static const List<int> _k = <int>[
    0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1,
    0x923f82a4, 0xab1c5ed5, 0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3,
    0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174, 0xe49b69c1, 0xefbe4786,
    0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
    0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147,
    0x06ca6351, 0x14292967, 0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13,
    0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85, 0xa2bfe8a1, 0xa81a664b,
    0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
    0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a,
    0x5b9cca4f, 0x682e6ff3, 0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208,
    0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
  ];

  void update(Uint8List data) {
    _len += data.length;
    _buf.add(data);
    final Uint8List all = _buf.toBytes();
    final int complete = (all.length - (all.length % 64));
    if (complete > 0) {
      for (int i = 0; i < complete; i += 64) {
        _compress(Uint8List.sublistView(all, i, i + 64));
      }
      _buf.clear();
      _buf.add(Uint8List.sublistView(all, complete));
    }
  }

  String hexDigest() {
    final Uint8List tail = _buf.toBytes();
    final int bitLen = _len * 8;
    final BytesBuilder pad = BytesBuilder()..add(tail)..addByte(0x80);
    while (pad.length % 64 != 56) {
      pad.addByte(0);
    }
    for (int i = 7; i >= 0; i--) {
      pad.addByte((bitLen >> (i * 8)) & 0xFF);
    }
    final Uint8List all = pad.toBytes();
    for (int i = 0; i < all.length; i += 64) {
      _compress(Uint8List.sublistView(all, i, i + 64));
    }
    final StringBuffer sb = StringBuffer();
    for (final int h in _h) {
      sb.write(h.toRadixString(16).padLeft(8, '0'));
    }
    return sb.toString();
  }

  void _compress(Uint8List block) {
    final List<int> w = List<int>.filled(64, 0);
    final ByteData bd = ByteData.sublistView(block);
    for (int i = 0; i < 16; i++) {
      w[i] = bd.getUint32(i * 4, Endian.big);
    }
    for (int i = 16; i < 64; i++) {
      final int s0 = _ror(w[i - 15], 7) ^ _ror(w[i - 15], 18) ^ (w[i - 15] >> 3);
      final int s1 = _ror(w[i - 2], 17) ^ _ror(w[i - 2], 19) ^ (w[i - 2] >> 10);
      w[i] = (w[i - 16] + s0 + w[i - 7] + s1) & 0xFFFFFFFF;
    }
    int a = _h[0], b = _h[1], c = _h[2], d = _h[3];
    int e = _h[4], f = _h[5], g = _h[6], h = _h[7];
    for (int i = 0; i < 64; i++) {
      final int s1 = _ror(e, 6) ^ _ror(e, 11) ^ _ror(e, 25);
      final int ch = (e & f) ^ (~e & g);
      final int t1 = (h + s1 + ch + _k[i] + w[i]) & 0xFFFFFFFF;
      final int s0 = _ror(a, 2) ^ _ror(a, 13) ^ _ror(a, 22);
      final int maj = (a & b) ^ (a & c) ^ (b & c);
      final int t2 = (s0 + maj) & 0xFFFFFFFF;
      h = g; g = f; f = e; e = (d + t1) & 0xFFFFFFFF;
      d = c; c = b; b = a; a = (t1 + t2) & 0xFFFFFFFF;
    }
    _h[0] = (_h[0] + a) & 0xFFFFFFFF;
    _h[1] = (_h[1] + b) & 0xFFFFFFFF;
    _h[2] = (_h[2] + c) & 0xFFFFFFFF;
    _h[3] = (_h[3] + d) & 0xFFFFFFFF;
    _h[4] = (_h[4] + e) & 0xFFFFFFFF;
    _h[5] = (_h[5] + f) & 0xFFFFFFFF;
    _h[6] = (_h[6] + g) & 0xFFFFFFFF;
    _h[7] = (_h[7] + h) & 0xFFFFFFFF;
  }

  static int _ror(int x, int n) =>
      ((x >> n) | (x << (32 - n))) & 0xFFFFFFFF;
}