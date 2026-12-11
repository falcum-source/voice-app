import 'package:destinova/ui/theme.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  // The gap under the message box and your bar, with 60 of the screen's bottom taken (an Android tablet's taskbar).
  Future<double> gapOn(WidgetTester tester, TargetPlatform platform) async {
    debugDefaultTargetPlatformOverride = platform;
    late double gap;
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(padding: EdgeInsets.only(bottom: 60)),
        child: Builder(
          builder: (context) {
            gap = bottomBarInset(context);
            return const SizedBox();
          },
        ),
      ),
    );
    debugDefaultTargetPlatformOverride = null;
    return gap;
  }

  testWidgets('Android: the message box stays above the navigation buttons or taskbar', (tester) async {
    expect(await gapOn(tester, TargetPlatform.android), 60);
  });

  testWidgets('iPhone and iPad: the message box sits low, just clear of the home indicator', (tester) async {
    expect(await gapOn(tester, TargetPlatform.iOS), closeTo(24, .001));
  });
}
