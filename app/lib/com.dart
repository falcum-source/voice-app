// COM ratings and rosters belong to Destinova's custom games. They are
// independent of a player's official Critical Ops account.
class ComRank {
  ComRank.fromJson(Map<String, dynamic> json)
    : size = json['size'] as int,
      title = json['title'] as String,
      rating = json['rating'] as int,
      wins = json['wins'] as int,
      losses = json['losses'] as int,
      waiting = json['waiting'] as int? ?? 0;

  final int size, rating, wins, losses, waiting;
  final String title;
  String get mode => '${size}v$size';
  String get record => '${wins}W · ${losses}L';
  bool get placed => wins + losses > 0;
  static List<ComRank> list(Object? rows) => [
    for (final row in rows as List? ?? const []) ComRank.fromJson(row as Map<String, dynamic>),
  ];
}

class ComPlayer {
  ComPlayer.fromJson(Map<String, dynamic> json)
    : id = json['id'] as String,
      username = json['username'] as String,
      team = json['team'] as String,
      captain = json['captain'] == true;
  final String id, username, team;
  final bool captain;
}

class ComMatch {
  ComMatch.fromJson(Map<String, dynamic> json)
    : id = json['id'] as String,
      size = json['size'] as int,
      team = json['team'] as String,
      captain = json['captain'] == true,
      players = [for (final p in json['players'] as List) ComPlayer.fromJson(p)],
      roomId = json['room']['id'] as String,
      roomName = json['room']['name'] as String,
      lobby = json['lobby'] as String?,
      password = json['password'] as String?,
      voteA = json['voteA'] as String?,
      voteB = json['voteB'] as String?;

  final String id, team, roomId, roomName;
  final int size;
  final bool captain;
  final List<ComPlayer> players;
  final String? lobby, password, voteA, voteB;
  bool get host => captain && team == 'A';
}

typedef PartyMember = ({String id, String username});

List<PartyMember> _people(dynamic rows) => [
  for (final row in rows as List? ?? const []) (id: row['id'] as String, username: row['username'] as String),
];

class ComState {
  ComState.fromJson(Map<String, dynamic> json)
    : queues = ComRank.list(json['queues']),
      queued = json['queued'] as int?,
      secondsLeft = json['secondsLeft'] as int?,
      range = json['range'] as int?,
      party = _people(json['party']),
      invites = _people(json['invites']),
      pending = _people(json['pending']),
      match = json['match'] == null ? null : ComMatch.fromJson(json['match']);
  final List<ComRank> queues;
  final int? queued, secondsLeft, range;
  final List<PartyMember> party, invites, pending;
  final ComMatch? match;
}
