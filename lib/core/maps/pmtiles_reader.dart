import 'dart:io';
import 'dart:typed_data';

/// ---------------------------------------------------------------------------
/// Patch Batch 1 — Pure-Dart PMTiles v3 reader (spec: protomaps/PMTiles
/// spec/v3). Byte-range reads only: a local `.pmtiles` pack is opened through
/// [PmtilesSource]; nothing here ever touches the network, so zero per-fix
/// network calls and zero per-fix disk writes beyond the tile fetch itself.
///
/// Supported tile compressions: `none` (0x01) and `gzip` (0x02) — the two
/// forms the bundled generator script (scripts/pmtiles/) emits. Brotli/zstd
/// throw [PmtilesUnsupportedCompression] so a mis-packed file fails loudly
/// instead of rendering blank.
/// ---------------------------------------------------------------------------

enum PmtilesCompression {
  unknown(0x00),
  none(0x01),
  gzip(0x02),
  brotli(0x03),
  zstd(0x04);

  const PmtilesCompression(this.code);
  final int code;
}

class PmtilesUnsupportedCompression implements Exception {
  PmtilesUnsupportedCompression(this.compression);
  final PmtilesCompression compression;
  @override
  String toString() =>
      'PMTiles archive uses unsupported tile compression '
      '${compression.name}; regenerate with gzip or none '
      '(see scripts/pmtiles/README.md).';
}

/// Byte-range source abstraction. Memory for tests, file for device packs.
abstract class PmtilesSource {
  Future<int> get length;
  Future<Uint8List> read(int offset, int length);
}

class MemoryPmtilesSource implements PmtilesSource {
  MemoryPmtilesSource(this.bytes);
  final Uint8List bytes;
  @override
  Future<int> get length async => bytes.length;
  @override
  Future<Uint8List> read(int offset, int length) async {
    if (offset < 0 || offset + length > bytes.length) {
      throw RangeError('read out of bounds: $offset+$length > ${bytes.length}');
    }
    return Uint8List.sublistView(bytes, offset, offset + length);
  }
}

class FilePmtilesSource implements PmtilesSource {
  FilePmtilesSource(this.path);
  final String path;
  @override
  Future<int> get length async => File(path).lengthSync();
  @override
  Future<Uint8List> read(int offset, int length) async {
    final RandomAccessFile f = await File(path).open();
    try {
      await f.setPosition(offset);
      return await f.read(length);
    } finally {
      await f.close();
    }
  }
}

/// Cumulative TileID on the Hilbert series starting at zoom 0 (spec §4.1).
/// Verified against the spec table: z1 (0,0)=1 (0,1)=2 (1,1)=3 (1,0)=4;
/// z2 (0,0)=5 (1,0)=6 (1,1)=7 (0,1)=8.
int pmtilesTileId(int z, int x, int y) {
  final int n = 1 << z;
  int d = 0;
  int px = x;
  int py = y;
  for (int s = n >> 1; s > 0; s >>= 1) {
    final int rx = (px & s) > 0 ? 1 : 0;
    final int ry = (py & s) > 0 ? 1 : 0;
    d += s * s * ((3 * rx) ^ ry);
    if (ry == 0) {
      if (rx == 1) {
        px = s - 1 - px;
        py = s - 1 - py;
      }
      final int t = px;
      px = py;
      py = t;
    }
  }
  int base = 0;
  for (int i = 0; i < z; i++) {
    base = base * 4 + 1;
  }
  return base + d;
}

class PmtilesBounds {
  const PmtilesBounds({
    required this.westLon,
    required this.southLat,
    required this.eastLon,
    required this.northLat,
  });
  final double westLon;
  final double southLat;
  final double eastLon;
  final double northLat;

  bool contains(double lat, double lon) =>
      lat >= southLat &&
      lat <= northLat &&
      lon >= westLon &&
      lon <= eastLon;

  /// [sw.lng, sw.lat, ne.lng, ne.lat] for MapLibre VectorSourceProperties.
  List<double> toMaplibre() =>
      <double>[westLon, southLat, eastLon, northLat];
}

class PmtilesHeader {
  const PmtilesHeader({
    required this.version,
    required this.rootOffset,
    required this.rootLength,
    required this.metadataOffset,
    required this.metadataLength,
    required this.leafOffset,
    required this.leafLength,
    required this.tileDataOffset,
    required this.internalCompression,
    required this.tileCompression,
    required this.tileType,
    required this.minZoom,
    required this.maxZoom,
    required this.bounds,
    required this.centerZoom,
  });
  final int version;
  final int rootOffset;
  final int rootLength;
  final int metadataOffset;
  final int metadataLength;
  final int leafOffset;
  final int leafLength;
  final int tileDataOffset;
  final PmtilesCompression internalCompression;
  final PmtilesCompression tileCompression;
  final int tileType;
  final int minZoom;
  final int maxZoom;
  final PmtilesBounds bounds;
  final int centerZoom;
}

class _DirEntry {
  const _DirEntry(this.tileId, this.offset, this.length, this.runLength);
  final int tileId;
  final int offset;
  final int length;
  final int runLength; // 0 => leaf directory pointer.
}

class PmtilesArchive {
  PmtilesArchive._(this.source, this.header, List<_DirEntry> root)
      : _root = root;

  final PmtilesSource source;
  final PmtilesHeader header;
  final List<_DirEntry> _root;

  static Future<PmtilesArchive> open(PmtilesSource source) async {
    final Uint8List head = await source.read(0, 127);
    if (head.length < 127 ||
        head[0] != 0x50 ||
        head[1] != 0x4D ||
        head[2] != 0x54 ||
        head[3] != 0x69 ||
        head[4] != 0x6C ||
        head[5] != 0x65 ||
        head[6] != 0x73) {
      throw const FormatException('not a PMTiles archive (bad magic)');
    }
    final int version = head[7];
    if (version != 3) {
      throw FormatException('unsupported PMTiles version $version');
    }
    final PmtilesCompression ic =
        PmtilesCompression.values.firstWhere((PmtilesCompression c) =>
            c.code == head[97],);
    final PmtilesCompression tc =
        PmtilesCompression.values.firstWhere((PmtilesCompression c) =>
            c.code == head[98],);
    final PmtilesHeader header = PmtilesHeader(
      version: version,
      rootOffset: _u64(head, 8),
      rootLength: _u64(head, 16),
      metadataOffset: _u64(head, 24),
      metadataLength: _u64(head, 32),
      leafOffset: _u64(head, 40),
      leafLength: _u64(head, 48),
      tileDataOffset: _u64(head, 56),
      internalCompression: ic,
      tileCompression: tc,
      tileType: head[99],
      minZoom: head[100],
      maxZoom: head[101],
      bounds: PmtilesBounds(
        westLon: _posLon(head, 102),
        southLat: _posLat(head, 102),
        eastLon: _posLon(head, 110),
        northLat: _posLat(head, 110),
      ),
      centerZoom: head[118],
    );
    final Uint8List rootBytes =
        await source.read(header.rootOffset, header.rootLength);
    final List<_DirEntry> root = _decodeDirectory(rootBytes, ic);
    return PmtilesArchive._(source, header, root);
  }

  bool covers(double lat, double lon) => header.bounds.contains(lat, lon);

  /// Raw (compressed) tile bytes, or null when the archive lacks the tile.
  Future<Uint8List?> _tileBytesRaw(int z, int x, int y) async {
    if (z < header.minZoom || z > header.maxZoom) return null;
    final int id = pmtilesTileId(z, x, y);
    _DirEntry? current = _find(_root, id);
    while (current != null && current.runLength == 0) {
      // Leaf directory pointer: descend and search the leaf directory.
      final Uint8List leafBytes = await source.read(
        header.leafOffset + current.offset,
        current.length,
      );
      final List<_DirEntry> leaf =
          _decodeDirectory(leafBytes, header.internalCompression);
      current = _find(leaf, id);
    }
    if (current == null) return null;
    return source.read(header.tileDataOffset + current.offset, current.length);
  }

  /// Decompressed tile bytes (MVT for vector packs), or null when absent.
  Future<Uint8List?> tileBytes(int z, int x, int y) async {
    final Uint8List? raw = await _tileBytesRaw(z, x, y);
    if (raw == null) return null;
    switch (header.tileCompression) {
      case PmtilesCompression.none:
        return raw;
      case PmtilesCompression.gzip:
        return Uint8List.fromList(gzip.decode(raw));
      case PmtilesCompression.brotli:
      case PmtilesCompression.zstd:
      case PmtilesCompression.unknown:
        throw PmtilesUnsupportedCompression(header.tileCompression);
    }
  }

  static _DirEntry? _find(List<_DirEntry> dir, int id) {
    // Mirrors go-pmtiles FindTile: exact binary search, then the last
    // smaller entry covers its run (or, runLength==0, its leaf range).
    int m = 0;
    int n = dir.length - 1;
    while (m <= n) {
      final int k = (n + m) >> 1;
      final int cmp = id - dir[k].tileId;
      if (cmp > 0) {
        m = k + 1;
      } else if (cmp < 0) {
        n = k - 1;
      } else {
        return dir[k];
      }
    }
    if (n >= 0) {
      final _DirEntry e = dir[n];
      if (e.runLength == 0) return e;
      if (id - e.tileId < e.runLength) return e;
    }
    return null;
  }

  // --- header byte helpers --------------------------------------------------

  static int _u64(Uint8List b, int o) {
    int v = 0;
    for (int i = 7; i >= 0; i--) {
      v = (v << 8) | b[o + i];
    }
    return v;
  }

  static int _i32(Uint8List b, int o) {
    final int raw = _u64(b, o) & 0xFFFFFFFF;
    return raw < 0x80000000 ? raw : raw - 0x100000000;
  }

  static double _posLon(Uint8List b, int o) => _i32(b, o) / 10000000.0;
  static double _posLat(Uint8List b, int o) => _i32(b, o + 4) / 10000000.0;

  // --- directory codec (spec §4.2/§4.3) ------------------------------------

  static List<_DirEntry> _decodeDirectory(Uint8List bytes, PmtilesCompression ic) {
    final Uint8List data = switch (ic) {
      PmtilesCompression.none => bytes,
      PmtilesCompression.gzip => Uint8List.fromList(gzip.decode(bytes)),
      _ => throw PmtilesUnsupportedCompression(ic),
    };
    final _VarReader r = _VarReader(data);
    final int n = r.varint();
    final List<int> ids = <int>[];
    int last = 0;
    for (int i = 0; i < n; i++) {
      last += r.varint();
      ids.add(last);
    }
    final List<int> runs = <int>[];
    for (int i = 0; i < n; i++) {
      runs.add(r.varint());
    }
    final List<int> lengths = <int>[];
    for (int i = 0; i < n; i++) {
      lengths.add(r.varint());
    }
    final List<_DirEntry> out = <_DirEntry>[];
    int nextByte = 0;
    for (int i = 0; i < n; i++) {
      final int v = r.varint();
      final int offset;
      if (v == 0 && i > 0) {
        offset = nextByte;
      } else {
        offset = v - 1;
      }
      nextByte = offset + lengths[i];
      out.add(_DirEntry(ids[i], offset, lengths[i], runs[i]));
    }
    return out;
  }
}

class _VarReader {
  _VarReader(this.bytes);
  final Uint8List bytes;
  int _pos = 0;

  int varint() {
    int result = 0;
    int shift = 0;
    while (true) {
      final int b = bytes[_pos++];
      result |= (b & 0x7F) << shift;
      if ((b & 0x80) == 0) return result;
      shift += 7;
      if (shift > 63) throw const FormatException('varint overflow');
    }
  }
}

/// Little-endian varint writer (used by the test builder and any future
/// writer tooling shipped in-repo).
void writeVarint(BytesBuilder b, int value) {
  int v = value;
  while (v >= 0x80) {
    b.addByte(v & 0x7F | 0x80);
    v >>>= 7;
  }
  b.addByte(v);
}