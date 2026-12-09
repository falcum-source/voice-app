package com.falcum.destinova;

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
 * Runs {@link MicChain} on the microphone, after the voice engine's own clean-up and before it's sent (the
 * "destinova/mic" channel's "chain" call, from lib/mic_chain.dart, sets it up and changes it). Then, while you share
 * your screen, mixes in its sound ({@link ScreenSound}; "screenSound"), with your voice silenced while you're muted
 * ("voice": the microphone stays on to carry the screen's sound).
 */
public final class MicChainPlugin implements AudioProcessingAdapter.ExternalAudioFrameProcessing {
  private static final MicChainPlugin shared = new MicChainPlugin();
  private final Object lock = new Object();
  private MicChain.Settings settings = new MicChain.Settings();
  private MicChain chain;
  private float[] block = new float[960];
  private AudioProcessingController attachedTo;
  private final ScreenSound screenSound = new ScreenSound();
  private volatile boolean voice = true;

  public static void start(Context context, BinaryMessenger messenger) {
    final Context app = context.getApplicationContext();
    new MethodChannel(messenger, "destinova/mic").setMethodCallHandler((call, result) -> {
      try {
        switch (call.method) {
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
      settings = s;
      if (chain != null) chain.set(s);
    }
  }

  /** Joins the voice engine's microphone processing (again, if the engine was started anew); false before it runs. */
  private boolean attach() {
    final FlutterWebRTCPlugin webrtc = FlutterWebRTCPlugin.sharedSingleton;
    final AudioProcessingController controller = webrtc == null ? null : webrtc.getAudioProcessingController();
    if (controller == null) return false;
    if (controller != attachedTo) {
      if (attachedTo != null) attachedTo.capturePostProcessing.removeProcessor(this);
      controller.capturePostProcessing.addProcessor(this);
      attachedTo = controller;
    }
    return true;
  }

  // The engine starts its clean-up over (initialize/reset below) when the speakers start or change: when someone joins
  // your call, when you join one, or when you pick other speakers/headphones. Its noise suppression then knows nothing
  // about your room and lets a loud hiss through for about two seconds while it learns. So after each start the
  // microphone sends silence for 1.5 s and fades back in over 0.5 s (the shared screen's sound isn't held back).
  private static final int SILENT_BLOCKS = 150; // 10 ms blocks
  private static final int FADE_BLOCKS = 50;
  private int settleBlocks = 0;

  private void settle(int numFrames) {
    if (settleBlocks >= SILENT_BLOCKS + FADE_BLOCKS) return;
    final int n = settleBlocks++;
    if (n < SILENT_BLOCKS) {
      Arrays.fill(block, 0, numFrames, 0f);
      return;
    }
    final float from = (float) (n - SILENT_BLOCKS) / FADE_BLOCKS;
    final float step = 1f / (FADE_BLOCKS * (float) numFrames);
    for (int i = 0; i < numFrames; i++) block[i] *= from + step * i;
  }

  @Override
  public void initialize(int sampleRateHz, int numChannels) {
    synchronized (lock) {
      chain = null;
    }
  }

  @Override
  public void reset(int newRate) {
    synchronized (lock) {
      chain = null;
    }
  }

  @Override
  public void process(int numBands, int numFrames, ByteBuffer buffer) {
    if (numFrames <= 0 || numFrames > 960) return;
    synchronized (lock) {
      final float rate = numFrames * 100f; // blocks are 10 ms
      if (chain == null || chain.rate() != rate) {
        chain = new MicChain(rate, 32768f, settings);
        settleBlocks = 0;
      }
      final FloatBuffer samples = buffer.order(ByteOrder.nativeOrder()).asFloatBuffer();
      if (samples.capacity() < numFrames) return;
      samples.get(block, 0, numFrames);
      chain.process(block, numFrames);
      settle(numFrames);
      if (!voice) Arrays.fill(block, 0, numFrames, 0f);
      screenSound.mixInto(block, numFrames, (int) rate);
      samples.position(0);
      samples.put(block, 0, numFrames);
    }
  }
}
