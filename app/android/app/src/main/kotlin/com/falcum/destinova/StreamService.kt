package com.falcum.destinova

import android.Manifest
import android.app.Activity
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.media.projection.MediaProjection
import android.media.projection.MediaProjectionManager
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.util.Log
import androidx.core.app.NotificationCompat
import androidx.core.app.ServiceCompat
import com.pedro.common.ConnectChecker
import com.pedro.encoder.input.sources.video.ScreenSource
import com.pedro.library.rtmp.RtmpStream
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/// Streaming your phone's screen to Twitch, YouTube or another RTMP server (lib/stream_out.dart), straight from the
/// phone: Destinova's server isn't involved, and the stream key stays on the phone. The picture is the screen, the
/// sound is StreamSound.kt (the phone's sound, the call's voices and your voice).
///
/// Android asks "Start recording or casting?" (MainActivity hands the answer to [consent]); capturing may then only
/// start inside a foreground service of the "media projection" kind: this one, with a "Live on Twitch" notification
/// and a Stop button. It uses its own MediaProjection, so it can't run while you share your screen in a call (one
/// projection at a time; the Dart side keeps them apart).
class StreamService : Service(), ConnectChecker {
    private var stream: RtmpStream? = null
    private var projection: MediaProjection? = null
    private var targetRate = 0
    private var currentRate = 0
    private var clearSamples = 0
    private var connected = false
    private var stopping = false
    private var where = "Twitch"
    private val main = Handler(Looper.getMainLooper())

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_STOP) {
            finish(null)
            return START_NOT_STICKY
        }
        val settings = pending
        val answer = granted
        pending = null
        granted = null
        if (settings == null || answer == null || stream != null) {
            if (stream == null) stopSelf()
            return START_NOT_STICKY
        }
        where = settings.where
        // Before the projection is asked for (Android 14 and newer insist).
        goForeground("Going live on $where…")
        try {
            val manager = getSystemService(Context.MEDIA_PROJECTION_SERVICE) as MediaProjectionManager
            val made = manager.getMediaProjection(Activity.RESULT_OK, answer)
                ?: throw IllegalStateException("Android didn't allow recording the screen")
            projection = made
            begin(made, settings)
            service = this
            reply("started")
        } catch (e: Exception) {
            Log.w(TAG, "Couldn't start the stream", e)
            reply("error: ${e.message ?: e.javaClass.simpleName}")
            finish(null, quiet = true)
        }
        return START_NOT_STICKY
    }

    private fun begin(made: MediaProjection, settings: Settings) {
        // The person (or another app) stopping the recording from Android's own controls.
        val ended = object : MediaProjection.Callback() {
            override fun onStop() {
                main.post { finish(null) }
            }
        }
        val s = RtmpStream(this, this, ScreenSource(this, made, ended), StreamSound(this, made))
        stream = s
        s.getStreamClient().setReTries(10)
        val video = s.prepareVideo(settings.width, settings.height, settings.bitrate, settings.fps, 2, 0)
        if (!video) throw IllegalStateException("This phone can't encode ${settings.height}p at ${settings.fps} fps")
        if (!s.prepareAudio(StreamSound.RATE, true, 160_000)) throw IllegalStateException("The sound encoder didn't start")
        targetRate = settings.bitrate
        currentRate = targetRate
        clearSamples = 0
        connected = false
        send(mapOf("state" to "connecting"))
        s.startStream(settings.url)
    }

    /// Stops streaming. [error]: why, for the app to show (null when you stopped it).
    private fun finish(error: String?, quiet: Boolean = false) {
        if (stopping) return
        stopping = true
        val s = stream
        stream = null
        try {
            if (s?.isStreaming == true) s.stopStream()
            s?.release()
        } catch (e: Exception) {
            Log.w(TAG, "Stopping the stream", e)
        }
        try {
            projection?.stop()
        } catch (_: Exception) {
        }
        projection = null
        if (service === this) service = null
        if (!quiet) send(mapOf("state" to "off", "error" to error))
        ServiceCompat.stopForeground(this, ServiceCompat.STOP_FOREGROUND_REMOVE)
        stopSelf()
    }

    override fun onDestroy() {
        finish(null, quiet = stream == null)
        super.onDestroy()
    }

    // The app closing ends the stream.
    override fun onTaskRemoved(rootIntent: Intent?) {
        finish(null)
        super.onTaskRemoved(rootIntent)
    }

    // ConnectChecker: called on the stream's own threads.

    override fun onConnectionStarted(url: String) {}

    override fun onConnectionSuccess() {
        main.post {
            if (stream == null) return@post
            clearSamples = 0
            connected = true
            goForeground("Live on $where")
            send(mapOf("state" to "live"))
        }
    }

    override fun onConnectionFailed(reason: String) {
        main.post {
            val s = stream ?: return@post
            // Never got through: a wrong key or address; trying again won't help.
            if (connected && s.getStreamClient().reTry(5000, reason)) {
                goForeground("Reconnecting to $where…")
                send(mapOf("state" to "reconnecting"))
            } else {
                finish(if (connected) "The connection to $where was lost ($reason)." else "$where didn't accept the stream ($reason). Check the stream key.")
            }
        }
    }

    override fun onDisconnect() {}

    override fun onAuthError() {
        main.post { finish("$where didn't accept the stream key.") }
    }

    override fun onAuthSuccess() {}

    override fun onNewBitrate(bitrate: Long) {
        main.post {
            val s = stream ?: return@post
            // Quiet scenes produce fewer bytes even on a healthy uplink. Only reduce the
            // encoder target when the RTMP queue backs up. Avoid redundant MediaCodec writes.
            val next = when {
                s.getStreamClient().hasCongestion() -> {
                    clearSamples = 0
                    maxOf(minOf(targetRate, 500_000), currentRate * 4 / 5)
                }
                currentRate < targetRate && bitrate > 0 -> {
                    clearSamples++
                    if (clearSamples < 5) currentRate else {
                        clearSamples = 0
                        minOf(targetRate, currentRate + maxOf(currentRate / 5, 100_000))
                    }
                }
                bitrate <= 0 -> {
                    clearSamples = 0
                    currentRate
                }
                else -> currentRate
            }
            if (next != currentRate) {
                s.setVideoBitrateOnFly(next)
                currentRate = next
            }
            send(mapOf("state" to "live", "bitrate" to bitrate))
        }
    }

    private fun goForeground(text: String) {
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            manager.createNotificationChannel(
                NotificationChannel(CHANNEL, "Streaming to Twitch or YouTube", NotificationManager.IMPORTANCE_LOW).apply {
                    description = "Shown while you stream your screen to Twitch, YouTube or another site."
                }
            )
        }
        val open = PendingIntent.getActivity(
            this, 0,
            packageManager.getLaunchIntentForPackage(packageName),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        val stop = PendingIntent.getService(
            this, 2,
            Intent(this, StreamService::class.java).setAction(ACTION_STOP),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        val notification: Notification = NotificationCompat.Builder(this, CHANNEL)
            .setSmallIcon(applicationInfo.icon)
            .setContentTitle(text)
            .setContentText("Your screen and sound are being streamed")
            .setContentIntent(open)
            .addAction(0, "Stop streaming", stop)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .build()
        var type = 0
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            type = ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION
            // The microphone, for your voice when you're not in a voice room.
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R &&
                checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED
            ) {
                type = type or ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE
            }
        }
        ServiceCompat.startForeground(this, NOTIFICATION_ID, notification, type)
    }

    private class Settings(
        val url: String, val where: String, val width: Int, val height: Int, val fps: Int, val bitrate: Int,
    )

    companion object {
        private const val TAG = "StreamService"
        private const val CHANNEL = "stream_out"
        private const val NOTIFICATION_ID = 4243
        private const val ACTION_STOP = "com.falcum.destinova.STOP_STREAM"
        const val REQUEST_CODE = 4243

        private var channel: MethodChannel? = null
        private var pending: Settings? = null
        private var granted: Intent? = null
        private var waiting: MethodChannel.Result? = null
        private var service: StreamService? = null

        private fun send(state: Map<String, Any?>) {
            Handler(Looper.getMainLooper()).post { channel?.invokeMethod("state", state) }
        }

        private fun reply(answer: String) {
            val result = waiting
            waiting = null
            Handler(Looper.getMainLooper()).post { result?.success(answer) }
        }

        /** "destinova/stream": start (asks Android first; answers "started", "declined" or "error: …"), stop, mic. */
        fun register(activity: Activity, messenger: BinaryMessenger) {
            channel = MethodChannel(messenger, "destinova/stream").apply {
                setMethodCallHandler { call, result ->
                    try {
                        when (call.method) {
                            "start" -> {
                                if (service != null || waiting != null) return@setMethodCallHandler result.success("busy")
                                pending = Settings(
                                    url = call.argument<String>("url")!!,
                                    where = call.argument<String>("where") ?: "the stream",
                                    width = call.argument<Int>("width") ?: 1280,
                                    height = call.argument<Int>("height") ?: 720,
                                    fps = call.argument<Int>("fps") ?: 30,
                                    bitrate = call.argument<Int>("bitrate") ?: 4_000_000,
                                )
                                StreamSound.micOn = call.argument<Boolean>("mic") != false
                                waiting = result
                                val manager = activity.getSystemService(Context.MEDIA_PROJECTION_SERVICE) as MediaProjectionManager
                                activity.startActivityForResult(manager.createScreenCaptureIntent(), REQUEST_CODE)
                            }
                            "stop" -> {
                                service?.finish(null)
                                result.success(null)
                            }
                            "mic" -> {
                                StreamSound.micOn = call.arguments != false
                                result.success(null)
                            }
                            "streaming" -> result.success(service != null)
                            else -> result.notImplemented()
                        }
                    } catch (e: Exception) {
                        waiting = null
                        pending = null
                        result.error("stream", e.message, null)
                    }
                }
            }
        }

        /** Android's answer to "Start recording or casting?" (MainActivity.onActivityResult). */
        fun consent(context: Context, resultCode: Int, data: Intent?) {
            if (resultCode != Activity.RESULT_OK || data == null) {
                pending = null
                reply("declined")
                return
            }
            granted = data
            val intent = Intent(context, StreamService::class.java)
            try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) context.startForegroundService(intent)
                else context.startService(intent)
            } catch (e: Exception) {
                pending = null
                granted = null
                reply("error: ${e.message}")
            }
        }
    }
}
