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

typedef _Sample = ({int heap, int messages, int bytes, int users});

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
  // The Flutter test cache can also contain LiveKit's two ChatMessage
  // classes after the language tests load the app. Measure our models only.
  final models = classes.where((c) => c['class']['library']?['uri'] == 'package:destinova/api.dart');
  final messages = models.singleWhere((c) => c['class']['name'] == 'ChatMessage');
  return (
    heap: profile['memoryUsage']['heapUsage'] as int,
    messages: messages['instancesCurrent'] as int,
    bytes: messages['bytesCurrent'] as int,
    users: models
        .where((c) => c['class']['name'] == 'User')
        .fold<int>(0, (total, c) => total + (c['instancesCurrent'] as int)),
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

List<User> _members(bool grouped) {
  final text = jsonEncode({
    'id': 'g',
    'name': 'Room',
    'inviteCode': 'code',
    'rooms': [],
    'members': [
      for (var i = 0; i < 3000; i++)
        {
          'id': 'member-$i',
          'username': 'person$i#0001',
          'status': i.isEven ? 'offline' : 'online',
          'roleIds': ['11111111-2222-3333-4444-555555555555', '11111111-2222-3333-4444-55555555555${i % 5}'],
        },
    ],
  });
  final json = jsonDecode(text) as Map<String, dynamic>;
  if (grouped) return Group.fromJson(json).members;
  final rows = json['members'] as List;
  return List.generate(rows.length, (i) => User.fromJson(rows[i] as Map<String, dynamic>));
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
    expect(closed.messages, empty.messages, reason: 'the cleared timeline should release the loaded rows');
    debugPrint('Empty history after clearing. ChatMessage objects ${closed.messages}.');

    // Keep all 3000 users live during sampling. Compare the same decoded
    // models with independent strings and with the normal group parser.
    for (final grouped in [false, true]) {
      final users = _members(grouped);
      final reading = await sample();
      expect(users.last.username, 'person2999#0001');
      expect(users.first.roleIds, hasLength(2));
      debugPrint(
        'Member list, grouped $grouped. User objects ${reading.users}, '
        'live Dart heap delta ${reading.heap - closed.heap} bytes.',
      );
    }
  });
}
