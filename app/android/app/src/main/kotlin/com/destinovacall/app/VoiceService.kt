package com.destinovacall.app

import android.annotation.SuppressLint
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.net.wifi.WifiManager
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import android.util.Log
import androidx.core.app.NotificationCompat
import androidx.core.app.ServiceCompat
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.TimeoutException

/// The "In voice" notification (lib/android_voice.dart): keeps the call's sound and microphone going, and the phone's
/// processor and Wi-Fi awake, while the screen is off or you're in another app. It's a service of the app's own: the
/// plugin used before started a second Flutter engine for it in every call.
class VoiceService : Service() {
    private var wakeLock: PowerManager.WakeLock? = null
    private var wifiLock: WifiManager.WifiLock? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        var error: Exception? = null
        try {
            goForeground(intent?.getStringExtra(TITLE) ?: "In voice", intent?.getBooleanExtra(MICROPHONE, false) == true)
            stayAwake()
        } catch (e: Exception) {
            // Android only allows it while the app is in front. The app tries again when you're back in it.
            Log.w(TAG, "Couldn't go to the foreground", e)
            error = e
        }
        // With its number, so that a newer start still on its way isn't stopped with this one.
        if (starts.arrived(error) || error != null) stopSelf(startId)
        return START_NOT_STICKY
    }

    private fun goForeground(title: String, microphone: Boolean) {
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            manager.createNotificationChannel(
                NotificationChannel(CHANNEL, "Voice chat", NotificationManager.IMPORTANCE_LOW).apply {
                    description = "Shown while you are in a voice room."
                    enableVibration(false)
                    setSound(null, null)
                    setShowBadge(false)
                }
            )
        }
        val open = PendingIntent.getActivity(
            this, 0,
            packageManager.getLaunchIntentForPackage(packageName),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        val text = "Tap to open"
        val notification: Notification = NotificationCompat.Builder(this, CHANNEL)
            .setSmallIcon(R.drawable.ic_notification)
            .setContentTitle(title)
            .setContentText(text)
            .setStyle(NotificationCompat.BigTextStyle().bigText(text))
            .setContentIntent(open)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE)
            .setShowWhen(false)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .build()
        var type = 0
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            type = ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK
            // Only with permission for it: Android 14 and newer refuse the service otherwise.
            if (microphone) type = type or ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE
        }
        ServiceCompat.startForeground(this, NOTIFICATION_ID, notification, type)
    }

    // For as long as the call lasts: there's no telling how long that is.
    @SuppressLint("WakelockTimeout")
    @Suppress("DEPRECATION") // the newer Wi-Fi mode only works with the screen on
    private fun stayAwake() {
        if (wakeLock == null) {
            wakeLock = (getSystemService(Context.POWER_SERVICE) as PowerManager)
                .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "destinova:voice")
                .apply {
                    setReferenceCounted(false)
                    acquire()
                }
        }
        if (wifiLock == null) {
            wifiLock = (applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager)
                .createWifiLock(WifiManager.WIFI_MODE_FULL_HIGH_PERF, "destinova:voice")
                .apply {
                    setReferenceCounted(false)
                    acquire()
                }
        }
    }

    override fun onDestroy() {
        wakeLock?.let { if (it.isHeld) it.release() }
        wifiLock?.let { if (it.isHeld) it.release() }
        super.onDestroy()
    }

    companion object {
        private const val TAG = "VoiceService"
        private const val CHANNEL = "voice"
        private const val NOTIFICATION_ID = 4245
        private const val TITLE = "title"
        private const val MICROPHONE = "microphone"
        private const val START_LIMIT = 5000L
        private val main = Handler(Looper.getMainLooper())
        private val starts = ServiceStarts()
        private val tooLate = Runnable { starts.answer(TimeoutException("The voice service didn't start in time")) }

        /** Answers once the service is in the foreground, or with why it isn't. One already running takes the new title. */
        fun start(context: Context, title: String, microphone: Boolean, result: MethodChannel.Result) {
            val intent = Intent(context, VoiceService::class.java).putExtra(TITLE, title).putExtra(MICROPHONE, microphone)
            val service = try {
                if (Build.VERSION.SDK_INT >= 26) context.startForegroundService(intent) else context.startService(intent)
            } catch (e: Exception) {
                return result.error(e.javaClass.simpleName, e.message, null)
            }
            val coming = service != null
            starts.asked(coming) { error ->
                main.removeCallbacks(tooLate)
                if (error == null) result.success(null) else result.error(error.javaClass.simpleName, error.message, null)
            }
            if (coming) main.postDelayed(tooLate, START_LIMIT)
        }

        fun stop(context: Context) {
            if (starts.mayStop()) context.stopService(Intent(context, VoiceService::class.java))
        }
    }
}

/**
 * What was asked of a foreground service, and what Android has done with it yet. Android crashes the app if a service
 * it was asked to start is stopped before that is in the foreground, so a stop in between waits. Only used on the main
 * thread.
 */
internal class ServiceStarts {
    private var underway = 0
    private var stopping = false
    private var reply: ((Exception?) -> Unit)? = null

    /**
     * A start was asked for. [done] hears once how it went. Not [coming]: Android left it out without an error, as it
     * does in the background for an app whose battery use is restricted. Then the service is never called for it, and a
     * stop mustn't wait for that.
     */
    fun asked(coming: Boolean, done: (Exception?) -> Unit) {
        if (!coming) return done(IllegalStateException("Android didn't start the voice service"))
        answer(IllegalStateException("Started again"))
        underway++
        stopping = false
        reply = done
    }

    /** The service has been called for a start. True if it must stop now, which was asked for meanwhile. */
    fun arrived(error: Exception?): Boolean {
        if (underway > 0) underway--
        answer(error)
        return stopping && underway == 0
    }

    /** False while a start is on its way: [arrived] says it when the service may stop. */
    fun mayStop(): Boolean {
        stopping = underway > 0
        return !stopping
    }

    fun answer(error: Exception?) {
        val waiting = reply ?: return
        reply = null
        waiting(error)
    }
}
