import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:windshield_hud/core/sensors/dead_reckoning.dart';
import 'package:windshield_hud/core/sensors/gnss_models.dart';

void main() {
  final DateTime t0 = DateTime.utc(2026, 1, 1, 12);

  GnssFix anchor({double lat = 52.52, double lon = 13.40, double speedKmh = 100, double headingDeg = 90}) {
    return GnssFix(
      latitude: lat,
      longitude: lon,
      speedKmh: speedKmh,
      headingDeg: headingDeg,
      accuracyMeters: 8,
      timestamp: t0,
    );
  }

  group('confidence decay', () {
    test('1.0 at anchor, exponential half-life decay after', () {
      final DeadReckoningEstimator dr =
          DeadReckoningEstimator(confidenceHalfLife: const Duration(seconds: 20));
      dr.updateAnchor(anchor());
      expect(dr.confidenceAt(t0), 1.0);
      // One half-life later: 0.5.
      expect(
        dr.confidenceAt(t0.add(const Duration(seconds: 20))),
        closeTo(0.5, 0.001),
      );
      // Two half-lives: 0.25.
      expect(
        dr.confidenceAt(t0.add(const Duration(seconds: 40))),
        closeTo(0.25, 0.001),
      );
    });

    test('no anchor => zero confidence', () {
      final DeadReckoningEstimator dr = DeadReckoningEstimator();
      expect(dr.confidenceAt(t0), 0);
      expect(dr.estimateAt(t0), isNull);
    });
  });

  group('forward-geodesic interpolation', () {
    test('eastbound heading advances longitude only', () {
      final DeadReckoningEstimator dr = DeadReckoningEstimator();
      dr.updateAnchor(anchor(speedKmh: 100, headingDeg: 90));
      final DeadReckonedPosition? p =
          dr.estimateAt(t0.add(const Duration(seconds: 36)));
      expect(p, isNotNull);
      // 100 km/h * 36 s = 1 km east: dLon ~ 1000 / (111320*cos(52.52)) deg.
      expect(p!.latitude, closeTo(52.52, 0.0005));
      final double expectedLon =
          13.40 + 1000.0 / (111320.0 * math.cos(52.52 * math.pi / 180));
      expect(p.longitude, closeTo(expectedLon, 0.0005));
      // 36 s at 20 s half-life => ~0.29 remaining confidence.
      expect(p.confidence, greaterThan(0.25));
    });

    test('northbound heading advances latitude only', () {
      final DeadReckoningEstimator dr = DeadReckoningEstimator();
      dr.updateAnchor(anchor(speedKmh: 36, headingDeg: 0)); // 10 m/s north
      final DeadReckonedPosition? p =
          dr.estimateAt(t0.add(const Duration(seconds: 10)));
      expect(p, isNotNull);
      expect(p!.longitude, closeTo(13.40, 0.0005));
      expect(p.latitude, closeTo(52.52 + 100.0 / 111320.0, 0.0005));
    });

    test('estimate returns null once confidence < min usable', () {
      final DeadReckoningEstimator dr =
          DeadReckoningEstimator(confidenceHalfLife: const Duration(seconds: 10));
      dr.updateAnchor(anchor());
      // 10 half-lives => confidence ~0.001 < 0.15.
      expect(dr.estimateAt(t0.add(const Duration(seconds: 100))), isNull);
    });

    test('longitude wraps across the antimeridian', () {
      final DeadReckoningEstimator dr = DeadReckoningEstimator();
      dr.updateAnchor(anchor(lat: 0, lon: 179.995, speedKmh: 100, headingDeg: 90));
      final DeadReckonedPosition? p =
          dr.estimateAt(t0.add(const Duration(seconds: 36)));
      expect(p, isNotNull);
      expect(p!.longitude, lessThan(0)); // wrapped past +180
    });
  });

  group('anchor discipline', () {
    test('dead-reckoned samples can never re-anchor', () {
      final DeadReckoningEstimator dr = DeadReckoningEstimator();
      dr.updateAnchor(anchor());
      expect(
        () => dr.updateAnchor(GnssFix(
          latitude: 1,
          longitude: 1,
          speedKmh: 0,
          headingDeg: 0,
          accuracyMeters: 5,
          timestamp: t0.add(const Duration(seconds: 1)),
          source: FixSource.deadReckoned,
        ),),
        throwsA(isA<AssertionError>()),
      );
    });
  });
}
