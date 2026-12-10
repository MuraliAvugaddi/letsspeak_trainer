package com.speakwithsurendratrainer.app

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.net.wifi.WifiManager
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import android.os.SystemClock
import android.util.Log
import io.flutter.embedding.engine.FlutterEngineCache
import io.flutter.plugin.common.MethodChannel

/**
 * 🛟 Keeps the live class running while the app is in the background
 * (WhatsApp, phone call, small window, screen off).
 *
 * Android stops the microphone and cuts the network of apps in the background.
 * A foreground service with a small "Live class is on" notification tells
 * Android: this app is in a call — keep it alive.
 *
 * 🐞 FIXES (Dec 2026)
 *  1. "Class ends by itself after opening WhatsApp": closing the small window
 *     (picture-in-picture) removes the app's task. With stopWithTask="true"
 *     Android then STOPPED this service → no more mic, network cut, app killed
 *     → class gone. Now the service stays and the class keeps running
 *     (tap the notification to go back).
 *  2. "Swiped the app away but still in class": the service stopped, but the
 *     app kept running without a screen → the trainer still saw the student.
 *     Now: swiped away from recent apps → the app LEAVES the class properly
 *     (attendance "left" too) and then closes completely.
 *  3. "Muted after a phone call / voice not going": the service was started a
 *     second time while the app was in the background (rejoin after a call).
 *     Android 14+ forbids the MIC type from the background → the service
 *     silently became "sound only" → Android silenced the mic. Now the service
 *     is started only once and gets the MIC type only while the app is open.
 */
class ClassAudioService : Service() {

    companion object {
        private const val TAG = "ClassAudioService"
        private const val CHANNEL_ID = "live_class"
        private const val NOTIFICATION_ID = 4711
        private const val ENGINE_ID = "letsspeak_main" // same id as MainActivity

        @Volatile var running = false
            private set
        @Volatile var micTyped = false // the service has the MICROPHONE type
            private set

        /** set by MainActivity while the small window is shown / just closed */
        @Volatile var pipSeenAt = 0L

        private var title = "Live class"
        private var text = "Your class is running."

        private fun hasMic(context: Context): Boolean =
            Build.VERSION.SDK_INT < Build.VERSION_CODES.M ||
                context.checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED

        /** Start once. Already running → nothing (a 2nd start from the background is not allowed). */
        fun start(context: Context, title: String, text: String) {
            this.title = title
            this.text = text
            if (running) return
            launch(context)
        }

        /**
         * 🎤 App is OPEN and the mic is on → make sure the service has the MIC type
         * (first class: mic permission was given after the service started).
         * Only called while the app is in front (Android allows it then).
         */
        fun micReady(context: Context) {
            if (!running || micTyped || !hasMic(context)) return
            launch(context)
        }

        private fun launch(context: Context) {
            val i = Intent(context, ClassAudioService::class.java)
            try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    context.startForegroundService(i)
                } else {
                    context.startService(i)
                }
            } catch (e: Exception) {
                Log.w(TAG, "start not allowed now: $e")
            }
        }

        fun stop(context: Context) {
            try {
                context.stopService(Intent(context, ClassAudioService::class.java))
            } catch (_: Exception) {}
            running = false
            micTyped = false
        }
    }

    // 🔋 power button pressed (screen off) → keep CPU + Wi-Fi awake so the
    // class sound and mic don't stop
    private var cpuLock: PowerManager.WakeLock? = null
    private var wifiLock: WifiManager.WifiLock? = null

    override fun onBind(intent: Intent?): IBinder? = null

    @Suppress("DEPRECATION")
    private fun holdAwake() {
        try {
            if (cpuLock == null) {
                val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
                cpuLock = pm.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "letsspeak:liveclass").apply {
                    setReferenceCounted(false)
                    acquire(4 * 60 * 60 * 1000L) // max 4 hours (safety)
                }
            }
        } catch (_: Exception) {}
        try {
            if (wifiLock == null) {
                val wm = applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
                val mode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q)
                    WifiManager.WIFI_MODE_FULL_LOW_LATENCY else WifiManager.WIFI_MODE_FULL_HIGH_PERF
                wifiLock = wm.createWifiLock(mode, "letsspeak:liveclass").apply {
                    setReferenceCounted(false)
                    acquire()
                }
            }
        } catch (_: Exception) {}
    }

    private fun releaseAwake() {
        try { cpuLock?.let { if (it.isHeld) it.release() } } catch (_: Exception) {}
        try { wifiLock?.let { if (it.isHeld) it.release() } } catch (_: Exception) {}
        cpuLock = null
        wifiLock = null
    }

    override fun onDestroy() {
        running = false
        micTyped = false
        releaseAwake()
        super.onDestroy()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val notification = buildNotification(title, text)
        var withMic = false
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                if (hasMic(this)) {
                    try {
                        // microphone + sound playing → mic keeps working in the background
                        startForeground(
                            NOTIFICATION_ID,
                            notification,
                            ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE or
                                ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK
                        )
                        withMic = true
                    } catch (e: Exception) {
                        Log.w(TAG, "mic type not allowed now: $e")
                    }
                }
                if (!withMic) {
                    if (micTyped) {
                        // ⚠️ never DOWNGRADE a running mic service to "sound only"
                        // (that was the "muted after a call" bug) → keep as it is
                        withMic = true
                    } else {
                        startForeground(NOTIFICATION_ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK)
                    }
                }
            } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                startForeground(NOTIFICATION_ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK)
                withMic = true // before Android 11 the mic needs no type
            } else {
                startForeground(NOTIFICATION_ID, notification)
                withMic = true
            }
        } catch (e: Exception) {
            Log.w(TAG, "could not start: $e")
            if (!running) {
                stopSelf()
                return START_NOT_STICKY
            }
        }
        running = true
        micTyped = micTyped || withMic
        holdAwake()
        // killed by the system → don't restart by itself (the app joins again when opened)
        return START_NOT_STICKY
    }

    /**
     * App's task removed:
     *  • small window (picture-in-picture) closed → keep the class running
     *  • swiped away from recent apps → leave the class, then close the app
     */
    override fun onTaskRemoved(rootIntent: Intent?) {
        val sincePip = SystemClock.elapsedRealtime() - pipSeenAt
        if (pipSeenAt > 0 && sincePip < 4000) {
            Log.i(TAG, "small window closed → class keeps running")
            super.onTaskRemoved(rootIntent)
            return
        }
        Log.i(TAG, "app swiped away → leaving the class")
        try {
            FlutterEngineCache.getInstance().get(ENGINE_ID)?.let { engine ->
                MethodChannel(engine.dartExecutor.binaryMessenger, "letsspeak/class_service")
                    .invokeMethod("appClosed", null)
            }
        } catch (_: Exception) {}
        // give the app ~3 s to say "left" to the server, then close everything
        Handler(Looper.getMainLooper()).postDelayed({
            try { stopForeground(true) } catch (_: Exception) {}
            stopSelf()
            running = false
            android.os.Process.killProcess(android.os.Process.myPid())
        }, 3000)
        super.onTaskRemoved(rootIntent)
    }

    private fun buildNotification(title: String, text: String): Notification {
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && manager.getNotificationChannel(CHANNEL_ID) == null) {
            val channel = NotificationChannel(CHANNEL_ID, "Live class", NotificationManager.IMPORTANCE_LOW)
            channel.description = "Shows while you are in a live class"
            channel.setSound(null, null)
            channel.enableVibration(false)
            manager.createNotificationChannel(channel)
        }

        // tap the notification → back to the app (the class screen is still open)
        val open = packageManager.getLaunchIntentForPackage(packageName)?.apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_REORDER_TO_FRONT
        }
        val pending = open?.let {
            PendingIntent.getActivity(
                this, 0, it,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
        }

        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }
        builder
            .setContentTitle(title)
            .setContentText(text)
            .setSmallIcon(applicationInfo.icon)
            .setOngoing(true)
            .setShowWhen(false)
        if (pending != null) builder.setContentIntent(pending)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            builder.setForegroundServiceBehavior(Notification.FOREGROUND_SERVICE_IMMEDIATE)
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.LOLLIPOP) {
            builder.setCategory(Notification.CATEGORY_CALL)
        }
        return builder.build()
    }
}
