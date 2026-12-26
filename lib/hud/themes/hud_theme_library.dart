import 'package:flutter/material.dart';

import 'hud_tokens.dart';

/// ---------------------------------------------------------------------------
/// Batch 2 — Concrete theme bundles: Sport, Classic, Runway, Street, each in
/// a high-contrast Day variant and a pure-OLED-black Night/Mirror variant.
///
/// Night/Mirror rule: background and panel fills are exactly #000000 so OLED
/// pixels switch off; the cold-start splash (main.dart) is also #000000, so a
/// night launch never flashes white.
/// ---------------------------------------------------------------------------

const AntiGhostTokens _kWindshieldGhost = AntiGhostTokens();

/// All bundles, keyed by theme + lux. Consumed by ThemeRegistry.
class HudThemeLibrary {
  const HudThemeLibrary._();

  static const HudTokens sportDay = HudTokens(
    id: ThemeId.sport,
    lux: LuxMode.day,
    background: Color(0xFF0A0C10), // high-contrast dark, not pure black (day glare)
    panelFill: Color(0xFF12161E),
    panelEdge: Color(0xFF2A3140),
    speedValue: Color(0xFFFFFFFF),
    speedUnit: Color(0xFFB8C2D0),
    labelText: Color(0xFF9AA7B8),
    secondaryValue: Color(0xFFD7DEE8),
    alertCritical: Color(0xFFFF1744),
    alertWarning: Color(0xFFFFC400),
    alertInfo: Color(0xFF00E676),
    turnArrow: Color(0xFF00E676),
    turnDistance: Color(0xFFFFFFFF),
    mapRoad: Color(0xFF3D4657),
    mapRoadCasing: Color(0xFF171B22),
    mapTrack: Color(0xFF00E676),
    tapeTick: Color(0xFF8B96A5),
    poiChipFill: Color(0xFF12161E),
    poiChipText: Color(0xFFD7DEE8),
    antiGhost: _kWindshieldGhost,
  );

  static const HudTokens sportNight = HudTokens(
    id: ThemeId.sport,
    lux: LuxMode.night,
    background: Color(0xFF000000),
    panelFill: Color(0xFF000000),
    panelEdge: Color(0xFF1C222C),
    speedValue: Color(0xFFFFFFFF),
    speedUnit: Color(0xFFAEB8C6),
    labelText: Color(0xFF8494A7),
    secondaryValue: Color(0xFFE2E8F0),
    alertCritical: Color(0xFFFF1744),
    alertWarning: Color(0xFFFFC400),
    alertInfo: Color(0xFF00E676),
    turnArrow: Color(0xFF00E676),
    turnDistance: Color(0xFFFFFFFF),
    mapRoad: Color(0xFF2A3140),
    mapRoadCasing: Color(0xFF000000),
    mapTrack: Color(0xFF00E676),
    tapeTick: Color(0xFF6B7686),
    poiChipFill: Color(0xFF000000),
    poiChipText: Color(0xFFE2E8F0),
    antiGhost: _kWindshieldGhost,
  );

  static const HudTokens classicDay = HudTokens(
    id: ThemeId.classic,
    lux: LuxMode.day,
    background: Color(0xFF0C0E12),
    panelFill: Color(0xFF141821),
    panelEdge: Color(0xFF262D3A),
    speedValue: Color(0xFFF5F5F5),
    speedUnit: Color(0xFFBDBDBD),
    labelText: Color(0xFF9E9E9E),
    secondaryValue: Color(0xFFE0E0E0),
    alertCritical: Color(0xFFE53935),
    alertWarning: Color(0xFFFFB300),
    alertInfo: Color(0xFF66BB6A),
    turnArrow: Color(0xFF66BB6A),
    turnDistance: Color(0xFFF5F5F5),
    mapRoad: Color(0xFF39404E),
    mapRoadCasing: Color(0xFF141821),
    mapTrack: Color(0xFF66BB6A),
    tapeTick: Color(0xFF8A8A8A),
    poiChipFill: Color(0xFF141821),
    poiChipText: Color(0xFFE0E0E0),
    antiGhost: _kWindshieldGhost,
  );

  static const HudTokens classicNight = HudTokens(
    id: ThemeId.classic,
    lux: LuxMode.night,
    background: Color(0xFF000000),
    panelFill: Color(0xFF000000),
    panelEdge: Color(0xFF1A1F28),
    speedValue: Color(0xFFF5F5F5),
    speedUnit: Color(0xFFB0B0B0),
    labelText: Color(0xFF8C8C8C),
    secondaryValue: Color(0xFFE0E0E0),
    alertCritical: Color(0xFFE53935),
    alertWarning: Color(0xFFFFB300),
    alertInfo: Color(0xFF66BB6A),
    turnArrow: Color(0xFF66BB6A),
    turnDistance: Color(0xFFF5F5F5),
    mapRoad: Color(0xFF262D3A),
    mapRoadCasing: Color(0xFF000000),
    mapTrack: Color(0xFF66BB6A),
    tapeTick: Color(0xFF6E6E6E),
    poiChipFill: Color(0xFF000000),
    poiChipText: Color(0xFFE0E0E0),
    antiGhost: _kWindshieldGhost,
  );

  static const HudTokens runwayDay = HudTokens(
    id: ThemeId.runway,
    lux: LuxMode.day,
    background: Color(0xFF080B10),
    panelFill: Color(0xFF0F141C),
    panelEdge: Color(0xFF223041),
    speedValue: Color(0xFFE1F5FE),
    speedUnit: Color(0xFF90CAF9),
    labelText: Color(0xFF78909C),
    secondaryValue: Color(0xFFB3E5FC),
    alertCritical: Color(0xFFFF5252),
    alertWarning: Color(0xFFFFD740),
    alertInfo: Color(0xFF40C4FF),
    turnArrow: Color(0xFF40C4FF),
    turnDistance: Color(0xFFE1F5FE),
    mapRoad: Color(0xFF2C3E50),
    mapRoadCasing: Color(0xFF0F141C),
    mapTrack: Color(0xFF40C4FF),
    tapeTick: Color(0xFF7B8A99),
    poiChipFill: Color(0xFF0F141C),
    poiChipText: Color(0xFFB3E5FC),
    antiGhost: _kWindshieldGhost,
  );

  static const HudTokens runwayNight = HudTokens(
    id: ThemeId.runway,
    lux: LuxMode.night,
    background: Color(0xFF000000),
    panelFill: Color(0xFF000000),
    panelEdge: Color(0xFF16222E),
    speedValue: Color(0xFFE1F5FE),
    speedUnit: Color(0xFF90CAF9),
    labelText: Color(0xFF6E8794),
    secondaryValue: Color(0xFFB3E5FC),
    alertCritical: Color(0xFFFF5252),
    alertWarning: Color(0xFFFFD740),
    alertInfo: Color(0xFF40C4FF),
    turnArrow: Color(0xFF40C4FF),
    turnDistance: Color(0xFFE1F5FE),
    mapRoad: Color(0xFF223041),
    mapRoadCasing: Color(0xFF000000),
    mapTrack: Color(0xFF40C4FF),
    tapeTick: Color(0xFF5E7080),
    poiChipFill: Color(0xFF000000),
    poiChipText: Color(0xFFB3E5FC),
    antiGhost: _kWindshieldGhost,
  );

  static const HudTokens streetDay = HudTokens(
    id: ThemeId.street,
    lux: LuxMode.day,
    background: Color(0xFF0B0A08),
    panelFill: Color(0xFF15120C),
    panelEdge: Color(0xFF2E2818),
    speedValue: Color(0xFFFFF8E1),
    speedUnit: Color(0xFFFFE082),
    labelText: Color(0xFFA1887F),
    secondaryValue: Color(0xFFFFECB3),
    alertCritical: Color(0xFFFF3D00),
    alertWarning: Color(0xFFFFC400),
    alertInfo: Color(0xFF9CCC65),
    turnArrow: Color(0xFFFFC400),
    turnDistance: Color(0xFFFFF8E1),
    mapRoad: Color(0xFF3A3226),
    mapRoadCasing: Color(0xFF15120C),
    mapTrack: Color(0xFFFFC400),
    tapeTick: Color(0xFF8D7F6A),
    poiChipFill: Color(0xFF15120C),
    poiChipText: Color(0xFFFFECB3),
    antiGhost: _kWindshieldGhost,
  );

  static const HudTokens streetNight = HudTokens(
    id: ThemeId.street,
    lux: LuxMode.night,
    background: Color(0xFF000000),
    panelFill: Color(0xFF000000),
    panelEdge: Color(0xFF211C10),
    speedValue: Color(0xFFFFF8E1),
    speedUnit: Color(0xFFFFE082),
    labelText: Color(0xFF94837A),
    secondaryValue: Color(0xFFFFECB3),
    alertCritical: Color(0xFFFF3D00),
    alertWarning: Color(0xFFFFC400),
    alertInfo: Color(0xFF9CCC65),
    turnArrow: Color(0xFFFFC400),
    turnDistance: Color(0xFFFFF8E1),
    mapRoad: Color(0xFF2E2818),
    mapRoadCasing: Color(0xFF000000),
    mapTrack: Color(0xFFFFC400),
    tapeTick: Color(0xFF776A57),
    poiChipFill: Color(0xFF000000),
    poiChipText: Color(0xFFFFECB3),
    antiGhost: _kWindshieldGhost,
  );

  /// Bundle lookup. [LuxMode.autoLux] resolves to day by the app shell
  /// (ambient-light sensor is a Batch 4 platform item); night is the safe
  /// default for windshield mounts.
  static HudTokens resolve(ThemeId theme, LuxMode lux) {
    final bool night = lux != LuxMode.day;
    switch (theme) {
      case ThemeId.sport:
        return night ? sportNight : sportDay;
      case ThemeId.classic:
        return night ? classicNight : classicDay;
      case ThemeId.runway:
        return night ? runwayNight : runwayDay;
      case ThemeId.street:
        return night ? streetNight : streetDay;
    }
  }

  /// Every bundle must pass OLED-black + anti-ghosting validation. Exposed
  /// for the unit test suite.
  static List<HudTokens> all() => <HudTokens>[
        sportDay,
        sportNight,
        classicDay,
        classicNight,
        runwayDay,
        runwayNight,
        streetDay,
        streetNight,
      ];
}
