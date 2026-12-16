import 'package:destinova/api.dart';
import 'package:destinova/main.dart';
import 'package:destinova/state.dart';
import 'package:destinova/ui/home_screen.dart';
import 'package:destinova/ui/theme.dart';
import 'package:destinova/ui/tutorial.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _State extends Fake implements AppState {
  @override
  final groups = <GroupSummary>[];
  @override
  bool reconnecting = false;
  bool finished = false;
  @override
  Future<void> tutorialDone() async => finished = true;
}

Future<_State> _show(WidgetTester tester, Size size, {double scale = 1, bool tour = false}) async {
  final state = _State();
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    AppScope(
      state: state,
      child: MaterialApp(
        theme: buildTheme(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: Scaffold(
          body: tour
              ? Builder(
                  builder: (context) => TextButton(onPressed: () => showTutorial(context), child: const Text('Open')),
                )
              : const Padding(padding: EdgeInsets.only(left: 72, bottom: 60), child: NoGroupView()),
        ),
      ),
    ),
  );
  return state;
}

Future<void> _tap(WidgetTester tester, String label) async {
  final target = find.text(label);
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
}

void main() {
  for (final size in [const Size(320, 520), const Size(568, 280)]) {
    testWidgets('a server can be joined from the empty view on $size with larger text', (tester) async {
      await _show(tester, size, scale: 1.5);
      expect(tester.takeException(), isNull);
      await _tap(tester, 'Create or join a server');
      await _tap(tester, 'Join a server');
      expect(find.text('Invite link or code'), findsOneWidget);
      await _tap(tester, 'Cancel');
      expect(find.text('No servers yet'), findsOneWidget);
    });

    testWidgets('all tour controls and guidelines are reachable on $size with larger text', (tester) async {
      final state = await _show(tester, size, scale: 1.6, tour: true);
      await _tap(tester, 'Open');
      await _tap(tester, 'Next');
      await _tap(tester, 'Back');
      await _tap(tester, 'Skip');
      expect(state.finished, isFalse);
      expect(tester.widget<FilledButton>(find.byType(FilledButton)).onPressed, isNull);
      await _tap(tester, 'I’ll follow these guidelines');
      await _tap(tester, 'Let’s go');
      expect(state.finished, isTrue);
    });
  }
}
