// Which messages are built again when something in or around the chat changes: only those it's about.
import 'dart:convert';

import 'package:destinova/api.dart';
import 'package:destinova/chat.dart';
import 'package:destinova/l10n/generated/app_localizations.dart';
import 'package:destinova/live.dart';
import 'package:destinova/main.dart';
import 'package:destinova/pictures.dart';
import 'package:destinova/state.dart';
import 'package:destinova/ui/chat_preview.dart';
import 'package:destinova/ui/chat_view.dart';
import 'package:destinova/ui/crosshair_card.dart';
import 'package:destinova/ui/emoji_picker.dart';
import 'package:destinova/ui/font_choices.dart';
import 'package:destinova/ui/row_parts.dart';
import 'package:destinova/ui/theme.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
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
  Future<(Uint8List?, String?, bool)?> avatarStill(String username, {String? version}) async => (null, null, false);
  late ChannelPage next;
  late ChannelPage Function(int before) older;
  @override
  Future<ChannelPage> messages(String channelId, {int? before, String? mark}) async =>
      before == null ? next : older(before);
  @override
  Future<void> markRead(String channelId, int seq) async {}
  @override
  Future<void> setTyping(String channelId, bool typing) async {}

  /// What you change is refused by the server.
  bool refuses = false;
  Future<void> _change() async {
    await Future<void>.delayed(const Duration(milliseconds: 100));
    if (refuses) throw ApiException(500, 'No');
  }

  @override
  Future<void> react(String messageId, String emoji) => _change();
  @override
  Future<void> editMessage(String messageId, String text, {required String channelId}) => _change();
  @override
  Future<void> pin(String messageId, bool pinned) => _change();
  @override
  Future<void> deleteMessage(String messageId, {bool forEveryone = true}) => _change();
  Poll? voted;
  @override
  Future<Poll?> votePoll(String messageId, List<int> options) => _change().then((_) => voted);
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
  List<Map<String, dynamic>> reads = [];
  int read = 0;
  int members = 6;
  int _mark = 0;

  /// The server's answer, with its newest 50 messages (from before [before]).
  ChannelPage page([int? before]) {
    final all = rows.values.where((m) => before == null || (m['seq'] as int) < before).toList()
      ..sort((a, b) => (a['seq'] as int) - (b['seq'] as int));
    // Through JSON, as over the network: nothing in it is the same object as last time.
    return ChannelPage.fromJson(jsonDecode(jsonEncode({
      'channel': {'kind': chat.kind, 'name': 'Room'},
      'messages': all.length > 50 ? all.sublist(all.length - 50) : all,
      'more': all.length > 50,
      'mark': '${_mark++}',
      'readSeq': read,
      'reads': reads,
      'members': members,
    })) as Map<String, dynamic>);
  }

  Future<void> refresh() async {
    api
      ..next = page()
      ..older = page;
    await live.refresh();
  }

  /// Changes message [i] on the server, and the next answer brings it.
  Future<void> change(int i, Map<String, dynamic> to) async {
    rows[i] = {...rows[i]!, ...to};
    await refresh();
    await tester.pump();
  }

  /// A message from someone else comes in.
  Future<void> arrive() async {
    final i = rows.keys.reduce((a, b) => a > b ? a : b) + 1;
    rows[i] = _json(i, {'userId': 'u1', 'username': 'user1#0002', 'mine': false});
    await refresh();
    await tester.pump();
  }

  ChatMessage message(int i) => chat.messages.firstWhere((m) => m.id == 'm$i');

  /// What message [i] shows.
  Finder shows(int i, Pattern words) =>
      find.descendant(of: _row(i), matching: find.textContaining(words, findRichText: true));

  /// Something you do to a message, as the app does it: shown at once, then the server's answer.
  Future<void> doing(Future<void> Function() change, void Function() shown, {bool refused = false}) async {
    api.refuses = refused;
    Object? error;
    final done = change().catchError((Object e) => error = e);
    await tester.pump();
    shown();
    await tester.pump(const Duration(milliseconds: 100));
    await done;
    await tester.pump();
    expect(error, refused ? isA<ApiException>() : isNull);
  }

  /// Everything drawn of each message on screen: its words, boxes and see-through parts, where they are in it and how
  /// they look.
  Map<String, List<String>> get _drawn => {
    for (final m in chat.messages)
      if (_row(m.seq).evaluate().firstOrNull case final row?) m.id: _drawnOf(row.renderObject! as RenderBox),
  };

  List<String> _drawnOf(RenderBox row) {
    final drawn = ['${row.size}'];
    void visit(RenderObject o) {
      if (o is RenderBox && o.hasSize) {
        final look = switch (o) {
          RenderParagraph(:final text) => text.toStringDeep(),
          RenderDecoratedBox(:final decoration) => '$decoration',
          RenderOpacity(:final opacity) => 'opacity $opacity',
          _ => null,
        };
        if (look != null) {
          final at = o.localToGlobal(Offset.zero, ancestor: row);
          drawn.add('$at ${o.size} $look'.replaceAll(RegExp('#[0-9a-f]{5}'), ''));
        }
      }
      o.visitChildren(visit);
    }

    row.visitChildren(visit);
    return drawn;
  }

  final _opened = ValueNotifier(0);

  /// The messages on screen look the same as in the chat opened again now, with every one of them built from nothing.
  /// The new view stays, so what changes next is seen there.
  Future<void> expectUpToDate() async {
    await tester.pump(const Duration(seconds: 1));
    final before = _drawn;
    _opened.value++;
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    final now = _drawn;
    // Opened again above older messages, it may be a few pixels off: one at the edge can be missing.
    final both = before.keys.where(now.containsKey).toList();
    expect(both.length, greaterThan(before.length - 3));
    expect(both.length, greaterThan(5));
    for (final id in both) {
      expect(before[id], now[id], reason: id);
    }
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

  ScrollPosition get scroll => tester.widget<ListView>(find.byType(ListView)).controller!.position;

  /// Scrolls to [pixels] above the newest message. By hand first: until then the chat goes back to where it was left.
  Future<void> scrollTo(double pixels) async {
    await tester.drag(find.byType(ListView), const Offset(0, 40));
    scroll.jumpTo(pixels);
    await tester.pump();
    await tester.pump();
    expect(scroll.pixels, pixels);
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
  String kind = 'server',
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
    final chat = ChannelChat(api, 'room', channelName: 'Room', myId: 'me', myName: 'me#0001', kind: kind, live: live);
    addTearDown(chat.dispose);
    final room = _Room(tester, api, state, live, chat)..read = read ?? messages;
    for (var i = 1; i <= messages; i++) {
      room.rows[i] = _json(i, more[i] ?? const {});
    }
    await room.refresh();
    final view = ValueListenableBuilder(
      valueListenable: room._opened,
      builder: (context, opened, _) => ChatView(state, chat, showHeader: false, showCall: false, key: ValueKey(opened)),
    );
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

const _poll = <String, dynamic>{
  'text': 'Poll: Ranked tonight?',
  'poll': {
    'question': 'Ranked tonight?',
    'voters': 3,
    'options': [
      {'text': 'Yes', 'votes': 2, 'mine': false},
      {'text': 'No', 'votes': 1, 'mine': false},
    ],
  },
};

/// A Critical Ops crosshair's code.
const _crosshair = 'EWi4W2vKQ9JOq5k6Q6ane3xOoD7IwrkQ9STCCTtgLbpJxFF8T9aHm5ES2cQ5tDSb2mwxLtV5HkBZ1KMRRgJ8N4HdkvXlRO39LhCTo';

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

  for (final platform in [TargetPlatform.android, TargetPlatform.windows]) {
    _roomTest('a message coming in builds itself and the one above it, no other', platform: platform,
        (tester, room) async {
      final before = room.message(30);
      // Above it is one by the same person, whose picture moves down to the new one.
      expect(await room.rebuilt(room.arrive), {'m40': 1});
      expect(_row(41), findsOneWidget);
      expect(room.message(30), same(before));
      expect(await room.rebuilt(room.arrive), {'m41': 1});
      await room.expectUpToDate();
      expect(await room.rebuilt(room.arrive), {'m42': 1});
      await room.expectUpToDate();
    });
  }

  _roomTest('what others do to a message shows on it, and builds no other', platform: TargetPlatform.windows,
      size: const Size(700, 900), more: {39: _poll}, (tester, room) async {
    Future<void> change(int i, Map<String, dynamic> to, Finder shows) async {
      expect(shows, findsNothing);
      expect(await room.rebuilt(() => room.change(i, to)), {'m$i': 1});
      expect(shows, findsOneWidget);
      await room.expectUpToDate();
    }

    await change(38, {
      'reactions': [
        {'emoji': '👍', 'users': ['user1#0002', 'user2#0002'], 'mine': false},
      ],
    }, room.shows(38, '2'));
    await change(37, {'text': 'changed', 'editedAt': DateTime.now().millisecondsSinceEpoch}, room.shows(37, 'changed'));
    await change(36, {'pinned': true}, room.shows(36, 'Pinned'));
    await change(35, {
      'replyTo': {'id': 'm34', 'seq': 34, 'username': 'user2#0002', 'text': 'quoted'},
    }, room.shows(35, 'quoted'));
    await change(39, {
      'poll': {
        ..._poll['poll']! as Map<String, dynamic>,
        'voters': 5,
        'options': [
          {'text': 'Yes', 'votes': 4, 'mine': false},
          {'text': 'No', 'votes': 1, 'mine': false},
        ],
      },
    }, room.shows(39, '5 votes'));
    room.rows.remove(37);
    await room.refresh();
    await tester.pump();
    expect(_row(37), findsNothing);
    await room.expectUpToDate();
  });

  _roomTest('what you do to a message shows at once, and goes back when the server refuses it',
      platform: TargetPlatform.windows, size: const Size(700, 900), more: {39: _poll}, (tester, room) async {
    final (chat, message) = (room.chat, room.message);
    // The answers before this one leave every message as it is.
    await room.arrive();
    await room.arrive();
    for (final refused in [true, false]) {
      final after = refused ? findsNothing : findsOneWidget;
      await room.doing(() => chat.react(message(38), '🎉'), refused: refused, () {
        expect(room.shows(38, '🎉'), findsOneWidget);
      });
      expect(room.shows(38, '🎉'), after);
      await room.expectUpToDate();
      await room.doing(() => chat.edit(message(37), 'my words'), refused: refused, () {
        expect(room.shows(37, 'my words'), findsOneWidget);
      });
      expect(room.shows(37, 'my words'), after);
      await room.expectUpToDate();
      await room.doing(() => chat.setPinned(message(36), true), refused: refused, () {
        expect(room.shows(36, 'Pinned'), findsOneWidget);
      });
      expect(room.shows(36, 'Pinned'), after);
      await room.expectUpToDate();
      room.api.voted = Poll(question: 'Ranked tonight?', voters: 4, options: [
        PollOption(text: 'Yes', votes: 3, mine: true),
        PollOption(text: 'No', votes: 1, mine: false),
      ]);
      await room.doing(() => chat.votePoll(message(39), 0), refused: refused, () {
        expect(room.shows(39, '4 votes'), findsOneWidget);
      });
      expect(room.shows(39, '4 votes'), after);
      await room.expectUpToDate();
      if (refused) await room.arrive(); // brings the server's own version
      await room.expectUpToDate();
    }
    expect(room.shows(38, '🎉'), findsOneWidget);
    await room.doing(() => chat.delete(message(35), forEveryone: true), () {});
    expect(_row(35), findsNothing);
    await room.expectUpToDate();
  });

  _roomTest('your pick in a poll stays while its vote is on the way and messages come in',
      platform: TargetPlatform.windows, size: const Size(700, 900), more: {39: _poll}, (tester, room) async {
    room.api.refuses = true;
    Object? error;
    final vote = room.chat.votePoll(room.message(39), 1).catchError((Object e) => error = e);
    await room.arrive();
    await room.arrive();
    expect(room.shows(39, '4 votes'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 100));
    await vote;
    await tester.pump();
    expect(error, isA<ApiException>());
    expect(room.shows(39, '3 votes'), findsOneWidget);
    await room.expectUpToDate();
    await room.arrive();
    expect(room.shows(39, '3 votes'), findsOneWidget);
    await room.expectUpToDate();
  });

  _roomTest('names, roles, emojis, channels and settings which changed show with the next message',
      platform: TargetPlatform.windows, size: const Size(700, 900), more: {
        38: {'text': 'see #lounge @team :wave:'},
        37: {'text': _crosshair},
      }, (tester, room) async {
    final (state, me) = (room.state, room.state.user!);
    final channel = TextChannel('room', 'Room');
    Group group({String? nickname, Role? role, List<TextChannel> channels = const [], List<CustomEmoji> emojis = const []}) =>
        Group(
          id: 'group', name: 'Group', isOwner: false, inviteCode: '', rooms: [],
          roles: [?role],
          channels: [channel, ...channels],
          emojis: emojis,
          members: [User('u1', 'user1#0002', nickname: nickname, roleIds: [?role?.id]), User('u2', 'user2#0002'), me],
        );
    Color? colour(int i, String name) => tester.widget<Text>(find.descendant(of: _row(i), matching: find.text(name))).style?.color;
    Future<void> next(VoidCallback change) async {
      change();
      await room.arrive();
      await room.expectUpToDate();
    }

    await next(() => state.group = group());
    expect(colour(39, 'user1'), Colors.white);
    await next(() => state.group = group(role: Role('r', 'team', 0xFF0000)));
    expect(colour(39, 'user1'), const Color(0xFFFF0000));
    await next(() => state.group = group(nickname: 'Nick'));
    expect(colour(39, 'Nick'), Colors.white);
    await next(() => state.group = group(nickname: 'Nick', channels: [TextChannel('c', 'lounge')]));
    await next(() => state.group = group(nickname: 'Nick', emojis: [CustomEmoji('12345678', 'wave')]));
    await next(() => state.group = group());
    addTearDown(() => learnNames({'username': 'user1#0002'}));
    await next(() => learnNames({'username': 'user1#0002', 'displayName': 'Anna'}));
    expect(colour(39, 'Anna'), Colors.white);
    final font = nameFontById('pacifico')!;
    await tester.runAsync(() => loadNameFont(font));
    await tester.pump();
    await next(() => learnNames({'username': 'user1#0002', 'displayName': 'Anna', 'nameFont': font.id}));
    expect(tester.widget<Text>(find.descendant(of: _row(39), matching: find.text('Anna'))).style?.fontFamily, font.family);
    expect(find.byType(CrosshairCard), findsNothing);
    await next(() => state.setCopsEnabled(true));
    expect(find.byType(CrosshairCard), findsOneWidget);
    await next(() => state.user = User('me', 'me#0001', status: 'dnd'));
  });

  _roomTest('someone who joined a group chat is tagged with the next message', platform: TargetPlatform.android,
      kind: 'group', more: {40: {'text': 'hi @newbie'}}, (tester, room) async {
    DmChat dm(List<User> members) => DmChat(
      id: 'dm', isGroup: true, title: 'Us', name: 'Us', ownerId: 'me', isOwner: true, members: members,
      channelId: 'room', unread: 0,
    );
    room.state.dms = [dm([User('u1', 'user1#0002')])];
    await room.arrive();
    await room.expectUpToDate();
    room.state.dms = [dm([User('u1', 'user1#0002'), User('n', 'newbie#0003')])];
    await room.arrive();
    await room.expectUpToDate();
  });

  _roomTest('Seen by follows a message which stays as it is', platform: TargetPlatform.android, (tester, room) async {
    // Yours, with three newer ones by someone else.
    expect(room.shows(38, 'Sent'), findsOneWidget);
    room.reads = [
      {'userId': 'u1', 'username': 'user1#0002', 'seq': 41, 'at': 1767225600000},
    ];
    await room.arrive();
    expect(room.shows(38, 'Seen by user1'), findsOneWidget);
    await room.expectUpToDate();
    room.members = 2;
    await room.arrive();
    expect(room.shows(38, 'Read'), findsOneWidget);
    await room.expectUpToDate();
    // From another of your devices: it moves there.
    room.rows[43] = _json(43, {'userId': 'me', 'username': 'me#0001', 'mine': true});
    await room.refresh();
    await tester.pump();
    expect(room.shows(38, 'Read'), findsNothing);
    expect(room.shows(43, 'Sent'), findsOneWidget);
    await room.expectUpToDate();
  });

  _roomTest('highlighting messages builds only the ones it changes', platform: TargetPlatform.windows,
      size: const Size(700, 900), (tester, room) async {
    // The band behind a highlighted message: how round it is at its top and bottom.
    (double, double)? band(int i) {
      final box = tester.widget<RowBand>(
        find.descendant(of: find.byKey(ValueKey('m$i')), matching: find.byType(RowBand)).first,
      ).decoration;
      final corners = box.borderRadius! as BorderRadius;
      return box.color!.a == 0 ? null : (corners.topLeft.y, corners.bottomLeft.y);
    }

    Offset beside(int i) => Offset(650, tester.getCenter(_row(i)).dy);
    final mouse = await tester.startGesture(beside(36), kind: PointerDeviceKind.mouse);
    await mouse.moveTo(beside(36) + const Offset(-60, 0));
    await tester.pump();
    expect([for (var i = 35; i <= 38; i++) band(i)], [null, (12, 12), null, null]);
    final built = await room.rebuilt(() async {
      await mouse.moveTo(beside(37));
      await tester.pump();
    });
    expect([for (var i = 35; i <= 38; i++) band(i)], [null, (12, 0), (0, 12), null]);
    expect(built, {'m36': 1, 'm37': 1, 'm38': 1}, reason: 'the band may go on into the one below');
    await mouse.up();
    await tester.pump(const Duration(milliseconds: 200));
    await room.arrive();
    expect([for (var i = 35; i <= 38; i++) band(i)], [null, (12, 0), (0, 12), null]);
    await tester.tapAt(beside(36));
    await tester.pump(const Duration(milliseconds: 200));
    expect([for (var i = 35; i <= 38; i++) band(i)], [null, null, (12, 12), null]);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect([for (var i = 35; i <= 38; i++) band(i)], [null, null, null, null]);
    await room.expectUpToDate();
  });

  _roomTest('the mouse passing over messages builds none of them again', platform: TargetPlatform.windows,
      size: const Size(700, 900), (tester, room) async {
    Finder inside(int i, bool Function(Widget w) test) =>
        find.descendant(of: find.byKey(ValueKey('m$i')), matching: find.byWidgetPredicate(test, skipOffstage: false));
    // How visible the time beside the message is, and whether its GIFs move.
    double time(int i) {
      final beside = inside(i, (w) => w is RowTime);
      expect(tester.widget<RowTime>(beside).time, matches(r'^\d+:\d\d'));
      final shown = tester.renderObject(beside).debugNeedsPaint ? null : paintsNothing.matches(beside, {});
      return switch (shown) { true => 0, false => 1, null => .5 };
    }
    bool moving(int i) => tester.widget<GifsPlay>(inside(i, (w) => w is GifsPlay)).playing;
    List<int> over(bool Function(int i) what) => [for (var i = 34; i <= 40; i++) if (what(i)) i];
    void expectOver(int? i) {
      expect(over((i) => time(i) == 1), [?i]);
      expect(over((i) => time(i) != 1 && time(i) != 0), isEmpty);
      expect(over(moving), [?i]);
    }

    Offset beside(int i) => Offset(600, tester.getCenter(_row(i)).dy);
    final reply = find.byTooltip('Reply');
    expectOver(null);
    expect(reply, findsNothing);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    final built = await room.rebuilt(() async {
      for (final i in [40, 39, 38, 37, 36, 37]) {
        await mouse.moveTo(beside(i));
        await tester.pump(const Duration(milliseconds: 16));
        expectOver(i);
        // The one it left still had its moment to reach the tools: only the newest shows them.
        expect(reply, findsOneWidget);
      }
      await tester.pump(const Duration(milliseconds: 300));
      expectOver(37);
      // Up onto the tools: they and the time stay.
      await mouse.moveTo(tester.getCenter(reply));
      await tester.pump(const Duration(milliseconds: 300));
      expect(reply, findsOneWidget);
      await mouse.moveTo(Offset.zero);
      await tester.pump(const Duration(milliseconds: 60));
      expect(reply, findsOneWidget);
      await tester.pump(const Duration(milliseconds: 80));
      await tester.pump();
      expectOver(null);
      expect(reply, findsNothing);
    });
    expect(built, isEmpty);

    // Held: the lifted copy shows its own, so the tools and the time go, and come back after.
    await mouse.moveTo(beside(37));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tapAt(tester.getCenter(room.shows(37, 'message 37')), buttons: kSecondaryButton, kind: PointerDeviceKind.mouse);
    await tester.pump(const Duration(milliseconds: 600));
    expect(time(37), 0);
    expect(reply, findsNothing);
    await mouse.removePointer();
  });

  final around = ValueNotifier<(Locale, double)>((const Locale('en'), 1));
  _roomTest('messages follow the language, the text size and the colours', platform: TargetPlatform.android,
      more: {39: {'storyId': 'gone'}, 38: {'storyId': 'gone', 'mine': true}},
      around: (chat) => ValueListenableBuilder(
        valueListenable: around,
        builder: (context, to, child) => Localizations.override(
          context: context,
          locale: to.$1,
          delegates: AppLocalizations.localizationsDelegates,
          child: Builder(
            builder: (context) => MediaQuery(
              data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(to.$2)),
              child: child!,
            ),
          ),
        ),
        child: chat,
      ), (tester, room) async {
    addTearDown(() => Appearance.instance.setAccent(defaultAccent));
    await room.arrive();
    expect(find.text('You replied to their story'), findsOneWidget);
    around.value = (const Locale('nl'), 1);
    await tester.pump();
    expect(find.text('Je reageerde op hun story'), findsOneWidget);
    await room.expectUpToDate();
    final height = tester.getSize(_row(39)).height;
    around.value = (const Locale('nl'), 1.5);
    await tester.pump();
    expect(tester.getSize(_row(39)).height, greaterThan(height + 5));
    await room.expectUpToDate();
    // The app marks every element after a change in Settings → Appearance (_Restyle in main.dart).
    Appearance.instance.setAccent(const Color(0xFFFF0000));
    void again(Element e) {
      e.markNeedsBuild();
      e.visitChildren(again);
    }

    tester.binding.rootElement!.visitChildren(again);
    await tester.pump();
    await room.expectUpToDate();
  });

  _roomTest('a message built again with the same words isn’t laid out again', platform: TargetPlatform.windows,
      size: const Size(700, 900), more: {
        39: {'text': '@user1 in #general: `code`, ||hidden|| ||open|| and https://example.org'},
      }, (tester, room) async {
    room.state.group = Group(
      id: 'group',
      name: 'Group',
      isOwner: false,
      inviteCode: '',
      rooms: [],
      channels: [TextChannel('c', 'general')],
      members: [User('u1', 'user1#0002'), room.state.user!],
    );
    await room.arrive();
    final words = find.descendant(
      of: _row(39),
      matching: find.byWidgetPredicate((w) => w is RichText && w.text.toPlainText().contains('hidden')),
    );
    TextSpan part(String text) {
      late TextSpan found;
      tester.widget<RichText>(words).text.visitChildren((span) {
        if (span is! TextSpan || span.text != text) return true;
        found = span;
        return false;
      });
      return found;
    }

    (part('open').recognizer! as TapGestureRecognizer).onTap!();
    await tester.pump();
    expect(part('open').recognizer, isNull);
    for (final marked in ['@user1', '#general', 'code', 'hidden']) {
      expect(part(marked).style!.backgroundColor, isNotNull, reason: marked);
    }
    final before = tester.widget<RichText>(words).text;
    void again(Element e) {
      e.markNeedsBuild();
      e.visitChildren(again);
    }

    final row = tester.element(_row(39));
    again(row);
    tester.binding.buildOwner!.buildScope(row);
    final after = tester.widget<RichText>(words).text;
    expect(after, isNot(same(before)));
    expect(before.compareTo(after), RenderComparison.identical);
    expect(tester.renderObject<RenderParagraph>(words).debugNeedsLayout, isFalse);
    await tester.pump();
  });

  _roomTest('older messages and ones off screen are up to date when scrolled to', platform: TargetPlatform.android,
      messages: 120, (tester, room) async {
    expect(room.chat.messages.length, 50);
    await room.chat.loadOlder();
    await tester.pump();
    expect(room.chat.messages.length, 100);
    await room.scrollTo(800);
    await room.arrive();
    await room.change(119, {'text': 'changed below'});
    await room.expectUpToDate();
    await room.scrollTo(0);
    expect(room.shows(119, 'changed below'), findsOneWidget);
    await room.expectUpToDate();
    // One from before the newest page only changes here.
    await room.scrollTo(room.scroll.maxScrollExtent - 1200);
    final seen = room.chat.messages.firstWhere((m) => _row(m.seq).evaluate().isNotEmpty).seq + 3;
    expect(seen, lessThan(70));
    await room.doing(() => room.chat.edit(room.message(seen), 'changed above'), () {
      expect(room.shows(seen, 'changed above'), findsOneWidget);
    });
    await room.arrive();
    expect(room.shows(seen, 'changed above'), findsOneWidget);
    await room.expectUpToDate();
  });
}
