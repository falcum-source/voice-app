import 'package:destinova/app_usage.dart';
import 'package:destinova/performance.dart';
import 'package:destinova/voice.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets(
    'a report keeps one recording and distinguishes absent, paused and undecoded video',
    (tester) async {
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
      final voice = VoiceController();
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
}
