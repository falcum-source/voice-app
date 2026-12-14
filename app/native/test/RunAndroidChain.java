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
    if (MicCleanupNative.processDirect(ByteBuffer.allocate(1920), 480, false) != -1 ||
        MicCleanupNative.processDirect(direct.asReadOnlyBuffer(), 480, false) != -1 ||
        MicCleanupNative.processDirect(direct.position(1), 480, false) != -1 ||
        MicCleanupNative.processDirect(direct.position(4).limit(1920), 480, false) != -1) {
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
          flags = MicCleanupNative.processDirect(direct, n, b == 160);
          if ((flags >= 0) != nativeLoaded || direct.position() != 4 || direct.limit() != 4 + n * 4) {
            throw new AssertionError("direct buffer contract");
          }
          direct.asFloatBuffer().get(block, 0, n);
          direct.clear();
          if (direct.getInt(0) != 123 || direct.getInt(4 + n * 4) != 321) throw new AssertionError("overrun");
        }
        if (flags < 0) flags = MicCleanupNative.process(block, n, b == 160);
        if (flags != (rust ? MicCleanupNative.CHAINED : 0)) throw new AssertionError("chain flags " + flags);
        if (rust) reference.process(expected, n);
        for (int i = 0; i < n; i++) worst = Math.max(worst, Math.abs(block[i] - expected[i]) / 32768);
      }
    }
    if (!(worst < 1e-3f)) throw new AssertionError("output difference " + worst);
    MicCleanupNative.setCleanup(3, 1, "");
    MicCleanupNative.startOver();
    float[] silence = new float[480];
    int flags = MicCleanupNative.process(silence, 480, true);
    if (flags != (nativeLoaded ? MicCleanupNative.CLEANED : 0) + (rust ? MicCleanupNative.CHAINED : 0)) {
      throw new AssertionError("cleanup flags " + flags);
    }
    for (float sample : silence) if (sample != 0) throw new AssertionError("stale sound after reset");
    direct.clear();
    direct.asFloatBuffer().put(silence);
    if (MicCleanupNative.processDirect(direct, 480, true) != (nativeLoaded ? flags : -1)) {
      throw new AssertionError("direct cleanup flags");
    }
    if (MicCleanupNative.process(silence, 481, false) != 0) throw new AssertionError("short buffer");
    if (nativeLoaded) {
      MicCleanupNative.setCleanup(1, 1, "");
      final float[][] expected = new float[120][];
      boolean audible = false;
      for (int pass = 0; pass < 2; ++pass) {
        MicCleanupNative.startOver();
        for (int b = 0; b < expected.length; ++b) {
          final int n = b < 60 ? 480 : 160;
          final float[] input = new float[n];
          for (int i = 0; i < n; ++i) {
            input[i] = (float) (8000 * Math.sin((b * n + i) * 0.12) + 6000 * Math.sin((b * n + i) * 0.19));
          }
          if (pass == 0) {
            if (MicCleanupNative.process(input, n, b == 0) != flags) throw new AssertionError("array flags");
            expected[b] = input;
            for (float sample : input) if (Math.abs(sample) > 1) audible = true;
          } else {
            direct.clear();
            direct.asFloatBuffer().put(input);
            if (MicCleanupNative.processDirect(direct, n, b == 0) != flags) throw new AssertionError("direct flags");
            direct.asFloatBuffer().get(input);
            if (!java.util.Arrays.equals(input, expected[b])) throw new AssertionError("cleanup mismatch " + b);
          }
        }
      }
      if (!audible) throw new AssertionError("silent cleanup comparison");
    }
    System.out.println(args[0] + ": OK, peak difference relative to full scale " + worst);
  }
}
