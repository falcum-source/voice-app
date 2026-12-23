// The pictures and GIFs of links in servers are kept on the device for a day; nothing of a DM or a group chat is.
@TestOn('vm')
library;

import 'dart:async';
import 'dart:io';

import 'package:destinova/api.dart';
import 'package:destinova/main.dart';
import 'package:destinova/picture_cache_io.dart';
import 'package:destinova/state.dart';
import 'package:destinova/ui/link_card.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';

class _State extends Fake implements AppState {}

class _Api extends Api {
  _Api(this.bytes, {this.signature = 's', super.token = 'me'}) : super('https://links.invalid');
  Uint8List? bytes;
  final String signature;
  Completer<void>? wait;
  var asked = <String>[];

  @override
  Future<LinkPreview?> linkPreview(String url) async =>
      LinkPreview(url: url, site: 'GIPHY', image: _path(url, signature), imageOnly: true);

  @override
  Future<Uint8List?> linkImage(String path) async {
    asked.add(path);
    await wait?.future;
    return bytes;
  }
}

String _path(String url, [String signature = 's']) => '/api/links/image?u=${Uri.encodeQueryComponent(url)}&s=$signature';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const server = 'https://links.invalid', gifUrl = 'https://i.giphy.com/media/JIX9t2j0ZTN9S/giphy.gif';
  final picture = img.encodePng(img.Image(width: 40, height: 20));
  final links = LinkCards.instance;
  late Directory folder;

  setUpAll(() async {
    folder = await Directory.systemTemp.createTemp('destinova-test-');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => folder.path,
    );
  });
  tearDownAll(() => folder.delete(recursive: true));
  setUp(() async {
    links.clear();
    await clearChatPictures();
  });

  List<File> files() {
    final kept = Directory('${folder.path}/chat-pictures');
    return [if (kept.existsSync()) ...kept.listSync().whereType<File>()];
  }

  Future<void> until(bool Function() done) async {
    for (final since = Stopwatch()..start(); !done();) {
      expect(since.elapsed, lessThan(const Duration(seconds: 30)));
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  }

  bool kept() => files().length == 1 && !files().single.path.endsWith('.part');
  String ago(Duration time) => '${DateTime.now().subtract(time).millisecondsSinceEpoch}';

  test('a picture of a link in a server is fetched once a day, also when the app starts again', () async {
    final path = _path('https://example.com/a b.png?x=1&y=2');
    var api = _Api(picture);
    // Two messages with it at once: one download.
    expect(await Future.wait([links.picture(api, path, keep: true), links.picture(api, path, keep: true)]), [picture, picture]);
    expect(api.asked, [path]);
    await until(kept);
    // The app started again; the server signs its addresses anew.
    links.clear();
    api = _Api(null, signature: 'new');
    final now = _path('https://example.com/a b.png?x=1&y=2', 'new');
    expect(await links.picture(api, now, keep: true), picture);
    expect(await links.picture(api, now, keep: true), picture);
    expect(api.asked, isEmpty);
    // Signed out: gone.
    links.clear();
    await clearChatPictures();
    expect(files(), isEmpty);
    expect(await links.picture(api, now, keep: true), isNull);
    expect(api.asked, [now]);
  });

  test('one from over a day ago, or without a time it can be from, is fetched again', () async {
    const url = 'https://example.com/a.png';
    final other = img.encodePng(img.Image(width: 41, height: 20));
    for (final (time, again) in [
      (ago(const Duration(hours: 23)), false),
      (ago(const Duration(hours: 25)), true),
      (ago(const Duration(hours: -1)), true), // the clock was put back
      ('', true),
      ('yesterday', true),
    ]) {
      links.clear();
      await cachePicture(server, 'link:$url', other, version: time, chat: true);
      final api = _Api(picture);
      expect(await links.picture(api, _path(url), keep: true), again ? picture : other, reason: time);
      expect(api.asked.length, again ? 1 : 0, reason: time);
      if (!again) continue;
      for (Uint8List? now; !listEquals(now, picture);) {
        now = (await cachedPicture(server, 'link:$url', chat: true))?.$1;
      }
    }
  });

  test('nothing is kept of a DM, a live picture, something that is no picture, a big one or a failure', () async {
    const url = 'https://example.com/a.png';
    final big = Uint8List((8 << 20) + 1)..setAll(0, picture);
    for (final (path, bytes, keep) in [
      (_path(url), picture, false),
      (_path('https://i.ytimg.com/vi/abc/maxresdefault_live.jpg?t=123'), picture, true),
      (_path('https://static-cdn.jtvnw.net/previews-ttv/live_user_someone-1920x1080.jpg'), picture, true),
      (_path(url), Uint8List.fromList([60, 104, 116, 109, 108, 62]), true),
      (_path(url), big, true),
      (_path(url), null, true),
    ]) {
      final api = _Api(bytes);
      expect(await links.picture(api, path, keep: keep), bytes);
      links.clear();
      expect(await links.picture(api, path, keep: keep), bytes);
      expect(api.asked.length, 2, reason: path);
      links.clear();
    }
    await cachePicture(server, 'other', picture, chat: true); // (all earlier writes have begun before this one)
    expect(files().length, 1);
  });

  test('one that comes while signing out is not kept', () async {
    for (final signOut in [(Api api) => api.token = null, (Api api) => api.token = 'someone else', (Api api) => api.baseUrl = 'https://other.invalid']) {
      final api = _Api(picture)..wait = Completer();
      final loading = links.picture(api, _path('https://example.com/a.png'), keep: true);
      await until(() => api.asked.isNotEmpty);
      signOut(api);
      links.clear();
      await clearChatPictures();
      api.wait!.complete();
      expect(await loading, picture);
      await cachePicture(server, 'other', picture);
      expect(files(), isEmpty);
    }
    // Neither is one that was being written.
    for (var i = 0; i < 20; i++) {
      final writing = cachePicture(server, 'link:$i', picture, chat: true);
      await Future<void>.delayed(Duration(microseconds: i * 100));
      await Future.wait([writing, clearChatPictures()]);
      expect(files(), isEmpty);
    }
  });

  test('a few big GIFs make the folder tidy up too', () async {
    final limit = (Platform.isAndroid || Platform.isIOS ? 80 : 150) << 20;
    final gif = Uint8List(8 << 20);
    for (var i = 0; i < 24; i++) {
      await cachePicture(server, 'link:$i', gif, chat: true);
      expect(files().fold(0, (sum, f) => sum + f.lengthSync()), lessThanOrEqualTo(limit + (17 << 20)));
    }
    expect(await cachedPicture(server, 'link:23', chat: true), isNotNull);
  });

  testWidgets('a kept GIF that can’t be drawn is fetched again', (tester) async {
    final gif = img.encodeGif(img.Image(width: 37, height: 21));
    await tester.runAsync(() => cachePicture(server, 'link:$gifUrl', gif.sublist(0, 13), version: ago(Duration.zero), chat: true));
    final api = _Api(gif);
    await tester.pumpWidget(
      AppScope(
        state: _State(),
        child: MaterialApp(
          home: Scaffold(body: LinkCardList(api: api, text: gifUrl, keep: true, orElse: const Text(gifUrl))),
        ),
      ),
    );
    for (var i = 0; i < 200 && tester.widgetList<RawImage>(find.byType(RawImage)).every((r) => r.image == null); i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
      await tester.pump(const Duration(milliseconds: 5));
    }
    expect(tester.widget<RawImage>(find.byType(RawImage)).image?.width, 37);
    expect(find.text(gifUrl), findsNothing);
    expect(api.asked.length, 1);
    await tester.runAsync(() => until(() => files().isEmpty));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  });
}
