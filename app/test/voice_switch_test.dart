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

class _Person extends Fake implements RemoteParticipant {
  @override
  String get identity => 'friend';
}

/// A call without a server: it's connected at once, and closes when told to.
class _Room extends Room {
  _Room(RoomOptions options, this.log) : super(roomOptions: options);
  final List<String> log;
  final closed = Completer<void>();
  LocalParticipant? _me;
  ClientProtocolVersion? protocol;

  @override
  LocalParticipant? get localParticipant => _me;

  @override
  ConnectionState get connectionState =>
      _me == null || closed.isCompleted ? ConnectionState.disconnected : ConnectionState.connected;

  @override
  Future<void> connect(
    String url,
    String token, {
    ConnectOptions? connectOptions,
    @Deprecated('') RoomOptions? roomOptions,
    @Deprecated('') FastConnectOptions? fastConnectOptions,
  }) async {
    log.add('connect');
    protocol = connectOptions?.clientProtocolVersion;
    // The voice server always says whether you may talk.
    final may = lk.ParticipantPermission(canSubscribe: true, canPublish: true, canPublishData: true);
    _me = await LocalParticipant.createFromInfo(
      room: this,
      info: lk.ParticipantInfo(sid: 'sid', identity: 'me', permission: may),
    );
  }

  @override
  Future<void> disconnect() => closed.future;
}

void main() {
  final messenger = TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  final log = <String>[];
  final rooms = <_Room>[];
  final announced = <String>[]; // what the others hear of your microphone
  Completer<void>? opening; // the microphone takes until then to open
  late VoiceController voice;

  setUp(() {
    log.clear();
    rooms.clear();
    opening = null;
    SharedPreferences.setMockInitialValues({});
    messenger.setMockMethodCallHandler(const MethodChannel('flutter.baseflow.com/permissions/methods'), (call) async {
      if (call.method == 'requestPermissions') return {for (final id in call.arguments as List) id: 1};
      return 1;
    });
    for (final name in ['FlutterWebRTC.Method', 'FlutterWebRTC.Event', 'destinova/mic', 'destinova/desktop']) {
      messenger.setMockMethodCallHandler(MethodChannel(name), (call) async {
        if (call.method == 'getSources') return {'sources': <Object>[]};
        if (call.method == 'getUserMedia') {
          log.add('microphone');
          await opening?.future;
          throw PlatformException(code: 'test', message: 'no microphone here');
        }
        return null;
      });
    }
  });

  tearDown(() => debugDefaultTargetPlatformOverride = null);

  Future<void> join(String id) => voice.join(_Api(), groupId: 'group', roomId: id, roomName: id, gameAudio: false);

  /// Lets everything that isn't waiting for something finish.
  Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 300));

  void start(TargetPlatform platform) {
    debugDefaultTargetPlatformOverride = platform;
    voice = VoiceController()
      ..makeRoom = (options) {
        final room = _Room(options, log);
        rooms.add(room);
        return room;
      };
    voice.onAnnounce = (id, {required micOff, required deafened}) => announced.add('$id ${micOff ? 'muted' : 'on'}');
    // Without the model that is downloaded first.
    voice.processing = voice.processing.copyWith(noiseEngine: 1);
  }

  /// In a call that closes slowly, and picking another room.
  Future<({Future<void> join})> switching(TargetPlatform platform) async {
    start(platform);
    await join('one');
    expect(voice.connected, isTrue);
    log.clear();
    voice.micOn = true; // the first call's microphone was refused above
    announced.clear();
    final second = join('two');
    await settle();
    return (join: second);
  }

  Future<void> hangUp() async {
    for (final room in rooms) {
      if (!room.closed.isCompleted) room.closed.complete();
    }
    await voice.leave();
    await settle();
  }

  for (final platform in [TargetPlatform.windows, TargetPlatform.macOS]) {
    test('a computer is in the next room while the last call closes, but its microphone waits (${platform.name})', () async {
      final second = await switching(platform);
      expect(log, ['connect']);
      expect(voice.connected, isTrue);
      expect(voice.connecting, isFalse);
      expect(announced, ['two on']);
      // Muting and unmuting meanwhile doesn't open it either.
      unawaited(voice.toggleMic());
      await settle();
      unawaited(voice.toggleMic());
      await settle();
      expect(log, ['connect']);
      rooms.first.closed.complete();
      await second.join;
      expect(log.first, 'connect');
      expect(log, contains('microphone'));
      await hangUp();
    });
  }

  test('a change that waited for the last call’s microphone doesn’t open the next one early', () async {
    start(TargetPlatform.windows);
    opening = Completer();
    unawaited(join('one'));
    await settle();
    expect(log, ['connect', 'microphone']);
    // Muting and unmuting wait for it to open.
    unawaited(voice.toggleMic());
    await settle();
    unawaited(voice.toggleMic());
    await settle();
    final second = join('two');
    await settle();
    log.clear();
    opening!.complete();
    await settle();
    expect(voice.connected, isTrue);
    expect(log, isEmpty);
    rooms.first.closed.complete();
    await second;
    expect(log, ['microphone']);
    await hangUp();
  });

  test('a mute is still told to the server when someone comes in before its turn', () async {
    final second = await switching(TargetPlatform.windows);
    unawaited(voice.toggleMic());
    await settle();
    rooms.last.events.emit(ParticipantConnectedEvent(participant: _Person()));
    await settle();
    rooms.first.closed.complete();
    await second.join;
    await settle();
    expect(announced, ['two on', 'two muted']);
    await hangUp();
  });

  test('hanging up while the last call closes never opens the microphone', () async {
    final second = await switching(TargetPlatform.windows);
    unawaited(voice.leave());
    await settle();
    rooms.first.closed.complete();
    await settle();
    rooms.last.closed.complete();
    await second.join;
    expect(log, ['connect']);
    expect(voice.connected, isFalse);
    await hangUp();
  });

  test('others in the call hear that the app takes no LiveKit data streams (packages/livekit_ffi)', () async {
    await switching(TargetPlatform.windows);
    expect(rooms.map((room) => room.protocol), everyElement(ClientProtocolVersion.v1));
    await hangUp();
  });

  for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
    test('a phone still closes the last call first (${platform.name})', () async {
      final second = await switching(platform);
      expect(log, isEmpty);
      expect(voice.connected, isFalse);
      rooms.first.closed.complete();
      await second.join;
      expect(log.first, 'connect');
      expect(voice.connected, isTrue);
      await hangUp();
    });
  }
}
