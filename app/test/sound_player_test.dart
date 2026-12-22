import 'package:audioplayers/audioplayers.dart';
import 'package:destinova/api.dart';
import 'package:destinova/com.dart' show ComCue;
import 'package:destinova/soundboard.dart';
import 'package:destinova/sounds.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

class _Player extends Fake implements AudioPlayer {
  int starts = 0;
  int stops = 0;
  int contexts = 0;
  bool disposed = false;
  double? loudness;
  ReleaseMode? lastMode;

  @override
  PlayerState state = PlayerState.stopped;

  @override
  set positionUpdater(Object? value) => expect(value, isNull);

  @override
  Future<void> setVolume(double volume) async => loudness = volume;

  @override
  Future<void> setAudioContext(AudioContext ctx) async => contexts++;

  @override
  Future<void> setReleaseMode(ReleaseMode releaseMode) async => lastMode = releaseMode;

  @override
  Stream<void> get onPlayerComplete => Stream<void>.value(null);

  @override
  Future<void> play(
    Source source, {
    double? volume,
    double? balance,
    AudioContext? ctx,
    Duration? position,
    PlayerMode? mode,
  }) async {
    starts++;
    if (volume != null) loudness = volume;
  }

  @override
  Future<void> stop() async => stops++;

  @override
  Future<void> dispose() async => disposed = true;
}

void main() {
  const windows = TargetPlatform.windows;
  final players = <_Player>[];
  _Player create() {
    final player = _Player();
    players.add(player);
    return player;
  }

  final api = Api('https://sounds.invalid');
  final sound = SoundboardSound('1', 'beep', '🎺', '/beep');
  setUp(players.clear);

  testWidgets('a COM tick repeats freely but never cuts off a longer sound', (tester) async {
    final sounds = Sounds.withPlayers(create);
    await sounds.init();
    sounds.matchmaking(ComCue.found);
    await tester.pump();
    players.single.state = PlayerState.playing;
    sounds.matchmaking(ComCue.playerAccept);
    await tester.pump();
    expect(players.single.starts, 1);
    sounds.matchmaking(ComCue.youAccept);
    await tester.pump();
    expect(players.single.starts, 2);
    players.single.state = PlayerState.completed;
    sounds
      ..matchmaking(ComCue.playerAccept)
      ..matchmaking(ComCue.playerAccept);
    await tester.pump();
    expect(players.single.starts, 4);
  }, variant: TargetPlatformVariant.only(windows));

  testWidgets('Windows creates independent alerts, ringtone and chimes only on use', (tester) async {
    final sounds = Sounds.withPlayers(create);
    await sounds.init();
    sounds
      ..setAlertVolume(.5)
      ..ringSound = false
      ..calling(true)
      ..voiceSounds = false
      ..otherJoined();
    expect(await sounds.opening(MicCue.join, MicSounds.off, headphones: true), isTrue);
    expect(players, isEmpty);
    sounds.message();
    await tester.pump();
    expect(players.single.starts, 1);
    expect(players.single.loudness, .3);
    sounds.ringSound = true;
    await tester.pump();
    expect(players.last.lastMode, ReleaseMode.loop);
    expect(players.last.loudness, .3);
    final opening = sounds.opening(MicCue.join, MicSounds.full, headphones: true);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 151));
    expect(await opening, isTrue);
    expect(players, hasLength(3));
    expect(players.map((p) => p.starts), [1, 1, 1]);
    sounds
      ..calling(false)
      ..setAlertVolume(1)
      ..pinged()
      ..left();
    await tester.pump();
    expect(players.map((p) => p.starts), [2, 1, 2]);
    expect(players.map((p) => p.stops), [0, 1, 0]);
    expect(players.map((p) => p.loudness), everyElement(.6));
  }, variant: TargetPlatformVariant.only(windows), skip: kIsWeb);

  testWidgets('the Windows soundboard grows for overlap and reuses idle slots', (tester) async {
    final board = Soundboard.withPlayers(api, create);
    await board.init();
    board
      ..setVolume(0)
      ..preview(sound)
      ..setVolume(.4);
    expect(players, isEmpty);
    board.preview(sound);
    expect(players.single.loudness, .4);
    await tester.pump(Soundboard.maxLength);
    expect(players.single.stops, 1);
    board.preview(sound);
    expect(players.single.starts, 2);
    board
      ..preview(sound)
      ..preview(sound)
      ..preview(sound);
    expect(players.map((p) => p.starts), [3, 1, 1]);
    expect(players.map((p) => p.loudness), everyElement(.4));
    board.dispose();
    expect(players.every((p) => p.disposed), isTrue);
  }, variant: TargetPlatformVariant.only(windows), skip: kIsWeb);

  testWidgets('Android configures all six players before a call', (tester) async {
    final board = Soundboard.withPlayers(api, create);
    final sounds = Sounds.withPlayers(create);
    await sounds.init();
    await board.init();
    expect(players, hasLength(6));
    expect(players.every((p) => p.contexts == 1), isTrue);
    board.preview(sound);
    sounds.message();
    await tester.pump();
    expect(players, hasLength(6));
    expect(players.every((p) => p.contexts == 1), isTrue);
    board.dispose();
  }, variant: TargetPlatformVariant.only(TargetPlatform.android), skip: kIsWeb);
}
