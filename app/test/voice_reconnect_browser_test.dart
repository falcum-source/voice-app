@TestOn('browser')
library;

import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:audioplayers/audioplayers.dart' show AudioCache;
import 'package:destinova/api.dart';
import 'package:destinova/sounds.dart';
import 'package:destinova/voice.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState, WidgetsBinding;
import 'package:livekit_client/livekit_client.dart' show LocalVideoTrack, Room;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:web/web.dart' as web;

// The chimes asked for, by asset. Nothing is played.
class _Chimes extends AudioCache {
  final played = <String>[];
  @override
  Future<String> loadPath(String fileName) async {
    played.add(fileName);
    throw StateError('silent');
  }
}

web.MediaStream _picture() {
  final canvas = web.HTMLCanvasElement()
    ..width = 320
    ..height = 180;
  (canvas.getContext('2d') as web.CanvasRenderingContext2D).fillRect(0, 0, 320, 180);
  return canvas.captureStream(5);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const token = String.fromEnvironment('LIVEKIT_TEST_TOKEN');
  // Someone else in the same room.
  const friendToken = String.fromEnvironment('LIVEKIT_TEST_FRIEND_TOKEN');
  const url = String.fromEnvironment('LIVEKIT_TEST_URL', defaultValue: 'ws://127.0.0.1:7880');
  test(
    'signal loss and full reconnect restore the current room and mute state',
    () async {
      // Flutter's browser test runner doesn't install the connectivity plugin.
      // LiveKit queries it for the client network label before opening its socket.
      const channel = MethodChannel('dev.fluttercommunity.plus/connectivity');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (_) async => ['wifi']);
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      SharedPreferences.setMockInitialValues({});
      final voice = VoiceController();
      addTearDown(() => voice.leave());
      await voice.join(
        Api('http://127.0.0.1'),
        groupId: 'qa',
        roomId: 'qa',
        roomName: 'qa',
        gameAudio: true,
        loadPass: () async => VoicePass(url, token, 'qa'),
      );
      expect(voice.connected, isTrue, reason: voice.error);
      await voice.toggleMic();
      for (final full in [false, true]) {
        final done = Completer<void>();
        var interrupted = false;
        void observe() {
          if (voice.reconnecting) interrupted = true;
          if (interrupted && !voice.reconnecting && !done.isCompleted) {
            done.complete();
          }
        }

        voice.addListener(observe);
        await voice.simulateReconnect(full: full);
        await done.future.timeout(const Duration(seconds: 30));
        voice.removeListener(observe);
        expect(voice.connected, isTrue);
        expect(voice.roomId, 'qa');
        expect(voice.sending, isFalse);
      }
    },
    skip: token.isEmpty ? 'Needs local LiveKit and LIVEKIT_TEST_TOKEN' : false,
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test(
    'a microphone the browser closed is opened again, or shown muted',
    () async {
      const channel = MethodChannel('dev.fluttercommunity.plus/connectivity');
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (_) async => ['wifi']);
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      SharedPreferences.setMockInitialValues({});
      // A microphone the test can pull out: every opening is a new track of a quiet tone.
      final opened = <web.MediaStreamTrack>[];
      var plugged = true;
      final context = web.AudioContext();
      final devices = web.window.navigator.mediaDevices as JSObject;
      devices['getUserMedia'] = ((JSAny? constraints) {
        if (!plugged) return Future<web.MediaStream>.error(StateError('NotFoundError')).toJS;
        final tone = context.createOscillator(), out = context.createMediaStreamDestination();
        tone.connect(out);
        tone.start();
        opened.add(out.stream.getAudioTracks().toDart.first);
        return Future.value(out.stream).toJS;
      }).toJS;
      addTearDown(() => devices.delete('getUserMedia'.toJS));
      // The page's clean-up goes on without its microphone, so nothing shows in the packets sent.
      final bridge = JSObject();
      bridge['start'] = ((web.MediaStreamTrack mic, JSObject settings) {
        final out = context.createMediaStreamDestination();
        context.createMediaStreamSource(web.MediaStream([mic].toJS)).connect(out);
        return Future.value(out.stream.getAudioTracks().toDart.first).toJS;
      }).toJS;
      bridge['stop'] = ((web.MediaStreamTrack sent) => sent.stop()).toJS;
      bridge['set'] = ((web.MediaStreamTrack sent, JSObject settings) {}).toJS;
      globalContext['destinovaNoise'] = bridge;
      addTearDown(() => globalContext.delete('destinovaNoise'.toJS));
      void unplug() => opened.last
        ..stop()
        ..dispatchEvent(web.Event('ended'));

      final errors = <String>[];
      final voice = VoiceController()..onMicError = errors.add;
      addTearDown(() => voice.leave());
      Future<void> opens(int times) async {
        for (var i = 0; i < 120 && opened.length < times; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
        expect(opened, hasLength(times));
        // Published before the next change.
        await Future<void>.delayed(const Duration(seconds: 1));
        expect(voice.sending, isTrue);
      }

      await voice.join(
        Api('http://127.0.0.1'),
        groupId: 'qa',
        roomId: 'qa',
        roomName: 'qa',
        gameAudio: true,
        loadPass: () async => VoicePass(url, token, 'qa'),
      );
      expect(voice.connected, isTrue, reason: voice.error);
      await opens(1);
      unplug();
      await opens(2);
      await voice.toggleMic();
      await voice.toggleMic();
      await opens(3);
      unplug();
      await opens(4);
      // Changing a setting reopens it, which fails this once.
      plugged = false;
      await voice.setProcessing(voice.processing.copyWith(echoCancellation: !voice.processing.echoCancellation));
      plugged = true;
      await opens(5);
      expect(errors, isEmpty);
      // Nothing left to open: shown muted, with the reason.
      plugged = false;
      unplug();
      for (var i = 0; i < 120 && voice.sending; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      expect(voice.sending, isFalse);
      expect(errors, hasLength(1));
    },
    skip: token.isEmpty ? 'Needs local LiveKit and LIVEKIT_TEST_TOKEN' : false,
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test(
    'a full reconnect plays no chimes for the people and streams still there',
    () async {
      const channel = MethodChannel('dev.fluttercommunity.plus/connectivity');
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (_) async => ['wifi']);
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      SharedPreferences.setMockInitialValues({});
      final chimes = _Chimes(), usual = AudioCache.instance;
      AudioCache.instance = chimes;
      addTearDown(() => AudioCache.instance = usual);
      for (final name in ['xyz.luan/audioplayers', 'xyz.luan/audioplayers.global']) {
        messenger.setMockMethodCallHandler(MethodChannel(name), (_) async => null);
        addTearDown(() => messenger.setMockMethodCallHandler(MethodChannel(name), null));
      }
      await Sounds.instance.init();
      final devices = web.window.navigator.mediaDevices as JSObject;
      devices['getDisplayMedia'] = ((JSAny? _) => Future.value(_picture()).toJS).toJS;
      debugDefaultTargetPlatformOverride = TargetPlatform.windows; // a phone's browser can't share
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      addTearDown(() => devices.delete('getDisplayMedia'.toJS));
      final friend = Room();
      addTearDown(friend.disconnect);
      await friend.connect(url, friendToken);
      await friend.localParticipant!.publishVideoTrack(await LocalVideoTrack.createScreenShareTrack());

      final voice = VoiceController();
      addTearDown(() => voice.leave());
      await voice.join(
        Api('http://127.0.0.1'),
        groupId: 'qa',
        roomId: 'qa',
        roomName: 'qa',
        gameAudio: true,
        loadPass: () async => VoicePass(url, token, 'qa'),
      );
      expect(voice.connected, isTrue, reason: voice.error);
      await Future<void>.delayed(const Duration(seconds: 3));
      expect(voice.screens, hasLength(1));
      chimes.played.clear();
      final back = Completer<void>();
      var interrupted = false;
      voice.addListener(() {
        if (voice.reconnecting) interrupted = true;
        if (interrupted && !voice.reconnecting && !back.isCompleted) back.complete();
      });
      // The connection takes a few tries to come back.
      final normal = globalContext['WebSocket'];
      addTearDown(() => globalContext['WebSocket'] = normal);
      globalContext.callMethod('eval'.toJS, '''{
        const Real = WebSocket;
        let failing = 3;
        WebSocket = function (url) { return new Real(failing-- > 0 ? 'ws://127.0.0.1:1' : url); };
      }'''.toJS);
      await voice.simulateReconnect(full: true);
      await back.future.timeout(const Duration(seconds: 30));
      await Future<void>.delayed(const Duration(seconds: 1));
      // Something else of theirs comes on: their stream isn't a new one.
      devices['getUserMedia'] = ((JSAny? _) => Future.value(_picture()).toJS).toJS;
      addTearDown(() => devices.delete('getUserMedia'.toJS));
      await friend.localParticipant!.publishVideoTrack(await LocalVideoTrack.createCameraTrack());
      await Future<void>.delayed(const Duration(seconds: 3));
      expect(voice.screens, hasLength(1));
      expect(chimes.played, isEmpty);
      await friend.disconnect();
      await Future<void>.delayed(const Duration(seconds: 1));
      expect(chimes.played, ['sounds/leave.wav']);
    },
    skip: token.isEmpty || friendToken.isEmpty
        ? 'Needs local LiveKit, LIVEKIT_TEST_TOKEN and LIVEKIT_TEST_FRIEND_TOKEN'
        : false,
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test(
    'the camera goes off when a phone app was left while it was starting',
    () async {
      const channel = MethodChannel('dev.fluttercommunity.plus/connectivity');
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (_) async => ['wifi']);
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      SharedPreferences.setMockInitialValues({});
      final voice = VoiceController();
      addTearDown(() => voice.leave());
      await voice.join(
        Api('http://127.0.0.1'),
        groupId: 'qa',
        roomId: 'qa',
        roomName: 'qa',
        gameAudio: true,
        loadPass: () async => VoicePass(url, token, 'qa'),
      );
      expect(voice.connected, isTrue, reason: voice.error);
      final opening = Completer<void>();
      final devices = web.window.navigator.mediaDevices as JSObject;
      devices['getUserMedia'] = ((JSAny? _) => opening.future.then((_) => _picture()).toJS).toJS;
      addTearDown(() => devices.delete('getUserMedia'.toJS));
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      void leave() => [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
      ].forEach(WidgetsBinding.instance.handleAppLifecycleStateChanged);
      void comeBack() => [
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ].forEach(WidgetsBinding.instance.handleAppLifecycleStateChanged);

      final first = voice.setCamera(true);
      leave();
      opening.complete();
      expect(await first, isNull);
      expect(voice.cameraOn, isFalse);
      // Turned on again once back.
      comeBack();
      expect(await voice.setCamera(true), isNull);
      expect(voice.cameraOn, isTrue);
      leave();
      await Future<void>.delayed(const Duration(seconds: 1));
      expect(voice.cameraOn, isFalse);
      comeBack();
    },
    skip: token.isEmpty ? 'Needs local LiveKit and LIVEKIT_TEST_TOKEN' : false,
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
