// What moves in an open chat, screen refresh by screen refresh: the keyboard and the emoji panel trading places, a
// message coming in, your place higher up in it, reaction badges and the bar over a message.
import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:destinova/api.dart';
import 'package:destinova/chat.dart';
import 'package:destinova/live.dart';
import 'package:destinova/main.dart';
import 'package:destinova/state.dart';
import 'package:destinova/ui/chat_view.dart';
import 'package:destinova/ui/emoji_picker.dart';
import 'package:destinova/ui/keyboard_panel.dart';
import 'package:destinova/ui/row_parts.dart';
import 'package:destinova/ui/theme.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart' show debugPrintLayouts;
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
  late ChannelPage next;
  late ChannelPage Function(int before) older;
  @override
  Future<(Uint8List?, String?, bool)?> avatarStill(String username, {String? version}) async => (null, null, false);

  /// How often older messages were asked for, and how long their answer takes.
  int asked = 0;
  Duration wait = Duration.zero;
  @override
  Future<ChannelPage> messages(String channelId, {int? before, String? mark}) async {
    if (before == null) return next;
    asked++;
    if (wait > Duration.zero) await Future<void>.delayed(wait);
    return older(before);
  }

  @override
  Future<void> markRead(String channelId, int seq) async {}
  @override
  Future<LinkPreview?> linkPreview(String url) => Completer<LinkPreview?>().future;
  @override
  Future<ChatMessage> sendMessage(
    String channelId,
    String text, {
    String? replyTo,
    String? pictureId,
    List<String> morePictureIds = const [],
    bool forwarded = false,
    bool replyPing = true,
    String? storyId,
    String? fallback,
    String? sendTag,
  }) => Completer<ChatMessage>().future;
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

Finder _row(int i) => find.byKey(ValueKey('row:m$i'));

class _Room {
  _Room(this.tester, this.api, this.live, this.chat);
  final WidgetTester tester;
  final _Api api;
  final _Live live;
  final ChannelChat chat;

  /// The messages the server has, and who is typing.
  final rows = <int, Map<String, dynamic>>{};
  List<String> typing = [];

  /// The last message you read before you opened the chat.
  int read = 1 << 30;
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
      'reads': <Object>[],
      'typing': typing,
      'members': 6,
    })) as Map<String, dynamic>);
  }

  Future<void> refresh() async {
    api
      ..next = page()
      ..older = page;
    await live.refresh();
  }

  /// The server has another message from someone else, and tells the app.
  Future<void> arrive(String text, {String who = 'u1', Map<String, dynamic> more = const {}}) async {
    final i = rows.keys.reduce(math.max) + 1;
    rows[i] = _json(i, {'userId': who, 'username': 'user${who.substring(1)}#0002', 'mine': false, 'text': text, ...more});
    await refresh();
  }

  Future<void> change(int i, Map<String, dynamic> to) async {
    rows[i] = {...rows[i]!, ...to};
    await refresh();
  }

  Future<void> type(List<String> names) async {
    typing = names;
    await refresh();
  }

  ScrollPosition get scroll => tester.widget<ListView>(find.byType(ListView)).controller!.position;

  /// Scrolls to [pixels] above the newest message, by hand first, as you would.
  Future<void> scrollTo(double pixels) async {
    await tester.drag(find.byType(ListView), const Offset(0, 40), kind: PointerDeviceKind.touch);
    scroll.jumpTo(pixels);
    await tester.pump();
    await tester.pump(_second);
  }

  /// A message in the middle of the chat now.
  int get shown => rows.keys.firstWhere((i) {
    final row = _row(i);
    return row.evaluate().isNotEmpty && tester.getTopLeft(row).dy > 250;
  });

  double top(int i) => tester.getTopLeft(_row(i)).dy;

  /// The next [frames] frames, 120 in a second, with what [measure] says after each.
  Future<List<double>> frames(int frames, double Function() measure) async => [
    for (var i = 0; i < frames; i++)
      await tester.pump(const Duration(microseconds: 8333)).then((_) => measure()),
  ];

  /// How often widgets of [type] are built again while [change] runs.
  Future<int> built(Type type, Future<void> Function() change) async {
    var count = 0;
    debugOnRebuildDirtyWidget = (e, _) {
      if (e.widget.runtimeType == type) count++;
    };
    try {
      await change();
    } finally {
      debugOnRebuildDirtyWidget = null;
    }
    return count;
  }
}

var _rooms = 0;

void _roomTest(
  String name,
  Future<void> Function(WidgetTester tester, _Room room) body, {
  required TargetPlatform platform,
  Size size = const Size(390, 844),
  int messages = 40,
  Map<int, Map<String, dynamic>> more = const {},
  Widget Function(Widget chat)? around,
  bool still = false,
  int? read,
}) {
  testWidgets(name, (tester) async {
    for (final name in ['FlutterWebRTC.Method', 'FlutterWebRTC.Event', 'destinova/audioRoutes', 'destinova/desktop']) {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        MethodChannel(name),
        (call) async => call.method == 'getSources' ? <String, Object>{'sources': <Object>[]} : null,
      );
    }
    PanelSlot.keyboardComes = true;
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    if (still) tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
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
    final chat = ChannelChat(
      api,
      'room${_rooms++}', // of its own: the app remembers where each chat was left
      channelName: 'Room',
      myId: 'me',
      myName: 'me#0001',
      kind: 'server',
      live: live,
    );
    addTearDown(chat.dispose);
    final room = _Room(tester, api, live, chat);
    if (read != null) room.read = read;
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

/// A phone's keyboard. It answers the app some frames later, as the real one does, and then moves by its own clock.
class _Keyboard {
  _Keyboard._(this.tester, this.height, this.safe, this.wait, this.hz);

  /// [tester]'s phone, with its safe area, and the keyboard away.
  static Future<_Keyboard> on(
    WidgetTester tester, {
    double height = 336,
    double safe = 34,
    int wait = 4,
    int hz = 120,
  }) async {
    tester.view.viewPadding = FakeViewPadding(bottom: safe);
    final keyboard = _Keyboard._(tester, height, safe, wait, hz).._tell();
    await tester.pump();
    return keyboard;
  }
  final WidgetTester tester;
  double height;
  final double safe;
  final int wait;
  final int hz;

  /// One with real keys is used: this one stays away.
  bool away = false;
  double at = 0;
  double _from = 0;
  bool _up = false;
  int _since = 1 << 20;

  Duration get frame => Duration(microseconds: 1000000 ~/ hz);

  void _tell() {
    final padding = math.max(0.0, safe - at);
    if (tester.view.padding.bottom != padding) tester.view.padding = FakeViewPadding(bottom: padding);
    if (tester.view.viewInsets.bottom != at) tester.view.viewInsets = FakeViewPadding(bottom: at);
  }

  Future<void> next() async {
    final up = !away && tester.testTextInput.isVisible;
    if (up != _up) {
      _up = up;
      _since = 0;
      _from = at;
    }
    final part = ((++_since - wait) * frame.inMicroseconds / 250000).clamp(0, 1).toDouble();
    at = _from + ((up ? height : 0) - _from) * const Cubic(.38, .7, .125, 1).transform(part);
    _tell();
    await tester.pump(frame);
  }

  /// The next [length], with what [measure] says after every frame.
  Future<List<double>> run(Duration length, double Function() measure) async => [
    for (var i = 0; i < length.inMicroseconds / frame.inMicroseconds; i++)
      await next().then((_) => measure()),
  ];
}

const _second = Duration(seconds: 1);
final _box = find.byType(TextField).first;
final _openPanel = find.byIcon(Icons.sentiment_satisfied_alt_outlined);
final _backToKeyboard = find.byIcon(Icons.keyboard_outlined);
final _emoji = find.byType(EmojiPanel);

/// None of [tops] is further than the way from the first to the last of them, and none turns back.
void _expectStraight(List<double> tops, {double slack = 1}) {
  final down = tops.last >= tops.first;
  for (var i = 1; i < tops.length; i++) {
    final step = down ? tops[i] - tops[i - 1] : tops[i - 1] - tops[i];
    expect(step, greaterThan(-slack), reason: 'frame $i of $tops');
  }
  expect(tops.reduce(math.min), greaterThan(math.min(tops.first, tops.last) - slack), reason: '$tops');
  expect(tops.reduce(math.max), lessThan(math.max(tops.first, tops.last) + slack), reason: '$tops');
}

/// [tops], at 120 a second, get there in 180 ms or so: no frame goes more than a seventh of the way.
void _expectGradual(List<double> tops) {
  final way = (tops.last - tops.first).abs();
  for (var i = 1; i < tops.length; i++) {
    expect((tops[i] - tops[i - 1]).abs(), lessThan(way / 7), reason: 'frame $i of $tops');
  }
}

void main() {
  group('the keyboard and the emoji panel trade places', () {
    double top(WidgetTester tester) => tester.getTopLeft(_box).dy;

    for (final (platform, height, safe, gap) in [
      // The bar keeps 40% of an iPhone's safe area under it, and all of Android's.
      (TargetPlatform.iOS, 336.0, 34.0, 13.6),
      (TargetPlatform.android, 300.0, 24.0, 24.0),
    ]) {
      for (final wait in [2, 4, 7, 10]) {
        _roomTest('the message box stands still, ${platform.name}, $wait frames later', platform: platform, (
          tester,
          room,
        ) async {
          final keyboard = await _Keyboard.on(tester, height: height, safe: safe, wait: wait, hz: wait.isEven ? 120 : 60);
          await tester.tap(_box);
          await keyboard.run(_second, () => 0);
          final start = top(tester), row = tester.getBottomLeft(_row(40)).dy;

          await tester.tap(_openPanel);
          late List<double> tops;
          final built = await room.built(EmojiPanel, () async {
            tops = [start, ...await keyboard.run(_second, () => top(tester))];
          });
          expect(keyboard.at, 0);
          expect(tops.last, closeTo(start - gap, .2));
          _expectStraight(tops);
          // Room for the bar's edge is made right away, not once the keyboard has gone.
          expect(tops[keyboard.hz ~/ 5], closeTo(start - gap, .5));
          expect(tester.getBottomLeft(_row(40)).dy, closeTo(row - gap, .2));
          expect(built, lessThanOrEqualTo(2));
          expect(tester.getSize(_emoji).height, greaterThan(150));

          await tester.tap(_backToKeyboard);
          final back = [top(tester), ...await keyboard.run(_second, () => top(tester))];
          expect(keyboard.at, height);
          expect(back.last, closeTo(start, .2));
          _expectStraight(back);
          expect(_emoji, findsNothing);
        });
      }
    }

    _roomTest('tapping the message box brings the keyboard back the same way', platform: TargetPlatform.iOS, (
      tester,
      room,
    ) async {
      final keyboard = await _Keyboard.on(tester);
      await tester.tap(_box);
      await keyboard.run(_second, () => 0);
      await tester.tap(_openPanel);
      await keyboard.run(_second, () => 0);
      await tester.tap(_box);
      _expectStraight([top(tester), ...await keyboard.run(_second, () => top(tester))]);
      expect(_emoji, findsNothing);
    });

    _roomTest('a second tap before the keyboard has gone changes nothing', platform: TargetPlatform.iOS, (
      tester,
      room,
    ) async {
      final keyboard = await _Keyboard.on(tester);
      await tester.tap(_box);
      await keyboard.run(_second, () => 0);
      for (final frames in [1, 3, 9, 20]) {
        final start = top(tester);
        await tester.tap(_openPanel);
        final tops = [start];
        for (var i = 0; i < frames; i++) {
          await keyboard.next();
          tops.add(top(tester));
        }
        await tester.tap(_backToKeyboard);
        tops.addAll(await keyboard.run(_second, () => top(tester)));
        expect(tops.reduce(math.min), greaterThan(start - 14.6), reason: '$tops');
        expect(tops.reduce(math.max), lessThan(start + 1), reason: '$tops');
        expect(tops.last, closeTo(start, .2));
        expect(_emoji, findsNothing);
      }
    });

    _roomTest('without a keyboard the panel opens and closes by itself', platform: TargetPlatform.android, (
      tester,
      room,
    ) async {
      final keyboard = await _Keyboard.on(tester, height: 300, safe: 24)..away = true;
      final start = top(tester);
      await tester.tap(_openPanel);
      final open = [start, ...await keyboard.run(_second, () => top(tester))];
      _expectStraight(open);
      expect(open.last, closeTo(start - 300, .2));
      // It begins right away and is there after 180 ms.
      expect(open[8], lessThan(start - 8));
      expect(open[25], closeTo(start - 300, 1));

      // A keyboard that never comes: the panel waits for it once, and knows better the next time.
      await tester.tap(_backToKeyboard);
      final first = [top(tester), ...await keyboard.run(_second, () => top(tester))];
      _expectStraight(first);
      _expectGradual(first);
      expect(first.last, closeTo(start, .2));
      expect(_emoji, findsNothing);
      await tester.tap(_openPanel);
      await keyboard.run(_second, () => 0);
      await tester.tap(_backToKeyboard);
      final second = [top(tester), ...await keyboard.run(_second, () => top(tester))];
      _expectStraight(second);
      _expectGradual(second);
      expect(second[25], closeTo(start, 1));

      // The keyboard is there again.
      keyboard.away = false;
      await tester.tap(_openPanel);
      await keyboard.run(_second, () => 0);
      await tester.tap(_box);
      await keyboard.run(_second, () => 0);
      expect(keyboard.at, 300);
      expect(top(tester), closeTo(start - 300 + 24, .2));
    });

    _roomTest('a smaller keyboard than the last one ends under the box', platform: TargetPlatform.iOS, (
      tester,
      room,
    ) async {
      final keyboard = await _Keyboard.on(tester);
      final low = top(tester);
      await tester.tap(_box);
      await keyboard.run(_second, () => 0);
      await tester.tap(_openPanel);
      await keyboard.run(_second, () => 0);
      keyboard.height = 290;
      await tester.tap(_backToKeyboard);
      final tops = [top(tester), ...await keyboard.run(_second, () => top(tester))];
      _expectStraight(tops);
      _expectGradual(tops);
      expect(tops.last, closeTo(low + 13.6 - 290, .2));
      expect(_emoji, findsNothing);
      // And the panel is as tall as this one from now on.
      await tester.tap(_openPanel);
      final open = [top(tester), ...await keyboard.run(_second, () => top(tester))];
      _expectStraight(open);
      expect(open.last, closeTo(low - 290, .2));
    });

    _roomTest('searching in the panel, and back to the message', platform: TargetPlatform.iOS, (tester, room) async {
      final keyboard = await _Keyboard.on(tester);
      final low = top(tester);
      await tester.tap(_box);
      await keyboard.run(_second, () => 0);
      await tester.tap(_openPanel);
      await keyboard.run(_second, () => 0);
      await tester.tap(find.descendant(of: _emoji, matching: find.byType(TextField)));
      await keyboard.run(_second, () => 0);
      expect(keyboard.at, 336);
      // The panel stands on the keyboard, shorter than before.
      expect(top(tester), closeTo(low + 13.6 - 336 - 230, .2));
      expect(tester.getRect(_emoji).bottom, closeTo(844 - 336, .2));
      // Putting the keyboard away gives the panel its height back.
      FocusManager.instance.primaryFocus!.unfocus();
      await keyboard.run(_second, () => 0);
      expect(top(tester), closeTo(low - 336, .2));
      expect(tester.getRect(_emoji).bottom, closeTo(844 - 13.6, .2));
      await tester.tap(find.descendant(of: _emoji, matching: find.byType(TextField)));
      await keyboard.run(_second, () => 0);
      await tester.tap(_box);
      final tops = [top(tester), ...await keyboard.run(_second, () => top(tester))];
      _expectStraight(tops);
      _expectGradual(tops);
      expect(tops.last, closeTo(low + 13.6 - 336, .2));
      expect(_emoji, findsNothing);
    });

    _roomTest('Back closes the panel, then leaves the chat', platform: TargetPlatform.android, (tester, room) async {
      final keyboard = await _Keyboard.on(tester, height: 300, safe: 24);
      final start = top(tester);
      await tester.tap(_openPanel);
      await keyboard.run(_second, () => 0);
      expect(await tester.binding.handlePopRoute(), isTrue);
      final tops = [top(tester), ...await keyboard.run(_second, () => top(tester))];
      _expectStraight(tops);
      _expectGradual(tops);
      expect(tops.last, closeTo(start, .2));
      expect(_emoji, findsNothing);
      expect(await tester.binding.handlePopRoute(), isFalse);
    });

    _roomTest('a chat that does not stand on the keyboard keeps the whole panel', platform: TargetPlatform.android, (
      tester,
      room,
    ) async {
      final keyboard = await _Keyboard.on(tester, height: 300, safe: 24);
      await tester.tap(_box);
      await keyboard.run(_second, () => 0);
      await tester.tap(_openPanel);
      await keyboard.run(const Duration(milliseconds: 200), () => 0);
      expect(tester.takeException(), isNull);
      await keyboard.run(_second, () => 0);
      expect(_emoji, findsOneWidget);
      expect(tester.getRect(_emoji).bottom, lessThanOrEqualTo(500));
      expect(tester.getRect(_emoji).height, greaterThan(100));
    }, size: const Size(390, 900), around: (chat) => Align(
      alignment: Alignment.topCenter,
      child: SizedBox(height: 500, child: chat),
    ));

    _roomTest('on a phone lying down', platform: TargetPlatform.iOS, size: const Size(844, 390), (tester, room) async {
      final keyboard = await _Keyboard.on(tester, height: 200, safe: 21);
      await tester.tap(_box);
      await keyboard.run(_second, () => 0);
      await tester.tap(_openPanel);
      final built = await room.built(EmojiPanel, () async {
        _expectStraight([top(tester), ...await keyboard.run(_second, () => top(tester))]);
      });
      expect(built, lessThanOrEqualTo(2));
      await tester.tap(_backToKeyboard);
      _expectStraight([top(tester), ...await keyboard.run(_second, () => top(tester))]);
      // Searching in it there: the keyboard leaves less room than the panel would have, and it never takes more.
      await tester.tap(_openPanel);
      await keyboard.run(_second, () => 0);
      await tester.tap(find.descendant(of: _emoji, matching: find.byType(TextField)));
      _expectStraight([top(tester), ...await keyboard.run(_second, () => top(tester))]);
      tester.takeException(); // as before, its search box and tabs alone are taller than that for a moment
    });

    _roomTest('turned with the panel open, it does not wait for the keyboard it had', platform: TargetPlatform.iOS, (
      tester,
      room,
    ) async {
      final keyboard = await _Keyboard.on(tester);
      await tester.tap(_box);
      await keyboard.run(_second, () => 0);
      await tester.tap(_openPanel);
      await keyboard.run(_second, () => 0);
      tester.view.physicalSize = const Size(844, 390);
      keyboard.height = 200;
      await keyboard.run(_second, () => 0);
      await tester.tap(_box);
      _expectStraight([top(tester), ...await keyboard.run(_second, () => top(tester))]);
      expect(keyboard.at, 200);
    });

    _roomTest('with less motion it changes at once', platform: TargetPlatform.android, still: true, (
      tester,
      room,
    ) async {
      final keyboard = await _Keyboard.on(tester, height: 300, safe: 24)..away = true;
      final start = top(tester);
      await tester.tap(_openPanel);
      await keyboard.next();
      expect(top(tester), closeTo(start - 300, .2));
      expect(await tester.binding.handlePopRoute(), isTrue);
      await keyboard.next();
      expect(top(tester), closeTo(start, .2));
    });
  });

  group('reading higher up, the messages stay where they are', () {
    /// [i] doesn't move in any frame while [change] happens, and [after] it.
    Future<void> stays(_Room room, int i, Future<void> Function() change, {int after = 60}) async {
      final at = room.top(i);
      await change();
      for (final top in await room.frames(after, () => room.top(i))) {
        expect(top, closeTo(at, .5));
      }
    }

    for (final platform in [TargetPlatform.iOS, TargetPlatform.android, TargetPlatform.windows]) {
      for (final up in [60.0, 100.0, 300.0, 900.0]) {
        _roomTest('${up.round()} up, ${platform.name}', platform: platform, messages: 60, (tester, room) async {
          await room.scrollTo(up);
          final i = room.shown;
          await stays(room, i, () => room.arrive('hello'));
          await stays(room, i, () => room.arrive('a line\nanother\nand another\nand one\nthe last', who: 'u2'));
          await stays(room, i, () => room.type(['user1#0002']));
          await stays(room, i, () {
            room.typing = [];
            return room.arrive('what was typed');
          });
          await stays(room, i, () => room.type(['user2#0002', 'user1#0002']));
          await stays(room, i, () => room.type([]));
          // What's below is changed, taken away.
          await stays(room, i, () => room.change(62, {'text': 'short', 'editedAt': 1767225600000 + 3000000}));
          await stays(room, i, () => room.change(61, {'text': 'now\nthis\nis\nlonger', 'editedAt': 1767225600000 + 3000000}));
          await stays(room, i, () => room.change(63, {'text': '', 'deleted': true}));
          await stays(room, i, () => room.change(60, {'reactions': [{'emoji': '👍', 'users': ['user1#0002']}]}));
        });
      }

      _roomTest('at the bottom it follows the newest, ${platform.name}', platform: platform, (tester, room) async {
        for (final up in [0.0, 50.0]) {
          await room.scrollTo(up);
          await room.arrive('hello');
          await tester.pump(_second);
          expect(room.scroll.pixels, up);
        }
        await room.type(['user1#0002']);
        await tester.pump(_second);
        expect(room.scroll.pixels, 50);
      });

      _roomTest('under a finger, ${platform.name}', platform: platform, messages: 60, (tester, room) async {
        await room.scrollTo(300);
        final i = room.shown;
        final finger = await tester.startGesture(tester.getCenter(find.byType(ListView)));
        await finger.moveBy(const Offset(0, 40));
        await tester.pump();
        final at = room.top(i);
        await stays(room, i, () => room.arrive('hello'), after: 10);
        await finger.moveBy(const Offset(0, 30));
        await tester.pump();
        expect(room.top(i), closeTo(at + 30, .5));
        await room.arrive('and\nmore', who: 'u2');
        await finger.moveBy(const Offset(0, -12));
        await tester.pump();
        expect(room.top(i), closeTo(at + 18, .5));
        await finger.up();
        await tester.pump(_second);
      });

      _roomTest('a glide goes on, ${platform.name}', platform: platform, messages: 60, (tester, room) async {
        /// The glide's way in every frame, seen on the messages themselves.
        Future<List<double>> glide({required double by, required bool arriving}) async {
          await room.scrollTo(1200);
          await tester.fling(find.byType(ListView), Offset(0, by), 1500);
          final steps = <double>[];
          for (var f = 0; f < 60; f++) {
            if (arriving && f % 15 == 5) await room.arrive(f.isEven ? 'one' : 'one\nand two', who: f.isEven ? 'u1' : 'u2');
            final before = {
              for (final i in room.rows.keys)
                if (_row(i).evaluate().isNotEmpty) i: room.top(i),
            };
            await tester.pump(const Duration(microseconds: 8333));
            final i = before.keys.firstWhere((i) => before[i]! > 100 && before[i]! < 600 && _row(i).evaluate().isNotEmpty);
            steps.add(room.top(i) - before[i]!);
          }
          await tester.pumpAndSettle();
          return steps;
        }

        for (final by in [100.0, -100.0]) {
          final alone = await glide(by: by, arriving: false);
          final steps = await glide(by: by, arriving: true);
          expect(alone.first.abs(), greaterThan(3));
          for (final (f, step) in steps.indexed) {
            expect(step, closeTo(alone[f], 1), reason: 'frame $f of $steps, alone $alone');
          }
        }
      });
    }

    _roomTest('older messages coming in at the top', platform: TargetPlatform.android, messages: 120, (
      tester,
      room,
    ) async {
      final max = room.scroll.maxScrollExtent;
      await room.scrollTo(max - 300);
      expect(room.chat.messages.length, greaterThan(50));
      final i = room.shown;
      await stays(room, i, () => room.arrive('hello'));
      await stays(room, i, () => room.chat.loadOlder());
      expect(room.chat.messages.length, greaterThan(100));
    });

    _roomTest('the button to the newest message', platform: TargetPlatform.android, messages: 60, (tester, room) async {
      final button = find.byTooltip('Newest messages');
      await room.scrollTo(390);
      expect(button, findsNothing);
      // Further from the newest one now, without having scrolled.
      await room.arrive('hello');
      await room.frames(60, () => 0);
      expect(button, findsOneWidget);
      await tester.tap(button);
      await room.frames(8, () => 0);
      expect(room.scroll.pixels, inExclusiveRange(10, 400));
      await room.arrive('one more on the way');
      await room.frames(60, () => 0);
      expect(room.scroll.pixels, 0);
      expect(room.top(62), greaterThan(300));
      await tester.pump(_second);
      expect(button, findsNothing);
    });

    _roomTest('the button to the newest message, from far up', platform: TargetPlatform.android, messages: 160, (
      tester,
      room,
    ) async {
      await room.scrollTo(0);
      await room.chat.loadOlder();
      await room.chat.loadOlder();
      await tester.pump();
      await room.scrollTo(5000);
      for (final who in ['u1', 'u2', 'u1']) {
        await room.arrive('a line\nanother\nand another\nand one\nthe last', who: who);
        await tester.pump();
      }
      await room.frames(60, () => 0);
      var built = 0;
      debugOnRebuildDirtyWidget = (e, _) {
        if (e.widget.key case ValueKey(:final String value) when value.startsWith('row:')) built++;
      };
      try {
        await tester.tap(find.byTooltip('Newest messages'));
        await room.frames(2, () => 0);
      } finally {
        debugOnRebuildDirtyWidget = null;
      }
      // Right down to the end, building what's on screen there and not everything on the way.
      expect(room.scroll.pixels, 0);
      expect(tester.getBottomLeft(find.byType(ListView)).dy - tester.getBottomLeft(_row(163)).dy, inInclusiveRange(0, 10));
      expect(built, lessThan(40));
      expect(tester.takeException(), isNull);
      // And up again.
      await room.scrollTo(300);
      final i = room.shown;
      await stays(room, i, () => room.arrive('hello'));
    });

    _roomTest('the line above the new messages goes', platform: TargetPlatform.windows, messages: 60, read: 57, (
      tester,
      room,
    ) async {
      expect(find.text('New messages'), findsOneWidget);
      // The line is under what's on screen.
      await room.scrollTo(260);
      final i = room.shown;
      await stays(room, i, () => tester.enterText(find.byType(TextField), 'a'));
      expect(find.text('New messages', skipOffstage: false), findsNothing);
    });

    _roomTest('the line above the new messages goes, on screen', platform: TargetPlatform.windows, messages: 60, read: 50, (
      tester,
      room,
    ) async {
      await room.scrollTo(200);
      expect(find.text('New messages'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'a');
      await tester.pump(_second);
      expect(find.text('New messages'), findsNothing);
      final i = room.shown;
      await stays(room, i, () => room.arrive('hello'));
    });

    _roomTest('one message taller than the screen', platform: TargetPlatform.android, messages: 60, more: {
      58: {'text': List.filled(140, 'line').join('\n')},
    }, (tester, room) async {
      await room.scrollTo(700);
      // Its last lines, the middle of it, and close to its start, where the message above it is built already.
      for (final above in [1700.0, 1000.0, 100.0]) {
        room.scroll.jumpTo(room.scroll.pixels - room.top(58) - above);
        await tester.pump(_second);
        expect(room.top(58), closeTo(-above, .5));
        expect(tester.getBottomLeft(_row(58)).dy, greaterThan(tester.getBottomLeft(find.byType(ListView)).dy));
        await stays(room, 58, () => room.arrive('hello'));
        await stays(room, 58, () => room.arrive('hello\nagain', who: 'u2'));
      }
    });

    _roomTest('the oldest message gets shorter while it is on screen', platform: TargetPlatform.android, messages: 30, more: {
      1: {'text': 'a\nb\nc\nd\ne\nf\ng\nh\ni\nj'},
    }, (tester, room) async {
      final scroll = room.scroll;
      while (scroll.pixels < scroll.maxScrollExtent) {
        await room.scrollTo(scroll.maxScrollExtent);
      }
      final end = scroll.pixels;
      final layouts = <String>[];
      final print = debugPrint;
      debugPrintLayouts = true;
      debugPrint = (line, {wrapWidth}) {
        if (line!.contains('RenderSliverPadding')) layouts.add(line);
      };
      try {
        await room.change(1, {'text': 'a', 'editedAt': 1767225600000 + 3000000});
        await tester.pump();
      } finally {
        debugPrintLayouts = false;
        debugPrint = print;
      }
      // The list ends there: that counts, not where the messages were. (Ten layouts in a row are an error.)
      expect(scroll.pixels, lessThan(end - 100));
      expect(scroll.pixels, scroll.maxScrollExtent);
      expect(layouts.length, lessThan(4));
    });

    for (final (count, up) in [(3, 400.0), (40, 400.0), (40, 100.0), (45, 1200.0)]) {
      final open = ValueNotifier(true);
      _roomTest('opened again, the chat is where it was left: $count came in, $up up', platform: TargetPlatform.android,
          messages: 80, around: (chat) => ValueListenableBuilder(
        valueListenable: open,
        builder: (context, on, _) => on ? chat : const SizedBox.shrink(),
      ), (tester, room) async {
        await room.scrollTo(up);
        final i = room.shown;
        final at = room.top(i);
        for (var k = 0; k < count; k++) {
          await room.arrive(k % 5 == 0 ? 'a line\nanother\nand one\nthe last' : 'hello', who: k % 6 < 3 ? 'u1' : 'u2');
          await tester.pump();
        }
        await tester.pump(_second);
        expect(room.top(i), closeTo(at, .5));
        open.value = false;
        await tester.pump(_second);
        open.value = true;
        await room.frames(20, () => 0);
        expect(room.top(i), closeTo(at, 1));
      });
    }

    _roomTest('more messages at once than there are on screen', platform: TargetPlatform.android, messages: 60, (
      tester,
      room,
    ) async {
      await room.scrollTo(300);
      final i = room.shown;
      final at = room.top(i);
      var next = 61;
      for (final (count, text) in [(8, 'hello'), (18, 'a line\nanother\nand another\nand one\nthe last')]) {
        for (var n = 0; n < count; n++, next++) {
          room.rows[next] = _json(next, {'mine': false, 'userId': 'u1', 'username': 'user1#0002', 'text': text});
        }
        await room.refresh();
        expect((await room.frames(30, () => room.top(i))).every((top) => (top - at).abs() < .5), isTrue);
        expect(tester.takeException(), isNull);
      }
      await room.scrollTo(0);
      expect(_row(next - 1), findsOneWidget);
    });

    _roomTest('messages picked with the mouse', platform: TargetPlatform.windows, size: const Size(1000, 800), messages: 60, (
      tester,
      room,
    ) async {
      await room.scrollTo(300);
      final i = room.shown;
      Offset on(int i) => Offset(500, tester.getCenter(_row(i)).dy);
      final mouse = await tester.startGesture(on(i), kind: PointerDeviceKind.mouse);
      await mouse.moveTo(on(i + 1));
      await tester.pump();
      await mouse.moveTo(on(i + 2));
      await tester.pump();
      expect(find.textContaining('3 '), findsOneWidget);
      final at = on(i + 2);
      await room.arrive('hello\nagain');
      await tester.pump(_second);
      expect(on(i + 2).dy, closeTo(at.dy, .5));
      await mouse.moveBy(const Offset(1, 1));
      await tester.pump();
      expect(find.textContaining('3 '), findsOneWidget);
      await mouse.up();
      await tester.pump(_second);
    });

    _roomTest('a message looked for is brought to the middle, whatever comes in', platform: TargetPlatform.android, messages: 60, (
      tester,
      room,
    ) async {
      await room.scrollTo(100);
      unawaited(room.chat.focusOn('m14', 14));
      // It's looked for a screen at a time, then slid to.
      for (var f = 0; f < 3; f++) {
        await room.arrive('hello $f');
        await tester.pump(const Duration(microseconds: 8333));
        expect(_row(14), findsNothing);
      }
      await room.frames(90, () => 0);
      final middle = tester.getCenter(find.byType(ListView)).dy;
      expect(tester.getCenter(_row(14)).dy, closeTo(middle, 2));
      await stays(room, 14, () => room.arrive('hello again'));
      expect(tester.takeException(), isNull);
    });
  });

  group('a message coming in slides the ones above it up', () {
    // How far the biggest step of [tops] goes, and what they went in all.
    (double, double) moves(double from, List<double> tops) {
      var biggest = 0.0;
      var at = from;
      for (final top in tops) {
        biggest = math.max(biggest, (top - at).abs());
        at = top;
      }
      return (biggest, from - tops.last);
    }

    double under(WidgetTester tester, int i) =>
        tester.getBottomLeft(find.byType(ListView)).dy - tester.getBottomLeft(_row(i)).dy;

    for (final (platform, size) in [
      (TargetPlatform.iOS, const Size(390, 844)),
      (TargetPlatform.android, const Size(412, 915)),
      (TargetPlatform.windows, const Size(1200, 800)),
    ]) {
      for (final (what, text, who, more) in <(String, String, String, Map<String, dynamic>)>[
        ('one line in the run above it', 'hello', 'u1', {}),
        ('someone else', 'hello', 'u2', {}),
        ('five lines', 'a line\nanother\nand another\nand one\nthe last', 'u1', {}),
        ('after a while, with the time above it', 'hello', 'u1', {'at': 1767225600000 + 30000 * 40 + 7200000}),
        ('a picture', 'look', 'u1', {'picture': {'id': 'p', 'width': 800, 'height': 600}}),
      ]) {
        _roomTest('$what, ${platform.name}', platform: platform, size: size, (tester, room) async {
          final from = room.top(40);
          final gap = under(tester, 40);
          await room.arrive(text, who: who, more: more);
          await tester.pump();
          expect((room.top(40) - from).abs(), lessThan(1), reason: 'it only starts to move');
          final tops = <double>[];
          final message = find.byWidgetPredicate((w) => '${w.runtimeType}' == '_MessageRow').evaluate().first.widget;
          final rebuilt = await room.built(message.runtimeType, () async {
            tops.addAll(await room.frames(40, () => room.top(40)));
          });
          expect(rebuilt, 0);
          final (biggest, all) = moves(from, tops);
          final heading = find.byKey(const ValueKey('time:m41'));
          final came = tester.getSize(_row(41)).height +
              (heading.evaluate().isEmpty ? 0 : tester.getSize(heading).height);
          expect(all, closeTo(came, 3)); // the last of a run has 2 points under it
          expect(biggest, lessThan(came * .2));
          _expectStraight([from, ...tops]);
          expect(tops[18], isNot(tops.last));
          expect(tops[26], tops.last);
          expect(under(tester, 41), gap);
          expect(room.scroll.pixels, 0);
          expect(tester.takeException(), isNull);
        });
      }

      _roomTest('someone was typing it, ${platform.name}', platform: platform, size: size, (tester, room) async {
        for (var i = 0; i < 2; i++) {
          await room.type(['user1#0002']);
          await tester.pump();
          await tester.pump(_second);
          final from = room.top(40 + i);
          room.typing = [];
          await room.arrive('hello');
          // The row it was typed in is as tall as the message: nothing moves.
          expect((await room.frames(40, () => room.top(40 + i))).every((top) => (top - from).abs() < 2.1), isTrue);
          expect(find.textContaining('is typing'), findsNothing);
          expect(under(tester, 41 + i), under(tester, 41 + i).roundToDouble());
          expect(under(tester, 41 + i), lessThan(10));
        }
        // More lines than that row: only up.
        await room.type(['user1#0002']);
        await tester.pump();
        await tester.pump(_second);
        final from = room.top(42);
        room.typing = [];
        await room.arrive('a line\nanother\nand another\nand one\nthe last');
        await tester.pump();
        expect((room.top(42) - from).abs(), lessThan(1));
        _expectStraight([from, ...await room.frames(40, () => room.top(42))]);
      });
    }

    _roomTest('at sixty frames a second', platform: TargetPlatform.android, (tester, room) async {
      final from = room.top(40);
      await room.arrive('a line\nanother\nand another\nand one\nthe last');
      await tester.pump();
      final tops = <double>[from];
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(microseconds: 16667));
        tops.add(room.top(40));
      }
      final (biggest, all) = moves(from, tops);
      expect(biggest, lessThan(all * .25));
      _expectStraight(tops);
    });

    // Each of these is where it belongs in its first frame.
    Future<void> atOnce(WidgetTester tester, _Room room, int above, int last) async {
      await tester.pump();
      final at = room.top(above);
      expect(under(tester, last), lessThan(10));
      expect(await room.frames(40, () => room.top(above)), everyElement(at));
      expect(tester.takeException(), isNull);
    }

    _roomTest('several at once are there at once', platform: TargetPlatform.iOS, (tester, room) async {
      for (var n = 41; n <= 43; n++) {
        room.rows[n] = _json(n, {'mine': false, 'userId': 'u1', 'username': 'user1#0002'});
      }
      await room.refresh();
      await atOnce(tester, room, 40, 43);
    });

    _roomTest('of ten in a row, only the first slides', platform: TargetPlatform.iOS, (tester, room) async {
      await room.arrive('hello');
      await tester.pump();
      await room.frames(6, () => 0);
      expect(room.top(41), greaterThan(room.top(40)));
      for (var n = 42; n <= 50; n++) {
        await room.arrive('hello $n', who: n.isEven ? 'u1' : 'u2');
        await tester.pump();
        // The one that was still sliding in has its place now too.
        expect(under(tester, n), lessThan(10));
        final at = room.top(40);
        expect(await room.frames(12, () => room.top(40)), everyElement(at));
      }
      await tester.pump(_second);
      final from = room.top(50);
      await room.arrive('and later');
      await tester.pump();
      expect((room.top(50) - from).abs(), lessThan(1));
    });

    for (final (what, more) in <(String, Map<String, dynamic>)>[
      ('a link, whose card comes later', {'text': 'https://example.com/page'}),
      ('a GIF', {'text': 'https://media.tenor.com/abc/cat.gif'}),
      ('a picture of unknown size', {
        'text': '',
        'file': {'id': 'f', 'name': 'photo.png', 'type': 'image/png', 'size': 1000},
      }),
      ('a line about someone who joined', {'kind': 'join', 'text': ''}),
    ]) {
      _roomTest('$what is there at once', platform: TargetPlatform.iOS, (tester, room) async {
        await room.arrive('hello', more: more);
        await atOnce(tester, room, 40, 41);
      });
    }

    _roomTest('without animations it is there at once', platform: TargetPlatform.iOS, still: true, (tester, room) async {
      await room.arrive('hello');
      await atOnce(tester, room, 40, 41);
    });

    final hidden = ValueNotifier(true);
    _roomTest(
      'in a chat behind another page it is there at once',
      platform: TargetPlatform.iOS,
      around: (chat) => ValueListenableBuilder(
        valueListenable: hidden,
        builder: (context, on, child) => TickerMode(enabled: on, child: child!),
        child: chat,
      ),
      (tester, room) async {
        hidden.value = false;
        await room.arrive('hello');
        await atOnce(tester, room, 40, 41);
        hidden.value = true;
        await atOnce(tester, room, 40, 41);
        // One that is halfway as the chat goes away doesn't go on when it's back.
        await room.arrive('hello');
        await tester.pump();
        await room.frames(6, () => 0);
        hidden.value = false;
        await atOnce(tester, room, 41, 42);
      },
    );

    _roomTest('scrolling up while it slides in', platform: TargetPlatform.iOS, (tester, room) async {
      await tester.pump(_second);
      await room.scrollTo(0);
      final from = room.top(38);
      await room.arrive('a line\nanother\nand another\nand one\nthe last');
      await tester.pump();
      await room.frames(3, () => 0);
      final finger = await tester.startGesture(tester.getCenter(find.byType(ListView)));
      await finger.moveBy(const Offset(0, 30));
      await tester.pump(const Duration(microseconds: 8333));
      var at = room.top(38);
      for (var i = 0; i < 30; i++) {
        await finger.moveBy(const Offset(0, 6));
        await tester.pump(const Duration(microseconds: 8333));
        final next = room.top(38);
        // Never further up again than the message still pushes, and nothing but the finger once it's out of the way.
        expect(next - at, inInclusiveRange(-12, 6.1));
        at = next;
      }
      expect(at, greaterThan(from - 113));
      await finger.up();
      await tester.pump(_second);
      expect(tester.takeException(), isNull);
      await room.scrollTo(0);
      expect(under(tester, 41), lessThan(10));
    });

    _roomTest('it keeps what is in it once it is there', platform: TargetPlatform.iOS, (tester, room) async {
      await room.arrive('hello', more: {'at': 1767225600000 + 30000 * 40 + 7200000});
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      final sent = find.descendant(of: _row(41), matching: find.byType(RowTime)).evaluate().single;
      final time = find.descendant(of: find.byKey(const ValueKey('time:m41')), matching: find.byType(RichText));
      final above = time.evaluate().single;
      await tester.pump(_second);
      await room.arrive('hello', more: {'at': 1767225600000 + 30000 * 41 + 7200000});
      await tester.pump(_second);
      await room.change(41, {'reactions': [{'emoji': '👍', 'users': ['u2']}]});
      await tester.pump(_second);
      expect(sent.mounted, isTrue);
      expect(above.mounted, isTrue);
    });
  });

  group('reactions spring in when someone reacts, and are simply there otherwise', () {
    Map<String, dynamic> by(List<String> who, [String emoji = '👍']) => {
      'reactions': [{'emoji': emoji, 'users': who}],
    };
    final glyphs = find.byWidgetPredicate((w) => '${w.runtimeType}' == 'EmojiGlyph');
    Finder glyph(int i) => find.descendant(of: _row(i), matching: glyphs);
    double wide(WidgetTester tester, Finder one) => tester.getRect(one).width;
    final open = ValueNotifier(true);

    for (final platform in [TargetPlatform.iOS, TargetPlatform.android, TargetPlatform.windows]) {
      _roomTest(
        'opening and scrolling a chat, ${platform.name}',
        platform: platform,
        more: {for (var i = 1; i <= 40; i++) i: by(['u1'])},
        around: (chat) => ValueListenableBuilder(
          valueListenable: open,
          builder: (_, on, _) => on ? chat : const SizedBox.shrink(),
        ),
        (tester, room) async {
          final whole = wide(tester, glyph(40));
          expect(whole, greaterThan(5));
          open.value = false;
          await tester.pump();
          expect(glyphs, findsNothing);
          open.value = true;
          var seen = 0;
          for (var frame = 0; frame < 60; frame++) {
            await tester.pump(const Duration(microseconds: 8333));
            if (frame > 10) room.scroll.jumpTo(math.min(room.scroll.pixels + 60, room.scroll.maxScrollExtent));
            for (final one in glyphs.evaluate()) {
              seen++;
              expect((one.renderObject! as RenderBox).size.width, whole);
              expect(wide(tester, find.byElementPredicate((e) => e == one)), closeTo(whole, .01));
            }
          }
          expect(seen, greaterThan(300));
        },
      );
    }

    // From nothing, past its size, and back to it, in 360 ms.
    Future<void> springs(WidgetTester tester, _Room room, int i) async {
      await tester.pump();
      final wides = [wide(tester, glyph(i)), ...await room.frames(60, () => wide(tester, glyph(i)))];
      expect(wides.first, lessThan(.1));
      expect(wides.reduce(math.max), greaterThan(wides.last * 1.01));
      expect(wides[20], isNot(closeTo(wides.last, .0001)));
      expect(wides.sublist(45), everyElement(closeTo(wides.last, .0001)));
    }

    _roomTest('the first one, another one, and one after none', platform: TargetPlatform.iOS, (tester, room) async {
      await room.change(39, by(['u1']));
      await springs(tester, room, 39);
      await room.change(39, by(['u1', 'u2']));
      await springs(tester, room, 39);
      await room.change(39, by(['u1', 'u2'], '🎉'));
      await springs(tester, room, 39);
      // Something else about the chat changes: it stays as it is.
      final whole = wide(tester, glyph(39));
      await room.change(38, {'text': 'changed', 'editedAt': 1767225600000 + 30000 * 60});
      expect(await room.frames(30, () => wide(tester, glyph(39))), everyElement(whole));
      await room.change(39, {'reactions': <Object>[]});
      await tester.pump(_second);
      expect(glyph(39), findsNothing);
      await room.change(39, by(['u2']));
      await springs(tester, room, 39);
    });

    _roomTest('a message that is held', platform: TargetPlatform.iOS, more: {39: by(['u1'])}, (tester, room) async {
      final whole = wide(tester, glyph(39));
      await tester.longPress(find.text('message 39'));
      for (var i = 0; i < 40; i++) {
        await tester.pump(const Duration(microseconds: 8333));
        for (final one in glyphs.evaluate().where((e) => (e.renderObject! as RenderBox).size.width == whole)) {
          // The copy that is lifted out grows a little with its bubble.
          expect(wide(tester, find.byElementPredicate((e) => e == one)), greaterThan(whole * .94));
        }
      }
      expect(find.text('message 39'), findsNWidgets(2));
      await tester.tapAt(const Offset(5, 5));
      await tester.pump(_second);
    });

    _roomTest('without animations', platform: TargetPlatform.iOS, still: true, (tester, room) async {
      await room.change(39, by(['u1']));
      await tester.pump();
      final whole = wide(tester, glyph(39));
      expect(whole, greaterThan(5));
      await room.change(39, by(['u1', 'u2']));
      expect(await room.frames(30, () => wide(tester, glyph(39))), everyElement(whole));
    });
  });

  group('with a mouse, the actions over a message', () {
    const pc = Size(1100, 900);
    const away = Offset(1095, 895); // under the messages
    final reply = find.byIcon(Icons.undo_rounded);

    // The message the bar floats over: the one the pointer is on.
    int under(WidgetTester tester, _Room room, Offset at) =>
        room.rows.keys.firstWhere((i) => _row(i).evaluate().isNotEmpty && tester.getRect(_row(i)).contains(at));

    for (final platform in [TargetPlatform.windows, TargetPlatform.macOS]) {
      _roomTest('wait until the messages stand still, ${platform.name}', platform: platform, size: pc, messages: 50, (
        tester,
        room,
      ) async {
        const at = Offset(300, 420);
        final mouse = TestPointer(7, PointerDeviceKind.mouse);
        await tester.sendEventToBinding(mouse.addPointer(location: away));
        await tester.sendEventToBinding(mouse.hover(at));
        await tester.pump();
        expect(reply, findsOneWidget, reason: 'the mouse moved onto it');
        var bars = 0, over = 0;
        final passed = <int>{};
        for (var i = 0; i < 90; i++) {
          final before = room.scroll.pixels;
          await tester.sendEventToBinding(mouse.scroll(const Offset(0, -14)));
          await tester.pump(const Duration(microseconds: 6944));
          expect(room.scroll.pixels, before + 14);
          passed.add(under(tester, room, at));
          if (reply.evaluate().isEmpty) continue;
          bars++;
          if (passed.length > 2) over++;
        }
        expect(passed.length, greaterThan(15));
        expect(over, 0, reason: 'only the first message keeps its actions until it has passed');
        expect(bars, lessThan(10));
        // A quarter of a second after the last step there's one, over the message the pointer is on.
        await tester.pump(const Duration(milliseconds: 240));
        expect(reply, findsNothing);
        await tester.pump(const Duration(milliseconds: 10));
        await tester.pump(const Duration(milliseconds: 250));
        expect(reply, findsOneWidget);
        final row = tester.getRect(_row(under(tester, room, at)));
        expect((tester.getCenter(reply).dy - row.top).abs(), lessThan(30));

        // On to the next one by moving the mouse: at once, in one place.
        final next = Offset(300, row.bottom + 5);
        await tester.sendEventToBinding(mouse.hover(next));
        await tester.pump();
        expect(reply, findsOneWidget);
        await tester.pump(const Duration(milliseconds: 250));
        expect((tester.getCenter(reply).dy - row.bottom).abs(), lessThan(30));

        // Off the message, it stays for a moment, and long enough to move onto it.
        await tester.sendEventToBinding(mouse.hover(away));
        await tester.pump(const Duration(milliseconds: 100));
        expect(reply, findsOneWidget);
        await tester.sendEventToBinding(mouse.hover(tester.getCenter(reply)));
        await tester.pump(const Duration(milliseconds: 200));
        expect(reply, findsOneWidget);

        // The wheel over the actions scrolls the messages.
        final before = room.scroll.pixels;
        await tester.sendEventToBinding(mouse.scroll(const Offset(0, -20)));
        await tester.pump();
        expect(room.scroll.pixels, before + 20);
        await tester.sendEventToBinding(mouse.hover(away));
        await tester.pump(const Duration(milliseconds: 121));
        await tester.pump();
        expect(reply, findsNothing);
        expect(tester.takeException(), isNull);
      });
    }

    // Message [i] has its actions out.
    bool acting(WidgetTester tester, int i) {
      final portal = find.ancestor(of: find.descendant(of: _row(i), matching: find.byType(RowBand)), matching: find.byType(OverlayPortal));
      return _row(i).evaluate().isNotEmpty && tester.widget<OverlayPortal>(portal.first).controller.isShowing;
    }

    for (final micros in [8333, 16667]) {
      _roomTest('wait while a new message moves others under a still mouse, $micros', platform: TargetPlatform.windows, size: pc, messages: 50, (
        tester,
        room,
      ) async {
        const at = Offset(300, 420);
        final mouse = TestPointer(7, PointerDeviceKind.mouse);
        await tester.sendEventToBinding(mouse.addPointer(location: away));
        await tester.sendEventToBinding(mouse.hover(at));
        await tester.pump();
        expect(reply, findsOneWidget);
        // Slides in from below, and the ones above it go up by its height: the mouse doesn't move.
        await room.arrive(List.filled(14, 'a line').join('\n'));
        final passed = <int>[];
        final shown = <int>{};
        var still = 0;
        for (var last = double.nan; still < 3; still = room.top(45) == last ? still + 1 : 0) {
          last = room.top(45);
          await tester.pump(Duration(microseconds: micros));
          final over = under(tester, room, at);
          if (!passed.contains(over)) passed.add(over);
          // (The mouse is told where it is after each frame: the one that passed can have its actions for that frame.)
          shown.addAll([for (final i in room.rows.keys) if (acting(tester, i)) i]);
        }
        expect(passed.length, greaterThan(3), reason: 'that many went by under the mouse');
        // The one it was on first, and the one it is on at the end.
        expect(shown.difference({passed.first, passed.last}), isEmpty);
        expect([for (final i in room.rows.keys) if (acting(tester, i)) i], [passed.last]);
        expect(reply, findsOneWidget);
        await tester.pump(const Duration(milliseconds: 250));
        expect((tester.getCenter(reply).dy - tester.getRect(_row(passed.last)).top).abs(), lessThan(30));

        // Moved by hand it's there at once again.
        final row = tester.getRect(_row(passed.last));
        await tester.sendEventToBinding(mouse.hover(Offset(300, row.top - 5)));
        await tester.pump();
        expect(reply, findsOneWidget);
        await tester.sendEventToBinding(mouse.hover(away));
        await tester.pump(const Duration(milliseconds: 121));
        await tester.pump();
        expect(reply, findsNothing);
        expect(tester.takeException(), isNull);
      });
    }

    _roomTest('come after a message that is pushed on by the next one, or scrolled away', platform: TargetPlatform.windows, size: pc, messages: 50, (
      tester,
      room,
    ) async {
      const at = Offset(300, 420);
      final mouse = TestPointer(7, PointerDeviceKind.mouse);
      await tester.sendEventToBinding(mouse.addPointer(location: away));
      await tester.sendEventToBinding(mouse.hover(at));
      await tester.pump();
      // The next one comes in while the first still slides: that has its place at once.
      await room.arrive(List.filled(14, 'a line').join('\n'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      await room.arrive('and one more');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      await room.arrive('the last');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 210));
      await tester.pump();
      await tester.pump();
      expect(reply, findsOneWidget);
      // One that goes while it slides in: the next hover shows them at once.
      await room.arrive(List.filled(14, 'a line').join('\n'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      room.scroll.jumpTo(room.scroll.maxScrollExtent);
      await tester.pump();
      expect(_row(room.rows.length).evaluate(), isEmpty);
      room.scroll.jumpTo(0);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 251)); // (that scrolled)
      await tester.sendEventToBinding(mouse.hover(away));
      await tester.pump(const Duration(milliseconds: 121));
      await tester.pump();
      expect(reply, findsNothing);
      await tester.sendEventToBinding(mouse.hover(at));
      await tester.pump();
      expect(reply, findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    _roomTest('do not come when the pointer has left before', platform: TargetPlatform.windows, size: pc, messages: 50, (
      tester,
      room,
    ) async {
      const at = Offset(300, 420);
      final mouse = TestPointer(7, PointerDeviceKind.mouse);
      await tester.sendEventToBinding(mouse.addPointer(location: away));
      room.scroll.jumpTo(5);
      await tester.pump();
      await tester.sendEventToBinding(mouse.hover(at));
      await tester.pump();
      expect(reply, findsNothing, reason: 'it is scrolling');
      await tester.sendEventToBinding(mouse.hover(away));
      await tester.pump(_second);
      expect(reply, findsNothing);
      // Nor for a message that is gone by then.
      room.scroll.jumpTo(10);
      await tester.pump();
      await tester.sendEventToBinding(mouse.hover(at));
      await tester.pump();
      await tester.sendEventToBinding(mouse.removePointer(location: at));
      room.scroll.jumpTo(room.scroll.maxScrollExtent);
      await tester.pump();
      await tester.pump(_second);
      expect(reply, findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  group('older messages are there in time', () {
    const frame = Duration(microseconds: 8333);
    // A flick towards older messages with a finger that goes [speed] points a second, and what follows, seen by [look].
    Future<void> flick(WidgetTester tester, double speed, void Function() look, {int after = 60}) async {
      var clock = Duration.zero;
      final finger = await tester.createGesture();
      await finger.down(const Offset(200, 300), timeStamp: clock);
      for (var i = 0; i < 12; i++) {
        clock += frame;
        await finger.moveBy(Offset(0, speed * frame.inMicroseconds / 1e6), timeStamp: clock);
        await tester.pump(frame);
        look();
      }
      await finger.up(timeStamp: clock);
      for (var i = 0; i < after; i++) {
        await tester.pump(frame);
        look();
      }
    }

    for (final (platform, size) in [
      (TargetPlatform.iOS, const Size(430, 932)),
      (TargetPlatform.android, const Size(412, 915)),
    ]) {
      _roomTest('hard flicks never reach the end of what is loaded, ${platform.name}', platform: platform, size: size,
          messages: 900, (tester, room) async {
        room.api.wait = const Duration(milliseconds: 250);
        final scroll = room.scroll;
        for (var i = 0; i < 6; i++) {
          final from = scroll.pixels;
          await flick(tester, 5000, () => expect(scroll.pixels, lessThan(scroll.maxScrollExtent - 1)));
          expect(scroll.pixels, greaterThan(from + 1000));
        }
        expect(room.chat.more, isTrue);
        await tester.pump(_second);
        await tester.pump(_second);
      });

      _roomTest('only on your way there, ${platform.name}', platform: platform, size: size, messages: 900, (
        tester,
        room,
      ) async {
        final scroll = room.scroll;
        final page = scroll.viewportDimension;
        await tester.pump(_second);
        expect(room.api.asked, 0, reason: 'opened');
        // Put somewhere, it asks from close to the end only.
        expect(scroll.maxScrollExtent, lessThan(3 * page));
        scroll.jumpTo(scroll.maxScrollExtent - 700);
        await tester.pump(_second);
        expect(room.api.asked, 0);
        // A finger towards the newest ones doesn't ask for older ones.
        await tester.drag(find.byType(ListView), const Offset(0, -60));
        await tester.pump(_second);
        expect(room.api.asked, 0);
        await tester.drag(find.byType(ListView), const Offset(0, 60));
        await tester.pump(_second);
        expect(room.api.asked, 1);
        expect(scroll.maxScrollExtent - scroll.pixels, greaterThan(600));
        // Standing still after a flick, no more than the page that was on its way comes in.
        room.api.wait = const Duration(milliseconds: 250);
        await flick(tester, 3000, () {}, after: 0);
        await tester.pumpAndSettle(frame);
        final asked = room.api.asked;
        for (var i = 0; i < 20; i++) {
          await tester.pump(_second);
        }
        expect(room.api.asked, asked);
        expect(scroll.maxScrollExtent - scroll.pixels, greaterThan(2 * page));
      });
    }
  });
}
