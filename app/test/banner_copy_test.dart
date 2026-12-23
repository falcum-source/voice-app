// A banner is loaded as wide as it's shown, not at the size it was saved at.
@TestOn('vm')
library;

import 'dart:async';
import 'dart:io';

import 'package:destinova/api.dart';
import 'package:destinova/avatars.dart';
import 'package:destinova/banners.dart';
import 'package:destinova/picture_cache_io.dart';
import 'package:destinova/profile_cards.dart';
import 'package:destinova/ui/profile_banner.dart';
import 'package:destinova/ui/server_banner.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';

Uint8List _picture(int width) => img.encodePng(img.Image(width: width, height: width * 9 ~/ 16));
final _whole = _picture(1920);

class _Api extends Api {
  // (A server of its own each time: what one test kept on the device isn't there in the next.)
  _Api({this.copies = true}) : super('https://banners${_n++}.invalid', token: 'me');
  static int _n = 0;
  final bool copies;
  final asked = <String>[];
  Completer<void>? wait;
  bool fails = false;

  Future<(Uint8List?, bool)> _preview(String what, int width) async {
    asked.add('$what@$width');
    await wait?.future;
    if (fails) return (null, false);
    return copies ? (_picture(width), true) : (_whole, false);
  }

  @override
  Future<(Uint8List?, bool)> bannerPreview(String userId, String version, int width) => _preview('$userId $version', width);
  @override
  Future<(Uint8List?, bool)> groupBannerPreview(String groupId, String version, int width) =>
      _preview('server $groupId $version', width);
  @override
  Future<Uint8List?> banner(String userId, String version) async {
    asked.add('$userId $version');
    return _whole;
  }

  @override
  Future<Profile> profile(String userId, {String? serverId}) async => Profile.fromJson({
    'user': {'id': userId, 'username': '$userId#0001', 'joinedAt': 0, 'banner': 'v'},
    'mutualServers': [],
    'mutualFriends': [],
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final banners = Banners.instance;
  late Directory folder;
  late _Api api;
  setUpAll(() async {
    folder = await Directory.systemTemp.createTemp('destinova-test-');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => folder.path,
    );
    await cachedPicture('', ''); // outside the tests' own clocks
  });
  tearDownAll(() => folder.delete(recursive: true));
  void use(_Api now) => Avatars.instance.api = api = now;
  setUp(() {
    banners.cardWidth = null;
    use(_Api());
  });
  tearDown(() {
    Avatars.instance.api = null;
    banners.forgetPictures();
  });

  test('a copy is loaded once for each width, and the banner itself is used where it is here', () async {
    final small = await banners.of('ana', 'v', 352), twice = [banners.of('ana', 'v', 512), banners.of('ana', 'v', 512)];
    expect(await banners.of('ana', 'v', 352), same(small));
    expect(await twice.first, same(await twice.last));
    await banners.of('group', 'v', 352, server: true);
    expect(api.asked, ['ana v@352', 'ana v@512', 'server group v@352']);
    // Made anew while it's kept on this device.
    while (await cachedPicture(api.baseUrl, 'banner:ana@v@352') == null) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    banners.forgetPictures();
    expect(await banners.of('ana', 'v', 352), small);
    expect(api.asked, hasLength(3));
    // One just put up is used at any width.
    banners.put('ana', 'w', _whole);
    expect(await banners.of('ana', 'w', 352), same(_whole));
    expect(api.asked, hasLength(3));
    // Wider than any copy: the banner itself.
    expect(await banners.of('ben', 'v', 1632), _whole);
    expect(api.asked.last, 'ben v');
  });

  test('a server from before sends the banner itself, which then does for every width', () async {
    use(_Api(copies: false));
    final whole = await banners.of('ana', 'v', 352);
    expect(whole, _whole);
    expect(await banners.of('ana', 'v', 800), same(whole));
    expect(banners.ready('ana', 'v'), same(whole));
    expect(api.asked, ['ana v@352']);
  });

  test('one that has no copies (it moves) is downloaded once, also when two places of another width ask at once', () async {
    use(_Api(copies: false)..wait = Completer());
    final both = [banners.of('ana', 'v', 352), banners.of('ana', 'v', 512)];
    while (api.asked.isEmpty) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    await Future<void>.delayed(const Duration(milliseconds: 50));
    api.wait!.complete();
    expect(await both.last, same(await both.first));
    expect(api.asked, ['ana v@352']);
    // Copies are each other's: every place gets one as wide as it is.
    use(_Api());
    final copies = await Future.wait([banners.of('ana', 'v', 352), banners.of('ana', 'v', 512)]);
    expect(copies.first, isNot(same(copies.last)));
    expect(api.asked, ['ana v@352', 'ana v@512']);
  });

  Future<void> until(WidgetTester tester, bool Function() done) async {
    for (var i = 0; i < 300 && !done(); i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
      await tester.pump(const Duration(milliseconds: 1));
    }
    expect(done(), isTrue);
  }

  int? drawn(WidgetTester tester) => tester.widgetList<RawImage>(find.byType(RawImage)).firstOrNull?.image?.width;

  for (final server in [true, false]) {
    testWidgets('${server ? 'a server’s' : 'someone’s'} banner is loaded at the width it’s decoded at, and again once its '
        'place stays wider', (tester) async {
      tester.view.devicePixelRatio = 1.25;
      addTearDown(tester.view.reset);
      Widget at(double width, [String version = 'v']) => MaterialApp(
        home: Align(
          child: SizedBox(
            width: width,
            child: server
                ? ServerBanner(groupId: 'x', version: version)
                : ProfileBanner(userId: 'x', username: 'x#0001', look: ProfileLook(banner: version), height: width / bannerAspect),
          ),
        ),
      );
      final name = server ? 'server x' : 'x';
      await tester.pumpWidget(at(300));
      await until(tester, () => drawn(tester) == 384); // 300 at 1.25 is 375, in steps of 32
      expect(api.asked, ['$name v@384']);
      expect((tester.widget<Image>(find.byType(Image)).image as ResizeImage).width, 384);
      // Dragged wider, step by step: nothing loads until it stays, and it's never without a picture.
      for (final width in [320.0, 360.0, 400.0, 410.0]) {
        await tester.pumpWidget(at(width));
        await tester.pump(const Duration(milliseconds: 100));
        expect(drawn(tester), 384);
      }
      expect(api.asked, hasLength(1));
      await tester.pump(const Duration(milliseconds: 200));
      expect(drawn(tester), 384);
      await until(tester, () => drawn(tester) == 544);
      expect(api.asked, ['$name v@384', '$name v@544']);
      // Narrower again: it's fine as it is.
      await tester.pumpWidget(at(200));
      await tester.pump(const Duration(seconds: 1));
      expect(api.asked, hasLength(2));
      // Shown in another place, one that's here shows at once until its own width is.
      api.wait = Completer();
      await tester.pumpWidget(Column(textDirection: TextDirection.ltr, children: [at(340)]));
      await tester.pump();
      await until(tester, () => drawn(tester) != null);
      api.wait!.complete();
      await until(tester, () => drawn(tester) == 448);
      // Another banner put up meanwhile.
      await tester.pumpWidget(Column(textDirection: TextDirection.ltr, children: [at(340, 'w')]));
      await until(tester, () => api.asked.last == '$name w@448');
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 1));
    });
  }

  testWidgets('one that couldn’t be loaded is asked for again after a while, not every time its place is drawn', (tester) async {
    use(_Api()..fails = true);
    Widget at(int n) => MaterialApp(
      home: Align(child: SizedBox(width: 300, child: ServerBanner(groupId: 'x', version: 'v', placeholder: Text('$n')))),
    );
    await tester.pumpWidget(at(0));
    await until(tester, () => api.asked.isNotEmpty);
    for (var i = 1; i < 30; i++) {
      await tester.pumpWidget(at(i));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
      await tester.pump(const Duration(milliseconds: 300));
    }
    expect(api.asked, ['server x v@928']);
    api.fails = false;
  });

  test('a card about to open starts loading its banner as wide as the last one showed it, and nothing else does', () async {
    final cards = ProfileCards(api, () => ('me', false));
    await cards.load('ana', null);
    cards.prepare('ben', null);
    await cards.load('ben', null);
    await pumpEventQueue();
    expect(api.asked, isEmpty);
    banners.cardWidth = 416;
    cards.prepare('cas', null);
    await cards.load('cas', null);
    while (api.asked.isEmpty) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    await banners.of('cas', 'v', 416);
    expect(api.asked, ['cas v@416']);
  });
}
