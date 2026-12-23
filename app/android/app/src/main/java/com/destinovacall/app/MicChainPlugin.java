package com.destinovacall.app;

import com.cloudwebrtc.webrtc.FlutterWebRTCPlugin;
import com.cloudwebrtc.webrtc.audio.AudioProcessingAdapter;
import com.cloudwebrtc.webrtc.audio.AudioProcessingController;
import android.content.Context;
import io.flutter.plugin.common.BinaryMessenger;
import io.flutter.plugin.common.MethodChannel;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.FloatBuffer;
import java.util.Arrays;
import java.util.Map;

/**
 * Runs the app's own noise suppression ({@link MicCleanupNative}; the "destinova/mic" channel's "set" call, from
 * lib/audio_mode.dart) and then the Rust chain (or {@link MicChain} as a fallback) on the microphone, after the voice engine's own clean-up and before
 * it's sent (the channel's "chain" call, from lib/mic_chain.dart, sets the chain up and changes it). Then, while you share
 * your screen, mixes in its sound ({@link ScreenSound}; "screenSound"), with your voice silenced while you're muted
 * ("voice": the microphone stays on to carry the screen's sound).
 */
public final class MicChainPlugin implements AudioProcessingAdapter.ExternalAudioFrameProcessing {
  private static final MicChainPlugin shared = new MicChainPlugin();
  private final Object lock = new Object();
  private MicChain.Settings settings = new MicChain.Settings();
  private MicChain chain;
  private boolean restartChain = true;

  private MicChainPlugin() {
    MicCleanupNative.setChain(settings); // prepare the native chain before the first audio callback
  }

  private float[] block = new float[960];
  private AudioProcessingController attachedTo;
  private final ScreenSound screenSound = new ScreenSound();
  private volatile boolean voice = true;
  private int mutedBlocks;

  public static void start(Context context, BinaryMessenger messenger) {
    final Context app = context.getApplicationContext();
    new MethodChannel(messenger, "destinova/mic").setMethodCallHandler((call, result) -> {
      try {
        switch (call.method) {
          case "set": {
            // The noise suppression: {"strength": 0 to 3, "engine": 0 to 2, "modelDir": DeepFilterNet's models'
            // folder, once they're fetched}.
            final Map<String, Object> map = call.arguments();
            final int strength = map == null ? 0 : (int) num(map, "strength", 0);
            final int engine = map == null ? 0 : (int) num(map, "engine", 0);
            final Object dir = map == null ? null : map.get("modelDir");
            MicCleanupNative.setCleanup(strength, engine, dir instanceof String ? (String) dir : "");
            result.success(shared.attach());
            break;
          }
          case "releaseCleanup":
            // After a call: DeepFilterNet's model isn't kept in memory until the next one.
            synchronized (shared.lock) {
              MicCleanupNative.releaseModel();
            }
            result.success(null);
            break;
          case "chain":
            shared.set(call.arguments());
            result.success(shared.attach());
            break;
          case "screenSound":
            if (Boolean.TRUE.equals(call.arguments())) {
              result.success(shared.attach() && shared.screenSound.start(app));
            } else {
              shared.screenSound.stop();
              result.success(false);
            }
            break;
          case "settle":
            synchronized (shared.lock) {
              final long now = System.nanoTime();
              shared.openedUntil = now + 10_000_000_000L;
              shared.chimeUntil = Boolean.TRUE.equals(call.arguments()) ? now + 2_000_000_000L : 0;
              shared.settleLocked();
            }
            // The Java fallback can fade startup but has no speech detector.
            // Keep WebRTC suppression enabled if the native library is missing.
            result.success(shared.attach() && MicCleanupNative.available());
            break;
          case "chimeDone":
            synchronized (shared.lock) {
              shared.chimeUntil = 0;
            }
            result.success(null);
            break;
          case "voice":
            shared.voice = !Boolean.FALSE.equals(call.arguments());
            result.success(null);
            break;
          default:
            result.notImplemented();
        }
      } catch (Exception e) {
        result.error("mic", e.toString(), null);
      }
    });
  }

  // Dart's async hang-up may not finish before Flutter tears down WebRTC.
  static void stop() {
    shared.screenSound.stop();
    if (shared.attachedTo != null) {
      shared.attachedTo.capturePostProcessing.removeProcessor(shared);
      shared.attachedTo = null;
    }
  }

  private static float num(Map<String, Object> map, String key, float fallback) {
    final Object v = map.get(key);
    return v instanceof Number ? ((Number) v).floatValue() : fallback;
  }

  private static boolean flag(Map<String, Object> map, String key, boolean fallback) {
    final Object v = map.get(key);
    return v instanceof Boolean ? (Boolean) v : fallback;
  }

  private void set(Map<String, Object> map) {
    if (map == null) return;
    final MicChain.Settings s = new MicChain.Settings();
    s.boost = num(map, "boost", s.boost);
    s.eq = flag(map, "eq", s.eq);
    s.eqLow = num(map, "eqLow", s.eqLow);
    s.eqMid = num(map, "eqMid", s.eqMid);
    s.eqHigh = num(map, "eqHigh", s.eqHigh);
    s.level = flag(map, "level", s.level);
    s.levelTarget = num(map, "levelTarget", s.levelTarget);
    s.levelMax = num(map, "levelMax", s.levelMax);
    s.gate = num(map, "gate", s.gate);
    s.comp = flag(map, "comp", s.comp);
    s.compThreshold = num(map, "compThreshold", s.compThreshold);
    s.compRatio = num(map, "compRatio", s.compRatio);
    synchronized (lock) {
      s.clean();
      MicCleanupNative.setLevel(s);
      s.level = false; // already applied where the speech detector is available
      settings = s;
      MicCleanupNative.setChain(s);
      if (chain != null) chain.set(s);
    }
  }

  /** Joins the voice engine's microphone processing (again, if the engine was started anew); false before it runs. */
  private boolean attach() {
    final AudioProcessingController controller = controller(VoiceEngine.getPlugin());
    if (controller == null) return false;
    if (controller != attachedTo) {
      if (attachedTo != null) attachedTo.capturePostProcessing.removeProcessor(this);
      controller.capturePostProcessing.addProcessor(this);
      attachedTo = controller;
    }
    return true;
  }

  private static AudioProcessingController controller(FlutterWebRTCPlugin webrtc) {
    try {
      return webrtc == null ? null : webrtc.getAudioProcessingController();
    } catch (NullPointerException e) {
      return null; // its Flutter engine has gone
    }
  }

  // On a fresh capture device the native guard recognizes speech during
  // startup even with suppression off. Only use this timed fallback if
  // native processing is unavailable. Shared screen audio stays live.
  private static final long SILENT_NANOS = 1_500_000_000L;
  private static final long FADE_NANOS = 500_000_000L;
  private long settleUntil = 0;
  private long chimeUntil = 0;
  private boolean settling = false;
  private long lastSound = 0;
  private long openedUntil = 0;
  private static final long BREAK_NANOS = 300_000_000L;

  private void settleLocked() {
    mutedBlocks = 0;
    restartChain = true;
    chain = null; // discard the limiter's last 1.5 ms even if the driver didn't reinitialize
    MicCleanupNative.startOver(); // the noise suppression starts fresh too, its gate closed
    settleUntil = System.nanoTime() + SILENT_NANOS + FADE_NANOS;
    settling = true;
  }

  private void settle(int numFrames) {
    if (!settling) return;
    final long left = settleUntil - System.nanoTime();
    if (left <= 0) {
      settling = false;
      return;
    }
    if (left > FADE_NANOS) {
      Arrays.fill(block, 0, numFrames, 0f);
      return;
    }
    final float from = 1f - (float) left / FADE_NANOS;
    final float step = (10_000_000f / FADE_NANOS) / numFrames; // a block is 10 ms
    for (int i = 0; i < numFrames; i++) block[i] *= Math.min(1f, from + step * i);
  }

  @Override
  public void initialize(int sampleRateHz, int numChannels) {
    synchronized (lock) {
      settleLocked();
    }
  }

  @Override
  public void reset(int newRate) {
    synchronized (lock) {
      settleLocked();
    }
  }

  @Override
  public void process(int numBands, int numFrames, ByteBuffer buffer) {
    if (numFrames <= 0 || numFrames > 960) return;
    synchronized (lock) {
      // A microphone just opened (Dart's settle, up to 10 s before) whose sound only starts now, after a break: on a
      // rejoin the engine doesn't always start over (initialize), and the recording began after Dart's settle had
      // run out. The time starts again from its first sound. (Not after a mute: only once per open.)
      final long now = System.nanoTime();
      if (openedUntil != 0 && now - openedUntil < 0 && (lastSound == 0 || now - lastSound > BREAK_NANOS)) {
        openedUntil = 0;
        settleLocked();
      }
      lastSound = now;
      final float rate = numFrames * 100f; // blocks are 10 ms
      if (buffer.remaining() < numFrames * 4 || buffer.isReadOnly()) return;
      buffer.order(ByteOrder.nativeOrder());
      final boolean chime = chimeUntil != 0 && now - chimeUntil < 0;
      // Capture can stay open to carry screen sound or for push-to-talk.
      // As on iOS, drain the 30-block speech hold and delayed audio, then
      // stop before 50 silent blocks would re-arm the startup gate.
      final boolean sending = voice;
      if (sending) {
        mutedBlocks = 0;
      } else {
        Arrays.fill(block, 0, numFrames, 0f);
        if (mutedBlocks >= 36) {
          writeMix(buffer.asFloatBuffer(), numFrames, (int) rate);
          return;
        }
        ++mutedBlocks;
      }
      int flags = sending ? MicCleanupNative.processDirect(buffer, numFrames, restartChain, chime) : -1;
      if (flags >= 0) {
        restartChain = false;
        if ((flags & MicCleanupNative.CLEANED) != 0) settling = false;
        // The usual call needs neither a FloatBuffer view nor a round trip
        // through a Java array. Check mute and capture after native processing.
        if ((flags & MicCleanupNative.CHAINED) != 0 && !settling && !chime && voice
            && !StreamSound.needsTap() && !screenSound.active()) return;
      }
      final FloatBuffer samples = buffer.asFloatBuffer();
      if (sending) samples.get(block, 0, numFrames);
      if (flags < 0) {
        flags = MicCleanupNative.process(block, numFrames, restartChain, chime);
        restartChain = false;
      }
      if ((flags & MicCleanupNative.CHAINED) == 0) {
        if (chain == null || chain.rate() != rate) chain = new MicChain(rate, 32768f, settings);
        chain.process(block, numFrames);
      }
      if ((flags & MicCleanupNative.CLEANED) != 0) {
        settling = false;
      } else {
        settle(numFrames);
      }
      if (!sending || !voice || chime) Arrays.fill(block, 0, numFrames, 0f);
      writeMix(samples, numFrames, (int) rate);
    }
  }

  // The broadcast voice tap and shared screen sound keep their timing
  // while the microphone filter is asleep.
  private void writeMix(FloatBuffer samples, int numFrames, int rate) {
    StreamSound.tap(block, numFrames, rate);
    screenSound.mixInto(block, numFrames, rate);
    samples.position(0);
    samples.put(block, 0, numFrames);
  }
}
