package com.destinovacall.app;

import android.Manifest;
import android.annotation.SuppressLint;
import android.content.Context;
import android.content.pm.PackageManager;
import android.media.AudioAttributes;
import android.media.AudioFormat;
import android.media.AudioPlaybackCaptureConfiguration;
import android.media.AudioRecord;
import android.media.projection.MediaProjection;
import android.os.Build;
import android.os.Process;
import android.util.Log;
import androidx.annotation.RequiresApi;
import com.cloudwebrtc.webrtc.FlutterWebRTCPlugin;
import java.lang.reflect.Field;
import java.util.Map;

/**
 * The sound of a shared screen (Android 10 and newer): what other apps play (games, videos, music), recorded with
 * Android's playback capture on the screen share's own MediaProjection, and mixed into the microphone's stream by
 * {@link MicChainPlugin} (a phone's voice engine sends one recorded stream, so it can't go out as a second one).
 * This app's own sound (the call's voices) is left out, so it doesn't go back to the others. Apps that don't allow
 * being recorded stay silent.
 */
final class ScreenSound {
  private static final String TAG = "ScreenSound";
  private static final int RATE = 48000;
  /** Shared screen sound is turned down a little under the voice. */
  private static final float GAIN = 0.6f;

  private final Object lock = new Object();
  private final float[] ring = new float[RATE]; // 1 s, mono, 16-bit values held as floats (as the voice engine's)
  private long written;
  private double readAt;
  private AudioRecord record;
  private Thread thread;
  private volatile boolean running;

  /** Starts recording the shared screen's sound; false where it can't (older Android, no projection, no permission). */
  boolean start(Context context) {
    stop();
    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return false;
    return startRecording(context);
  }

  @SuppressLint("MissingPermission") // checked just below
  @RequiresApi(Build.VERSION_CODES.Q)
  private boolean startRecording(Context context) {
    if (context.checkSelfPermission(Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED) return false;
    final MediaProjection projection = projection();
    if (projection == null) return false;
    try {
      final AudioPlaybackCaptureConfiguration config = new AudioPlaybackCaptureConfiguration.Builder(projection)
          .addMatchingUsage(AudioAttributes.USAGE_MEDIA)
          .addMatchingUsage(AudioAttributes.USAGE_GAME)
          .addMatchingUsage(AudioAttributes.USAGE_UNKNOWN)
          .excludeUid(Process.myUid())
          .build();
      final AudioFormat format = new AudioFormat.Builder()
          .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
          .setSampleRate(RATE)
          .setChannelMask(AudioFormat.CHANNEL_IN_STEREO)
          .build();
      final int min = AudioRecord.getMinBufferSize(RATE, AudioFormat.CHANNEL_IN_STEREO, AudioFormat.ENCODING_PCM_16BIT);
      final AudioRecord made = new AudioRecord.Builder()
          .setAudioFormat(format)
          .setBufferSizeInBytes(Math.max(min, RATE / 10 * 4) * 2)
          .setAudioPlaybackCaptureConfig(config)
          .build();
      if (made.getState() != AudioRecord.STATE_INITIALIZED) {
        made.release();
        return false;
      }
      made.startRecording();
      synchronized (lock) {
        written = 0;
        readAt = 0;
      }
      record = made;
      running = true;
      thread = new Thread(this::readLoop, "ScreenSound");
      thread.setPriority(Thread.MAX_PRIORITY);
      thread.start();
      return true;
    } catch (Exception e) {
      Log.w(TAG, "Couldn't record the screen's sound", e);
      stop();
      return false;
    }
  }

  void stop() {
    running = false;
    final Thread t = thread;
    thread = null;
    if (t != null) {
      try {
        t.join(500);
      } catch (InterruptedException ignored) {
        Thread.currentThread().interrupt();
      }
    }
    final AudioRecord r = record;
    record = null;
    if (r != null) {
      try {
        r.stop();
      } catch (Exception ignored) {
      }
      r.release();
    }
    synchronized (lock) {
      written = 0;
      readAt = 0;
    }
  }

  private void readLoop() {
    final short[] buffer = new short[RATE / 100 * 2]; // 10 ms, stereo
    while (running) {
      final AudioRecord r = record;
      if (r == null) break;
      final int n = r.read(buffer, 0, buffer.length);
      if (n <= 0) {
        if (n < 0) break;
        continue;
      }
      synchronized (lock) {
        for (int i = 0; i + 1 < n; i += 2) {
          ring[(int) (written % ring.length)] = (buffer[i] + buffer[i + 1]) * 0.5f;
          written++;
        }
      }
    }
  }

  /** Adds the next 10 ms of the screen's sound (at the voice engine's [rate]) to [block]. */
  void mixInto(float[] block, int frames, int rate) {
    if (!running) return;
    synchronized (lock) {
      // Kept about 50 ms behind what's recorded: enough to never run dry, little enough not to lag the picture.
      if (readAt > written || written - readAt > RATE / 5) readAt = Math.max(0, written - RATE / 20);
      final double step = (double) RATE / rate;
      for (int i = 0; i < frames; i++) {
        final long at = (long) readAt;
        if (at + 1 >= written) break; // nothing more yet: the rest stays as it is
        final float f = (float) (readAt - at);
        final float a = ring[(int) (at % ring.length)];
        final float b = ring[(int) ((at + 1) % ring.length)];
        final float v = block[i] + (a + (b - a) * f) * GAIN;
        block[i] = Math.max(-32768f, Math.min(32767f, v));
        readAt += step;
      }
    }
  }

  /**
   * The screen share's MediaProjection, from flutter_webrtc (which keeps it to itself; its classes are kept whole in
   * release builds by its ProGuard rules). Android 14 and newer allow one projection per "Start recording?" yes, so
   * the sound has to use the same one as the picture.
   */
  private static MediaProjection projection() {
    try {
      final Object handler = field(FlutterWebRTCPlugin.sharedSingleton, "methodCallHandler");
      final Object media = field(handler, "getUserMediaImpl");
      final Object capturers = field(media, "mVideoCapturers");
      if (!(capturers instanceof Map)) return null;
      for (Object info : ((Map<?, ?>) capturers).values()) {
        final Object capturer = field(info, "capturer");
        final Object projection = capturer == null ? null : field(capturer, "mediaProjection");
        if (projection instanceof MediaProjection) return (MediaProjection) projection;
      }
    } catch (Exception e) {
      Log.w(TAG, "Couldn't find the screen share", e);
    }
    return null;
  }

  private static Object field(Object owner, String name) throws IllegalAccessException {
    if (owner == null) return null;
    for (Class<?> c = owner.getClass(); c != null; c = c.getSuperclass()) {
      try {
        final Field f = c.getDeclaredField(name);
        f.setAccessible(true);
        return f.get(owner);
      } catch (NoSuchFieldException ignored) {
      }
    }
    return null;
  }
}
