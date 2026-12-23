// A chat with links opened after the app has just started: the messages are there in the first frame, and stay where
// they are while the links' cards and pictures come.
@TestOn('vm')
library;

import 'dart:async';
import 'dart:io';

import 'package:destinova/api.dart';
import 'package:destinova/chat.dart';
import 'package:destinova/live.dart';
import 'package:destinova/main.dart';
import 'package:destinova/picture_cache.dart';
import 'package:destinova/state.dart';
import 'package:destinova/ui/chat_view.dart';
import 'package:destinova/ui/link_card.dart';
import 'package:destinova/ui/theme.dart';
import 'package:flutter/foundation.dart';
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
  bool gone = false;

  @override
  Future<LinkPreview?> linkPreview(String url) async {
    cards++;
    await Future<void>.delayed(const Duration(milliseconds: 60));
    if (gone) return null;
    final image = '/api/links/image?u=${Uri.encodeQueryComponent(url)}&s=1';
    return LinkPreview.fromJson(
      url.contains('giphy')
          ? {'url': url, 'site': 'GIPHY', 'image': image, 'large': true, 'imageOnly': true}
          : url.contains('youtu')
          ? {'url': url, 'site': 'YouTube', 'brand': 'youtube', 'color': '#FF0033', 'title': 'The best settings', 'author': 'Someone', 'image': image, 'large': true, 'video': true}
          : {'url': url, 'site': 'News', 'title': 'Something happened', 'description': 'In a line or two.', 'image': image, 'large': true},
    );
  }

  @override
  Future<Uint8List?> linkImage(String path) async {
    pictures++;
    await Future<void>.delayed(const Duration(milliseconds: 250));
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
  setUp(LinkCards.instance.clear);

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
    final moves = <String>[];
    for (var i = 1; i <= 120; i++) {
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
    SharedPreferences.setMockInitialValues({});
    for (final kind in ['server', 'dm']) {
      LinkCards.instance.clear();
      expect(await open(tester, _Api(_gif, kind: kind)), isEmpty);
      // One that isn't as wide as most: once, when its picture (and with it its size) comes.
      LinkCards.instance.clear();
      expect(await open(tester, _Api(_gif, kind: kind, size: (480, 480))), [startsWith('325 ms')]);
    }
  }, variant: phones);

  testWidgets('a GIF link without a card shows the link, and leaves no empty room', (tester) async {
    SharedPreferences.setMockInitialValues({});
    double? link;
    final moves = await open(tester, _Api(_gif, kind: 'dm')..gone = true, at: (frame) {
      final boxes = find.descendant(of: find.byType(LinkCardList), matching: find.byType(AspectRatio));
      expect(boxes, frame < 8 ? findsOneWidget : findsNothing);
      if (frame == 119) link = tester.getSize(find.byType(LinkCardList)).height;
    });
    expect(moves, [startsWith('67 ms')]);
    expect(link, inInclusiveRange(20, 120)); // (the room is 170)
  }, variant: phones);
}
