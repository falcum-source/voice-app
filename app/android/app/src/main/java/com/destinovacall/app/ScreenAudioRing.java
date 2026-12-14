package com.destinovacall.app;

import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.ShortBuffer;

/** One capture session. A stalled reader resyncs at 9600 frames, well before this ring wraps. */
final class ScreenAudioRing {
  private static final int RATE = 48000;
  private static final int CAPACITY = 16384;
  private final ByteBuffer storage = ByteBuffer.allocateDirect(CAPACITY * 4).order(ByteOrder.nativeOrder());
  private final ShortBuffer stereo = storage.asShortBuffer();
  private long written;
  private double readAt;
  private boolean nativeMix = true;

  synchronized void write(short[] samples, int count) {
    // Capture supplies interleaved stereo in blocks of at most 480 frames.
    int frames = count / 2;
    int start = (int) written & (CAPACITY - 1);
    int first = Math.min(frames, CAPACITY - start);
    stereo.position(start * 2);
    stereo.put(samples, 0, first * 2);
    if (first < frames) {
      stereo.position(0);
      stereo.put(samples, first * 2, (frames - first) * 2);
    }
    written += frames;
  }

  private float mono(long frame) {
    int index = ((int) frame & (CAPACITY - 1)) * 2;
    return (stereo.get(index) + stereo.get(index + 1)) * 0.5f;
  }

  synchronized void mixInto(float[] block, int frames, int rate) {
    if (readAt > written || written - readAt > RATE / 5) readAt = Math.max(0, written - RATE / 20);
    if ((long) readAt + 1 >= written) return;
    if (nativeMix) {
      double next = MicCleanupNative.mixScreen(storage, written, readAt, block, frames, rate);
      if (next >= 0) {
        readAt = next;
        return;
      }
      nativeMix = false;
    }
    final double step = (double) RATE / rate;
    for (int i = 0; i < frames; i++) {
      final long at = (long) readAt;
      if (at + 1 >= written) break;
      final float f = (float) (readAt - at);
      final float a = mono(at);
      final float value = f == 0 ? a : a + (mono(at + 1) - a) * f;
      block[i] = Math.max(-32768f, Math.min(32767f, block[i] + value * 0.6f));
      readAt += step;
    }
  }
}
