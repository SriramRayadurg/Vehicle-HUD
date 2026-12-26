import 'pmtiles_reader.dart';

/// ---------------------------------------------------------------------------
/// Patch Batch 1 — MapLibre style specs for the HUD map strip.
///
/// Hard battery & GPU discipline (spec):
///  * 2D flat vector only — no fill-extrusion, no hillshade, no sky, no
///    symbol/label layers (no glyph fetches), no blur/shadow/ambient effects.
///  * Night / Mirror / Night-Vision backgrounds are pure `#000000` so OLED
///    pixels switch off behind the strip.
///  * Palettes mirror the HUD theme tokens: Sport/Classic/Runway/Street day
///    high-contrast, amber & red night-vision monochrome ramps, and the
///    colorblind-safe amber/cyan alert pair.
///
/// The style is emitted as a raw JSON map and handed to `maplibre_gl`'s
/// `styleString` (the plugin accepts raw JSON styles), so variant switches
/// need no asset reload and no per-fix disk writes.
/// ---------------------------------------------------------------------------

enum HudMapStyleVariant {
  dayHighContrast,
  nightOled,
  nightVisionAmber,
  nightVisionRed,
  colorblindSafe,
}

/// ODbL attribution (spec Batch 3): shown by MapLibre's attribution control
/// in-app and repeated on the About/Settings screen + README.
const String kOsmAttribution = '© OpenStreetMap contributors';

/// Source id used by every HUD map style.
const String kHudMapSourceId = 'hud-pmtiles';

Map<String, Object?> buildHudMapStyle({
  required HudMapStyleVariant variant,
  required String sourceUrl,
  PmtilesBounds? bounds,
  int minZoom = 0,
  int maxZoom = 14,
}) {
  final _Palette p = _paletteFor(variant);
  return <String, Object?>{
    'version': 8,
    // No glyph server: label-free, low-overdraw by design.
    'sources': <String, Object?>{
      kHudMapSourceId: <String, Object?>{
        'type': 'vector',
        'url': sourceUrl,
        if (bounds != null) 'bounds': bounds.toMaplibre(),
        'minzoom': minZoom,
        'maxzoom': maxZoom,
        'attribution': kOsmAttribution,
      },
    },
    'layers': <Object?>[
      <String, Object?>{
        'id': 'hud-bg',
        'type': 'background',
        'paint': <String, Object?>{'background-color': p.background},
      },
      <String, Object?>{
        'id': 'hud-water',
        'type': 'fill',
        'source': kHudMapSourceId,
        'source-layer': 'water',
        'paint': <String, Object?>{'fill-color': p.water},
      },
      <String, Object?>{
        'id': 'hud-roads-minor',
        'type': 'line',
        'source': kHudMapSourceId,
        'source-layer': 'roads',
        'filter': <Object?>['!', <Object?>['==', <Object?>['get', 'kind'], 'motorway']],
        'paint': <String, Object?>{
          'line-color': p.roadMinor,
          'line-width': <Object?>[
            'interpolate',
            <Object?>['linear'],
            <Object?>['zoom'],
            8, 0.6,
            12, 1.4,
            14, 2.6,
          ],
        },
      },
      <String, Object?>{
        'id': 'hud-roads-major',
        'type': 'line',
        'source': kHudMapSourceId,
        'source-layer': 'roads',
        'filter': <Object?>['==', <Object?>['get', 'kind'], 'motorway'],
        'paint': <String, Object?>{
          'line-color': p.roadMajor,
          'line-width': <Object?>[
            'interpolate',
            <Object?>['linear'],
            <Object?>['zoom'],
            6, 0.8,
            12, 2.2,
            14, 4.0,
          ],
        },
      },
    ],
  };
}

class _Palette {
  const _Palette(this.background, this.water, this.roadMinor, this.roadMajor);
  final String background;
  final String water;
  final String roadMinor;
  final String roadMajor;
}

_Palette _paletteFor(HudMapStyleVariant v) {
  switch (v) {
    case HudMapStyleVariant.dayHighContrast:
      return const _Palette('#ECEFF1', '#A6C8DE', '#455A64', '#263238');
    case HudMapStyleVariant.nightOled:
      return const _Palette('#000000', '#06121A', '#3A4657', '#55637A');
    case HudMapStyleVariant.nightVisionAmber:
      return const _Palette('#000000', '#140C00', '#7A4E00', '#FFC400');
    case HudMapStyleVariant.nightVisionRed:
      return const _Palette('#000000', '#160404', '#8A1500', '#FF5252');
    case HudMapStyleVariant.colorblindSafe:
      return const _Palette('#000000', '#082A3A', '#FFB000', '#00E5FF');
  }
}

/// Convenience: pick the map variant that mirrors the current HUD optics.
HudMapStyleVariant hudMapVariantFor({
  required bool nightOrMirror,
  required String nightVisionTint, // 'none' | 'amber' | 'red'
  required bool colorblindPalette,
}) {
  if (nightVisionTint == 'amber') return HudMapStyleVariant.nightVisionAmber;
  if (nightVisionTint == 'red') return HudMapStyleVariant.nightVisionRed;
  if (colorblindPalette) return HudMapStyleVariant.colorblindSafe;
  return nightOrMirror
      ? HudMapStyleVariant.nightOled
      : HudMapStyleVariant.dayHighContrast;
}