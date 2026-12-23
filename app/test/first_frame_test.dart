// The wait between a tap and the first moving picture on a phone: what the first frame of a page is made of.
import 'dart:math' as math;

import 'package:destinova/state.dart' show AppState;
import 'package:destinova/ui/chat_timeline.dart' show ChatTimeline;
import 'package:destinova/ui/chat_view.dart' show ChatScreen;
import 'package:destinova/ui/friends_view.dart' show FriendsScreen;
import 'package:destinova/ui/home_screen.dart';
import 'package:destinova/ui/swipe_back.dart' show phonePages;
import 'package:destinova/ui/theme.dart' show Appearance;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'home_server.dart';

const _phone = Size(400, 800);

void main() {
  final phones = TargetPlatformVariant({TargetPlatform.iOS, TargetPlatform.android});

  BuildContext home(WidgetTester tester) => tester.element(find.byType(HomeScreen, skipOffstage: false));

  /// A refresh of a 120 Hz screen.
  Future<void> refresh(WidgetTester tester) => tester.pump(const Duration(microseconds: 8334));

  HomeServer server() => HomeServer(channels: 8, messages: 60)
    ..also['/api/channels/c0/read'] = () => <String, Object>{};

  /// Opens the first channel, which the app has the messages of already.
  Future<void> openAgain(WidgetTester tester, AppState state) async {
    await frames(tester, 40);
    openChannel(home(tester), state, state.group!.channels.first);
    await frames(tester, 40);
    Navigator.of(home(tester)).pop();
    await frames(tester, 40);
    openChannel(home(tester), state, state.group!.channels.first);
  }

  testWidgets('a page is on its way from its very first frame', (tester) async {
    await withHome(tester, server(), size: _phone, whole: true, (state) async {
      await frames(tester, 40);
      double left() => tester.getTopLeft(find.byType(ChatScreen)).dx;
      openChannel(home(tester), state, state.group!.channels.first);
      await refresh(tester);
      // (these finders leave out what is built out of sight)
      expect(find.byType(ChatScreen), findsOneWidget);
      expect(left(), _phone.width, reason: 'where its slide begins');
      final at = <double>[];
      for (var i = 0; i < 4; i++) {
        await refresh(tester);
        at.add(left());
      }
      expect(at.first, lessThan(_phone.width), reason: 'the second frame moves it');
      expect([for (var i = 1; i < at.length; i++) at[i - 1] - at[i]], everyElement(greaterThan(1)));
      await frames(tester, 20);
      Navigator.of(home(tester)).pop();
      await frames(tester, 20);
      expect(find.byType(ChatScreen), findsNothing);
      expect(find.byType(HomeScreen), findsOneWidget);
    });
  }, variant: phones);

  /// The messages the list has made, and the list: from the top of the screen down.
  Finder list() => find.byType(ChatTimeline, skipOffstage: false);
  Iterable<Rect> messages(WidgetTester tester) => find
      .descendant(
        of: list(),
        matching: find.byWidgetPredicate((w) => '${w.runtimeType}' == '_MessageRow', skipOffstage: false),
        skipOffstage: false,
      )
      .evaluate()
      .map((row) => tester.getRect(find.byElementPredicate((e) => e == row, skipOffstage: false)));

  testWidgets('an opened chat makes the messages on screen, and the ones above them once it stands still', (tester) async {
    await withHome(tester, server(), size: _phone, whole: true, (state) async {
      await openAgain(tester, state);
      await refresh(tester);
      final area = tester.getRect(list());
      final shown = messages(tester).toList();
      expect(shown, isNotEmpty);
      expect(shown.map((r) => r.top).reduce(math.min), lessThanOrEqualTo(area.top), reason: 'all of the screen is filled');
      expect(shown.where((r) => r.bottom < area.top), isEmpty, reason: 'none beyond it');

      // Nor in the frames of the slide, in which nothing changes place either.
      final made = await built({'_MessageRow'}, () async {
        while (phonePages.moving) {
          await refresh(tester);
          final now = messages(tester).toList();
          expect([for (final r in now) r.top], [for (final r in shown) r.top]);
        }
      });
      expect(made, isEmpty);
      final more = await built({'_MessageRow', '_Focused'}, tester.pump);
      final all = messages(tester).toList();
      expect(all.length, greaterThan(shown.length));
      final added = all.length - shown.length;
      expect(more, {'_MessageRow': added, '_Focused': added}, reason: 'the ones on screen stay as they are');
      expect(all.where((r) => r.bottom < area.top), isNotEmpty);
      expect({for (final r in all) r.top}, containsAll([for (final r in shown) r.top]), reason: 'nothing moved');
    });
  }, variant: phones);

  testWidgets('a finger that scrolls while the chat slides in finds messages', (tester) async {
    await withHome(tester, server(), size: _phone, whole: true, (state) async {
      await openAgain(tester, state);
      for (var i = 0; i < 5; i++) {
        await refresh(tester);
      }
      expect(phonePages.moving, isTrue);
      final area = tester.getRect(list());
      final finger = await tester.startGesture(Offset(area.left + 60, 300));
      for (var i = 0; i < 40; i++) {
        await finger.moveBy(const Offset(0, 24));
        await refresh(tester);
        expect(messages(tester).map((r) => r.top).reduce(math.min), lessThanOrEqualTo(area.top), reason: 'step $i');
      }
      expect(phonePages.moving, isFalse);
      await finger.up();
      await frames(tester);
    });
  }, variant: phones);

  testWidgets('a search result in a chat that slides in is looked for among all its messages', (tester) async {
    await withHome(tester, server(), size: _phone, whole: true, (state) async {
      await openAgain(tester, state);
      final asked = state.chat!.focusOn('m0', 0);
      final seen = <String>{};
      final oldest = find.text('message 0 with a few more words in it');
      for (var i = 0; i < 200 && (seen.isEmpty || oldest.evaluate().isEmpty); i++) {
        await refresh(tester);
        if (state.chat!.focusId == null) continue;
        for (final e in find.textContaining(' with a few more words in it').evaluate()) {
          final words = e.widget as Text;
          seen.add((words.data ?? words.textSpan!.toPlainText()).split(' ')[1]);
        }
      }
      expect(await asked, isTrue);
      expect(oldest, findsOneWidget);
      // (the newest says something else)
      expect([for (var i = 0; i < 59; i++) if (!seen.contains('$i')) i], isEmpty, reason: 'none was stepped over');
      await frames(tester, 20);
      expect(tester.getRect(oldest).overlaps(tester.getRect(list())), isTrue);
      // Back at the end, or the chat opens here again in the next test.
      tester.widget<ChatTimeline>(list()).controller.jumpTo(0);
      await frames(tester);
    });
  }, variant: phones);

  testWidgets('with a screen reader on, the messages above the screen are there at once', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(accessibleNavigation: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await withHome(tester, server(), size: _phone, whole: true, (state) async {
      await openAgain(tester, state);
      await refresh(tester);
      final area = tester.getRect(list());
      expect(messages(tester).where((r) => r.bottom < area.top), isNotEmpty);
    });
  }, variant: phones);

  // Members and Friends: the rows of the page on top, and where its list is.
  for (final (name, open) in <(String, void Function(BuildContext, AppState))>[
    ('the members', openMembersPage),
    ('Friends', openFriendsScreen),
  ]) {
    Finder list() => find.descendant(
      of: find.byWidgetPredicate((w) => w is MembersView || w is FriendsScreen),
      matching: find.byType(ListView),
    );
    Map<String, Rect> people(WidgetTester tester) => {
      for (final row in find.descendant(of: list(), matching: find.byType(ListTile, skipOffstage: false), skipOffstage: false).evaluate())
        '${row.widget.hashCode}': tester.getRect(find.byElementPredicate((e) => e == row, skipOffstage: false)),
    };

    HomeServer crowd() => HomeServer(members: 40)
      ..also['/api/friends'] = () => {
        'friends': [
          for (var i = 1; i < 40; i++) {'id': 'u$i', 'username': 'person$i#100$i', 'status': 'online'},
        ],
        'incoming': <Object>[],
        'outgoing': <Object>[],
      };

    /// Opened once before, so the app knows who to show.
    Future<void> openAgain(WidgetTester tester, AppState state) async {
      await frames(tester, 40);
      open(home(tester), state);
      await frames(tester, 40);
      Navigator.of(home(tester)).pop();
      await frames(tester, 40);
      open(home(tester), state);
    }

    testWidgets('$name: the people on screen first, and the ones below them once the page stands still', (tester) async {
      await withHome(tester, crowd(), size: _phone, whole: true, (state) async {
        await openAgain(tester, state);
        await refresh(tester);
        final area = tester.getRect(list());
        final shown = people(tester);
        expect(shown.length, greaterThan(5));
        double end(Map<String, Rect> rows) => rows.values.map((r) => r.bottom).reduce(math.max);
        expect(end(shown), greaterThanOrEqualTo(area.bottom), reason: 'all of the screen is filled');
        expect(shown.values.where((r) => r.top >= area.bottom), isEmpty, reason: 'none beyond it');
        final tops = {for (final r in shown.values) r.top};
        while (phonePages.moving) {
          await refresh(tester);
          expect({for (final r in people(tester).values) r.top}, tops);
        }
        final again = await built({'ListTile'}, tester.pump);
        final all = people(tester);
        expect(all.values.where((r) => r.top >= area.bottom), isNotEmpty);
        expect(again['ListTile'] ?? 0, lessThanOrEqualTo(all.length - shown.length), reason: 'only the ones below');
        expect({for (final r in all.values) r.top}, containsAll(tops), reason: 'nothing moved');
      });
    }, variant: phones);

    testWidgets('$name: the same with the glass look, where a page may not slide', (tester) async {
      Appearance.instance.setFrosted(true);
      addTearDown(() => Appearance.instance.setFrosted(false));
      await withHome(tester, crowd(), size: _phone, whole: true, (state) async {
        await openAgain(tester, state);
        await refresh(tester);
        final area = tester.getRect(list());
        final shown = people(tester);
        final tops = {for (final r in shown.values) r.top};
        expect(shown.values.map((r) => r.bottom).reduce(math.max), greaterThanOrEqualTo(area.bottom));
        expect(shown.values.where((r) => r.top >= area.bottom), isEmpty);
        while (phonePages.moving) {
          await refresh(tester);
        }
        await tester.pump();
        final all = people(tester);
        expect(all.values.where((r) => r.top >= area.bottom), isNotEmpty);
        expect({for (final r in all.values) r.top}, containsAll(tops), reason: 'nothing moved');
      });
    }, variant: phones);

    testWidgets('$name: a finger that scrolls while the page slides in finds people', (tester) async {
      await withHome(tester, crowd(), size: _phone, whole: true, (state) async {
        await openAgain(tester, state);
        for (var i = 0; i < 5; i++) {
          await refresh(tester);
        }
        expect(phonePages.moving, isTrue);
        final area = tester.getRect(list());
        final finger = await tester.startGesture(Offset(area.left + 60, 700));
        for (var i = 0; i < 40; i++) {
          await finger.moveBy(const Offset(0, -16));
          await refresh(tester);
          expect(people(tester).values.map((r) => r.bottom).reduce(math.max), greaterThanOrEqualTo(area.bottom), reason: 'step $i');
        }
        await finger.up();
        await frames(tester);
        expect(phonePages.moving, isFalse);
      });
    }, variant: phones);
  }
}
