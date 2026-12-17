import 'dart:ui' as ui;

import 'package:destinova/ui/theme.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('a frosted dialog follows desktop scaling at 1440p', (tester) async {
    final look = Appearance.instance;
    final previous = look.frosted;
    addTearDown(() {
      look.frosted = previous;
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    look.frosted = true;
    tester.view.physicalSize = const Size(2560, 1440);
    tester.view.devicePixelRatio = 1;
    await tester.pumpWidget(const MaterialApp(home: SizedBox(key: Key('home'))));
    showAppDialog<void>(
      context: tester.element(find.byKey(const Key('home'))),
      builder: (_) => const SizedBox(),
    );
    await tester.pumpAndSettle();

    for (final (scale, sigma) in [(1.0, 10.0), (1.25, 10.0), (1.5, 14 / 1.5), (2.0, 8.0)]) {
      tester.view.devicePixelRatio = scale;
      await tester.pumpAndSettle();
      final filter = tester.widget<BackdropFilter>(find.byType(BackdropFilter)).filter;
      expect(filter, ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma, tileMode: ui.TileMode.mirror));
    }
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('phone menus retain their original blur', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: SizedBox(key: Key('home'))));
    final context = tester.element(find.byKey(const Key('home')));
    expect(popupBlur(context, mobileSigma: 22), ui.ImageFilter.blur(sigmaX: 22, sigmaY: 22));
  }, variant: const TargetPlatformVariant({TargetPlatform.android, TargetPlatform.iOS}));
}
