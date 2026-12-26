import '../guard/long_haul_guard.dart';
import '../themes/hud_tokens.dart';

/// ---------------------------------------------------------------------------
/// Batch 5 — Shared showcase timeline.
///
/// Single source of truth for the headless capture harness
/// (test/showcase_capture_test.dart) and the record scripts: which theme /
/// lux / density / night-vision / banner shows during which video seconds,
/// and which route time each segment replays. Both the .sh and .bat pipelines
/// consume the frames this produces, so media generation stays fully decoupled
/// from the Batch 4 installer builds.
/// ---------------------------------------------------------------------------

class ShowcaseSegment {
  const ShowcaseSegment({
    required this.startSec,
    required this.endSec,
    required this.routeStartSec,
    required this.theme,
    required this.lux,
    required this.density,
    this.nightVision = NightVisionTint.none,
    this.banner = GuardBannerLevel.none,
    this.note = '',
  });

  final double startSec;
  final double endSec;

  /// Route time (seconds) the ReplayHarness samples at segment start.
  final double routeStartSec;
  final ThemeId theme;
  final LuxMode lux;
  final LayoutDensity density;
  final NightVisionTint nightVision;
  final GuardBannerLevel banner;
  final String note;
}

/// 36-second timeline @ 10 capture fps = 360 frames.
///
/// Scene order (per spec): theme & optics cycling -> map/turn countdown with
/// cruise->burst transition -> hazard corridor -> tunnel dead reckoning ->
/// avg-speed zone -> amber NV + solar-overheat banner -> guard outro.
const List<ShowcaseSegment> kShowcaseTimeline = <ShowcaseSegment>[  ShowcaseSegment(
    startSec: 0,
    endSec: 6,
    routeStartSec: 12,
    theme: ThemeId.sport,
    lux: LuxMode.day,
    density: LayoutDensity.full,
    note: 'Sport Day full HUD, highway cruise, vector map strip',
  ),
  ShowcaseSegment(
    startSec: 6,
    endSec: 10,
    routeStartSec: 18,
    theme: ThemeId.sport,
    lux: LuxMode.night,
    density: LayoutDensity.minimal,
    note: 'Sport Night minimal — OLED black, speed + turn only',
  ),
  ShowcaseSegment(
    startSec: 10,
    endSec: 14,
    routeStartSec: 32,
    theme: ThemeId.classic,
    lux: LuxMode.night,
    density: LayoutDensity.standard,
    note: 'Classic Night standard — turn countdown + limit badge',
  ),
  ShowcaseSegment(
    startSec: 14,
    endSec: 18,
    routeStartSec: 46,
    theme: ThemeId.runway,
    lux: LuxMode.night,
    density: LayoutDensity.full,
    note: 'Runway Night — sharp curve, charging => 60 FPS burst',
  ),
  ShowcaseSegment(
    startSec: 18,
    endSec: 22,
    routeStartSec: 76,
    theme: ThemeId.street,
    lux: LuxMode.night,
    density: LayoutDensity.full,
    note: 'Street Night — tunnel dead-reckoning fallback',
  ),
  ShowcaseSegment(
    startSec: 22,
    endSec: 26,
    routeStartSec: 57,
    theme: ThemeId.sport,
    lux: LuxMode.night,
    density: LayoutDensity.standard,
    note: 'Hazards: bump/roadblock/camera + avg-speed zone',
  ),
  ShowcaseSegment(
    startSec: 26,
    endSec: 30,
    routeStartSec: 100,
    theme: ThemeId.classic,
    lux: LuxMode.night,
    density: LayoutDensity.full,
    nightVision: NightVisionTint.amber,
    banner: GuardBannerLevel.earlyOverheat,
    note: 'Amber night vision + solar-overheat banner',
  ),
  ShowcaseSegment(
    startSec: 30,
    endSec: 36,
    routeStartSec: 92,
    theme: ThemeId.sport,
    lux: LuxMode.night,
    density: LayoutDensity.full,
    note: 'Long-Haul Guard overlay outro — < 8%/hr budget, trip readout',
  ),
];

/// Segment covering video time [tSec], or the last segment when past the end.
ShowcaseSegment segmentAt(double tSec) {
  for (final ShowcaseSegment s in kShowcaseTimeline) {
    if (tSec >= s.startSec && tSec < s.endSec) return s;
  }
  return kShowcaseTimeline.last;
}

/// Total showcase duration in seconds.
double get kShowcaseDurationSec =>
    kShowcaseTimeline.last.endSec; // 36 s — inside the 30–45 s spec window
