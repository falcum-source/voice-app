// Guess-the-rank channels: a gameplay clip with a hidden rank, everyone's guesses, and the leaderboard (see
// ui/guess_view.dart and the server's guessRoutes in chat.mjs).
import 'api.dart';

/// A guess-the-rank channel's ranks (lowest first) and the words shown above its clips.
class GuessSettings {
  const GuessSettings({this.ranks = const [], this.intro = '', this.checkCops = false});
  factory GuessSettings.fromJson(Map<String, dynamic>? json) => GuessSettings(
    ranks: [for (final r in (json?['ranks'] as List?) ?? const []) r.toString()],
    intro: json?['intro'] as String? ?? '',
    checkCops: json?['checkCops'] == true,
  );
  final List<String> ranks;
  final String intro;

  /// Each clip's rank is checked with Critical Ops: the poster gives their in-game name, and the rank has to be that
  /// player's current or highest this season.
  final bool checkCops;
}

/// A Critical Ops player looked up before posting a clip, and the ranks they can post as (indexes in the channel's
/// ranks; null: unranked).
class GuessPlayer {
  GuessPlayer({required this.name, required this.level, this.current, this.highest});
  factory GuessPlayer.fromJson(Map<String, dynamic> json) => GuessPlayer(
    name: json['name'] as String? ?? '',
    level: (json['level'] as num?)?.toInt() ?? 0,
    current: (json['current'] as num?)?.toInt(),
    highest: (json['highest'] as num?)?.toInt(),
  );
  final String name;
  final int level;
  final int? current;
  final int? highest;
}

/// A clip to guess. Its [rank] (the answer) and [spread] (how many guessed each rank) only come once you've guessed,
/// or for your own clip.
class GuessClip {
  GuessClip({
    required this.id,
    required this.number,
    required this.authorId,
    required this.authorName,
    required this.createdAt,
    required this.video,
    this.note = '',
    this.guesses = 0,
    this.mine = false,
    this.myGuess,
    this.rank,
    this.spread,
    this.checked = false,
    this.ign,
    this.feed,
  });
  factory GuessClip.fromJson(Map<String, dynamic> json) {
    final author = json['author'] as Map<String, dynamic>;
    final video = json['video'] as Map<String, dynamic>?;
    return GuessClip(
      id: json['id'] as String,
      number: (json['number'] as num).toInt(),
      authorId: author['id'] as String,
      authorName: author['username'] as String,
      createdAt: DateTime.fromMillisecondsSinceEpoch((json['createdAt'] as num).toInt()),
      video: video == null ? null : ChatPicture.fromJson(video, video: true),
      note: json['note'] as String? ?? '',
      guesses: (json['guesses'] as num?)?.toInt() ?? 0,
      mine: json['mine'] == true,
      myGuess: (json['myGuess'] as num?)?.toInt(),
      rank: (json['rank'] as num?)?.toInt(),
      spread: (json['spread'] as List?)?.map((n) => (n as num).toInt()).toList(),
      checked: json['checked'] == true,
      ign: json['ign'] as String?,
      feed: json['feed'] as String?,
    );
  }
  final String id;
  final int number;
  final String authorId;
  final String authorName;
  final DateTime createdAt;
  final ChatPicture? video;
  final String note;
  final int guesses;
  final bool mine;
  final int? myGuess;
  final int? rank;
  final List<int>? spread;

  /// Its rank was checked with Critical Ops (it's the player's real one).
  final bool checked;

  /// The player's in-game name: only once the rank is revealed (it would give the rank away).
  final String? ign;

  /// Your own clip while the server takes the kill feed (the players' names) out of it ('pending'; others see it once
  /// that's done), or when it couldn't ('failed': delete it and post it again). Null once it's done.
  final String? feed;

  bool get revealed => rank != null;
}

/// Someone's points in a guess-the-rank channel: 3 for each exact rank, 1 for each one off.
class GuessScore {
  GuessScore(this.userId, this.username, {required this.points, required this.exact, required this.guesses});
  factory GuessScore.fromJson(Map<String, dynamic> json) {
    final user = json['user'] as Map<String, dynamic>;
    return GuessScore(
      user['id'] as String,
      user['username'] as String,
      points: (json['points'] as num?)?.toInt() ?? 0,
      exact: (json['exact'] as num?)?.toInt() ?? 0,
      guesses: (json['guesses'] as num?)?.toInt() ?? 0,
    );
  }
  final String userId;
  final String username;
  final int points;
  final int exact;
  final int guesses;
}

class GuessList {
  GuessList(
    this.clips,
    this.board, {
    required this.settings,
    this.seenUpTo = 0,
    this.canPost = false,
    this.canManage = false,
    this.canSetUp = false,
  });
  factory GuessList.fromJson(Map<String, dynamic> json) => GuessList(
    [for (final c in json['clips'] as List) GuessClip.fromJson(c as Map<String, dynamic>)],
    [for (final r in (json['board'] as List?) ?? const []) GuessScore.fromJson(r as Map<String, dynamic>)],
    settings: GuessSettings.fromJson(json['settings'] as Map<String, dynamic>?),
    seenUpTo: (json['seenUpTo'] as num?)?.toInt() ?? 0,
    canPost: json['canPost'] == true,
    canManage: json['canManage'] == true,
    canSetUp: json['canSetUp'] == true,
  );

  /// Newest first.
  final List<GuessClip> clips;
  final List<GuessScore> board;
  final GuessSettings settings;
  final int seenUpTo;
  final bool canPost;
  final bool canManage;
  final bool canSetUp;
}
