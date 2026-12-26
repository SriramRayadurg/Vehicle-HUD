# Windshield HUD

Ultra-low-battery (**< 8%/hour** app-attributed drain) cross-platform
Windshield Head-Up Display for long-distance highway and intercity trips.
**Android 10+ (API 29+) · iOS 15+** · Flutter, one pinned runtime dependency
(MapLibre) for the offline map strip — everything else is pure Dart over thin
platform channels.

![Showcase: theme + density + hazards + guard](docs/images/theme_sport.svg)

[![Watch the full Windshield HUD workflow](docs/showcase.gif)](docs/showcase.mp4)

## How to Use the App

1. **Launch.** Cold start is pure `#000000` (no white flash at night) — a dark
   wordmark for ~1 s, then the **Destination Picker**. Nothing is fetched and
   no map loads until you confirm a destination.
2. **Pick a destination.** The header carries the connectivity pill
   (**AUTO / OFFLINE / ONLINE**, default **Auto**). While the vehicle is
   moving (≥ 2 km/h) free-text search and the keyboard are **locked** behind an
   amber "STOP TO ENTER DESTINATION" banner — but the zero-key quick paths stay
   available at any speed: **Recents**, **Favorites**, **Tap-on-Map**,
   pasted `lat, lon`, and saved **GPX/JSON** routes. Online autocomplete
   (Photon/Nominatim, debounced 300 ms) is optional and off by default; no API
   keys anywhere. A shared `geo:` intent / deep link jumps straight to the
   preview. Or press **FREE DRIVE (NO ROUTE)** and skip routing entirely.
3. **Loading.** Only now does the app load the corridor, once: route, map
   coverage, maxspeeds, hazards and POIs. The progress card shows the active
   mode — **Offline Pack**, **Online Corridor (one-shot)** or **Eco Strip**.
4. **Preview & confirm.** A flat 2D card shows the route line on the local
   PMTiles pack when one covers the region, otherwise the painted **Eco
   summary** on pure black. Distance (km↔mi per your unit matrix), duration,
   ETA (12h/24h clock), routing-provider label, mode badge and pack-coverage
   status. Press **START HUD** to lock the route, initialize the trip computer
   and launch the HUD/Mirror view.
5. **Drive.** Swipe anywhere for blind brightness, double-tap for Touch Lock,
   pull the settings sheet (PACKS / ROUTE / GUARD …) at standstill. Tunnel
   dead-reckoning and the Long-Haul Guard overlay engage automatically.

**Connectivity modes.** **Auto** (default) uses the offline pack when one
covers the corridor, else a single online fetch, else the Eco strip.
**Offline Only** never touches the radio — with no pack it shows an actionable
"install a pack or switch mode" card instead of failing silently. **Online**
forces exactly one fetch at confirm time; nothing is re-fetched per fix.

![Destination picker: day, night and the pre-drive lock banner](docs/images/dest_picker.svg)

![Route preview: loading state, Eco fallback card and actionable failure](docs/images/dest_preview.svg)

## Feature overview

| Area | What you get |
|---|---|
| Destination-first startup | `#000000` splash → Destination Picker → one-shot corridor load → Route Preview & Confirm → HUD; `geo:` share handoff; corridor loads **only after** destination confirm |
| Connectivity modes | Auto / Offline Only / Online state machine; offline pack vs online corridor vs Eco strip; zero per-fix network while driving |
| Dynamic FPS policy | 1–5 FPS stationary · 15–20 cruise · 30 locked standard · 60 burst-on-turn (charging + Nominal/Fair only) · immediate ecoLock guard (unplugged < 30% or thermal Serious/Critical) · 4 s hysteresis, never flickers |
| Adaptive GNSS | 0.5–1 Hz cruise, 2–5 Hz maneuvers, suspend > 2 min parked, > 50 m fixes rejected, distance-filtered |
| Battery budget | Per-subsystem allocation totalling < 8%/hr, verified on-device (see below) |
| Speed | Live GPS speed (km/h or mph), EMA + jump-gated smoothing, optional OBD-II hook |
| Speed limits | Badge with configurable overspeed tolerance, corridor average-speed zone tracker |
| Turn-by-turn | Arm/countdown/execute state machine, arrow + side cue + distance |
| Map | Compact **offline vector map** (MapLibre + local PMTiles, strictly flat 2D — no raster tiles, no 3D/extrusions, no shadows/blurs) with painted Eco vector-strip fallback when no pack covers the region |
| Routing | Pluggable OSM routing adapters: **offline replay default** (zero keys, zero network), optional self-hosted **Valhalla / GraphHopper** URLs, inert commercial stub; `maxspeed` + highway class parsed defensively (missing data hides the badge, never guessed) |
| Hazards | Speed bumps, potholes, roadblocks, construction, sharp curves, toll plazas, cameras — geohash index, speed-scaled lead times, pluggable feed adapters |
| Themes | Sport / Classic / Runway / Street × Day / Night / Mirror (pure `#000000` OLED), amber & red night-vision monochrome, colorblind-safe amber-cyan & blue-orange palettes, adjustable font weight, `#000000` cold start |
| Optics | Corner-drag mount calibration, X/Y offset, Touch Lock, mirror / 180° flip, blind vertical-swipe brightness, anti-ghosting tracking/stroke tokens for laminated glass, burn-in pixel shift |
| Safety audio | Distinct earcons + optional TTS; ducking (never pausing) music on Android & iOS; fatigue/break reminder (default 2 h) |
| Tunnel mode | Dedicated dead-reckoning UI on GNSS loss (compass/DR/OBD wheel speed), hysteresis entry/exit |
| Trip utilities | In-memory trip computer (odometer, moving/stopped, avg, ETA), next highway POI chip, elevation/grade/compass tape, crash-safe resume |
| Settings matrix | FPS preference, km↔mi, m↔ft, km/h↔mph, 12h/24h, street/highway/both labels, RTL-safe names, routing-provider selector, Wi-Fi-only offline pack manager with one-tap sha256 VERIFY |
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

## Offline vector maps & routing (Patch Batches 1–2)

### Maps: MapLibre + PMTiles, zero raster bloat, zero mandatory keys

The Full-density HUD swaps the painted Eco vector strip for a **MapLibre**
panel fed exclusively by **local PMTiles v3 archives** — single-file vector
tile packs read over byte-range I/O. No raster tiles, no tile server, no API
key, **no network or disk write per fix**; the reader (`lib/core/maps/`) is
pure Dart and only supports the `gzip`/`none` tile compressions these tools
emit. The panel is **strictly flat 2D**: tilt 0, all gestures off, no
extrusions/hillshade/sky/symbol layers, and Night/Mirror/Night-Vision styles
keep the exact `#000000` OLED background of the painted HUD.

* **Packs** are user-installed over Wi-Fi via Settings → PACKS (size, region
  bounds, last-updated, one-tap sha256 VERIFY / DELETE). With no pack covering
  the current position, the Eco painted strip renders unchanged.
* **Build your own extract** from live OSM: `scripts/pmtiles/README.md` +
  `make_pmtiles.sh` (osmium bbox cut → Planetiler/tippecanoe → `pmtiles
  convert`). No `.pmtiles` binaries are committed.
* Map styles mirror the HUD optics: day high-contrast, pure-black night,
  monochrome amber/red night-vision ramps, colorblind amber-cyan pair; OSM
  attribution is always carried in-app.

### Routing: pluggable adapters, offline by default

`lib/core/routing/routing_adapter.dart` defines one contract
(`speedLimitAt` / `roadClassAt` / batched `refreshCorridor`) with four
implementations:

| Provider | Network | Keys | Notes |
|---|---|---|---|
| **Offline replay (default)** | none | none | Corridor index from the replay route / prefetched pack data |
| Valhalla | optional URL | none | Self-hosted OSM server; `costing=auto` route probe |
| GraphHopper | optional URL | none | Self-hosted OSM server; `profile=car` |
| Commercial | never (inert stub) | negotiated key required | HERE/TomTom-class; stays inert until licensed |

Online adapters obey radio discipline: refresh only when the position moved
≥ 500 m **and** ≥ 30 s since the last refresh (never per-fix), failures keep
the previous corridor, and any missing `maxspeed`/highway field degrades to
"no data" — the speed-limit badge hides instead of guessing. The selector
lives in Settings → ROUTE; an empty URL silently falls back to the zero-key
offline default.

## Attribution & licensing

* **Map data © OpenStreetMap contributors** — ODbL. Derived packs and any
  shared extracts must keep attribution; the HUD shows it in-app (MapLibre
  attribution control) and here.
* **MapLibre** (Flutter plugin + Native): BSD-3-Clause; the pinned `maplibre_gl
  0.20.0` resolves `pmtiles://` natively on Android/iOS.
* **PMTiles format**: open specification (protomaps); archives are plain files
  you generate yourself.
* **Speed limits / POIs**: open OSM coverage is patchy outside the EU/US; the
  UI degrades to "no data" and per-region enable flags gate camera-type data
  (see `docs/ARCHITECTURE.md` §7).
* **No mandatory API keys anywhere**: every vendor path is optional and the
  app is fully functional offline.
* **Geocoding (optional, off by default)**: Photon (Komoot, OSM-derived) and
  Nominatim (OSM Foundation) are URL-only providers you may point at your own
  instance. Public Nominatim endpoints carry a usage policy (≤ 1 req/s, proper
  User-Agent) — the picker debounces queries to 300 ms, sends at most one
  request per pause, and never queries while the vehicle moves. With no URL
  configured the app degrades to zero-key `lat, lon` parsing, favorites,
  recents and map-tap.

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

### Destination-first screens

![Destination picker: day, night and the pre-drive lock banner](docs/images/dest_picker.svg)

The post-splash **Destination Picker** in three states: **day** (Sport tokens,
AUTO pill, live search), **night** (pure `#000000`, OFFLINE pill, favorites
tab) and the **pre-drive lock** (amber banner, dimmed search at ≥ 2 km/h while
quick paths stay live).

![Route preview: loading state, Eco fallback card and actionable failure](docs/images/dest_preview.svg)

The **Route Preview & Confirm** pipeline: the one-shot **loading** state with
its mode badge, the **Eco summary** fallback card (casing + fill polyline on
pure black, distance/duration/ETA/provider/mode/pack rows, single START HUD),
and the actionable **failure** card (RETRY / BACK) shown when Offline Only has
no covering pack.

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
flutter test        # 16 suites / 145 tests: FPS policy, GNSS, fusion, routing,
                    # calibration, guard, trip, settings, replay harness,
                    # PMTiles map + routing adapters, connectivity state machine,
                    # geocoding, saved routes, picker/preview flow
flutter run         # demo drives the scripted highway replay route
```

The demo source is the Batch 3 `ReplayHarness` (GPX/JSON route replay);
Batch 4+ swaps it for the live fusion pipeline + native services without
touching the HUD.
