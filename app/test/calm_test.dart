// When something is on its way in or out (a page, a sheet, a dialog, a menu), and that whatever waits for the end of it
// is let go: right after it, and after 400 ms whatever happens.
import 'dart:async' show unawaited;

import 'package:destinova/calm.dart';
import 'package:destinova/device_heat.dart';
import 'package:destinova/ui/swipe_back.dart' show SwipeBackRoute, phonePages;
import 'package:destinova/ui/theme.dart' show Appearance, buildTheme;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  const phones = TargetPlatformVariant({TargetPlatform.iOS, TargetPlatform.android});
  const all = TargetPlatformVariant({TargetPlatform.iOS, TargetPlatform.android, TargetPlatform.windows});

  Future<NavigatorState> app(WidgetTester tester, {bool reduced = false}) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(400, 800);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      theme: buildTheme(),
      navigatorObservers: [Calm()],
      builder: (context, child) =>
          MediaQuery(data: MediaQuery.of(context).copyWith(disableAnimations: reduced), child: child!),
      home: const Scaffold(body: Text('home')),
    ));
    return tester.state(find.byType(Navigator));
  }

  Route<void> chat(String name) => SwipeBackRoute<void>(builder: (_) => Scaffold(body: Center(child: Text(name))));
  Route<void> page(String name) => MaterialPageRoute<void>(builder: (_) => Scaffold(body: Center(child: Text(name))));

  /// How many milliseconds something that comes now waits, on a screen that draws [hz] times a second.
  Future<int> waits(WidgetTester tester, {int hz = 120}) async {
    int? at;
    var step = 0;
    unawaited(Calm.still().then((_) => at = step * 1000 ~/ hz));
    await tester.binding.delayed(Duration.zero);
    while (at == null && step < hz) {
      step++;
      await tester.pump(Duration(microseconds: 1000000 ~/ hz));
      await tester.binding.delayed(Duration.zero);
    }
    expect(at, isNotNull, reason: 'it never goes on');
    return at!;
  }

  for (final hz in [60, 120]) {
    testWidgets('waits until the page, sheet or dialog is there, or gone ($hz Hz)', (tester) async {
      final nav = await app(tester);
      expect(Calm.moving, isFalse);
      expect(await waits(tester, hz: hz), 0);
      final phone = Theme.of(nav.context).platform != TargetPlatform.windows;
      for (final (name, open, comes, goes) in <(String, void Function(), int, int)>[
        ('a chat', () => nav.push(chat('a')), phone ? 265 : 220, 220),
        // (An iPhone's own way of coming in takes half a second, the last part of it a few pixels.)
        ('a page', () => nav.push(page('b')), phone ? 400 : 220, phone ? 400 : 220),
        ('a sheet', () => showModalBottomSheet<void>(context: nav.context, builder: (_) => const Text('c')), 250, 200),
        ('a dialog', () => showDialog<void>(context: nav.context, builder: (_) => const Text('d')), 150, 150),
      ]) {
        open();
        expect(Calm.moving, isTrue, reason: name);
        expect(await waits(tester, hz: hz), inInclusiveRange(comes - 20, comes + 60), reason: '$name comes');
        await tester.pumpAndSettle();
        expect(Calm.moving, isFalse, reason: name);
        nav.pop();
        expect(Calm.moving, isTrue, reason: name);
        expect(await waits(tester, hz: hz), inInclusiveRange(goes - 20, goes + 60), reason: '$name goes');
        await tester.pumpAndSettle();
        expect(Calm.moving, isFalse, reason: name);
        expect(await waits(tester, hz: hz), 0);
      }
    }, variant: all);
  }

  testWidgets('goes on after the frame that shows the page in its place, all that waited in the order they came', (
    tester,
  ) async {
    final nav = await app(tester);
    final there = GlobalKey();
    nav.push(SwipeBackRoute<void>(builder: (_) => SizedBox.expand(key: there)));
    final came = <(int, double)>[];
    for (var i = 0; i < 3; i++) {
      await tester.pump(const Duration(milliseconds: 40));
      unawaited(Calm.still().then((_) {
        final box = there.currentContext!.findRenderObject()! as RenderBox;
        came.add((i, box.localToGlobal(Offset.zero).dx));
      }));
    }
    expect(came, isEmpty);
    await tester.pumpAndSettle();
    expect(came, [(0, 0.0), (1, 0.0), (2, 0.0)]);
  }, variant: all);

  testWidgets('nothing keeps waiting for a page taken away halfway', (tester) async {
    final nav = await app(tester);
    Future<void> halfway(Route<void> route) async {
      nav.push(route);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));
      expect(Calm.moving, isTrue);
    }

    for (final make in [chat, page]) {
      final a = make('a');
      await halfway(a);
      nav.removeRoute(a);
      expect(await waits(tester), lessThan(40));
      expect(Calm.moving, isFalse);

      await halfway(make('a'));
      nav.push(make('b'));
      nav.popUntil((route) => route.isFirst);
      await tester.pumpAndSettle();
      expect(Calm.moving, isFalse);

      await halfway(make('c'));
      nav.pushReplacement(make('d'));
      await tester.pumpAndSettle();
      expect(Calm.moving, isFalse);

      await halfway(make('e'));
      nav.pushAndRemoveUntil(make('f'), (route) => route.isFirst);
      await tester.pumpAndSettle();
      expect(Calm.moving, isFalse);
      expect(await waits(tester), 0);
      nav.pop();
      await tester.pumpAndSettle();
    }

    // And with the whole navigator gone.
    await halfway(page('g'));
    var on = false;
    unawaited(Calm.still().then((_) => on = true));
    await tester.pumpWidget(const SizedBox());
    expect(Calm.moving, isFalse);
    await tester.pump(const Duration(milliseconds: 401));
    expect(on, isTrue);
  }, variant: all);

  testWidgets('a finger that holds a page halfway holds nothing up for long', (tester) async {
    final nav = await app(tester);
    for (final (route, from) in [(chat('a'), 100.0), (page('b'), 5.0)]) {
      nav.push(route);
      await tester.pumpAndSettle();
      final finger = await tester.startGesture(Offset(from, 300));
      for (var i = 0; i < 10; i++) {
        await finger.moveBy(const Offset(12, 0));
        await tester.pump(const Duration(milliseconds: 8));
      }
      expect(Calm.moving, isTrue);
      expect(await waits(tester), lessThanOrEqualTo(410));
      // Moving all the while: just the same.
      var on = false;
      unawaited(Calm.still().then((_) => on = true));
      for (var i = 0; i < 52; i++) {
        await finger.moveBy(Offset(i.isEven ? 3 : -3, 0));
        await tester.pump(const Duration(milliseconds: 8));
      }
      expect(on, isTrue);

      // Let go, it goes back to its place, and everything stands still again.
      await finger.moveBy(const Offset(-60, 0));
      await tester.pump(const Duration(milliseconds: 300));
      await finger.up();
      expect(await waits(tester), lessThan(410));
      await tester.pumpAndSettle();
      expect(Calm.moving, isFalse);
      expect(route.isActive, isTrue);

      // Swiped away.
      await tester.flingFrom(Offset(from, 300), const Offset(300, 0), 2000);
      expect(Calm.moving, isTrue);
      expect(await waits(tester), lessThan(410));
      await tester.pumpAndSettle();
      expect(Calm.moving, isFalse);
      expect(route.isActive, isFalse);
    }
    expect(phonePages.moving, isFalse);
  }, variant: phones);

  testWidgets('the app going out of sight halfway holds nothing up for long', (tester) async {
    final nav = await app(tester);
    nav.push(chat('a'));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(milliseconds: 50));
    var on = false;
    unawaited(Calm.still().then((_) => on = true));
    await tester.binding.delayed(const Duration(milliseconds: 390)); // no more frames
    expect(on, isFalse);
    await tester.binding.delayed(const Duration(milliseconds: 20));
    expect(on, isTrue);
    await tester.pumpAndSettle();
  }, variant: phones);

  testWidgets('what appears at once is nothing to wait for', (tester) async {
    Appearance.instance.frosted = true;
    addTearDown(() => Appearance.instance.frosted = false);
    final nav = await app(tester);
    nav.push(page('a'));
    await tester.pump();
    expect(Calm.moving, isFalse);
    expect(await waits(tester), 0);
  }, variant: all);

  testWidgets('a phone too hot to move pages has nothing to wait for', (tester) async {
    DeviceHeat.state.value = 3;
    addTearDown(() => DeviceHeat.state.value = 0);
    final nav = await app(tester, reduced: true);
    for (final route in [chat('a'), page('b')]) {
      nav.push(route);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 8));
      expect(Calm.moving, isFalse);
      expect(await waits(tester), 0);
      await tester.pumpAndSettle();
    }
  }, variant: phones);

  testWidgets('with less motion it is over in a moment', (tester) async {
    final nav = await app(tester, reduced: true);
    nav.push(page('a'));
    expect(await waits(tester), lessThan(500));
    await tester.pumpAndSettle();
    expect(Calm.moving, isFalse);
  }, variant: all);
}
