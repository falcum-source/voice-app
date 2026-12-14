import '../api.dart';

typedef _Match = ({User user, bool prefix, int? rank, String name});

int _compare(_Match a, _Match b) {
  if ((a.rank == null) != (b.rank == null)) return a.rank == null ? 1 : -1;
  if (a.prefix != b.prefix) return a.prefix ? -1 : 1;
  if (a.rank != b.rank) return a.rank!.compareTo(b.rank!);
  return a.name.compareTo(b.name);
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
  for (final user in people) {
    final rank = recent[user.username.toLowerCase()];
    if (rank == null && best.length == limit && best.last.rank != null) {
      continue;
    }
    final nickname = group?.nicknameOf(user.username)?.toLowerCase();
    var prefix = true;
    if (typed.isNotEmpty) {
      final handle = user.handle.toLowerCase();
      final name = user.name.toLowerCase();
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
    final candidate = (
      user: user,
      prefix: prefix,
      rank: rank,
      name: nickname ?? shownName(user.username).toLowerCase(),
    );
    var at = best.length;
    while (at > 0 && _compare(candidate, best[at - 1]) < 0) {
      at--;
    }
    if (at == limit) continue;
    if (best.length == limit) best.removeLast();
    best.insert(at, candidate);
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
