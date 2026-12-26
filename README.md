# Windshield HUD

Ultra-low-battery (**< 8%/hour** app-attributed drain) cross-platform
Windshield Head-Up Display for long-distance highway and intercity trips.
**Android 10+ (API 29+) · iOS 15+** · Flutter, zero third-party runtime
dependencies.

![Showcase: theme + density + hazards + guard](docs/images/theme_sport.svg)

## Feature overview

| Area | What you get |
|---|---|
| Dynamic FPS policy | 1–5 FPS stationary · 15–20 cruise · 30 locked standard · 60 burst-on-turn (charging + Nominal/Fair only) · immediate ecoLock guard (unplugged < 30% or thermal Serious/Critical) · 4 s hysteresis, never flickers |
| Adaptive GNSS | 0.5–1 Hz cruise, 2–5 Hz maneuvers, suspend > 2 min parked, > 50 m fixes rejected, distance-filtered |
| Battery budget | Per-subsystem allocation totalling < 8%/hr, verified on-device (see below) |
| Speed | Live GPS speed (km/h or mph), EMA + jump-gated smoothing, optional OBD-II hook |
| Speed limits | Badge with configurable overspeed tolerance, corridor average-speed zone tracker |
| Turn-by-turn | Arm/countdown/execute state machine, arrow + side cue + distance |
| Map | Compact offline vector strip (no raster/3D/shaders) + Eco vector strip fallback |
| Hazards | Speed bumps, potholes, roadblocks, construction, sharp curves, toll plazas, cameras — geohash index, speed-scaled lead times, pluggable feed adapters |
| Themes | Sport / Classic / Runway / Street × Day / Night / Mirror (pure `#000000` OLED), amber & red night-vision monochrome, colorblind-safe amber-cyan & blue-orange palettes, adjustable font weight, `#000000` cold start |
| Optics | Corner-drag mount calibration, X/Y offset, Touch Lock, mirror / 180° flip, blind vertical-swipe brightness, anti-ghosting tracking/stroke tokens for laminated glass, burn-in pixel shift |
| Safety audio | Distinct earcons + optional TTS; ducking (never pausing) music on Android & iOS; fatigue/break reminder (default 2 h) |
| Tunnel mode | Dedicated dead-reckoning UI on GNSS loss (compass/DR/OBD wheel speed), hysteresis entry/exit |
| Trip utilities | In-memory trip computer (odometer, moving/stopped, avg, ETA), next highway POI chip, elevation/grade/compass tape, crash-safe resume |
| Settings matrix | FPS preference, km↔mi, m↔ft, km/h↔mph, 12h/24h, street/highway/both labels, RTL-safe names, Wi-Fi-only offline pack manager |
| Long-Haul Guard | Telemetry overlay: %/hr estimate vs 8% SLA, active FPS + mode, charging, thermal + early solar-overheat banner, GPS Hz, trip readout |

## Architecture

```mermaid
flowchart TB
  subgraph Platform
    AFX[HudForegroundService.kt\nAndroid adaptive-GNSS service] -->|EventChannel\nfiltered fixes| FP
    APX[HudPlugin.swift\niOS location + thermal] -->|EventChannel| FP
    TH[Thermal/Power streams] -->|events| FP
  end
  subgraph Dart core
    FP[FusionPipeline\nEMA + tunnel SM + DR] --> PAC[FramePacer\nFPS policy + hysteresis]
    FP --> TSM[TurnStateMachine]
    FP --> HZ[HazardIndex +\nlead-time alerts]
    FP --> AZ[AvgSpeedZones]
    FP --> FAT[FatigueReminder]
    FP --> TC[TripComputer\nRAM + snapshot]
    PAC -->|targetFps| THRO[FrameThrottler]
    PAC -->|hard cap| DISP[windshield_hud/display\nSurface.setFrameRate /\nCADisplayLink]
  end
  subgraph HUD
    THRO --> PAINT[HudPainter\nlow-overdraw, anti-ghost]
    TSM --> PAINT
    HZ --> PAINT
    AZ --> PAINT
    TC --> GUARD[Long-Haul Guard overlay]
    PAC --> GUARD
    THRO --> GUARD
  end
  AUD[AudioController\nearcons/TTS ducking] --> FAT
  AUD --> HZ
```

Full detail: [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md) (stack decision,
bridge specs, provider/license caveats).

## Dynamic FPS state table

| Mode | Trigger | FPS | Notes |
|---|---|---|---|
| stationary | < 2 km/h for 15 s | 1–5 | dirty-rect clock/hazard only |
| highwayCruise | ≥ 20 km/h, heading delta < 5°/s for 20 s | 15–20 | user floor configurable |
| standard | default | 30 | locked cap |
| burstTurn | heading delta > 15°/s **and charging** **and** Nominal/Fair | 60 | never on battery |
| ecoLock | unplugged < 30% **or** thermal Serious/Critical | 30 (or 15–20 eco strip) | immediate, no debounce |

Mode changes commit only after a **4 s stable window** (hysteresis); guards
are immediate. User preference: Auto Dynamic / Locked 30 / Long-Haul Eco 15.

## Battery budget (< 8%/hr)

| Subsystem | Budget | Mechanism |
|---|---|---|
| Display | ≤ 3.0%/hr | FPS caps, OLED-black night/mirror, brightness override |
| GPU/compositor | ≤ 1.5%/hr | ≤ 2 dirty rects/frame typical, solid fills only |
| GNSS | ≤ 2.0%/hr | adaptive sampling + suspend + fix rejection |
| CPU | ≤ 1.0%/hr | throttled ticks, RAM trip computer, zero per-fix IO |
| Audio | ≤ 0.3%/hr | preloaded PCM earcons, ducked TTS |
| Misc | ≤ 0.2%/hr | event-driven monitors, no polling |

Verification procedure (dumpsys batterystats / Battery Historian, Xcode
Energy Log + MetricKit): [`docs/BATTERY_VERIFICATION.md`](docs/BATTERY_VERIFICATION.md).

## Image showcase

All mockups are committed SVGs in `docs/images/` (no broken links). Each one
is a production-accurate still of the HUD renderer (`HudPainter`), not a
marketing render.

### Sport theme — all optical modes

![Sport theme in four optical modes: day, night-mirror, amber night vision, colorblind amber-cyan](docs/images/theme_sport.svg)

Four panels of the **Sport** bundle (green turn cues, white-on-black digits).
**Day**: high-contrast glyphs for bright dash shadows. **Night / Mirror**:
background is exactly `#000000` so OLED pixels switch off, with anti-ghosting
glyph tracking for laminated windshield glass. **Amber night vision**: the
whole ramp collapses to a deep-amber monochrome (`#FFC400 → #5C3600`) that
preserves scotopic night vision. **Colorblind-safe**: alerts re-keyed to the
amber/cyan pair so red-green deficiency never confuses a roadblock with a
clear road. The strip also shows the live hazard line ("SPEED BUMP 350 m")
and the circular speed-limit badge.

### Classic theme

![Classic theme in four optical modes: day, night-mirror, red night vision, colorblind blue-orange](docs/images/theme_classic.svg)

The **Classic** bundle (straight-ahead arrow, 1.2 km countdown, 90 km/h
badge). Same four optical modes as Sport, but the night-vision variant uses
the **red ramp** (`#FF5252 → #8a1500`) — red light scatters less in rain/fog
and is the traditional dash-courtesy choice — while the colorblind variant
switches to the **blue/orange** alert pair.

### Runway theme

![Runway theme in four optical modes with compass tape and grade readout](docs/images/theme_runway.svg)

The **Runway** bundle (aviation-cyan accents, 128 km/h). The day panel also
carries the extra Full-density instruments: **compass tape** (NE/E/SE ticks),
**elevation 245 m** and **grade +1.8%** readouts — the night panels strip
them back to the speed/turn/limit essentials to keep overdraw at bay.

### Street theme

![Street theme in four optical modes with street-name label](docs/images/theme_street.svg)

The **Street** bundle (streetlight amber, curved-exit arrow, 74 km/h in a
70 zone). Shows the **road label** line ("A9 · HAUPTSTRASSE") in the day
panel and how the red night-vision ramp re-tints every glyph at night.

### Density layouts

![Minimal, standard and full HUD density layouts plus the quick switcher](docs/images/density_layouts.svg)

The same drive at three **layout densities**. **Minimal**: speed + next turn
only (battery-first). **Standard**: adds the limit badge and hazard line.
**Full**: adds the compact vector map strip, the Long-Haul Guard telemetry
corner and the POI chip. The fourth panel is the in-HUD quick switcher
(MIN/STD/FULL) that stays hidden under Touch Lock so a resting hand can
never change the layout.

### Hazard & corridor states

![Four hazard states: speed bump warning, roadblock critical, sharp curve burst, toll plaza info](docs/images/hazard_states.svg)

Each hazard class with its own glyph, severity color and **speed-scaled lead
time**: speed bump (warning, amber, 5 s / min 150 m), roadblock (critical,
red, 8 s / min 250 m), sharp curve (critical + the 60 FPS burst-on-turn
trigger while charging), toll plaza (info, cyan, 10 s / min 400 m). Alerts
come from the offline geohash index and re-arm after passing.

### Tunnel / signal-loss mode

![Tunnel dead-reckoning banner with held speed and fading GPS confidence trace](docs/images/tunnel_mode.svg)

GNSS lost in a tunnel: an amber **TUNNEL — DEAD RECKONING** banner, the held
speed digit (OBD wheel speed when available), and a fading green trace showing
position confidence decaying (20 s half-life) until the UI hands over to the
dead-reckoned estimate. Entry/exit hysteresis (3 s grace / 5 s clean hold)
stops the banner flapping under overpasses.

### Average-speed zone tracker

![Corridor average-speed tracker with under-limit and over-running variants](docs/images/avg_speed_zone.svg)

The corridor **average-speed zone** chip: running average (94/100 km/h) with
a progress bar through the zone. The compliant variant stays green; the
over-running variant (avg 112 in a 100 zone) turns amber and fires the
overspeed earcon once, with the verdict ("UNDER LIMIT" / over) spoken on zone
exit.

### Mount calibration overlay

![Calibration overlay: corner-drag handles, offset arrows, mirror and 180-degree flip panels, touch lock notes](docs/images/calibration_overlay.svg)

The optics setup screen: **corner-drag handles** resize the HUD to exactly
fit the windshield projection area (min span 40%, offsets clamped ±25%), with
X/Y nudge arrows. The right panel shows the two mount transforms — **mirror**
(reflected, for projected HUDs) and **180° flip** (inverted mount) — plus the
**Touch Lock** double-tap rule and the blind full-screen vertical-swipe
brightness gesture.

### Long-Haul Guard overlay

![Long-Haul Guard telemetry panel and the early solar-overheat banner](docs/images/long_haul_guard.svg)

The safety telemetry overlay: live **%/hr drain vs the 8% SLA**, active FPS +
mode, charging state, thermal level, GPS fix rate and the trip readout
(odometer / moving / stopped / avg / ETA). The amber banner above it is the
**early solar-overheat warning** that tells the driver to shade the dash
mount *before* thermal throttling kicks in; the right panel shows the
over-budget variant that drops to the eco strip automatically.

## Showcase Video

▶ **[Watch the full Windshield HUD showcase (MP4, 36 s — click to play)](docs/showcase.mp4)**

[![Windshield HUD showcase — looping preview (click for the MP4)](docs/showcase.gif)](docs/showcase.mp4)

The GIF above loops inline on GitHub; the **MP4 link** opens the full
1280×720 H.264 video in any player (or on GitHub's file viewer, which plays
it in-browser). 36-second capture of the production HUD across all four
themes, day/night/mirror optics, the tunnel dead-reckoning fallback, hazard
corridor alerts and the Long-Haul Guard budget overlay. Generated
**entirely headlessly** from the real app widgets — no device, no emulator,
no screen recording:

```bash
# requires flutter + ffmpeg on PATH
bash scripts/record_showcase.sh    # or: scripts\record_showcase.bat
```

Pipeline: widget-test frame capture (`SHOWCASE_CAPTURE=1 flutter test
test/showcase_capture_test.dart` → `docs/frames/`) → FFmpeg H.264
(`docs/showcase.mp4`, yuv420p, 1280-wide) → two-pass palette GIF
(`docs/showcase.gif`). A size guard enforces the GitHub 10 MiB GIF ceiling by
stepping resolution 720→640→540 px, fps 10→8 and palette colors 128→64, then
deletes `palette.png`. Media generation is fully decoupled from the release
installer builds. Creative brief + AI-video prompt:
[`docs/SHOWCASE_STORYBOARD.md`](docs/SHOWCASE_STORYBOARD.md).

## Build & installers (root-level outputs)

Installers are copied to the **project root**, never nested:

| Platform | Output | Command |
|---|---|---|
| Android | `./WindshieldHUD-release.apk` + `./WindshieldHUD-release.aab` | `scripts/build_android.ps1` / `.sh` |
| iOS | `./WindshieldHUD-release.ipa` | `scripts/build_ios.sh` (macOS + Xcode) |

CI: `.github/workflows/release.yml` builds both on tag `v*` and uploads the
root installers as artifacts.

### Android sideload

```bash
flutter create . --platforms=android --org com.example.windshieldhud
# copy platform/android reference files in (see platform/android/README.md)
pwsh -File scripts/build_android.ps1     # or: bash scripts/build_android.sh
adb install -r WindshieldHUD-release.apk
```

### iOS

```bash
flutter create . --platforms=ios --org com.example.windshieldhud
# copy platform/ios reference files in (see platform/ios/README.md)
bash scripts/build_ios.sh   # requires Apple Developer signing identity
```

Ad-Hoc export settings live in `scripts/ExportOptions.plist` (set your
`teamID`). TestFlight/App Store: switch `method` to `app-store-connect`.

### Git policy for large binaries

Root installers and showcase media are **git-ignored by default** (see
`.gitignore`). Track them intentionally via Git LFS when a signed release
must live in-tree:

```bash
git lfs track "WindshieldHUD-release.*" "docs/showcase.*"
```

## Development

```bash
flutter create . --platforms=android,ios --org com.example.windshieldhud
flutter pub get
flutter test        # 12 suites / 87 tests: FPS policy, GNSS, fusion, routing,
                    # calibration, guard, trip, settings, replay harness
flutter run         # demo drives the scripted highway replay route
```

The demo source is the Batch 3 `ReplayHarness` (GPX/JSON route replay);
Batch 4+ swaps it for the live fusion pipeline + native services without
touching the HUD.
