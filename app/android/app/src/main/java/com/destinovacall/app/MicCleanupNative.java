package com.destinovacall.app;

import android.util.Log;

/**
 * The app's own noise suppression (app/native/mic_cleanup.h, the same as the Windows and iPhone apps'), in
 * libdestinova_mic.so (src/main/cpp). {@link MicChainPlugin} runs it on the microphone before the sound chain. If the
 * library can't be loaded, nothing is cleaned: {@link #process} leaves the sound as it is.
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

  /** Cleans one 10 ms block in place; false if it's off (the block is as it was). On the audio thread. */
  static boolean clean(float[] block, int n) {
    return loaded && process(block, n);
  }

  static void setChain(MicChain.Settings s) {
    if (loaded) chainSettings(s.boost, s.eq, s.eqLow, s.eqMid, s.eqHigh, s.level, s.levelTarget,
        s.levelMax, s.gate, s.comp, s.compThreshold, s.compRatio);
  }

  static void resetChain() {
    if (loaded) chainReset();
  }

  static boolean runChain(float[] block, int n) {
    return loaded && chainProcess(block, n);
  }

  private static native void chainSettings(float boost, boolean eq, float low, float mid, float high,
      boolean level, float target, float maximum, float gate, boolean comp, float threshold, float ratio);
  private static native void chainReset();
  private static native boolean chainProcess(float[] block, int n);

  private static native void set(int strength, int engine, String modelDir);
  private static native void reset();
  private static native boolean process(float[] block, int n);
}
