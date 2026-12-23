// The search (Ctrl+F): picking a result with a real mouse click (button down, a few frames, button up) and with
// Enter opens it. A click once did nothing: every redraw made the rows anew, so the click lost its row.
import 'dart:async';
import 'dart:math';

import 'package:destinova/api.dart';
import 'package:destinova/chat.dart';
import 'package:destinova/graphics_cache.dart';
import 'package:destinova/main.dart';
import 'package:destinova/ui/chat_view.dart';
import 'package:destinova/ui/emoji_picker.dart' show Glass;
import 'package:destinova/state.dart';
import 'package:destinova/ui/message_search.dart';
import 'package:destinova/ui/settings_screen.dart';
import 'package:destinova/ui/theme.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<(AppState, BuildContext)> _app(WidgetTester tester) async {
  // The voice side starts with the app; its plugins aren't here in tests.
  for (final name in ['FlutterWebRTC.Method', 'FlutterWebRTC.Event', 'destinova/audioRoutes', 'destinova/desktop']) {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      MethodChannel(name),
      (call) async => call.method == 'getSources' ? <String, Object>{'sources': <Object>[]} : null,
    );
  }
  SharedPreferences.setMockInitialValues({});
  final state = AppState(await SharedPreferences.getInstance(), Api('http://localhost:1'));
  state.user = User('me', 'me#0001');
  state.friends = Friends([User('a', 'Smith#0001')], [], []);
  tester.view.physicalSize = const Size(1400, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  late BuildContext context;
  await tester.pumpWidget(
    AppScope(
      state: state,
      child: MaterialApp(
        theme: buildTheme(),
        home: Builder(
          builder: (c) {
            context = c;
            return const Scaffold(body: SizedBox.expand());
          },
        ),
      ),
    ),
  );
  return (state, context);
}

Future<void> _frames(WidgetTester tester, [int n = 6]) async {
  for (var i = 0; i < n; i++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
}

class _SearchApi extends Api {
  _SearchApi() : super('http://localhost:1');
  final pages = <int?, SearchPage>{};
  final requests = <(String?, String?, String)>[];

  @override
  Future<SearchPage> searchMessages({
    String? channelId,
    String? groupId,
    String words = '',
    String? from,
    String? has,
    DateTime? after,
    DateTime? before,
    int? beforeSeq,
  }) async {
    requests.add((channelId, has, words));
    return pages[beforeSeq] ?? SearchPage([], encrypted: true);
  }
}

class _Dm extends Fake implements ChannelChat {
  @override
  final _SearchApi api = _SearchApi();
  @override
  bool get isServer => false;
  @override
  String get channelId => 'dm';
  @override
  String get channelName => 'Smith';
  @override
  String get chatId => 'conversation';
  @override
  List<ChatMessage> messages = [];
}

/// A person or channel which counts how often its name is asked for.
class _CountedUser extends User {
  _CountedUser(super.id, super.username, {super.status});
  static int asked = 0;
  @override
  String get name {
    asked++;
    return super.name;
  }
}

class _CountedChannel extends TextChannel {
  _CountedChannel(super.id, super.name);
  static int asked = 0;
  @override
  String get name {
    asked++;
    return super.name;
  }
}

Group _server(List<User> members, List<TextChannel> channels) => Group(
  id: 'g',
  name: 'Group',
  isOwner: false,
  inviteCode: '',
  rooms: [],
  members: members,
  channels: channels,
);

void main() {
  test('names are scored as by their words, and the best come first in the order they were in', () {
    // The words of a name, looked at one by one.
    int byWords(String query, List<String> names) {
      var best = 0;
      for (final name in names) {
        if (name.startsWith(query)) return 3;
        if (best < 2 && name.split(RegExp(r'[\s\-_#.&]+')).any((w) => w.startsWith(query))) best = 2;
        if (best < 1 && name.contains(query)) best = 1;
      }
      return best;
    }

    expect(nameScore('an', ['anna']), 3);
    expect(nameScore('an', ['big anna']), 2);
    expect(nameScore('an', ['banana split', 'x_an']), 2);
    expect(nameScore('an', ['banana-an']), 2); // only its last hit starts a word
    expect(nameScore('an', ['banana']), 1);
    expect(nameScore('an', ['ann', 'b']), 3);
    expect(nameScore('an', ['bob']), 0);
    expect(nameScore('g a', ['big anna']), 1); // more than one word
    expect(nameScore('g a', ['g anna']), 3);
    final random = Random(7);
    const letters = 'aabbn  -_#.&éü\u2003😀';
    String word(int most) => [
      for (var i = random.nextInt(most) + 1; i > 0; i--) letters.runes.elementAt(random.nextInt(letters.runes.length)),
    ].map(String.fromCharCode).join();
    for (var i = 0; i < 20000; i++) {
      final query = word(3), names = [word(9), if (i.isEven) word(9)];
      expect(nameScore(query, names), byWords(query, names), reason: '"$query" in $names');
    }

    for (final limit in [4, 50]) {
      for (var run = 0; run < 200; run++) {
        final names = [for (var i = random.nextInt(300); i > 0; i--) word(9)];
        final query = word(2);
        final all = [for (var i = 0; i < names.length; i++) (i, byWords(query, [names[i]]))];
        final best = [
          for (final score in [3, 2, 1]) ...all.where((one) => one.$2 == score),
        ].take(limit).toList();
        final numbers = [for (var i = 0; i < names.length; i++) i];
        expect(bestMatches(numbers, limit, (i) => nameScore(query, [names[i]])), best);
      }
    }
  });

  testWidgets('the arrow keys and the mouse move along what was found without looking for it again', (tester) async {
    final (state, context) = await _app(tester);
    state.friends = Friends([for (var i = 0; i < 6; i++) _CountedUser('f$i', 'Annika$i#0001', status: 'online')], [], []);
    state.group = _server(
      [for (var i = 0; i < 300; i++) _CountedUser('m$i', 'Member$i#0001'), _CountedUser('z', 'Annabel#0001')],
      [_CountedChannel('c', 'annex'), _CountedChannel('d', 'other')],
    );
    unawaited(showMessageSearch(context, state, null));
    await _frames(tester);
    await tester.enterText(find.byType(TextField), 'ann');
    await _frames(tester);
    // Friends come before members who match as well.
    for (final (name, shown) in [('Annika0', true), ('Annika3', true), ('Annika4', false), ('Annabel', false), ('annex', true)]) {
      expect(find.text(name), shown ? findsWidgets : findsNothing, reason: name);
    }
    int asked() => _CountedUser.asked + _CountedChannel.asked;
    _CountedUser.asked = _CountedChannel.asked = 0;
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(asked(), lessThan(40), reason: 'only the few rows ask for their names');
    // Another letter: the names in small letters are kept, so again only what's shown asks.
    _CountedUser.asked = 0;
    await tester.enterText(find.byType(TextField), 'anna');
    await _frames(tester);
    expect(find.text('Annabel'), findsWidgets);
    expect(find.text('Annika0'), findsNothing);
    expect(_CountedUser.asked, lessThan(100));
    Navigator.pop(context);
    await _frames(tester, 8);
  });

  testWidgets('people, chats, channels and names that change while the search is open are found', (tester) async {
    final (state, context) = await _app(tester);
    unawaited(showMessageSearch(context, state, null));
    await _frames(tester);
    await tester.enterText(find.byType(TextField), 'smi');
    await _frames(tester);
    final field = find.byType(TextField);
    // Anything that draws the search again, without another letter.
    Future<void> again() async {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await _frames(tester, 2);
    }

    expect(find.text('Smith'), findsWidgets);
    state.friends = Friends([User('a', 'Smith#0001', status: 'online'), User('b', 'Smilla#0001')], [], []);
    await again();
    expect(find.text('Smilla'), findsWidgets);
    expect(tester.widgetList<Avatar>(find.byType(Avatar)).map((a) => a.status), contains('online'));
    state.group = _server([User('c', 'Smiley#0001')], [TextChannel('x', 'smithy')]);
    await again();
    expect(find.text('Smiley'), findsWidgets);
    expect(find.text('smithy'), findsWidgets);
    state.dms = [
      DmChat(
        id: 'd',
        isGroup: true,
        title: 'Smidge',
        name: 'Smidge',
        ownerId: 'me',
        isOwner: true,
        members: [User('e', 'Eva#0001')],
        channelId: 'dc',
        unread: 0,
      ),
    ];
    await again();
    expect(find.text('Smidge'), findsWidgets);
    state.groups = [GroupSummary('s', 'Smite', false)];
    await again();
    expect(find.text('Smite'), findsWidgets);
    state.group = _server([User('c', 'Other#0001')], []);
    await again();
    expect(find.text('Smiley'), findsNothing);
    expect(find.text('smithy'), findsNothing);
    expect(tester.widget<TextField>(field).controller!.text, 'smi');
    Navigator.pop(context);
    await _frames(tester, 8);
  });

  testWidgets('Accessibility has one Critical Ops switch per account and device', (tester) async {
    final (state, context) = await _app(tester);
    addTearDown(state.dispose);
    unawaited(Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const AccessibilitySettings())));
    await _frames(tester, 14);
    expect(find.text('Language'), findsOneWidget);
    expect(find.byType(AppSwitchTile), findsOneWidget);
    expect(find.text('/search'), findsNothing);
    expect(find.text('/crosshair'), findsNothing);
    expect(state.copsEnabled, isFalse);

    final toggle = find.text('Critical Ops account');
    await tester.tap(toggle);
    await _frames(tester);
    expect(tester.widget<AppSwitchTile>(find.byType(AppSwitchTile)).value, isTrue);
    expect(state.copsEnabled, isTrue);
    expect(state.prefs.getStringList('criticalOps.me'), ['search', 'crosshair']);

    state.user = User('other', 'other#0001');
    expect(state.copsEnabled, isFalse);
    state.user = User('me', 'me#0001');
    expect(state.copsEnabled, isTrue);
    await tester.tap(toggle);
    await _frames(tester);
    expect(state.copsEnabled, isFalse);
    expect(state.prefs.getStringList('criticalOps.me'), isEmpty);
  });

  testWidgets('either former command opts the account into the shared switch', (tester) async {
    final (state, _) = await _app(tester);
    addTearDown(state.dispose);
    for (final command in ['search', 'crosshair']) {
      await state.prefs.setStringList('criticalOps.$command', [command]);
      state.user = User(command, 'test#0001');
      expect(state.copsEnabled, isTrue);
      state.setCopsEnabled(false);
      expect(state.copsEnabled, isFalse);
    }
    state.user = null;
    state.setCopsEnabled(true);
    expect(state.copsEnabled, isFalse);
    await _frames(tester, 14);
  });

  testWidgets('Skia may keep more while the search blurs what is behind it', (tester) async {
    final (state, context) = await _app(tester);
    GraphicsCache.start();
    final normal = GraphicsCache.limit!;
    unawaited(showMessageSearch(context, state, null));
    await _frames(tester);
    expect(tester.widgetList<BackdropFilter>(find.byType(BackdropFilter)).where((f) => f.enabled), isNotEmpty);
    expect(GraphicsCache.limit, greaterThan(normal));
    Navigator.pop(context);
    await _frames(tester, 7);
    expect(find.byType(TextField), findsNothing);
    expect(GraphicsCache.limit, normal);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('two thumbs open search on a phone, without live blur', (tester) async {
    final (state, context) = await _app(tester);
    tester.view.physicalSize = const Size(400, 840);
    await tester.pump();
    final swipe = TwoThumbSwipeDown(() => unawaited(showMessageSearch(context, state, null)))..start();
    addTearDown(swipe.stop);
    final left = await tester.startGesture(const Offset(60, 200));
    final right = await tester.startGesture(const Offset(340, 200));
    await left.moveBy(const Offset(0, 70));
    await right.moveBy(const Offset(0, 70));
    await left.up();
    await right.up();
    await _frames(tester, 3);
    expect(find.byType(TextField), findsOneWidget);
    expect(tester.widgetList<BackdropFilter>(find.byType(BackdropFilter)).where((f) => f.enabled), isEmpty);
    await _frames(tester, 4);
    expect(tester.testTextInput.isVisible, isTrue);
    expect(tester.widgetList<BackdropFilter>(find.byType(BackdropFilter)).where((f) => f.enabled), isEmpty);
    // Nothing of the page shows through instead.
    final panel = find.ancestor(of: find.byType(TextField), matching: find.byType(BackdropFilter));
    expect(tester.widget<Material>(find.descendant(of: panel, matching: find.byType(Material)).first).color!.a, 1);
    Navigator.pop(context);
    await _frames(tester, 7);
    expect(find.byType(TextField), findsNothing);
  }, variant: const TargetPlatformVariant({TargetPlatform.android, TargetPlatform.iOS}));

  testWidgets('the search on a PC blurs what’s behind it', (tester) async {
    final (state, context) = await _app(tester);
    unawaited(showMessageSearch(context, state, null));
    await _frames(tester, 7);
    final panel = find.ancestor(of: find.byType(TextField), matching: find.byType(BackdropFilter));
    expect(tester.widget<BackdropFilter>(panel).enabled, isTrue);
    expect(tester.widget<Material>(find.descendant(of: panel, matching: find.byType(Material)).first).color!.a, lessThan(1));
    Navigator.pop(context);
    await _frames(tester, 7);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('Android message hold lifts and restores the bubble without live blur', (tester) async {
    final (state, context) = await _app(tester);
    tester.view.physicalSize = const Size(400, 840);
    final chat = ChannelChat(state.api, 'test', channelName: 'Test', myId: 'me', myName: 'Me', live: state.live)
      ..loaded = true
      ..messages = [
        ChatMessage(id: '1', seq: 1, userId: 'me', username: 'Me', mine: true, text: 'Hold this', at: DateTime.now()),
      ];
    state.live.stop();
    addTearDown(chat.dispose);
    unawaited(Navigator.push<void>(context, MaterialPageRoute(
      builder: (_) => Scaffold(body: ChatView(state, chat, showHeader: false, showCall: false)),
    )));
    await _frames(tester, 10);
    final message = find.text('Hold this');
    final text = tester.widget(message);
    final before = tester.getTopLeft(message);
    final hold = await tester.startGesture(tester.getCenter(message));
    await tester.pump(const Duration(milliseconds: 125));
    await tester.pump(const Duration(milliseconds: 270));
    expect(tester.widget(message), same(text));
    expect(tester.getTopLeft(message).dx, greaterThan(before.dx));
    await tester.pump(const Duration(milliseconds: 120));
    await hold.up();
    await _frames(tester, 2);
    expect(find.text('Reply'), findsOneWidget);
    expect(tester.widgetList<BackdropFilter>(find.byType(BackdropFilter)).where((f) => f.enabled), isEmpty);
    // The reaction bar scales as one unit, with no per-emoji entrance.
    final bar = find.ancestor(of: find.byTooltip('More emoji'), matching: find.byType(Glass));
    expect(bar, findsOneWidget);
    final icons = find.descendant(of: bar, matching: find.byType(ScaleTransition));
    expect(icons, findsNothing);
    final lifted = find.descendant(of: find.byType(AnimateAfterTransition), matching: find.text('Hold this'));
    expect(TickerMode.valuesOf(tester.element(lifted)).enabled, isFalse);
    await _frames(tester, 5);
    expect(TickerMode.valuesOf(tester.element(lifted)).enabled, isTrue);
    await tester.tapAt(const Offset(10, 10));
    await _frames(tester, 1);
    final original = find.descendant(of: find.byType(ChatView), matching: find.text('Hold this'));
    // Lifting and restoring only change the scale and opacity around the original content.
    expect(tester.widget(original), same(text));
    final opacity = find.ancestor(of: original, matching: find.byType(Opacity));
    expect(tester.widgetList<Opacity>(opacity).any((w) => w.opacity == 0), isTrue);
    // The original must already be visible on the first frame without the overlay.
    for (var i = 0; i < 5 && find.text('Reply').evaluate().isNotEmpty; i++) {
      await _frames(tester, 1);
    }
    expect(find.text('Reply'), findsNothing);
    expect(find.text('Hold this').hitTestable(), findsOneWidget);
    expect(tester.widget(original), same(text));
    expect(tester.widgetList<Opacity>(opacity).any((w) => w.opacity == 0), isFalse);
    await tester.longPress(find.text('Hold this'));
    await _frames(tester);
    await tester.tap(find.text('Reply'));
    await _frames(tester);
    expect(find.text('Replying to yourself'), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('holding a message: phones grow the two panels as pictures while they move, never the message', (tester) async {
    final (state, context) = await _app(tester);
    tester.view.physicalSize = const Size(400, 840);
    final chat = ChannelChat(state.api, 'test', channelName: 'Test', myId: 'me', myName: 'Me', live: state.live)
      ..loaded = true
      ..messages = [
        ChatMessage(id: '1', seq: 1, userId: 'me', username: 'Me', mine: true, text: 'Hold this', at: DateTime.now()),
      ];
    state.live.stop();
    addTearDown(chat.dispose);
    unawaited(Navigator.push<void>(context, MaterialPageRoute(
      builder: (_) => Scaffold(body: ChatView(state, chat, showHeader: false, showCall: false)),
    )));
    await _frames(tester, 10);
    final hold = await tester.startGesture(tester.getCenter(find.text('Hold this')));
    await tester.pump(const Duration(milliseconds: 125));
    await tester.pump(const Duration(milliseconds: 390));
    await hold.up();
    await _frames(tester, 2);
    Finder panel(Finder part) =>
        find.ancestor(of: find.ancestor(of: part, matching: find.byType(Glass)), matching: find.byType(ScaleTransition)).first;
    FilterQuality? drawn(Finder moving) =>
        tester.widget<Transform>(find.descendant(of: moving, matching: find.byType(Transform)).first).filterQuality;
    final panels = [panel(find.byTooltip('More emoji')), panel(find.text('Reply'))];
    final message = find.ancestor(of: find.text('Hold this').last, matching: find.byType(MatrixTransition)).first;
    expect(tester.widget<MatrixTransition>(message), isNot(isA<ScaleTransition>()));
    final phone = defaultTargetPlatform != TargetPlatform.windows;
    for (final moving in panels) {
      expect(tester.widget<ScaleTransition>(moving).scale.value, inExclusiveRange(.88, 1));
      expect(drawn(moving), phone ? FilterQuality.medium : isNull);
      // The fade is right around it, or the picture would take a second layer.
      final fade = find.ancestor(of: moving, matching: find.byType(FadeTransition)).first;
      expect(tester.widget<FadeTransition>(fade).child, same(tester.widget(moving)));
    }
    expect(drawn(message), isNull);
    // The chat is blurred once, for the whole screen (never on Android). The panels lie over that: a blur of their own
    // cost as much again at every frame, and only came when they had faded in, so the menu changed its look then.
    void blursOnce() {
      expect(
        tester.widgetList<BackdropFilter>(find.byType(BackdropFilter)).where((f) => f.enabled),
        hasLength(defaultTargetPlatform == TargetPlatform.android ? 0 : 1),
      );
      for (final moving in panels) {
        expect(find.descendant(of: moving, matching: find.byType(BackdropFilter)), findsNothing);
      }
    }

    blursOnce();
    await _frames(tester, 7);
    blursOnce();
    for (final moving in panels) {
      expect(tester.widget<ScaleTransition>(moving).scale.value, 1);
      expect(drawn(moving), isNull);
    }
    await tester.tapAt(const Offset(10, 10));
    await _frames(tester, 7);
    expect(find.text('Reply'), findsNothing);
    Navigator.pop(context);
    await _frames(tester, 14);
  }, variant: const TargetPlatformVariant({TargetPlatform.android, TargetPlatform.iOS, TargetPlatform.windows}));

  testWidgets('a day picked after leaving the app closed the search does nothing', (tester) async {
    final (state, context) = await _app(tester);
    unawaited(showMessageSearch(context, state, _Dm()));
    await _frames(tester);
    await tester.tap(find.text('Since…'));
    await _frames(tester);
    for (final to in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
      tester.binding.handleAppLifecycleStateChanged(to);
    }
    await _frames(tester);
    expect(find.text('Since…'), findsNothing);
    await tester.tap(find.text('OK'));
    await _frames(tester);
    expect(find.text('OK'), findsNothing);
  });

  testWidgets('DM filters work without words and narrow loaded encrypted messages', (tester) async {
    final (state, context) = await _app(tester);
    final chat = _Dm();
    ChatMessage message(int seq, String text, {ChatPicture? picture}) => ChatMessage(
      id: '$seq',
      seq: seq,
      userId: 'a',
      username: 'Smith#0001',
      mine: false,
      text: text,
      at: DateTime.now(),
      picture: picture,
    );
    chat.messages = [
      message(1, 'Summer lake', picture: ChatPicture('p', 10, 10)),
      message(2, 'Winter lake', picture: ChatPicture('q', 10, 10)),
      message(3, 'Summer https://example.org'),
    ];
    unawaited(showMessageSearch(context, state, chat));
    await _frames(tester);
    await tester.tap(find.text('Images'));
    await _frames(tester);
    expect(chat.api.requests.single, ('dm', 'image', ''));
    expect(find.text('Summer lake'), findsOneWidget);
    expect(find.text('Winter lake'), findsOneWidget);
    expect(find.text('Summer https://example.org'), findsNothing);
    await tester.enterText(find.byType(TextField), 'summer');
    await _frames(tester);
    expect(find.text('Winter lake'), findsNothing);
    expect(find.text('Summer lake'), findsOneWidget);
    await tester.tap(find.text('Links'));
    await _frames(tester);
    expect(chat.api.requests.last, ('dm', 'link', 'summer'));
    expect(find.text('Summer https://example.org'), findsOneWidget);
    expect(find.text('Summer lake'), findsNothing);
    await tester.enterText(find.byType(TextField), '');
    await _frames(tester);
    await tester.tap(find.text('Links'));
    await _frames(tester);
    expect(find.text('Summer https://example.org'), findsNothing);
  });

  testWidgets('older results page from the server cursor even with older local hits', (tester) async {
    final (state, context) = await _app(tester);
    final chat = _Dm();
    SearchHit hit(int seq) => SearchHit(
      ChatMessage(
        id: '$seq',
        seq: seq,
        userId: 'a',
        username: 'Smith#0001',
        mine: false,
        text: 'https://example.org/$seq',
        at: DateTime.now(),
      ),
      channelId: chat.channelId,
      channelName: chat.channelName,
    );
    chat.messages = [hit(1).message, hit(2).message];
    chat.api.pages[null] = SearchPage([hit(4)], more: true, encrypted: true);
    chat.api.pages[4] = SearchPage([hit(3), hit(2)]);
    unawaited(showMessageSearch(context, state, chat));
    await _frames(tester);
    await tester.tap(find.text('Links'));
    await _frames(tester);
    await tester.tap(find.text('Show older results'));
    await _frames(tester);
    for (final seq in [4, 3, 2, 1]) {
      expect(find.text('https://example.org/$seq'), findsOneWidget);
    }
    expect(find.text('Show older results'), findsNothing);
  });

  testWidgets('a mouse click on a result opens it', (tester) async {
    final (state, context) = await _app(tester);
    unawaited(showMessageSearch(context, state, null));
    await _frames(tester);
    await tester.enterText(find.byType(TextField), 'appear');
    await _frames(tester);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: tester.getCenter(find.text('Appearance').last));
    await _frames(tester);
    expect(tester.binding.hasScheduledFrame, isFalse, reason: 'a resting mouse shouldn\'t keep redrawing');
    await mouse.down(tester.getCenter(find.text('Appearance').last));
    await _frames(tester, 3);
    await mouse.up();
    await _frames(tester);
    expect(find.byType(AppearanceSettings), findsOneWidget);
    await mouse.removePointer();
  });

  testWidgets('Enter opens the top hit', (tester) async {
    final (state, context) = await _app(tester);
    var closed = false;
    unawaited(showMessageSearch(context, state, null).whenComplete(() => closed = true));
    await _frames(tester);
    await tester.enterText(find.byType(TextField), 'appea');
    await _frames(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await _frames(tester);
    expect(closed, isTrue, reason: 'Enter closes the search');
    expect(find.byType(AppearanceSettings), findsOneWidget);
    // The search is closed but still fading out (its closing animation is longer than these frames since the
    // smoother slide-in): its text box is gone once that's over.
    await _frames(tester);
    expect(find.byType(TextField), findsNothing);
  });
}
