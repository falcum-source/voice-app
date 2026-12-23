package com.destinovacall.app

import com.cloudwebrtc.webrtc.FlutterWebRTCPlugin
import io.flutter.embedding.engine.FlutterEngine

/**
 * The voice engine (flutter_webrtc's plugin) of the app's own Flutter engine, for the microphone, the shared screen's
 * sound and picture-in-picture. Not FlutterWebRTCPlugin.sharedSingleton: that is whichever copy was made last, and
 * another Flutter engine in the app (one a plugin starts for its background service) registers every plugin again. That
 * copy knows no microphone, tracks or screen share, so an unmute went the slow way: a new track, and two silent seconds.
 * Only used on the main thread.
 */
object VoiceEngine {
    @JvmStatic
    var plugin: FlutterWebRTCPlugin? = null
        private set

    fun attach(engine: FlutterEngine) {
        plugin = pluginOf(engine)
    }

    /** Before [engine] is taken down. A new activity can have set up its engine already: that one stays. */
    fun detach(engine: FlutterEngine) {
        if (plugin === pluginOf(engine)) plugin = null
    }

    private fun pluginOf(engine: FlutterEngine) =
        engine.plugins.get(FlutterWebRTCPlugin::class.java) as? FlutterWebRTCPlugin
}
