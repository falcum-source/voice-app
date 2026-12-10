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
}
