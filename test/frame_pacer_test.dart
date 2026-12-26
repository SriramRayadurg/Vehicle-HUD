import 'package:flutter_test/flutter_test.dart';
import 'package:windshield_hud/core/fps/frame_pacer.dart';
import 'package:windshield_hud/core/sensors/gnss_models.dart';

DrivingInputs inputs({
  required DateTime ts,
  double speedKmh = 100,
  double headingDelta = 0,
  bool isCharging = false,
  double batteryPercent = 80,
  ThermalLevel thermal = ThermalLevel.nominal,
}) {
  return DrivingInputs(
    timestamp: ts,
    speedKmh: speedKmh,
    headingDeltaDegPerSec: headingDelta,
    isCharging: isCharging,
    batteryPercent: batteryPercent,
    thermal: thermal,
  );
}

void main() {
  final DateTime t0 = DateTime.utc(2026, 1, 1);
  DateTime at(int seconds) => t0.add(Duration(seconds: seconds));

  group('baseline policy', () {
    test('starts in standard mode at 30 FPS', () {
      final FramePacer pacer = FramePacer();
      expect(pacer.mode, HudFrameMode.standard);
      expect(pacer.targetFps, 30);
    });

    test('stationary requires 15 s dwell AND 4 s cooldown before commit', () {
      final FramePacer pacer = FramePacer();
      pacer.update(inputs(ts: t0, speedKmh: 0));
      // Dwell not yet met: still standard.
      pacer.update(inputs(ts: at(10), speedKmh: 0));
      expect(pacer.mode, HudFrameMode.standard);
      // Dwell met at 15 s -> pending standard->stationary, cooldown 4 s.
      pacer.update(inputs(ts: at(15), speedKmh: 0));
      expect(pacer.mode, HudFrameMode.standard);
      // Cooldown expires at 19 s; commit.
      pacer.update(inputs(ts: at(19), speedKmh: 0));
      expect(pacer.mode, HudFrameMode.stationary);
      expect(pacer.targetFps, pacer.config.stationaryFps);
    });

    test('speed blip resets stationary dwell (no flicker)', () {
      final FramePacer pacer = FramePacer();
      pacer.update(inputs(ts: t0, speedKmh: 0));
      pacer.update(inputs(ts: at(10), speedKmh: 0));
      pacer.update(inputs(ts: at(12), speedKmh: 30)); // blip
      pacer.update(inputs(ts: at(20), speedKmh: 0));
      pacer.update(inputs(ts: at(30), speedKmh: 0)); // dwell restarted at 20
      expect(pacer.mode, isNot(HudFrameMode.stationary));
      pacer.update(inputs(ts: at(35), speedKmh: 0)); // dwell met -> pending
      expect(pacer.mode, isNot(HudFrameMode.stationary));
      pacer.update(inputs(ts: at(39), speedKmh: 0)); // cooldown elapsed -> commit
      expect(pacer.mode, HudFrameMode.stationary);
    });

    test('highway cruise commits after 20 s dwell at 30 FPS -> 18 FPS', () {
      final FramePacer pacer = FramePacer();
      pacer.update(inputs(ts: t0, speedKmh: 110));
      pacer.update(inputs(ts: at(19), speedKmh: 110));
      expect(pacer.mode, HudFrameMode.standard); // dwell not met
      pacer.update(inputs(ts: at(20), speedKmh: 110));
      expect(pacer.mode, HudFrameMode.standard); // cooldown starts
      pacer.update(inputs(ts: at(24), speedKmh: 110));
      expect(pacer.mode, HudFrameMode.highwayCruise);
      expect(pacer.targetFps, 18);
    });
  });

  group('burst-on-turn', () {
    test('60 FPS burst only while charging with nominal/fair thermals', () {
      // Unplugged: no burst even at 30°/s.
      final FramePacer unplugged = FramePacer();
      unplugged.update(inputs(ts: t0, headingDelta: 30, isCharging: false));
      unplugged.update(inputs(ts: at(5), headingDelta: 30, isCharging: false));
      expect(unplugged.mode, isNot(HudFrameMode.burstTurn));

      // Charging + nominal: burst commits after cooldown.
      final FramePacer pacer = FramePacer();
      pacer.update(inputs(ts: t0, headingDelta: 30, isCharging: true));
      expect(pacer.mode, HudFrameMode.standard); // pending
      pacer.update(inputs(ts: at(4), headingDelta: 30, isCharging: true));
      expect(pacer.mode, HudFrameMode.burstTurn);
      expect(pacer.targetFps, 60);
    });

    test('no burst when thermal is serious even while charging', () {
      final FramePacer pacer = FramePacer();
      pacer.update(inputs(
        ts: t0,
        headingDelta: 30,
        isCharging: true,
        thermal: ThermalLevel.serious,
      ),);
      pacer.update(inputs(
        ts: at(5),
        headingDelta: 30,
        isCharging: true,
        thermal: ThermalLevel.serious,
      ),);
      expect(pacer.mode, HudFrameMode.ecoLock); // guard, not burst
    });
  });

  group('guard overrides (immediate, no cooldown)', () {
    test('unplugged below 30% locks eco immediately', () {
      final FramePacer pacer = FramePacer();
      pacer.update(inputs(ts: t0, isCharging: false, batteryPercent: 25));
      expect(pacer.mode, HudFrameMode.ecoLock);
      expect(pacer.targetFps, pacer.config.guardFps);
    });

    test('thermal critical locks eco immediately from any mode', () {
      final FramePacer pacer = FramePacer();
      pacer.update(inputs(ts: t0, isCharging: true, batteryPercent: 90));
      pacer.update(inputs(ts: at(30), headingDelta: 30, isCharging: true));
      pacer.update(inputs(ts: at(34), headingDelta: 30, isCharging: true));
      expect(pacer.mode, HudFrameMode.burstTurn);
      pacer.update(inputs(ts: at(35), thermal: ThermalLevel.critical));
      expect(pacer.mode, HudFrameMode.ecoLock);
    });

    test('eco holds until guard clear for 10 s, then hysteresis resumes', () {
      final FramePacer pacer = FramePacer();
      pacer.update(inputs(ts: t0, batteryPercent: 10)); // guard on
      pacer.update(inputs(ts: at(5), batteryPercent: 80)); // guard cleared
      expect(pacer.mode, HudFrameMode.ecoLock); // still holding
      pacer.update(inputs(ts: at(14), batteryPercent: 80)); // < 10 s clear
      expect(pacer.mode, HudFrameMode.ecoLock);
      pacer.update(inputs(ts: at(16), batteryPercent: 80)); // >= 10 s clear
      // Normal policy resumes; standard commits via 4 s cooldown at 20 s.
      pacer.update(inputs(ts: at(19), batteryPercent: 80));
      expect(pacer.mode, HudFrameMode.ecoLock);
      pacer.update(inputs(ts: at(20), batteryPercent: 80));
      expect(pacer.mode, isNot(HudFrameMode.ecoLock));
    });
  });

  group('user preference caps', () {
    test('locked30 disables 60 FPS burst', () {
      final FramePacer pacer =
          FramePacer(preference: UserFpsPreference.locked30);
      pacer.update(inputs(ts: t0, headingDelta: 30, isCharging: true));
      pacer.update(inputs(ts: at(5), headingDelta: 30, isCharging: true));
      expect(pacer.targetFps, lessThanOrEqualTo(30));
    });

    test('longHaulEco caps everything at 15 FPS', () {
      final FramePacer pacer =
          FramePacer(preference: UserFpsPreference.longHaulEco);
      pacer.update(inputs(ts: t0, speedKmh: 110));
      expect(pacer.targetFps, 15);
    });
  });

  group('hysteresis', () {
    test('oscillating desired mode never commits (pending resets)', () {
      final FramePacer pacer = FramePacer();
      // Alternate burst candidate / normal every 2 s: cooldown (4 s) never
      // completes for a single candidate.
      for (int s = 0; s < 20; s += 2) {
        final bool burst = (s ~/ 2) % 2 == 0;
        pacer.update(inputs(
          ts: at(s),
          headingDelta: burst ? 30 : 0,
          isCharging: true,
        ),);
      }
      // Last sample was non-burst at s=18; mode must still be standard.
      expect(pacer.mode, HudFrameMode.standard);
    });
  });
}
