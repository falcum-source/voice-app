// The search (Ctrl+F): picking a result with a real mouse click (button down, a few frames, button up) and with
// Enter opens it. A click once did nothing: every redraw made the rows anew, so the click lost its row.
import 'dart:async';

import 'package:destinova/api.dart';
import 'package:destinova/chat.dart';
import 'package:destinova/main.dart';
import 'package:destinova/ui/chat_view.dart';
import 'package:destinova/ui/emoji_picker.dart' show Glass;
import 'package:destinova/state.dart';
import 'package:destinova/ui/message_search.dart';
import 'package:destinova/ui/settings_screen.dart';
import 'package:destinova/ui/theme.dart';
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

void main() {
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

  testWidgets('two thumbs open search without live blur on Android', (tester) async {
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
    Navigator.pop(context);
    await _frames(tester, 7);
    expect(find.byType(TextField), findsNothing);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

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
