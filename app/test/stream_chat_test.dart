import 'dart:convert';

import 'package:destinova/api.dart';
import 'package:destinova/stream_chat.dart';
import 'package:destinova/ui/stream_chat_view.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _ChatApi implements Api {
  MyChannels links = const MyChannels();
  final requests = <Map<String, Object>>[];
  bool unavailable = false;
  int lookups = 0;

  @override
  Future<MyChannels> myChannels() async {
    lookups++;
    return links;
  }

  @override
  Future<String> openStreamChat(Map<String, Object> options) async {
    if (unavailable) throw StateError('offline');
    requests.add(options);
    return 'ticket';
  }

  @override
  Uri page(String path) => Uri.https('example.org', path);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('automatic chat follows the current profile on every broadcast without setup', () async {
    final api = _ChatApi();
    final chat = await StreamChat.load();
    expect(await chat.open(api), isNull);
    expect(api.requests, isEmpty);
    api.links = const MyChannels(twitch: 'first', youtube: '@second');
    expect((await chat.open(api))?['ticket'], 'ticket');
    expect(api.requests.single['twitch'], 'first');
    expect(api.requests.single['youtube'], '@second');
    await chat.save();
    api.links = const MyChannels(youtube: '@changed');
    await (await StreamChat.load()).open(api);
    expect(api.requests.last['twitch'], '');
    expect(api.requests.last['youtube'], '@changed');
    api.links = const MyChannels(twitch: 'new');
    await chat.open(api);
    expect(api.requests.last['twitch'], 'new');
    expect(api.requests.last['youtube'], '');
    api.unavailable = true;
    expect(await chat.open(api), isNull);
  });

  test('saved opt-out and existing custom channels bypass automatic lookup', () async {
    final api = _ChatApi()..links = const MyChannels(twitch: 'profile');
    final chat = StreamChat()..enabled = false;
    await chat.save();
    expect(await (await StreamChat.load()).open(api), isNull);
    final prefs = await SharedPreferences.getInstance();
    final legacy = jsonDecode(prefs.getString(StreamChat.key)!) as Map;
    legacy.remove('automatic');
    legacy['enabled'] = true;
    legacy['twitch'] = 'custom';
    await prefs.setString(StreamChat.key, jsonEncode(legacy));
    await (await StreamChat.load()).open(api);
    expect(api.requests.single['twitch'], 'custom');
    expect(api.lookups, 0);
  });

  test('importing a link selects custom channels', () async {
    const link =
        'https://chat.johnnycyan.com/v2/?channel=falcums&size=3&emoteScale=1&font=0&height=0'
        '&voice=Brian&weight=5&shadow=1&animate=true&readable=true&yt=falcum';
    final chat = StreamChat.fromLink(link)!;
    expect(chat.enabled, isTrue);
    expect(chat.automatic, isFalse);
    expect(chat.twitch, 'falcums');
    expect(chat.youtube, 'falcum');
    expect(chat.style, StreamChat().style);
    expect(StreamChat.fromLink('https://other.example/v2/?channel=demo'), isNull);
    expect(StreamChat.fromLink('https://chat.johnnycyan.com/v2/'), isNull);
  });

  test('custom layout stays on screen and persists', () async {
    final chat = StreamChat()
      ..enabled = true
      ..twitch = 'demo'
      ..x = .9
      ..y = -.3
      ..width = .6
      ..height = .5
      ..count = 9
      ..size = 45
      ..seconds = 60
      ..background = 40
      ..sources = true
      ..fit();
    expect(chat.x, .4);
    expect(chat.y, 0);
    await chat.save();
    final saved = await StreamChat.load();
    expect(saved.enabled, isTrue);
    expect(saved.style, chat.style);
    expect(saved.feed, chat.feed);
  });

  testWidgets('preview can be dragged on a phone and saved without leaving the frame', (tester) async {
    tester.view.physicalSize = const Size(375, 750);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final chat = StreamChat()
      ..enabled = true
      ..twitch = 'demo';
    await tester.pumpWidget(MaterialApp(home: StreamChatScreen(initial: chat)));
    await tester.pumpAndSettle();
    expect(find.text('Show chat on stream'), findsOneWidget);
    expect(find.text('Use linked channels'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    await tester.drag(find.byType(ChatPreview), const Offset(310, -200));
    await tester.pumpAndSettle();
    expect(chat.x, greaterThan(.025));
    expect(chat.x + chat.width, lessThanOrEqualTo(1));
    expect(chat.y, greaterThanOrEqualTo(0));
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect((await StreamChat.load()).style, chat.style);
  });
}
