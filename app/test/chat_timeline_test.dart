import 'dart:collection';

import 'package:destinova/api.dart';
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
