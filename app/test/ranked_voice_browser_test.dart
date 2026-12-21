@TestOn('browser')
library;

import 'package:destinova/api.dart';
import 'package:destinova/voice.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const port = int.fromEnvironment('RANKED_TEST_PORT');
  test(
    'two idle clients join real voice, keep mute, then return to standby',
    () async {
      const channel = MethodChannel('dev.fluttercommunity.plus/connectivity');
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (_) async => ['wifi']);
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      SharedPreferences.setMockInitialValues({});
      Future<VoiceController> start(String name) async {
        final api = Api('http://127.0.0.1:$port', device: 'device-$name');
        api.token = (await api.signUp('$name@example.com', name, 'password123'))!.$1;
        final voice = VoiceController();
        addTearDown(() => voice.leave());
        await voice.joinRankedTest(api, gameAudio: true);
        expect(voice.rankedWaiting, isTrue, reason: voice.error);
        expect(voice.roomId, isNull);
        return voice;
      }

      final a = await start('alice');
      final b = await start('bobby');
      a.micOn = false;
      Future<void> until(bool Function() check, int seconds) async {
        for (var i = 0; i < seconds * 5; i++) {
          if (check()) return;
          await Future<void>.delayed(const Duration(milliseconds: 200));
        }
        fail('Timed out. A ${a.roomName} ${a.error}, B ${b.roomName} ${b.error}');
      }

      await until(() => a.members.length == 2 && b.members.length == 2, 40);
      expect(a.roomId, b.roomId);
      expect(a.sending, isFalse);
      await until(() => a.rankedWaiting && b.rankedWaiting, 110);
      expect(a.sending, isFalse);
      expect(a.roomId, isNull);
      expect(b.roomId, isNull);
    },
    skip: port == 0 ? 'Run node tests/ranked-voice.mjs' : false,
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
