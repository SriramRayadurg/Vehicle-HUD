import 'package:flutter_test/flutter_test.dart';
import 'package:windshield_hud/core/sensors/fusion_pipeline.dart';
import 'package:windshield_hud/core/sensors/gnss_models.dart';

GnssFix fix({
  required double lat,
  required double lon,
  required double speedKmh,
  required double headingDeg,
  double accuracyM = 8,
  DateTime? at,
}) {
  return GnssFix(
    latitude: lat,
    longitude: lon,
    speedKmh: speedKmh,
    headingDeg: headingDeg,
    accuracyMeters: accuracyM,
    timestamp: at ?? DateTime.utc(2026, 1, 1, 12),
  );
}

void main() {
  final DateTime t0 = DateTime.utc(2026, 1, 1, 12);

  group('speed smoothing', () {
    test('EMA converges toward steady speed', () {
      final SpeedSmoother s = SpeedSmoother(alpha: 0.5);
      s.update(100);
      s.update(100);
      expect(s.value, closeTo(100, 0.001));
      s.update(80);
      expect(s.value, closeTo(90, 0.001));
    });

    test('single noisy spike is gated, sustained change is accepted', () {
      final SpeedSmoother s = SpeedSmoother(alpha: 0.5, jumpGateKmh: 30);
      s.update(100);
      // One-off spike: rejected, value holds.
      s.update(160);
      expect(s.value!, lessThan(110));
      // Sustained across confirm samples: accepted.
      s.update(160);
      s.update(160);
      s.update(160);
      expect(s.value!, greaterThan(120));
    });
  });

  group('heading smoothing', () {
    test('takes the short path across the 0/360 wrap', () {
      final HeadingSmoother h = HeadingSmoother(alpha: 0.5);
      h.update(350);
      final double v = h.update(10);
      // Short-path delta is +20 (not -340): result between 350 and 10 via 0.
      expect(v, anyOf(closeTo(0, 0.001), closeTo(360, 0.001)));
    });
  });

  group('tunnel state machine', () {
    test('enters after grace while moving, exits after clean hold', () {
      final TunnelStateMachine t = TunnelStateMachine(
        entryGraceSec: 3,
        exitHoldSec: 5,
      );
      expect(
        t.update(
          fix: fix(lat: 1, lon: 1, speedKmh: 50, headingDeg: 90, at: t0),
          speedKmh: 50,
          now: t0,
        ),
        isFalse,
      );
      // 4 s without a fix while moving => tunnel.
      expect(
        t.update(fix: null, speedKmh: 50, now: t0.add(const Duration(seconds: 4))),
        isTrue,
      );
      // First good fix: still in tunnel (exit needs 5 s clean).
      expect(
        t.update(
          fix: fix(lat: 1, lon: 1, speedKmh: 50, headingDeg: 90, at: t0.add(const Duration(seconds: 5))),
          speedKmh: 50,
          now: t0.add(const Duration(seconds: 5)),
        ),
        isTrue,
      );
      expect(
        t.update(
          fix: fix(lat: 1, lon: 1, speedKmh: 50, headingDeg: 90, at: t0.add(const Duration(seconds: 11))),
          speedKmh: 50,
          now: t0.add(const Duration(seconds: 11)),
        ),
        isFalse,
      );
    });

    test('stopped vehicles never enter tunnel mode', () {
      final TunnelStateMachine t = TunnelStateMachine(entryGraceSec: 1);
      t.update(
        fix: fix(lat: 1, lon: 1, speedKmh: 0, headingDeg: 0, at: t0),
        speedKmh: 0,
        now: t0,
      );
      expect(
        t.update(fix: null, speedKmh: 0, now: t0.add(const Duration(seconds: 10))),
        isFalse,
      );
    });
  });

  group('fusion pipeline', () {
    test('fresh fixes => gnss source, full confidence', () {
      final FusionPipeline p = FusionPipeline();
      p.onFix(fix(lat: 52.52, lon: 13.40, speedKmh: 100, headingDeg: 90, at: t0));
      final FusedSample s = p.sampleAt(t0.add(const Duration(milliseconds: 500)));
      expect(s.source, FusionSource.gnss);
      expect(s.confidence, 1.0);
      expect(s.tunnelMode, isFalse);
      expect(s.speedKmh, closeTo(100, 1));
    });

    test('fix loss => tunnel mode + dead-reckoned advancing position', () {
      final FusionPipeline p = FusionPipeline();
      p.onFix(fix(
        lat: 52.52,
        lon: 13.40,
        speedKmh: 100,
        headingDeg: 90, // east
        at: t0,
      ),);
      final DateTime later = t0.add(const Duration(seconds: 6));
      p.sampleAt(t0); // prime: registers the last good fix for the tunnel SM
      final FusedSample s = p.sampleAt(later);
      expect(s.tunnelMode, isTrue);
      expect(s.source, FusionSource.deadReckoned);
      expect(s.confidence, lessThan(1.0));
      // Moving east: longitude must advance, latitude hold roughly.
      expect(s.longitude, greaterThan(13.40));
      expect((s.latitude - 52.52).abs(), lessThan(0.001));
    });

    test('OBD speed overrides dead reckoning in tunnel', () {
      final FusionPipeline p = FusionPipeline();
      p.onFix(fix(lat: 52.52, lon: 13.40, speedKmh: 100, headingDeg: 90, at: t0));
      p.onObdSpeed(88);
      p.sampleAt(t0); // prime the tunnel SM with the fresh fix
      final FusedSample s = p.sampleAt(t0.add(const Duration(seconds: 6)));
      expect(s.tunnelMode, isTrue);
      expect(s.speedKmh, 88);
      expect(s.source, FusionSource.obd);
    });

    test('noisy fixes (>50 m accuracy) never anchor', () {
      final FusionPipeline p = FusionPipeline();
      p.onFix(fix(
        lat: 52.52,
        lon: 13.40,
        speedKmh: 100,
        headingDeg: 90,
        accuracyM: 80,
        at: t0,
      ),);
      final FusedSample s = p.sampleAt(t0);
      // No anchor: sample is the empty fallback, not the noisy fix.
      expect(s.latitude, 0);
      expect(s.speedKmh, 0);
    });
  });
}
