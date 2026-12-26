import 'dart:convert';

import '../../core/fps/frame_pacer.dart';
import '../../core/geocoding/geocoding_provider.dart';
import '../../core/routing/connectivity_mode.dart';
import '../../core/routing/routing_adapter.dart';
import '../renderer/hud_state.dart';
import '../themes/hud_tokens.dart';

/// ---------------------------------------------------------------------------
/// Batch 3 — Settings, unit & locale matrix (spec item 12).
///
/// Single JSON-serializable model; persistence is one snapshot write on
/// pause/exit (same IO discipline as the trip computer). Formatters live here
/// so every readout honors the unit matrix — including the RTL/international
/// street-name safety note: the painter resolves text direction per string
/// (hud_painter._directionFor), and street-name rendering never assumes LTR.
/// ---------------------------------------------------------------------------

enum UnitDistance { km, mi }

enum UnitShortDistance { m, ft }

enum ClockFormat { h12, h24 }

/// Road label mode: street name / highway number / both.
enum RoadLabelMode { streetName, highwayNumber, both }

class HudSettings {
  const HudSettings({
    this.fpsPreference = UserFpsPreference.autoDynamic,
    this.distanceUnit = UnitDistance.km,
    this.shortDistanceUnit = UnitShortDistance.m,
    this.speedUnitKmh = true,
    this.clockFormat = ClockFormat.h24,
    this.roadLabelMode = RoadLabelMode.both,
    this.theme = ThemeId.sport,
    this.lux = LuxMode.night,
    this.nightVision = NightVisionTint.none,
    this.alertPalette = AlertPalette.defaultTheme,
    this.fontWeightScale = 0.5,
    this.density = LayoutDensity.full,
    this.overspeedToleranceKmh = 5,
    this.fatigueBreakMinutes = 120,
    this.ttsEnabled = true,
    this.earconsEnabled = true,
    this.mountTransform = MountTransform.direct,
    this.routingProvider = RoutingProviderId.offlineReplay,
    this.valhallaUrl = '',
    this.graphhopperUrl = '',
    this.commercialKey = '',
    this.connectivityMode = ConnectivityMode.auto,
    this.geocodingProvider = GeocodingProviderId.offlineCoordinate,
    this.photonUrl = '',
    this.nominatimUrl = '',
  });

  final UserFpsPreference fpsPreference;
  final UnitDistance distanceUnit;
  final UnitShortDistance shortDistanceUnit;

  /// true = km/h, false = mph.
  final bool speedUnitKmh;
  final ClockFormat clockFormat;
  final RoadLabelMode roadLabelMode;

  final ThemeId theme;
  final LuxMode lux;
  final NightVisionTint nightVision;
  final AlertPalette alertPalette;
  final double fontWeightScale;
  final LayoutDensity density;

  /// Hysteresis-protected overspeed tolerance (configurable per spec).
  final double overspeedToleranceKmh;
  final int fatigueBreakMinutes;
  final bool ttsEnabled;
  final bool earconsEnabled;
  final MountTransform mountTransform;

  /// Patch Batch 2 — routing provider matrix. Default `offlineReplay`
  /// (zero network/keys); URL-based OSM servers optional; commercial inert
  /// without a key.
  final RoutingProviderId routingProvider;
  final String valhallaUrl;
  final String graphhopperUrl;
  final String commercialKey;

  /// Dest-First Batch 1 — connectivity state machine input (Auto default).
  final ConnectivityMode connectivityMode;

  /// Dest-First Batch 2 — geocoding provider (offline coordinate default;
  /// Photon/Nominatim optional, URL-only, zero keys).
  final GeocodingProviderId geocodingProvider;
  final String photonUrl;
  final String nominatimUrl;

  HudSettings copyWith({
    UserFpsPreference? fpsPreference,
    UnitDistance? distanceUnit,
    UnitShortDistance? shortDistanceUnit,
    bool? speedUnitKmh,
    ClockFormat? clockFormat,
    RoadLabelMode? roadLabelMode,
    ThemeId? theme,
    LuxMode? lux,
    NightVisionTint? nightVision,
    AlertPalette? alertPalette,
    double? fontWeightScale,
    LayoutDensity? density,
    double? overspeedToleranceKmh,
    int? fatigueBreakMinutes,
    bool? ttsEnabled,
    bool? earconsEnabled,
    MountTransform? mountTransform,
    RoutingProviderId? routingProvider,
    String? valhallaUrl,
    String? graphhopperUrl,
    String? commercialKey,
    ConnectivityMode? connectivityMode,
    GeocodingProviderId? geocodingProvider,
    String? photonUrl,
    String? nominatimUrl,
  }) {
    return HudSettings(
      fpsPreference: fpsPreference ?? this.fpsPreference,
      distanceUnit: distanceUnit ?? this.distanceUnit,
      shortDistanceUnit: shortDistanceUnit ?? this.shortDistanceUnit,
      speedUnitKmh: speedUnitKmh ?? this.speedUnitKmh,
      clockFormat: clockFormat ?? this.clockFormat,
      roadLabelMode: roadLabelMode ?? this.roadLabelMode,
      theme: theme ?? this.theme,
      lux: lux ?? this.lux,
      nightVision: nightVision ?? this.nightVision,
      alertPalette: alertPalette ?? this.alertPalette,
      fontWeightScale: fontWeightScale ?? this.fontWeightScale,
      density: density ?? this.density,
      overspeedToleranceKmh: overspeedToleranceKmh ?? this.overspeedToleranceKmh,
      fatigueBreakMinutes: fatigueBreakMinutes ?? this.fatigueBreakMinutes,
      ttsEnabled: ttsEnabled ?? this.ttsEnabled,
      earconsEnabled: earconsEnabled ?? this.earconsEnabled,
      mountTransform: mountTransform ?? this.mountTransform,
      routingProvider: routingProvider ?? this.routingProvider,
      valhallaUrl: valhallaUrl ?? this.valhallaUrl,
      graphhopperUrl: graphhopperUrl ?? this.graphhopperUrl,
      commercialKey: commercialKey ?? this.commercialKey,
      connectivityMode: connectivityMode ?? this.connectivityMode,
      geocodingProvider: geocodingProvider ?? this.geocodingProvider,
      photonUrl: photonUrl ?? this.photonUrl,
      nominatimUrl: nominatimUrl ?? this.nominatimUrl,
    );
  }

  // ------------------------------------------------------------- formatters --

  double _kmToUnit(double km) =>
      distanceUnit == UnitDistance.km ? km : km * 0.621371;

  String distanceLabel(double km, {int decimals = 1}) =>
      '${_kmToUnit(km).toStringAsFixed(decimals)} ${distanceUnit.name}';

  String shortDistanceLabel(double meters) {
    switch (shortDistanceUnit) {
      case UnitShortDistance.m:
        return '${meters.round()} m';
      case UnitShortDistance.ft:
        return '${(meters * 3.28084).round()} ft';
    }
  }

  String speedLabel(double kmh) {
    if (speedUnitKmh) return '${kmh.round()} km/h';
    return '${(kmh / 1.609344).round()} mph';
  }

  SpeedUnit get hudSpeedUnit =>
      speedUnitKmh ? SpeedUnit.kmh : SpeedUnit.mph;

  String clockLabel(DateTime t) {
    final int h = t.hour;
    final int m = t.minute;
    switch (clockFormat) {
      case ClockFormat.h24:
        return '${h.toString().padLeft(2, '0')}:${m.toString().padLeft(2, '0')}';
      case ClockFormat.h12:
        final int h12 = h % 12 == 0 ? 12 : h % 12;
        final String suffix = h < 12 ? 'AM' : 'PM';
        return '$h12:${m.toString().padLeft(2, '0')} $suffix';
    }
  }

  /// Applies [RoadLabelMode] to a routing result that carries both names.
  String roadLabel({required String streetName, required String highwayNumber}) {
    switch (roadLabelMode) {
      case RoadLabelMode.streetName:
        return streetName;
      case RoadLabelMode.highwayNumber:
        return highwayNumber;
      case RoadLabelMode.both:
        return highwayNumber.isEmpty ? streetName : '$highwayNumber · $streetName';
    }
  }

  // ------------------------------------------------------------- JSON I/O ----

  Map<String, Object?> toJson() => <String, Object?>{
        'v': 1,
        'fps': fpsPreference.name,
        'dist': distanceUnit.name,
        'short': shortDistanceUnit.name,
        'speedKmh': speedUnitKmh,
        'clock': clockFormat.name,
        'roadLabel': roadLabelMode.name,
        'theme': theme.name,
        'lux': lux.name,
        'nightVision': nightVision.name,
        'palette': alertPalette.name,
        'fontWeight': fontWeightScale,
        'density': density.name,
        'overspeedTolerance': overspeedToleranceKmh,
        'fatigueMinutes': fatigueBreakMinutes,
        'tts': ttsEnabled,
        'earcons': earconsEnabled,
        'mount': mountTransform.name,
        'routing': routingProvider.name,
        'valhallaUrl': valhallaUrl,
        'graphhopperUrl': graphhopperUrl,
        'commercialKey': commercialKey,
        'connectivity': connectivityMode.name,
        'geocoding': geocodingProvider.name,
        'photonUrl': photonUrl,
        'nominatimUrl': nominatimUrl,
      };

  static HudSettings fromJson(Map<String, Object?> json) {
    T enumFrom<T extends Enum>(List<T> values, Object? name, T fallback) {
      return values.firstWhere((T v) => v.name == name, orElse: () => fallback);
    }

    return HudSettings(
      fpsPreference: enumFrom(UserFpsPreference.values, json['fps'], UserFpsPreference.autoDynamic),
      distanceUnit: enumFrom(UnitDistance.values, json['dist'], UnitDistance.km),
      shortDistanceUnit: enumFrom(UnitShortDistance.values, json['short'], UnitShortDistance.m),
      speedUnitKmh: json['speedKmh'] != false,
      clockFormat: enumFrom(ClockFormat.values, json['clock'], ClockFormat.h24),
      roadLabelMode: enumFrom(RoadLabelMode.values, json['roadLabel'], RoadLabelMode.both),
      theme: enumFrom(ThemeId.values, json['theme'], ThemeId.sport),
      lux: enumFrom(LuxMode.values, json['lux'], LuxMode.night),
      nightVision: enumFrom(NightVisionTint.values, json['nightVision'], NightVisionTint.none),
      alertPalette: enumFrom(AlertPalette.values, json['palette'], AlertPalette.defaultTheme),
      fontWeightScale: (json['fontWeight'] as num?)?.toDouble() ?? 0.5,
      density: enumFrom(LayoutDensity.values, json['density'], LayoutDensity.full),
      overspeedToleranceKmh: (json['overspeedTolerance'] as num?)?.toDouble() ?? 5,
      fatigueBreakMinutes: (json['fatigueMinutes'] as num?)?.toInt() ?? 120,
      ttsEnabled: json['tts'] != false,
      earconsEnabled: json['earcons'] != false,
      mountTransform: enumFrom(MountTransform.values, json['mount'], MountTransform.direct),
      routingProvider: enumFrom(RoutingProviderId.values, json['routing'], RoutingProviderId.offlineReplay),
      valhallaUrl: json['valhallaUrl'] as String? ?? '',
      graphhopperUrl: json['graphhopperUrl'] as String? ?? '',
      commercialKey: json['commercialKey'] as String? ?? '',
      connectivityMode: enumFrom(ConnectivityMode.values, json['connectivity'], ConnectivityMode.auto),
      geocodingProvider: enumFrom(GeocodingProviderId.values, json['geocoding'], GeocodingProviderId.offlineCoordinate),
      photonUrl: json['photonUrl'] as String? ?? '',
      nominatimUrl: json['nominatimUrl'] as String? ?? '',
    );
  }

  static HudSettings fromJsonString(String raw) =>
      fromJson(jsonDecode(raw) as Map<String, Object?>);

  String toJsonString() => jsonEncode(toJson());
}
