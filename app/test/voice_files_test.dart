@TestOn('vm')
library;

import 'dart:async';
import 'dart:io';

import 'package:audioplayers/audioplayers.dart';
import 'package:destinova/picked_files_io.dart';
import 'package:destinova/voice_files_io.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temporary, folder;
  setUp(() async {
    temporary = await Directory.systemTemp.createTemp('voice-files-');
    folder = Directory('${temporary.path}/destinova-voice');
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => temporary.path,
    );
  });
  tearDown(() => temporary.delete(recursive: true));

  Future<File> play(String id, {int size = 100}) async =>
      File((await voiceSource(id, Uint8List(size)) as DeviceFileSource).path);
  List<String> kept() => [for (final f in folder.listSync()) f.uri.pathSegments.last]..sort();
  void age(File file, Duration by) => file.setLastModifiedSync(DateTime.now().subtract(by));

  test('only the newest voice messages stay on disk', () async {
    final all = <File>[];
    for (var i = 0; i < 30; i++) {
      all.add(await play('v$i'));
      age(all.last, Duration(minutes: 30 - i));
      expect(all.last.existsSync(), isTrue);
    }
    expect(kept(), [for (var i = 10; i < 30; i++) 'v$i.mp3']..sort());
    // One that went plays again, and one that's still there isn't written again.
    expect((await play('v0')).existsSync(), isTrue);
    final then = all[20].lastModifiedSync();
    await play('v20');
    expect(all[20].lastModifiedSync(), then);
    expect(kept(), hasLength(20));
    await clearPlaybackVoice();
    expect(kept(), isEmpty);
  });

  test('big ones too, but never the one that plays', () async {
    const big = 12 << 20;
    for (var i = 0; i < 4; i++) {
      age(await play('v$i', size: big), Duration(minutes: 10 - i));
    }
    expect(kept(), ['v2.mp3', 'v3.mp3']); // 32 MB at most
    // Longer than that by itself.
    age(await play('long', size: 40 << 20), const Duration(minutes: 1));
    expect(kept(), ['long.mp3']);
    // An older one, tapped again as another is being written: it's no newer, but it's about to play.
    age(await play('old'), const Duration(days: 3));
    age(await play('new', size: 40 << 20), const Duration(minutes: 1));
    final both = await Future.wait([play('newest', size: 40 << 20), play('new', size: 40 << 20)]);
    expect(both.every((f) => f.existsSync()), isTrue);
  });

  test('one tapped while another is being written stays, whichever is ready first', () async {
    const big = 40 << 20;
    age(await play('old', size: big), const Duration(days: 3));
    final slow = Completer<void>();
    var asked = 0;
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async {
        if (asked++ == 0) await slow.future;
        return temporary.path;
      },
    );
    final first = play('new', size: big);
    final last = await play('old', size: big);
    slow.complete();
    await first;
    expect(last.existsSync(), isTrue);
  });

  test('other files in the folder are left alone', () async {
    folder.createSync();
    final others = [File('${folder.path}/notes.txt'), File('${folder.path}/recording-1.m4a')];
    for (final f in others) {
      f.writeAsStringSync('x');
      age(f, const Duration(hours: 2));
    }
    for (var i = 0; i < 25; i++) {
      await play('v$i');
    }
    expect(others.every((f) => f.existsSync()), isTrue);
    expect(kept(), hasLength(22));
  });

  test('a recording cut off by a crash goes after a day', () async {
    final now = File(await recordingPath())..writeAsStringSync('x');
    final old = [File('${folder.path}/recording-1765000000000000.m4a'), File('${folder.path}/recording-1.wav')];
    final stay = [File('${folder.path}/recording-notes.wav'), File('${folder.path}/v1.m4a')];
    for (final f in [...old, ...stay]) {
      f.writeAsStringSync('x');
      age(f, const Duration(days: 2));
    }
    await sweepTemporaryFiles();
    expect(old.any((f) => f.existsSync()), isFalse);
    expect([now, ...stay].every((f) => f.existsSync()), isTrue);
  });
}
