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
  private volatile ScreenAudioRing active;
  private AudioRecord record;

  /** Starts recording the shared screen's sound; false where it can't (older Android, no projection, no permission). */
  synchronized boolean start(Context context) {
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
      startReader(made);
      return true;
    } catch (Exception e) {
      Log.w(TAG, "Couldn't record the screen's sound", e);
      return false;
    }
  }

  synchronized void startReader(AudioRecord made) {
    record = made;
    try {
      made.startRecording();
      final ScreenAudioRing session = new ScreenAudioRing();
      active = session;
      final Thread thread = new Thread(() -> readLoop(made, session), "ScreenSound");
      thread.setPriority(Thread.MAX_PRIORITY);
      thread.start();
    } catch (RuntimeException e) {
      // The reader never started, so it cannot release the recorder for us.
      finish(made);
      throw e;
    }
  }

  synchronized void stop() {
    active = null;
    final AudioRecord r = record;
    record = null;
    if (r != null) {
      try {
        r.stop(); // Ask read() to return. Only the reader can tell when it is safe to release.
      } catch (Exception ignored) {
      }
    }
  }

  private void finish(AudioRecord source) {
    synchronized (this) {
      // A previous share can finish after the next one has started.
      if (record == source) {
        active = null;
        record = null;
      }
    }
    source.release();
  }

  private void readLoop(AudioRecord source, ScreenAudioRing session) {
    try {
      final short[] buffer = new short[RATE / 100 * 2];
      while (active == session) {
        final int n = source.read(buffer, 0, buffer.length);
        if (n < 0) break;
        if (n > 0) session.write(buffer, n);
      }
    } catch (IllegalStateException e) {
      Log.w(TAG, "Screen audio capture ended", e);
    } finally {
      finish(source);
    }
  }

  boolean active() { return active != null; }

  void mixInto(float[] block, int frames, int rate) {
    final ScreenAudioRing session = active;
    if (session != null) session.mixInto(block, frames, rate);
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
