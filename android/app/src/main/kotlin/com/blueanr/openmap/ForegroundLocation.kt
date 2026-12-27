package com.blueanr.openmap

import android.Manifest.permission.ACCESS_COARSE_LOCATION
import android.Manifest.permission.ACCESS_FINE_LOCATION
import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Looper
import android.os.SystemClock
import android.provider.Settings
import android.view.WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/** Main-thread callbacks only. A stopped listener cannot publish into a later watch. */
internal class ForegroundLocation(private val activity: Activity, messenger: BinaryMessenger) {
    companion object {
        const val REQUEST = 4303
    }

    private val channel = MethodChannel(messenger, "openmap/location")
    private val manager = activity.getSystemService(LocationManager::class.java)
    private var session: Long? = null
    private var requesting = false
    private var listener: LocationListener? = null
    private var addedScreenFlag = false
    var foreground = false

    init {
        channel.setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "start" -> {
                        stop()
                        session = (call.arguments as Number).toLong()
                        start(ask = true)
                    }
                    "stop" -> if (session == (call.arguments as Number).toLong()) stop()
                    "awake" -> awake(foreground && call.arguments == true)
                    "openSettings" -> {
                        val intent = if (manager?.isLocationEnabled == false) {
                            Intent(Settings.ACTION_LOCATION_SOURCE_SETTINGS)
                        } else {
                            Intent(
                                Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                                Uri.fromParts("package", activity.packageName, null)
                            )
                        }
                        activity.startActivity(intent)
                    }
                    else -> return@setMethodCallHandler result.notImplemented()
                }
                result.success(null)
            } catch (_: Exception) {
                if (call.method == "start") stop()
                result.error("unavailable", null, null)
            }
        }
    }

    private fun awake(enable: Boolean) {
        if (enable && activity.window.attributes.flags and FLAG_KEEP_SCREEN_ON == 0) {
            activity.window.addFlags(FLAG_KEEP_SCREEN_ON)
            addedScreenFlag = true
        } else if (!enable && addedScreenFlag) {
            activity.window.clearFlags(FLAG_KEEP_SCREEN_ON)
            addedScreenFlag = false
        }
    }

    fun leaveForeground() {
        foreground = false
        awake(false)
        fail("background")
    }

    fun close() {
        stop()
        awake(false)
        channel.setMethodCallHandler(null)
    }

    private fun fail(error: String) {
        val id = session ?: return
        stop()
        channel.invokeMethod("update", mapOf("session" to id, "error" to error))
    }

    private fun stop() {
        session = null
        listener?.let { runCatching { manager?.removeUpdates(it) } }
        listener = null
    }

    private fun granted(name: String) =
        activity.checkSelfPermission(name) == PackageManager.PERMISSION_GRANTED

    fun permissionResult() {
        requesting = false
        if (session != null) start(ask = false)
    }

    private fun start(ask: Boolean) {
        val id = session ?: return
        if (!foreground) return fail("background")
        if (requesting) return
        val system = manager ?: return fail("unavailable")
        try {
            if (!system.isLocationEnabled) return fail("disabled")
            if (!granted(ACCESS_FINE_LOCATION)) {
                if (granted(ACCESS_COARSE_LOCATION)) return fail("approximate")
                if (!ask) return fail("denied")
                // Android 12+ only offers the precision choice when requested together.
                activity.requestPermissions(arrayOf(ACCESS_FINE_LOCATION, ACCESS_COARSE_LOCATION), REQUEST)
                requesting = true
                return
            }
            val enabled = system.getProviders(true)
            val providers = if (Build.VERSION.SDK_INT >= 31 && LocationManager.FUSED_PROVIDER in enabled) {
                listOf(LocationManager.FUSED_PROVIDER)
            } else {
                listOf(LocationManager.GPS_PROVIDER, LocationManager.NETWORK_PROVIDER)
                    .filter { it in enabled }
            }
            if (providers.isEmpty()) return fail("disabled")
            val updates = Fixes(id, providers.toMutableSet())
            listener = updates
            for (provider in providers) {
                system.requestLocationUpdates(provider, 1000L, 0f, updates, Looper.getMainLooper())
            }
        } catch (_: SecurityException) {
            fail("denied")
        } catch (_: Exception) {
            fail("unavailable")
        }
    }

    private inner class Fixes(
        private val id: Long, private val providers: MutableSet<String>
    ) : LocationListener {
        private var latest = 0L
        private var latestGps = 0L

        override fun onLocationChanged(fix: Location) {
            if (id != session || !foreground) return
            if (!granted(ACCESS_FINE_LOCATION)) return fail("denied")
            // Provider timestamps are monotonic even if the phone's clock changes.
            val elapsed = fix.elapsedRealtimeNanos
            val age = SystemClock.elapsedRealtimeNanos() - elapsed
            if (!fix.hasAccuracy() || elapsed <= latest || age !in 0L..10_000_000_000L) return
            if (fix.provider == LocationManager.GPS_PROVIDER) latestGps = elapsed
            if (fix.provider == LocationManager.NETWORK_PROVIDER && latestGps > 0L &&
                elapsed - latestGps < 5_000_000_000L) return
            latest = elapsed
            channel.invokeMethod("update", mapOf(
                "session" to id,
                "time" to System.currentTimeMillis() - age / 1_000_000L,
                "lng" to fix.longitude, "lat" to fix.latitude,
                "accuracy" to fix.accuracy.toDouble(),
                "speed" to if (fix.hasSpeed()) fix.speed.toDouble() else null,
                "bearing" to if (fix.hasBearing()) fix.bearing.toDouble() else null
            ))
        }

        override fun onProviderEnabled(provider: String) {
            providers.add(provider)
        }

        override fun onProviderDisabled(provider: String) {
            providers.remove(provider)
            if (id == session && providers.isEmpty()) fail("disabled")
        }

        @Deprecated("Required for Android 10")
        override fun onStatusChanged(provider: String?, status: Int, extras: Bundle?) = Unit
    }
}
