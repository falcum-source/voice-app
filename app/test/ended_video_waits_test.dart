// While WebRTC shuts down the encoder of a video you ended, no voice comes through. So a camera you turned off or a
// screen you stopped only lets go of it when nobody would hear that, and nothing you do has to wait for it.
import 'dart:async';

import 'package:destinova/voice.dart' show ScreenQuality;
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:livekit_client/livekit_client.dart' show TrackSource;

import 'fake_call.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const moment = Duration(milliseconds: 300);
  const second = Duration(seconds: 1);
  const long = Duration(seconds: 90);

  void room(String name, Future<void> Function(FakeCall call) body, {bool ann = true, bool annShares = false}) {
    for (final platform in [TargetPlatform.iOS, TargetPlatform.android, TargetPlatform.windows]) {
      test('$name (${platform.name})', () {
        final call = FakeCall(platform)..sends = true;
        if (ann) {
          call.people['ann'] = FakePerson('ann', sends: {
            TrackSource.microphone,
            if (annShares) ...[TrackSource.screenShareVideo, TrackSource.screenShareAudio],
          });
        }
        return call.run(() async {
          await body(call);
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

  Future<void> cameras(FakeCall call, int times) async {
    for (var i = 0; i < times; i++) {
      await camera(call, true);
      await camera(call, false);
    }
  }

  Future<void> screen(FakeCall call, bool on, {ScreenQuality? quality}) async {
    final done = quality == null
        ? call.voice.setScreenShare(on, sourceId: 'screen')
        : call.voice.setScreenShare(on, sourceId: 'screen', quality: quality);
    await call.pass(moment);
    await done;
    expect(call.voice.sharingScreen, on);
  }

  int waiting(FakeCall call) => call.places.where((p) => p.leftBehind).length;
  int gone(FakeCall call) => call.places.where((p) => p.stopped).length;

  room('nobody else in the call: it goes at once, whatever you say', ann: false, (call) async {
    await call.speaks('PA_me', true);
    call.loudness = .5;
    await cameras(call, 1);
    expect(waiting(call), 0);
  });

  room('nobody says anything: it goes after two looks', (call) async {
    await cameras(call, 1);
    expect(waiting(call), 1);
    await call.pass(second);
    expect(waiting(call), 0);
  });

  for (final (who, sid) in [('someone', 'PA_ann'), ('you', 'PA_me')]) {
    room('while $who speak${sid == 'PA_me' ? '' : 's'} it waits, then they go one by one', (call) async {
      await call.speaks(sid, true);
      await cameras(call, 3);
      await call.pass(long);
      expect(waiting(call), 3);
      await call.speaks(sid, false);
      final seen = <int>{};
      for (var i = 0; i < 40; i++) {
        await call.pass(const Duration(milliseconds: 200));
        seen.add(waiting(call));
      }
      expect(seen, {3, 2, 1, 0}, reason: 'each its own moment');
    });

    room('$who speak${sid == 'PA_me' ? '' : 's'}, and the voice server hasn\'t said so yet', (call) async {
      void loud(double level) => sid == 'PA_me' ? call.loudness = level : call.theirLoudness = level;
      loud(.2);
      await cameras(call, 1);
      await call.pass(long);
      expect(waiting(call), 1);
      // A short pause between two words is not enough: loud again right after a quiet look.
      loud(0);
      final before = call.measured;
      for (var i = 0; i < 40 && call.measured == before; i++) {
        await call.pass(const Duration(milliseconds: 50));
      }
      loud(.2);
      await call.pass(const Duration(seconds: 5));
      loud(.004); // a quiet room's hiss
      await call.pass(const Duration(seconds: 4));
      expect(waiting(call), 0);
    });
  }

  room('muted: what your microphone hears doesn\'t hold it up', (call) async {
    unawaited(call.voice.toggleMic());
    await call.pass(second);
    expect(call.voice.sending, isFalse);
    call.loudness = .5;
    await call.speaks('PA_me', true);
    await cameras(call, 1);
    await call.pass(second);
    expect(waiting(call), 0);
  });

  room('deafened: you miss nobody', (call) async {
    unawaited(call.voice.toggleDeafen());
    await call.pass(second);
    call.theirLoudness = .5;
    await call.speaks('PA_ann', true);
    await cameras(call, 1);
    await call.pass(second);
    expect(waiting(call), 0);
  });

  room('people who never stop talking: no more than three wait', (call) async {
    await call.speaks('PA_ann', true);
    call.theirLoudness = .5;
    for (var i = 1; i <= 6; i++) {
      await cameras(call, 1);
      await call.pass(const Duration(seconds: 5));
      expect(waiting(call), i.clamp(0, 3));
    }
    expect(gone(call), 3);
  });

  room('while you watch a stream one video waits for its end, more only for silence', annShares: true, (call) async {
    call.voice.watch('ann');
    await call.pass(moment);
    await cameras(call, 1);
    await call.pass(long);
    expect(waiting(call), 1);
    call.theirLoudness = .5; // its sound
    await cameras(call, 2);
    await call.pass(long);
    expect(waiting(call), 3);
    call.theirLoudness = 0;
    await call.pass(long);
    expect(waiting(call), 1);
    call.voice.stopWatching('ann');
    await call.pass(const Duration(seconds: 3));
    expect(waiting(call), 0);
  });

  room('people watching your stream miss nothing either', (call) async {
    if (call.platform == TargetPlatform.iOS) return; // its share starts from iOS itself
    await screen(call, true);
    await cameras(call, 1);
    await call.pass(long);
    expect(waiting(call), 1);
    await screen(call, false);
    await call.pass(const Duration(seconds: 6));
    expect(waiting(call), 0);
  });

  room('nothing you do waits for it', (call) async {
    await call.speaks('PA_ann', true);
    // Each of these is done within a moment (see [camera] and [screen]).
    for (var i = 0; i < 2; i++) {
      await camera(call, true);
      if (call.platform != TargetPlatform.iOS) {
        await screen(call, true);
        await screen(call, true, quality: ScreenQuality.p1080fps60);
        await screen(call, false);
      }
      await camera(call, false);
    }
    // Another room, and back.
    await call.join(id: 'two');
    expect(call.voice.connected, isTrue);
    await cameras(call, 1);
    unawaited(call.voice.leave());
    await call.pass(moment);
    expect(call.voice.connected, isFalse);
  });

  room('leaving, or a new connection, ends the wait; a short drop doesn\'t', (call) async {
    var looks = 0;
    call.looking = () async => looks++;
    await call.speaks('PA_ann', true);
    await cameras(call, 1);
    final before = call.places.last;
    await call.reconnect();
    await call.pass(long);
    expect(before.leftBehind, isTrue);
    await call.speaks('PA_ann', false);
    await call.pass(const Duration(seconds: 4));
    expect(before.stopped, isTrue);

    await call.speaks('PA_ann', true);
    await cameras(call, 1);
    final lost = call.places.last;
    expect(lost.leftBehind, isTrue);
    await call.reconnect(full: true);
    await cameras(call, 1);
    await call.speaks('PA_ann', false);
    await call.pass(const Duration(seconds: 4));
    expect(lost.stopped, isFalse, reason: 'that connection is gone with all it had');
    expect(call.places.last.stopped, isTrue);

    await call.speaks('PA_ann', true);
    await cameras(call, 1);
    unawaited(call.voice.leave());
    await call.pass(second);
    final then = (looks, call.measured, call.order.length);
    await call.pass(long);
    expect((looks, call.measured, call.order.length), then);
  });

  room('the places are not listed over and over while it waits', (call) async {
    var looks = 0;
    call.looking = () async => looks++;
    await call.speaks('PA_ann', true);
    await cameras(call, 1);
    await call.pass(long);
    expect(looks, lessThan(4));
  });

  room('a voice server that takes long over one doesn\'t leave you with the others', (call) async {
    await call.speaks('PA_ann', true);
    await cameras(call, 3);
    await camera(call, true);
    call.answering = const Duration(seconds: 20);
    await camera(call, false); // too many: one goes at once
    for (var i = 0; i < 20 && gone(call) == 0; i++) {
      await call.pass(moment);
    }
    expect(gone(call), 1);
    // The Windows app can't look for another that ends meanwhile until the voice server has answered.
    await camera(call, true);
    await camera(call, false);
    await call.pass(long);
    call.answering = const Duration(milliseconds: 100);
    await call.speaks('PA_ann', false);
    await call.pass(const Duration(seconds: 30));
    expect(waiting(call), 0);
  });

  room('a voice server that answers late is asked once', (call) async {
    await camera(call, true);
    call.answering = const Duration(seconds: 12);
    unawaited(call.voice.setCamera(false));
    await call.pass(const Duration(seconds: 30));
    expect(call.order.where((o) => o.startsWith('stop')), hasLength(1));
    expect(waiting(call), 0);
  });
}
