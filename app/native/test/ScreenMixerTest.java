package com.destinovacall.app;

import java.util.Arrays;
import java.util.Random;

public final class ScreenMixerTest {
  public static void main(String[] args) {
    boolean nativeBuild = Boolean.parseBoolean(args[0]);
    if (ScreenMixer.supported() != nativeBuild) throw new AssertionError("Wrong mixer loaded");
    ScreenMixer actual = new ScreenMixer(nativeBuild);
    ScreenMixer reference = new ScreenMixer(false);
    Random random = new Random(12);
    float[] phone = new float[960], voice = new float[480];
    for (int i = 0; i < phone.length; i++) phone[i] = (short) random.nextInt();
    for (int i = 0; i < voice.length; i++) voice[i] = (short) random.nextInt() + 0.75f;
    for (int pass = 0; pass < 2; pass++) {
      if (pass == 1) Arrays.fill(voice, 0);
      byte[] pcm = ScreenMixer.broadcast(phone, voice, nativeBuild);
      for (int i = 0; i < phone.length; i++) {
        int want = (int) Math.max(-32768f, Math.min(32767f, phone[i] + voice[i / 2]));
        int got = (pcm[i * 2] & 255) | (pcm[i * 2 + 1] << 8);
        if (got != want) throw new AssertionError("Wrong broadcast sample " + i);
      }
    }
    short[] stereo = new short[960];
    for (int rate : new int[]{8000, 16000, 44100, 48000, 96000}) {
      float[] a = new float[rate / 100];
      float[] b = a.clone();
      for (int i = 0; i < 550; i++) {
        if (i == 335) {
          reference.reset();
          actual.reset();
        }
        // Underrun, lag recovery, odd short reads, clipping and ring wrap.
        if (i % 23 != 0) {
          for (int j = 0; j < stereo.length; j++) stereo[j] = (short) random.nextInt();
          int n = i % 31 == 0 ? 477 : stereo.length;
          reference.push(stereo, n);
          actual.push(stereo, n);
        }
        if (i >= 200 && i < 233) continue;
        for (int j = 0; j < a.length; j++) a[j] = b[j] = (short) random.nextInt();
        reference.mixInto(a, a.length, rate);
        actual.mixInto(b, b.length, rate);
        if (!Arrays.equals(a, b)) throw new AssertionError("Mismatch at " + rate + " Hz, block " + i);
      }
    }
    System.out.println("Screen audio matches at five rates (Rust enabled: " + nativeBuild + ")");
  }
}
