package com.destinovacall.app;

import java.nio.ByteBuffer;
import java.nio.ByteOrder;

// Desktop JVM smoke test for the actual Android JNI bridge. The tolerance matches compare.js.
public final class RunAndroidChain {
  public static void main(String[] args) {
    boolean rust = args[0].equals("rust");
    boolean nativeLoaded = !args[0].equals("missing");
    MicChain.Settings s = new MicChain.Settings();
    float worst = 0;
    ByteBuffer direct = ByteBuffer.allocateDirect(962 * 4).order(ByteOrder.nativeOrder());
    if (MicCleanupNative.processDirect(ByteBuffer.allocate(1920), 480, false, false) != -1 ||
        MicCleanupNative.processDirect(direct.asReadOnlyBuffer(), 480, false, false) != -1 ||
        MicCleanupNative.processDirect(direct.position(1), 480, false, false) != -1 ||
        MicCleanupNative.processDirect(direct.position(4).limit(1920), 480, false, false) != -1) {
      throw new AssertionError("invalid direct input accepted");
    }
    for (int n : new int[]{480, 160, 441, 320, 960, 480}) {
      s.boost = 2;
      s.level = s.comp = true;
      s.eqLow = -3;
      s.eqMid = 4;
      s.eqHigh = 1;
      s.compRatio = 4;
      s.compThreshold = -20;
      MicCleanupNative.setChain(s);
      MicChain reference = new MicChain(n * 100, 32768, s);
      float[] block = new float[960], expected = new float[n];
      for (int b = 0; b < 240; b++) {
        if (b == 80) {
          s.eqMid = -2;
          s.level = false;
          MicCleanupNative.setChain(s);
          reference.set(s);
        }
        if (b == 160) reference = new MicChain(n * 100, 32768, s);
        for (int i = 0; i < n; i++) {
          block[i] = expected[i] = (float) (13000 * Math.sin((b * n + i) * 0.031) + 6000 * Math.cos(i * 0.43));
        }
        int flags = -1;
        if ((b & 1) == 0) {
          direct.clear();
          direct.putInt(0, 123);
          direct.putInt(4 + n * 4, 321);
          direct.position(4).limit(4 + n * 4);
          direct.asFloatBuffer().put(block, 0, n);
          flags = MicCleanupNative.processDirect(direct, n, b == 160, false);
          if ((flags >= 0) != nativeLoaded || direct.position() != 4 || direct.limit() != 4 + n * 4) {
            throw new AssertionError("direct buffer contract");
          }
          direct.asFloatBuffer().get(block, 0, n);
          direct.clear();
          if (direct.getInt(0) != 123 || direct.getInt(4 + n * 4) != 321) throw new AssertionError("overrun");
        }
        if (flags < 0) flags = MicCleanupNative.process(block, n, b == 160, false);
        if (flags != (rust ? MicCleanupNative.CHAINED : 0)) throw new AssertionError("chain flags " + flags);
        if (rust) reference.process(expected, n);
        for (int i = 0; i < n; i++) worst = Math.max(worst, Math.abs(block[i] - expected[i]) / 32768);
      }
    }
    if (!(worst < 1e-3f)) throw new AssertionError("output difference " + worst);
    s.level = true;
    MicCleanupNative.setLevel(s);
    MicCleanupNative.setCleanup(3, 1, "");
    MicCleanupNative.releaseModel(); // as after a call: what cleans without a model stays set up
    MicCleanupNative.startOver();
    float[] silence = new float[480];
    int flags = MicCleanupNative.process(silence, 480, true, false);
    if (flags != (nativeLoaded ? MicCleanupNative.CLEANED : 0) + (rust ? MicCleanupNative.CHAINED : 0)) {
      throw new AssertionError("cleanup flags " + flags);
    }
    for (float sample : silence) if (sample != 0) throw new AssertionError("stale sound after reset");
    direct.clear();
    direct.asFloatBuffer().put(silence);
    if (MicCleanupNative.processDirect(direct, 480, true, false) != (nativeLoaded ? flags : -1)) {
      throw new AssertionError("direct cleanup flags");
    }
    if (MicCleanupNative.process(silence, 481, false, false) != 0) throw new AssertionError("short buffer");
    if (nativeLoaded) {
      MicCleanupNative.setCleanup(1, 1, "");
      final float[][] expected = new float[160][];
      boolean audible48 = false, audible16 = false;
      for (int pass = 0; pass < 2; ++pass) {
        MicCleanupNative.startOver();
        for (int b = 0; b < expected.length; ++b) {
          final int n = b < 80 ? 480 : 160;
          final float[] input = new float[n];
          // A sustained two-tone signal is deliberately rejected by the
          // speech gate. Give both paths the same changing vowel and pauses.
          if (b % 80 >= 10 && b % 80 <= 65) {
            for (int i = 0; i < n; ++i) {
              double t = (b * n + i) / (n * 100.0);
              double p = 2 * Math.PI * (141 * t + 1.12 * Math.sin(15 * t));
              double vowel = Math.sin(p) + 0.4 * Math.sin(2 * p) + 0.7 * Math.sin(3 * p)
                  + 0.51 * Math.sin(5 * p) + 0.11 * Math.sin(10 * p);
              input[i] = (float) (4000 * (1 + 0.9 * Math.sin(27 * t)) * vowel);
            }
          }
          if (pass == 0) {
            if (MicCleanupNative.process(input, n, b == 0, false) != flags) throw new AssertionError("array flags");
            expected[b] = input;
            for (float sample : input) {
              if (Math.abs(sample) > 1) {
                if (n == 480) audible48 = true;
                else audible16 = true;
              }
            }
          } else {
            direct.clear();
            direct.asFloatBuffer().put(input);
            if (MicCleanupNative.processDirect(direct, n, b == 0, false) != flags) throw new AssertionError("direct flags");
            direct.asFloatBuffer().get(input);
            if (!java.util.Arrays.equals(input, expected[b])) throw new AssertionError("cleanup mismatch " + b);
          }
        }
      }
      if (!audible48 || !audible16) throw new AssertionError("silent cleanup comparison");
      MicCleanupNative.startOver();
      for (int b = 0; b < 80; ++b) {
        final float[] input = new float[480];
        for (int i = 0; i < input.length; ++i) input[i] = (float) (16000 * Math.sin((b * 480 + i) * 0.1));
        if (b % 2 == 0) {
          MicCleanupNative.process(input, 480, b == 0, true);
        } else {
          direct.clear();
          direct.asFloatBuffer().put(input);
          MicCleanupNative.processDirect(direct, 480, false, true);
          direct.asFloatBuffer().get(input);
        }
        for (float sample : input) if (sample != 0) throw new AssertionError("join chime escaped");
      }
      // Turning suppression off should not mute an existing capture. A
      // new route still blocks a chime and hands back after 200+4 blocks.
      MicCleanupNative.setCleanup(0, 1, "");
      final int chainOnly = rust ? MicCleanupNative.CHAINED : 0;
      if (MicCleanupNative.process(silence, 480, false, false) != chainOnly) {
        throw new AssertionError("changing the strength started a guard");
      }
      MicCleanupNative.startOver();
      for (int b = 0; b < 206; ++b) {
        int result;
        java.util.Arrays.fill(silence, b < 25 ? 15000f : 0f);
        if ((b & 1) == 0) {
          direct.clear();
          direct.asFloatBuffer().put(silence);
          result = MicCleanupNative.processDirect(direct, 480, b == 0, b < 25);
          direct.asFloatBuffer().get(silence);
        } else {
          result = MicCleanupNative.process(silence, 480, false, b < 25);
        }
        final int guard = b < 204 ? MicCleanupNative.CLEANED : 0;
        if (result != (guard | chainOnly)) throw new AssertionError("temporary guard block " + b);
        for (float sample : silence) if (sample != 0) throw new AssertionError("temporary guard leaked chime");
      }
    }
    System.out.println(args[0] + ": OK, peak difference relative to full scale " + worst);
  }
}
