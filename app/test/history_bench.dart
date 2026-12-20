// Run on its own with flutter test --enable-vmservice -r expanded test/history_bench.dart.
// Only this benchmark asks the local test VM to collect before comparing live objects.
import 'dart:convert';
import 'dart:developer' show Service;
import 'dart:io';
import 'dart:isolate';

import 'package:destinova/api.dart';
import 'package:destinova/ui/chat_timeline.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

typedef _Sample = ({int heap, int messages, int bytes});

Future<_Sample> _sample(HttpClient client) async {
  final uri = (await Service.getInfo()).serverUri;
  if (uri == null || InternetAddress.tryParse(uri.host)?.isLoopback != true) {
    throw StateError('Run the benchmark with --enable-vmservice on localhost');
  }
  final endpoint = uri.resolve('getAllocationProfile').replace(
    queryParameters: {'isolateId': Service.getIsolateId(Isolate.current)!, 'gc': 'true'},
  );
  final response = await (await client.getUrl(endpoint)).close();
  final data = jsonDecode(await utf8.decoder.bind(response).join()) as Map;
  final profile = data['result'] as Map;
  final classes = (profile['members'] as List).cast<Map>();
  final messages = classes.singleWhere((c) => c['class']['name'] == 'ChatMessage');
  return (
    heap: profile['memoryUsage']['heapUsage'] as int,
    messages: messages['instancesCurrent'] as int,
    bytes: messages['bytesCurrent'] as int,
  );
}

// Decode real JSON in 50-row pages. Only the models outlive each page.
List<ChatMessage> _page(int start) {
  final text = jsonEncode({
    'channel': {'kind': 'server', 'name': 'Room'},
    'messages': [
      for (var i = start; i < start + 50; i++)
        {
          'id': 'message-$i',
          'seq': i,
          'userId': 'member-${i % 5}',
          'username': 'person${i % 5}#0001',
          'mine': i % 5 == 0,
          'text': 'A normal chat message $i',
          'at': 1767225600000 + 30000 * i,
          'reactions': [],
        },
    ],
  });
  return ChannelPage.fromJson(jsonDecode(text) as Map<String, dynamic>).messages;
}

void main() {
  // Create the loopback client before the widget binding installs its HTTP mock.
  final client = HttpClient()..findProxy = (_) => 'DIRECT';
  testWidgets('measure the live heap with a mounted chat history', (tester) async {
    addTearDown(() => client.close(force: true));
    final controller = ScrollController();
    addTearDown(controller.dispose);

    Future<void> mount(int count) async {
      final rows = [for (var i = 1; i <= count; i += 50) ..._page(i)];
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: ChatTimeline(
            controller: controller,
            messages: rows,
            firstUnread: null,
            divider: const SizedBox.shrink(),
            typing: const SizedBox.shrink(),
            oldest: const SizedBox.shrink(),
            messageBuilder: (_, key) => SizedBox(key: key, height: 48),
            timeBuilder: (_, key) => SizedBox(key: key, height: 20),
          ),
        ),
      );
      await tester.pump();
      if (count > 0) expect(find.byKey(ValueKey('row:message-$count')), findsOneWidget);
    }

    Future<_Sample> sample() async => (await tester.runAsync(() => _sample(client)))!;
    await mount(1000);
    await sample(); // Warm the layout, JSON decoder and profiler.
    await mount(0);
    final empty = await sample();
    for (final count in [5000, 20000]) {
      await mount(count);
      final active = await sample();
      expect(active.messages, greaterThanOrEqualTo(count));
      debugPrint(
        'Mounted history $count rows. Live Dart heap delta ${active.heap - empty.heap} bytes. '
        'ChatMessage objects ${active.messages}, shallow bytes ${active.bytes}.',
      );
    }
    await mount(0);
    final closed = await sample();
    debugPrint('Empty history after unmount. ChatMessage objects ${closed.messages}.');
  });
}
