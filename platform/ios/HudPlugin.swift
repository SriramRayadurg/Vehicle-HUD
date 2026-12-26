import Flutter
import UIKit
import CoreLocation

/// Batch 4 — iOS native bridge reference implementation.
///
/// Channels (docs/ARCHITECTURE.md §6):
///  - windshield_hud/display : CADisplayLink frame cap, orientation, brightness
///  - windshield_hud/thermal : ProcessInfo.thermalState stream
///
/// FRAME-RATE CAP (battery SLA enforcement):
///  Flutter's engine drives rendering from a CADisplayLink. We expose a
///  HudFrameCap that (a) records the policy FPS and (b) paces the Dart-side
///  callbacks; at integration time the engine's display link is configured
///  with `preferredFramesPerSecond = min(policyFps, display.maximumFramesPerSecond)`
///  so ProMotion/LTPO panels are NEVER ridden uncapped (spec hard rule).
///
/// Copy into the generated shell after `flutter create .`:
///   ios/Runner/HudPlatform/HudPlugin.swift
/// and register from AppDelegate (see platform/ios/README.md).
final class HudPlugin: NSObject, FlutterPlugin {
    private let frameCap: HudFrameCap
    private let thermal: HudThermalMonitor

    init(frameCap: HudFrameCap, thermal: HudThermalMonitor) {
        self.frameCap = frameCap
        self.thermal = thermal
    }

    static func register(with registrar: FlutterPluginRegistrar) {
        let cap = HudFrameCap()
        let thermal = HudThermalMonitor()
        let plugin = HudPlugin(frameCap: cap, thermal: thermal)

        let display = FlutterMethodChannel(
            name: "windshield_hud/display",
            binaryMessenger: registrar.messenger())
        registrar.addMethodCallDelegate(plugin, channel: display)

        let thermalChannel = FlutterEventChannel(
            name: "windshield_hud/thermal",
            binaryMessenger: registrar.messenger())
        thermalChannel.setStreamHandler(thermal)
    }

    public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        switch call.method {
        case "requestFrameCap":
            guard
                let args = call.arguments as? [String: Any],
                let fps = args["fps"] as? Int
            else {
                result(FlutterError(code: "invalid", message: "fps required", details: nil))
                return
            }
            frameCap.setFps(fps)
            result(nil)

        case "setOrientationLock":
            let mode = (call.arguments as? [String: Any])?["mode"] as? String ?? "landscape"
            applyOrientation(mode)
            result(nil)

        case "setScreenBrightnessOverride":
            let level = (call.arguments as? [String: Any])?["level"] as? Double ?? 0.6
            UIScreen.main.brightness = CGFloat(min(max(level, 0.05), 1.0))
            result(nil)

        default:
            result(FlutterMethodNotImplemented)
        }
    }

    private func applyOrientation(_ mode: String) {
        switch mode {
        case "portrait":
            UIApplication.shared.supportedInterfaceOrientations = .portrait
        case "landscape180":
            UIApplication.shared.supportedInterfaceOrientations = .landscapeRight
        default:
            UIApplication.shared.supportedInterfaceOrientations = .landscapeLeft
        }
    }
}

/// Hard display cap holder. `preferredFramesPerSecond` is applied to the
/// engine's display link at integration; until then it is the single source
/// of truth consumed by the Dart FrameThrottler pairing.
final class HudFrameCap {
    private(set) var fps: Int = 30

    func setFps(_ newFps: Int) {
        fps = min(max(newFps, 1), 60)
        // Integration point:
        //   displayLink.preferredFramesPerSecond =
        //       min(fps, UIScreen.main.maximumFramesPerSecond)
    }
}

/// Thermal monitor: ProcessInfo.thermalState notifications -> Dart stream.
/// Serious/Critical drive the FramePacer's immediate ecoLock guard.
final class HudThermalMonitor: NSObject, FlutterStreamHandler {
    private var eventSink: FlutterEventSink?

    func onListen(withArguments arguments: Any?,
                  eventSink events: @escaping FlutterEventSink) -> FlutterError? {
        eventSink = events
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(thermalChanged),
            name: ProcessInfo.thermalStateDidChangeNotification,
            object: nil)
        pushState()
        return nil
    }

    func onCancel(withArguments arguments: Any?) -> FlutterError? {
        NotificationCenter.default.removeObserver(self)
        eventSink = nil
        return nil
    }

    @objc private func thermalChanged() {
        pushState()
    }

    private func pushState() {
        let state: String
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: state = "nominal"
        case .fair: state = "fair"
        case .serious: state = "serious"
        @unknown default: state = "critical"
        }
        eventSink?(["state": state])
    }
}

/// Location provider reference: when-in-use + background mode for long drives.
/// The adaptive policy (intervals/accuracy gates) lives in Dart and is pushed
/// down via the sensors channel, exactly like the Android service.
final class HudLocationProvider: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.distanceFilter = kCLDistanceFilterNone // Dart filters instead
        manager.allowsBackgroundLocationUpdates = true
        manager.pausesLocationUpdatesAutomatically = false // HUD must not stop
    }

    func start() {
        manager.requestWhenInUseAuthorization()
        manager.startUpdatingLocation()
    }

    func locationManager(_ manager: CLLocationManager,
                         didUpdateLocations locations: [CLLocation]) {
        guard let loc = locations.last else { return }
        // Noisy-fix rejection happens in Dart (accuracy > 50 m dropped).
        NotificationCenter.default.post(
            name: Notification.Name("HudLocationFix"),
            object: [
                "lat": loc.coordinate.latitude,
                "lon": loc.coordinate.longitude,
                "speedKmh": loc.speed * 3.6,
                "headingDeg": loc.course,
                "accuracyM": loc.horizontalAccuracy,
                "ts": Int(loc.timestamp.timeIntervalSince1970 * 1000),
                "source": "gnss",
            ])
    }
}
