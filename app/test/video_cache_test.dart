@TestOn('vm')
library;

import 'dart:async';
import 'dart:io';

import 'package:audioplayers/audioplayers.dart' show DeviceFileSource;
import 'package:destinova/video_poster_io.dart';
import 'package:destinova/video_source_io.dart';
import 'package:destinova/voice_files_io.dart';
import 'package:image/image.dart' as img;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('reuse complete phone JPEG posters only within the dimension and encrypted byte caps', () {
    final small = img.encodeJpg(img.Image(width: 640, height: 32));
    expect(readyVideoPoster(small), isTrue);
    expect(readyVideoPoster(img.encodeJpg(img.Image(width: 32, height: 641))), isFalse);
    expect(readyVideoPoster(Uint8List.sublistView(small, 0, small.length - 1)), isFalse);
    expect(readyVideoPoster(Uint8List(0)), isFalse);
    final large = Uint8List(1 << 20)..setAll(0, small)..setAll((1 << 20) - 2, [255, 217]);
    expect(readyVideoPoster(large), isFalse);
  });

  test(
    'concurrent players share a complete file and reuse sent videos',
    () async {
      final folder = await Directory.systemTemp.createTemp('destinova-test-');
      const channel = MethodChannel('plugins.flutter.io/path_provider');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (_) async => folder.path);
      addTearDown(() async {
        messenger.setMockMethodCallHandler(channel, null);
        await folder.delete(recursive: true);
      });

      final bytes = Uint8List(65536)..last = 123;
      var loads = 0;
      Future<Uint8List> load() async {
        loads++;
        return bytes;
      }

      final players = await Future.wait([
        videoController('same', load),
        videoController('same', load),
      ]);
      expect(loads, 1);
      expect(players.first, isNot(same(players.last)));
      expect(players.first!.dataSource, players.last!.dataSource);
      final file = File.fromUri(Uri.parse(players.first!.dataSource));
      expect(await file.readAsBytes(), bytes);
      expect(await File('${file.path}.part').exists(), isFalse);

      final saving = keepVideo('sent', bytes);
      expect(await hasKeptVideo('sent'), isTrue);
      final local = await videoController('sent', load);
      await saving;
      expect(loads, 1);
      for (final player in [...players, local]) {
        await player!.dispose();
      }

      // Scrolling away while a different video is downloading should drop
      // the queued work, without preventing an explicit play later.
      final busy = Completer<void>();
      final release = Completer<Uint8List>();
      prefetchVideo('busy', () {
        busy.complete();
        return release.future;
      }, stillWanted: () => true);
      await busy.future;
      var visible = true;
      final checked = Completer<void>();
      prefetchVideo('queued', load, stillWanted: () {
        checked.complete();
        return visible;
      });
      visible = false;
      release.complete(bytes);
      await checked.future;
      expect(await hasKeptVideo('queued'), isFalse);
      expect(loads, 1);
      final tapped = await videoController('queued', load);
      expect(loads, 2);
      await tapped!.dispose();

      // Sign out while an encrypted video is being prepared. No stale
      // result may replace a same-id video for the next person.
      final started = Completer<void>();
      final waiting = Completer<Uint8List>();
      final old = videoController('inflight', () {
        started.complete();
        return waiting.future;
      });
      await started.future;
      final recording = File(await recordingPath());
      await recording.writeAsBytes(bytes);
      final voice = await voiceSource('note', bytes);
      final original = File('${file.parent.path}/local-notes.txt');
      await original.writeAsString('not a video');
      final clearing = Future.wait([clearPlaybackVoice(), clearPlaybackVideos()]);
      final newBytes = Uint8List(48)..last = 7;
      final next = keepVideo('inflight', newBytes);
      await clearing;
      waiting.complete(bytes);
      expect(await old, isNull);
      await next;
      expect(await file.exists(), isFalse);
      expect(await hasKeptVideo('sent'), isFalse);
      expect(await recording.exists(), isTrue);
      expect(await original.exists(), isTrue);
      expect(await File((voice as DeviceFileSource).path).exists(), isFalse);
      final after = await videoController('inflight', load);
      expect(await File.fromUri(Uri.parse(after!.dataSource)).readAsBytes(), newBytes);
      await after.dispose();
      await clearPlaybackVideos();
    },
  );
}
