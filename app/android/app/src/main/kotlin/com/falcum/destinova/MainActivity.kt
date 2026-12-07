package com.falcum.destinova

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // The microphone clean-up's strength and input volume (see VoiceClean.kt).
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "destinova/voice_clean").setMethodCallHandler { call, result ->
            if (call.method == "set") {
                val strength = call.argument<Int>("strength") ?: 2
                val volume = call.argument<Double>("volume") ?: 1.0
                result.success(VoiceClean.set(strength, volume))
            } else {
                result.notImplemented()
            }
        }
    }
}
