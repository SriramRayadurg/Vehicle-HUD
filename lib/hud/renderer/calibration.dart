import 'package:flutter/material.dart';

import '../themes/hud_tokens.dart';

/// ---------------------------------------------------------------------------
/// Batch 2 — Windshield optics & mount calibration (spec item 8).
///
/// Pure, unit-testable model. The HUD rect is expressed as four edges in
/// screen-fraction space (0..1) so corner-drag resizing, X/Y offset
/// calibration, and 180°/mirror transforms are all deterministic math with no
/// widget dependencies.
/// ---------------------------------------------------------------------------

enum OrientationLockMode { landscape, landscape180, portrait }

enum CornerHandle { topLeft, topRight, bottomLeft, bottomRight }

@immutable
class MountCalibration {
  const MountCalibration({
    this.edgeLeft = 0.0,
    this.edgeTop = 0.0,
    this.edgeRight = 1.0,
    this.edgeBottom = 1.0,
    this.offsetX = 0.0,
    this.offsetY = 0.0,
    this.orientationLock = OrientationLockMode.landscape,
    this.mountTransform = MountTransform.direct,
    this.touchLock = false,
    this.brightnessOverride,
  });

  /// HUD region edges as fractions of screen size.
  final double edgeLeft;
  final double edgeTop;
  final double edgeRight;
  final double edgeBottom;

  /// Fine X/Y offset calibration in screen-fraction units (post-resize
  /// nudge so the projected image lands on the road, not the hood).
  final double offsetX;
  final double offsetY;

  final OrientationLockMode orientationLock;

  /// direct / mirror (windshield reflection) / flip180 (inverted mount).
  final MountTransform mountTransform;

  /// Accidental-tap protection: when true, all gestures are ignored.
  final bool touchLock;

  /// Blind vertical-swipe brightness override; null = follow OS.
  final double? brightnessOverride;

  static const double minEdgeSpan = 0.4; // HUD never shrinks below 40%
  static const double maxOffset = 0.25; // offsets clamped to ±25%

  double get widthFraction => edgeRight - edgeLeft;
  double get heightFraction => edgeBottom - edgeTop;

  /// Resolved HUD rectangle for a given screen size, including X/Y offsets.
  Rect hudRect(Size screen) {
    final double left = (edgeLeft + offsetX) * screen.width;
    final double top = (edgeTop + offsetY) * screen.height;
    return Rect.fromLTWH(
      left,
      top,
      widthFraction * screen.width,
      heightFraction * screen.height,
    );
  }

  /// Corner-drag resize: moves the two edges nearest [corner] by [delta]
  /// (px), preserving the opposite edges. Clamped to [minEdgeSpan] and the
  /// screen bounds.
  MountCalibration applyCornerDrag(CornerHandle corner, Offset delta, Size screen) {
    final double dx = delta.dx / screen.width;
    final double dy = delta.dy / screen.height;
    final bool leftCorner =
        corner == CornerHandle.topLeft || corner == CornerHandle.bottomLeft;
    final bool topCorner =
        corner == CornerHandle.topLeft || corner == CornerHandle.topRight;

    double l = edgeLeft, t = edgeTop, r = edgeRight, b = edgeBottom;
    if (leftCorner) {
      l = (l + dx).clamp(0.0, r - minEdgeSpan);
    } else {
      r = (r + dx).clamp(l + minEdgeSpan, 1.0);
    }
    if (topCorner) {
      t = (t + dy).clamp(0.0, b - minEdgeSpan);
    } else {
      b = (b + dy).clamp(t + minEdgeSpan, 1.0);
    }
    return copyWith(edgeLeft: l, edgeTop: t, edgeRight: r, edgeBottom: b);
  }

  /// Fine offset nudge (e.g. from calibration sliders), clamped.
  MountCalibration withOffsetNudge(Offset deltaFraction) {
    return copyWith(
      offsetX: (offsetX + deltaFraction.dx).clamp(-maxOffset, maxOffset),
      offsetY: (offsetY + deltaFraction.dy).clamp(-maxOffset, maxOffset),
    );
  }

  MountCalibration copyWith({
    double? edgeLeft,
    double? edgeTop,
    double? edgeRight,
    double? edgeBottom,
    double? offsetX,
    double? offsetY,
    OrientationLockMode? orientationLock,
    MountTransform? mountTransform,
    bool? touchLock,
    Object? brightnessOverride = _sentinel,
  }) {
    return MountCalibration(
      edgeLeft: edgeLeft ?? this.edgeLeft,
      edgeTop: edgeTop ?? this.edgeTop,
      edgeRight: edgeRight ?? this.edgeRight,
      edgeBottom: edgeBottom ?? this.edgeBottom,
      offsetX: offsetX ?? this.offsetX,
      offsetY: offsetY ?? this.offsetY,
      orientationLock: orientationLock ?? this.orientationLock,
      mountTransform: mountTransform ?? this.mountTransform,
      touchLock: touchLock ?? this.touchLock,
      brightnessOverride: brightnessOverride == _sentinel
          ? this.brightnessOverride
          : brightnessOverride as double?,
    );
  }

  static const Object _sentinel = Object();
}

/// Canvas transform for mirror / 180°-flip mounts, applied inside the HUD
/// painter before any drawing. Pure function so it is unit-testable.
Matrix4 mountTransformMatrix(MountTransform transform, Size size) {
  final Matrix4 m = Matrix4.identity();
  switch (transform) {
    case MountTransform.direct:
      return m;
    case MountTransform.mirror:
      // Horizontal flip about screen center.
      m.translate(size.width, 0);
      m.scale(-1.0, 1.0);
      return m;
    case MountTransform.flip180:
      m.translate(size.width / 2, size.height / 2);
      m.rotateZ(3.141592653589793);
      m.translate(-size.width / 2, -size.height / 2);
      return m;
  }
}

/// Burn-in pixel-shift: deterministic, bounded translation cycled every
/// [BurnInSpec.intervalMinutes]. Static HUD elements (speed digits, tapes)
/// creep by a few px so OLED pixels don't age unevenly.
@immutable
class BurnInSpec {
  const BurnInSpec({
    this.enabled = true,
    this.shiftPx = 5.0,
    this.intervalMinutes = 10,
  });

  final bool enabled;
  final double shiftPx;
  final int intervalMinutes;

  /// Deterministic offset from wall-clock time: same [now] always yields the
  /// same shift (testable, no state).
  Offset shiftAt(DateTime now) {
    if (!enabled) return Offset.zero;
    final int bucket = now.millisecondsSinceEpoch ~/ (intervalMinutes * 60 * 1000);
    const List<Offset> cycle = <Offset>[
      Offset(0, 0),
      Offset(1, 0),
      Offset(0, 1),
      Offset(-1, 0),
      Offset(0, -1),
      Offset(-1, -1),
      Offset(1, 0),
      Offset(0, 1),
    ];
    final Offset unit = cycle[bucket % cycle.length];
    return unit * shiftPx;
  }
}
