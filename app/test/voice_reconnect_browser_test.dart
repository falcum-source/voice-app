@TestOn('browser')
library;

import 'dart:async';

import 'package:destinova/api.dart';
import 'package:destinova/voice.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const token = String.fromEnvironment('LIVEKIT_TEST_TOKEN');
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
        loadPass: () async => VoicePass('ws://127.0.0.1:7880', token, 'qa'),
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
}
