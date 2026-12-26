import 'package:flutter/foundation.dart';

/// ---------------------------------------------------------------------------
/// Batch 2 — Render-state contract between the (Batch 3) fusion/routing layer
/// and the HUD painter. Plain immutable data: the painter never computes
/// policy, it only draws what it is given.
/// ---------------------------------------------------------------------------

enum SpeedUnit { kmh, mph }

enum TurnDirection { left, right, slightLeft, slightRight, straight, uturn }

enum HazardKind {
  speedBump,
  pothole,
  roadblock,
  construction,
  sharpCurve,
  tollPlaza,
  speedCamera,
}

/// Severity class drives alert-palette mapping (colorblind-safe variants
/// remap critical/warning/info only).
enum HazardSeverity { info, warning, critical }

const Map<HazardKind, HazardSeverity> hazardSeverity = <HazardKind, HazardSeverity>{
  HazardKind.speedBump: HazardSeverity.warning,
  HazardKind.pothole: HazardSeverity.warning,
  HazardKind.roadblock: HazardSeverity.critical,
  HazardKind.construction: HazardSeverity.warning,
  HazardKind.sharpCurve: HazardSeverity.critical,
  HazardKind.tollPlaza: HazardSeverity.info,
  HazardKind.speedCamera: HazardSeverity.warning,
};

@immutable
class HazardAlert {
  const HazardAlert({required this.kind, required this.distanceMeters});

  final HazardKind kind;
  final double distanceMeters;

  HazardSeverity get severity => hazardSeverity[kind]!;
}

@immutable
class NextTurn {
  const NextTurn({required this.direction, required this.distanceMeters});

  final TurnDirection direction;
  final double distanceMeters;
}

@immutable
class AvgSpeedZone {
  const AvgSpeedZone({required this.limitKmh, required this.runningAverageKmh});

  final double limitKmh;
  final double runningAverageKmh;

  bool get overRunning => runningAverageKmh > limitKmh;
}

@immutable
class PoiChip {
  const PoiChip({required this.label, required this.distanceMeters});

  final String label;
  final double distanceMeters;
}

/// Everything the painter needs for one frame.
@immutable
class HudRenderState {
  const HudRenderState({
    this.speedKmh = 0,
    this.speedUnit = SpeedUnit.kmh,
    this.speedLimitKmh,
    this.overspeed = false,
    this.nextTurn,
    this.hazards = const <HazardAlert>[],
    this.avgZone,
    this.headingDeg = 0,
    this.elevationMeters = 0,
    this.gradePercent = 0,
    this.nextPoi,
    this.tunnelMode = false,
    this.roadLabel = '',
  });

  final double speedKmh;
  final SpeedUnit speedUnit;

  /// Null => no limit data (badge hidden, never guessed).
  final double? speedLimitKmh;
  final bool overspeed;

  final NextTurn? nextTurn;

  /// Nearest-first hazard list (fusion layer sorts; painter draws top 2).
  final List<HazardAlert> hazards;

  final AvgSpeedZone? avgZone;
  final double headingDeg;
  final double elevationMeters;
  final double gradePercent;
  final PoiChip? nextPoi;

  /// Dedicated dead-reckoning UI state (tunnel / signal loss).
  final bool tunnelMode;

  /// Street name / highway number / both — set by routing (Batch 3).
  final String roadLabel;

  double displaySpeed() {
    switch (speedUnit) {
      case SpeedUnit.kmh:
        return speedKmh;
      case SpeedUnit.mph:
        return speedKmh / 1.609344;
    }
  }
}
