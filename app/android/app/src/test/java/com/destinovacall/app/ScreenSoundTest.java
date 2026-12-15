package com.destinovacall.app;

import android.media.AudioRecord;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;
import org.junit.Test;
import static org.junit.Assert.*;
import static org.mockito.Mockito.*;

public class ScreenSoundTest {
  @Test public void delayedReadCannotLoseItsRecorderOrClearTheNextShare() throws Exception {
    ScreenSound sound = new ScreenSound();
    AudioRecord first = mock(AudioRecord.class);
    AudioRecord next = mock(AudioRecord.class);
    CountDownLatch reading = new CountDownLatch(1);
    CountDownLatch unblockFirst = new CountDownLatch(1);
    CountDownLatch unblockNext = new CountDownLatch(1);
    when(first.read(any(short[].class), anyInt(), anyInt())).thenAnswer(call -> {
      reading.countDown();
      unblockFirst.await(5, TimeUnit.SECONDS);
      return -1;
    });
    when(next.read(any(short[].class), anyInt(), anyInt())).thenAnswer(call -> {
      unblockNext.await(5, TimeUnit.SECONDS);
      return -1;
    });
    try {
      sound.startReader(first);
      assertTrue(reading.await(2, TimeUnit.SECONDS));
      sound.stop();
      sound.stop();
      verify(first).stop();
      verify(first, never()).release();
      assertFalse(sound.active());

      sound.startReader(next);
      unblockFirst.countDown();
      verify(first, timeout(2000)).release();
      assertTrue(sound.active());
      verify(next, never()).release();
    } finally {
      unblockFirst.countDown();
      unblockNext.countDown();
      sound.stop();
    }
    verify(next, timeout(2000)).release();
    assertFalse(sound.active());
  }

  @Test public void failedStartReleasesRecorder() {
    ScreenSound sound = new ScreenSound();
    AudioRecord failed = mock(AudioRecord.class);
    doThrow(IllegalStateException.class).when(failed).startRecording();
    assertThrows(IllegalStateException.class, () -> sound.startReader(failed));
    sound.stop();
    verify(failed).release();
    assertFalse(sound.active());
  }

  @Test public void captureEndingWithoutStopReleasesRecorder() {
    ScreenSound sound = new ScreenSound();
    AudioRecord ended = mock(AudioRecord.class);
    when(ended.read(any(short[].class), anyInt(), anyInt())).thenReturn(AudioRecord.ERROR_DEAD_OBJECT);
    sound.startReader(ended);
    verify(ended, timeout(2000)).release();
    assertFalse(sound.active());
    sound.stop();
    verify(ended, never()).stop();
    verify(ended).release();
  }
}
