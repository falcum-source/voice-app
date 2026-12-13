@TestOn('vm')
library;

import 'dart:io';

import 'package:destinova/video_source_io.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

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
    },
  );
}
