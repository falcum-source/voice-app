import 'package:destinova/ui/moderation_view.dart';
import 'package:destinova/ui/theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('moderators can scan, expand, search and filter the queue on a phone', (tester) async {
    tester.view.physicalSize = const Size(320, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final reports = [
      for (final name in ['Alex', 'Sam', 'Taylor'])
        <String, dynamic>{
          'id': name,
          'target': {'username': name, 'reports': 2},
          'at': 1000,
          'reason': name == 'Alex' ? 'Threats or violence' : 'Picture removed',
          'source': name == 'Alex' ? 'user' : 'auto',
          if (name == 'Alex') ...{'category': 'threats', 'content': 'Reported text', 'reporter': 'Casey'},
          if (name == 'Sam') 'appeal': {'at': 1100, 'text': 'Please check'},
          if (name == 'Taylor') ...{'resolvedAt': 1200, 'action': 'dismissed'},
        },
    ];
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(),
        home: Scaffold(
          body: ListView(
            padding: const EdgeInsets.all(16),
            children: [ReportQueue(reports, onDone: () {})],
          ),
        ),
      ),
    );
    expect(find.text('Open  2'), findsOneWidget);
    expect(find.text('Taylor'), findsNothing);
    expect(find.text('Reported text'), findsNothing);
    await tester.tap(find.text('Alex'));
    await tester.pumpAndSettle();
    expect(find.text('Reported text'), findsOneWidget);
    await tester.tap(find.text('Priority  1'));
    await tester.pumpAndSettle();
    expect(find.text('Sam'), findsNothing);
    await tester.enterText(find.byType(TextField), 'CASEY');
    await tester.pumpAndSettle();
    expect(find.text('Alex'), findsOneWidget);
    await tester.tap(find.byTooltip('Clear search'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Appeals  1'));
    await tester.pumpAndSettle();
    expect(find.text('Sam'), findsOneWidget);
    expect(find.text('Review actions'), findsNothing);
    await tester.tap(find.text('Handled  1'));
    await tester.pumpAndSettle();
    expect(find.text('Outcome · dismissed'), findsOneWidget);
    expect(find.text('Alex'), findsNothing);
  });
}
