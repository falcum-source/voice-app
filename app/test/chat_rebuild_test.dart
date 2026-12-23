// Which messages are built again when something in or around the chat changes: only those it's about.
import 'dart:convert';

import 'package:destinova/api.dart';
import 'package:destinova/chat.dart';
import 'package:destinova/live.dart';
import 'package:destinova/main.dart';
import 'package:destinova/pictures.dart';
import 'package:destinova/state.dart';
import 'package:destinova/ui/chat_preview.dart';
import 'package:destinova/ui/chat_view.dart';
import 'package:destinova/ui/emoji_picker.dart';
import 'package:destinova/ui/theme.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Live extends LiveWatch {
  _Live(super.api);
  late Future<String?> Function() refresh;
  @override
  void follow(String key, Future<String?> Function() refresh) => this.refresh = refresh;
}

class _Api extends Api {
  _Api() : super('https://test.invalid');
  @override
  Future<(Uint8List?, String?)?> avatar(String username, {String? version}) async => (null, null);
  late ChannelPage next;
  @override
  Future<ChannelPage> messages(String channelId, {int? before, String? mark}) async => next;
  @override
  Future<void> markRead(String channelId, int seq) async {}
  @override
  Future<void> setTyping(String channelId, bool typing) async {}
}

/// Message [i] as the server sends it: three in a row by the same person.
Map<String, dynamic> _json(int i, [Map<String, dynamic> more = const {}]) {
  final who = (i ~/ 3) % 3;
  return {
    'id': 'm$i',
    'seq': i,
    'userId': who == 0 ? 'me' : 'u$who',
    'username': who == 0 ? 'me#0001' : 'user$who#0002',
    'mine': who == 0,
    'text': 'message $i',
    'at': 1767225600000 + 30000 * i,
    ...more,
  };
}

class _Room {
  _Room(this.tester, this.api, this.state, this.live, this.chat);
  final WidgetTester tester;
  final _Api api;
  final AppState state;
  final _Live live;
  final ChannelChat chat;

  /// The messages the server has.
  final rows = <int, Map<String, dynamic>>{};
  int read = 0;
  int _mark = 0;

  /// The server's answer, with its newest 50 messages.
  Future<void> refresh() async {
    final newest = rows.values.toList()..sort((a, b) => (a['seq'] as int) - (b['seq'] as int));
    final page = newest.length > 50 ? newest.sublist(newest.length - 50) : newest;
    // Through JSON, as over the network: nothing in it is the same object as last time.
    api.next = ChannelPage.fromJson(jsonDecode(jsonEncode({
      'channel': {'kind': 'server', 'name': 'Room'},
      'messages': page,
      'more': newest.length > 50,
      'mark': '${_mark++}',
      'readSeq': read,
      'reads': <Object>[],
      'members': 6,
    })) as Map<String, dynamic>);
    await live.refresh();
  }

  /// The messages built again (their ids, how many times each) by [change]; ones which only now come into view aren't
  /// counted.
  Future<Map<String, int>> rebuilt(Future<void> Function() change) async {
    final counts = <String, int>{};
    bool isRow(Widget w) => w.runtimeType.toString() == '_MessageRow';
    final shown = find.byWidgetPredicate(isRow, skipOffstage: false).evaluate().toSet();
    debugOnRebuildDirtyWidget = (e, _) {
      if (!isRow(e.widget) || shown.add(e)) return;
      final id = (e.widget.key! as ValueKey<String>).value;
      counts[id] = (counts[id] ?? 0) + 1;
    };
    try {
      await change();
    } finally {
      debugOnRebuildDirtyWidget = null;
    }
    return counts;
  }

  Future<void> keyboard(double from, double to) async {
    for (var i = 0; i <= 10; i++) {
      tester.view.viewInsets = FakeViewPadding(bottom: from + (to - from) * i / 10);
      await tester.pump(const Duration(milliseconds: 16));
    }
  }
}

void _roomTest(
  String name,
  Future<void> Function(WidgetTester tester, _Room room) body, {
  required TargetPlatform platform,
  Size size = const Size(400, 850),
  int messages = 40,
  int? read,
  Map<int, Map<String, dynamic>> more = const {},
  Widget Function(Widget chat)? around,
}) {
  testWidgets(name, (tester) async {
    for (final name in ['FlutterWebRTC.Method', 'FlutterWebRTC.Event', 'destinova/audioRoutes', 'destinova/desktop']) {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        MethodChannel(name),
        (call) async => call.method == 'getSources' ? <String, Object>{'sources': <Object>[]} : null,
      );
    }
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final api = _Api();
    final state = AppState(await SharedPreferences.getInstance(), api)..user = User('me', 'me#0001');
    state.group = Group(
      id: 'group',
      name: 'Group',
      isOwner: false,
      inviteCode: '',
      rooms: [],
      roles: [],
      members: [User('u1', 'user1#0002'), User('u2', 'user2#0002'), state.user!],
    );
    final live = _Live(api);
    final chat = ChannelChat(api, 'room', channelName: 'Room', myId: 'me', myName: 'me#0001', live: live);
    addTearDown(chat.dispose);
    final room = _Room(tester, api, state, live, chat)..read = read ?? messages;
    for (var i = 1; i <= messages; i++) {
      room.rows[i] = _json(i, more[i] ?? const {});
    }
    await room.refresh();
    final view = ChatView(state, chat, showHeader: false, showCall: false);
    await tester.pumpWidget(
      AppScope(
        state: state,
        child: MaterialApp(theme: buildTheme(), home: Scaffold(body: around?.call(view) ?? view)),
      ),
    );
    await tester.pump(const Duration(seconds: 1));
    try {
      await body(tester, room);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 4));
    }
  }, variant: TargetPlatformVariant.only(platform));
}

Finder _row(int i) => find.byKey(ValueKey('row:m$i'));

void main() {
  _roomTest('the keyboard sliding up and down builds no message and no message box again',
      platform: TargetPlatform.android, (tester, room) async {
    final shown = find.byWidgetPredicate((w) => w.runtimeType.toString() == '_MessageRow').evaluate().length;
    expect(shown, greaterThan(5));
    final box = tester.widget(find.byType(TextField));
    final bottom = tester.getBottomLeft(_row(40)).dy;
    final built = await room.rebuilt(() => room.keyboard(0, 300));
    expect(built, isEmpty);
    expect(tester.widget(find.byType(TextField)), same(box));
    expect(tester.getBottomLeft(_row(40)).dy, closeTo(bottom - 300, 1), reason: 'the chat still moves up with it');
    expect(await room.rebuilt(() => room.keyboard(300, 0)), isEmpty);
    expect(tester.getBottomLeft(_row(40)).dy, closeTo(bottom, 1));

    // Very little room (landscape): the message box may grow to fewer lines.
    int? lines() => tester.widget<TextField>(find.byType(TextField)).maxLines;
    expect(lines(), 6);
    tester.view.viewInsets = const FakeViewPadding(bottom: 700);
    await tester.pump();
    expect(lines(), lessThan(6));
  });

  _roomTest('a message arriving while the keyboard slides shows at once', platform: TargetPlatform.android,
      (tester, room) async {
    await room.keyboard(0, 150);
    room.rows[41] = _json(41);
    await room.refresh();
    tester.view.viewInsets = const FakeViewPadding(bottom: 180);
    await tester.pump(const Duration(milliseconds: 16));
    expect(_row(41), findsOneWidget);
    await room.keyboard(180, 300);
    expect(_row(41), findsOneWidget);
  });

  _roomTest('the New messages bar goes once the keyboard makes room for its line', platform: TargetPlatform.android,
      read: 29, (tester, room) async {
    final bar = find.textContaining('new messages since');
    // Under the keyboard from the start: open the chat again with it up.
    expect(bar, findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    tester.view.viewInsets = const FakeViewPadding(bottom: 450);
    final view = ChatView(room.state, room.chat, showHeader: false, showCall: false);
    await tester.pumpWidget(
      AppScope(state: room.state, child: MaterialApp(theme: buildTheme(), home: Scaffold(body: view))),
    );
    await tester.pump(const Duration(seconds: 1));
    expect(bar, findsOneWidget);
    await room.keyboard(450, 0);
    await tester.pump(const Duration(milliseconds: 16));
    expect(find.text('New messages'), findsOneWidget);
    expect(bar, findsNothing);
  });

  final width = ValueNotifier<double>(0);
  _roomTest('messages with a picture follow the width of the chat, the others stay as they are',
      platform: TargetPlatform.windows,
      size: const Size(700, 900),
      more: {
        38: {
          'text': '',
          'picture': {'id': 'wide', 'width': 800, 'height': 450},
        },
      },
      around: (chat) => ValueListenableBuilder(
        valueListenable: width,
        builder: (context, w, child) => Row(children: [Expanded(child: child!), SizedBox(width: w)]),
        child: chat,
      ),
      (tester, room) async {
    addTearDown(Pictures.instance.forget);
    Pictures.instance.put('wide', base64Decode('R0lGODlhAQABAIAAAAAAAP///ywAAAAAAQABAAACAUwAOw=='));
    await tester.pump();
    final preview = find.byType(PreviewBytes);
    final built = await room.rebuilt(() async {
      for (final w in [100.0, 200.0, 300.0]) {
        width.value = w;
        await tester.pump(const Duration(milliseconds: 16));
        expect(tester.getSize(preview).width, closeTo(((700 - w) * .7).clamp(0, 400), .01));
      }
    });
    expect(built, {'m38': 3});
  });

  _roomTest('a message which arrived eases in once, not again when scrolled away and back',
      platform: TargetPlatform.windows, size: const Size(700, 600), (tester, room) async {
    room.rows[41] = _json(41, {'userId': 'u1', 'username': 'user1#0002', 'mine': false});
    await room.refresh();
    await tester.pump();
    final easing = find.descendant(of: _row(41), matching: find.byType(MotionIn));
    expect(easing, findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    final list = tester.widget<ListView>(find.byType(ListView)).controller!;
    list.jumpTo(1500);
    await tester.pump();
    expect(_row(41), findsNothing);
    list.jumpTo(0);
    await tester.pump();
    expect(_row(41), findsOneWidget);
    expect(easing, findsNothing);
  });

  _roomTest('dragging the picker taller or smaller builds no message and no emoji again', platform: TargetPlatform.android,
      size: const Size(390, 844), (tester, room) async {
    await tester.tap(find.bySemanticsLabel('Pictures, files, emojis and GIFs'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Emoji'));
    await tester.pumpAndSettle();
    final handle = find.bySemanticsLabel('Expand picker');
    final emojis = tester.widget(find.byType(EmojiPanel));
    final compact = tester.getSize(find.byType(EmojiPanel)).height;
    final finger = await tester.startGesture(tester.getCenter(handle));
    await finger.moveBy(const Offset(0, -30));
    await tester.pump();
    final from = tester.getCenter(handle).dy;
    final built = await room.rebuilt(() async {
      for (var i = 0; i < 10; i++) {
        await finger.moveBy(const Offset(0, -8));
        await tester.pump(const Duration(milliseconds: 16));
      }
    });
    expect(tester.getCenter(handle).dy, closeTo(from - 80, .01), reason: 'it follows the finger at once');
    expect(tester.getSize(find.byType(EmojiPanel)).height, greaterThan(compact + 70));
    expect(tester.widget(find.byType(EmojiPanel)), same(emojis));
    expect(built, isEmpty);
    await finger.moveBy(const Offset(0, -400));
    await finger.up();
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('Collapse picker'), findsOneWidget);
    expect(tester.getSize(find.byType(EmojiPanel)).height, greaterThan(compact + 100));
  });
}
