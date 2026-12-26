import 'package:flutter/foundation.dart';

import '../../hud/renderer/hud_state.dart';

/// ---------------------------------------------------------------------------
/// Batch 3 — Corridor average-speed zone tracker (spec item 2 / 11).
///
/// A zone is a stretch of road [startMeters, endMeters) along the route with
/// a legal average-speed limit (common on toll corridors and test zones).
/// The tracker runs the zone average (zone length / elapsed time inside) and
/// issues a verdict when the zone is exited. Pure + distance/time injected.
/// ---------------------------------------------------------------------------

@immutable
class SpeedZone {
  const SpeedZone({
    required this.id,
    required this.limitKmh,
    required this.startMeters,
    required this.endMeters,
  });

  final String id;
  final double limitKmh;
  final double startMeters;
  final double endMeters;

  double get lengthMeters => endMeters - startMeters;

  bool contains(double routeMeters) =>
      routeMeters >= startMeters && routeMeters < endMeters;
}

@immutable
class ZoneVerdict {
  const ZoneVerdict({
    required this.zone,
    required this.runningAverageKmh,
    required this.overLimit,
  });

  final SpeedZone zone;
  final double runningAverageKmh;
  final bool overLimit;
}

class AvgSpeedZoneTracker {
  AvgSpeedZoneTracker({required this.zones});

  final List<SpeedZone> zones;

  final Map<String, ({double entryMeters, DateTime entryAt})> _inside =
      <String, ({double entryMeters, DateTime entryAt})>{};
  final List<ZoneVerdict> _completed = <ZoneVerdict>[];

  List<ZoneVerdict> get completedVerdicts => List<ZoneVerdict>.unmodifiable(_completed);

  /// The zone currently being driven (null outside zones).
  AvgSpeedZone? update({
    required double routeMeters,
    required double speedKmh,
    required DateTime now,
  }) {
    for (final SpeedZone z in zones) {
      final bool active = _inside.containsKey(z.id);
      if (z.contains(routeMeters) && !active) {
        _inside[z.id] = (entryMeters: routeMeters, entryAt: now);
      } else if (!z.contains(routeMeters) && active) {
        final ({double entryMeters, DateTime entryAt}) entry = _inside.remove(z.id)!;
        final double elapsedH =
            now.difference(entry.entryAt).inMilliseconds / 3600000.0;
        if (elapsedH <= 0) continue;
        final double avg = z.lengthMeters / 1000.0 / elapsedH;
        _completed.add(ZoneVerdict(
          zone: z,
          runningAverageKmh: avg,
          overLimit: avg > z.limitKmh,
        ),);
      }
    }

    // Live running average for the zone we are inside (nearest one).
    for (final MapEntry<String, ({double entryMeters, DateTime entryAt})> e
        in _inside.entries) {
      final SpeedZone z = zones.firstWhere((SpeedZone z) => z.id == e.key);
      if (!z.contains(routeMeters)) continue;
      final double elapsedH = now.difference(e.value.entryAt).inMilliseconds / 3600000.0;
      if (elapsedH <= 0) continue;
      final double traveledKm = (routeMeters - e.value.entryMeters) / 1000.0;
      return AvgSpeedZone(
        limitKmh: z.limitKmh,
        runningAverageKmh: traveledKm / elapsedH,
      );
    }
    return null;
  }

  void reset() {
    _inside.clear();
    _completed.clear();
  }
}
