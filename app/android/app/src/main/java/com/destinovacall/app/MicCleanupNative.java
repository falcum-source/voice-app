package com.destinovacall.app;

import android.util.Log;

/**
 * The app's own noise suppression (app/native/mic_cleanup.h, the same as the Windows and iPhone apps'), in
 * libdestinova_mic.so (src/main/cpp). {@link MicChainPlugin} runs it on the microphone together with the Rust sound chain. If the
 * library can't be loaded, Java still processes the sound chain.
 */
final class MicCleanupNative {
  private static final boolean loaded = load();

  private static boolean load() {
    try {
      System.loadLibrary("destinova_mic");
      return true;
    } catch (Throwable e) {
      Log.w("Destinova", "Mic clean-up not loaded: " + e);
      return false;
    }
  }

  private MicCleanupNative() {}

  /**
   * The strength (0 off, 1 light, 2 normal, 3 strong), the noise removal (0 Standard, 1 Speed, 2 Test) and the folder
   * with DeepFilterNet's models (lib/noise_models_io.dart fetches them there; empty while there's none yet).
   */
  static void setCleanup(int strength, int engine, String modelDir) {
    if (loaded) set(strength, engine, modelDir == null ? "" : modelDir);
  }

  /** The voice engine started over: starts fresh, its gate closed. */
  static void startOver() {
    if (loaded) reset();
  }

  static final int CLEANED = 1;
  static final int CHAINED = 2;

  static void setChain(MicChain.Settings s) {
    if (loaded) configure(s.boost, s.eq, s.eqLow, s.eqMid, s.eqHigh, s.level, s.levelTarget,
        s.levelMax, s.gate, s.comp, s.compThreshold, s.compRatio);
  }

  // -1 means no processing took place. Fall back to the array path.
  static int processDirect(java.nio.ByteBuffer buffer, int n, boolean restart) {
    if (!loaded || !buffer.isDirect() || buffer.isReadOnly() || n <= 0 || n > 960 || buffer.remaining() < n * 4) return -1;
    return processBuffer(buffer, buffer.position(), n, restart);
  }

  static int process(float[] block, int n, boolean restart) {
    return loaded ? processBlock(block, n, restart) : 0;
  }

  static boolean mixStream(short[] stereo, float[] mono, byte[] output) {
    return loaded && mixStreamBlock(stereo, mono, output);
  }

  private static native boolean mixStreamBlock(short[] stereo, float[] mono, byte[] output);

  static double mixScreen(java.nio.ByteBuffer storage, long written, double readAt, float[] block, int n, int rate) {
    return loaded ? mixScreenBlock(storage, written, readAt, block, n, rate) : -1;
  }

  private static native double mixScreenBlock(java.nio.ByteBuffer storage, long written, double readAt,
      float[] block, int n, int rate);
  private static native void configure(float boost, boolean eq, float low, float mid, float high,
      boolean level, float target, float maxGain, float gate, boolean comp, float threshold, float ratio);
  private static native void set(int strength, int engine, String modelDir);
  private static native void reset();
  private static native int processBuffer(java.nio.ByteBuffer buffer, int offset, int n, boolean restart);
  private static native int processBlock(float[] block, int n, boolean restart);
}
