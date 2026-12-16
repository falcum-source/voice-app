import 'package:destinova/main.dart' show UpdateScreen;
import 'package:destinova/ui/launch_wave.dart';
import 'package:flutter/widgets.dart';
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
