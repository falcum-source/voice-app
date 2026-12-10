// Settings → Profile shows thirty-odd moving card samples: ones scrolled out of sight must not keep redrawing.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:destinova/ui/card_styles.dart';

void main() {
  testWidgets('samples move only on screen', (tester) async {
    var rebuilds = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Material(
          child: SizedBox(
            height: 200,
            child: SingleChildScrollView(
              child: Column(
                children: [
                  const SizedBox(height: 3000),
                  Wrap(
                    children: [
                      for (final s in cardStyles)
                        CardStyleSample(style: s, banner: const Color(0xFF336699), selected: false, onTap: () {}),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(seconds: 2));
    debugOnRebuildDirtyWidget = (e, _) {
      if (e.widget is AnimatedBuilder) rebuilds++;
    };
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 34));
    }
    final off = rebuilds;
    await tester.drag(find.byType(SingleChildScrollView), const Offset(0, -3000));
    await tester.pump(const Duration(seconds: 1));
    rebuilds = 0;
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 34));
    }
    debugOnRebuildDirtyWidget = null;
    expect(off, 0);
    expect(rebuilds, greaterThan(0));
  });
}
