import 'dart:collection';

import 'package:destinova/api.dart';
import 'package:destinova/app_usage.dart';
import 'package:destinova/chat.dart';
import 'package:destinova/live.dart';
import 'package:destinova/main.dart';
import 'package:destinova/state.dart';
import 'package:destinova/ui/chat_view.dart';
import 'package:destinova/ui/theme.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Live extends LiveWatch {
  _Live(super.api);
  late Future<String?> Function() refresh;
  @override
  void follow(String key, Future<String?> Function() refresh) => this.refresh = refresh;
}

class _Api extends Api {
  _Api() : super('http://localhost:1');
  @override
  Future<(Uint8List?, String?, bool)?> avatarStill(String username, {String? version}) async => (null, null, false);

  List<ChatMessage> batch = [];
  int read = 0;
  @override
  Future<ChannelPage> messages(String channelId, {int? before, String? mark}) async => ChannelPage(
    name: 'Room',
    messages: batch,
    more: batch.isNotEmpty && batch.first.seq > 1,
    mark: 'a',
    typing: [],
    reads: [],
    members: 2,
    readSeq: 4999,
  );
  @override
  Future<void> markRead(String channelId, int seq) async {
    read = seq;
  }

  @override
  Future<void> setTyping(String channelId, bool typing) async {}
}

ChatMessage message(int i, {bool mine = true, String? kind, bool deleted = false}) => ChatMessage(
  id: 'm$i',
  seq: i,
  userId: mine ? 'me' : 'other',
  username: mine ? 'me#0001' : 'other#0001',
  mine: mine,
  text: 'item $i',
  at: DateTime(2026, 1, 1, 0, i + (i >= 5000 ? 60 : 0)),
  kind: kind,
  deleted: deleted,
);

class _ReadCount extends ListBase<ChatMessage> {
  _ReadCount(this.rows);
  final List<ChatMessage> rows;
  int reads = 0;

  @override
  int get length => rows.length;
  @override
  set length(int value) => throw UnsupportedError('read only');
  @override
  ChatMessage operator [](int index) {
    reads++;
    return rows[index];
  }
  @override
  void operator []=(int index, ChatMessage value) => throw UnsupportedError('read only');
}

void main() {
  testWidgets('typing updates the composer without rebuilding messages and arrivals retain row state', (tester) async {
    for (final name in ['FlutterWebRTC.Method', 'FlutterWebRTC.Event', 'destinova/audioRoutes', 'destinova/desktop']) {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        MethodChannel(name),
        (call) async => call.method == 'getSources' ? <String, Object>{'sources': <Object>[]} : null,
      );
    }
    SharedPreferences.setMockInitialValues({});

    // Sample the same process before opening the chat and while it is on
    // screen. Both readings include the Flutter engine and test runner.
    Future<double?> sampleMemory() async {
      final usage = await tester.runAsync(() async {
        await readAppUsage();
        return readAppUsage();
      });
      return usage?.privateRamMb ?? usage?.memoryMb;
    }

    final before = await sampleMemory();
    final api = _Api();
    final state = AppState(await SharedPreferences.getInstance(), api);
    state.user = User('me', 'me#0001');
    final live = _Live(api);
    final chat = ChannelChat(api, 'channel', channelName: 'test', myId: 'me', myName: 'me#0001', live: live);
    addTearDown(chat.dispose);
    api.batch = [for (var i = 1; i < 5000; i++) message(i), message(5000, mine: false)];
    await live.refresh();
    await tester.pumpWidget(
      AppScope(
        state: state,
        child: MaterialApp(
          theme: buildTheme(),
          home: Scaffold(body: ChatView(state, chat, showHeader: false)),
        ),
      ),
    );
    await tester.pump(const Duration(seconds: 1));
    final last = find.byKey(const ValueKey('row:m5000'));
    final time = find.byKey(const ValueKey('time:m5000'));
    expect(chat.unreadCount, 1);
    expect(tester.getTopLeft(find.text('New messages')).dy, lessThan(tester.getTopLeft(time).dy));
    expect(tester.getTopLeft(time).dy, lessThan(tester.getTopLeft(last).dy));
    final element = tester.element(last);
    await tester.enterText(find.byType(TextField), 'hi');
    await tester.pump();
    expect(find.text('New messages'), findsNothing);
    expect(find.text('Send'), findsOneWidget);
    final row = tester.widget(last);
    await tester.enterText(find.byType(TextField), 'hi there');
    await tester.pump();
    expect(tester.widget(last), same(row));
    final active = await sampleMemory();
    if (before != null && active != null) {
      debugPrint('Flutter test process before opening chat ${before.toStringAsFixed(1)} MiB, '
          'typing with 5000 messages ${active.toStringAsFixed(1)} MiB.');
    }
    api.batch = [message(5000, mine: false), message(5001, kind: 'level', deleted: true), message(5002)];
    await live.refresh();
    await tester.pump();
    expect(chat.messages.length, 5001);
    expect(api.read, 5002);
    expect(tester.element(last), same(element));
    expect(find.byKey(const ValueKey('row:m5002')), findsOneWidget);
    expect(find.byKey(const ValueKey('row:m5001')), findsNothing);
    await tester.enterText(find.byType(TextField), '');
    await tester.pump();
    expect(find.byKey(const ValueKey('mic')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });

  test('receipts show the first DM read, names, count or everyone', () {
    final api = _Api();
    final chat = ChannelChat(api, 'id', channelName: 'room', myId: 'me', myName: 'Me', live: _Live(api));
    addTearDown(chat.dispose);
    final sent = message(3);
    chat.members = 6;
    chat.reads = [ReadMark('0', 'old', 2)];
    expect(chat.receiptFor(sent), 'Sent');
    chat.reads.add(ReadMark('1', 'one#1234', 3));
    expect(chat.receiptFor(sent), 'Seen by one');
    chat.members = 2;
    expect(chat.receiptFor(sent), 'Read');
    chat.members = 6;
    for (var i = 2; i <= 4; i++) {
      chat.reads.add(ReadMark('$i', 'user$i', 4));
    }
    expect(chat.receiptFor(sent), 'Seen by 4 people');
    chat.members = 5;
    expect(chat.receiptFor(sent), 'Seen by everyone');
  });

  test('recent replies use the sequence and confirm the ID across gaps, edits and pending sends', () async {
    final api = _Api();
    final live = _Live(api);
    final chat = ChannelChat(api, 'lookup', channelName: 'test', myId: 'me', myName: 'me#0001', live: live);
    addTearDown(chat.dispose);
    final rows = [for (var i = 1; i <= 20000; i++) message(2 * i), message(0)];
    final counted = _ReadCount(rows);
    chat.messages = counted;
    final targets = rows.sublist(19950, 20000);
    for (final m in targets) {
      expect(chat.messageById(m.id, m.seq), same(m));
    }
    final indexed = counted.reads;
    expect(indexed, lessThanOrEqualTo(18 * targets.length));
    counted.reads = 0;
    for (final m in targets) {
      expect(counted.where((x) => x.id == m.id).firstOrNull, same(m));
    }
    expect(counted.reads, 998775);
    debugPrint('Reply lookup, 50 recent targets in 20000 rows. Scanned ${counted.reads}, indexed $indexed reads.');

    // A reply may be restored from an old draft. Never trust a sequence
    // instead of the server ID, and always use the current message object.
    expect(chat.messageById('m10', 12), same(rows[4]));
    expect(chat.messageById('m10', null), same(rows[4]));
    expect(chat.messageById('m0', 0), same(rows.last));
    expect(chat.messageById('gone', 10), isNull);
    expect(chat.messageById('gone', 9), isNull);
    rows[4] = message(10)..text = 'edited';
    expect((await chat.replyMessage('m10', 10))?.text, 'edited');
    rows[4].deleted = true;
    expect(await chat.replyMessage('m10', 10), isNull);

    // Time ordinary Dart lists, separately from the counted fixture. Durations
    // vary between machines and are intentionally not a CI pass condition.
    chat.messages = rows;
    final scanned = <int>[], indexedTimes = <int>[];
    void sample(bool fast, int round) {
      var total = 0;
      final watch = Stopwatch()..start();
      for (final m in targets) {
        final found = fast
            ? chat.messageById(m.id, m.seq)
            : rows.where((x) => x.id == m.id).firstOrNull;
        total += found!.seq;
      }
      watch.stop();
      expect(total, 1997550);
      if (round >= 4) (fast ? indexedTimes : scanned).add(watch.elapsedMicroseconds);
    }

    for (var round = 0; round < 13; round++) {
      sample(round.isEven, round);
      sample(round.isOdd, round);
    }
    scanned.sort();
    indexedTimes.sort();
    debugPrint('Reply lookup, median per 50 in microseconds. Scan ${scanned[4]}, indexed ${indexedTimes[4]}.');
  });
}
