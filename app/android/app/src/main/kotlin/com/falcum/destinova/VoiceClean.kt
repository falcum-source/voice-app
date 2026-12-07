package com.falcum.destinova

import com.cloudwebrtc.webrtc.FlutterWebRTCPlugin
import com.cloudwebrtc.webrtc.audio.AudioProcessingAdapter
import java.nio.ByteBuffer

/**
 * The microphone clean-up (native/voice_clean: RNNoise and a noise gate, the same as the browser version's), plugged
 * into the voice engine's own processing so it works on the sound after echo cancellation and before it's sent.
 * Dart sets it over the "destinova/voice_clean" channel (lib/voice_clean.dart, see MainActivity).
 */
object VoiceClean : AudioProcessingAdapter.ExternalAudioFrameProcessing {
    private val handle: Long = try {
        System.loadLibrary("voice_clean")
        nativeCreate()
    } catch (e: Throwable) {
        0L
    }

    // The voice engine makes a new one of these if it's started again, so it's checked each time.
    private var attachedTo: AudioProcessingAdapter? = null

    /** Sets the strength (0 to 3) and input volume, plugging the clean-up in once the voice engine has started. */
    fun set(strength: Int, volume: Double): Boolean {
        if (handle == 0L) return false
        nativeSet(handle, strength, volume.toFloat())
        val adapter = try {
            FlutterWebRTCPlugin.sharedSingleton?.audioProcessingController?.capturePostProcessing
        } catch (e: Throwable) {
            null
        } ?: return false
        if (adapter !== attachedTo) {
            attachedTo?.removeProcessor(this)
            adapter.addProcessor(this)
            attachedTo = adapter
        }
        return true
    }

    override fun initialize(sampleRateHz: Int, numChannels: Int) = nativeReset(handle, sampleRateHz)

    override fun reset(newRate: Int) = nativeReset(handle, newRate)

    override fun process(numBands: Int, numFrames: Int, buffer: ByteBuffer) = nativeProcess(handle, buffer, numFrames)

    @JvmStatic private external fun nativeCreate(): Long

    @JvmStatic private external fun nativeSet(handle: Long, strength: Int, volume: Float)

    @JvmStatic private external fun nativeReset(handle: Long, rate: Int)

    @JvmStatic private external fun nativeProcess(handle: Long, buffer: ByteBuffer, frames: Int)
}
