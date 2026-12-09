package com.falcum.destinova

import android.app.ActivityManager
import android.app.ApplicationExitInfo
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.PrintWriter
import java.io.StringWriter

class MainActivity : FlutterActivity() {
    // Whether you're in a voice room (set from lib/voice.dart).
    private var inVoice = false

    // Back on the app's first screen would close it, and closing it hangs up. While you're in voice it goes to the
    // background instead, like Home, so the call keeps going.
    override fun popSystemNavigator(): Boolean {
        if (!inVoice) return super.popSystemNavigator()
        moveTaskToBack(true)
        return true
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val voice = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "destinova/voice")
        voice.setMethodCallHandler { call, result ->
            when (call.method) {
                "inVoice" -> {
                    inVoice = call.arguments == true
                    result.success(null)
                }
                // A voice room as a call Android knows about (VoiceCall.kt), with game audio mode off.
                "startCall" -> result.success(VoiceCall.start(applicationContext, call.argument<String>("name")))
                "endCall" -> {
                    VoiceCall.end()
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
        VoiceCall.onEndedElsewhere = { voice.invokeMethod("callEnded", null) }
        CrashRecorder.install(applicationContext)
        // The microphone's sound chain: boost, equaliser, automatic volume, compressor, limiter (MicChainPlugin.java).
        MicChainPlugin.start(this, flutterEngine.dartExecutor.binaryMessenger)
        // Sharing your screen in a call (ScreenShareService.kt).
        ScreenShareService.register(this, flutterEngine.dartExecutor.binaryMessenger)
        // Choosing the speaker, earpiece, headphones or Bluetooth, and the microphone (AudioRoutes.kt).
        AudioRoutes.register(this, flutterEngine.dartExecutor.binaryMessenger)
        // The app asks at its start why it last closed (see lib/crash_reports.dart).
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
        // Opening a file sent in a chat with an app that can (see lib/file_saver_io.dart): false when none can.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "destinova/files").setMethodCallHandler { call, result ->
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
                    trace = exit.traceInputStream?.use { String(it.readBytes(), Charsets.UTF_8) }
                } else if (exit.reason == ApplicationExitInfo.REASON_CRASH_NATIVE &&
                    Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                    // A "tombstone" (a binary record): the readable parts are the error, libraries and functions.
                    trace = exit.traceInputStream?.use { readableParts(it.readBytes()) }
                }
                reports.add(
                    mapOf(
                        "at" to exit.timestamp,
                        "reason" to reason,
                        "description" to listOfNotNull(
                            exit.description,
                            "process ${exit.processName}",
                            importanceName(exit.importance),
                            "memory ${exit.pss / 1024} MB",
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

    // The runs of readable text in a binary record, one per line.
    private fun readableParts(bytes: ByteArray): String {
        val out = StringBuilder()
        val run = StringBuilder()
        for (b in bytes) {
            val c = b.toInt() and 0xff
            if (c in 32..126) {
                run.append(c.toChar())
            } else {
                if (run.length >= 4) out.append(run).append('\n')
                run.setLength(0)
                if (out.length > TRACE_LIMIT) break
            }
        }
        if (run.length >= 4) out.append(run)
        return out.toString()
    }
}
