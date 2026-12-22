package com.destinovacall.app

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.media.AudioAttributes
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import androidx.core.app.NotificationCompat
import com.google.firebase.messaging.FirebaseMessaging
import com.google.firebase.messaging.FirebaseMessagingService
import com.google.firebase.messaging.RemoteMessage
import io.flutter.plugin.common.MethodChannel
import org.json.JSONArray

internal object AndroidPush {
    private const val action = "com.destinovacall.app.PUSH"
    private const val id = 9040
    private var activity: MainActivity? = null
    private var bridge: MethodChannel? = null
    private var pending: String? = null
    private fun prefs(context: Context) = context.getSharedPreferences("remotePush", Context.MODE_PRIVATE)
    private fun manager(context: Context) = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
    private fun tag(target: String) = "remote." + java.util.UUID.nameUUIDFromBytes(target.toByteArray())

    fun attach(activity: MainActivity, channel: MethodChannel) {
        this.activity = activity
        bridge = channel
        pending = take(activity.intent)
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "register" -> {
                    try {
                        FirebaseMessaging.getInstance().token.addOnSuccessListener { token(it) }
                    } catch (_: IllegalStateException) {
                        result.error("configuration", "Firebase is not configured", null)
                        return@setMethodCallHandler
                    }
                    result.success(null)
                }
                "binding" -> {
                    prefs(activity).edit().putString("binding", call.arguments as String?).apply()
                    result.success(null)
                }
                "signedOut" -> {
                    pending = null
                    prefs(activity).edit().clear().apply()
                    val nm = manager(activity)
                    nm.activeNotifications.filter { it.tag?.startsWith("remote.") == true }
                        .forEach { nm.cancel(it.tag, it.id) }
                    result.success(null)
                }
                "takeOpened" -> {
                    result.success(pending)
                    pending = null
                }
                "clear" -> {
                    (call.arguments as? List<*>)?.filterIsInstance<String>()?.forEach { manager(activity).cancel(tag(it), id) }
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    fun detach(activity: MainActivity) {
        if (this.activity !== activity) return
        this.activity = null
        bridge?.setMethodCallHandler(null)
        bridge = null
    }

    private fun take(intent: Intent?): String? {
        if (intent?.action != action) return null
        val owner = activity ?: return null
        val binding = prefs(owner).getString("binding", null) ?: return null
        if (intent.getStringExtra("binding") != binding) return null
        // Android opens the app again later (from the recent apps, after closing it to free memory) with the notification
        // it was first opened from: that one has been opened already.
        val sent = intent.getLongExtra("sent", 0)
        if (sent != 0L && sent == prefs(owner).getLong("opened", 0)) return null
        prefs(owner).edit().putLong("opened", sent).apply()
        val target = intent.getStringExtra("target")
        intent.removeExtra("target")
        return target
    }

    fun open(intent: Intent) {
        val target = take(intent) ?: return
        pending = target
        bridge?.invokeMethod("opened", target, object : MethodChannel.Result {
            override fun success(result: Any?) { if (result == true && pending == target) pending = null }
            override fun error(code: String, message: String?, details: Any?) {}
            override fun notImplemented() {}
        })
    }

    fun token(value: String) { bridge?.invokeMethod("token", value) }

    fun receive(context: Context, data: Map<String, String>) {
        val binding = prefs(context).getString("binding", null) ?: return
        if (binding != data["binding"]) return
        val nm = manager(context)
        data["read"]?.let {
            val read = JSONArray(it)
            for (i in 0 until read.length()) nm.cancel(tag(read.getString(i)), id)
            return
        }
        if (activity?.hasWindowFocus() == true) return
        val target = data["target"] ?: return
        val route = listOfNotNull(target, data["channelId"], data["messageId"]).joinToString(":")
        val call = data["call"] == "1"
        // A running app supplies its own Answer and Decline actions.
        if (call && activity != null) return
        val sound = data["sound"] == "true"
        // COM found a match: its own sound (res/raw/com_found.mp3), by name as an update can renumber it.
        val match = data["kind"] == "match"
        val matchSound = Uri.parse("android.resource://${context.packageName}/raw/com_found")
        val channel = if (!sound) "remote_quiet" else if (match) "remote_matches" else "remote_messages"
        if (Build.VERSION.SDK_INT >= 26) {
            val config = NotificationChannel(channel, if (!sound) "Quiet messages" else if (match) "Match found" else "Background messages",
                if (sound) NotificationManager.IMPORTANCE_HIGH else NotificationManager.IMPORTANCE_LOW)
            if (!sound) config.setSound(null, null)
            else if (match) config.setSound(matchSound, AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_NOTIFICATION).setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION).build())
            nm.createNotificationChannel(config)
        }
        val intent = Intent(context, MainActivity::class.java).setAction(action)
            .putExtra("target", route).putExtra("binding", binding)
            .putExtra("sent", System.currentTimeMillis()).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP)
        intent.addCategory(tag(target))
        val tap = PendingIntent.getActivity(context, id, intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        val content = when {
            call -> "Incoming call"
            match -> "Match found"
            data["kind"] == "mention" -> "You were mentioned"
            data["kind"] == "reply" -> "New reply"
            else -> "New message"
        }
        val builder = NotificationCompat.Builder(context, channel).setSmallIcon(R.drawable.ic_notification)
            .setContentTitle(context.applicationInfo.loadLabel(context.packageManager))
            .setContentText(content).setContentIntent(tap).setAutoCancel(true)
            .setPriority(NotificationCompat.PRIORITY_HIGH)
        if (call) builder.setTimeoutAfter(25000)
        if (match) builder.setTimeoutAfter(20000)
        if (sound && match) builder.setSound(matchSound)
        else if (sound) builder.setDefaults(NotificationCompat.DEFAULT_SOUND)
        try { nm.notify(tag(target), id, builder.build()) } catch (_: SecurityException) { }
    }
}

class ChatMessagingService : FirebaseMessagingService() {
    override fun onNewToken(token: String) {
        Handler(Looper.getMainLooper()).post { AndroidPush.token(token) }
    }
    override fun onMessageReceived(message: RemoteMessage) {
        Handler(Looper.getMainLooper()).post { AndroidPush.receive(this, message.data) }
    }
}
