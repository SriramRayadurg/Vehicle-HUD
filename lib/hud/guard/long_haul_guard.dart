import 'package:flutter/foundation.dart';

import '../../core/fps/frame_pacer.dart';
import '../../core/sensors/gnss_models.dart';

/// ---------------------------------------------------------------------------
/// Batch 2 — Long-Haul Guard telemetry (spec: Full density overlay).
///
/// Pure models + math; the overlay widget in hud_view.dart only renders what
/// these classes compute. Battery drain estimate comes from an in-RAM ring
/// buffer of (timestamp, percent) samples — zero per-sample disk writes per
/// the radio/IO discipline.
/// ---------------------------------------------------------------------------

/// Sliding-window battery drain estimator (percent per hour).
class BatteryDrainEstimator {
  BatteryDrainEstimator({this.window = const Duration(minutes: 60)});

  final Duration window;
  final List<({DateTime at, double percent})> _samples =
      <({DateTime at, double percent})>[];

  static const int _minSpanMinutes = 5;

  /// Add a battery sample (call at <= 1/60 Hz — power-state pushes only,
  /// never polled). Oldest samples outside the window are pruned.
  void addSample(DateTime at, double percent) {
    _samples.add((at: at, percent: percent));
    final DateTime cutoff = at.subtract(window);
    _samples.removeWhere((({DateTime at, double percent}) s) => s.at.isBefore(cutoff));
    if (_samples.length > 240) {
      _samples.removeRange(0, _samples.length - 240);
    }
  }

  /// Estimated drain in %/hour over the sampled span, or null when there is
  /// not enough history yet (needs >= 2 samples spanning >= 5 minutes).
  /// Charging samples are ignored for the estimate (drain is undefined).
  double? percentPerHour() {
    if (_samples.length < 2) return null;
    final ({DateTime at, double percent}) first = _samples.first;
    final ({DateTime at, double percent}) last = _samples.last;
    final double hours = last.at.difference(first.at).inMilliseconds / 3600000.0;
    if (hours * 60 < _minSpanMinutes) return null;
    final double drop = first.percent - last.percent;
    if (drop <= 0) return 0; // charging or flat: report 0
    return drop / hours;
  }

  void reset() => _samples.clear();
}

/// Early solar/thermal overheat advisory. Fires BEFORE OS thermal throttling:
/// Fair thermal state already warrants a "shade the dashboard" warning,
/// especially on a sun-exposed dash mount.
enum GuardBannerLevel { none, earlyOverheat, urgentOverheat }

class ThermalAdvisor {
  const ThermalAdvisor({this.brightnessWarnThreshold = 0.7});

  final double brightnessWarnThreshold;

  GuardBannerLevel advise({
    required ThermalLevel thermal,
    required bool isCharging,
    required double? brightnessOverride,
  }) {
    switch (thermal) {
      case ThermalLevel.nominal:
        return GuardBannerLevel.none;
      case ThermalLevel.fair:
        // Early warning: advise shading before Serious hits. Brightness or
        // charging makes solar load worse, but Fair alone is enough.
        return GuardBannerLevel.earlyOverheat;
      case ThermalLevel.serious:
      case ThermalLevel.critical:
        return GuardBannerLevel.urgentOverheat;
    }
  }
}

/// In-memory trip computer readout consumed by the overlay. The persistent
/// trip computer (pause/exit snapshots, resume) is Batch 3; this is the
/// Batch 2 RAM-only view model.
@immutable
class TripReadout {
  const TripReadout({
    this.odometerKm = 0,
    this.movingTime = Duration.zero,
    this.stoppedTime = Duration.zero,
    this.averageSpeedKmh = 0,
    this.etaMinutes,
  });

  final double odometerKm;
  final Duration movingTime;
  final Duration stoppedTime;
  final double averageSpeedKmh;
  final double? etaMinutes;
}

/// Snapshot the overlay renders each frame. Assembled by the app shell from
/// FramePacer + power/thermal streams + trip computer.
@immutable
class GuardSnapshot {
  const GuardSnapshot({
    required this.estimatedPercentPerHour,
    required this.targetFps,
    required this.mode,
    required this.preference,
    required this.isCharging,
    required this.batteryPercent,
    required this.thermal,
    required this.gpsHz,
    required this.readout,
    required this.banner,
  });

  final double? estimatedPercentPerHour;
  final int targetFps;
  final HudFrameMode mode;
  final UserFpsPreference preference;
  final bool isCharging;
  final double batteryPercent;
  final ThermalLevel thermal;

  /// Current adaptive GNSS sampling rate (Hz), 0 when suspended.
  final double gpsHz;

  final TripReadout readout;
  final GuardBannerLevel banner;

  /// Budget verdict for the overlay: within the < 8%/hr SLA or not.
  bool get withinBudget =>
      estimatedPercentPerHour == null || estimatedPercentPerHour! < 8.0;

  /// Human-readable lines, ordered for the overlay panel.
  List<String> lines() {
    final String drain = estimatedPercentPerHour == null
        ? '-- %/h'
        : '${estimatedPercentPerHour!.toStringAsFixed(1)} %/h'
            '${withinBudget ? '' : ' (OVER BUDGET)'}';
    final String hrs = '${(readout.movingTime.inMinutes ~/ 60)}h'
        '${(readout.movingTime.inMinutes % 60).toString().padLeft(2, '0')}m';
    return <String>[
      'GUARD  $drain',
      'FPS ${targetFps.toString().padLeft(2)}  ${mode.name}',
      isCharging
          ? 'BAT ${batteryPercent.round()}% charging'
          : 'BAT ${batteryPercent.round()}%',
      'THR ${thermal.name}   GPS ${gpsHz.toStringAsFixed(1)} Hz',
      'ODO ${readout.odometerKm.toStringAsFixed(1)} km  AVG '
          '${readout.averageSpeedKmh.toStringAsFixed(0)} km/h',
      'MOVE $hrs  STOP ${readout.stoppedTime.inMinutes}m',
    ];
  }
}
