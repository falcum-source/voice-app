import 'dart:ui' show ImageFilter;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:destinova/perf_context.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});
  @override
  Widget build(BuildContext context) => Stack(
    children: [
      const Text('settings'),
      BackdropFilter(filter: ImageFilter.blur(sigmaX: 4, sigmaY: 4), child: const SizedBox()),
      const Offstage(child: _HiddenPicker()),
    ],
  );
}

class _RankPicker<T> extends StatelessWidget {
  const _RankPicker();
  @override
  Widget build(BuildContext context) => const SizedBox();
}

class _HiddenPicker extends StatelessWidget {
  const _HiddenPicker();
  @override
  Widget build(BuildContext context) => const SizedBox();
}

void main() {
  testWidgets('a reading says what is on screen, the input and the requests', (tester) async {
    final collector = PerfContextCollector.instance..start();
    PerfContextCollector.where = () => 'Server, text channel';
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: SettingsScreen())));
    collector.request('/api/channels/0123456789abcdef0123/messages?q=secret', 120, 4096);
    await tester.tap(find.text('settings'));
    final c = collector.take();
    collector.stop();
    expect(c.place, 'Server, text channel');
    expect(c.onScreen, contains('SettingsScreen'));
    expect(c.onScreen, isNot(contains('HiddenPicker')));
    expect(c.blurs, 1);
    expect(c.clicks, 1);
    expect(c.requests, 1);
    expect(c.slowestRequest!.path, '/api/channels/…/messages');
    expect(c.elements, greaterThan(10));
  });

  testWidgets('every reading names the screens the same way', (tester) async {
    final collector = PerfContextCollector.instance;
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: SettingsScreen())));
    final first = collector.take().onScreen;
    expect(collector.take().onScreen, first);
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: Column(children: [_RankPicker<int>(), _RankPicker<String>()]))),
    );
    for (var i = 0; i < 2; i++) {
      final now = collector.take().onScreen;
      expect(now.where((name) => name == 'RankPicker'), hasLength(1));
      expect(now, isNot(contains('SettingsScreen')));
    }
  });

  test('a request the server holds until there is news is counted, but is not the slow one', () {
    final collector = PerfContextCollector.instance..start();
    addTearDown(collector.stop);
    collector.take();
    collector.request('/api/live?w=%7B%22calls%22%3A%221%22%7D', 25120, 40);
    collector.request('/api/rooms/0123456789abcdef0123/music?mark=7', 25100, 20);
    collector.request('/api/calls?mark=abc', 25050, 20);
    collector.request('/api/groups/0123456789abcdef0123?mark=', 4200, 2048); // (an empty mark answers at once)
    collector.request('/api/dms', 3100, 1024);
    final c = collector.take();
    expect(c.requests, 5);
    expect(c.slowestRequest, (path: '/api/groups/…', ms: 4200, kb: 2));

    collector.request('/api/live?w=%7B%7D', 25000, 40);
    expect(collector.take().slowestRequest, isNull);
  });
}
