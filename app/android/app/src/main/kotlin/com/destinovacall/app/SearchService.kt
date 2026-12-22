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
import android.os.PowerManager
import androidx.core.app.NotificationCompat
import androidx.core.app.ServiceCompat
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/// Searching for a COM match (lib/search_notice.dart). Android soon freezes an app that isn't in front, so in a game
/// the search stopped and a match made no sound. This service, with its notification "Searching 2v2", keeps the app
/// going until there's a match, you leave the queue or the search runs out.
class SearchService : Service() {
    private val main = Handler(Looper.getMainLooper())
    private val end = Runnable { stopSelf() }
    private var awake: PowerManager.WakeLock? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_LEAVE) {
            // The notification's button: the app leaves the queue, which stops this service.
            channel?.invokeMethod("leave", null)
            if (channel == null || running !== this) stopSelf()
            return START_NOT_STICKY
        }
        val notice = wanted
        if (notice == null) { // the search ended before this started
            stopSelf()
            return START_NOT_STICKY
        }
        try {
            val type = if (Build.VERSION.SDK_INT >= 34) ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE else 0
            ServiceCompat.startForeground(this, NOTIFICATION_ID, build(notice), type)
        } catch (e: Exception) {
            // Android only allows it while the app is in front. The app tries again with its next check.
            ended()
            stopSelf()
            return START_NOT_STICKY
        }
        running = this
        stayAwake()
        return START_NOT_STICKY
    }

    private fun update(notice: Notice) {
        manager().notify(NOTIFICATION_ID, build(notice))
        stayAwake()
    }

    // With the screen off the phone sleeps between messages, and the server drops a search that stops checking in.
    // Never longer than a search can last, also when the app can't reach the server to hear that it's over.
    private fun stayAwake() {
        main.removeCallbacks(end)
        main.postDelayed(end, LIMIT)
        val lock = awake ?: (getSystemService(Context.POWER_SERVICE) as PowerManager)
            .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "destinova:search")
            .apply { setReferenceCounted(false) }
            .also { awake = it }
        lock.acquire(LIMIT)
    }

    private fun manager() = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager

    private fun build(notice: Notice): Notification {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            manager().createNotificationChannel(
                NotificationChannel(CHANNEL, "Match search", NotificationManager.IMPORTANCE_LOW).apply {
                    description = "Shown while you search for a match in COM."
                }
            )
        }
        val flags = PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        val open = PendingIntent.getActivity(this, 0, packageManager.getLaunchIntentForPackage(packageName), flags)
        return NotificationCompat.Builder(this, CHANNEL)
            .setSmallIcon(R.drawable.ic_notification)
            .setContentTitle(notice.title)
            .setContentIntent(open)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE)
            .setShowWhen(notice.until != null)
            .apply {
                if (notice.until != null) setWhen(notice.until).setUsesChronometer(true).setChronometerCountDown(true)
                if (notice.leave != null) {
                    val leave = Intent(this@SearchService, SearchService::class.java).setAction(ACTION_LEAVE)
                    addAction(0, notice.leave, PendingIntent.getService(this@SearchService, 1, leave, flags))
                }
            }
            .build()
    }

    override fun onDestroy() {
        main.removeCallbacks(end)
        awake?.let { if (it.isHeld) it.release() }
        if (running === this) {
            running = null
            ended()
        }
        super.onDestroy()
    }

    /** [until]: when the search runs out, counted down to. [leave]: the button that leaves the queue. */
    private class Notice(val title: String, val until: Long?, val leave: String?)

    companion object {
        private const val CHANNEL = "match_search"
        private const val NOTIFICATION_ID = 4244
        private const val ACTION_LEAVE = "com.destinovacall.app.LEAVE_QUEUE"
        private const val LIMIT = 35 * 60_000L // a search lasts 30 minutes (searchLimit, server/com-queue.mjs)
        private var owner: BinaryMessenger? = null
        private var channel: MethodChannel? = null
        private var wanted: Notice? = null
        private var running: SearchService? = null

        val searching get() = wanted != null

        /** "destinova/search": show (starts it, or changes what it says) and hide. */
        fun register(context: Context, messenger: BinaryMessenger) {
            val app = context.applicationContext
            owner = messenger
            channel = MethodChannel(messenger, "destinova/search").apply {
                setMethodCallHandler { call, result ->
                    when (call.method) {
                        "show" -> result.success(
                            show(
                                app,
                                Notice(
                                    call.argument<String>("title") ?: "",
                                    call.argument<Number>("until")?.toLong(),
                                    call.argument<String>("leave"),
                                ),
                            )
                        )
                        "hide" -> {
                            hide(app)
                            result.success(null)
                        }
                        else -> result.notImplemented()
                    }
                }
            }
        }

        /** The app is closing, and its search with it. */
        fun close(context: Context, messenger: BinaryMessenger) {
            if (owner !== messenger) return
            channel?.setMethodCallHandler(null)
            channel = null
            owner = null
            hide(context.applicationContext)
        }

        private fun show(app: Context, notice: Notice): Boolean {
            wanted = notice
            running?.let {
                it.update(notice)
                return true
            }
            return try {
                app.startService(Intent(app, SearchService::class.java))
                true
            } catch (e: Exception) {
                wanted = null // not in front
                false
            }
        }

        private fun hide(app: Context) {
            wanted = null
            running = null
            app.stopService(Intent(app, SearchService::class.java))
        }

        // Stopped by something other than the app.
        private fun ended() {
            wanted = null
            channel?.invokeMethod("ended", null)
        }
    }
}
