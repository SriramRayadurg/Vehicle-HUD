import 'dart:math' as math;

import 'package:flutter/material.dart';

/// ---------------------------------------------------------------------------
/// Batch 2 — Theme token schema.
///
/// Extensible token design: every visual decision the HUD renderer makes is a
/// named token here. Themes (Sport / Classic / Runway / Street) are pure token
/// bundles; Lux modes (Day / Night / Auto-Lux) pick a bundle; Night-Vision and
/// colorblind-safe variants are *transforms* over a bundle, not separate
/// themes — so adding a theme never duplicates tint/palette logic.
///
/// Hard rules enforced by [HudTokens.validate] and unit tests:
///  * Night and Mirror bundles use pure #000000 for every background token
///    (OLED pixel-off) and the cold-start splash is #000000 (see main.dart).
///  * No blur/mask/shader tokens exist by design — solid fills only.
///  * Anti-ghosting tokens (glyph tracking, min stroke, line spacing) are
///    part of every bundle for laminated-windshield double-image glass.
/// ---------------------------------------------------------------------------

enum LuxMode { day, night, autoLux }

enum ThemeId { sport, classic, runway, street }

/// Night-vision monochrome tints for deep-night driving.
enum NightVisionTint { none, amber, red }

/// Colorblind-safe alert palettes (spec: amber/cyan or blue/orange).
enum AlertPalette { defaultTheme, amberCyan, blueOrange }

/// Layout density (spec item 7).
enum LayoutDensity {
  /// speed + next turn only
  minimal,

  /// + speed limit badge + hazard strip
  standard,

  /// + vector map strip + Long-Haul Guard
  full,
}

/// Mount orientation transform (spec item 8).
enum MountTransform {
  /// Normal landscape dash mount.
  direct,

  /// Reflected through the windshield: mirrored horizontally.
  mirror,

  /// Phone mounted upside-down: 180° flip.
  flip180,
}

/// Anti-ghosting + typography optical tokens for laminated windshields.
///
/// Laminated glass produces a double image; tightly packed hairline strokes
/// merge into smears. These tokens widen glyph tracking, enforce a minimum
/// stroke width, and keep line spacing airy. Users can dial peak luminance
/// down at night to minimize the secondary reflection.
@immutable
class AntiGhostTokens {
  const AntiGhostTokens({
    /// Extra letter-spacing factor on numeric glyphs (>= 1.15 recommended).
    this.glyphTrackingFactor = 1.2,

    /// Line spacing factor for stacked readouts (>= 1.2 recommended).
    this.lineSpacingFactor = 1.25,

    /// Minimum stroke width in logical px — never render hairlines that can
    /// merge under double-image glass.
    this.minStrokePx = 1.6,

    /// Extra line-weight thickening for reflective windshield film.
    this.strokeBoost = 1.0,

    /// When true, prefer high-contrast solid fills over thin outlines.
    this.solidFillPreference = true,
  });

  final double glyphTrackingFactor;
  final double lineSpacingFactor;
  final double minStrokePx;
  final double strokeBoost;
  final bool solidFillPreference;
}

/// One immutable bundle of every HUD color + optical token.
@immutable
class HudTokens {
  const HudTokens({
    required this.id,
    required this.lux,
    required this.background,
    required this.panelFill,
    required this.panelEdge,
    required this.speedValue,
    required this.speedUnit,
    required this.labelText,
    required this.secondaryValue,
    required this.alertCritical,
    required this.alertWarning,
    required this.alertInfo,
    required this.turnArrow,
    required this.turnDistance,
    required this.mapRoad,
    required this.mapRoadCasing,
    required this.mapTrack,
    required this.tapeTick,
    required this.poiChipFill,
    required this.poiChipText,
    required this.antiGhost,
    this.peakLuminanceScale = 1.0,
    this.fontWeightScale = 0.5,
  });

  final ThemeId id;
  final LuxMode lux;

  /// Always pure #000000 in Night/Mirror bundles (OLED pixel-off).
  final Color background;
  final Color panelFill;
  final Color panelEdge;

  final Color speedValue;
  final Color speedUnit;
  final Color labelText;
  final Color secondaryValue;

  final Color alertCritical;
  final Color alertWarning;
  final Color alertInfo;

  final Color turnArrow;
  final Color turnDistance;

  final Color mapRoad;
  final Color mapRoadCasing;
  final Color mapTrack;

  final Color tapeTick;
  final Color poiChipFill;
  final Color poiChipText;

  final AntiGhostTokens antiGhost;

  /// 0.0–1.0 multiplier applied to all emitted luminance (night dial-down to
  /// minimize secondary windshield reflection). Pure black is unaffected.
  final double peakLuminanceScale;

  /// 0.0–1.0 user dial for numeric font weight (light -> heavy).
  final double fontWeightScale;

  bool get isNightBundle => lux == LuxMode.night;

  /// Numeric font weight resolved from [fontWeightScale]: w400 -> w800.
  FontWeight get numericWeight {
    final int w = 400 + (fontWeightScale.clamp(0.0, 1.0) * 400).round();
    if (w <= 100) return FontWeight.w100;
    if (w <= 200) return FontWeight.w200;
    if (w <= 300) return FontWeight.w300;
    if (w <= 400) return FontWeight.w400;
    if (w <= 500) return FontWeight.w500;
    if (w <= 600) return FontWeight.w600;
    if (w <= 700) return FontWeight.w700;
    if (w <= 800) return FontWeight.w800;
    return FontWeight.w900;
  }

  /// Validates the OLED-black + anti-ghosting rules. Returns empty list when
  /// the bundle is production-legal.
  List<String> validate() {
    final List<String> problems = <String>[];
    if (lux == LuxMode.night) {
      if (background != const Color(0xFF000000)) {
        problems.add('$id/night background must be #000000');
      }
      if (panelFill != const Color(0xFF000000)) {
        problems.add('$id/night panelFill must be #000000');
      }
    }
    if (antiGhost.lineSpacingFactor < 1.15) {
      problems.add('$id anti-ghosting line spacing too tight');
    }
    if (antiGhost.minStrokePx < 1.5) {
      problems.add('$id anti-ghosting min stroke below merge-safe floor');
    }
    return problems;
  }

  /// Applies a colorblind-safe alert palette transform.
  HudTokens withAlertPalette(AlertPalette palette) {
    switch (palette) {
      case AlertPalette.defaultTheme:
        return this;
      case AlertPalette.amberCyan:
        return copyWith(
          alertCritical: const Color(0xFF00E5FF), // cyan
          alertWarning: const Color(0xFFFFB300), // amber
          alertInfo: const Color(0xFFE0E0E0),
        );
      case AlertPalette.blueOrange:
        return copyWith(
          alertCritical: const Color(0xFF2979FF), // blue
          alertWarning: const Color(0xFFFF9100), // orange
          alertInfo: const Color(0xFFE0E0E0),
        );
    }
  }

  /// Applies night-vision monochrome tint: every non-black token is remapped
  /// onto a single-hue ramp (deep amber or deep red) over pure black.
  HudTokens withNightVision(NightVisionTint tint) {
    if (tint == NightVisionTint.none) return this;
    final Color rampHot = tint == NightVisionTint.amber
        ? const Color(0xFFFFC400)
        : const Color(0xFFFF5252);
    final Color rampMid = tint == NightVisionTint.amber
        ? const Color(0xFFB26A00)
        : const Color(0xFFB23A2A);
    final Color rampLow = tint == NightVisionTint.amber
        ? const Color(0xFF5C3600)
        : const Color(0xFF5C2018);
    Color map(Color c) {
      if (c == const Color(0xFF000000)) return c; // keep OLED-black
      final double l = relativeLuminance(c);
      if (l > 0.45) return rampHot;
      if (l > 0.15) return rampMid;
      return rampLow;
    }
    return mapColors(map);
  }

  /// Scales all emitted luminance by [scale] (peak-luminance dial-down at
  /// night). Pure black stays pure black.
  HudTokens withPeakLuminance(double scale) {
    Color dim(Color c) {
      if (c == const Color(0xFF000000)) return c;
      return Color.fromARGB(
        c.alpha,
        (c.red * scale).round().clamp(0, 255),
        (c.green * scale).round().clamp(0, 255),
        (c.blue * scale).round().clamp(0, 255),
      );
    }
    return mapColors(dim);
  }

  /// Maps every foreground/alert token through [mapper]; backgrounds and
  /// panel fills are never touched (they must stay #000000 in night bundles).
  HudTokens mapColors(Color Function(Color) mapper) {
    return HudTokens(
      id: id,
      lux: lux,
      background: background,
      panelFill: panelFill,
      panelEdge: mapper(panelEdge),
      speedValue: mapper(speedValue),
      speedUnit: mapper(speedUnit),
      labelText: mapper(labelText),
      secondaryValue: mapper(secondaryValue),
      alertCritical: mapper(alertCritical),
      alertWarning: mapper(alertWarning),
      alertInfo: mapper(alertInfo),
      turnArrow: mapper(turnArrow),
      turnDistance: mapper(turnDistance),
      mapRoad: mapper(mapRoad),
      mapRoadCasing: mapper(mapRoadCasing),
      mapTrack: mapper(mapTrack),
      tapeTick: mapper(tapeTick),
      poiChipFill: mapper(poiChipFill),
      poiChipText: mapper(poiChipText),
      antiGhost: antiGhost,
      peakLuminanceScale: peakLuminanceScale,
      fontWeightScale: fontWeightScale,
    );
  }

  HudTokens copyWith({
    Color? panelEdge,
    Color? speedValue,
    Color? speedUnit,
    Color? labelText,
    Color? secondaryValue,
    Color? alertCritical,
    Color? alertWarning,
    Color? alertInfo,
    Color? turnArrow,
    Color? turnDistance,
    Color? mapRoad,
    Color? mapRoadCasing,
    Color? mapTrack,
    Color? tapeTick,
    Color? poiChipFill,
    Color? poiChipText,
    double? peakLuminanceScale,
    double? fontWeightScale,
  }) {
    return HudTokens(
      id: id,
      lux: lux,
      background: background,
      panelFill: panelFill,
      panelEdge: panelEdge ?? this.panelEdge,
      speedValue: speedValue ?? this.speedValue,
      speedUnit: speedUnit ?? this.speedUnit,
      labelText: labelText ?? this.labelText,
      secondaryValue: secondaryValue ?? this.secondaryValue,
      alertCritical: alertCritical ?? this.alertCritical,
      alertWarning: alertWarning ?? this.alertWarning,
      alertInfo: alertInfo ?? this.alertInfo,
      turnArrow: turnArrow ?? this.turnArrow,
      turnDistance: turnDistance ?? this.turnDistance,
      mapRoad: mapRoad ?? this.mapRoad,
      mapRoadCasing: mapRoadCasing ?? this.mapRoadCasing,
      mapTrack: mapTrack ?? this.mapTrack,
      tapeTick: tapeTick ?? this.tapeTick,
      poiChipFill: poiChipFill ?? this.poiChipFill,
      poiChipText: poiChipText ?? this.poiChipText,
      antiGhost: antiGhost,
      peakLuminanceScale: peakLuminanceScale ?? this.peakLuminanceScale,
      fontWeightScale: fontWeightScale ?? this.fontWeightScale,
    );
  }

  /// Rec.709 relative luminance (sRGB linearized). Used for night-vision
  /// bucketing.
  static double relativeLuminance(Color c) {
    double channel(double v) {
      final double x = v / 255.0;
      return x <= 0.03928 ? x / 12.92 : math.pow((x + 0.055) / 1.055, 2.4).toDouble();
    }
    return 0.2126 * channel(c.red.toDouble()) +
        0.7152 * channel(c.green.toDouble()) +
        0.0722 * channel(c.blue.toDouble());
  }
}
