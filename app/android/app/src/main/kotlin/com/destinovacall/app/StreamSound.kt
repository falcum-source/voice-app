package com.destinovacall.app

import android.Manifest
import android.annotation.SuppressLint
import android.content.Context
import android.content.pm.PackageManager
import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioPlaybackCaptureConfiguration
import android.media.AudioRecord
import android.media.MediaRecorder
import android.media.projection.MediaProjection
import android.os.Build
import android.util.Log
import com.pedro.common.TimeUtils
import com.pedro.encoder.Frame
import com.pedro.encoder.input.audio.GetMicrophoneData
import com.pedro.encoder.input.sources.audio.AudioSource

/// The sound of a stream to Twitch or YouTube (StreamService.kt), 48 kHz stereo:
///  * the phone's sound (Android 10 and newer): what's playing, recorded with Android's playback capture on the
///    stream's own MediaProjection. This app's own sound is included, so friends in the call are heard on the stream
///    (only in game audio mode: in call mode their voices play as a phone call, which Android won't let be recorded).
///  * your voice: in a voice room, the call's own microphone after its clean-up ([tap], from MicChainPlugin), so it
///    sounds as it does in the call and is muted when you're muted there. Out of voice, the microphone itself.
/// Mixed every 10 ms by the clock, so the stream's sound never stops even when nothing plays.
class StreamSound(private val context: Context, private val projection: MediaProjection?) : AudioSource() {
    @Volatile private var running = false
    private var threads = listOf<Thread>()
    private val phone = Ring(2)

    override fun create(sampleRate: Int, isStereo: Boolean, echoCanceler: Boolean, noiseSuppressor: Boolean): Boolean {
        if (sampleRate != RATE || !isStereo) throw IllegalArgumentException("The stream's sound is 48 kHz stereo")
        return true
    }

    override fun start(getMicrophoneData: GetMicrophoneData) {
        this.getMicrophoneData = getMicrophoneData
        if (running) return
        running = true
        voice.clear()
        phone.clear()
        active = this
        threads = listOf(
            Thread(::phoneLoop, "StreamSound phone"),
            Thread(::micLoop, "StreamSound mic"),
            Thread(::mixLoop, "StreamSound mix"),
        ).onEach {
            it.priority = Thread.MAX_PRIORITY
            it.start()
        }
    }

    override fun stop() {
        running = false
        if (active === this) active = null
        for (t in threads) {
            try {
                t.join(500)
            } catch (_: InterruptedException) {
                Thread.currentThread().interrupt()
            }
        }
        threads = emptyList()
        getMicrophoneData = null
    }

    override fun isRunning(): Boolean = running

    override fun release() {}

    private fun allowed() =
        context.checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED

    /// The phone's sound, while the stream runs.
    @SuppressLint("MissingPermission")
    private fun phoneLoop() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q || projection == null || !allowed()) return
        val record = try {
            val config = AudioPlaybackCaptureConfiguration.Builder(projection)
                .addMatchingUsage(AudioAttributes.USAGE_MEDIA)
                .addMatchingUsage(AudioAttributes.USAGE_GAME)
                .addMatchingUsage(AudioAttributes.USAGE_UNKNOWN)
                .build()
            val min = AudioRecord.getMinBufferSize(RATE, AudioFormat.CHANNEL_IN_STEREO, AudioFormat.ENCODING_PCM_16BIT)
            AudioRecord.Builder()
                .setAudioFormat(
                    AudioFormat.Builder()
                        .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                        .setSampleRate(RATE)
                        .setChannelMask(AudioFormat.CHANNEL_IN_STEREO)
                        .build()
                )
                .setBufferSizeInBytes(maxOf(min, RATE / 10 * 4) * 2)
                .setAudioPlaybackCaptureConfig(config)
                .build()
        } catch (e: Exception) {
            Log.w(TAG, "Couldn't record the phone's sound", e)
            return
        }
        try {
            if (record.state != AudioRecord.STATE_INITIALIZED) return
            record.startRecording()
            val buffer = ShortArray(RATE / 100 * 2)
            while (running) {
                val n = record.read(buffer, 0, buffer.size)
                if (n < 0) break
                if (n > 0) phone.write(buffer, n / 2)
            }
        } catch (e: Exception) {
            Log.w(TAG, "The phone's sound stopped", e)
        } finally {
            try {
                record.stop()
            } catch (_: Exception) {
            }
            record.release()
        }
    }

    /// The microphone itself, only while you're not in a voice room (in one, the call's own comes through [tap]).
    @SuppressLint("MissingPermission")
    private fun micLoop() {
        var record: AudioRecord? = null
        val buffer = ShortArray(RATE / 100)
        try {
            while (running) {
                if (inVoice || !micOn || !allowed()) {
                    record?.let { close(it) }
                    record = null
                    Thread.sleep(100)
                    continue
                }
                if (record == null) {
                    val min = AudioRecord.getMinBufferSize(RATE, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT)
                    val made = AudioRecord(
                        MediaRecorder.AudioSource.MIC, RATE, AudioFormat.CHANNEL_IN_MONO,
                        AudioFormat.ENCODING_PCM_16BIT, maxOf(min, RATE / 10 * 2) * 2,
                    )
                    if (made.state != AudioRecord.STATE_INITIALIZED) {
                        made.release()
                        Thread.sleep(1000)
                        continue
                    }
                    made.startRecording()
                    record = made
                }
                val n = record.read(buffer, 0, buffer.size)
                if (n < 0) {
                    close(record)
                    record = null
                    Thread.sleep(500)
                } else if (n > 0) {
                    voice.write(buffer, n)
                }
            }
        } catch (_: InterruptedException) {
        } catch (e: Exception) {
            Log.w(TAG, "The microphone stopped", e)
        } finally {
            record?.let { close(it) }
        }
    }

    private fun close(record: AudioRecord) {
        try {
            record.stop()
        } catch (_: Exception) {
        }
        record.release()
    }

    /// Every 10 ms by the clock: the phone's sound and your voice, handed to the stream's sound encoder.
    private fun mixLoop() {
        val frames = RATE / 100
        val playback = FloatArray(frames * 2)
        val mic = FloatArray(frames)
        val rust = ScreenMixer.supported()
        var next = System.nanoTime()
        while (running) {
            next += 10_000_000L
            val wait = next - System.nanoTime()
            if (wait > 0) {
                try {
                    Thread.sleep(wait / 1_000_000, (wait % 1_000_000).toInt())
                } catch (_: InterruptedException) {
                    break
                }
            } else if (wait < -200_000_000L) {
                next = System.nanoTime() // far behind (the phone was busy): start again from now
            }
            phone.readInto(playback)
            if (micOn) voice.readInto(mic) else {
                voice.clear()
                mic.fill(0f)
            }
            val bytes = ScreenMixer.broadcast(playback, mic, rust)
            getMicrophoneData?.inputPCMData(Frame(bytes, 0, bytes.size, TimeUtils.getCurrentTimeMicro()))
        }
    }

    /// Sound waiting to be mixed: [channels] interleaved, 48 kHz, 16-bit values held as floats. Read about 40 ms
    /// behind what's written: enough not to run dry, little enough not to lag the picture.
    private class Ring(private val channels: Int) {
        private val data = FloatArray(RATE * channels) // 1 s
        private var written = 0L // frames
        private var readAt = -1L

        @Synchronized
        fun clear() {
            written = 0
            readAt = -1
        }

        @Synchronized
        fun write(samples: ShortArray, frames: Int) {
            for (f in 0 until frames) {
                val at = ((written % RATE) * channels).toInt()
                for (c in 0 until channels) data[at + c] = samples[f * channels + c].toFloat()
                written++
            }
        }

        /// Mono sound at [rate], brought to 48 kHz.
        @Synchronized
        fun writeMono(samples: FloatArray, frames: Int, rate: Int) {
            if (channels != 1 || rate <= 0) return
            // The common 48 kHz input needs no interpolation. Copy one
            // or two contiguous spans, including a wrap at the ring end.
            if (rate == RATE && frames in 1..RATE) {
                val start = (written % RATE).toInt()
                val first = minOf(frames, RATE - start)
                samples.copyInto(data, start, 0, first)
                if (first < frames) samples.copyInto(data, 0, first, frames)
                written += frames
                return
            }
            val out = frames.toLong() * RATE / rate
            for (j in 0 until out) {
                val pos = j.toDouble() * rate / RATE
                val i = pos.toInt().coerceAtMost(frames - 1)
                val k = (i + 1).coerceAtMost(frames - 1)
                val f = (pos - i).toFloat()
                data[(written % RATE).toInt()] = samples[i] + (samples[k] - samples[i]) * f
                written++
            }
        }

        /// One interleaved block in the source channel count, padded on underrun.
        @Synchronized
        fun readInto(out: FloatArray) {
            if (written == 0L) {
                out.fill(0f)
                return
            }
            if (readAt < 0 || written - readAt > RATE / 5) readAt = maxOf(0L, written - RATE / 25)
            val frames = minOf(out.size / channels, (written - readAt).toInt())
            val start = (readAt % RATE).toInt() * channels
            val samples = frames * channels
            val first = minOf(samples, data.size - start)
            data.copyInto(out, 0, start, start + first)
            if (first < samples) data.copyInto(out, first, 0, samples - first)
            if (samples < out.size) out.fill(0f, samples)
            readAt += frames
        }
    }

    companion object {
        private const val TAG = "StreamSound"
        const val RATE = 48000

        private val voice = Ring(1)
        @Volatile private var active: StreamSound? = null

        /// Whether you're in a voice room (MainActivity's "inVoice"): your voice then comes from the call.
        @Volatile @JvmStatic var inVoice = false

        /// Whether your voice goes on the stream (the stream's own mute).
        @Volatile @JvmStatic var micOn = true

        /// The call's microphone after its clean-up (MicChainPlugin.process): 10 ms, mono, at [rate].
        @JvmStatic
        fun tap(block: FloatArray, frames: Int, rate: Int) {
            if (active == null || !inVoice) return
            voice.writeMono(block, frames, rate)
        }
    }
}
