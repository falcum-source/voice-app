package com.destinovacall.app

import android.content.ComponentName
import android.content.Context
import android.content.pm.PackageManager
import android.content.pm.PackageManager.ComponentEnabledSetting
import android.os.Build
import android.util.Log

/**
 * The home-screen icon in the appearance's colour (lib/ui/app_logo.dart). Android can only switch between launcher
 * entries built into the app: the activity-aliases .Icon<name> in AndroidManifest.xml. Some phones close the app or
 * redraw the home screen on a switch, so it waits until you leave the app (MainActivity.onStop).
 */
object AppIcon {
    private const val PREFIX = "com.destinovacall.app.Icon"

    /** The icon the appearance asks for ("Blue", "BlueFrosted"); null until the app has said. */
    var wanted: String? = null

    fun apply(context: Context) {
        val name = PREFIX + (wanted ?: return)
        try {
            val pm = context.packageManager
            val flags = PackageManager.GET_ACTIVITIES or PackageManager.MATCH_DISABLED_COMPONENTS
            @Suppress("DEPRECATION")
            val entries = pm.getPackageInfo(context.packageName, flags).activities.orEmpty()
                .filter { it.name.startsWith(PREFIX) }
            if (entries.none { it.name == name }) return
            // The new one on first, then the old one off: there's always an icon.
            val changes = entries.mapNotNull { entry ->
                val component = ComponentName(context.packageName, entry.name)
                val on = when (pm.getComponentEnabledSetting(component)) {
                    PackageManager.COMPONENT_ENABLED_STATE_DEFAULT -> entry.enabled
                    PackageManager.COMPONENT_ENABLED_STATE_ENABLED -> true
                    else -> false
                }
                val want = entry.name == name
                if (on == want) null else component to want
            }.sortedByDescending { it.second }
            if (changes.isEmpty()) return
            fun state(on: Boolean) =
                if (on) PackageManager.COMPONENT_ENABLED_STATE_ENABLED else PackageManager.COMPONENT_ENABLED_STATE_DISABLED
            if (Build.VERSION.SDK_INT >= 33) {
                pm.setComponentEnabledSettings(changes.map { (component, on) ->
                    ComponentEnabledSetting(component, state(on), PackageManager.DONT_KILL_APP)
                })
            } else {
                for ((component, on) in changes) {
                    pm.setComponentEnabledSetting(component, state(on), PackageManager.DONT_KILL_APP)
                }
            }
        } catch (e: Exception) {
            Log.w("AppIcon", "Couldn't switch the icon", e) // tried again the next time you leave the app
        }
    }
}
