import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:windshield_hud/hud/themes/hud_theme_library.dart';
import 'package:windshield_hud/hud/themes/hud_tokens.dart';

void main() {
  group('OLED-black rule', () {
    test('every night bundle uses pure #000000 backgrounds', () {
      for (final HudTokens t in HudThemeLibrary.all()) {
        expect(t.validate(), isEmpty, reason: '${t.id}/${t.lux} invalid');
        if (t.lux == LuxMode.night) {
          expect(t.background, const Color(0xFF000000));
          expect(t.panelFill, const Color(0xFF000000));
        }
      }
    });

    test('all four themes exist in day + night variants', () {
      final Set<ThemeId> ids =
          HudThemeLibrary.all().map((HudTokens t) => t.id).toSet();
      expect(ids, ThemeId.values.toSet());
      for (final ThemeId id in ThemeId.values) {
        expect(HudThemeLibrary.resolve(id, LuxMode.day).lux, LuxMode.day);
        expect(HudThemeLibrary.resolve(id, LuxMode.night).background,
            const Color(0xFF000000),);
        // autoLux resolves to the safe night bundle.
        expect(HudThemeLibrary.resolve(id, LuxMode.autoLux).lux, LuxMode.night);
      }
    });
  });

  group('night-vision tint', () {
    test('amber tint keeps backgrounds pure black and ramps text to amber',
        () {
      final HudTokens night = HudThemeLibrary.resolve(ThemeId.classic, LuxMode.night);
      final HudTokens tinted = night.withNightVision(NightVisionTint.amber);
      expect(tinted.background, const Color(0xFF000000));
      expect(tinted.panelFill, const Color(0xFF000000));
      // Bright tokens (white speed digits) map to the hot amber ramp.
      expect(tinted.speedValue, const Color(0xFFFFC400));
    });

    test('red tint maps bright tokens onto the red ramp', () {
      final HudTokens night = HudThemeLibrary.resolve(ThemeId.runway, LuxMode.night);
      final HudTokens tinted = night.withNightVision(NightVisionTint.red);
      expect(tinted.speedValue, const Color(0xFFFF5252));
      expect(tinted.background, const Color(0xFF000000));
    });

    test('none tint is identity', () {
      final HudTokens t = HudThemeLibrary.resolve(ThemeId.street, LuxMode.night);
      expect(t.withNightVision(NightVisionTint.none), t);
    });
  });

  group('colorblind-safe palettes', () {
    test('amberCyan and blueOrange produce distinct alert triples', () {
      final HudTokens base = HudThemeLibrary.resolve(ThemeId.sport, LuxMode.day);
      final HudTokens ac = base.withAlertPalette(AlertPalette.amberCyan);
      final HudTokens bo = base.withAlertPalette(AlertPalette.blueOrange);
      expect(ac.alertCritical, const Color(0xFF00E5FF));
      expect(ac.alertWarning, const Color(0xFFFFB300));
      expect(bo.alertCritical, const Color(0xFF2979FF));
      expect(bo.alertWarning, const Color(0xFFFF9100));
      // No alert token collides across the two palettes.
      expect(ac.alertCritical, isNot(bo.alertCritical));
      expect(ac.alertWarning, isNot(bo.alertWarning));
    });
  });

  group('typography + anti-ghosting', () {
    test('font weight dial spans w400..w800', () {
      final HudTokens t = HudThemeLibrary.resolve(ThemeId.classic, LuxMode.night);
      expect(t.copyWith(fontWeightScale: 0.0).numericWeight, FontWeight.w400);
      expect(t.copyWith(fontWeightScale: 1.0).numericWeight, FontWeight.w800);
    });

    test('anti-ghosting tokens are merge-safe in every bundle', () {
      for (final HudTokens t in HudThemeLibrary.all()) {
        expect(t.antiGhost.lineSpacingFactor, greaterThanOrEqualTo(1.15));
        expect(t.antiGhost.minStrokePx, greaterThanOrEqualTo(1.5));
        expect(t.antiGhost.glyphTrackingFactor, greaterThan(1.0));
      }
    });
  });

  group('peak luminance dial-down', () {
    test('dims bright tokens but never touches pure black', () {
      final HudTokens t = HudThemeLibrary.resolve(ThemeId.sport, LuxMode.night);
      final HudTokens dim = t.withPeakLuminance(0.5);
      expect(dim.background, const Color(0xFF000000));
      expect(dim.panelFill, const Color(0xFF000000));
      // White dims to mid-grey (255 * 0.5 rounds to 128).
      expect(dim.speedValue, const Color(0xFF808080));
    });
  });
}
