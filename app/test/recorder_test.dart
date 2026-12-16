import 'dart:io';

import 'package:destinova/api.dart';
import 'package:destinova/main.dart';
import 'package:destinova/recorder.dart';
import 'package:destinova/state.dart';
import 'package:destinova/ui/recorder_screen.dart';
import 'package:destinova/ui/theme.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('opening settings never downloads the recorder or enables the shortcut', (tester) async {
    final root = Directory.systemTemp.createTempSync('recorder-test-');
    addTearDown(() => root.deleteSync(recursive: true));
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => root.path,
    );
    for (final name in ['FlutterWebRTC.Method', 'FlutterWebRTC.Event', 'destinova/audioRoutes', 'destinova/desktop']) {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        MethodChannel(name),
        (call) async => call.method == 'getSources' ? <String, Object>{'sources': <Object>[]} : null,
      );
    }
    SharedPreferences.setMockInitialValues({'alerts.notifications': false});
    final state = AppState(await SharedPreferences.getInstance(), Api('https://example.test'));
    await tester.pump(const Duration(seconds: 1));
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(450, 640);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      AppScope(
        state: state,
        child: MaterialApp(theme: buildTheme(), home: const RecorderScreen()),
      ),
    );
    final r = Recorder.instance;
    for (int i = 0; i < 50 && r.busy; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pump();
    }
    expect(r.busy, isFalse);
    await tester.pumpAndSettle();
    expect(r.error, isNull);
    expect(r.installed, isFalse);
    expect(r.running, isFalse);
    expect(root.listSync(), isEmpty);
    expect(find.text('Download recorder'), findsOneWidget);
    expect(find.text('Enable shortcut'), findsNothing);
    expect(r.audio, RecordAudio.silent);
    expect(r.window, isTrue);
    await tester.pumpWidget(const SizedBox());
    // Reopening an enabled recorder shows the settings without changing
    // them or starting a second recorder.
    r.installed = r.running = true;
    addTearDown(() => r.installed = r.running = false);
    await tester.pumpWidget(
      AppScope(
        state: state,
        child: MaterialApp(
          theme: buildTheme(),
          home: const MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(1.6)),
            child: RecorderScreen(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('No sound'), findsWidgets);
    expect(find.text('Enable shortcut'), findsNothing);
    expect(find.text('Remove recorder'), findsNothing);
    expect(find.text('Active window'), findsWidgets);
    await tester.drag(find.byType(ListView), const Offset(0, -600));
    await tester.pumpAndSettle();
    expect(find.text('Recorder enabled'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    state.dispose();
  });

  test('only the chosen capture shortcut and playback scope are enabled', () {
    for (final window in [true, false]) {
      for (final audio in RecordAudio.values) {
        for (final quality in RecordQuality.values) {
          String config() => recordingConfig(window: window, audio: audio, quality: quality);
          if (!window && audio == RecordAudio.app) {
            expect(config, throwsArgumentError);
            continue;
          }
          final lines = config().split('\r\n');
          expect(lines, contains(window ? 'ShortcutWindow=100663416' : 'ShortcutWindow=0'));
          expect(lines, contains(window ? 'ShortcutMonitor=0' : 'ShortcutMonitor=100663416'));
          expect(lines, contains('ShortcutRect=0'));
          expect(lines, contains(audio == RecordAudio.silent ? 'CaptureAudio=0' : 'CaptureAudio=1'));
          expect(lines, contains(audio == RecordAudio.app ? 'ApplicationLocalAudio=1' : 'ApplicationLocalAudio=0'));
          expect(lines, contains('VideoMaxFramerate=${quality.fps}'));
          expect(lines, contains('VideoMaxHeight=${quality.height}'));
        }
      }
    }
  });

  test('software fallback retains quality and the chosen output folder', () {
    final config = recordingConfig(
      window: true,
      audio: RecordAudio.app,
      quality: RecordQuality.light,
      hardware: false,
      folder: r'C:\Videos\遊戲',
    );
    expect(config, contains('HardwareEncoder=0'));
    expect(config, contains('VideoMaxFramerate=30'));
    expect(config, contains(r'OutputFolder=C:\Videos\遊戲'));
  });

  test('app-only sound is never offered for unknown or pre-Windows 11 builds', () {
    expect(supportsWindowAudio('Windows 10 Pro 10.0 (Build 19045)'), isFalse);
    expect(supportsWindowAudio('unknown version'), isFalse);
    expect(supportsWindowAudio('Windows 11 Pro 10.0 (Build 22631)'), isTrue);
  });

  test('a folder cannot inject recording preferences', () {
    expect(
      () => recordingConfig(
        window: true,
        audio: RecordAudio.silent,
        quality: RecordQuality.light,
        folder: 'clips\r\nCaptureAudio=1',
      ),
      throwsFormatException,
    );
  });

  test('rejects truncated or changed packages', () {
    expect(verifiedRecorder([]), isFalse);
    expect(verifiedRecorder(List.filled(67072, 0)), isFalse);
  });

  final download = Platform.environment['WCAP_TEST_EXE'];
  if (download != null) {
    test('download matches the pinned recorder', () {
      expect(verifiedRecorder(File(download).readAsBytesSync()), isTrue);
    });
  }
}
