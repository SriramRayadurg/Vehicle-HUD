# iOS platform reference (Batch 4)

Reference implementation for the iOS side. The Xcode shell (`ios/`, generated
by `flutter create .`) is NOT committed; copy these files into it once per
machine:

```
ios/Runner/HudPlatform/HudPlugin.swift   ← display + thermal + location bridges
ios/Runner/Info.plist                    ← merge Info.plist.reference.xml
```

## AppDelegate registration

```swift
import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate {
    override func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
    ) -> Bool {
        GeneratedPluginRegistrant.register(with: self)
        HudPlugin.register(with: registrar(forPlugin: "HudPlugin")!)
        // Mirror Mode deep link / shortcut entry point:
        //   UserDefaults "hud_launch_mirror" == true -> route to mirror mode.
        return super.application(application,
                                 didFinishLaunchingWithOptions: launchOptions)
    }
}
```

## Thermal throttling (spec requirement)

`ProcessInfo.thermalState` is observed via
`thermalStateDidChangeNotification` (see `HudThermalMonitor`):

| iOS thermalState | Dart mapping | HUD response |
|---|---|---|
| `.nominal` | nominal | full policy (up to 60 FPS burst while charging) |
| `.fair` | fair | burst still allowed; early solar-overheat banner may show |
| `.serious` | serious | **immediate ecoLock @ 30 FPS**, banner escalated |
| `.critical` | critical | immediate ecoLock @ 30 FPS (or 15–20 eco strip) |

The guard lives in Dart (`FramePacer._guardActive`) so the policy stays
testable; the native side only streams state.

## Frame-rate cap on ProMotion / LTPO

`HudFrameCap.setFps` is the single source of truth. At integration, configure
the engine's display link with:

```swift
displayLink.preferredFramesPerSecond =
    min(policyFps, UIScreen.main.maximumFramesPerSecond)
```

Never let the app ride 120 Hz uncapped — the spec treats this as a hard
battery rule, verified in the MetricKit energy log (docs/BATTERY_VERIFICATION.md).

## Driving Focus + Shortcuts auto-launch

1. Add an **Intents Extension / App Intents** target exposing
   `LaunchMirrorModeIntent` (declared in `NSUserActivityTypes` above).
2. In the Shortcuts app users can then build automations:
   - "When I connect to my car's Bluetooth" → Open Windshield HUD → Mirror Mode
   - "When I arrive at [home]" → (optional) end trip + save snapshot
3. CarPlay: the HUD intentionally does NOT register a CarPlay template (the
   windshield projection IS the display); CarPlay audio routing still works
   through standard AVAudioSession ducking (never pause — see
   lib/core/audio/audio_controller.dart).

## Location backgrounding

`UIBackgroundModes: location` + `allowsBackgroundLocationUpdates` keep fixes
alive through screen lock and tunnels. `pausesLocationUpdatesAutomatically`
must stay **false** — automatic pausing would break dead-reckoning handover.

## Provisioning / distribution requirements

- Apple Developer Program membership for device testing + Ad-Hoc/TestFlight.
- Ad-Hoc export for sideloading: see `scripts/build_ios.sh` +
  `scripts/ExportOptions.plist` (export destination `.` → root IPA).
- App Store / TestFlight: standard distribution certificate; no special
  entitlements needed beyond location + background modes above.
