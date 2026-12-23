import 'dart:ui' show FrameTiming;

import 'package:destinova/app_usage.dart';
import 'package:destinova/device_heat.dart';
import 'package:destinova/frame_pace.dart';
import 'package:destinova/perf_context.dart';
import 'package:destinova/performance.dart';
import 'package:destinova/voice.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

VoiceController _voice(WidgetTester tester) {
  for (final name in [
    'FlutterWebRTC.Method',
    'FlutterWebRTC.Event',
    'destinova/audioRoutes',
    'destinova/desktop',
  ]) {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      MethodChannel(name),
      (call) async => call.method == 'getSources'
          ? <String, Object>{'sources': <Object>[]}
          : null,
    );
  }
  SharedPreferences.setMockInitialValues({});
  return VoiceController();
}

void main() {
  testWidgets(
    'a report keeps one recording and distinguishes absent, paused and undecoded video',
    (tester) async {
      final voice = _voice(tester);
      final recorder = PerformanceRecorder.instance;
      addTearDown(recorder.clear);
      final start = DateTime(2026, 1, 1);
      recorder.events.add((start, 'First recording'));
      recorder.samples.addAll([
        PerfSample(
          time: start,
          usage: const AppUsage(
            cores: 4,
            cpu: 5,
            gpu: [GpuUse('GPU', '3D', 25)],
          ),
          detail: const UsageDetail(memoryParts: [('Java', 10)]),
          sent: const [
            SentCopy(rid: 'f', sending: false, fps: 90, encoder: 'OpenH264'),
          ],
          watched: const [
            WatchedStream(name: 'A', arriving: false, why: 'waiting'),
            WatchedStream(
              name: 'B',
              fps: 30,
              framesDecoded: 0,
              dropped: 2,
              decoder: 'FFmpeg',
            ),
          ],
        ),
        PerfSample(
          time: start.add(const Duration(seconds: 2)),
          sent: const [
            SentCopy(rid: 'f', sending: true, fps: 60, encoder: 'WMF_H264'),
          ],
          watched: const [
            WatchedStream(
              name: 'B',
              fps: 60,
              width: 800,
              height: 600,
              dropped: 3,
              decodeMs: 2,
              decoder: 'WMF_H264',
            ),
            WatchedStream(name: 'A', arriving: false, why: 'offline'),
          ],
        ),
        PerfSample(
          time: start.add(const Duration(seconds: 4)),
          watched: const [
            WatchedStream(name: 'B', arriving: false, dropped: 99),
          ],
        ),
      ]);
      final text = await tester.runAsync(() async {
        final result = recorder.report(voice);
        recorder.samples.clear();
        recorder.events
          ..clear()
          ..add((start, 'Next recording'));
        return result;
      });
      expect(text, contains('First recording'));
      expect(text, isNot(contains('Next recording')));
      expect(text, contains('3 readings, one every 2 s'));
      expect(
        text,
        contains('Watching A: no video arrived in any reading (offline)'),
      );
      expect(
        text,
        contains(
          'Watching B: 800x600, 45 fps average, 2.0 ms per frame to decode',
        ),
      );
      expect(
        text,
        contains(
          '5 frames dropped, 0 freezes, nothing decoded in 1 of 2 readings, no video arriving in 1 readings',
        ),
      );
      // Android's reports say what's measured another way than in the ones from before.
      expect(text, contains('(without reading what the memory is made of; older reports count that too, every 2 s)'));
      expect(
        text,
        contains(
          'Memory made of (average of 1 readings, taken when the memory changed and every 30 s; every 2 s in older'
          ' reports): Java 10 MB',
        ),
      );
      expect(text, contains('60 fps average, encoded on graphics card'));
      expect(
        text,
        contains(
          '  Sending: OpenH264\n  Sending: WMF_H264\n  Watching: FFmpeg\n  Watching: WMF_H264',
        ),
      );
      await tester.pump(const Duration(seconds: 1));
    },
  );

  testWidgets('a report says how smoothly things moved and what stood still the longest', (tester) async {
    final voice = _voice(tester);
    final recorder = PerformanceRecorder.instance;
    final pace = PerfContextCollector.instance.pace;
    addTearDown(() {
      recorder.clear();
      pace.reset();
    });
    final start = DateTime(2026, 1, 1, 14, 3, 22);
    // A page that took 45 ms to build: the next picture came 50 ms after the one before.
    var at = 0;
    for (final (number, gap, app) in [(1, 0, 45), (2, 50, 1), (3, 8, 1)]) {
      at += gap * 1000;
      pace
        ..note(number, goesOn: true, at: start, what: 'opening ProfileView (page)')
        ..add(
          FrameTiming(
            vsyncStart: at,
            buildStart: at + 200,
            buildFinish: at + 200 + app * 1000,
            rasterStart: at + 200 + app * 1000,
            rasterFinish: at + 200 + app * 1000 + 3000,
            rasterFinishWallTime: 0,
            frameNumber: number,
          ),
        );
    }
    PerfContext context(Smoothness? smoothness, double? wait) => PerfContext(
      frameMs: 6,
      worstFrameMs: 48,
      buildMs: 2,
      rasterMs: 3,
      slowFrames: 1,
      smoothness: smoothness,
      longestWaitMs: wait,
      elements: 100,
      walkMs: smoothness == null ? 2 : null,
    );
    recorder.samples.addAll([
      PerfSample(time: start, context: context(pace.take(says: 120), 12)),
      PerfSample(
        time: start,
        context: context(const Smoothness(hz: 60, movedMs: 942, missed: 0, stoodMs: 0, longestMs: 17), .2),
      ),
      PerfSample(time: start, context: context(null, null)),
    ]);
    final text = await tester.runAsync(() => recorder.report(voice));
    expect(text, contains('worst 48 ms; 3 frames missed the screen\'s refresh\n'), reason: 'as in older reports');
    expect(
      text,
      contains(
        '  While something moved (1.0 s): new pictures at 60 to 120 Hz, 5 missed, the longest wait for one 50 ms;'
        ' it stood still 42 ms of each second\n'
        '  Longest a frame waited before the app could start on it (busy with something else, or still drawing):'
        ' 12.0 ms\n',
      ),
    );
    expect(
      text,
      contains(
        '  14:03:22 50 ms, 5 missed, opening ProfileView (page): waited 0, app 1, drawing 3 ms;'
        ' the frame before: waited 0, app 45, drawing 3 ms\n',
      ),
    );
    expect(
      text,
      contains(', worst 48, 1 slow | moved 0.1 s at 120 Hz, 5 missed, longest 50 ms, stood still 718 ms/s | waited 12 ms'),
    );
    expect(text, contains(', worst 48, 1 slow | moved 0.9 s at 60 Hz\n'));
    expect(text, contains(', worst 48, 1 slow\n'));
    expect(text, contains('(looking through them for this report: 2.0 ms a reading)'));
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('an iPhone\'s report says how busy its main thread was, and what holds the screen back', (tester) async {
    final voice = _voice(tester);
    final recorder = PerformanceRecorder.instance;
    addTearDown(recorder.clear);
    final start = DateTime(2026, 1, 1);
    PerfSample sample(MainThread? main) =>
        PerfSample(time: start, usage: AppUsage(cores: 6, cpu: 5, memoryMb: 300, heat: 1, main: main));
    recorder.samples.addAll([
      sample(const MainThread(times: 3, longestMs: 58.2, maxHz: 120)),
      sample(const MainThread(times: 0, longestMs: 0, maxHz: 120, lowPower: true)),
    ]);
    final text = await tester.runAsync(() => recorder.report(voice));
    expect(
      text,
      contains(
        '  Device heat: hottest warm; 0% of readings hot or hotter (the app does less then)\n'
        '  Screen: can show up to 120 Hz; Low Power Mode on in 1 of 2 readings (which holds it at 60)\n'
        '  Main thread (frames, touches, keyboard and what iOS does for the app) busy for more than 8 ms at a stretch:'
        ' 3 times, longest 58 ms\n',
      ),
    );
    expect(text, contains(' | 300 MB | main thread busy 3x, longest 58 ms\n'));
    expect(text, contains(' | 300 MB\n'));

    recorder.samples
      ..clear()
      ..add(sample(null));
    expect(await tester.runAsync(() => recorder.report(voice)), isNot(contains('Main thread')));
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('the iPhone is only asked to watch its main thread while a report records', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    final asked = <Object?>[];
    Map<String, Object?> answer = {'cpuSeconds': 1.5, 'thermal': 0, 'memoryMb': 300.0};
    const channel = MethodChannel('destinova/device');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      asked.add(call.arguments);
      return answer;
    });
    expect((await DeviceHeat.usage())!.main, isNull);
    expect((await DeviceHeat.usage(recording: true))!.main, isNull, reason: 'an answer without it');
    answer = {...answer, 'busyTimes': 2, 'busyLongestMs': 21.5, 'maxHz': 120, 'lowPower': true};
    final got = (await DeviceHeat.usage(recording: true))!;
    expect((got.cpuSeconds, got.memoryMb, got.thermal), (1.5, 300.0, 0));
    expect((got.main!.times, got.main!.longestMs, got.main!.maxHz, got.main!.lowPower), (2, 21.5, 120, true));
    expect(asked, [
      null,
      {'recording': true},
      {'recording': true},
    ]);
    debugDefaultTargetPlatformOverride = null;
  });
}
