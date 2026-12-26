package com.example.windshieldhud

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import io.flutter.plugin.common.EventChannel

/**
 * Batch 4 — Adaptive-GNSS foreground location service (reference).
 *
 * Why a service: Android 10+ kills background location within minutes; a
 * windshield HUD must keep fixes for hours. The service is started with
 * `foregroundServiceType="location"` and a persistent notification.
 *
 * Adaptive sampling (lib/core/sensors/adaptive_gnss_policy.dart decides,
 * the service executes):
 *  - maneuver  : 300 ms interval
 *  - standard  : 500 ms
 *  - highway   : 1000 ms + 25 m distance filter
 *  - stationary: 60 s heartbeat, suspended after 2 min
 *
 * Accuracy gate: fixes worse than 50 m never reach Dart (spec: reject noisy
 * fixes). The Dart side additionally distance-filters + hysteresis-gates.
 *
 * Copy to android/app/src/main/kotlin/com/example/windshieldhud/
 * HudForegroundService.kt after `flutter create .`.
 */
class HudForegroundService : Service() {

    companion object {
        const val ACTION_SET_DEMAND = "com.example.windshieldhud.SET_DEMAND"
        const val EXTRA_DEMAND = "demand" // maneuver|standard|highway|stationary
        const val CHANNEL_ID = "hud_location"
        const val NOTIFICATION_ID = 1001

        private const val MIN_ACCURACY_M = 50f
    }

    private lateinit var locationManager: LocationManager
    private var eventSink: EventChannel.EventSink? = null
    private var currentIntervalMs = 1000
    private var currentMinDistanceM = 25f
    private var lastFix: Location? = null

    private val locationListener = object : LocationListener {
        override fun onLocationChanged(location: Location) {
            // Noisy-fix rejection (spec: accuracy > 50 m dropped).
            if (location.hasAccuracy() && location.accuracy > MIN_ACCURACY_M) {
                return
            }
            // Distance filter for highway cruise.
            val last = lastFix
            if (last != null) {
                val moved = last.distanceTo(location)
                if (moved < currentMinDistanceM) return
            }
            lastFix = location
            eventSink?.success(
                mapOf(
                    "lat" to location.latitude,
                    "lon" to location.longitude,
                    // Android reports m/s; the Dart model expects km/h.
                    "speedKmh" to (location.speed * 3.6),
                    "headingDeg" to location.bearing.toDouble(),
                    "accuracyM" to location.accuracy.toDouble(),
                    "ts" to location.time,
                    "source" to "gnss",
                )
            )
        }

        override fun onProviderEnabled(provider: String) = Unit
        override fun onProviderDisabled(provider: String) = Unit
        @Deprecated("Deprecated in API 30")
        override fun onStatusChanged(provider: String?, status: Int, extras: android.os.Bundle?) = Unit
    }

    override fun onCreate() {
        super.onCreate()
        locationManager = getSystemService(Context.LOCATION_SERVICE) as LocationManager
        createNotificationChannel()
        startForeground(
            NOTIFICATION_ID,
            buildNotification(),
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION
            } else {
                0
            },
        )
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_SET_DEMAND -> {
                applyDemand(intent.getStringExtra(EXTRA_DEMAND) ?: "standard")
            }
        }
        // Sticky: the OS restarts the service if killed mid-drive.
        return START_STICKY
    }

    private fun applyDemand(demand: String) {
        val (intervalMs, minDistanceM) = when (demand) {
            "maneuver" -> 300 to 0f
            "standard" -> 500 to 0f
            "highway" -> 1000 to 25f
            "stationary" -> 60000 to 0f
            else -> 1000 to 25f
        }
        if (intervalMs == currentIntervalMs && minDistanceM == currentMinDistanceM) {
            return // no radio churn on redundant demands
        }
        currentIntervalMs = intervalMs
        currentMinDistanceM = minDistanceM
        restartUpdates()
    }

    private fun restartUpdates() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            locationManager.removeUpdates(locationListener)
        } else {
            @Suppress("DEPRECATION")
            locationManager.removeUpdates(locationListener)
        }
        locationManager.requestLocationUpdates(
            LocationManager.GPS_PROVIDER,
            currentIntervalMs.toLong(),
            currentMinDistanceM,
            locationListener,
        )
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onDestroy() {
        locationManager.removeUpdates(locationListener)
        super.onDestroy()
    }

    private fun createNotificationChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                CHANNEL_ID,
                "HUD location",
                NotificationManager.IMPORTANCE_LOW, // silent: no buzz during drives
            )
            (getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager)
                .createNotificationChannel(channel)
        }
    }

    private fun buildNotification(): Notification {
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }
        return builder
            .setContentTitle("Windshield HUD active")
            .setContentText("Navigation HUD running")
            .setOngoing(true)
            .build()
    }
}
