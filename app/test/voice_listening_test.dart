import 'package:destinova/audio_mode.dart';
import 'package:destinova/voice.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' show MediaStreamTrack;
import 'package:livekit_client/livekit_client.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _StartingShare extends VoiceController {
  int stops = 0;

  @override
  Future<void> setScreenShare(
    bool on, {
    String? sourceId,
    bool window = false,
    String? cameraId,
    String? label,
    ScreenQuality? quality,
    bool? withSound,
    bool fresh = false,
  }) async {
    if (!on) stops++;
  }
}

class _Peer extends Fake implements RemoteParticipant {
  @override
  String get identity => 'player';
  @override
  final videoTrackPublications = <RemoteTrackPublication<RemoteVideoTrack>>[_Screen()];
}

class _Screen extends Fake implements RemoteTrackPublication<RemoteVideoTrack> {
  @override
  TrackSource get source => TrackSource.screenShareVideo;
}

class _Media extends Fake implements MediaStreamTrack {
  @override
  String get kind => 'audio';
  @override
  String get id => 'audio-id';
  @override
  bool enabled = true;
}

class _Audio extends Fake implements RemoteAudioTrack {
  @override
  final mediaStreamTrack = _Media();
}

class _Publication extends Fake implements RemoteTrackPublication<RemoteAudioTrack> {
  _Publication(this.source, {this.name = ''});
  @override
  final TrackSource source;
  @override
  final String name;
  @override
  final participant = _Peer();
  @override
  final _Audio track = _Audio();
  @override
  bool enabled = true;
  @override
  Future<void> disable() async => enabled = false;
  @override
  Future<void> enable() async => enabled = true;
}

void main() {
  final messenger = TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  final phones = TargetPlatformVariant({TargetPlatform.iOS, TargetPlatform.android});
  late List<double> levels;
  setUp(() {
    levels = [];
    SharedPreferences.setMockInitialValues({});
    for (final name in ['FlutterWebRTC.Method', 'FlutterWebRTC.Event', 'destinova/mic', 'destinova/audioRoutes']) {
      messenger.setMockMethodCallHandler(MethodChannel(name), (call) async {
        if (call.method == 'setVolume') levels.add(call.arguments['volume'] as double);
        if (call.method == 'getSources') return {'sources': <Object>[]};
        return null;
      });
    }
  });

  testWidgets('Android notification Stop is honored before the screen is published', (tester) async {
    final voice = _StartingShare();
    expect(voice.sharingScreen, isFalse);
    await messenger.handlePlatformMessage(
      'destinova/screen',
      const StandardMethodCodec().encodeMethodCall(const MethodCall('stopped')),
      (_) {},
    );
    await tester.pump(const Duration(seconds: 1));
    expect(voice.stops, 1);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('joining, watching, muting the game and stopping never mute the voice', (tester) async {
    final voice = VoiceController()
      ..setVolume('player', .5)
      ..setStreamVolume('player', .7);
    final mic = _Publication(TrackSource.microphone);
    final stream = _Publication(TrackSource.screenShareAudio);
    Future<void> check(double game) async {
      levels.clear();
      voice.applyAudioPlayback(mic);
      voice.applyAudioPlayback(stream);
      await tester.pump();
      expect(mic.enabled, isTrue);
      expect(stream.enabled, game > 0);
      expect(stream.track.mediaStreamTrack.enabled, isIOS || game > 0);
      expect(levels, [.8, game]); // Only voices get the phone's 160% boost.
    }

    await check(0);
    voice.watch('player');
    await check(.7);
    voice.setStreamMuted('player', true);
    await check(0);
    voice.setStreamMuted('player', false);
    await check(.7);
    stream.participant.videoTrackPublications.clear();
    await check(0);
    expect(voice.isWatching('player'), isTrue);
    stream.participant.videoTrackPublications.add(_Screen());
    await check(.7);
    voice.stopWatching('player');
    await check(0);
    await tester.pump(const Duration(seconds: 1));
  }, variant: phones);

  testWidgets('person mute, block and deafen silence both tracks including delayed volume retries', (tester) async {
    final voice = VoiceController()
      ..watch('player')
      ..setVoiceVolume(.5)
      ..setStreamVolume('player', .75);
    final mic = _Publication(TrackSource.microphone);
    final stream = _Publication(TrackSource.screenShareAudio);
    Future<void> check(bool listen) async {
      levels.clear();
      for (final retry in [false, true]) {
        voice.applyAudioPlayback(mic, volumeOnly: retry);
        voice.applyAudioPlayback(stream, volumeOnly: retry);
      }
      await tester.pump();
      expect(mic.enabled, listen);
      expect(stream.enabled, listen);
      expect(levels, listen ? [.5, .375, .5, .375] : [0, 0, 0, 0]);
    }

    voice.setMutedForMe('player', true);
    await check(false);
    voice.setMutedForMe('player', false);
    await check(true);
    voice.blocked = {'player'};
    await check(false);
    voice.blocked = {};
    voice.deafened = true;
    await check(false);
    voice.deafened = false;
    await check(true);
    await tester.pump(const Duration(seconds: 1));
  }, variant: phones);

  testWidgets('only a known screen audio name is enough when the source is missing', (tester) async {
    final voice = VoiceController()..setVoiceVolume(1);
    final stream = _Publication(TrackSource.unknown, name: 'screen_audio');
    final unknown = _Publication(TrackSource.unknown);
    final mic = _Publication(TrackSource.microphone, name: 'screen_audio');
    voice.applyAudioPlayback(stream);
    voice.applyAudioPlayback(unknown);
    voice.applyAudioPlayback(mic);
    await tester.pump();
    expect(levels, [0, 1, 1]);
    expect(stream.enabled, isFalse);
    voice.watch('player');
    voice.applyAudioPlayback(stream);
    await tester.pump(const Duration(seconds: 1));
    expect(stream.enabled, isTrue);
    expect(levels.last, 1);
  }, variant: phones);
}
