import 'package:destinova/ui/screen_share.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  // A streaming button at [alignment] in an 800x600 window; tapping it opens the menu, and [picked] gets the answer.
  Future<void> open(WidgetTester tester, Alignment alignment, void Function(String?) picked) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: alignment,
            child: Builder(
              builder: (context) => IconButton(
                icon: const Icon(Icons.stop_screen_share_outlined),
                onPressed: () async => picked(await pickFromLiveMenu(context)),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byType(IconButton));
    await tester.pumpAndSettle();
  }

  testWidgets('The menu opens above the button, with stop first and the settings under it', (tester) async {
    await open(tester, Alignment.bottomLeft, (_) {});
    final button = tester.getRect(find.byType(IconButton));
    final stop = tester.getRect(find.text('Stop streaming'));
    final settings = tester.getRect(find.text('Change streaming settings'));
    expect(stop.bottom, lessThan(settings.top));
    expect(settings.bottom, lessThan(button.top));
    // Right above it, not somewhere up the window.
    expect(button.top - settings.bottom, lessThan(40));
  });

  testWidgets('A button at the top of the window: the menu opens below it instead', (tester) async {
    await open(tester, Alignment.topRight, (_) {});
    final button = tester.getRect(find.byType(IconButton));
    expect(tester.getRect(find.text('Stop streaming')).top, greaterThan(button.bottom));
    // Within the window.
    expect(tester.getRect(find.text('Change streaming settings')).right, lessThan(800));
  });

  testWidgets('Picking gives stop or settings; closing it gives nothing', (tester) async {
    String? got = 'unset';
    await open(tester, Alignment.bottomLeft, (p) => got = p);
    await tester.tap(find.text('Change streaming settings'));
    await tester.pumpAndSettle();
    expect(got, 'settings');

    await tester.tap(find.byType(IconButton));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Stop streaming'));
    await tester.pumpAndSettle();
    expect(got, 'stop');

    await tester.tap(find.byType(IconButton));
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(700, 100));
    await tester.pumpAndSettle();
    expect(got, null);
  });
}
