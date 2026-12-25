// After a lost connection LiveKit sends your microphone again, and doesn't list it until the voice server has taken it.
// Whatever you do meanwhile: nobody hears you after you muted, let go of the talk key or left, there's never a second
// microphone, and none stays on.
// ignore_for_file: implementation_imports, invalid_use_of_internal_member
import 'dart:async';

import 'package:destinova/voice.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:livekit_client/livekit_client.dart';

import 'fake_call.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const moment = Duration(milliseconds: 200);

  Set<String> mics(FakeCall call) => call.open.where((id) => id.startsWith('mic')).toSet();

  /// Your microphones as the voice server has them.
  List<String> listed(FakeCall call) => [
    for (final publication in call.room.localParticipant!.audioTrackPublications)
      publication.track!.mediaStreamTrack.id!,
  ];

  /// What the others hear of you in the next [time], looked at every 10 ms.
  Future<Set<String>> hear(FakeCall call, Duration time) async {
    final heard = <String>{};
    for (var i = 0; i < time.inMilliseconds; i += 10) {
      await call.pass(const Duration(milliseconds: 10));
      heard.addAll(call.heard);
    }
    return heard;
  }

  /// Whatever happened, your microphone still goes on and off as you say, and is off once you left.
  Future<void> after(FakeCall call) async {
    call.taking = null;
    if (!call.voice.connected) await call.join(id: 'after');
    if (call.voice.serverMuted) await call.silence(false);
    if (call.voice.pushToTalk) await call.voice.setPushToTalk(on: false);
    for (final live in [true, false, true]) {
      if (call.voice.deafened || call.voice.micOn != live) unawaited(call.voice.toggleMic());
      if (call.voice.micOn != live) unawaited(call.voice.toggleMic());
      await call.pass(const Duration(seconds: 3));
      expect(call.voice.micLive, live);
      expect(call.heard, hasLength(live ? 1 : 0));
      expect(mics(call), hasLength(live ? 1 : 0));
      expect(listed(call), hasLength(1));
    }
    unawaited(call.voice.leave());
    await call.pass();
    expect(call.heard, isEmpty);
    await call.pass(moment);
    expect(call.open, isEmpty);
  }

  // The website has no switch of its own for your voice, and here none of the apps' own sound chains either: its
  // platform is a stand-in, as these tests run outside a browser.
  const everywhere = [TargetPlatform.iOS, TargetPlatform.android, TargetPlatform.windows, TargetPlatform.linux];

  void again(String name, Future<void> Function(FakeCall call) body) {
    for (final platform in everywhere) {
      test('$name (${platform == TargetPlatform.linux ? 'website' : platform.name})', () {
        final call = FakeCall(platform)
          ..sends = true
          ..fast = true
          ..guarded = platform != TargetPlatform.linux;
        return call.run(() async {
          await call.pass(const Duration(seconds: 3));
          expect(call.heard, hasLength(1), reason: 'you start unmuted');
          await body(call);
          await after(call);
        });
      });
    }
  }

  /// The connection is lost, and LiveKit is sending things again: your microphone, or a camera [before] or after it.
  /// Gives what lets the voice server answer.
  Future<Completer<void>> sending(FakeCall call, TrackSource held, {bool before = false}) async {
    if (held == TrackSource.camera) {
      if (before) {
        // Your microphone comes after the camera: it was opened again.
        final local = call.room.localParticipant!;
        unawaited(call.voice.setCamera(true));
        await call.pass(moment);
        final mic = local.getTrackPublicationBySource(TrackSource.microphone)!;
        unawaited(local.removePublishedTrack(mic.sid));
        await call.pass(moment);
        unawaited(call.voice.toggleMic());
        await call.pass(moment);
        unawaited(call.voice.toggleMic());
      } else {
        unawaited(call.voice.setCamera(true));
      }
      await call.pass(const Duration(seconds: 3));
      expect(call.heard, hasLength(1));
    }
    final answer = Completer<void>();
    // Only the first time: what is sent later is answered as usual.
    var asked = false;
    call.taking = (source) async {
      if (source != held || asked) return;
      asked = true;
      await answer.future;
    };
    await call.reconnect(full: true);
    return answer;
  }

  for (final (during, held, before) in [
    ('your microphone is sent again', TrackSource.microphone, false),
    ('a camera is sent again before it', TrackSource.camera, true),
    ('a camera is sent again after it', TrackSource.camera, false),
  ]) {
    for (final (what, off) in <(String, Future<void> Function(FakeCall call))>[
      ('muted', (call) async => unawaited(call.voice.toggleMic())),
      ('deafened', (call) async => unawaited(call.voice.toggleDeafen())),
      ('muted by a moderator', (call) => call.silence(true)),
    ]) {
      again('$what while $during', (call) async {
        final answer = await sending(call, held, before: before);
        await off(call);
        await call.pass();
        expect(call.voice.micLive, isFalse);
        expect(await hear(call, moment), isEmpty);
        answer.complete();
        expect(await hear(call, moment), isEmpty, reason: 'nor once it is there');
        expect(mics(call), isEmpty);
        expect(listed(call), hasLength(lessThan(2)));
      });
    }

    for (final (what, off) in <(String, Future<void> Function(FakeCall call))>[
      ('hung up', (call) async => unawaited(call.voice.leave())),
      ('moved to another room, muted', (call) async {
        call.voice.micOn = false;
        unawaited(call.voice.leave(switching: true));
        await call.pass();
        expect(mics(call), isEmpty);
        await call.join(id: 'two');
      }),
      ('removed from the call', (call) => call.remove()),
    ]) {
      again('$what while $during', (call) async {
        final answer = await sending(call, held, before: before);
        await off(call);
        await call.pass();
        expect(mics(call), isEmpty, reason: 'at once');
        answer.complete();
        expect(await hear(call, moment), isEmpty);
        await call.pass(const Duration(seconds: 12)); // LiveKit gives up what wasn't answered after ten
        expect(mics(call), isEmpty);
        expect(call.voice.connected, what.startsWith('moved'));
      });
    }

    again('only listening and talking while $during', (call) async {
      final answer = await sending(call, held, before: before);
      final opened = call.opened.length;
      // The voice server says who you are whenever it likes, and what you may do with it.
      await call.silence(false);
      await call.pass(moment);
      answer.complete();
      await call.silence(false);
      await call.pass(const Duration(seconds: 3));
      expect(call.heard, hasLength(1), reason: 'nobody hears you twice');
      expect(call.opened, hasLength(opened));
      expect(listed(call), hasLength(1));
    });

    again('muted and unmuted while $during', (call) async {
      final answer = await sending(call, held, before: before);
      final opened = call.opened.length;
      unawaited(call.voice.toggleMic());
      await call.pass(const Duration(milliseconds: 300));
      unawaited(call.voice.toggleMic());
      await call.pass(moment);
      expect(call.voice.micLive, isTrue);
      answer.complete();
      await call.pass(const Duration(seconds: 3));
      expect(call.heard, hasLength(1), reason: 'you are heard again');
      expect(mics(call), hasLength(1));
      expect(listed(call), hasLength(1));
      // One that was still being sent again only had to be let through again.
      if (held == TrackSource.microphone || before) expect(call.opened, hasLength(opened));
    });

    again('refused while $during', (call) async {
      final answer = await sending(call, held, before: before);
      if (held != TrackSource.microphone) {
        final hold = call.taking!;
        var refused = false;
        call.taking = (source) async {
          await hold(source);
          if (source != TrackSource.microphone || refused) return;
          refused = true;
          throw TrackPublishException('refused');
        };
        answer.complete();
      } else {
        answer.completeError(TrackPublishException('refused'));
      }
      await call.pass(const Duration(seconds: 3));
      expect(call.voice.micLive, isTrue);
      expect(call.heard, hasLength(1), reason: 'a new one is opened');
      expect(mics(call), hasLength(1), reason: 'and the refused one closed');
      expect(listed(call), hasLength(1));
    });

    again('the connection is lost once more while $during', (call) async {
      final answer = await sending(call, held, before: before);
      await call.reconnect(full: true);
      await call.pass(const Duration(seconds: 1));
      expect(mics(call), hasLength(1));
      answer.complete();
      await call.pass(const Duration(seconds: 12));
      expect(call.voice.micLive, isTrue);
      expect(call.heard, hasLength(1));
      expect(mics(call), hasLength(1));
      expect(listed(call), hasLength(1));
    });

    again('the connection is lost once more and you mute while $during', (call) async {
      final answer = await sending(call, held, before: before);
      await call.reconnect(full: true);
      unawaited(call.voice.toggleMic());
      await call.pass();
      expect(await hear(call, moment), isEmpty);
      answer.complete();
      expect(await hear(call, const Duration(seconds: 1)), isEmpty);
      await call.pass(const Duration(seconds: 11));
      expect(mics(call), isEmpty);
      expect(listed(call), hasLength(lessThan(2)));
    });
  }

  Future<void> talkKey(FakeCall call, bool down) async {
    if (call.platform == TargetPlatform.windows) {
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.handlePlatformMessage(
        'destinova/desktop',
        const StandardMethodCodec().encodeMethodCall(MethodCall('pushToTalk', down)),
        (_) {},
      );
      return;
    }
    const physical = PhysicalKeyboardKey.keyT, logical = LogicalKeyboardKey.keyT;
    HardwareKeyboard.instance.handleKeyEvent(
      down
          ? const KeyDownEvent(physicalKey: physical, logicalKey: logical, timeStamp: Duration.zero)
          : const KeyUpEvent(physicalKey: physical, logicalKey: logical, timeStamp: Duration.zero),
    );
  }

  for (final held in [true, false]) {
    again('push to talk, ${held ? 'the key down' : 'waiting for the key'} as it is sent again', (call) async {
      final key = TalkKey(call.platform == TargetPlatform.windows ? 5 : LogicalKeyboardKey.keyT.keyId, 'T');
      unawaited(call.voice.setPushToTalk(on: true, key: key, releaseDelay: false));
      await call.pass(const Duration(seconds: 3));
      expect(call.heard, isEmpty);
      if (held) await talkKey(call, true);
      await call.pass(moment);
      expect(call.heard, hasLength(held ? 1 : 0));
      final opened = call.opened.length;
      final answer = await sending(call, TrackSource.microphone);
      if (held) {
        await talkKey(call, false);
        await call.pass();
        expect(await hear(call, moment), isEmpty, reason: 'the key is up');
      }
      await talkKey(call, true);
      await call.pass(moment);
      await talkKey(call, false);
      await call.pass();
      expect(await hear(call, moment), isEmpty, reason: 'and again');
      await talkKey(call, true);
      await call.pass(moment);
      answer.complete();
      await call.pass(moment);
      expect(call.heard, hasLength(1), reason: 'it was down when the microphone got there');
      await talkKey(call, false);
      await call.pass();
      expect(await hear(call, moment), isEmpty);
      expect(call.opened, hasLength(opened), reason: 'the open one was kept');
      expect(mics(call), hasLength(1), reason: 'it stays open for your first word');
      expect(listed(call), hasLength(1));
    });
  }

  // Not after a lost connection, but for the same reason: LiveKit is busy, or the microphone isn't listed yet.
  again('hung up while your microphone is sent for the first time', (call) async {
    unawaited(call.voice.leave());
    await call.pass(moment);
    final answer = Completer<void>();
    call.taking = (_) => answer.future;
    call.enterRoom('two');
    await call.pass(const Duration(seconds: 2));
    expect(mics(call), hasLength(1));
    unawaited(call.voice.leave());
    await call.pass();
    expect(mics(call), isEmpty);
    answer.complete();
    await call.pass(moment);
    expect(mics(call), isEmpty);
  });

  again('muted while your camera is sent for the first time', (call) async {
    final answer = Completer<void>();
    call.taking = (_) => answer.future;
    unawaited(call.voice.setCamera(true));
    await call.pass(moment);
    unawaited(call.voice.toggleMic());
    await call.pass();
    expect(await hear(call, moment), isEmpty);
    expect(mics(call), isEmpty);
    unawaited(call.voice.toggleMic());
    await call.pass(moment);
    answer.complete();
    await call.pass(const Duration(seconds: 3));
    expect(call.voice.micLive, isTrue);
    expect(call.heard, hasLength(1));
  });

  again('muted right after unmuting, and the other way round', (call) async {
    unawaited(call.voice.toggleMic());
    await call.pass();
    expect(await hear(call, const Duration(milliseconds: 50)), isEmpty);
    unawaited(call.voice.toggleMic());
    await call.pass(const Duration(seconds: 3));
    expect(call.heard, hasLength(1));
    unawaited(call.voice.toggleMic());
    await call.pass(const Duration(milliseconds: 20));
    unawaited(call.voice.toggleMic());
    await call.pass(const Duration(milliseconds: 20));
    unawaited(call.voice.toggleMic());
    await call.pass();
    expect(await hear(call, moment), isEmpty, reason: 'the rest of a burst only has its turn 250 ms later');
    // Back to how it was before that turn came.
    unawaited(call.voice.toggleMic());
    await call.pass(const Duration(seconds: 3));
    expect(call.heard, hasLength(1));
    unawaited(call.voice.toggleMic());
    unawaited(call.voice.toggleMic());
    await call.pass(const Duration(seconds: 3));
    expect(call.heard, hasLength(1));
  });

  again('a moderator’s mute that comes as you join, with a pass from before it', (call) async {
    unawaited(call.voice.leave());
    await call.pass(moment);
    final before = call.room;
    call.enterRoom('two');
    while (call.room == before || call.room.localParticipant == null) {
      await call.pass(const Duration(milliseconds: 10));
    }
    expect(call.voice.connected, isFalse, reason: 'the voice server has you, the app isn’t there yet');
    await call.silence(true);
    expect(await hear(call, const Duration(seconds: 3)), isEmpty);
    expect(call.voice.connected, isTrue);
    expect(call.voice.serverMuted, isTrue);
    expect(mics(call), isEmpty);
    await call.silence(false);
    await call.pass(const Duration(seconds: 3));
    expect(call.voice.serverMuted, isFalse);
    expect(call.heard, hasLength(1));
  });

  again('muted while your microphone is opened again', (call) async {
    unawaited(call.voice.toggleMic());
    await call.pass(const Duration(seconds: 1));
    await call.silence(true);
    await call.pass(const Duration(seconds: 1));
    call.hearing = () => Future.delayed(const Duration(milliseconds: 100));
    unawaited(call.voice.toggleMic());
    await call.pass(const Duration(milliseconds: 20));
    await call.silence(false);
    await call.pass(const Duration(milliseconds: 20));
    unawaited(call.voice.toggleMic());
    await call.pass();
    expect(await hear(call, const Duration(seconds: 1)), isEmpty, reason: 'its turn only comes 250 ms later');
    expect(mics(call), isEmpty);
    call.hearing = null;
  });

  again('unmuted just before the connection was lost', (call) async {
    unawaited(call.voice.toggleMic());
    await call.pass(const Duration(seconds: 1));
    expect(call.heard, isEmpty);
    // It opens for so long that LiveKit is sending it again by then, as the muted one it was.
    final opened = Completer<void>();
    call.hearing = () => opened.future;
    unawaited(call.voice.toggleMic());
    final answer = await sending(call, TrackSource.microphone);
    opened.complete();
    call.hearing = null;
    await call.pass(const Duration(seconds: 1));
    answer.complete();
    await call.pass(const Duration(seconds: 3));
    expect(call.voice.micLive, isTrue);
    expect(call.heard, hasLength(1));
    expect(listed(call), hasLength(1));
  });

  again('hung up while your microphone is opened again', (call) async {
    unawaited(call.voice.toggleMic());
    await call.pass(const Duration(seconds: 1));
    call.hearing = () => Future.delayed(const Duration(milliseconds: 300));
    unawaited(call.voice.toggleMic());
    await call.pass(const Duration(milliseconds: 290));
    unawaited(call.voice.leave());
    await call.pass(const Duration(seconds: 1));
    expect(mics(call), isEmpty);
    call.hearing = null;
  });

  again('muted by a moderator while your microphone is opened again', (call) async {
    unawaited(call.voice.toggleMic());
    await call.pass(const Duration(seconds: 1));
    final opened = Completer<void>();
    var opens = false;
    call.hearing = () {
      opens = true;
      return opened.future;
    };
    unawaited(call.voice.toggleMic());
    for (var i = 0; i < 100 && !opens; i++) {
      await call.pass(const Duration(milliseconds: 10));
    }
    expect(opens, isTrue);
    await call.silence(true);
    opened.complete();
    call.hearing = null;
    expect(await hear(call, const Duration(seconds: 1)), isEmpty);
    expect(mics(call), isEmpty, reason: 'it was closed before it was there');
  });

  again('refused as you unmute while sharing your screen', (call) async {
    unawaited(call.voice.leave());
    await call.pass(moment);
    call.voice.micOn = false;
    await call.join(id: 'two');
    var refused = 0;
    final phone = call.platform == TargetPlatform.iOS || call.platform == TargetPlatform.android;
    call.taking = (source) async {
      if (source != TrackSource.microphone || refused == (phone ? 2 : 1)) return;
      refused++;
      await Future<void>.delayed(const Duration(milliseconds: 300));
      throw TrackPublishException('refused');
    };
    unawaited(call.voice.setScreenShare(true, sourceId: 'screen'));
    await call.pass(const Duration(seconds: 3));
    unawaited(call.voice.toggleMic());
    // The screen's sound still needs it, and asks for it before this one was refused.
    for (var i = 0; i < 50; i++) {
      if (refused == (phone ? 2 : 1)) break;
      await call.pass(const Duration(milliseconds: 10));
    }
    await call.silence(false);
    await call.pass(const Duration(seconds: 3));
    expect(call.voice.micLive, isFalse, reason: 'as the button shows');
    expect(call.out.where((id) => id.startsWith('mic')), hasLength(phone ? 1 : 0));
    expect(await hear(call, moment), isEmpty);
    unawaited(call.voice.setScreenShare(false));
    await call.pass(const Duration(seconds: 3));
  });

  // A phone sends its screen's sound in the microphone's stream, whether you're muted or not.
  for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
    for (final held in [null, TrackSource.camera, TrackSource.screenShareVideo, TrackSource.microphone]) {
      for (final joined in [false, true]) {
        test('sharing its screen, ${joined ? 'joined ' : ''}muted, '
            '${held == null ? 'nothing' : held.name} held back as it is sent again (${platform.name})', () {
          final call = FakeCall(platform)
            ..sends = true
            ..fast = true
            ..guarded = true;
          return call.run(() async {
            if (joined) {
              unawaited(call.voice.leave());
              await call.pass(moment);
              call.voice.micOn = false;
              await call.join(id: 'two');
            }
            unawaited(call.voice.setCamera(true));
            await call.pass(const Duration(seconds: 1));
            unawaited(call.voice.setScreenShare(true));
            await call.pass(const Duration(seconds: 3));
            if (!joined) unawaited(call.voice.toggleMic());
            await call.pass(const Duration(seconds: 3));
            Set<String> sound() => call.out.where((id) => id.startsWith('mic')).toSet();
            expect(call.voice.micLive, isFalse);
            expect(call.voice.sharingScreen, isTrue);
            expect(sound(), hasLength(1));
            final answer = Completer<void>();
            call.taking = (source) async {
              if (source == held) await answer.future;
            };
            await call.reconnect(full: true);
            expect(await hear(call, moment), isEmpty);
            answer.complete();
            expect(await hear(call, const Duration(seconds: 3)), isEmpty);
            expect(sound(), hasLength(1), reason: 'the sound of the screen goes out again');
            expect(mics(call), hasLength(1));
            unawaited(call.voice.setScreenShare(false));
            await call.pass(const Duration(seconds: 3));
            expect(mics(call), isEmpty);
            await after(call);
          });
        });
      }
    }
  }
}
