import 'package:destinova/device_heat.dart';
import 'package:destinova/memory_trim.dart';
import 'package:destinova/pictures.dart';
import 'package:destinova/visible_timer.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('adjacent timers share one clock and unsubscribe cleanly', (
    tester,
  ) async {
    final active = ValueNotifier(true);
    var a = 0;
    var b = 0;
    final first = VisibleTimer(active, const Duration(seconds: 1), () => a++);
    final second = VisibleTimer(active, const Duration(seconds: 1), () => b++);
    expect(VisibleTimer.activeClocks, 1);
    await tester.pump(const Duration(seconds: 2));
    expect((a, b), (2, 2));
    first.dispose();
    first.shown = false;
    first.shown = true;
    expect(first.running, isFalse);
    await tester.pump(const Duration(seconds: 2));
    expect((a, b), (2, 4));
    active.value = false;
    expect(VisibleTimer.activeClocks, 0);
    active.value = true;
    second.dispose();
    active.dispose();
    expect(VisibleTimer.activeClocks, 0);
  });

  testWidgets(
    'mobile budgets shrink after sustained backgrounding and recover after pressure',
    (tester) async {
      final cache = PaintingBinding.instance.imageCache;
      final old = cache.maximumSizeBytes;
      final pictures = Pictures.instance;
      MemoryTrim.start();
      addTearDown(() {
        DeviceHeat.state.value = 0;
        pictures.forget();
        cache.maximumSizeBytes = old;
      });
      final before = MemoryTrim.trimRequests.value;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump(const Duration(seconds: 19));
      expect(MemoryTrim.trimRequests.value, before);
      await tester.pump(const Duration(seconds: 1));
      expect(MemoryTrim.trimRequests.value, before + 1);
      expect(cache.maximumSizeBytes, 8 << 20);
      pictures.put('late', Uint8List(5 << 20));
      expect(pictures.keptBytes, 0);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      expect(cache.maximumSizeBytes, 40 << 20);
      tester.binding.handleMemoryPressure();
      expect(cache.maximumSizeBytes, 20 << 20);
      DeviceHeat.state.value = 2;
      await tester.pump(const Duration(minutes: 1));
      expect(cache.maximumSizeBytes, 20 << 20);
      DeviceHeat.state.value = 0;
      expect(cache.maximumSizeBytes, 40 << 20);
      expect(MemoryTrim.constrained, isFalse);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );
}
