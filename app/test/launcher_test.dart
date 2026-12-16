import 'dart:async';

import 'package:destinova/main.dart' show UpdateScreen;
import 'package:destinova/ui/launch_wave.dart';
import 'package:destinova/ui/theme.dart';
import 'package:destinova/updater.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('launcher fits the compact window and distinguishes checking from opening', (tester) async {
    await tester.binding.setSurfaceSize(const Size(356, 372));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(const UpdateScreen(checking: true));
    expect(find.text('Checking for updates…'), findsOneWidget);
    expect(tester.getCenter(find.byType(LaunchWave)).dx, 178);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const UpdateScreen());
    expect(find.text('Launching…'), findsOneWidget);
    expect(find.byTooltip('Close'), findsOneWidget);
    expect(find.byTooltip('Maximise'), findsNothing);
  });

  testWidgets('both launch paths share glass and keep glows stable during downloads', (tester) async {
    final look = Appearance.instance;
    final original = (look.seeThrough, look.frosted, look.glassDarkness);
    addTearDown(() {
      look.seeThrough = original.$1;
      look.frosted = original.$2;
      look.setGlassDarkness(original.$3);
    });
    look.seeThrough = true;
    look.frosted = true;
    look.setGlassDarkness(.65);

    final tint = find.byWidgetPredicate((w) =>
        w is ColoredBox && w.color == Colors.black.withValues(alpha: look.seeThroughShade));
    final glows = find.byWidgetPredicate((w) =>
        w is DecoratedBox && w.decoration is BoxDecoration && (w.decoration as BoxDecoration).gradient is RadialGradient);
    await tester.pumpWidget(const UpdateScreen());
    expect(tint, findsOneWidget);
    expect(glows, findsNWidgets(3));
    look.setGlassDarkness(.3);
    await tester.pump();
    expect(tint, findsOneWidget);

    late void Function(double) report;
    final pending = Completer<String?>();
    await tester.pumpWidget(UpdateScreen(
      key: const ValueKey('download'),
      update: AvailableUpdate('1.0', Uri.parse('https://example.com/update'), 'ab' * 32),
      download: (_, progress) {
        report = progress;
        return pending.future;
      },
    ));
    expect(tint, findsOneWidget);
    final background = tester.widget(glows.first);
    report(.42);
    await tester.pump();
    expect(find.text('42%'), findsOneWidget);
    expect(tester.widget(glows.first), same(background));
    await tester.pumpWidget(const SizedBox.shrink());
    pending.complete(null);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('pulse stops when download progress is known or motion is disabled', (tester) async {
    Widget wave(double? value, {bool reduced = false}) => MediaQuery(
      data: MediaQueryData(disableAnimations: reduced),
      child: Center(child: LaunchWave(progress: value)),
    );
    await tester.pumpWidget(wave(null));
    expect(tester.binding.hasScheduledFrame, isTrue);
    await tester.pumpWidget(wave(.4));
    await tester.pumpAndSettle();
    await tester.pumpWidget(wave(.8));
    expect(tester.binding.hasScheduledFrame, isTrue);
    await tester.pumpAndSettle();
    await tester.pumpWidget(wave(null, reduced: true));
    await tester.pumpAndSettle();
    expect(tester.binding.hasScheduledFrame, isFalse);
  });
}
