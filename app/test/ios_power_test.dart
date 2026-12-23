import 'package:destinova/audio_mode.dart';
import 'package:destinova/device_heat.dart';
import 'package:destinova/ui/window_active.dart';
import 'package:destinova/visible_timer.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import 'screen_refreshes.dart';

void main() {
  test('Android heat backs off at severe and recovers when the device cools', () {
    expect([0, 1, 2, 3, 4, 5, 6, 2, 0].map(DeviceHeat.androidLevel), [0, 1, 1, 2, 3, 3, 3, 1, 0]);
  });

  testWidgets('a hidden status panel wakes once and resumes its interval', (tester) async {
    final active = ValueNotifier(true);
    var ticks = 0;
    final timer = VisibleTimer(active, const Duration(seconds: 15), () => ticks++, refreshOnResume: true);
    active.value = false;
    await tester.pump(const Duration(minutes: 5));
    expect(ticks, 0);
    active.value = true;
    expect(ticks, 1);
    await tester.pump(const Duration(seconds: 15));
    expect(ticks, 2);
    timer.dispose();
    active.dispose();
  });

  test(
    'phone microphone drops both DeepFilterNet models at the first heat warning',
    () {
      addTearDown(() => DeviceHeat.state.value = 0);
      for (final thermal in [0, 1, 2, 3, 2, 1, 0]) {
        DeviceHeat.state.value = thermal;
        for (final selected in [standardNoiseEngine, 0, 1]) {
          expect(DeviceHeat.micEngine(selected), thermal >= 1 ? 1 : selected);
        }
      }
    },
  );

  testWidgets(
    'call UI timer stops when covered or backgrounded and never doubles on resume',
    (tester) async {
      final active = ValueNotifier(true);
      var ticks = 0;
      var pauses = 0;
      final timer = VisibleTimer(
        active,
        const Duration(milliseconds: 300),
        () => ticks++,
        onPause: () => pauses++,
      );
      await tester.pump(const Duration(milliseconds: 900));
      expect(ticks, 3);
      timer.shown = false;
      await tester.pump(const Duration(seconds: 5));
      active.value = false;
      timer.shown = true;
      await tester.pump(const Duration(seconds: 5));
      expect(ticks, 3);
      expect(pauses, 1);
      active.value = true;
      timer.shown = true;
      await tester.pump(const Duration(milliseconds: 600));
      expect(ticks, 5);
      active.value = false;
      expect(pauses, 2);
      timer.dispose();
      active.value = true;
      await tester.pump(const Duration(seconds: 1));
      expect(ticks, 5);
      active.dispose();
    },
  );

  testWidgets('iOS slows decorative clocks at serious heat and stops at critical', (tester) async {
    final clock = SlowClock(const Duration(seconds: 4), effect: true);
    var frames = 0;
    void frame() => frames++;
    clock.addListener(frame);
    addTearDown(() {
      clock.removeListener(frame);
      DeviceHeat.state.value = 0;
    });
    DeviceHeat.state.value = 2;
    await tester.pump();
    await tester.refresh(const Duration(seconds: 1));
    expect(frames, closeTo(10, 1));
    DeviceHeat.state.value = 3;
    final before = frames;
    await tester.refresh(const Duration(seconds: 1));
    expect(frames, before);
    DeviceHeat.state.value = 0;
    await tester.refresh(const Duration(milliseconds: 100));
    expect(frames, greaterThan(before));
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets('serious heat pauses decorative clocks until the phone cools', (
    tester,
  ) async {
    final clock = SlowClock(const Duration(seconds: 4), effect: true);
    var frames = 0;
    void frame() => frames++;
    clock.addListener(frame);
    addTearDown(() {
      clock.removeListener(frame);
      DeviceHeat.state.value = 0;
    });
    await tester.refresh(const Duration(milliseconds: 100));
    expect(frames, greaterThan(0));
    final before = frames;
    DeviceHeat.state.value = 2;
    await tester.refresh(const Duration(seconds: 1));
    DeviceHeat.state.value = 3;
    await tester.refresh(const Duration(seconds: 1));
    expect(frames, before);
    DeviceHeat.state.value = 1;
    await tester.refresh(const Duration(milliseconds: 100));
    expect(frames, greaterThan(before));
  });
}
