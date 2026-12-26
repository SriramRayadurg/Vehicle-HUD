import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vector_math/vector_math_64.dart' show Vector3;

import 'package:windshield_hud/hud/renderer/calibration.dart';
import 'package:windshield_hud/hud/themes/hud_tokens.dart';

void main() {
  const Size screen = Size(1000, 500);

  group('hudRect', () {
    test('default calibration covers the full screen', () {
      const MountCalibration c = MountCalibration();
      expect(c.hudRect(screen), const Rect.fromLTWH(0, 0, 1000, 500));
    });

    test('X/Y offset shifts the rect and clamps at +/-25%', () {
      const MountCalibration c = MountCalibration(offsetX: 0.1, offsetY: -0.05);
      final Rect r = c.hudRect(screen);
      expect(r.left, 100);
      expect(r.top, -25); // offsetY -0.05 lifts the rect 25px above the top edge
      final MountCalibration clamped =
          c.withOffsetNudge(const Offset(0.5, 0.5));
      expect(clamped.offsetX, MountCalibration.maxOffset);
      expect(clamped.offsetY, MountCalibration.maxOffset);
    });
  });

  group('corner-drag resize', () {
    test('dragging topLeft inward shrinks the rect from that corner', () {
      const MountCalibration c = MountCalibration();
      final MountCalibration resized =
          c.applyCornerDrag(CornerHandle.topLeft, const Offset(100, 50), screen);
      expect(resized.edgeLeft, closeTo(0.1, 1e-9));
      expect(resized.edgeTop, closeTo(0.1, 1e-9));
      expect(resized.edgeRight, 1.0); // opposite edges preserved
      expect(resized.edgeBottom, 1.0);
    });

    test('minimum span clamp: HUD never shrinks below 40%', () {
      const MountCalibration c = MountCalibration();
      final MountCalibration resized = c.applyCornerDrag(
        CornerHandle.bottomLeft,
        const Offset(900, 0), // drag left edge far right
        screen,
      );
      expect(resized.edgeLeft, closeTo(1.0 - MountCalibration.minEdgeSpan, 1e-9));
      expect(resized.widthFraction,
          closeTo(MountCalibration.minEdgeSpan, 1e-9),);
    });

    test('edges clamp to screen bounds', () {
      const MountCalibration c = MountCalibration();
      final MountCalibration out =
          c.applyCornerDrag(CornerHandle.bottomRight, const Offset(500, 500), screen);
      expect(out.edgeRight, 1.0);
      expect(out.edgeBottom, 1.0);
    });
  });

  group('mount transforms', () {
    test('mirror flips X about screen center', () {
      final Matrix4 m = mountTransformMatrix(MountTransform.mirror, screen);
      final Vector3 p = m.transform3(Vector3(100, 50, 0));
      expect(p.x, closeTo(900, 1e-6));
      expect(p.y, closeTo(50, 1e-6));
    });

    test('flip180 rotates about screen center', () {
      final Matrix4 m = mountTransformMatrix(MountTransform.flip180, screen);
      final Vector3 p = m.transform3(Vector3(0, 0, 0));
      expect(p.x, closeTo(1000, 1e-6));
      expect(p.y, closeTo(500, 1e-6));
    });

    test('direct is identity', () {
      final Matrix4 m = mountTransformMatrix(MountTransform.direct, screen);
      final Vector3 p = m.transform3(Vector3(123, 456, 0));
      expect(p.x, closeTo(123, 1e-6));
      expect(p.y, closeTo(456, 1e-6));
    });
  });

  group('burn-in pixel shift', () {
    test('deterministic for the same instant', () {
      const BurnInSpec spec = BurnInSpec();
      final DateTime now = DateTime.utc(2026, 1, 1, 12, 0);
      expect(spec.shiftAt(now), spec.shiftAt(now));
    });

    test('bounded by shiftPx and cycles over time', () {
      const BurnInSpec spec = BurnInSpec(shiftPx: 5, intervalMinutes: 10);
      final DateTime base = DateTime.utc(2026, 1, 1, 12, 0);
      Offset seen = Offset.zero;
      bool changed = false;
      Offset prev = spec.shiftAt(base);
      for (int i = 0; i < 40; i++) {
        final Offset s = spec.shiftAt(base.add(Duration(minutes: i * 10)));
        expect(s.distance, lessThanOrEqualTo(5 * 1.5));
        if (s != prev) changed = true;
        prev = s;
        seen = s;
      }
      expect(changed, isTrue);
      expect(seen, isNotNull);
    });

    test('disabled spec never shifts', () {
      const BurnInSpec spec = BurnInSpec(enabled: false);
      expect(spec.shiftAt(DateTime.utc(2026)), Offset.zero);
    });
  });
}
