// After a lost connection LiveKit sends your shared screen (or capture card) and its sound again, and doesn't list them
// until the voice server has taken them. Whatever you do meanwhile: a share you stopped doesn't come back, nothing goes
// on capturing after you left, and the button says whether you're live.
// ignore_for_file: implementation_imports, invalid_use_of_internal_member
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:livekit_client/livekit_client.dart';
import 'package:livekit_client/src/managers/broadcast_manager.dart' show BroadcastManager;

import 'fake_call.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const moment = Duration(milliseconds: 200);

  bool shared(String id) => id.startsWith('screen') || id.startsWith('sound') || id.startsWith('camera');

  /// What still captures for a share, and what of it the others get.
  Set<String> open(FakeCall call) => call.open.where(shared).toSet();
  Set<String> out(FakeCall call) => call.out.where(shared).toSet();

  /// What the voice server has of your shares.
  List<String> listed(FakeCall call) => [
    for (final publication in call.room.localParticipant!.trackPublications.values)
      if (publication.source == TrackSource.screenShareVideo || publication.source == TrackSource.screenShareAudio)
        publication.track!.mediaStreamTrack.id!,
  ];

  void ended(FakeCall call, {String? reason}) {
    expect(open(call), isEmpty, reason: reason);
    expect(out(call), isEmpty, reason: reason);
    expect(call.voice.sharingScreen, isFalse, reason: reason);
    expect(call.serving, isFalse, reason: 'Android\'s notification: $reason');
    expect(call.recording, isFalse, reason: 'the iPhone\'s recording: $reason');
    if (call.voice.connected) expect(listed(call), isEmpty, reason: reason);
  }

  void live(FakeCall call, {required bool sound, String? reason}) {
    expect(call.voice.sharingScreen, isTrue, reason: reason);
    expect(open(call), hasLength(sound ? 2 : 1), reason: reason);
    expect(out(call), open(call), reason: reason);
    expect(listed(call), unorderedEquals(open(call)), reason: reason);
    if (call.platform == TargetPlatform.android) expect(call.serving, isTrue);
    if (call.platform == TargetPlatform.iOS) expect(call.recording, isTrue);
  }

  // The website is a stand-in, as in mic_sent_again_test.dart.
  for (final (platform, card) in [
    (TargetPlatform.iOS, false),
    (TargetPlatform.android, false),
    (TargetPlatform.windows, false),
    (TargetPlatform.linux, false),
    (TargetPlatform.windows, true),
    (TargetPlatform.linux, true),
  ]) {
    final phone = platform == TargetPlatform.iOS || platform == TargetPlatform.android;
    final sound = !phone && !card;
    final where = '${platform == TargetPlatform.linux ? 'website' : platform.name}${card ? ', capture card' : ''}';

    Future<void> share(FakeCall call, {bool wait = true}) async {
      unawaited(call.voice.setScreenShare(true, cameraId: card ? 'card' : null, sourceId: phone || card ? null : '1', label: 'One'));
      if (wait) await call.pass(const Duration(seconds: 2));
    }

    void again(String name, Future<void> Function(FakeCall call) body) => test('$name ($where)', () {
      final call = FakeCall(platform)
        ..sends = true
        ..fast = true
        ..guarded = platform != TargetPlatform.linux;
      return call.run(() async {
        await call.pass(const Duration(seconds: 2));
        await share(call);
        live(call, sound: sound, reason: 'you went live');
        await body(call);
        // Whatever happened, you can go live again, and stop.
        call.taking = null;
        if (!call.voice.connected) await call.join(id: 'after');
        if (call.voice.sharingScreen) {
          unawaited(call.voice.setScreenShare(false));
          await call.pass(moment);
        }
        ended(call, reason: 'stopped');
        await share(call);
        live(call, sound: sound, reason: 'live once more');
        unawaited(call.voice.leave());
        await call.pass(moment);
        ended(call, reason: 'and left');
      });
    });

    /// The connection is lost and [held] is on its way to the voice server again. Gives what lets it answer.
    Future<Completer<void>> sending(FakeCall call, TrackSource held) async {
      final answer = Completer<void>();
      var asked = false;
      call.taking = (source) async {
        if (source != held || asked) return;
        asked = true;
        await answer.future;
      };
      await call.reconnect(full: true);
      expect(asked, isTrue);
      return answer;
    }

    for (final (during, held) in [
      ('your microphone is sent again before it', TrackSource.microphone),
      ('it is sent again', TrackSource.screenShareVideo),
      if (sound) ('its sound is sent again', TrackSource.screenShareAudio),
    ]) {
      again('nothing else happens while $during', (call) async {
        final before = call.opened.length;
        final said = <bool>{};
        void look() => said.add(call.voice.sharingScreen);
        call.voice.addListener(look);
        final answer = await sending(call, held);
        await call.pass(moment);
        look();
        answer.complete();
        await call.pass(const Duration(seconds: 3));
        call.voice.removeListener(look);
        expect(said, {true}, reason: 'it says you are live all along');
        live(call, sound: sound);
        expect(call.opened, hasLength(before));
      });

      again('stopped while $during', (call) async {
        final answer = await sending(call, held);
        unawaited(call.voice.setScreenShare(false));
        await call.pass();
        expect(call.voice.sharingScreen, isFalse, reason: 'at once');
        await call.pass(moment);
        expect(open(call), isEmpty);
        expect(call.recording || call.serving, isFalse);
        answer.complete();
        await call.pass(const Duration(seconds: 3));
        ended(call);
      });

      for (final (what, off) in <(String, Future<void> Function(FakeCall call))>[
        ('hung up', (call) async => unawaited(call.voice.leave())),
        ('moved to another room', (call) async {
          unawaited(call.voice.leave(switching: true));
          await call.pass(moment);
          ended(call);
          await call.join(id: 'two');
        }),
        ('removed from the call', (call) => call.remove()),
      ]) {
        again('$what while $during', (call) async {
          final answer = await sending(call, held);
          await off(call);
          await call.pass(moment);
          ended(call, reason: 'at once');
          answer.complete();
          await call.pass(const Duration(seconds: 12)); // LiveKit gives up what wasn't answered after ten
          ended(call);
        });
      }

      if (!phone) {
        again('something else is shared while $during', (call) async {
          final answer = await sending(call, held);
          final first = open(call);
          await share(call);
          expect(open(call).intersection(first), isEmpty, reason: 'the first one is closed');
          answer.complete();
          await call.pass(const Duration(seconds: 3));
          live(call, sound: sound);
          expect(open(call).intersection(first), isEmpty);
        });
      }

      again('refused while $during', (call) async {
        final answer = await sending(call, held);
        if (held == TrackSource.microphone) {
          final hold = call.taking!;
          call.taking = (source) async {
            await hold(source);
            if (source == TrackSource.screenShareVideo) throw TrackPublishException('refused');
          };
          answer.complete();
        } else {
          answer.completeError(TrackPublishException('refused'));
        }
        await call.pass(const Duration(seconds: 3));
        if (held == TrackSource.screenShareAudio) {
          live(call, sound: false, reason: 'the picture still goes out');
        } else {
          ended(call);
        }
      });

      for (final stopped in [false, true]) {
        again('the connection is lost once more${stopped ? ' and you stop' : ''} while $during', (call) async {
          final answer = await sending(call, held);
          await call.reconnect(full: true);
          if (stopped) unawaited(call.voice.setScreenShare(false));
          await call.pass(const Duration(seconds: 9));
          if (stopped) expect(open(call), isEmpty);
          // The answer went to the connection that was lost: LiveKit gives up on it.
          answer.completeError(TrackPublishException());
          await call.pass(const Duration(seconds: 3));
          if (stopped || held == TrackSource.screenShareVideo) {
            ended(call);
          } else {
            live(call, sound: sound && held != TrackSource.screenShareAudio);
          }
        });
      }

      if (platform == TargetPlatform.linux) {
        again('stopped from the browser itself while $during', (call) async {
          final track = call.room.localParticipant!.getTrackPublicationBySource(TrackSource.screenShareVideo)!.track!;
          final answer = await sending(call, held);
          track.mediaStreamTrack.onEnded!();
          await call.pass(moment);
          expect(call.voice.sharingScreen, isFalse);
          answer.complete();
          await call.pass(const Duration(seconds: 3));
          ended(call);
        });
      }

      if (platform == TargetPlatform.iOS) {
        again('stopped from iOS itself while $during', (call) async {
          final answer = await sending(call, held);
          unawaited(call.record(false));
          await call.pass(moment);
          expect(call.voice.sharingScreen, isFalse);
          answer.complete();
          await call.pass(const Duration(seconds: 3));
          ended(call);
        });
      }
    }

    if (platform != TargetPlatform.iOS) {
      for (final (point, nearly) in [('is lost', false), ('is nearly back', true)]) {
        again('something else is shared as the connection $point', (call) async {
          final first = open(call);
          Future<void> other() async {
            await share(call, wait: false);
            await call.pass(const Duration(seconds: 1));
          }

          await call.reconnect(full: true, meanwhile: nearly ? null : other, joined: nearly ? other : null);
          await call.pass(const Duration(seconds: 1));
          live(call, sound: sound);
          expect(open(call).intersection(first), isEmpty);
          await call.pass(const Duration(seconds: 25));
          live(call, sound: sound, reason: 'and it stays');
        });
      }
    }

    if (sound) {
      again('the connection is lost as its sound is sent for the first time', (call) async {
        unawaited(call.voice.setScreenShare(false));
        unawaited(call.voice.toggleMic());
        await call.pass(const Duration(seconds: 1));
        // Without a microphone the picture is the first thing LiveKit sends again.
        final local = call.room.localParticipant!;
        unawaited(local.removePublishedTrack(local.getTrackPublicationBySource(TrackSource.microphone)!.sid));
        await call.pass(moment);
        final gone = Completer<void>();
        call.taking = (source) async {
          if (source == TrackSource.screenShareAudio && !gone.isCompleted) await gone.future;
        };
        await share(call);
        await call.reconnect(full: true);
        // LiveKit gives up on the sound, and only then sends the picture again.
        call.taking = (_) => Future.delayed(moment);
        gone.completeError(TrackPublishException());
        await call.pass(const Duration(seconds: 3));
        expect(call.voice.sharingScreen, isTrue);
        final picture = open(call).where((id) => id.startsWith('screen'));
        expect(picture, hasLength(1), reason: 'it captures');
        expect(out(call), containsAll(picture), reason: 'and they see it');
      });
    }

    for (final (what, off) in <(String, Future<void> Function(FakeCall call))>[
      ('hung up', (call) async => unawaited(call.voice.leave())),
      ('stopped', (call) async => unawaited(call.voice.setScreenShare(false))),
      // An iPhone's screen is shared by LiveKit itself: it never says so when that is refused.
      if (platform != TargetPlatform.iOS) ('refused', (call) async {}),
    ]) {
      for (final held in [TrackSource.screenShareVideo, if (sound) TrackSource.screenShareAudio]) {
        again('$what while ${held == TrackSource.screenShareVideo ? 'it' : 'its sound'} is sent for the first time', (call) async {
          unawaited(call.voice.setScreenShare(false));
          await call.pass(const Duration(seconds: 1));
          final answer = Completer<void>();
          call.taking = (source) async {
            if (source == held) await answer.future;
          };
          await share(call);
          expect(open(call), hasLength(sound ? 2 : 1));
          await off(call);
          await call.pass(moment);
          if (what == 'refused') {
            answer.completeError(TrackPublishException('refused'));
            await call.pass(const Duration(seconds: 1));
            if (held == TrackSource.screenShareVideo) ended(call);
          } else {
            expect(open(call), isEmpty, reason: 'at once');
            answer.complete();
            await call.pass(const Duration(seconds: 1));
            ended(call);
          }
        });
      }
    }

    if (sound) {
      for (final (what, refused) in [('', false), (', and refused after it', true)]) {
        again('its sound still goes out when the connection was lost just before$what', (call) async {
          unawaited(call.voice.setScreenShare(false));
          await call.pass(const Duration(seconds: 1));
          var told = 0;
          call.voice.onScreenSilent = () => told++;
          final gone = Completer<void>();
          call.taking = (source) async {
            if (source != TrackSource.screenShareAudio) return;
            if (!gone.isCompleted) await gone.future;
            if (refused) throw TrackPublishException();
          };
          await share(call);
          await call.reconnect(full: true);
          expect(told, 0);
          gone.completeError(TrackPublishException());
          await call.pass(const Duration(seconds: 3));
          live(call, sound: !refused);
          expect(told, refused ? 1 : 0, reason: 'you only hear of it when they can\'t');
        });
      }
    }
  }

  // iOS ends a recording that takes too much memory without a word, so the app can go on believing there is one. Telling
  // the iPhone to stop then would end whatever it records now, as a stream to Twitch.
  test('leaving only stops what the iPhone recorded for this call', () {
    final call = FakeCall(TargetPlatform.iOS)
      ..sends = true
      ..fast = true;
    return call.run(() async {
      await call.pass(const Duration(seconds: 1));
      unawaited(call.voice.setScreenShare(true));
      await call.pass(const Duration(seconds: 1));
      live(call, sound: false);
      unawaited(call.voice.leave());
      await call.pass(const Duration(seconds: 1));
      ended(call);
      BroadcastManager().broadcastStateChanged(true);
      await call.join(id: 'two');
      call.recording = true;
      unawaited(call.voice.leave());
      await call.pass(const Duration(seconds: 1));
      expect(call.recording, isTrue);
      BroadcastManager().broadcastStateChanged(false);
    });
  });

  // A share that starts or ends takes down what's left of an earlier one.
  for (final platform in [TargetPlatform.iOS, TargetPlatform.android, TargetPlatform.windows, TargetPlatform.linux]) {
    for (final first in [true, false]) {
      for (final stop in [true, false]) {
        final what = 'your camera is sent ${first ? 'for the first time' : 'again'} as you ${stop ? 'stop' : 'start'} sharing';
        test('$what (${platform == TargetPlatform.linux ? 'website' : platform.name})', () {
          final call = FakeCall(platform)
            ..sends = true
            ..fast = true;
          return call.run(() async {
            Future<void> share(bool on) async {
              unawaited(call.voice.setScreenShare(on, sourceId: '1'));
              await call.pass(const Duration(seconds: 1));
            }

            await call.pass(const Duration(seconds: 1));
            if (stop) await share(true);
            if (!first) unawaited(call.voice.setCamera(true));
            await call.pass(const Duration(seconds: 1));
            final answer = Completer<void>();
            call.taking = (source) async {
              if (source == TrackSource.camera) await answer.future;
            };
            if (first) {
              unawaited(call.voice.setCamera(true));
              await call.pass(moment);
            } else {
              await call.reconnect(full: true);
            }
            await share(!stop);
            answer.complete();
            await call.pass(const Duration(seconds: 3));
            expect(call.voice.cameraOn, isTrue);
            expect(call.on, hasLength(1), reason: 'it films');
            expect(call.out, contains(call.on.single), reason: 'and they see it');
            expect(call.voice.sharingScreen, !stop);
          });
        });
      }
    }
  }
}
