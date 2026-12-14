import 'package:destinova/api.dart';
import 'package:destinova/state.dart';
import 'package:destinova/ui/welcome_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _State extends Fake implements AppState {
  @override
  final Group group = Group(
    id: 's',
    name: 'Test squad',
    isOwner: true,
    inviteCode: 'test',
    rooms: [],
    members: [],
    channels: [
      TextChannel('1', 'general'),
      TextChannel('2', 'staff', viewRoles: ['admin']),
    ],
  );
}

void main() {
  testWidgets('a manager can preview a greeting with public channels only', (
    tester,
  ) async {
    final state = _State();
    await tester.pumpWidget(
      MaterialApp(home: WelcomeEditor(state, state.group)),
    );
    await tester.tap(find.byType(SwitchListTile));
    await tester.pumpAndSettle();
    expect(find.text('#staff'), findsNothing);
    await tester.enterText(find.byType(TextFormField).first, 'Hello squad!');
    await tester.enterText(find.byType(TextFormField).last, 'No spoilers.');
    await tester.ensureVisible(find.text('#general'));
    await tester.tap(find.text('#general'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Preview'));
    await tester.tap(find.text('Preview'));
    await tester.pumpAndSettle();
    expect(find.text('Welcome to Test squad'), findsOneWidget);
    expect(find.text('general'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('No spoilers.'),
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('Close preview'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
  });
}
