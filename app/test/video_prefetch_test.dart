@TestOn('vm')
library;

import 'dart:async';
import 'dart:io';

import 'package:destinova/api.dart';
import 'package:destinova/ui/video_view.dart';
import 'package:destinova/ui/window_active.dart' show windowShown;
import 'package:destinova/video_source_io.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

class _Videos extends Api {
  _Videos() : super('https://video.example.test', token: 'test');
  final probes = <String>[];
  final downloads = <String>[];

  @override
  Future<int?> videoBytes(String id) async {
    probes.add(id);
    return id == 'large' ? 60 << 20 : 2 << 20;
  }

  @override
  Future<Uint8List?> picture(ChatPicture picture) async {
    downloads.add(picture.id);
    return Uint8List(16);
  }

  @override
  SealedVideo? sealedVideo(ChatPicture video) => (
    download: (write, stop) async {
      downloads.add(video.id);
      await write(Uint8List(16));
      return true;
    },
    open: (from, to, stop) async => await File(from).copy(to).then((_) => true),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a size probe cancels a whole video or an oversized partial response', () async {
    final api = Api('https://probe.example.test');
    final read = <String>[];
    Stream<List<int>> video(String id) async* {
      read.add(id);
      yield id == 'valid' ? [0] : [1, 2];
      if (id != 'valid') {
        read.add('unwanted');
        yield Uint8List(256);
      }
    }

    await http.runWithClient(
      () async {
        expect(await api.videoBytes('valid'), 10485760);
        expect(await api.videoBytes('whole'), isNull);
        expect(await api.videoBytes('oversized'), isNull);
        // Listening in order to cancel may start the generator, but the
        // response must never be collected through its next chunk.
        expect(read, containsAll(['valid', 'oversized']));
        expect(read, isNot(contains('unwanted')));
      },
      () => MockClient.streaming((request, _) async {
        final id = request.url.pathSegments.last;
        if (id == 'probe') return http.StreamedResponse(const Stream.empty(), 200);
        expect(request.headers['range'], 'bytes=0-0');
        if (id == 'whole') return http.StreamedResponse(video(id), 200);
        return http.StreamedResponse(video(id), 206, headers: {'content-range': 'bytes 0-0/10485760'});
      }),
    );
  });

  testWidgets('Windows loads small visible encrypted videos ahead and leaves large videos for a tap', (tester) async {
    final folder = (await tester.runAsync(() => Directory.systemTemp.createTemp('prefetch-test-')))!;
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (_) async => folder.path);
    addTearDown(() async {
      windowShown.value = true;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
      await folder.delete(recursive: true);
    });

    final api = _Videos();
    Future<void> show(String id) => tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ChatVideo.sent(ChatPicture(id, 640, 360, enc: 1, chatId: 'c', video: true), api: api),
        ),
      ),
    );
    Future<void> until(bool Function() finished) async {
      for (int i = 0; i < 80 && !finished(); i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
        await tester.pump();
      }
      expect(finished(), isTrue);
    }

    await show('transient');
    await tester.pump(const Duration(milliseconds: 100));
    await show('large');
    await tester.pump(const Duration(seconds: 1));
    await until(() => api.probes.isNotEmpty);
    expect(api.probes, ['large']);
    expect(api.downloads, isEmpty);
    await show('hidden');
    windowShown.value = false;
    await tester.pump(const Duration(seconds: 1));
    windowShown.value = true;
    await show('small');
    await tester.pump(const Duration(seconds: 1));
    await until(() => api.downloads.isNotEmpty);
    expect(api.probes, ['large', 'small']);
    expect(api.downloads, ['small']);
    final complete = hasKeptVideo('small');
    bool? saved;
    complete.then((value) => saved = value);
    await until(() => saved != null);
    expect(saved, isTrue);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
}
