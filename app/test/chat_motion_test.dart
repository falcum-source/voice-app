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
  late ChannelPage next;
  late ChannelPage Function(int before) older;
  @override
  Future<(Uint8List?, String?, bool)?> avatarStill(String username, {String? version}) async => (null, null, false);
  @override
  Future<ChannelPage> messages(String channelId, {int? before, String? mark}) async =>
      before == null ? next : older(before);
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
      'readSeq': 1 << 30,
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

void _roomTest(
  String name,
  Future<void> Function(WidgetTester tester, _Room room) body, {
  required TargetPlatform platform,
  Size size = const Size(390, 844),
  int messages = 40,
  Map<int, Map<String, dynamic>> more = const {},
  Widget Function(Widget chat)? around,
  bool still = false,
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
      'room',
      channelName: 'Room',
      myId: 'me',
      myName: 'me#0001',
      kind: 'server',
      live: live,
    );
    addTearDown(chat.dispose);
    final room = _Room(tester, api, live, chat);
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
}
