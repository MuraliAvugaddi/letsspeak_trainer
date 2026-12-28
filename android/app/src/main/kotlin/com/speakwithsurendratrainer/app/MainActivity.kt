package com.speakwithsurendratrainer.app

import android.app.PendingIntent
import android.app.PictureInPictureParams
import android.app.RemoteAction
import android.content.BroadcastReceiver
import android.content.Intent
import android.content.IntentFilter
import android.graphics.drawable.Icon
import android.os.Bundle
import android.content.Context
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.media.AudioDeviceInfo
import android.media.AudioManager
import android.media.MediaRecorder
import android.media.ToneGenerator
import android.os.Build
import android.os.SystemClock
import android.os.PowerManager
import android.provider.Settings
import android.net.Uri
import android.util.Rational
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.FlutterEngineCache
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {

    // 📺 class as a small window over WhatsApp / other apps (only while in class)
    //    (kept in the companion object → still known if Android re-opens this screen)
    private var classChannel: MethodChannel? = null

    // 🎤 mute / unmute button on the small window
    private var micReceiver: BroadcastReceiver? = null
    private val micAction: String get() = "$packageName.PIP_TOGGLE_MIC"

    // ---------------------------------------------------------------
    // 🛟 The app (and the live class inside it) lives in ONE Flutter engine that
    // survives when Android closes this screen (small window closed, phone
    // cleaning memory, Oppo / Vivo / Realme "optimisation", back button...).
    // Before: screen closed → engine closed → class gone + app started from the
    // splash again (trainer had to log in again). Now: screen comes back → same
    // class, same page, nothing restarts.
    // ---------------------------------------------------------------
    override fun provideFlutterEngine(context: Context): FlutterEngine? {
        val cache = FlutterEngineCache.getInstance()
        cache.get(ENGINE_ID)?.let { return it }
        val engine = FlutterEngine(context.applicationContext)
        cache.put(ENGINE_ID, engine)
        return engine
    }

    override fun shouldDestroyEngineWithHost(): Boolean = false

    companion object {
        private const val ENGINE_ID = "letsspeak_main"
        private var pipWanted = false
        private var pipMicOn = false // 🎤 mic on → small window shows "Mute", else "Unmute"
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // 🎤 the small window's mute / unmute button sends this → Flutter switches the mic
        val r = object : BroadcastReceiver() {
            override fun onReceive(context: Context?, intent: Intent?) {
                try {
                    classChannel?.invokeMethod("pipToggleMic", null)
                } catch (_: Exception) {}
            }
        }
        micReceiver = r
        try {
            val filter = IntentFilter(micAction)
            if (Build.VERSION.SDK_INT >= 33) {
                registerReceiver(r, filter, Context.RECEIVER_NOT_EXPORTED)
            } else {
                @Suppress("UnspecifiedRegisterReceiverFlag")
                registerReceiver(r, filter)
            }
        } catch (_: Exception) {}
    }

    override fun onDestroy() {
        try {
            micReceiver?.let { unregisterReceiver(it) }
        } catch (_: Exception) {}
        micReceiver = null
        super.onDestroy()
    }

    override fun onResume() {
        super.onResume()
        updatePip() // screen re-opened → small window setting again
        // 📺 tell Flutter the REAL state. If the small window was swiped away,
        // Android closes this screen without saying "small window closed" →
        // the app came back stuck on the "LIVE CLASS" card. Now it is told "not small".
        try {
            val inPip = Build.VERSION.SDK_INT >= Build.VERSION_CODES.N && isInPictureInPictureMode
            classChannel?.invokeMethod("pipChanged", inPip)
        } catch (_: Exception) {}
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        // 🛟 live class: keep running in the background + list Bluetooth / headphones
        val channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "letsspeak/class_service")
        classChannel = channel
        channel
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "start" -> {
                        try {
                            ClassAudioService.start(
                                applicationContext,
                                call.argument<String>("title") ?: "Live class",
                                call.argument<String>("text") ?: "Your class is running."
                            )
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("start_failed", e.message, null)
                        }
                    }
                    "stop" -> {
                        ClassAudioService.stop(applicationContext)
                        result.success(true)
                    }
                    // 🔋 Vivo / Oppo / Xiaomi close apps in the background to save battery
                    //    → "Don't optimise" keeps the class alive
                    "batteryOk" -> {
                        try {
                            val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
                            result.success(Build.VERSION.SDK_INT < Build.VERSION_CODES.M || pm.isIgnoringBatteryOptimizations(packageName))
                        } catch (e: Exception) {
                            result.success(true)
                        }
                    }
                    "askBattery" -> {
                        try {
                            startActivity(Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS, Uri.parse("package:$packageName")))
                            result.success(true)
                        } catch (e: Exception) {
                            try {
                                startActivity(Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS))
                                result.success(true)
                            } catch (e2: Exception) {
                                result.success(false)
                            }
                        }
                    }
                    "brand" -> result.success("${Build.MANUFACTURER} ${Build.BRAND}")
                    "appSettings" -> {
                        try {
                            startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$packageName")))
                            result.success(true)
                        } catch (e: Exception) {
                            result.success(false)
                        }
                    }
                    "micReady" -> {
                        // 🎤 app is open + mic on → the class service gets the MIC type
                        ClassAudioService.micReady(applicationContext)
                        result.success(ClassAudioService.micTyped)
                    }
                    "pip" -> {
                        pipWanted = call.argument<Boolean>("on") == true
                        updatePip()
                        result.success(true)
                    }
                    "pipMic" -> {
                        pipMicOn = call.argument<Boolean>("on") == true
                        updatePip() // 🎤 / 🔇 button on the small window
                        result.success(true)
                    }
                    "voiceVolume" -> {
                        // 🔊 class sound uses the CALL volume → raise it if it is too low
                        try {
                            val am = getSystemService(Context.AUDIO_SERVICE) as AudioManager
                            val max = am.getStreamMaxVolume(AudioManager.STREAM_VOICE_CALL)
                            val min = ((call.argument<Double>("min") ?: 0.6) * max).toInt().coerceIn(1, max)
                            if (am.getStreamVolume(AudioManager.STREAM_VOICE_CALL) < min) {
                                am.setStreamVolume(AudioManager.STREAM_VOICE_CALL, min, 0)
                            }
                        } catch (_: Exception) {}
                        result.success(true)
                    }
                    "voiceGate" -> {
                        // 🎤 clean our own mic (room noise / far voices pushed down between words)
                        VoiceGate.enabled = call.argument<Boolean>("on") != false
                        result.success(VoiceGate.install())
                    }
                    "beep" -> {
                        // 🔔 student joined (two short high beeps) / left (one low beep)
                        //    played on the CALL stream → mixes with the class sound, never stops it
                        try {
                            val joined = call.argument<Boolean>("joined") != false
                            val tg = ToneGenerator(AudioManager.STREAM_VOICE_CALL, 70)
                            tg.startTone(if (joined) ToneGenerator.TONE_PROP_BEEP2 else ToneGenerator.TONE_PROP_NACK, if (joined) 220 else 260)
                            android.os.Handler(mainLooper).postDelayed({ try { tg.release() } catch (_: Exception) {} }, 600)
                        } catch (_: Exception) {}
                        result.success(true)
                    }
                    "outputs" -> result.success(soundDevices())
                    "callState" -> result.success(callState(call.argument<Boolean>("micOn") == true))
                    "restoreMode" -> {
                        try {
                            val am = getSystemService(Context.AUDIO_SERVICE) as AudioManager
                            if (am.mode == AudioManager.MODE_NORMAL) am.mode = AudioManager.MODE_IN_COMMUNICATION
                        } catch (_: Exception) {}
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    /**
     * 📞 Is the phone in a call?
     *  phoneCall: normal SIM call — only once it is ANSWERED (ringing → class keeps going,
     *             so the person can say "wait, I have a call", mute and then pick up)
     *  voipCall : WhatsApp / other app call (another app is using the mic for a call)
     */
    private fun callState(myMicOn: Boolean): Map<String, Any> {
        val am = getSystemService(Context.AUDIO_SERVICE) as AudioManager
        val mode = am.mode
        val phoneCall = mode == AudioManager.MODE_IN_CALL
        var voipCall = false
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            try {
                val calls = am.activeRecordingConfigurations.count {
                    it.clientAudioSource == MediaRecorder.AudioSource.VOICE_COMMUNICATION
                }
                // my own class mic counts as 1 → more than that = another app's call
                voipCall = calls > (if (myMicOn) 1 else 0)
            } catch (_: Exception) {}
        }
        return mapOf("mode" to mode, "phoneCall" to phoneCall, "voipCall" to voipCall)
    }

    // ---------------------------------------------------------------
    // 📺 SMALL WINDOW (picture-in-picture), Android 8+
    // Android 12+: goes small by itself when the person leaves the app.
    // Android 8–11: onUserLeaveHint (home button / recent apps) makes it small.
    // ---------------------------------------------------------------
    private fun pipSupported(): Boolean =
        Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
            packageManager.hasSystemFeature(PackageManager.FEATURE_PICTURE_IN_PICTURE)

    private fun pipParams(): PictureInPictureParams? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return null
        val b = PictureInPictureParams.Builder().setAspectRatio(Rational(3, 2))
        micButton()?.let { b.setActions(listOf(it)) }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            b.setAutoEnterEnabled(pipWanted)
            b.setSeamlessResizeEnabled(false)
        }
        return b.build()
    }

    /** 🎤 "Mute" / 🔇 "Unmute" button shown when the person taps the small window */
    private fun micButton(): RemoteAction? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O || !pipWanted) return null
        return try {
            var flags = PendingIntent.FLAG_UPDATE_CURRENT
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) flags = flags or PendingIntent.FLAG_IMMUTABLE
            val pi = PendingIntent.getBroadcast(this, 7701, Intent(micAction).setPackage(packageName), flags)
            val icon = Icon.createWithResource(this, if (pipMicOn) R.drawable.ic_pip_mic else R.drawable.ic_pip_mic_off)
            val title = if (pipMicOn) "Mute" else "Unmute"
            RemoteAction(icon, title, title, pi)
        } catch (_: Exception) {
            null
        }
    }

    private fun updatePip() {
        if (!pipSupported()) return
        try {
            pipParams()?.let { setPictureInPictureParams(it) }
        } catch (_: Exception) {}
    }

    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        if (!pipWanted || !pipSupported() || Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) return
        try {
            pipParams()?.let { enterPictureInPictureMode(it) }
        } catch (_: Exception) {}
    }

    // 📺 Back swipe / back button on the HOME page while a class is running:
    // before → the app just disappeared into the background (class still playing,
    // but nothing on screen). Now → the class becomes the small window, same as
    // pressing the Home button. Not in class → normal back (app closes).
    override fun popSystemNavigator(): Boolean {
        if (pipWanted && pipSupported()) {
            try {
                val params = pipParams()
                if (params != null && enterPictureInPictureMode(params)) return true
            } catch (_: Exception) {}
        }
        return false
    }

    // 📺 remember when the small window was shown / closed: closing the small
    // window removes the app's task — that must NOT end the class
    override fun onStop() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N && isInPictureInPictureMode) {
            ClassAudioService.pipSeenAt = SystemClock.elapsedRealtime()
        }
        super.onStop()
    }

    override fun onPictureInPictureModeChanged(isInPictureInPictureMode: Boolean, newConfig: Configuration) {
        ClassAudioService.pipSeenAt = SystemClock.elapsedRealtime()
        super.onPictureInPictureModeChanged(isInPictureInPictureMode, newConfig)
        // 🎨 small window → dark background (same colour as the card), so phones that
        // resize the window late (Oppo / Vivo) never show white or the old screen
        try {
            window.setBackgroundDrawable(
                android.graphics.drawable.ColorDrawable(
                    if (isInPictureInPictureMode) android.graphics.Color.parseColor("#0E2F48") else android.graphics.Color.WHITE
                )
            )
        } catch (_: Exception) {}
        try {
            classChannel?.invokeMethod("pipChanged", isInPictureInPictureMode)
        } catch (_: Exception) {}
    }

    /** Connected Bluetooth / wired headphones → [{type, name}] */
    private fun soundDevices(): List<Map<String, String>> {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return emptyList()
        val am = getSystemService(Context.AUDIO_SERVICE) as AudioManager
        val out = mutableListOf<Map<String, String>>()
        val seen = mutableSetOf<String>()
        for (d in am.getDevices(AudioManager.GET_DEVICES_OUTPUTS)) {
            val type = when (d.type) {
                AudioDeviceInfo.TYPE_BLUETOOTH_SCO,
                AudioDeviceInfo.TYPE_BLUETOOTH_A2DP -> "bluetooth"
                AudioDeviceInfo.TYPE_WIRED_HEADSET,
                AudioDeviceInfo.TYPE_WIRED_HEADPHONES -> "headset"
                else -> when {
                    Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && d.type == AudioDeviceInfo.TYPE_USB_HEADSET -> "headset"
                    Build.VERSION.SDK_INT >= Build.VERSION_CODES.S && d.type == AudioDeviceInfo.TYPE_BLE_HEADSET -> "bluetooth"
                    else -> null
                }
            } ?: continue
            val name = d.productName?.toString() ?: ""
            if (seen.add("$type|$name")) out.add(mapOf("type" to type, "name" to name))
        }
        return out
    }
}