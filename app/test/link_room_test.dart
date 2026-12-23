// A chat with links opened after the app has just started: the messages are there in the first frame, and stay where
// they are while the links' cards and pictures come.
@TestOn('vm')
library;

import 'dart:io';

import 'package:destinova/api.dart';
import 'package:destinova/chat.dart';
import 'package:destinova/chat_files.dart';
import 'package:destinova/live.dart';
import 'package:destinova/main.dart';
import 'package:destinova/picture_cache.dart';
import 'package:destinova/state.dart';
import 'package:destinova/ui/chat_view.dart';
import 'package:destinova/ui/kept_links.dart';
import 'package:destinova/ui/link_card.dart';
import 'package:destinova/ui/theme.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Live extends LiveWatch {
  _Live(super.api);
  late Future<String?> Function() refresh;
  @override
  void follow(String key, Future<String?> Function() refresh, {String? initialMark}) => this.refresh = refresh;
}

/// A chat of twenty messages with [link] the third from the end. Its card takes 60 ms and the picture 250 ms more.
class _Api extends Api {
  _Api(this.link, {required this.kind, this.size = (480, 270), super.token = 'me'}) : super('https://links.invalid');
  final String link, kind;
  final (int, int) size;
  int cards = 0, pictures = 0;
  bool gone = false, offline = false;
  String title = 'Something happened';

  @override
  Future<LinkPreview?> linkPreview(String url) async {
    cards++;
    await Future<void>.delayed(const Duration(milliseconds: 60));
    if (offline) throw const SocketException('No connection');
    if (gone) return null;
    final image = '/api/links/image?u=${Uri.encodeQueryComponent(url)}&s=1';
    return LinkPreview.fromJson(
      url.contains('giphy')
          ? {'url': url, 'site': 'GIPHY', 'image': image, 'large': true, 'imageOnly': true}
          : url.contains('youtu')
          ? {'url': url, 'site': 'YouTube', 'brand': 'youtube', 'color': '#FF0033', 'title': 'The best settings', 'author': 'Someone', 'image': image, 'large': true, 'video': true}
          : {'url': url, 'site': 'News', 'title': title, 'description': 'In a line or two.', 'image': image, 'large': true},
    );
  }

  @override
  Future<Uint8List?> linkImage(String path) async {
    pictures++;
    await Future<void>.delayed(const Duration(milliseconds: 250));
    if (offline) return null;
    return img.encodePng(img.fill(img.Image(width: size.$1, height: size.$2), color: img.ColorRgb8(90, 50, 90)));
  }

  @override
  Future<ChannelPage> messages(String channelId, {int? before, String? mark}) async => ChannelPage.fromJson({
    'channel': {'kind': kind, 'name': 'Room'},
    'messages': [
      for (var i = 1; i <= 20; i++)
        {
          'id': 'm$i',
          'seq': i,
          'userId': 'u${i % 3}',
          'username': 'person${i % 3}#0001',
          'mine': i % 3 == 0,
          'text': i == 18 ? link : 'message $i',
          'at': 1767225600000 + 30000 * i,
        },
    ],
    'more': false,
    'mark': '1',
    'readSeq': 20,
    'reads': <Object>[],
    'members': 3,
  });

  @override
  Future<(Uint8List?, String?)?> avatar(String username, {String? version}) async => (null, null);
  @override
  Future<void> markRead(String channelId, int seq) async {}
}

const _gif = 'https://media.giphy.com/media/abcdef/giphy.gif';
const _video = 'https://www.youtube.com/watch?v=abcdefghijk';
const _page = 'https://news.example.com/something';
const _frame = Duration(microseconds: 8333);

void main() {
  final phones = const TargetPlatformVariant({TargetPlatform.android, TargetPlatform.iOS});

  // No folder for pictures here: each comes from the server. (It's looked up once, outside the tests' own clocks.)
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => throw PlatformException(code: 'none'),
    );
    expect(await cachedPicture('', '', chat: true), isNull);
  });
  late Directory folder;
  late File kept;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    folder = Directory.systemTemp.createTempSync('links');
    ChatCache.files = ChatFiles(Directory('${folder.path}/chats')..createSync());
    kept = File('${folder.path}/chats/links');
    LinkCards.instance.clear();
  });
  tearDown(() {
    LinkCards.instance.clear();
    ChatCache.files = null;
    folder.deleteSync(recursive: true);
  });

  void signOut() {
    ChatCache.clear();
    LinkCards.instance.clear();
    expect(kept.existsSync(), isFalse);
  }

  /// Opens the chat and says how its messages move after the first frame: when, how many and how far.
  Future<List<String>> open(WidgetTester tester, _Api api, {void Function(int frame)? at}) async {
    for (final name in ['FlutterWebRTC.Method', 'FlutterWebRTC.Event', 'destinova/audioRoutes', 'destinova/desktop']) {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        MethodChannel(name),
        (call) async => call.method == 'getSources' ? <String, Object>{'sources': <Object>[]} : null,
      );
    }
    tester.view
      ..physicalSize = const Size(430, 932) * 3
      ..devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final state = AppState(await SharedPreferences.getInstance(), api)..user = User('u0', 'person0#0001');
    if (api.kind == 'server') {
      state.group = Group(
        id: 'group', name: 'Group', isOwner: false, inviteCode: '', rooms: [], roles: [],
        members: [for (var i = 0; i < 3; i++) User('u$i', 'person$i#0001')],
      );
    }
    final live = _Live(api);
    final chat = ChannelChat(api, 'room', channelName: 'Room', myId: 'u0', myName: 'person0#0001', live: live);
    await live.refresh();
    await tester.pumpWidget(
      AppScope(
        state: state,
        child: MaterialApp(theme: buildTheme(), home: Scaffold(body: ChatView(state, chat, showHeader: false, showCall: false))),
      ),
    );
    Map<int, double> rows() => {
      for (var i = 1; i <= 20; i++)
        if (find.text('message $i').evaluate().isNotEmpty) i: tester.getTopLeft(find.text('message $i').first).dy,
    };
    var before = rows();
    expect(before.length, greaterThan(5));
    at?.call(0);
    final moves = <String>[];
    for (var i = 1; i <= 48; i++) {
      await tester.runAsync(() => Future<void>.delayed(Duration.zero)); // (looking for the picture on the device)
      await tester.pump(_frame);
      final now = rows();
      var most = 0.0, moved = 0;
      now.forEach((id, y) {
        final by = y - (before[id] ?? y);
        if (by.abs() > 1) moved++;
        if (by.abs() > most.abs()) most = by;
      });
      if (moved > 0) moves.add('${(i * 8.333).round()} ms: $moved of ${now.length} by ${most.round()}');
      before = now;
      at?.call(i);
    }
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
    chat.dispose();
    state.dispose();
    await tester.pump(const Duration(minutes: 3));
    return moves;
  }

  testWidgets('a GIF link takes its room before its card is here', (tester) async {
    for (final kind in ['server', 'dm']) {
      signOut();
      expect(await open(tester, _Api(_gif, kind: kind)), isEmpty);
      // One that isn't as wide as most: once, when its picture (and with it its size) comes.
      signOut();
      expect(await open(tester, _Api(_gif, kind: kind, size: (480, 480))), [startsWith('325 ms')]);
    }
  }, variant: phones);

  testWidgets('a GIF link without a card shows the link, and leaves no empty room', (tester) async {
    double? link;
    final moves = await open(tester, _Api(_gif, kind: 'dm')..gone = true, at: (frame) {
      final boxes = find.descendant(of: find.byType(LinkCardList), matching: find.byType(AspectRatio));
      expect(boxes, frame < 8 ? findsOneWidget : findsNothing);
      if (frame == 48) link = tester.getSize(find.byType(LinkCardList)).height;
    });
    expect(moves, [startsWith('67 ms')]);
    expect(link, inInclusiveRange(20, 120)); // (the room is 170)
  }, variant: phones);

  /// Until what the links looked like is on the device (written in the background).
  Future<void> written(WidgetTester tester, {bool Function()? until}) async {
    for (final since = Stopwatch()..start(); !(until?.call() ?? kept.existsSync());) {
      expect(since.elapsed, lessThan(const Duration(seconds: 30)));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
      await tester.pump(const Duration(milliseconds: 5));
    }
  }

  const links = [
    (_gif, (480, 270)), (_gif, (480, 480)), (_gif, (300, 400)), //
    (_video, (1280, 720)), (_page, (1200, 630)), (_page, (800, 800)),
  ];

  testWidgets('a chat opened after the app started again has the room of its links from the first frame', (tester) async {
    for (final kind in ['server', 'dm']) {
      for (final (link, size) in links) {
        await open(tester, _Api(link, kind: kind, size: size));
        await written(tester);
        LinkCards.instance.forgetCards();
        final api = _Api(link, kind: kind, size: size);
        final what = '$kind $link $size';
        expect(await open(tester, api, at: (frame) {
          // In a server the card itself is there too, not only its room.
          if (frame == 0 && link == _page) {
            expect(find.text('Something happened'), kind == 'server' ? findsOneWidget : findsNothing, reason: what);
          }
        }), isEmpty, reason: what);
        // Asked for as before: what's shown is never older than what the server says.
        expect([api.cards, api.pictures], [1, 1], reason: what);
        signOut();
      }
    }
  }, variant: phones);

  testWidgets('nothing that can be read is kept of a DM', (tester) async {
    for (final (link, size) in [links[1], links[3], links[5]]) {
      await open(tester, _Api(link, kind: 'dm', size: size));
      await written(tester);
      expect(kept.readAsStringSync(), matches(RegExp(r'^links 1 #[0-9a-f]{24}\n#[0-9a-f]{24}\t\[[0-9.,]+\]$')), reason: link);
      final code = kept.readAsStringSync();
      // The same link has another code for another sign-in.
      signOut();
      await open(tester, _Api(link, kind: 'dm', size: size, token: 'other'));
      await written(tester);
      expect(kept.readAsStringSync().split('\n').last.split('\t').first, isNot(code.split('\n').last.split('\t').first));
      signOut();
    }
  }, variant: phones);

  testWidgets('signing out takes them away, also a card that comes meanwhile', (tester) async {
    final api = _Api(_page, kind: 'server');
    await open(tester, api);
    await written(tester);
    LinkCards.instance.forgetCards();
    // The next account finds nothing of them, even if the file were still there.
    expect(await open(tester, _Api(_page, kind: 'server', token: 'someone else')..offline = true), isEmpty);
    LinkCards.instance.forgetCards();
    await open(tester, api, at: (frame) {
      if (frame == 4) signOut();
    });
    api.token = null;
    await tester.pump(const Duration(seconds: 10));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    expect(kept.existsSync(), isFalse);
  }, variant: phones);

  testWidgets('what is kept can be old, damaged or from another version', (tester) async {
    await open(tester, _Api(_page, kind: 'server'));
    await written(tester);
    final good = kept.readAsStringSync();
    final [head, row] = good.split('\n');
    final at = RegExp(r'"at":(\d+)').firstMatch(row)![1]!;
    String days(int n) => '$head\n${row.replaceFirst(at, '${int.parse(at) - n * 86400000}')}';
    expect(await open(tester, _Api(_page, kind: 'server')), isEmpty);
    for (final (text, holds) in [
      (good, true),
      (days(6), true),
      (days(8), false),
      (days(-1), false), // the clock was put back
      (good.replaceFirst('links 1', 'links 2'), false),
      ('', false),
      ('\u0000\n\t\n{}', false),
      (good.substring(0, good.length - 40), false),
      ('$head\n$_page\t[1', false),
      ('$head\n$_page\tnull', false),
      ('$head\n$_page\t{"at":$at,"card":{"url":7},"picture":null}', false),
      ('$head\n$_page\t{"at":$at,"card":{"url":"$_page"},"picture":["a",-1]}', null),
      ('$head\nno tab here\n$row', true),
    ]) {
      kept.writeAsStringSync(text);
      LinkCards.instance.forgetCards();
      final moves = await open(tester, _Api(_page, kind: 'server'));
      if (holds != null) expect(moves.isEmpty, holds, reason: text);
    }
    kept.writeAsBytesSync([0xFF, 0xFE, 0x00, 0xC3]);
    LinkCards.instance.forgetCards();
    expect(await open(tester, _Api(_page, kind: 'server')), isNotEmpty);
    expect(tester.takeException(), isNull);
  }, variant: phones);

  testWidgets('a kept card stays without a connection, and becomes what the server says now', (tester) async {
    await open(tester, _Api(_page, kind: 'server'));
    await written(tester);
    for (final offline in [true, false]) {
      LinkCards.instance.forgetCards();
      final api = _Api(_page, kind: 'server')
        ..offline = offline
        ..title = 'Something else happened';
      await open(tester, api, at: (frame) {
        if (frame >= 7 && frame <= 10) return; // its answer comes
        final now = !offline && frame > 10;
        expect(find.text('Something happened'), now ? findsNothing : findsOneWidget, reason: '$offline $frame');
        expect(find.text('Something else happened'), now ? findsOneWidget : findsNothing, reason: '$offline $frame');
      });
    }
    await written(tester, until: () => kept.readAsStringSync().contains('Something else happened'));
  }, variant: phones);

  testWidgets('a GIF link that had no card shows its link from the first frame', (tester) async {
    await open(tester, _Api(_gif, kind: 'dm')..gone = true);
    await written(tester);
    LinkCards.instance.forgetCards();
    expect(await open(tester, _Api(_gif, kind: 'dm')..gone = true), isEmpty);
    // Without a connection it isn't known: that isn't kept.
    signOut();
    await open(tester, _Api(_gif, kind: 'dm')..offline = true);
    await tester.pump(const Duration(seconds: 10));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    expect(kept.existsSync(), isFalse);
  }, variant: phones);

  Future<void> file(bool Function() written) async {
    for (final since = Stopwatch()..start(); !kept.existsSync() || !written();) {
      expect(since.elapsed, lessThan(const Duration(seconds: 30)));
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  }

  testWidgets('a DM showing a link of a server too leaves that one as old as it was', (tester) async {
    await open(tester, _Api(_page, kind: 'server'));
    await written(tester);
    final [_, row] = kept.readAsStringSync().split('\n');
    final at = RegExp(r'"at":(\d+)').firstMatch(row)![1]!, old = '${int.parse(at) - 6 * 86400000}';
    kept.writeAsStringSync(kept.readAsStringSync().replaceFirst(at, old));
    LinkCards.instance.forgetCards();
    await open(tester, _Api(_page, kind: 'dm'));
    await written(tester, until: () => kept.readAsLinesSync().length == 3); // the room it took there
    expect(kept.readAsStringSync(), contains('"at":$old,'));
    // Shown in the server, it's said again.
    LinkCards.instance.forgetCards();
    await open(tester, _Api(_page, kind: 'server'));
    await written(tester, until: () => !kept.readAsStringSync().contains('"at":$old,'));
    expect(kept.readAsStringSync(), contains('Something happened'));
  }, variant: phones);

  testWidgets('signed out while a kept card is asked for again, nothing more is asked', (tester) async {
    await open(tester, _Api(_page, kind: 'server'));
    await written(tester);
    LinkCards.instance.forgetCards();
    final api = _Api(_page, kind: 'server');
    await open(tester, api, at: (frame) {
      if (frame != 4) return;
      signOut();
      api.token = null;
    });
    expect(api.cards, 1);
    expect(kept.existsSync(), isFalse);
  }, variant: phones);

  test('a card the server has not confirmed for a week goes from the device, though its link is not looked at', () async {
    final api = _Api(_page, kind: 'server'), store = KeptLinks();
    LinkPreview card(String url) => LinkPreview(url: url, site: 'Example', title: 'of $url');
    store
      ..keepCard(api, _page, card(_page), (800, 800))
      ..keepCard(api, _video, card(_video), null)
      ..keepRoom(api, _page, gif: false, room: (within: 300, width: 300, height: 90));
    await file(() => true);
    final [head, page, video, room] = kept.readAsLinesSync();
    final at = RegExp(r'"at":(\d+)').firstMatch(page)![1]!;
    kept.writeAsStringSync([head, page.replaceFirst(at, '${int.parse(at) - 8 * 86400000}'), video, room].join('\n'));
    expect(KeptLinks().of(api, _video)?.card?.title, 'of $_video');
    await file(() => !kept.readAsStringSync().contains(_page));
    expect(kept.readAsLinesSync().toSet(), {head, video, room});
  });

  test('links without a card leave the others their place, but for GIFs, which have room held', () async {
    final api = _Api(_page, kind: 'server')..gone = true;
    final links = LinkCards.instance;
    final store = KeptLinks()..keepRoom(api, _page, gif: false, room: (within: 300, width: 300, height: 90));
    await file(() => true);
    for (var i = 0; i < 305; i++) {
      store.keepNone(api, 'https://example.com/$i', gif: false);
    }
    expect(store.of(api, _page)?.room?.height, 90);
    store.keepNone(api, _page, gif: false); // it has none any more
    expect(store.of(api, _page), isNull);
    await file(() => kept.readAsLinesSync().length == 1);
    expect(await links.card(api, _gif), isNull);
    links.none(api, _gif, gif: true);
    expect(links.before(api, _gif, gif: true)?.none, isTrue);
  });

  test('the ones used last are kept, and a live picture as little as one of a DM', () async {
    final store = KeptLinks(), api = _Api(_page, kind: 'server');
    LinkPreview card(String url, [String? image]) => LinkPreview(url: url, site: 'Example', image: image);
    LinkCards.instance.shown(api, _video, (await LinkCards.instance.card(api, _video))!, readable: true, gif: false);
    expect(LinkCards.instance.before(api, _video)?.card?.title, 'The best settings'); // before the stream
    for (var i = 0; i < 400; i++) {
      store.keepCard(api, 'https://example.com/$i', card('https://example.com/$i'), null);
      store.of(api, 'https://example.com/0');
    }
    await file(() => kept.readAsStringSync().contains('example.com/399'));
    final again = KeptLinks();
    expect(kept.readAsLinesSync().length, 301);
    for (final (i, there) in [(0, true), (1, false), (100, false), (101, true), (399, true)]) {
      expect(again.of(api, 'https://example.com/$i')?.card?.url, there ? 'https://example.com/$i' : null);
    }
    const live = 'https://i.ytimg.com/vi/abc/maxresdefault_live.jpg?t=123';
    LinkCards.instance.shown(
      api, _video, card(_video, '/api/links/image?u=${Uri.encodeQueryComponent(live)}&s=1'),
      readable: true, gif: false, room: (within: 300, width: 300, height: 200),
    );
    final before = LinkCards.instance.before(api, _video)!;
    expect((before.card, before.room), (null, (within: 300.0, width: 300.0, height: 200.0)));
  });

  testWidgets('the website keeps them with its chats', (tester) async {
    ChatCache.files = null;
    final prefs = ChatCache.prefs = await SharedPreferences.getInstance();
    KeptLinks.website = true;
    addTearDown(() {
      KeptLinks.website = false;
      ChatCache.prefs = null;
    });
    await open(tester, _Api(_page, kind: 'server'));
    expect(prefs.getString('chatCache.links'), contains('Something happened'));
    LinkCards.instance.forgetCards();
    expect(await open(tester, _Api(_page, kind: 'server')), isEmpty);
    ChatCache.clear();
    LinkCards.instance.clear();
    await tester.pump();
    expect(prefs.getKeys().where((key) => key.startsWith('chatCache.')), isEmpty);
  });

  test('a card is kept as the server sent it', () {
    final sent = {
      'url': _page, 'site': 'News', 'brand': 'x', 'color': '#0a0b0c', 'title': 'T', 'author': 'A', 'description': 'D',
      'image': '/i', 'icon': '/c', 'large': true, 'video': true, 'imageOnly': true,
    };
    expect(LinkPreview.fromJson(sent).toJson(), sent);
    expect(LinkPreview.fromJson({'url': _page, 'site': '', 'title': null}).toJson(), {'url': _page, 'site': ''});
  });
}
