// What the home screen builds again when something happens: only what can show it, and always what does show it.
import 'package:destinova/state.dart';
import 'package:destinova/ui/home_screen.dart';
import 'package:destinova/ui/theme.dart' show Avatar;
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
}
