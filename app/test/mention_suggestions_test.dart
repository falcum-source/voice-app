import 'package:destinova/api.dart';
import 'package:destinova/ui/mention_suggestions.dart';
import 'package:flutter_test/flutter_test.dart';

// The previous full sort, to check the bounded selection for each search.
List<Object> _reference(
  Group group,
  String typed,
  Map<String, int> recent,
  List<Object> pings,
) {
  bool starts(User p) =>
      p.handle.toLowerCase().startsWith(typed) ||
      p.name.toLowerCase().startsWith(typed) ||
      (group.nicknameOf(p.username)?.toLowerCase().startsWith(typed) ?? false);
  int order(User a, User b) {
    final prefix = (starts(b) ? 1 : 0) - (starts(a) ? 1 : 0);
    if (prefix != 0) return prefix;
    final rank = (recent[a.username.toLowerCase()] ?? 1 << 30).compareTo(
      recent[b.username.toLowerCase()] ?? 1 << 30,
    );
    return rank != 0
        ? rank
        : group
              .nameOf(a.username)
              .toLowerCase()
              .compareTo(group.nameOf(b.username).toLowerCase());
  }

  final matches =
      group.members
          .where(
            (p) =>
                p.handle.toLowerCase().contains(typed) ||
                p.name.toLowerCase().contains(typed) ||
                (group.nicknameOf(p.username)?.toLowerCase().contains(typed) ??
                    false),
          )
          .toList()
        ..sort(order);
  return [
    for (final p in matches)
      if (recent.containsKey(p.username.toLowerCase())) p,
    ...pings,
    for (final p in matches)
      if (!recent.containsKey(p.username.toLowerCase())) p,
  ].take(6).toList();
}

void main() {
  test('six suggestions preserve recent speakers, prefix matches, roles and server nicknames', () {
    const size = int.fromEnvironment('MENTION_MEMBERS', defaultValue: 150);
    final people = [
      for (int i = size; i > 0; i--)
        User(
          '$i',
          'User$i#1234',
          nickname: i % 7 == 0 ? 'Nick$i' : null,
          displayName: i % 3 == 0 ? 'Test$i' : null,
        ),
    ];
    final group = Group(
      id: 'g',
      name: 'Group',
      isOwner: false,
      inviteCode: '',
      rooms: [],
      members: people,
    );
    final old = Stopwatch(), current = Stopwatch();
    for (final typed in [
      '',
      'us',
      'ser',
      'test',
      'nick',
      '1',
      'user14',
      'missing',
    ]) {
      for (final count in [0, 3, 10]) {
        final rank = {
          for (var i = 1; i <= count; i++) 'user${i * 7}#1234': count - i,
        };
        final pings = ['everyone', 'role'];
        old.start();
        final expected = _reference(group, typed, rank, pings);
        old.stop();
        current.start();
        final actual = mentionSuggestions(
          people: people,
          typed: typed,
          recent: rank,
          group: group,
          pings: pings,
        );
        current.stop();
        expect(actual, expected, reason: 'query "$typed", $count active');
      }
    }
    if (size > 150) {
      // ignore: avoid_print
      print(
        '$size members, 24 searches: full sort ${old.elapsedMilliseconds} ms, bounded ${current.elapsedMilliseconds} ms',
      );
    }
  });
}
