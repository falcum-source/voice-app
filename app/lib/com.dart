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
      joined = json['joined'] as bool?,
      gameName = json['gameName'] as String?,
      team = json['team'] as String,
      captain = json['captain'] == true;
  final String id, username, team;
  final String? gameName;
  final bool? joined;
  final bool captain;
}

class ComMatch {
  ComMatch.fromJson(Map<String, dynamic> json)
    : id = json['id'] as String,
      size = json['size'] as int,
      team = json['team'] as String,
      captain = json['captain'] == true,
      autoHost = json['autoHost'] == true,
      scores = List<int>.from(json['scores'] ?? const []),
      players = [for (final p in json['players'] as List) ComPlayer.fromJson(p)],
      roomId = json['room']?['id'] as String?,
      roomName = json['room']?['name'] as String?,
      chatId = json['chatId'] as String?,
      joinSeconds = json['joinSeconds'] as int?,
      lobby = json['lobby'] as String?,
      password = json['password'] as String?,
      voteA = json['voteA'] as String?,
      voteB = json['voteB'] as String?;

  final String id, team;
  final int? joinSeconds;
  final String? roomId, roomName, chatId;
  final int size;
  final bool captain;
  final bool autoHost;
  final List<int> scores;
  final List<ComPlayer> players;
  final String? lobby, password, voteA, voteB;
  bool get host => captain && team == 'A';
}

typedef PartyMember = ({String id, String username});

List<PartyMember> _people(dynamic rows) => [
  for (final row in rows as List? ?? const []) (id: row['id'] as String, username: row['username'] as String),
];

class ComInvite {
  ComInvite.fromJson(Map<String, dynamic> json)
    : id = json['id'] as String,
      username = json['username'] as String,
      sent = json['sent'] as int? ?? 0,
      remainingMs = json['remainingMs'] as int? ?? 120000;
  final String id, username;
  final int sent, remainingMs;
  (String, int) get key => (id, sent);
}

class ComStanding {
  ComStanding.fromJson(Map<String, dynamic> json)
    : id = json['id'] as String,
      username = json['username'] as String,
      place = json['place'] as int,
      rank = ComRank.fromJson(json);
  final String id, username;
  final int place;
  final ComRank rank;
}

class ComResult {
  ComResult.fromJson(Map<String, dynamic> json)
    : size = json['size'] as int,
      outcome = json['outcome'] as String,
      ended = json['ended'] as int?,
      delta = json['delta'] as int?,
      rating = json['rating'] as int?,
      scores = List<int>.from(json['scores'] ?? const []),
      kills = json['kills'] as int?,
      deaths = json['deaths'] as int?,
      assists = json['assists'] as int?,
      damage = json['damage'] as int?;
  final int size;
  final String outcome;
  final List<int> scores;
  final int? kills, deaths, assists, damage, ended, delta, rating;
}

class ComRoomNotice {
  ComRoomNotice.fromJson(Map<String, dynamic> json)
    : id = json['id'] as String,
      size = json['size'] as int,
      ended = json['ended'] as int?,
      seen = json['seen'] == 1;
  final String id;
  final int size;
  final int? ended;
  final bool seen;
  String get mode => '${size}v$size';
}

class ComState {
  ComState.fromJson(Map<String, dynamic> json)
    : queues = ComRank.list(json['queues']),
      queued = json['queued'] as int?,
      secondsLeft = json['secondsLeft'] as int?,
      range = json['range'] as int?,
      autoHost = json['autoHost'] == true,
      gameName = json['gameName'] as String?,
      needsNames = (json['party'] as List? ?? const []).any((p) => p['gameName'] == null),
      result = json['result'] == null ? null : ComResult.fromJson(json['result']),
      roomNotice = json['roomNotice'] == null ? null : ComRoomNotice.fromJson(json['roomNotice']),
      liveMatches = json['liveMatches'] as int? ?? 0,
      partyRanks = {for (final p in json['party'] as List? ?? const []) p['id'] as String: ComRank.list(p['ranks'])},
      party = _people(json['party']),
      cooldown = json['cooldown'] as int? ?? 0,
      invites = [for (final row in json['invites'] as List? ?? const []) ComInvite.fromJson(row)],
      pending = _people(json['pending']),
      match = json['match'] == null ? null : ComMatch.fromJson(json['match']);
  final List<ComRank> queues;
  final int? queued, secondsLeft, range;
  final int liveMatches;
  final String? gameName;
  final bool autoHost, needsNames;
  final ComResult? result;
  final ComRoomNotice? roomNotice;
  final Map<String, List<ComRank>> partyRanks;
  final int cooldown;
  final List<PartyMember> party, pending;
  final List<ComInvite> invites;
  final ComMatch? match;
}
