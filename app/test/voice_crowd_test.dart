// A crowded voice room only asks the app for what concerns whoever comes in, and everyone still sounds as chosen and
// knows who is muted.
// ignore_for_file: implementation_imports, deprecated_member_use
import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:livekit_client/livekit_client.dart';
import 'package:livekit_client/src/proto/livekit_models.pb.dart' show UserPacket;

import 'fake_call.dart';

/// What a message to the others says about you.
Map<String, dynamic> state(UserPacket packet) => jsonDecode(utf8.decode(packet.payload)) as Map<String, dynamic>;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const second = Duration(seconds: 1);
  const streaming = {TrackSource.microphone, TrackSource.screenShareVideo, TrackSource.screenShareAudio};
  const platforms = [TargetPlatform.windows, TargetPlatform.android, TargetPlatform.iOS];

  for (final platform in platforms) {
    // Phones play everyone a bit louder.
    final all = platform == TargetPlatform.windows ? 1.0 : 1.6;

    test('coming into a full room, and someone coming in, sets each new voice twice (${platform.name})', () async {
      final call = FakeCall(platform);
      for (var i = 0; i < 49; i++) {
        call.people['p$i'] = FakePerson('p$i');
      }
      await call.run(() async {
        await call.pass(second);
        expect(call.volumes.length, 98);
        expect({for (final v in call.volumes) v.$1}, hasLength(49));
        call.forget();
        final late = FakePerson('late');
        await call.enter(late);
        expect(call.volumes, [(late.track(TrackSource.microphone), all)]);
        // Their sound starts a moment later: set once more, and only theirs.
        await call.pass(second);
        expect(call.volumes, List.filled(2, (late.track(TrackSource.microphone), all)));
      });
    });

    test('someone who comes in later sounds as you chose for them (${platform.name})', () async {
      final call = FakeCall(platform);
      await call.run(() async {
        call.voice
          ..setVolume('quiet', .5)
          ..setMutedForMe('silent', true)
          ..blocked = {'blocked'};
        await call.pass(second);
        Future<void> enter(String id, double volume) async {
          call.forget();
          final person = FakePerson(id);
          await call.enter(person);
          final mic = person.track(TrackSource.microphone);
          expect(call.volumes, [(mic, volume)], reason: id);
          expect(call.wanted(mic), volume > 0, reason: id);
          // What you change before the second time counts.
          call.voice.setVolume(id, 2);
          call.forget();
          await call.pass(second);
          expect(call.volume(mic), volume > 0 ? 2 * all : 0, reason: id);
        }

        await enter('quiet', .5 * all);
        await enter('silent', 0);
        await enter('blocked', 0);
        await enter('anyone', all);
        unawaited(call.voice.toggleDeafen());
        await call.pass(second);
        call.forget();
        final person = FakePerson('later');
        await call.enter(person);
        await call.pass(second);
        expect(call.volumes, List.filled(2, (person.track(TrackSource.microphone), 0.0)));
        expect(call.wanted(person.track(TrackSource.microphone)), isFalse);
        unawaited(call.voice.toggleDeafen());
        await call.pass(second);
        expect(call.volume(person.track(TrackSource.microphone)), all);
        expect(call.wanted(person.track(TrackSource.microphone)), isTrue);
      });
    });

    test("a watched stream's sound plays whichever arrives first, sound or picture (${platform.name})", () async {
      for (final first in [TrackSource.screenShareAudio, TrackSource.screenShareVideo]) {
        for (final watched in [true, false]) {
          final call = FakeCall(platform);
          final live = FakePerson('live', sends: streaming);
          final sound = live.track(TrackSource.screenShareAudio);
          call.people['live'] = live;
          await call.run(() async {
            if (watched) call.voice.watch('live');
            await call.pass(second);
            final playing = watched ? 1.0 : 0.0;
            expect(call.volume(sound), playing);
            expect(call.wanted(sound), watched);
            // Shared again in other quality: off, and back on in two steps.
            live.sends.removeAll([TrackSource.screenShareVideo, TrackSource.screenShareAudio]);
            await call.update(live);
            await call.pass(second);
            call.forget();
            live.sends.add(first);
            await call.update(live);
            await call.arrive(live, source: first);
            expect(call.volume(sound) ?? 0, 0, reason: 'only $first is there');
            live.sends.addAll(streaming);
            await call.update(live);
            await call.arrive(live, source: streaming.firstWhere((s) => s != first && s != TrackSource.microphone));
            expect(call.volume(sound), playing, reason: '$first first');
            expect(call.wanted(sound), watched);
            await call.pass(second);
            expect(call.volume(sound), playing);
            expect(call.volumes.map((v) => v.$1).toSet(), {sound}, reason: 'their voice was left alone');
          });
        }
      }
    });
  }

  test("someone coming in doesn't put off what is still to be done for everyone", () async {
    final call = FakeCall(TargetPlatform.windows);
    final one = FakePerson('one'), two = FakePerson('two');
    call.people.addAll({'one': one, 'two': two});
    await call.run(() async {
      await call.pass(second);
      call.voice.setMutedForMe('one', true);
      await call.pass();
      call.forget();
      await call.pass(const Duration(milliseconds: 400));
      await call.enter(FakePerson('late'));
      expect(call.volumes, hasLength(1));
      call.forget();
      await call.pass(const Duration(milliseconds: 300)); // 700 ms after muting
      expect(call.volume(one.track(TrackSource.microphone)), 0);
      expect(call.volume(two.track(TrackSource.microphone)), 1);
    });
  });

  test('nothing is set anymore for someone who left straight away, or after hanging up', () async {
    final call = FakeCall(TargetPlatform.windows);
    await call.run(() async {
      final person = FakePerson('short');
      await call.enter(person);
      await call.exit(person);
      call.forget();
      await call.pass(second);
      expect(call.volumes, isEmpty);
      await call.enter(FakePerson('other'));
      call.voice.leave();
      call.forget();
      await call.pass(second);
      expect(call.volumes, isEmpty);
    });
  });

  test('whatever happens in a call, everyone ends up as a look at the whole room would set them', () async {
    for (var seed = 0; seed < 12; seed++) {
      final random = Random(seed);
      final platform = platforms[seed % platforms.length];
      final call = FakeCall(platform);
      for (var i = 0; i < 4; i++) {
        call.people['p$i'] = FakePerson('p$i', sends: random.nextBool() ? streaming : const {TrackSource.microphone});
      }
      var made = 4;
      final log = <String>[];
      await call.run(() async {
        String anyone() => 'p${random.nextInt(made)}';
        Future<void> step() async {
          final id = anyone();
          final here = call.people[id];
          final what = random.nextInt(13);
          log.add('$what $id');
          switch (what) {
            case 0 || 1:
              await call.enter(FakePerson('p${made++}', sends: random.nextBool() ? streaming : const {TrackSource.microphone}));
            case 2:
              if (here != null) await call.exit(here);
            case 3:
              if (here == null) await call.enter(FakePerson(id, sends: streaming));
            case 4:
              if (here == null) return;
              for (final source in [TrackSource.screenShareVideo, TrackSource.screenShareAudio]) {
                if (random.nextBool()) continue;
                final on = !here.sends.contains(source);
                on ? here.sends.add(source) : here.sends.remove(source);
                await call.update(here);
                if (on) await call.arrive(here, source: source);
              }
            case 5:
              call.voice.setMutedForMe(id, random.nextBool());
            case 6:
              call.voice.setVolume(id, random.nextInt(5) / 2);
            case 7:
              call.voice.isWatching(id) ? call.voice.stopWatching(id) : call.voice.watch(id);
            case 8:
              call.voice.blocked = {if (random.nextBool()) id};
            case 9:
              unawaited(call.voice.toggleDeafen());
            case 10:
              call.voice.setStreamMuted(id, random.nextBool());
            case 11:
              call.voice.setStreamVolume(id, random.nextInt(4) / 2);
            case 12:
              await call.reconnect(full: random.nextBool());
          }
        }

        Map<String, (bool, double?)> heard() => {
          for (final person in call.room.remoteParticipants.values)
            for (final p in person.audioTrackPublications)
              if (p.track != null) p.sid: (p.enabled, call.volume(p.sid)),
        };

        for (var i = 0; i < 40; i++) {
          await step();
          await call.pass(Duration(milliseconds: random.nextInt(4) * 250));
          if (i % 8 != 7) continue;
          await call.pass(second);
          final now = heard();
          // Muting somebody who isn't here goes through the whole room.
          call.voice.setMutedForMe('nobody', !call.voice.isMutedForMe('nobody'));
          await call.pass(second);
          expect(now, heard(), reason: 'seed $seed: ${log.join(', ')}');
          expect(now.values.any((v) => v.$2 == null), isFalse);
        }
      });
    }
  });

  group('your mute and deafen state', () {
    // Who a message goes to (nobody named: everyone in the room), and what it says.
    List<(String, bool, bool)> said(FakeCall call) => [
      for (final packet in call.packets)
        (
          packet.destinationIdentities.isEmpty ? 'everyone' : packet.destinationIdentities.join(' '),
          state(packet)['micOff'] as bool,
          state(packet)['deafened'] as bool,
        ),
    ];

    test('is told to whoever comes in, and once more when their connection is up, but not again to everyone', () async {
      final call = FakeCall(TargetPlatform.windows);
      for (var i = 0; i < 9; i++) {
        call.people['p$i'] = FakePerson('p$i');
      }
      final server = <(bool, bool)>[];
      await call.run(() async {
        call.voice.onAnnounce = (_, {required micOff, required deafened}) => server.add((micOff, deafened));
        await call.pass(second);
        expect(said(call), [('everyone', false, false)]);
        unawaited(call.voice.toggleMic());
        await call.pass(second);
        expect(server, [(true, false)]);
        final whole = call.packets.last;
        call.forget();
        final late = FakePerson('late', active: false);
        await call.enter(late);
        expect(said(call), [('late', true, false)]);
        late.active = true;
        await call.update(late);
        expect(said(call), [('late', true, false), ('late', true, false)]);
        for (final packet in call.packets) {
          // As everyone hears it, older apps too.
          expect(packet.topic, whole.topic);
          expect(packet.payload, whole.payload);
        }
        // Not for whatever else is said about them later.
        late.sends.add(TrackSource.camera);
        await call.update(late);
        await call.pass(second);
        expect(call.packets, hasLength(2));
        // Someone whose connection is up already.
        await call.enter(FakePerson('later'));
        await call.pass(second);
        expect(said(call).skip(2), [('later', true, false)]);
        // Someone who leaves before that is forgotten.
        final short = FakePerson('short', active: false);
        await call.enter(short);
        await call.exit(short);
        call.forget();
        short.active = true;
        await call.enter(short);
        expect(said(call), [('short', true, false)]);
        expect(server, [(true, false)]); // your own server knows
      });
    });

    test('goes to everyone when it changes, and after a reconnect', () async {
      final call = FakeCall(TargetPlatform.windows);
      call.people['one'] = FakePerson('one', sends: streaming);
      await call.run(() async {
        await call.enter(FakePerson('two'));
        await call.pass(second);
        call.forget();
        unawaited(call.voice.toggleMic());
        await call.pass(second);
        unawaited(call.voice.toggleDeafen());
        await call.pass(second);
        call.voice.watch('one');
        await call.pass(second);
        expect(said(call), [('everyone', true, false), ('everyone', true, true), ('everyone', true, true)]);
        expect(state(call.packets.last)['watching'], ['one']);
        for (final full in [false, true]) {
          call.forget();
          await call.reconnect(full: full);
          await call.pass(second);
          expect(said(call), contains(('everyone', true, true)), reason: 'full: $full');
        }
      });
    });

    test('goes to everyone when someone comes in and a change has not reached the others yet', () async {
      final call = FakeCall(TargetPlatform.windows);
      call.people['one'] = FakePerson('one');
      final server = <(bool, bool)>[];
      await call.run(() async {
        call.voice.onAnnounce = (_, {required micOff, required deafened}) => server.add((micOff, deafened));
        await call.pass(second);
        call.forget();
        // Muted, but it's not its turn yet (the microphone can still be busy with something else).
        call.voice.micOn = false;
        await call.enter(FakePerson('two'));
        expect(said(call), [('everyone', true, false)]);
        expect(server, [(true, false)]);
        // Still on its way.
        final slow = Completer<void>();
        call
          ..forget()
          ..sending = () => slow.future;
        unawaited(call.voice.toggleMic());
        await call.pass();
        call.sending = null;
        await call.enter(FakePerson('three'));
        expect(said(call), [('everyone', false, false)]);
        slow.complete();
        await call.pass(second);
        await call.enter(FakePerson('four'));
        expect(said(call).last, ('four', false, false));
        // Lost on the way: to everyone or to somebody.
        for (final lose in [() async => unawaited(call.voice.toggleMic()), () => call.enter(FakePerson('five'))]) {
          call.sending = () async => throw StateError('no connection');
          await lose();
          await call.pass(second);
          call
            ..sending = null
            ..forget();
          await call.enter(FakePerson('after ${call.people.length}'));
          expect(said(call), [('everyone', true, false)]);
          await call.pass(second);
        }
      });
    });

    test('is what everyone in the room knows, whatever happens', () async {
      for (var seed = 0; seed < 12; seed++) {
        final random = Random(seed);
        final call = FakeCall(platforms[seed % platforms.length]);
        call.people['p0'] = FakePerson('p0', sends: streaming);
        var made = 1;
        final log = <String>[];
        // What each of the others heard last. A message to someone whose connection isn't up yet is lost here (the
        // voice server keeps it for them).
        final known = <String, String>{};
        await call.run(() async {
          void hear() {
            for (final packet in call.packets) {
              final to = packet.destinationIdentities;
              for (final person in call.people.values) {
                if (person.active && (to.isEmpty || to.contains(person.id))) known[person.id] = utf8.decode(packet.payload);
              }
            }
            call.forget();
          }

          for (var i = 0; i < 40; i++) {
            final id = 'p${random.nextInt(made)}';
            final here = call.people[id];
            final what = random.nextInt(10);
            log.add('$what $id');
            switch (what) {
              case 0 || 1:
                await call.enter(FakePerson('p${made++}', active: random.nextBool()));
              case 2:
                if (here == null) {
                  await call.enter(FakePerson(id, active: random.nextBool()));
                } else {
                  await call.exit(here);
                  known.remove(id);
                }
              case 3 || 4:
                if (here != null) await call.update(here..active = true);
              case 5:
                unawaited(call.voice.toggleMic());
              case 6:
                unawaited(call.voice.toggleDeafen());
              case 7:
                call.voice.isWatching('p0') ? call.voice.stopWatching('p0') : call.voice.watch('p0');
              case 8:
                await call.reconnect(full: random.nextBool());
              case 9:
                await call.silence(random.nextBool());
            }
            hear();
            if (random.nextBool()) continue;
            await call.pass(second);
            hear();
            for (final person in call.people.values.where((p) => p.active)) {
              final heard = jsonDecode(known[person.id]!) as Map<String, dynamic>;
              expect(
                (heard['micOff'], heard['deafened'], (heard['watching'] as List).contains('p0')),
                (!call.voice.micOn || call.voice.serverMuted, call.voice.deafened, call.voice.isWatching('p0')),
                reason: 'seed $seed, ${person.id}: ${log.join(', ')}',
              );
            }
          }
        });
      }
    });
  });
}
