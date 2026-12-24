// Moving a channel with the mouse, for those who can: a click is never taken for it, however fast the mouse goes on.
import 'package:destinova/state.dart';
import 'package:destinova/ui/home_screen.dart' show RoomsPanel;
import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'home_server.dart';

void main() {
  Future<void> channels(WidgetTester tester, Future<void> Function(AppState state, HomeServer server) test) async {
    final server = HomeServer(channels: 8);
    server.group['permissions'] = ['manage_channels'];
    server.also['/api/groups/team/layout'] = () => {'group': server.group};
    await withHome(tester, server, (state) async {
      await frames(tester, 20);
      await test(state, server);
    });
  }

  Finder channel(int i) => find.descendant(of: find.byType(RoomsPanel), matching: find.text('channel$i'));
  int moves(HomeServer server) => server.asked.where((path) => path.endsWith('/layout')).length;

  /// Presses channel [i], moves the mouse [by] within [time] and lets go.
  Future<void> press(WidgetTester tester, int i, Offset by, Duration time) async {
    final mouse = await tester.startGesture(tester.getCenter(channel(i)), kind: PointerDeviceKind.mouse);
    const steps = 5;
    for (var step = 0; step < steps; step++) {
      await tester.pump(time ~/ steps);
      await mouse.moveBy(by / steps.toDouble());
    }
    await mouse.up();
    await frames(tester, 40);
  }

  testWidgets('a click while the mouse goes on down or up the list moves no channel', (tester) async {
    await channels(tester, (state, server) async {
      for (final (i, down) in [(2, 25.0), (3, 60.0), (5, 200.0), (6, -25.0), (5, -110.0)]) {
        await press(tester, i, Offset(3, down), const Duration(milliseconds: 90));
        expect(moves(server), 0, reason: '$down px');
      }
    });
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('a click with an unsteady hand opens the channel', (tester) async {
    await channels(tester, (state, server) async {
      for (final (i, by) in [(3, const Offset(2, 1)), (4, const Offset(6, 4)), (5, const Offset(0, -12))]) {
        await press(tester, i, by, const Duration(milliseconds: 90));
        expect(state.chat?.channelId, 'c$i', reason: '$by');
        expect(moves(server), 0);
      }
    });
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('a channel held with the mouse still goes where it is dropped', (tester) async {
    await channels(tester, (state, server) async {
      List<String> order() => ([for (var i = 0; i < 8; i++) i]
            ..sort((a, b) => tester.getCenter(channel(a)).dy.compareTo(tester.getCenter(channel(b)).dy)))
          .map((i) => 'c$i')
          .toList();
      expect(order().take(4), ['c0', 'c1', 'c2', 'c3']);
      final step = tester.getCenter(channel(2)).dy - tester.getCenter(channel(1)).dy;

      // Moved at once and held there: it comes along as soon as it's clear that it's held, without another move.
      final row = tester.getCenter(channel(1)).dy;
      final mouse = await tester.startGesture(tester.getCenter(channel(1)), kind: PointerDeviceKind.mouse);
      await tester.pump(const Duration(milliseconds: 30));
      await mouse.moveBy(Offset(0, step * 2));
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.getCenter(find.text('channel1')).dy, moreOrLessEquals(row, epsilon: 1));
      await tester.pump(const Duration(milliseconds: 50));
      await frames(tester, 20);
      expect(tester.getCenter(find.text('channel1')).dy, moreOrLessEquals(row + step * 2, epsilon: 2));
      await mouse.up();
      await frames(tester, 40);
      expect(moves(server), 1);

      // Held first and moved after: as it always was, from the first pixels on.
      await tester.pump(const Duration(seconds: 1));
      final held = await tester.startGesture(tester.getCenter(channel(5)), kind: PointerDeviceKind.mouse);
      await tester.pump(const Duration(milliseconds: 400));
      final from = tester.getCenter(channel(5)).dy;
      await held.moveBy(const Offset(0, -4));
      await tester.pump();
      await held.moveBy(const Offset(0, -4));
      await tester.pump();
      expect(tester.getCenter(find.text('channel5')).dy, moreOrLessEquals(from - 8, epsilon: 1));
      await held.moveBy(Offset(0, -step * 2));
      await frames(tester, 20);
      await held.up();
      await frames(tester, 40);
      expect(moves(server), 2);
    });
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
}
