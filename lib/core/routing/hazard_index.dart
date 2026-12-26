import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../../hud/renderer/hud_state.dart';
import '../sensors/gnss_models.dart';

/// ---------------------------------------------------------------------------
/// Batch 3 — Geohash spatial index for hazards / tolls / cameras.
///
/// Chosen over a full R-tree for the offline bundle: geohash cells give
/// O(1) cell lookup + 8-neighbor union with zero dependency weight, which is
/// the right size for a few thousand corridor features. The provider interface
/// keeps the data source pluggable (offline bundle now, live feed adapter
/// later — see docs/ARCHITECTURE.md §7 regional caveats).
/// ---------------------------------------------------------------------------

const String _base32 = '0123456789bcdefghjkmnpqrstuvwxyz';

/// Standard geohash encoding (lat/lon interleaved base32).
String encodeGeohash(double lat, double lon, {int precision = 6}) {
  double latMin = -90, latMax = 90, lonMin = -180, lonMax = 180;
  final StringBuffer sb = StringBuffer();
  bool even = true;
  int bit = 0;
  int ch = 0;
  while (sb.length < precision) {
    if (even) {
      final double mid = (lonMin + lonMax) / 2;
      if (lon > mid) {
        ch = ch * 2 + 1;
        lonMin = mid;
      } else {
        ch = ch * 2;
        lonMax = mid;
      }
    } else {
      final double mid = (latMin + latMax) / 2;
      if (lat > mid) {
        ch = ch * 2 + 1;
        latMin = mid;
      } else {
        ch = ch * 2;
        latMax = mid;
      }
    }
    even = !even;
    bit++;
    if (bit == 5) {
      sb.write(_base32[ch]);
      bit = 0;
      ch = 0;
    }
  }
  return sb.toString();
}

/// Approximate geohash cell dimensions for a precision (meters).
({double latM, double lonM}) geohashCellMeters(int precision, double lat) {
  final int bits = precision * 5;
  final int lonBits = (bits / 2).ceil();
  final int latBits = bits ~/ 2;
  final double lonM = 40075016.686 / math.pow(2, lonBits);
  final double latM =
      (180 / math.pow(2, latBits)) * (math.pi / 180) * 6371008.8;
  return (latM: latM, lonM: lonM * math.cos(lat * math.pi / 180));
}

@immutable
class HazardRecord {
  const HazardRecord({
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

class HazardIndex {
  HazardIndex(Iterable<HazardRecord> records) {
    for (final HazardRecord r in records) {
      _cells
          .putIfAbsent(
            encodeGeohash(r.latitude, r.longitude, precision: _precision),
            () => <HazardRecord>[],
          )
          .add(r);
    }
  }

  final Map<String, List<HazardRecord>> _cells = <String, List<HazardRecord>>{};

  static const int _precision = 5; // ~4.8 km x 4.8 km cells: corridor scale

  /// Records in the cell containing (lat, lon) plus its 8 neighbors.
  List<HazardRecord> query(double lat, double lon) {
    final ({double latM, double lonM}) cell =
        geohashCellMeters(_precision, lat);
    final Set<String> seen = <String>{};
    final List<HazardRecord> out = <HazardRecord>[];
    for (final double dLat in <double>[-cell.latM, 0, cell.latM]) {
      for (final double dLon in <double>[-cell.lonM, 0, cell.lonM]) {
        final String key =
            encodeGeohash(lat + dLat, lon + dLon, precision: _precision);
        if (seen.add(key)) {
          final List<HazardRecord>? records = _cells[key];
          if (records != null) out.addAll(records);
        }
      }
    }
    return out;
  }

  int get length =>
      _cells.values.fold(0, (int s, List<HazardRecord> l) => s + l.length);
}

/// Speed-scaled lead-time alert engine: warnings fire early enough to react
/// at the current speed.
///  * critical (roadblock, sharp curve): 8 s of travel, min 250 m
///  * warning  (bump, pothole, camera):  5 s of travel, min 150 m
///  * info     (toll plaza):             10 s of travel, min 400 m
class HazardAlertEngine {
  HazardAlertEngine({required this.index, this.maxLookaheadMeters = 2500});

  final HazardIndex index;
  final double maxLookaheadMeters;

  /// Ids currently alerted (dedupe); re-arm once the vehicle is past them.
  final Set<String> _active = <String>{};

  static double leadMeters(HazardSeverity severity, double speedKmh) {
    final double seconds = switch (severity) {
      HazardSeverity.critical => 8,
      HazardSeverity.warning => 5,
      HazardSeverity.info => 10,
    };
    final double minM = switch (severity) {
      HazardSeverity.critical => 250,
      HazardSeverity.warning => 150,
      HazardSeverity.info => 400,
    };
    final double speedMetersPerSec = speedKmh / 3.6;
    return math.max(minM, speedMetersPerSec * seconds);
  }

  /// Nearest-first alerts active at (lat, lon, speed). Sorted by distance.
  List<HazardAlert> alertsAt({
    required double lat,
    required double lon,
    required double speedKmh,
  }) {
    final List<HazardAlert> alerts = <HazardAlert>[];
    for (final HazardRecord r in index.query(lat, lon)) {
      final double d = haversineMeters(lat, lon, r.latitude, r.longitude);
      final double lead = leadMeters(hazardSeverity[r.kind]!, speedKmh);
      if (d <= lead && d <= maxLookaheadMeters) {
        _active.add(r.id);
        alerts.add(HazardAlert(kind: r.kind, distanceMeters: d));
      } else if (d > lead * 1.5) {
        _active.remove(r.id); // passed / out of range: re-arm later
      }
    }
    alerts.sort((HazardAlert a, HazardAlert b) =>
        a.distanceMeters.compareTo(b.distanceMeters),);
    return alerts;
  }

  /// Ids currently alerted (for audio-cue dedupe).
  Set<String> get activeIds => Set<String>.unmodifiable(_active);
}
