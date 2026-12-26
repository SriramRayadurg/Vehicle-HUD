import 'dart:convert';

import '../../hud/guard/long_haul_guard.dart';

/// ---------------------------------------------------------------------------
/// Batch 3 — In-memory trip computer + crash-safe snapshot persistence.
///
/// IO discipline: everything lives in RAM; the ONLY disk writes are JSON
/// snapshots on pause/exit (or every N minutes as a crash-safety net —
/// configurable, default off in demo). Resume reads the snapshot once at
/// launch after phone calls / OS restarts.
/// ---------------------------------------------------------------------------

/// Storage abstraction so tests run in memory and the platform layer (or a
/// scoped-storage file) can be injected in Batch 4.
abstract class TripSnapshotStore {
  Future<String?> read();
  Future<void> write(String json);
}

/// Demo/test store: RAM only.
class InMemoryTripSnapshotStore implements TripSnapshotStore {
  String? _data;

  @override
  Future<String?> read() async => _data;

  @override
  Future<void> write(String json) async => _data = json;
}

class TripComputer {
  TripComputer({TripSnapshotStore? store}) : _store = store;

  final TripSnapshotStore? _store;

  double _odometerKm = 0;
  Duration _movingTime = Duration.zero;
  Duration _stoppedTime = Duration.zero;
  DateTime? _lastAt;
  double? _remainingRouteKm;

  double get odometerKm => _odometerKm;
  Duration get movingTime => _movingTime;
  Duration get stoppedTime => _stoppedTime;

  /// Moving average speed (0 when no moving time yet).
  double get averageSpeedKmh => _movingTime == Duration.zero
      ? 0
      : _odometerKm / (_movingTime.inMilliseconds / 3600000.0);

  /// Simple ETA from remaining route distance at the current average.
  double? get etaMinutes {
    final double? remaining = _remainingRouteKm;
    if (remaining == null) return null;
    final double avg = averageSpeedKmh;
    if (avg <= 1) return null;
    return remaining / avg * 60;
  }

  /// Feed one fused tick. [distanceDeltaM] is great-circle progress since the
  /// previous tick (0 when GPS is unusable — dead-reckoned progress is
  /// intentionally NOT added to the odometer to avoid error stacking).
  void update({
    required DateTime now,
    required double speedKmh,
    required double distanceDeltaM,
  }) {
    final DateTime? last = _lastAt;
    if (last == null) {
      _lastAt = now;
      return;
    }
    final int dtMs = now.difference(last).inMilliseconds;
    if (dtMs <= 0 || dtMs > 60000) {
      // Gap (call/backgrounded): re-anchor without accumulating.
      _lastAt = now;
      return;
    }

    _odometerKm += distanceDeltaM / 1000.0;
    if (speedKmh >= 2) {
      _movingTime += Duration(milliseconds: dtMs);
    } else {
      _stoppedTime += Duration(milliseconds: dtMs);
    }
    _lastAt = now;
  }

  /// Remaining-route planner input (routing module, Batch 3 wiring).
  void setRemainingRouteKm(double? km) => _remainingRouteKm = km;

  TripReadout toReadout() => TripReadout(
        odometerKm: _odometerKm,
        movingTime: _movingTime,
        stoppedTime: _stoppedTime,
        averageSpeedKmh: averageSpeedKmh,
        etaMinutes: etaMinutes,
      );

  // ------------------------------------------------------------- snapshots --

  Map<String, Object?> toJson() => <String, Object?>{
        'v': 1,
        'odometerKm': _odometerKm,
        'movingMs': _movingTime.inMilliseconds,
        'stoppedMs': _stoppedTime.inMilliseconds,
        'remainingKm': _remainingRouteKm,
        'savedAt': DateTime.now().toIso8601String(),
      };

  /// Crash-safe resume: loads a snapshot written before a call/OS restart.
  /// Corrupt or missing snapshots degrade to a fresh trip (never crash).
  static Future<TripComputer> resume(TripSnapshotStore? store) async {
    final TripComputer tc = TripComputer(store: store);
    if (store == null) return tc;
    try {
      final String? raw = await store.read();
      if (raw == null) return tc;
      final Map<String, Object?> json =
          jsonDecode(raw) as Map<String, Object?>;
      tc._odometerKm = (json['odometerKm'] as num?)?.toDouble() ?? 0;
      tc._movingTime =
          Duration(milliseconds: (json['movingMs'] as num?)?.toInt() ?? 0);
      tc._stoppedTime =
          Duration(milliseconds: (json['stoppedMs'] as num?)?.toInt() ?? 0);
      tc._remainingRouteKm = (json['remainingKm'] as num?)?.toDouble();
    } catch (_) {
      // Corrupt snapshot: start fresh, never crash the HUD.
    }
    return tc;
  }

  /// Called on pause/exit (and optionally on a crash-safety interval).
  /// Single small JSON write — the only disk I/O the trip computer performs.
  Future<void> saveSnapshot() async {
    final TripSnapshotStore? store = _store;
    if (store == null) return;
    try {
      await store.write(jsonEncode(toJson()));
    } catch (_) {
      // Storage failure must never disturb driving.
    }
  }
}
