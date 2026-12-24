// The voice engine as the phone apps start it: once the app has opened, with the settings it has always had there, and at
// once for whoever wants to talk. Starting it blocks the thread that draws the app, so nothing else in the start may
// touch it before (that would start it). Android; the iPhone's start is in voice_engine_start_ios_test.dart, as a
// device list once asked for isn't asked for again in the same run.
import 'dart:async';
import 'dart:convert';

import 'package:destinova/api.dart';
import 'package:destinova/audio_mode.dart';
import 'package:destinova/main.dart' show launch, prepare;
import 'package:destinova/state.dart';
import 'package:destinova/voice.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' show WebRTC;
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'home_server.dart' show HomeServer;

/// The settings the engine gets on phones: the voice library's own.
const _phoneSettings = {
  'options': {'logSeverity': 'none'},
};

/// What the voice library was asked for on the phone's side.
final _engine = <MethodCall>[];
List<String> get asked => [for (final call in _engine) call.method];

/// How often the engine still refuses to start.
var _refuses = 0;

/// Answers the voice library as a phone would, and has nothing to say to anything else the app asks the phone.
/// (Answered here, as the test's clock stands still while it waits for an answer from outside.)
void answerPhone(WidgetTester tester) {
  _engine.clear();
  _refuses = 0;
  WebRTC.initialized = false;
  audioEngineWanted = Completer();
  final before = audioEngineReady;
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(const MethodChannel('FlutterWebRTC.Method'), (call) async {
    _engine.add(call);
    if (call.method == 'initialize' && _refuses > 0) {
      _refuses--;
      throw PlatformException(code: 'no engine');
    }
    return call.method == 'getSources' ? {'sources': <Object>[]} : null;
  });
  messenger.allMessagesHandler = (channel, handler, message) async => handler != null
      ? await handler(message)
      : channel.startsWith('flutter/')
      ? null
      : const StandardMethodCodec().encodeSuccessEnvelope(null);
  addTearDown(() {
    messenger.allMessagesHandler = null;
    messenger.setMockMethodCallHandler(const MethodChannel('FlutterWebRTC.Method'), null);
    WebRTC.initialized = false;
    audioEngineReady = before;
  });
}

/// Runs [body], and stops what it left running (the app's regular checks) at the end.
Future<void> _untilDone(Future<void> Function() body) async {
  final timers = <Timer>[];
  Timer keep(Timer timer) {
    timers.add(timer);
    return timer;
  }

  try {
    await runZoned(
      body,
      zoneSpecification: ZoneSpecification(
        createTimer: (self, parent, zone, after, run) => keep(parent.createTimer(zone, after, run)),
        createPeriodicTimer: (self, parent, zone, every, run) => keep(parent.createPeriodicTimer(zone, every, run)),
      ),
    );
  } finally {
    for (final timer in timers) {
      timer.cancel();
    }
  }
}

/// Opens the whole app as main.dart does, signed in with a server, and looks what reaches the voice engine.
void wholeStart(TargetPlatform platform) =>
    testWidgets('opening the whole app leaves the voice engine alone until it has opened', (tester) async {
      answerPhone(tester);
      final server = HomeServer()
        ..also.addAll({
          '/api/me': () => {'user': {'id': 'u0', 'username': 'person0#1000'}, 'admin': false},
          '/api/me/keys': () => {'key': null},
          '/api/me/chat-keys': () => {'keys': <Object>[]},
          '/api/dms': () => {'dms': <Object>[]},
          '/api/friends': () => {'friends': <Object>[], 'incoming': <Object>[], 'outgoing': <Object>[]},
          '/api/calls': () => {'calls': <Object>[], 'mark': '1', 'pings': '1', 'friends': '1', 'settings': '1'},
          for (var i = 0; i < 3; i++) '/api/rooms/r$i/token': () => {'url': 'wss://voice.invalid', 'token': 'pass'},
        });
      FlutterSecureStorage.setMockInitialValues({'token': 'test'});
      SharedPreferences.resetStatic();
      SharedPreferences.setMockInitialValues({
        'server': 'https://home.invalid',
        'saved.me': jsonEncode({'id': 'u0', 'username': 'person0#1000'}),
        'saved.groups': jsonEncode(server.groups),
        'lastView': 'server',
        'lastGroup': 'team',
        'alerts.notifications': false,
      });
      await _untilDone(() => http.runWithClient(() async {
        AppState? state;
        unawaited(prepare().then((app) => launch(state = app)));
        // Everything has come, the headphones were looked at (0.7 seconds after the start) and a room got ready for
        // joining. But a widget test never says that a frame was drawn, so the first screen isn't there yet.
        for (var i = 0; i < 36; i++) {
          await tester.pump(const Duration(milliseconds: 50));
        }
        expect(state?.group?.id, 'team');
        expect(state!.starting, isFalse);
        expect(server.asked, contains('/api/rooms/r0/token'));
        expect(asked, isEmpty);
        var ready = false;
        unawaited(audioEngineReady.then((_) => ready = true));
        await tester.pump();
        expect(ready, isFalse);

        // It doesn't wait longer than 5 seconds for it.
        for (var i = 0; i < 70; i++) {
          await tester.pump(const Duration(milliseconds: 50));
        }
        expect(ready, isTrue);
        expect(asked.first, 'initialize');
        expect(_engine.first.arguments, _phoneSettings);
        expect(asked.where((m) => m == 'initialize'), hasLength(1));
        expect(asked, contains('getSources')); // the sound devices, to hear of headphones that come or go
        await tester.pumpWidget(const SizedBox());
        state!.dispose();
      }, () => server.client));
    }, variant: TargetPlatformVariant.only(platform));

void main() {
  final phones = TargetPlatformVariant({TargetPlatform.android, TargetPlatform.iOS});

  group('the wait for the app to open', () {
    late bool drawn, opening, over;
    setUp(() {
      audioEngineWanted = Completer();
      drawn = opening = over = false;
    });
    void wait() {
      over = false;
      unawaited(untilOpened(() => opening, drawn: () => drawn).then((_) => over = true));
    }

    testWidgets('ends a moment after its first screen was drawn, with all it opens on', (tester) async {
      opening = true;
      wait();
      await tester.pump(const Duration(seconds: 1));
      drawn = true;
      await tester.pump(const Duration(seconds: 1));
      expect(over, isFalse);
      opening = false;
      await tester.pump(const Duration(milliseconds: 60)); // what came last still has to show
      expect(over, isFalse);
      opening = true; // and a tapped chat opens
      await tester.pump(const Duration(seconds: 1));
      expect(over, isFalse);
      opening = false;
      await tester.pump(const Duration(milliseconds: 110));
      expect(over, isTrue);
    });

    testWidgets('doesn’t end under a finger that moves the first list, nor while that glides on', (tester) async {
      drawn = true;
      await tester.pumpWidget(Directionality(
        textDirection: TextDirection.ltr,
        child: ListView(children: [for (var i = 0; i < 100; i++) SizedBox(height: 60, child: Text('$i'))]),
      ));
      wait();
      final finger = await tester.startGesture(const Offset(200, 400));
      for (var i = 0; i < 20; i++) {
        await finger.moveBy(const Offset(0, -10));
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(over, isFalse);
      await finger.up();
      await tester.pump(const Duration(milliseconds: 440));
      expect(over, isFalse);
      await tester.pump(const Duration(milliseconds: 110));
      expect(over, isTrue);
    });

    testWidgets('ends after 5 seconds if nothing comes or is ever drawn', (tester) async {
      wait();
      await tester.pump(const Duration(milliseconds: 4900));
      expect(over, isFalse);
      await tester.pump(const Duration(milliseconds: 200));
      expect(over, isTrue);
    });

    testWidgets('there is none for an app opened in the background', (tester) async {
      const away = [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused];
      away.forEach(tester.binding.handleAppLifecycleStateChanged);
      wait();
      await tester.pump(Duration.zero);
      expect(over, isTrue);
      away.reversed.skip(1).forEach(tester.binding.handleAppLifecycleStateChanged);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    });

    testWidgets('ends at once for someone who joins voice', (tester) async {
      answerPhone(tester);
      audioEngineReady = Completer<void>().future; // (this test's join gets no further than waiting for it)
      final voice = VoiceController();
      wait();
      await tester.pump(Duration.zero);
      expect(over, isFalse);
      unawaited(voice.join(
        Api('https://home.invalid', token: 'test'),
        groupId: 'team',
        roomId: 'r0',
        roomName: 'Room 0',
        gameAudio: true,
        loadPass: () => Completer<VoicePass>().future,
      ));
      await tester.pump(Duration.zero);
      expect(over, isTrue);
      expect(asked, isEmpty);
      wait(); // and there is none if they were first
      await tester.pump(Duration.zero);
      expect(over, isTrue);
      unawaited(voice.leave());
      await tester.pump(const Duration(seconds: 5));
      voice.dispose();
    }, variant: phones);
  });

  group('the engine itself', () {
    testWidgets('has the voice library’s own settings on phones, whatever the game audio setting', (tester) async {
      for (final game in [true, false]) {
        answerPhone(tester);
        await startAudioEngine(gameAudio: game);
        expect(asked, ['initialize']);
        expect(_engine.single.arguments, _phoneSettings);
        expect(gameAudioAtStart, game);
      }
    }, variant: phones);

    testWidgets('has the app’s on computers', (tester) async {
      answerPhone(tester);
      await startAudioEngine(gameAudio: true);
      expect(asked, ['initialize']);
      expect(_engine.single.arguments, isNot(_phoneSettings));
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

    testWidgets('that doesn’t start is tried again, and never keeps the app waiting', (tester) async {
      answerPhone(tester);
      _refuses = 1;
      await startAudioEngine(gameAudio: true);
      expect(asked, ['initialize', 'initialize']);
      expect(WebRTC.initialized, isTrue);

      answerPhone(tester);
      _refuses = 100;
      await startAudioEngine(gameAudio: true); // (nothing thrown)
      expect(asked, ['initialize', 'initialize']);
      expect(WebRTC.initialized, isFalse);
    }, variant: phones);
  });
  // These last: the app one opens looks at the phone's screen for the rest of the run, and a list of devices once asked
  // for is kept.
  wholeStart(TargetPlatform.android);

  testWidgets('Settings lists the devices before it’s ready, starting it the same way', (tester) async {
    answerPhone(tester);
    audioEngineReady = Completer<void>().future;
    final voice = VoiceController();
    expect(await voice.devices(input: true), isEmpty);
    expect(asked, ['initialize', 'getSources']);
    expect(_engine.first.arguments, _phoneSettings);
    await startAudioEngine(gameAudio: true); // its own turn comes later, and finds it running
    expect(asked.where((m) => m == 'initialize'), hasLength(1));
    await tester.pump(const Duration(seconds: 1));
    voice.dispose();
  }, variant: phones);
}
