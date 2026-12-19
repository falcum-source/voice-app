import 'dart:async';

import 'package:destinova/api.dart';
import 'package:destinova/audio_mode.dart';
import 'package:destinova/voice.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Api extends Api {
  _Api() : super('https://test.invalid');

  @override
  Future<VoicePass> voicePass(String roomId) async => VoicePass('url', 'token', roomId);
}

void main() {
  final messenger = TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  final ios = TargetPlatformVariant.only(TargetPlatform.iOS);
  const channel = MethodChannel('destinova/mic');
  const speaker = {
    'headset': false,
    'outputs': [
      {'name': 'Speaker'},
    ],
  };
  const headphones = {
    'headset': true,
    'outputs': [
      {'name': 'Headphones'},
    ],
  };
  late List<bool> callModes;
  late Map<String, Object> route;
  Completer<Map<String, Object>>? reading;

  setUp(() {
    callModes = [];
    route = speaker;
    reading = null;
    SharedPreferences.setMockInitialValues({});
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'headset':
          return route['headset'];
        case 'routes':
          return reading == null ? route : await reading!.future;
        case 'callMode':
          callModes.add(call.arguments as bool);
      }
      return null;
    });
    for (final name in ['FlutterWebRTC.Method', 'FlutterWebRTC.Event']) {
      messenger.setMockMethodCallHandler(MethodChannel(name), (call) async {
        if (call.method == 'getSources') return {'sources': <Object>[]};
        return null;
      });
    }
    messenger.setMockMethodCallHandler(const MethodChannel('flutter.baseflow.com/permissions/methods'), (call) async {
      if (call.method == 'requestPermissions') return {for (final id in call.arguments as List) id: 1};
      return 1;
    });
  });
  tearDown(() {
    iphoneGameAudio.value = false;
    iphoneBluetoothMic = false;
  });

  Future<void> changed(bool headset) => messenger.handlePlatformMessage(
    channel.name,
    const StandardMethodCodec().encodeMethodCall(MethodCall('headset', headset)),
    (_) {},
  );

  testWidgets('a speaker or uncertain output requires Apple echo and noise processing', (tester) async {
    for (final output in [
      speaker,
      <String, Object>{'headset': true, 'outputs': []},
      <String, Object>{
        'headset': false,
        'outputs': [
          {'name': 'Wired'},
          {'name': 'Speaker'},
        ],
      },
    ]) {
      route = output;
      await applyAudioMode(gameAudio: true, current: () => true);
      expect(iphoneGameAudio.value, isFalse);
      final mic = MicProcessing.recommended(echoCancellation: false).captureOptions(nativeCleanup: true);
      expect(mic.echoCancellation, isTrue);
      expect(mic.noiseSuppression, isTrue);
    }
    expect(callModes, [true, true, true]);
  }, variant: ios);

  testWidgets('an established headset falling back to speaker skips the Bluetooth connection delay', (tester) async {
    final clearing = Completer<void>();
    final voice = VoiceController()..startCleared = clearing.future;
    final joining = voice.join(_Api(), groupId: 'group', roomId: 'one', roomName: 'one', gameAudio: true);
    await tester.pump();
    expect(voice.connecting, isTrue);
    expect(callModes, [true]);

    // Simulate an established route outside the initial profile switch.
    iphoneGameAudio.value = true;
    await changed(false);
    await tester.pump(Duration.zero);
    expect(iphoneCallProcessing, isTrue);
    expect(callModes, [true, true]);

    route = headphones;
    await changed(true);
    await tester.pump(const Duration(milliseconds: 400));
    await changed(true);
    await tester.pump(const Duration(milliseconds: 399));
    expect(iphoneCallProcessing, isTrue);
    await tester.pump(const Duration(milliseconds: 1));
    expect(iphoneGameAudio.value, isTrue);
    expect(callModes, [true, true, false]);

    // A temporary drop during the profile switch mustn't blacklist a working headset.
    route = speaker;
    await changed(false);
    await tester.pump(const Duration(milliseconds: 300));
    route = headphones;
    await changed(true);
    await tester.pump(const Duration(seconds: 1));
    expect(iphoneGameAudio.value, isTrue);
    expect(callModes, [true, true, false]);

    // The headset can also return while the native route read is in flight.
    reading = Completer<Map<String, Object>>();
    route = speaker;
    await changed(false);
    await tester.pump(const Duration(milliseconds: 800));
    route = headphones;
    await changed(true);
    reading!.complete(speaker);
    await tester.pump();
    expect(iphoneGameAudio.value, isTrue);
    expect(callModes, [true, true, false]);

    await voice.leave();
    clearing.complete();
    await tester.pump(const Duration(seconds: 2));
    await joining;
    expect(iphoneGameAudio.value, isFalse);
  }, variant: ios);

  testWidgets('a route lookup finishing after hangup cannot change the next call', (tester) async {
    reading = Completer<Map<String, Object>>();
    var current = true;
    final stale = applyAudioMode(gameAudio: true, current: () => current);
    await tester.pump();
    current = false;
    await applyAudioMode(gameAudio: false, current: () => true);
    reading!.complete(headphones);
    await stale;
    expect(iphoneGameAudio.value, isFalse);
    expect(callModes, [true]);
  }, variant: ios);
}
