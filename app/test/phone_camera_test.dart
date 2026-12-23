// How your own camera goes out: on the iPhone too with a smaller copy for everyone who shows it small, with limits.
// ignore_for_file: implementation_imports, invalid_use_of_internal_member
import 'dart:async';

import 'package:destinova/screen_adaptation.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:livekit_client/livekit_client.dart';
import 'package:livekit_client/src/utils.dart' show Utils;

import 'fake_call.dart';

typedef _Copy = ({double scale, int? kbps, int? fps});

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  List<_Copy> copies(FakeSender sender) => [
    for (final e in sender.parameters.encodings!)
      (scale: e.scaleResolutionDownBy ?? 1, kbps: e.maxBitrate == null ? null : e.maxBitrate! ~/ 1000, fps: e.maxFramerate),
  ];
  const iPhone = [(scale: 2.0, kbps: 700, fps: 30), (scale: 1.0, kbps: 2500, fps: 30)];

  Future<String?> turn(FakeCall call, {required bool on}) async {
    final done = call.voice.setCamera(on);
    await call.pass(const Duration(milliseconds: 200));
    return done;
  }

  void room(String name, Future<void> Function(FakeCall call) body, {TargetPlatform platform = TargetPlatform.iOS}) =>
      test('$name (${platform.name})', () {
        final call = FakeCall(platform)..sends = true;
        return call.run(() => body(call));
      });

  room('a smaller copy goes along, each with its limits', (call) async {
    expect(await turn(call, on: true), isNull);
    expect(call.voice.cameraOn, isTrue);
    expect(copies(call.sent.single), iPhone);
    expect(call.sent.single.codec, 'video/H264');
    // Off: nothing of it is left. And on again.
    await turn(call, on: false);
    expect(call.voice.cameraOn, isFalse);
    expect(call.sent, isEmpty);
    expect(call.stopped, hasLength(1));
    expect(await turn(call, on: true), isNull);
    expect(copies(call.sent.single), iPhone);
  });

  room('a connection made anew sends the same copies', (call) async {
    await turn(call, on: true);
    await call.reconnect(full: true);
    await call.pass(const Duration(seconds: 1));
    expect(call.voice.cameraOn, isTrue);
    expect(copies(call.sent.last), iPhone);
  });

  room('front to back and back keeps them', (call) async {
    await turn(call, on: true);
    final switched = call.voice.switchCamera();
    await call.pass(const Duration(milliseconds: 200));
    await switched;
    expect(call.voice.cameraOn, isTrue);
    expect(copies(call.sent.single), iPhone);
  });

  room('one that could not be sent is switched off again', (call) async {
    call.publishing = () async => throw TrackPublishException('refused');
    expect(await turn(call, on: true), isNotNull);
    expect(call.voice.cameraOn, isFalse);
    expect(call.stopped, hasLength(1), reason: 'the phone stops filming');
    call.publishing = null;
    expect(await turn(call, on: true), isNull);
    expect(copies(call.sent.single), iPhone);
  });

  room('hanging up while it starts switches it off', (call) async {
    final started = Completer<void>();
    call.filming = () => started.future;
    final done = call.voice.setCamera(true);
    await call.pass(const Duration(milliseconds: 200));
    unawaited(call.voice.leave());
    await call.pass(const Duration(seconds: 1));
    call.stopped.clear(); // the microphone
    started.complete();
    await call.pass(const Duration(seconds: 1));
    await done;
    expect(call.stopped, hasLength(1));
    expect(call.sent, isEmpty);
  });

  room('one that is there already only goes on again', (call) async {
    await turn(call, on: true);
    final camera = call.room.localParticipant!.getTrackPublicationBySource(TrackSource.camera)!;
    unawaited(camera.mute());
    await call.pass(const Duration(milliseconds: 200));
    expect(call.voice.cameraOn, isFalse);
    expect(await turn(call, on: true), isNull);
    expect(call.voice.cameraOn, isTrue);
    expect(call.sent, hasLength(1));
  });

  room('a warm iPhone sends fewer frames in both, and all of them again once cool', (call) async {
    await turn(call, on: true);
    final rates = PhoneCameraRates();
    final sender = call.sent.single;
    for (final (heat, fps) in [(1, 24), (2, 20), (3, 15), (0, 30)]) {
      await rates.apply(sender, heat);
      expect(copies(sender).map((c) => c.fps), [fps, fps], reason: 'heat $heat');
      expect(copies(sender).map((c) => c.kbps), [700, 2500]);
    }
  });

  room('the shared screen still goes out as one whole picture', (call) async {
    final options = call.room.roomOptions.defaultVideoPublishOptions;
    final screen = Utils.computeVideoEncodings(
      isScreenShare: true, dimensions: const VideoDimensions(1920, 1080), options: options, codec: options.videoCodec)!;
    expect(options.videoCodec, 'h264');
    expect(screen.single.scaleResolutionDownBy ?? 1, 1);
    expect(screen.single.maxBitrate, 5000 * 1000);
  });

  // LiveKit's own three, as before.
  for (final platform in [TargetPlatform.android, TargetPlatform.windows]) {
    room('elsewhere nothing changes', (call) async {
      expect(await turn(call, on: true), isNull);
      expect(copies(call.sent.single).map((c) => (c.scale, c.kbps)), [(4, 160), (2, 450), (1, 1700)]);
      expect(call.sent.single.codec, 'video/VP8');
    }, platform: platform);
  }
}
