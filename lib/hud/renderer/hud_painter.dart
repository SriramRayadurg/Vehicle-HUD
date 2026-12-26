import 'package:flutter/material.dart';

import '../themes/hud_tokens.dart';
import 'calibration.dart';
import 'hud_state.dart';

/// ---------------------------------------------------------------------------
/// Batch 2 — Low-overdraw HUD painter.
///
/// Discipline baked in:
///  * Solid fills only — no shadows, no blurs, no masks, no shaders.
///  * Every stroke >= antiGhost.minStrokePx * strokeBoost (no hairlines that
///    merge under laminated-windshield double images).
///  * Glyph tracking widened by antiGhost.glyphTrackingFactor; line spacing
///    by antiGhost.lineSpacingFactor.
///  * Night/Mirror bundles are pure #000000 — OLED pixels off.
///  * One repaint per throttled tick; the painter is stateless between frames
///    (all motion comes from HudRenderState), so GC pressure stays flat.
/// ---------------------------------------------------------------------------
class HudPainter extends CustomPainter {
  HudPainter({
    required this.tokens,
    required this.state,
    required this.calibration,
    required this.burnIn,
    required this.density,
    required this.now,
    required this.brightnessIndicator,
    this.fontFamily,
    this.drawVectorStrip = true,
  });

  /// Optional explicit font family. Null in production (system default);
  /// the Batch 5 headless capture harness passes a loaded TTF family so
  /// widget-test frames render real glyphs instead of box glyphs.
  final String? fontFamily;

  final HudTokens tokens;
  final HudRenderState state;
  final MountCalibration calibration;
  final BurnInSpec burnIn;
  final LayoutDensity density;
  final DateTime now;

  /// 0..1 while the blind brightness swipe is active (drawn as a slim bar);
  /// null hides it.
  final double? brightnessIndicator;

  /// Patch Batch 1: when a PMTiles pack covers the position the HUD swaps the
  /// painted vector strip for the MapLibre panel at the exact same rect; the
  /// painter then skips drawing it (no double overdraw). Default true keeps
  /// the Eco vector-only strip fallback for missing packs.
  final bool drawVectorStrip;

  /// Single source of truth for the map strip geometry, shared by the painted
  /// Eco strip and the MapLibre panel overlay.
  static Rect vectorStripRect(Rect hud) => Rect.fromLTWH(
        hud.left + hud.width * 0.38,
        hud.bottom - hud.height * 0.34,
        hud.width * 0.58,
        hud.height * 0.30,
      );

  @override
  void paint(Canvas canvas, Size size) {
    // Full-screen backdrop first (pure black in night bundles).
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = tokens.background,
    );

    final Rect hud = calibration.hudRect(size);
    canvas
      ..save()
      ..clipRect(hud);

    canvas
      ..save()
      ..transform(mountTransformMatrix(calibration.mountTransform, size).storage)
      ..translate(burnIn.shiftAt(now).dx, burnIn.shiftAt(now).dy);

    _drawNextTurn(canvas, hud);
    _drawSpeed(canvas, hud);
    if (density != LayoutDensity.minimal) {
      _drawSpeedLimitBadge(canvas, hud);
      _drawHazardStrip(canvas, hud);
      _drawAvgZoneChip(canvas, hud);
      _drawCompassTape(canvas, hud);
      _drawGradeElevation(canvas, hud);
    }
    if (density == LayoutDensity.full) {
      if (drawVectorStrip) _drawMapStrip(canvas, hud);
      _drawPoiChip(canvas, hud);
    }
    if (state.tunnelMode) {
      _drawTunnelBanner(canvas, hud);
    }
    if (state.roadLabel.isNotEmpty && density != LayoutDensity.minimal) {
      _drawRoadLabel(canvas, hud);
    }

    canvas
      ..restore() // transform
      ..restore(); // clip

    if (brightnessIndicator != null) {
      _drawBrightnessBar(canvas, size);
    }
  }

  double _stroke(double base) =>
      (base * tokens.antiGhost.strokeBoost).clamp(tokens.antiGhost.minStrokePx, 12.0);

  // ---------------------------------------------------------------- layers --

  void _drawSpeed(Canvas canvas, Rect hud) {
    final double v = state.displaySpeed();
    final String unit = state.speedUnit == SpeedUnit.kmh ? 'km/h' : 'mph';
    final Offset center =
        Offset(hud.center.dx - hud.width * 0.12, hud.center.dy);
    _text(
      canvas,
      v.toStringAsFixed(0),
      center,
      hud.height * 0.34,
      tokens.speedValue,
    );
    _text(
      canvas,
      unit,
      Offset(center.dx + hud.width * 0.16, center.dy + hud.height * 0.10),
      hud.height * 0.07,
      tokens.speedUnit,
    );
  }

  void _drawSpeedLimitBadge(Canvas canvas, Rect hud) {
    final double? limit = state.speedLimitKmh;
    if (limit == null) return; // no data => no badge, never guessed
    final double shown =
        state.speedUnit == SpeedUnit.kmh ? limit : limit / 1.609344;
    final Offset c = Offset(hud.right - hud.width * 0.16, hud.center.dy);
    final double r = hud.height * 0.14;
    final Color ring = state.overspeed ? tokens.alertCritical : tokens.labelText;
    canvas.drawCircle(
      c,
      r,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = _stroke(state.overspeed ? 5.0 : 3.0)
        ..color = ring,
    );
    _text(
      canvas,
      shown.toStringAsFixed(0),
      c,
      r * 1.05,
      state.overspeed ? tokens.alertCritical : tokens.speedValue,
    );
    if (state.overspeed) {
      _text(
        canvas,
        'OVER',
        Offset(c.dx, c.dy + r * 1.6),
        hud.height * 0.05,
        tokens.alertCritical,
      );
    }
  }

  void _drawNextTurn(Canvas canvas, Rect hud) {
    final NextTurn? turn = state.nextTurn;
    if (turn == null) return;
    final Offset c = Offset(hud.center.dx, hud.top + hud.height * 0.12);
    _drawTurnArrow(canvas, c, hud.height * 0.16, turn.direction, tokens.turnArrow);
    final String dist = turn.distanceMeters >= 1000
        ? '${(turn.distanceMeters / 1000).toStringAsFixed(1)} km'
        : '${turn.distanceMeters.round()} m';
    _text(
      canvas,
      dist,
      Offset(c.dx + hud.width * 0.12, c.dy),
      hud.height * 0.08,
      tokens.turnDistance,
    );
  }

  void _drawTurnArrow(
    Canvas canvas,
    Offset c,
    double size,
    TurnDirection dir,
    Color color,
  ) {
    final Paint paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = _stroke(4.0)
      ..strokeCap = StrokeCap.round
      ..color = color;
    final Path path = Path();
    switch (dir) {
      case TurnDirection.left:
      case TurnDirection.slightLeft:
        final double flare = dir == TurnDirection.slightLeft ? 0.35 : 0.0;
        path.moveTo(c.dx + size * 0.5, c.dy + size * 0.5);
        path.lineTo(c.dx + size * 0.5, c.dy - size * flare);
        path.lineTo(c.dx - size * 0.5, c.dy - size * flare);
        path.moveTo(c.dx - size * 0.5 + size * 0.3, c.dy - size * flare - size * 0.3);
        path.lineTo(c.dx - size * 0.5, c.dy - size * flare);
        path.lineTo(c.dx - size * 0.5 + size * 0.3, c.dy - size * flare + size * 0.3);
        break;
      case TurnDirection.right:
      case TurnDirection.slightRight:
        final double flare = dir == TurnDirection.slightRight ? 0.35 : 0.0;
        path.moveTo(c.dx - size * 0.5, c.dy + size * 0.5);
        path.lineTo(c.dx - size * 0.5, c.dy - size * flare);
        path.lineTo(c.dx + size * 0.5, c.dy - size * flare);
        path.moveTo(c.dx + size * 0.5 - size * 0.3, c.dy - size * flare - size * 0.3);
        path.lineTo(c.dx + size * 0.5, c.dy - size * flare);
        path.lineTo(c.dx + size * 0.5 - size * 0.3, c.dy - size * flare + size * 0.3);
        break;
      case TurnDirection.straight:
        path.moveTo(c.dx, c.dy + size * 0.5);
        path.lineTo(c.dx, c.dy - size * 0.5);
        path.moveTo(c.dx - size * 0.3, c.dy - size * 0.2);
        path.lineTo(c.dx, c.dy - size * 0.5);
        path.lineTo(c.dx + size * 0.3, c.dy - size * 0.2);
        break;
      case TurnDirection.uturn:
        path.moveTo(c.dx + size * 0.4, c.dy + size * 0.5);
        path.lineTo(c.dx + size * 0.4, c.dy - size * 0.2);
        path.cubicTo(
          c.dx + size * 0.4,
          c.dy - size * 0.7,
          c.dx - size * 0.4,
          c.dy - size * 0.7,
          c.dx - size * 0.4,
          c.dy - size * 0.2,
        );
        path.moveTo(c.dx - size * 0.4 - size * 0.3, c.dy - size * 0.45);
        path.lineTo(c.dx - size * 0.4, c.dy - size * 0.15);
        path.lineTo(c.dx - size * 0.4 + size * 0.3, c.dy - size * 0.45);
        break;
    }
    canvas.drawPath(path, paint);
  }

  void _drawHazardStrip(Canvas canvas, Rect hud) {
    if (state.hazards.isEmpty) return;
    final List<HazardAlert> top = state.hazards.take(2).toList();
    double y = hud.bottom - hud.height * 0.30;
    for (final HazardAlert hz in top) {
      final Color color = _hazardColor(hz.severity);
      final Offset dot = Offset(hud.left + hud.width * 0.08, y);
      canvas.drawCircle(dot, _stroke(3.0), Paint()..color = color);
      _text(
        canvas,
        '${_hazardLabel(hz.kind)}  ${hz.distanceMeters.round()} m',
        Offset(dot.dx + hud.width * 0.05 + _textWidth(hz.kind.name, hud.height * 0.055) / 2, y),
        hud.height * 0.055,
        color,
      );
      y += hud.height * 0.055 * tokens.antiGhost.lineSpacingFactor * 2.2;
    }
  }

  Color _hazardColor(HazardSeverity severity) {
    switch (severity) {
      case HazardSeverity.critical:
        return tokens.alertCritical;
      case HazardSeverity.warning:
        return tokens.alertWarning;
      case HazardSeverity.info:
        return tokens.alertInfo;
    }
  }

  static String _hazardLabel(HazardKind kind) {
    switch (kind) {
      case HazardKind.speedBump:
        return 'SPEED BUMP';
      case HazardKind.pothole:
        return 'ROUGH ROAD';
      case HazardKind.roadblock:
        return 'ROADBLOCK';
      case HazardKind.construction:
        return 'ROADWORKS';
      case HazardKind.sharpCurve:
        return 'SHARP CURVE';
      case HazardKind.tollPlaza:
        return 'TOLL';
      case HazardKind.speedCamera:
        return 'SPEED CAM';
    }
  }

  void _drawAvgZoneChip(Canvas canvas, Rect hud) {
    final AvgSpeedZone? zone = state.avgZone;
    if (zone == null) return;
    final Color color = zone.overRunning ? tokens.alertWarning : tokens.alertInfo;
    _text(
      canvas,
      'ZONE AVG ${zone.runningAverageKmh.toStringAsFixed(0)} / ${zone.limitKmh.toStringAsFixed(0)}',
      Offset(hud.left + hud.width * 0.24, hud.top + hud.height * 0.30),
      hud.height * 0.05,
      color,
    );
  }

  void _drawCompassTape(Canvas canvas, Rect hud) {
    final double tapeH = hud.height * 0.07;
    final Rect tape = Rect.fromLTWH(hud.left, hud.top, hud.width, tapeH);
    const double fovDeg = 80;
    final double pxPerDeg = tape.width / fovDeg;
    final Paint tickPaint = Paint()
      ..color = tokens.tapeTick
      ..strokeWidth = _stroke(1.6);
    for (int deg = -fovDeg ~/ 2; deg <= fovDeg ~/ 2; deg += 5) {
      final int absolute = ((state.headingDeg + deg).round() % 360 + 360) % 360;
      final double x = tape.center.dx + deg * pxPerDeg;
      final bool major = absolute % 30 == 0;
      canvas.drawLine(
        Offset(x, tape.bottom),
        Offset(x, tape.bottom - (major ? tapeH * 0.7 : tapeH * 0.35)),
        tickPaint,
      );
      if (major) {
        _text(
          canvas,
          _cardinal(absolute),
          Offset(x, tape.top + tapeH * 0.3),
          tapeH * 0.55,
          tokens.tapeTick,
        );
      }
    }
    // Center index caret (solid triangle, no hairline).
    final Path caret = Path()
      ..moveTo(tape.center.dx, tape.bottom)
      ..lineTo(tape.center.dx - tapeH * 0.25, tape.bottom - tapeH * 0.45)
      ..lineTo(tape.center.dx + tapeH * 0.25, tape.bottom - tapeH * 0.45)
      ..close();
    canvas.drawPath(caret, Paint()..color = tokens.speedValue);
  }

  static String _cardinal(int deg) {
    const List<String> points = <String>['N', 'NE', 'E', 'SE', 'S', 'SW', 'W', 'NW'];
    return points[(deg / 45).round() % 8];
  }

  void _drawGradeElevation(Canvas canvas, Rect hud) {
    final String s = '${state.elevationMeters.round()} m  '
        '${state.gradePercent >= 0 ? '+' : ''}${state.gradePercent.toStringAsFixed(1)}%';
    _text(
      canvas,
      s,
      Offset(hud.right - hud.width * 0.14, hud.top + hud.height * 0.14),
      hud.height * 0.05,
      tokens.secondaryValue,
    );
  }

  void _drawPoiChip(Canvas canvas, Rect hud) {
    final PoiChip? poi = state.nextPoi;
    if (poi == null) return;
    final Rect chip = Rect.fromLTWH(
      hud.left + hud.width * 0.04,
      hud.bottom - hud.height * 0.12,
      hud.width * 0.30,
      hud.height * 0.08,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(chip, const Radius.circular(6)),
      Paint()..color = tokens.poiChipFill,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(chip, const Radius.circular(6)),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = _stroke(1.6)
        ..color = tokens.panelEdge,
    );
    final String label = '${poi.label} ${(poi.distanceMeters / 1000).toStringAsFixed(1)} km';
    _text(
      canvas,
      label,
      chip.center,
      hud.height * 0.045,
      tokens.poiChipText,
    );
  }

  void _drawMapStrip(Canvas canvas, Rect hud) {
    // Compact vector strip: current position at bottom-center, road ahead
    // drawn as a solid casing + fill polyline. No raster, no 3D.
    final Rect strip = vectorStripRect(hud);
    canvas.drawRect(strip, Paint()..color = tokens.background);
    canvas.drawRect(
      strip,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = _stroke(1.6)
        ..color = tokens.panelEdge,
    );

    final double roadW = _stroke(7.0);
    final Path road = Path();
    final Offset start = Offset(strip.center.dx, strip.bottom - 4);
    road.moveTo(start.dx, start.dy);
    final double bend = state.nextTurn == null ||
            state.nextTurn!.direction == TurnDirection.straight
        ? 0
        : (state.nextTurn!.direction == TurnDirection.left ||
                state.nextTurn!.direction == TurnDirection.slightLeft)
            ? -1
            : 1;
    road.cubicTo(
      start.dx,
      start.dy - strip.height * 0.4,
      start.dx + bend * strip.width * 0.18,
      start.dy - strip.height * 0.6,
      start.dx + bend * strip.width * 0.30,
      strip.top + 4,
    );
    canvas.drawPath(road, Paint()..strokeWidth = roadW + _stroke(3.0)..strokeCap = StrokeCap.round..color = tokens.mapRoadCasing..style = PaintingStyle.stroke);
    canvas.drawPath(road, Paint()..strokeWidth = roadW..strokeCap = StrokeCap.round..color = tokens.mapRoad..style = PaintingStyle.stroke);

    // Hazards mapped along the strip by distance (0..1500 m ahead).
    for (final HazardAlert hz in state.hazards) {
      if (hz.distanceMeters > 1500) continue;
      final double t = 1 - hz.distanceMeters / 1500.0;
      final Offset pos = Offset(
        strip.left + strip.width * (0.5 + 0.3 * t * (bend == 0 ? 0 : bend.sign)),
        strip.bottom - t * strip.height * 0.85,
      );
      canvas.drawRect(
        Rect.fromCircle(center: pos, radius: _stroke(2.6)),
        Paint()..color = _hazardColor(hz.severity),
      );
    }

    // Own-position dot.
    canvas.drawCircle(
      start,
      _stroke(3.4),
      Paint()..color = tokens.mapTrack,
    );
  }

  void _drawTunnelBanner(Canvas canvas, Rect hud) {
    final Rect banner = Rect.fromLTWH(
      hud.center.dx - hud.width * 0.22,
      hud.center.dy - hud.height * 0.30,
      hud.width * 0.44,
      hud.height * 0.09,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(banner, const Radius.circular(6)),
      Paint()..color = tokens.alertWarning,
    );
    _text(
      canvas,
      'TUNNEL — DEAD RECKONING',
      banner.center,
      hud.height * 0.045,
      tokens.background,
    );
  }

  void _drawRoadLabel(Canvas canvas, Rect hud) {
    _text(
      canvas,
      state.roadLabel,
      Offset(hud.center.dx, hud.bottom - hud.height * 0.06),
      hud.height * 0.045,
      tokens.labelText,
    );
  }

  void _drawBrightnessBar(Canvas canvas, Size size) {
    final double level = brightnessIndicator!.clamp(0.0, 1.0);
    final Rect bar = Rect.fromLTWH(size.width - 18, size.height * 0.2, 8, size.height * 0.6);
    canvas.drawRect(bar, Paint()..color = tokens.panelEdge);
    final Rect fill = Rect.fromLTWH(
      bar.left,
      bar.bottom - bar.height * level,
      bar.width,
      bar.height * level,
    );
    canvas.drawRect(fill, Paint()..color = tokens.speedValue);
  }

  // ----------------------------------------------------------------- text ---

  void _text(
    Canvas canvas,
    String s,
    Offset center,
    double fontSize,
    Color color,
  ) {
    final TextPainter tp = TextPainter(
      text: TextSpan(
        text: s,
        style: TextStyle(
          color: color,
          fontSize: fontSize,
          fontFamily: fontFamily,
          fontWeight: tokens.numericWeight,
          // Anti-ghosting: widened glyph tracking for laminated glass.
          letterSpacing: fontSize * 0.05 * tokens.antiGhost.glyphTrackingFactor,
          height: tokens.antiGhost.lineSpacingFactor,
        ),
      ),
      textDirection: _directionFor(s),
      textScaler: TextScaler.noScaling,
    )..layout();
    tp.paint(canvas, center - Offset(tp.width / 2, tp.height / 2));
  }

  double _textWidth(String s, double fontSize) {
    return s.length * fontSize * 0.62; // rough monospace estimate for layout
  }

  /// RTL/international street-name safety: pick direction from the first
  /// strong character (Arabic/Hebrew ranges -> RTL).
  static TextDirection _directionFor(String s) {
    if (s.isEmpty) return TextDirection.ltr;
    final int cp = s.runes.first;
    final bool rtl = (cp >= 0x0590 && cp <= 0x08FF) || (cp >= 0xFB1D && cp <= 0xFDFF);
    return rtl ? TextDirection.rtl : TextDirection.ltr;
  }

  @override
  bool shouldRepaint(HudPainter oldDelegate) {
    return oldDelegate.tokens != tokens ||
        oldDelegate.state != state ||
        oldDelegate.calibration != calibration ||
        oldDelegate.density != density ||
        oldDelegate.brightnessIndicator != brightnessIndicator ||
        oldDelegate.now.difference(now).abs() >=
            const Duration(minutes: 1); // burn-in bucket resolution
  }
}
