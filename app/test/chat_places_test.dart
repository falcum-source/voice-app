import 'dart:convert';

import 'package:destinova/ui/picture_full.dart';
import 'package:destinova/chat_places.dart';
import 'package:destinova/ui/motion.dart';
import 'package:destinova/ui/window_active.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  const spot = (pixels: 122.0, oldest: 13, anchor: 'abc', top: -12.0);
  final key = ChatPlaces.key('base', 'user', 'channel');

  testWidgets('reading position survives a restart and stays account scoped', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final places = ChatPlaces();
    expect(places.read(prefs, key), isNull);
    places.record(prefs, key, spot, places.generation);
    expect(places.read(prefs, key), spot);
    expect(prefs.containsKey(ChatPlaces.storageKey), isFalse);
    await tester.pump(const Duration(seconds: 2));
    final next = ChatPlaces();
    expect(next.read(prefs, key), spot);
    expect(
      next.read(prefs, ChatPlaces.key('base', 'other', 'channel')),
      isNull,
    );
    expect(
      next.read(prefs, ChatPlaces.key('other', 'user', 'channel')),
      isNull,
    );
    next.record(prefs, key, null, next.generation);
    next.flush(prefs);
    expect(ChatPlaces().read(prefs, key), isNull);
  });

  testWidgets('scrolling is saved once, after it stops', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final places = ChatPlaces();
    var writes = 0;
    String? last;
    for (var i = 0; i < 600; i++) {
      places.record(prefs, key, (
        pixels: 100.0 + i,
        oldest: 13,
        anchor: null,
        top: 0.0,
      ), places.generation);
      await tester.pump(const Duration(milliseconds: 16));
      final now = prefs.getString(ChatPlaces.storageKey);
      if (now != last) writes++;
      last = now;
    }
    expect(writes, 0);
    await tester.pump(const Duration(seconds: 2));
    expect(ChatPlaces().read(prefs, key)!.pixels, 699);
  });

  testWidgets('malformed cache, retention and old widgets after logout', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({ChatPlaces.storageKey: 'not JSON'});
    final prefs = await SharedPreferences.getInstance();
    final places = ChatPlaces();
    expect(places.read(prefs, key), isNull);
    final old = places.generation;
    for (var i = 0; i < 40; i++) {
      places.record(prefs, '$i', spot, old);
    }
    places.flush(prefs);
    expect(ChatPlaces().read(prefs, '7'), isNull);
    expect(ChatPlaces().read(prefs, '8'), spot);
    places.record(prefs, key, spot, old);
    places.clear(prefs);
    places.record(prefs, key, spot, old);
    await tester.pump(const Duration(seconds: 3));
    expect(places.read(prefs, key), isNull);
    expect(prefs.containsKey(ChatPlaces.storageKey), isFalse);
  });

  test('decorative clock slows only on sustained overload, then recovers', () {
    final budget = EffectBudget();
    for (var i = 0; i < 24; i++) {
      budget.record(i == 0 ? 110000 : 8000);
    }
    expect(budget.reduced.value, isFalse);
    for (var i = 0; i < 24; i++) {
      budget.record(i % 4 == 0 ? 20000 : 8000);
    }
    expect(budget.reduced.value, isTrue);
    for (var i = 0; i < 95; i++) {
      budget.record(3000);
    }
    expect(budget.reduced.value, isTrue);
    budget.record(3000);
    expect(budget.reduced.value, isFalse);
  });

  testWidgets('brief reconnects do not flash a notice', (tester) async {
    const notice = MaterialApp(home: Scaffold(body: ReconnectNotice()));
    await tester.pumpWidget(notice);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Reconnecting…'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpWidget(notice);
    await tester.pump(const Duration(milliseconds: 550));
    expect(find.text('Reconnecting…'), findsOneWidget);
  });

  testWidgets('gallery skips hidden preloads and retries a failed prediction', (
    tester,
  ) async {
    final bytes = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAACUAAAAVCAIAAABOhrD5AAAAJklEQVR4nGM8ISfHQEfARE/LRu0btW/UvlH7Ru0btW/UvlH7qAAAHhgBLsVnFNAAAAAASUVORK5CYII=',
    );
    final calls = <int>[];
    final items = List.generate(
      3,
      (i) => PictureFullItem(() async {
        calls.add(i);
        if (i == 1 && calls.length == 1) return null;
        return bytes;
      }),
    );
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: Text('open'))),
    );
    final context = tester.element(find.text('open'));
    addTearDown(() => windowShown.value = true);
    windowShown.value = false;
    showPictureFull(context, bytes, gallery: items);
    await tester.pumpAndSettle();
    expect(calls, isEmpty);
    Navigator.of(tester.element(find.byTooltip('Next'))).pop();
    await tester.pumpAndSettle();
    windowShown.value = true;
    showPictureFull(tester.element(find.text('open')), bytes, gallery: items);
    await tester.pumpAndSettle();
    expect(calls, [1]);
    await tester.tap(find.byTooltip('Next'));
    await tester.pumpAndSettle();
    expect(calls, [1, 1, 2]);
    Navigator.of(tester.element(find.byTooltip('Next'))).pop();
    await tester.pumpAndSettle();
  });
}
