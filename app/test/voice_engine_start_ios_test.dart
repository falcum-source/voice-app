// The iPhone app opened whole: nothing in it touches the voice engine before it has opened (see
// voice_engine_start_test.dart).
import 'dart:async';

import 'package:destinova/audio_mode.dart';
import 'package:destinova/voice.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'voice_engine_start_test.dart' show answerPhone, asked, wholeStart;

void main() {
  // First, while this run has no widgets yet: on an iPhone the engine is the first to be ready.
  test('the voice engine also waits when its turn comes before the app is in place', () async {
    expect(TestWidgetsFlutterBinding.ensureInitialized().framesEnabled, isFalse);
    var over = false;
    unawaited(untilOpened(() => false, drawn: () => false).then((_) => over = true));
    await pumpEventQueue();
    expect(over, isFalse);
    wantAudioEngine();
    await pumpEventQueue();
    expect(over, isTrue);
    audioEngineWanted = Completer();
  });

  testWidgets('headphones are heard of without it, at the start and when they come or go', (tester) async {
    answerPhone(tester);
    var headset = true;
    const mic = MethodChannel('destinova/mic');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(mic, (call) async => call.method == 'headset' ? headset : null);
    addTearDown(() => messenger.setMockMethodCallHandler(mic, null));
    final voice = VoiceController();
    await tester.pump(const Duration(seconds: 1));
    expect(voice.headphones, isTrue);
    headset = false;
    unawaited(messenger.handlePlatformMessage(
      mic.name,
      mic.codec.encodeMethodCall(const MethodCall('routes', false)),
      (_) {},
    ));
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 500)); // (what the phone says comes a few times over)
    }
    expect(voice.headphones, isFalse);
    expect(asked, isEmpty);
    voice.dispose();
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  wholeStart(TargetPlatform.iOS);
}
