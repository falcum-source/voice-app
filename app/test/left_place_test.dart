// What couldn't be sent (the connection was lost just then, or a moderator muted you) leaves nothing in the connection
// that the voice server would give to the next thing you send: everyone hears the next microphone, and sees the next
// camera or shared screen. What is yours, or still on its way, is never taken out, and nothing else waits for it.
// ignore_for_file: implementation_imports, invalid_use_of_internal_member
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:livekit_client/livekit_client.dart';

import 'fake_call.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const moment = Duration(milliseconds: 300);

  // A new microphone sends silence at first, for its clean-up to settle.
  const settled = Duration(seconds: 3);

  // LiveKit gives up waiting for the voice server after this long.
  const patience = Duration(seconds: 20);

  /// The voice server doesn't hear of the next [source], or doesn't let you send it: it never answers.
  void lose(FakeCall call, TrackSource source) {
    call.taking = (it) async {
      if (it != source) return;
      call.taking = null;
      await Future<void>.delayed(patience);
      throw TrackPublishException();
    };
  }

  /// Your microphone was taken out of the call, so the next one is a new one.
  Future<void> withoutMic(FakeCall call) async {
    if (call.voice.micOn) unawaited(call.voice.toggleMic());
    await call.pass(moment);
    final local = call.room.localParticipant!;
    if (local.getTrackPublicationBySource(TrackSource.microphone) case final mic?) {
      unawaited(local.removePublishedTrack(mic.sid));
    }
    await call.pass(moment);
    expect(call.open.where((id) => id.startsWith('mic')), isEmpty);
  }

  /// Or mute.
  Future<void> unmute(FakeCall call) async {
    unawaited(call.voice.toggleMic());
    await call.pass(moment);
  }

  Future<void> share(FakeCall call, {bool sound = false}) async {
    final phone = call.platform == TargetPlatform.android || call.platform == TargetPlatform.iOS;
    unawaited(call.voice.setScreenShare(true, sourceId: phone ? null : '1', withSound: sound));
    await call.pass(moment);
  }

  // The website is a stand-in, as in mic_sent_again_test.dart.
  const everywhere = [TargetPlatform.iOS, TargetPlatform.android, TargetPlatform.windows, TargetPlatform.linux];
  const computers = [TargetPlatform.windows, TargetPlatform.linux];

  void after(String name, Future<void> Function(FakeCall call) body, {List<TargetPlatform> on = everywhere}) {
    for (final platform in on) {
      test('$name (${platform == TargetPlatform.linux ? 'website' : platform.name})', () {
        final call = FakeCall(platform)
          ..sends = true
          ..fast = true
          ..guarded = platform != TargetPlatform.linux;
        return call.run(() async {
          await call.pass(const Duration(seconds: 3));
          expect(call.heard, hasLength(1), reason: 'you start unmuted');
          await body(call);
          // What you have on by now is out there, and nothing else.
          expect(call.out, call.open);
        });
      });
    }
  }

  after('a microphone that was lost: the next one is heard', (call) async {
    await withoutMic(call);
    lose(call, TrackSource.microphone);
    await unmute(call);
    await call.pass(patience);
    expect(call.voice.micOn, isFalse);
    expect(call.heard, isEmpty);
    await unmute(call);
    await call.pass(settled);
    expect(call.heard, hasLength(1));
  });

  after('muted by a moderator as you unmuted: you are heard once you may speak again', (call) async {
    await withoutMic(call);
    lose(call, TrackSource.microphone);
    await unmute(call);
    await call.silence(true);
    await call.pass(patience);
    expect(call.open, isEmpty);
    await call.silence(false);
    if (!call.voice.micOn) unawaited(call.voice.toggleMic());
    await call.pass(settled);
    expect(call.heard, hasLength(1));
  });

  after('a microphone that could not be sent again after a lost connection: the next one is heard', (call) async {
    lose(call, TrackSource.microphone);
    await call.reconnect(full: true);
    await call.pass(patience);
    expect(call.heard, isEmpty);
    if (call.voice.micOn) unawaited(call.voice.toggleMic());
    await call.pass(moment);
    await unmute(call);
    await call.pass(settled);
    expect(call.heard, hasLength(1));
  });

  after('a microphone turned on while the connection is lost is heard as soon as it is back', (call) async {
    await withoutMic(call);
    var lost = true;
    call.taking = (_) async {
      if (!lost) return;
      await Future<void>.delayed(patience);
      throw TrackPublishException();
    };
    await call.reconnect(full: true, meanwhile: () async {
      await unmute(call);
      lost = false;
    });
    await call.pass(settled);
    expect(call.voice.reconnecting, isFalse);
    expect(call.heard, hasLength(1));
  });

  after('muted again while the connection is lost: it stops recording, and the next unmute is heard', (call) async {
    await withoutMic(call);
    await call.reconnect(full: true, meanwhile: () async {
      await unmute(call);
      expect(call.open, hasLength(1));
      await unmute(call);
      expect(call.voice.micOn, isFalse);
      expect(call.open, isEmpty);
      await unmute(call);
      expect(call.voice.micOn, isTrue);
    });
    await call.pass(settled);
    expect(call.voice.micOn, isTrue);
    expect(call.heard, hasLength(1));
  });

  after('a microphone turned on while the connection is lost, then another call: it is heard there', (call) async {
    await withoutMic(call);
    await call.reconnect(full: true, meanwhile: () async {
      await unmute(call);
      call.enterRoom('two');
      await call.pass(settled);
    });
    await call.pass(settled);
    expect(call.voice.roomId, 'two');
    expect(call.heard, hasLength(1));
  });

  after('a camera turned on while the connection is lost, as a moderator mutes you: you are heard after it', (call) async {
    await withoutMic(call);
    await call.reconnect(full: true, meanwhile: () async {
      unawaited(call.voice.setCamera(true));
      await call.pass(moment);
      call.taking = (_) async {
        if (!call.voice.serverMuted) return;
        await Future<void>.delayed(patience);
        throw TrackPublishException();
      };
      await call.silence(true);
    });
    await call.pass(const Duration(seconds: 1));
    expect(call.voice.cameraOn, isFalse);
    expect(call.open, isEmpty);
    await call.silence(false);
    await unmute(call);
    await call.pass(settled);
    expect(call.heard, hasLength(1));
  });

  after('a microphone turned on as LiveKit sends a screen sound again, which is lost: it is heard', (call) async {
    await withoutMic(call);
    await share(call, sound: true);
    await call.pass(const Duration(seconds: 1));
    lose(call, TrackSource.screenShareAudio);
    await call.reconnect(full: true);
    await unmute(call);
    expect(call.voice.reconnecting, isTrue);
    await call.pass(patience + settled);
    expect(call.heard, hasLength(1));
  }, on: computers);

  after('a camera you turned off as it was sent again after a lost connection: the next one is seen', (call) async {
    unawaited(call.voice.setCamera(true));
    await call.pass(const Duration(seconds: 1));
    lose(call, TrackSource.camera);
    await call.reconnect(full: true);
    unawaited(call.voice.setCamera(false));
    await call.pass(patience + moment);
    unawaited(call.voice.setCamera(true));
    await call.pass(const Duration(seconds: 1));
    expect(call.on, hasLength(1));
  });

  after('a shared screen you stopped as it was sent again after a lost connection: a camera is seen', (call) async {
    await share(call);
    await call.pass(const Duration(seconds: 1));
    expect(call.voice.sharingScreen, isTrue);
    lose(call, TrackSource.screenShareVideo);
    await call.reconnect(full: true);
    unawaited(call.voice.setScreenShare(false));
    await call.pass(patience + moment);
    unawaited(call.voice.setCamera(true));
    await call.pass(const Duration(seconds: 1));
    expect(call.voice.sharingScreen, isFalse);
    expect(call.on, hasLength(1));
  });

  after('a camera that was lost: the next one is seen, and a shared screen', (call) async {
    lose(call, TrackSource.camera);
    final said = call.voice.setCamera(true);
    await call.pass(patience + moment);
    expect(await said, isNotNull);
    expect(call.on, isEmpty);
    unawaited(call.voice.setCamera(true));
    await call.pass(const Duration(seconds: 1));
    expect(call.on, hasLength(1));
    expect(call.out, containsAll(call.on));
    await share(call);
    await call.pass(const Duration(seconds: 1));
    expect(call.voice.sharingScreen, isTrue);
  });

  after('a shared screen that waited behind a lost camera is seen', (call) async {
    lose(call, TrackSource.camera);
    unawaited(call.voice.setCamera(true));
    await call.pass(moment);
    await share(call);
    await call.pass(patience + const Duration(seconds: 1));
    expect(call.voice.sharingScreen, isTrue);
    expect(call.out.where((id) => id.startsWith('screen')), hasLength(1));
    // iOS sends its screen through LiveKit alone, behind nothing of the app's own.
  }, on: const [TargetPlatform.android, ...computers]);

  after('a camera after a shared screen that was lost is seen', (call) async {
    lose(call, TrackSource.screenShareVideo);
    await share(call);
    await call.pass(patience);
    // LiveKit doesn't tell when it couldn't share an iPhone's screen: that ends as you stop it, here or in iOS.
    if (call.recording) unawaited(call.record(false));
    await call.pass(moment);
    expect(call.voice.sharingScreen, isFalse);
    unawaited(call.voice.setCamera(true));
    await call.pass(const Duration(seconds: 1));
    expect(call.on, hasLength(1));
  });

  after('an iPhone screen that was lost, stopped in the app: the next one is seen', (call) async {
    lose(call, TrackSource.screenShareVideo);
    await share(call);
    await call.pass(patience);
    unawaited(call.voice.setScreenShare(false));
    await call.pass(moment);
    await share(call);
    await call.pass(const Duration(seconds: 1));
    expect(call.voice.sharingScreen, isTrue);
  }, on: const [TargetPlatform.iOS]);

  after('a microphone after a screen sound that was lost is heard', (call) async {
    await withoutMic(call);
    lose(call, TrackSource.screenShareAudio);
    await share(call, sound: true);
    // It waits behind the sound.
    await unmute(call);
    await call.pass(patience + settled);
    expect(call.voice.sharingScreen, isTrue);
    expect(call.heard, hasLength(1));
  }, on: computers);

  after('nothing waits for the voice server unless something was lost', (call) async {
    await withoutMic(call);
    call.answering = const Duration(seconds: 5);
    unawaited(call.voice.setCamera(true));
    await unmute(call);
    final local = call.room.localParticipant!;
    expect(local.getTrackPublicationBySource(TrackSource.microphone), isNotNull);
    expect(local.getTrackPublicationBySource(TrackSource.camera), isNotNull);
    await call.pass(const Duration(seconds: 12));
  });

  after('a voice server that does not answer holds the next microphone back once, and not for long', (call) async {
    await withoutMic(call);
    lose(call, TrackSource.microphone);
    await unmute(call);
    call.answering = const Duration(days: 1);
    await call.pass(patience);
    final asked = <Duration>[];
    var time = Duration.zero;
    call.taking = (_) async {
      asked.add(time);
      throw TrackPublishException();
    };
    for (var i = 0; i < 2; i++) {
      unawaited(call.voice.toggleMic());
      for (final from = time; time - from < const Duration(seconds: 12); time += const Duration(milliseconds: 100)) {
        await call.pass(const Duration(milliseconds: 100));
      }
    }
    expect(asked, hasLength(2));
    expect(asked.first, lessThan(const Duration(seconds: 11)));
    call.taking = null;
  });

  after('what is yours stays, whatever is lost beside it', (call) async {
    unawaited(call.voice.setCamera(true));
    await call.pass(const Duration(seconds: 1));
    lose(call, TrackSource.screenShareVideo);
    await share(call);
    // Another camera meanwhile.
    call.phone ? unawaited(call.voice.switchCamera()) : unawaited(call.voice.setCameraDevice(const MediaDevice('other', 'other', 'videoinput', null)));
    await call.pass(patience);
    if (call.recording) unawaited(call.record(false));
    await call.pass(const Duration(seconds: 1));
    expect(call.voice.sharingScreen, isFalse);
    expect(call.on, hasLength(1));
    expect(call.heard, hasLength(1));
    expect(call.order.where((it) => it.startsWith('remove')), ['remove ${call.opened.singleWhere((id) => id.startsWith('screen'))}']);
  });
}

extension on FakeCall {
  bool get phone => platform == TargetPlatform.android || platform == TargetPlatform.iOS;
}
