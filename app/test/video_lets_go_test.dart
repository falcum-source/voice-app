// A camera you turn off and a screen you stop sharing leave nothing behind: WebRTC goes on holding a video's encoder and
// its pictures in the connection until the place it had there is stopped too.
// ignore_for_file: implementation_imports, invalid_use_of_internal_member
import 'dart:async';

import 'package:destinova/voice.dart' show ScreenQuality;
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:livekit_client/livekit_client.dart';

import 'fake_call.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const moment = Duration(milliseconds: 300);
  // One goes at a time, a second apart.
  const forTwo = Duration(milliseconds: 1300);
  const all = [TargetPlatform.iOS, TargetPlatform.android, TargetPlatform.windows];

  void room(String name, Future<void> Function(FakeCall call) body, {List<TargetPlatform> on = all}) {
    for (final platform in on) {
      test('$name (${platform.name})', () {
        final call = FakeCall(platform)..sends = true;
        return call.run(() async {
          await body(call);
          // Your voice, and a screen's sound, never lose their place.
          expect(call.places.where((p) => p.kind == 'audio' && p.stopped), isEmpty);
        });
      });
    }
  }

  Future<void> camera(FakeCall call, bool on) async {
    final said = call.voice.setCamera(on);
    await call.pass(moment);
    expect(await said, isNull);
    expect(call.voice.cameraOn, on);
  }

  Future<void> screen(FakeCall call, bool on, {bool sound = false}) async {
    final done = call.voice.setScreenShare(on, sourceId: 'screen', withSound: sound);
    await call.pass(moment);
    await done;
    expect(call.voice.sharingScreen, on);
  }

  Iterable<FakePlace> kept(FakeCall call) => call.places.where((p) => p.leftBehind);
  FakePlace placeOf(FakeCall call, String id) => call.places.singleWhere((p) => p.was == id);

  room('the camera, five times over', (call) async {
    for (var i = 0; i < 5; i++) {
      await camera(call, true);
      final id = call.on.single;
      call.order.clear();
      await camera(call, false);
      // The order LiveKit and the app make them in: the picture ends first, then the voice server hears of it all.
      expect(call.order, ['remove $id', 'negotiate', 'stop $id', 'negotiate']);
      expect(placeOf(call, id).stopped, isTrue);
      expect(kept(call), isEmpty);
    }
    expect(call.places.where((p) => p.kind == 'video'), hasLength(5));
  });

  room('a shared screen that is stopped, shared again and raised', (call) async {
    await camera(call, true);
    for (final sound in [false, true]) {
      await screen(call, true, sound: sound);
      final first = call.places.last.was;
      await screen(call, true, sound: sound);
      expect(call.places.where((p) => p.kind == 'video' && p.sender.track != null), hasLength(2));
      expect(kept(call), isEmpty, reason: 'shared again: $first');
      final raised = call.voice.setScreenShare(true, sourceId: 'screen', quality: ScreenQuality.p1080fps60);
      await call.pass(moment);
      await raised;
      expect(kept(call), isEmpty, reason: 'a higher quality');
      await screen(call, false);
      expect(kept(call), isEmpty);
    }
    expect(call.places.where((p) => p.kind == 'video' && p.stopped), hasLength(6));
    expect(call.voice.cameraOn, isTrue);
    expect(placeOf(call, call.on.firstWhere((id) => id.startsWith('camera'))).stopped, isFalse);
  }, on: [TargetPlatform.windows]);

  room('a picture that ends by itself, or that LiveKit takes down', (call) async {
    // The browser's own "Stop sharing", a window that closed, a capture card that was unplugged.
    await screen(call, true, sound: true);
    var id = call.places.last.kind == 'video' ? call.places.last.was! : call.places[call.places.length - 2].was!;
    final local = call.room.localParticipant!;
    local.getTrackPublicationBySource(TrackSource.screenShareVideo)!.track!.mediaStreamTrack.onEnded!();
    await call.pass(moment);
    expect(call.voice.sharingScreen, isFalse);
    expect(placeOf(call, id).stopped, isTrue);
    // As LiveKit ends an iPhone's when recording is stopped from iOS itself.
    await screen(call, true);
    id = call.places.last.was!;
    await local.setScreenShareEnabled(false);
    await call.pass(moment);
    expect(placeOf(call, id).stopped, isTrue);
  }, on: [TargetPlatform.windows]);

  room('muted by a moderator', (call) async {
    await camera(call, true);
    await call.silence(true);
    await call.pass(moment);
    expect(call.voice.cameraOn, isFalse);
    expect(call.places.where((p) => p.kind == 'video').single.stopped, isTrue);
    await call.silence(false);
    await camera(call, true);
    expect(call.sent, hasLength(1));
  });

  room('your camera and your screen, one right after the other', (call) async {
    call.answering = const Duration(milliseconds: 400);
    await camera(call, true);
    await screen(call, true);
    await call.pass(moment);
    final screenOff = call.voice.setScreenShare(false);
    await call.pass(const Duration(milliseconds: 50));
    // The screen's place is stopped, and the voice server hasn't answered yet.
    expect(call.places.where((p) => p.stopped && !p.gone), hasLength(1));
    final cameraOff = call.voice.setCamera(false);
    await call.pass(const Duration(seconds: 2));
    await screenOff;
    await cameraOff;
    expect(call.sent, isEmpty);
    expect(kept(call), isEmpty);
    expect(call.places.where((p) => p.kind == 'video' && !p.gone), isEmpty);
  }, on: [TargetPlatform.windows]);

  room('looked for again only as long as it is the same connection', (call) async {
    var looks = 0;
    call.looking = () async {
      looks++;
      throw 'not now';
    };
    await camera(call, true);
    await camera(call, false);
    expect(looks, 1);
    await call.pass(const Duration(seconds: 10));
    expect(looks, 5, reason: 'not for ever');
    await camera(call, true);
    await camera(call, false);
    await call.reconnect(full: true);
    final after = looks;
    await call.pass(const Duration(seconds: 10));
    expect(looks, after, reason: 'a new connection has nothing left over');
    await camera(call, true);
    await camera(call, false);
    final left = looks;
    unawaited(call.voice.leave());
    await call.pass(const Duration(seconds: 10));
    expect(looks, left);
  }, on: [TargetPlatform.windows]);

  room('one that is only paused, or gets another picture, keeps its place', (call) async {
    await camera(call, true);
    final place = call.places.last;
    final publication = call.room.localParticipant!.videoTrackPublications.single;
    await publication.mute();
    await screen(call, true);
    await screen(call, false);
    await publication.unmute();
    await call.pass(moment);
    await call.voice.switchCamera();
    await call.pass(moment);
    expect(place.stopped, isFalse);
    expect(call.sent.single, place.sender);
  }, on: [TargetPlatform.windows]);

  room('nothing is stopped by mistake while something new goes out', (call) async {
    await screen(call, true);
    final id = call.places.last.was!;
    // Your camera comes on as the screen stops: its place has no name yet when the screen's is looked for.
    final looks = Completer<void>();
    call.looking = () => looks.future;
    final off = call.voice.setScreenShare(false);
    await call.pass(moment);
    final on = call.voice.setCamera(true);
    await call.pass(const Duration(milliseconds: 5));
    looks.complete();
    await call.pass(moment);
    await off;
    await on;
    expect(placeOf(call, id).stopped, isTrue);
    expect(call.places.where((p) => p.stopped), hasLength(1));
    expect(call.voice.cameraOn, isTrue);
    expect(call.sent, hasLength(1));
  }, on: [TargetPlatform.windows]);

  room('one that is not in the connection yet is left alone (iOS would take another without a name)', (call) async {
    await camera(call, true);
    final filmed = call.places.last;
    final local = call.room.localParticipant!;
    // Taken down before the voice server was even asked, beside one that is just starting.
    final early = await LocalVideoTrack.createScreenShareTrack();
    final publication = await local.publishVideoTrack(early);
    final late = await LocalVideoTrack.createScreenShareTrack();
    await local.publishVideoTrack(late);
    final (first, second) = (call.places[call.places.length - 2], call.places.last);
    await local.removePublishedTrack(publication.sid);
    await call.pass(const Duration(milliseconds: 5));
    expect((first.mid, second.mid), ('', ''));
    expect(call.places.where((p) => p.stopped), isEmpty);
    // It gets its place all the same, and goes with the next one that ends.
    await call.pass(moment);
    await camera(call, false);
    await call.pass(forTwo);
    expect(filmed.stopped, isTrue);
    expect(first.stopped, isTrue);
    expect(second.stopped, isFalse);
    expect(call.sent.single, second.sender);
  }, on: [TargetPlatform.iOS]);

  // Without its first section WebRTC sets up a new connection, on which nobody hears you.
  for (final platform in all) {
    test('a video that has the first section of the connection keeps it (${platform.name})', () {
      final call = FakeCall(platform)
        ..sends = true
        ..dataFirst = false
        ..hearing = () async => throw 'no microphone';
      return call.run(() async {
        await camera(call, true);
        final first = call.places.single;
        expect(first.mid, '0');
        await camera(call, false);
        expect(call.sent, isEmpty);
        for (var i = 0; i < 3; i++) {
          await camera(call, true);
          await camera(call, false);
        }
        expect(call.places, hasLength(4));
        expect(kept(call).single, first, reason: 'only this one, however often you turn it on');
      });
    });
  }

  for (final (what, fail) in <(String, void Function(FakeCall call, Future<void> Function() fails))>[
    ('the places cannot be listed', (call, fails) => call.looking = fails),
    ('the place cannot be stopped', (call, fails) => call.freeing = fails),
  ]) {
    room('$what: the picture ends all the same', (call) async {
      await camera(call, true);
      fail(call, () async => throw 'disposed');
      await camera(call, false);
      expect(call.sent, isEmpty);
      expect(call.on, isEmpty);
      expect(call.room.localParticipant!.videoTrackPublications, isEmpty);
      // The next time it goes too.
      call
        ..looking = null
        ..freeing = null;
      await camera(call, true);
      expect(call.sent, hasLength(1));
      await camera(call, false);
      await call.pass(forTwo);
      expect(kept(call), isEmpty);
    });
  }

  room('turned off while the connection is lost for a moment', (call) async {
    await camera(call, true);
    final place = call.places.last;
    await call.reconnect(meanwhile: () async {
      await camera(call, false);
      expect(place.stopped, isFalse, reason: 'the voice server isn\'t there to hear of it');
    });
    await call.pass(moment);
    expect(place.stopped, isTrue);
    await camera(call, true);
    expect(call.sent, hasLength(1));
  });

  room('a new connection after a lost one keeps what is sent again', (call) async {
    await camera(call, true);
    final before = call.places.toList();
    await call.reconnect(full: true);
    await call.pass(moment);
    expect(call.voice.cameraOn, isTrue);
    final again = call.places.where((p) => !before.contains(p) && p.kind == 'video').single;
    expect(again.stopped, isFalse);
    expect(before.where((p) => p.stopped), isEmpty, reason: 'that connection is gone with all it had');
    await camera(call, false);
    expect(again.stopped, isTrue);
  });

  room('leaving the call asks nothing of a connection that is closing', (call) async {
    await camera(call, true);
    call.order.clear();
    unawaited(call.voice.leave());
    await call.pass(moment);
    expect(call.order.where((o) => o.startsWith('stop')), isEmpty);
    expect(call.on, isEmpty);
    await call.join(id: 'two');
    await camera(call, true);
    await camera(call, false);
    expect(call.places.last.stopped, isTrue);
  });

  // An older one refuses the connection when it comes back after a short drop, if a place in it was stopped: you'd have
  // to connect all over again.
  for (final (version, frees) in [
    ('1.13.11', false), ('', false), ('0.15.1', false), ('unknown', false), //
    ('1.14.0', true), ('1.14.1', true), ('1.20.3', true), ('2.0.0', true), ('1.15.0-rc1', true),
  ]) {
    test('voice server "$version" ${frees ? 'takes a stopped place' : 'is asked nothing new'}', () {
      final call = FakeCall(TargetPlatform.windows)
        ..sends = true
        ..serverVersion = version;
      return call.run(() async {
        await camera(call, true);
        await camera(call, false);
        expect(kept(call), frees ? isEmpty : hasLength(1));
        await call.reconnect();
        await call.pass(moment);
        expect(call.places.where((p) => p.stopped), hasLength(frees ? 1 : 0));
        await call.reconnect(full: true);
        await camera(call, true);
        await camera(call, false);
        expect(call.places.where((p) => p.stopped), hasLength(frees ? 2 : 0));
      });
    });
  }

  // Its places are also for what you receive.
  room('one connection for everything (a try-out) stays as it was', (call) async {
    final engine = call.room.engine;
    await engine.signalClient.connect('ws://test.invalid', 'token',
        connectOptions: const ConnectOptions(singlePeerConnection: true), roomOptions: engine.roomOptions);
    expect(engine.signalClient.useV1SignalPath, isTrue);
    await camera(call, true);
    await camera(call, false);
    expect(kept(call), hasLength(1));
  }, on: [TargetPlatform.windows]);
}
