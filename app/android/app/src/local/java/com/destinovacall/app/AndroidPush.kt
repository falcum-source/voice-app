package com.destinovacall.app

import android.content.Intent
import io.flutter.plugin.common.MethodChannel

internal object AndroidPush {
    fun attach(activity: MainActivity, channel: MethodChannel) { channel.setMethodCallHandler { _, result -> result.success(null) } }
    fun open(intent: Intent) {}
    fun detach(activity: MainActivity) {}
}
