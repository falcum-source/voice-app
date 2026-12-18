import 'dart:convert';

import 'package:destinova/api.dart';
import 'package:destinova/audio_mode.dart';
import 'package:destinova/main.dart' show AppScope;
import 'package:destinova/mic_chain.dart';
import 'package:destinova/state.dart';
import 'package:destinova/ui/home_screen.dart';
import 'package:destinova/ui/window_active.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  final windows = TargetPlatformVariant.only(TargetPlatform.windows);

  test('only supporting servers get the initial mute state with membership', () async {
    final bodies = <String>[];
    final client = MockClient((req) async {
      if (req.url.path.endsWith('/token')) {
        return http.Response(
          jsonEncode({'url': 'wss://test.invalid', 'token': 'pass', 'room': 'voice', if (bodies.isEmpty) 'joinState': true}),
          200,
        );
      }
      bodies.add(req.body);
      return http.Response('{}', 200);
    });
    await http.runWithClient(() async {
      final api = Api('https://test.invalid', token: 'test');
      for (final supported in [true, false]) {
        final pass = await api.voicePass('room');
        expect(pass.joinState, supported);
        await api.joinedVoice('room', initial: pass.joinState ? (micOff: true, deafened: false) : null);
      }
    }, () => client);
    expect(jsonDecode(bodies.first), {'micOff': true, 'deafened': false});
    expect(bodies.last, isEmpty);
  });

  testWidgets('hover stays light and a join dialog only prepares plugins', (tester) async {
    final calls = <String>[];
    for (final name in ['FlutterWebRTC.Method', 'FlutterWebRTC.Event', 'destinova/mic', 'destinova/desktop']) {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(MethodChannel(name), (call) async {
        calls.add(call.method);
        if (call.method == 'getSources') return <String, Object>{'sources': <Object>[]};
        if (call.method == 'getRtpReceiverCapabilities') {
          return {'codecs': [], 'headerExtensions': [], 'fecMechanisms': []};
        }
        if (call.method == 'chain') return true;
        return null;
      });
    }
    SharedPreferences.setMockInitialValues({});
    final state = AppState(await SharedPreferences.getInstance(), Api('https://test.invalid', token: 'test'))
      ..user = User('me', 'test')
      ..group = Group(
        id: 'g',
        name: 'g',
        isOwner: false,
        inviteCode: '',
        members: [],
        rooms: [
          VoiceRoom('open', 'voice', []),
          VoiceRoom('full', 'full', [User('other', 'other')], {}, null, 0, 1),
        ],
      );
    addTearDown(state.dispose);
    await tester.pumpWidget(AppScope(
      state: state,
      child: MaterialApp(home: Scaffold(body: RoomsPanel(state, state.group!))),
    ));
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: tester.getCenter(find.text('voice')));
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    await mouse.removePointer();
    expect(calls, isNot(contains('loadVoice')));
    await tester.tap(find.text('voice'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Join voice?'), findsOneWidget);
    expect(calls.where((c) => c == 'loadVoice'), hasLength(1));
    expect(calls, isNot(contains('set')));
    expect(calls, isNot(contains('getUserMedia')));
    expect(state.voice.connecting, isFalse);
    expect(state.voice.connected, isFalse);
    expect(calls, contains('chain'));
    final count = calls.where((c) => c == 'chain').length;
    await setMicChain(state.voice.processing);
    expect(calls.where((c) => c == 'chain'), hasLength(count));
    await setMicChain(state.voice.processing.copyWith(eq: true));
    expect(calls.where((c) => c == 'chain'), hasLength(count + 1));
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
  }, variant: windows);

  testWidgets('Windows applies saved settings at capture and lets go on a long mute or leave', (tester) async {
    final calls = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('destinova/mic'), (call) async {
      // Leaving also sends the independent voice activity flag.
      if (call.method == 'set' || call.method == 'releaseCleanup') calls.add(call.method);
      return null;
    });
    SharedPreferences.setMockInitialValues({});
    final state = AppState(await SharedPreferences.getInstance(), Api('https://test.invalid'));
    addTearDown(state.dispose);
    final voice = state.voice;
    await voice.setProcessing(voice.processing.copyWith(noiseEngine: 1, noiseStrength: 3));
    expect(calls, isNot(contains('set')));
    calls.clear();
    await setAppMicCleanup(3, 1);
    releaseWindowsMicCleanup(standby: true);
    await tester.pump(const Duration(seconds: 3));
    await setAppMicCleanup(3, 1);
    await tester.pump(const Duration(seconds: 13));
    expect(calls, ['set']);
    releaseWindowsMicCleanup(standby: true);
    await tester.pump(const Duration(seconds: 13));
    expect(calls, ['set', 'releaseCleanup']);
    await setAppMicCleanup(3, 1);
    await voice.leave();
    expect(calls, ['set', 'releaseCleanup', 'set', 'releaseCleanup']);
    calls.clear();
    // Cancel while the selected model's folder lookup is pending.
    await tester.runAsync(() async {
      final opening = setAppMicCleanup(2, 2);
      releaseWindowsMicCleanup();
      await opening;
    });
    expect(calls, ['releaseCleanup']);
    await tester.pump(const Duration(seconds: 1));
  }, variant: windows);

  testWidgets('desktop animations stop outside a scroll viewport and when covered', (tester) async {
    final controller = ScrollController();
    addTearDown(controller.dispose);
    addTearDown(() => windowShown.value = true);
    await tester.pumpWidget(
      MaterialApp(
        home: ListView.builder(
          controller: controller,
          itemExtent: 200,
          itemCount: 10,
          itemBuilder: (_, i) => WhileActive(child: SizedBox(key: ValueKey(i))),
        ),
      ),
    );
    await tester.pump();
    bool enabled(int i) => TickerMode.valuesOf(tester.element(find.byKey(ValueKey(i), skipOffstage: false))).enabled;
    expect(enabled(0), isTrue);
    expect(enabled(3), isFalse);
    controller.jumpTo(200);
    await tester.pump();
    await tester.pump();
    expect(enabled(0), isFalse);
    expect(enabled(3), isTrue);
    windowShown.value = false;
    await tester.pump();
    expect(enabled(3), isFalse);
    windowShown.value = true;
    await tester.pump();
    expect(enabled(3), isTrue);
  }, variant: windows);
}
