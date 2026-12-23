// Use the pinned SDK's real publication and record its local signaling messages.
// ignore_for_file: implementation_imports, invalid_use_of_internal_member

import 'package:destinova/screen_playback.dart';
import 'package:destinova/screen_sound_room.dart' show keepUnseenOff, syncTrackStats;
import 'package:destinova/ui/screen_share.dart';
import 'package:destinova/ui/theme.dart' show Appearance;
import 'package:destinova/ui/window_active.dart';
import 'package:destinova/voice.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' show MediaStream, MediaStreamTrack;
import 'package:livekit_client/livekit_client.dart';
import 'package:livekit_client/src/core/engine.dart';
import 'package:livekit_client/src/core/signal_client.dart';
import 'package:livekit_client/src/proto/livekit_models.pb.dart' as model;
import 'package:livekit_client/src/proto/livekit_rtc.pb.dart' as signal;
import 'package:livekit_client/src/stats/stats.dart';
import 'package:livekit_client/src/support/websocket.dart';
import 'package:livekit_client/src/widgets/video_track_renderer_common.dart'
    show videoTrackRendererPlatformViewOverride;

class _Socket extends LiveKitWebSocket {
  final updates = <signal.UpdateTrackSettings>[];
  @override
  void send(List<int> data) {
    final request = signal.SignalRequest.fromBuffer(data);
    if (request.hasTrackSetting()) updates.add(request.trackSetting);
  }
}

class _Engine extends Fake implements Engine {
  _Engine(_Socket socket) : signalClient = SignalClient((uri, {options, headers, networkOptions}) async => socket);
  @override
  final SignalClient signalClient;
}

class _Room extends Fake implements Room {
  _Room(_Socket socket) : engine = _Engine(socket);
  @override
  final _Engine engine;
  @override
  final roomOptions = const RoomOptions(adaptiveStream: true);
}

class _Participant extends Fake implements RemoteParticipant {
  _Participant(this.room);
  @override
  final _Room room;
}

class _Stream extends Fake implements MediaStream {
  _Stream(this.id);
  @override
  final String id;
  @override
  String get ownerTag => 'remote';
}

class _Media extends Fake implements MediaStreamTrack {
  _Media(this.id);
  @override
  final String id;
  @override
  bool enabled = true;
  @override
  Future<void> stop() async {}
}

RemoteVideoTrack _track(String id) => RemoteVideoTrack(TrackSource.screenShareVideo, _Stream(id), _Media(id));

class _MonitoredScreen extends RemoteVideoTrack {
  _MonitoredScreen() : super(TrackSource.screenShareVideo, _Stream('screen'), _Media('screen'));

  int reads = 0;
  @override
  Future<bool> monitorStats() async {
    reads++;
    return true;
  }
}

class _Call extends Fake with ChangeNotifier implements VoiceController {
  _Call(this.phoneScreens);
  @override
  final PhoneScreenPlayback phoneScreens;
  @override
  StreamView streamViewOf(String userId) => StreamView.auto;
}

void main() {
  final messenger = TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  const player = MethodChannel('destinova/screenPlayer');
  setUp(() {
    messenger.setMockMethodCallHandler(player, (_) async => null);
    messenger.setMockMethodCallHandler(const MethodChannel('FlutterWebRTC.Event'), (_) async => null);
  });

  Future<void> active(bool visible) => messenger.handlePlatformMessage(
    player.name,
    const StandardMethodCodec().encodeMethodCall(MethodCall('active', visible)),
    (_) {},
  );

  test('phones ask for layered H.264 where available, without inventing support or changing desktop', () {
    const formats = ['h265', 'h264', 'av1', 'vp8', 'h264'];
    expect(screenPlaybackCodecs(formats, mobile: true), ['h264', 'vp8']);
    expect(screenPlaybackCodecs(formats, mobile: false), ['av1', 'h264', 'h265', 'vp8']);
    expect(screenPlaybackCodecs(['vp8', 'h265'], mobile: true), ['h265', 'vp8']);
    expect(screenPlaybackCodecs([], mobile: true), isEmpty);
  });

  test('a still screen, gaps, one bad reading and reset counters never trigger a drop', () {
    final pressure = PlaybackPressure();
    void sample(int at, int? decoded, int? dropped) {
      expect(
        pressure.sample(
          Duration(seconds: at),
          decoded: decoded,
          dropped: dropped,
        ),
        isFalse,
      );
      expect(pressure.limited, isFalse);
    }

    sample(0, 0, 0);
    sample(2, 50, 10);
    sample(4, 110, 10);
    sample(6, 111, 11);
    sample(8, 112, 12);
    sample(10, 160, 24);
    sample(12, 0, 0);
    sample(14, 50, 10);
    sample(30, 200, 80);
    sample(32, null, null);
    sample(34, 400, 180);
  });

  test('a picture that is not on screen is refused again after the server switched it back on', () async {
    final socket = _Socket();
    final peer = _Participant(_Room(socket));
    final signalClient = peer.room.engine.signalClient;
    await signalClient.connect(
      'wss://example.invalid',
      'test',
      connectOptions: const ConnectOptions(),
      roomOptions: peer.room.roomOptions,
    );
    final publication = RemoteTrackPublication<RemoteVideoTrack>(
      participant: peer,
      info: model.TrackInfo(sid: 'screen', type: model.TrackType.VIDEO, source: model.TrackSource.SCREEN_SHARE),
    );
    keepUnseenOff(publication); // Not here yet: nothing to refuse.
    expect(socket.updates, isEmpty);
    await publication.updateTrack(_track('screen'));
    final first = socket.updates.length;
    keepUnseenOff(publication);
    expect(socket.updates.length, first + 1);
    expect(socket.updates.last.disabled, isTrue);
    await publication.enable(); // Watched: never switched off.
    final watched = socket.updates.length;
    keepUnseenOff(publication);
    expect(socket.updates.length, watched);
    expect(socket.updates.last.disabled, isFalse);
    await publication.dispose();
    await signalClient.dispose();
  });

  test('a phone browser follows tab visibility without opening a native player', () async {
    final shown = ValueNotifier(true);
    final track = _track('web');
    final calls = <String>[];
    var changed = 0;
    messenger.setMockMethodCallHandler(player, (call) async {
      calls.add(call.method);
      return null;
    });
    final playback = PhoneScreenPlayback(shown, () => changed++, systemPlayer: false);
    playback.select(track);
    shown.value = false;
    expect(playback.inline.value, isFalse);
    shown.value = true;
    expect(playback.inline.value, isTrue);
    playback.select(null);
    shown.value = false;
    expect(changed, 4, reason: 'release the listener when the user stops watching');
    expect(calls, isEmpty);
    await track.dispose();
  });

  testWidgets('only a visible tile or full screen needs decoder statistics', (tester) async {
    final peer = _Participant(_Room(_Socket()));
    final track = _MonitoredScreen();
    final publication = RemoteTrackPublication<RemoteVideoTrack>(
      participant: peer,
      info: model.TrackInfo(sid: 'screen', type: model.TrackType.VIDEO, source: model.TrackSource.SCREEN_SHARE),
    );
    await publication.updateTrack(track);
    final shown = ValueNotifier(true);
    late final PhoneScreenPlayback playback;
    playback = PhoneScreenPlayback(shown, () {
      playback.apply(publication, watching: true, preference: null, heat: 0);
    });
    // The SDK starts the track after announcing the subscription.
    syncTrackStats(track);
    await track.start();
    playback.select(track);
    final preview = playback.show(track, ScreenSurface.preview);
    await tester.pump();
    await tester.pump(const Duration(seconds: 4));
    expect(track.reads, 0);
    final tile = playback.show(track, ScreenSurface.tile);
    await tester.pump();
    syncTrackStats(track); // An unmute must keep the active monitor.
    await tester.pump(const Duration(seconds: 4));
    expect(track.reads, 2);
    await active(true);
    await tester.pump(const Duration(seconds: 6));
    expect(track.reads, 2);
    shown.value = false;
    await active(false);
    await tester.pump(const Duration(seconds: 6));
    expect(track.reads, 2);
    shown.value = true;
    await tester.pump(const Duration(seconds: 4));
    expect(track.reads, 4);
    final full = playback.show(track, ScreenSurface.fullScreen);
    tile();
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    expect(track.reads, 5);
    full();
    await tester.pump();
    await tester.pump(const Duration(seconds: 4));
    expect(track.reads, 5);
    expect(track.isActive, isTrue);
    preview();
    playback.select(null);
    await tester.pump();
    // Let the SDK close its real event streams outside the fake timer zone.
    await tester.runAsync(() async {
      await publication.dispose().timeout(const Duration(seconds: 5));
      await peer.room.engine.signalClient.dispose().timeout(const Duration(seconds: 5));
    });
    expect(track.isActive, isFalse);
    expect(track.events.isDisposed, isTrue);
    shown.dispose();
  }, variant: const TargetPlatformVariant({TargetPlatform.android, TargetPlatform.iOS}));

  test('phone subscriptions follow visible tracks, heat, preferences and the system player', () async {
    final socket = _Socket();
    final peer = _Participant(_Room(socket));
    final signalClient = peer.room.engine.signalClient;
    await signalClient.connect(
      'wss://example.invalid',
      'test',
      connectOptions: const ConnectOptions(),
      roomOptions: peer.room.roomOptions,
    );
    Future<RemoteTrackPublication<RemoteVideoTrack>> publish(String sid) async {
      final publication = RemoteTrackPublication<RemoteVideoTrack>(
        participant: peer,
        info: model.TrackInfo(sid: sid, type: model.TrackType.VIDEO, source: model.TrackSource.SCREEN_SHARE),
      );
      await publication.updateTrack(_track(sid));
      return publication;
    }

    final a = await publish('a'), b = await publish('b');
    final shown = ValueNotifier(true);
    var heat = 0;
    VideoQuality? preference;
    var watching = true;
    late final PhoneScreenPlayback playback;
    void refresh() {
      playback.apply(a, watching: watching, preference: preference, heat: heat);
      playback.apply(b, watching: true, preference: null, heat: heat);
    }

    playback = PhoneScreenPlayback(shown, refresh);
    playback.select(a.track);
    expect([a.enabled, b.enabled], [false, false]);
    final hide = playback.show(a.track!, ScreenSurface.tile);
    await Future<void>.delayed(Duration.zero);
    expect(a.enabled, isTrue);
    expect(socket.updates.last.quality, model.VideoQuality.MEDIUM);
    final sent = socket.updates.length;
    refresh();
    expect(socket.updates, hasLength(sent));
    Future<void> stats(int decoded, int dropped) async {
      final stats = VideoReceiverStats('a', decoded)
        ..framesDecoded = decoded
        ..framesDropped = dropped;
      a.track!.events.emit(VideoReceiverStatsEvent(stats: stats, currentBitrate: 100));
      await Future<void>.delayed(Duration.zero);
    }

    await stats(0, 0);
    await stats(54, 6);
    expect(a.videoQuality, VideoQuality.MEDIUM);
    await stats(108, 12);
    expect(a.videoQuality, VideoQuality.LOW);
    for (var i = 1; i <= 5; i++) {
      await stats(108 + i * 60, 12);
      expect(a.videoQuality, VideoQuality.LOW);
    }
    await stats(468, 12);
    expect(a.videoQuality, VideoQuality.MEDIUM);
    heat = 1;
    refresh();
    expect(a.videoQuality, VideoQuality.LOW);
    final exitFullScreen = playback.show(a.track!, ScreenSurface.fullScreen);
    await Future<void>.delayed(Duration.zero);
    expect(a.videoQuality, VideoQuality.MEDIUM);
    exitFullScreen();
    heat = 0;
    final close = playback.show(b.track!, ScreenSurface.tile);
    await Future<void>.delayed(Duration.zero);
    expect([a.videoQuality, b.videoQuality], [VideoQuality.LOW, VideoQuality.LOW]);
    close();
    await Future<void>.delayed(Duration.zero);
    expect(b.enabled, isFalse);
    expect(a.videoQuality, VideoQuality.MEDIUM);
    preference = VideoQuality.HIGH;
    for (final (level, quality) in [
      (0, VideoQuality.HIGH),
      (1, VideoQuality.MEDIUM),
      (2, VideoQuality.LOW),
      (3, VideoQuality.LOW),
      (1, VideoQuality.MEDIUM),
      (0, VideoQuality.HIGH),
    ]) {
      heat = level;
      refresh();
      expect(a.videoQuality, quality);
    }
    preference = VideoQuality.LOW;
    heat = 1;
    refresh();
    expect(a.videoQuality, VideoQuality.LOW);

    // Pausing the system does not guarantee a Flutter layout or dispose.
    shown.value = false;
    expect(a.enabled, isFalse);
    await active(true);
    expect(playback.inline.value, isFalse);
    expect([a.enabled, b.enabled], [true, false]);
    expect(a.videoQuality, VideoQuality.LOW);
    playback.select(b.track);
    expect([a.enabled, b.enabled], [false, true]);
    await Future<void>.delayed(const Duration(seconds: 2));
    expect(b.enabled, isTrue, reason: 'adaptive stream must not turn off native PiP');
    await active(false);
    expect([a.enabled, b.enabled], [false, false]);
    shown.value = true;
    expect([a.enabled, b.enabled], [true, false]);
    hide();
    final hideMini = playback.show(a.track!, ScreenSurface.preview);
    heat = 0;
    preference = VideoQuality.HIGH;
    await Future<void>.delayed(Duration.zero);
    expect(a.videoQuality, VideoQuality.LOW);
    watching = false;
    refresh();
    expect(a.enabled, isFalse);
    hideMini();
    playback.select(null);
    await Future<void>.delayed(Duration.zero);
    await a.dispose();
    await b.dispose();
    await signalClient.dispose();
  });

  testWidgets('what Android’s small window covers is not seen, while its stream keeps playing', (tester) async {
    final android = defaultTargetPlatform == TargetPlatform.android;
    watchWindowActive();
    Future<void> state(AppLifecycleState state) async {
      tester.binding.handleAppLifecycleStateChanged(state);
      await tester.pump();
    }

    final onlyInFront = Appearance.instance.effectsOnlyInFront;
    addTearDown(() {
      inSystemPlayer.value = false;
      Appearance.instance.effectsOnlyInFront = onlyInFront;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    });
    await state(AppLifecycleState.resumed);
    final socket = _Socket();
    final peer = _Participant(_Room(socket));
    await tester.runAsync(
      () => peer.room.engine.signalClient.connect(
        'wss://example.invalid',
        'test',
        connectOptions: const ConnectOptions(),
        roomOptions: peer.room.roomOptions,
      ),
    );
    final publication = RemoteTrackPublication<RemoteVideoTrack>(
      participant: peer,
      info: model.TrackInfo(sid: 'screen', type: model.TrackType.VIDEO, source: model.TrackSource.SCREEN_SHARE),
    );
    await publication.updateTrack(_track('screen'));
    late final PhoneScreenPlayback playback;
    playback = PhoneScreenPlayback(windowShown, () {
      playback.apply(publication, watching: true, preference: null, heat: 0);
    });
    playback.select(publication.track);
    final hide = playback.show(publication.track!, ScreenSurface.tile);
    await tester.pump();
    expect((publication.enabled, publication.videoQuality), (true, VideoQuality.MEDIUM));
    // Sliding role names that may move behind other windows.
    Appearance.instance.effectsOnlyInFront = false;
    final names = SlowClock(const Duration(seconds: 4), effect: true);
    var ticks = 0;
    void tick() => ticks++;
    names.addListener(tick);
    addTearDown(() => names.removeListener(tick));
    bool still() => socket.updates.any((u) => u.disabled);
    List<bool> seen() => [windowActive.value, windowShown.value];

    socket.updates.clear();
    await state(AppLifecycleState.inactive);
    expect(seen(), [true, true]);
    await active(true);
    await tester.pump();
    expect(seen(), [!android, !android]);
    expect(playback.inline.value, isFalse);
    expect((publication.enabled, publication.videoQuality, still()), (true, VideoQuality.LOW, false));
    ticks = 0;
    await tester.pump(const Duration(seconds: 1));
    expect(ticks, android ? 0 : greaterThan(0));

    // The phone is locked and unlocked: the app is behind, then the small window is back.
    if (android) {
      await state(AppLifecycleState.hidden);
      await state(AppLifecycleState.paused);
      await active(false);
      expect(seen(), [false, false]);
      await active(true);
      await state(AppLifecycleState.hidden);
      await state(AppLifecycleState.inactive);
      expect(seen(), [false, false]);
      expect(publication.enabled, isTrue);
      socket.updates.clear();
    }

    await active(false);
    await state(AppLifecycleState.resumed);
    expect(seen(), [true, true]);
    expect(playback.inline.value, isTrue);
    expect((publication.enabled, publication.videoQuality, still()), (true, VideoQuality.MEDIUM, false));
    ticks = 0;
    await tester.pump(const Duration(seconds: 1));
    expect(ticks, greaterThan(0));

    // Android's word that it's over got lost: a touch says so too.
    await active(true);
    await tester.tapAt(const Offset(10, 10));
    expect(seen(), [true, true]);
    // The share ends in the small window.
    await active(true);
    hide();
    playback.select(null);
    // Android closes that window next. Until it has, it still covers the app.
    expect(seen(), [!android, !android]);
    for (final next in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]) {
      await state(next);
      if (android) expect(seen(), [false, false]);
    }
    for (final next in [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
      await state(next);
    }
    expect(seen(), [true, true]);
    // Or you open the app from it at that very moment.
    playback.select(publication.track);
    await active(true);
    playback.select(null);
    expect(seen(), [!android, !android]);
    await active(false);
    expect(seen(), [true, true]);
    names.removeListener(tick);
    await tester.pump();
    await tester.runAsync(() async {
      await publication.dispose().timeout(const Duration(seconds: 5));
      await peer.room.engine.signalClient.dispose().timeout(const Duration(seconds: 5));
    });
    await tester.pump(const Duration(minutes: 1));
  }, variant: const TargetPlatformVariant({TargetPlatform.android, TargetPlatform.iOS}));

  testWidgets('the phone keeps one renderer through resize, yields to PiP and follows track replacement', (
    tester,
  ) async {
    final ios = defaultTargetPlatform == TargetPlatform.iOS;
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.resetDevicePixelRatio);
    videoTrackRendererPlatformViewOverride = (mode) => mode == VideoRenderMode.platformView;
    addTearDown(() => videoTrackRendererPlatformViewOverride = null);
    final views = <int, String>{};
    var created = 0;
    messenger.setMockMethodCallHandler(SystemChannels.platform_views, (call) async {
      if (call.method == 'create') {
        expect(ios, isTrue);
        expect(call.arguments['viewType'], 'rtc_video_platform_view');
        final id = call.arguments['id'] as int;
        created++;
        messenger.setMockMethodCallHandler(MethodChannel('FlutterWebRTC/PlatformViewId$id'), (_) async => null);
      }
      return null;
    });
    messenger.setMockMethodCallHandler(const MethodChannel('FlutterWebRTC.Method'), (call) async {
      switch (call.method) {
        case 'videoPlatformViewRendererSetSrcObject':
          views[call.arguments['viewId'] as int] = call.arguments['streamId'] as String;
        case 'videoPlatformViewRendererDispose':
          views.remove(call.arguments['viewId']);
        case 'createVideoRenderer':
          if (ios) fail('iOS screen shares should not create a CPU-converted texture');
          final id = ++created;
          messenger.setMockMethodCallHandler(MethodChannel('FlutterWebRTC/Texture$id'), (_) async => null);
          return {'textureId': id};
        case 'videoRendererSetSrcObject':
          views[call.arguments['textureId'] as int] = call.arguments['streamId'] as String;
        case 'videoRendererDispose':
          views.remove(call.arguments['textureId']);
      }
      return null;
    });
    final shown = ValueNotifier(true);
    final playback = PhoneScreenPlayback(shown, () {});
    final voice = _Call(playback);
    final uncovered = ValueNotifier(true);
    Future<void> settle() async {
      await tester.pumpAndSettle();
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();
    }

    Future<void> show(String id, ScreenSurface surface) async {
      final track = _track(id);
      addTearDown(track.dispose);
      playback.select(track);
      final share = SharedScreen(id: 'user', name: 'User', track: track, isYou: false);
      await tester.pumpWidget(
        WidgetsApp(
          color: const Color(0xff000000),
          builder: (_, _) => ValueListenableBuilder(
            valueListenable: uncovered,
            builder: (_, visible, child) => TickerMode(enabled: visible, child: child!),
            child: Center(child: ScreenVideo(voice, share, surface)),
          ),
        ),
      );
      await settle();
      expect(track.viewRegistrations.single.pixelDensity.resolve(3), surface == ScreenSurface.preview ? 1.5 : 2);
    }

    await show('first', ScreenSurface.tile);
    expect(views.values, ['first']);
    final id = views.keys.single;
    await messenger.handlePlatformMessage(
      ios ? 'FlutterWebRTC/PlatformViewId$id' : 'FlutterWebRTC/Texture$id',
      const StandardMethodCodec().encodeSuccessEnvelope({
        'event': ios ? 'didPlatformViewChangeVideoSize' : 'didTextureChangeVideoSize',
        'width': 1280,
        'height': 720,
      }),
      (_) {},
    );
    await settle();
    expect(created, 1);
    expect(views, {id: 'first'});
    await active(true);
    await settle();
    expect(views, isEmpty);
    shown.value = false;
    await active(false);
    await settle();
    expect(views, isEmpty);
    shown.value = true;
    await settle();
    expect(views.values, ['first']);
    await show('second', ScreenSurface.fullScreen);
    expect(views.values, ['second']);
    uncovered.value = false;
    await settle();
    expect(views, isEmpty);
    expect(playback.selected!.viewRegistrations, isEmpty);
    uncovered.value = true;
    await settle();
    expect(views.values, ['second']);
    await show('third', ScreenSurface.preview);
    expect(views.values, ['third']);
    await tester.pumpWidget(const SizedBox());
    await settle();
    expect(views, isEmpty);
    playback.select(null);
  }, variant: TargetPlatformVariant(const {TargetPlatform.iOS, TargetPlatform.android}));
}
