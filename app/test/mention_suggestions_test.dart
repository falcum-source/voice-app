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
  test('a server shares repeated strings and keeps each member’s roles independent', () {
    String copy(String s) => String.fromCharCodes(s.codeUnits);
    final group = Group.fromJson({
      'id': 'g',
      'name': 'Room',
      'inviteCode': 'code',
      'rooms': [],
      'members': [
        for (var i = 0; i < 3000; i++)
          {
            'id': 'u$i',
            'username': 'person$i#0001',
            'status': copy('online'),
            'roleIds': [copy('member'), 'team${i % 5}'],
          },
      ],
    });
    final first = group.members.first, last = group.members.last;
    expect(first.status, same(last.status));
    expect(first.roleIds.first, same(last.roleIds.first));
    expect(first.roleIds.last, same(group.members[5].roleIds.last));
    expect(first.roleIds, isNot(same(last.roleIds)));
    first.roleIds.removeAt(0);
    expect(last.roleIds, ['member', 'team4']);
    expect(group.members[5].roleIds, ['member', 'team0']);
  });

  test('typing takes precedence over recent authors, including after a page replacement', () {
    ChatMessage message(String who, int i) => ChatMessage(
      id: '$i', seq: i, userId: who, username: who, mine: false, text: '', at: DateTime(2026),
    );
    final messages = [message('Alex', 1), message('Sam', 2), message('Alex', 3), message('Me', 4)];
    expect(mentionRanks(messages, ['SAM'], 'me').keys, ['sam', 'alex']);
    expect(mentionRanks(messages, [], 'Me').keys, ['alex', 'sam']);
    expect(mentionRanks([...messages, message('Lee', 5)], ['Max', 'max'], 'me').keys, ['max', 'lee', 'alex', 'sam']);
    expect(mentionRanks([messages.first], [], null).keys, ['alex']);
  });

  test('cached suggestions follow renames and do not leak across groups or subsets', () {
    final user = User('a', 'mentionlookup#2026');
    Group server(User member) => Group(id: 'g', name: 'Group', isOwner: false, inviteCode: '', rooms: [], members: [member]);
    final group = server(user);
    List<Object> matches(Group group, String query, {List<User>? people}) => mentionSuggestions(
      people: people ?? group.members, typed: query, recent: {}, group: group, pings: const [],
    );
    expect(matches(group, 'sun'), isEmpty);
    learnNames({'username': user.username, 'displayName': 'Sunday'});
    expect(matches(group, 'sun'), [user]);
    expect(matches(group, 'sun', people: []), isEmpty);
    final changed = server(User('a', user.username, nickname: 'Monday'));
    expect(matches(changed, 'mon'), [changed.members.single]);
    expect(matches(changed, 'mon', people: [user]), [user]);
    expect(matches(group, 'mon'), isEmpty);
    learnNames({'username': user.username});
    expect(matches(group, 'sun'), isEmpty);
  });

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
