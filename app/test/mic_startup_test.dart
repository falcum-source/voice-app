import 'dart:async';

import 'package:destinova/mic_chain.dart';
import 'package:destinova/sounds.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const channel = MethodChannel('destinova/mic');
  final platforms = TargetPlatformVariant({TargetPlatform.windows, TargetPlatform.android, TargetPlatform.iOS});
  final messenger = TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  final calls = <MethodCall>[];
  late MicStartup startup;

  setUp(() {
    calls.clear();
    startup = MicStartup();
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return call.method == 'settle' ? true : null;
    });
  });

  tearDown(() {
    startup.leave();
    messenger.setMockMethodCallHandler(channel, null);
  });

  test('only speakers shorten the opening sound, with matching seasonal notes', () async {
    for (final theme in [null, 'winter', 'christmas', 'unknown']) {
      for (final cue in MicCue.values) {
        final short = MicSounds.automatic.asset(cue, headphones: false, theme: theme)!;
        final full = MicSounds.automatic.asset(cue, headphones: true, theme: theme)!;
        final season = cue == MicCue.join && (theme == 'winter' || theme == 'christmas') ? '${theme}_' : '';
        expect(short, 'sounds/short_$season${cue.name}.wav');
        expect(full, 'sounds/$season${cue.name}.wav');
        expect(MicSounds.full.asset(cue, headphones: false, theme: theme), full);
        expect(MicSounds.off.asset(cue, headphones: false, theme: theme), isNull);
        expect(MicSounds.off.asset(cue, headphones: true, theme: theme), isNull);
        final data = await rootBundle.load('assets/$short');
        // The mono 48 kHz PCM16 sounds fit into 200 ms and fade to silence.
        expect(data.lengthInBytes, inInclusiveRange(44 + 9600, 44 + 19200));
        expect(data.getInt16(44), 0);
        expect(data.getInt16(data.lengthInBytes - 2), 0);
      }
    }
  });

  testWidgets('a short chime can finish before the play request returns', (tester) async {
    final events = StreamController<void>.broadcast(sync: true);
    bool? finished;
    unawaited(Sounds.playOpening(events.stream, () async {
      events.add(null);
    }).then((result) => finished = result));
    await tester.pump();
    expect(finished, isNull);
    await tester.pump(const Duration(milliseconds: 149));
    expect(finished, isNull);
    await tester.pump(const Duration(milliseconds: 1));
    expect(finished, isTrue);
    expect(events.hasListener, isFalse);
    await events.close();
  });

  testWidgets('missing playback completion leaves the native safety timeout in control', (tester) async {
    final events = StreamController<void>.broadcast();
    final finished = Sounds.playOpening(events.stream, () async {});
    await tester.pump(const Duration(seconds: 2));
    expect(await finished, isFalse);
    expect(events.hasListener, isFalse);
    await events.close();
  });

  testWidgets('failure to start a chime releases the completion listener', (tester) async {
    final events = StreamController<void>.broadcast();
    final finished = Sounds.playOpening(events.stream, () => throw StateError('no output device'));
    await tester.pump();
    expect(await finished, isFalse);
    expect(events.hasListener, isFalse);
    await events.close();
  });

  testWidgets('speakers wait for this call’s join sound, even across a mic switch', (tester) async {
    final old = Completer<bool>();
    final current = Completer<bool>();
    startup.opening(old.future, headphones: false);
    startup.leave();
    startup.opening(current.future, headphones: false);
    expect(await startup.settle(), isTrue);
    old.complete(true);
    await tester.pump();
    expect(await startup.settle(), isTrue);
    expect(calls.map((c) => c.arguments), [true, true]);
    current.complete(true);
    await tester.pump();
    expect(await startup.settle(), isTrue);
    expect(calls.map((c) => c.method), ['settle', 'settle', 'chimeDone', 'settle']);
    expect(calls.last.arguments, isFalse);
  }, variant: platforms);

  testWidgets('headphones start the speech gate without waiting for playback', (tester) async {
    startup.opening(Future.value(true), headphones: true);
    expect(await startup.settle(), isTrue);
    await tester.pump();
    expect(calls.single.arguments, isFalse);
  }, variant: platforms);

  testWidgets('unconfirmed playback never unlocks the guard early or delays a later mic', (tester) async {
    startup.opening(Future.value(false), headphones: false);
    await tester.pump(const Duration(milliseconds: 1999));
    await startup.settle();
    expect(calls.single.arguments, isTrue);
    await tester.pump(const Duration(milliseconds: 1));
    await startup.settle();
    expect(calls.last.arguments, isFalse);
    expect(calls.every((c) => c.method == 'settle'), isTrue);
  }, variant: platforms);

  testWidgets('missing native processor keeps the track-level protection', (tester) async {
    messenger.setMockMethodCallHandler(channel, (_) async => false);
    expect(await startup.settle(), isFalse);
    messenger.setMockMethodCallHandler(channel, (_) async => throw MissingPluginException());
    expect(await startup.settle(), isFalse);
  }, variant: platforms);
}
