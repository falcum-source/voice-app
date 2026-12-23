import 'dart:convert';

import 'api.dart' show User;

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

/// The ranks and the Elo each starts at, lowest first (`divisions` in server/com-missions.mjs).
const comRanks = <({String rank, int elo})>[
  (rank: 'Recruit', elo: 0),
  (rank: 'Scout', elo: 800),
  (rank: 'Striker', elo: 1000),
  (rank: 'Vanguard', elo: 1225),
  (rank: 'Ace', elo: 1500),
  (rank: 'Elite', elo: 1800),
];

/// The best players of a queue, from the last of [comRanks] on. Only the server knows who they are.
const comTopRank = 'Legend';
({String rank, int elo}) comRankAt(int rating) =>
    comRanks.lastWhere((r) => rating >= r.elo, orElse: () => comRanks.first);

/// Higher for a better rank. Lowest without one.
int comRankOrder(String? title) => title == comTopRank ? comRanks.length : comRanks.indexWhere((r) => r.rank == title);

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

class ComOffer {
  ComOffer.fromJson(Map<String, dynamic> json)
    : id = json['id'] as String,
      size = json['size'] as int,
      mode = json['mode'] as String,
      ready = json['ready'] == true,
      accepted = json['accepted'] as int,
      seconds = json['seconds'] as int,
      picked = json['picked'] as String?,
      maps = [for (final m in json['maps'] as List) (name: m['name'] as String, votes: m['votes'] as int)];
  final String id, mode;
  final int size, accepted, seconds;
  final bool ready;
  final String? picked;
  final List<({String name, int votes})> maps;
  bool get voting => maps.isNotEmpty;
  String get label => '${size}v$size  ·  $mode';
  int get total => size * 2;
  int get count => voting ? maps.fold(0, (n, m) => n + m.votes) : accepted;
}

/// COM’s sounds: `assets/sounds/com_<name>.mp3`, made by tool/make_com_sounds.py.
enum ComCue {
  mode(quick: true),
  searching,
  leaving,
  queueEnded,
  found,
  youAccept,
  playerAccept(quick: true),
  accepted,
  cancelled,
  closed,
  cheater,
  win,
  loss,
  missed,
  rankUp,
  rankDown,
  invite,
  partyJoin,
  partyLeave,
  levelUp,
  rewardClaimed,
  reportSent,
  // Claiming mission XP: each claim soon after the last one sounds a step higher.
  xp1(quick: true),
  xp2(quick: true),
  xp3(quick: true),
  xp4(quick: true),
  xp5(quick: true);

  static const xpSteps = [xp1, xp2, xp3, xp4, xp5];

  const ComCue({this.quick = false});

  /// A small tick that can follow another at once. It never cuts off a longer sound.
  final bool quick;
}

/// Keep repeated polls and navigation between COM channels from replaying a cue.
class ComCues {
  String? _announced, _result;
  final _invites = <(String, int)>{};

  /// [action] is what you just pressed, when [next] is the answer to it. [play]: on Play, the page with the results.
  ComCue? change(ComState? previous, ComState next, {String? action, bool play = true}) {
    final before = previous?.offer;
    final current = next.offer;
    final left = action == 'leave';
    final invited = _invited(next);
    if (current == null) {
      if (_finished(previous, next, play) case final cue?) return cue;
      // Only a confirmed transition into a queue. Reopening Play mid-search
      // is silent, and an immediate match takes priority over the search cue.
      if (previous != null && previous.queued == null && next.queued != null) return ComCue.searching;
      if (left && previous?.queued != null && next.queued == null && next.match == null) return ComCue.leaving;
      if (before != null && !before.voting && next.match == null && next.result == null) return ComCue.cancelled;
      if (action == null && previous?.queued != null && next.queued == null && next.match == null && !next.paused) {
        return ComCue.queueEnded;
      }
      // The server leaves the party out while you have a game or a ready check.
      if (previous != null && before == null && previous.match == null && next.match == null) {
        final change = next.party.length.clamp(1, 5) - previous.party.length.clamp(1, 5);
        if (change != 0) return change > 0 ? ComCue.partyJoin : ComCue.partyLeave;
      }
      return invited ? ComCue.invite : null;
    }
    if (!current.ready && _announced != current.id) {
      _announced = current.id;
      return ComCue.found;
    }
    if (before?.id == current.id && !before!.ready && current.ready) return ComCue.accepted;
    if (before?.id == current.id && !current.ready && current.accepted > before!.accepted) {
      return action == 'acceptMatch' ? ComCue.youAccept : ComCue.playerAccept;
    }
    return null;
  }

  // Once per game, also when COM opens on results you haven't seen yet.
  ComCue? _finished(ComState? previous, ComState next, bool play) {
    final result = next.result;
    final id = result?.matchId;
    if (result == null || id == null || id == _result) return null;
    if (result.cheater && !play) return null; // kept for when you're back on Play
    _result = id;
    if (!result.showRecap && previous?.match == null) return null;
    return switch (result.outcome) {
      'win' => ComCue.win,
      'loss' => ComCue.loss,
      'missed' => ComCue.missed,
      _ => result.cheater ? ComCue.cheater : ComCue.closed,
    };
  }

  bool _invited(ComState next) {
    final fresh = next.invites.where((i) => !i.shown && !i.seen && !_invites.contains(i.key)).isNotEmpty;
    _invites.addAll(next.invites.map((i) => i.key));
    return fresh;
  }

  /// The rank changed with the game that just ended. A first placement is neither up nor down.
  static ComCue? rank(ComState next) {
    final (before, after) = next.resultRanks;
    if (before == null || after == null || before == after) return null;
    return comRankOrder(after) > comRankOrder(before) ? ComCue.rankUp : ComCue.rankDown;
  }
}

class ComCloseVote {
  ComCloseVote.fromJson(Map<String, dynamic> json)
    : a = json['a'] as int,
      b = json['b'] as int,
      needed = json['needed'] as int,
      voted = json['voted'] == true,
      passed = json['passed'] == true;
  final int a, b, needed;
  final bool voted, passed;
}

class ComMatch {
  ComMatch.fromJson(Map<String, dynamic> json)
    : id = json['id'] as String,
      size = json['size'] as int,
      team = json['team'] as String,
      map = json['map'] as String?,
      mode = json['mode'] as String?,
      captain = json['captain'] == true,
      autoHost = json['autoHost'] == true,
      scores = List<int>.from(json['scores'] ?? const []),
      players = [for (final p in json['players'] as List) ComPlayer.fromJson(p)],
      roomId = json['room']?['id'] as String?,
      roomName = json['room']?['name'] as String?,
      chatId = json['chatId'] as String?,
      joinSeconds = json['joinSeconds'] as int?,
      walkoutTeam = json['walkout']?['team'] as String?,
      walkoutSeconds = json['walkout']?['seconds'] as int?,
      lobby = json['lobby'] as String?,
      password = json['password'] as String?,
      closeVote = json['closeVote'] == null ? null : ComCloseVote.fromJson(json['closeVote']),
      voteA = json['voteA'] as String?,
      voteB = json['voteB'] as String?;

  final String id, team;
  final int? joinSeconds;

  /// The team that's gone from the room while the other one stayed, and how long it has to come back.
  final String? walkoutTeam;
  final int? walkoutSeconds;
  final String? roomId, roomName, chatId, map, mode;
  final int size;
  final bool captain;
  final bool autoHost;
  final List<int> scores;
  final List<ComPlayer> players;
  final ComCloseVote? closeVote;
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
      seen = json['seen'] == 1 || json['seen'] == true,
      shown = json['shown'] == 1 || json['shown'] == true,
      remainingMs = json['remainingMs'] as int? ?? 120000;
  final String id, username;
  final int sent, remainingMs;
  final bool seen, shown;
  Map<String, dynamic> get receipt => {'id': id, 'sent': sent};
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

class ComScoreRow {
  ComScoreRow.fromJson(Map<String, dynamic> json)
    : player = ComPlayer.fromJson(json),
      kills = json['kills'] as int?,
      deaths = json['deaths'] as int?,
      assists = json['assists'] as int?,
      damage = json['damage'] as int?,
      delta = json['delta'] as int;
  final ComPlayer player;
  final int? kills, deaths, assists, damage;
  final int delta;
}

class ComResult {
  ComResult.fromJson(Map<String, dynamic> json)
    : matchId = json['matchId'] as String?,
      map = json['map'] as String?,
      mode = json['mode'] as String?,
      team = json['team'] as String?,
      firstTeam = json['firstTeam'] as String?,
      performance = json['performance'] as int?,
      boost = json['boost'] as int? ?? 0,
      shortBonus = json['shortBonus'] as int? ?? 0,
      _rounds = json['rounds'] as int?,
      scoreboard = [for (final p in json['scoreboard'] as List? ?? const []) ComScoreRow.fromJson(p)],
      size = json['size'] as int,
      outcome = json['outcome'] as String,
      staff = json['staff'] == true,
      cheater = json['cheater'] == true,
      left = json['left'] == true,
      leaver = json['leaver'] == true,
      ended = json['ended'] as int?,
      delta = json['delta'] as int?,
      rating = json['rating'] as int?,
      _top = List<bool>.from(json['legend'] ?? const [false, false]),
      scores = List<int>.from(json['scores'] ?? const []),
      kills = json['kills'] as int?,
      deaths = json['deaths'] as int?,
      assists = json['assists'] as int?,
      damage = json['damage'] as int?;
  final int size;
  final String outcome;
  final String? matchId, map, mode, team, firstTeam;
  final int? performance, _rounds;

  /// What this win gave on top, in their first games with the boost. Only right after the game.
  final int boost;

  /// What playing on with fewer players than the other team gave on top of a win, or back from a defeat. Only right
  /// after the game.
  final int shortBonus;
  // Older matches saved only the score. Never divide by zero or invent
  // a round count for a host that supplied neither.
  int get rounds => _rounds ?? (scores.length == 2 ? scores.first + scores.last : 0);

  static String perRound(Iterable<ComResult> games, int? Function(ComResult) stat, int digits) {
    var total = 0, played = 0;
    for (final game in games) {
      final value = stat(game);
      if (value == null || game.rounds <= 0) continue;
      total += value;
      played += game.rounds;
    }
    return played == 0 ? '–' : (total / played).toStringAsFixed(digits);
  }

  final List<ComScoreRow> scoreboard;

  /// COM's staff closed the game.
  final bool staff;

  /// The room closed because someone else in it was banned for cheating.
  final bool cheater;

  /// The losing team walked out before the end.
  final bool left;

  /// They left a 5v5 by themselves and never came back: double Elo off for a defeat, nothing for a win.
  final bool leaver;

  /// The score with this player's own team first, where it's known which one that was.
  List<int> get ownScores => team != null && firstTeam != null && team != firstTeam ? scores.reversed.toList() : scores;
  bool get showRecap => matchId != null && outcome != 'failed';
  final List<int> scores;
  final int? kills, deaths, assists, damage, ended, delta, rating;

  /// Whether you had [comTopRank] before and after the game.
  final List<bool> _top;

  /// The titles of your rank before and after the game.
  (String?, String?) get ranks => switch ((rating, delta)) {
    (final rating?, final delta?) => (_rank(rating - delta, _top.first), _rank(rating, _top.last)),
    _ => (null, null),
  };
  static String _rank(int rating, bool top) =>
      // Reverting an earlier game can lower this one's Elo afterwards.
      top && rating >= comRanks.last.elo ? comTopRank : comRankAt(rating).rank;
}

class ComRoomNotice {
  ComRoomNotice.fromJson(Map<String, dynamic> json)
    : id = json['id'] as String,
      size = json['size'] as int,
      ended = json['ended'] as int?,
      seen = json['seen'] == 1 || json['seen'] == true;
  final String id;
  final int size;
  final int? ended;
  final bool seen;
  String get mode => '${size}v$size';
}

/// A boost COM's staff turned on for everyone: [elo] more for a win, and mission XP times [xp], until [until].
class ComBoost {
  ComBoost.fromJson(Map<String, dynamic> json)
    : elo = json['elo'] as int,
      xp = json['xp'] as int,
      until = json['until'] as int;
  final int elo, xp, until;
}

/// The Christmas banners, one for each day you open COM while they last (server/com-christmas.mjs).
class ComChristmas {
  ComChristmas.fromJson(Map<String, dynamic> json)
    : banners = {for (final id in json['banners'] as List? ?? const []) '$id'},
      today = json['today'] as String?,
      total = json['total'] as int?,
      until = json['until'] == null ? null : DateTime.fromMillisecondsSinceEpoch(json['until'] as int, isUtc: true);

  /// The ids of those you have, for good, and the one you got today.
  final Set<String> banners;
  final String? today;

  /// How many there are, and when it ends; null once it's over.
  final int? total;
  final DateTime? until;

  /// Whether there's one left for you on another day.
  bool get goesOn {
    final until = this.until, now = DateTime.now().toUtc();
    return until != null &&
        banners.length < (total ?? 0) &&
        DateTime.utc(now.year, now.month, now.day + 1).isBefore(until);
  }
}

class ComState {
  ComState.fromJson(Map<String, dynamic> json)
    : readyCheck = json['readyCheck'] == true,
      paused = json['paused'] == true,
      boost = json['boost'] == null ? null : ComBoost.fromJson(json['boost']),
      christmas = json['christmas'] == null ? null : ComChristmas.fromJson(json['christmas']),
      canReview = json['canReview'] == true,
      isAdmin = json['isAdmin'] == true,
      isStaff = json['isStaff'] == true,
      timeoutReason = json['timeoutReason'] as String?,
      timeoutPlayer = json['timeoutPlayer'] as String?,
      queues = ComRank.list(json['queues']),
      queued = json['queued'] as int?,
      secondsLeft = json['secondsLeft'] as int?,
      range = json['range'] as int?,
      fill = json['fill'] as int?,
      autoHost = json['autoHost'] == true,
      gameName = json['gameName'] as String?,
      needsNames = (json['party'] as List? ?? const []).any((p) => p['gameName'] == null),
      result = json['result'] == null ? null : ComResult.fromJson(json['result']),
      roomNotice = json['roomNotice'] == null ? null : ComRoomNotice.fromJson(json['roomNotice']),
      liveMatches = json['liveMatches'] as int? ?? 0,
      partyRanks = {for (final p in json['party'] as List? ?? const []) p['id'] as String: ComRank.list(p['ranks'])},
      appearanceVersions = Map<String, String>.from(json['appearanceVersions'] as Map? ?? const {}),
      partyChatId = json['partyChatId'] as String?,
      partyVoiceId = json['partyVoiceId'] as String?,
      partyUnread = json['partyUnread'] as int? ?? 0,
      party = _people(json['party']),
      cooldown = json['cooldown'] as int? ?? 0,
      invites = [for (final row in json['invites'] as List? ?? const []) ComInvite.fromJson(row)],
      pending = _people(json['pending']),
      offer = json['offer'] == null ? null : ComOffer.fromJson(json['offer']),
      match = json['match'] == null ? null : ComMatch.fromJson(json['match']),
      _said = _withoutCountdowns(json);

  /// What the server said, with every countdown's seconds left out (that there is one is in it).
  final String _said;
  static String _withoutCountdowns(Map<String, dynamic> json) {
    final match = json['match'], walkout = match?['walkout'];
    return jsonEncode({
      ...json,
      if (json['secondsLeft'] != null) 'secondsLeft': 0,
      if (match != null)
        'match': {
          ...match,
          if (match['joinSeconds'] != null) 'joinSeconds': 0,
          if (walkout != null) 'walkout': {...walkout, if (walkout['seconds'] != null) 'seconds': 0},
        },
    });
  }

  /// Whether only the countdowns moved on in [next]. Never with something in it that a page keeps track of by the
  /// answer it came in: a ready check, results, an invitation or notice, new messages in the party's chat.
  bool sameBut(ComState next) =>
      _said == next._said &&
      offer == null &&
      result == null &&
      roomNotice == null &&
      invites.isEmpty &&
      partyUnread == 0;

  /// Your ranks before and after [result]. Null while you have none: before your first rated game.
  (String?, String?) get resultRanks {
    final (before, after) = result?.ranks ?? (null, null);
    final queue = queues.where((q) => q.size == result?.size).firstOrNull;
    if (queue == null || !queue.placed) return (null, null);
    final first = queue.wins + queue.losses == 1 && const ['win', 'loss'].contains(result!.outcome);
    return (first ? null : before, after);
  }

  final List<ComRank> queues;
  final int? queued, secondsLeft, range;

  /// While searching: how many players the fullest match you could be in now has, you included. Null from older servers.
  final int? fill;
  final int liveMatches;
  final ComBoost? boost;

  /// Null without any collected once it's over, and from older servers.
  final ComChristmas? christmas;
  final String? gameName;
  final bool autoHost, needsNames, canReview, isAdmin, isStaff, readyCheck, paused;

  /// Whether they get the management page: staff see only what staff can do there.
  bool get canManage => isAdmin || isStaff;

  /// What your own timeout is for (null: a game you missed), and the party member whose timeout it is instead.
  final String? timeoutReason, timeoutPlayer;
  final ComResult? result;
  final ComRoomNotice? roomNotice;
  final Map<String, String> appearanceVersions;
  final Map<String, List<ComRank>> partyRanks;
  final int cooldown;

  /// Your party's own chat and voice room. No voice room from servers without one.
  final String? partyChatId, partyVoiceId;

  /// How many messages in the party's chat are new to you.
  final int partyUnread;
  final List<PartyMember> party, pending;
  final List<ComInvite> invites;
  final ComOffer? offer;
  final ComMatch? match;
}

class ComMission {
  ComMission.fromJson(Map<String, dynamic> json)
    : id = json['id'] as String,
      value = json['value'] as int,
      completed = json['completed'] as int,
      claimed = json['claimed'] as int? ?? json['completed'] as int,
      xp = json['xp'] as int? ?? 100,
      day = json['day'] as int?,
      targets = (json['targets'] as List).cast<int>();
  final String id;

  /// [claimed] of the [completed] milestones paid their [xp]. The others wait for the player to claim them.
  final int value, completed, claimed, xp;

  /// The day a daily mission is for (days since 1970, UTC); null for the milestones.
  final int? day;
  final List<int> targets;
  bool get done => completed == targets.length;
  int get target => done ? targets.last : targets[completed];
  int get claimable => (completed - claimed) * xp;
}

/// A card to earn: at a level of the mission track, or ([elo]) by reaching a rank, which can also take a place among
/// the [top] players of a queue. The lowest ranks have no card.
class ComReward {
  ComReward.fromJson(Map<String, dynamic> json)
    : id = json['id'] as String? ?? '',
      xp = json['xp'] as int? ?? 0,
      level = json['level'] as int? ?? 0,
      title = json['title'] as String?,
      elo = json['elo'] as int?,
      top = json['top'] as int?,
      reached = json['reached'] as bool?,
      claimed = json['claimed'] == true,
      equipped = json['equipped'] == true;
  final String id;
  final String? title;
  final int? elo, top;
  final bool? reached;
  final int xp, level;
  final bool claimed, equipped;
}

/// A separate style for someone's player card in COM ([cardStyle] null: the plain card).
class ComCard {
  const ComCard(this.cardStyle, this.keepBannerEffect);
  final String? cardStyle;
  final bool keepBannerEffect;
  static ComCard? maybe(Object? json) =>
      json is Map ? ComCard(json['cardStyle'] as String?, json['keepBannerEffect'] == true) : null;
}

class ComMissions {
  ComMissions.fromJson(Map<String, dynamic> json)
    : level = json['level'] as int,
      xp = json['xp'] as int,
      xpPerTier = json['xpPerTier'] as int,
      peak = json['peak'] as int? ?? 0,
      ranks = [for (final r in json['divisions'] as List? ?? const []) ComReward.fromJson(r as Map<String, dynamic>)],
      profile = json['profile'] as Map<String, dynamic>?,
      comCard = ComCard.maybe(json['comCard']),
      rewards = [for (final r in json['rewards'] as List) ComReward.fromJson(r as Map<String, dynamic>)],
      missions = [for (final m in json['missions'] as List) ComMission.fromJson(m as Map<String, dynamic>)],
      daily = [for (final m in json['daily'] as List? ?? const []) ComMission.fromJson(m as Map<String, dynamic>)],
      nextDaily = DateTime.now().add(Duration(seconds: json['nextDaily'] as int? ?? 0));

  /// [peak]: the best Elo after a rated game, in any mode.
  final int level, xp, xpPerTier, peak;
  final Map<String, dynamic>? profile;
  final ComCard? comCard;
  final List<ComReward> rewards, ranks;
  final List<ComMission> missions, daily;

  /// When the daily missions change.
  final DateTime nextDaily;
  int get claimable => [...daily, ...missions].where((m) => m.claimable > 0).length;

  bool reached(ComReward r) =>
      r.reached ??
      switch (r.elo) {
        final elo? => peak >= elo,
        _ => xp >= r.xp,
      };
  ComReward? card(String? id) => [...rewards, ...ranks].where((r) => r.id == id && id != '').firstOrNull;
  ComReward get featured => rewards.where((r) => !r.claimed).firstOrNull ?? rewards.last;
  ComReward? get next => rewards.where((r) => r.xp > xp).firstOrNull;
}

enum ComActivity { match, queue, party }

/// A friend, whether they're online, and what they're doing in COM (null: nothing, or they look offline).
class ComFriend {
  ComFriend.fromJson(Map<String, dynamic> json)
    : user = User(json['id'] as String, json['username'] as String),
      status = json['status'] as String,
      member = json['member'] == true,
      activity = ComActivity.values.asNameMap()[json['activity']],
      size = json['size'] as int?,
      party = json['party'] as int?,
      score = List<int>.from(json['score'] ?? const []);
  final User user;
  final String status;
  final bool member;
  final ComActivity? activity;
  final int? size, party;

  /// In a match everyone has joined: the rounds their team won, then the other team's. Empty until then.
  final List<int> score;
  bool get online => status != 'offline';
}

/// Someone you can report, with the matches you were both in.
class ComOpponent {
  ComOpponent(this.player, this.games);
  ComOpponent.fromJson(Map<String, dynamic> json)
    : player = User(json['id'] as String, json['username'] as String),
      games = (json['games'] as List).cast<Map<String, dynamic>>();
  final User player;
  final List<Map<String, dynamic>> games;
}

/// What a report's channel is about: the reported player, and how the game went for them.
class ComReport {
  ComReport.fromJson(Map<String, dynamic> json)
    : target = User(json['target']['id'] as String, json['target']['username'] as String),
      gameName = json['target']['gameName'] as String?,
      reporter = User(json['reporter']['id'] as String, json['reporter']['username'] as String),
      game = json['game'] as Map<String, dynamic>,
      live = json['live'] == true,
      reason = json['reason'] as String?,
      canCorrect = json['canCorrect'] == true,
      result = json['result'] == null ? null : ComResult.fromJson(json['result'] as Map<String, dynamic>);
  final User target, reporter;

  /// What they were reported for. Null from an app that didn't ask yet.
  final String? reason;

  /// You're a COM admin who may change the game's result, or void it.
  final bool canCorrect;

  /// The reported player's name in Critical Ops.
  final String? gameName;
  final Map<String, dynamic> game;

  /// The game is still being played, so [result] is still to come.
  final bool live;
  final ComResult? result;
}

class ComMemberStats {
  ComMemberStats.fromJson(Map<String, dynamic> json)
    : encounters = (json['encounters'] as List? ?? const []).cast<Map<String, dynamic>>(),
      data = ComState.fromJson(json),
      places = {for (final q in json['queues'] as List) q['size'] as int: q['place'] as int?},
      history = [for (final r in json['history'] as List) ComResult.fromJson(r as Map<String, dynamic>)];
  final ComState data;
  final List<Map<String, dynamic>> encounters;
  final Map<int, int?> places;
  final List<ComResult> history;
}
