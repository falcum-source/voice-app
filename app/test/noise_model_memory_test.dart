// DeepFilterNet's model for the microphone clean-up is only in memory during a call: tens of megabytes. Leaving gives it
// back, switching rooms keeps it, and choosing it in Settings without a call only fetches it.
import 'package:destinova/noise_models_io.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_call.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const paths = MethodChannel('plugins.flutter.io/path_provider');
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  // How often the app looked for (or went to fetch) a model. There's no folder for it here, so nothing is downloaded.
  var looked = 0;

  setUp(() {
    looked = 0;
    messenger.setMockMethodCallHandler(paths, (_) async {
      looked++;
      throw PlatformException(code: 'none');
    });
  });
  tearDown(() {
    testAndroidNoiseModels = null;
    messenger.setMockMethodCallHandler(paths, null);
  });

  // The engines sent, and when the model was let go of.
  List<Object> sent(FakeCall call) => [
    for (final c in call.mic)
      if (c.method == 'set') (c.arguments as Map)['engine'] as int else if (c.method == 'releaseCleanup') 'release',
  ];

  for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
    group(platform.name, () {
      late FakeCall call;
      setUp(() {
        testAndroidNoiseModels = true;
        call = FakeCall(platform);
      });

      test('leaving lets go of the model, and every join sends the settings again', () => call.run(() async {
        expect(sent(call), [1]);
        for (var i = 0; i < 2; i++) {
          call.mic.clear();
          call.voice.leave().ignore();
          await call.pass(const Duration(milliseconds: 100));
          expect(sent(call), ['release'], reason: 'at once, not after a while');
          await call.pass(const Duration(seconds: 30));
          expect(sent(call), ['release']);
          call.mic.clear();
          await call.join();
          expect(sent(call), [1], reason: 'the same settings: a phone needs them again');
        }
      }));

      test('switching rooms keeps it', () => call.run(() async {
        call.mic.clear();
        await call.join(id: 'two');
        await call.pass(const Duration(seconds: 13));
        expect(sent(call), [1]);
        // And leaving this one lets go of it.
        call.mic.clear();
        call.voice.leave().ignore();
        await call.pass(const Duration(milliseconds: 100));
        expect(sent(call), ['release']);
      }));

      test('muting, deafening and a dropped connection keep it', () => call.run(() async {
        call.mic.clear();
        call.voice.toggleMic();
        await call.pass(const Duration(seconds: 60));
        call.voice.toggleMic();
        await call.pass(const Duration(seconds: 1));
        call.voice.toggleDeafen();
        await call.pass(const Duration(seconds: 60));
        call.voice.toggleDeafen();
        await call.pass(const Duration(seconds: 1));
        await call.silence(true);
        await call.pass(const Duration(seconds: 60));
        await call.silence(false);
        await call.reconnect();
        await call.reconnect(full: true);
        await call.pass(const Duration(seconds: 60));
        expect(sent(call), isNot(contains('release')));
      }));

      test('choosing another in a call sends it', () => call.run(() async {
        call.mic.clear();
        await call.voice.setProcessing(call.voice.processing.copyWith(noiseEngine: 0));
        await call.pass(const Duration(seconds: 1));
        expect(sent(call), [0]);
        await call.voice.setProcessing(call.voice.processing.copyWith(noiseStrength: 0));
        await call.pass(const Duration(seconds: 1));
        expect(sent(call), [0, 0]);
      }));

      test('choosing it without a call loads nothing', () => call.run(() async {
        call.voice.leave().ignore();
        await call.pass(const Duration(seconds: 1));
        call.mic.clear();
        looked = 0;
        await call.voice.setProcessing(call.voice.processing.copyWith(noiseEngine: 2));
        await call.pass(const Duration(seconds: 1));
        expect(sent(call), isEmpty);
        // The download starts when it's chosen, so the next call doesn't wait for it. The iPhone app has it built in.
        expect(looked, platform == TargetPlatform.android ? greaterThan(0) : 0);
        // Switched off: nothing to fetch.
        looked = 0;
        await call.voice.setProcessing(call.voice.processing.copyWith(noiseEngine: 0, noiseStrength: 0));
        await call.pass(const Duration(seconds: 1));
        expect(sent(call), isEmpty);
        expect(looked, 0);
        call.voice.setProcessing(call.voice.processing.copyWith(noiseEngine: 1, noiseStrength: 3)).ignore();
      }));
    });
  }
}
