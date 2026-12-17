package com.destinovacall.app

import android.app.ActivityManager
import android.app.usage.UsageStatsManager
import android.content.ComponentName
import android.content.Context
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.telecom.CallAudioState
import android.telecom.Connection
import android.telecom.ConnectionRequest
import android.telecom.ConnectionService
import android.telecom.DisconnectCause
import android.telecom.PhoneAccount
import android.telecom.PhoneAccountHandle
import android.telecom.TelecomManager

/// A voice room as a call Android knows about (a "self-managed" call, as other voice chat apps do), used when game
/// audio mode is off (the voice chat is in phone-call mode then anyway). Android keeps a call going in the background
/// even when the person has restricted the app's background use, which the "In voice" notification alone doesn't.
/// With game audio mode on, no call is made: Android would turn other sound down for it, which that mode avoids.
object VoiceCall {
    private const val ACCOUNT_ID = "destinova-voice"
    private const val NAME_EXTRA = "com.destinovacall.app.ROOM_NAME"
    private const val REQUEST_EXTRA = "com.destinovacall.app.CALL_REQUEST"

    /// The call that's going, once Android has made it.
    var connection: VoiceConnection? = null

    // Android delivers connection callbacks asynchronously, sometimes after changing rooms.
    var requestId: Int? = null
        private set
    var onEndedElsewhere: ((Int) -> Unit)? = null
    var onCallFailed: ((Int) -> Unit)? = null

    fun current(request: ConnectionRequest?): Boolean {
        val wanted = requestId ?: return false
        // Some devices omit the app extras. Preserve their existing behaviour.
        val extras = request?.extras ?: return true
        val data = extras.getBundle(TelecomManager.EXTRA_OUTGOING_CALL_EXTRAS) ?: extras
        return data.getInt(REQUEST_EXTRA, wanted) == wanted
    }

    fun failed(request: ConnectionRequest?) {
        if (!current(request) || connection != null) return
        val id = requestId ?: return
        requestId = null
        onCallFailed?.invoke(id)
    }

    /// The call's sound route changed (AudioRoutes.kt tells Dart, so an open device list is refreshed).
    var onRouteChanged: (() -> Unit)? = null

    /// Where you chose the call's sound to play ("speaker", "earpiece", "wired", "bluetooth"; null: automatic), and
    /// on which Bluetooth device: used when Android makes the call (AudioRoutes.kt).
    var wantedRoute: String? = null
    var wantedBluetooth: String? = null

    private fun handle(context: Context) =
        PhoneAccountHandle(ComponentName(context, VoiceConnectionService::class.java), ACCOUNT_ID)

    /// Asks Android to start the call; false if this phone can't (then the notification keeps voice going alone).
    fun start(context: Context, roomName: String?, id: Int): Boolean {
        end()
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return false
        if (!context.packageManager.hasSystemFeature(PackageManager.FEATURE_CONNECTION_SERVICE)) return false
        // The VoIP account manages only our own rooms. If the permission
        // is unavailable, keep voice running through its notification.
        if (context.checkSelfPermission(android.Manifest.permission.MANAGE_OWN_CALLS) !=
            PackageManager.PERMISSION_GRANTED) return false
        val telecom = context.getSystemService(TelecomManager::class.java) ?: return false
        return try {
            val handle = handle(context)
            telecom.registerPhoneAccount(
                PhoneAccount.builder(handle, "Destinova")
                    .setCapabilities(PhoneAccount.CAPABILITY_SELF_MANAGED)
                    .addSupportedUriScheme(PhoneAccount.SCHEME_SIP)
                    .build()
            )
            // Another app's call is going and Android won't hold it for this one.
            if (!telecom.isOutgoingCallPermitted(handle)) return false
            requestId = id
            telecom.placeCall(
                Uri.fromParts(PhoneAccount.SCHEME_SIP, "destinova", null),
                Bundle().apply {
                    putParcelable(TelecomManager.EXTRA_PHONE_ACCOUNT_HANDLE, handle)
                    putBundle(TelecomManager.EXTRA_OUTGOING_CALL_EXTRAS, Bundle().apply {
                        putString(NAME_EXTRA, roomName)
                        putInt(REQUEST_EXTRA, id)
                    })
                }
            )
            true
        } catch (e: Exception) {
            requestId = null
            false
        }
    }

    /// Ends the call (you left voice).
    fun end() {
        requestId = null
        val call = connection ?: return
        connection = null
        call.setDisconnected(DisconnectCause(DisconnectCause.LOCAL))
        call.destroy()
    }

    fun nameOf(request: ConnectionRequest?): String? = request?.extras?.getString(NAME_EXTRA)

    /// Whether Android limits the app in the background (its battery use set to "Restricted"): then voice stops soon
    /// after you leave the app, unless it's a call (above).
    fun restricted(context: Context): Boolean {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            val activities = context.getSystemService(ActivityManager::class.java)
            if (activities?.isBackgroundRestricted == true) return true
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            val usage = context.getSystemService(UsageStatsManager::class.java)
            if (usage?.appStandbyBucket == UsageStatsManager.STANDBY_BUCKET_RESTRICTED) return true
        }
        return false
    }
}

class VoiceConnectionService : ConnectionService() {
    override fun onCreateOutgoingConnection(account: PhoneAccountHandle?, request: ConnectionRequest?): Connection {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
            return Connection.createFailedConnection(DisconnectCause(DisconnectCause.ERROR))
        }
        val call = VoiceConnection()
        call.connectionProperties = Connection.PROPERTY_SELF_MANAGED
        call.connectionCapabilities = Connection.CAPABILITY_HOLD or Connection.CAPABILITY_SUPPORT_HOLD
        call.audioModeIsVoip = true
        call.setAddress(request?.address, TelecomManager.PRESENTATION_ALLOWED)
        call.setCallerDisplayName(VoiceCall.nameOf(request) ?: "Destinova", TelecomManager.PRESENTATION_ALLOWED)
        if (!VoiceCall.current(request)) {
            // Left voice before Android got round to making the call.
            call.setDisconnected(DisconnectCause(DisconnectCause.LOCAL))
            call.destroy()
            return call
        }
        VoiceCall.connection?.let {
            it.setDisconnected(DisconnectCause(DisconnectCause.LOCAL))
            it.destroy()
        }
        // A direct route may have been selected while Telecom was starting.
        AudioRoutes.releaseOutput()
        VoiceCall.connection = call
        call.setActive()
        return call
    }

    override fun onCreateOutgoingConnectionFailed(account: PhoneAccountHandle?, request: ConnectionRequest?) {
        VoiceCall.failed(request)
    }
}

class VoiceConnection : Connection() {
    private var routeSet = false

    // Ended from outside the app: you leave voice too.
    override fun onDisconnect() = endedElsewhere()
    override fun onAbort() = endedElsewhere()

    private fun endedElsewhere() {
        if (VoiceCall.connection != this) {
            setDisconnected(DisconnectCause(DisconnectCause.LOCAL))
            destroy()
            return
        }
        val request = VoiceCall.requestId
        VoiceCall.end()
        if (request != null) VoiceCall.onEndedElsewhere?.invoke(request)
    }

    // A phone call answered while you're in voice: this call waits (voice itself keeps going), then carries on.
    override fun onHold() = setOnHold()
    override fun onUnhold() = setActive()

    // Android starts a call on the earpiece; voice chat plays on the loudspeaker, as without a call (headphones and
    // Bluetooth still come first).
    @Suppress("OVERRIDE_DEPRECATION")
    override fun onCallAudioStateChanged(state: CallAudioState?) {
        VoiceCall.onRouteChanged?.invoke()
        if (routeSet || state == null || Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        routeSet = true
        // Chosen in the app (lib/phone_audio.dart): that, where this phone has it.
        val wanted = VoiceCall.wantedRoute
        if (wanted != null && AudioRoutes.applyTelecom(this, state, wanted, VoiceCall.wantedBluetooth)) return
        if (state.route == CallAudioState.ROUTE_EARPIECE && state.supportedRouteMask and CallAudioState.ROUTE_SPEAKER != 0) {
            @Suppress("DEPRECATION")
            setAudioRoute(CallAudioState.ROUTE_SPEAKER)
        }
    }
}
