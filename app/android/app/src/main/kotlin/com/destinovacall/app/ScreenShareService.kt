package com.destinovacall.app

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import androidx.core.app.NotificationCompat
import androidx.core.app.ServiceCompat
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/// Sharing your screen in a call (lib/voice.dart, setScreenShare). Android only lets an app capture its screen while
/// it runs a foreground service of the "media projection" kind, started after the person has said yes to Android's
/// "Start recording or casting?" prompt. This is that service: a notification "Sharing your screen" with a Stop
/// button, which tells the app to stop. The voice call's own service (flutter_foreground_task) is separate.
class ScreenShareService : Service() {
    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_STOP) {
            // The notification's Stop button: the app stops sharing, which stops this service.
            channel?.invokeMethod("stopped", null)
            stopSelf()
            return START_NOT_STICKY
        }
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            manager.createNotificationChannel(
                NotificationChannel(CHANNEL, "Screen sharing", NotificationManager.IMPORTANCE_LOW).apply {
                    description = "Shown while you share your screen in a call."
                }
            )
        }
        val open = PendingIntent.getActivity(
            this, 0,
            packageManager.getLaunchIntentForPackage(packageName),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        val stop = PendingIntent.getService(
            this, 1,
            Intent(this, ScreenShareService::class.java).setAction(ACTION_STOP),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        val notification: Notification = NotificationCompat.Builder(this, CHANNEL)
            .setSmallIcon(R.drawable.ic_notification)
            .setContentTitle("Sharing your screen")
            .setContentText("Everyone in the call can see it")
            .setContentIntent(open)
            .addAction(0, "Stop sharing", stop)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .build()
        val type = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION else 0
        ServiceCompat.startForeground(this, NOTIFICATION_ID, notification, type)
        running = true
        starting = false
        if (stopAsked) stopSelf()
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        running = false
        super.onDestroy()
    }

    // The app closing ends the share.
    override fun onTaskRemoved(rootIntent: Intent?) {
        stopSelf()
        super.onTaskRemoved(rootIntent)
    }

    companion object {
        private const val CHANNEL = "screen_share"
        private const val NOTIFICATION_ID = 4242
        private const val ACTION_STOP = "com.destinovacall.app.STOP_SCREEN_SHARE"
        private var channel: MethodChannel? = null
        @Volatile private var running = false

        // Asked to stop before Android had started it: ended then, as Android closes the app when a service it was told
        // to expect in the foreground goes before that.
        private var starting = false
        private var stopAsked = false

        /** "destinova/screen": start (once the person said yes to Android's prompt) and stop. */
        fun register(context: Context, messenger: BinaryMessenger) {
            val appContext = context.applicationContext
            channel = MethodChannel(messenger, "destinova/screen").apply {
                setMethodCallHandler { call, result ->
                    try {
                        when (call.method) {
                            "start" -> {
                                val intent = Intent(appContext, ScreenShareService::class.java)
                                stopAsked = false
                                starting = !running
                                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                                    appContext.startForegroundService(intent)
                                } else {
                                    appContext.startService(intent)
                                }
                                // Capturing may only start once the service is in the foreground.
                                waitUntilRunning(result, 40)
                            }
                            "stop" -> {
                                if (starting) stopAsked = true
                                else appContext.stopService(Intent(appContext, ScreenShareService::class.java))
                                result.success(null)
                            }
                            else -> result.notImplemented()
                        }
                    } catch (e: Exception) {
                        result.error("screen", e.message, null)
                    }
                }
            }
        }

        private fun waitUntilRunning(result: MethodChannel.Result, triesLeft: Int) {
            if (running || triesLeft <= 0) {
                if (!running) stopAsked = true // too slow: the app gives up on it
                return result.success(running)
            }
            Handler(Looper.getMainLooper()).postDelayed({ waitUntilRunning(result, triesLeft - 1) }, 50)
        }
    }
}
