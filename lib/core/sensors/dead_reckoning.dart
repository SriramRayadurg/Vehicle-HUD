import 'dart:math' as math;

import 'gnss_models.dart';

/// Fills GNSS gaps (tunnels, heavy tree cover) by forward-geodesic
/// integration of the last valid speed/heading, with exponentially decaying
/// confidence. The Batch 2 renderer samples [estimateAt] at whatever tick
/// rate the FramePacer allows (1–60 FPS), so HUD motion stays smooth
/// between fixes; Batch 3 adds the full interpolation polish (barometer /
/// OBD wheel-speed fusion, bearing smoothing).
class DeadReckoningEstimator {
  DeadReckoningEstimator({this.confidenceHalfLife = const Duration(seconds: 20)});

  /// Confidence below this means "give up dead reckoning, show Tunnel UI".
  static const double minUsableConfidence = 0.15;

  final Duration confidenceHalfLife;

  GnssFix? _anchor;

  /// Last accepted (filtered) fix. Dead-reckoned samples never re-anchor.
  void updateAnchor(GnssFix fix) {
    assert(fix.source != FixSource.deadReckoned,
        'Dead-reckoned fixes must never become anchors.',);
    _anchor = fix;
  }

  void reset() => _anchor = null;

  bool get hasAnchor => _anchor != null;

  /// Confidence in [0,1] at [now]; 1.0 at the anchor fix, exponential decay
  /// with the configured half-life afterwards.
  double confidenceAt(DateTime now) {
    final GnssFix? anchor = _anchor;
    if (anchor == null) return 0;
    final int dtMs = now.difference(anchor.timestamp).inMilliseconds;
    if (dtMs <= 0) return 1.0;
    final double halfLifeMs = confidenceHalfLife.inMilliseconds.toDouble();
    return math.pow(0.5, dtMs / halfLifeMs).toDouble();
  }

  /// Estimated position at [now], or `null` when there is no anchor or
  /// confidence has fallen below [minUsableConfidence] (caller switches to
  /// the dedicated Tunnel / Signal-Loss UI).
  DeadReckonedPosition? estimateAt(DateTime now) {
    final GnssFix? anchor = _anchor;
    if (anchor == null) return null;
    final double confidence = confidenceAt(now);
    if (confidence < minUsableConfidence) return null;

    final double dtSec = now.difference(anchor.timestamp).inMilliseconds / 1000.0;
    if (dtSec <= 0) {
      return DeadReckonedPosition(
        latitude: anchor.latitude,
        longitude: anchor.longitude,
        headingDeg: anchor.headingDeg,
        confidence: 1.0,
      );
    }

    // Forward geodesic approximation: travel `distance` along `heading`.
    final double distanceM = (anchor.speedKmh / 3.6) * dtSec;
    final double headingRad = anchor.headingDeg * math.pi / 180.0;
    final double dLat =
        (distanceM * math.cos(headingRad)) / 111320.0; // degrees
    final double cosLat = math.cos(anchor.latitude * math.pi / 180.0);
    // Guard against polar degeneracy; highways never hit this.
    final double dLon = cosLat < 1e-6
        ? 0
        : (distanceM * math.sin(headingRad)) / (111320.0 * cosLat);

    return DeadReckonedPosition(
      latitude: _clampLatitude(anchor.latitude + dLat),
      longitude: _wrapLongitude(anchor.longitude + dLon),
      headingDeg: anchor.headingDeg,
      confidence: confidence,
    );
  }

  static double _clampLatitude(double lat) => lat.clamp(-89.999, 89.999);

  static double _wrapLongitude(double lon) {
    double wrapped = lon;
    while (wrapped > 180) {
      wrapped -= 360;
    }
    while (wrapped < -180) {
      wrapped += 360;
    }
    return wrapped;
  }
}

/// A dead-reckoned position sample tagged with its (decaying) confidence.
class DeadReckonedPosition {
  const DeadReckonedPosition({
    required this.latitude,
    required this.longitude,
    required this.headingDeg,
    required this.confidence,
  });

  final double latitude;
  final double longitude;
  final double headingDeg;
  final double confidence;
}
