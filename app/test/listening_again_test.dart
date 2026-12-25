// What you want to hear and see is told to the voice server once more after a short loss of the connection: what you
// changed just as it was lost never got there.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:livekit_client/livekit_client.dart';

import 'fake_call.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final platform in [TargetPlatform.iOS, TargetPlatform.android, TargetPlatform.windows]) {
    void around(String name, Future<void> Function(FakeCall call, FakePerson ann, FakePerson bob) body) {
      test('$name (${platform.name})', () {
        final call = FakeCall(platform);
        final ann = FakePerson('ann', sends: {
          TrackSource.microphone,
          TrackSource.screenShareVideo,
          TrackSource.screenShareAudio,
        });
        final bob = FakePerson('bob');
        call.people.addAll({'ann': ann, 'bob': bob});
        return call.run(() async {
          await call.pass(const Duration(seconds: 2));
          await body(call, ann, bob);
        });
      });
    }

    /// The connection is lost, [change] comes before the app knows it, and it's back a moment later.
    Future<void> lost(FakeCall call, Future<void> Function() change) async {
      call.dropped = true;
      unawaited(change());
      await call.pass(const Duration(milliseconds: 200));
      await call.reconnect(meanwhile: () async => call.dropped = false);
      await call.pass(const Duration(seconds: 1));
    }

    around('undeafened as the connection is lost: you hear everyone', (call, ann, bob) async {
      unawaited(call.voice.toggleDeafen());
      await call.pass(const Duration(seconds: 1));
      expect([ann, bob].map((it) => call.wanted(it.track(TrackSource.microphone))), [false, false]);
      await lost(call, call.voice.toggleDeafen);
      expect(call.voice.deafened, isFalse);
      expect([ann, bob].map((it) => call.wanted(it.track(TrackSource.microphone))), [true, true]);
      // Not the sound of a stream you don't watch.
      expect(call.wanted(ann.track(TrackSource.screenShareAudio)), isFalse);
    });

    around('deafened as the connection is lost: nobody is sent to you', (call, ann, bob) async {
      await lost(call, call.voice.toggleDeafen);
      expect(call.voice.deafened, isTrue);
      expect([ann, bob].map((it) => call.wanted(it.track(TrackSource.microphone))), [false, false]);
    });

    around('a stream opened as the connection is lost has its sound', (call, ann, bob) async {
      expect(call.wanted(ann.track(TrackSource.screenShareAudio)), isFalse);
      await lost(call, () async => call.voice.watch('ann'));
      expect(call.wanted(ann.track(TrackSource.screenShareAudio)), isTrue);
    });
  }
}
