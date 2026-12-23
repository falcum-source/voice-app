import 'package:destinova/desktop.dart';
import 'package:destinova/ui/snowfall.dart';
import 'package:destinova/ui/theme.dart';
import 'package:destinova/ui/window_active.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('with effects moving behind other windows, a fully covered window stops them', (tester) async {
    watchWindowActive();
    final look = Appearance.instance;
    final old = (look.effectsOnlyInFront, look.snow, look.snowAlone);
    look
      ..effectsOnlyInFront = false
      ..snow = true
      ..snowAlone = true;
    final names = SlowClock(const Duration(seconds: 4), effect: true);
    var ticks = 0;
    void tick() => ticks++;
    names.addListener(tick);
    addTearDown(() {
      names.removeListener(tick);
      Desktop.covered.value = false;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      look
        ..effectsOnlyInFront = old.$1
        ..snow = old.$2
        ..snowAlone = old.$3;
    });
    await tester.pumpWidget(
      const MediaQuery(
        data: MediaQueryData(size: Size(800, 600)),
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: SeasonalOverlay(child: SizedBox.expand()),
        ),
      ),
    );

    // One second, at 60 refreshes: how often the sliding names' clock ticked, and in how many frames the snow moved.
    Future<(int, int)> second() async {
      ticks = 0;
      var snow = 0;
      for (var i = 0; i < 60; i++) {
        await tester.binding.delayed(const Duration(microseconds: 16667));
        if (!tester.binding.hasScheduledFrame) continue;
        final falling = find.descendant(of: find.byType(SeasonalOverlay), matching: find.byType(CustomPaint));
        if (tester.renderObjectList(falling).any((painted) => painted.debugNeedsPaint)) snow++;
        await tester.pump();
      }
      return (ticks, snow);
    }

    Future<void> state(AppLifecycleState state) async {
      tester.binding.handleAppLifecycleStateChanged(state);
      await tester.pump();
    }

    await state(AppLifecycleState.inactive);
    final (names1, snow1) = await second();
    expect([names1, snow1], everyElement(inInclusiveRange(29, 31)));
    Desktop.covered.value = true;
    await tester.pump();
    expect(await second(), (0, 0));
    Desktop.covered.value = false;
    final (names2, snow2) = await second();
    expect([names2, snow2], everyElement(inInclusiveRange(29, 31)));

    // Covered, then in front straight away.
    Desktop.covered.value = true;
    await second();
    await state(AppLifecycleState.resumed);
    Desktop.covered.value = false;
    expect((await second()).$2, inInclusiveRange(29, 31));

    await tester.pumpWidget(const SizedBox());
    names.removeListener(tick);
    // Nothing left listening once they're gone.
    Desktop.covered.value = true;
    expect(await second(), (0, 0));
    names.addListener(tick);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
}
