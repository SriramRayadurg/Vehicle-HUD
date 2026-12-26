# Windshield HUD — Batch 1: Budgeted Architecture & Stack

Target SLA: **app-attributed battery drain < 8% per hour** over multi-hour
drives, with a dynamic FPS policy (1–60 FPS) decoupled from GNSS polling.

---

## 1. Stack decision

**Chosen: Flutter (Dart 3, stable channel), with hand-rolled thin platform
channels instead of heavyweight location/map/audio plugins.**

| Criterion | Flutter (chosen) | React Native | Native Kotlin + Swift |
|---|---|---|---|
| Frame-pacing control | Full: Dart drives `SchedulerBinding`; caps enforced via `Surface.setFrameRate` / `Choreographer` (Android) and `CADisplayLink.preferredFramesPerSecond` (iOS) | JS bridge adds 1–3 ms jitter; frame caps need a TurboModule anyway | Full control, but two codebases |
| Binary size | ~14–18 MB release APK/AAB; iOS ~20–25 MB | ~18–25 MB + Hermes | Smallest, but 2× maintenance |
| Steady-state RAM | ~140–190 MB | ~180–240 MB (JS heap + bridge) | ~100–150 MB |
| Custom HUD rendering | Single `CustomPainter`/Impeller canvas, no view-tree overhead, dirty-rect repaints | Native views required for perf-critical HUD | Best, highest cost |
| Battery-relevant wakeups | Zero JS timers; one platform channel per event class | Bridge wakeups keep JS thread alive | Best |

Decisive factors: deterministic frame scheduling for the FPS cap policy,
zero-bridge hot path (Dart owns the render loop), one shared codebase for the
large HUD surface (themes, calibration, Long-Haul Guard), and no JS-thread
wakeups burning power.

### Dependency budget (intentionally empty in Batch 1)

| Candidate | Verdict | Reason |
|---|---|---|
| `flutter_background_locator` / geolocator plugins | **Rejected for the hot path** | Per-fix plugin overhead + polling we don't control. We talk to a native foreground service over one `EventChannel` with distance/accuracy filters (Batch 3/4 platform layer). |
| MapLibre GL / flutter_map | **Deferred** | Raster/3D defaults conflict with the "no raster bloat, no shaders" rule. Batch 3 evaluates a hand-rolled lightweight vector tile renderer over offline MBTiles-style packs; MapLibre only if its raster mode can be fully disabled. |
| TTS / audio packages | **Rejected** | Platform TTS + `AudioFocus` (Android) / `AVAudioSession` mixing (iOS) via channels is ~0 extra binary and gives correct ducking semantics. |
| `sensors_plus`, `package_info`, etc. | Not needed | One `EventChannel` for thermal/power/charging; settings persisted to a single JSON snapshot file (RAM-first per spec). |
| Dev-only: `flutter_lints`, `flutter_test` | Kept | Zero runtime cost. |

**Rule: every future dependency must justify ≥ its KB in the release binary and
must not add per-fix or per-frame wakeups.**

---

## 2. Battery budget (< 8%/hr)

Reference: 5,000 mAh battery → 8%/hr ≈ 400 mA-equivalent at ~3.85 V ≈ **1.5 W**
app-attributed envelope. Allocation:

| Subsystem | Budget | How it's kept inside budget |
|---|---|---|
| Display (OLED, dimmed for windshield) | ≤ 3.0%/hr | FPS caps below; OLED-black `#000000` Night/Mirror modes; blind brightness override; no blurs/shadows/overdraw. LCD phones fall back to dark-grey dimming + the eco strip recommendation. |
| GPU / compositor | ≤ 1.5%/hr | ≤ 2 dirty rects per frame typical; vector-only drawing; pure solid fills; overdraw measured in Batch 4 profiling. |
| GNSS | ≤ 2.0%/hr | Adaptive sampling: 0.5–1 Hz cruise, 2–5 Hz only during maneuvers, suspend > 2–3 min stationary; high-accuracy GNSS dropped when the phone has dual-band + coarse fallback. |
| CPU (render + logic) | ≤ 1.0%/hr | Frame pacer sleeps between ticks; trip computer is in-RAM; zero per-fix disk writes (batch snapshots only on pause/exit/cell events). |
| Audio (earcons/TTS) | ≤ 0.3%/hr | Short preloaded PCM earcons; TTS only on demand; ducking (not pausing) music. |
| Misc (thermal/power monitors, deep links) | ≤ 0.2%/hr | Event-driven OS notifications, no polling. |
| **Total** | **< 8%/hr** | Verified on-device in Batch 4 (`dumpsys batterystats`, Battery Historian, MetricKit/Energy Log). |

Burst-on-turn to 60 FPS is only permitted while **charging** with **Nominal/
Fair** thermals, so the 60 FPS cost never competes with the battery budget.

---

## 3. Dynamic FPS policy (state machine, implemented now)

Implemented in `lib/core/fps/frame_pacer.dart`; unit-tested in
`test/frame_pacer_test.dart`. The renderer (Batch 2) only consumes
`FramePacer.targetFps`.

| Mode | Trigger | FPS | Exit rule |
|---|---|---|---|
| `stationary` | speed < 2 km/h sustained 15 s | 1–5 (dirty-rect clock/hazard only) | any speed ≥ 2 km/h |
| `highwayCruise` | speed ≥ 20 km/h **and** heading delta < 5°/s for 20 s | 15–20 (config floor; user may lock 30) | heading delta ≥ 5°/s, or turn state machine arms |
| `standard` | default driving / active pan | 30 (locked cap) | sustained cruise conditions met |
| `burstTurn` | heading delta > 15°/s **AND** charging **AND** thermal ∈ {Nominal, Fair} | 60 | delta ≤ 15°/s for 3 s |
| `ecoLock` | guard override (see below) | 30 (config; 15–20 eco strip variant) | guard cleared for 10 s |

**Hysteresis:** any mode change is *pending* for `cooldown = 4 s` (spec: 3–5 s)
and commits only if the desired mode stays stable for the whole window — so
FPS never flickers between adjacent states. **Guard overrides are immediate**
(safety path, no debounce upward).

**Guard overrides (immediate, no cooldown):**
- Unplugged **and** battery < 30% → lock `ecoLock` @ 30 FPS (or 15–20 FPS Eco
  vector strip).
- OS thermal state **Serious/Critical** → lock `ecoLock` @ 30 FPS.
- Solar/thermal early-warning banner is a UI concern (Batch 2) driven by the
  same thermal stream before Serious is reached.

**User preference matrix** (`UserFpsPreference`): `autoDynamic` (table above),
`locked30` (caps everything at 30, burst disabled), `longHaulEco` (caps at 15).

---

## 4. Adaptive GNSS sampling (implemented now)

Implemented in `lib/core/sensors/adaptive_gnss_policy.dart`, tested in
`test/adaptive_gnss_policy_test.dart`. Feeds the platform foreground service
(Batch 3/4) which owns the real GNSS radio:

| Demand | Interval | Notes |
|---|---|---|
| `maneuver` (turn/junction/rapid accel-decel) | 200–500 ms (2–5 Hz) | only while turn state machine is armed |
| `highwayCruise` | 1,000–2,000 ms (0.5–1 Hz) | plus distance filter ≥ 25 m between delivered fixes |
| `stationary` | 60 s heartbeat; **suspend** after 2 min | resumes instantly on motion |
| Any fix with accuracy > 50 m | **rejected** | never enters smoothing pipeline |
| Mode classification | 5 s hysteresis window | no flapping between demands |

Dead reckoning (`dead_reckoning.dart`) fills gaps: forward-geodesic
integration of the last valid speed/heading with exponentially decaying
confidence, so the HUD interpolates smoothly at any tick rate between fixes
(full 1–60 FPS interpolator polish lands in Batch 3).

---

## 5. Module layout

```
Vehicle-HUD/
├─ pubspec.yaml / analysis_options.yaml / .gitignore / README.md
├─ docs/
│  ├─ ARCHITECTURE.md            ← this file
│  └─ images/                    ← Batch 4 showcase mockups
├─ lib/
│  ├─ main.dart                  ← bootstrap, #000000 cold start
│  ├─ core/
│  │  ├─ fps/
│  │  │  └─ frame_pacer.dart     ← dynamic FPS state machine + hysteresis
│  │  ├─ sensors/
│  │  │  ├─ gnss_models.dart     ← GnssFix, ThermalLevel, PowerState models
│  │  │  ├─ adaptive_gnss_policy.dart
│  │  │  ├─ dead_reckoning.dart  ← forward-geodesic gap filler
│  │  │  └─ obd_interface.dart   ← pluggable OBD-II speed hook (BLE)
│  │  ├─ routing/                ← Batch 3: turn machine, avg-speed zones, POI
│  │  └─ trip/                   ← Batch 3: in-memory trip computer + snapshots
│  ├─ hud/
│  │  ├─ themes/                 ← Batch 2: Sport/Classic/Runway/Street tokens
│  │  └─ renderer/               ← Batch 2: frame pacer consumer, dirty-rect,
│  │                               mirror/calibration/180° flip, burn-in shift
│  └─ platform/
│     └─ hud_bridge.dart         ← channel constants + typed Dart wrappers
├─ test/
│  ├─ frame_pacer_test.dart
│  └─ adaptive_gnss_policy_test.dart
└─ scripts/                      ← Batch 4/5: build, capture, cleanup
```

Future batches slot in without reshaping: `core/routing`, `core/trip`,
`core/audio`, `hud/themes`, `hud/renderer`, platform service code under
`android/app/src/main/kotlin/.../hud/` and
`ios/Runner/HudPlatform/` (added by `flutter create .` shells + Batch 3/4 code).

---

## 6. Native bridge spec

One namespace, three channels — all messages are compact maps (Batch 1
defines Dart side; platform implementations land with Batch 3/4):

### 6.1 `windshield_hud/sensors` (MethodChannel)
Dart → native:
- `startAdaptiveGnss` `{demand: "maneuver"|"cruise"|"stationary"}` — service
  adjusts radio interval + distance filter.
- `setObdProvider` `{enabled: bool}` — enables the OBD-II hook interface.

Native → Dart (callbacks):
- `onThermalState` `{state: "nominal"|"fair"|"serious"|"critical"}`
- `onPowerState` `{charging: bool, batteryPercent: 0-100}`
- `onDeepLink` `{action: "mirrorMode"|"tripResume", source: "bt"|"nfc"|"shortcut"}`

### 6.2 `windshield_hud/thermal` (EventChannel)
Server-side pushed stream of `{state}` at ≤ 0.1 Hz (OS-notification-driven,
never polled). Dart `ThermalBridge` fans it out to `FramePacer` + Long-Haul
Guard overlay.

### 6.3 `windshield_hud/display` (MethodChannel)
- `requestFrameCap` `{fps: int}` — Dart calls this whenever `FramePacer`
  commits a new mode. Native enforces the **hard** cap:
  - Android 11+: `Surface.setFrameRate(fps, FRAME_RATE_COMPATIBILITY_FIXED_RATE)`
    via the `FlutterSurfaceView`'s surface; Choreographer callback skipping as
    Android 10 fallback.
  - iOS: `CADisplayLink.preferredFramesPerSecond = min(fps, displayMax)`
    (never lets the app ride ProMotion/LTPO 120 Hz uncapped).
- `setOrientationLock` `{mode: "landscape"|"landscape180"|"portrait"}`
- `setScreenBrightnessOverride` `{level: 0.0–1.0}` (blind vertical-swipe gesture)

### 6.4 `windshield_hud/automation` (MethodChannel)
- `registerAutoLaunch` `{modes: ["bt","nfc","shortcut"]}` — BT/NFC/Shortcuts
  deep-link hooks into Mirror Mode (Batch 4 platform work).

### 6.5 Location stream (added Batch 3)
`windshield_hud/locations` EventChannel delivering `GnssFix` maps
(`lat, lon, speedKmh, headingDeg, accuracyM, ts, source`) **only after**
native-side filtering (accuracy ≤ 50 m, distance filter, hysteresis) — the
Dart side never sees raw 10 Hz chatter.

---

## 7. Provider, licensing & regional caveats (flagged early, resolved Batch 3)

- **Map data / vector packs:** OpenStreetMap-derived packs are ODbL —
  attribution + share-alike obligations apply to derived data. Commercial
  alternatives (HERE, TomTom, Mapbox) require API keys and have quota/
  redistribution limits that **prohibit** shipping their tiles inside offline
  pack files without a negotiated license. Batch 3 ships a pluggable
  provider interface so no vendor is hard-wired.
- **Speed limits:** crowdsourced/open coverage is patchy (excellent EU,
  partial US, sparse elsewhere); the overspeed badge must degrade gracefully
  to "no data" rather than guess. Any vendor feed needs a key + quota plan.
- **Speed cameras / hazard feeds:** several jurisdictions restrict camera-data
  redistribution (e.g., France publishes zones only, not positions). The
  hazard layer is a **pluggable feed adapter** with per-region enable flags.
- **OBD-II:** optional; BLE dongle (ELM327-class) protocols vary — the
  `ObdSpeedProvider` interface is intentionally vendor-neutral.
- **API keys:** none are required for Batch 1; any key introduced later goes
  in `--dart-define`/CI secrets, never in the repo.

---

## 8. Batch 1 deliverables summary

| File | Purpose |
|---|---|
| `pubspec.yaml` | Dep-free manifest, SDK floors (Dart 3.3 / Flutter 3.19) |
| `analysis_options.yaml` | Strict typing + battery-critical lint rules |
| `.gitignore` | Build outputs, root installers via LFS policy, capture intermediates |
| `README.md` | Entry point (full version in Batch 4) |
| `docs/ARCHITECTURE.md` | This document |
| `lib/main.dart` | `#000000` cold-start bootstrap (zero white flash) |
| `lib/core/fps/frame_pacer.dart` | Dynamic FPS state machine, hysteresis, guard overrides |
| `lib/core/sensors/*.dart` | Fix models, adaptive GNSS policy, dead reckoning, OBD hook |
| `lib/platform/hud_bridge.dart` | Channel constants + typed wrappers |
| `test/*.dart` | FPS transition + hysteresis + GNSS policy unit tests |
