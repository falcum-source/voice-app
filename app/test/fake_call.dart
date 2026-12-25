// A call as the app has it, with LiveKit's own room, people and tracks: only the voice server and the voice engine
// (the plugin) are played here. For tests of what the app asks of them.
// ignore_for_file: implementation_imports, invalid_use_of_internal_member, deprecated_member_use
import 'dart:async';
import 'dart:convert';

import 'package:destinova/api.dart';
import 'package:destinova/audio_mode.dart' show audioEngineReady;
import 'package:destinova/voice.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc;
import 'package:livekit_client/livekit_client.dart';
import 'package:livekit_client/src/core/engine.dart';
import 'package:livekit_client/src/core/signal_client.dart';
import 'package:livekit_client/src/core/transport.dart';
import 'package:livekit_client/src/extensions.dart';
import 'package:livekit_client/src/internal/events.dart';
import 'package:livekit_client/src/proto/livekit_models.pb.dart' as lk;
import 'package:livekit_client/src/proto/livekit_rtc.pb.dart' as lk_rtc;
import 'package:livekit_client/src/support/region_url_provider.dart';
import 'package:livekit_client/src/support/websocket.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Api extends Api {
  _Api() : super('https://test.invalid');

  @override
  Future<VoicePass> voicePass(String roomId) async => VoicePass('url', 'token', roomId);
}

/// What goes to the voice server.
class _Socket extends LiveKitWebSocket {
  _Socket(this.call);
  final FakeCall call;

  @override
  void send(List<int> data) {
    if (call.dropped) return;
    final request = lk_rtc.SignalRequest.fromBuffer(data);
    if (request.hasTrackSetting()) call.settings.add(request.trackSetting);
    if (request.hasMute()) call._mutes[request.mute.sid] = request.mute.muted;
  }
}

class _Engine extends Engine {
  _Engine(this.call, RoomOptions options)
    : super(
        connectOptions: const ConnectOptions(),
        roomOptions: options,
        signalClient: SignalClient((uri, {options, headers, networkOptions}) async => _Socket(call)),
      );
  final FakeCall call;
  bool restarting = false;

  @override
  bool get isFullReconnectInProgress => restarting;

  @override
  List<lk.Codec>? get enabledPublishCodecs =>
      call.fast ? [for (final mime in ['audio/opus', 'video/VP8', 'video/H264']) lk.Codec(mime: mime)] : null;

  @override
  Future<void> connect(
    String url,
    String token, {
    ConnectOptions? connectOptions,
    RoomOptions? roomOptions,
    FastConnectOptions? fastConnectOptions,
    RegionUrlProvider? regionUrlProvider,
  }) async {
    if (call.sends) publisher = _Publisher(call);
    await signalClient.connect('ws://test.invalid', token, connectOptions: this.connectOptions, roomOptions: this.roomOptions);
    _joined();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    events.emit(const EngineConnectedEvent());
  }

  void _joined() => events.emit(EngineJoinResponseEvent(
    response: lk_rtc.JoinResponse(
      room: lk.Room(sid: 'RM_room', name: 'room'),
      participant: call._me,
      otherParticipants: [for (final person in call.people.values) person._info],
      serverVersion: call.serverVersion,
    ),
  ));

  @override
  Future<lk.TrackInfo> addTrack(lk_rtc.AddTrackRequest req) async {
    if (isClosed) {
      // You left: nobody answers, and LiveKit waits all the same.
      await Future<void>.delayed(const Duration(seconds: 20));
      throw TrackPublishException();
    }
    if (req.source == lk.TrackSource.CAMERA) await call.publishing?.call();
    await call.taking?.call(req.source.toLKType());
    if (publisher case _Publisher(:final pc) when pc.taken.containsValue('TR_me_${req.cid}')) {
      // It has that one already, and doesn't say so. LiveKit gives up on it.
      await Future<void>.delayed(const Duration(seconds: 20));
      throw TrackPublishException();
    }
    final sid = 'TR_me_${req.cid}';
    if (publisher case _Publisher(:final pc)) pc.taken[pc._leftOver(req) ?? req.cid] = sid;
    call._mutes[sid] = req.muted;
    return lk.TrackInfo(sid: sid, name: req.name, type: req.type, source: req.source, muted: req.muted);
  }

  @override
  Future<void> sendDataPacket(lk.DataPacket packet, {Reliability reliability = Reliability.lossy}) async {
    await call.sending?.call();
    call.packets.add(packet.user);
  }
}

/// The connection your own sound and pictures go out on.
class _Publisher extends Fake implements Transport {
  _Publisher(this.call);
  final FakeCall call;
  @override
  late final _Connection pc = _Connection(call);
  @override
  void setTrackBitrateInfo(TrackBitrateInfo info) {}
  @override
  Function(void) get negotiate => (_) {
    call.order.add('negotiate');
    pc.negotiate();
  };
  @override
  int get latestOfferId => pc._asked;
  @override
  bool isStaleAnswer(int offerId) => false;
  @override
  Future<void> setRemoteDescription(rtc.RTCSessionDescription sd, {int offerId = 0}) async {}
  @override
  Future<bool> dispose() async => true;
}

class _Connection extends Fake implements rtc.RTCPeerConnection {
  _Connection(this.call);
  final FakeCall call;
  final _sections = <String>[]; // what each is for, by its mid
  final taken = <String, String>{}; // what the voice server took: its number for each track
  Timer? _asking;
  bool _unanswered = false, _again = false;
  int _asked = 0; // how often the voice server was

  /// The track of a place that nobody asked for (any more): as ours does, the voice server gives the first one it knows
  /// to the next track of its kind, whose own place then goes nowhere.
  String? _leftOver(lk_rtc.AddTrackRequest req) {
    final kind = req.type == lk.TrackType.AUDIO ? 'audio' : 'video';
    final waiting = _places.where((p) => p.kind == kind && p.agreed && p.sending && !taken.containsKey(p.was)).map((p) => p.was);
    return waiting.contains(req.cid) ? null : waiting.firstOrNull;
  }

  /// LiveKit asks the voice server a moment later, once for all that changed meanwhile, and not before it has answered
  /// the last time.
  void negotiate() {
    _asking?.cancel();
    _asking = Timer(const Duration(milliseconds: 20), _ask);
  }

  void _ask() {
    if (_unanswered) {
      _again = true;
      return;
    }
    _unanswered = true;
    final asked = ++_asked;
    final data = _sections.isEmpty;
    if (data && call.dataFirst) _sections.add('application');
    for (final place in _places.where((p) => p.mid.isEmpty && !p.stopped)) {
      place.mid = '${_sections.length}';
      _sections.add(place.kind);
    }
    if (data && !call.dataFirst) _sections.add('application');
    final ending = _places.where((p) => p.stopped).toList();
    final going = _places.where((p) => p.mid.isNotEmpty).toList();
    final sending = {for (final place in going) if (place.sender.track != null && !place.stopped) place};
    Timer(call.answering, () {
      _unanswered = false;
      for (final place in going) {
        place
          ..agreed = true
          ..sending = sending.contains(place);
      }
      for (final place in ending) {
        place.gone = true;
      }
      if (_again) _ask();
      _again = false;
      if (identical((call._engine.publisher as _Publisher?)?.pc, this)) {
        call._engine.signalClient.events.emit(SignalAnswerEvent(sd: rtc.RTCSessionDescription('', 'answer'), offerId: asked));
      }
    });
  }

  Iterable<FakePlace> get _places => call.places.where((p) => p.connection == this && !p.gone);

  @override
  Future<rtc.RTCSessionDescription?> getLocalDescription() async => _sections.isEmpty
      ? null
      : rtc.RTCSessionDescription([
          'v=0\r\na=group:BUNDLE ${[for (var i = 0; i < _sections.length; i++) i].join(' ')}\r\n',
          for (final (mid, kind) in _sections.indexed) 'm=$kind 9 UDP/TLS/RTP/SAVPF 96\r\na=mid:$mid\r\na=sendonly\r\n',
        ].join(), 'offer');

  @override
  Future<rtc.RTCRtpTransceiver> addTransceiver({
    rtc.MediaStreamTrack? track,
    rtc.RTCRtpMediaType? kind,
    rtc.RTCRtpTransceiverInit? init,
  }) async {
    final sender = FakeSender(track, init?.sendEncodings ?? []);
    if (kind == rtc.RTCRtpMediaType.RTCRtpMediaTypeVideo) call.sent.add(sender);
    final place = FakePlace(this, sender, track!.kind!);
    call.places.add(place);
    return _Transceiver(call, place);
  }

  @override
  Future<bool> removeTrack(rtc.RTCRtpSender sender) async {
    final place = call.places.firstWhere((p) => p.sender == sender);
    if (place.stopped) throw 'Unable to RTCPeerConnection::removeTrack: sender not found';
    call.order.add('remove ${place.sender.track?.id}');
    place
      ..sender.track = null
      ..direction = rtc.TransceiverDirection.Inactive;
    return call.sent.remove(sender);
  }

  @override
  Future<List<rtc.RTCRtpSender>> getSenders() async =>
      [for (final place in _places) if (!place.stopped) place.sender];

  @override
  Future<List<rtc.RTCRtpTransceiver>> getTransceivers() async {
    await call.looking?.call();
    return [for (final place in _places) _Transceiver(call, place)..state];
  }

  @override
  Future<List<rtc.StatsReport>> getStats([rtc.MediaStreamTrack? track]) async {
    call.measured++;
    return [
      for (final (what, id, level) in [
        ('media-source', 'mic', call.loudness),
        ('inbound-rtp', 'voice', call.theirLoudness),
      ])
        rtc.StatsReport(id, what, 0, {'kind': 'audio', 'trackIdentifier': id, 'audioLevel': level}),
      rtc.StatsReport('picture', 'inbound-rtp', 0, {'kind': 'video'}),
    ];
  }
}

/// A place in your connection for something you send. With its track taken out it goes on holding the encoder, until
/// it's [stopped].
class FakePlace {
  FakePlace(this.connection, this.sender, this.kind) : was = sender.track?.id;
  final Object connection;
  final FakeSender sender;
  final String kind;

  /// The track it was made for.
  final String? was;
  String mid = '';
  var direction = rtc.TransceiverDirection.SendOnly;

  /// A stopped one is still listed until the voice server has answered: then it's [gone].
  bool stopped = false, gone = false;

  /// Whether the voice server knows of it: what's in it then goes out.
  bool agreed = false;

  /// Whether it had a track when the voice server last heard of it.
  bool sending = false;

  /// Whether there's still an encoder in it for nothing.
  bool get leftBehind => kind == 'video' && !stopped && sender.track == null;
}

class _Transceiver extends Fake implements rtc.RTCRtpTransceiver {
  _Transceiver(this.call, this._place) : mid = _place.mid;
  final FakeCall call;
  final FakePlace _place;
  @override
  FakeSender get sender => _place.sender;
  @override
  late final rtc.RTCRtpReceiver receiver = _Receiver(_Media('receives-${_place.was}', _place.kind));
  @override
  final String mid; // as it was when asked: LiveKit's own never learns it
  @override
  Future<rtc.TransceiverDirection> getDirection() async => state;

  /// The Windows plugin calls it "stoped", which its Dart side doesn't know: listing the places fails with it too.
  rtc.TransceiverDirection get state {
    if (!_place.stopped) return _place.direction;
    if (call.platform == TargetPlatform.windows) throw TypeError();
    return rtc.TransceiverDirection.Stopped;
  }
  @override
  Future<void> stop() async {
    await call.freeing?.call();
    // iOS finds it by its mid: the first one that has none, when it had none either.
    final place = call.platform == TargetPlatform.iOS
        ? call.places.firstWhere((p) => p.connection == _place.connection && !p.gone && p.mid == mid)
        : _place;
    call.order.add('stop ${place.was}');
    place.stopped = true;
  }

  @override
  Future<void> setCodecPreferences(List<rtc.RTCRtpCodecCapability> codecs) async {
    sender.codec = codecs.first.mimeType;
  }
}

class _Receiver extends Fake implements rtc.RTCRtpReceiver {
  _Receiver(this.track);
  @override
  final rtc.MediaStreamTrack track;
}

/// Something you send: a picture in [parameters]' copies.
class FakeSender extends Fake implements rtc.RTCRtpSender {
  FakeSender(this.track, List<rtc.RTCRtpEncoding> copies) : parameters = rtc.RTCRtpParameters(encodings: copies);
  @override
  rtc.MediaStreamTrack? track;
  String codec = '';
  @override
  rtc.RTCRtpParameters parameters;
  @override
  Future<bool> setParameters(rtc.RTCRtpParameters parameters) async => true;
  @override
  Future<List<rtc.StatsReport>> getStats() async => [];
  @override
  Future<void> replaceTrack(rtc.MediaStreamTrack? track) async => this.track = track;
}

class _Media extends Fake implements rtc.MediaStreamTrack {
  _Media(this.id, this.kind);
  @override
  final String id;
  @override
  final String kind;
  @override
  bool enabled = true;
  @override
  void Function()? onEnded;
  @override
  void Function()? onMute;
  @override
  void Function()? onUnMute;
  @override
  Future<void> stop() async {}
  @override
  Future<void> dispose() async {}
}

class _MediaStream extends Fake implements rtc.MediaStream {
  _MediaStream(this.id, this.track);
  @override
  final String id;
  final _Media track;
  @override
  String get ownerTag => 'remote';
  @override
  List<rtc.MediaStreamTrack> getTracks() => [track];
  @override
  List<rtc.MediaStreamTrack> getAudioTracks() => [if (track.kind == 'audio') track];
  @override
  List<rtc.MediaStreamTrack> getVideoTracks() => [if (track.kind == 'video') track];
  @override
  Future<void> dispose() async {}
}

/// Someone's camera, by itself.
VideoTrack fakeCamera(String id) {
  final media = _Media(id, 'video');
  return RemoteVideoTrack(TrackSource.camera, _MediaStream('stream-$id', media), media);
}

/// Someone else in the call, as the voice server has them.
class FakePerson {
  FakePerson(this.id, {Set<TrackSource> sends = const {TrackSource.microphone}, this.active = true}) : sends = {...sends};
  final String id;

  /// What they send. Change it and [FakeCall.update] them.
  final Set<TrackSource> sends;

  /// Whether their media connection is up (from then on they hear the others' messages).
  bool active;
  String get sid => 'PA_$id';
  String track(TrackSource source) => 'TR_${id}_${source.name}';

  static bool _sound(TrackSource source) =>
      source == TrackSource.microphone || source == TrackSource.screenShareAudio;

  lk.ParticipantInfo get _info => lk.ParticipantInfo(
    sid: sid,
    identity: id,
    name: id,
    state: active ? lk.ParticipantInfo_State.ACTIVE : lk.ParticipantInfo_State.JOINED,
    tracks: [
      for (final source in sends)
        lk.TrackInfo(
          sid: track(source),
          name: source.name,
          type: _sound(source) ? lk.TrackType.AUDIO : lk.TrackType.VIDEO,
          source: source.toPBType(),
          mimeType: _sound(source) ? 'audio/opus' : 'video/H264',
          width: _sound(source) ? 0 : 1280,
          height: _sound(source) ? 0 : 720,
          simulcast: source == TrackSource.camera,
        ),
    ],
  );
}

/// You in a call. [run] does everything in fake time; a widget test, which has its own, calls [start], [join] and
/// [stop] itself and says in [wait] how time passes.
class FakeCall {
  FakeCall(this.platform, {Future<void> Function(Duration duration)? wait}) {
    this.wait = wait ?? _wait;
  }

  /// For a widget test, in its own time.
  FakeCall.inWidgets(WidgetTester tester) : this(defaultTargetPlatform, wait: (duration) async {
    // Futures that Dart itself hands out only go on outside the test's time, a step for each turn (as in [run]).
    var left = duration;
    do {
      const small = Duration(milliseconds: 50);
      final step = left < small ? left : left > const Duration(seconds: 3) ? const Duration(seconds: 1) : small;
      await tester.pump(step);
      for (var i = 0; i < 12; i++) {
        await tester.runAsync(() async {});
        await tester.pump();
      }
      left -= step;
    } while (left > Duration.zero);
  });

  final TargetPlatform platform;
  late final Future<void> Function(Duration duration) wait;

  /// Who's in it besides you, by id.
  final people = <String, FakePerson>{};

  /// What the app told the voice server it wants of each track, the messages it sent the others, and the volumes it
  /// gave the voice engine (by track).
  final settings = <lk_rtc.UpdateTrackSettings>[];
  final packets = <lk.UserPacket>[];
  final volumes = <(String track, double volume)>[];

  /// What the app asked the microphone's clean-up in the phone's or Windows' own code (`destinova/mic`).
  final mic = <MethodCall>[];

  /// The video views the app made and still has: by their number, the stream each one draws.
  final pictures = <int, String>{};
  int _views = 0;

  /// Before a new view of a video is ready: to hold it back.
  Future<void> Function()? drawing;

  /// Set before joining, for a test of what you send yourself: your pictures then go out in [sent].
  bool sends = false;
  final sent = <FakeSender>[];

  /// Every place your connections had for something you send, and what was asked of them, in order: `remove` and `stop`
  /// with the track's id, and `negotiate`.
  final places = <FakePlace>[];
  final order = <String>[];

  /// Whether the connection was made before you sent anything, as the voice server mostly asks for: its first section
  /// is then for messages. Otherwise it's for the first thing you send.
  bool dataFirst = true;

  /// The voice server's, which it tells whoever joins.
  String serverVersion = '1.14.1';

  /// How long the voice server takes to answer a change in what you send.
  Duration answering = const Duration(milliseconds: 100);

  /// Before the places are listed, and before one is stopped: to hold it back, or to fail (throw).
  Future<void> Function()? looking, freeing;

  /// Before your camera starts, and before the voice server takes it: to hold it back, or to fail (throw).
  Future<void> Function()? filming, publishing;

  /// Before the voice server takes anything you send: to hold it back, or to fail (throw).
  Future<void> Function(TrackSource source)? taking;

  /// Whether the voice server lets you send before it has answered, as ours does: the sound can then be out before
  /// your app knows it was taken.
  bool fast = false;

  /// Before a camera has closed: to hold it back. Its picture stops at once.
  Future<void> Function()? closing;

  /// Before your microphone opens: to hold it back, or to fail (throw).
  Future<void> Function()? hearing;

  /// Whether the apps' own sound chain is there to keep the first moment of a microphone from being heard.
  bool guarded = false;

  /// Before the phone lets the app film (or hear): to hold it back.
  Future<void> Function()? permitting;

  /// The microphones and cameras that were stopped, by their track.
  final stopped = <String>{};

  /// Every camera the app opened, by its track, with what it asked for. [on] are those still filming.
  final cameras = <String, Map<Object?, Object?>>{};
  Set<String> get on => cameras.keys.toSet().difference(stopped);

  /// Everything the app opened (microphones, cameras, screens and their sounds), and what of it is still open.
  final opened = <String>[];
  Set<String> get open => opened.toSet().difference(stopped);

  final _off = <String>{}; // switched off (silent) by their track
  final _mutes = <String, bool>{}; // whether the voice server has each of your tracks as muted
  bool _voice = true; // the apps' own switch for your voice

  /// What the others hear and see of you now, by its track: open, on, and taken by the voice server.
  Set<String> get out => {
    for (final place in places)
      if (place.sender.track?.id case final id?
          when place.agreed && !place.stopped && !_off.contains(id) && !stopped.contains(id))
        if (place.connection case final _Connection pc when identical(pc, (_engine.publisher as _Publisher?)?.pc))
          if (pc.taken[place.was] case final sid? when _mutes[sid] != true) id,
  };

  /// How loud the connections say you are right now, and what you hear of the others (0-1), and how often the app asked.
  double loudness = 0, theirLoudness = 0;
  int measured = 0;

  /// The voice server says that someone ([FakePerson.sid], or `PA_me`) started or stopped speaking.
  Future<void> speaks(String sid, bool on) {
    _engine.signalClient.events.emit(
      SignalSpeakersChangedEvent(speakers: [lk.SpeakerInfo(sid: sid, level: on ? .5 : 0, active: on)]),
    );
    return pass();
  }

  /// Your microphones among them.
  Set<String> get heard => _voice ? out.where((id) => id.startsWith('mic')).toSet() : {};

  /// Whether Android's screen sharing service runs, and whether the iPhone records its screen.
  bool serving = false, recording = false;

  /// Before a message goes out: to hold it back, or to lose it (throw).
  Future<void> Function()? sending;

  /// The connection was lost and your app doesn't know yet: what it tells the voice server never gets there.
  bool dropped = false;

  /// Clears what was noted so far (not which tracks are wanted).
  void forget() {
    packets.clear();
    volumes.clear();
  }

  /// The last volume a track got.
  double? volume(String track) => volumes.where((v) => v.$1 == track).lastOrNull?.$2;

  /// Whether the voice server sends a track: it does until the app says otherwise.
  bool wanted(String track) => !(settings.where((s) => s.trackSids.contains(track)).lastOrNull?.disabled ?? false);

  int _opened = 0; // how often your microphone was

  late final VoiceController voice;
  late Room room;
  late _Engine _engine;

  // One for all tests: what the app starts once (the voice library) goes on in the clock it started in.
  static final _clock = FakeAsync();
  (Duration, Completer<void>)? _waiting;

  /// Joins with [people] there already, runs [body], and leaves.
  Future<void> run(Future<void> Function() body) async {
    debugDefaultTargetPlatformOverride = platform;
    mockChannels();
    var done = false;
    Object? wrong;
    StackTrace? where;
    _clock.run((_) async {
      try {
        start();
        await join();
        await body();
      } catch (e, stack) {
        wrong = e;
        where = stack;
      } finally {
        await stop();
        done = true;
      }
    });
    // Futures that Dart itself hands out (a cancelled subscription's) only move on outside the fake time, so that gets
    // its turn after every step.
    Future<void> settle() async {
      for (var i = 0; i < 12; i++) {
        _clock.flushMicrotasks();
        await null;
      }
    }

    var idle = 0;
    while (!done) {
      await settle();
      // Waits for something other than time: only [pass] moves that.
      if (_waiting == null && !done && ++idle > 1000) fail('the test awaits something that needs time to pass');
      if (_waiting case (final duration, final completer)) {
        _waiting = null;
        idle = 0;
        const step = Duration(milliseconds: 50);
        for (var left = duration; left > Duration.zero; left -= step) {
          _clock.elapse(left < step ? left : step);
          await settle();
        }
        completer.complete();
      }
    }
    debugDefaultTargetPlatformOverride = null;
    if (wrong != null) Error.throwWithStackTrace(wrong!, where!);
  }

  Future<void> _wait(Duration duration) {
    final completer = Completer<void>();
    _waiting = (duration, completer);
    return completer.future;
  }

  Future<void> pass([Duration duration = Duration.zero]) => wait(duration);

  void start() {
    audioEngineReady = Future.value(); // one of this test's own time
    voice = VoiceController()
      ..askToCapture = (() async => true)
      ..makeRoom = (options) {
        _engine = _Engine(this, options);
        return room = Room(roomOptions: options, engine: _engine);
      };
    voice.processing = voice.processing.copyWith(noiseEngine: 1); // the model that isn't downloaded
  }

  /// Asks for a room, without waiting until you're in.
  void enterRoom(String id) =>
      unawaited(voice.join(_Api(), groupId: 'group', roomId: id, roomName: id, gameAudio: false));

  Future<void> join({String id = 'one'}) async {
    enterRoom(id);
    await pass(const Duration(seconds: 2));
    expect(voice.connected, isTrue, reason: voice.error);
    // Their tracks arrive once you're in.
    for (final person in people.values) {
      await arrive(person);
    }
  }

  /// Hangs up and lets what is still going on end.
  Future<void> stop() async {
    unawaited(voice.leave());
    await pass(const Duration(seconds: 30));
  }

  /// Someone comes in: first they're known, then what they send arrives.
  Future<void> enter(FakePerson person) async {
    people[person.id] = person;
    await update(person);
    await arrive(person);
  }

  /// The voice server says what someone sends now.
  Future<void> update(FakePerson person) {
    _engine.signalClient.events.emit(SignalParticipantUpdateEvent(participants: [person._info]));
    return pass();
  }

  Future<void> exit(FakePerson person) {
    people.remove(person.id);
    final info = person._info..state = lk.ParticipantInfo_State.DISCONNECTED;
    _engine.signalClient.events.emit(SignalParticipantUpdateEvent(participants: [info]));
    return pass();
  }

  lk.ParticipantInfo get _me => lk.ParticipantInfo(
    sid: 'PA_me',
    identity: 'me',
    state: lk.ParticipantInfo_State.ACTIVE,
    permission: lk.ParticipantPermission(canSubscribe: true, canPublish: !_silenced, canPublishData: true),
  );
  bool _silenced = false;

  /// A moderator mutes you for everyone, or lets you speak again.
  Future<void> silence(bool silenced) {
    _silenced = silenced;
    if (silenced) {
      // It takes off what you send first.
      for (final sid in room.localParticipant!.trackPublications.keys) {
        _engine.signalClient.events.emit(SignalTrackUnpublishedEvent(trackSid: sid));
      }
    }
    _engine.signalClient.events.emit(SignalParticipantUpdateEvent(participants: [_me]));
    return pass();
  }

  /// The voice server takes you out of the call.
  Future<void> remove() {
    _engine.markClosed();
    _engine.events.emit(EngineDisconnectedEvent(reason: DisconnectReason.participantRemoved));
    return pass();
  }

  /// The sound and pictures someone sends arrive, or only [source]'s.
  Future<void> arrive(FakePerson person, {TrackSource? source}) async {
    for (final it in person.sends.toList()) {
      if (source != null && it != source) continue;
      final media = _Media(person.track(it), FakePerson._sound(it) ? 'audio' : 'video');
      _engine.events.emit(EngineTrackAddedEvent(
        track: media,
        stream: _MediaStream('${person.sid}|${media.id}', media),
        receiver: null,
      ));
      await pass();
    }
  }

  /// A message from someone's app.
  void say(FakePerson person, Map<String, Object?> state) {
    voice.heard(DataReceivedEvent(
      participant: room.getParticipantByIdentity(person.id) as RemoteParticipant,
      data: utf8.encode(jsonEncode(state)),
      topic: 'voice-state',
    ));
  }

  /// The connection drops and comes back. [full] starts over: everyone and everything arrives anew. [joined] is once the
  /// voice server knows you again, before LiveKit sends what's yours again.
  Future<void> reconnect({bool full = false, Future<void> Function()? meanwhile, Future<void> Function()? joined}) async {
    if (full) {
      _engine.restarting = true;
      _engine.events.emit(const EngineFullRestartingEvent());
    } else {
      _engine.events.emit(const EngineResumingEvent());
    }
    await pass(const Duration(seconds: 1));
    await meanwhile?.call();
    if (full) {
      sent.clear(); // went out on the connection that is gone
      if (sends) _engine.publisher = _Publisher(this);
      _engine._joined();
      await pass();
      await joined?.call();
      _engine.events.emit(const EngineRestartedEvent());
      await pass();
      _engine.restarting = false;
      for (final person in people.values) {
        await arrive(person);
      }
    } else {
      _engine.events.emit(const EngineResumedEvent());
    }
    await pass();
  }

  /// The iPhone starts or stops recording its screen, which it tells the app a moment later.
  Future<void> record(bool on) async {
    recording = on;
    if (!on) stopped.addAll(opened.where((id) => id.startsWith('screen'))); // nothing left to read
    await Future<void>.delayed(const Duration(milliseconds: 20));
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.handlePlatformMessage(
      'livekit_client',
      const StandardMethodCodec().encodeMethodCall(MethodCall('broadcastStateChanged', on)),
      (_) {},
    );
    // As LiveKit does on an iPhone.
    if (voice.connected) unawaited(room.localParticipant!.setScreenShareEnabled(on).then((_) {}, onError: (_) {}));
  }

  void mockChannels() {
    SharedPreferences.setMockInitialValues({});
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    // No answer from the test's own engine, which the test's clock doesn't move.
    messenger.allMessagesHandler = (channel, handler, message) => handler?.call(message) ?? Future.value();
    addTearDown(() => messenger.allMessagesHandler = null);
    messenger.setMockMethodCallHandler(const MethodChannel('flutter.baseflow.com/permissions/methods'), (call) async {
      if (call.method == 'requestPermissions') {
        await permitting?.call();
        return {for (final id in call.arguments as List) id: 1};
      }
      return 1;
    });
    messenger.setMockMethodCallHandler(const MethodChannel('livekit_client'), (call) async {
      if (call.method == 'broadcastRequestActivation' || call.method == 'broadcastRequestStop') {
        final on = call.method == 'broadcastRequestActivation';
        if (on || recording) unawaited(record(on));
        return true;
      }
      return call.method == 'setAudioProcessingOptions' ? {'code': 'applied'} : null;
    });
    for (final name in ['FlutterWebRTC.Method', 'FlutterWebRTC.Event', 'destinova/mic', 'destinova/desktop', 'destinova/audioRoutes', 'destinova/voice', 'destinova/screen']) {
      messenger.setMockMethodCallHandler(MethodChannel(name), (call) async {
        final args = call.arguments;
        if (name == 'destinova/mic') {
          mic.add(call);
          if (call.method == 'voice') _voice = args != false;
          if (call.method == 'settle') return guarded;
          if (call.method == 'screenSound') return args == true;
        }
        if (name == 'destinova/screen') {
          serving = call.method == 'start';
          return serving;
        }
        switch (call.method) {
          case 'mediaStreamTrackSetEnable':
            final id = (args as Map)['trackId'] as String;
            args['enabled'] == true ? _off.remove(id) : _off.add(id);
          case 'getRtpReceiverCapabilities' || 'getRtpSenderCapabilities' when sends:
            return {
              'codecs': [
                for (final codec in ['VP8', 'H264']) {'mimeType': 'video/$codec', 'clockRate': 90000, 'channels': 0, 'sdpFmtpLine': ''},
              ],
              'headerExtensions': <Object>[],
              'fecMechanisms': <Object>[],
            };
          case 'trackDispose':
            final id = (args as Map)['trackId'] as String;
            if (stopped.add(id) && cameras.containsKey(id)) await closing?.call();
            // An iPhone stops recording its screen once the app no longer takes it.
            if (platform == TargetPlatform.iOS && recording && id.startsWith('screen')) unawaited(record(false));
          case 'getUserMedia' when ((args as Map)['constraints'] as Map)['video'] is Map:
            await filming?.call();
            final id = 'camera${_opened++}';
            opened.add(id);
            cameras[id] = args['constraints']['video'] as Map;
            return {
              'streamId': 'stream-$id',
              'audioTracks': <Object>[],
              'videoTracks': [
                {'id': id, 'label': id, 'kind': 'video', 'enabled': true, 'settings': {'width': 1280, 'height': 720}},
              ],
            };
          case 'getDisplayMedia':
            final number = _opened++;
            Map<String, Object> media(String kind, String id) =>
                {'id': id, 'label': id, 'kind': kind, 'enabled': true, 'settings': <String, Object>{}};
            final sound = (args as Map)['constraints']['audio'] is Map;
            opened.addAll(['screen$number', if (sound) 'sound$number']);
            return {
              'streamId': 'stream-screen$number',
              'audioTracks': [if (sound) media('audio', 'sound$number')],
              'videoTracks': [media('video', 'screen$number')],
            };
          case 'getUserMedia':
            await hearing?.call();
            final id = 'mic${_opened++}';
            opened.add(id);
            return {
              'streamId': 'stream-$id',
              'audioTracks': [
                {'id': id, 'label': id, 'kind': 'audio', 'enabled': true, 'settings': <String, Object>{}},
              ],
              'videoTracks': <Object>[],
            };
          case 'getSources':
            return {'sources': <Object>[]};
          case 'createVideoRenderer':
            await drawing?.call();
            final id = ++_views;
            messenger.setMockMethodCallHandler(MethodChannel('FlutterWebRTC/Texture$id'), (_) async => null);
            pictures[id] = '';
            return {'textureId': id};
          case 'videoRendererSetSrcObject':
            pictures[(args as Map)['textureId'] as int] = args['streamId'] as String;
          case 'videoRendererDispose':
            pictures.remove((args as Map)['textureId']);
          case 'setVolume':
            volumes.add(((args as Map)['trackId'] as String, args['volume'] as double));
        }
        return null;
      });
    }
  }
}
