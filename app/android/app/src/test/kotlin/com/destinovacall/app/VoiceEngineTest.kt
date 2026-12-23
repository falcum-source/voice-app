package com.destinovacall.app

import com.cloudwebrtc.webrtc.FlutterWebRTCPlugin
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.plugins.PluginRegistry
import org.junit.After
import org.junit.Assert.assertNotSame
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Test
import org.mockito.Mockito.mock
import org.mockito.Mockito.`when`

class VoiceEngineTest {
    private val engines = mutableListOf<FlutterEngine>()

    // A Flutter engine with its own copy of the plugin, as registering the app's plugins makes one.
    private fun engine(plugin: FlutterWebRTCPlugin = FlutterWebRTCPlugin()): FlutterEngine {
        val registry = mock(PluginRegistry::class.java)
        `when`(registry.get(FlutterWebRTCPlugin::class.java)).thenReturn(plugin)
        val engine = mock(FlutterEngine::class.java)
        `when`(engine.plugins).thenReturn(registry)
        return engine.also { engines += it }
    }

    @After fun clear() = engines.forEach(VoiceEngine::detach)

    @Test fun anotherFlutterEngineDoesNotTakeOver() {
        val own = FlutterWebRTCPlugin()
        VoiceEngine.attach(engine(own))
        engine() // a plugin's background service starts one
        assertNotSame(own, FlutterWebRTCPlugin.sharedSingleton)
        assertSame(own, VoiceEngine.plugin)
    }

    @Test fun closingTheOldActivityKeepsTheNewOnes() {
        val old = engine()
        VoiceEngine.attach(old)
        val plugin = FlutterWebRTCPlugin()
        val new = engine(plugin)
        VoiceEngine.attach(new)
        VoiceEngine.detach(old)
        assertSame(plugin, VoiceEngine.plugin)
        VoiceEngine.detach(new)
        assertNull(VoiceEngine.plugin)
    }
}
