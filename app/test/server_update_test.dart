import 'dart:math';

import 'package:destinova/server_update.dart';
import 'package:destinova/ui/server_update_banner.dart';
import 'package:fake_async/fake_async.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('shows after the update notice until the server answers again', () {
    fakeAsync((clock) {
      var reachable = false, asked = 0;
      final notice = ServerUpdateNotice(() async {
        asked++;
        if (!reachable) throw Exception('down');
      }, random: Random(1));
      expect(notice.showing, isFalse);
      notice.started();
      expect(notice.showing, isTrue);
      clock.elapse(const Duration(seconds: 10));
      expect(notice.showing, isTrue);
      expect(asked, greaterThan(2));
      reachable = true;
      clock.elapse(const Duration(seconds: 4));
      expect(notice.showing, isFalse);
      final after = asked;
      clock.elapse(const Duration(minutes: 5));
      expect(asked, after);
      expect(clock.nonPeriodicTimerCount, 0);
      notice.dispose();
    });
  });

  test('never sticks: hides after the longest time even if the server stays away', () {
    fakeAsync((clock) {
      final notice = ServerUpdateNotice(() async => throw Exception('down'), random: Random(1));
      notice.started();
      clock.elapse(const Duration(seconds: 89));
      expect(notice.showing, isTrue);
      clock.elapse(const Duration(seconds: 2));
      expect(notice.showing, isFalse);
      clock.elapse(const Duration(seconds: 5));
      expect(clock.nonPeriodicTimerCount, 0);
      notice.dispose();
    });
  });

  test('shows for a moment at least, even when the new server is already there', () {
    fakeAsync((clock) {
      final notice = ServerUpdateNotice(() async {}, random: Random(1));
      notice.started();
      clock.elapse(const Duration(milliseconds: 1500));
      expect(notice.showing, isTrue);
      clock.elapse(const Duration(seconds: 2));
      expect(notice.showing, isFalse);
      notice.dispose();
    });
  });

  testWidgets('the banner appears only while the notice shows', (tester) async {
    final notice = ServerUpdateNotice(() async {}, random: Random(1));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: Stack(children: [ServerUpdateBanner(notice)])),
      ),
    );
    expect(find.text('Updating Destinova…'), findsNothing);
    notice.started();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Updating Destinova…'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Updating Destinova…'), findsNothing);
    notice.dispose();
  });
}
