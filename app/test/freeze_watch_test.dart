import 'package:destinova/api.dart';
import 'package:destinova/freeze_watch.dart';
import 'package:destinova/main.dart' show DestinovaApp;
import 'package:destinova/state.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('the freeze watch asks for frames only while the app is in front', (tester) async {
    const channel = MethodChannel('destinova/crashes');
    final sent = <Object?>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'alive') sent.add((call.arguments as Map)['drawnAgo']);
      return null;
    });
    void state(AppLifecycleState state) => tester.binding.handleAppLifecycleStateChanged(state);
    // The frames asked for by themselves over [seconds]; what was sent is left in [sent].
    Future<int> frames(int seconds) async {
      sent.clear();
      var asked = 0;
      for (var i = 0; i < seconds; i++) {
        await tester.binding.delayed(const Duration(seconds: 1));
        if (!SchedulerBinding.instance.hasScheduledFrame) continue;
        asked++;
        await tester.pump();
      }
      return asked;
    }

    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    try {
      state(AppLifecycleState.resumed);
      await tester.pump();
      FreezeWatch.start();
      expect(await frames(9), 3, reason: 'one every three seconds in front');
      expect(sent.first, isNull);
      expect(sent.skip(1), everyElement(isA<int>()));

      // Behind another window crash_windows.cpp never uses the answer: nothing is drawn for it, but the app still
      // says that its code runs.
      state(AppLifecycleState.inactive);
      await tester.pump();
      expect(await frames(10), 0);
      expect(sent, List.filled(10, null));

      // Back in front: asked for at the first tick, and judged from then on.
      state(AppLifecycleState.resumed);
      await tester.pump();
      expect(await frames(1), 1);
      expect(sent, [null]);
      expect(await frames(3), 1);
      expect(sent, everyElement(isA<int>()));

      state(AppLifecycleState.inactive);
      state(AppLifecycleState.hidden);
      expect(await frames(4), 0);
      expect(sent, List.filled(4, null));
      state(AppLifecycleState.inactive);
      state(AppLifecycleState.resumed);
    } finally {
      FreezeWatch.stop();
      debugDefaultTargetPlatformOverride = null;
    }
  });

  // Those frames also brought up what waits for the next one, in a window that shows beside the one in use.
  testWidgets('a popup the app opens by itself asks for its own frame behind another window', (tester) async {
    for (final name in ['FlutterWebRTC.Method', 'FlutterWebRTC.Event', 'destinova/audioRoutes', 'destinova/desktop']) {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        MethodChannel(name),
        (call) async => call.method == 'getSources' ? <String, Object>{'sources': <Object>[]} : null,
      );
    }
    SharedPreferences.setMockInitialValues({});
    final state = AppState(await SharedPreferences.getInstance(), Api('https://example.test'));
    addTearDown(state.dispose);
    final app = DestinovaApp(state);
    await tester.pumpWidget(app);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    addTearDown(() => tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed));
    await tester.pump(const Duration(seconds: 1));

    // Whatever else is still moving has to stop first.
    Future<void> still() async {
      for (var i = 0; i < 200 && tester.binding.hasScheduledFrame; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(tester.binding.hasScheduledFrame, isFalse);
    }

    Future<void> comesUp(VoidCallback ask, String text) async {
      await still();
      ask();
      expect(tester.binding.hasScheduledFrame, isTrue, reason: text);
      await tester.pump();
      await still();
      expect(find.text(text), findsOneWidget);
    }

    await comesUp(() => state.onNotice!('Your account is closed', ''), 'Your account is closed');
    await tester.tap(find.text('OK'));
    await comesUp(app.tellLeftAlone, 'You left voice');
    await tester.tap(find.text('OK'));
    state.voice.aloneLeaveAt.value = DateTime.now().add(const Duration(minutes: 1));
    await comesUp(app.askStillThere, 'Still there?');
    state.voice.aloneLeaveAt.value = null;
    await still();
  });
}
