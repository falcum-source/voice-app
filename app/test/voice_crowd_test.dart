// A crowded voice room only asks the app for what concerns whoever comes in, and everyone still sounds as chosen.
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:livekit_client/livekit_client.dart';

import 'fake_call.dart';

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
        call.voice.toggleDeafen();
        await call.pass(second);
        call.forget();
        final person = FakePerson('later');
        await call.enter(person);
        await call.pass(second);
        expect(call.volumes, List.filled(2, (person.track(TrackSource.microphone), 0.0)));
        expect(call.wanted(person.track(TrackSource.microphone)), isFalse);
        call.voice.toggleDeafen();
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
              call.voice.toggleDeafen();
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
}
