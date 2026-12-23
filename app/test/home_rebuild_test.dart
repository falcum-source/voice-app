// What the home screen builds again when something happens: only what can show it, and always what does show it.
import 'package:destinova/api.dart' show namesTurn;
import 'package:destinova/l10n/language.dart' show AppLanguage;
import 'package:destinova/state.dart';
import 'package:destinova/ui/dms_view.dart' show HomeSidebar;
import 'package:destinova/ui/home_screen.dart';
import 'package:destinova/ui/theme.dart' show Appearance, Avatar, defaultAccent;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'home_server.dart';

void main() {
  final windows = TargetPlatformVariant.only(TargetPlatform.windows);

  /// The status dot of [username] as the member list shows it.
  String? statusOf(WidgetTester tester, String username) => tester
      .widget<Avatar>(find.descendant(
        of: find.byType(MembersView),
        matching: find.byWidgetPredicate((w) => w is Avatar && w.name == username),
      ))
      .status;

  ScrollPosition scrolled(WidgetTester tester) =>
      tester.state<ScrollableState>(find.descendant(of: find.byType(MembersView), matching: find.byType(Scrollable))).position;

  for (final (name, width, toggle) in [
    ('beside', 1440.0, (AppState state) => state.toggleMembers()),
    ('over', 900.0, (AppState state) async => state.toggleMembersOver()),
  ]) {
    testWidgets('a closed member list $name the chat stands still and is fresh once opened', (tester) async {
      final server = HomeServer(members: 60);
      final role = (server.group['roles'] as List).cast<Json>().first;
      role.addAll({'color2': 0x00ff00, 'animated': true});
      await withHome(tester, server, size: Size(width, 900), prefs: {'showMembers': false}, (state) async {
        await tester.pump(const Duration(seconds: 1));
        expect(find.byType(MembersView), findsNothing, reason: 'not built before it was ever open');
        expect(await framesAsked(tester), lessThan(5), reason: 'only the message box’s blinking caret');
        server.change(() => server.member('u6')['status'] = 'dnd');
        await frames(tester);

        await toggle(state);
        await frames(tester);
        expect(statusOf(tester, 'person6#1006'), 'dnd');
        expect(await framesAsked(tester), greaterThan(10), reason: 'the name slides while the list shows');
        scrolled(tester).jumpTo(300);
        await frames(tester);

        await toggle(state);
        await frames(tester);
        expect(await framesAsked(tester), lessThan(5));
        final row = state.group!.members[30];
        final counts = await built({'MembersView', 'ListTile'}, () async {
          server.change(() => server.member(row.id)['status'] = 'dnd');
          await frames(tester);
        });
        expect(counts, isEmpty);

        await toggle(state);
        await tester.pump();
        expect(statusOf(tester, row.username), 'dnd', reason: 'in the same frame it opens');
        expect(scrolled(tester).pixels, 300);
        await frames(tester);
      });
    }, variant: windows);
  }

  // Everything on the home screen that shows nothing from a call.
  const quiet = {'GroupRail', 'HomeSidebar', 'FriendsView', 'MembersView'};
  // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
  void ofTheApp(AppState state) => state.notifyListeners();
  // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
  void ofTheCall(AppState state) => state.voice.notifyListeners();

  testWidgets('something in a call leaves the servers, the DMs, the friends and the members alone', (tester) async {
    final server = HomeServer();
    await withHome(tester, server, (state) async {
      Future<Map<String, int>> after(void Function(AppState) say) => built(quiet, () async {
        say(state);
        await tester.pump();
      });
      expect(await after(ofTheCall), isEmpty);
      expect(await after(ofTheApp), {'GroupRail': 1, 'MembersView': 1});

      // Home: your DMs and friends.
      state.showFriends = true;
      state.closeChannel();
      await frames(tester);
      expect(await after(ofTheCall), isEmpty);
      expect(await after(ofTheApp), {'GroupRail': 1, 'HomeSidebar': 1, 'FriendsView': 1});
    });
  }, variant: windows);

  testWidgets('the same on a phone, whose servers and DMs are the whole page', (tester) async {
    final server = HomeServer();
    await withHome(tester, server, size: const Size(400, 800), (state) async {
      state.showFriends = true;
      state.closeChannel();
      await frames(tester);
      Future<Map<String, int>> after(void Function(AppState) say) => built(quiet, () async {
        say(state);
        await tester.pump();
      });
      expect(await after(ofTheCall), isEmpty);
      expect(await after(ofTheApp), {'GroupRail': 1, 'HomeSidebar': 1});
    });
  });

  testWidgets('what they show stays right: the call’s server, names, colours, the language', (tester) async {
    addTearDown(() {
      Appearance.instance.setAccent(defaultAccent);
      AppLanguage.instance.value = null;
    });
    await withHome(tester, HomeServer(), whole: true, (state) async {
      final inCall = find.descendant(of: find.byType(GroupRail), matching: find.byIcon(Icons.volume_up));
      expect(inCall, findsNothing);
      state.voice.groupId = 'other';
      ofTheCall(state);
      await tester.pump();
      expect(inCall, findsOneWidget);
      state.voice.groupId = null;
      ofTheCall(state);
      await tester.pump();
      expect(inCall, findsNothing);

      // A name or its font learned elsewhere: said by nobody, so shown with whatever is said next.
      namesTurn++;
      final counts = await built(quiet, () async {
        ofTheCall(state);
        await tester.pump();
      });
      expect(counts, {'GroupRail': 1, 'MembersView': 1});

      final plus = find.descendant(of: find.byType(GroupRail), matching: find.byIcon(Icons.add));
      expect(tester.widget<Icon>(plus).color, defaultAccent);
      Appearance.instance.setAccent(const Color(0xFFEE3377));
      await tester.pump();
      expect(tester.widget<Icon>(plus).color, const Color(0xFFEE3377));

      state.showFriends = true;
      state.closeChannel();
      await frames(tester);
      expect(find.descendant(of: find.byType(HomeSidebar), matching: find.text('Friends')), findsOneWidget);
      AppLanguage.instance.value = const Locale('fr');
      await frames(tester, 3);
      expect(find.descendant(of: find.byType(HomeSidebar), matching: find.text('Amis')), findsOneWidget);
    });
  }, variant: windows);
}
