import 'gnss_models.dart';

/// What the GNSS radio should be doing right now. Delivered to the native
/// foreground service via `windshield_hud/sensors.startAdaptiveGnss`.
enum GnssDemand {
  /// speed < 2 km/h; heartbeat only, suspended after 2 min.
  stationary,

  /// Default driving / urban: ~2 Hz.
  standard,

  /// Steady highway cruise: 0.5–1 Hz + distance filter.
  highwayCruise,

  /// Turns, junctions, rapid accel/decel: 2–5 Hz.
  maneuver,
}

/// Adaptive GNSS sampling policy + noisy-fix rejection (docs/ARCHITECTURE.md
/// §4). The native service owns the radio; this class decides interval,
/// rejection and suspend/resume, with hysteresis so demand never flaps.
class AdaptiveGnssPolicy {
  AdaptiveGnssPolicy({
    this.maxAccuracyMeters = 50,
    this.minFixDistanceMeters = 25,
    this.classifyHysteresisSec = 5,
    this.suspendAfterSec = 120,
    this.heartbeatSec = 60,
    this.maneuverHeadingDeltaDegPerSec = 15,
    this.maneuverAccelMps2 = 2.0,
    this.cruiseSpeedKmh = 20,
    this.cruiseMaxHeadingDelta = 5,
    this.stoppedSpeedKmh = 2,
  });

  final double maxAccuracyMeters;
  final double minFixDistanceMeters;
  final double classifyHysteresisSec;
  final double suspendAfterSec;
  final double heartbeatSec;
  final double maneuverHeadingDeltaDegPerSec;
  final double maneuverAccelMps2;
  final double cruiseSpeedKmh;
  final double cruiseMaxHeadingDelta;
  final double stoppedSpeedKmh;

  GnssDemand _demand = GnssDemand.standard;
  GnssDemand? _candidate;
  DateTime? _candidateSince;

  GnssDemand get currentDemand => _demand;

  /// Noisy-fix gate: accuracy > [maxAccuracyMeters] is rejected outright and
  /// never enters the smoothing pipeline.
  bool accepts(GnssFix fix) => fix.accuracyMeters <= maxAccuracyMeters;

  /// Distance filter for highway cruise: suppress fixes that moved less than
  /// [minFixDistanceMeters] since the last delivered fix.
  bool passesDistanceFilter(GnssFix previous, GnssFix candidate) {
    final double moved = haversineMeters(
      previous.latitude,
      previous.longitude,
      candidate.latitude,
      candidate.longitude,
    );
    return moved >= minFixDistanceMeters;
  }

  /// Hysteresis-protected demand classification. Call once per fused tick.
  /// [accelMps2] is optional; when absent, accel-based maneuver detection is
  /// skipped.
  GnssDemand classify({
    required double speedKmh,
    required double headingDeltaDegPerSec,
    double? accelMps2,
    required DateTime timestamp,
  }) {
    final GnssDemand raw = _rawDemand(speedKmh, headingDeltaDegPerSec, accelMps2);
    if (raw == _demand) {
      _candidate = null;
      _candidateSince = null;
      return _demand;
    }
    if (_candidate != raw) {
      _candidate = raw;
      _candidateSince = timestamp;
      return _demand; // Hold current demand until hysteresis expires.
    }
    final int heldMs = timestamp.difference(_candidateSince!).inMilliseconds;
    if (heldMs >= (classifyHysteresisSec * 1000).round()) {
      _demand = raw;
      _candidate = null;
      _candidateSince = null;
    }
    return _demand;
  }

  GnssDemand _rawDemand(
    double speedKmh,
    double headingDeltaDegPerSec,
    double? accelMps2,
  ) {
    if (speedKmh < stoppedSpeedKmh) return GnssDemand.stationary;
    final bool accelManeuver =
        accelMps2 != null && accelMps2.abs() >= maneuverAccelMps2;
    if (headingDeltaDegPerSec > maneuverHeadingDeltaDegPerSec ||
        accelManeuver) {
      return GnssDemand.maneuver;
    }
    if (speedKmh >= cruiseSpeedKmh &&
        headingDeltaDegPerSec < cruiseMaxHeadingDelta) {
      return GnssDemand.highwayCruise;
    }
    return GnssDemand.standard;
  }

  /// Radio interval for the current demand. Returns `null` when the service
  /// should fully suspend polling (stationary > [suspendAfterSec]) and use
  /// the [heartbeatSec] wake-up instead.
  Duration? intervalFor(GnssDemand demand, {required Duration stationaryFor}) {
    switch (demand) {
      case GnssDemand.maneuver:
        return const Duration(milliseconds: 300); // 3.3 Hz (2–5 Hz band)
      case GnssDemand.standard:
        return const Duration(milliseconds: 500); // 2 Hz
      case GnssDemand.highwayCruise:
        return const Duration(milliseconds: 1000); // 1 Hz + distance filter
      case GnssDemand.stationary:
        if (stationaryFor.inSeconds >= suspendAfterSec.round()) {
          return null; // suspend; caller wakes at heartbeat cadence
        }
        return Duration(milliseconds: (heartbeatSec * 1000).round());
    }
  }
}
