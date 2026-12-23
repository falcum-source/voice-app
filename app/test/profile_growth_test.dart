// A profile opens with what's known of the person, and the rest comes in a moment later. The card eases to its new
// height then: its top edge jumped up the screen in one frame.
import 'dart:async';
import 'dart:math' as math;

import 'package:destinova/api.dart';
import 'package:destinova/main.dart';
import 'package:destinova/state.dart';
import 'package:destinova/ui/card_styles.dart';
import 'package:destinova/ui/profile_card.dart';
import 'package:destinova/ui/theme.dart';
import 'package:flutter/rendering.dart' show RenderCustomPaint, debugOnProfilePaint;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// One refresh of a 120 Hz screen.
const _refresh = Duration(microseconds: 8333);

class _Api extends Api {
  _Api() : super('http://test', token: 'first');
  final requests = <Completer<Profile>>[];

  @override
  Future<Profile> profile(String userId, {String? serverId}) {
    final request = Completer<Profile>();
    requests.add(request);
    return request.future;
  }
}

final _friend = User('friend', 'Ari#0001', status: 'online');
Profile _profile(String? style, {int lines = 4, int servers = 3}) => Profile(
  look: ProfileLook(bio: List.filled(lines, 'Ranked most evenings').join('\n'), cardStyle: style),
  user: _friend,
  joinedAt: DateTime(2023),
  mutualServers: [for (var i = 0; i < servers; i++) GroupSummary('s$i', 'Server $i', false)],
  mutualFriends: [],
  friend: 'friends',
  blocked: false,
);

Future<(_Api, AppState, BuildContext)> _app(WidgetTester tester, Size size, {bool still = false}) async {
  for (final name in ['FlutterWebRTC.Method', 'FlutterWebRTC.Event', 'destinova/audioRoutes', 'destinova/desktop']) {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      MethodChannel(name),
      (call) async => call.method == 'getSources' ? <String, Object>{'sources': <Object>[]} : null,
    );
  }
  SharedPreferences.setMockInitialValues({});
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final api = _Api();
  final state = AppState(await SharedPreferences.getInstance(), api)..user = User('me', 'me#0001');
  addTearDown(state.dispose);
  await tester.pumpWidget(AppScope(
    state: state,
    child: MaterialApp(
      theme: buildTheme(),
      builder: (context, child) =>
          MediaQuery(data: MediaQuery.of(context).copyWith(disableAnimations: still), child: child!),
      home: const Scaffold(body: Text('open')),
    ),
  ));
  return (api, state, tester.element(find.text('open')));
}

Future<void> _close(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(minutes: 2)); // The desktop's audio check, and what a card keeps for a while.
}

/// Lets an answer come in and be drawn, with no time going by.
Future<void> _arrive(WidgetTester tester) async {
  await tester.pump();
  await tester.pump();
}

final _card = find.byType(StyledCard);

/// Where the card's top edge is at each of the next [refreshes].
Future<List<double>> _follow(WidgetTester tester, int refreshes) async {
  final tops = [tester.getTopLeft(_card).dy];
  for (var i = 0; i < refreshes; i++) {
    await tester.pump(_refresh);
    tops.add(tester.getTopLeft(_card).dy);
  }
  return tops;
}

double _biggest(List<double> tops) => [for (var i = 1; i < tops.length; i++) (tops[i] - tops[i - 1]).abs()].reduce(math.max);

void main() {
  const phone = Size(430, 932), pc = Size(1200, 900);
  for (final (where, size) in [('a sheet', phone), ('a dialog', pc), ('above its bar', pc)]) {
    for (final style in [null, 'mix_plain_neon_fire']) {
      testWidgets('$where, ${style ?? 'plain'}: the card eases to its new height', (tester) async {
        final (api, state, context) = await _app(tester, size);
        final above = where == 'above its bar' ? const Rect.fromLTWH(50, 840, 200, 50) : null;
        unawaited(showProfile(context, state, _friend, above: above));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        final before = tester.getRect(_card);
        api.requests.single.complete(_profile(style));
        await _arrive(tester);
        // Nothing has jumped in the frame it came in.
        expect(tester.getTopLeft(_card).dy, before.top);
        final tops = await _follow(tester, 40);
        final all = before.top - tops.last;
        expect(all, greaterThan(20));
        expect(_biggest(tops), lessThan(all * .2));
        // It sets off at once, and only ever goes up.
        expect(tops[1], lessThan(tops[0]));
        for (var i = 1; i < tops.length; i++) {
          expect(tops[i], lessThanOrEqualTo(tops[i - 1]));
        }
        // It took 160 ms.
        expect(tops[18], greaterThan(tops.last));
        expect(tops[21], tops.last);
        final after = tester.getRect(_card);
        expect(after.bottom, where == 'a dialog' ? greaterThan(before.bottom) : before.bottom);

        // Back to less: the same way.
        api.requests.clear();
        unawaited(state.profileCards.load(_friend.id, null, force: true));
        await tester.pump(const Duration(minutes: 1));
        for (final request in api.requests) {
          request.complete(_profile(style, lines: 0, servers: 0));
        }
        await _arrive(tester);
        final down = await _follow(tester, 40);
        expect(down.last, greaterThan(down.first + 20));
        expect(_biggest(down), lessThan((down.last - down.first) * .2));
        expect(tester.getRect(_card).bottom, where == 'a dialog' ? lessThan(after.bottom) : before.bottom);
        await _close(tester);
      }, variant: where == 'a sheet'
          ? const TargetPlatformVariant({TargetPlatform.iOS, TargetPlatform.android})
          : const TargetPlatformVariant({TargetPlatform.windows, TargetPlatform.iOS}));
    }
  }

  testWidgets('the message bar stays at the bottom edge while the card gets shorter', (tester) async {
    for (final above in [const Rect.fromLTWH(50, 840, 200, 50), null]) {
      final (api, state, context) = await _app(tester, pc);
      unawaited(showProfile(context, state, _friend, above: above));
      await tester.pump();
      api.requests.single.complete(_profile(null, lines: 2, servers: 0));
      await _arrive(tester);
      await tester.pump(const Duration(seconds: 2));
      final bar = find.byType(TextField);
      double under() => tester.getBottomLeft(_card).dy - tester.getBottomLeft(bar).dy;
      final height = tester.getSize(_card).height, gap = under();
      api.requests.clear();
      unawaited(state.profileCards.load(_friend.id, null, force: true));
      await tester.pump(const Duration(minutes: 1));
      for (final request in api.requests) {
        request.complete(_profile(null, lines: 0, servers: 0));
      }
      await _arrive(tester);
      for (var i = 0; i < 24; i++) {
        expect(under(), closeTo(gap, .01));
        await tester.pump(_refresh);
      }
      expect(tester.getSize(_card).height, lessThan(height - 20));
      await _close(tester);
    }
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('the rest coming in as the sheet arrives is no jump either', (tester) async {
    final (api, state, context) = await _app(tester, phone);
    unawaited(showProfile(context, state, _friend));
    await tester.pump();
    // The sheet takes 240 ms and hardly moves any more at the end of it.
    await tester.pump(const Duration(milliseconds: 200));
    final before = tester.getTopLeft(_card).dy;
    api.requests.single.complete(_profile(null));
    await _arrive(tester);
    final tops = await _follow(tester, 40);
    expect(before - tops.last, greaterThan(20));
    expect(_biggest([before, ...tops]), lessThan((before - tops.last) * .25));
    await _close(tester);
  }, variant: const TargetPlatformVariant({TargetPlatform.iOS, TargetPlatform.android}));

  for (final (where, size, taller) in [('a sheet', phone, false), ('a dialog', pc, true), ('a dialog', pc, false)]) {
    testWidgets('$where still coming in gets ${taller ? 'taller' : 'shorter'} once it’s there', (tester) async {
      final (api, state, context) = await _app(tester, size);
      unawaited(showProfile(context, state, _friend));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      final before = tester.getSize(_card).height;
      api.requests.single.complete(
        taller ? _profile('mix_plain_neon_fire') : _profile('mix_plain_neon_fire', lines: 0, servers: 0),
      );
      await _arrive(tester);
      var drawn = 0;
      debugOnProfilePaint = (object) {
        if (object is RenderCustomPaint && '${object.painter.runtimeType}' == '_LiveFrame') drawn++;
      };
      final opening = ModalRoute.of(tester.element(_card))!.animation!;
      final heights = [before];
      try {
        while (!opening.isCompleted) {
          await tester.pump(_refresh);
          heights.add(tester.getSize(_card).height);
        }
        // Nothing on it is drawn again while it moves.
        expect(heights.length, greaterThan(8));
        expect(drawn, lessThanOrEqualTo(1));
      } finally {
        debugOnProfilePaint = null;
      }
      expect(heights.last, before);
      for (var i = 0; i < 24; i++) {
        await tester.pump(_refresh);
        heights.add(tester.getSize(_card).height);
      }
      final all = (heights.last - before).abs();
      expect(all, greaterThan(20));
      expect(heights.last, taller ? greaterThan(before) : lessThan(before));
      expect(_biggest(heights), lessThan(all * .2));
      await _close(tester);
    }, variant: size == phone
        ? const TargetPlatformVariant({TargetPlatform.iOS, TargetPlatform.android})
        : const TargetPlatformVariant({TargetPlatform.windows, TargetPlatform.iOS}));
  }

  testWidgets('a list opening in the card takes the card along with it', (tester) async {
    for (final size in [phone, pc]) {
      final (api, state, context) = await _app(tester, size);
      unawaited(showProfile(context, state, _friend));
      await tester.pump();
      api.requests.single.complete(_profile(null, lines: 0));
      await _arrive(tester);
      await tester.pump(const Duration(seconds: 1));
      final list = find.textContaining('MUTUAL SERVERS');
      await tester.tap(list);
      await tester.pump();
      final height = tester.getSize(_card).height;
      final tops = await _follow(tester, 24);
      final all = tops.first - tops.last;
      expect(all, greaterThan(20));
      expect(_biggest(tops), lessThan(all * .25));
      // The list takes 180 ms: the card is there with it, not later.
      expect(tops[22], tops.last);
      expect(tester.getSize(_card).height, greaterThan(height));
      await _close(tester);
    }
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets('with reduced motion it’s there at once', (tester) async {
    final (api, state, context) = await _app(tester, phone, still: true);
    unawaited(showProfile(context, state, _friend));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    api.requests.single.complete(_profile(null));
    await _arrive(tester);
    final tops = await _follow(tester, 30);
    expect(_biggest(tops), 0);
    await _close(tester);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets('a window made smaller makes the card smaller at once', (tester) async {
    final (api, state, context) = await _app(tester, pc);
    unawaited(showProfile(context, state, _friend));
    await tester.pump();
    api.requests.single.complete(_profile(null, lines: 12));
    await _arrive(tester);
    await tester.pump(const Duration(seconds: 1));
    final height = tester.getSize(_card).height;
    tester.view.physicalSize = const Size(1200, 400);
    await tester.pump();
    expect(tester.getSize(_card).height, lessThan(height));
    expect(tester.getSize(_card).height, lessThanOrEqualTo(400));
    final tops = await _follow(tester, 30);
    expect(_biggest(tops), 0);
    await _close(tester);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
}
