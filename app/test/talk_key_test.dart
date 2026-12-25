// ignore_for_file: implementation_imports, invalid_use_of_internal_member
import 'dart:async';

import 'package:destinova/api.dart';
import 'package:destinova/voice.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:livekit_client/livekit_client.dart';
import 'package:livekit_client/src/proto/livekit_models.pb.dart' as lk;
import 'package:shared_preferences/shared_preferences.dart';

class _Api extends Api {
  _Api() : super('https://test.invalid');

  @override
  Future<VoicePass> voicePass(String roomId) async => VoicePass('url', 'token', roomId);
}

/// A call without a server, connected once [answer] is there.
class _Room extends Room {
  _Room(RoomOptions options, this.answer) : super(roomOptions: options);
  final Future<void> answer;
  LocalParticipant? _me;

  @override
  LocalParticipant? get localParticipant => _me;

  @override
  ConnectionState get connectionState => _me == null ? ConnectionState.disconnected : ConnectionState.connected;

  @override
  Future<void> connect(
    String url,
    String token, {
    ConnectOptions? connectOptions,
    @Deprecated('') RoomOptions? roomOptions,
    @Deprecated('') FastConnectOptions? fastConnectOptions,
  }) async {
    await answer;
    // The voice server always says whether you may talk.
    final may = lk.ParticipantPermission(canSubscribe: true, canPublish: true, canPublishData: true);
    _me = await LocalParticipant.createFromInfo(
      room: this,
      info: lk.ParticipantInfo(sid: 'sid', identity: 'me', permission: may),
    );
  }

  @override
  Future<void> disconnect() async => _me = null;
}

/// The Windows app hears the talk key only in a call: a mouse button heard anywhere holds up every movement of the
/// mouse. What the runner is told, and what it tells (windows/runner/desktop.cpp).
void main() {
  final messenger = TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  const desktop = MethodChannel('destinova/desktop');
  final keys = <(int, bool)>[]; // each talk key the runner was given, and whether it counts if it's held already
  final toggles = <Object?>[];
  late VoiceController voice;
  late Completer<void> answer;

  setUp(() async {
    keys.clear();
    toggles.clear();
    answer = Completer<void>()..complete();
    SharedPreferences.setMockInitialValues({'pttOn': true, 'pttKey': 5, 'pttKeyName': 'Mouse 4', 'muteKey': 0x77});
    for (final name in ['FlutterWebRTC.Method', 'FlutterWebRTC.Event', 'destinova/mic']) {
      messenger.setMockMethodCallHandler(MethodChannel(name), (call) async {
        if (call.method == 'getSources') return {'sources': <Object>[]};
        if (call.method == 'getUserMedia') throw PlatformException(code: 'test', message: 'no microphone here');
        return null;
      });
    }
    messenger.setMockMethodCallHandler(desktop, (call) async {
      final args = call.arguments;
      if (call.method == 'pushToTalkKey') keys.add((args['key'] as int, args['held'] as bool));
      if (call.method == 'toggleKeys') toggles.add(args);
      return null;
    });
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    voice = VoiceController()..makeRoom = (options) => _Room(options, answer.future);
    // Without the model that is downloaded first.
    voice.processing = voice.processing.copyWith(noiseEngine: 1);
    final settings = Completer<void>(); // the push-to-talk settings are there
    voice.addListener(() {
      if (voice.talkKey != null && !settings.isCompleted) settings.complete();
    });
    await settings.future;
  });

  tearDown(() async {
    await voice.leave();
    debugDefaultTargetPlatformOverride = null;
  });

  Future<void> join(String id) => voice.join(_Api(), groupId: 'group', roomId: id, roomName: id, gameAudio: false);

  /// The runner hears the talk key go [down] or up.
  Future<void> press(bool down) async => messenger.handlePlatformMessage(
    desktop.name,
    desktop.codec.encodeMethodCall(MethodCall('pushToTalk', down)),
    (_) {},
  );

  /// Whether your microphone would go out (there is none here, which mutes you).
  bool talking() {
    voice.micOn = true;
    return voice.sending;
  }

  test('the talk key is heard from joining on until you leave', () async {
    expect(voice.pushToTalk, isTrue);
    expect(keys, [(0, false)]);
    expect(toggles, hasLength(1));

    answer = Completer();
    final joining = join('one');
    expect(voice.connecting, isTrue);
    await pumpEventQueue();
    expect(keys, [(0, false), (5, true)], reason: 'before the microphone opens, and also when it is held already');
    await press(true);
    expect(talking(), isTrue);
    answer.complete();
    await joining;
    expect(voice.connected, isTrue);
    expect(talking(), isTrue);
    await press(false);

    await voice.leave();
    expect(keys, [(0, false), (5, true), (0, false)]);
    expect(toggles, hasLength(1), reason: 'the mute and deafen shortcuts work outside calls too');
  });

  test('leaving while holding the key lets go of it', () async {
    await join('one');
    await press(true);
    expect(talking(), isTrue);
    await voice.leave();
    expect(talking(), isFalse);
    // Let go of outside the call: nobody hears it, and the next call starts quiet.
    await join('two');
    expect(talking(), isFalse);
  });

  test('switching rooms while holding the key keeps talking', () async {
    await join('one');
    await press(true);
    keys.clear();
    final second = join('two');
    await pumpEventQueue();
    expect(keys.last, (5, true));
    // What the runner says then: the key is let go of for the first room, and held for the second.
    await press(false);
    await press(true);
    await second;
    expect(talking(), isTrue);
    await press(false);
    await Future<void>.delayed(VoiceController.releaseDelay);
    await pumpEventQueue();
    expect(talking(), isFalse);
  });

  test('a key picked in Settings counts from its next press, in a call only', () async {
    await voice.setPushToTalk(key: const TalkKey(6, 'Mouse 5'));
    expect(keys.last, (0, false));
    await join('one');
    expect(keys.last, (6, true));
    // Picked by pressing it: it's still down.
    await voice.setPushToTalk(key: const TalkKey(5, 'Mouse 4'));
    expect(keys.last, (5, false));
    await voice.setPushToTalk(on: false);
    expect(keys.last, (0, false));
    keys.clear();
    await voice.leave();
    await join('two');
    expect(keys, isEmpty, reason: 'without push to talk there is nothing to tell');
  });
}
