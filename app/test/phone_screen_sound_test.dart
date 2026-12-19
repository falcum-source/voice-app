import 'dart:async';

import 'package:destinova/mic_chain.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:livekit_client/livekit_client.dart';
// ignore: implementation_imports
import 'package:livekit_client/src/managers/broadcast_manager.dart' show BroadcastManager;

class _Video extends Fake implements LocalVideoTrack {
  @override
  TrackSource source = TrackSource.unknown;
  @override
  bool isActive = true;
}

class _Publication extends Fake implements LocalTrackPublication<LocalVideoTrack> {
  _Publication(this.source);
  @override
  final TrackSource source;
  @override
  bool muted = false;
  @override
  final _Video track = _Video();
}

class _Local extends Fake implements LocalParticipant {
  @override
  final videoTrackPublications = <LocalTrackPublication<LocalVideoTrack>>[];
}

void main() {
  final messenger = TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  const channel = MethodChannel('destinova/mic');
  late PhoneScreenSound sound;
  late _Local local;
  late _Publication screen;
  late List<bool> commands;
  late List<bool> changes;
  Completer<bool>? start;

  setUp(() {
    commands = [];
    changes = [];
    start = null;
    local = _Local();
    screen = _Publication(TrackSource.screenShareVideo);
    sound = PhoneScreenSound(() => changes.add(sound.active));
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'screenSound');
      final on = call.arguments as bool;
      commands.add(on);
      if (on && start != null) return start!.future;
      return on;
    });
  });

  test('ordinary calls, cameras, unknown video and inactive screens never start playback capture', () async {
    await sound.sync(local);
    local.videoTrackPublications.addAll([_Publication(TrackSource.camera), _Publication(TrackSource.unknown)]);
    await sound.sync(local);
    local.videoTrackPublications.add(screen..muted = true);
    await sound.sync(local);
    screen.muted = false;
    screen.track.isActive = false;
    await sound.sync(local);
    expect(commands, isEmpty);
    expect(changes, isEmpty);
  });

  test('a live share keeps sound through mic changes and stops on Share sound off or unpublish', () async {
    local.videoTrackPublications.add(screen);
    await sound.sync(local);
    await sound.sync(local);
    expect(sound.active, isTrue);
    await sound.sync(null);
    await sound.sync(null);
    expect(sound.active, isFalse);
    await sound.sync(local);
    local.videoTrackPublications.clear();
    await sound.sync(local);
    expect(commands, [true, false, true, false]);
    expect(changes, commands);
  });

  test('an older server can omit the source when the local video identifies itself as a screen', () async {
    final video = _Publication(TrackSource.unknown);
    local.videoTrackPublications.add(video);
    video.track.source = TrackSource.camera;
    await sound.sync(local);
    expect(commands, isEmpty);
    video.track.source = TrackSource.screenShareVideo;
    await sound.sync(local);
    video.muted = true;
    await sound.sync(local);
    video.muted = false;
    await sound.sync(local);
    expect(commands, [true, false, true]);
    expect(changes, commands);
  });

  test('a refused start never opens the mic and can be retried', () async {
    local.videoTrackPublications.add(screen);
    start = Completer<bool>()..complete(false);
    await sound.sync(local);
    expect(changes, isEmpty);
    expect(sound.active, isFalse);
    start = null;
    await sound.sync(local);
    expect(commands, [true, false, true]);
    expect(changes, [true]);
  });

  test('a replacement that ends while the old mixer stops never starts', () async {
    local.videoTrackPublications.add(screen);
    await sound.sync(local);
    final replacement = _Publication(TrackSource.screenShareVideo);
    local.videoTrackPublications[0] = replacement;
    final changing = sound.sync(local);
    replacement.track.isActive = false;
    await changing;
    expect(commands, [true, false]);
    expect(changes, commands);
  });

  test('hanging up sends Stop while Start is pending and a late success cannot reopen the mic', () async {
    local.videoTrackPublications.add(screen);
    start = Completer<bool>();
    final old = sound.sync(local);
    await sound.sync(null);
    expect(commands, [true, false]);
    start!.complete(true);
    await old;
    expect(sound.active, isFalse);
    expect(changes, isEmpty);
  });

  test('a delayed reply from one room cannot turn off a new share', () async {
    local.videoTrackPublications.add(screen);
    final delayed = start = Completer<bool>();
    final old = sound.sync(local);
    await sound.sync(null);
    start = null;
    final other = _Local()..videoTrackPublications.add(_Publication(TrackSource.screenShareVideo));
    await sound.sync(other);
    delayed.complete(true);
    await old;
    expect(commands, [true, false, true]);
    expect(changes, [true]);
    expect(sound.active, isTrue);
  });

  test('a lost screen during startup is stopped even before its unpublish event arrives', () async {
    local.videoTrackPublications.add(screen);
    start = Completer<bool>();
    final pending = sound.sync(local);
    screen.track.isActive = false;
    start!.complete(true);
    await pending;
    expect(commands, [true, false]);
    expect(changes, isEmpty);
    expect(sound.active, isFalse);
  });

  testWidgets('Control Center stopping ReplayKit wins even with a published video', (tester) async {
    const sdk = MethodChannel('livekit_client');
    messenger.setMockMethodCallHandler(sdk, (_) async => null);
    final broadcast = BroadcastManager();
    void sync() => unawaited(sound.sync(local));
    broadcast.addListener(sync);
    addTearDown(() => broadcast.removeListener(sync));
    Future<void> recording(bool on) => messenger.handlePlatformMessage(
      sdk.name,
      const StandardMethodCodec().encodeMethodCall(MethodCall('broadcastStateChanged', on)),
      (_) {},
    );

    await broadcast.requestActivation();
    local.videoTrackPublications.add(screen);
    await sound.sync(local);
    expect(commands, isEmpty);
    await recording(true);
    await tester.pump();
    expect(sound.active, isTrue);
    await recording(false);
    await tester.pump();
    await sound.sync(local); // Late video event after the system stop.
    expect(commands, [true, false]);
    expect(changes, commands);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
}
