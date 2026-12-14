import 'package:destinova/desktop.dart';
import 'package:destinova/memory_trim.dart';
import 'package:destinova/pictures.dart';
import 'package:destinova/ui/window_active.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'Windows trims only after sustained hiding and restores media budgets',
    (tester) async {
      final cache = PaintingBinding.instance.imageCache;
      final old = cache.maximumSizeBytes;
      final pictures = Pictures.instance;
      final before = MemoryTrim.trimRequests.value;
      watchWindowActive();
      MemoryTrim.start();
      addTearDown(() {
        Desktop.covered.value = false;
        pictures.forget();
        cache.maximumSizeBytes = old;
      });
      expect(cache.maximumSizeBytes, 24 << 20);
      final file = Uint8List(1 << 20);
      for (var i = 0; i < 30; i++) {
        pictures.put('photo$i', file);
      }
      expect(pictures.keptBytes, 20 << 20);
      final lifecycle = tester.binding.handleAppLifecycleStateChanged;
      lifecycle(AppLifecycleState.inactive);
      await tester.pump(const Duration(seconds: 21));
      expect(MemoryTrim.trimRequests.value, before);
      Desktop.covered.value = true;
      await tester.pump(const Duration(seconds: 19));
      Desktop.covered.value = false;
      await tester.pump(const Duration(seconds: 2));
      expect(MemoryTrim.trimRequests.value, before);
      Desktop.covered.value = true;
      await tester.pump(const Duration(seconds: 20));
      expect(MemoryTrim.trimRequests.value, before + 1);
      expect(cache.maximumSizeBytes, 8 << 20);
      expect(pictures.keptBytes, 4 << 20);
      expect(pictures.has('photo29'), isTrue);
      lifecycle(AppLifecycleState.hidden);
      Desktop.covered.value = false;
      await tester.pump(const Duration(seconds: 21));
      expect(MemoryTrim.trimRequests.value, before + 1);
      expect(MemoryTrim.constrained, isTrue);
      lifecycle(AppLifecycleState.inactive);
      lifecycle(AppLifecycleState.resumed);
      expect(cache.maximumSizeBytes, 24 << 20);
      expect(MemoryTrim.constrained, isFalse);
      pictures.put('new', file);
      expect(pictures.keptBytes, 5 << 20);
      lifecycle(AppLifecycleState.inactive);
      lifecycle(AppLifecycleState.hidden);
      await tester.pump(const Duration(seconds: 20));
      expect(MemoryTrim.trimRequests.value, before + 2);
      lifecycle(AppLifecycleState.inactive);
      lifecycle(AppLifecycleState.resumed);
      expect(cache.maximumSizeBytes, 24 << 20);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );
}
