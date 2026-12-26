import 'package:flutter/foundation.dart';

import '../../hud/renderer/hud_state.dart';

/// ---------------------------------------------------------------------------
/// Batch 3 — Turn-distance state machine.
///
/// Arms a turn at [armDistanceM], counts it down, detects execution via the
/// heading-delta spike, and hands the next turn over. Emits the 60 FPS burst
/// candidacy signal (heading delta > 15°/s while a turn is armed/executing).
/// Pure + timestamp-injected => unit-testable.
/// ---------------------------------------------------------------------------

enum TurnPhase {
  /// No turn within arm distance.
  none,

  /// Turn armed, counting down.
  armed,

  /// Vehicle is turning through the junction.
  executing,
}

@immutable
class TurnUpdate {
  const TurnUpdate({
    required this.timestamp,
    /// Distance to the next maneuver; null when routing has no maneuver.
    this.distanceMeters,
    this.direction,
    /// Smoothed heading change rate from the fusion pipeline.
    required this.headingDeltaDegPerSec,
  });

  final DateTime timestamp;
  final double? distanceMeters;
  final TurnDirection? direction;
  final double headingDeltaDegPerSec;
}

class TurnStateMachine {
  TurnStateMachine({
    this.armDistanceMeters = 800,
    this.executeHeadingDeltaDegPerSec = 15,
    this.releaseDistanceMeters = 25,
    this.executeHoldSec = 8,
  });

  final double armDistanceMeters;
  final double executeHeadingDeltaDegPerSec;
  final double releaseDistanceMeters;
  final double executeHoldSec;

  TurnPhase _phase = TurnPhase.none;
  TurnDirection? _direction;
  double? _distanceM;
  DateTime? _executingSince;

  TurnPhase get phase => _phase;
  TurnDirection? get direction => _direction;
  double? get distanceMeters => _distanceM;

  /// True while the turn machine wants the 60 FPS burst (subject to the
  /// charging + thermal gates enforced by FramePacer).
  bool get burstCandidate =>
      _phase != TurnPhase.none &&
      _executingSince == null; // armed countdown still benefits from smoothness

  /// Feed one routing/fusion tick. Returns the HUD-facing [NextTurn] (or null).
  NextTurn? update(TurnUpdate u) {
    switch (_phase) {
      case TurnPhase.none:
        final double? d = u.distanceMeters;
        if (d != null && d <= armDistanceMeters && u.direction != null) {
          _phase = TurnPhase.armed;
          _direction = u.direction;
          _distanceM = d;
        }
        break;
      case TurnPhase.armed:
        final double? d = u.distanceMeters;
        if (d == null) {
          _reset(); // routing lost the maneuver
          break;
        }
        _distanceM = d;
        if (d <= releaseDistanceMeters ||
            u.headingDeltaDegPerSec >= executeHeadingDeltaDegPerSec) {
          _phase = TurnPhase.executing;
          _executingSince = u.timestamp;
        }
        break;
      case TurnPhase.executing:
        _distanceM = u.distanceMeters;
        final DateTime? since = _executingSince;
        final bool timedOut = since != null &&
            u.timestamp.difference(since).inMilliseconds >=
                (executeHoldSec * 1000).round();
        final bool released =
            _distanceM != null && _distanceM! <= 0;
        if (timedOut || released) {
          _reset(); // hand over to the NEXT maneuver from routing
        }
        break;
    }

    if (_phase == TurnPhase.none || _direction == null) return null;
    return NextTurn(
      direction: _direction!,
      distanceMeters: (_distanceM ?? 0).clamp(0, double.infinity),
    );
  }

  void _reset() {
    _phase = TurnPhase.none;
    _direction = null;
    _distanceM = null;
    _executingSince = null;
  }
}
