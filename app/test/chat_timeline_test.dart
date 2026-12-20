import 'dart:collection';

import 'package:destinova/api.dart';
import 'package:destinova/message_history.dart';
import 'package:destinova/ui/chat_timeline.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

ChatMessage message(int id, {int? minute, bool hidden = false}) => ChatMessage(
  id: 'm$id',
  seq: id,
  userId: 'u',
  username: 'name',
  mine: false,
  text: 'message',
  at: DateTime(2026, 1, 1, 0, minute ?? id),
  kind: hidden ? 'level' : null,
  deleted: hidden,
);

class _TimedMessage extends ChatMessage {
  _TimedMessage(int i)
    : super(id: 'm$i', seq: i, userId: 'u', username: 'name', mine: false, text: 'message', at: DateTime(2026, 1, 1, 0, i));

  int reads = 0;
  @override
  DateTime get at {
    reads++;
    return super.at;
  }
}

class _History extends ListBase<ChatMessage> {
  _History(this.items);
  final List<ChatMessage> items;
  int reads = 0;
  @override
  int get length => items.length;
  @override
  set length(int value) => items.length = value;
  @override
  ChatMessage operator [](int i) {
    reads++;
    return items[i];
  }

  @override
  void operator []=(int i, ChatMessage value) => items[i] = value;
}

void main() {
  late ScrollController controller;
  late GlobalKey divider;
  late List<int> builds;

  setUp(() {
    controller = ScrollController();
    addTearDown(controller.dispose);
    divider = GlobalKey();
    builds = [];
  });

  Widget timeline(List<ChatMessage> messages, {ChatMessage? first}) =>
      Directionality(
        textDirection: TextDirection.ltr,
        child: ChatTimeline(
          controller: controller,
          messages: messages,
          firstUnread: first,
          divider: SizedBox(key: divider, height: 20),
          typing: const SizedBox(height: 10),
          oldest: const SizedBox(height: 30),
          messageBuilder: (i, key) {
            builds.add(messages[i].seq);
            return StatefulBuilder(
              key: key,
              builder: (_, _) => const SizedBox(height: 60),
            );
          },
          timeBuilder: (_, key) => SizedBox(key: key, height: 20),
        ),
      );

  testWidgets(
    'unchanged history is not rescanned and notice deletion refreshes positions',
    (tester) async {
      final history = _History(
        List.generate(20000, (i) => message(i + 1, hidden: i == 19999)),
      );
      await tester.pumpWidget(timeline(history));
      expect(find.byKey(const ValueKey('row:m20000')), findsNothing);
      history.reads = 0;
      await tester.pumpWidget(timeline(history));
      expect(history.reads, lessThan(100));
      history.last.deleted = false;
      await tester.pumpWidget(timeline(history));
      expect(find.byKey(const ValueKey('row:m20000')), findsOneWidget);
      await tester.pumpWidget(timeline(history, first: history.last));
      expect(find.byKey(divider), findsOneWidget);
    },
  );

  testWidgets('moving and clearing unread on the first keystroke keep both sides of the divider', (tester) async {
    final history = _History(List.generate(20000, (i) => message(i + 1)));
    final first = history[19998];
    final moved = history.last;
    await tester.pumpWidget(timeline(history, first: first));
    final above = find.byKey(const ValueKey('row:m19998'));
    final below = find.byKey(const ValueKey('row:m20000'));
    final a = tester.state(above), b = tester.state(below);
    expect(find.byKey(divider), findsOneWidget);
    history.reads = 0;
    await tester.pumpWidget(timeline(history, first: moved));
    expect(history.reads, lessThan(100));
    expect(tester.state(above), same(a));
    expect(tester.state(below), same(b));
    expect(tester.getTopLeft(find.byKey(divider)).dy, lessThan(tester.getTopLeft(below).dy));
    history.reads = 0;
    await tester.pumpWidget(timeline(history));
    expect(history.reads, lessThan(100));
    expect(find.byKey(divider), findsNothing);
    expect(tester.state(above), same(a));
    expect(tester.state(below), same(b));
    await tester.pumpWidget(timeline(history, first: message(20000)));
    expect(find.byKey(divider), findsNothing, reason: 'an old object with the same ID is not in this history');
  });

  testWidgets('selection reuses row positions and rejects stale or local IDs', (tester) async {
    final history = _History(List.generate(20000, (i) => message(i + 1)));
    history.last.localId = 'outgoing';
    await tester.pumpWidget(timeline(history, first: history[15000]));
    final state = tester.state<ChatTimelineState>(find.byType(ChatTimeline));
    history.reads = 0;
    for (var i = 19950; i < 20000; i++) {
      expect(state.messageIndex(history, 'm$i'), i - 1);
    }
    expect(history.reads, 50);
    expect(state.messageIndex(history, 'outgoing'), isNull);
    expect(state.messageIndex(history, 'missing'), isNull);
    expect(state.messageIndex([], 'm19999'), isNull);
    final earlier = [message(0), ...history];
    expect(state.messageIndex(earlier, 'm19999'), isNull);
    await tester.pumpWidget(timeline(earlier));
    expect(state.messageIndex(earlier, 'm19999'), 19999);
  });

  testWidgets(
    'a long chat builds only nearby rows and keeps their state on arrival',
    (tester) async {
      final history = List.generate(2000, (i) => message(i + 1));
      await tester.pumpWidget(timeline(history));
      expect(builds.length, lessThan(30));
      expect(builds.first, 2000);
      final row = find.byKey(const ValueKey('row:m2000'));
      final state = tester.state(row);
      builds.clear();
      await tester.pumpWidget(timeline([...history, message(2001)]));
      expect(tester.state(row), same(state));
      expect(builds, contains(2001));
      expect(builds.length, lessThan(30));
      controller.jumpTo(2400);
      await tester.pump();
      expect(builds.any((i) => i < 1970), isTrue);
    },
  );

  testWidgets(
    'refreshing the newest page keeps older timestamps and mounted row identities',
    (tester) async {
      final older = List.generate(2000, (i) => _TimedMessage(i + 1));
      final last = message(2001, minute: 2040);
      final hidden = message(2002, hidden: true);
      await tester.pumpWidget(timeline([...older, last, hidden], first: older.last));
      final row = find.byKey(const ValueKey('row:m2001'));
      final time = find.byKey(const ValueKey('time:m2001'));
      final state = tester.state(row);
      final line = tester.element(find.byKey(divider));
      expect(time, findsOneWidget);
      expect(find.byKey(const ValueKey('row:m2002')), findsNothing);
      for (final m in older) {
        m.reads = 0;
      }
      final replacement = message(2001);
      final confirmed = message(2003, minute: 2040)..localId = 'sending';
      await tester.pumpWidget(timeline([...older, replacement, confirmed], first: older.last));
      expect(tester.state(row), same(state));
      expect(time, findsNothing);
      expect(tester.element(find.byKey(divider)), same(line));
      expect(find.byKey(const ValueKey('row:sending')), findsOneWidget);
      expect(find.byKey(const ValueKey('time:sending')), findsOneWidget);
      expect(older.take(1900).any((m) => m.reads > 0), isFalse);
      hidden.deleted = false;
      await tester.pumpWidget(timeline([...older, replacement], first: older.last));
      expect(find.byKey(const ValueKey('row:sending')), findsNothing);
      expect(tester.state(row), same(state));
      expect(older.take(1900).any((m) => m.reads > 0), isFalse);
      await tester.pumpWidget(timeline([...older, replacement, hidden], first: older.last));
      expect(find.byKey(const ValueKey('row:m2002')), findsOneWidget);
    },
  );

  testWidgets('multiple tail updates between frames only reuse the unchanged prefix', (tester) async {
    final first = List.generate(2050, (i) => message(i + 1));
    final a = replaceMessageTail(first, 2048, [message(2049), message(2050)]);
    await tester.pumpWidget(timeline(a));
    final kept = find.byKey(const ValueKey('row:m2047'));
    final state = tester.state(kept);
    final b = replaceMessageTail(a, 2047, [message(2051, minute: 2100)]);
    final c = replaceMessageTail(b, b.length, [message(2052, minute: 2102)]);
    await tester.pumpWidget(timeline(c));
    expect(tester.state(kept), same(state));
    expect(find.byKey(const ValueKey('row:m2048')), findsNothing);
    expect(find.byKey(const ValueKey('time:m2051')), findsOneWidget);
    expect(find.byKey(const ValueKey('row:m2052')), findsOneWidget);
    expect(tester.state<ChatTimelineState>(find.byType(ChatTimeline)).messageIndex(c, 'm2048'), isNull);
  });

  testWidgets('UTC midnight, exact time gaps and hidden notices keep calendar boundaries', (tester) async {
    ChatMessage row(int id, DateTime at, {bool hidden = false}) => ChatMessage(
      id: 'm$id',
      seq: id,
      userId: 'u',
      username: 'name',
      mine: false,
      text: 'message',
      at: at,
      kind: hidden ? 'level' : null,
      deleted: hidden,
    );
    final midnight = DateTime.utc(1970);
    final rows = [
      row(1, midnight.subtract(const Duration(milliseconds: 1))),
      row(2, midnight),
      row(3, midnight.add(chatTimeGap)),
      row(4, midnight.add(const Duration(hours: 1, milliseconds: 1))),
      row(5, DateTime.utc(2024, 2, 29, 23, 58), hidden: true),
      row(6, DateTime.utc(2024, 2, 29, 23, 59)),
      row(7, DateTime.utc(2024, 3)),
    ];
    await tester.pumpWidget(timeline(rows));
    for (final id in [1, 2, 4, 7]) {
      expect(find.byKey(ValueKey('time:m$id')), findsOneWidget);
    }
    for (final id in [3, 5, 6]) {
      expect(find.byKey(ValueKey('time:m$id')), findsNothing);
    }
  });

  testWidgets(
    'timestamps and unread divider follow the right message across pagination',
    (tester) async {
      final a = message(1, minute: 1409);
      final b = message(2, minute: 1439);
      final c = message(3, minute: 1440);
      final d = message(4, minute: 1471);
      final hidden = message(5, minute: 1550, hidden: true);
      await tester.pumpWidget(timeline([b, c, d, hidden], first: c));
      Finder time(int id) => find.byKey(ValueKey('time:m$id'));
      expect(time(2), findsOneWidget);
      expect(time(3), findsOneWidget);
      expect(time(4), findsOneWidget);
      expect(builds, [4, 3, 2]);
      final before = tester.element(time(3));
      await tester.pumpWidget(timeline([a, b, c, d, hidden], first: c));
      expect(time(1), findsOneWidget);
      expect(time(2), findsNothing);
      expect(tester.element(time(3)), same(before));
      expect(
        tester.getTopLeft(find.byKey(divider)).dy,
        lessThan(tester.getTopLeft(time(3)).dy),
      );
      expect(
        tester.getTopLeft(find.byKey(divider)).dy,
        greaterThan(tester.getTopLeft(find.byKey(const ValueKey('row:m2'))).dy),
      );
      await tester.pumpWidget(timeline([a, b, c, d]));
      expect(find.byKey(divider), findsNothing);
      await tester.pumpWidget(timeline([]));
      expect(time(1), findsNothing);
    },
  );
}
