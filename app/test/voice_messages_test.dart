import 'dart:async';
import 'dart:typed_data';

import 'package:audioplayers/audioplayers.dart';
import 'package:destinova/api.dart';
import 'package:destinova/voice_messages.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:record/record.dart';

class _Recorder extends Fake implements AudioRecorder {
  final permission = Completer<bool>();
  final started = <String>[];
  int stops = 0;
  bool disposed = false;
  bool failStop = false;
  Completer<void>? nativeStart;

  @override
  Future<bool> hasPermission({bool request = true}) => permission.future;

  @override
  Future<bool> isEncoderSupported(AudioEncoder encoder) async => encoder == AudioEncoder.wav;

  @override
  Future<void> start(RecordConfig config, {required String path}) async {
    started.add(path);
    await nativeStart?.future;
  }

  @override
  Future<String?> stop() async {
    stops++;
    if (failStop) throw StateError('audio route changed');
    return null;
  }

  @override
  Stream<Amplitude> onAmplitudeChanged(Duration interval) => const Stream.empty();

  @override
  Future<void> dispose() async => disposed = true;

  VoiceRecorder get recorder =>
      VoiceRecorder.forTesting(this, ({bool wav = false}) async => wav ? 'clip.wav' : 'clip.m4a');
}

class _Player extends Fake implements AudioPlayer {
  final sources = <String>[];
  @override
  Future<void> stop() async {}

  @override
  Future<void> play(
    Source source, {
    double? volume,
    double? balance,
    AudioContext? ctx,
    Duration? position,
    PlayerMode? mode,
  }) async {
    sources.add((source as UrlSource).url);
  }
}

class _Api extends Api {
  _Api() : super('https://example.test', token: 'test');
  final requests = <String, Completer<Uint8List?>>{};
  @override
  Future<Uint8List?> attachment(String id, {String? chatId, int? enc}) =>
      (requests[id] = Completer<Uint8List?>()).future;
}

ChatVoice _clip(String id) => ChatVoice(id, const Duration(seconds: 1), const []);

void main() {
  testWidgets('a cancelled microphone prompt must not start recording when permission arrives', (tester) async {
    final native = _Recorder();
    final recorder = native.recorder;
    final start = recorder.start();
    await recorder.cancel();
    native.permission.complete(true);
    await tester.pump();
    expect(await start, isFalse);
    expect(native.started, isEmpty);
    expect(recorder.recording, isFalse);
    recorder.dispose();
  });

  testWidgets('repeated taps start only once and a native WAV fallback gets a real path', (tester) async {
    final native = _Recorder();
    final recorder = native.recorder;
    final first = recorder.start();
    final second = recorder.start();
    native.permission.complete(true);
    await tester.pump();
    expect(await first, isTrue);
    expect(await second, isTrue);
    expect(native.started, ['clip.wav']);
    await recorder.cancel();
    expect(native.stops, 1);
    recorder.dispose();
  });

  testWidgets('holding the mic again while a cancelled recording still opens records', (tester) async {
    final native = _Recorder()..nativeStart = Completer<void>();
    final recorder = native.recorder;
    native.permission.complete(true);
    final first = recorder.start();
    await tester.pump();
    expect(native.started, hasLength(1));
    await recorder.cancel();
    final second = recorder.start();
    native.nativeStart!.complete();
    await tester.pump();
    expect(native.stops, 1, reason: 'the cancelled recording is thrown away');
    expect(await first, isTrue);
    expect(await second, isTrue);
    expect(native.started, hasLength(2));
    expect(recorder.recording, isTrue);
    await recorder.cancel();
    recorder.dispose();
  });

  testWidgets('disposing the chat while the device starts the mic discards the recording', (tester) async {
    final native = _Recorder()..nativeStart = Completer<void>();
    final recorder = native.recorder;
    native.permission.complete(true);
    final start = recorder.start();
    await tester.pump();
    expect(native.started, hasLength(1));
    recorder.dispose();
    native.nativeStart!.complete();
    await tester.pump();
    expect(await start, isFalse);
    expect(native.stops, 1);
    expect(native.disposed, isTrue);
    expect(recorder.recording, isFalse);
  });

  testWidgets('a recorder that fails to stop releases its timer and reports a useful error', (tester) async {
    final native = _Recorder()..failStop = true;
    final recorder = native.recorder;
    native.permission.complete(true);
    expect(await recorder.start(), isTrue);
    await expectLater(recorder.stop(), throwsA(isA<ApiException>()));
    expect(recorder.recording, isFalse);
    recorder.dispose();
  });

  testWidgets('a delayed clip cannot change the loading state of a newer one', (tester) async {
    final api = _Api();
    final output = _Player();
    final player = VoicePlayer.forTesting(output, (id, _) async => UrlSource(id));
    final first = player.toggle(api, _clip('first'));
    await tester.pump();
    final next = player.toggle(api, _clip('second'));
    await tester.pump();
    api.requests['first']!.complete(Uint8List(20));
    await first;
    expect(player.current, 'second');
    expect(player.loading, isTrue);
    api.requests['second']!.complete(Uint8List(10));
    await next;
    expect(player.loading, isFalse);
    expect(output.sources, ['second']);
    expect(player.playing, isTrue);
    player.dispose();
  });

  testWidgets('an older voice message cannot start after switching while a local file opens', (tester) async {
    final api = _Api();
    final output = _Player();
    final ready = Completer<Source>();
    final player = VoicePlayer.forTesting(output, (id, _) async => id == 'first' ? ready.future : UrlSource(id));
    player.keep('first', Uint8List(20));
    player.keep('second', Uint8List(12));
    final first = player.toggle(api, _clip('first'));
    await tester.pump();
    await player.toggle(api, _clip('second'));
    ready.complete(UrlSource('first'));
    await first;
    expect(output.sources, ['second']);
    expect(player.current, 'second');
    player.dispose();
  });

  testWidgets('stopping a loading voice message also cancels playback', (tester) async {
    final api = _Api();
    final output = _Player();
    final ready = Completer<Source>();
    final player = VoicePlayer.forTesting(output, (id, _) => ready.future);
    player.keep('first', Uint8List(20));
    final first = player.toggle(api, _clip('first'));
    await tester.pump();
    await player.stop();
    expect(player.loading, isFalse);
    ready.complete(UrlSource('first'));
    await first;
    expect(player.playing, isFalse);
    expect(output.sources, isEmpty);
    player.dispose();
  });
}
