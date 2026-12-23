package com.destinovacall.app

import android.Manifest
import android.app.ActivityManager
import android.app.ApplicationExitInfo
import android.content.ComponentName
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.graphics.Bitmap
import android.media.MediaMetadataRetriever
import android.media.MediaScannerConnection
import android.net.Uri
import android.os.Build
import android.os.Debug
import android.os.Environment
import android.os.PowerManager
import android.os.SystemClock
import android.provider.MediaStore
import android.provider.Settings
import android.view.MotionEvent
import android.view.ViewGroup
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.IOException
import java.io.PrintWriter
import java.io.StringWriter

class MainActivity : FlutterActivity() {
    // Whether you're in a voice room (set from lib/voice.dart).
    private var inVoice = false
    private val player by lazy { ScreenPlayer(this) }
    private var playerChannel: MethodChannel? = null

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        AndroidPush.open(intent)
    }

    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        if (Build.VERSION.SDK_INT < 31) player.enter()
    }

    override fun onPictureInPictureModeChanged(active: Boolean, config: Configuration) {
        super.onPictureInPictureModeChanged(active, config)
        showPlayer(active)
    }

    // A locked phone can stop the activity without leaving PiP. Pause
    // its renderer and subscription until the window is visible again.
    override fun onStop() {
        super.onStop()
        if (Build.VERSION.SDK_INT >= 26 && isInPictureInPictureMode) showPlayer(false)
        // Not during a call, a search or a stream, which a phone that closes the app on a switch would end.
        else if (!isChangingConfigurations && !inVoice && !SearchService.searching && !StreamService.running) {
            AppIcon.apply(applicationContext)
        }
    }

    // Opened from the home screen, this is the icon's launcher entry (an activity-alias, AppIcon.kt), which has none of
    // this activity's settings in the manifest and may be switched off while the app runs. Flutter reads them by it.
    override fun getComponentName() = ComponentName(packageName, MainActivity::class.java.name)

    override fun onStart() {
        super.onStart()
        if (Build.VERSION.SDK_INT >= 26 && isInPictureInPictureMode) showPlayer(true)
    }

    private fun showPlayer(active: Boolean) {
        if (active) player.show() else player.hide()
        playerChannel?.invokeMethod("active", active)
    }

    override fun onDestroy() {
        player.hide()
        super.onDestroy()
    }

    // The falling snow, drawn by Android over the app (SnowView.kt); null while it's off.
    private var snow: SnowView? = null

    // Back on the app's first screen would close it, and closing it hangs up. While you're in voice or searching for a
    // match it goes to the background instead, like Home, so the call or the search keeps going.
    override fun popSystemNavigator(): Boolean {
        if (!inVoice && !SearchService.searching) return super.popSystemNavigator()
        if (!player.enter()) moveTaskToBack(true)
        return true
    }

    // Android's answer to "Start recording or casting?" for a stream to Twitch or YouTube (StreamService.kt).
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == StreamService.REQUEST_CODE) {
            StreamService.consent(applicationContext, resultCode, data)
            return
        }
        super.onActivityResult(requestCode, resultCode, data)
    }

    /** This app's id from before Dec 2026: com.falcum.destinova (the test app's with .test). */
    private fun oldAppId() = packageName.replace("com.destinovacall.app", "com.falcum.destinova")

    private fun videoFrame(path: String, size: Int): ByteArray? {
        val retriever = MediaMetadataRetriever()
        try {
            retriever.setDataSource(path)
            val found = if (Build.VERSION.SDK_INT >= 27) {
                retriever.getScaledFrameAtTime(0, MediaMetadataRetriever.OPTION_CLOSEST_SYNC, size, size)
            } else {
                retriever.getFrameAtTime(0, MediaMetadataRetriever.OPTION_CLOSEST_SYNC)
            }
            val frame = found ?: return null
            val out = ByteArrayOutputStream()
            frame.compress(Bitmap.CompressFormat.JPEG, 85, out)
            frame.recycle()
            return out.toByteArray()
        } finally {
            try {
                retriever.release()
            } catch (e: Exception) {
                // Already let go.
            }
        }
    }

    private var mobileDisplay: MobileDisplay? = null

    override fun dispatchTouchEvent(event: MotionEvent): Boolean {
        // Let Android choose the refresh rate during a call. Don't request
        // up to 120 Hz for every touch and the 1.5 seconds after it.
        if (!inVoice) mobileDisplay?.touch(event.actionMasked)
        return super.dispatchTouchEvent(event)
    }

    override fun onPause() {
        mobileDisplay?.pause()
        super.onPause()
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        AndroidPush.detach(this)
        SearchService.close(this, flutterEngine.dartExecutor.binaryMessenger)
        playerChannel?.setMethodCallHandler(null)
        playerChannel = null
        MicChainPlugin.stop()
        VoiceEngine.detach(flutterEngine)
        mobileDisplay?.close()
        mobileDisplay = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    /// Whether the phone's chip decodes this kind of video itself. Without one, a watched stream in it is decoded on
    /// the processor (hot, and it stutters at 1440p), so the app says it doesn't play it (voice.dart, _readPlays).
    private fun hardwareDecoder(mime: String): Boolean {
        return try {
            android.media.MediaCodecList(android.media.MediaCodecList.REGULAR_CODECS).codecInfos.any { info ->
                !info.isEncoder && info.supportedTypes.any { it.equals(mime, ignoreCase = true) } &&
                    if (android.os.Build.VERSION.SDK_INT >= 29) info.isHardwareAccelerated
                    else !(info.name.startsWith("OMX.google.") || info.name.startsWith("c2.android."))
            }
        } catch (e: Exception) {
            true // not known: as before
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        VoiceEngine.attach(flutterEngine)
        AndroidPush.attach(this, MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "destinova/push"))
        playerChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "destinova/screenPlayer").also { channel ->
            channel.setMethodCallHandler { call, result ->
                if (call.method == "watch") {
                    player.watch(call.arguments as? String)
                    result.success(null)
                } else result.notImplemented()
            }
        }
        val device = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "destinova/device")
        mobileDisplay = MobileDisplay(this) { level -> device.invokeMethod("thermal", level) }
        device.setMethodCallHandler { call, result ->
            if (call.method == "thermal") result.success(mobileDisplay?.heat() ?: 0)
            else if (call.method == "hardwareAv1") result.success(hardwareDecoder("video/av01"))
            else if (call.method == "setAppIcon") {
                AppIcon.wanted = call.arguments as? String
                result.success(null)
            } else result.notImplemented()
        }
        // A foreground window flag only. Android still allows locking or leaving the app.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "destinova/video").setMethodCallHandler { call, result ->
            if (call.method == "keepScreenOn") {
                val flag = android.view.WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON
                if (call.arguments == true) window.addFlags(flag) else window.clearFlags(flag)
                result.success(null)
            } else {
                result.notImplemented()
            }
        }
        val voice = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "destinova/voice")
        voice.setMethodCallHandler { call, result ->
            when (call.method) {
                "inVoice" -> {
                    inVoice = call.arguments == true
                    StreamSound.inVoice = inVoice
                    if (inVoice) mobileDisplay?.pause()
                    // This also runs when Android declined to manage the call.
                    if (!inVoice) AudioRoutes.releaseOutput()
                    result.success(null)
                }
                // A voice room as a call Android knows about (VoiceCall.kt), with game audio mode off.
                "startCall" -> result.success(
                    VoiceCall.start(applicationContext, call.argument<String>("name"), call.argument<Int>("request") ?: 0)
                )
                "endCall" -> {
                    VoiceCall.end()
                    result.success(null)
                }
                // The "In voice" notification, which keeps the call going in the background (VoiceService.kt).
                "startService" -> VoiceService.start(
                    applicationContext, call.argument<String>("title") ?: "In voice", call.argument<Boolean>("microphone") == true, result,
                )
                "stopService" -> {
                    VoiceService.stop(applicationContext)
                    result.success(null)
                }
                // Whether Android limits the app in the background, so voice stops when you leave it.
                "restricted" -> result.success(VoiceCall.restricted(applicationContext))
                // The app's page in Android's settings (its battery use is set there).
                "openAppSettings" -> {
                    try {
                        startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$packageName")))
                    } catch (e: Exception) {
                    }
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
        // The call ended from outside the app (a headset's button, a car): you leave voice.
        VoiceCall.onEndedElsewhere = { voice.invokeMethod("callEnded", it) }
        VoiceCall.onCallFailed = { voice.invokeMethod("callFailed", it) }
        CrashRecorder.install(applicationContext)
        // The microphone's sound chain: boost, equaliser, automatic volume, compressor, limiter (MicChainPlugin.java).
        MicChainPlugin.start(this, flutterEngine.dartExecutor.binaryMessenger)
        // Sharing your screen in a call (ScreenShareService.kt).
        ScreenShareService.register(this, flutterEngine.dartExecutor.binaryMessenger)
        // Searching for a COM match while you're in another app (SearchService.kt).
        SearchService.register(this, flutterEngine.dartExecutor.binaryMessenger)
        // Streaming your screen to Twitch or YouTube (StreamService.kt).
        StreamService.register(this, flutterEngine.dartExecutor.binaryMessenger)
        // Choosing the speaker, earpiece, headphones or Bluetooth, and the microphone (AudioRoutes.kt).
        AudioRoutes.register(this, flutterEngine.dartExecutor.binaryMessenger)
        // The app asks at its start why it last closed (see lib/crash_reports.dart).
        // The falling snow (lib/ui/snowfall.dart): "set" with on, amount, size, speed, quality, falling and shields.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "destinova/snow").setMethodCallHandler { call, result ->
            if (call.method != "set") {
                result.notImplemented()
            } else {
                if (call.argument<Boolean>("on") == true) {
                    val view = snow ?: SnowView(this).also {
                        snow = it
                        addContentView(
                            it,
                            ViewGroup.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT),
                        )
                    }
                    view.set(
                        amount = call.argument<Number>("amount")?.toFloat() ?: 1f,
                        size = call.argument<Number>("size")?.toFloat() ?: 1f,
                        speed = call.argument<Number>("speed")?.toFloat() ?: 1f,
                        quality = call.argument<String>("quality") ?: "medium",
                        falling = call.argument<Boolean>("falling") != false,
                        shields = (call.argument<List<Number>>("shields") ?: emptyList()).map { it.toFloat() }.toFloatArray(),
                    )
                } else {
                    snow?.let { (it.parent as? ViewGroup)?.removeView(it) }
                    snow = null
                }
                result.success(true)
            }
        }
        // What the app's memory is made of, for the performance report (lib/app_usage_io.dart): Android's own summary
        // (as Android Studio shows it), in MB. Read off the main thread: it walks the app's memory map. "cpu-ms": the
        // processor time that took, which the report leaves out of the app's own.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "destinova/memory").setMethodCallHandler { call, result ->
            if (call.method != "parts") return@setMethodCallHandler result.notImplemented()
            Thread {
                val parts = try {
                    val before = SystemClock.currentThreadTimeMillis()
                    val info = Debug.MemoryInfo()
                    Debug.getMemoryInfo(info)
                    val cpu = (SystemClock.currentThreadTimeMillis() - before).toDouble()
                    val keys = listOf(
                        "total-pss", "java-heap", "native-heap", "code", "stack", "graphics", "private-other", "system"
                    )
                    keys.mapNotNull { key ->
                        info.getMemoryStat("summary.$key")?.toDoubleOrNull()?.let { key to it / 1024.0 }
                    }.toMap() + ("cpu-ms" to cpu)
                } catch (e: Exception) {
                    null
                }
                runOnUiThread { result.success(parts) }
            }.start()
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "destinova/crashes").setMethodCallHandler { call, result ->
            if (call.method != "since") return@setMethodCallHandler result.notImplemented()
            val since = call.argument<Number>("since")?.toLong() ?: 0L
            val context = applicationContext
            Thread {
                val found = try {
                    CrashRecorder.since(context, since)
                } catch (e: Exception) {
                    null
                }
                runOnUiThread { result.success(found) }
            }.start()
        }
        // Installing the app's own updates (see lib/android_update.dart).
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "destinova/updates").setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    // Whether the person has allowed this app to install apps (Android 8 and newer ask once).
                    "canInstall" -> result.success(
                        Build.VERSION.SDK_INT < Build.VERSION_CODES.O || packageManager.canRequestPackageInstalls()
                    )
                    "openInstallSettings" -> {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                            startActivity(
                                Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:$packageName"))
                            )
                        }
                        result.success(null)
                    }
                    // The copy from before the app id changed (com.falcum.destinova, .test for the test app): it
                    // installed this one as its update, so both are on the phone (AndroidManifest.xml's <queries>).
                    "oldAppInstalled" -> result.success(
                        try {
                            packageManager.getPackageInfo(oldAppId(), 0)
                            true
                        } catch (e: PackageManager.NameNotFoundException) {
                            false
                        }
                    )
                    // Its App info page, where Uninstall is (that needs no permission, unlike asking to delete it).
                    "openOldApp" -> {
                        startActivity(
                            Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:${oldAppId()}"))
                                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        )
                        result.success(null)
                    }
                    // The installed APK, which an update has most of its bytes from (lib/update_patch.dart). Only reads.
                    "apkPath" -> result.success(
                        if (applicationInfo.splitSourceDirs.isNullOrEmpty()) applicationInfo.sourceDir else null
                    )
                    // Opens Android's "update this app?" screen for the downloaded APK.
                    "install" -> {
                        val file = File(call.argument<String>("path")!!)
                        val uri = FileProvider.getUriForFile(this, "$packageName.updates", file)
                        startActivity(
                            Intent(Intent.ACTION_VIEW)
                                .setDataAndType(uri, "application/vnd.android.package-archive")
                                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
                        )
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            } catch (e: Exception) {
                result.error("update", e.message, null)
            }
        }
        // Opening a file sent in a chat with an app that can (see lib/file_saver_io.dart): false when none can. And
        // saving a picture or video from a chat into the phone's photos.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "destinova/files").setMethodCallHandler { call, result ->
            if (call.method == "videoFrame") {
                // A video's first frame as a JPEG (lib/video_poster_io.dart), for one sent to an encrypted chat; null
                // when it can't be read. Not on the main thread.
                Thread {
                    val jpeg = try {
                        videoFrame(call.argument<String>("path")!!, call.argument<Int>("size") ?: 640)
                    } catch (e: Exception) {
                        null
                    }
                    runOnUiThread { result.success(jpeg) }
                }.start()
                return@setMethodCallHandler
            }
            if (call.method == "saveMedia") {
                // Copying a video can take a moment: not on the main thread.
                Thread {
                    val answer = try {
                        MediaSaver.save(
                            this,
                            File(call.argument<String>("path")!!),
                            call.argument<String>("name")!!,
                            call.argument<String>("type")!!,
                        )
                    } catch (e: Exception) {
                        runOnUiThread { result.error("save", e.message, null) }
                        return@Thread
                    }
                    runOnUiThread { result.success(answer) }
                }.start()
                return@setMethodCallHandler
            }
            if (call.method != "open") return@setMethodCallHandler result.notImplemented()
            try {
                val file = File(call.argument<String>("path")!!)
                val uri = FileProvider.getUriForFile(this, "$packageName.updates", file)
                val view = Intent(Intent.ACTION_VIEW)
                    .setDataAndType(uri, call.argument<String>("type") ?: "application/octet-stream")
                    .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                startActivity(Intent.createChooser(view, file.name).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION))
                result.success(true)
            } catch (e: Exception) {
                result.success(false)
            }
        }
    }
}

/// Puts a picture or video from a chat into the phone's photos: Pictures/Destinova or Movies/Destinova. Answers
/// "saved", or "permission" on Android 9 and older without the storage permission (which the app then asks for).
object MediaSaver {
    fun save(context: Context, file: File, name: String, type: String): String {
        val video = type.startsWith("video/")
        val folder = if (video) Environment.DIRECTORY_MOVIES else Environment.DIRECTORY_PICTURES
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val resolver = context.contentResolver
            val collection = if (video) {
                MediaStore.Video.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
            } else {
                MediaStore.Images.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
            }
            val values = ContentValues().apply {
                put(MediaStore.MediaColumns.DISPLAY_NAME, name)
                put(MediaStore.MediaColumns.MIME_TYPE, type)
                put(MediaStore.MediaColumns.RELATIVE_PATH, "$folder/Destinova")
                put(MediaStore.MediaColumns.IS_PENDING, 1)
            }
            val uri = resolver.insert(collection, values) ?: throw IOException("The photos couldn't be added to")
            try {
                resolver.openOutputStream(uri)!!.use { out -> file.inputStream().use { it.copyTo(out) } }
                values.clear()
                values.put(MediaStore.MediaColumns.IS_PENDING, 0)
                resolver.update(uri, values, null, null)
            } catch (e: Exception) {
                resolver.delete(uri, null, null)
                throw e
            }
            return "saved"
        }
        if (context.checkSelfPermission(Manifest.permission.WRITE_EXTERNAL_STORAGE) != PackageManager.PERMISSION_GRANTED) {
            return "permission"
        }
        @Suppress("DEPRECATION")
        val dir = File(Environment.getExternalStoragePublicDirectory(folder), "Destinova")
        dir.mkdirs()
        val dot = name.lastIndexOf('.')
        val (stem, ending) = if (dot > 0) name.substring(0, dot) to name.substring(dot) else name to ""
        var target = File(dir, name)
        var n = 2
        while (target.exists()) target = File(dir, "$stem (${n++})$ending")
        file.copyTo(target)
        MediaScannerConnection.scanFile(context, arrayOf(target.path), arrayOf(type), null)
        return "saved"
    }
}

/// Hands a downloaded update to Android's installer (its own class, so it doesn't clash with the plugins' providers).
class UpdateFileProvider : FileProvider()

/// Hands a picture copied from a chat to the clipboard (the pasteboard plugin saves it with the app's temporary files).
class ClipboardFileProvider : FileProvider()

/// Finds out why the app closed unexpectedly: Android's own record of it (Android 11 and newer), and for a crash in
/// the app's Java/Kotlin code, its stack trace, which the app writes down itself as it crashes.
object CrashRecorder {
    private const val TRACE_LIMIT = 16000
    private var installed = false

    private fun traceFile(context: Context) = File(context.filesDir, "last_crash.txt")

    fun install(context: Context) {
        if (installed) return
        installed = true
        val previous = Thread.getDefaultUncaughtExceptionHandler()
        val file = traceFile(context)
        Thread.setDefaultUncaughtExceptionHandler { thread, error ->
            try {
                val text = StringWriter()
                PrintWriter(text).use { error.printStackTrace(it) }
                file.writeText("${System.currentTimeMillis()}\nThread: ${thread.name}\n$text".take(TRACE_LIMIT))
            } catch (_: Throwable) {
            }
            previous?.uncaughtException(thread, error)
        }
    }

    /** The phone and the unexpected closes after [since] (ms), newest first. */
    fun since(context: Context, since: Long): Map<String, Any?> {
        val reports = mutableListOf<Map<String, Any?>>()
        // The stack trace written down at the last Java/Kotlin crash.
        val file = traceFile(context)
        val written = if (file.exists()) file.readText() else null
        val writtenAt = written?.substringBefore('\n')?.toLongOrNull()
        var traceUsed = false
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            val manager = context.getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
            for (exit in manager.getHistoricalProcessExitReasons(context.packageName, 0, 20)) {
                if (exit.timestamp <= since) continue
                val reason = reasonName(exit.reason) ?: continue
                // Android clears apps that are off screen (and not in a voice room) to free memory: normal, not a crash.
                if ((exit.reason == ApplicationExitInfo.REASON_LOW_MEMORY || exit.reason == ApplicationExitInfo.REASON_SIGNALED) &&
                    exit.importance > ActivityManager.RunningAppProcessInfo.IMPORTANCE_FOREGROUND_SERVICE) continue
                var trace: String? = null
                if (exit.reason == ApplicationExitInfo.REASON_CRASH && written != null && writtenAt != null &&
                    kotlin.math.abs(writtenAt - exit.timestamp) < 60_000) {
                    trace = written.substringAfter('\n')
                    traceUsed = true
                } else if (exit.reason == ApplicationExitInfo.REASON_ANR) {
                    trace = runCatching {
                        exit.traceInputStream?.bufferedReader()?.use { reader ->
                            val buffer = CharArray(TRACE_LIMIT)
                            var count = 0
                            while (count < buffer.size) {
                                val n = reader.read(buffer, count, buffer.size - count)
                                if (n <= 0) break
                                count += n
                            }
                            if (count > 0) String(buffer, 0, count) else null
                        }
                    }.getOrNull()
                } else if (exit.reason == ApplicationExitInfo.REASON_CRASH_NATIVE &&
                    Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                    // Android may have removed the trace since listing the exits. Keep the report either way.
                    trace = runCatching { exit.traceInputStream?.use(NativeCrash::read) }.getOrNull()
                }
                reports.add(
                    mapOf(
                        "at" to exit.timestamp,
                        "reason" to reason,
                        "description" to listOfNotNull(
                            exit.description,
                            "process ${exit.processName}",
                            importanceName(exit.importance),
                            if (exit.pss >= 1024) "memory ${exit.pss / 1024} MB" else null,
                        ).joinToString(", "),
                        "trace" to trace?.take(TRACE_LIMIT),
                    )
                )
                if (reports.size >= 5) break
            }
        }
        if (!traceUsed && written != null && writtenAt != null && writtenAt > since) {
            reports.add(0, mapOf("at" to writtenAt, "reason" to "CRASH", "description" to null,
                "trace" to written.substringAfter('\n')))
        }
        return mapOf(
            "device" to "${Build.MANUFACTURER} ${Build.MODEL}",
            "os" to "Android ${Build.VERSION.RELEASE} (API ${Build.VERSION.SDK_INT})",
            "reports" to reports,
        )
    }

    // Only the closes that point to something wrong (not the person closing the app, or an update).
    private fun reasonName(reason: Int): String? = when (reason) {
        ApplicationExitInfo.REASON_CRASH -> "CRASH"
        ApplicationExitInfo.REASON_CRASH_NATIVE -> "CRASH_NATIVE"
        ApplicationExitInfo.REASON_ANR -> "ANR (not responding)"
        ApplicationExitInfo.REASON_LOW_MEMORY -> "LOW_MEMORY"
        ApplicationExitInfo.REASON_INITIALIZATION_FAILURE -> "INITIALIZATION_FAILURE"
        ApplicationExitInfo.REASON_EXCESSIVE_RESOURCE_USAGE -> "EXCESSIVE_RESOURCE_USAGE"
        ApplicationExitInfo.REASON_SIGNALED -> "SIGNALED"
        else -> null
    }

    private fun importanceName(importance: Int): String = when {
        importance <= ActivityManager.RunningAppProcessInfo.IMPORTANCE_FOREGROUND -> "on screen"
        importance <= ActivityManager.RunningAppProcessInfo.IMPORTANCE_FOREGROUND_SERVICE -> "in the background with voice"
        else -> "in the background"
    }
}
