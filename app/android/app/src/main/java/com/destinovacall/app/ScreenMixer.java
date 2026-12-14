package com.destinovacall.app;

import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.FloatBuffer;

/** One second of captured sound. ScreenSound owns the lock and capture lifecycle. */
final class ScreenMixer {
  static final int RATE = 48000;
  private final FloatBuffer ring;
  private final boolean rust;
  private long written;
  private double readAt;

  static boolean supported() {
    try {
      System.loadLibrary("destinova_mic");
      return available();
    } catch (UnsatisfiedLinkError missing) {
      return false;
    }
  }

  ScreenMixer(boolean rust) {
    this.rust = rust;
    ring = rust ? ByteBuffer.allocateDirect(RATE * 4).order(ByteOrder.nativeOrder()).asFloatBuffer()
                : FloatBuffer.allocate(RATE);
  }

  void reset() {
    written = 0;
    readAt = 0;
  }

  void push(short[] buffer, int n) {
    if (rust && pushNative(ring, written, buffer, n)) {
      written += n / 2;
      return;
    }
    for (int i = 0; i + 1 < n; i += 2) {
      ring.put((int) (written % RATE), (buffer[i] + buffer[i + 1]) * 0.5f);
      written++;
    }
  }

  void mixInto(float[] block, int frames, int rate) {
    // Restore a 50 ms lead after a gap. Keep the fractional cursor between blocks.
    if (readAt > written || written - readAt > RATE / 5) readAt = Math.max(0, written - RATE / 20);
    if (rust) {
      double next = mixNative(ring, written, readAt, block, frames, rate);
      if (next >= 0) {
        readAt = next;
        return;
      }
    }
    final double step = (double) RATE / rate;
    for (int i = 0; i < frames; i++) {
      final long at = (long) readAt;
      if (at + 1 >= written) break;
      final float f = (float) (readAt - at);
      final float a = ring.get((int) (at % RATE));
      final float b = ring.get((int) ((at + 1) % RATE));
      final float v = block[i] + (a + (b - a) * f) * 0.6f;
      block[i] = Math.max(-32768f, Math.min(32767f, v));
      readAt += step;
    }
  }

  // Twitch/YouTube broadcasts keep both phone channels and add a mono mic.
  static byte[] broadcast(float[] phone, float[] voice, boolean useRust) {
    final byte[] bytes = new byte[phone.length * 2];
    if (useRust && broadcastNative(phone, voice, bytes)) return bytes;
    for (int i = 0; i < phone.length; i++) {
      int sample = (int) Math.max(-32768f, Math.min(32767f, phone[i] + voice[i / 2]));
      bytes[2 * i] = (byte) sample;
      bytes[2 * i + 1] = (byte) (sample >> 8);
    }
    return bytes;
  }

  private static native boolean broadcastNative(float[] phone, float[] voice, byte[] output);
  private static native boolean available();
  private static native boolean pushNative(FloatBuffer ring, long written, short[] samples, int n);
  private static native double mixNative(FloatBuffer ring, long written, double at, float[] block, int n, int rate);
}
