import '../api.dart';

// ChannelChat replaces its list whenever messages arrive, are removed or
// paged in. Keep just the distinct authors, newest first, for that list.
final _authors = Expando<Set<String>>();

Map<String, int> mentionRanks(List<ChatMessage> messages, List<String> typing, String? self) {
  final authors = _authors[messages] ??= {for (final m in messages.reversed) m.username.toLowerCase()};
  final rank = <String, int>{};
  for (final name in typing) {
    rank.putIfAbsent(name.toLowerCase(), () => rank.length);
  }
  for (final name in authors) {
    rank.putIfAbsent(name, () => rank.length);
  }
  if (self != null) rank.remove(self.toLowerCase());
  return rank;
}

// Normalize names once while typing in the same server. Display names can
// change through other requests even when the member list stays the same.
typedef _Names = ({User user, String username, String handle, String name, String? nickname, String order});
final _members = Expando<({int turn, List<_Names> names})>();

Iterable<_Names> _names(Iterable<User> people, Group? group) {
  final directory = group != null && identical(people, group.members);
  _Names prepare(User user) {
    final nickname = (directory ? user.nickname : group?.nicknameOf(user.username))?.toLowerCase();
    // In the usual case the handle, display name and sort key are the
    // same text. Strip the tag and normalize it just once per person.
    final handle = user.handle.toLowerCase();
    final display = displayNameOf(user.username);
    final shown = display?.toLowerCase() ?? handle;
    final own = user.displayName;
    return (
      user: user,
      username: user.username.toLowerCase(),
      handle: handle,
      name: own == null || own == display ? shown : own.toLowerCase(),
      nickname: nickname,
      order: nickname ?? shown,
    );
  }

  if (!directory) return people.map(prepare);
  final cached = _members[group];
  if (cached != null && cached.turn == namesTurn) return cached.names;
  final names = people.map(prepare).toList(growable: false);
  _members[group] = (turn: namesTurn, names: names);
  return names;
}

typedef _Match = ({User user, bool prefix, int? rank, String name});

int _compare(bool prefix, int? rank, String name, _Match b) {
  if ((rank == null) != (b.rank == null)) return rank == null ? 1 : -1;
  if (prefix != b.prefix) return prefix ? -1 : 1;
  if (rank != b.rank) return rank!.compareTo(b.rank!);
  return name.compareTo(b.name);
}

/// Keep just the six visible people. Roles and group pings go after active
/// members and before inactive ones, so they can displace only the latter.
List<Object> mentionSuggestions({
  required Iterable<User> people,
  required String typed,
  required Map<String, int> recent,
  required Group? group,
  required Iterable<Object> pings,
}) {
  const limit = 6;
  final best = <_Match>[];
  for (final person in _names(people, group)) {
    final rank = recent[person.username];
    if (rank == null && best.length == limit && best.last.rank != null) {
      continue;
    }
    var prefix = true;
    if (typed.isNotEmpty) {
      final handle = person.handle, name = person.name, nickname = person.nickname;
      prefix =
          handle.startsWith(typed) ||
          name.startsWith(typed) ||
          (nickname?.startsWith(typed) ?? false);
      if (!prefix &&
          !handle.contains(typed) &&
          !name.contains(typed) &&
          !(nickname?.contains(typed) ?? false)) {
        continue;
      }
    }
    var at = best.length;
    while (at > 0 && _compare(prefix, rank, person.order, best[at - 1]) < 0) {
      at--;
    }
    if (at == limit) continue;
    if (best.length == limit) best.removeLast();
    best.insert(at, (user: person.user, prefix: prefix, rank: rank, name: person.order));
  }
  final result = <Object>[
    for (final match in best)
      if (match.rank != null) match.user,
  ];
  result.addAll(pings.take(limit - result.length));
  for (final match in best) {
    if (result.length == limit) break;
    if (match.rank == null) result.add(match.user);
  }
  return result;
}
