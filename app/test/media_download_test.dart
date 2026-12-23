@TestOn('vm')
library;

import 'dart:async';
import 'dart:io';

import 'package:destinova/api.dart';
import 'package:destinova/file_saver_io.dart';
import 'package:destinova/ui/media_download.dart';
import 'package:destinova/video_source_io.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _Videos extends Api {
  _Videos(this.video) : super('https://video.example.test', token: 'test');
  final Uint8List video;
  final downloads = <String>[];
  String? link;

  @override
  Future<Uint8List?> picture(ChatPicture picture) async {
    downloads.add(picture.id);
    return video;
  }

  @override
  Future<String?> videoLink(String id) async => link;
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const paths = MethodChannel('plugins.flutter.io/path_provider');
  const dialogs = MethodChannel('plugins.flutter.io/file_selector');
  const files = MethodChannel('destinova/files');
  final messenger = binding.defaultBinaryMessenger;
  final video = Uint8List.fromList([0, 0, 0, 16, ...'ftypqt  '.codeUnits, ...List.generate(70000, (i) => i % 251)]);

  late Directory temporary, chosen;
  var n = 0;
  setUpAll(() async {
    temporary = await Directory.systemTemp.createTemp('save-test-');
    chosen = Directory('${temporary.path}/chosen');
    messenger.setMockMethodCallHandler(paths, (_) async => temporary.path);
    messenger.setMockMethodCallHandler(
      dialogs,
      // Each under its own name, as they'd be saved seconds apart.
      (call) async => call.method == 'getSavePath' ? '${chosen.path}/${n++} ${call.arguments['suggestedName']}' : chosen.path,
    );
  });
  tearDownAll(() => temporary.delete(recursive: true));
  setUp(() => chosen.create());
  tearDown(() async {
    savesAsComputer = true;
    messenger.setMockMethodCallHandler(files, null);
    await clearPlaybackVideos();
    await chosen.delete(recursive: true);
  });

  Future<void> save(WidgetTester tester, Api api, List<ChatPicture> parts) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: SizedBox())));
    await tester.runAsync(() => downloadMedia(tester.element(find.byType(SizedBox)), api, parts));
    await tester.pump();
    await tester.pump(const Duration(seconds: 10));
  }

  ChatPicture sent(String id, {int? enc}) => ChatPicture(id, 640, 360, enc: enc, chatId: enc == null ? null : 'c', video: true);
  List<File> saved() => chosen.listSync().cast<File>()..sort((a, b) => a.path.compareTo(b.path));
  List<String> kept() => [
    for (final file in Directory('${temporary.path}/destinova-videos').listSync()) file.uri.pathSegments.last,
  ];

  testWidgets('a video already on this device is saved from there, not downloaded again', (tester) async {
    final api = _Videos(video);
    await tester.runAsync(() => keepVideo('played', video));
    await tester.runAsync(
      () => File('${temporary.path}/destinova-videos/played.mov').setLastModified(DateTime(2020)),
    );
    await save(tester, api, [sent('played', enc: 1)]);
    expect(api.downloads, isEmpty);
    expect(saved().single.path, endsWith('.mov'));
    expect(saved().single.readAsBytesSync(), video);
    expect(DateTime.now().difference(saved().single.lastModifiedSync()).inMinutes, 0);
    // An album: one that's here, one that isn't.
    await save(tester, api, [sent('played', enc: 1), sent('other', enc: 1)]);
    expect(api.downloads, ['other']);
    expect(saved(), hasLength(3));
    expect(saved().map((f) => f.readAsBytesSync()), everyElement(video));
    expect(kept(), ['played.mov']);
  });

  testWidgets('one that streams is downloaded once, to where it then plays from', (tester) async {
    var asked = 0;
    final server = (await tester.runAsync(() async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) {
        asked++;
        request.response
          ..headers.contentType = ContentType('video', 'quicktime')
          ..contentLength = video.length
          ..add(video)
          ..close();
      });
      return server;
    }))!;
    final api = _Videos(video)..link = 'http://127.0.0.1:${server.port}/v';
    await HttpOverrides.runWithHttpOverrides(() async {
      await save(tester, api, [sent('new')]);
      await save(tester, api, [sent('new')]);
      expect(asked, 1);
      expect(api.downloads, isEmpty);
      expect(saved().map((f) => f.readAsBytesSync()), [video, video]);
      expect(await tester.runAsync(() => hasKeptVideo('new')), isTrue);
      // A link that doesn't work: the server is asked for the video itself, which can say what's wrong.
      api.link = 'http://127.0.0.1:1/v';
      await save(tester, api, [sent('broken')]);
      expect(api.downloads, ['broken']);
      expect(saved(), hasLength(3));
    }, _RealNetwork());
    await tester.runAsync(() => server.close(force: true));
  });

  testWidgets('a phone copies it into its photos from there and keeps it', (tester) async {
    savesAsComputer = false;
    final api = _Videos(video);
    final given = <String>[];
    messenger.setMockMethodCallHandler(files, (call) async {
      final path = call.arguments['path'] as String;
      given.add(path.split('/').skip(path.split('/').length - 2).first);
      expect(call.arguments['name'], startsWith('Destinova 20'));
      expect(call.arguments['name'], endsWith('.mov'));
      expect(call.arguments['type'], 'video/quicktime');
      expect(File(path).readAsBytesSync(), video);
      return 'saved';
    });
    await tester.runAsync(() => keepVideo('played', video));
    await save(tester, api, [sent('played', enc: 1), sent('other', enc: 1)]);
    expect(given, ['destinova-videos', 'saving']);
    expect(api.downloads, ['other']);
    expect(kept(), ['played.mov']);
    expect(Directory('${temporary.path}/saving').listSync(), isEmpty);
  });

  test('signing out waits for a copy being made, and one that went is downloaded', () async {
    await keepVideo('played', video);
    final started = Completer<void>(), go = Completer<void>();
    final copy = withKeptVideo('played', (path, _) async {
      started.complete();
      await go.future;
      await File(path).copy('${chosen.path}/copy');
    });
    await started.future;
    final out = clearPlaybackVideos();
    expect(kept(), ['played.mov']);
    go.complete();
    await copy;
    await out;
    expect(File('${chosen.path}/copy').readAsBytesSync(), video);
    expect(kept(), isEmpty);
    expect(await withKeptVideo('played', (_, _) => fail('gone')), isFalse);

    await keepVideo('played', video);
    expect(
      await withKeptVideo('played', (path, _) async {
        await File(path).delete();
        await File(path).copy('${chosen.path}/copy');
      }),
      isFalse,
    );
    await keepVideo('played', video);
    await expectLater(withKeptVideo('played', (path, _) => File(path).copy('${chosen.path}/no/copy')), throwsA(isA<FileSystemException>()));
    expect(await (await keptToSend('played'))!.read(), video);
    expect(await keptToSend('gone'), isNull);
  });
}

class _RealNetwork extends HttpOverrides {}
