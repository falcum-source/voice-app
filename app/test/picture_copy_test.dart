// A chat shows a copy of a picture just as wide as its place there. Everything else (shown big, saved, copied, sent on)
// uses the picture itself.
@TestOn('vm')
library;

import 'dart:async';
import 'dart:io';

import 'package:destinova/api.dart';
import 'package:destinova/main.dart';
import 'package:destinova/picture_cache_io.dart';
import 'package:destinova/pictures.dart';
import 'package:destinova/state.dart';
import 'package:destinova/ui/chat_preview.dart';
import 'package:destinova/ui/chat_view.dart';
import 'package:destinova/ui/picture_full.dart';
import 'package:destinova/ui/theme.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A picture, red at its left half and blue at its right.
Uint8List _picture(int width, int height) {
  final image = img.Image(width: width, height: height);
  img.fillRect(image, x1: 0, y1: 0, x2: width ~/ 2 - 1, y2: height - 1, color: img.ColorRgb8(200, 0, 0));
  img.fillRect(image, x1: width ~/ 2, y1: 0, x2: width - 1, y2: height - 1, color: img.ColorRgb8(0, 0, 200));
  return img.encodePng(image, level: 1);
}

/// A server that makes copies (unless [copies] is off), with every picture [width] by [height].
class _Api extends Api {
  _Api({this.width = 1600, this.height = 900, this.copies = true}) : super('https://copies.invalid', token: 'me');
  final int width, height;
  final bool copies;
  final asked = <String>[];
  Completer<void>? wait; // before the picture itself comes

  @override
  Future<(Uint8List?, bool)> picturePreview(ChatPicture picture, int w) async {
    asked.add('${picture.id}@$w');
    return copies ? (_picture(w, w * height ~/ width), true) : (_picture(width, height), false);
  }

  @override
  Future<Uint8List?> picture(ChatPicture picture) async {
    asked.add(picture.id);
    await wait?.future;
    return _picture(width, height);
  }

  @override
  Future<Map<String, String?>> live(Map<String, String> marks, http.Client client) =>
      Completer<Map<String, String?>>().future;
  @override
  Future<ChannelPage> messages(String channelId, {int? before, String? mark}) => Completer<ChannelPage>().future;
  @override
  Future<void> markRead(String channelId, int seq) async {}
  @override
  Future<(Uint8List?, String?, bool)?> avatarStill(String username, {String? version}) async => (null, null, false);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final pictures = Pictures.instance;
  late Directory folder;
  setUpAll(() async {
    folder = await Directory.systemTemp.createTemp('destinova-test-');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => folder.path,
    );
    await cachedPicture('', '', chat: true); // outside the tests' own clocks
  });
  tearDownAll(() => folder.delete(recursive: true));
  setUp(pictures.forget);

  test('a copy is asked for just as wide as the preview is decoded, or twice that for a small one', () {
    final bytes = _picture(20, 10);
    for (var pixels = 1; pixels < 2200; pixels++) {
      final copy = previewCopy(pixels), decoded = previewProvider(bytes, pixels, animated: false).width!;
      expect(copy % 32 == 0 && copy >= 192 && copy <= 1600, isTrue, reason: '$pixels: $copy');
      if (pixels > 320) {
        expect(copy, decoded, reason: '$pixels');
      } else {
        expect(copy, greaterThanOrEqualTo(decoded * 2));
      }
    }
  });

  test('copies are kept by width, and never taken for the picture itself', () async {
    final api = _Api(), sent = ChatPicture('a', 1600, 900);
    final small = (await pictures.preview(api, sent, 416))!, again = await pictures.preview(api, sent, 416);
    final wider = (await pictures.preview(api, sent, 800))!;
    expect([Pictures.isCopy(small), identical(again, small), Pictures.isCopy(wider)], [true, true, true]);
    expect(pictures.copyOf('a'), isNotNull);
    expect([pictures.has('a'), pictures.hasPreview(sent, 416), pictures.hasPreview(sent, 608)], [false, true, false]);
    // To save or send on.
    final whole = (await pictures.load(api, sent))!;
    expect([pictureSizeOf(whole), Pictures.isCopy(whole)], [(1600, 900), false]);
    expect(api.asked, ['a@416', 'a@800', 'a']);
    // Now it's here, it's as good for any place.
    expect(await pictures.preview(api, sent, 608), same(whole));
    expect(pictures.keptBytes, small.length + wider.length + whole.length);
    // One that's encrypted, a video's first frame, and one no bigger than its place have no copy.
    for (final other in [
      ChatPicture('b', 1600, 900, chatId: 'chat', enc: 1),
      ChatPicture('c', 1600, 900, video: true),
      ChatPicture('d', 416, 300),
    ]) {
      await pictures.preview(api, other, 416);
      expect(api.asked.last, other.id);
    }
    await pictures.preview(api, ChatPicture('e', 400, 3000), 416); // (tall: made less high)
    expect(api.asked.last, 'e@416');
    pictures.forget();
    expect([pictures.keptBytes, pictures.copyOf('a')], [0, null]);
  });

  test('a server from before sends the picture itself, which is then kept as that', () async {
    final api = _Api(copies: false), sent = ChatPicture('a', 1600, 900);
    final bytes = (await pictures.preview(api, sent, 416))!;
    expect([pictureSizeOf(bytes), Pictures.isCopy(bytes)], [(1600, 900), false]);
    expect(await pictures.load(api, sent), same(bytes));
    expect(await pictures.preview(api, sent, 800), same(bytes));
    expect(api.asked, ['a@416']);
    expect(pictures.keptBytes, bytes.length);
  });

  test('copies are kept on the device beside the pictures, and used before asking the server', () async {
    final before = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = before);
    final whole = _picture(1600, 900), copy = _picture(416, 234);
    final asked = <String>[];
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) {
      if (request.uri.path.startsWith('/api/pictures/')) asked.add('${request.uri}');
      final sized = request.uri.queryParameters['w'] == '416' && !request.uri.path.endsWith('old');
      if (sized) request.response.headers.set('x-sized', '416');
      request.response
        ..add(sized ? copy : whole)
        ..close();
    });
    final base = 'http://127.0.0.1:${server.port}', api = Api(base, token: 'me');
    Future<void> kept(String key) async {
      while (await cachedPicture(base, key, chat: true) == null) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
    }

    final sent = ChatPicture('new', 1600, 900), old = ChatPicture('old', 1600, 900);
    for (var i = 0; i < 2; i++) {
      final (bytes, isCopy) = await api.picturePreview(sent, 416);
      expect([bytes, isCopy], [copy, true]);
      await kept('chat:new@416');
    }
    expect(asked, ['/api/pictures/new?w=416']);
    // The picture itself, whoever asked for it, does for any width.
    expect(await cachedPicture(base, 'chat:new', chat: true), isNull);
    expect(await api.picture(sent), whole);
    await kept('chat:new');
    final (wide, isCopy) = await api.picturePreview(sent, 800);
    expect([wide, isCopy], [whole, false]);
    expect((await api.picturePreview(old, 416)).$2, isFalse);
    await kept('chat:old');
    expect([(await api.picturePreview(old, 608)).$1, await api.picture(old)], [whole, whole]);
    expect(asked.skip(1), ['/api/pictures/new', '/api/pictures/old?w=416']);
    await clearChatPictures();
    expect(await cachedPicture(base, 'chat:new@416', chat: true), isNull);
  });

  // ---------- In a chat ----------

  Future<AppState> open(WidgetTester tester, _Api api, {int parts = 1}) async {
    for (final name in ['FlutterWebRTC.Method', 'FlutterWebRTC.Event', 'destinova/audioRoutes', 'destinova/desktop']) {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        MethodChannel(name),
        (call) async => call.method == 'getSources' ? <String, Object>{'sources': <Object>[]} : null,
      );
    }
    SharedPreferences.setMockInitialValues({});
    ChatMessage message(int i) => ChatMessage(
      id: 'm$i',
      seq: 1,
      userId: 'ana',
      username: 'ana#1234',
      mine: false,
      text: '',
      at: DateTime.now(),
      picture: ChatPicture('p$i', api.width, api.height),
    );
    final state = AppState(await SharedPreferences.getInstance(), api)..user = User('me', 'me#0001');
    state.openChannel(TextChannel('channel', 'test'));
    state.chat!
      ..loaded = true
      ..messages = [message(0)..more = [for (var n = 1; n < parts; n++) message(n)]];
    await tester.pumpWidget(
      AppScope(
        state: state,
        child: MaterialApp(
          theme: buildTheme(),
          home: Scaffold(body: ChatView(state, state.chat!, showHeader: false)),
        ),
      ),
    );
    return state;
  }

  Future<void> close(WidgetTester tester, AppState state) async {
    await tester.pumpWidget(const SizedBox.shrink());
    state.closeChannel();
    await tester.pump(const Duration(seconds: 4));
  }

  /// The picture drawn by the nth [Image] in [where], once it's [width] pixels across.
  Future<void> drawn(WidgetTester tester, Finder where, int width) async {
    int? now() => tester.widgetList<RawImage>(find.descendant(of: where, matching: find.byType(RawImage))).firstOrNull?.image?.width;
    for (var i = 0; i < 300 && now() != width; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
      await tester.pump(const Duration(milliseconds: 10));
    }
    expect(now(), width);
  }

  final preview = find.byType(PreviewBytes), full = find.byType(InteractiveViewer);
  void window(WidgetTester tester, Size size, [double ratio = 1]) {
    tester.view
      ..physicalSize = size * ratio
      ..devicePixelRatio = ratio;
    addTearDown(tester.view.reset);
  }

  testWidgets('a chat only loads a copy; opened, the picture itself takes its place without moving', (tester) async {
    window(tester, const Size(1000, 700));
    final api = _Api()..wait = Completer();
    final state = await open(tester, api);
    await drawn(tester, preview, 416);
    expect(tester.getSize(preview), const Size(400, 225));
    expect(api.asked, ['p0@416']);
    // Under the mouse only for a moment: still nothing else.
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(990, 10));
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(preview));
    await tester.pump(const Duration(milliseconds: 60));
    await mouse.moveTo(const Offset(990, 10));
    await tester.pump(const Duration(milliseconds: 500));
    expect(api.asked, ['p0@416']);
    // Resting there: likely to be opened.
    await mouse.moveTo(tester.getCenter(preview));
    await tester.pump(const Duration(milliseconds: 150));
    expect(api.asked, ['p0@416', 'p0']);
    await mouse.down(tester.getCenter(preview));
    await mouse.up();
    await tester.pump(const Duration(milliseconds: 500));
    // The copy, as big as the picture will be.
    await drawn(tester, full, 416);
    final shown = find.descendant(of: full, matching: find.byType(Image)), place = tester.getRect(shown);
    expect(place.size, const Size(1000, 562.5));
    api.wait!.complete();
    await drawn(tester, full, 1600);
    expect(tester.getRect(shown), place);
    expect(api.asked, ['p0@416', 'p0']);
    await close(tester, state);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('a wider window gets a wider copy once it stays so, with the first one shown until then', (tester) async {
    window(tester, const Size(500, 700));
    final api = _Api();
    final state = await open(tester, api);
    await tester.pump();
    final first = api.asked.single;
    final width = int.parse(first.split('@').last);
    expect(width, lessThan(416));
    await drawn(tester, preview, width);
    for (final wide in [520.0, 540.0, 560.0, 1000.0]) {
      tester.view.physicalSize = Size(wide, 700);
      await tester.pump(const Duration(milliseconds: 50));
      expect(tester.widget<RawImage>(find.descendant(of: preview, matching: find.byType(RawImage)).first).image, isNotNull);
    }
    expect(api.asked, [first]);
    await drawn(tester, preview, 416);
    expect(api.asked, [first, 'p0@416']);
    await close(tester, state);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('an album’s tiles are copies at least twice as wide, and opened they go one to the next at once', (tester) async {
    window(tester, const Size(1000, 700));
    final api = _Api()..wait = Completer();
    final state = await open(tester, api, parts: 3);
    await drawn(tester, preview.at(2), 232); // (130 high, of 9 by 16)
    expect(api.asked, ['p0@480', 'p1@480', 'p2@480']);
    await tester.tapAt(tester.getCenter(preview.first));
    await tester.pump(const Duration(milliseconds: 500));
    await drawn(tester, full, 480);
    await tester.tap(find.byTooltip('Next'));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('2 / 3'), findsOneWidget);
    await drawn(tester, full, 480);
    api.wait!.complete();
    await drawn(tester, full, 1600);
    await close(tester, state);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('shown big as a copy, saving waits for the picture itself', (tester) async {
    final saved = File('${folder.path}/saved.png');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/file_selector'),
      (_) async => saved.path,
    );
    final api = _Api(width: 800, height: 500), whole = _picture(800, 500);
    late Uint8List small;
    await tester.runAsync(() async => small = (await pictures.preview(api, ChatPicture('a', 800, 500), 416))!);
    late Completer<Uint8List?> coming;
    Future<void> wait([bool Function()? done]) async {
      for (var i = 0; i < (done == null ? 5 : 500) && done?.call() != true; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
        await tester.pump(const Duration(milliseconds: 10));
      }
    }

    Future<void> save() async {
      coming = Completer();
      await tester.pumpWidget(const MaterialApp(home: Scaffold(body: Text('open'))));
      showPictureFull(tester.element(find.text('open')), small, whole: () => coming.future, size: const Size(800, 500));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.tap(find.byTooltip('Download'));
      await wait();
      expect(saved.existsSync(), isFalse);
    }

    await save();
    coming.complete(whole);
    await wait(() => find.text('Saved to ${saved.path}').evaluate().isNotEmpty);
    expect(saved.readAsBytesSync(), whole);
    saved.deleteSync();
    await tester.pumpWidget(const SizedBox.shrink());
    // It didn't come: said so, and never the copy instead. That stays on screen.
    await save();
    coming.complete(null);
    await wait(() => find.text('That picture couldn’t be loaded.').evaluate().isNotEmpty);
    expect(find.text('That picture couldn’t be loaded.'), findsOneWidget);
    expect(saved.existsSync(), isFalse);
    await drawn(tester, full, 416);
    await tester.pump(const Duration(seconds: 10));
    await tester.pumpWidget(const SizedBox.shrink());
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
}
