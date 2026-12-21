import 'dart:async';

import 'package:crypto/crypto.dart' show sha256;
import 'package:destinova/mic_chain.dart';
import 'package:destinova/sounds.dart';
import 'package:flutter/foundation.dart' show ValueNotifier;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:livekit_client/livekit_client.dart';

class _Capture extends Fake implements LocalAudioTrack {
  @override
  bool muted = false;
  @override
  bool isActive = true;
  @override
  AudioCaptureOptions currentOptions = const AudioCaptureOptions();

  bool acceptsLive = true;
  int updates = 0;
  int opens = 0;
  bool silenced = false;

  @override
  // ignore: experimental_member_use
  Future<void> setAudioProcessingOptions(AudioProcessingOptions options) async {
    updates++;
    if (!acceptsLive) throw UnsupportedError('driver needs a restart');
    currentOptions = currentOptions.copyWith(processing: options);
  }

  @override
  Future<void> restartTrack([Object? options]) async {
    opens++;
    currentOptions = options as AudioCaptureOptions;
    isActive = true;
    silenced = false;
  }

  @override
  Future<void> disable() async => silenced = true;

  @override
  Future<bool> stop() async {
    isActive = false;
    return true;
  }
}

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

  test('joining a voice channel uses the live 0.1.36 chime on speakers and headphones', () async {
    const hashes = {
      'join': 'e29eb93f30e2a036d822e8e6bfebb5fccce19a76379f1166110505de693a806b',
      'winter_join': 'b2f407468e835b84640d5abfbf2dedaee32351f5ae62bb9862993f15d3cb92e9',
      'christmas_join': '17b1f5a2f92a33810716ea9ad5fdfb12275693692b3cc22c1d0be2ed8581e0e4',
    };
    for (final theme in [null, 'winter', 'christmas', 'unknown']) {
      final name = theme == 'winter' || theme == 'christmas' ? '${theme}_join' : 'join';
      final asset = 'sounds/$name.wav';
      final bytes = await rootBundle.load('assets/$asset');
      expect(sha256.convert(bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes)).toString(), hashes[name]);
      for (final headphones in [false, true]) {
        for (final mode in MicSounds.values) {
          expect(mode.asset(MicCue.join, headphones: headphones, theme: theme), mode == MicSounds.off ? isNull : asset);
        }
      }
    }
  });

  test('Auto plays full unmute everywhere and shortens undeafen on speakers', () async {
    for (final theme in [null, 'winter', 'christmas', 'unknown']) {
      for (final cue in [MicCue.unmute, MicCue.undeafen]) {
        final speaker = MicSounds.automatic.asset(cue, headphones: false, theme: theme)!;
        final full = MicSounds.automatic.asset(cue, headphones: true, theme: theme)!;
        expect(speaker, cue == MicCue.unmute ? full : 'sounds/short_undeafen.wav');
        expect(full, 'sounds/${cue.name}.wav');
        expect(MicSounds.full.asset(cue, headphones: false, theme: theme), full);
        expect(MicSounds.off.asset(cue, headphones: false, theme: theme), isNull);
        expect(MicSounds.off.asset(cue, headphones: true, theme: theme), isNull);
        final data = await rootBundle.load('assets/$speaker');
        if (cue == MicCue.unmute) {
          expect(data.lengthInBytes, greaterThan(44 + 48000));
        } else {
          expect(data.lengthInBytes, inInclusiveRange(44 + 9600, 44 + 19200));
        }
        expect(data.getInt16(44), 0);
        expect(data.getInt16(data.lengthInBytes - 2), 0);
      }
    }
  });

  testWidgets('a short chime can finish before the play request returns', (tester) async {
    final events = StreamController<void>.broadcast(sync: true);
    bool? finished;
    unawaited(
      Sounds.playOpening(events.stream, () async {
        events.add(null);
      }).then((result) => finished = result),
    );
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

  testWidgets('a processor first available during capture can guard the very first call', (tester) async {
    var started = false;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return started;
    });
    final guarded = await startup.startCapture(() async {
      expect(calls.single.method, 'settle');
      expect(startup.attached, isFalse);
      started = true;
    }, current: () => true);
    expect(guarded, isTrue);
    expect(startup.attached, isTrue);
    expect(calls.map((call) => call.method), ['settle', 'settle']);
  }, variant: platforms);

  testWidgets('leaving during capture cannot rearm the next room’s microphone', (tester) async {
    var current = true;
    final guarded = await startup.startCapture(() async {
      current = false;
    }, current: () => current);
    expect(guarded, isFalse);
    expect(calls.single.method, 'settle');
  }, variant: platforms);

  testWidgets('cancelling while the processor starts skips capture', (tester) async {
    var current = true;
    messenger.setMockMethodCallHandler(channel, (_) async {
      current = false;
      return true;
    });
    final guarded = await startup.startCapture(() async => fail('left the call'), current: () => current);
    expect(guarded, isFalse);
  }, variant: platforms);

  testWidgets('missing native processor keeps the track-level protection', (tester) async {
    expect(await startup.settle(), isTrue);
    messenger.setMockMethodCallHandler(channel, (_) async => false);
    expect(await startup.settle(), isFalse);
    expect(startup.attached, isFalse);
    messenger.setMockMethodCallHandler(channel, (_) async => throw MissingPluginException());
    expect(await startup.settle(), isFalse);
  }, variant: platforms);

  testWidgets('a late processor protects unmute without a second restart or a timed wait', (tester) async {
    final current = ValueNotifier(true);
    addTearDown(current.dispose);
    final track = _Capture()
      ..muted = true
      ..isActive = false;
    final ready = await startup.prepareUnmute(
      track,
      options: () => AudioCaptureOptions(noiseSuppression: !startup.attached),
      current: () => current.value,
      changes: current,
    );
    expect(ready, isTrue);
    expect(track.opens, 1);
    expect(track.updates, 1);
    expect(track.currentOptions.noiseSuppression, isFalse);
    expect(track.isActive && track.muted && track.silenced, isTrue);
  }, variant: platforms);

  testWidgets('unmute without a processor waits in silence and can be cancelled', (tester) async {
    messenger.setMockMethodCallHandler(channel, (_) async => false);
    for (final cancel in [true, false]) {
      final current = ValueNotifier(true);
      addTearDown(current.dispose);
      final track = _Capture()
        ..muted = true
        ..isActive = false;
      bool? ready;
      final preparing = startup
          .prepareUnmute(
            track,
            options: () => const AudioCaptureOptions(),
            current: () => current.value,
            changes: current,
          )
          .then((value) => ready = value);
      await tester.pump();
      expect(track.muted && track.silenced, isTrue);
      if (cancel) {
        current.value = false;
        await tester.pump();
      } else {
        await tester.pump(const Duration(milliseconds: 1999));
        expect(ready, isNull);
        await tester.pump(const Duration(milliseconds: 1));
      }
      await preparing;
      expect(ready, !cancel);
      expect(track.isActive, !cancel);
      expect(track.muted && track.silenced, isTrue);
      expect(track.opens, 1);
      expect(track.updates, 0);
    }
  }, variant: platforms);

  testWidgets('a brief press during fallback warmup cannot send or be queued', (tester) async {
    final startup = MicStartup();
    final track = _Capture()..muted = true;
    var pressed = false;
    void apply() {
      if (!startup.warming(track)) track.muted = !pressed;
    }

    startup.waitForCleanup(track, apply);
    pressed = true;
    await tester.pump(const Duration(milliseconds: 1050));
    apply();
    expect(track.muted, isTrue);
    pressed = false;
    await tester.pump(const Duration(milliseconds: 950));
    expect(startup.warming(track), isFalse);
    expect(track.muted, isTrue);
    pressed = true;
    apply();
    expect(track.muted, isFalse);
  });

  testWidgets('switching devices or leaving cancels only the previous fallback', (tester) async {
    final startup = MicStartup();
    final first = _Capture();
    final other = _Capture();
    var sent = 0;
    startup.waitForCleanup(first, () => fail('stale microphone'));
    await tester.pump(const Duration(seconds: 1));
    startup.waitForCleanup(other, () => sent++);
    expect(startup.warming(first), isFalse);
    expect(startup.warming(other), isTrue);
    await tester.pump(const Duration(milliseconds: 1999));
    expect(sent, 0);
    await tester.pump(const Duration(milliseconds: 1));
    expect(sent, 1);
    startup.waitForCleanup(other, () => fail('after hangup'));
    startup.leave();
    await tester.pump(MicStartup.settling);
    expect(startup.warming(other), isFalse);
  });

  test('a late processor can retire fallback suppression without restarting or duplicating updates', () async {
    final track = _Capture();
    const options = AudioCaptureOptions(noiseSuppression: false);
    expect(await MicStartup.updateLive(track, options), isTrue);
    expect(await MicStartup.updateLive(track, options), isTrue);
    expect(track.currentOptions.noiseSuppression, isFalse);
    expect(track.updates, 1);
    expect(track.opens, 0);
  });

  test('settings and device changes keep a stopped or push-to-talk microphone muted', () async {
    const options = AudioCaptureOptions(deviceId: 'headset', highPassFilter: false, echoCancellation: false);
    for (final pushToTalk in [false, true]) {
      final track = _Capture()
        ..muted = true
        ..isActive = pushToTalk
        ..acceptsLive = false;
      expect(await MicStartup.updateLive(track, options), isFalse);
      expect(await MicStartup.restart(track, options), isTrue);
      expect(track.currentOptions, same(options));
      expect(track.opens, 0);
      expect(track.updates, pushToTalk ? 1 : 0);
      expect(track.muted, isTrue);
    }
  });

  for (final (before, after) in [(true, true), (true, false), (false, false)]) {
    testWidgets('a driver rejecting live changes checks protection before $before and after $after', (tester) async {
      final track = _Capture()..acceptsLive = false;
      var guard = 0;
      var replaced = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'settle');
        return ++guard == 1 ? before : after;
      });
      startup.waitForCleanup(track, () => fail('stale warmup'));
      final deferred = await startup.reconfigure(
        track,
        options: () => const AudioCaptureOptions(noiseSuppression: false),
        current: () => true,
        live: () => true,
        republish: () async {
          expect(track.silenced, isTrue);
          replaced++;
        },
      );
      await tester.pump(MicStartup.settling);
      expect(deferred, isFalse);
      expect(track.opens, before ? 1 : 0);
      expect(guard, before ? 2 : 1);
      expect(replaced, after ? 0 : 1);
      expect(startup.attached, after);
    }, variant: platforms);
  }

  testWidgets('a settings change racing a mute or hangup cannot open a new microphone', (tester) async {
    for (final leave in [false, true]) {
      final track = _Capture()..acceptsLive = false;
      var current = true;
      var live = true;
      messenger.setMockMethodCallHandler(channel, (call) async {
        current = !leave;
        live = false;
        if (leave) startup.leave();
        return true;
      });
      final deferred = await startup.reconfigure(
        track,
        options: () => const AudioCaptureOptions(noiseSuppression: false),
        current: () => current,
        live: () => live,
        republish: () async => fail('cancelled'),
      );
      expect(deferred, !leave);
      expect(track.opens, 0);
    }
  }, variant: platforms);

  test('mute during a live switch silences the replacement mic', () async {
    final track = _Capture();
    final changing = MicStartup.restart(track, const AudioCaptureOptions(deviceId: 'headset'));
    track.muted = true;
    expect(await changing, isFalse);
    expect(track.opens, 1);
    expect(track.silenced, isTrue);
  });
}
