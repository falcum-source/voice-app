// What opens over a page (a held message, the emoji picker, the search, a profile, a page in the PC app) slows down into
// its place, and sets off at once when it's closed: run backwards, the opening curve hardly moved for the first half of
// the time and then dropped everything in the last few frames.
import 'dart:async';
import 'dart:math' as math;

import 'package:destinova/api.dart';
import 'package:destinova/chat.dart';
import 'package:destinova/main.dart';
import 'package:destinova/state.dart';
import 'package:destinova/ui/card_styles.dart' show StyledCard;
import 'package:destinova/ui/chat_view.dart';
import 'package:destinova/ui/emoji_picker.dart';
import 'package:destinova/ui/message_search.dart';
import 'package:destinova/ui/profile_card.dart';
import 'package:destinova/ui/theme.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind, kSecondaryMouseButton;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// One refresh of a 120 Hz screen.
const _refresh = Duration(microseconds: 8333);

Future<(AppState, BuildContext)> _app(WidgetTester tester, {bool still = false}) async {
  for (final name in ['FlutterWebRTC.Method', 'FlutterWebRTC.Event', 'destinova/audioRoutes', 'destinova/desktop']) {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      MethodChannel(name),
      (call) async => call.method == 'getSources' ? <String, Object>{'sources': <Object>[]} : null,
    );
  }
  SharedPreferences.setMockInitialValues({});
  final state = AppState(await SharedPreferences.getInstance(), Api('http://localhost:1'))..user = User('me', 'me#0001');
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(1200, 840);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    AppScope(
      state: state,
      child: MaterialApp(
        theme: buildTheme(),
        builder: (context, child) =>
            MediaQuery(data: MediaQuery.of(context).copyWith(disableAnimations: still), child: child!),
        home: const Scaffold(body: Text('home')),
      ),
    ),
  );
  return (state, tester.element(find.text('home')));
}

/// What the eye sees of [part]: how solid it is, its size as a share of its own, and how far down it is.
typedef _Look = ({double solid, double size, double top});

_Look? _look(Finder part) {
  final element = part.evaluate().firstOrNull;
  if (element == null) return null;
  var solid = 1.0;
  element.visitAncestorElements((e) {
    if (e.widget case final FadeTransition fade) solid *= fade.opacity.value;
    return true;
  });
  final at = element.renderObject!.getTransformTo(null);
  return (solid: solid, size: at.storage[0], top: at.getTranslation().y);
}

double _between(double from, double to, double at) => from == to ? 0 : (at - from) / (to - from);

/// Closes what's open with [close] and follows [part] until it's gone: how much of the way it still has to go, at each
/// refresh (1 as it was, 0 gone), for everything about it that changes.
Future<List<_Look>> _leave(WidgetTester tester, Finder part, VoidCallback close) async {
  final looks = [_look(part)!];
  close();
  await tester.pump();
  for (var i = 0; i < 60; i++) {
    await tester.pump(_refresh);
    final now = _look(part);
    if (now == null) break;
    looks.add(now);
  }
  expect(part, findsNothing);
  return looks;
}

/// It answers at once, and no refresh takes a bigger step than the ones before: it slows down as it goes.
void _expectPromptExit(List<double> left, String what) {
  expect(left.length, greaterThan(10), reason: what);
  expect(left[(left.length * .4).round()], lessThan(.5), reason: '$what: $left');
  for (var i = 2; i < left.length; i++) {
    expect(left[i - 1] - left[i], lessThanOrEqualTo(left[i - 2] - left[i - 1] + .02), reason: '$what at refresh $i: $left');
  }
}

double _surface(double t) => surfaceCurve.transform(t);
double _shown(double t) => const Interval(0, .8, curve: Curves.easeOut).transform(t);

void main() {
  // The panel, how it's opened, how long that takes, and how far it rises as it opens.
  final surfaces = <String, (Future<void> Function(BuildContext, AppState), Finder, int, double, bool)>{
    'the emoji picker': (
      (context, _) => pickEmoji(context),
      find.text('Smileys'),
      190,
      10,
      true,
    ),
    'the search': (
      (context, state) => showMessageSearch(context, state, null),
      find.byType(TextField),
      220,
      -12,
      true,
    ),
    'a profile above its bar': (
      (context, state) =>
          showProfile(context, state, User('friend', 'Ari#0001'), above: const Rect.fromLTWH(50, 800, 200, 50)),
      find.byType(StyledCard),
      220,
      16,
      true,
    ),
  };
  for (final MapEntry(key: name, value: (open, part, ms, _, _)) in surfaces.entries) {
    testWidgets('$name opens as it did and closes at once', (tester) async {
      final (state, context) = await _app(tester);
      unawaited(open(context, state));
      await tester.pump();
      final opening = <_Look>[];
      for (var i = 1; i * _refresh.inMicroseconds < ms * 1000; i++) {
        await tester.pump(_refresh);
        final now = _look(part)!;
        opening.add(now);
        final t = i * _refresh.inMicroseconds / (ms * 1000);
        expect(now.solid, closeTo(_shown(t), .001));
        expect(now.size, closeTo(1 - .035 * (1 - _surface(t)), .0005));
      }
      await tester.pump(const Duration(milliseconds: 500));
      final open_ = _look(part)!;
      expect(open_.solid, 1);
      expect(open_.size, 1);
      final looks = await _leave(tester, part, () => Navigator.pop(context));
      _expectPromptExit([for (final look in looks) look.solid], '$name, fading');
      _expectPromptExit([for (final look in looks) _between(.965, 1, look.size)], '$name, shrinking');
      await tester.pump(const Duration(seconds: 1));
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

    testWidgets('$name closed halfway goes back from where it is', (tester) async {
      final (state, context) = await _app(tester);
      unawaited(open(context, state));
      await tester.pump();
      var last = _look(part)!;
      var step = 0.0, shrink = 0.0;
      for (var i = 0; i < ms / 2 / 8.333; i++) {
        await tester.pump(_refresh);
        final now = _look(part)!;
        step = math.max(step, (now.solid - last.solid).abs());
        shrink = math.max(shrink, (now.size - last.size).abs());
        last = now;
      }
      final looks = await _leave(tester, part, () => Navigator.pop(context));
      for (var i = 1; i < looks.length; i++) {
        expect((looks[i].solid - looks[i - 1].solid).abs(), lessThanOrEqualTo(step + .01));
        expect((looks[i].size - looks[i - 1].size).abs(), lessThanOrEqualTo(shrink + .001));
      }
      await tester.pump(const Duration(seconds: 1));
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
  }

  testWidgets('the search opened from a bar shrinks back into it at once', (tester) async {
    final (state, context) = await _app(tester);
    unawaited(showMessageSearch(context, state, null, from: const Rect.fromLTWH(60, 20, 180, 36)));
    await tester.pump();
    final field = find.byType(TextField);
    final grown = find.byWidgetPredicate((w) => '${w.runtimeType}' == '_Grow');
    double height() => tester.getSize(grown).height;
    final from = height();
    for (var i = 1; i < 31; i++) {
      await tester.pump(_refresh);
      final t = i * 8.333 / 260;
      expect(_look(field)!.solid, closeTo(const Interval(0, .5, curve: Curves.easeOut).transform(t), .001));
    }
    await tester.pump(const Duration(milliseconds: 500));
    final full = height();
    expect(full, greaterThan(from + 50));
    final heights = [full];
    final solid = [1.0];
    Navigator.pop(context);
    await tester.pump();
    while (true) {
      await tester.pump(_refresh);
      if (grown.evaluate().isEmpty) break;
      heights.add(height());
      solid.add(_look(field)!.solid);
    }
    _expectPromptExit([for (final h in heights) _between(from, full, h)], 'shrinking');
    _expectPromptExit(solid, 'fading');
    await tester.pump(const Duration(seconds: 1));
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('a page in the PC app comes in as it did and goes at once', (tester) async {
    final (_, context) = await _app(tester);
    unawaited(Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('page')))));
    await tester.pump();
    final page = find.text('page');
    for (var i = 1; i < 26; i++) {
      await tester.pump(_refresh);
      expect(_look(page)!.solid, closeTo(Curves.easeOutCubic.transform(i * 8.333 / 220), .001));
    }
    await tester.pump(const Duration(milliseconds: 500));
    final looks = await _leave(tester, page, () => Navigator.pop(context));
    _expectPromptExit([for (final look in looks) look.solid], 'a page');
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('a note at the bottom goes at once', (tester) async {
    final (_, context) = await _app(tester);
    showMessage(context, 'Copied');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    final looks = await _leave(tester, find.text('Copied'), () => tester.widget<InkWell>(
      find.ancestor(of: find.text('Copied'), matching: find.byType(InkWell)),
    ).onTap!());
    _expectPromptExit([for (final look in looks) look.solid], 'a note');
  });

  testWidgets('with reduced motion they come and go in one frame', (tester) async {
    final (state, context) = await _app(tester, still: true);
    for (final (open, part, _, _, _) in surfaces.values) {
      unawaited(open(context, state));
      await tester.pump();
      await tester.pump();
      expect(_look(part)!.solid, 1);
      expect(_look(part)!.size, 1);
      Navigator.pop(context);
      await tester.pump();
      await tester.pump();
      expect(part, findsNothing);
    }
    unawaited(Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('page')))));
    await tester.pump();
    await tester.pump(_refresh);
    expect(_look(find.text('page'))!.solid, 1);
    Navigator.pop(context);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  group('a held message', () {
    Future<(BuildContext, Finder, Finder, ChannelChat)> hold(WidgetTester tester, {bool still = false, String? more}) async {
      final (state, context) = await _app(tester, still: still);
      tester.view.physicalSize = const Size(400, 840);
      final chat = ChannelChat(state.api, 'test', channelName: 'Test', myId: 'me', myName: 'Me', live: state.live)
        ..loaded = true
        ..messages = [
          ChatMessage(
            id: '1', seq: 1, userId: 'me', username: 'Me', mine: true, at: DateTime.now(),
            // Tall: it has to move to make room for the menu.
            text: List.filled(24, 'Hold this').join('\n'),
          ),
          if (more != null)
            ChatMessage(id: '2', seq: 2, userId: 'me', username: 'Me', mine: true, at: DateTime.now(), text: more),
        ];
      state.live.stop();
      addTearDown(chat.dispose);
      unawaited(Navigator.push<void>(context, PageRouteBuilder(
        transitionDuration: Duration.zero,
        pageBuilder: (_, _, _) => Scaffold(body: ChatView(state, chat, showHeader: false, showCall: false)),
      )));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      final original = find.descendant(of: find.byType(ChatView), matching: find.textContaining('Hold this'));
      final touch = await tester.startGesture(tester.getCenter(original));
      await tester.pump(const Duration(milliseconds: 125));
      await tester.pump(const Duration(milliseconds: 390));
      await touch.up();
      await tester.pump();
      final lifted = find.descendant(
        of: find.byWidgetPredicate((w) => '${w.runtimeType}' == '_HoldLayer'),
        matching: find.textContaining('Hold this'),
      );
      return (context, original, lifted, chat);
    }

    double hidden(WidgetTester tester, Finder original) => tester
        .widgetList<Opacity>(find.ancestor(of: original, matching: find.byType(Opacity)))
        .fold(1.0, (all, o) => all * o.opacity);

    testWidgets('grows as it did, goes back at once and only then shows the original again', (tester) async {
      final (context, original, lifted, chat) = await hold(tester);
      final menu = find.text('Reply');
      for (var i = 1; i < 28; i++) {
        await tester.pump(_refresh);
        final t = i * 8.333 / 240;
        expect(_look(menu)!.solid, closeTo(_surface(t), .001));
        expect(_look(menu)!.size, closeTo(.88 + .12 * _surface(t), .001));
      }
      await tester.pump(const Duration(milliseconds: 500));
      final up = tester.getTopLeft(lifted), down = tester.getTopLeft(original);
      expect((up - down).distance, greaterThan(40));
      expect(hidden(tester, original), 0);
      final emoji = find.byTooltip('More emoji');
      final whole = _look(emoji)!.size;
      final menus = [_look(menu)!], places = [up];
      await tester.tapAt(const Offset(10, 10));
      await tester.pump();
      while (true) {
        await tester.pump(_refresh);
        if (lifted.evaluate().isEmpty) break;
        // Never both at once, and never none.
        expect(hidden(tester, original), 0);
        menus.add(_look(menu)!);
        places.add(tester.getTopLeft(lifted));
        // The emojis go with their bar: they don't spring once more on their way out.
        expect(_look(emoji)!.size, closeTo(whole * _look(menu)!.size, .001));
      }
      expect(hidden(tester, original), 1);
      _expectPromptExit([for (final look in menus) look.solid], 'fading');
      _expectPromptExit([for (final look in menus) _between(.88, 1, look.size)], 'shrinking');
      _expectPromptExit([for (final at in places) (at.dy - down.dy) / (up.dy - down.dy)], 'the message going back');
      expect((places.last - down).distance, lessThan(1));
      expect(chat.messages, hasLength(1));
      await tester.pump(const Duration(seconds: 1));
    }, variant: const TargetPlatformVariant({TargetPlatform.iOS, TargetPlatform.android, TargetPlatform.windows}));

    testWidgets('let go of halfway goes back from where it is', (tester) async {
      final (_, original, lifted, _) = await hold(tester);
      final menu = find.text('Reply');
      final sizes = [_look(menu)!.size], places = [tester.getTopLeft(lifted).dy];
      for (var i = 0; i < 10; i++) {
        await tester.pump(_refresh);
        sizes.add(_look(menu)!.size);
        places.add(tester.getTopLeft(lifted).dy);
      }
      final turned = sizes.length;
      await tester.tapAt(const Offset(10, 10));
      await tester.pump();
      while (true) {
        await tester.pump(_refresh);
        if (lifted.evaluate().isEmpty) break;
        sizes.add(_look(menu)!.size);
        places.add(tester.getTopLeft(lifted).dy);
      }
      double most(List<double> values, int from, int to) =>
          [for (var i = from; i < to; i++) (values[i] - values[i - 1]).abs()].reduce(math.max);
      // Closing takes two thirds of the time opening does.
      expect(most(sizes, turned, sizes.length), lessThan(most(sizes, 1, turned) * 1.6));
      expect(most(places, turned, places.length), lessThan(most(places, 1, turned) * 1.6));
      expect(hidden(tester, original), 1);
      await tester.pump(const Duration(seconds: 1));
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    testWidgets('taken away before it has landed leaves the original showing', (tester) async {
      final (context, original, lifted, _) = await hold(tester);
      await tester.pump(const Duration(milliseconds: 500));
      final route = ModalRoute.of(tester.element(lifted))!;
      await tester.tapAt(const Offset(10, 10));
      await tester.pump();
      await tester.pump(_refresh);
      expect(hidden(tester, original), 0);
      expect(route.animation!.status, AnimationStatus.reverse);
      await tester.pump(const Duration(milliseconds: 300));
      expect(hidden(tester, original), 1);
      // And taken away with nobody tapping: a removed page has no way back to follow.
      await tester.longPress(original);
      await tester.pump(const Duration(milliseconds: 500));
      expect(hidden(tester, original), 0);
      Navigator.of(context).removeRoute(ModalRoute.of(tester.element(lifted))!);
      await tester.pump();
      await tester.pump();
      expect(lifted, findsNothing);
      expect(hidden(tester, original), 1);
      await tester.pump(const Duration(seconds: 1));
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    testWidgets('going back doesn’t keep the mouse from holding the next one, or it again', (tester) async {
      final (_, original, _, _) = await hold(tester, more: 'And this');
      await tester.pump(const Duration(milliseconds: 500));
      final next = find.descendant(of: find.byType(ChatView), matching: find.text('And this'));
      Future<void> letGo() async {
        await tester.tapAt(const Offset(10, 10));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 60));
      }

      for (final (message, other) in [(next, original), (next, original), (original, next)]) {
        await letGo();
        await tester.tap(message, buttons: kSecondaryMouseButton, kind: PointerDeviceKind.mouse);
        await tester.pump();
        // The one going back shows again at once if it's another; the one held now stays hidden when the first lands.
        for (var i = 0; i < 40; i++) {
          await tester.pump(_refresh);
          expect(hidden(tester, message), 0);
          expect(hidden(tester, other), 1);
        }
        expect(find.text('Reply'), findsOneWidget);
      }
      await letGo();
      await tester.pump(const Duration(seconds: 1));
      expect(hidden(tester, original), 1);
      expect(hidden(tester, next), 1);
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

    testWidgets('with reduced motion is back in one frame', (tester) async {
      final (_, original, lifted, _) = await hold(tester, still: true);
      expect(lifted, findsOneWidget);
      await tester.tapAt(const Offset(10, 10));
      await tester.pump();
      await tester.pump();
      expect(lifted, findsNothing);
      expect(hidden(tester, original), 1);
      await tester.pump(const Duration(seconds: 1));
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
  });
}
