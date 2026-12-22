package com.destinovacall.app

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioDeviceCallback
import android.media.AudioDeviceInfo
import android.media.AudioManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.telecom.CallAudioState
import android.telecom.Connection
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

// Several devices can report the same placeholder when Bluetooth details
// are unavailable. Don't pair a microphone and a speaker by that value.
internal fun bluetoothAddress(address: String?): String? =
    address?.takeUnless { it.isBlank() || it == "02:00:00:00:00:00" || it == "00:00:00:00:00:00" }

// Android keeps a communication-device selection until its owner clears
// it. Release only our own successful selection. A failed switch leaves
// the previous selection in effect.
internal class CommunicationRoute {
    private var release: (() -> Unit)? = null

    fun selected(success: Boolean, clear: () -> Unit): Boolean {
        if (success) release = clear
        return success
    }

    fun clear() {
        val action = release ?: return
        release = null
        try {
            action()
        } catch (_: RuntimeException) {
            // A disconnected device or unavailable audio service mustn't block hangup.
        }
    }
}

private fun kindOf(type: Int): String? = when (type) {
    AudioDeviceInfo.TYPE_BUILTIN_SPEAKER -> "speaker"
    AudioDeviceInfo.TYPE_BUILTIN_EARPIECE -> "earpiece"
    AudioDeviceInfo.TYPE_WIRED_HEADSET, AudioDeviceInfo.TYPE_WIRED_HEADPHONES, AudioDeviceInfo.TYPE_USB_HEADSET -> "wired"
    AudioDeviceInfo.TYPE_BLUETOOTH_SCO, AudioDeviceInfo.TYPE_BLUETOOTH_A2DP,
    AudioDeviceInfo.TYPE_BLE_HEADSET, AudioDeviceInfo.TYPE_BLE_SPEAKER -> "bluetooth"
    else -> null
}

// Android reports an LE loudspeaker as Bluetooth too. Leave echo
// cancellation and the speaker chime guard on for that route.
internal fun isHeadphoneOutput(type: Int): Boolean = when (type) {
    AudioDeviceInfo.TYPE_BLUETOOTH_SCO, AudioDeviceInfo.TYPE_BLUETOOTH_A2DP,
    AudioDeviceInfo.TYPE_BLE_HEADSET -> true
    else -> kindOf(type) == "wired"
}

// A connected headset might be idle while media plays over the phone
// speaker. With multiple active outputs, protect against any open speaker.
internal fun <T> mediaOutput(routed: List<T>, connected: List<T>, type: (T) -> Int): T? {
    if (routed.isNotEmpty()) return routed.firstOrNull { !isHeadphoneOutput(type(it)) } ?: routed.first()
    // Older phones can only tell us what is connected.
    return connected.firstOrNull { kindOf(type(it)) == "bluetooth" && type(it) != AudioDeviceInfo.TYPE_BLUETOOTH_SCO }
        ?: connected.firstOrNull { kindOf(type(it)) == "wired" }
}

/// Where voice plays (speaker, earpiece, headphones, Bluetooth) and which microphones there are, for choosing them on
/// Android (lib/phone_audio.dart). The microphone itself is switched through the voice engine (flutter_webrtc's
/// selectAudioInput, whose ids "inputs" below matches).
///  * In game audio mode Android selects the media output. Android 13 and later report the media route.
///  * Game audio mode off, as a call Android knows about (VoiceCall.kt): the call's own route (Telecom).
///  * Game audio mode off otherwise: the communication device (Android 12 and newer).
/// Plugging something in or out, or Bluetooth connecting, tells Dart ("changed") so open lists are refreshed.
object AudioRoutes {
    private var channel: MethodChannel? = null
    private var watching = false
    private val main = Handler(Looper.getMainLooper())
    private val directRoute = CommunicationRoute()

    fun releaseOutput() = directRoute.clear()

    fun register(context: Context, messenger: BinaryMessenger) {
        val app = context.applicationContext
        val routes = MethodChannel(messenger, "destinova/audioRoutes")
        channel = routes
        // The app was closed and opened again with its process still running: it starts at "Automatic".
        VoiceCall.wantedRoute = null
        VoiceCall.wantedBluetooth = null
        routes.setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "state" -> result.success(state(app))
                    "setOutput" -> result.success(
                        setOutput(app, call.argument<String>("kind"), call.argument<String>("address"))
                    )
                    else -> result.notImplemented()
                }
            } catch (e: Exception) {
                result.error("audioRoutes", e.message, null)
            }
        }
        VoiceCall.onRouteChanged = { changed() }
        if (!watching) {
            watching = true
            val audio = app.getSystemService(AudioManager::class.java)
            audio?.registerAudioDeviceCallback(object : AudioDeviceCallback() {
                override fun onAudioDevicesAdded(addedDevices: Array<out AudioDeviceInfo>?) = changed()
                override fun onAudioDevicesRemoved(removedDevices: Array<out AudioDeviceInfo>?) = changed()
            }, main)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                // Changing the active headset needn't add or remove a port.
                audio?.addOnCommunicationDeviceChangedListener(app.mainExecutor) { changed() }
            }
        }
    }

    fun changed() {
        main.post { channel?.invokeMethod("changed", null) }
    }

    private fun nameOf(device: AudioDeviceInfo, kind: String): String = when (kind) {
        "speaker" -> "Phone speaker"
        "earpiece" -> "Phone earpiece"
        "wired" -> if (device.type == AudioDeviceInfo.TYPE_USB_HEADSET) "USB headset" else "Headphones"
        "bluetooth" -> device.productName?.toString()?.takeIf { it.isNotBlank() } ?: "Bluetooth"
        else -> device.productName?.toString()?.takeIf { it.isNotBlank() } ?: "Media output"
    }

    private fun addressOf(device: AudioDeviceInfo): String =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) device.address else ""

    // Audio port numbers change on reconnect. Use the same route as Telecom
    // when Android supplies an address, retaining the port as a fallback.
    private fun bluetoothRoute(device: AudioDeviceInfo): String =
        bluetoothAddress(addressOf(device)) ?: device.id.toString()

    private fun entry(kind: String, name: String, address: String? = null, headphones: Boolean? = null) =
        mapOf("kind" to kind, "name" to name, "address" to address, "headphones" to headphones)

    private fun mediaRoute(audio: AudioManager?, devices: Array<AudioDeviceInfo>): Map<String, Any?> {
        val routed = if (audio != null && Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            // Match gameAndroidSession in audio_mode.dart.
            val media = AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_MEDIA)
                .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                .build()
            try {
                audio.getAudioDevicesForAttributes(media)
            } catch (_: RuntimeException) {
                // Some vendor services reject the query. Keep the device list usable.
                emptyList()
            }
        } else emptyList()
        val device = mediaOutput(routed, devices.asList()) { it.type } ?: return entry("speaker", "Phone speaker")
        val kind = kindOf(device.type) ?: "other"
        return entry(kind, nameOf(device, kind), headphones = isHeadphoneOutput(device.type))
    }

    @Suppress("DEPRECATION")
    private fun callState(): Pair<Connection, CallAudioState>? {
        val call = VoiceCall.connection ?: return null
        val state = call.callAudioState ?: return null
        return call to state
    }

    private fun telecomKind(route: Int): String = when (route) {
        CallAudioState.ROUTE_EARPIECE -> "earpiece"
        CallAudioState.ROUTE_SPEAKER -> "speaker"
        CallAudioState.ROUTE_WIRED_HEADSET -> "wired"
        CallAudioState.ROUTE_BLUETOOTH -> "bluetooth"
        else -> "speaker"
    }

    private fun telecomRoute(kind: String?): Int? = when (kind) {
        "earpiece" -> CallAudioState.ROUTE_EARPIECE
        "speaker" -> CallAudioState.ROUTE_SPEAKER
        "wired" -> CallAudioState.ROUTE_WIRED_HEADSET
        "bluetooth" -> CallAudioState.ROUTE_BLUETOOTH
        else -> null
    }

    fun state(context: Context): Map<String, Any?> {
        val audio = context.getSystemService(AudioManager::class.java)
        val outputs = mutableListOf<Map<String, Any?>>()
        var now: Map<String, Any?>? = null
        val btNames = mutableMapOf<String, String>()
        val btSpeakers = mutableSetOf<String>()
        // The input and output ports have different device IDs. Keep the
        // matching call route for a Bluetooth microphone when Android
        // supplies a shared hardware address.
        val btRoutes = mutableMapOf<String, String>()
        val outputDevices = audio?.getDevices(AudioManager.GET_DEVICES_OUTPUTS) ?: emptyArray()
        for (device in outputDevices) {
            if (kindOf(device.type) == "bluetooth") {
                val address = bluetoothAddress(addressOf(device)) ?: continue
                if (device.type == AudioDeviceInfo.TYPE_BLE_SPEAKER) btSpeakers.add(address)
                if (!btNames.containsKey(address)) btNames[address] = nameOf(device, "bluetooth")
            }
        }
        val telecom = callState()
        if (telecom != null) {
            val (_, state) = telecom
            val mask = state.supportedRouteMask
            if (mask and CallAudioState.ROUTE_EARPIECE != 0) outputs.add(entry("earpiece", "Phone earpiece"))
            if (mask and CallAudioState.ROUTE_SPEAKER != 0) outputs.add(entry("speaker", "Phone speaker"))
            if (mask and CallAudioState.ROUTE_WIRED_HEADSET != 0) outputs.add(entry("wired", "Headphones"))
            if (mask and CallAudioState.ROUTE_BLUETOOTH != 0) {
                var listed = false
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                    for (device in state.supportedBluetoothDevices) {
                        val address = bluetoothAddress(device.address) ?: continue
                        outputs.add(entry("bluetooth", btNames[address] ?: "Bluetooth", address, address !in btSpeakers))
                        btRoutes[address] = address
                        listed = true
                    }
                }
                if (!listed) outputs.add(entry("bluetooth", btNames.values.firstOrNull() ?: "Bluetooth"))
            }
            val kind = telecomKind(state.route)
            val active = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                bluetoothAddress(state.activeBluetoothDevice?.address)
            } else null
            now = outputs.singleOrNull { it["kind"] == kind && (kind != "bluetooth" || active == null || it["address"] == active) }
        } else if (audio != null && Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            val seen = mutableSetOf<String>()
            for (device in audio.availableCommunicationDevices) {
                val kind = kindOf(device.type) ?: continue
                val route = if (kind == "bluetooth") bluetoothRoute(device) else null
                val key = if (route != null) "bluetooth:$route" else kind
                if (!seen.add(key)) continue
                if (route != null) bluetoothAddress(addressOf(device))?.let { btRoutes[it] = route }
                outputs.add(entry(kind, nameOf(device, kind), route, isHeadphoneOutput(device.type)))
            }
            if (audio.mode == AudioManager.MODE_IN_COMMUNICATION) {
                val current = audio.communicationDevice
                if (current != null) {
                    val kind = kindOf(current.type)
                    now = outputs.firstOrNull {
                        it["kind"] == kind && (kind != "bluetooth" || it["address"] == bluetoothRoute(current))
                    }
                }
            }
        } else {
            val seen = mutableSetOf<String>()
            for (device in outputDevices) {
                val kind = kindOf(device.type) ?: continue
                if (device.type == AudioDeviceInfo.TYPE_BLUETOOTH_A2DP || device.type == AudioDeviceInfo.TYPE_BLE_SPEAKER) continue
                if (!seen.add(kind)) continue
                outputs.add(entry(kind, nameOf(device, kind)))
            }
        }
        val media = mediaRoute(audio, outputDevices)
        // Microphones, with the voice engine's ids (flutter_webrtc's AudioUtils.getAudioDeviceId).
        val inputs = mutableListOf<Map<String, Any?>>()
        val ids = mutableSetOf<String>()
        for (device in audio?.getDevices(AudioManager.GET_DEVICES_INPUTS) ?: emptyArray()) {
            val (id, kind, name) = when (device.type) {
                AudioDeviceInfo.TYPE_BUILTIN_MIC -> {
                    val where = addressOf(device)
                    Triple("microphone-$where", "builtin", if (where.isBlank()) "Phone microphone" else "Phone microphone ($where)")
                }
                AudioDeviceInfo.TYPE_WIRED_HEADSET -> Triple("wired-headset", "wired", "Headset microphone")
                // flutter_webrtc uses the numeric port ID for these inputs.
                AudioDeviceInfo.TYPE_USB_HEADSET, AudioDeviceInfo.TYPE_USB_DEVICE, AudioDeviceInfo.TYPE_USB_ACCESSORY ->
                    Triple(device.id.toString(), "usb", device.productName?.toString()?.takeIf { it.isNotBlank() } ?: "USB microphone")
                AudioDeviceInfo.TYPE_BLE_HEADSET -> Triple(device.id.toString(), "bluetooth", nameOf(device, "bluetooth"))
                AudioDeviceInfo.TYPE_BLUETOOTH_SCO -> Triple(
                    "bluetooth", "bluetooth",
                    device.productName?.toString()?.takeIf { it.isNotBlank() } ?: "Bluetooth headset"
                )
                else -> continue
            }
            if (!ids.add(id)) continue
            val route = if (kind == "bluetooth") btRoutes[addressOf(device)] else null
            inputs.add(mapOf("id" to id, "kind" to kind, "name" to name, "address" to route))
        }
        return mapOf(
            "outputs" to outputs,
            "now" to now,
            "media" to media,
            "inputs" to inputs,
            "telecom" to (telecom != null),
        )
    }

    /// Sends a call's sound to [kind] ("speaker", "earpiece", "wired", "bluetooth", or "auto": Bluetooth, else
    /// headphones, else the speaker), on the Bluetooth device at [address] if given. Remembered for a call Android
    /// makes later (VoiceConnection). False where it can't be done (game audio mode, or not in a call).
    fun setOutput(context: Context, kind: String?, address: String?): Boolean {
        VoiceCall.wantedRoute = if (kind == "auto") null else kind
        VoiceCall.wantedBluetooth = if (kind == "auto") null else address
        val telecom = callState()
        if (telecom != null) {
            val (call, state) = telecom
            return applyTelecom(call, state, kind, address)
        }
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) return false
        val audio = context.getSystemService(AudioManager::class.java) ?: return false
        if (audio.mode != AudioManager.MODE_IN_COMMUNICATION) return false
        val devices = audio.availableCommunicationDevices
        val device = (
            if (kind == "auto" || kind == null) {
                listOf("bluetooth", "wired", "speaker").firstNotNullOfOrNull { want ->
                    devices.firstOrNull { kindOf(it.type) == want }
                }
            } else {
                devices.firstOrNull { kindOf(it.type) == kind && (address == null || bluetoothRoute(it) == address) }
            }
        ) ?: return false
        return directRoute.selected(audio.setCommunicationDevice(device)) { audio.clearCommunicationDevice() }
    }

    /// A call Android knows about: its route is changed through the call.
    @Suppress("DEPRECATION")
    fun applyTelecom(call: Connection, state: CallAudioState, kind: String?, address: String?): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return false
        val mask = state.supportedRouteMask
        val wanted = (
            if (kind == "auto" || kind == null) {
                listOf(CallAudioState.ROUTE_BLUETOOTH, CallAudioState.ROUTE_WIRED_HEADSET, CallAudioState.ROUTE_SPEAKER)
                    .firstOrNull { mask and it != 0 }
            } else {
                telecomRoute(kind)
            }
        ) ?: return false
        if (mask and wanted == 0) return false
        if (wanted == CallAudioState.ROUTE_BLUETOOTH && address != null && Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            val device = state.supportedBluetoothDevices.firstOrNull { it.address == address } ?: return false
            call.requestBluetoothAudio(device)
            return true
        }
        call.setAudioRoute(wanted)
        return true
    }
}
