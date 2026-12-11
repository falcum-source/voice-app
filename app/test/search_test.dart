// The search (Ctrl+F): picking a result with a real mouse click (button down, a few frames, button up) and with
// Enter opens it. A click once did nothing: every redraw made the rows anew, so the click lost its row.
import 'dart:async';

import 'package:destinova/api.dart';
import 'package:destinova/main.dart';
import 'package:destinova/state.dart';
import 'package:destinova/ui/message_search.dart';
import 'package:destinova/ui/settings_screen.dart';
import 'package:destinova/ui/theme.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<(AppState, BuildContext)> _app(WidgetTester tester) async {
  // The voice side starts with the app; its plugins aren't here in tests.
  for (final name in ['FlutterWebRTC.Method', 'FlutterWebRTC.Event', 'destinova/audioRoutes', 'destinova/desktop']) {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      MethodChannel(name),
      (call) async => call.method == 'getSources' ? <String, Object>{'sources': <Object>[]} : null,
    );
  }
  SharedPreferences.setMockInitialValues({});
  final state = AppState(await SharedPreferences.getInstance(), Api('http://localhost:1'));
  state.user = User('me', 'me#0001');
  state.friends = Friends([User('a', 'Smith#0001')], [], []);
  tester.view.physicalSize = const Size(1400, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  late BuildContext context;
  await tester.pumpWidget(
    AppScope(
      state: state,
      child: MaterialApp(
        theme: buildTheme(),
        home: Builder(
          builder: (c) {
            context = c;
            return const Scaffold(body: SizedBox.expand());
          },
        ),
      ),
    ),
  );
  return (state, context);
}

Future<void> _frames(WidgetTester tester, [int n = 6]) async {
  for (var i = 0; i < n; i++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
}

void main() {
  testWidgets('a mouse click on a result opens it', (tester) async {
    final (state, context) = await _app(tester);
    unawaited(showMessageSearch(context, state, null));
    await _frames(tester);
    await tester.enterText(find.byType(TextField), 'appear');
    await _frames(tester);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: tester.getCenter(find.text('Appearance').last));
    await _frames(tester);
    expect(tester.binding.hasScheduledFrame, isFalse, reason: 'a resting mouse shouldn\'t keep redrawing');
    await mouse.down(tester.getCenter(find.text('Appearance').last));
    await _frames(tester, 3);
    await mouse.up();
    await _frames(tester);
    expect(find.byType(AppearanceSettings), findsOneWidget);
    await mouse.removePointer();
  });

  testWidgets('Enter opens the top hit', (tester) async {
    final (state, context) = await _app(tester);
    var closed = false;
    unawaited(showMessageSearch(context, state, null).whenComplete(() => closed = true));
    await _frames(tester);
    await tester.enterText(find.byType(TextField), 'appea');
    await _frames(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await _frames(tester);
    expect(closed, isTrue, reason: 'Enter closes the search');
    expect(find.byType(AppearanceSettings), findsOneWidget);
    // The search is closed but still fading out (its closing animation is longer than these frames since the
    // smoother slide-in): its text box is gone once that's over.
    await _frames(tester);
    expect(find.byType(TextField), findsNothing);
  });
}
