import 'dart:async' show unawaited;

import 'package:destinova/device_heat.dart';
import 'package:destinova/screen_playback.dart';
import 'package:destinova/screen_sound_room.dart';
import 'package:destinova/ui/snowfall.dart';
import 'package:destinova/ui/theme.dart';
import 'package:destinova/ui/window_active.dart';
import 'package:destinova/voice.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc;
import 'package:livekit_client/livekit_client.dart';

import 'screen_refreshes.dart';

class _Stream extends Fake implements rtc.MediaStream {}

class _Audio extends Fake implements rtc.MediaStreamTrack {
  int stops = 0;
  @override
  Future<void> stop() async => stops++;
}

// Use the pinned SDK's real start, stop and repeating stats timer.
class _Track extends Track {
  _Track(_Audio audio) : super(TrackType.AUDIO, TrackSource.microphone, _Stream(), audio);

  int reports = 0;
  @override
  Future<bool> monitorStats() async {
    reports++;
    return true;
  }
}

void main() {
  testWidgets('quiet voice checks stop when hidden, idle, warm or the server reports speech', (tester) async {
    final thermal = ValueNotifier(0);
    final heat = PhoneCallHeat(thermal)..start();
    final active = ValueNotifier(true);
    var reads = 0, cleared = 0;
    final levels = PhoneSpeakerLevels(heat, active, () => reads++, () => cleared++);
    levels.update(shown: false, serverSpeaking: false);
    expect(levels.running, isFalse);
    levels.update(shown: true, serverSpeaking: false);
    await tester.pump(const Duration(seconds: 3));
    expect(reads, 4);
    levels.update(shown: true, serverSpeaking: true);
    await tester.pump(const Duration(seconds: 3));
    expect(reads, 4);
    levels.update(shown: true, serverSpeaking: false);
    active.value = false;
    expect(levels.running, isFalse);
    await tester.pump(const Duration(seconds: 3));
    active.value = true;
    levels.update(shown: false, serverSpeaking: false);
    await tester.pump(const Duration(seconds: 3));
    expect([reads, cleared], [4, 3]);
    levels.update(shown: true, serverSpeaking: false);
    await tester.pump(const Duration(seconds: 19));
    expect(heat.idle, isTrue);
    expect(levels.running, isFalse);
    final before = reads;
    await tester.pump(const Duration(minutes: 5));
    expect(reads, before);
    heat.noteActivity();
    await tester.pump(const Duration(milliseconds: 750));
    expect(reads, before + 1);
    thermal.value = 1;
    expect(levels.running, isFalse);
    thermal.value = 0;
    await tester.pump(const Duration(seconds: 59));
    heat.noteActivity();
    expect(levels.running, isFalse);
    await tester.pump(const Duration(seconds: 1));
    expect(levels.running, isTrue);
    levels.dispose();
    heat.dispose();
    active.dispose();
    thermal.dispose();
    await tester.pump(const Duration(minutes: 1));
    expect(reads, before + 1);
  });

  const phones = TargetPlatformVariant({TargetPlatform.android, TargetPlatform.iOS});
  testWidgets('a phone left in a call stops decorative work until the next tap', (tester) async {
    watchWindowActive();
    const channel = MethodChannel('destinova/snow');
    final messenger = tester.binding.defaultBinaryMessenger;
    final updates = <Object>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      updates.add(call.arguments['quality'] ?? call.arguments['on']);
      return null;
    });
    final look = Appearance.instance;
    final old = (look.snow, look.snowAlone, look.snowQuality);
    look.snow = look.snowAlone = true;
    look.snowQuality = 'high';
    final decoration = SlowClock(const Duration(seconds: 1), displaySync: true);
    var frames = 0;
    void frame() => frames++;
    addTearDown(() {
      decoration.removeListener(frame);
      DeviceHeat.call.stop();
      messenger.setMockMethodCallHandler(channel, null);
      look.snow = old.$1;
      look.snowAlone = old.$2;
      look.snowQuality = old.$3;
    });
    DeviceHeat.call.start();
    decoration.addListener(frame);
    await tester.pumpWidget(
      const MediaQuery(
        data: MediaQueryData(),
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: SeasonalOverlay(child: SizedBox.expand()),
        ),
      ),
    );
    expect(updates, ['low']);
    await tester.pump(const Duration(seconds: 25));
    await tester.tapAt(const Offset(10, 10));
    await tester.pump(const Duration(seconds: 25));
    expect(DeviceHeat.call.idle, isFalse);
    await tester.pump(const Duration(seconds: 6));
    expect(DeviceHeat.call.idle, isTrue);
    expect(updates.last, false);
    final before = frames;
    expect(before, greaterThan(0));
    expect(await tester.refresh(const Duration(seconds: 5)), 0);
    await tester.pump(const Duration(minutes: 5));
    expect(frames, before);
    expect(tester.binding.transientCallbackCount, 0);
    await tester.tapAt(const Offset(10, 10));
    await tester.refresh(const Duration(seconds: 1));
    expect(frames, greaterThan(before));
    expect(updates.last, 'low');
    DeviceHeat.call.stop();
    await tester.pump(const Duration(seconds: 1));
    expect(updates.last, 'high');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 1));
    expect(DeviceHeat.call.idle, isFalse);
  }, variant: phones);

  for (final platform in [TargetPlatform.android, TargetPlatform.iOS, TargetPlatform.windows]) {
    test('$platform track monitoring policy preserves playback, including after restart', () {
      debugDefaultTargetPlatformOverride = platform;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      fakeAsync((clock) {
        final audio = _Audio();
        final track = _Track(audio);
        unawaited(track.start());
        clock.elapse(const Duration(seconds: 2));
        expect(track.reports, 1);
        syncTrackStats(track);
        clock.elapse(const Duration(seconds: 6));
        expect(track.reports, 1);
        expect(track.isActive, isTrue);
        expect(audio.stops, 0);

        unawaited(track.stop());
        clock.flushMicrotasks();
        // A remote subscription can be announced before the track starts.
        syncTrackStats(track);
        unawaited(track.start());
        clock.elapse(const Duration(seconds: 6));
        expect(track.reports, 1);
        expect(track.isActive, isTrue);
        expect(audio.stops, 1);
        unawaited(track.dispose());
        clock.flushMicrotasks();
        expect(audio.stops, 2);
        expect(clock.periodicTimerCount, 0);
      });
    });
  }

  testWidgets('a call starts at the current heat and recovers after a full cool minute', (tester) async {
    final sensor = ValueNotifier(2);
    final call = PhoneCallHeat(sensor);
    final levels = <int>[];
    call.addListener(() => levels.add(call.value));
    call.start();
    call.start();
    expect(call.warm, isTrue);
    sensor.value = 3;
    sensor.value = 0;
    await tester.pump(const Duration(seconds: 59));
    expect(call.value, 1);
    expect(sensor.value, 0);
    sensor.value = 1;
    await tester.pump(const Duration(minutes: 2));
    expect(call.warm, isTrue);
    sensor.value = 0;
    await tester.pump(const Duration(minutes: 1));
    expect(call.warm, isFalse);
    sensor.value = 1;
    sensor.value = 0;
    call.stop();
    expect(call.active, isFalse);
    sensor.value = 3;
    await tester.pump(const Duration(minutes: 2));
    expect(levels, [2, 3, 1, 0, 1, -1]);
    call.start();
    expect(call.value, 3);
    call.stop();
    call.dispose();
    sensor.dispose();
  });

  test('camera tiles request lighter layers before the device throttles', () {
    expect(phoneCameraQuality(0), VideoQuality.HIGH);
    expect(phoneCameraQuality(1), VideoQuality.MEDIUM);
    expect(phoneCameraQuality(2), VideoQuality.LOW);
    expect(phoneCameraQuality(3), VideoQuality.LOW);
    expect(phoneCameraQuality(0), VideoQuality.HIGH);
  });
}
