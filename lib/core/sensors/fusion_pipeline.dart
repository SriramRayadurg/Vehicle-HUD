import 'dead_reckoning.dart';
import 'gnss_models.dart';

/// ---------------------------------------------------------------------------
/// Batch 3 — Sensor fusion pipeline.
///
/// Turns filtered GNSS fixes (+ optional OBD speed) into a smooth sample that
/// the HUD can poll at ANY tick rate (1–60 FPS):
///  * EMA speed smoothing with an outlier gate (noisy spikes rejected unless
///    sustained — hysteresis so mode switches never flap).
///  * Circular EMA heading smoothing + heading-delta rate estimation.
///  * Dead-reckoning interpolation between fixes (tunnels, tree cover).
///  * Dedicated Tunnel / Signal-Loss state machine with entry/exit hysteresis.
///
/// Pure + injectable timestamps => fully unit-testable, zero I/O.
/// ---------------------------------------------------------------------------

/// Exponential moving average with a jump gate.
class SpeedSmoother {
  SpeedSmoother({this.alpha = 0.35, this.jumpGateKmh = 30});

  final double alpha;

  /// Raw jumps larger than this are ignored unless they persist for
  /// [jumpConfirmSamples] consecutive fixes (noise rejection hysteresis).
  final double jumpGateKmh;
  static const int jumpConfirmSamples = 3;

  double? _value;
  int _pendingJumps = 0;
  double? _pendingTarget;

  double? get value => _value;

  double update(double raw) {
    final double? current = _value;
    if (current == null) {
      _value = raw;
      return raw;
    }
    if ((raw - current).abs() > jumpGateKmh) {
      // Possible noise spike: confirm before believing it.
      if (_pendingTarget != null && (raw - _pendingTarget!).abs() <= 5) {
        _pendingJumps++;
      } else {
        _pendingTarget = raw;
        _pendingJumps = 1;
      }
      if (_pendingJumps >= jumpConfirmSamples) {
        _value = raw;
        _pendingJumps = 0;
        _pendingTarget = null;
      }
      return _value!; // hold smoothed value while gating
    }
    _pendingJumps = 0;
    _pendingTarget = null;
    _value = current + alpha * (raw - current);
    return _value!;
  }

  void reset() {
    _value = null;
    _pendingJumps = 0;
    _pendingTarget = null;
  }
}

/// Circular EMA for headings (handles 359° -> 0° wrap correctly).
class HeadingSmoother {
  HeadingSmoother({this.alpha = 0.4});

  final double alpha;
  double? _value;

  double? get value => _value;

  double update(double rawDeg) {
    final double? current = _value;
    if (current == null) {
      _value = _norm(rawDeg);
      return _value!;
    }
    // Shortest-path delta in [-180, 180].
    final double delta = ((rawDeg - current + 540) % 360) - 180;
    _value = _norm(current + alpha * delta);
    return _value!;
  }

  void reset() => _value = null;

  static double _norm(double deg) {
    double d = deg % 360;
    if (d < 0) d += 360;
    return d;
  }
}

/// Fused sample consumed by FramePacer + HUD painter.
class FusedSample {
  const FusedSample({
    required this.timestamp,
    required this.latitude,
    required this.longitude,
    required this.speedKmh,
    required this.headingDeg,
    required this.headingDeltaDegPerSec,
    required this.source,
    required this.tunnelMode,
    required this.confidence,
  });

  final DateTime timestamp;
  final double latitude;
  final double longitude;
  final double speedKmh;
  final double headingDeg;

  /// Smoothed bearing-change rate feeding the 60 FPS burst policy.
  final double headingDeltaDegPerSec;

  final FusionSource source;

  /// Dedicated Tunnel / Signal-Loss UI state.
  final bool tunnelMode;

  /// 1.0 = fresh GNSS; decays under dead reckoning; 0 = unusable.
  final double confidence;
}

enum FusionSource { gnss, obd, deadReckoned }

/// Tunnel entry/exit hysteresis: enter after [entryGraceSec] without a fix
/// while moving; exit only after [exitHoldSec] of clean fixes. Prevents flap
/// under bridge/overpass GPS shadowing.
class TunnelStateMachine {
  TunnelStateMachine({
    this.entryGraceSec = 3,
    this.exitHoldSec = 5,
    this.minSpeedForEntryKmh = 5,
    this.maxAccuracyM = 50,
  });

  final double entryGraceSec;
  final double exitHoldSec;
  final double minSpeedForEntryKmh;
  final double maxAccuracyM;

  bool _inTunnel = false;
  DateTime? _lastGoodFix;
  DateTime? _cleanSince;

  bool get inTunnel => _inTunnel;

  /// Call on every fused tick. [fix] is the LAST KNOWN fix (may be stale);
  /// freshness is measured from its timestamp against [now]. Returns the
  /// current tunnel state.
  bool update({
    required GnssFix? fix,
    required double speedKmh,
    required DateTime now,
  }) {
    final int graceMs = (entryGraceSec * 1000).round();
    final bool fresh = fix != null &&
        fix.accuracyMeters <= maxAccuracyM &&
        now.difference(fix.timestamp).inMilliseconds <= graceMs;
    if (fresh) {
      _lastGoodFix = fix.timestamp;
      if (_inTunnel) {
        _cleanSince ??= now;
        if (now.difference(_cleanSince!).inMilliseconds >=
            (exitHoldSec * 1000).round()) {
          _inTunnel = false;
          _cleanSince = null;
        }
      }
      return _inTunnel;
    }

    // Stale or missing fix: enter tunnel when grace expires while moving.
    final DateTime? last = _lastGoodFix;
    if (!_inTunnel && last != null) {
      final double ageSec = now.difference(last).inMilliseconds / 1000.0;
      if (ageSec >= entryGraceSec && speedKmh >= minSpeedForEntryKmh) {
        _inTunnel = true;
        _cleanSince = null;
      }
    }
    return _inTunnel;
  }

  void reset() {
    _inTunnel = false;
    _lastGoodFix = null;
    _cleanSince = null;
  }
}

/// The full fusion pipeline. Feed fixes/obd samples as they arrive; poll
/// [sampleAt] at whatever rate the FramePacer allows.
class FusionPipeline {
  FusionPipeline({
    SpeedSmoother? speed,
    HeadingSmoother? heading,
    DeadReckoningEstimator? deadReckoning,
    TunnelStateMachine? tunnel,
  })  : _speed = speed ?? SpeedSmoother(),
        _heading = heading ?? HeadingSmoother(),
        _deadReckoning = deadReckoning ?? DeadReckoningEstimator(),
        _tunnel = tunnel ?? TunnelStateMachine();

  final SpeedSmoother _speed;
  final HeadingSmoother _heading;
  final DeadReckoningEstimator _deadReckoning;
  final TunnelStateMachine _tunnel;

  GnssFix? _lastFix;
  double? _obdSpeedKmh;
  DateTime? _lastHeadingAt;
  double? _lastHeadingDeg;

  /// Feed a NATIVE-FILTERED fix (accuracy gate already applied upstream;
  /// rejected here defensively).
  void onFix(GnssFix fix) {
    if (fix.accuracyMeters > _tunnel.maxAccuracyM) return; // defensive
    _lastFix = fix;
    _deadReckoning.updateAnchor(fix);
    _speed.update(fix.speedKmh);
    _heading.update(fix.headingDeg);
  }

  /// Optional OBD-II wheel speed (better than dead reckoning in tunnels).
  void onObdSpeed(double kmh) => _obdSpeedKmh = kmh;

  void reset() {
    _lastFix = null;
    _obdSpeedKmh = null;
    _lastHeadingAt = null;
    _lastHeadingDeg = null;
    _speed.reset();
    _heading.reset();
    _deadReckoning.reset();
    _tunnel.reset();
  }

  /// Produce the fused sample for [now]. Safe to call at 1–60 Hz; between
  /// fixes the position advances by dead reckoning and speed/heading hold
  /// (or follow OBD when available).
  FusedSample sampleAt(DateTime now) {
    final GnssFix? fix = _lastFix;
    final bool tunnel = _tunnel.update(
      fix: fix,
      speedKmh: _speed.value ?? 0,
      now: now,
    );

    // --- Position -----------------------------------------------------------
    double lat = fix?.latitude ?? 0;
    double lon = fix?.longitude ?? 0;
    FusionSource source = FusionSource.gnss;
    double confidence = 1.0;

    if (tunnel || fix == null) {
      final DeadReckonedPosition? dr = _deadReckoning.estimateAt(now);
      if (dr != null) {
        lat = dr.latitude;
        lon = dr.longitude;
        confidence = dr.confidence;
        source = FusionSource.deadReckoned;
      } else if (fix != null) {
        // DR confidence exhausted: hold last position, mark unusable.
        lat = fix.latitude;
        lon = fix.longitude;
        confidence = 0;
        source = FusionSource.deadReckoned;
      }
    }

    // --- Speed ---------------------------------------------------------------
    double speed = _speed.value ?? 0;
    if (tunnel && _obdSpeedKmh != null) {
      speed = _obdSpeedKmh!; // OBD wheel speed beats coasting estimate
      if (source == FusionSource.deadReckoned) source = FusionSource.obd;
    }

    // --- Heading + delta rate --------------------------------------------------
    final double? headingNow = tunnel ? _lastHeadingDeg : _heading.value;
    double headingDelta = 0;
    if (headingNow != null && _lastHeadingAt != null) {
      final double dtSec =
          now.difference(_lastHeadingAt!).inMilliseconds / 1000.0;
      if (dtSec > 0) {
        final double delta = ((headingNow - (_lastHeadingDeg ?? headingNow) + 540) %
                360) -
            180;
        headingDelta = delta.abs() / dtSec;
      }
    }
    if (headingNow != null) {
      _lastHeadingAt = now;
      _lastHeadingDeg = headingNow;
    }

    return FusedSample(
      timestamp: now,
      latitude: lat,
      longitude: lon,
      speedKmh: speed,
      headingDeg: headingNow ?? fix?.headingDeg ?? 0,
      headingDeltaDegPerSec: headingDelta,
      source: source,
      tunnelMode: tunnel,
      confidence: confidence,
    );
  }
}

/// Utility: shortest signed angular difference (used by tests/consumers).
double angularDeltaDeg(double a, double b) {
  return ((a - b + 540) % 360) - 180;
}

/// Utility: great-circle progress in meters (exported for trip computer).
double distanceMeters(double lat1, double lon1, double lat2, double lon2) =>
    haversineMeters(lat1, lon1, lat2, lon2);
