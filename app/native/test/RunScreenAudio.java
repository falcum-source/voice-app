package com.destinovacall.app;

import java.util.Random;
import java.util.Arrays;
import java.lang.reflect.Field;

public final class RunScreenAudio {
  // Original one-second mono ring, including its read-ahead and resync rules.
  private static final class Reference {
    final float[] ring = new float[48000];
    long written;
    double readAt;
    void write(short[] input, int n) {
      for (int i = 0; i + 1 < n; i += 2) {
        ring[(int)(written++ % ring.length)] = (input[i] + input[i+1]) * 0.5f;
      }
    }
    void mixInto(float[] block, int frames, int rate) {
      if (readAt > written || written - readAt > 9600) readAt = Math.max(0, written - 2400);
      final double step = 48000.0 / rate;
      for (int i = 0; i < frames; i++) {
        long at = (long)readAt;
        if (at + 1 >= written) break;
        float f = (float)(readAt - at);
        float a = ring[(int)(at % ring.length)], b = ring[(int)((at + 1) % ring.length)];
        float v = block[i] + (a + (b - a) * f) * 0.6f;
        block[i] = Math.max(-32768f, Math.min(32767f, v));
        readAt += step;
      }
    }
  }

  private static void checkStream(String mode) {
    Random random = new Random(211);
    short[] stereo = new short[960];
    float[] voice = new float[480];
    byte[] pcm = new byte[1920];
    if (MicCleanupNative.mixStream(stereo, voice, new byte[1919]) ||
        MicCleanupNative.mixStream(new short[959], voice, pcm) ||
        MicCleanupNative.mixStream(stereo, new float[479], pcm)) {
      throw new AssertionError("invalid stream size accepted");
    }
    for (int j = 0; j < 1000; j++) {
      for (int i = 0; i < stereo.length; i++) stereo[i] = (short)random.nextInt();
      for (int i = 0; i < voice.length; i++) voice[i] = random.nextFloat() * 80000f - 40000f;
      voice[0] = Float.NaN;
      voice[1] = Float.NEGATIVE_INFINITY;
      voice[2] = Float.POSITIVE_INFINITY;
      if (j % 7 == 0) Arrays.fill(stereo, (short)0);
      if (j % 11 == 0) Arrays.fill(voice, 0f);
      boolean mixed = MicCleanupNative.mixStream(stereo, voice, pcm);
      if (mixed != mode.equals("rust")) throw new AssertionError("wrong stream mixer");
      if (!mixed) return;
      for (int i = 0; i < stereo.length; i++) {
        int value = (int)Math.max(-32768f, Math.min(32767f, stereo[i] + voice[i / 2]));
        if (pcm[2*i] != (byte)value || pcm[2*i+1] != (byte)(value >> 8)) {
          throw new AssertionError("stream block " + j + " sample " + i);
        }
      }
    }
    System.out.println("960000 exact stereo stream samples");
  }

  public static void main(String[] args) throws Exception {
    checkStream(args[0]);
    Random random = new Random(17);
    short[] input = new short[960];
    ScreenAudioRing actual = new ScreenAudioRing();
    Reference reference = new Reference();
    float[] a = new float[960], b = new float[960];
    int total = 0;
    for (int rate : new int[]{48000, 44100, 16000, 32000, 8000, 96000, 48000}) {
      for (int j = 0; j < 420; j++) {
        for (int i = 0; i < input.length; i++) input[i] = (short)random.nextInt();
        int n = j % 13 == 0 ? 101 : input.length;
        actual.write(input, n);
        reference.write(input, n);
        if (j % 150 < 45) continue;
        for (int i = 0; i < a.length; i++) a[i] = b[i] = (short)random.nextInt();
        reference.mixInto(a, rate/100, rate);
        actual.mixInto(b, rate/100, rate);
        if (!Arrays.equals(a,b)) throw new AssertionError("rate " + rate + " block " + j);
        total += rate/100;
      }
    }
    Field mode = ScreenAudioRing.class.getDeclaredField("nativeMix");
    mode.setAccessible(true);
    if (mode.getBoolean(actual) != args[0].equals("rust")) throw new AssertionError("wrong mixer");
    System.out.println(args[0] + ": " + total + " exact screen audio samples");
    if (args.length > 1) {
      for (int rate : new int[]{48000, 44100, 16000}) {
        for (int trial = 0; trial < 5; trial++) {
          long start = System.nanoTime();
          for (int j = 0; j < 12000; j++) {
            reference.write(input, 960);
            reference.mixInto(a, rate/100, rate);
          }
          long mid = System.nanoTime();
          for (int j = 0; j < 12000; j++) {
            actual.write(input, 960);
            actual.mixInto(b, rate/100, rate);
          }
          long end = System.nanoTime();
          if (!Arrays.equals(a,b)) throw new AssertionError("bench mismatch");
          System.out.printf("%d Hz old %.2f ms new %.2f ms%n",rate,(mid-start)/1e6,(end-mid)/1e6);
        }
      }
    }
  }
}
