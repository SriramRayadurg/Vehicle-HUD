import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../../hud/renderer/hud_state.dart';

/// ---------------------------------------------------------------------------
/// Batch 3 — Pluggable data providers (map / speed limit / POI / hazards).
///
/// No vendor is hard-wired (docs/ARCHITECTURE.md §7): every feed is an
/// interface with an offline/stub implementation here, so API keys, quotas and
/// regional restrictions stay deployment decisions, never code decisions.
///
/// LICENSING / REGIONAL CAVEATS (must be re-read before enabling a vendor):
///  * OSM-derived packs: ODbL — attribution + share-alike for derived data.
///  * HERE / TomTom / Mapbox: keys + quotas; offline redistribution of their
///    tiles inside pack files needs a negotiated license.
///  * Speed limits: open coverage is patchy outside the EU/US — the badge must
///    degrade to "no data", never guess.
///  * Speed-camera positions: restricted redistribution in several countries
///    (e.g. France publishes zones only). Per-region enable flags required.
/// ---------------------------------------------------------------------------

@immutable
class PoiRecord {
  const PoiRecord({
    required this.id,
    required this.label,
    required this.latitude,
    required this.longitude,
  });

  final String id;

  /// Short HUD chip label, e.g. FUEL / EV / REST.
  final String label;
  final double latitude;
  final double longitude;
}

/// Speed-limit feed. Returns null when there is no data (badge hides).
abstract class SpeedLimitProvider {
  String get name;

  /// Null => no coverage at this position. MUST NOT block: implementations
  /// are offline-first; any network path is batched, never per-fix.
  double? limitAt(double lat, double lon);
}

/// POI feed for the next-highway-POI chip.
abstract class PoiProvider {
  String get name;

  /// Nearest POI of [label] ahead along the route corridor; null if none.
  PoiRecord? nearest({required double lat, required double lon, required String label});
}

/// Vector map tile feed for the compact map strip. Offline-first: tiles come
/// from prefetched packs (Batch 3 pack manager); network fetch is Wi-Fi-only
/// and user-initiated, never per-fix.
abstract class MapTileProvider {
  String get name;

  /// Returns cached tile bytes for z/x/y, or null when the pack lacks it.
  /// No network I/O on this path — the pack manager owns downloads.
  Uint8List? cachedTile({required int z, required int x, required int y});
}

/// Offline stub backed by an in-memory table (used by the replay harness and
/// the demo). Production vendors implement the same interfaces.
class OfflineSpeedLimitProvider implements SpeedLimitProvider {
  OfflineSpeedLimitProvider({required Map<String, double> cellLimitsKmh})
      : _cells = cellLimitsKmh;

  final Map<String, double> _cells; // geohash-prefix -> limit

  @override
  String get name => 'Offline limit index';

  @override
  double? limitAt(double lat, double lon) {
    // Longest-prefix match on a coarse grid (demo-grade; production uses the
    // prefetched corridor index).
    for (int prefix = 5; prefix >= 3; prefix--) {
      final String key = _prefix(lat, lon, prefix);
      final double? v = _cells[key];
      if (v != null) return v;
    }
    return null;
  }

  static String _prefix(double lat, double lon, int n) {
    // Simple degree-grid prefix (not geohash) — good enough for the stub.
    return '${lat.toStringAsFixed(n)},${lon.toStringAsFixed(n)}';
  }
}

/// Offline POI stub with linear scan (corridor-scale data only).
class OfflinePoiProvider implements PoiProvider {
  OfflinePoiProvider({required List<PoiRecord> pois}) : _pois = pois;

  final List<PoiRecord> _pois;

  @override
  String get name => 'Offline POI index';

  @override
  PoiRecord? nearest({
    required double lat,
    required double lon,
    required String label,
  }) {
    PoiRecord? best;
    double bestD = double.infinity;
    for (final PoiRecord p in _pois) {
      if (p.label != label) continue;
      final double d = _haversine(lat, lon, p.latitude, p.longitude);
      if (d < bestD) {
        bestD = d;
        best = p;
      }
    }
    return best;
  }

  static double _haversine(double la1, double lo1, double la2, double lo2) {
    const double r = 6371008.8;
    final double dLat = (la2 - la1) * math.pi / 180;
    final double dLon = (lo2 - lo1) * math.pi / 180;
    final double a = math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(la1 * math.pi / 180) *
            math.cos(la2 * math.pi / 180) *
            math.sin(dLon / 2) *
            math.sin(dLon / 2);
    return 2 * r * math.atan2(math.sqrt(a), math.sqrt(1 - a));
  }
}

/// Hazard feed adapter interface (offline bundle now; pluggable live feed
/// later with per-region enable flags).
abstract class HazardFeedAdapter {
  String get name;

  /// Whether this feed is allowed in the current region (camera-data law).
  bool enabledInRegion(String countryCode);

  List<HazardRecordView> hazardsNear(double lat, double lon, double radiusMeters);
}

@immutable
class HazardRecordView {
  const HazardRecordView({
    required this.id,
    required this.kind,
    required this.latitude,
    required this.longitude,
  });

  final String id;
  final HazardKind kind;
  final double latitude;
  final double longitude;
}
