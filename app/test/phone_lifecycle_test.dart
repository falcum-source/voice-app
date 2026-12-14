import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:destinova/ui/window_active.dart';

void main() {
  testWidgets('iPhone: inactive keeps things moving, and a touch puts them back after a missed resume', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    try {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      watchWindowActive();
      expect(windowActive.value, isTrue);

      // Control Center pulled over the app: still on screen.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      expect(windowActive.value, isTrue);
      expect(windowShown.value, isTrue);

      // In the background: everything stops.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      expect(windowActive.value, isFalse);
      expect(windowShown.value, isFalse);

      // Back in front, but iOS never said so: the first touch gets things moving again.
      GestureBinding.instance.pointerRouter.route(const PointerDownEvent(pointer: 7, position: Offset(10, 10)));
      expect(windowActive.value, isTrue);
      expect(windowShown.value, isTrue);

      // A real change afterwards is followed again.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      expect(windowActive.value, isFalse);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      expect(windowActive.value, isTrue);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      expect(windowActive.value, isTrue);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}
