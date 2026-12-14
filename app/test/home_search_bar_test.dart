// The search bar beside the @ button in Home's header: it opens the search the shortcut opens, and the @ button
// carries no count (the servers already show theirs).

import 'package:destinova/api.dart';
import 'package:destinova/main.dart';
import 'package:destinova/state.dart';
import 'package:destinova/ui/dms_view.dart';
import 'package:destinova/ui/theme.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<AppState> _home(WidgetTester tester, double width) async {
  for (final name in ['FlutterWebRTC.Method', 'FlutterWebRTC.Event', 'destinova/audioRoutes', 'destinova/desktop']) {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      MethodChannel(name),
      (call) async => call.method == 'getSources' ? <String, Object>{'sources': <Object>[]} : null,
    );
  }
  SharedPreferences.setMockInitialValues({});
  final state = AppState(await SharedPreferences.getInstance(), Api('http://localhost:1'));
  state.user = User('me', 'me#0001');
  tester.view.physicalSize = const Size(1400, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    AppScope(
      state: state,
      child: MaterialApp(
        theme: buildTheme(),
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(width: width, height: 600, child: HomeSidebar(state)),
          ),
        ),
      ),
    ),
  );
  return state;
}

Future<void> _frames(WidgetTester tester, [int n = 8]) async {
  for (var i = 0; i < n; i++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
}

void main() {
  testWidgets('the search bar opens the search', (tester) async {
    await _home(tester, 300);
    expect(find.text('Search'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    final bar = tester.getTopLeft(find.text('Search'));
    await tester.tap(find.text('Search'));
    await _frames(tester);
    expect(find.byType(TextField), findsOneWidget);
    // It opens where the bar is, at the top left, not in the middle as Ctrl+F's does.
    final field = tester.getTopLeft(find.byType(TextField));
    expect((field.dy - bar.dy).abs(), lessThan(30));
    expect(field.dx, lessThan(300));
    expect(tester.takeException(), isNull);
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('a narrow column shows only the search icon', (tester) async {
    await _home(tester, 180);
    expect(find.text('Search'), findsNothing);
    expect(find.byIcon(Icons.search), findsOneWidget);
    expect(find.byIcon(Icons.alternate_email), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('the @ button has no count', (tester) async {
    await _home(tester, 300);
    expect(find.ancestor(of: find.byIcon(Icons.alternate_email), matching: find.byType(Badge)), findsNothing);
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('the bar grows with the column', (tester) async {
    await _home(tester, 300);
    final narrow = tester.getSize(find.ancestor(of: find.text('Search'), matching: find.byType(InkWell))).width;
    await _home(tester, 600);
    await tester.pump();
    final wide = tester.getSize(find.ancestor(of: find.text('Search'), matching: find.byType(InkWell))).width;
    expect(wide, greaterThan(narrow + 250));
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('pressed, the bar widens over the whole header and shrinks back when closed', (tester) async {
    await _home(tester, 400);
    final bar = find.ancestor(of: find.text('Search'), matching: find.byType(InkWell)).first;
    final before = tester.getSize(bar).width;
    await tester.tap(find.text('Search'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    // Across the header, over the title and the @ button (8 each side).
    expect(tester.getSize(bar).width, closeTo(400 - 16, 1));
    await _frames(tester);
    expect(find.byType(TextField), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await _frames(tester, 12);
    expect(find.byType(TextField), findsNothing);
    expect(tester.getSize(bar).width, closeTo(before, 1));
    expect(find.text('Home'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
