import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

// The home page keeps its last layout while another page covers it (home_screen.dart). That relies on Flutter turning
// TickerMode off under an opaque page and back on when it shows again: this checks Flutter still does.
void main() {
  testWidgets('a page under another one has TickerMode off, and is built again when it shows', (tester) async {
    final notifier = ValueNotifier(0);
    var builds = 0;
    Widget? kept;
    final key = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: key,
        home: ListenableBuilder(
          listenable: notifier,
          builder: (context, _) {
            if (kept != null && !TickerMode.valuesOf(context).enabled) return kept!;
            builds++;
            return kept = Text('home ${notifier.value}');
          },
        ),
      ),
    );
    expect(builds, 1);
    notifier.value = 1;
    await tester.pump();
    expect(builds, 2);

    key.currentState!.push(MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('over'))));
    await tester.pumpAndSettle();
    final covered = builds;
    notifier.value = 2;
    await tester.pump();
    notifier.value = 3;
    await tester.pump();
    expect(builds, covered, reason: 'not built while covered');

    key.currentState!.pop();
    await tester.pumpAndSettle();
    expect(find.text('home 3'), findsOneWidget, reason: 'fresh as soon as it shows');
  });
}
