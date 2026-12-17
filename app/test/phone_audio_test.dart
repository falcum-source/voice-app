import 'dart:async';

import 'package:destinova/audio_mode.dart';
import 'package:destinova/phone_audio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _ios = MethodChannel('destinova/mic');
const _android = MethodChannel('destinova/audioRoutes');

Future<(PhoneAudio, List<Object?>, PhoneAudioDevice)> _iphone(WidgetTester tester) async {
  final selected = <Object?>[];
  var bluetooth = false;
  var firstPoll = true;
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(_ios, (call) async {
    if (call.method == 'routes') {
      if (bluetooth && firstPoll) {
        firstPoll = false;
        await Future<void>.delayed(const Duration(milliseconds: 300));
      }
      return {
        'headset': true,
        'outputs': [
          {'type': 'BluetoothA2DPOutput', 'uid': 'audio', 'name': 'Headset'},
        ],
        'inputs': [
          {'type': 'MicrophoneBuiltIn', 'uid': 'phone'},
          if (bluetooth) {'type': 'BluetoothHFP', 'uid': 'bluetooth', 'name': 'Headset'},
        ],
      };
    }
    if (call.method == 'setInput') selected.add(call.arguments);
    return true;
  });
  final audio = PhoneAudio.forTesting();
  audio.left();
  await audio.setOutput(null);
  await audio.setInput(null);
  await audio.joined();
  selected.clear();
  final choices = await audio.load();
  final headset = choices.inputs.firstWhere((mic) => mic.kind == PhoneAudioKind.bluetooth);
  expect(headset.id, startsWith('bt-mic:'));
  bluetooth = true;
  addTearDown(audio.left);
  return (audio, selected, headset);
}

void main() {
  group('Switching headset profiles', _routeChecks);
  final ios = TargetPlatformVariant.only(TargetPlatform.iOS);
  final android = TargetPlatformVariant.only(TargetPlatform.android);

  testWidgets('a slow Bluetooth lookup cannot replace the microphone picked afterwards', (tester) async {
    final (audio, selected, headset) = await _iphone(tester);
    final waiting = audio.setInput(headset);
    await tester.pump();
    await audio.setInput((await audio.load()).inputs.first);
    await tester.pump(const Duration(milliseconds: 350));
    await waiting;
    expect(audio.input?.id, 'phone');
    expect(selected, ['phone']);
  }, variant: ios);

  testWidgets('leaving voice cancels the pending iPhone headset selection', (tester) async {
    final (audio, selected, headset) = await _iphone(tester);
    final waiting = audio.setInput(headset);
    await tester.pump();
    audio.left();
    await tester.pump(const Duration(milliseconds: 350));
    await waiting;
    expect(selected, isEmpty);
  }, variant: ios);

  testWidgets('a headset found after switching audio profiles is applied to an active call', (tester) async {
    final (audio, selected, headset) = await _iphone(tester);
    final waiting = audio.setInput(headset);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await waiting;
    expect(audio.input?.id, 'bluetooth');
    expect(selected, ['bluetooth']);
    expect(iphoneBluetoothMic, isTrue);
    await audio.setInput(null);
    expect(iphoneBluetoothMic, isFalse);
    expect(selected.last, isNull);
  }, variant: ios);

  testWidgets('on Android a new room does not inherit a delayed device reset from the old room', (tester) async {
    var loads = 0;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(_android, (call) async {
      if (call.method == 'state') {
        loads++;
        return <String, Object?>{};
      }
      return true;
    });
    final audio = PhoneAudio.forTesting();
    audio.left();
    audio.input = null;
    audio.output = null;
    addTearDown(audio.left);
    final first = audio.joined();
    await tester.pump(const Duration(milliseconds: 400));
    audio.left();
    final second = audio.joined();
    await tester.pump(const Duration(milliseconds: 400));
    await first;
    expect(loads, 0);
    await tester.pump(const Duration(milliseconds: 400));
    await second;
    expect(loads, 1);
  }, variant: android);
}

void _routeChecks() {
  final messenger = TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  final ios = TargetPlatformVariant.only(TargetPlatform.iOS);
  const phone = {'type': 'MicrophoneBuiltIn', 'uid': 'phone'};
  const headset = {'type': 'BluetoothHFP', 'uid': 'mic1', 'name': 'Headset'};
  const music = {'type': 'BluetoothA2DPOutput', 'uid': 'out1', 'name': 'Headset'};
  const routes = {
    'inputs': [phone, headset],
    'outputs': [music],
    'headset': true,
  };
  final recorded = <String?>[];
  final modes = <bool>[];
  Future<Object?>? pending;

  Future<PhoneAudio> start() async {
    final audio = PhoneAudio.forTesting();
    final game = iphoneGameAudio.value;
    final bluetooth = iphoneBluetoothMic;
    addTearDown(() async {
      audio.left();
      await audio.setOutput(null);
      await audio.setInput(null);
      iphoneGameAudio.value = game;
      iphoneBluetoothMic = bluetooth;
      pending = null;
    });
    iphoneGameAudio.value = true;
    messenger.setMockMethodCallHandler(const MethodChannel('destinova/mic'), (call) async {
      switch (call.method) {
        case 'routes':
          return pending ?? Future.value(routes);
        case 'setInput':
          recorded.add(call.arguments as String?);
          return true;
        case 'callMode':
          modes.add(call.arguments as bool);
      }
      return null;
    });
    await audio.joined();
    recorded.clear();
    modes.clear();
    return audio;
  }

  Future<PhoneAudioDevice> musicProfile(PhoneAudio audio) async {
    pending = Future.value({
      ...routes,
      'inputs': [phone],
    });
    final choices = await audio.load();
    pending = null;
    return choices.inputs.singleWhere((d) => d.kind == PhoneAudioKind.bluetooth);
  }

  testWidgets('a headset picked as the output switches to its call microphone and back', (tester) async {
    final audio = await start();
    final headset = (await audio.load()).outputs.singleWhere((d) => d.id == 'port:mic1');
    await audio.setOutput(headset);
    expect(iphoneCallProcessing, isTrue);
    expect(audio.input?.address, 'mic1');
    await audio.setOutput(null);
    expect(iphoneCallProcessing, isFalse);
    expect(modes, [true, false]);
    expect(recorded, ['mic1', null]);
  }, variant: ios);

  testWidgets('a Bluetooth microphone already listed by iOS is used without a timer', (tester) async {
    final audio = await start();
    final choosing = audio.setInput(await musicProfile(audio));
    await tester.pump();
    expect(recorded, ['mic1']);
    await choosing;
  }, variant: ios);

  for (final leave in [false, true]) {
    testWidgets('a late Bluetooth route cannot override ${leave ? 'hangup' : 'a new input'}', (tester) async {
      final audio = await start();
      final builtin = (await audio.load()).inputs.first;
      final device = await musicProfile(audio);
      final list = Completer<Object?>();
      pending = list.future;
      final choosing = audio.setInput(device);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      if (leave) {
        audio.left();
      } else {
        await audio.setInput(builtin);
      }
      list.complete(routes);
      await tester.pump();
      await choosing;
      expect(recorded, leave ? isEmpty : ['phone']);
    }, variant: ios);
  }

  testWidgets('a slow headset mode change cannot turn Apple processing back on after switching away', (tester) async {
    final audio = await start();
    final inputs = (await audio.load()).inputs;
    final delay = Completer<void>();
    final commands = <String>[];
    messenger.setMockMethodCallHandler(const MethodChannel('destinova/mic'), (call) async {
      commands.add(call.method);
      if (call.method == 'callMode' && call.arguments == true) await delay.future;
      if (call.method == 'setInput') return true;
      return null;
    });
    final choosing = audio.setInput(inputs.last);
    await tester.pump();
    await audio.setInput(inputs.first);
    expect(iphoneCallProcessing, isFalse);
    expect(commands.last, 'setInput');
    final done = List.of(commands);
    delay.complete();
    await choosing;
    expect(commands, done);
  }, variant: ios);

  testWidgets('Android ignores a pending automatic mic choice after a newer selection or leave', (tester) async {
    final audio = PhoneAudio.forTesting();
    const usb = PhoneAudioDevice(id: 'usb', name: 'USB mic', kind: PhoneAudioKind.wired);
    const devices = {
      'inputs': [
        {'id': 'internal', 'kind': 'builtin'},
        {'id': 'usb', 'kind': 'wired'},
      ],
    };
    final microphones = <String>[];
    Completer<Object?>? scan;
    messenger.setMockMethodCallHandler(const MethodChannel('destinova/audioRoutes'), (call) async {
      return scan?.future ?? Future.value(devices);
    });
    messenger.setMockMethodCallHandler(const MethodChannel('FlutterWebRTC.Method'), (call) async {
      if (call.method == 'selectAudioInput') microphones.add(call.arguments['deviceId'] as String);
      return null;
    });
    addTearDown(() async {
      audio.left();
      await audio.setInput(null);
    });
    final starting = audio.joined();
    await tester.pump(const Duration(milliseconds: 800));
    await starting;
    microphones.clear();
    scan = Completer<Object?>();
    final automatic = audio.setInput(null);
    await tester.pump();
    await audio.setInput(usb);
    scan.complete(devices);
    await automatic;
    expect(microphones, ['usb']);
    scan = Completer<Object?>();
    final pending = audio.setInput(null);
    await tester.pump();
    audio.left();
    scan.complete(devices);
    await pending;
    expect(microphones, ['usb']);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));
}
