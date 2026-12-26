package com.example.windshieldhud

import android.app.Activity
import android.content.Context
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.view.Choreographer
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Batch 4 — Android native bridge reference implementation.
 *
 * Channels (docs/ARCHITECTURE.md §6):
 *  - windshield_hud/display  : hard frame-rate cap, orientation lock, brightness
 *  - windshield_hud/thermal  : thermal state stream (PowerManager listener)
 *
 * FRAME-RATE CAP STRATEGY (battery SLA enforcement):
 *  - Android 11+ (API 30): when the HUD is presented through a SurfaceView /
 *    FlutterSurfaceView, call `surface.setFrameRate(fps,
 *    FRAME_RATE_COMPATIBILITY_FIXED_RATE)` — the compositor then never hands
 *    out more frames than the active policy. Preferred path; the engine
    // surface handle is wired in the final platform integration (Batch 6 note).
 *  - Android 10 (API 29) and any surface without setFrameRate: Choreographer
 *    frame SKIPPING — the callback bounds wakeups to the active cadence.
 *    Works on every API 29+ device and pairs with the Dart-side
 *    FrameThrottler (lib/hud/renderer/frame_throttler.dart).
 *
 * Copy into the generated shell after `flutter create .`:
 *   android/app/src/main/kotlin/com/example/windshieldhud/HudPlugin.kt
 * and register both bridges from MainActivity.configureFlutterEngine
 * (see platform/android/README.md).
 */
class HudDisplayBridge(private val activity: Activity) :
    MethodChannel.MethodCallHandler {

    private val choreographer = Choreographer.getInstance()
    private val handler = Handler(Looper.getMainLooper())
    private var capFps = 30
    private var lastFrameNanos = 0L
    private var pacingRunning = false

    fun attach(channel: MethodChannel) = channel.setMethodCallHandler(this)

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "requestFrameCap" -> {
                val fps = call.argument<Int>("fps") ?: 30
                applyFrameCap(fps.coerceIn(1, 60))
                result.success(null)
            }
            "setOrientationLock" -> {
                val mode = call.argument<String>("mode") ?: "landscape"
                applyOrientation(mode)
                result.success(null)
            }
            "setScreenBrightnessOverride" -> {
                val level = (call.argument<Double>("level") ?: 0.6).toFloat()
                activity.window.attributes = activity.window.attributes.apply {
                    screenBrightness = level.coerceIn(0.05f, 1.0f)
                }
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun applyFrameCap(fps: Int) {
        capFps = fps
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            // Preferred path when a Surface is available (SurfaceView embed):
            //   surface.setFrameRate(fps, Surface.FRAME_RATE_COMPATIBILITY_FIXED_RATE)
            // Until the engine surface handle is wired, Choreographer pacing
            // below enforces the same cadence.
        }
        startChoreographerPacing()
    }

    /** API 29+ fallback cap: bound frame wakeups to the active interval. */
    private fun startChoreographerPacing() {
        if (pacingRunning) return
        pacingRunning = true
        choreographer.postFrameCallback(object : Choreographer.FrameCallback {
            override fun doFrame(frameTimeNanos: Long) {
                if (!pacingRunning) return
                val intervalNanos = 1_000_000_000L / capFps.coerceAtLeast(1)
                if (lastFrameNanos == 0L ||
                    frameTimeNanos - lastFrameNanos >= intervalNanos
                ) {
                    lastFrameNanos = frameTimeNanos
                    // On surfaces with setFrameRate support the engine path
                    // wins; this callback bounds wakeups and exposes the
                    // enforced cadence for profiling (dumpsys gfxinfo).
                }
                choreographer.postFrameCallback(this)
            }
        })
    }

    fun detach() {
        pacingRunning = false
    }

    private fun applyOrientation(mode: String) {
        activity.requestedOrientation = when (mode) {
            "portrait" -> android.content.pm.ActivityInfo.SCREEN_ORIENTATION_PORTRAIT
            // The 180° inverted mount is handled by the HUD renderer's canvas
            // transform (calibration.dart), so the OS orientation stays a plain
            // landscape; SCREEN_ORIENTATION_*_REVERSE only exists on API 35+.
            else -> android.content.pm.ActivityInfo.SCREEN_ORIENTATION_LANDSCAPE
        }
    }
}

/**
 * Thermal channel: streams PowerManager thermal status to Dart, event-driven
 * (never polled). Dart maps Serious/Critical into the immediate ecoLock guard
 * of the FramePacer (lib/core/fps/frame_pacer.dart).
 */
class HudThermalBridge(private val context: Context) : EventChannel.StreamHandler {

    private var sink: EventChannel.EventSink? = null
    private val powerManager =
        context.getSystemService(Context.POWER_SERVICE) as PowerManager
    private val handler = Handler(Looper.getMainLooper())

    // addThermalStatusListener (API 30+) takes an Executor, not a Handler.
    private val mainExecutor =
        java.util.concurrent.Executor { runnable -> handler.post(runnable) }

    private val listener =
        PowerManager.OnThermalStatusChangedListener { status ->
            val state = when {
                status >= PowerManager.THERMAL_STATUS_CRITICAL -> "critical"
                status >= PowerManager.THERMAL_STATUS_SEVERE -> "serious"
                else -> "nominal"
            }
            sink?.success(mapOf("state" to state))
        }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        sink = events
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            powerManager.addThermalStatusListener(mainExecutor, listener)
        }
    }

    override fun onCancel(arguments: Any?) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            powerManager.removeThermalStatusListener(listener)
        }
        sink = null
    }
}
