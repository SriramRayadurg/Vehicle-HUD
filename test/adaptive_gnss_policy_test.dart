import 'package:flutter_test/flutter_test.dart';
import 'package:windshield_hud/core/sensors/adaptive_gnss_policy.dart';
import 'package:windshield_hud/core/sensors/gnss_models.dart';

GnssFix fix({
  required double lat,
  required double lon,
  double accuracyM = 10,
}) {
  return GnssFix(
    latitude: lat,
    longitude: lon,
    speedKmh: 100,
    headingDeg: 90,
    accuracyMeters: accuracyM,
    timestamp: DateTime.utc(2026, 1, 1),
  );
}

void main() {
  final AdaptiveGnssPolicy policy = AdaptiveGnssPolicy();
  final DateTime t0 = DateTime.utc(2026, 1, 1);

  group('noisy-fix rejection', () {
    test('fixes worse than 50 m accuracy are rejected', () {
      expect(policy.accepts(fix(lat: 1, lon: 1, accuracyM: 50)), isTrue);
      expect(policy.accepts(fix(lat: 1, lon: 1, accuracyM: 50.1)), isFalse);
      expect(policy.accepts(fix(lat: 1, lon: 1, accuracyM: 999)), isFalse);
    });

    test('distance filter suppresses sub-25 m crawler fixes', () {
      final GnssFix last = fix(lat: 52.5200, lon: 13.4050);
      final GnssFix crawler = fix(lat: 52.5201, lon: 13.4050); // ~11 m
      final GnssFix mover = fix(lat: 52.5210, lon: 13.4050); // ~111 m
      expect(policy.passesDistanceFilter(last, crawler), isFalse);
      expect(policy.passesDistanceFilter(last, mover), isTrue);
    });
  });

  group('demand classification with hysteresis', () {
    test('demand does not flap: candidate needs 5 s to commit', () {
      final AdaptiveGnssPolicy p = AdaptiveGnssPolicy();
      // Maneuver signature appears.
      final GnssDemand d1 = p.classify(
        speedKmh: 60,
        headingDeltaDegPerSec: 30,
        timestamp: t0,
      );
      expect(d1, GnssDemand.standard); // hysteresis holds current demand
      final GnssDemand d2 = p.classify(
        speedKmh: 60,
        headingDeltaDegPerSec: 30,
        timestamp: t0.add(const Duration(seconds: 3)),
      );
      expect(d2, GnssDemand.standard); // still inside window
      final GnssDemand d3 = p.classify(
        speedKmh: 60,
        headingDeltaDegPerSec: 30,
        timestamp: t0.add(const Duration(seconds: 5)),
      );
      expect(d3, GnssDemand.maneuver); // window elapsed, commit
    });

    test('returns to cruise classification after sustained straight driving',
        () {
      final AdaptiveGnssPolicy p = AdaptiveGnssPolicy();
      p.classify(
        speedKmh: 60,
        headingDeltaDegPerSec: 30,
        timestamp: t0,
      );
      p.classify(
        speedKmh: 60,
        headingDeltaDegPerSec: 30,
        timestamp: t0.add(const Duration(seconds: 5)),
      );
      expect(p.currentDemand, GnssDemand.maneuver);
      // Hysteresis again: first straight sample holds, second commits.
      final GnssDemand hold = p.classify(
        speedKmh: 110,
        headingDeltaDegPerSec: 1,
        timestamp: t0.add(const Duration(seconds: 20)),
      );
      expect(hold, GnssDemand.maneuver);
      final GnssDemand back = p.classify(
        speedKmh: 110,
        headingDeltaDegPerSec: 1,
        timestamp: t0.add(const Duration(seconds: 25)),
      );
      expect(back, GnssDemand.highwayCruise);
    });

    test('hard braking triggers maneuver demand via accel', () {
      final AdaptiveGnssPolicy p = AdaptiveGnssPolicy();
      p.classify(
        speedKmh: 100,
        headingDeltaDegPerSec: 0,
        accelMps2: -3.5,
        timestamp: t0,
      );
      p.classify(
        speedKmh: 90,
        headingDeltaDegPerSec: 0,
        accelMps2: -3.5,
        timestamp: t0.add(const Duration(seconds: 5)),
      );
      expect(p.currentDemand, GnssDemand.maneuver);
    });
  });

  group('radio intervals', () {
    test('interval table matches spec bands', () {
      expect(policy.intervalFor(GnssDemand.maneuver, stationaryFor: Duration.zero),
          const Duration(milliseconds: 300),);
      expect(policy.intervalFor(GnssDemand.standard, stationaryFor: Duration.zero),
          const Duration(milliseconds: 500),);
      expect(policy.intervalFor(GnssDemand.highwayCruise, stationaryFor: Duration.zero),
          const Duration(milliseconds: 1000),);
    });

    test('stationary heartbeats at 60 s, suspends after 2 min', () {
      expect(
        policy.intervalFor(GnssDemand.stationary,
            stationaryFor: const Duration(seconds: 60),),
        const Duration(seconds: 60),
      );
      expect(
        policy.intervalFor(GnssDemand.stationary,
            stationaryFor: const Duration(seconds: 150),),
        isNull, // suspend
      );
    });
  });
}
