package com.blueanr.openmap

import android.Manifest.permission.ACCESS_FINE_LOCATION
import android.Manifest.permission.POST_NOTIFICATIONS
import android.app.Activity
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.ServiceConnection
import android.content.pm.PackageManager.PERMISSION_GRANTED
import android.content.pm.ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION
import android.graphics.drawable.Icon
import android.location.LocationManager
import android.net.Uri
import android.os.Binder
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import android.os.SystemClock
import io.flutter.plugin.common.MethodChannel

/**
 * Bind only for a user-started trip. The activity must still be visible when
 * promoting the service. Losing the activity also ends the trip and its bind.
 */
internal class NavigationConnection(
    private val activity: Activity,
    private val canStart: () -> Boolean,
    private val fail: (String) -> Unit
) {
    companion object {
        const val REQUEST = 4304
    }

    private val handler = Handler(Looper.getMainLooper())
    private var requesting = false
    private var pending: MethodChannel.Result? = null
    private var connection: ServiceConnection? = null
    private var service: NavigationService? = null
    val active get() = service != null

    fun start(result: MethodChannel.Result) {
        if (active || pending != null || requesting) {
            result.success(active)
            return
        }
        pending = result
        try {
            if (!canStart()) return stop()
            // Notifications are our entry point back into navigation. Keep
            // this trip foreground-only if the user has disabled that entry.
            if (Build.VERSION.SDK_INT >= 33 &&
                activity.checkSelfPermission(POST_NOTIFICATIONS) != PERMISSION_GRANTED) {
                requesting = true
                activity.requestPermissions(arrayOf(POST_NOTIFICATIONS), REQUEST)
            } else {
                notificationResult()
            }
        } catch (_: Exception) {
            requesting = false
            stop()
        }
    }

    fun notificationResult() {
        requesting = false
        if (pending == null || connection != null) return
        val link = object : ServiceConnection {
            override fun onServiceConnected(name: ComponentName, binder: IBinder) {
                if (connection !== this) return
                handler.removeCallbacksAndMessages(null)
                try {
                    if (!canStart()) return stop()
                    val attached = (binder as NavigationService.LocalBinder).service
                    attached.promote(activity, fail)
                    service = attached
                } catch (_: Exception) {
                    stop()
                    return
                }
                val result = pending
                pending = null
                result?.success(true)
            }

            private fun disconnected() {
                if (connection !== this) return
                if (active) fail("background") else stop()
            }

            override fun onServiceDisconnected(name: ComponentName) = disconnected()
            override fun onBindingDied(name: ComponentName) = disconnected()
            override fun onNullBinding(name: ComponentName) = disconnected()
        }
        try {
            if (!canStart() || !NavigationService.notificationsEnabled(activity)) return stop()
            connection = link
            if (!activity.bindService(
                    Intent(activity, NavigationService::class.java), link, Context.BIND_AUTO_CREATE
                )) return stop()
            handler.postDelayed({ if (connection === link && !active) stop() }, 5000)
        } catch (_: Exception) {
            stop()
        }
    }

    fun stop() {
        handler.removeCallbacksAndMessages(null)
        val result = pending
        pending = null
        service?.finish()
        service = null
        connection?.let { runCatching { activity.unbindService(it) } }
        connection = null
        result?.success(false)
    }

    fun summary(text: String) = service?.summary(text)
    fun onBackgroundFix() = service?.onBackgroundFix()
}

/** A single non-restarting service in the Flutter engine's process. */
class NavigationService : Service() {
    companion object {
        private const val CHANNEL = "navigation"
        private const val ID = 4305
        private const val END = "com.blueanr.openmap.END_NAVIGATION"

        fun notificationsEnabled(context: Context): Boolean {
            if (Build.VERSION.SDK_INT >= 33 &&
                context.checkSelfPermission(POST_NOTIFICATIONS) != PERMISSION_GRANTED) return false
            val manager = context.getSystemService(NotificationManager::class.java)
            return manager.areNotificationsEnabled() &&
                manager.getNotificationChannel(CHANNEL)?.importance != NotificationManager.IMPORTANCE_NONE
        }
    }

    inner class LocalBinder : Binder() {
        val service get() = this@NavigationService
    }

    private val handler = Handler(Looper.getMainLooper())
    private var terminateTrip: ((String) -> Unit)? = null
    private var trip: Uri? = null
    private var message = ""
    private var lease: PowerManager.WakeLock? = null
    private var renewedAt = 0L

    override fun onBind(intent: Intent): IBinder = LocalBinder()

    /** Called synchronously through the local binder while the activity is visible. */
    fun promote(activity: Activity, onLost: (String) -> Unit) {
        check(terminateTrip == null && notificationsEnabled(this))
        val manager = getSystemService(NotificationManager::class.java)
        manager.createNotificationChannel(NotificationChannel(
            CHANNEL, "驾车导航", NotificationManager.IMPORTANCE_LOW
        ).apply {
            setShowBadge(false)
            setSound(null, null)
        })
        trip = Uri.fromParts("openmap", SystemClock.elapsedRealtimeNanos().toString(), null)
        message = "点按返回导航"
        val notice = notification()
        try {
            checkNotNull(activity.startForegroundService(Intent(activity, NavigationService::class.java)))
            startForeground(ID, notice, FOREGROUND_SERVICE_TYPE_LOCATION)
            terminateTrip = onLost
            handler.postDelayed(checkAccess, 5000)
        } catch (error: Exception) {
            finish()
            throw error
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (terminateTrip == null) {
            stopSelfResult(startId)
        } else if (intent?.action == END && intent.data == trip) {
            terminateTrip?.invoke("ended")
        }
        return START_NOT_STICKY
    }

    private fun notification(): Notification {
        val flags = PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        val launch = Intent.makeMainActivity(ComponentName(this, MainActivity::class.java))
            .addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP)
        val back = PendingIntent.getActivity(this, ID, launch, flags)
        // A stale button from an earlier trip cannot end the current trip.
        val end = PendingIntent.getService(this, ID, Intent(this, NavigationService::class.java)
            .setAction(END).setData(trip), flags)
        val icon = R.drawable.ic_navigation
        val builder = Notification.Builder(this, CHANNEL)
            .setSmallIcon(icon)
            .setCategory(Notification.CATEGORY_NAVIGATION)
            .setContentTitle("择途 · 导航中")
            .setContentText(message)
            .setContentIntent(back)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setShowWhen(false)
            .setVisibility(Notification.VISIBILITY_PRIVATE)
            .setPublicVersion(Notification.Builder(this, CHANNEL)
                .setSmallIcon(icon).setContentTitle("择途 · 导航中")
                .setContentText("点按返回导航").setContentIntent(back).build())
            .addAction(Notification.Action.Builder(
                Icon.createWithResource(this, icon), "结束导航", end
            ).build())
        if (Build.VERSION.SDK_INT >= 31) {
            builder.setForegroundServiceBehavior(Notification.FOREGROUND_SERVICE_IMMEDIATE)
        }
        return builder.build()
    }

    fun summary(text: String) {
        val next = text.trim().take(100).ifEmpty { "点按返回导航" }
        if (terminateTrip == null || next == message) return
        message = next
        try {
            getSystemService(NotificationManager::class.java).notify(ID, notification())
        } catch (_: Exception) {
            terminateTrip?.invoke("background")
        }
    }

    // GPS delivery wakes the process for the callback only. Keep the CPU
    // available for async conversion and guidance while the screen is off.
    // No further fixes means no renewals, even if the UI is unresponsive.
    fun onBackgroundFix() {
        val now = SystemClock.elapsedRealtime()
        if (terminateTrip == null || (renewedAt != 0L && now - renewedAt < 5000)) return
        val power = getSystemService(PowerManager::class.java)
        if (power.isInteractive) return
        runCatching {
            val lock = lease ?: power.newWakeLock(
                PowerManager.PARTIAL_WAKE_LOCK, "com.blueanr.openmap:guidance"
            ).apply {
                setReferenceCounted(false)
                lease = this
            }
            lock.acquire(12_000L)
            renewedAt = now
        }
    }

    // If access is revoked, Android may simply stop delivering locations.
    private val checkAccess = object : Runnable {
        override fun run() {
            val fail = terminateTrip ?: return
            val code = try {
                when {
                    checkSelfPermission(ACCESS_FINE_LOCATION) != PERMISSION_GRANTED -> "denied"
                    !getSystemService(LocationManager::class.java).isLocationEnabled -> "disabled"
                    !notificationsEnabled(this@NavigationService) -> "background"
                    else -> null
                }
            } catch (_: Exception) {
                "unavailable"
            }
            if (code == null) handler.postDelayed(this, 5000) else fail(code)
        }
    }

    fun finish() {
        terminateTrip = null
        trip = null
        handler.removeCallbacksAndMessages(null)
        lease?.let { if (it.isHeld) runCatching { it.release() } }
        lease = null
        renewedAt = 0
        stopForeground(STOP_FOREGROUND_REMOVE)
        stopSelf()
    }

    override fun onDestroy() {
        terminateTrip?.invoke("background")
        super.onDestroy()
    }
}
