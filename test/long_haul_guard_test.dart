import 'package:flutter_test/flutter_test.dart';
import 'package:windshield_hud/core/fps/frame_pacer.dart';
import 'package:windshield_hud/core/sensors/gnss_models.dart';
import 'package:windshield_hud/hud/guard/long_haul_guard.dart';

void main() {
  final DateTime t0 = DateTime.utc(2026, 1, 1, 10);

  group('battery drain estimator', () {
    test('computes %/hour from a 30-minute span (5% drop => 10 %/h)', () {
      final BatteryDrainEstimator e = BatteryDrainEstimator();
      e.addSample(t0, 80);
      e.addSample(t0.add(const Duration(minutes: 30)), 75);
      expect(e.percentPerHour(), closeTo(10.0, 1e-9));
    });

    test('returns null until >= 5 minutes of history', () {
      final BatteryDrainEstimator e = BatteryDrainEstimator();
      e.addSample(t0, 80);
      e.addSample(t0.add(const Duration(minutes: 2)), 79.8);
      expect(e.percentPerHour(), isNull);
    });

    test('flat or charging samples report 0 drain', () {
      final BatteryDrainEstimator e = BatteryDrainEstimator();
      e.addSample(t0, 80);
      e.addSample(t0.add(const Duration(minutes: 20)), 80);
      expect(e.percentPerHour(), 0);
    });

    test('prunes samples outside the window and caps memory', () {
      final BatteryDrainEstimator e = BatteryDrainEstimator(
        window: const Duration(minutes: 10),
      );
      for (int i = 0; i < 400; i++) {
        e.addSample(t0.add(Duration(minutes: i)), 80 - i * 0.01);
      }
      // Still answers from the retained window only.
      expect(e.percentPerHour(), isNotNull);
    });
  });

  group('thermal advisor', () {
    const ThermalAdvisor advisor = ThermalAdvisor();

    test('nominal => no banner', () {
      expect(
        advisor.advise(
          thermal: ThermalLevel.nominal,
          isCharging: false,
          brightnessOverride: 0.5,
        ),
        GuardBannerLevel.none,
      );
    });

    test('fair => EARLY solar-overheat warning (before throttling)', () {
      expect(
        advisor.advise(
          thermal: ThermalLevel.fair,
          isCharging: true,
          brightnessOverride: 0.9,
        ),
        GuardBannerLevel.earlyOverheat,
      );
    });

    test('serious/critical => urgent banner', () {
      expect(
        advisor.advise(
          thermal: ThermalLevel.serious,
          isCharging: false,
          brightnessOverride: null,
        ),
        GuardBannerLevel.urgentOverheat,
      );
    });
  });

  group('guard snapshot', () {
    test('flags over-budget drain and renders overlay lines', () {
      const GuardSnapshot snap = GuardSnapshot(
        estimatedPercentPerHour: 9.4,
        targetFps: 30,
        mode: HudFrameMode.standard,
        preference: UserFpsPreference.autoDynamic,
        isCharging: false,
        batteryPercent: 42,
        thermal: ThermalLevel.nominal,
        gpsHz: 1.0,
        readout: TripReadout(
          odometerKm: 128.4,
          movingTime: Duration(hours: 1, minutes: 42),
          averageSpeedKmh: 84,
        ),
        banner: GuardBannerLevel.none,
      );
      expect(snap.withinBudget, isFalse);
      final List<String> lines = snap.lines();
      expect(lines.first, contains('9.4 %/h'));
      expect(lines.first, contains('OVER BUDGET'));
      expect(lines.join('\n'), contains('FPS 30'));
      expect(lines.join('\n'), contains('ODO 128.4 km'));
    });

    test('unknown estimate renders as -- and stays within budget', () {
      const GuardSnapshot snap = GuardSnapshot(
        estimatedPercentPerHour: null,
        targetFps: 18,
        mode: HudFrameMode.highwayCruise,
        preference: UserFpsPreference.autoDynamic,
        isCharging: true,
        batteryPercent: 90,
        thermal: ThermalLevel.nominal,
        gpsHz: 0,
        readout: TripReadout(),
        banner: GuardBannerLevel.none,
      );
      expect(snap.withinBudget, isTrue);
      expect(snap.lines().first, contains('-- %/h'));
    });
  });
}
