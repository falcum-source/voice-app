// The iPhone's screen extension hears whether anybody watches the screen you share (lib/screen_viewers.dart): with
// LiveKit's own publication, so what the voice server asks for reaches the encoder as in the app.
// ignore_for_file: implementation_imports, invalid_use_of_internal_member
import 'dart:convert';

import 'package:destinova/api.dart';
import 'package:destinova/voice.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:livekit_client/livekit_client.dart';
import 'package:livekit_client/src/internal/events.dart';
import 'package:livekit_client/src/proto/livekit_models.pb.dart' as lk;
import 'package:livekit_client/src/proto/livekit_rtc.pb.dart' as rtc;
import 'package:shared_preferences/shared_preferences.dart';

class _Api extends Api {
  _Api() : super('https://test.invalid');

  @override
  Future<VoicePass> voicePass(String roomId) async => VoicePass('url', 'token', roomId);
}

class _Room extends Room {
  _Room(RoomOptions options) : super(roomOptions: options);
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
    _me = await LocalParticipant.createFromInfo(room: this, info: lk.ParticipantInfo(sid: 'sid', identity: 'me'));
  }

  @override
  Future<void> disconnect() async {}
}

class _Stream extends Fake implements MediaStream {
  @override
  String get id => 'stream';
  @override
  String get ownerTag => 'local';
  @override
  Future<void> dispose() async {}
}

class _Media implements MediaStreamTrack {
  @override
  String get id => 'screen';
  @override
  String get kind => 'video';
  @override
  bool enabled = true;
  @override
  Future<void> stop() async {}
  @override
  Future<void> dispose() async {}
  @override
  dynamic noSuchMethod(Invocation invocation) => null; // its callbacks
}

class _Sender extends Fake implements RTCRtpSender {
  @override
  RTCRtpParameters parameters = RTCRtpParameters(encodings: [
    RTCRtpEncoding(rid: 'f', scaleResolutionDownBy: 1, maxFramerate: 30, maxBitrate: 5000000),
  ]);
  bool get active => parameters.encodings!.single.active;
  @override
  Future<bool> setParameters(RTCRtpParameters params) async {
    parameters = params;
    return true;
  }

  @override
  Future<List<StatsReport>> getStats() async => [];
}

class _Transceiver extends Fake implements RTCRtpTransceiver {
  @override
  final _Sender sender = _Sender();
}

class _Viewer extends Fake implements RemoteParticipant {
  @override
  String get identity => 'viewer';
}

void main() {
  final messenger = TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  final said = <bool>[]; // to the extension
  // One for all tests: what the app starts once (the voice library) goes on in the clock it started in.
  final clock = FakeAsync();

  setUp(() {
    said.clear();
    SharedPreferences.setMockInitialValues({});
    // No answer from the test's own engine, which the test's clock doesn't move.
    messenger.allMessagesHandler = (channel, handler, message) => handler?.call(message) ?? Future.value();
    messenger.setMockMethodCallHandler(const MethodChannel('flutter.baseflow.com/permissions/methods'), (call) async {
      if (call.method == 'requestPermissions') return {for (final id in call.arguments as List) id: 1};
      return 1;
    });
    for (final name in ['FlutterWebRTC.Method', 'FlutterWebRTC.Event', 'destinova/mic', 'destinova/audioRoutes']) {
      messenger.setMockMethodCallHandler(MethodChannel(name), (call) async {
        if (call.method == 'getUserMedia') throw PlatformException(code: 'test', message: 'no microphone here');
        return call.method == 'getSources' ? {'sources': <Object>[]} : null;
      });
    }
    messenger.setMockMethodCallHandler(const MethodChannel('destinova/stream'), (call) async {
      if (call.method == 'screenWatched') said.add(call.arguments as bool);
      return null;
    });
  });

  tearDown(() => messenger.allMessagesHandler = null);

  /// Sharing your screen in a call on [platform], under a clock the test moves.
  void sharing(
    TargetPlatform platform,
    void Function(FakeAsync time, VoiceController voice, _Room room, LocalVideoTrack screen) body,
  ) {
    debugDefaultTargetPlatformOverride = platform;
    try {
      clock.run((time) {
        late _Room room;
        final voice = VoiceController()..makeRoom = (options) => room = _Room(options);
        voice.processing = voice.processing.copyWith(noiseEngine: 1); // the model that isn't downloaded
        voice.join(_Api(), groupId: 'group', roomId: 'one', roomName: 'one', gameAudio: false);
        time.elapse(const Duration(seconds: 2));
        expect(voice.connected, isTrue, reason: voice.error);
        final screen = LocalVideoTrack(TrackSource.screenShareVideo, _Stream(), _Media(), const ScreenShareCaptureOptions())
          ..codec = 'h264'
          ..transceiver = _Transceiver();
        // The copy for who can't play H.264, as the SDK makes it once one is watching.
        final vp8 = _Sender();
        screen.simulcastCodecs['vp8'] = SimulcastTrackInfo(
          codec: 'vp8',
          mediaStreamTrack: _Media(),
          sender: vp8,
          encodings: vp8.parameters.encodings,
        );
        final me = room.localParticipant!;
        final published = LocalTrackPublication<LocalVideoTrack>(
          participant: me,
          info: lk.TrackInfo(sid: 'TR_screen', type: lk.TrackType.VIDEO, source: lk.TrackSource.SCREEN_SHARE),
          track: screen,
        );
        me.addTrackPublication(published);
        room.events.emit(LocalTrackPublishedEvent(participant: me, publication: published));
        time.flushMicrotasks();
        expect(voice.sharingScreen, isTrue);
        try {
          body(time, voice, room, screen);
        } finally {
          voice.leave();
          time.elapse(const Duration(seconds: 30));
        }
      });
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  }

  /// The voice server wants the shared screen in [codec], or in none.
  void asks(FakeAsync time, _Room room, String? codec, {String track = 'TR_screen'}) {
    room.engine.signalClient.events.emit(SignalSubscribedQualityUpdatedEvent(
      trackSid: track,
      subscribedQualities: const [],
      subscribedCodecs: [
        for (final name in ['h264', if (codec != null && codec != 'h264') codec])
          rtc.SubscribedCodec(
            codec: name,
            qualities: [rtc.SubscribedQuality(quality: lk.VideoQuality.HIGH, enabled: name == codec)],
          ),
      ],
    ));
    time.flushMicrotasks();
  }

  void announces(VoiceController voice, List<String> watching) => voice.heard(DataReceivedEvent(
    participant: _Viewer(),
    data: utf8.encode(jsonEncode({'micOff': false, 'deafened': false, 'watching': watching})),
    topic: 'voice-state',
  ));

  const minute = Duration(minutes: 1);

  test('nobody watching is said after a while, and again every five seconds', () {
    sharing(TargetPlatform.iOS, (time, voice, room, screen) {
      expect(said, isNotEmpty);
      expect(said, everyElement(isTrue)); // a new share counts as watched
      said.clear();
      asks(time, room, null);
      expect((screen.sender! as _Sender).active, isFalse);
      time.elapse(const Duration(seconds: 14));
      expect(said, isEmpty);
      time.elapse(const Duration(seconds: 6));
      expect(said, isNotEmpty);
      expect(said, everyElement(isFalse));
      said.clear();
      time.elapse(minute);
      expect(said, List.filled(12, false));
    });
  });

  test('somebody watching is said at once: heard from their app, and from the voice server', () {
    sharing(TargetPlatform.iOS, (time, voice, room, screen) {
      asks(time, room, null);
      time.elapse(minute);
      said.clear();
      announces(voice, ['me']);
      expect(said, [true]);
      time.elapse(const Duration(milliseconds: 150));
      asks(time, room, 'h264');
      expect((screen.sender! as _Sender).active, isTrue);
      expect(said, [true, true]);
      time.elapse(const Duration(milliseconds: 250));
      expect(said, [true, true, true]); // the encoder is on by now
      said.clear();
      time.elapse(minute);
      expect(said, List.filled(12, true)); // heals a message that got lost
      // They leave, and nobody says so in time for the next one: their app was closed.
      asks(time, room, null);
      time.elapse(minute);
      expect(said.last, isFalse);
      said.clear();
      asks(time, room, 'h264');
      expect(said, [true]);
    });
  });

  test('a viewer who gets another codec, and your own preview, count as watching', () {
    sharing(TargetPlatform.iOS, (time, voice, room, screen) {
      asks(time, room, null);
      time.elapse(minute);
      said.clear();
      asks(time, room, 'vp8');
      expect((screen.sender! as _Sender).active, isFalse);
      time.elapse(minute);
      expect(said, isNotEmpty);
      expect(said, everyElement(isTrue));
      asks(time, room, null);
      time.elapse(minute);
      expect(said.last, isFalse);
      said.clear();
      voice.setWatchingOwnScreen(true);
      expect(said, [true]);
      time.elapse(minute);
      expect(said, everyElement(isTrue));
      voice.setWatchingOwnScreen(false);
      time.elapse(minute);
      expect(said.last, isFalse);
    });
  });

  test('a reconnect counts as watched, and nothing is said during it', () {
    sharing(TargetPlatform.iOS, (time, voice, room, screen) {
      asks(time, room, null);
      time.elapse(minute);
      said.clear();
      room.events.emit(const RoomReconnectingEvent());
      time.flushMicrotasks();
      expect(voice.reconnecting, isTrue);
      time.elapse(minute);
      expect(said, isEmpty); // the extension is back at every picture after twelve seconds of this
      room.events.emit(const RoomReconnectedEvent());
      time.flushMicrotasks();
      expect(said, [true]);
      time.elapse(const Duration(seconds: 14));
      expect(said, [true]);
      time.elapse(minute);
      expect(said.last, isFalse);
    });
  });

  test('another track of yours and an ended share say nothing', () {
    sharing(TargetPlatform.iOS, (time, voice, room, screen) {
      asks(time, room, null);
      time.elapse(minute);
      said.clear();
      asks(time, room, 'h264', track: 'TR_camera');
      time.elapse(const Duration(seconds: 1));
      expect(said, everyElement(isFalse));
      asks(time, room, 'h264');
      voice.leave();
      time.flushMicrotasks();
      said.clear();
      time.elapse(minute);
      expect(said, isEmpty);
    });
  });

  for (final platform in [TargetPlatform.android, TargetPlatform.windows]) {
    test('only the iPhone has such an extension (${platform.name})', () {
      sharing(platform, (time, voice, room, screen) {
        asks(time, room, null);
        time.elapse(minute);
        asks(time, room, 'h264');
        voice.setWatchingOwnScreen(true);
        time.elapse(minute);
        expect(said, isEmpty);
      });
    });
  }
}
