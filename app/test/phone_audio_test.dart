import 'dart:async';

import 'package:destinova/audio_mode.dart';
import 'package:destinova/headphones.dart';
import 'package:destinova/phone_audio.dart';
import 'package:destinova/ui/phone_audio_sheet.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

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

  testWidgets('a media picker change updates the icon once and a late result cannot revive it', (tester) async {
    final previous = gameAudioAtStart;
    addTearDown(() => gameAudioAtStart = previous);
    gameAudioAtStart = true;
    final audio = PhoneAudio.forTesting();
    var route = 'speaker';
    var changes = 0;
    final actions = <String>[];
    final pending = Completer<void>();
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(_android, (call) async {
      if (call.method != 'state') actions.add(call.method);
      if (route == 'wired') await pending.future;
      return {
        'media': {'kind': route},
      };
    });
    final joined = audio.joined();
    await tester.pump(const Duration(milliseconds: 800));
    await joined;
    expect(audio.nowKind, PhoneAudioKind.speaker);
    audio.addListener(() => changes++);
    route = 'bluetooth';
    await audio.currentAndroidOutput();
    await audio.currentAndroidOutput();
    expect(changes, 1);
    expect(audio.nowKind, PhoneAudioKind.bluetooth);
    route = 'wired';
    final late = audio.currentAndroidOutput();
    await tester.pump();
    audio.left();
    pending.complete();
    await late;
    expect(changes, 1);
    expect(audio.nowKind, isNull);
    expect(actions, isEmpty);
  }, variant: android);

  testWidgets('Android trusts the active output when deciding whether sound can reach the mic', (tester) async {
    final previous = gameAudioAtStart;
    addTearDown(() => gameAudioAtStart = previous);
    gameAudioAtStart = true;
    var media = <String, Object>{'name': 'Phone speaker', 'kind': 'speaker'};
    var call = <String, Object>{'name': 'Pods', 'kind': 'bluetooth', 'headphones': true};
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      _android,
      (_) async => {'media': media, 'now': call},
    );
    expect(await usingHeadphones(), isFalse);
    media = {'kind': 'bluetooth', 'name': 'LE speaker', 'headphones': false};
    expect(await usingHeadphones(), isFalse);
    gameAudioAtStart = false;
    expect(await usingHeadphones(), isTrue);
    call = media;
    expect(await usingHeadphones(), isFalse);
    // Older builds omit the extra flag.
    call = {'kind': 'wired'};
    expect(await usingHeadphones(), isTrue);
  }, variant: android);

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

  testWidgets('Automatic picked between two Android calls ends the earpiece picked in the first', (tester) async {
    final previous = gameAudioAtStart;
    gameAudioAtStart = false;
    final picks = <Object?>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(_android, (call) async {
      if (call.method != 'setOutput') return <String, Object?>{};
      picks.add(call.arguments['kind']);
      return true;
    });
    final audio = PhoneAudio.forTesting();
    addTearDown(() {
      audio.left();
      gameAudioAtStart = previous;
    });
    Future<void> settled(Future<void> change) async {
      await tester.pump(const Duration(milliseconds: 800));
      await tester.pump(const Duration(milliseconds: 300));
      await change;
    }

    await settled(audio.joined());
    expect(picks, isEmpty, reason: 'Android and the call decide by themselves until something was picked');
    await settled(audio.setOutput(const PhoneAudioDevice(id: 'earpiece', name: 'Earpiece', kind: PhoneAudioKind.earpiece)));
    audio.left();
    await audio.setOutput(null);
    await settled(audio.joined());
    expect(picks, ['earpiece', 'auto']);
    audio.left();
    await settled(audio.joined());
    expect(picks, ['earpiece', 'auto']);
  }, variant: android);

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

  const other = {'type': 'BluetoothHFP', 'uid': 'mic2', 'name': 'Other headset'};
  testWidgets('a known iPhone call port takes priority over an identical headset name', (tester) async {
    final audio = await start();
    final selected = (await audio.load()).inputs.last;
    await audio.setInput(selected);
    audio.left();
    const second = {'type': 'BluetoothHFP', 'uid': 'mic2', 'name': 'Headset'};
    pending = Future.value({
      'headset': true,
      'inputs': [phone, headset, second],
      'outputs': [second],
    });
    expect((await audio.load()).now?.id, 'port:mic2');
    pending = Future.value({
      'headset': true,
      'inputs': [phone, second],
      'outputs': [second],
    });
    await audio.joined();
    expect(iphoneCallProcessing, isFalse);
    expect(audio.input, selected);
    expect(recorded, isNot(contains('mic2')));
  }, variant: ios);

  testWidgets('a different headset already on a call profile cannot take the music headset selection', (tester) async {
    final audio = await start();
    pending = Future.value({
      ...routes,
      'inputs': [phone, other],
    });
    final selected = (await audio.load()).inputs.singleWhere((d) => d.name == 'Headset');
    final choosing = audio.setInput(selected);
    await tester.pump();
    expect(recorded, isEmpty);
    pending = Future.value({
      ...routes,
      'inputs': [phone, other, headset],
    });
    await tester.pump(const Duration(milliseconds: 300));
    await choosing;
    expect(recorded, ['mic1']);
  }, variant: ios);

  testWidgets('a playback-only headset falls back to automatic without keeping call processing', (tester) async {
    final audio = await start();
    final device = await musicProfile(audio);
    pending = Future.value({
      ...routes,
      'inputs': [phone, other],
    });
    final choosing = audio.setInput(device);
    await tester.pump();
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 300));
    }
    await choosing;
    expect(audio.input, isNull);
    expect(recorded, [null]);
    expect(modes, [true, false]);
    expect(iphoneCallProcessing, isFalse);
  }, variant: ios);

  testWidgets('a disconnected Bluetooth mic cannot force a different headset into call mode', (tester) async {
    final audio = await start();
    final selected = (await audio.load()).inputs.last;
    await audio.setInput(selected);
    audio.left();
    pending = Future.value({
      'headset': true,
      'inputs': [phone, other],
      'outputs': [other],
    });
    await audio.joined();
    expect(iphoneCallProcessing, isFalse);
    expect(audio.input, selected);
    pending = null;
    audio.left();
    await audio.joined();
    expect(iphoneCallProcessing, isTrue);
    expect(recorded, isNot(contains('mic2')));
    expect(modes, [true, false, true]);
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

  testWidgets('Android pairs Bluetooth ports by route and exposes USB microphones', (tester) async {
    final audio = PhoneAudio.forTesting();
    final game = gameAudioAtStart;
    gameAudioAtStart = false;
    addTearDown(() {
      audio.left();
      gameAudioAtStart = game;
    });
    const devices = {
      'inputs': [
        {'id': '31', 'name': 'Headset', 'kind': 'bluetooth', 'address': '42'},
        {'id': '32', 'name': 'USB mic', 'kind': 'usb'},
        {'id': 'microphone-', 'kind': 'builtin'},
      ],
      'outputs': [
        {'name': 'Headset', 'kind': 'bluetooth', 'address': '41'},
        {'name': 'Headset', 'kind': 'bluetooth', 'address': '42'},
      ],
    };
    final microphones = <String>[];
    final outputs = <String>[];
    messenger.setMockMethodCallHandler(_android, (call) async {
      if (call.method == 'setOutput') {
        outputs.add(call.arguments['address'] as String);
        return true;
      }
      return devices;
    });
    messenger.setMockMethodCallHandler(const MethodChannel('FlutterWebRTC.Method'), (call) async {
      if (call.method == 'selectAudioInput') microphones.add(call.arguments['deviceId'] as String);
      return null;
    });
    final starting = audio.joined();
    await tester.pump(const Duration(milliseconds: 800));
    await starting;
    final choices = await audio.load();
    expect(choices.inputs[1].kind, PhoneAudioKind.usb);
    final picking = audio.setInput(choices.inputs.first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await picking;
    expect(audio.output?.id, 'bluetooth:42');
    expect(outputs, ['42']);
    expect(microphones.last, '31');
    await audio.setInput(null);
    expect(microphones.last, '32');
    gameAudioAtStart = true;
    expect((await audio.load()).inputs.map((d) => d.id), ['32', 'microphone-']);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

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

  testWidgets('Android remembers a USB mic through unplug and never trusts a recycled port', (tester) async {
    final audio = PhoneAudio.forTesting();
    addTearDown(audio.left);
    final microphones = <String>[];
    const usb = PhoneAudioDevice(id: '12', name: 'Desk', kind: PhoneAudioKind.usb);
    const phone = {'id': 'internal', 'kind': 'builtin'};
    const other = {'id': '12', 'kind': 'usb', 'name': 'Dock'};
    const returned = {'id': '17', 'kind': 'usb', 'name': 'Desk'};
    var inputs = [phone, other];
    messenger.setMockMethodCallHandler(_android, (_) async => {'inputs': inputs});
    messenger.setMockMethodCallHandler(const MethodChannel('FlutterWebRTC.Method'), (call) async {
      if (call.method == 'selectAudioInput') microphones.add(call.arguments['deviceId'] as String);
      return null;
    });
    Future<void> connect() async {
      audio.left();
      final joining = audio.joined();
      await tester.pump(const Duration(milliseconds: 800));
      await joining;
    }

    await audio.setInput(usb);
    await connect();
    expect(microphones, ['internal']);
    expect(audio.input, usb);
    expect((await audio.load()).matchingInput(usb), isNull);
    inputs = [
      phone,
      other,
      returned,
      {...returned, 'id': '20'},
    ];
    await connect();
    expect(microphones.last, 'internal');
    expect(audio.input, usb);
    inputs = [phone, other, returned];
    await connect();
    expect(microphones, ['internal', 'internal', '17']);
    expect(audio.input?.id, '17');
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('an unplugged microphone can be cleared in the device chooser', (tester) async {
    final audio = PhoneAudio.instance;
    final saved = audio.input;
    addTearDown(() {
      audio.left();
      audio.input = saved;
    });
    audio.input = const PhoneAudioDevice(id: '12', name: 'Desk', kind: PhoneAudioKind.usb);
    messenger.setMockMethodCallHandler(
      _android,
      (_) async => {
        'inputs': [
          {'id': '12', 'name': 'Dock', 'kind': 'usb'},
          {'id': 'phone', 'kind': 'builtin'},
        ],
      },
    );
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: Text('Call'))));
    unawaited(showPhoneAudioSheet(tester.element(find.text('Call')), microphone: true));
    await tester.pumpAndSettle();
    expect(find.textContaining('Desk is unavailable'), findsOneWidget);
    expect(find.byIcon(Icons.check_rounded), findsNothing);
    await tester.tap(find.text('Automatic'));
    await tester.pumpAndSettle();
    expect(audio.input, isNull);
    expect(find.textContaining('Desk is unavailable'), findsNothing);
    expect(find.byIcon(Icons.check_rounded), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('Android automatic follows the active Bluetooth route, including after a port change', (tester) async {
    final audio = PhoneAudio.forTesting();
    final game = gameAudioAtStart;
    gameAudioAtStart = false;
    addTearDown(() {
      audio.left();
      gameAudioAtStart = game;
    });
    const original = PhoneAudioDevice(id: '5', name: 'Pods', kind: PhoneAudioKind.bluetooth, address: 'chosen');
    const active = {'name': 'Pods', 'kind': 'bluetooth', 'address': 'chosen'};
    const devices = {
      'inputs': [
        {'id': '5', 'name': 'Pods', 'kind': 'bluetooth', 'address': 'other'},
        {...active, 'id': '9'},
        {'id': 'internal', 'kind': 'builtin'},
      ],
      'now': active,
    };
    final microphones = <String>[];
    messenger.setMockMethodCallHandler(_android, (_) async => devices);
    messenger.setMockMethodCallHandler(const MethodChannel('FlutterWebRTC.Method'), (call) async {
      if (call.method == 'selectAudioInput') microphones.add(call.arguments['deviceId'] as String);
      return null;
    });
    await audio.setInput(original);
    final joining = audio.joined();
    await tester.pump(const Duration(milliseconds: 800));
    await joining;
    expect(audio.input?.id, '9');
    await audio.setInput(null);
    expect(microphones, ['9', '9']);
    audio.left();
    await audio.setInput(original);
    gameAudioAtStart = true;
    final media = audio.joined();
    await tester.pump(const Duration(milliseconds: 800));
    await media;
    expect(microphones.last, 'internal');
    expect(audio.input, original);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('a returning Android output restores its own microphone after a route change', (tester) async {
    final audio = PhoneAudio.instance;
    final game = gameAudioAtStart;
    gameAudioAtStart = false;
    addTearDown(() {
      audio.left();
      audio.input = null;
      audio.output = null;
      gameAudioAtStart = game;
    });
    const selected = PhoneAudioDevice(
      id: 'bluetooth:preferred',
      kind: PhoneAudioKind.bluetooth,
      name: 'Pod',
      address: 'preferred',
    );
    const first = {'kind': 'bluetooth', 'name': 'Pod', 'address': 'preferred'};
    const second = {'kind': 'bluetooth', 'name': 'Pod', 'address': 'second'};
    var attached = false;
    var active = second;
    final picks = <String>[];
    final inputs = <String>[];
    messenger.setMockMethodCallHandler(_android, (call) async {
      if (call.method == 'setOutput') {
        picks.add(call.arguments['address'] as String);
        if (attached) active = first;
        return attached;
      }
      return {
        'inputs': [
          if (attached) {...first, 'id': '7'},
          {...second, 'id': '9'},
        ],
        'outputs': [if (attached) first, second],
        'now': active,
      };
    });
    messenger.setMockMethodCallHandler(const MethodChannel('FlutterWebRTC.Method'), (call) async {
      if (call.method == 'selectAudioInput') inputs.add(call.arguments['deviceId'] as String);
      return null;
    });
    Future<void> changed() async {
      await messenger.handlePlatformMessage(
        _android.name,
        _android.codec.encodeMethodCall(const MethodCall('changed')),
        null,
      );
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 300));
    }

    await audio.setOutput(selected);
    await audio.setInput(const PhoneAudioDevice(id: 'USB', name: 'Desk', kind: PhoneAudioKind.usb));
    await audio.setInput(null);
    final joining = audio.joined();
    await tester.pump(const Duration(milliseconds: 800));
    await tester.pump(const Duration(milliseconds: 300));
    await joining;
    expect(inputs, ['9']);
    attached = true;
    await changed();
    expect(picks, ['preferred', 'preferred']);
    expect(inputs.last, '7');
    // A subsequent OS switch is intentional. Don't force the output back.
    active = second;
    await changed();
    expect(picks, hasLength(2));
    expect(inputs.last, '9');
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  group('Bluetooth headset microphone question', () {
    const phone = PhoneAudioDevice(id: 'phone', name: 'Phone microphone', kind: PhoneAudioKind.builtin);
    PhoneAudioChoices playingOn(String name) => PhoneAudioChoices(
      now: PhoneAudioDevice(id: 'now:a', name: name, kind: PhoneAudioKind.bluetooth),
      inputs: [
        phone,
        PhoneAudioDevice(id: 'bt-mic:$name', name: name, kind: PhoneAudioKind.bluetooth),
      ],
    );

    test('asks about other Bluetooth headsets, never AirPods or Beats', () {
      expect(PhoneAudio.headsetMicToAsk(playingOn('Jabra Elite 4'))?.id, 'bt-mic:Jabra Elite 4');
      expect(PhoneAudio.headsetMicToAsk(playingOn('Rafa’s AirPods Pro')), isNull);
      expect(PhoneAudio.headsetMicToAsk(playingOn('Beats Studio')), isNull);
      // No headset microphone to choose (Android game audio mode): nothing to ask.
      expect(
        PhoneAudio.headsetMicToAsk(
          const PhoneAudioChoices(
            now: PhoneAudioDevice(id: 'x', name: 'Jabra', kind: PhoneAudioKind.bluetooth),
            inputs: [phone],
          ),
        ),
        isNull,
      );
      expect(
        PhoneAudio.headsetMicToAsk(
          const PhoneAudioChoices(
            now: PhoneAudioDevice(id: 'speaker', name: 'Phone speaker', kind: PhoneAudioKind.speaker),
          ),
        ),
        isNull,
      );
    });

    testWidgets('asked once on joining, and the answer is kept for that headset', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final selected = <Object?>[];
      // The headset lists its microphone once it's on its call profile.
      var callProfile = false;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(_ios, (call) async {
        if (call.method == 'routes') {
          return {
            'headset': true,
            'outputs': [
              {'type': 'BluetoothA2DPOutput', 'uid': 'audio', 'name': 'Jabra Elite 4'},
            ],
            'inputs': [
              {'type': 'MicrophoneBuiltIn', 'uid': 'phone'},
              if (callProfile) {'type': 'BluetoothHFP', 'uid': 'bluetooth', 'name': 'Jabra Elite 4'},
            ],
          };
        }
        if (call.method == 'setInput') selected.add(call.arguments);
        return true;
      });
      // Switching a headset to its call profile waits a moment: let the test's clock run.
      Future<void> settle(Future<void> work) async {
        for (var i = 0; i < 30; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        await work;
      }

      final asked = <PhoneAudioDevice>[];
      final audio = PhoneAudio.forTesting()..onBluetoothMicQuestion = asked.add;
      addTearDown(audio.left);
      await audio.joined();
      expect(asked.map((m) => m.name), ['Jabra Elite 4']);
      await audio.joined();
      expect(asked, hasLength(1), reason: 'asked once while the app runs');
      callProfile = true;
      await settle(audio.answerBluetoothMic(asked.single, headset: true));
      expect(audio.input?.kind, PhoneAudioKind.bluetooth);
      expect((await SharedPreferences.getInstance()).getString('bluetoothMic:Jabra Elite 4'), 'headset');

      // Next time (the app started again): the headset's microphone is chosen without asking.
      audio.left();
      final again = PhoneAudio.forTesting()..onBluetoothMicQuestion = asked.add;
      addTearDown(again.left);
      await settle(again.joined());
      expect(asked, hasLength(1));
      expect(again.input?.kind, PhoneAudioKind.bluetooth);
      expect(selected, isNotEmpty);
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
  });
}
