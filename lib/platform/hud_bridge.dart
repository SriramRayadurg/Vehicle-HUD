import 'package:flutter/services.dart';

import '../core/sensors/gnss_models.dart';

/// Native bridge constants + typed Dart wrappers (docs/ARCHITECTURE.md §6).
///
/// Platform implementations land with Batch 3 (foreground location service)
/// and Batch 4 (thermal throttling, frame-cap enforcement, deep links). The
/// Dart side is final for Batch 1 so the core modules can be built and
/// tested against these signatures now.
class HudChannels {
  const HudChannels._();

  /// Dart <-> native: adaptive GNSS control, power/thermal pushes, deep links.
  static const MethodChannel sensors = MethodChannel('windshield_hud/sensors');

  /// Dart -> native: hard frame-rate caps, orientation lock, brightness.
  static const MethodChannel display = MethodChannel('windshield_hud/display');

  /// Auto-launch hooks: Bluetooth / NFC / iOS Shortcuts -> Mirror Mode.
  static const MethodChannel automation = MethodChannel('windshield_hud/automation');

  /// Native -> Dart thermal state stream (<= 0.1 Hz, OS-notification driven).
  static const EventChannel thermal = EventChannel('windshield_hud/thermal');

  /// Native -> Dart filtered fix stream (accuracy/distance/hysteresis gates
  /// applied natively; Dart never sees raw 10 Hz chatter). Batch 3.
  static const EventChannel locations = EventChannel('windshield_hud/locations');
}

/// Enforces the active FPS cap on the real display surface.
///
/// Android 11+: `Surface.setFrameRate(FIXED_RATE)` on the Flutter surface;
/// Android 10: Choreographer frame skipping. iOS:
/// `CADisplayLink.preferredFramesPerSecond` — the app must never ride
/// ProMotion/LTPO uncapped.
class DisplayCapController {
  const DisplayCapController();

  /// Called by the fusion layer whenever `FramePacer.targetFps` commits.
  Future<void> requestFrameCap(int fps) {
    assert(fps > 0 && fps <= 60, 'HUD frame caps are 1–60 by policy.');
    return HudChannels.display
        .invokeMethod<void>('requestFrameCap', <String, Object?>{'fps': fps});
  }

  /// "landscape" | "landscape180" (mirror/inverted mount) | "portrait".
  Future<void> setOrientationLock(String mode) {
    return HudChannels.display
        .invokeMethod<void>('setOrientationLock', <String, Object?>{'mode': mode});
  }

  /// Blind full-screen vertical-swipe brightness override, 0.0–1.0.
  Future<void> setBrightnessOverride(double level) {
    assert(level >= 0.0 && level <= 1.0);
    return HudChannels.display.invokeMethod<void>(
      'setScreenBrightnessOverride',
      <String, Object?>{'level': level},
    );
  }
}

/// Sensor-side bridge: adaptive GNSS demand + OBD toggle + deep links.
class SensorBridge {
  const SensorBridge();

  /// Tells the native foreground service which sampling demand to run.
  /// Called from `AdaptiveGnssPolicy.classify` transitions only — never
  /// per-fix.
  Future<void> startAdaptiveGnss(String demand) {
    return HudChannels.sensors
        .invokeMethod<void>('startAdaptiveGnss', <String, Object?>{'demand': demand});
  }

  Future<void> setObdProvider({required bool enabled}) {
    return HudChannels.sensors
        .invokeMethod<void>('setObdProvider', <String, Object?>{'enabled': enabled});
  }

  /// Registers BT/NFC/Shortcut auto-launch into Mirror Mode (Batch 4).
  Future<void> registerAutoLaunch(List<String> modes) {
    return HudChannels.automation
        .invokeMethod<void>('registerAutoLaunch', <String, Object?>{'modes': modes});
  }
}

/// Thermal state stream (EventChannel wrapper). Fans out to FramePacer guard
/// and the Long-Haul Guard overlay's early solar-overheat banner.
class ThermalBridge {
  const ThermalBridge();

  Stream<ThermalLevel> states() {
    return HudChannels.thermal
        .receiveBroadcastStream()
        .map((Object? event) {
          final Map<Object?, Object?> map = Map<Object?, Object?>.from(
            event! as Map<Object?, Object?>,
          );
          return thermalLevelFromName(map['state'] as String?);
        });
  }
}
