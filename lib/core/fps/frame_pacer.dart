import 'package:flutter/foundation.dart';

import '../sensors/gnss_models.dart';

/// Operating frame-rate modes of the HUD renderer.
///
/// The renderer (Batch 2) is a passive consumer: it repaints at
/// [FramePacer.targetFps] and never decides rates itself. This keeps the
/// policy fully unit-testable off-device.
enum HudFrameMode {
  /// speed < 2 km/h for >= 15 s: 1–5 FPS, dirty-rect clock/hazard updates only.
  stationary,

  /// Constant heading & speed (heading delta < 5°/s): 15–20 FPS cruise.
  highwayCruise,

  /// Default driving / active map pan: locked 30 FPS.
  standard,

  /// Burst-on-turn: heading delta > 15°/s AND charging AND thermal
  /// Nominal/Fair only: 60 FPS.
  burstTurn,

  /// Immediate guard lock (unplugged < 30% battery, or thermal
  /// Serious/Critical): locked-down FPS, no debounce upward.
  ecoLock,
}

/// User-facing preference from Settings (Batch 3).
enum UserFpsPreference {
  /// Full dynamic policy: 15–30 cruise/standard with 60 FPS burst-on-turn.
  autoDynamic,

  /// Everything capped at 30 FPS; burst disabled.
  locked30,

  /// Long-haul eco: everything capped at 15 FPS.
  longHaulEco,
}

/// Per-tick inputs the pacer needs. Produced by the sensor fusion layer
/// (Batch 3) from filtered GNSS fixes, compass delta, power and thermal
/// streams. [timestamp] is injected (not read from the wall clock) so the
/// entire policy is deterministic under test and under replay.
@immutable
class DrivingInputs {
  const DrivingInputs({
    required this.timestamp,
    required this.speedKmh,
    required this.headingDeltaDegPerSec,
    required this.isCharging,
    required this.batteryPercent,
    required this.thermal,
  });

  final DateTime timestamp;
  final double speedKmh;

  /// Smoothed absolute bearing change rate. > 15°/s => burst candidate;
  /// < 5°/s sustained => highway cruise candidate.
  final double headingDeltaDegPerSec;
  final bool isCharging;

  /// 0–100. Values >= 100 are treated as "unknown/AC" and never trigger the
  /// low-battery guard.
  final double batteryPercent;
  final ThermalLevel thermal;
}

/// Tunables. Defaults follow the product spec; everything is injectable for
/// the Batch 3 replay harness.
@immutable
class FramePacerConfig {
  const FramePacerConfig({
    this.stationaryFps = 3,
    this.cruiseFps = 18,
    this.standardFps = 30,
    this.burstFps = 60,
    this.guardFps = 30,
    this.stoppedSpeedKmh = 2,
    this.stationaryHoldSec = 15,
    this.cruiseSpeedKmh = 20,
    this.cruiseMaxHeadingDelta = 5,
    this.cruiseDwellSec = 20,
    this.burstMinHeadingDelta = 15,
    this.burstReleaseSec = 3,
    this.cooldownSec = 4,
    this.guardBatteryPct = 30,
    this.guardClearHoldSec = 10,
  });

  final int stationaryFps;
  final int cruiseFps;
  final int standardFps;
  final int burstFps;
  final int guardFps;
  final double stoppedSpeedKmh;
  final double stationaryHoldSec;
  final double cruiseSpeedKmh;
  final double cruiseMaxHeadingDelta;
  final double cruiseDwellSec;
  final double burstMinHeadingDelta;
  final double burstReleaseSec;

  /// Hysteresis window: a candidate mode must persist this long before the
  /// pacer commits (spec: 3–5 s; never flicker between adjacent states).
  final double cooldownSec;
  final double guardBatteryPct;

  /// Guard must stay clear this long before normal policy resumes.
  final double guardClearHoldSec;
}

/// Dynamic frame-rate policy with 3–5 s hysteresis and immediate safety
/// guard overrides. See docs/ARCHITECTURE.md §3.
class FramePacer {
  FramePacer({
    this.config = const FramePacerConfig(),
    this.preference = UserFpsPreference.autoDynamic,
    this.onModeChanged,
  });

  final FramePacerConfig config;
  UserFpsPreference preference;
  final void Function(HudFrameMode previous, HudFrameMode next)? onModeChanged;

  HudFrameMode _mode = HudFrameMode.standard;
  HudFrameMode? _pendingMode;
  DateTime? _pendingSince;
  DateTime? _slowSpeedSince;
  DateTime? _cruiseDwellSince;
  DateTime? _guardClearSince;

  HudFrameMode get mode => _mode;

  /// The hard FPS cap the renderer + platform display bridge must enforce.
  /// Never above 60; never uncapped on ProMotion/LTPO displays.
  int get targetFps {
    final int base = switch (_mode) {
      HudFrameMode.stationary => config.stationaryFps,
      HudFrameMode.highwayCruise => config.cruiseFps,
      HudFrameMode.standard => config.standardFps,
      HudFrameMode.burstTurn => config.burstFps,
      HudFrameMode.ecoLock => config.guardFps,
    };
    return switch (preference) {
      UserFpsPreference.autoDynamic => base,
      UserFpsPreference.locked30 => base > 30 ? 30 : base,
      UserFpsPreference.longHaulEco => base > 15 ? 15 : base,
    };
  }

  /// Feed one fused sensor tick. Safe to call at any rate (1–60 Hz); the
  /// policy itself is rate-independent.
  void update(DrivingInputs inputs) {
    final DateTime ts = inputs.timestamp;

    // --- Low-speed tracking (stationary detection) -----------------------
    if (inputs.speedKmh < config.stoppedSpeedKmh) {
      _slowSpeedSince ??= ts;
    } else {
      _slowSpeedSince = null;
    }

    // --- Guard override: immediate, no cooldown (safety path) ------------
    final bool guardActive = _guardActive(inputs);
    if (guardActive) {
      _guardClearSince = null;
      _pendingMode = null;
      _pendingSince = null;
      _setMode(HudFrameMode.ecoLock);
      return;
    }
    if (_mode == HudFrameMode.ecoLock) {
      _guardClearSince ??= ts;
      final bool holdElapsed = ts
              .difference(_guardClearSince!)
              .inMilliseconds >=
          (config.guardClearHoldSec * 1000).round();
      if (!holdElapsed) {
        return; // Hold eco lock until the guard has been clear long enough.
      }
      // Hold elapsed: let normal policy resume. The timer is NOT re-armed
      // here (the guardActive branch resets it if the guard re-engages),
      // otherwise every tick would re-enter the hold and the hysteresis
      // commit below could never run again.
    }

    // --- Desired mode ------------------------------------------------------
    final HudFrameMode desired = _desiredMode(inputs, ts);

    // --- Hysteresis commit -------------------------------------------------
    if (desired == _mode) {
      _pendingMode = null;
      _pendingSince = null;
      return;
    }
    if (_pendingMode != desired) {
      _pendingMode = desired;
      _pendingSince = ts;
      return;
    }
    final int heldMs = ts.difference(_pendingSince!).inMilliseconds;
    if (heldMs >= (config.cooldownSec * 1000).round()) {
      _setMode(desired);
      _pendingMode = null;
      _pendingSince = null;
    }
  }

  bool _guardActive(DrivingInputs inputs) {
    final bool lowBatteryUnplugged =
        !inputs.isCharging && inputs.batteryPercent < config.guardBatteryPct;
    final bool thermalHot = inputs.thermal == ThermalLevel.serious ||
        inputs.thermal == ThermalLevel.critical;
    return lowBatteryUnplugged || thermalHot;
  }

  HudFrameMode _desiredMode(DrivingInputs inputs, DateTime ts) {
    // Stationary: held below stopped speed for the full dwell.
    if (_slowSpeedSince != null &&
        ts.difference(_slowSpeedSince!).inMilliseconds >=
            (config.stationaryHoldSec * 1000).round()) {
      return HudFrameMode.stationary;
    }

    // Burst-on-turn: only while charging with acceptable thermals.
    final bool thermalOk = inputs.thermal == ThermalLevel.nominal ||
        inputs.thermal == ThermalLevel.fair;
    final bool burstCandidate = inputs.headingDeltaDegPerSec >
            config.burstMinHeadingDelta &&
        inputs.isCharging &&
        thermalOk;
    if (burstCandidate) {
      return HudFrameMode.burstTurn;
    }

    // Highway cruise: sustained low heading delta at speed.
    final bool cruiseCandidate = inputs.speedKmh >= config.cruiseSpeedKmh &&
        inputs.headingDeltaDegPerSec < config.cruiseMaxHeadingDelta;
    if (cruiseCandidate) {
      _cruiseDwellSince ??= ts;
      final bool dwellMet = ts
              .difference(_cruiseDwellSince!)
              .inMilliseconds >=
          (config.cruiseDwellSec * 1000).round();
      return dwellMet ? HudFrameMode.highwayCruise : HudFrameMode.standard;
    }
    _cruiseDwellSince = null;

    return HudFrameMode.standard;
  }

  void _setMode(HudFrameMode next) {
    if (next == _mode) return;
    final HudFrameMode previous = _mode;
    _mode = next;
    onModeChanged?.call(previous, next);
  }
}
