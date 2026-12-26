# Battery & performance verification checklist (Batch 4)

Goal: prove the app-attributed drain stays **< 8%/hour** over multi-hour
drives, and that the dynamic FPS policy actually caps redraws.

## 0. Preconditions

- Real device (not emulator), OLED panel preferred, brightness dialed to the
  windshield working level (typ. 20–40%).
- Screen timeout OFF, device mounted, GNSS sky view.
- Baseline: 10-minute idle drive-sim with app closed (measures phone baseline).
- Flight-mode sanity run (GNSS off) to isolate display/GPU costs.

## 1. Android — `dumpsys batterystats` + Battery Historian

```bash
# Before the drive:
adb shell dumpsys batterystats --reset

# During a >= 60 min drive (use scripts/ or a real trip):
#   keep the app foregrounded via the HUD; do NOT charge.

# After:
adb shell dumpsys batterystats --charged > batterystats.txt
# Convert: https://github.com/google/battery-historian
#   python batterian.py --full bugs batterystats.txt > report.html
```

Checklist:
- [ ] `windshield_hud` row: **Uid/Wakelock/Gpu** sections sum to < 8%/hr scaled.
- [ ] No wakelock held longer than a GNSS fix interval (service discipline).
- [ ] `MobileRadio` idle dominates; no per-fix network wakeups (grep for
      `wakeup` tags tied to `uid=u0aXXwindshieldhud`).
- [ ] Choreographer/`setFrameRate` cadence visible in `dumpsys gfxinfo
      com.example.windshieldhud framestats` — frames delivered <= policy FPS.
- [ ] Thermal: `adb shell dumpsys thermoservice` stays Nominal/Fair for the
      whole drive on a shaded mount; banner appears before Serious otherwise.

## 2. iOS — MetricKit + Energy Log

- Xcode → Products → Profile → **Energy** instrument during a >= 60 min drive;
  also enable the device's Settings → Privacy → Analytics & Improvements →
  Analytics Data → `MetricKit` payloads次日.
- Checklist:
  - [ ] App energy impact row < 8%/hr equivalent (Energy Log normalizes to %/hr).
  - [ ] **Not Met** flags: none for CPU/GPU/Location/Network during cruise.
  - [ ] `CADisplayLink` cadence <= policy FPS on ProMotion devices
        (verify `preferredFramesPerSecond` applied — never 120 Hz uncapped).
  - [ ] Thermal: Console → `thermalState` transitions stay < .serious on a
        shaded mount; ecoLock engages otherwise.
  - [ ] No background audio session leaks (music keeps playing, ducked).

## 3. FPS policy conformance (both platforms)

Drive the scripted route (`ReplayHarness.highwayScenario()` or a real loop):
- [ ] Stationary > 15 s → 1–5 FPS (gfxinfo / Energy shows near-zero GPU).
- [ ] Highway cruise → 15–20 FPS steady, no flicker between modes
      (hysteresis: no mode flip inside 4 s windows).
- [ ] Turn with heading delta > 15°/s while charging + Nominal/Fair → 60 FPS
      burst; unplugged → stays 30.
- [ ] Unplug below 30% OR thermal Serious → immediate ecoLock ≤ 30 FPS.
- [ ] GNSS Hz readout in the Guard overlay matches the demand table
      (0.5–1 Hz cruise, 2–5 Hz maneuvers, suspended when parked > 2 min).

## 4. IO discipline

- [ ] Zero disk writes per fix: strace/instruments file-op trace shows only
      pause/exit snapshot writes (single small JSON).
- [ ] Trip snapshot survives: kill the app mid-drive → relaunch → odometer
      restored (crash-safe resume).

## 5. Regression gate

Run the full unit-test suite (12 files / 87 tests) before every release tag; the FPS
transition, hysteresis, interpolation, smoothing, calibration, zone-math,
tunnel-fallback and lead-time suites are the SLA's executable spec.
