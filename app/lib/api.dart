// Talks to the Destinova server: accounts, servers, DMs and group chats, friends, profile cards, voice rooms, text
// channels and voice passes. (The server's API calls servers "groups".)
import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data' show BytesBuilder;

import 'package:crypto/crypto.dart' show sha1;
import 'package:cryptography/cryptography.dart' show SecretKey;
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'browser_bytes.dart';
import 'com.dart';
import 'e2ee.dart';
import 'features.dart';
import 'guess.dart';
import 'message_outbox.dart';
import 'perf_context.dart';
import 'picture_cache.dart';
import 'pictures.dart';
import 'sending_video.dart';
import 'system_client_stub.dart' if (dart.library.io) 'system_client_io.dart';
import 'upload_session.dart';
import 'video_poster.dart';

/// A custom server can include a port and a base path. Plain host names
/// default to HTTPS. Never store credentials or an invite's query string.
String? serverAddress(String value) {
  final text = value.trim();
  if (text.isEmpty || RegExp(r'[\s\\]').hasMatch(text) || text.endsWith(':')) return null;
  final uri = Uri.tryParse(text.contains('://') ? text : 'https://$text');
  if (uri == null ||
      (uri.scheme != 'https' && uri.scheme != 'http') ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      uri.hasQuery ||
      uri.hasFragment ||
      uri.port < 1 ||
      uri.port > 65535) {
    return null;
  }
  return uri.toString().replaceAll(RegExp(r'/+$'), '');
}

enum ConnectionIssue { timeout, dns, tls, offline, switched, unexpected }

ConnectionIssue _connectionIssue(Object error) {
  if (error is TimeoutException) return ConnectionIssue.timeout;
  // Some clients wrap platform errors in ClientException. Never display raw exceptions or URLs.
  final detail = error.toString().toLowerCase();
  if (detail.contains('certificate') || detail.contains('handshakeexception') || detail.contains('err_cert_')) {
    return ConnectionIssue.tls;
  }
  if (detail.contains('host lookup') || detail.contains('resolve host') || detail.contains('name_not_resolved')) {
    return ConnectionIssue.dns;
  }
  if (detail.contains('timed out')) return ConnectionIssue.timeout;
  return ConnectionIssue.offline;
}

class ApiException implements Exception {
  ApiException(this.status, this.message, {this.appeal, this.players = const [], this.connectionFailed = false, this.issue});
  ApiException.unreachable([ConnectionIssue issue = ConnectionIssue.offline])
      : this(0, 'Can’t reach the server. Check your connection.', connectionFailed: true, issue: issue);
  ApiException.unexpectedResponse()
      : this(0, 'Unexpected server response. Check your Wi-Fi sign-in and server address.', connectionFailed: true, issue: ConnectionIssue.unexpected);

  /// Local validation and encryption errors can also have status zero.
  final bool connectionFailed;
  final ConnectionIssue? issue;
  final int status;
  final String message;

  /// The connection or a busy (or restarting) server, not a refusal: the same request can work in a moment.
  bool get temporary => connectionFailed || status >= 500 || status == 408 || status == 429;

  /// A picture or video the check removed from a server: the id to appeal with ([Api.appeal]).
  final String? appeal;

  /// Who in your COM party the error is about, by username.
  final List<String> players;
  @override
  String toString() => message;
}

// One pool per decoded page. Share repeated values without retaining
// the response, interning user data globally or sharing mutable lists.
String _sharedText(String value, Map<String, String>? pool) {
  if (pool == null) return value;
  return pool[value] ??= value;
}

class User {
  User(
    this.id,
    this.username, {
    this.email,
    this.roleIds = const [],
    this.status,
    this.mutedUntil,
    this.level,
    this.displayName,
    this.nickname,
    this.customStatus,
    this.activity,
    this.streaming,
    this.live = const [],
    this.listening,
  });
  final String id;
  final String username;
  final String? email;

  /// The name they chose to show (any letters, emoji and spaces), if they chose one.
  final String? displayName;

  /// What people see: their display name, else [username] without its #tag.
  String get name => displayName ?? shownName(username);

  /// In a server's member list: the name they go by in that server, if they set one (see [Group.nameOf]).
  final String? nickname;

  /// [username] without its #tag: what @mentions use.
  String get handle => handleName(username);

  /// 'online', 'idle', 'dnd' (do not disturb) or 'offline'; null where the server doesn't say. For you, the one you
  /// chose.
  final String? status;
  User withStatus(String status) => User(
    id,
    username,
    email: email,
    roleIds: roleIds,
    status: status,
    mutedUntil: mutedUntil,
    level: level,
    displayName: displayName,
    nickname: nickname,
    customStatus: customStatus,
    activity: activity,
    streaming: streaming,
    live: live,
    listening: listening,
  );

  /// The short line they set to show under their name ("🎮 Playing Valorant"), if they set one.
  final CustomStatus? customStatus;
  User withCustomStatus(CustomStatus? customStatus) => User(
    id,
    username,
    email: email,
    roleIds: roleIds,
    status: status,
    mutedUntil: mutedUntil,
    level: level,
    displayName: displayName,
    nickname: nickname,
    customStatus: customStatus,
    activity: activity,
    streaming: streaming,
    live: live,
    listening: listening,
  );

  /// What they're playing now (the Windows app sees the game running), if anything.
  final Activity? activity;

  /// Sharing their screen right now in a call you can get into, if they are.
  final Streaming? streaming;

  /// The channels they linked (Twitch, YouTube) that are live right now.
  final List<LiveStream> live;

  /// What's playing on their linked Spotify right now, if anything.
  final Listening? listening;

  /// In a server's member list, when the server has levels on: their level there.
  final int? level;

  /// In a server's member list: when their mute there ends (/mute), if they're muted.
  final DateTime? mutedUntil;
  bool get muted => mutedUntil != null && mutedUntil!.isAfter(DateTime.now());

  /// In a server's member list: the roles they have there.
  final List<String> roleIds;
  factory User.fromJson(Map<String, dynamic> json) => User._read(json, null);

  factory User._read(Map<String, dynamic> json, Map<String, String>? pool) => User(
    json['id'] as String,
    json['username'] as String,
    displayName: _learnName(json),
    email: json['email'] as String?,
    roleIds: switch (json['roleIds'] as List?) {
      null || [] => const [],
      final List ids => [for (final r in ids) _sharedText(r as String, pool)],
    },
    status: json['status'] == null ? null : _sharedText(json['status'] as String, pool),
    mutedUntil: json['mutedUntil'] is num
        ? DateTime.fromMillisecondsSinceEpoch((json['mutedUntil'] as num).toInt())
        : null,
    level: (json['level'] as num?)?.toInt(),
    nickname: json['nickname'] as String?,
    customStatus: CustomStatus.fromJson(json['customStatus']),
    activity: Activity.fromJson(json['activity']),
    streaming: Streaming.fromJson(json['streaming']),
    live: json['live'] == null ? const [] : LiveStream.listFrom(json['live']),
    listening: Listening.fromJson(json['listening']),
  );
  Map<String, dynamic> toJson() => {
    'id': id,
    'username': username,
    if (displayName != null) 'displayName': displayName,
    'nameFont': ?nameFontOf(username),
    'email': email,
    'roleIds': roleIds,
    'status': status,
    if (mutedUntil != null) 'mutedUntil': mutedUntil!.millisecondsSinceEpoch,
    if (level != null) 'level': level,
    if (nickname != null) 'nickname': nickname,
    if (customStatus != null) 'customStatus': customStatus!.toJson(),
    if (activity != null) 'activity': activity!.toJson(),
    if (streaming != null) 'streaming': streaming!.toJson(),
    if (live.isNotEmpty) 'live': [for (final l in live) l.toJson()],
    if (listening != null) 'listening': listening!.toJson(),
  };
}

/// What someone is doing: a game they're playing, or an app they added with their own text; since when, and the
/// program's icon.
class Activity {
  const Activity(this.name, this.since, {this.kind = 'playing', this.iconId, this.icon});
  final String name;
  final DateTime since;

  /// 'playing' (a game) or 'using' (an app they added).
  final String kind;

  /// Someone else's: the id of their icon on the server (Api.activityIcon), if it has one.
  final String? iconId;

  /// Yours: the icon itself (a PNG).
  final Uint8List? icon;

  /// From the server's `activity` (absent, or from an older server: null).
  static Activity? fromJson(Object? json) {
    if (json is! Map) return null;
    final name = json['name'];
    final since = json['since'];
    final icon = json['icon'];
    if (name is! String || name.isEmpty) return null;
    return Activity(
      name,
      since is num ? DateTime.fromMillisecondsSinceEpoch(since.toInt()) : DateTime.now(),
      kind: json['kind'] == 'using' ? 'using' : 'playing',
      iconId: icon is String && icon.isNotEmpty ? icon : null,
    );
  }

  Map<String, dynamic> toJson() => {
    'kind': kind,
    'name': name,
    'since': since.millisecondsSinceEpoch,
    'icon': ?iconId,
  };
}

/// What someone is listening to on their linked Spotify right now: a song (or a podcast episode), who it's by, its
/// cover and link, and how far in it is (counting on from [started] while it plays).
class Listening {
  const Listening(this.title, {this.kind = 'track', this.artist, this.album, this.image, this.url, this.started, this.duration});

  /// The song's (or episode's) name; empty when it's left out (swearing in it).
  final String title;

  /// 'track' or 'episode'.
  final String kind;

  /// The artists (or the podcast), and the album.
  final String? artist;
  final String? album;

  /// The cover, on Spotify's own server (i.scdn.co).
  final String? image;

  /// The song on open.spotify.com.
  final String? url;

  /// When it would have started had it played straight through, and how long it is.
  final DateTime? started;
  final Duration? duration;

  /// How far in it is now (null when not known).
  Duration? get position {
    if (started == null || duration == null) return null;
    final at = DateTime.now().difference(started!);
    return at.isNegative ? Duration.zero : (at > duration! ? duration! : at);
  }

  /// "Listening to Song" for the small lines (just "Listening to Spotify" when the title was left out).
  String get line => title.isEmpty ? 'Listening to Spotify' : 'Listening to $title';

  /// From the server's `listening` (absent, or from an older server: null). Only Spotify's own links and pictures.
  static Listening? fromJson(Object? json) {
    if (json is! Map || json['on'] != 'spotify') return null;
    String? text(String key) => json[key] is String && (json[key] as String).isNotEmpty ? json[key] as String : null;
    String? link(String key, String host) {
      final uri = Uri.tryParse(text(key) ?? '');
      return uri != null && uri.scheme == 'https' && uri.host == host ? uri.toString() : null;
    }
    return Listening(
      text('title') ?? '',
      kind: json['kind'] == 'episode' ? 'episode' : 'track',
      artist: text('artist'),
      album: text('album'),
      image: link('image', 'i.scdn.co'),
      url: link('url', 'open.spotify.com'),
      started: json['started'] is num ? DateTime.fromMillisecondsSinceEpoch((json['started'] as num).toInt()) : null,
      duration: json['duration'] is num ? Duration(milliseconds: (json['duration'] as num).toInt()) : null,
    );
  }

  Map<String, dynamic> toJson() => {
    'on': 'spotify',
    'kind': kind,
    'title': title,
    'artist': ?artist,
    'album': ?album,
    'image': ?image,
    'url': ?url,
    if (started != null) 'started': started!.millisecondsSinceEpoch,
    if (duration != null) 'duration': duration!.inMilliseconds,
  };
}

/// A stream outside Destinova that's live right now, on a channel someone linked: on Twitch or YouTube, with its link.
class LiveStream {
  const LiveStream(this.on, this.url, {this.channel = '', this.title, this.game, this.since, this.picture});

  /// 'twitch' or 'youtube'.
  final String on;

  /// The stream's page.
  final String url;

  /// Their channel there (a Twitch name, a YouTube @handle).
  final String channel;

  /// The stream's title, what's being played (Twitch's category) and when it started, when the site says.
  final String? title;
  final String? game;
  final DateTime? since;

  /// The stream's picture (its thumbnail there), as a path on the server like a link card's; null when there's none
  /// (an older server).
  final String? picture;

  String get site => on == 'twitch' ? 'Twitch' : 'YouTube';

  /// [channel] as people know it (see [LinkedChannel.nameOf]).
  String get channelName => LinkedChannel.nameOf(channel);

  /// From the server's `live` (absent, or from an older server: none). Only Twitch and YouTube links are taken.
  static List<LiveStream> listFrom(Object? json) => [
    if (json is List)
      for (final l in json)
        if (l is Map && (l['on'] == 'twitch' || l['on'] == 'youtube') && l['url'] is String)
          if (Uri.tryParse(l['url'] as String) case final Uri link
              when link.scheme == 'https' && const {'www.twitch.tv', 'www.youtube.com'}.contains(link.host))
            LiveStream(
              l['on'] as String,
              l['url'] as String,
              channel: l['channel'] is String ? l['channel'] as String : '',
              title: l['title'] is String ? l['title'] as String : null,
              game: l['game'] is String ? l['game'] as String : null,
              since: l['since'] is num ? DateTime.fromMillisecondsSinceEpoch((l['since'] as num).toInt()) : null,
              picture: l['picture'] is String && (l['picture'] as String).startsWith('/api/links/image?')
                  ? l['picture'] as String
                  : null,
            ),
  ];

  Map<String, dynamic> toJson() => {
    'on': on,
    'url': url,
    'channel': channel,
    'title': ?title,
    'game': ?game,
    if (since != null) 'since': since!.millisecondsSinceEpoch,
    'picture': ?picture,
  };
}

/// A Twitch or YouTube channel someone linked and chose to show on their profile card, with its link.
class LinkedChannel {
  const LinkedChannel(this.on, this.channel, this.url);

  /// 'twitch' or 'youtube'.
  final String on;

  /// Their channel there, as the server keeps it (a Twitch name; a YouTube '@handle', 'channel/UC…', 'c/Name').
  final String channel;

  /// The channel's page.
  final String url;

  String get site => on == 'twitch' ? 'Twitch' : 'YouTube';
  String get name => nameOf(channel);

  /// A channel as people know it: a Twitch name or '@handle' as it is, an older YouTube link's name without 'c/' or
  /// 'user/', and nothing for a YouTube channel only known by its id.
  static String nameOf(String channel) => channel.startsWith('channel/')
      ? ''
      : channel.startsWith('c/') || channel.startsWith('user/')
      ? channel.substring(channel.indexOf('/') + 1)
      : channel;

  /// From the server's `channels` on a profile (absent, or from an older server: none). Only Twitch and YouTube
  /// links are taken.
  static List<LinkedChannel> listFrom(Object? json) => [
    if (json is List)
      for (final c in json)
        if (c is Map && (c['on'] == 'twitch' || c['on'] == 'youtube') && c['url'] is String && c['channel'] is String)
          if (Uri.tryParse(c['url'] as String) case final Uri link
              when link.scheme == 'https' && link.host == (c['on'] == 'twitch' ? 'www.twitch.tv' : 'www.youtube.com'))
            LinkedChannel(c['on'] as String, c['channel'] as String, c['url'] as String),
  ];
}

/// Someone sharing their screen in a call right now ("Streaming now"), only told to those who can get into that call:
/// since when, and where: a server's voice room, or a DM's or group chat's call.
class Streaming {
  const Streaming(
    this.since, {
    this.serverId,
    this.serverName,
    this.roomId,
    this.roomName,
    this.callId,
    this.canJoin = true,
  });
  final DateTime since;

  /// In a server's voice room you can see: the server and the room.
  final String? serverId;
  final String? serverName;
  final String? roomId;
  final String? roomName;

  /// In the call of a DM or group chat you're in: that chat.
  final String? callId;

  /// False for a room you see but can't join (only some roles can).
  final bool canJoin;

  /// Whether you can go and watch it.
  bool get canWatch => callId != null || (serverId != null && roomId != null && canJoin);

  /// From the server's `streaming` (absent, or from an older server: null).
  static Streaming? fromJson(Object? json) {
    if (json is! Map) return null;
    final since = json['since'];
    String? text(String key) => json[key] is String ? json[key] as String : null;
    return Streaming(
      since is num ? DateTime.fromMillisecondsSinceEpoch(since.toInt()) : DateTime.now(),
      serverId: text('server'),
      serverName: text('serverName'),
      roomId: text('room'),
      roomName: text('roomName'),
      callId: text('call'),
      canJoin: json['canJoin'] != false,
    );
  }

  Map<String, dynamic> toJson() => {
    'since': since.millisecondsSinceEpoch,
    'server': ?serverId,
    'serverName': ?serverName,
    'room': ?roomId,
    'roomName': ?roomName,
    'call': ?callId,
    if (!canJoin) 'canJoin': false,
  };
}

/// A custom status: an emoji and/or a short line of text people see under your name, and when it clears itself (null:
/// when you clear it).
class CustomStatus {
  const CustomStatus({this.emoji, this.text = '', this.until});

  /// An ordinary emoji, or a custom one (yours or a server's) as <:name:id>.
  final String? emoji;
  final String text;
  final DateTime? until;

  /// Over once its time has passed (the server stops sending it then too; this covers lists loaded before).
  bool get expired => until != null && !until!.isAfter(DateTime.now());

  /// The emoji and the text as one line.
  String get label => [?emoji, if (text.isNotEmpty) text].join(' ');

  /// From the server's `customStatus` (absent, or from an older server: null).
  static CustomStatus? fromJson(Object? json) {
    if (json is! Map) return null;
    // A custom emoji comes as `customEmoji`, apart, so apps from before show just the text.
    final custom = json['customEmoji'];
    final emoji = custom is String && CustomEmoji.fromToken(custom) != null ? custom : json['emoji'];
    final text = json['text'];
    final until = json['until'];
    final status = CustomStatus(
      emoji: emoji is String && emoji.isNotEmpty ? emoji : null,
      text: text is String ? text : '',
      until: until is num ? DateTime.fromMillisecondsSinceEpoch(until.toInt()) : null,
    );
    return status.emoji == null && status.text.isEmpty ? null : status;
  }

  Map<String, dynamic> toJson() => {
    if (emoji != null) (CustomEmoji.fromToken(emoji!) != null ? 'customEmoji' : 'emoji'): emoji,
    if (text.isNotEmpty) 'text': text,
    if (until != null) 'until': until!.millisecondsSinceEpoch,
  };
}

/// The name people see: the display name they chose (the server sends it with everyone it names), else their username
/// without the # and 4 numbers people add them by ("ana" for "ana#4821").
String shownName(String username) => displayNameOf(username) ?? handleName(username);

/// The latest display name, without applying the fallback to the handle.
String? displayNameOf(String username) => _displayNames[username];

/// A username without its # and 4 numbers ("ana" for "ana#4821"): what @mentions use.
String handleName(String username) => username.replaceAll(_tag, '');

/// Display names by username, as the server last sent them; null for someone it says has none.
final _displayNames = <String, String?>{};

/// The font someone picked for their name (an id from font_choices.dart's nameFonts), as the server last sent it; null
/// for the app's own font.
String? nameFontOf(String username) => _nameFonts[username];

/// Every font someone the app knows of picked for their name, by its id.
Set<String> get nameFontsInUse => _nameFonts.values.toSet();

/// Name fonts by username, as the server last sent them (only people who picked one).
final _nameFonts = <String, String>{};

/// Remembers the display name and name font (or that there's none) of a person the server named; gives the name.
String? _learnName(Map json) {
  final username = json['username'];
  if (username is! String) return null;
  final font = json['nameFont'];
  if (font is String && font.isNotEmpty) {
    if (_nameFonts[username] != font) namesTurn++;
    _nameFonts[username] = font;
  } else if (_nameFonts.remove(username) != null) {
    namesTurn++;
  }
  final shown = json['displayName'];
  final name = shown is String && shown.isNotEmpty ? shown : null;
  if (_displayNames[username] != name) namesTurn++;
  return _displayNames[username] = name;
}

/// Goes up each time someone's display name or name font really changed: what shows names without listening for
/// them (the chat beside the channels on a PC) is built again only then.
int namesTurn = 0;

/// Goes through an answer from the server for everyone it names (see _learnName).
void learnNames(Object? json) => _eachPerson(json, _learnName);

/// The same for a page kept on the device, but only for people the server hasn't named since the app started: what it
/// says is newer. (Not that they have no name: the page doesn't say it everywhere.) [namesTurn] stays as it is, as
/// nothing on screen shows someone the app had never heard of.
void learnKeptNames(Object? json) => _eachPerson(json, (person) {
  if (person['displayName'] == null && person['nameFont'] == null) return;
  if (_displayNames.containsKey(person['username'])) return;
  final turn = namesTurn;
  _learnName(person);
  namesTurn = turn;
});

void _eachPerson(Object? json, void Function(Map json) found) {
  if (json is Map) {
    found(json);
    for (final value in json.values) {
      if (value is Map || value is List) _eachPerson(value, found);
    }
  } else if (json is List) {
    for (final value in json) {
      if (value is Map || value is List) _eachPerson(value, found);
    }
  }
}
final _tag = RegExp(r'#\d{4}\b');

/// A server role: a name and a colour, given to members by the owner, or to everyone who joins when [auto].
class Role {
  Role(
    this.id,
    this.name,
    this.color, {
    this.auto = false,
    this.permissions = const [],
    this.color2,
    this.animated = false,
    this.icon,
    this.iconPicture,
    this.platform,
    this.hidden = false,
    this.plain = false,
    this.mentionable = true,
    this.noLinks = false,
    this.noEmbeds = false,
  });

  /// Its members can't send links in the server (the owner, admins and moderators can).
  final bool noLinks;

  /// Its members' links show no preview card.
  final bool noEmbeds;

  /// Whether anyone can @mention it. When not, only those who can mention everyone can
  /// ([Group.canMentionEveryone]).
  final bool mentionable;

  /// Not shown on its members' profiles.
  final bool hidden;

  /// Doesn't colour its members' names: their next role down that does, does.
  final bool plain;

  /// Set for a platform role ('windows', 'android', 'ios' or 'browser'): kept up to date by the server, given to everyone in
  /// the server who uses that app. It gives no permissions and can't be given, taken or deleted by hand.
  final String? platform;

  /// Shown next to its members' names: an emoji, or a picture ([iconPicture] is its version, to fetch it by).
  final String? icon;
  final String? iconPicture;
  bool get hasIcon => icon != null || iconPicture != null;
  final String id;
  final String name;

  /// 0xRRGGBB.
  final int color;

  /// With this, names show as a gradient from [color] to it; [animated] makes the gradient slowly slide along.
  final int? color2;
  final bool animated;
  final bool auto;

  /// What it lets its members do (see [ServerPermission]).
  final List<String> permissions;
  factory Role.fromJson(Map<String, dynamic> json) => Role(
    json['id'] as String,
    json['name'] as String,
    (json['color'] as num).toInt(),
    auto: json['auto'] == true,
    permissions: [for (final p in json['permissions'] as List? ?? []) p as String],
    color2: (json['color2'] as num?)?.toInt(),
    animated: json['animated'] == true,
    icon: json['icon'] as String?,
    iconPicture: json['iconPicture'] as String?,
    platform: json['platform'] as String?,
    hidden: json['hidden'] == true,
    plain: json['plain'] == true,
    mentionable: json['mentionable'] != false,
    noLinks: json['noLinks'] == true,
    noEmbeds: json['noEmbeds'] == true,
  );
}

/// Where this copy of the app came from (see the x-app-store header).
final String _appStore = kIsWeb
    ? 'none'
    : defaultTargetPlatform == TargetPlatform.iOS
    ? 'apple'
    : !const bool.fromEnvironment('STORE_APP')
    ? 'none'
    : defaultTargetPlatform == TargetPlatform.android
    ? 'google'
    : 'microsoft';

/// Which app this is, sent with every request ('windows', 'android', 'ios', 'macos', 'web' or 'other').
final String platformName = kIsWeb
    ? 'web'
    : switch (defaultTargetPlatform) {
        TargetPlatform.windows => 'windows',
        TargetPlatform.android => 'android',
        TargetPlatform.iOS => 'ios',
        TargetPlatform.macOS => 'macos',
        _ => 'other',
      };

/// What a role can let its members do in a server. Admin is all of them; deleting the server stays the owner's.
abstract final class ServerPermission {
  static const admin = 'admin';
  static const manageServer = 'manage_server';
  static const manageRoles = 'manage_roles';
  static const manageChannels = 'manage_channels';
  static const manageMessages = 'manage_messages';
  static const kick = 'kick';
  static const ban = 'ban';
  static const disconnect = 'disconnect';
  static const mute = 'mute';
  static const move = 'move';
  static const manageNicknames = 'manage_nicknames';
  static const mentionEveryone = 'mention_everyone';
  static const bypassSlowMode = 'bypass_slow_mode';

  /// In the order the role editor lists them: (permission, name, what it lets someone do).
  static const all = [
    (admin, 'Administrator', 'Everything the owner can do, except delete the server.'),
    (
      manageServer,
      'Manage server',
      'Rename the server, make new invite codes, and set the welcome and goodbye messages.',
    ),
    (manageRoles, 'Manage roles', 'Make, edit and give out roles below their own highest role.'),
    (manageChannels, 'Manage channels', 'Add, rename and delete text channels and voice rooms.'),
    (manageMessages, 'Manage messages', 'Delete other people’s messages.'),
    (kick, 'Kick members', 'Remove people from the server. They can come back with an invite.'),
    (ban, 'Ban members', 'Remove people and keep them out, and lift bans.'),
    (disconnect, 'Disconnect members', 'Take people out of voice rooms.'),
    (mute, 'Mute members', 'Stop people from writing in the text channels and talking in voice for a while (/mute).'),
    (move, 'Move members', 'Move people between voice rooms.'),
    (manageNicknames, 'Manage nicknames', 'Change or clear the nicknames of people below them.'),
    (
      mentionEveryone,
      'Mention @everyone, @here and all roles',
      'Ping everyone in the server, everyone online, and roles that don’t let just anyone mention them.',
    ),
    (bypassSlowMode, 'Ignore slow mode', 'Write in slow-mode channels without waiting between messages.'),
  ];

  /// What this app knows about, sent when saving a role: the server keeps any others the role has as they are.
  static List<String> get known => [for (final p in all) p.$1];
}

/// A moderator moved you from one of a server's voice rooms ([from]) to another ([roomId]).
class VoiceMove {
  VoiceMove(this.id, this.groupId, this.from, this.roomId, this.roomName, this.by);
  final String id, groupId, from, roomId, roomName, by;
  factory VoiceMove.fromJson(Map<String, dynamic> json) => VoiceMove(
    json['id'] as String? ?? '',
    json['groupId'] as String? ?? '',
    json['from'] as String? ?? '',
    json['roomId'] as String? ?? '',
    json['roomName'] as String? ?? '',
    json['by'] as String? ?? '',
  );
}

/// A server's onboarding: what someone joining sees first (a welcome, rules to accept and questions whose answers give
/// roles). `{server}` in [title] and [text] is the server's name ([filled]).
class Onboarding {
  const Onboarding({
    this.enabled = false,
    this.title = '',
    this.text = '',
    this.color,
    this.button = '',
    this.rules = const [],
    this.questions = const [],
    this.channels = const [],
  });
  final bool enabled;

  /// "Start here": up to three public channels offered at the end, to open one.
  final List<String> channels;
  final String title;
  final String text;

  /// The welcome's colour (0xRRGGBB); null: the app's accent.
  final int? color;

  /// The last button's words ('' : "Finish").
  final String button;
  final List<String> rules;
  final List<OnboardingQuestion> questions;

  static String filled(String words, String server) => words.replaceAll('{server}', server);

  factory Onboarding.fromJson(Map<String, dynamic> json) => Onboarding(
    enabled: json['enabled'] == true,
    title: json['title'] as String? ?? '',
    text: json['text'] as String? ?? '',
    color: (json['color'] as num?)?.toInt(),
    button: json['button'] as String? ?? '',
    rules: (json['rules'] as List?)?.cast<String>() ?? const [],
    questions: [for (final q in json['questions'] as List? ?? []) OnboardingQuestion.fromJson(q as Map<String, dynamic>)],
    channels: (json['channels'] as List?)?.cast<String>() ?? const [],
  );
  Map<String, Object?> toJson() => {
    'enabled': enabled,
    'title': title,
    'text': text,
    'color': color,
    'button': button,
    'rules': rules,
    'questions': [for (final q in questions) q.toJson()],
    'channels': channels,
  };
}

class OnboardingQuestion {
  const OnboardingQuestion({
    required this.id,
    this.title = '',
    this.description = '',
    this.multiple = false,
    this.required = false,
    this.options = const [],
  });
  final String id;
  final String title;
  final String description;

  /// Whether more than one answer can be picked.
  final bool multiple;

  /// Whether it has to be answered to finish.
  final bool required;
  final List<OnboardingOption> options;
  factory OnboardingQuestion.fromJson(Map<String, dynamic> json) => OnboardingQuestion(
    id: json['id'] as String? ?? '',
    title: json['title'] as String? ?? '',
    description: json['description'] as String? ?? '',
    multiple: json['multiple'] == true,
    required: json['required'] == true,
    options: [for (final o in json['options'] as List? ?? []) OnboardingOption.fromJson(o as Map<String, dynamic>)],
  );
  Map<String, Object?> toJson() => {
    'id': id,
    'title': title,
    'description': description,
    'multiple': multiple,
    'required': required,
    'options': [for (final o in options) o.toJson()],
  };
}

/// One answer to an onboarding question: picking it gives [roleIds] (and so the channels those roles see).
class OnboardingOption {
  const OnboardingOption({required this.id, this.label = '', this.description = '', this.emoji, this.roleIds = const []});
  final String id;
  final String label;
  final String description;
  final String? emoji;
  final List<String> roleIds;
  factory OnboardingOption.fromJson(Map<String, dynamic> json) => OnboardingOption(
    id: json['id'] as String? ?? '',
    label: json['label'] as String? ?? '',
    description: json['description'] as String? ?? '',
    emoji: json['emoji'] as String?,
    roleIds: (json['roleIds'] as List?)?.cast<String>() ?? const [],
  );
  Map<String, Object?> toJson() => {
    'id': id,
    'label': label,
    'description': description,
    if (emoji != null && emoji!.isNotEmpty) 'emoji': emoji,
    'roleIds': roleIds,
  };
}

/// What a server says when someone joins or leaves, and where (a text channel's id; null when it's off).
/// `{user}` and `{server}` in the text are filled in with the person's and the server's names.
class ServerSettings {
  ServerSettings({
    this.welcomeChannelId,
    this.welcomeText = '',
    this.goodbyeChannelId,
    this.goodbyeText = '',
    this.levelsOn = false,
    this.levelAnnounce = true,
    this.levelChannelId,
    this.levelText = '',
    this.levelRoles = const [],
    this.blockedWords = const [],
    this.profanityFilter = false,
    this.filterPunish = const FilterPunishment(),
    this.everyoneMentions = false,
    this.inviteButton = const InviteButton(),
    this.inviteChannelId,
  });

  /// How the button on this server's invite cards looks.
  final InviteButton inviteButton;

  /// The channel people joining with the invite open in (null: the usual one). Always one everyone can see.
  final String? inviteChannelId;

  /// Whether everyone in the server can use @everyone, @here and mention every role (off: only roles with
  /// [ServerPermission.mentionEveryone]).
  final bool everyoneMentions;
  final String? welcomeChannelId;
  final String welcomeText;
  final String? goodbyeChannelId;
  final String goodbyeText;

  /// Levels: whether they're on, whether a level-up is announced, where (null: in the channel they wrote in), what it
  /// says (`{user}`, `{level}`, `{server}`), and the roles given at each level.
  final bool levelsOn;
  final bool levelAnnounce;
  final String? levelChannelId;
  final String levelText;
  final List<LevelReward> levelRoles;

  /// The word filter: words and phrases messages in the server may not have (whole words, any case; a * at either
  /// end also matches inside longer words).
  final List<String> blockedWords;

  /// The profanity filter: whether common swearing and slurs (a list built into the server) are blocked too.
  final bool profanityFilter;

  /// What happens to someone who uses a blocked word.
  final FilterPunishment filterPunish;
  factory ServerSettings.fromJson(Map<String, dynamic> json) => ServerSettings(
    welcomeChannelId: json['welcomeChannelId'] as String?,
    welcomeText: json['welcomeText'] as String? ?? '',
    goodbyeChannelId: json['goodbyeChannelId'] as String?,
    goodbyeText: json['goodbyeText'] as String? ?? '',
    levelsOn: json['levelsOn'] == true,
    levelAnnounce: json['levelAnnounce'] != false,
    levelChannelId: json['levelChannelId'] as String?,
    levelText: json['levelText'] as String? ?? '',
    levelRoles: [for (final r in json['levelRoles'] as List? ?? []) LevelReward.fromJson(r as Map<String, dynamic>)],
    blockedWords: (json['blockedWords'] as List?)?.cast<String>() ?? const [],
    profanityFilter: json['profanityFilter'] == true,
    filterPunish: json['filterPunish'] is Map<String, dynamic>
        ? FilterPunishment.fromJson(json['filterPunish'] as Map<String, dynamic>)
        : const FilterPunishment(),
    everyoneMentions: json['everyoneMentions'] == true,
    inviteButton: InviteButton.fromJson(json['inviteButton']),
    inviteChannelId: json['inviteChannelId'] as String?,
  );
}

/// What a server's word filter does to someone who uses a blocked word: with [mute] on, [warnings] warnings first,
/// then a mute each time, [muteMinutes] long at first and then the same ([growth] 'same'), [stepMinutes] longer each
/// time ('add') or twice as long ('double'). After [kickAfter] mutes (0: never) the next one kicks them, or bans them
/// ([removal] 'ban'). Offences are forgotten [resetDays] after the last one (0: never).
class FilterPunishment {
  const FilterPunishment({
    this.mute = false,
    this.warnings = 1,
    this.muteMinutes = 10,
    this.growth = 'add',
    this.stepMinutes = 10,
    this.kickAfter = 0,
    this.removal = 'kick',
    this.resetDays = 7,
  });
  final bool mute;
  final int warnings;
  final int muteMinutes;
  final String growth;
  final int stepMinutes;
  final int kickAfter;
  final String removal;
  final int resetDays;

  factory FilterPunishment.fromJson(Map<String, dynamic> json) => FilterPunishment(
    mute: json['mute'] == true,
    warnings: (json['warnings'] as num?)?.toInt() ?? 1,
    muteMinutes: (json['muteMinutes'] as num?)?.toInt() ?? 10,
    growth: json['growth'] as String? ?? 'add',
    stepMinutes: (json['stepMinutes'] as num?)?.toInt() ?? 10,
    kickAfter: (json['kickAfter'] as num?)?.toInt() ?? 0,
    removal: json['removal'] as String? ?? 'kick',
    resetDays: (json['resetDays'] as num?)?.toInt() ?? 7,
  );
}

/// A role given to whoever reaches [level] in a server.
class LevelReward {
  const LevelReward(this.level, this.roleId);
  final int level;
  final String roleId;
  factory LevelReward.fromJson(Map<String, dynamic> json) =>
      LevelReward((json['level'] as num).toInt(), json['roleId'] as String);
  Map<String, dynamic> toJson() => {'level': level, 'roleId': roleId};
}

/// Someone on a server's leaderboard: their XP, level, how far into it they are ([into] of [next] XP to the next
/// one), and their place (null when they have no XP yet).
class LevelEntry {
  LevelEntry({
    required this.userId,
    required this.username,
    required this.xp,
    required this.level,
    required this.into,
    required this.next,
    this.rank,
  });
  final String userId;
  final String username;
  final int xp;
  final int level;
  final int into;
  final int next;
  final int? rank;
  factory LevelEntry.fromJson(Map<String, dynamic> json) => LevelEntry(
    userId: json['userId'] as String,
    username: json['username'] as String? ?? '',
    xp: (json['xp'] as num? ?? 0).toInt(),
    level: (json['level'] as num? ?? 0).toInt(),
    into: (json['into'] as num? ?? 0).toInt(),
    next: (json['next'] as num? ?? 100).toInt(),
    rank: (json['rank'] as num?)?.toInt(),
  );
}

/// A server's leaderboard: the top people by XP, and you.
class Leaderboard {
  Leaderboard({required this.on, required this.people, required this.me, this.xpPerMessage = 20});
  final bool on;
  final List<LevelEntry> people;
  final LevelEntry me;
  final int xpPerMessage;
  factory Leaderboard.fromJson(Map<String, dynamic> json) => Leaderboard(
    on: json['on'] == true,
    people: [for (final p in json['people'] as List? ?? []) LevelEntry.fromJson(p as Map<String, dynamic>)],
    me: LevelEntry.fromJson(json['me'] as Map<String, dynamic>),
    xpPerMessage: (json['xpPerMessage'] as num? ?? 20).toInt(),
  );
}

class GroupSummary {
  GroupSummary(
    this.id,
    this.name,
    this.isOwner, {
    this.unread = false,
    this.mentions = 0,
    this.tags = 0,
    this.updates = 0,
    this.voice = 0,
    this.voicePeople = const [],
    this.icon,
    this.latestFrom,
    this.latestFromName,
    this.latestText,
    this.latestChannel,
    this.latestChannelId,
    this.latestMessageId,
  });
  final String id;
  final String name;
  final bool isOwner;

  /// The newest of [mentions]: who sent it (username, and the name they show) and its words, for the notification.
  final String? latestFrom;
  final String? latestFromName;
  final String? latestText;
  final String? latestChannel;
  final String? latestChannelId;
  final String? latestMessageId;

  /// Its icon's version, if it has one (see [Api.groupIcon]).
  final String? icon;

  /// Something new in one of its text channels.
  final bool unread;

  /// Unread messages that @mention you or reply to you: the only ones a server counts.
  final int mentions;

  /// How many of [mentions] @name you (the rest only reply to you).
  final int tags;

  /// Updates channels you follow with an update you haven't read (one each, however many).
  final int updates;

  /// How many people are in its voice rooms right now (that you can see).
  final int voice;

  /// The usernames of the first few of [voice], for their pictures when you hover the server.
  final List<String> voicePeople;

  /// Whether nothing at all differs between this and [other].
  bool sameAs(GroupSummary other) => listEquals(_told, other._told) && listEquals(voicePeople, other.voicePeople);
  List<Object?> get _told => [
    id, name, isOwner, unread, mentions, tags, updates, voice, icon, //
    latestFrom, latestFromName, latestText, latestChannel, latestChannelId, latestMessageId,
  ];
  factory GroupSummary.fromJson(Map<String, dynamic> json) => GroupSummary(
    json['id'] as String,
    json['name'] as String,
    json['isOwner'] == true,
    unread: json['unread'] == true,
    mentions: (json['mentions'] as num?)?.toInt() ?? 0,
    tags: (json['tags'] as num?)?.toInt() ?? 0,
    updates: (json['updates'] as num?)?.toInt() ?? 0,
    voice: (json['voice'] as num?)?.toInt() ?? 0,
    voicePeople: [for (final u in (json['voicePeople'] as List? ?? [])) u as String],
    icon: json['icon'] as String?,
    latestFrom: (json['latest'] as Map?)?['username'] as String?,
    latestFromName: (json['latest'] as Map?)?['displayName'] as String?,
    latestText: (json['latest'] as Map?)?['text'] as String?,
    latestChannelId: (json['latest'] as Map?)?['channelId'] as String?,
    latestMessageId: (json['latest'] as Map?)?['messageId'] as String?,
    latestChannel: (json['latest'] as Map?)?['channel'] as String?,
  );
  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'isOwner': isOwner,
    'unread': unread,
    'mentions': mentions,
    'tags': tags,
    'icon': icon,
  };
}

/// A custom emoji: one of a server's own, written :name: in messages and reactions in its server, or one of yours or
/// of a server you're in, written <:name:id> ([token]) anywhere.
class CustomEmoji {
  CustomEmoji(this.id, this.name, {this.savedFrom});
  final String id;
  final String name;

  /// For one of yours saved from someone else's: the emoji it was saved from.
  final String? savedFrom;
  String get code => ':$name:';
  String get token => '<:$name:$id>';
  factory CustomEmoji.fromJson(Map<String, dynamic> json) =>
      CustomEmoji(json['id'] as String, json['name'] as String, savedFrom: json['savedFrom'] as String?);

  /// <:name:id> in words.
  static final tokenPattern = RegExp(r'<:([A-Za-z0-9_]{2,32}):([A-Za-z0-9-]{8,64})>');

  /// The emoji written [token] (<:name:id>), or null if it isn't one.
  static CustomEmoji? fromToken(String token) {
    final match = tokenPattern.matchAsPrefix(token);
    return match == null || match.end != token.length ? null : CustomEmoji(match[2]!, match[1]!);
  }
}

/// Your own emojis, and those of each server you're in: all of them work anywhere.
class MyEmojis {
  const MyEmojis({this.mine = const [], this.servers = const []});
  final List<CustomEmoji> mine;
  final List<ServerEmojis> servers;

  factory MyEmojis.fromJson(Map<String, dynamic> json) => MyEmojis(
    mine: [for (final e in json['mine'] as List? ?? []) CustomEmoji.fromJson(e as Map<String, dynamic>)],
    servers: [for (final s in json['servers'] as List? ?? []) ServerEmojis.fromJson(s as Map<String, dynamic>)],
  );

  /// Every one of them: yours first.
  Iterable<CustomEmoji> get all => [...mine, for (final s in servers) ...s.emojis];

  /// Whether [other] has the same emojis and servers, in the same order.
  bool sameAs(MyEmojis other) => listEquals(_told, other._told);
  List<Object> get _told => [
    for (final e in mine) (e.id, e.name, e.savedFrom),
    for (final s in servers) ...[(s.id, s.name, s.icon, null), for (final e in s.emojis) (e.id, e.name, e.savedFrom)],
  ];

  /// Whether [emoji] (or the one it's a copy of) is already one of yours.
  bool has(CustomEmoji emoji) =>
      mine.any((e) => e.id == emoji.id || e.savedFrom == emoji.id || (emoji.savedFrom != null && e.id == emoji.savedFrom));
}

/// A server's emojis, as you can use them anywhere.
class ServerEmojis {
  const ServerEmojis(this.id, this.name, this.emojis, {this.icon});
  final String id;
  final String name;
  final String? icon;
  final List<CustomEmoji> emojis;

  factory ServerEmojis.fromJson(Map<String, dynamic> json) => ServerEmojis(
    json['id'] as String,
    json['name'] as String? ?? '',
    [for (final e in json['emojis'] as List? ?? []) CustomEmoji.fromJson(e as Map<String, dynamic>)],
    icon: json['icon'] as String?,
  );
}

/// One of a server's soundboard sounds: anyone in its voice rooms can play it for the room.
class SoundboardSound {
  SoundboardSound(this.id, this.name, this.emoji, this.path, {this.length});
  final String id;
  final String name;
  final String emoji;

  /// Where its file is on the server (no sign-in needed: the address has a key); see [Api.soundUrl].
  final String path;

  /// How long it plays, when the server could tell.
  final Duration? length;
  factory SoundboardSound.fromJson(Map<String, dynamic> json) => SoundboardSound(
    json['id'] as String,
    json['name'] as String? ?? '',
    json['emoji'] as String? ?? '🔊',
    json['url'] as String? ?? '',
    length: json['duration'] is num ? Duration(milliseconds: (json['duration'] as num).toInt()) : null,
  );
}

/// A text channel in a group, with how many messages you haven't seen yet.
/// A ticket in a tickets channel: a bug report, feature request, question or something else.
class Ticket {
  Ticket({
    required this.id,
    required this.number,
    required this.kind,
    required this.title,
    required this.status,
    required this.authorId,
    required this.authorName,
    required this.createdAt,
    required this.updatedAt,
    this.replies = 0,
    this.votes = 0,
    this.voted = false,
    this.appVersion,
    this.platform,
    this.body,
    this.editedAt,
    this.channelId,
    this.pictureCount = 0,
    this.videoCount = 0,
    this.pictures = const [],
    this.kindName,
    this.kindIcon,
  });

  factory Ticket.fromJson(Map<String, dynamic> json) => Ticket(
    id: json['id'] as String,
    number: (json['number'] as num).toInt(),
    kind: json['kind'] as String,
    title: json['title'] as String,
    status: json['status'] as String,
    authorId: (json['author'] as Map)['id'] as String,
    authorName: (json['author'] as Map)['username'] as String? ?? 'Someone',
    createdAt: DateTime.fromMillisecondsSinceEpoch((json['createdAt'] as num).toInt()),
    updatedAt: DateTime.fromMillisecondsSinceEpoch((json['updatedAt'] as num).toInt()),
    replies: (json['replies'] as num?)?.toInt() ?? 0,
    votes: (json['votes'] as num?)?.toInt() ?? 0,
    voted: json['voted'] == true,
    appVersion: json['appVersion'] as String?,
    platform: json['platform'] as String?,
    body: json['body'] as String?,
    editedAt: json['editedAt'] is num ? DateTime.fromMillisecondsSinceEpoch((json['editedAt'] as num).toInt()) : null,
    channelId: json['channelId'] as String?,
    pictureCount: (json['pictureCount'] as num?)?.toInt() ?? 0,
    videoCount: (json['videoCount'] as num?)?.toInt() ?? 0,
    pictures: _ticketPictures(json['pictures'], json['videos']),
    kindName: json['kindName'] as String?,
    kindIcon: json['kindIcon'] as String?,
  );

  final String id;
  final int number;

  /// Its type: one of the channel's ticket types ('bug', 'feature', 'question' and 'other' unless the channel has its
  /// own), with that type's name and icon (null from servers before custom types).
  final String kind;
  final String? kindName;
  final String? kindIcon;
  final String title;

  /// 'open', 'in_progress', 'done' or 'closed'.
  final String status;
  final String authorId;
  final String authorName;
  final DateTime createdAt;
  final DateTime updatedAt;
  final int replies;
  final int votes;
  final bool voted;

  /// The app version and platform it was opened from.
  final String? appVersion;
  final String? platform;

  /// The description (only when the ticket itself was asked for).
  final String? body;

  /// When its type, title or description was last changed (null: never).
  final DateTime? editedAt;

  /// The tickets channel it's in (null from servers before pictures).
  final String? channelId;

  /// How many pictures and videos it has, and (only when the ticket itself was asked for) the pictures, then the
  /// videos ([ChatPicture.video]).
  final int pictureCount;
  final int videoCount;
  final List<ChatPicture> pictures;
}

List<ChatPicture> _ticketPictures(Object? pictures, Object? videos) => [
  if (pictures is List)
    for (final p in pictures)
      if (p is Map<String, dynamic>) ChatPicture.fromJson(p),
  if (videos is List)
    for (final v in videos)
      if (v is Map<String, dynamic>) ChatPicture.fromJson(v, video: true),
];

/// One type of ticket in a tickets channel: its name, icon (one of [TicketSettings.icons]) and what to write.
class TicketType {
  const TicketType(this.id, this.name, {this.icon = 'note', this.hint = ''});
  factory TicketType.fromJson(Map<String, dynamic> json) => TicketType(
    json['id'] as String? ?? '',
    json['name'] as String? ?? '',
    icon: json['icon'] as String? ?? 'note',
    hint: json['hint'] as String? ?? '',
  );

  /// Empty for a new type (the server gives it one).
  final String id;
  final String name;
  final String icon;
  final String hint;
  Map<String, dynamic> toJson() => {if (id.isNotEmpty) 'id': id, 'name': name, 'icon': icon, 'hint': hint};
}

/// How a tickets channel works, as its server set it up.
class TicketSettings {
  const TicketSettings({
    this.types = defaultTypes,
    this.private = false,
    this.votes = true,
    this.appInfo = true,
    this.intro = '',
    this.helperRoles,
  });
  factory TicketSettings.fromJson(Map<String, dynamic>? json) => json == null
      ? const TicketSettings()
      : TicketSettings(
          types: [
            for (final t in json['types'] as List? ?? const [])
              if (t is Map<String, dynamic>) TicketType.fromJson(t),
          ].ifEmpty(defaultTypes),
          private: json['private'] == true,
          votes: json['votes'] != false,
          appInfo: json['appInfo'] != false,
          intro: json['intro'] as String? ?? '',
          helperRoles: (json['helperRoles'] as List?)?.cast<String>(),
        );

  /// The icons a type can have.
  static const icons = ['bug', 'idea', 'question', 'note', 'help', 'report', 'shop', 'person', 'shield', 'star', 'chat', 'tool'];
  static const defaultTypes = [
    TicketType(
      'bug',
      'Bug',
      icon: 'bug',
      hint: 'What happened, and what did you expect? How can someone make it happen again?',
    ),
    TicketType('feature', 'Feature request', icon: 'idea', hint: 'What would you like, and what would you use it for?'),
    TicketType('question', 'Question', icon: 'question', hint: 'What do you want to know?'),
    TicketType('other', 'Other', icon: 'note', hint: 'Tell us more.'),
  ];

  final List<TicketType> types;

  /// Each person sees only their own tickets (those who look after them see all).
  final bool private;
  final bool votes;

  /// Whether the app's version and platform go with each ticket.
  final bool appInfo;

  /// Words shown above the tickets and in the new-ticket form.
  final String intro;

  /// The roles that look after the tickets (only for those who can change the settings).
  final List<String>? helperRoles;
}

extension on List<TicketType> {
  List<TicketType> ifEmpty(List<TicketType> other) => isEmpty ? other : this;
}

class TicketList {
  TicketList(
    this.tickets, {
    required this.canOpen,
    required this.canManage,
    this.seenUpTo,
    this.settings = const TicketSettings(),
    this.canSetUp = false,
  });
  factory TicketList.fromJson(Map<String, dynamic> json) => TicketList(
    [for (final t in json['tickets'] as List) Ticket.fromJson(t as Map<String, dynamic>)],
    canOpen: json['canOpen'] == true,
    canManage: json['canManage'] == true,
    seenUpTo: (json['seenUpTo'] as num?)?.toInt(),
    settings: TicketSettings.fromJson(json['settings'] as Map<String, dynamic>?),
    canSetUp: json['canSetUp'] == true,
  );
  final List<Ticket> tickets;
  final bool canOpen;
  final bool canManage;

  /// How the channel works, and whether you can change that (you can manage channels).
  final TicketSettings settings;
  final bool canSetUp;

  /// The ticket number you had seen up to before this look at the list (null from older servers): the ones after it,
  /// by others, are new to you.
  final int? seenUpTo;
}

/// A reply to a ticket, or (kind 'status') a change of its status, [text] being the new status.
class TicketReply {
  TicketReply({
    required this.id,
    required this.authorId,
    required this.authorName,
    required this.text,
    required this.at,
    this.kind,
    this.pictures = const [],
  });
  factory TicketReply.fromJson(Map<String, dynamic> json) => TicketReply(
    id: json['id'] as String,
    authorId: (json['author'] as Map)['id'] as String,
    authorName: (json['author'] as Map)['username'] as String? ?? 'Someone',
    text: json['text'] as String,
    at: DateTime.fromMillisecondsSinceEpoch((json['createdAt'] as num).toInt()),
    kind: json['kind'] as String?,
    pictures: _ticketPictures(json['pictures'], json['videos']),
  );
  final String id;
  final String authorId;
  final String authorName;
  final String text;
  final DateTime at;
  final String? kind;

  /// Pictures and videos sent with it (screenshots, recordings); its text may be empty when it has some.
  final List<ChatPicture> pictures;
}

class TicketDetail {
  TicketDetail(
    this.ticket,
    this.replies, {
    required this.canReply,
    required this.canManage,
    required this.mine,
    this.settings = const TicketSettings(),
  });
  factory TicketDetail.fromJson(Map<String, dynamic> json) => TicketDetail(
    Ticket.fromJson(json['ticket'] as Map<String, dynamic>),
    [for (final r in json['replies'] as List) TicketReply.fromJson(r as Map<String, dynamic>)],
    canReply: json['canReply'] == true,
    canManage: json['canManage'] == true,
    mine: json['mine'] == true,
    settings: TicketSettings.fromJson(json['settings'] as Map<String, dynamic>?),
  );
  final TicketSettings settings;
  final Ticket ticket;
  final List<TicketReply> replies;
  final bool canReply;
  final bool canManage;
  final bool mine;
}

class TextChannel {
  TextChannel(
    this.id,
    this.name, {
    this.unread = 0,
    this.mentions = 0,
    this.canSend = true,
    this.viewRoles,
    this.sendRoles,
    this.kind = 'text',
    this.follow,
    this.categoryId,
    this.position = 0,
    this.slowMode = 0,
    this.slowModeExempt = false,
    this.linksOnly = false,
    this.linksOnlyExempt = false,
  });
  final String id;
  final String name;

  /// Whether anything is new in it (more than 0): the open server only says that much, see [Api._serverPage].
  final int unread;

  /// Slow mode: the seconds everyone has to wait between their messages here (0: off), and whether it leaves you out
  /// (you can manage messages or channels).
  final int slowMode;
  final bool slowModeExempt;

  /// Links only: every message here has to have a link in it, and whether it leaves you out (you can manage
  /// messages or channels).
  final bool linksOnly;
  final bool linksOnlyExempt;

  /// The category it's in (null: none, above them all), and its place there (shared with the voice rooms).
  final String? categoryId;
  final int position;

  /// What kind of channel it is: 'text' (a normal one), 'announcement' and 'rules' (only moderators write in them),
  /// 'audit' (the audit log: what moderators did, written by the server; only moderators see it) or 'tickets' (bug
  /// reports, feature requests and questions instead of messages).
  final String kind;

  bool get isCom => kind == 'com' || kind == 'com-history' || kind == 'com-ranks' || kind == 'com-ticket' || kind == 'com-log';

  /// An open COM report's own channel: its reporter and COM staff talk in it.
  bool get isComReport => kind == 'com-report';
  bool get isComChat => kind.startsWith('com-chat-');

  /// How many of the unread messages @mention you or reply to you.
  final int mentions;

  /// Whether you can send messages here (a channel can be read-only for some roles).
  final bool canSend;

  /// Only for those who can manage channels: the roles that can see it / send messages in it, or null for everyone.
  final List<String>? viewRoles;
  final List<String>? sendRoles;

  /// An updates channel: whether you get a notification for each update (null: not asked yet).
  final bool? follow;

  /// The same channel with nothing unread (you've just read it). Everything else stays as it was.
  TextChannel read() =>
      TextChannel(
        id,
        name,
        canSend: canSend,
        viewRoles: viewRoles,
        sendRoles: sendRoles,
        kind: kind,
        follow: follow,
        categoryId: categoryId,
        position: position,
        slowMode: slowMode,
        slowModeExempt: slowModeExempt,
        linksOnly: linksOnly,
        linksOnlyExempt: linksOnlyExempt,
      );

  factory TextChannel.fromJson(Map<String, dynamic> json) => TextChannel(
    json['id'] as String,
    json['name'] as String,
    unread: (json['unread'] as num?)?.toInt() ?? 0,
    mentions: (json['mentions'] as num?)?.toInt() ?? 0,
    canSend: json['canSend'] as bool? ?? true,
    viewRoles: (json['viewRoles'] as List?)?.cast<String>(),
    sendRoles: (json['sendRoles'] as List?)?.cast<String>(),
    kind: json['kind'] as String? ?? 'text',
    follow: json['follow'] as bool?,
    categoryId: json['categoryId'] as String?,
    position: (json['position'] as num?)?.toInt() ?? 0,
    slowMode: (json['slowMode'] as num?)?.toInt() ?? 0,
    slowModeExempt: json['slowModeExempt'] == true,
    linksOnly: json['linksOnly'] == true,
    linksOnlyExempt: json['linksOnlyExempt'] == true,
  );
}

/// A named group of a server's channels and voice rooms.
class ChannelCategory {
  ChannelCategory(this.id, this.name, {this.viewRoles});
  final String id;
  final String name;

  /// Only for those who can manage channels: the roles it's private to (and the channels and rooms in it), or null for
  /// everyone. Others aren't sent private categories they can't see at all.
  final List<String>? viewRoles;
  factory ChannelCategory.fromJson(Map<String, dynamic> json) => ChannelCategory(
    json['id'] as String,
    json['name'] as String,
    viewRoles: (json['viewRoles'] as List?)?.cast<String>(),
  );
}

class VoiceRoom {
  VoiceRoom(
    this.id,
    this.name,
    this.inVoice, [
    this.states = const {},
    this.categoryId,
    this.position = 0,
    this.userLimit = 0,
    this.viewRoles,
    this.joinRoles,
    this.canJoin = true,
  ]);
  final String id;
  final String name;
  final List<User> inVoice;

  /// How many people can be in it at once; 0 is no limit.
  final int userLimit;

  /// Only for those who can manage channels: the roles it's private to, or null for everyone.
  final List<String>? viewRoles;

  /// Only for those who can manage channels: the roles that can join it, or null for everyone who sees it.
  final List<String>? joinRoles;

  /// Whether you can join it (false: you see it, but only some roles can join).
  final bool canJoin;

  /// A team's or a party's own room in COM: nobody can be moved into it.
  bool get isCom => id.startsWith('com-');

  /// The category it's in (null: none, above them all), and its place there (shared with the text channels).
  final String? categoryId;
  final int position;

  /// How each person in it is doing, by id (for those not in the room; servers from before this don't say).
  final Map<String, ({bool muted, bool deafened, bool sharing})> states;

  factory VoiceRoom.fromJson(Map<String, dynamic> json) {
    final people = [for (final u in (json['inVoice'] as List? ?? [])) u as Map<String, dynamic>];
    return VoiceRoom(
      json['id'] as String,
      json['name'] as String,
      [for (final u in people) User.fromJson(u)],
      {
        for (final u in people)
          u['id'] as String: (
            muted: u['muted'] == true,
            deafened: u['deafened'] == true,
            sharing: u['sharing'] == true,
          ),
      },
      json['categoryId'] as String?,
      (json['position'] as num?)?.toInt() ?? 0,
      (json['userLimit'] as num?)?.toInt() ?? 0,
      (json['viewRoles'] as List?)?.cast<String>(),
      (json['joinRoles'] as List?)?.cast<String>(),
      json['canJoin'] != false,
    );
  }
}

class Group {
  Group({
    required this.id,
    required this.name,
    required this.isOwner,
    required this.inviteCode,
    this.pendingInvite,
    required this.rooms,
    required this.members,
    this.channels = const [],
    this.ownerId = '',
    this.roles = const [],
    this.settings,
    this.permissions = const {},
    this.emojis = const [],
    this.sounds = const [],
    this.icon,
    this.banner,
    this.levels = false,
    this.categories = const [],
    this.canMentionEveryone = false,
    this.onboarding,
    this.onboardingPending = false,
    this.onboardingAnswers = const {},
    this.rest,
    this.lists,
  });

  /// Everything the server said about it but its members, rooms and channels, as it was sent; null when it came
  /// another way (a change made here). Only to tell whether any of that changed, also what this app doesn't know yet.
  final String? rest;

  /// Its rooms and channels as they were sent, in the same way and for the same reason. Whoever changes one of those
  /// in place takes this away: it's then no longer what the server said.
  String? lists;

  // Which of the server's answers this is, to tell the same one from another without keeping its text (for every server
  // you have been in, up to hundreds of kilobytes each).
  (int, int)? _answer;
  static (int, int) _key(String text) => (text.length, text.hashCode);

  /// It just came from the server, as [text].
  void cameAs(String text) => _answer = _key(text);

  /// Whether this is exactly what the server says when it answers with [text]: applying that would change nothing.
  bool isStill(String text) => _answer == _key(text);

  // How the server stood when it said this, and how many times servers had been asked for when this was (see
  // [Api._serverPage]): which of two answers is the later one. What a change of yours gives comes without the former: ''.
  (String, int)? _said;
  String? get mark => switch (_said?.$1) { '' => null, final mark => mark };
  int? get asked => _said?.$2;

  /// Whether this was said before [other] was, which got here first.
  bool isBefore(Group other) => switch ((_said, other._said)) {
    ((final mark, final turn), (final later, final laterTurn)) => Api._isBefore(mark, turn, later, laterTurn),
    _ => false,
  };

  /// Whether [answer], which came as [text], is to be shown in place of this: not when it says the same, nor when it's
  /// from before this one.
  bool givesWayTo(Group answer, String text) {
    if (answer.isBefore(this)) return false;
    if (!isStill(text)) return true;
    _said = answer._said ?? _said; // it's still like this
    return false;
  }

  /// Something in it was changed here, before the server said so: its next answer is then applied, whatever it is.
  void changedHere() {
    lists = _answer = null;
    changes++;
  }

  /// How often that happened.
  int changes = 0;

  /// Whether this and [other] are the same server as the channel list shows it: its channels and rooms, who's in them,
  /// and how the members are called there.
  bool sameInList(Group other) =>
      identical(this, other) || lists != null && lists == other.lists && sameInChat(other);

  /// Whether this and [other] are the same server as an ordinary channel's messages show it: only what comes and goes
  /// differs (who's online and what they're doing, who's in the rooms, what's unread). Something new about a channel
  /// or a member that a chat shows has to be compared here too.
  bool sameInChat(Group other) {
    if (identical(this, other)) return true;
    if (id != other.id || rest == null || rest != other.rest) return false;
    if (channels.length != other.channels.length || members.length != other.members.length) return false;
    for (var i = 0; i < channels.length; i++) {
      final a = channels[i], b = other.channels[i];
      if (a.id != b.id ||
          a.name != b.name ||
          a.kind != b.kind ||
          a.canSend != b.canSend ||
          a.slowMode != b.slowMode ||
          a.slowModeExempt != b.slowModeExempt ||
          a.linksOnly != b.linksOnly ||
          a.linksOnlyExempt != b.linksOnlyExempt ||
          a.follow != b.follow) {
        return false;
      }
    }
    for (var i = 0; i < members.length; i++) {
      final a = members[i], b = other.members[i];
      if (a.id != b.id ||
          a.username != b.username ||
          a.displayName != b.displayName ||
          a.nickname != b.nickname ||
          a.level != b.level ||
          a.mutedUntil != b.mutedUntil ||
          !listEquals(a.roleIds, b.roleIds)) {
        return false;
      }
    }
    return true;
  }

  /// The server's onboarding: there for its members while it's on, and always for those who can change it.
  final Onboarding? onboarding;

  /// Whether you joined while onboarding was on and haven't gone through it yet (you can read but not write).
  final bool onboardingPending;

  /// Your answers from going through it (question id → answer ids), to change them later.
  final Map<String, List<String>> onboardingAnswers;

  /// Whether you can see the onboarding as a member (it's on).
  bool get hasOnboarding => onboarding?.enabled == true;

  /// Whether you can use @everyone and @here, and mention roles that don't let just anyone (your roles allow it, or
  /// the server lets everyone).
  final bool canMentionEveryone;

  /// Its categories, in order (each holds some of [channels] and [rooms]).
  final List<ChannelCategory> categories;

  /// Whether the server has levels on (members earn XP by writing; see the leaderboard).
  final bool levels;

  /// The server's own emojis.
  final List<CustomEmoji> emojis;

  /// The server's soundboard sounds (see soundboard.dart).
  final List<SoundboardSound> sounds;

  /// The one written [code] (:name:), if the server has it.
  CustomEmoji? emoji(String code) => emojis.where((e) => e.code == code).firstOrNull;

  /// Its icon's version, if it has one.
  final String? icon;

  /// Its banner's version, if it has one (see [Api.groupBanner]).
  final String? banner;

  /// What you can do here; the owner can do everything.
  final Set<String> permissions;
  bool can(String permission) =>
      isOwner || permissions.contains(permission) || permissions.contains(ServerPermission.admin);

  /// Whether you can manage any part of the server's settings.
  bool get canManage => isOwner || ServerPermission.all.any((p) => can(p.$1));

  /// Where someone is: 0 for the owner, else their highest role's place in [roles] (+1); people with no role are last.
  int rankOf(String userId) {
    if (userId == ownerId) return 0;
    final member = memberById(userId);
    if (member == null) return 1 << 30;
    for (final (i, r) in roles.indexed) {
      if (member.roleIds.contains(r.id)) return i + 1;
    }
    return 1 << 29;
  }

  /// Whether [actorId] is above [targetId]: they can kick, ban or manage the roles of people below them.
  bool outranks(String actorId, String targetId) =>
      targetId != ownerId && (actorId == ownerId || rankOf(actorId) < rankOf(targetId));

  /// Whether [userId] can manage this role (it's below their own highest role).
  bool canManageRole(String userId, Role role) =>
      userId == ownerId || roles.indexWhere((r) => r.id == role.id) + 1 > rankOf(userId);

  /// Highest first.
  final List<Role> roles;

  /// Only the owner gets these.
  final ServerSettings? settings;

  // Server updates replace the group. Build this index only for groups whose members are displayed.
  late final _membersById = {for (final member in members) member.id: member};
  User? memberById(String id) => _membersById[id];

  // Replies carry the full username. A typed @handle omits the discriminator,
  // so two people can match it. Preserve the first one in server order.
  late final _byUsername = {for (final m in members) m.username: m};
  late final _byHandle = {for (final m in members.reversed) m.handle.toLowerCase(): m};
  User? memberByUsername(String? username) => _byUsername[username];
  User? memberByHandle(String handle) => _byHandle[handle.toLowerCase()];
  late final onlineCount = members.where((m) => m.status != 'offline').length;

  /// The nickname someone goes by in this server, if they set one.
  String? nicknameOf(String username) => _byUsername[username]?.nickname;

  /// The name someone shows as in this server: their nickname here, else their display name ([shownName]). Use it
  /// wherever a person is shown inside the server; outside it (DMs, friends) [shownName] stays.
  String nameOf(String username) => nicknameOf(username) ?? shownName(username);

  /// Someone's roles here, highest first.
  List<Role> rolesOf(User member) => roles.where((r) => member.roleIds.contains(r.id)).toList();

  /// The colour someone's name shows in: their highest role's, if they have one.
  int? colorOf(String userId) => topRoleOf(userId)?.color;

  /// The icon shown next to someone's name: their highest role that has one.
  Role? iconRoleOf(String userId) {
    final member = memberById(userId);
    if (member == null) return null;
    for (final r in roles) {
      if (r.hasIcon && member.roleIds.contains(r.id)) return r;
    }
    return null;
  }

  /// Someone's highest role that colours names (not [Role.plain]), whose colours their name shows in; null with none.
  Role? topRoleOf(String userId) {
    final member = memberById(userId);
    if (member == null) return null;
    for (final r in roles) {
      if (!r.plain && member.roleIds.contains(r.id)) return r;
    }
    return null;
  }

  final String id;
  final String name;
  final bool isOwner;
  final String inviteCode;
  final String? pendingInvite;
  final List<VoiceRoom> rooms;
  final List<User> members;
  final List<TextChannel> channels;

  /// Who created the server: its owner, the only one who can manage it.
  final String ownerId;
  static List<User> _members(Map<String, dynamic> json) {
    final rows = json['members'] as List;
    final pool = <String, String>{};
    return List.generate(rows.length, (i) => User._read(rows[i] as Map<String, dynamic>, pool));
  }

  factory Group.fromJson(Map<String, dynamic> json) => Group._fromJson(json, _members(json));

  factory Group._fromJson(Map<String, dynamic> json, List<User> members, {String? rest, String? lists}) => Group(
    rest: rest,
    lists: lists,
    id: json['id'] as String,
    name: json['name'] as String,
    isOwner: json['isOwner'] == true,
    inviteCode: json['inviteCode'] as String,
    pendingInvite: json['pendingInvite'] as String?,
    rooms: [for (final r in json['rooms'] as List) VoiceRoom.fromJson(r as Map<String, dynamic>)],
    members: members,
    channels: [for (final c in json['channels'] as List? ?? []) TextChannel.fromJson(c as Map<String, dynamic>)],
    ownerId: json['ownerId'] as String? ?? '',
    roles: [for (final r in json['roles'] as List? ?? []) Role.fromJson(r as Map<String, dynamic>)],
    settings: json['settings'] == null ? null : ServerSettings.fromJson(json['settings'] as Map<String, dynamic>),
    permissions: {for (final p in json['permissions'] as List? ?? []) p as String},
    emojis: [for (final e in json['emojis'] as List? ?? []) CustomEmoji.fromJson(e as Map<String, dynamic>)],
    sounds: [for (final s in json['sounds'] as List? ?? []) SoundboardSound.fromJson(s as Map<String, dynamic>)],
    icon: json['icon'] as String?,
    banner: json['banner'] as String?,
    levels: json['levels'] == true,
    categories: [for (final c in json['categories'] as List? ?? []) ChannelCategory.fromJson(c as Map<String, dynamic>)],
    canMentionEveryone: json['canMentionEveryone'] == true,
    onboarding: json['onboarding'] is Map<String, dynamic> ? Onboarding.fromJson(json['onboarding'] as Map<String, dynamic>) : null,
    onboardingPending: json['onboardingPending'] == true,
    onboardingAnswers: {
      for (final e in (json['onboardingAnswers'] as Map<String, dynamic>? ?? const {}).entries)
        e.key: (e.value as List).cast<String>(),
    },
  );
}

/// The message a reply answers, shown small above the reply.
class ReplyPreview {
  ReplyPreview({this.id, this.seq, this.username, this.text = '', this.deleted = false, this.mine = false});
  final String? id;

  /// Where the replied-to message sits in its channel (to load back to it); null from servers before this.
  final int? seq;
  final String? username;
  final String text;
  final bool deleted;
  final bool mine;
  factory ReplyPreview.fromJson(Map<String, dynamic> json) => ReplyPreview(
    id: json['id'] as String?,
    seq: (json['seq'] as num?)?.toInt(),
    username: json['username'] as String?,
    text: json['text'] as String? ?? '',
    deleted: json['deleted'] == true,
    mine: json['mine'] == true,
  );
}

/// Everyone who reacted with one emoji.
class Reaction {
  Reaction(this.emoji, this.users, {this.mine = false});
  final String emoji;
  final List<String> users;
  final bool mine;
  factory Reaction.fromJson(Map<String, dynamic> json) => Reaction(json['emoji'] as String, [
    for (final u in json['users'] as List) u as String,
  ], mine: json['mine'] == true);
}

/// A message translated with "Translate": the words, the language they came from (null if not known) and whether it
/// was already in the language asked for.
class MessageTranslation {
  const MessageTranslation({required this.text, this.from, this.same = false});
  factory MessageTranslation.fromJson(Map<String, dynamic> j) =>
      MessageTranslation(text: j['text'] as String? ?? '', from: j['from'] as String?, same: j['same'] == true);
  final String text;
  final String? from;
  final bool same;
}

// Most rows are plain text. Allocate the less common payload only when
// the message needs it, including an edit or a send failure after loading.
class _MessageDetails {
  DateTime? editedAt;
  ChatPicture? picture;
  OutgoingPicture? outgoing;
  ChatFile? file;
  ChatVoice? voice;
  OutgoingFile? outgoingFile;
  String? kind;
  Poll? poll;
  String? aboutId;
  String? storyId;
  String? failReason;
  String? appealId;
  List<ChatMessage> more = const [];
}

class ChatMessage {
  ChatMessage({
    required this.id,
    this.sendTag,
    required this.seq,
    required this.userId,
    required this.username,
    required bool mine,
    required this.text,
    required this.at,
    DateTime? editedAt,
    bool deleted = false,
    this.replyTo,
    this.reactions = const [],
    bool pending = false,
    bool failed = false,
    ChatPicture? picture,
    OutgoingPicture? outgoing,
    ChatFile? file,
    ChatVoice? voice,
    OutgoingFile? outgoingFile,
    String? kind,
    bool forwarded = false,
    bool noEmbeds = false,
    bool pinned = false,
    Poll? poll,
    bool pingedMe = false,
    bool replyPing = true,
    String? aboutId,
    String? storyId,
  }) : _flags = (mine ? _mineFlag : 0) |
           (deleted ? _deletedFlag : 0) |
           (pending ? _pendingFlag : 0) |
           (failed ? _failedFlag : 0) |
           (forwarded ? _forwardedFlag : 0) |
           (noEmbeds ? _noEmbedsFlag : 0) |
           (pinned ? _pinnedFlag : 0) |
           (pingedMe ? _pingedMeFlag : 0) |
           (replyPing ? _replyPingFlag : 0) {
    if (editedAt != null) _ensureDetails.editedAt = editedAt;
    if (picture != null) _ensureDetails.picture = picture;
    if (outgoing != null) _ensureDetails.outgoing = outgoing;
    if (file != null) _ensureDetails.file = file;
    if (voice != null) _ensureDetails.voice = voice;
    if (outgoingFile != null) _ensureDetails.outgoingFile = outgoingFile;
    if (kind != null) _ensureDetails.kind = kind;
    if (poll != null) _ensureDetails.poll = poll;
    if (aboutId != null) _ensureDetails.aboutId = aboutId;
    if (storyId != null) _ensureDetails.storyId = storyId;
  }

  _MessageDetails? _details;
  _MessageDetails get _ensureDetails => _details ??= _MessageDetails();

  // These booleans occupy one integer even on long histories.
  static const _mineFlag = 1 << 0;
  static const _deletedFlag = 1 << 1;
  static const _pendingFlag = 1 << 2;
  static const _failedFlag = 1 << 3;
  static const _forwardedFlag = 1 << 4;
  static const _noEmbedsFlag = 1 << 5;
  static const _pinnedFlag = 1 << 6;
  static const _pingedMeFlag = 1 << 7;
  static const _replyPingFlag = 1 << 8;
  int _flags;
  void _set(int flag, bool value) {
    _flags = value ? _flags | flag : _flags & ~flag;
  }

  /// For a notice about a message (someone pinned or unpinned it): that message's id, to go to it. Null on lines from
  /// before the server kept it.
  String? get aboutId => _details?.aboutId;

  /// For a reply to a story: that story's id, to show it above the words while it's up.
  String? get storyId => _details?.storyId;

  /// What a story reply's words start with, for apps from before they showed the story.
  static const storyReplyMark = 'Story reply\n';

  static String _words(Map<String, dynamic> json) {
    // A file or voice message without words comes with words for apps from before them; they're left out here.
    if (json['textIsFallback'] == true) return '';
    final text = json['text'] as String? ?? '';
    return json['storyId'] != null && text.startsWith(storyReplyMark) ? text.substring(storyReplyMark.length) : text;
  }

  /// A reply that pings the person it answers (off: sent with the reply bar's @ off).
  bool get replyPing => (_flags & _replyPingFlag) != 0;
  set replyPing(bool value) => _set(_replyPingFlag, value);

  /// It pinged you through a role it @mentions, or @everyone / @here (shown like an @you).
  bool get pingedMe => (_flags & _pingedMeFlag) != 0;

  /// A poll (server channels only): shown instead of [text], which is a readable stand-in for apps from before polls.
  Poll? get poll => _details?.poll;
  set poll(Poll? value) => _ensureDetails.poll = value;

  /// Pinned in its channel (listed under the pin at the top of the chat).
  bool get pinned => (_flags & _pinnedFlag) != 0;
  set pinned(bool value) => _set(_pinnedFlag, value);

  /// Sent on with "Forward" from another chat: shown as forwarded, so it isn't taken for the sender's own words.
  bool get forwarded => (_flags & _forwardedFlag) != 0;

  /// Sent by someone whose role has "No link previews": its links show without cards.
  bool get noEmbeds => (_flags & _noEmbedsFlag) != 0;

  /// 'join' or 'leave' for a server's notice that someone joined or left, 'pin' when someone pinned or unpinned a
  /// message; null for a normal message.
  String? get kind => _details?.kind;
  final String id;

  final String? sendTag;

  // Only local matches may select a widget key. Actions always use the server id.
  String? localId;
  String get rowId => localId ?? id;

  /// The order it was sent in; 0 while it's still sending.
  final int seq;
  final String userId;
  final String username;
  bool get mine => (_flags & _mineFlag) != 0;
  String text;
  final DateTime at;
  DateTime? get editedAt => _details?.editedAt;
  set editedAt(DateTime? value) => _ensureDetails.editedAt = value;
  bool get deleted => (_flags & _deletedFlag) != 0;
  set deleted(bool value) => _set(_deletedFlag, value);
  final ReplyPreview? replyTo;
  List<Reaction> reactions;
  bool get pending => (_flags & _pendingFlag) != 0;
  set pending(bool value) => _set(_pendingFlag, value);
  bool get failed => (_flags & _failedFlag) != 0;
  set failed(bool value) => _set(_failedFlag, value);

  // The word filter can append a warning or a timeout to the refusal.
  bool get blockedByWordFilter =>
      failed && (failReason?.startsWith('That message has a word this server doesn’t allow.') ?? false);

  /// Why the server refused it (slow mode, the word filter...), shown under it; null when it just didn't get there.
  String? get failReason => _details?.failReason;
  set failReason(String? value) => _ensureDetails.failReason = value;

  /// Its picture or video was removed by the picture check: the id to appeal with.
  String? get appealId => _details?.appealId;
  set appealId(String? value) => _ensureDetails.appealId = value;

  /// The picture (or video, [ChatPicture.video]) sent with it, if any.
  ChatPicture? get picture => _details?.picture;
  set picture(ChatPicture? value) => _ensureDetails.picture = value;

  /// While your picture is still sending: its bytes, shown straight away.
  OutgoingPicture? get outgoing => _details?.outgoing;

  bool get hasPicture => picture != null || outgoing != null;

  /// The rest of an album (several pictures or videos sent together): each its own message-like part with one
  /// picture, shown in a grid after this one's own. Empty for a single picture.
  List<ChatMessage> get more => _details?.more ?? const [];
  set more(List<ChatMessage> value) => _ensureDetails.more = value;

  /// One more picture of this message's album, as a part of it (see [more]).
  ChatMessage part({ChatPicture? picture, OutgoingPicture? outgoing}) => ChatMessage(
    id: '$id/${picture?.id ?? identityHashCode(outgoing)}',
    seq: seq,
    userId: userId,
    username: username,
    mine: mine,
    text: '',
    at: at,
    picture: picture,
    outgoing: outgoing,
  );

  /// What's sent with it is a video.
  bool get hasVideo => picture?.video ?? outgoing?.video ?? false;

  /// A file or a voice message sent with it, if any (both are sent like pictures, as `file` and `voice`).
  ChatFile? get file => _details?.file;
  set file(ChatFile? value) => _ensureDetails.file = value;
  ChatVoice? get voice => _details?.voice;
  set voice(ChatVoice? value) => _ensureDetails.voice = value;

  /// While your file or voice message is still sending: its bytes, shown straight away.
  OutgoingFile? get outgoingFile => _details?.outgoingFile;

  bool get hasFile => file != null || (outgoingFile != null && !outgoingFile!.voice);
  bool get hasVoice => voice != null || (outgoingFile?.voice ?? false);

  /// The picture it shows: one sent as a picture (or a video), or as a file.
  ChatPicture? get shownPicture => picture ?? file?.picture;

  /// A picture sent as a file (+ → File, which sends it as it is), as a part of the message with that picture: the chat
  /// shows it like any other. Null for other files.
  ChatMessage? get filePicture {
    final sending = outgoingFile;
    if (sending != null && sending.picture == null) return null;
    final sent = file?.picture;
    return sent == null && sending == null ? null : part(picture: sent, outgoing: sending?.picture);
  }

  /// What it sends besides words, in a word or two ("📷 Photo", "📎 report.pdf"), for where there's no room to show
  /// it; empty when it's only words.
  String get attachmentPreview {
    if (hasVoice) return '🎤 Voice message';
    if (hasFile) return '📎 ${file?.name ?? outgoingFile?.name ?? 'File'}';
    if (more.isNotEmpty) return '📷 ${more.length + 1} photos';
    if (hasVideo) return '🎬 Video';
    return hasPicture ? '📷 Photo' : '';
  }

  /// The emojis you reacted with (you can put several on a message).
  Set<String> get myReactions => {for (final r in reactions) if (r.mine) r.emoji};

  factory ChatMessage.fromJson(Map<String, dynamic> json) => ChatMessage._read(json, null);

  // A page repeats sender IDs and names. Share equal strings within that
  // response only. No global pool, and a renamed user keeps both spellings.
  static List<ChatMessage> _page(List<dynamic> rows) {
    final senders = <String, String>{};
    return List.generate(rows.length, (i) => ChatMessage._read(rows[i] as Map<String, dynamic>, senders));
  }

  factory ChatMessage._read(Map<String, dynamic> json, Map<String, String>? senders) {
    final message = ChatMessage._fromJson(json, senders);
    final more = json['more'];
    if (more is List) {
      message.more = [
        for (final m in more.whereType<Map<String, dynamic>>())
          if (m['picture'] is Map<String, dynamic> || m['video'] is Map<String, dynamic>)
            message.part(
              picture: m['picture'] is Map<String, dynamic>
                  ? ChatPicture.fromJson(m['picture'] as Map<String, dynamic>)
                  : ChatPicture.fromJson(m['video'] as Map<String, dynamic>, video: true),
            ),
      ];
    }
    return message;
  }

  factory ChatMessage._fromJson(Map<String, dynamic> json, Map<String, String>? senders) => ChatMessage(
    sendTag: json['sendTag'] as String?,
    id: json['id'] as String,
    seq: (json['seq'] as num).toInt(),
    userId: _sharedText(json['userId'] as String, senders),
    username: _sharedText(json['username'] as String, senders),
    mine: json['mine'] == true,
    text: _words(json),
    at: DateTime.fromMillisecondsSinceEpoch((json['at'] as num).toInt()),
    editedAt: json['editedAt'] == null ? null : DateTime.fromMillisecondsSinceEpoch((json['editedAt'] as num).toInt()),
    deleted: json['deleted'] == true,
    replyTo: json['replyTo'] == null ? null : ReplyPreview.fromJson(json['replyTo'] as Map<String, dynamic>),
    // A reaction change replaces the list. Plain rows can share the empty one.
    reactions: switch (json['reactions'] as List?) {
      null || [] => const [],
      final List rows => [for (final r in rows) Reaction.fromJson(r as Map<String, dynamic>)],
    },
    picture: json['picture'] != null
        ? ChatPicture.fromJson(json['picture'] as Map<String, dynamic>)
        : json['video'] != null
        ? ChatPicture.fromJson(json['video'] as Map<String, dynamic>, video: true)
        : null,
    file: json['file'] == null ? null : ChatFile.fromJson(json['file'] as Map<String, dynamic>),
    voice: json['voice'] == null ? null : ChatVoice.fromJson(json['voice'] as Map<String, dynamic>),
    kind: json['kind'] as String?,
    forwarded: json['forwarded'] == true,
    replyPing: json['replyPing'] != false,
    noEmbeds: json['noEmbeds'] == true,
    pinned: json['pinned'] == true,
    poll: json['poll'] == null ? null : Poll.fromJson(json['poll'] as Map<String, dynamic>),
    pingedMe: json['pingedMe'] == true,
    aboutId: json['aboutId'] as String?,
    storyId: json['storyId'] as String?,
  );
}

/// One option of a [Poll]: its words, how many picked it, and whether you did.
class PollOption {
  PollOption({required this.text, required this.votes, required this.mine});
  final String text;
  final int votes;
  final bool mine;
}

/// A poll in a server channel: a question with 2–10 options, one answer or several ([multi]), open until [endsAt]
/// (or for good when null) or until its creator ends it.
class Poll {
  Poll({
    required this.question,
    required this.options,
    this.multi = false,
    this.voters = 0,
    this.ended = false,
    this.endsAt,
  });
  final String question;
  final List<PollOption> options;
  final bool multi;

  /// How many people voted (with several answers, one person can count for more than one option).
  final int voters;
  final bool ended;
  final DateTime? endsAt;

  /// Ended by its creator, or its time ran out since the server sent it.
  bool get isOver => ended || (endsAt != null && !DateTime.now().isBefore(endsAt!));

  factory Poll.fromJson(Map<String, dynamic> json) => Poll(
    question: json['question'] as String? ?? '',
    options: [
      for (final o in json['options'] as List? ?? const [])
        PollOption(
          text: (o as Map<String, dynamic>)['text'] as String? ?? '',
          votes: (o['votes'] as num?)?.toInt() ?? 0,
          mine: o['mine'] == true,
        ),
    ],
    multi: json['multi'] == true,
    voters: (json['voters'] as num?)?.toInt() ?? 0,
    ended: json['ended'] == true,
    endsAt: json['endsAt'] == null ? null : DateTime.fromMillisecondsSinceEpoch((json['endsAt'] as num).toInt()),
  );
}

/// A message found by searching, and the channel it's in.
class SearchHit {
  SearchHit(this.message, {required this.channelId, required this.channelName});
  final ChatMessage message;
  final String channelId;
  final String channelName;
}

/// A page of search results, newest first. [more]: there are older ones (asked for with the last one's seq).
/// [encrypted]: the conversation has end-to-end encrypted messages, which the server can't read or search.
class SearchPage {
  SearchPage(this.hits, {this.more = false, this.encrypted = false});
  final List<SearchHit> hits;
  final bool more;
  final bool encrypted;

  factory SearchPage.fromJson(Map<String, dynamic> json) => SearchPage(
    [
      for (final m in json['messages'] as List? ?? const [])
        SearchHit(
          ChatMessage.fromJson(m as Map<String, dynamic>),
          channelId: m['channelId'] as String,
          channelName: m['channelName'] as String? ?? '',
        ),
    ],
    more: json['more'] == true,
    encrypted: json['encrypted'] == true,
  );
}

/// A message in the inbox: one that tagged you (an @, a role or @everyone ping) or replied to you, in one of your
/// servers. [unread]: you haven't read that far in its channel yet.
class InboxHit {
  InboxHit(
    this.message, {
    required this.groupId,
    required this.groupName,
    required this.channelId,
    required this.channelName,
    this.reply = false,
    this.unread = false,
  });
  final ChatMessage message;
  final String groupId;
  final String groupName;
  final String channelId;
  final String channelName;

  /// Here because it replies to you (not because it names you).
  final bool reply;
  final bool unread;
}

/// A page of the inbox, newest first. [nextBeforeSeq]: where the next (older) page starts, when there's more.
class InboxPage {
  InboxPage(this.hits, {this.nextBeforeSeq});
  final List<InboxHit> hits;
  final int? nextBeforeSeq;
  bool get more => nextBeforeSeq != null;

  factory InboxPage.fromJson(Map<String, dynamic> json) => InboxPage(
    [
      for (final m in json['messages'] as List? ?? const [])
        InboxHit(
          ChatMessage.fromJson(m as Map<String, dynamic>),
          groupId: m['groupId'] as String,
          groupName: m['groupName'] as String? ?? '',
          channelId: m['channelId'] as String,
          channelName: m['channelName'] as String? ?? '',
          reply: m['reason'] == 'reply',
          unread: m['unread'] == true,
        ),
    ],
    nextBeforeSeq: json['more'] == true ? (json['nextBeforeSeq'] as num?)?.toInt() : null,
  );
}

/// A picture sent in a chat, and its size (to save its space before it has loaded).
class ChatPicture {
  ChatPicture(this.id, this.width, this.height, {this.chatId, this.enc, this.video = false, this.poster = false});
  final String id;
  final int width;
  final int height;

  /// A video, not a picture (fetched the same way).
  final bool video;

  /// A video whose first frame the server keeps, to show before it's played (for an encrypted one, made and scrambled
  /// by the app that sent it).
  final bool poster;

  /// That first frame, loaded like a picture (a JPEG); null when there's none.
  ChatPicture? get posterPicture =>
      video && poster ? ChatPicture('$id/poster', width, height, chatId: chatId, enc: enc) : null;

  /// For an end-to-end encrypted picture: its conversation and the key version it was locked with.
  final String? chatId;
  final int? enc;

  factory ChatPicture.fromJson(Map<String, dynamic> json, {bool video = false}) => ChatPicture(
    json['id'] as String,
    (json['width'] as num).toInt(),
    (json['height'] as num).toInt(),
    chatId: json['chat'] as String?,
    enc: (json['enc'] as num?)?.toInt(),
    video: video,
    poster: json['poster'] == true,
  );
}

/// A picture you're about to send, made ready by preparePicture.
class OutgoingPicture {
  OutgoingPicture(Uint8List this._bytes, this.type, this.width, this.height, {this.poster}) : file = null;

  /// A video in a file of the app's own, never whole in memory (sending_video.dart).
  OutgoingPicture.file(SendingVideo this.file, this.width, this.height, {this.poster})
    : _bytes = null,
      type = file.type;

  final Uint8List? _bytes;
  final SendingVideo? file;

  /// A picture's bytes, or a video's that isn't in a [file].
  Uint8List get bytes => _bytes ?? (throw StateError('This video is in a file'));
  int get length => file?.length ?? bytes.length;
  final String type;
  final int width;
  final int height;

  /// A video's first frame (a JPEG) when it's already known, e.g. a forwarded video's; otherwise it's made here.
  final Uint8List? poster;

  /// A video (video/mp4, video/quicktime or video/webm), not a picture.
  bool get video => type.startsWith('video/');

  /// It isn't going to be sent (any more): its file goes.
  void discard() => file?.discard();
}

/// The most a video sent in a chat can be.
const maxVideoBytes = 250 * 1024 * 1024;

/// How long a story's video can be.
const storyVideoLength = Duration(seconds: 30);

/// An encrypted video on its way to a file, by way of one with it still scrambled: [download] gives each part of it to
/// `write` until `stop` (false: it's gone), [open] opens the file `from` into `to` (false: it can't be, or `stop` came
/// before it had the key). Null from either: it has to go through memory.
typedef SealedVideo = ({
  Future<bool?> Function(Future<void> Function(Uint8List part) write, Future<void> stop) download,
  Future<bool?> Function(String from, String to, Future<void> stop) open,
});

/// What kind of video some bytes are (MP4, MOV or WebM), from their first bytes; null for anything else.
String? videoTypeOf(Uint8List bytes) {
  if (bytes.length < 12) return null;
  final header = ByteData.sublistView(bytes);
  if (header.getUint32(4) == 0x66747970) { // ftyp
    return header.getUint32(8) == 0x71742020 ? 'video/quicktime' : 'video/mp4';
  }
  if (header.getUint32(0) == 0x1a45dfa3) return 'video/webm';
  return null;
}

/// A file sent in a chat: its name, size and type. In an encrypted chat its name comes scrambled and is opened with
/// the message (e2ee.openMessage), and its type is worked out from the name.
class ChatFile {
  ChatFile(this.id, this.name, this.size, {String? type, this.chatId, this.enc, this.width = 0, this.height = 0})
    : type = type ?? fileTypeOf(name);
  final String id;
  final String name;

  /// In bytes, as sent (an encrypted file's scrambling adds 28 bytes, which aren't counted).
  final int size;
  final String type;
  final String? chatId;
  final int? enc;

  /// A picture's width and height; 0 when the server didn't say (it's from before apps told it).
  final int width, height;

  /// The picture it is, to show in the chat; null for other files and very big ones. Its size is 0 x 0 when it isn't
  /// known until it's loaded.
  late final ChatPicture? picture = shownPictureTypes.contains(type) && size <= maxShownFileBytes
      ? ChatPicture(id, width, height, chatId: chatId, enc: enc)
      : null;

  factory ChatFile.fromJson(Map<String, dynamic> json) {
    final enc = (json['enc'] as num?)?.toInt();
    final size = (json['size'] as num?)?.toInt() ?? 0;
    return ChatFile(
      json['id'] as String,
      json['name'] as String? ?? 'file',
      enc == null ? size : math.max(0, size - 28),
      type: json['type'] as String?,
      chatId: json['chat'] as String?,
      enc: enc,
      width: (json['width'] as num?)?.toInt() ?? 0,
      height: (json['height'] as num?)?.toInt() ?? 0,
    );
  }
}

/// A voice message: how long it is, and how loud each moment of it was (a bar 0-9 each), for the bubble's waveform.
class ChatVoice {
  ChatVoice(this.id, this.duration, this.wave, {this.chatId, this.enc});
  final String id;
  final Duration duration;
  final List<int> wave;
  final String? chatId;
  final int? enc;

  factory ChatVoice.fromJson(Map<String, dynamic> json) => ChatVoice(
    json['id'] as String,
    Duration(milliseconds: (json['duration'] as num?)?.toInt() ?? 0),
    waveOf(json['wave'] as String?),
    chatId: json['chat'] as String?,
    enc: (json['enc'] as num?)?.toInt(),
  );
}

/// A voice message's loudness bars from their digits (an empty list when there are none).
List<int> waveOf(String? digits) => [
  for (final unit in (digits ?? '').codeUnits)
    if (unit >= 0x30 && unit <= 0x39) unit - 0x30,
];

/// A file or voice message you're about to send.
class OutgoingFile {
  OutgoingFile(
    this.bytes,
    this.name, {
    String? type,
    this.voice = false,
    this.duration = Duration.zero,
    this.wave = const [],
  }) : type = type ?? fileTypeOf(name);
  final Uint8List bytes;
  final String name;
  final String type;

  /// A voice message (its [duration] and loudness [wave]), not a file.
  final bool voice;
  final Duration duration;
  final List<int> wave;

  /// The picture it is, to show in the chat while it's sent (see [ChatFile.picture]); null for other files.
  late final OutgoingPicture? picture = _picture();
  OutgoingPicture? _picture() {
    if (voice || !shownPictureTypes.contains(type) || bytes.length > maxShownFileBytes) return null;
    final size = shownFileSize(bytes);
    return size == null ? null : OutgoingPicture(bytes, type, size.$1, size.$2);
  }

  /// What apps from before files and voice messages show for it, in an encrypted chat (the server writes its own
  /// for the others).
  String get fallback => voice
      ? '🎤 Voice message (${durationText(duration)}). Update Destinova to play it.'
      : '📎 $name (${sizeText(bytes.length)}). Update Destinova to download it.';
}

/// The most a file sent in a chat can be.
const maxFileBytes = 25 * 1024 * 1024;

/// The longest a voice message can be.
const maxVoiceLength = Duration(minutes: 15);

/// A size in bytes as people read it: "12 KB", "3.4 MB".
String sizeText(int bytes) => bytes < 1024 * 1024
    ? '${math.max(1, (bytes / 1024).round())} KB'
    : '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';

/// A length as a clock shows it: "0:07", "4:32".
String durationText(Duration length) =>
    '${length.inMinutes}:${(length.inSeconds % 60).toString().padLeft(2, '0')}';

/// What kind of file a name says it is (from its extension), for opening it with the right app.
String fileTypeOf(String name) {
  final dot = name.lastIndexOf('.');
  final extension = dot < 0 ? '' : name.substring(dot + 1).toLowerCase();
  return const {
        'pdf': 'application/pdf',
        'zip': 'application/zip',
        '7z': 'application/x-7z-compressed',
        'rar': 'application/vnd.rar',
        'txt': 'text/plain',
        'csv': 'text/csv',
        'json': 'application/json',
        'doc': 'application/msword',
        'docx': 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
        'xls': 'application/vnd.ms-excel',
        'xlsx': 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
        'ppt': 'application/vnd.ms-powerpoint',
        'pptx': 'application/vnd.openxmlformats-officedocument.presentationml.presentation',
        'png': 'image/png',
        'jpg': 'image/jpeg',
        'jpeg': 'image/jpeg',
        'gif': 'image/gif',
        'webp': 'image/webp',
        'mp3': 'audio/mpeg',
        'm4a': 'audio/mp4',
        'wav': 'audio/wav',
        'ogg': 'audio/ogg',
        'mp4': 'video/mp4',
        'mov': 'video/quicktime',
        'webm': 'video/webm',
        'apk': 'application/vnd.android.package-archive',
      }[extension] ??
      'application/octet-stream';
}

/// How far someone else has read in a channel.
class ReadMark {
  ReadMark(this.userId, this.username, this.seq, [this.at]);
  final String userId;
  final String username;
  final int seq;

  /// When they read up to [seq] (null from older servers).
  final DateTime? at;

  factory ReadMark.fromJson(Map<String, dynamic> json) => ReadMark(json['userId'] as String, json['username'] as String,
      (json['seq'] as num).toInt(), json['at'] is num ? DateTime.fromMillisecondsSinceEpoch((json['at'] as num).toInt()) : null);
  Map<String, dynamic> toJson() => {'userId': userId, 'username': username, 'seq': seq, 'at': at?.millisecondsSinceEpoch};

  /// [marks] with each person in [changed] as they are there (a mark can move back too: Mark unread). New ones go where
  /// the server's list has them, by id, so "Seen by" doesn't change its order with the next whole list.
  static List<ReadMark> merge(List<ReadMark> marks, List<ReadMark> changed) {
    if (changed.isEmpty) return marks;
    final now = {for (final mark in changed) mark.userId: mark};
    final next = [for (final mark in marks) now.remove(mark.userId) ?? mark];
    for (final mark in now.values) {
      final after = next.indexWhere((m) => m.userId.compareTo(mark.userId) > 0);
      next.insert(after < 0 ? next.length : after, mark);
    }
    return next;
  }
}

/// One page of a channel: its messages (oldest first), whether older ones exist, who has read how far, who is typing,
/// and the mark to wait on for the next change.
class ChannelPage {
  ChannelPage({
    required this.name,
    this.kind = 'server',
    required this.messages,
    required this.more,
    required this.mark,
    required this.typing,
    required this.reads,
    required this.members,
    this.chatId,
    this.raw,
    this.readSeq,
    this.slowMode = 0,
    this.slowModeExempt = false,
    this.slowModeLeft = Duration.zero,
    this.linksOnly = false,
    this.linksOnlyExempt = false,
    this.same = false,
  });
  final String name;

  /// Only what's around the messages, which are still the same (see [Api.channelChanges]): who is typing, how many people
  /// there are, how far you had read and [reads]. The rest is empty.
  final bool same;

  /// How far you had read in it (0: nothing yet); null from a server from before it said.
  final int? readSeq;

  /// Slow mode: the seconds between someone's messages here (0: off), whether it leaves you out, and how long you
  /// still have to wait (as of when the page was sent).
  final int slowMode;
  final bool slowModeExempt;
  final Duration slowModeLeft;

  /// Links only: every message here has to have a link in it, and whether it leaves you out.
  final bool linksOnly;
  final bool linksOnlyExempt;

  /// The DM's or group chat's id (null for a server's channel).
  final String? chatId;

  /// The page as the server sent it, to keep on the device (see ChatCache).
  final Map<String, dynamic>? raw;

  /// 'server' for a server's channel, 'dm' for a DM, 'group' for a group chat.
  final String kind;
  final List<ChatMessage> messages;
  final bool more;
  final String mark;
  final List<String> typing;
  final List<ReadMark> reads;
  final int members;
  factory ChannelPage.fromJson(Map<String, dynamic> json) => ChannelPage(
    name: (json['channel'] as Map<String, dynamic>)['name'] as String,
    kind: (json['channel'] as Map<String, dynamic>)['kind'] as String? ?? 'server',
    messages: ChatMessage._page(json['messages'] as List),
    more: json['more'] == true,
    mark: json['mark'] as String? ?? '',
    typing: _typing(json),
    reads: _reads(json['reads']),
    members: (json['members'] as num?)?.toInt() ?? 0,
    chatId: (json['channel'] as Map<String, dynamic>)['kind'] == 'server'
        ? null
        : (json['channel'] as Map<String, dynamic>)['groupId'] as String?,
    raw: json,
    readSeq: (json['readSeq'] as num?)?.toInt(),
    slowMode: ((json['channel'] as Map<String, dynamic>)['slowMode'] as num?)?.toInt() ?? 0,
    slowModeExempt: (json['channel'] as Map<String, dynamic>)['slowModeExempt'] == true,
    slowModeLeft: Duration(
      milliseconds: ((json['channel'] as Map<String, dynamic>)['slowModeLeft'] as num?)?.toInt() ?? 0,
    ),
    linksOnly: (json['channel'] as Map<String, dynamic>)['linksOnly'] == true,
    linksOnlyExempt: (json['channel'] as Map<String, dynamic>)['linksOnlyExempt'] == true,
  );
  factory ChannelPage._same(Map<String, dynamic> json, List<ReadMark> reads) => ChannelPage(
    same: true,
    name: '',
    messages: const [],
    more: false,
    mark: json['mark'] as String,
    typing: _typing(json),
    reads: reads,
    members: (json['members'] as num?)?.toInt() ?? 0,
    raw: json,
    readSeq: (json['readSeq'] as num?)?.toInt(),
  );
  static List<String> _typing(Map<String, dynamic> json) => [for (final t in json['typing'] as List? ?? []) t as String];
  static List<ReadMark> _reads(Object? json) =>
      [for (final r in json as List? ?? []) ReadMark.fromJson(r as Map<String, dynamic>)];
}

/// Your friends, the requests people sent you, and the ones you sent that are still waiting.
class Friends {
  Friends(this.friends, this.incoming, this.outgoing);
  Friends.empty() : this([], [], []);
  final List<User> friends;
  final List<User> incoming;
  final List<User> outgoing;
  factory Friends.fromJson(Map<String, dynamic> json) {
    List<User> users(String key) => [
      for (final u in json[key] as List? ?? []) User.fromJson(u as Map<String, dynamic>),
    ];
    return Friends(users('friends'), users('incoming'), users('outgoing'));
  }
  bool has(String id) => friends.any((u) => u.id == id);
  bool asked(String id) => outgoing.any((u) => u.id == id);
}

class VoicePass {
  VoicePass(this.url, this.token, this.roomName, {this.muted = false, this.joinState = false});
  final bool joinState;
  final String url;
  final String token;
  final String roomName;

  /// Muted in this server (/mute): in to listen, but not to talk.
  final bool muted;
}

class Story {
  Story(Map<String, dynamic> json)
      : id = json['id'] as String,
        author = json['author'] as String,
        username = json['username'] as String,
        expires = DateTime.fromMillisecondsSinceEpoch(json['expires'] as int),
        seen = json['seen'] == 1,
        mine = json['mine'] == 1,
        video = json['video'] == 1;

  final bool mine;

  /// A video, not a picture ([Api.storyImage] is then its first frame).
  final bool video;
  bool get official => author == 'destinova';
  final String id, author, username;
  final DateTime expires;
  final bool seen;
  bool get active => expires.isAfter(DateTime.now());
}

// One authenticated response per list. The request keeps its own
// snapshot so overlapping polls cannot pair a 304 with a different result.
class _Poll<T> {
  _Poll({this.maxBytes = 512 * 1024});
  final int? maxBytes;
  ({String server, String path, String? etag, String body, int names, T result})? last;
  int turn = 0;
  void clear() {
    turn++;
    last = null;
  }

  // Only accept a single quoted entity tag. A wildcard would match any response.
  static final _tag = RegExp(r'^(?:W/)?"[^"\r\n]*"$');
  static String? validator(String? tag) => tag != null && _tag.hasMatch(tag) ? tag : null;
  static bool matches(String tag, String? other) =>
      other == null || tag == other || 'W/$tag' == other || tag == 'W/$other';
}

// A chat's page as it came. Opening its messages writes into it, so it's read from the text again each time after.
class _ChatPage {
  _ChatPage(this._json, this._text);
  Map<String, dynamic>? _json;
  final String _text;

  Map<String, dynamic> open() {
    final json = _json ?? jsonDecode(_text) as Map<String, dynamic>;
    _json = null;
    return json;
  }
}

// Channel read markers and voice room occupants are updated optimistically.
// Recreate those from the authoritative response, sharing only member models.
class _GroupPage {
  _GroupPage._(this.group, this.mark, this.raw, this.members);

  factory _GroupPage(Map<String, dynamic> group, String mark, String body) {
    final page = _GroupPage._(group, mark, _text(group, mark, body), Group._members(group));
    group.remove('members');
    return page;
  }

  /// The server as text, without the mark, to tell whether anything in it changed: cut out of the answer itself, as
  /// writing a big server out again takes longer than reading it did (only done when the answer isn't as expected).
  static String _text(Map<String, dynamic> group, String mark, String body) {
    const start = '{"group":';
    final end = ',"mark":${jsonEncode(mark)}}';
    return body.startsWith(start) && body.endsWith(end)
        ? body.substring(start.length, body.length - end.length)
        : jsonEncode(group);
  }

  /// This server with an answer of only what changed since (see [Api.groupUpdate]) put into it, its text too: that's
  /// the text all of it would have come with. Null when it has other members now, or the answer isn't as expected.
  _GroupPage? changed(Map<String, dynamic> group, String mark, String body) {
    const all = '"members":[', some = '"changedMembers":[';
    final text = _text(group, mark, body);
    final rows = Group._members({'members': group.remove('changedMembers')});
    final count = group.remove('memberCount');
    final start = text.indexOf(some), before = raw.indexOf(all);
    if (count != members.length || start < 0 || before < 0) return null;
    final next = List.of(members), whole = StringBuffer()..write(text.substring(0, start))..write(all);
    // How far each text is taken over. Both have the members in the same order.
    var had = before + all.length, now = start + some.length, i = 0;
    String row(User member) => '{"id":${jsonEncode(member.id)}';
    for (final member in rows) {
      while (i < next.length && next[i].id != member.id) {
        i++;
      }
      final own = raw.indexOf(row(member), had);
      if (i == next.length || own < 0) return null;
      next[i++] = member;
      final end = _end(text, now);
      whole..write(raw.substring(had, own))..write(text.substring(now, end));
      had = _end(raw, own);
      now = end + 1;
    }
    if (rows.isNotEmpty) now--;
    // The end of the list is found from the back: what comes after it is short.
    final last = i == next.length ? had : _end(raw, math.max(had, raw.lastIndexOf(row(next.last))));
    final rest = '],"memberCount":$count';
    if (!raw.startsWith(']', last) || !text.startsWith(rest, now)) return null;
    whole..write(raw.substring(had, last))..write(']')..write(text.substring(now + rest.length));
    return _GroupPage._(group, mark, whole.toString(), next);
  }

  /// Where the object that starts at [from] in [json] ends.
  static int _end(String json, int from) {
    var depth = 0, quoted = false;
    for (var i = from; i < json.length; i++) {
      switch (json.codeUnitAt(i)) {
        case 0x5C: i++; // a backslash: whatever is after it is part of the words
        case 0x22: quoted = !quoted;
        case 0x7B when !quoted: depth++;
        case 0x7D when !quoted: if (--depth == 0) return i + 1;
      }
    }
    return json.length;
  }

  final Map<String, dynamic> group;
  final String mark, raw;
  final List<User> members;
  late final _rest = jsonEncode({
    for (final e in group.entries)
      if (e.key != 'rooms' && e.key != 'channels') e.key: e.value,
  });
  late final _lists = jsonEncode([group['rooms'], group['channels']]);

  /// Whether its members are nearly all of the answer: then only the changed ones are asked for after a change.
  bool get big => members.length >= 100;

  /// [turn]: how many times servers had been asked for when this was.
  (Group, String, String) open(int turn) =>
      (Group._fromJson(group, List.of(members), rest: _rest, lists: _lists).._said = (mark, turn), mark, raw);
}

// A big server as the app has it (see [Api.groupUpdate]): when all of it last came, the names as they were learned from it
// then (see [namesTurn]), and the last time it was asked for that gave something new.
typedef _BigServer = ({String server, String id, _GroupPage page, DateTime at, int names, int turn});

typedef DmInbox = (List<DmChat>, List<DmChat>, String, List<DmChat>, List<Story>);

/// An answer that was asked for before what shows it is there (a tapped notification's chat, see AppState). It's only
/// for [id], with the sign-in it was asked with, and only for a few seconds: things may have changed after that.
class AskedEarly<T> {
  AskedEarly(this.session, this.id, this.answer) {
    answer.ignore();
  }
  final String? session;
  final String id;
  final Future<T> answer;
  final _at = DateTime.now();

  @visibleForTesting
  static Duration lasts = const Duration(seconds: 10);

  bool fits(String? session, String id) =>
      this.session == session && this.id == id && DateTime.now().difference(_at).abs() < lasts;
}

class Api {
  Api(String baseUrl, {this._token, this.device = '', SharedPreferences? prefs, http.Client Function()? alternateClient})
      : _baseUrl = baseUrl,
        _systemClient = alternateClient ?? systemClient,
        e2ee = E2ee(prefs), _outbox = MessageOutbox(prefs) {
    e2ee.send = _send;
  }

  /// End-to-end encryption of DMs and group chats: messages and pictures are locked here before they're sent, and
  /// opened here when they arrive (see e2ee.dart).
  final E2ee e2ee;

  /// Identifies this install, so the server can clear a call a closed app left behind on this device only.
  final String device;

  // The sign-in and device survive a crash. A new launch mustn't count time since the old app last checked in.
  late final _activityRun = math.Random().nextInt(0x7fffffff).toRadixString(36);

  /// The server address. In the browser version it's the site the page came from.
  String _baseUrl;
  String get baseUrl => _baseUrl;
  set baseUrl(String value) {
    if (value == _baseUrl) return;
    refreshConnection();
    _checkingGuests = null;
    _systemServer = null;
    _baseUrl = value;
  }

  String? _token;
  String? get token => _token;
  set token(String? value) {
    if (value == _token) return;
    final signedIn = _token != null;
    _token = value;
    if (signedIn) e2ee.forget();
    _retryServer = null;
    _earlyChat = null;
    trimPolls();
  }

  void _checkSession(String? expected) {
    if (expected != token) throw ApiException(0, 'Your sign-in has changed. Please try again.');
  }

  final _sidebar = _Poll<(List<GroupSummary>, String)>();
  final _server = _Poll<_GroupPage?>();
  // The last of those, when it's a big server: what changes in it is put into it (see groupUpdate).
  _BigServer? _bigServer;
  // For each time all of a server is being asked for: what changed in the big one since (the time that was asked, the mark
  // and the answer).
  final _meanwhile = <List<(int, String, String)>>[];
  int _serverTurn = 0;

  /// How many times servers have been asked for (see [Group.asked]).
  int get serversAsked => _serverTurn;
  final _chat = _Poll<_ChatPage>();
  final _com = _Poll<ComState>();
  final _friends = _Poll<(Friends, String)>();
  // The inbox already retains its raw response alongside the opened previews.
  // Keep the existing reuse for large inboxes too, until a trim or sign-out.
  final _inbox = _Poll<DmInbox>(maxBytes: null);

  void trimPolls() {
    _sidebar.clear();
    _server.clear();
    _bigServer = null;
    _chat.clear();
    _com.clear();
    _friends.clear();
    _inbox.clear();
  }

  /// Called when the server says the sign-in is no longer valid.
  VoidCallback? onSignedOut;

  /// Called when the server says it's about to restart for an update (see server_update.dart).
  VoidCallback? onServerUpdating;

  Future<Map<String, dynamic>> _send(
    String method,
    String path, [
    Map<String, dynamic>? body,
    Duration timeout = const Duration(seconds: 15),
    http.Client? client,
    _Reuse reuse = _Reuse.reads,
  ]) => _request(method, path, (response) => _decode(_text(response), response.statusCode),
      body: body, timeout: timeout, client: client, reuse: reuse);

  Future<T> _request<T>(
    String method,
    String path,
    FutureOr<T> Function(http.Response) read, {
    Map<String, dynamic>? body,
    Duration timeout = const Duration(seconds: 15),
    http.Client? client,
    String? etag,
    bool closeGiven = false,
    _Reuse reuse = _Reuse.reads,
  }) async {
    final uri = Uri.parse(baseUrl.replaceAll(RegExp(r'/$'), '') + path);
    final sentWith = token, server = baseUrl;
    void current() {
      _checkSession(sentWith);
      if (server != baseUrl) throw ApiException(0, 'Your server has changed. Please try again.');
    }

    final request = http.Request(method, uri)
      ..followRedirects = kIsWeb
      ..headers['content-type'] = 'application/json'
      // Tells the server this app can open encrypted messages (older apps get a note to update instead).
      ..headers['x-e2ee'] = '1'
      // Which app this is, for the platform roles (see the server's app.mjs).
      ..headers['x-platform'] = platformName
      // Its build, so an update's post only shows once this app has that build (see the server's chat.mjs).
      ..headers['x-app-build'] = '${const int.fromEnvironment('APP_BUILD')}'
      // And its version name, shown to Destinova's admins on profile cards (who is on what).
      ..headers['x-app-version'] = const String.fromEnvironment('APP_VERSION', defaultValue: 'dev')
      // Where this copy came from, for the admins' statistics: the Microsoft Store's or Google Play's copy (STORE_APP),
      // the App Store's, or the site's installer / APK ('none').
      ..headers['x-app-store'] = _appStore
      ..headers.addAll({
        if (token != null) 'authorization': 'Bearer $token',
        if (token != null && platformName == 'windows') 'x-activity-run': _activityRun,
      });
    if (etag != null) {
      request.headers['if-none-match'] = etag;
      // Fetch otherwise adds no-cache to a conditional request, which forces
      // Express to return the entire body even for a matching validator.
      request.headers['cache-control'] = 'max-age=0';
    }
    if (body != null) request.body = jsonEncode(body);
    late http.Response response;
    // A client of its own unless one is given, closed when the request ends, also when it timed out: a request that
    // timed out (after sleep, or a network blip) otherwise kept its connection open for as long as the app was.
    // Reading (the polls every few seconds, opening a chat) goes over a connection kept from the last request when
    // that was moments ago: a connection of its own for each meant a new handshake with the server every time.
    // The few things sent all the time while chatting may go over it too (see [_Reuse]).
    final reads = method == 'GET';
    final kept = client == null && (reads || reuse != _Reuse.reads) ? _keptConnection() : null;
    final own = client == null && kept == null ? newClient() : null;
    final took = Stopwatch()..start();
    try {
      final sending = (client ?? kept?.client ?? own!).send(request);
      response = await (() async => http.Response.fromStream(await sending))().timeout(timeout);
      PerfContextCollector.instance.request(path, took.elapsedMilliseconds, response.bodyBytes.length);
    } catch (e) {
      if (kept != null) {
        // Not used again after anything went wrong on it. A kept connection the server or the network had already
        // dropped fails at once: asked once more over a new one, as before (reading twice changes nothing).
        kept.retire();
        if (identical(_kept, kept)) _kept = null;
        if (e is! TimeoutException && kept.usedBefore && (reads || reuse == _Reuse.again)) {
          current();
          return _request(method, path, read, body: body, timeout: timeout,
              client: newClient(), etag: etag, closeGiven: true);
        }
      }
      throw ApiException.unreachable(_connectionIssue(e));
    } finally {
      own?.close();
      if (closeGiven) client?.close();
      kept?.done();
    }
    current();
    final status = response.statusCode;
    if (status >= 300 && status < 400 && status != 304) throw ApiException.unexpectedResponse();
    if (status >= 400) {
      Map<String, dynamic>? json;
      try {
        json = jsonDecode(response.body) as Map<String, dynamic>;
      } catch (_) {}
      // A Wi-Fi login or filter page can arrive with an error status too. Treat it as a connection problem
      // before a 401 clears the saved account or a 403/404 removes the open chat. Destinova errors are JSON.
      final message = json?['error'];
      final appeal = json?['appeal'];
      if (status == 407 || status == 511 || (status == 401 && message is! String) ||
          ((status == 403 || status == 404) && json == null)) {
        throw ApiException.unexpectedResponse();
      }
      // Only when it's this sign-in that's no longer valid: a request still out from before signing out (or from
      // another account) mustn't sign out the one now in use.
      if (status == 401 && token != null && token == sentWith && path != '/api/me' && method != 'DELETE') {
        onSignedOut?.call();
      }
      throw ApiException(
        status,
        message is String ? message : 'Something went wrong ($status).',
        appeal: appeal is String ? appeal : null,
      );
    }
    return read(response);
  }

  String _text(http.Response response) {
    try {
      return response.body;
    } on FormatException {
      throw ApiException.unreachable();
    }
  }

  Map<String, dynamic> _decode(String text, int status) {
    final Map<String, dynamic> json;
    try {
      json = jsonDecode(text) as Map<String, dynamic>;
    } catch (_) {
      if (status == 204) return {};
      // A captive portal can return its own HTML with status 200.
      throw ApiException.unexpectedResponse();
    }
    learnNames(json);
    return json;
  }

  // ---------- Kept connection ----------
  _KeptConnection? _kept;

  /// A phone can wake up on a different network before the idle timeout.
  void refreshConnection() {
    _kept?.retire();
    _kept = null;
  }

  /// A test on mobile data says nothing about a new Wi-Fi connection. Let existing transfers finish,
  /// but recheck the next one before enabling connection reuse or choosing a transfer size.
  void networkChanged() {
    refreshConnection();
    _network++;
    _cutNetworks.clear();
    _wholeNetworks.clear();
  }

  /// The connection to read over, or null for one of its own as before: on the website (the browser keeps its own),
  /// and until this network is known not to cut connections after a few KB (see Pieces: a kept one would hang there).
  /// One that wasn't used for a while isn't trusted (the phone slept, the network changed): a new one takes its place.
  _KeptConnection? _keptConnection() {
    if (kIsWeb || !_wholeNetworks.contains(_base)) return null;
    final now = DateTime.now();
    var kept = _kept;
    if (kept != null && now.difference(kept.lastUsed).abs() > const Duration(seconds: 10)) {
      kept.retire();
      kept = null;
    }
    kept ??= _kept = _KeptConnection(newClient());
    kept.use(now);
    return kept;
  }

  /// What a connection kept from one wait to the next (see LiveWatch) belongs to: this server on this network. Null
  /// where connections aren't kept (see [_keptConnection]).
  Object? get keepsConnection => kIsWeb || !_wholeNetworks.contains(_base) ? null : (_base, _network);

  // ---------- Pieces ----------
  // Some networks cut a connection to the server after its first few KB (Russia does this to many foreign servers):
  // small requests work there, but pictures, videos and uploads hang. On such a network they go in pieces of a few KB,
  // each over a new connection (see the server's pieces.mjs). Found once per server by a test download.
  static int _network = 0;
  static final Map<String, Future<bool>> _cutNetworks = {};
  /// Servers whose test download came whole on this network.
  static final Set<String> _wholeNetworks = {};

  @visibleForTesting
  static void wholeNetworkForTest(String base, {bool whole = true}) =>
      whole ? _wholeNetworks.add(base) : _wholeNetworks.remove(base);
  static const _piece = 8000;
  static const _piecesAtOnce = 6;

  String get _base => baseUrl.replaceAll(RegExp(r'/$'), '');

  /// Whether pictures and uploads go in pieces on this network.
  Future<bool> get _inPieces => kIsWeb ? Future.value(false) : _cutNetworks[_base] ??= _probe(_base);

  Future<bool> _probe(String base) async {
    final network = _network;
    final uri = Uri.parse('$base/api/probe');
    try {
      final response = await _fresh('GET', uri, const {}, null, timeout: const Duration(seconds: 10), tries: 1);
      if (network != _network) return false;
      // A tiny login or error page is not evidence that a full transfer worked.
      if (response.statusCode == 200 && response.bodyBytes.length == 48 * 1024 &&
          response.headers['content-type']?.split(';').first == 'application/octet-stream') {
        _wholeNetworks.add(base);
        return false;
      }
      if (response.statusCode == 404) return false; // older server without the probe
    } catch (_) {}
    if (network != _network) return false;
    try {
      // The whole test download stalled: is it the network cutting it, or just no connection?
      final start = await _fresh('GET', uri, const {'range': 'bytes=0-1023'}, null, tries: 1);
      if (start.statusCode == 206) return true;
    } catch (_) {}
    if (network == _network) _cutNetworks.remove(base); // no connection now: tested again next time
    return false;
  }

  /// One request over a connection of its own (closed afterwards), tried a few times.
  Future<http.Response> _fresh(
    String method,
    Uri uri,
    Map<String, String> headers,
    Uint8List? body, {
    Duration timeout = const Duration(seconds: 20),
    int tries = 4,
    void Function()? check,
  }) async {
    for (var attempt = 1; ; attempt++) {
      check?.call();
      final client = newClient();
      try {
        final request = http.Request(method, uri)
          ..followRedirects = kIsWeb
          ..headers.addAll(headers);
        if (body != null) request.bodyBytes = body;
        return await (() async => http.Response.fromStream(await client.send(request)))().timeout(timeout);
      } catch (_) {
        if (attempt >= tries) rethrow;
      } finally {
        client.close();
      }
    }
  }

  /// A request for bytes (or with bytes): as usual, or in pieces on a network that cuts connections.
  Future<http.Response> _fetch(
    String method,
    Uri uri,
    Map<String, String> headers,
    Uint8List? body,
    Duration timeout, {
    SendingVideo? file,
    bool video = false,
  }) async {
    final took = Stopwatch()..start();
    final session = token;
    final base = _base;
    void check() {
      _checkSession(session);
      if (base != _base) throw ApiException(0, 'The server has changed. Please try again.');
    }

    // A probe, transfer, or retry can outlive a sign-in. Keep the original credentials
    // and stop before sending anything else if the account or server changes.
    final cut = await _inPieces;
    check();
    final response = await _fetchAnyway(method, uri, headers, body, file, timeout, cut, check, video: video);
    check();
    PerfContextCollector.instance.request(uri.path, took.elapsedMilliseconds, response.bodyBytes.length);
    return response;
  }

  Future<http.Response> _fetchAnyway(
    String method,
    Uri uri,
    Map<String, String> headers,
    Uint8List? body,
    SendingVideo? file,
    Duration timeout,
    bool cut,
    void Function() check, {
    required bool video,
  }) async {
    final attachment = method == 'POST' && RegExp(r'/api/(channels/[^/]+/(pictures|videos|files|voice)|(destinova/)?stories/videos)$').hasMatch(uri.path);
    final size = file?.length ?? body?.length;
    if (size != null && headers.containsKey('authorization') &&
        ((cut && size > _piece) || (attachment && size >= 2 << 20))) {
      return _upInPieces(method, uri, headers, body, file, timeout, cut);
    }
    body ??= await file?.read();
    if (cut) {
      if (method == 'GET') return _downInPieces(uri, headers, check);
      return _fresh(method, uri, headers, body, timeout: timeout, tries: 1);
    }
    if (kIsWeb && video && method == 'GET') return fetchBytes(method, uri, headers, null, timeout);
    final request = http.Request(method, uri)
      ..followRedirects = kIsWeb
      ..headers.addAll(headers);
    if (body != null) request.bodyBytes = body;
    return _pictureClient.send(request).then(_whole).timeout(timeout);
  }

  /// [response] with its bytes, put straight in their place when it says how many there are: http.Response.fromStream
  /// grows and copies them on the way, which takes a big file four times over.
  static Future<http.Response> _whole(http.StreamedResponse response) async {
    final length = response.contentLength;
    if (kIsWeb || length == null || length < 64 << 10 || length > 300 << 20) return http.Response.fromStream(response);
    var bytes = Uint8List(length), got = 0;
    BytesBuilder? longer; // than it said
    await for (final part in response.stream) {
      if (longer == null && got + part.length > length) longer = BytesBuilder()..add(Uint8List.sublistView(bytes, 0, got));
      if (longer == null) {
        bytes.setAll(got, part);
      } else {
        longer.add(part);
      }
      got += part.length;
    }
    if (longer != null) {
      bytes = longer.takeBytes();
    } else if (got < length) {
      bytes = bytes.sublist(0, got);
    }
    return http.Response.bytes(
      bytes,
      response.statusCode,
      request: response.request,
      headers: response.headers,
      isRedirect: response.isRedirect,
      persistentConnection: response.persistentConnection,
      reasonPhrase: response.reasonPhrase,
    );
  }

  /// One client kept for pictures and uploads, so they reuse their connections to the server: a new connection for
  /// each picture (a full secure handshake each time) made a screen of profile pictures slow to fill, mostly on phones.
  static final _regularPictures = http.Client();
  late final _systemPictures = _systemClient!();
  http.Client get _pictureClient => _useSystem ? _systemPictures : _regularPictures;

  Future<http.Response> _downInPieces(Uri uri, Map<String, String> headers, void Function() check) async {
    final first = await _fresh('GET', uri, {...headers, 'range': 'bytes=0-${_piece - 1}'}, null, check: check);
    if (first.statusCode != 206) return first; // not modified, gone, or small enough to come whole
    check();
    final range = first.headers['content-range'];
    final total = int.tryParse(range?.split('/').last ?? '');
    final length = first.bodyBytes.length;
    // Check offsets as well as sizes. A proxy may have returned a different piece of the same length.
    if (total == null || total > 300 * 1024 * 1024 || length == 0 || length > math.min(_piece, total) ||
        range != 'bytes 0-${length - 1}/$total') {
      throw ApiException(0, 'Couldn’t load it all.');
    }
    final version = first.headers['etag'];
    final whole = Uint8List(total)..setRange(0, first.bodyBytes.length, first.bodyBytes);
    final rest = Map.of(headers)..remove('if-none-match');
    var next = first.bodyBytes.length;
    Future<void> fetchSome() async {
      while (next < total) {
        final at = next, end = math.min(at + _piece, total);
        next = end;
        final part = await _fresh('GET', uri, {...rest, 'range': 'bytes=$at-${end - 1}'}, null, check: check);
        if (part.statusCode != 206 || part.bodyBytes.length != end - at ||
            part.headers['content-range'] != 'bytes $at-${end - 1}/$total' ||
            (version != null && version != part.headers['etag'])) {
          next = total;
          throw ApiException(0, 'Couldn’t load it all.');
        }
        whole.setRange(at, end, part.bodyBytes);
      }
    }

    await Future.wait([for (var i = 0; i < _piecesAtOnce; i++) fetchSome()]);
    return http.Response.bytes(
      whole,
      200,
      headers: {...first.headers, 'content-length': '$total'}..remove('content-range'),
    );
  }

  final _uploads = UploadSessions();

  Future<http.Response> _upInPieces(
    String method,
    Uri uri,
    Map<String, String> headers,
    Uint8List? body,
    SendingVideo? file,
    Duration timeout,
    bool cut,
  ) {
    final auth = headers['authorization']!;
    final base = _base;
    if (!uri.toString().startsWith('$base/')) throw StateError('Server changed during upload');
    return _uploads.send(
      body: body,
      length: file?.length,
      read: file?.read,
      base: base,
      path: uri.path,
      authorization: auth,
      small: cut,
      current: () => _base == base && auth == 'Bearer $token',
      request: (verb, target, metadata, data) {
        if (cut) return _fresh(verb, target, metadata, data, tries: 1);
        if (kIsWeb) return fetchBytes(verb, target, metadata, data, const Duration(seconds: 60));
        final request = http.Request(verb, target)
          ..followRedirects = kIsWeb
          ..headers.addAll(metadata)
          ..bodyBytes = data;
        return _pictureClient.send(request).then(http.Response.fromStream).timeout(const Duration(seconds: 60));
      },
      finish: (id) async => _fresh(method, uri, {...headers, 'x-upload': ?id},
          id == null ? body ?? await file!.read() : null,
          timeout: timeout, tries: 1),
    );
  }

  /// Sends raw bytes (or nothing) and gets raw bytes back; for pictures. A 404 answer gives null.
  Future<Uint8List?> _bytes(
    String method,
    String path, {
    String? storyLayers,
    void Function(String?)? readLayers,
    void Function(Map<String, String> headers)? readHeaders,
    Uint8List? body,
    SendingVideo? file,
    String? type,
    (String, String?)? session,
    Duration timeout = const Duration(seconds: 30),
    bool video = false,
  }) async {
    if (session != null && session != (baseUrl, token)) {
      throw ApiException(0, 'Your sign-in changed. Try again.');
    }
    final uri = Uri.parse(baseUrl.replaceAll(RegExp(r'/$'), '') + path);
    final headers = {..._byteHeaders, 'content-type': ?type, 'x-story-layers': ?storyLayers};
    late http.Response response;
    try {
      response = await _fetch(method, uri, headers, body, timeout, file: file, video: video);
    } on ApiException {
      rethrow;
    } catch (_) {
      throw ApiException(0, 'Can’t reach the server. Check your connection.');
    }
    if (response.statusCode == 404 && method == 'GET') return null;
    if (response.statusCode >= 400) throw _refusal(response);
    readLayers?.call(response.headers['x-story-layers']);
    readHeaders?.call(response.headers);
    return response.bodyBytes;
  }

  Map<String, String> get _byteHeaders => {
    if (token != null) 'authorization': 'Bearer $token',
    'x-e2ee': '1',
    'x-app-build': '${const int.fromEnvironment('APP_BUILD')}',
  };

  static ApiException _refusal(http.Response response) {
    var message = 'Something went wrong (${response.statusCode}).';
    String? appeal;
    var players = const <String>[];
    try {
      final json = jsonDecode(response.body) as Map<String, dynamic>;
      message = json['error'] as String? ?? message;
      appeal = json['appeal'] as String?;
      players = (json['players'] as List?)?.cast<String>().toList() ?? players;
    } catch (_) {}
    return ApiException(response.statusCode, message, appeal: appeal, players: players);
  }

  /// Downloads encrypted video [id] as the server has it, giving each part to [write] as it comes in, so it's never whole
  /// in memory. False when it's gone; null on a network that cuts connections, where [picture] puts it together from
  /// pieces. [stop] ends it at once (signing out).
  Future<bool?> scrambledVideo(String id, Future<void> Function(Uint8List part) write, Future<void> stop) async {
    final took = Stopwatch()..start();
    final session = token, base = _base;
    void check() {
      _checkSession(session);
      if (base != _base) throw ApiException(0, 'The server has changed. Please try again.');
    }

    final cut = await _inPieces;
    check();
    if (cut) return null;
    const unreachable = 'Can’t reach the server. Check your connection.';
    final path = '/api/pictures/$id';
    StreamIterator<List<int>>? parts;
    var stopped = false, got = 0;
    unawaited(stop.then((_) {
      stopped = true;
      unawaited(parts?.cancel());
    }));
    try {
      return await () async {
        final request = http.Request('GET', Uri.parse('$base$path'))
          ..followRedirects = false
          ..headers.addAll(_byteHeaders);
        final response = await Future.any([
          _pictureClient.send(request).then((response) {
            if (stopped) unawaited(response.stream.listen(null).cancel());
            return response;
          }),
          stop.then<http.StreamedResponse>((_) => throw ApiException(0, unreachable)),
        ]);
        final stream = parts = StreamIterator(response.stream);
        if (response.statusCode == 404) return false;
        if (response.statusCode >= 400) {
          final body = BytesBuilder(copy: false);
          while (body.length < 64 << 10 && await stream.moveNext()) {
            body.add(stream.current);
          }
          throw _refusal(http.Response.bytes(body.takeBytes(), response.statusCode, headers: response.headers));
        }
        while (!stopped && await stream.moveNext()) {
          check();
          final part = stream.current;
          await write(part is Uint8List ? part : Uint8List.fromList(part));
          got += part.length;
        }
        check();
        final all = response.headers.containsKey('content-encoding') ? null : response.contentLength;
        if (stopped || (all != null && all != got)) throw ApiException(0, unreachable);
        return true;
      }().timeout(const Duration(minutes: 10));
    } on ApiException {
      rethrow;
    } catch (_) {
      throw ApiException(0, unreachable);
    } finally {
      stopped = true;
      unawaited(parts?.cancel());
      PerfContextCollector.instance.request(path, took.elapsedMilliseconds, got);
    }
  }

  /// Someone's profile picture: (bytes or null if they have none, its version). Given the [version] you already
  /// have, returns null when it hasn't changed, without downloading it again.
  Future<(Uint8List?, String?)?> avatar(String username, {String? version}) async {
    final answer = await _avatar(username, version);
    return answer == null ? null : (answer.$1, answer.$2);
  }

  /// The same, but of a moving picture (a GIF) only its first frame, as a PNG: then the last value is true. A server from
  /// before that sends the picture itself.
  Future<(Uint8List?, String?, bool)?> avatarStill(String username, {String? version}) =>
      _avatar(username, version, '?still=1');

  Future<(Uint8List?, String?, bool)?> _avatar(String username, String? version, [String query = '']) async {
    final uri = Uri.parse('${baseUrl.replaceAll(RegExp(r'/$'), '')}/api/avatars/${Uri.encodeComponent(username)}$query');
    late http.Response response;
    try {
      response = await _fetch(
        'GET',
        uri,
        {if (token != null) 'authorization': 'Bearer $token', 'if-none-match': ?version},
        null,
        const Duration(seconds: 30),
      );
    } on ApiException {
      rethrow;
    } catch (_) {
      throw ApiException(0, 'Can’t reach the server. Check your connection.');
    }
    if (response.statusCode == 304) return null;
    if (response.statusCode == 404) return (null, null, false);
    if (response.statusCode >= 400) throw ApiException(response.statusCode, 'Couldn’t load the picture.');
    return (response.bodyBytes, response.headers['etag'], response.headers['x-moving'] == '1');
  }

  /// Which of these people's profile pictures ([known]: the version the app has, null for "has none") aren't that any
  /// more, with what they are now, all in one short request. Null when the server can't say, being from before it could:
  /// then each is asked about by itself (see [avatar]).
  Future<Map<String, String?>?> avatarVersions(Map<String, String?> known) async {
    final server = baseUrl;
    if (_noVersions == server) return null;
    final response = await _fetch(
      'POST',
      Uri.parse('${server.replaceAll(RegExp(r'/$'), '')}/api/avatars/versions'),
      {if (token != null) 'authorization': 'Bearer $token', 'content-type': 'application/json'},
      utf8.encode(jsonEncode({'versions': known})),
      const Duration(seconds: 30),
    );
    if (response.statusCode == 404) {
      _noVersions = server;
      return null;
    }
    if (response.statusCode != 200) throw ApiException(response.statusCode, 'Couldn’t check the pictures.');
    return ((jsonDecode(response.body) as Map<String, dynamic>)['versions'] as Map).cast<String, String?>();
  }

  String? _noVersions; // the server that turned out not to know avatarVersions

  Future<void> postStory(OutgoingPicture picture, {String? layers, bool official = false}) =>
      _bytes('POST', '/api/${official ? 'destinova/' : ''}stories${picture.video ? '/videos' : ''}',
          body: picture.file == null ? picture.bytes : null, file: picture.file, type: picture.type, storyLayers: layers,
          timeout: picture.video ? const Duration(minutes: 30) : const Duration(seconds: 30));
  Future<Uint8List?> storyImage(String id, {void Function(String?)? readLayers}) =>
      _bytes('GET', '/api/stories/$id', readLayers: readLayers);
  /// A link that plays a story's video as it loads (see [videoLink]).
  Future<String?> storyVideoLink(String id) => _playLink('/api/stories/$id/stream');

  /// A story's whole video, where it can't be streamed.
  Future<Uint8List?> storyVideo(String id) =>
      _bytes('GET', '/api/stories/$id/video', timeout: const Duration(minutes: 10), video: true);
  Future<List<String>> storyViewers(String id) async =>
      ((await _send('GET', '/api/stories/$id/viewers'))['viewers'] as List).cast<String>();
  Future<void> viewStory(String id) => _send('POST', '/api/stories/$id/view');

  /// Takes one of your own stories down.
  Future<void> deleteStory(String id) => _send('DELETE', '/api/stories/$id');

  /// Sets your profile picture: a small square PNG (see squarePicture), or a GIF as it is.
  Future<void> setAvatar(Uint8List bytes, String type) => _bytes('PUT', '/api/me/avatar', body: bytes, type: type);
  Future<void> removeAvatar() => _bytes('DELETE', '/api/me/avatar');

  /// Your bio and banner, and the settings that follow your account to every device.
  Future<(ProfileLook, Map<String, dynamic>)> myProfileAndSettings() async => _look(await _send('GET', '/api/me'));

  (ProfileLook, Map<String, dynamic>) _look(Map<String, dynamic> json) => (
    ProfileLook.fromJson(json['profile'] as Map<String, dynamic>? ?? const {}),
    (json['settings'] as Map<String, dynamic>?) ?? <String, dynamic>{},
  );

  /// The badges you can show on your profile card ('admin', 'tester', 'supporter') and the ones you show.
  Future<({List<String> available, List<String> shown})> myBadges() async =>
      _badgesFrom((await _send('GET', '/api/me'))['badges']);
  Future<({List<String> available, List<String> shown})> setBadges(List<String> shown) async =>
      _badgesFrom((await _send('PUT', '/api/me/badges', {'badges': shown}))['badges']);
  ({List<String> available, List<String> shown}) _badgesFrom(Object? json) {
    final map = json as Map<String, dynamic>? ?? const {};
    List<String> list(String key) => [for (final b in (map[key] as List?) ?? const []) b as String];
    return (available: list('available'), shown: list('shown'));
  }

  Future<void> saveSettings(Map<String, dynamic> settings, {Set<String>? changed}) =>
      _send('PUT', '/api/me/settings', {'settings': settings, if (changed != null) 'changed': changed.toList()});

  /// The picture you chose for one of your server folders (see server_folders.dart): its new version.
  Future<String> setFolderPicture(String folderId, Uint8List bytes, String type) async {
    final body = await _bytes('PUT', '/api/me/folders/$folderId/picture', body: bytes, type: type);
    return (jsonDecode(utf8.decode(body!)) as Map<String, dynamic>)['picture'] as String;
  }

  Future<void> removeFolderPicture(String folderId) => _bytes('DELETE', '/api/me/folders/$folderId/picture');
  Future<Uint8List?> folderPicture(String folderId) => _bytes('GET', '/api/me/folders/$folderId/picture');

  /// This iPhone's push token, so the server sends notifications through Apple (see push.dart). Whether the server
  /// sends them (it doesn't until it's set up with Apple's key).
  Future<bool> savePushToken(String token, {bool sandbox = false}) async =>
      (await _send('POST', '/api/me/push', {'token': token, 'sandbox': sandbox}))['on'] == true;

  Future<bool> saveAndroidPushToken(String token, String binding) async =>
      (await _send('POST', '/api/me/push/android', {'token': token, 'binding': binding}))['on'] == true;

  /// Remove this phone's registration.
  Future<void> removePushToken(String token) => _send('DELETE', platformName == 'android' ? '/api/me/push/android' : '/api/me/push', {'token': token});

  /// iPhone pushes without a sound for [seconds] (0 ends it): the silentPush fix, while in voice (audio_mode.dart).
  Future<void> quietPushes(int seconds) => _send('POST', '/api/me/push/quiet', {'seconds': seconds});

  /// A new username: [name] and, if given, the 4 numbers after the # ([tag]). Gives you as you are now: without a
  /// [tag] the #tag stays unless someone else has the new name with it.
  Future<User> setName(String name, {String? tag}) async => User.fromJson(
    (await _send('PUT', '/api/me/name', {'name': name.trim(), if (tag != null) 'tag': tag.trim()}))['user']
        as Map<String, dynamic>,
  );

  /// The name people see; empty for none (the name part of your username shows).
  /// The font your name shows in for everyone (an id from font_choices.dart's nameFonts), or null for the app's own.
  Future<User> setNameFont(String? font) async =>
      User.fromJson((await _send('PUT', '/api/me/name-font', {'nameFont': font}))['user'] as Map<String, dynamic>);

  Future<User> setDisplayName(String displayName) async => User.fromJson(
    (await _send('PUT', '/api/me/display-name', {'displayName': displayName.trim()}))['user'] as Map<String, dynamic>,
  );

  Future<ProfileLook> setProfile({required String bio, int? bannerColor}) async => ProfileLook.fromJson(
    (await _send('PUT', '/api/me/profile', {'bio': bio, 'bannerColor': bannerColor}))['profile']
        as Map<String, dynamic>,
  );

  /// Sets or removes your banner picture: a wide JPEG (see widePicture), or a GIF as it is. Gives your profile as it
  /// is now (with the new banner's version).
  Future<ProfileLook> setBanner(Uint8List bytes, String type) async =>
      _lookFrom(await _bytes('PUT', '/api/me/banner', body: bytes, type: type, timeout: const Duration(seconds: 90)));
  Future<ProfileLook> setCardStyle(String? style, {bool? keepBannerEffect}) async => ProfileLook.fromJson(
    (await _send('PUT', '/api/me/card-style', {
      'style': style,
      'keepBannerEffect': ?keepBannerEffect,
    }))['profile'] as Map<String, dynamic>,
  );
  Future<ProfileLook> removeBanner() async => _lookFrom(await _bytes('DELETE', '/api/me/banner'));

  /// The shop (see shop_view.dart), or null when it doesn't show for you (it's hidden from all but admins for now).
  Future<ShopInfo?> shop() async => ShopInfo.maybe(await shopJson());

  /// GET /api/shop as it comes: also says, when the shop doesn't show, whether you're a member ('noWatermark').
  Future<Map<String, dynamic>> shopJson() => _send('GET', '/api/shop');

  /// Beta testers: claims a card for good (server/shop.mjs); gives what GET /api/shop gives.
  Future<Map<String, dynamic>> betaClaim(String style) => _send('POST', '/api/cards/beta-claim', {'style': style});

  /// Claims a seasonal card while its season lasts (free).
  Future<ShopInfo?> claimCard(String style) async => ShopInfo.maybe(await _send('POST', '/api/shop/claim', {'style': style}));

  Future<Uri> shopCheckout(String kind, int price,
      {String? item, List<String>? styles, bool paypal = false, bool paypalTest = false}) async {
    final result = await _send('POST', paypal ? '/api/shop/paypal/checkout' : '/api/shop/checkout', {
      'kind': kind, 'price': price, 'item': ?item, 'styles': ?styles,
    });
    final url = Uri.parse(result['url'] as String);
    final host = paypal ? (paypalTest ? 'www.sandbox.paypal.com' : 'www.paypal.com') : 'checkout.stripe.com';
    if (url.scheme != 'https' || url.host != host || url.userInfo.isNotEmpty || url.port != 443) {
      throw const FormatException('Invalid checkout address.');
    }
    return url;
  }

  /// A pretend purchase (test site only): [kind] 'style', 'bundle', 'supporter' or 'membership'.
  Future<ShopInfo?> testBuy(String kind, [String? item]) async =>
      ShopInfo.maybe(await _send('POST', '/api/shop/test-buy', {'kind': kind, 'item': ?item}));

  Future<Map<String, dynamic>> storePurchase(String proof, {required bool play, required bool subscription}) async {
    if (play) return _send('POST', '/api/shop/play', {'token': proof, 'subscription': subscription});
    final result = await _send('POST', '/api/shop/apple', {'transactions': [proof]});
    if (result['recorded'] == false) throw ApiException(409, 'This purchase is not valid for this account.');
    return result;
  }

  /// Test site: end either simulated plan independently.
  Future<ShopInfo?> testEndMembership() async => ShopInfo.maybe(await _send('POST', '/api/shop/test-end-membership'));
  Future<ShopInfo?> testEndSupporter() async => ShopInfo.maybe(await _send('POST', '/api/shop/test-end-supporter'));

  /// Test site: forgets your test purchases and claims.
  Future<ShopInfo?> testResetShop() async => ShopInfo.maybe(await _send('POST', '/api/shop/test-reset'));

  /// Admins: whom you see the shop as: 'me', 'trial' (a new account, its trial starting now) or 'expired'.
  Future<ShopInfo?> previewShopAs(String as) async => ShopInfo.maybe(await _send('PUT', '/api/shop/preview', {'as': as}));
  ProfileLook _lookFrom(Uint8List? body) {
    try {
      return ProfileLook.fromJson(
        (jsonDecode(utf8.decode(body!)) as Map<String, dynamic>)['profile'] as Map<String, dynamic>,
      );
    } catch (_) {
      return const ProfileLook();
    }
  }

  /// Your saved looks (a profile picture, banner and card style kept aside to switch back to), newest first, how many
  /// you can keep, and how often (minutes) they switch by themselves (null: they don't).
  Future<(List<ProfileSave>, int, int?)> profileSaves() async {
    final json = await _send('GET', '/api/me/profile-saves');
    final cycle = json['cycle'];
    return (
      [for (final s in (json['saves'] as List?) ?? const []) ProfileSave.fromJson(s as Map<String, dynamic>)],
      (json['max'] as num?)?.toInt() ?? 12,
      cycle is Map ? (cycle['every'] as num?)?.toInt() : null,
    );
  }

  /// Switches between your saved looks by themselves every [minutes] (15 to 43200), or stops (null).
  Future<void> setLookCycle(int? minutes) => _send('PUT', '/api/me/profile-saves/cycle', {'every': minutes});

  /// Keeps your profile picture, banner and card style as they are now as a saved look.
  Future<ProfileSave> addProfileSave() async =>
      ProfileSave.fromJson((await _send('POST', '/api/me/profile-saves'))['save'] as Map<String, dynamic>);

  /// A saved look's profile picture or banner ([part]: 'avatar' or 'banner'); null if it has none.
  Future<Uint8List?> profileSavePicture(String id, String part) => _bytes('GET', '/api/me/profile-saves/$id/$part');

  /// Puts a saved look's profile picture and banner back (one it has none of is removed). Gives your profile now.
  Future<ProfileLook> useProfileSave(String id) async =>
      ProfileLook.fromJson((await _send('POST', '/api/me/profile-saves/$id/use'))['profile'] as Map<String, dynamic>);

  Future<void> deleteProfileSave(String id) => _send('DELETE', '/api/me/profile-saves/$id');

  /// Someone's banner picture ([version] from their [ProfileLook], so a new one isn't served from the cache).
  Future<Uint8List?> banner(String userId, String version) => _bytes('GET', '/api/banners/$userId?v=$version');

  /// It [width] pixels wide: (its bytes, whether they're a copy that size), like [picturePreview].
  Future<(Uint8List?, bool)> bannerPreview(String userId, String version, int width) =>
      _sized('/api/banners/$userId?v=$version&w=$width', width);
  Future<void> setStatus(String status) => _send('PUT', '/api/me/status', {'status': status});

  /// Tells the server you've stepped away (or are back), so others see you as idle while your status is online.
  Future<void> setAway(bool away) => _send('PUT', '/api/me/away', {'away': away});

  /// Your custom status (no emoji and no text: none), clearing itself after [clearAfter] if given.
  Future<CustomStatus?> setCustomStatus({String? emoji, String text = '', Duration? clearAfter}) async {
    final json = await _send('PUT', '/api/me/custom-status', {
      'emoji': ?emoji,
      'text': text,
      if (clearAfter != null) 'clearAfter': clearAfter.inSeconds / 60,
    });
    return CustomStatus.fromJson(json['customStatus']);
  }

  Future<void> setGameHistory(bool enabled) =>
      _send('PUT', '/api/me/game-history', {'enabled': enabled});

  /// What you're playing ([activity] null: nothing), so others see it on your profile card.
  Future<Activity?> setActivity(Activity? activity) async {
    final json = await _send('PUT', '/api/me/activity', {
      'name': activity?.name,
      if (activity != null) ...{
        'kind': activity.kind,
        'since': activity.since.millisecondsSinceEpoch,
        if (activity.icon != null) 'icon': base64Encode(activity.icon!),
      },
    });
    return Activity.fromJson(json['activity']);
  }

  /// You're sharing your screen in a server's voice room ([roomId]) or a DM's or group chat's call ([callId]), so
  /// others see "Streaming now" on your profile card; neither: you stopped.
  Future<void> setStreaming({String? roomId, String? callId}) =>
      _send('PUT', '/api/me/streaming', {'room': ?roomId, 'call': ?callId});

  Future<String> openStreamChat(Map<String, Object> options) async {
    final answer = await _send('POST', '/api/me/stream-chat', options);
    return answer['ticket'] as String;
  }

  /// The Twitch and YouTube channels you linked (null: none), whether they're on your profile card all the time, and
  /// which are live right now.
  Future<MyChannels> myChannels() async => MyChannels.fromJson(await _send('GET', '/api/me/channels'));

  /// Links your Twitch and YouTube channels (a name, @handle or link; null or empty: none), so people see "Streaming
  /// now" with a link while one is live, and ([show]) the channels on your profile card all the time. Answers with
  /// them as the server keeps them.
  Future<MyChannels> setMyChannels({String? twitch, String? youtube, bool? show}) async => MyChannels.fromJson(
    await _send('PUT', '/api/me/channels', {'twitch': twitch, 'youtube': youtube, 'show': ?show}, const Duration(seconds: 40)),
  );

  /// What the Spotify app on this computer is playing: its window title ("Artist - Song"; null: nothing).
  Future<void> setListening(String? window) => _send('PUT', '/api/me/listening', {'window': ?window});

  /// Your Spotify link: whether it's linked, the account and whether what you play shows.
  Future<MySpotify> mySpotify() async => MySpotify.fromJson(await _send('GET', '/api/me/spotify'));

  /// Spotify's sign-in address, to open in the browser to link your account.
  Future<String> spotifyLinkUrl() async => (await _send('POST', '/api/me/spotify/link'))['url'] as String;

  /// Whether what you play on Spotify shows to others.
  Future<MySpotify> setShowSpotify(bool show) async =>
      MySpotify.fromJson(await _send('PUT', '/api/me/spotify', {'show': show}));

  /// Unlinks your Spotify account.
  Future<MySpotify> unlinkSpotify() async => MySpotify.fromJson(await _send('DELETE', '/api/me/spotify'));

  /// The icon of what [userId] is doing now ([iconId] from their activity).
  Future<Uint8List?> activityIcon(String userId, String iconId) =>
      _bytes('GET', '/api/users/$userId/activity-icon?v=$iconId');

  // Only switch after the other client has reached the same HTTPS server, with no account information.
  // Never replay a POST. The server may have sent a code or created the account before the connection broke.
  final http.Client Function()? _systemClient;
  String? _systemServer;
  bool get _useSystem => _systemServer == baseUrl;
  Future<bool>? _checkingGuests;

  http.Client newClient() {
    if (_useSystem) {
      try {
        return _systemClient!();
      } catch (_) {
        // No request has been sent yet. A native service can become unavailable between requests.
        _systemServer = null;
      }
    }
    return http.Client();
  }

  Future<Map<String, dynamic>?> _checkOtherClient(String server, String? session) async {
    final factory = _systemClient;
    final uri = page('/api/health');
    if (factory == null || uri.scheme != 'https' || uri.userInfo.isNotEmpty) return null;
    final wasSystem = _useSystem;
    final network = _network;
    http.Client? client;
    try {
      client = wasSystem ? http.Client() : factory();
      final request = http.Request('GET', uri)..followRedirects = false;
      final response = await client.send(request).then(http.Response.fromStream).timeout(const Duration(seconds: 5));
      if (response.statusCode != 200) return null;
      final health = jsonDecode(response.body);
      if (health is! Map<String, dynamic> || health['ok'] != true || health['guests'] is! bool) return null;
      if (server != baseUrl || session != token || network != _network || wasSystem != _useSystem) return null;
      _systemServer = wasSystem ? null : server;
      networkChanged();
      return health;
    } catch (_) {
      // System services (e.g. Google Play services) may be unavailable. Keep the original error.
      return null;
    } finally {
      client?.close();
    }
  }

  Future<Map<String, dynamic>> _account(
    String method,
    String path, [
    Map<String, dynamic>? body,
    Duration timeout = const Duration(seconds: 15),
  ]) async {
    final server = baseUrl, session = token;
    void current() {
      _checkSession(session);
      if (baseUrl != server) throw ApiException(0, 'Your server has changed. Please try again.');
    }

    // The sign-in screen is already checking /health. Let it select a working connection before
    // sending credentials, even when the form was submitted immediately by autofill.
    final checking = _checkingGuests;
    if (method == 'POST' && checking != null && _systemClient != null) {
      try {
        await checking;
      } on ApiException {
        // A failed health check alone must not block a real sign-in.
      }
      current();
    }
    try {
      return await _send(method, path, body, timeout);
    } on ApiException catch (error) {
      if (!error.connectionFailed || _systemClient == null) rethrow;
      current();
      final health = await _checkOtherClient(server, session);
      current();
      if (health == null) rethrow;
      if (path == '/api/health') return health;
      if (method == 'GET') return _send(method, path, body, timeout);
      throw ApiException.unreachable(ConnectionIssue.switched);
    }
  }

  /// Starts a sign-up. Returns the account straight away when the server has no email set up; otherwise null,
  /// and the emailed code goes to [verifySignUp].
  Future<(String, User)?> signUp(String email, String username, String password) async {
    final json = await _account('POST', '/api/signup', {
      'email': email,
      'username': username,
      'password': password,
      'acceptedTerms': true, // the sign-up screen only goes on once they're ticked
    }, const Duration(seconds: 45));
    if (json['verify'] == true) return null;
    return _session(json);
  }

  /// Whether this server lets people join as a guest (the test site), without an email or code.
  Future<bool> guestsAllowed() {
    final pending = _checkingGuests;
    if (pending != null) return pending;
    final check = _account('GET', '/api/health', null, const Duration(seconds: 5)).then((reply) => reply['guests'] == true);
    late final Future<bool> result;
    result = check.whenComplete(() {
      if (_checkingGuests == result) _checkingGuests = null;
    });
    return _checkingGuests = result;
  }

  /// Whether the server answers at all (throws if not).
  Future<void> ping() => _send('GET', '/api/health', null, const Duration(seconds: 5));

  /// Makes a guest account with only a name (where [guestsAllowed]).
  Future<(String, User)> joinAsGuest(String username, String password) async =>
      _session(await _account('POST', '/api/guest', {'username': username, 'password': password}));

  Future<(String, User)> verifySignUp(String email, String code) async =>
      _session(await _account('POST', '/api/signup/verify', {'email': email, 'code': code}));

  Future<void> forgotPassword(String email) =>
      _account('POST', '/api/password/forgot', {'email': email}, const Duration(seconds: 45));

  Future<(String, User)> resetPassword(String email, String code, String password, {String? factor}) async =>
      _session(await _account('POST', '/api/password/reset', {'email': email, 'code': code, 'password': password, 'factor': ?factor}));

  /// Set when the last sign-in brought back an account that was closed for deletion; read once by [AppState].
  bool deletionCancelled = false;

  (String, User) _session(Map<String, dynamic> json) {
    deletionCancelled = json['deletionCancelled'] == true;
    final token = json['token'];
    final user = json['user'];
    if (token is! String || token.isEmpty || user is! Map<String, dynamic> || user['id'] is! String || user['username'] is! String) {
      throw ApiException(0, 'Couldn’t verify your sign-in. Check the server address and try again.');
    }
    return (token, User.fromJson(user));
  }

  Future<(String, User)> signIn(String login, String password, {String? factor}) async {
    final json = await _account('POST', '/api/login', {'login': login, 'password': password, 'factor': ?factor});
    return _session(json);
  }

  Future<void> signOutEverywhere(String password) => _send('POST', '/api/logout-all', {'password': password});

  Future<void> signOut() => _send('POST', '/api/logout');

  /// Opens a short-lived seat in the current call without exposing the login token.
  Future<Uri> watchTogether(String id, {required bool dmCall}) async {
    final path = dmCall ? 'dms' : 'rooms';
    final result = await _send('POST', '/api/$path/$id/watch');
    return page('/watch').replace(fragment: result['ticket'] as String);
  }

  /// The privacy policy ('/privacy') or terms of use ('/terms') on the server's website.
  Uri page(String path) => Uri.parse(baseUrl.replaceAll(RegExp(r'/$'), '') + path);

  /// A one-time link (valid a few minutes) that downloads everything the server has about you as a file.
  Future<Uri> dataDownload() async => page((await _send('POST', '/api/me/export'))['url'] as String);

  /// Your most recently used emoji (newest first, up to 5), for the reactions bar.
  Future<List<String>> recentEmojis() async => [
    for (final e in (await _send('GET', '/api/me/emojis'))['emojis'] as List? ?? []) e as String,
  ];

  /// Why the app closed unexpectedly (see crash_reports.dart).
  Future<void> sendCrashReports(Map<String, dynamic> body) => _send('POST', '/api/crash-reports', body);
  /// A performance report (Settings → Performance), sent while recording and when it stops; [id] is made by the app,
  /// so each send replaces the one before. The server keeps it encrypted (see the server's app.mjs).
  Future<void> sendPerformanceReport(String id, String report, {required bool done, String version = ''}) async {
    final query = Uri(queryParameters: {
      'platform': platformName,
      if (version.isNotEmpty) 'version': version,
      if (done) 'done': '1',
    }).query;
    await _bytes(
      'PUT',
      '/api/performance-reports/$id?$query',
      body: utf8.encode(report),
      type: 'text/plain; charset=utf-8',
      timeout: const Duration(seconds: 60),
    );
  }

  /// Who you are, whether you're an admin, and what [myProfileAndSettings] gives, in one request (it also takes in
  /// your feature switches and [owner]).
  Future<(User, bool, (ProfileLook, Map<String, dynamic>))> meAndAdmin() async {
    final json = _noteMe(await _account('GET', '/api/me'));
    return (User.fromJson(json['user'] as Map<String, dynamic>), json['admin'] == true, _look(json));
  }

  /// Whether you're one of Destinova's owners (ADMIN_EMAILS on the server): only they change feature switches.
  bool owner = false;

  /// Takes in what GET /api/me says about you besides who you are: the owner flag and your feature switches.
  Map<String, dynamic> _noteMe(Map<String, dynamic> json) {
    owner = json['owner'] == true;
    Features.take(json['features']);
    return json;
  }

  /// Whether only friends can message you (and call you in a DM).
  /// Who can message you: 'open', 'requests' (people who aren't friends go to your message requests) or 'friends'.
  Future<String> dmMode() async => _dmMode(await _send('GET', '/api/me/privacy'));
  Future<String> setDmMode(String mode) async => _dmMode(await _send('PUT', '/api/me/privacy', {'dms': mode}));
  String _dmMode(Map<String, dynamic> json) =>
      json['dms'] as String? ?? (json['dmsFriendsOnly'] == true ? 'friends' : 'open');

  /// When the account is deleted for good (it's closed until then; signing in brings it back), and the address to
  /// write to after that. Servers from before the 7 days delete it at once (deleteAt null).
  Future<({DateTime? deleteAt, String? restoreEmail})> deleteAccount(String password, {String? factor}) async {
    final json = await _send('DELETE', '/api/me', {'password': password, 'factor': ?factor});
    final at = json['deleteAt'];
    return (deleteAt: at is int ? DateTime.fromMillisecondsSinceEpoch(at) : null, restoreEmail: json['restoreEmail'] as String?);
  }

  Future<bool> twoFactorEnabled() async => (await _send('GET', '/api/me/2fa'))['enabled'] == true;

  Future<({String secret, String recovery})> startTwoFactor(String password) async {
    final json = await _send('POST', '/api/me/2fa/start', {'password': password});
    return (secret: json['secret'] as String, recovery: json['recovery'] as String);
  }

  Future<void> confirmTwoFactor(String factor) => _send('POST', '/api/me/2fa/confirm', {'factor': factor});

  Future<void> disableTwoFactor(String password, String factor) =>
      _send('POST', '/api/me/2fa/disable', {'password': password, 'factor': factor});

  // Always revalidate with the server. On a match, skip JSON parsing and name
  // traversal too, unless another response has changed a name or font since.
  // [more] goes with the path, where the answer may still be the kept one.
  Future<T> _poll<T>(
    _Poll<T> cache,
    String path,
    FutureOr<T> Function(Map<String, dynamic>, String) parse, {
    bool Function(T)? reusable,
    String more = '',
  }) {
    final session = token, server = baseUrl;
    final turn = ++cache.turn;
    final last = cache.last;
    final previous = session != null && last?.server == server && last?.path == path ? last : null;
    return _request('GET', '$path$more', (response) async {
      final validated = response.statusCode == 304;
      final responseTag = response.headers['etag'];
      final sent = previous?.etag;
      if (validated && (sent == null || !_Poll.matches(sent, responseTag))) {
        if (turn == cache.turn) cache.clear();
        throw ApiException.unreachable();
      }
      final text = validated ? previous!.body : _text(response);
      final tag = validated ? sent : _Poll.validator(responseTag);
      // Some proxies send a full 200 even when the response is identical.
      final same = previous != null && previous.body == text;
      if (same && previous.names == namesTurn && previous.etag == tag) return previous.result;
      final json = _decode(text, response.statusCode);
      final names = namesTurn;
      // A newer name elsewhere only requires relearning names. In particular,
      // don't reopen an entire inbox just because someone's font changed.
      final result = same ? previous.result : await parse(json, text);
      _checkSession(session);
      if (baseUrl != server) throw ApiException.unreachable();
      if (session != null && turn == cache.turn) {
        final limit = cache.maxBytes;
        final keep = validated || (response.statusCode == 200 && (limit == null || response.bodyBytes.length <= limit));
        cache.last = keep && (reusable == null || reusable(result))
            ? (server: server, path: path, etag: tag, body: text, names: names, result: result)
            : null;
      }
      return result;
    }, etag: previous?.etag);
  }

  /// Your servers, and the answer as text (for the poll to tell whether anything changed).
  Future<(List<GroupSummary>, String)> groups() async {
    final (groups, raw) = await _poll(_sidebar, '/api/groups', (json, raw) =>
        ([for (final g in json['groups'] as List) GroupSummary.fromJson(g as Map<String, dynamic>)], raw));
    return (List.of(groups), raw);
  }
  Future<ComState> comPlayer(String groupId, String name) async =>
      ComState.fromJson(await _send('POST', '/api/groups/$groupId/com/player', {'name': name}));

  Future<Map<String, dynamic>> comAdmin(String groupId, Map<String, dynamic> action) =>
      _send('POST', '/api/groups/$groupId/com/admin', action);

  /// Reports an opponent. Gives the report's own channel (null from a server from before those).
  Future<String?> comReport(String groupId, String target, String game, String proof, String reason) async {
    final body = {'target': target, 'game': game, 'proof': proof, 'reason': reason};
    return (await _send('POST', '/api/groups/$groupId/com/reports', body))['chatId'] as String?;
  }

  /// Who a report's channel is about, and their game.
  Future<ComReport> comReportAbout(String groupId, String channelId) async =>
      ComReport.fromJson(await _send('GET', '/api/groups/$groupId/com/reports/$channelId'));

  Future<List<ComOpponent>> comOpponents(String groupId) async => [
    for (final o in (await _send('GET', '/api/groups/$groupId/com/opponents'))['opponents'] as List)
      ComOpponent.fromJson(o as Map<String, dynamic>),
  ];

  /// Your friends, with who is in a COM queue, party or match.
  Future<List<ComFriend>> comFriends(String groupId) async => [
    for (final f in (await _send('GET', '/api/groups/$groupId/com/friends'))['friends'] as List)
      ComFriend.fromJson(f as Map<String, dynamic>),
  ];

  Future<List<Map<String, dynamic>>> comTickets(String groupId, {int? close, int? before}) async {
    final result = await _send('POST', '/api/groups/$groupId/com/tickets', {'close': ?close, 'before': ?before});
    return (result['tickets'] as List).cast<Map<String, dynamic>>();
  }

  /// COM's staff: the games, queues and timeouts right now. With [action]: joins or leaves a match chat, or closes a game.
  Future<Map<String, dynamic>> comStaff(String groupId, [Map<String, dynamic>? action]) =>
      _send(action == null ? 'GET' : 'POST', '/api/groups/$groupId/com/staff', action);

  Future<Map<String, dynamic>> comStaffLog(String groupId, {String topic = 'all', String search = '', int? before}) =>
      _send('GET', Uri(path: '/api/groups/$groupId/com/staff/log', queryParameters: {
        'topic': topic,
        if (search.isNotEmpty) 'search': search,
        if (before != null) 'before': '$before',
      }).toString());

  /// The result of a finished game, for COM admins. Only its `matchId`: the game as it stands. With a result: what that
  /// changes for everyone in it, and with that answer's `version` as `confirm`, it's saved.
  Future<Map<String, dynamic>> comResult(String groupId, Map<String, dynamic> body) =>
      _send('POST', '/api/groups/$groupId/com/staff/result', body);

  Future<ComMemberStats> comProfile(String groupId, String id) async =>
      ComMemberStats.fromJson(await _send('GET', '/api/groups/$groupId/com/profiles/$id'));

  Future<ComMissions> comMissions(String groupId, [Map<String, dynamic>? action]) async =>
      ComMissions.fromJson(await _send(action == null ? 'GET' : 'POST', '/api/groups/$groupId/com/missions?v=3', action));

  /// Gives your player card its own style in COM; [same]: it follows your profile's card again. The card now set.
  Future<ComCard?> setComCard(String groupId, {String? style, bool? keepBannerEffect, bool same = false}) async =>
      ComCard.maybe(
        (await _send(
          'PUT',
          '/api/groups/$groupId/com/card',
          same ? {'same': true} : {'style': style, 'keepBannerEffect': ?keepBannerEffect},
        ))['comCard'],
      );

  /// Puts [banner] over your COM profile, or with null the one the app picks itself. The one now set.
  Future<String?> setComBanner(String groupId, String? banner) async =>
      (await _send('PUT', '/api/groups/$groupId/com/banner', {'banner': banner}))['comBanner'] as String?;

  Future<List<ComResult>> comHistory(String groupId) async {
    final json = await _send('GET', '/api/groups/$groupId/com/history');
    return [for (final row in json['history'] as List) ComResult.fromJson(row as Map<String, dynamic>)];
  }

  Future<List<ComStanding>> comLeaderboard(String groupId, int size, {bool self = false}) async {
    final json = await _send('GET', '/api/groups/$groupId/com/ranks/$size${self ? '?self=1' : ''}');
    return [for (final row in json['leaders'] as List) ComStanding.fromJson(row as Map<String, dynamic>)];
  }

  Future<ComState> matchmaking(String groupId, [Map<String, dynamic>? action]) async {
    final path = '/api/groups/$groupId/com';
    if (action != null) return ComState.fromJson(await _send('POST', path, action));
    // Keep only an idle lobby. Active rooms include private details, and
    // countdowns and offers must always use the latest server deadline.
    return _poll(
      _com, path, (json, _) => ComState.fromJson(json),
      reusable: (s) => s.match == null && s.offer == null && s.queued == null && s.cooldown == 0 &&
          s.result == null && s.roomNotice == null && s.invites.isEmpty,
    );
  }

  Future<Group> group(String id) async =>
      Group.fromJson((await _send('GET', '/api/groups/$id'))['group'] as Map<String, dynamic>);

  /// The group once it has changed since [mark] (the server holds the answer until then, up to 25 seconds), and the
  /// mark to wait on next. An empty mark answers at once.
  /// The server, its mark, and the server as the answer gave it (to tell whether anything changed since last time).
  Future<(Group, String, String)> groupWhenChanged(String id, String mark) async {
    if (mark.isEmpty) {
      final (page, turn) = (await _serverPage(id))!;
      return page.open(turn);
    }
    final path = '/api/groups/$id?mark=${Uri.encodeQueryComponent(mark)}';
    final json = await _send('GET', path, null, const Duration(seconds: 40));
    final group = json['group'] as Map<String, dynamic>;
    return (Group.fromJson(group), json['mark'] as String? ?? '', jsonEncode(group));
  }

  /// What [groupWhenChanged] gives without a mark, for the open server when something about it is known to have changed.
  /// In a big one only the members something changed for are fetched, and put into the server as it last came. For what
  /// nobody is told about all of it still has to be asked for now and then: see [wholeDue].
  Future<(Group, String, String)> groupUpdate(String id) async {
    final last = _bigServerOf(id);
    final some = last == null ? null : await _serverPage(id, last);
    return some?.$1.open(some.$2) ?? await groupWhenChanged(id, '');
  }

  /// Whether the server [id] has only come as what changed in it for a while.
  bool wholeDue(String id) {
    final last = _bigServerOf(id);
    return last != null && DateTime.now().difference(last.at).abs() >= wholeEvery;
  }

  @visibleForTesting
  static Duration wholeEvery = const Duration(seconds: 20);

  _BigServer? _bigServerOf(String id) {
    final last = _bigServer;
    return last != null && last.server == baseUrl && last.id == id ? last : null;
  }

  /// The server [id]: whole, or the one the app has ([have]) with what changed since, and how many times servers had
  /// been asked for when that was. Null when that isn't enough.
  Future<(_GroupPage, int)?> _serverPage(String id, [_BigServer? have]) async {
    final server = baseUrl;
    // `dots`: of a channel only whether anything is unread in it is shown. Counted, every message in one that has its
    // dot already would bring all of the server again.
    final path = '/api/groups/$id?dots=1&mark=';
    final before = _bigServerOf(id), since = <(int, String, String)>[], turn = ++_serverTurn;
    (Map<String, dynamic>, String, String)? some;
    if (have == null) {
      _expect(path, before);
      _meanwhile.add(since);
    }
    final _GroupPage? whole;
    try {
      whole = await _poll(_server, path, (json, body) {
        final group = json['group'] as Map<String, dynamic>, mark = json['mark'] as String? ?? '';
        if (have == null || group['changedMembers'] is! List) return _GroupPage(group, mark, body); // older servers too
        some = (group, mark, body);
        return null;
      }, more: have == null ? '' : '&have=${Uri.encodeQueryComponent(have.page.mark)}', reusable: (page) => page != null);
    } finally {
      _meanwhile.remove(since);
    }
    // Another answer may have come first since this was asked. The app never goes back to an older one.
    final last = _bigServerOf(id);
    if (some case (final group, final mark, final body)?) {
      // Put into that one, but not when it's from before the one this was asked with (that can come late too): what
      // changed in between would be missing.
      final from = last != null && (_order(last.page.mark, have!.page.mark) ?? -1) >= 0 ? last : have!;
      if (_isBefore(mark, turn, from.page.mark, from.turn)) return (from.page, from.turn);
      final page = from.page.changed(group, mark, body);
      if (page != null && last != null) {
        _bigServer = (server: server, id: id, page: page, at: from.at, names: from.names, turn: turn);
        for (final since in _meanwhile) {
          since.add((turn, mark, body));
        }
      }
      return page == null ? null : (page, turn);
    }
    if (last != null && _isBefore(whole!.mark, turn, last.page.mark, last.turn)) {
      if (!identical(last.at, before?.at)) return (last.page, last.turn); // all of it has come since
      // What changed while this was on its way is put into it. Otherwise what nobody is told about would never get
      // here from a server where something changes all the time.
      _GroupPage? page = whole;
      for (final (asked, mark, body) in since) {
        if (page == null || _isBefore(mark, asked, page.mark, turn)) continue;
        page = page.changed(_decode(body, 200)['group'] as Map<String, dynamic>, mark, body);
      }
      if (page?.mark != last.page.mark) return (last.page, last.turn);
      _bigServer = (server: server, id: id, page: page!, at: DateTime.now(), names: namesTurn, turn: last.turn);
      return (page, last.turn);
    }
    final names = switch (_server.last) {
      final answer? when identical(answer.result, whole) => answer.names,
      _ => -1, // not known: learned again
    };
    _bigServer = whole!.big ? (server: server, id: id, page: whole, at: DateTime.now(), names: names, turn: turn) : null;
    return (whole, turn);
  }

  /// Whether the server was at [mark] before it was at [other]. What only changed for you, like what's unread, doesn't
  /// change the mark, and a server that restarted in between starts them anew: then the one that was asked for last is
  /// the later one.
  static bool _isBefore(String mark, int turn, String other, int otherTurn) {
    final order = _order(mark, other) ?? 0;
    return order == 0 ? turn < otherTurn : order < 0;
  }

  /// Which of two marks of a server came first (less than 0: [mark]). Not known when it restarted in between.
  static int? _order(String mark, String other) {
    if (mark == other) return 0;
    final [a, b] = [mark.split('.'), other.split('.')];
    if (a.length != 2 || b.length != 2 || a.first != b.first) return null;
    return (int.tryParse(a.last) ?? 0).compareTo(int.tryParse(b.last) ?? 0);
  }

  // Before all of a big server is asked for at [path]: when what the app has of it was put together from changes, no
  // answer came with that text, but the tag it would come with is known (Express's: its length and the start of its
  // SHA-1). If nothing else changed, the server then says so in a few bytes.
  void _expect(String path, _BigServer? last) {
    if (last == null || identical(_server.last?.result, last.page)) return;
    final page = last.page, body = '{"group":${page.raw},"mark":${jsonEncode(page.mark)}}', bytes = utf8.encode(body);
    if (bytes.length > _server.maxBytes!) return;
    final tag = 'W/"${bytes.length.toRadixString(16)}-${base64.encode(sha1.convert(bytes).bytes).substring(0, 27)}"';
    _server.last = (server: last.server, path: path, etag: tag, body: body, names: last.names, result: page);
  }

  Future<Group> createGroup(String name) async =>
      Group.fromJson((await _send('POST', '/api/groups', {'name': name}))['group'] as Map<String, dynamic>);
  /// Makes a server from a Discord server template link. Gives it, and what was brought over (roles, channels, rooms
  /// and how many of each didn't fit, under 'skipped').
  Future<(Group, Map<String, dynamic>)> importDiscordServer(String link) async {
    final json = await _send('POST', '/api/groups/import-discord', {'link': link});
    return (Group.fromJson(json['group'] as Map<String, dynamic>), (json['imported'] as Map?)?.cast<String, dynamic>() ?? {});
  }

  /// Joins with an invite: the server, and the channel the invite opens in (null: the usual one).
  Future<(Group, String?)> joinGroup(String code) async {
    final json = await _send('POST', '/api/groups/join', {'code': code});
    return (Group.fromJson(json['group'] as Map<String, dynamic>), json['channelId'] as String?);
  }
  Future<void> renameGroup(String id, String name) => _send('PATCH', '/api/groups/$id', {'name': name});

  /// The server as a change of yours left it: from after whatever was asked for before that.
  Future<Group> _groupFrom(Future<Map<String, dynamic>> request) async {
    final turn = ++_serverTurn;
    return Group.fromJson((await request)['group'] as Map<String, dynamic>).._said = ('', turn);
  }

  Future<Group> createRole(
    String groupId,
    String name,
    int color, {
    bool auto = false,
    List<String> permissions = const [],
    int? color2,
    bool animated = false,
    bool hidden = false,
    bool plain = false,
    bool mentionable = true,
    bool noLinks = false,
    bool noEmbeds = false,
  }) => _groupFrom(
    _send('POST', '/api/groups/$groupId/roles', {
      'noLinks': noLinks,
      'noEmbeds': noEmbeds,
      'hidden': hidden,
      'plain': plain,
      'mentionable': mentionable,
      'name': name,
      'color': color,
      'auto': auto,
      'permissions': permissions,
      'knownPermissions': ServerPermission.known,
      'color2': color2,
      'animated': animated,
    }),
  );

  /// Changes a role. Its gradient is always sent: [color2] null makes it one colour.
  Future<Group> updateRole(
    String roleId, {
    String? name,
    int? color,
    bool? auto,
    List<String>? permissions,
    required int? color2,
    bool animated = false,
    bool? hidden,
    bool? plain,
    bool? mentionable,
    bool? noLinks,
    bool? noEmbeds,
  }) => _groupFrom(
    _send('PATCH', '/api/roles/$roleId', {
      'noLinks': ?noLinks,
      'noEmbeds': ?noEmbeds,
      'hidden': ?hidden,
      'plain': ?plain,
      'mentionable': ?mentionable,
      'name': ?name,
      'color': ?color,
      'auto': ?auto,
      'permissions': ?permissions,
      if (permissions != null) 'knownPermissions': ServerPermission.known,
      'color2': color2,
      'animated': animated,
    }),
  );

  /// Site admins: turns a server's platform roles (Windows, Android, iPhone, Browser) on or off.
  Future<Group> setPlatformRoles(String groupId, bool on) =>
      _groupFrom(_send('PUT', '/api/groups/$groupId/platform-roles', {'on': on}));

  /// A role's icon: an emoji, a picture (PNG, JPEG, WebP or GIF bytes), or none.
  Future<Group> setRoleEmoji(String roleId, String emoji) =>
      _groupFrom(_send('PUT', '/api/roles/$roleId/icon', {'emoji': emoji}));
  Future<Group> setRolePicture(String roleId, Uint8List bytes, String type) =>
      _groupFromBytes(_bytes('PUT', '/api/roles/$roleId/icon', body: bytes, type: type));

  Future<Group> removeRoleIcon(String roleId) => _groupFrom(_send('DELETE', '/api/roles/$roleId/icon'));
  Future<Uint8List?> roleIcon(String roleId) => _bytes('GET', '/api/roles/$roleId/icon');

  Future<Group> _groupFromBytes(Future<Uint8List?> body) =>
      _groupFrom(body.then((bytes) => jsonDecode(utf8.decode(bytes!)) as Map<String, dynamic>));
  Future<Group> addEmoji(String groupId, String name, Uint8List bytes, String type) => _groupFromBytes(
    _bytes('POST', '/api/groups/$groupId/emojis?name=${Uri.encodeQueryComponent(name)}', body: bytes, type: type),
  );
  Future<Group> renameEmoji(String emojiId, String name) =>
      _groupFrom(_send('PATCH', '/api/emojis/$emojiId', {'name': name}));
  Future<Group> deleteEmoji(String emojiId) => _groupFrom(_send('DELETE', '/api/emojis/$emojiId'));
  Future<Uint8List?> emojiImage(String emojiId) => _bytes('GET', '/api/emojis/$emojiId');

  /// Your own emojis, and those of the servers you're in.
  Future<MyEmojis> myEmojis() async => MyEmojis.fromJson(await _send('GET', '/api/me/custom-emojis'));

  /// Makes a GIPHY GIF (its link, from the picker) an emoji of yours; it stays animated.
  Future<MyEmojis> addMyGifEmoji(String url, String name) async =>
      MyEmojis.fromJson(await _send('POST', '/api/me/custom-emojis/gif', {'url': url, 'name': name}));

  /// Makes a GIPHY GIF (its link, from the picker) one of a server's emojis (needs Manage server).
  Future<Group> addGroupGifEmoji(String groupId, String url, String name) =>
      _groupFrom(_send('POST', '/api/me/custom-emojis/gif', {'url': url, 'name': name, 'groupId': groupId}));

  /// Puts up an emoji of your own (PNG, JPEG or WebP up to 1 MB, GIF up to 3 MB).
  Future<MyEmojis> addMyEmoji(String name, Uint8List bytes, String type) async => MyEmojis.fromJson(
    jsonDecode(
          utf8.decode(
            (await _bytes('POST', '/api/me/custom-emojis?name=${Uri.encodeQueryComponent(name)}', body: bytes, type: type))!,
          ),
        )
        as Map<String, dynamic>,
  );

  /// Saves a copy of [emoji] (a server's or someone's) to yours; gives your emojis and the saved one.
  Future<(MyEmojis, CustomEmoji)> saveEmoji(CustomEmoji emoji) async {
    final json = await _send('POST', '/api/me/custom-emojis/save', {'id': emoji.id});
    return (MyEmojis.fromJson(json), CustomEmoji.fromJson(json['saved'] as Map<String, dynamic>));
  }

  Future<MyEmojis> renameMyEmoji(String emojiId, String name) async =>
      MyEmojis.fromJson(await _send('PATCH', '/api/me/custom-emojis/$emojiId', {'name': name}));
  Future<MyEmojis> deleteMyEmoji(String emojiId) async =>
      MyEmojis.fromJson(await _send('DELETE', '/api/me/custom-emojis/$emojiId'));

  /// Puts up a soundboard sound (an MP3, OGG, WAV or M4A file's bytes, up to 5 seconds and 1 MB).
  Future<Group> addSound(String groupId, String name, String emoji, Uint8List bytes) => _groupFromBytes(
    _bytes(
      'POST',
      '/api/groups/$groupId/sounds?name=${Uri.encodeQueryComponent(name)}&emoji=${Uri.encodeQueryComponent(emoji)}',
      body: bytes,
      type: 'application/octet-stream',
    ),
  );
  Future<Group> updateSound(String soundId, {String? name, String? emoji}) =>
      _groupFrom(_send('PATCH', '/api/sounds/$soundId', {'name': ?name, 'emoji': ?emoji}));
  Future<Group> deleteSound(String soundId) => _groupFrom(_send('DELETE', '/api/sounds/$soundId'));

  /// The full address of a soundboard sound's file.
  String soundUrl(SoundboardSound sound) => baseUrl.replaceAll(RegExp(r'/$'), '') + sound.path;

  /// Plays a soundboard sound for everyone in the voice room; answers with the room's sounds, which carry the play.
  Future<RoomSounds> playSound(String roomId, String soundId) async =>
      RoomSounds.fromJson(await _send('POST', '/api/rooms/$roomId/soundboard', {'soundId': soundId}), baseUrl);
  Future<Group> setGroupIcon(String groupId, Uint8List bytes, String type) =>
      _groupFromBytes(_bytes('PUT', '/api/groups/$groupId/icon', body: bytes, type: type));
  Future<Group> removeGroupIcon(String groupId) => _groupFrom(_send('DELETE', '/api/groups/$groupId/icon'));
  Future<Uint8List?> groupIcon(String groupId) => _bytes('GET', '/api/groups/$groupId/icon');
  Future<Group> setGroupBanner(String groupId, Uint8List bytes, String type) => _groupFromBytes(
    _bytes('PUT', '/api/groups/$groupId/banner', body: bytes, type: type, timeout: const Duration(seconds: 90)),
  );
  Future<Group> removeGroupBanner(String groupId) => _groupFrom(_send('DELETE', '/api/groups/$groupId/banner'));
  Future<Uint8List?> groupBanner(String groupId, String version) =>
      _bytes('GET', '/api/groups/$groupId/banner?v=$version');
  Future<(Uint8List?, bool)> groupBannerPreview(String groupId, String version, int width) =>
      _sized('/api/groups/$groupId/banner?v=$version&w=$width', width);
  Future<Group> deleteRole(String roleId) => _groupFrom(_send('DELETE', '/api/roles/$roleId'));
  /// Sets [userId]'s nickname in a server (your own, or someone's below you with Manage nicknames); empty clears it.
  Future<Group> setNickname(String groupId, String userId, String nickname) =>
      _groupFrom(_send('PUT', '/api/groups/$groupId/members/$userId/nickname', {'nickname': nickname.trim()}));

  Future<Group> setMemberRoles(String groupId, String userId, List<String> roleIds) =>
      _groupFrom(_send('PUT', '/api/groups/$groupId/members/$userId/roles', {'roleIds': roleIds}));

  /// From a role's settings: gives it to [add], takes it from [remove], or with [everyone] gives it to everyone in the
  /// server below you (and you).
  Future<Group> setRoleMembers(String roleId, {List<String> add = const [], List<String> remove = const [], bool everyone = false}) =>
      _groupFrom(_send('PUT', '/api/roles/$roleId/members', everyone ? {'everyone': true} : {'add': add, 'remove': remove}));

  /// Puts the roles in this order, highest first.
  Future<Group> orderRoles(String groupId, List<String> roleIds) =>
      _groupFrom(_send('PUT', '/api/groups/$groupId/roles/order', {'roleIds': roleIds}));

  /// Changes the server's onboarding (all of it).
  Future<Group> saveOnboarding(String groupId, Onboarding onboarding) =>
      _groupFrom(_send('PUT', '/api/groups/$groupId/onboarding', onboarding.toJson()));

  /// Goes through the server's onboarding: rules accepted and the answers picked (question id → answer ids).
  Future<Group> finishOnboarding(String groupId, Map<String, List<String>> answers) =>
      _groupFrom(_send('POST', '/api/groups/$groupId/onboarding', {'rulesAccepted': true, 'answers': answers}));

  /// Changes the join and leave messages. Pass a channel id of '' to turn one off.
  Future<Group> saveServerSettings(String groupId, Map<String, Object?> changes) =>
      _groupFrom(_send('PATCH', '/api/groups/$groupId/settings', changes));

  /// The server's leaderboard (levels), and where you are on it.
  Future<Leaderboard> leaderboard(String groupId) async =>
      Leaderboard.fromJson((await _send('GET', '/api/groups/$groupId/levels'))['levels'] as Map<String, dynamic>);

  /// Starts everyone's levels in the server again from nothing.
  Future<Group> resetLevels(String groupId) => _groupFrom(_send('DELETE', '/api/groups/$groupId/levels'));
  Future<void> deleteGroup(String id) => _send('DELETE', '/api/groups/$id');
  Future<void> leaveGroup(String id) => _send('POST', '/api/groups/$id/leave');

  /// What an invite link leads to (the server's name, how many are in it, whether you're in it already).
  Future<InviteInfo> inviteInfo(String code) async => InviteInfo.fromJson(
    (await _send('GET', '/api/invites/${Uri.encodeComponent(code)}'))['invite'] as Map<String, dynamic>,
  );

  /// Your "add me as a friend" link's code; [fresh] makes a new one (the old link stops working).
  Future<String> friendLinkCode({bool fresh = false}) async =>
      (await _send(fresh ? 'POST' : 'GET', '/api/me/friend-link'))['code'] as String;

  /// Whose friend link this is, and where you two stand: null, 'friends', 'incoming', 'outgoing' or 'you'.
  Future<(User, String?)> friendLinkInfo(String code) async {
    final json = await _send('GET', '/api/friend-links/${Uri.encodeComponent(code)}');
    return (User.fromJson(json['user'] as Map<String, dynamic>), json['friend'] as String?);
  }

  /// Sends a friend request through someone's friend link; returns the updated lists and what happened.
  Future<(Friends, String)> addByFriendLink(String code) async {
    final json = await _send('POST', '/api/friend-links/${Uri.encodeComponent(code)}');
    return (Friends.fromJson(json), json['message'] as String? ?? 'Friend request sent.');
  }

  Future<String> newInviteCode(String id) async =>
      (await _send('POST', '/api/groups/$id/invite'))['inviteCode'] as String;

  Future<String> requestInviteCode(String id, String code) async =>
      (await _send('POST', '/api/groups/$id/invite-request', {'code': code}))['pendingInvite'] as String;

  Future<List<Map<String, dynamic>>> inviteRequests() async => [
    for (final r in (await _send('GET', '/api/admin/invite-requests'))['requests'] as List)
      r as Map<String, dynamic>,
  ];

  Future<void> reviewInvite(String id, {required bool approve}) =>
      _send('POST', '/api/admin/invite-requests/$id', {'approve': approve});

  /// Site admins can set the custom code directly. The random code stays valid.
  Future<String> customInviteCode(String id, String code) async =>
      (await _send('POST', '/api/groups/$id/invite', {'code': code}))['inviteCode'] as String;
  Future<void> removeMember(String groupId, String userId, {bool ban = false}) =>
      _send('DELETE', '/api/groups/$groupId/members/$userId${ban ? '?ban=1' : ''}');

  /// A server's dashboard over [range] ('24h', '7d', '30d', '90d' or '365d'), in this device's days and hours.
  Future<Map<String, dynamic>> serverDashboard(String groupId, String range) async =>
      (await _send(
            'GET',
            '/api/groups/$groupId/dashboard?range=${Uri.encodeQueryComponent(range)}'
                '&tz=${DateTime.now().timeZoneOffset.inMinutes}',
          ))['dashboard']
          as Map<String, dynamic>;

  /// A server's member log, newest first ([filter]: 'all', 'joins', 'leaves' or 'moderation'); [before]: the last
  /// page's `next`, for older ones.
  Future<Map<String, dynamic>> serverMemberLog(String groupId, {String filter = 'all', int? before, String search = ''}) =>
      _send(
        'GET',
        '/api/groups/$groupId/dashboard/log?filter=${Uri.encodeQueryComponent(filter)}'
            '${before != null ? '&before=$before' : ''}'
            '${search.isNotEmpty ? '&search=${Uri.encodeQueryComponent(search)}' : ''}',
      );

  /// Who's banned from a server.
  Future<List<User>> bans(String groupId) async => [
    for (final u in (await _send('GET', '/api/groups/$groupId/bans'))['bans'] as List)
      User.fromJson(u as Map<String, dynamic>),
  ];
  Future<List<User>> unban(String groupId, String userId) async => [
    for (final u in (await _send('DELETE', '/api/groups/$groupId/bans/$userId'))['bans'] as List)
      User.fromJson(u as Map<String, dynamic>),
  ];

  /// Mutes someone in a server for [minutes] (/mute): gives when it ends.
  /// [channelId]: where /mute was typed; the server tells them there that they're muted.
  Future<DateTime> muteMember(String groupId, String userId, int minutes, {String? channelId}) async {
    final json = await _send('POST', '/api/groups/$groupId/members/$userId/mute', {
      'minutes': minutes,
      'channelId': ?channelId,
    });
    return DateTime.fromMillisecondsSinceEpoch((json['mutedUntil'] as num).toInt());
  }

  Future<void> unmuteMember(String groupId, String userId) =>
      _send('DELETE', '/api/groups/$groupId/members/$userId/mute');

  /// Deletes the newest [count] messages in a server's channel for everyone (/clear): gives how many went.
  Future<int> clearMessages(String channelId, int count) async =>
      ((await _send('POST', '/api/channels/$channelId/clear', {'count': count}))['deleted'] as num?)?.toInt() ?? 0;

  /// Takes someone out of the server's voice rooms.
  Future<void> disconnectMember(String groupId, String userId) =>
      _send('POST', '/api/groups/$groupId/members/$userId/disconnect');

  /// Moves someone who is in one of the server's voice rooms to another (Move members).
  Future<void> moveMember(String groupId, String userId, String roomId) =>
      _send('POST', '/api/groups/$groupId/members/$userId/move', {'roomId': roomId});

  Future<void> addRoom(String groupId, String name, {String? categoryId}) =>
      _send('POST', '/api/groups/$groupId/rooms', {'name': name, 'categoryId': ?categoryId});
  Future<void> renameRoom(String roomId, String name) => _send('PATCH', '/api/rooms/$roomId', {'name': name});

  /// How many people can be in a voice room at once (0: no limit).
  Future<void> setRoomLimit(String roomId, int limit) => _send('PATCH', '/api/rooms/$roomId', {'userLimit': limit});
  Future<void> deleteRoom(String roomId) => _send('DELETE', '/api/rooms/$roomId');

  /// Who can see and join a voice room: role ids, or null for everyone.
  Future<void> setRoomAccess(String roomId, List<String>? viewRoles, List<String>? joinRoles) =>
      _send('PATCH', '/api/rooms/$roomId', {'viewRoles': viewRoles, 'joinRoles': joinRoles});
  Future<VoicePass> voicePass(String roomId) async {
    final json = await _send('POST', '/api/rooms/$roomId/token', {'device': device});
    return VoicePass(
      json['url'] as String,
      json['token'] as String,
      json['room'] as String,
      joinState: json['joinState'] == true,
      muted: json['muted'] == true,
    );
  }

  /// Takes you out of any voice room you're still shown in from this device.
  Future<void> leaveVoice() => _send('POST', '/api/voice/leave', {'device': device});

  /// "Connect your phone to your PC" (phone_link.dart): says this device is here ([kind] 'pc' or 'phone', [name]),
  /// sends [send] ({to: device, message}) to your other devices, and gets back your other devices that are here and
  /// the messages sent to this one.
  Future<Map<String, dynamic>> phoneLink(String kind, String name, {List<Map<String, Object?>> send = const []}) =>
      _send('POST', '/api/phone-link', {'device': device, 'kind': kind, 'name': name, if (send.isNotEmpty) 'send': send});
  Future<void> phoneLinkLeft() => _send('POST', '/api/phone-link/left', {'device': device});

  /// The pass for a DM's or group chat's call.
  Future<VoicePass> callPass(String chatId) async {
    final json = await _send('POST', '/api/dms/$chatId/call/token', {'device': device});
    return VoicePass(json['url'] as String, json['token'] as String, json['room'] as String);
  }

  /// You're in a DM's call: rings the others if you started it.
  Future<void> joinedCall(String chatId) => _send('POST', '/api/dms/$chatId/call/joined');
  Future<void> declineCall(String chatId) => _send('POST', '/api/dms/$chatId/call/decline');

  /// Calls ringing for you, once they've changed since [mark] (the server holds the answer until then, up to 25
  /// seconds), and the mark to wait on next.
  Future<(List<IncomingCall>, String)> incomingCalls(String mark) async {
    final json = await _send(
      'GET',
      '/api/calls?mark=${Uri.encodeQueryComponent(mark)}',
      null,
      const Duration(seconds: 40),
    );
    lastPings = json['pings'] as String?;
    lastCalls = jsonEncode(json['calls']);
    lastFriends = json['friends'] as String?;
    lastSettings = json['settings'] as String?;
    final move = json['move'];
    lastMove = move is Map<String, dynamic> ? VoiceMove.fromJson(move) : null;
    return (
      [for (final c in json['calls'] as List) IncomingCall.fromJson(c as Map<String, dynamic>)],
      json['mark'] as String? ?? '',
    );
  }

  /// From the last [incomingCalls]: the calls as the server gave them (to tell whether they changed).
  String? lastCalls;

  /// From the last [incomingCalls]: changes each time your friends or friend requests change (null from a server too
  /// old to say).
  String? lastFriends;

  /// From the last [incomingCalls]: changes each time someone pings you in a server.
  String? lastPings;

  /// From the last [incomingCalls]: changes each time one of your devices saves your settings (null from a server
  /// too old to say).
  String? lastSettings;

  /// From the last [incomingCalls]: a moderator moved you to another voice room (in the last minute).
  VoiceMove? lastMove;

  /// Tells the server you're now in a room's voice, so the others see you at once.
  Future<void> joinedVoice(String roomId, {({bool micOff, bool deafened})? initial}) =>
      _send('POST', '/api/rooms/$roomId/joined', initial == null ? null : {
        'micOff': initial.micOff,
        'deafened': initial.deafened,
      });

  // `async` on these: without it the caller gets the request's own future, which holds the answer, and an error handler
  // that gives nothing back (as in state.dart) then fails itself instead of letting a lost request pass.
  /// This device closed a room or call, including an interrupted join.
  /// Remove it from that room only and update the people who can see it.
  Future<void> droppedVoice(String id, {required bool call}) async =>
      await _send('POST', call ? '/api/dms/$id/call/left' : '/api/rooms/$id/left', {'device': device});

  /// "Stay" in the "Still there?" popup: the server's own time alone in [roomId] starts again too (server/alone.mjs).
  Future<void> stayInVoice(String roomId) async => await _send('POST', '/api/rooms/$roomId/stay');

  /// Whether your microphone is off or you're deafened in a room's voice, for the people who aren't in it.
  Future<void> voiceState(String roomId, {required bool micOff, required bool deafened}) async =>
      await _send('POST', '/api/rooms/$roomId/state', {'micOff': micOff, 'deafened': deafened});

  // ---------- Soundboard plays in voice rooms (see room_sounds.dart) ----------

  /// The sounds played in the room lately. With [mark], the server holds the answer until someone plays one (up to
  /// 25 seconds); closing [client] stops the wait. (The server still answers at .../music, where rooms once had music.)
  Future<RoomSounds> roomSounds(String roomId, {String mark = '', http.Client? client}) async => RoomSounds.fromJson(
    await _send(
      'GET',
      '/api/rooms/$roomId/music?mark=${Uri.encodeQueryComponent(mark)}',
      null,
      const Duration(seconds: 40),
      client,
    ),
    baseUrl,
  );

  Future<void> addToGroup(String groupId, String userId) =>
      _send('POST', '/api/groups/$groupId/members', {'userId': userId});

  /// Your friends and requests, and the answer as text (as for [groups]).
  Future<(Friends, String)> friends() async {
    final (friends, raw) = await _poll(_friends, '/api/friends', (json, raw) => (Friends.fromJson(json), raw));
    return (Friends(List.of(friends.friends), List.of(friends.incoming), List.of(friends.outgoing)), raw);
  }

  /// Sends a friend request; returns the updated lists and what happened, to show the user.
  Future<(Friends, String)> addFriend(String username) async {
    final json = await _send('POST', '/api/friends', {'username': username});
    return (Friends.fromJson(json), json['message'] as String? ?? 'Friend request sent.');
  }

  Future<Friends> acceptFriend(String userId) async =>
      Friends.fromJson(await _send('POST', '/api/friends/$userId/accept'));

  /// Unfriends, declines their request, or cancels yours.
  Future<Friends> removeFriend(String userId) async => Friends.fromJson(await _send('DELETE', '/api/friends/$userId'));

  Future<List<User>> blocked() async => [
    for (final u in (await _send('GET', '/api/blocks'))['blocked'] as List) User.fromJson(u as Map<String, dynamic>),
  ];
  Future<void> block(String userId) => _send('POST', '/api/blocks/$userId');
  Future<void> unblock(String userId) => _send('DELETE', '/api/blocks/$userId');

  /// People you restricted: they can still message you, but their DMs go to Restricted, without a notification, and
  /// they can't see when you're online, typing or have read their messages.
  Future<List<User>> restricted() async => [
    for (final u in (await _send('GET', '/api/restricts'))['restricted'] as List? ?? [])
      User.fromJson(u as Map<String, dynamic>),
  ];
  Future<void> restrict(String userId) => _send('POST', '/api/restricts/$userId');
  Future<void> unrestrict(String userId) => _send('DELETE', '/api/restricts/$userId');

  /// Reports someone's message: (the report's id, whether its picture should follow with [reportPicture], as the server
  /// can't see an encrypted one, and whether it was hidden for everyone at once, as for a child at risk). [category]: why, one of [reportReasons]; [details]: the reporter's own words.
  /// [content]: what an encrypted message said, as this app shows it.
  Future<(String, bool, bool)> reportMessage(
    String messageId, {
    required String category,
    String details = '',
    String? content,
  }) async {
    final report =
        (await _send('POST', '/api/reports', {
              'messageId': messageId,
              'category': category,
              'details': details,
              'content': ?content,
            }))['report']
            as Map<String, dynamic>;
    return (report['id'] as String, report['picture'] == true, report['hidden'] == true);
  }

  /// Reports a person; returns the report's id (for [reportScreenshot]).
  Future<String> report(String userId, {required String category, String details = '', String? groupId}) async =>
      ((await _send('POST', '/api/reports', {
                'userId': userId,
                'category': category,
                'details': details,
                'groupId': ?groupId,
              }))['report']
              as Map<String, dynamic>)['id']
          as String;

  /// A screenshot the reporter adds to their report.
  Future<void> reportScreenshot(String reportId, Uint8List bytes) =>
      _bytes('POST', '/api/reports/$reportId/screenshots', body: bytes, type: 'application/octet-stream');

  Future<void> reportPicture(String reportId, Uint8List bytes) async =>
      await _bytes('POST', '/api/reports/$reportId/picture', body: bytes, type: 'application/octet-stream');

  /// Your reports, and your pictures and videos the check removed from servers (with your appeals).
  Future<(List<MyReport>, List<RemovedPicture>)> myReportsAndRemoved() async {
    final json = await _send('GET', '/api/me/reports');
    return (
      [for (final r in json['reports'] as List) MyReport.fromJson(r as Map<String, dynamic>)],
      [for (final r in json['removed'] as List? ?? const []) RemovedPicture.fromJson(r as Map<String, dynamic>)],
    );
  }

  /// Appeals against the picture check removing your picture or video ([reason]: your words, may be empty).
  Future<void> appeal(String id, String reason) => _send('POST', '/api/appeals/$id', {'reason': reason});

  /// Whether you're one of Destinova's admins (who see the moderation queue).
  Future<bool> isAdmin() async => _noteMe(await _account('GET', '/api/me'))['admin'] == true;

  /// The admins' moderation queue: open reports, or with [all] the handled ones too.
  Future<List<Map<String, dynamic>>> moderationQueue({bool all = false}) async => [
    for (final r in (await _send('GET', '/api/admin/reports${all ? '?all=1' : ''}'))['reports'] as List)
      r as Map<String, dynamic>,
  ];

  /// For admins: the app review account's name and its newest sign-ins (`at`, `platform`), newest first.
  Future<Map<String, dynamic>> reviewLogins() => _send('GET', '/api/admin/review-logins');

  /// For admins: how many people signed up, are online, active and in voice (see the server's /api/admin/stats).
  Future<Map<String, dynamic>> adminStats() => _send('GET', '/api/admin/stats');

  /// For the owners only: what the shop earned (see the server's earnings.mjs).
  Future<Map<String, dynamic>> adminEarnings() => _send('GET', '/api/admin/earnings');
  /// The growth charts for [range] ('24h', '7d', '30d', '90d' or '365d').
  Future<Map<String, dynamic>> adminStatsHistory(String range) =>
      _send('GET', '/api/admin/stats/history?range=${Uri.encodeQueryComponent(range)}');
  Future<List<Map<String, dynamic>>> adminCrashReports() async => [
    for (final r in (await _send('GET', '/api/admin/crash-reports'))['reports'] as List) r as Map<String, dynamic>,
  ];
  Future<Uint8List?> reportedPicture(String reportId) => _bytes('GET', '/api/admin/reports/$reportId/picture');

  /// For admins: the [n]th screenshot the reporter added (from 0).
  Future<Uint8List?> reportScreenshotFor(String reportId, int n) =>
      _bytes('GET', '/api/admin/reports/$reportId/screenshots/$n');

  /// For admins: a reported person's log (account, reports about them, servers, recent messages there).
  Future<Map<String, dynamic>> personLog(String userId) => _send('GET', '/api/admin/users/$userId/log');

  /// For admins: the [n]th picture or video kept with a child-safety report (from 0).
  Future<Uint8List?> reportMedia(String reportId, int n) => _bytes('GET', '/api/admin/reports/$reportId/media/$n');

  /// An admin's decision. [suspendDays]: 0 no, -1 for good. [note]: why, told to the person suspended. [police]: a
  /// child-safety report passed to Child Focus or the police (the account is banned for good). [removePicture]: take the
  /// reported picture off their profile (when it's their profile picture) and block it from being put up again.
  Future<void> resolveReport(
    String reportId, {
    bool removeMessage = false,
    bool removePicture = false,
    bool keepPicture = false,
    int suspendDays = 0,
    String note = '',
    bool police = false,
    bool allow = false,
  }) => _send('POST', '/api/admin/reports/$reportId/resolve', {
    'removeMessage': removeMessage,
    if (removePicture) 'removePicture': true,
    if (keepPicture) 'keepPicture': true,
    'suspendDays': suspendDays,
    'note': note,
    if (police) 'police': true,
    if (allow) 'allow': true,
  });
  Future<void> revertReport(String reportId, num resolvedAt) =>
      _send('POST', '/api/admin/reports/$reportId/revert', {'resolvedAt': resolvedAt});

  Future<void> unsuspend(String userId) => _send('POST', '/api/admin/users/$userId/unsuspend');

  /// Destinova's admins: `owners` (names), `admins` ({id, username}) and `canManage` (you're an owner, who adds and
  /// removes admins).
  Future<Map<String, dynamic>> siteAdmins() => _send('GET', '/api/admin/admins');

  /// Feature switches (see features.dart): every switch with its state ('off', 'testers', 'everyone') and people, and
  /// `canManage` (only the owners change them). Any admin can look.
  Future<Map<String, dynamic>> featureSwitches() => _send('GET', '/api/admin/features');
  Future<Map<String, dynamic>> setFeatureState(String key, String state) =>
      _send('PUT', '/api/admin/features/${Uri.encodeComponent(key)}', {'state': state});
  Future<Map<String, dynamic>> stopNewTesters(bool stop) => _send('PUT', '/api/admin/features/stop-new-testers', {
    'state': stop ? 'everyone' : 'off',
    if (stop) 'released': '0.1.41',
  });
  Future<Map<String, dynamic>> addFeaturePerson(String key, String name) =>
      _send('POST', '/api/admin/features/${Uri.encodeComponent(key)}/people', {'name': name});
  Future<Map<String, dynamic>> removeFeaturePerson(String key, String userId) =>
      _send('DELETE', '/api/admin/features/${Uri.encodeComponent(key)}/people/${Uri.encodeComponent(userId)}');
  /// Held releases (see server/releases.mjs): each platform's newest live build and notes, `held` until an owner
  /// greenlights them, its `people`, and `canManage` (only the owners greenlight). Any admin can look.
  Future<Map<String, dynamic>> releases() => _send('GET', '/api/admin/releases');

  /// Releases [platform]'s held build and notes to everyone; [build] and [notesId] are what the owner saw.
  Future<Map<String, dynamic>> greenlightRelease(String platform, {int? build, String? notesId}) => _send(
    'POST',
    '/api/admin/releases/${Uri.encodeComponent(platform)}/greenlight',
    {'build': build, 'notesId': notesId},
  );
  Future<Map<String, dynamic>> addReleasePerson(String platform, String name) =>
      _send('POST', '/api/admin/releases/${Uri.encodeComponent(platform)}/people', {'name': name});
  Future<Map<String, dynamic>> removeReleasePerson(String platform, String userId) => _send(
    'DELETE',
    '/api/admin/releases/${Uri.encodeComponent(platform)}/people/${Uri.encodeComponent(userId)}',
  );
  /// The switches on for you now (also in GET /api/me); taken in at once.
  Future<void> refreshFeatures() async => Features.take((await _send('GET', '/api/features'))['features']);
  Future<Map<String, dynamic>> addSiteAdmin(String name) => _send('POST', '/api/admin/admins', {'name': name});
  Future<Map<String, dynamic>> removeSiteAdmin(String userId) => _send('DELETE', '/api/admin/admins/$userId');
  Future<Map<String, dynamic>> addTester(String name) => _send('POST', '/api/admin/testers', {'name': name});
  Future<Map<String, dynamic>> removeTester(String userId) => _send('DELETE', '/api/admin/testers/$userId');
  /// Admins: memberships given without payment ({days: the lengths to pick, members: [{id, username, until}]}).
  Future<Map<String, dynamic>> givenMemberships() => _send('GET', '/api/admin/memberships');
  Future<Map<String, dynamic>> giveMembership(String name, int days) =>
      _send('POST', '/api/admin/memberships', {'name': name, 'days': days});
  Future<Map<String, dynamic>> endMembership(String userId) => _send('DELETE', '/api/admin/memberships/$userId');
  /// The owner's card catalog (server/card-catalog.mjs; Settings → Admin → Cards): every style with its status
  /// ('hidden', 'free', 'paid', 'seasonal', 'off'), price, shop window and bundles, and every bundle. Owners only.
  Future<Map<String, dynamic>> cardCatalog() => _send('GET', '/api/admin/cards');

  /// Tells the server which card styles this app has (see cardRegistry); gives the catalog.
  Future<Map<String, dynamic>> registerCards(Map<String, dynamic> registry) =>
      _send('PUT', '/api/admin/cards/registry', registry);
  Future<Map<String, dynamic>> setCard(String id, Map<String, dynamic> change) =>
      _send('PUT', '/api/admin/cards/styles/${Uri.encodeComponent(id)}', change);
  Future<Map<String, dynamic>> addCardBundle(Map<String, dynamic> bundle) =>
      _send('POST', '/api/admin/cards/bundles', bundle);
  Future<Map<String, dynamic>> setCardBundle(String id, Map<String, dynamic> change) =>
      _send('PUT', '/api/admin/cards/bundles/${Uri.encodeComponent(id)}', change);
  Future<Map<String, dynamic>> removeCardBundle(String id) =>
      _send('DELETE', '/api/admin/cards/bundles/${Uri.encodeComponent(id)}');

  /// Admins: whether the shop is launched for everyone ({on, at, by, env: SHOP_EVERYONE=1 is set, enabled: the shop is
  /// on on this server, offAt, testers: accounts that keep their styles, styles: how many they keep}).
  Future<Map<String, dynamic>> shopLaunch() => _send('GET', '/api/admin/shop-launch');
  Future<Map<String, dynamic>> setShopLaunch(bool on) => _send('PUT', '/api/admin/shop-launch', {'on': on});
  Future<Map<String, dynamic>> addDeveloper(String name) => _send('POST', '/api/admin/developers', {'name': name});
  Future<Map<String, dynamic>> removeDeveloper(String userId) => _send('DELETE', '/api/admin/developers/$userId');
  Future<Map<String, dynamic>> addSupporter(String name) => _send('POST', '/api/admin/supporters', {'name': name});
  Future<Map<String, dynamic>> removeSupporter(String userId) => _send('DELETE', '/api/admin/supporters/$userId');

  // ---------- Text channels ----------
  Future<void> addChannel(String groupId, String name, {String kind = 'text', String? categoryId}) => _send(
    'POST',
    '/api/groups/$groupId/channels',
    {'name': name, if (kind != 'text') 'kind': kind, 'categoryId': ?categoryId},
  );
  Future<void> renameChannel(String channelId, String name) =>
      _send('PATCH', '/api/channels/$channelId', {'name': name});
  Future<void> deleteChannel(String channelId) => _send('DELETE', '/api/channels/$channelId');

  // ---------- Tickets channels (bug reports, feature requests, questions) ----------
  Future<TicketList> tickets(String channelId) async =>
      TicketList.fromJson(await _send('GET', '/api/channels/$channelId/tickets'));
  Future<Ticket> openTicket(
    String channelId, {
    required String kind,
    required String title,
    required String body,
    String? appVersion,
    String? platform,
    List<String> pictureIds = const [],
    List<String> videoIds = const [],
  }) async => Ticket.fromJson(
    (await _send('POST', '/api/channels/$channelId/tickets', {
          'kind': kind,
          'title': title,
          'body': body,
          'appVersion': ?appVersion,
          'platform': ?platform,
          if (pictureIds.isNotEmpty) 'pictureIds': pictureIds,
          if (videoIds.isNotEmpty) 'videoIds': videoIds,
        }))['ticket']
        as Map<String, dynamic>,
  );
  /// How a tickets channel works (whoever can manage channels). Only what's given changes.
  Future<TicketSettings> setTicketSettings(
    String channelId, {
    List<TicketType>? types,
    bool? private,
    bool? votes,
    bool? appInfo,
    String? intro,
    List<String>? helperRoles,
  }) async => TicketSettings.fromJson(
    (await _send('PUT', '/api/channels/$channelId/ticket-settings', {
          if (types != null) 'types': [for (final t in types) t.toJson()],
          'private': ?private,
          'votes': ?votes,
          'appInfo': ?appInfo,
          'intro': ?intro,
          'helperRoles': ?helperRoles,
        }))['settings']
        as Map<String, dynamic>?,
  );
  Future<TicketDetail> ticket(String ticketId) async =>
      TicketDetail.fromJson(await _send('GET', '/api/tickets/$ticketId'));
  Future<void> replyToTicket(
    String ticketId,
    String text, {
    List<String> pictureIds = const [],
    List<String> videoIds = const [],
  }) => _send('POST', '/api/tickets/$ticketId/replies', {
    'text': text,
    if (pictureIds.isNotEmpty) 'pictureIds': pictureIds,
    if (videoIds.isNotEmpty) 'videoIds': videoIds,
  });

  /// [pictureIds] and [videoIds], when given, are all the pictures (and videos) it keeps (ones it has, and new ones
  /// uploaded for it).
  Future<Ticket> changeTicket(
    String ticketId, {
    String? status,
    String? kind,
    String? title,
    String? body,
    List<String>? pictureIds,
    List<String>? videoIds,
  }) async => Ticket.fromJson(
        (await _send('PATCH', '/api/tickets/$ticketId', {
              'status': ?status,
              'kind': ?kind,
              'title': ?title,
              'body': ?body,
              'pictureIds': ?pictureIds,
              'videoIds': ?videoIds,
            }))['ticket']
            as Map<String, dynamic>,
      );
  Future<Ticket> voteTicket(String ticketId, bool vote) async => Ticket.fromJson(
    (await _send('PUT', '/api/tickets/$ticketId/vote', {'vote': vote}))['ticket'] as Map<String, dynamic>,
  );
  Future<void> deleteTicket(String ticketId) => _send('DELETE', '/api/tickets/$ticketId');

  // ---------- Guess-the-rank channels (gameplay clips with a hidden rank; guess.dart) ----------
  Future<GuessList> guessClips(String channelId) async =>
      GuessList.fromJson(await _send('GET', '/api/channels/$channelId/guess'));
  Future<GuessClip> postGuessClip(
    String channelId, {
    required String videoId,
    required int rank,
    String note = '',
    String? ign,
  }) async => GuessClip.fromJson(
    (await _send('POST', '/api/channels/$channelId/guess', {
          'videoId': videoId,
          'rank': rank,
          'note': note,
          'ign': ?ign,
        }))['clip']
        as Map<String, dynamic>,
  );
  /// A Critical Ops player by their in-game name, with the ranks they can post a clip as.
  Future<GuessPlayer> guessPlayer(String channelId, String name) async => GuessPlayer.fromJson(
    (await _send('GET', '/api/channels/$channelId/guess/player?name=${Uri.encodeQueryComponent(name)}'))['player']
        as Map<String, dynamic>,
  );
  Future<GuessClip> guessRank(String clipId, int rank) async => GuessClip.fromJson(
    (await _send('PUT', '/api/guess-clips/$clipId/guess', {'rank': rank}))['clip'] as Map<String, dynamic>,
  );
  Future<void> deleteGuessClip(String clipId) => _send('DELETE', '/api/guess-clips/$clipId');
  Future<GuessSettings> setGuessSettings(String channelId, {List<String>? ranks, String? intro, bool? checkCops}) async =>
      GuessSettings.fromJson(
        (await _send('PUT', '/api/channels/$channelId/guess-settings', {
              'ranks': ?ranks,
              'intro': ?intro,
              'checkCops': ?checkCops,
            }))['settings']
            as Map<String, dynamic>?,
      );

  /// Whether you get a notification for each update posted in an updates channel.
  Future<void> followUpdates(String channelId, bool follow) =>
      _send('PUT', '/api/channels/$channelId/follow', {'follow': follow});

  /// Who can see a channel and send messages in it: role ids, or null for everyone.
  Future<void> setChannelAccess(String channelId, {List<String>? viewRoles, List<String>? sendRoles}) =>
      _send('PATCH', '/api/channels/$channelId', {'viewRoles': viewRoles, 'sendRoles': sendRoles});

  /// Slow mode: the seconds everyone has to wait between their messages in a channel (0: off).
  Future<void> setSlowMode(String channelId, int seconds) =>
      _send('PATCH', '/api/channels/$channelId', {'slowMode': seconds});
  Future<void> setLinksOnly(String channelId, bool on) =>
      _send('PATCH', '/api/channels/$channelId', {'linksOnly': on});

  // ---------- Categories ----------
  Future<Group> addCategory(String groupId, String name) =>
      _groupFrom(_send('POST', '/api/groups/$groupId/categories', {'name': name}));
  Future<Group> renameCategory(String categoryId, String name) =>
      _groupFrom(_send('PATCH', '/api/categories/$categoryId', {'name': name}));
  /// Who can see a category, and the channels and rooms in it: role ids, or null for everyone.
  Future<Group> setCategoryAccess(String categoryId, List<String>? viewRoles) =>
      _groupFrom(_send('PATCH', '/api/categories/$categoryId', {'viewRoles': viewRoles}));
  Future<Group> deleteCategory(String categoryId) => _groupFrom(_send('DELETE', '/api/categories/$categoryId'));

  /// The whole channel list as arranged: the categories in order, and every channel and room in the order listed,
  /// each with its category (null: none).
  Future<Group> saveLayout(
    String groupId, {
    required List<String> categories,
    required List<({bool room, String id, String? categoryId})> items,
  }) => _groupFrom(
    _send('PUT', '/api/groups/$groupId/layout', {
      'categories': categories,
      'items': [
        for (final item in items) {'type': item.room ? 'room' : 'channel', 'id': item.id, 'categoryId': item.categoryId},
      ],
    }),
  );

  /// Waits on the server until one of [marks] (by key: 'calls', `group:ID`, `channel:ID`) is out of date, or about
  /// 25 seconds pass, and gives the current marks (null for something that can't be followed). Closing [client]
  /// stops the wait.
  Future<Map<String, String?>> live(Map<String, String> marks, http.Client client) async {
    final json = await _send(
      'GET',
      '/api/live?w=${Uri.encodeQueryComponent(jsonEncode(marks))}',
      null,
      const Duration(seconds: 40),
      client,
    );
    // The server is about to restart for an update: the app says so until it's back. Every app hears it at once, so
    // each waits a moment at random before asking the new copy, rather than all at the same instant.
    if (json['updating'] == true) {
      onServerUpdating?.call();
      await Future<void>.delayed(Duration(milliseconds: math.Random().nextInt(3000)));
    }
    final current = json['marks'];
    if (current is! Map<String, dynamic> ||
        !marks.keys.every(current.containsKey) ||
        current.values.any((value) => value != null && value is! String)) {
      throw ApiException.unreachable();
    }
    return {for (final e in current.entries) e.key: e.value as String?};
  }

  // The one chat asked for before it's open. The next [messages] for its newest page takes the answer.
  AskedEarly<_ChatPage>? _earlyChat;

  /// Asks for a chat's newest messages before it opens (a tapped notification): the chat then takes this answer.
  void askMessagesEarly(String channelId) =>
      _earlyChat = AskedEarly(token, channelId, _poll(_chat, '/api/channels/$channelId/messages', _ChatPage.new));

  /// A chat's newest page: the one asked for early, else asked for now.
  Future<_ChatPage> _newestPage(String channelId, String path) async {
    final early = _earlyChat;
    if (early != null && early.id == channelId) {
      final session = token;
      _earlyChat = null;
      if (early.fits(session, channelId)) {
        try {
          return await early.answer;
        } catch (_) {
          _checkSession(session); // signed out meanwhile: nothing more to ask
        }
      }
    }
    return _poll(_chat, path, _ChatPage.new);
  }

  /// The newest messages, or the ones before [before]. With [mark], the server holds the answer until something in
  /// the channel changes (or about 25 seconds pass), so new messages show at once.
  Future<ChannelPage> messages(String channelId, {int? before, String? mark}) =>
      _messages(channelId, before: before, mark: mark);

  /// The newest messages again, for a chat that has the page that came with the mark [since], with its [reads] and
  /// [members]. When its messages are still the same the answer comes without them ([ChannelPage.same]), and in a
  /// server the read marks are only sent for people whose mark moved: [ChannelPage.reads] is the whole list again. Only
  /// for a page that says its server can (`changes`).
  Future<ChannelPage> channelChanges(String channelId, String since, {required List<ReadMark> reads, required int members}) =>
      _messages(channelId, since: since, reads: reads, members: members);

  Future<ChannelPage> _messages(String channelId,
      {int? before, String? mark, String? since, List<ReadMark> reads = const [], int members = 0}) async {
    final session = token;
    final query = [
      if (before != null) 'before=$before',
      if (mark != null) 'mark=${Uri.encodeQueryComponent(mark)}',
      if (since != null) 'since=${Uri.encodeQueryComponent(since)}',
    ].join('&');
    final path = '/api/channels/$channelId/messages';
    // The newest page is fetched again every 25 seconds while nothing happens: the server then only says it's still
    // the one that came last.
    final json = query.isEmpty
        ? (await _newestPage(channelId, path)).open()
        : await _send('GET', '$path?$query', null, Duration(seconds: mark != null ? 45 : 15));
    final same = json['same'] == true && json['mark'] is String;
    // Someone joined or left: who has read is another list than the one the chat has.
    if ((same || json['readsSince'] == true) && json['members'] != members) return _messages(channelId);
    if (json.remove('readsSince') == true) {
      final moved = ChannelPage._reads(json['reads']);
      reads = ReadMark.merge(reads, moved);
      if (!same || moved.isNotEmpty) json['reads'] = [for (final r in reads) r.toJson()];
    } else if (same) {
      reads = ChannelPage._reads(json['reads']);
    }
    if (same) {
      _retryServer = json['retrySafe'] == true ? baseUrl : null;
      return ChannelPage._same(json, reads);
    }
    final channel = json['channel'];
    if (channel is! Map<String, dynamic> || json['messages'] is! List) throw ApiException.unreachable();
    _retryServer = json['retrySafe'] == true ? baseUrl : null;
    if (channel['kind'] != 'server' && channel['groupId'] is String) {
      final chatId = channel['groupId'] as String;
      e2ee.remember(channelId, chatId);
      unawaited(e2ee.check(chatId));
      await e2ee.openMessages(chatId, json['messages'] as List? ?? const []);
      _checkSession(session);
    }
    return ChannelPage.fromJson(json);
  }

  /// The key to lock a message or picture for [channelId] with: null for a server's channel, or a conversation that
  /// can't be encrypted yet (someone in it has no key). Never sends a DM unencrypted when it could be encrypted.
  Future<(String, (SecretKey, int))?> _lockFor(String channelId) async {
    final chatId = e2ee.chatOf(channelId);
    if (chatId == null) return null;
    // Your conversations may be encrypted (your key is on another device): nothing goes out unencrypted until this
    // device is unlocked.
    void requireUnlocked() {
      if (e2ee.needsPassword) {
        throw ApiException(0, 'Enter your password to unlock encrypted messages on this device first.');
      }
    }

    requireUnlocked();
    final key = await e2ee.keyToSend(chatId);
    if (key != null) return (chatId, key);
    requireUnlocked();
    if (e2ee.security[chatId] == ChatSecurity.waitingForOthers) {
      return null;
    }
    throw ApiException(0, 'Couldn’t encrypt the message. Try again.');
  }

  final MessageOutbox _outbox;
  String? _retryServer;

  bool queuedSend(String channel, String? tag) {
    final session = token;
    return session != null && tag != null && !_outbox.empty &&
        _outbox.contains(MessageOutbox.scope(baseUrl, session, channel), tag);
  }

  void forgetSend(String channel, String tag) {
    final session = token;
    if (session != null) _outbox.forget(MessageOutbox.scope(baseUrl, session, channel), tag);
  }

  /// Replay only after the open channel confirms membership and durable
  /// send IDs. No background pollers and no blind retry on older servers.
  Future<void> resumeSends(String channel, bool Function() current, void Function(ChatMessage) delivered,
      void Function(String, ApiException) refused) async {
    final session = token, base = baseUrl;
    if (session == null || _retryServer != base || _outbox.empty) return;
    bool active() => current() && session == token && base == baseUrl && _retryServer == base;
    await _outbox.resume(MessageOutbox.scope(base, session, channel), session, active, (body) async {
      try {
        final saved = await _postMessage(channel, body);
        if (active()) delivered(saved);
        return true;
      } on ApiException catch (error) {
        // Only a transport error or a transient server failure can be retried.
        if (error.status < 400 || error.status >= 500 || error.status == 429 || error.status == 408) return false;
        if (active()) refused(body['sendTag'] as String, error);
        return true;
      } catch (_) {
        return false;
      }
    });
  }

  Future<ChatMessage> sendMessage(
    String channelId,
    String text, {
    String? sendTag,
    String? replyTo,
    String? pictureId,
    List<String> morePictureIds = const [],
    bool forwarded = false,
    bool replyPing = true,
    String? storyId,
    String? fallback,
  }) async {
    final session = token, base = baseUrl;
    final lock = await _lockFor(channelId);
    final body = <String, dynamic>{
      'sendTag': ?sendTag,
      if (lock == null)
        'text': text
      else
        ...await e2ee.encryptMessage(
          lock.$1,
          lock.$2,
          text.isEmpty && fallback != null ? '${E2ee.fallbackMark}$fallback' : text,
        ),
      'replyTo': ?replyTo,
      if (replyTo != null && !replyPing) 'replyPing': false,
      'pictureId': ?pictureId,
      if (morePictureIds.isNotEmpty) 'morePictureIds': morePictureIds,
      if (forwarded) 'forwarded': true,
      'storyId': ?storyId,
    };
    void checkSession() {
      if (base != baseUrl || session != token) throw ApiException(401, 'Your sign-in changed.');
    }
    checkSession();
    if (sendTag == null || session == null || _retryServer != base) return _postMessage(channelId, body);
    final scope = MessageOutbox.scope(base, session, channelId);
    if (!_outbox.begin(scope, sendTag)) throw ApiException(0, 'Already retrying this message.');
    try {
      await _outbox.save(scope, session, body);
      checkSession();
      final message = await _postMessage(channelId, body);
      _outbox.forget(scope, sendTag);
      return message;
    } on ApiException catch (e) {
      if (e.status >= 400 && e.status < 500 && e.status != 408 && e.status != 429) {
        _outbox.forget(scope, sendTag);
      }
      rethrow;
    } finally {
      _outbox.end(scope, sendTag);
    }
  }

  Future<ChatMessage> _postMessage(String channelId, Map<String, dynamic> body) async {
    final session = token;
    // The server answers a message it already has (by its tag) with that one, so it's never sent twice.
    final once = body['sendTag'] != null && _retryServer == baseUrl;
    final json = await _send('POST', '/api/channels/$channelId/messages', body, const Duration(seconds: 15), null,
        once ? _Reuse.again : _Reuse.reads);
    final message = json['message'];
    if (message is! Map<String, dynamic> || message['id'] is! String) throw ApiException.unreachable();
    final chatId = e2ee.chatOf(channelId);
    if (chatId != null) await e2ee.openMessage(chatId, message);
    _checkSession(session);
    return ChatMessage.fromJson(message);
  }

  /// Uploads a picture (or a video) to send in a channel; the message that sends it names the returned id.
  Future<ChatPicture> uploadPicture(String channelId, OutgoingPicture picture) async {
    final session = (baseUrl, token);
    final lock = await _lockFor(channelId);
    final what = picture.video ? 'video' : 'picture';
    final video = picture.file;
    // In an encrypted chat the server can't read a video, so its first frame (shown before it's played) is made here,
    // while it uploads.
    final poster = lock != null && picture.video
        ? (picture.poster != null
              ? Future.value(picture.poster)
              : (video == null ? videoPoster(picture.bytes, picture.type) : videoPosterOf(video.path)).catchError((Object _) => null))
        : null;
    // A video in a file is scrambled into another one; where that can't be, in memory like the rest.
    final sealed = lock == null
        ? null
        : await video?.sealed((from, to) => e2ee.encryptFile(lock.$1, lock.$2, from, to));
    final file = lock == null ? video : sealed;
    late final Uint8List? body;
    try {
      body = await _bytes(
        'POST',
        '/api/channels/$channelId/${what}s?width=${picture.width}&height=${picture.height}${lock == null ? '' : '&enc=${lock.$2.$2}'}',
        session: session,
        body: file != null
            ? null
            : lock == null
            ? picture.bytes
            : await e2ee.encryptBytes(lock.$1, lock.$2, await video?.read() ?? picture.bytes),
        file: file,
        type: lock == null ? picture.type : 'application/octet-stream',
        timeout: Duration(minutes: picture.video ? 30 : 2),
      );
    } finally {
      sealed?.discard();
    }
    final json = (jsonDecode(utf8.decode(body!)) as Map<String, dynamic>)[what] as Map<String, dynamic>;
    if (lock != null) json['chat'] = lock.$1;
    if (lock != null && poster != null && json['poster'] != true) {
      // Scrambled like the video. Sending the video doesn't wait on it working.
      final frame = await poster;
      _checkSession(session.$2);
      if (frame != null) {
        try {
          final encrypted = await e2ee.encryptBytes(lock.$1, lock.$2, frame);
          _checkSession(session.$2);
          await _bytes(
            'PUT',
            '/api/pictures/${json['id']}/poster',
            session: session,
            body: encrypted,
            type: 'application/octet-stream',
            timeout: const Duration(minutes: 1),
          );
          json['poster'] = true;
          Pictures.instance.put('${json['id']}/poster', frame);
        } catch (_) {}
      }
    }
    _checkSession(session.$2);
    return ChatPicture.fromJson(json, video: picture.video);
  }

  /// Uploads a file or a voice message to send in a channel, like a picture; the message that sends it names the
  /// returned id. In an encrypted chat its bytes are scrambled, and so are a file's name and a voice message's
  /// loudness bars.
  Future<(ChatFile?, ChatVoice?)> uploadFile(String channelId, OutgoingFile file) async {
    final session = (baseUrl, token);
    final lock = await _lockFor(channelId);
    Future<String> hide(String words) async =>
        lock == null ? words : await e2ee.encryptText(lock.$1, lock.$2, words);
    final wave = file.wave.join();
    final query = [
      if (file.voice) ...[
        'duration=${file.duration.inMilliseconds}',
        if (wave.isNotEmpty) 'wave=${Uri.encodeQueryComponent(await hide(wave))}',
      ] else ...[
        'name=${Uri.encodeQueryComponent(await hide(file.name))}',
        if (lock == null) 'type=${Uri.encodeQueryComponent(file.type)}',
        if (file.picture case final picture?) 'width=${picture.width}&height=${picture.height}',
      ],
      if (lock != null) 'enc=${lock.$2.$2}',
    ].join('&');
    final what = file.voice ? 'voice' : 'file';
    final data = lock == null ? file.bytes : await e2ee.encryptBytes(lock.$1, lock.$2, file.bytes);
    _checkSession(session.$2);
    final body = await _bytes(
      'POST',
      '/api/channels/$channelId/${file.voice ? 'voice' : 'files'}?$query',
      session: session,
      body: data,
      type: lock == null ? file.type : 'application/octet-stream',
      timeout: const Duration(minutes: 10),
    );
    final json = (jsonDecode(utf8.decode(body!)) as Map<String, dynamic>)[what] as Map<String, dynamic>;
    // Sent scrambled: what this device already knows is put back, rather than opened again.
    if (lock != null) {
      json['chat'] = lock.$1;
      if (file.voice) {
        json['wave'] = wave;
      } else {
        json['name'] = file.name;
      }
    }
    return file.voice ? (null, ChatVoice.fromJson(json)) : (ChatFile.fromJson(json), null);
  }

  /// A link that plays video [id] as it loads (the server sends the part the player asks for), so it needn't be
  /// downloaded first; null where it can't be (an encrypted video, or a server from before).
  Future<String?> videoLink(String id) => _playLink('/api/pictures/$id/stream');

  Future<String?> _playLink(String path) async {
    if (await _inPieces) return null; // the player's own requests would hang there: downloaded in pieces instead
    try {
      // On the pictures' kept connection: a new one (a full secure handshake) before the player can even start.
      final json = await _send('GET', path, null, const Duration(seconds: 20), _pictureClient);
      final url = json['url'];
      return url is String ? baseUrl.replaceAll(RegExp(r'/$'), '') + url : null;
    } catch (_) {
      return null;
    }
  }

  /// How many bytes a sent video is, from a one-byte request (null when the server doesn't say, or on a network that
  /// cuts connections, where nothing is downloaded ahead).
  Future<int?> videoBytes(String id) async {
    if (kIsWeb || await _inPieces) return null;
    try {
      final request = http.Request('GET', Uri.parse('$_base/api/pictures/$id'))
        ..followRedirects = false
        ..headers.addAll({
          if (token != null) 'authorization': 'Bearer $token',
          'range': 'bytes=0-0',
          'x-e2ee': '1',
          'x-app-build': '${const int.fromEnvironment('APP_BUILD')}',
        });
      const timeout = Duration(seconds: 15);
      final response = await _pictureClient.send(request).timeout(timeout);
      // Older servers and intermediaries can ignore Range. End the probe
      // without buffering an entire video just to check its size.
      final range = response.headers['content-range'] ?? '';
      final total = RegExp(r'^bytes 0-0/(\d+)$', caseSensitive: false).firstMatch(range)?.group(1);
      if (response.statusCode != 206 || total == null) {
        await response.stream.listen(null).cancel();
        return null;
      }
      var received = 0;
      await for (final chunk in response.stream.timeout(timeout)) {
        received += chunk.length;
        if (received > 1) return null;
      }
      return received == 1 ? int.tryParse(total) : null;
    } catch (_) {
      return null;
    }
  }

  /// A file's or voice message's bytes, opened when they're encrypted (null when it's gone or can't be opened).
  Future<Uint8List?> attachment(String id, {String? chatId, int? enc}) async {
    final bytes = await _bytes('GET', '/api/pictures/$id', timeout: const Duration(minutes: 10));
    if (bytes == null || chatId == null || enc == null) return bytes;
    return e2ee.openPicture(chatId, enc, bytes);
  }

  /// A picture sent in a chat (null when it's gone).
  /// The card for a web address in a message (title, description, picture), or null when the page has none.
  Future<LinkPreview?> linkPreview(String url) async {
    final json = await _send(
      'GET',
      '/api/links/preview?url=${Uri.encodeQueryComponent(url)}',
      null,
      const Duration(seconds: 20),
      _pictureClient, // the card's picture comes over the same kept connection right after
    );
    final card = json['preview'];
    return card is Map<String, dynamic> ? LinkPreview.fromJson(card) : null;
  }

  /// A picture of a link card, fetched through the server ([path] comes with the card).
  Future<Uint8List?> linkImage(String path) => _bytes('GET', path);

  /// Pictures up to this size are kept on the device (picture_cache.dart), so they show at once the next time the
  /// app is opened instead of downloading again. As they came from the server: one from an encrypted chat stays
  /// scrambled on disk. A picture never changes once sent, so a kept one is always right. Videos have their own
  /// (video_source.dart).
  static const _keptPictureBytes = 8 << 20;

  /// Encrypted [video] by way of files, so it's never whole in memory; null for one that isn't encrypted, and on the
  /// website: [picture] has its bytes.
  SealedVideo? sealedVideo(ChatPicture video) {
    final (chatId, enc) = (video.chatId, video.enc);
    if (kIsWeb || !video.video || chatId == null || enc == null) return null;
    return (
      download: (write, stop) => scrambledVideo(video.id, write, stop),
      open: (from, to, stop) => e2ee.openFile(chatId, enc, from, to, stop),
    );
  }

  Future<Uint8List?> picture(ChatPicture picture) async {
    final server = baseUrl, key = 'chat:${picture.id}';
    var bytes = picture.video ? null : (await cachedPicture(server, key, chat: true))?.$1;
    if (bytes == null) {
      bytes = await _bytes(
        'GET',
        '/api/pictures/${picture.id}',
        timeout: Duration(minutes: picture.video ? 10 : 1),
        video: picture.video,
      );
      if (bytes != null && !picture.video && bytes.length <= _keptPictureBytes && token != null) {
        unawaited(cachePicture(server, key, bytes, chat: true));
      }
    }
    final (chatId, enc) = (picture.chatId, picture.enc);
    if (bytes == null || chatId == null || enc == null) return bytes;
    return e2ee.openPicture(chatId, enc, bytes);
  }

  /// [picture] (one that isn't encrypted) as the chat shows it, [width] pixels across: (its bytes, whether they're a copy
  /// that size). Otherwise it's the picture itself: where it's kept on this device already, where a copy wouldn't be much
  /// smaller, and from a server that doesn't make them.
  Future<(Uint8List?, bool)> picturePreview(ChatPicture picture, int width) async {
    final server = baseUrl, session = token, whole = 'chat:${picture.id}', copy = '$whole@$width';
    for (final key in [copy, whole]) {
      final kept = (await cachedPicture(server, key, chat: true))?.$1;
      if (kept != null) return (kept, key == copy);
    }
    final (bytes, sized) = await _sized('/api/pictures/${picture.id}?w=$width', width, const Duration(minutes: 1));
    if (bytes != null && bytes.length <= _keptPictureBytes && session != null && token == session) {
      unawaited(cachePicture(server, sized ? copy : whole, bytes, chat: true));
    }
    return (bytes, sized);
  }

  /// What's at [path], which asks for it [width] pixels wide: (its bytes, whether they're a copy that size).
  Future<(Uint8List?, bool)> _sized(String path, int width, [Duration timeout = const Duration(seconds: 30)]) async {
    var sized = false;
    final bytes = await _bytes('GET', path, timeout: timeout, readHeaders: (all) => sized = all['x-sized'] == '$width');
    return (bytes, sized);
  }

  /// Marks everything read: every channel you can see in all your servers, DMs and group chats. [only] 'servers' or
  /// 'dms' (DMs and group chats) marks just those.
  Future<void> readAll({String? only}) => _send('POST', '/api/read-all', {'only': ?only});
  Future<void> markRead(String channelId, int seq) =>
      _send('POST', '/api/channels/$channelId/read', {'seq': seq}, const Duration(seconds: 15), null, _Reuse.again);

  /// Mark unread: from message [seq] on counts as unread again. Gives how far you've now read.
  Future<int> markUnread(String channelId, int seq) async =>
      ((await _send('POST', '/api/channels/$channelId/unread', {'seq': seq}))['readSeq'] as num?)?.toInt() ?? seq - 1;
  Future<void> setTyping(String channelId, bool typing) async {
    // Drop the JSON response so a failed typing notification can be ignored by the chat.
    await _send('POST', '/api/channels/$channelId/typing', {'typing': typing}, const Duration(seconds: 15), null, _Reuse.once);
  }
  Future<void> editMessage(String messageId, String text, {required String channelId}) async {
    final session = token;
    final lock = await _lockFor(channelId);
    final body = <String, dynamic>{
      if (lock == null)
        'text': text
      else ...{
        'cipher': await e2ee.encryptText(lock.$1, lock.$2, text),
        'enc': lock.$2.$2,
      },
    };
    _checkSession(session);
    await _send('PATCH', '/api/messages/$messageId', body);
  }

  Future<void> deleteMessage(String messageId, {bool forEveryone = true}) =>
      _send('DELETE', '/api/messages/$messageId${forEveryone ? '' : '?for=me'}');
  /// Puts [emoji] on a message for you, or takes it off if it's already one of yours; your others stay.
  Future<void> react(String messageId, String emoji) =>
      _send('POST', '/api/messages/$messageId/react', {'emoji': emoji, 'multi': true});

  /// GIFs for the picker: trending ones, or GIPHY's for [query]; and the offset of the next page (null at the end).
  Future<(List<Gif>, int?)> gifs(String query, {int offset = 0}) async {
    final json = await _send('GET', '/api/gifs?q=${Uri.encodeQueryComponent(query.trim())}&offset=$offset');
    return (
      [for (final g in json['gifs'] as List? ?? []) Gif.fromJson(g as Map<String, dynamic>)],
      (json['next'] as num?)?.toInt(),
    );
  }

  /// [text] translated into the language [to] ("en", "zh-CN") by the server (Google's free translator). Only for
  /// text that isn't end-to-end encrypted: it leaves this device.
  Future<MessageTranslation> translate(String text, String to) async =>
      MessageTranslation.fromJson(await _send('POST', '/api/translate', {'text': text, 'to': to}));

  /// A Critical Ops player by their in-game name, for /search (the server asks the game's API).
  Future<CopsPlayer> copsPlayer(String name) async => CopsPlayer.fromJson(
    (await _send('GET', '/api/cops/player?name=${Uri.encodeQueryComponent(name.trim())}'))['player']
        as Map<String, dynamic>,
  );

  /// Tells the server what was done with GIFs from the picker ([event]: seen, clicked or sent; [ids]: their ids, or for
  /// sent the link), for GIPHY's usage pings. Never fails: a lost ping doesn't matter.
  Future<void> gifEvent(String event, List<String> ids) async {
    if (ids.isEmpty) return;
    try {
      await _send('POST', '/api/gifs/events', {'event': event, 'ids': ids});
    } catch (_) {}
  }

  /// Your favourite GIFs and their folders (they follow your account to every device).
  Future<FavouriteGifs> favouriteGifs() async => FavouriteGifs.fromJson(await _send('GET', '/api/me/gif-favourites'));

  /// Adds [gif] (a GIPHY link, as the picker sends it) to your favourites, or moves one you have; [folder]: a folder's
  /// id, or null for none (with [move] false, a GIF you have stays where it is).
  Future<FavouriteGifs> favouriteGif(String url, {String? preview, String title = '', String? folder, bool move = false}) async =>
      FavouriteGifs.fromJson(
        await _send('POST', '/api/me/gif-favourites', {
          'url': url,
          'preview': ?preview,
          'title': title,
          if (move || folder != null) 'folder': folder,
        }),
      );

  /// Adds a GIF sent as a picture ([bytes], as the chat shows it) to your favourites: the server keeps a copy at a
  /// link of its own (given with them), which is sent like any GIF link.
  Future<(FavouriteGifs, String)> favouriteGifFile(Uint8List bytes) async {
    // Up to 25 MB goes up: given longer than a small picture.
    final sent = await _bytes(
      'POST',
      '/api/me/gif-favourites/file',
      body: bytes,
      type: 'image/gif',
      timeout: const Duration(minutes: 3),
    );
    final json = jsonDecode(utf8.decode(sent!)) as Map<String, dynamic>;
    return (FavouriteGifs.fromJson(json), json['added'] as String);
  }

  Future<FavouriteGifs> unfavouriteGif(String url) async =>
      FavouriteGifs.fromJson(await _send('POST', '/api/me/gif-favourites/remove', {'url': url}));

  /// Makes a folder for favourite GIFs; gives them all and the new folder's id.
  Future<(FavouriteGifs, String)> addGifFolder(String name) async {
    final json = await _send('POST', '/api/me/gif-folders', {'name': name});
    return (FavouriteGifs.fromJson(json), json['created'] as String);
  }

  Future<FavouriteGifs> renameGifFolder(String id, String name) async =>
      FavouriteGifs.fromJson(await _send('PATCH', '/api/me/gif-folders/$id', {'name': name}));

  /// Deletes a folder; its GIFs stay favourites.
  Future<FavouriteGifs> deleteGifFolder(String id) async =>
      FavouriteGifs.fromJson(await _send('DELETE', '/api/me/gif-folders/$id'));

  /// Pins or unpins a message in its channel.
  Future<void> pin(String messageId, bool pinned) =>
      _send('POST', '/api/messages/$messageId/pin', {'pinned': pinned});

  /// Starts a poll in a server channel. [duration]: how long it runs (null: until its creator ends it).
  Future<ChatMessage> createPoll(
    String channelId, {
    required String question,
    required List<String> options,
    bool multi = false,
    Duration? duration,
  }) async {
    final json = await _send('POST', '/api/channels/$channelId/polls', {
      'question': question,
      'options': options,
      'multi': multi,
      if (duration != null) 'duration': duration.inSeconds,
    });
    return ChatMessage.fromJson(json['message'] as Map<String, dynamic>);
  }

  /// Sets your vote on a poll to [options] (their indexes; empty takes it back). Gives the poll as it is now.
  Future<Poll?> votePoll(String messageId, List<int> options) async {
    final json = await _send('PUT', '/api/messages/$messageId/vote', {'options': options});
    return ChatMessage.fromJson(json['message'] as Map<String, dynamic>).poll;
  }

  /// Ends a poll now (its creator, or a moderator).
  Future<Poll?> endPoll(String messageId) async {
    final json = await _send('POST', '/api/messages/$messageId/poll/end');
    return ChatMessage.fromJson(json['message'] as Map<String, dynamic>).poll;
  }

  /// A channel's pinned messages, newest pin first (opened when they're encrypted).
  Future<List<ChatMessage>> pins(String channelId) async {
    final session = token;
    final json = await _send('GET', '/api/channels/$channelId/pins');
    final list = json['messages'] as List? ?? const [];
    final chatId = e2ee.chatOf(channelId);
    if (chatId != null) await e2ee.openMessages(chatId, list);
    _checkSession(session);
    return [for (final m in list) ChatMessage.fromJson(m as Map<String, dynamic>)];
  }

  /// Searches a channel's messages ([groupId] instead: every channel of that server you can see) for [words], by
  /// [from] (a user id or name), sent on or after [after] and before [before]; [beforeSeq] gets the next page.
  /// End-to-end encrypted messages aren't searched by the server (see [SearchPage.encrypted]).
  Future<SearchPage> searchMessages({
    String? channelId,
    String? groupId,
    String words = '',
    String? from,
    String? has,
    DateTime? after,
    DateTime? before,
    int? beforeSeq,
  }) async {
    final params = {
      'has': ?has,
      if (words.trim().isNotEmpty) 'q': words.trim(),
      if (from != null && from.isNotEmpty) 'from': from,
      if (after != null) 'after': '${after.millisecondsSinceEpoch}',
      if (before != null) 'before': '${before.millisecondsSinceEpoch}',
      if (beforeSeq != null) 'beforeSeq': '$beforeSeq',
    };
    final where = groupId != null ? '/api/groups/$groupId' : '/api/channels/$channelId';
    return SearchPage.fromJson(await _send('GET', '$where/search?${Uri(queryParameters: params).query}'));
  }

  /// The inbox: messages that tagged you or replied to you, in all your servers ([groupId]: only that one), newest
  /// first; [beforeSeq] gets the next page.
  Future<InboxPage> inbox({String? groupId, int? beforeSeq}) async {
    final params = {
      'groupId': ?groupId,
      if (beforeSeq != null) 'beforeSeq': '$beforeSeq',
    };
    return InboxPage.fromJson(await _send('GET', '/api/me/mentions?${Uri(queryParameters: params).query}'));
  }

  // ---------- Profile cards ----------
  /// [serverId]: the server the card was opened in, to get when they joined it.
  Future<Profile> profile(String userId, {String? serverId}) async =>
      Profile.fromJson(await _send('GET', '/api/users/$userId${serverId == null ? '' : '?server=${Uri.encodeQueryComponent(serverId)}'}'));

  // ---------- DMs and group chats ----------
  /// Your DMs and group chats, your message requests (DMs from people who aren't friends, waiting for you to accept
  /// them), your DMs with people you restricted, and the answer as text before it's opened (as for [groups]).
  Future<DmInbox> dms() => _dms(_openInbox);

  /// [dms], asked for now and read once [keys] are open, so that its last messages aren't locked.
  Future<DmInbox> dmsAfter(Future<void> keys) => _dms((json, raw) async {
    final session = token;
    await keys;
    _checkSession(session);
    return _openInbox(json, raw);
  });

  Future<DmInbox> _dms(Future<DmInbox> Function(Map<String, dynamic> json, String raw) open) =>
      _poll(_inbox, '/api/dms', open, reusable: (made) {
        // Retry an unreadable preview when its key arrives, even if the server's
        // encrypted response hasn't changed.
        bool unreadable(DmChat dm) => dm.lastText == unreadableText;
        return !made.$1.any(unreadable) && !made.$2.any(unreadable) && !made.$4.any(unreadable);
      });

  Future<DmInbox> _openInbox(Map<String, dynamic> json, String raw) async {
    final session = token;
    Future<DmChat> open(Object? dm) {
      _checkSession(session);
      return _dm(dm as Map<String, dynamic>);
    }

    return (
      [for (final d in json['dms'] as List) await open(d)],
      [for (final d in json['requests'] as List? ?? []) await open(d)],
      raw,
      [for (final d in json['restricted'] as List? ?? []) await open(d)],
      [for (final s in json['stories'] as List? ?? []) Story(s as Map<String, dynamic>)],
    );
  }

  /// Accepts a message request (it becomes an ordinary DM) or declines it (it's hidden, and they can't write there).
  Future<void> answerDmRequest(String id, {required bool accept}) =>
      _send('POST', '/api/dms/$id/request', {'accept': accept});

  /// A DM list entry: its channel noted as encrypted-capable, and its last message opened.
  Future<DmChat> _dm(Map<String, dynamic> json) async {
    final session = token;
    final chatId = json['id'] as String;
    e2ee.remember(json['channelId'] as String, chatId);
    final last = json['last'];
    if (last is Map<String, dynamic>) await e2ee.openMessage(chatId, last);
    _checkSession(session);
    return DmChat.fromJson(json);
  }

  /// One person: your DM with them (made if needed). Several: a new group chat.
  Future<DmChat> startDm(List<String> userIds, {String? name, bool group = false}) async => _dm(
    (await _send('POST', '/api/dms', {'userIds': userIds, 'name': ?name, if (group) 'group': true}))['dm']
        as Map<String, dynamic>,
  );
  Future<DmChat> renameDm(String id, String name) async =>
      _dm((await _send('PATCH', '/api/dms/$id', {'name': name}))['dm'] as Map<String, dynamic>);
  Future<void> addToDm(String id, String userId) => _send('POST', '/api/dms/$id/members', {'userId': userId});

  /// The owner removes someone; your own id leaves the group chat.
  Future<void> removeFromDm(String id, String userId) => _send('DELETE', '/api/dms/$id/members/$userId');

  /// Closes DM or group chat [id]: it leaves your list until something new comes in it (or you open it again).
  Future<void> closeDm(String id) => _send('POST', '/api/dms/$id/close');

  /// Deletes DM or group chat [id] for you only: its messages so far are gone for you (the others keep theirs), and
  /// it's closed.
  Future<void> deleteDm(String id) => _send('POST', '/api/dms/$id/delete');

  /// Takes [userId] out of group chat [id]'s call (only its owner can); they stay in the chat.
  Future<void> disconnectFromCall(String id, String userId) =>
      _send('POST', '/api/dms/$id/members/$userId/disconnect');
}

/// One of your reports, and what came of it.
class MyReport {
  MyReport(this.about, this.reason, this.at, this.outcome, {this.resolved = false});
  final String about;
  final String reason;
  final DateTime at;
  final String outcome;
  final bool resolved;
  factory MyReport.fromJson(Map<String, dynamic> json) => MyReport(
    json['about'] as String,
    json['reason'] as String,
    DateTime.fromMillisecondsSinceEpoch((json['at'] as num).toInt()),
    json['outcome'] as String,
    resolved: json['resolvedAt'] != null,
  );
}

/// A picture or video of yours the check removed from a server, and what came of your appeal.
class RemovedPicture {
  RemovedPicture(this.id, this.what, this.at, this.outcome, {this.canAppeal = false});
  final String id;
  final String what;
  final DateTime at;
  final String outcome;
  final bool canAppeal;
  factory RemovedPicture.fromJson(Map<String, dynamic> json) => RemovedPicture(
    json['id'] as String,
    json['what'] as String,
    DateTime.fromMillisecondsSinceEpoch((json['at'] as num).toInt()),
    json['outcome'] as String,
    canAppeal: json['canAppeal'] == true,
  );
}

/// A style in the shop: 'free', 'owned', 'for-sale', a seasonal card's 'claimable', 'claimed' or 'gone' (its season is
/// over), and whether you may use it now ([usable]: a trial or Supporter opens shop cards too).
class ShopStyle {
  const ShopStyle({
    required this.id,
    required this.state,
    required this.usable,
    this.price,
    this.seasonName,
    this.until,
    this.apple,
    this.shopUntil,
  });
  final String id;
  final String? apple; // its App Store product id
  final String state;
  final bool usable;
  final int? price; // euro cents
  final String? seasonName;
  final DateTime? until; // a seasonal card's last moment to claim
  final DateTime? shopUntil; // when it leaves the shop (null: no end set)

  factory ShopStyle.fromJson(Map<String, dynamic> j) => ShopStyle(
    id: j['id'] as String,
    state: j['state'] as String? ?? 'free',
    usable: j['usable'] == true,
    price: (j['price'] as num?)?.toInt(),
    seasonName: j['seasonName'] as String?,
    until: j['until'] is num ? DateTime.fromMillisecondsSinceEpoch((j['until'] as num).toInt()) : null,
    apple: j['apple'] as String?,
    shopUntil: j['shopUntil'] is num ? DateTime.fromMillisecondsSinceEpoch((j['shopUntil'] as num).toInt()) : null,
  );
}

class ShopBundle {
  const ShopBundle({
    required this.id,
    required this.name,
    required this.styles,
    required this.price,
    required this.owned,
    this.apple,
    this.shopUntil,
  });
  final DateTime? shopUntil; // when it leaves the shop (null: no end set)
  final String id;
  final String? apple; // its App Store product id
  final String name;
  final List<String> styles;
  final int price;
  final bool owned;

  factory ShopBundle.fromJson(Map<String, dynamic> j) => ShopBundle(
    id: j['id'] as String,
    name: j['name'] as String? ?? '',
    styles: [for (final s in (j['styles'] as List?) ?? const []) s as String],
    price: (j['price'] as num?)?.toInt() ?? 0,
    owned: j['owned'] == true,
    apple: j['apple'] as String?,
    shopUntil: j['shopUntil'] is num ? DateTime.fromMillisecondsSinceEpoch((j['shopUntil'] as num).toInt()) : null,
  );
}

/// The shop as it stands for you (GET /api/shop). [status]: 'open' (nothing is held back: a tester), 'trial', 'member'
/// 'supporter' or 'basic'.
class ShopInfo {
  const ShopInfo({
    required this.test,
    this.playAccount,
    this.paypal = false,
    this.paypalTest = false,
    this.stripe = false,
    this.stripeTest = false,
    required this.admin,
    required this.preview,
    required this.status,
    required this.trialUntil,
    required this.memberUntil,
    this.supporterUntil,
    this.supporterPrice,
    this.supporterApple,
    this.supporterPerks = const [],
    required this.stream1440,
    this.noWatermark = false,
    required this.styles,
    required this.bundles,
    required this.membershipPrice,
    required this.membershipPerks,
    required this.stylePrice,
    this.membershipApple,
  });
  final String? membershipApple; // the membership's App Store product id
  final String? playAccount;
  final bool paypal;
  final bool paypalTest;
  final bool stripe;
  final bool stripeTest;
  final bool test; // purchases are pretend (the test site)
  final bool admin;
  final String? preview; // whom an admin sees it as: null (themselves), 'trial' or 'expired'
  final String status;
  final DateTime? trialUntil;
  final DateTime? memberUntil;
  final DateTime? supporterUntil;
  final int? supporterPrice;
  final String? supporterApple;
  final List<String> supporterPerks;
  final bool stream1440;
  final bool noWatermark; // a member: no "Powered by Destinova" on what they stream and record
  final List<ShopStyle> styles;
  final List<ShopBundle> bundles;
  final int membershipPrice;
  final List<String> membershipPerks;
  final int stylePrice;

  static ShopInfo? maybe(Map<String, dynamic> j) => j['shown'] == true ? ShopInfo.fromJson(j) : null;

  factory ShopInfo.fromJson(Map<String, dynamic> j) {
    DateTime? at(Object? v) => v is num ? DateTime.fromMillisecondsSinceEpoch(v.toInt()) : null;
    final membership = j['membership'] as Map<String, dynamic>? ?? const {};
    final supporter = j['supporter'] as Map<String, dynamic>? ?? const {};
    return ShopInfo(
      test: j['test'] == true,
      playAccount: j['playAccount'] as String?,
      paypal: j['paypal'] == true,
      paypalTest: j['paypalTest'] == true,
      stripe: j['stripe'] == true,
      stripeTest: j['stripeTest'] == true,
      admin: j['admin'] == true,
      preview: j['preview'] as String?,
      status: j['status'] as String? ?? 'open',
      trialUntil: at(j['trialUntil']),
      memberUntil: at(j['memberUntil']),
      supporterUntil: at(j['supporterUntil']),
      supporterPrice: (supporter['price'] as num?)?.toInt(),
      supporterApple: supporter['apple'] as String?,
      supporterPerks: [for (final p in (supporter['perks'] as List?) ?? const []) p as String],
      stream1440: j['stream1440'] != false,
      noWatermark: j['noWatermark'] == true,
      styles: [for (final s in (j['styles'] as List?) ?? const []) ShopStyle.fromJson(s as Map<String, dynamic>)],
      bundles: [for (final b in (j['bundles'] as List?) ?? const []) ShopBundle.fromJson(b as Map<String, dynamic>)],
      membershipPrice: (membership['price'] as num?)?.toInt() ?? 0,
      membershipPerks: [for (final p in (membership['perks'] as List?) ?? const []) p as String],
      stylePrice: ((j['prices'] as Map?)?['style'] as num?)?.toInt() ?? 0,
      membershipApple: membership['apple'] as String?,
    );
  }

  ShopStyle? style(String id) => styles.where((s) => s.id == id).firstOrNull;

  /// Whether a style the shop knows may be used now (one it doesn't know, from a newer app, may).
  bool usable(String id) => style(id)?.usable ?? true;
}

/// How someone's profile card looks: their bio, banner colour, and banner picture (its version; null without one).
class ProfileLook {
  const ProfileLook({this.bio = '', this.bannerColor, this.banner, this.cardStyle, this.keepBannerEffect = false});
  final String bio;
  final int? bannerColor;
  final String? banner;

  /// The card's style by name (see cardStyles); null for the plain one.
  final String? cardStyle;
  final bool keepBannerEffect;

  ProfileLook withBioAndColor(String text, int? color) => ProfileLook(
    bio: text,
    bannerColor: color,
    banner: banner,
    cardStyle: cardStyle,
    keepBannerEffect: keepBannerEffect,
  );

  ProfileLook withBanner(String? version) => ProfileLook(
    bio: bio,
    bannerColor: bannerColor,
    banner: version,
    cardStyle: cardStyle,
    keepBannerEffect: keepBannerEffect,
  );

  /// This look with the card they wear in COM; the same look when they picked none.
  ProfileLook inCom(ComCard? card) => card == null
      ? this
      : ProfileLook(
          bio: bio,
          bannerColor: bannerColor,
          banner: banner,
          cardStyle: card.cardStyle,
          keepBannerEffect: card.keepBannerEffect,
        );

  factory ProfileLook.fromJson(Map<String, dynamic> json) => ProfileLook(
    bio: json['bio'] as String? ?? '',
    bannerColor: (json['bannerColor'] as num?)?.toInt(),
    banner: json['banner'] as String?,
    keepBannerEffect: json['keepBannerEffect'] == true,
    cardStyle: json['cardStyle'] as String?,
  );
}

/// A saved look: a profile picture, banner and card style kept aside (Settings → Profile) to switch back to.
class ProfileSave {
  const ProfileSave({required this.id, required this.at, required this.avatar, required this.banner, this.cardStyle});
  final String id;
  final DateTime at;
  final bool avatar;
  final bool banner;

  /// Its card style ('plain' for the plain card); null for one saved before looks kept it.
  final String? cardStyle;
  factory ProfileSave.fromJson(Map<String, dynamic> json) => ProfileSave(
    id: json['id'] as String,
    at: DateTime.fromMillisecondsSinceEpoch((json['at'] as num?)?.toInt() ?? 0),
    avatar: json['avatar'] == true,
    banner: json['banner'] == true,
    cardStyle: json['cardStyle'] as String?,
  );
}

/// Your own Twitch and YouTube channels, as Settings shows them.
class MyChannels {
  const MyChannels({this.twitch, this.youtube, this.show = true, this.live = const []});
  final String? twitch;
  final String? youtube;

  /// Whether they're on your profile card all the time (not only while one is live).
  final bool show;

  /// Which are live right now.
  final List<LiveStream> live;

  factory MyChannels.fromJson(Map<String, dynamic> json) {
    final channels = json['channels'] is Map ? json['channels'] as Map : const {};
    return MyChannels(
      twitch: channels['twitch'] is String ? channels['twitch'] as String : null,
      youtube: channels['youtube'] is String ? channels['youtube'] as String : null,
      show: json['show'] != false,
      live: LiveStream.listFrom(json['live']),
    );
  }
}

/// Your Spotify link (Settings → Privacy & Security → Activity).
class MySpotify {
  const MySpotify({this.ready = false, this.linked = false, this.name, this.show = true, this.listening});

  /// Whether the server has Spotify set up at all.
  final bool ready;
  final bool linked;

  /// The Spotify account's name.
  final String? name;

  /// Whether what you play shows to others.
  final bool show;

  /// What's playing now, as others see it.
  final Listening? listening;

  factory MySpotify.fromJson(Map<String, dynamic> json) => MySpotify(
    ready: json['ready'] == true,
    linked: json['linked'] == true,
    name: json['name'] is String ? json['name'] as String : null,
    show: json['show'] != false,
    listening: Listening.fromJson(json['listening']),
  );
}

enum PlayWindow {
  day('24 hours', 'hours24'),
  week('7 days', 'days7'),
  month('30 days', 'days30');

  const PlayWindow(this.label, this.key);
  final String label;
  final String key;
}

class GameTime {
  GameTime.fromJson(Map<String, dynamic> json)
      : name = json['name'] as String,
        played = {
          for (final window in PlayWindow.values)
            window: Duration(milliseconds: json[window.key] as int),
        };

  final String name;
  final Map<PlayWindow, Duration> played;
}

/// Someone's profile card: who they are, what you share, and how you're connected.
class Profile {
  Profile({
    required this.look,
    required this.user,
    required this.joinedAt,
    this.serverJoinedAt,
    required this.mutualServers,
    required this.mutualFriends,
    required this.friend,
    required this.blocked,
    this.restricted = false,
    this.badges = const [],
    this.channels = const [],
    this.apps,
    this.comRanks = const [],
    this.comCard,
    this.comBanner,
    this.comBannerAuto,
    this.comBanners = const {},
    this.canManageHistory = false,
    this.gameHistory,
    this.callTimeTogether,
    this.dmMineCount = 0,
    this.dmTheirsCount = 0,
  });
  final User user;
  final ProfileLook look;

  /// How long you and they have been in calls together (null on your own card, or from an older server).
  final Duration? callTimeTogether;
  final List<ComRank> comRanks;

  /// Their separate player card in COM; null when COM shows [look].
  final ComCard? comCard;

  /// The banner they picked for their COM profile (ui/com_banners.dart); null: [comBannerAuto].
  final String? comBanner;

  /// The one that shows without a pick: of the card they wear in COM, if it's theirs. Null: the plain one.
  final String? comBannerAuto;

  /// Those you can put up, on your own profile: of the cards that are yours, and those you collected. The owners and
  /// Destinova's admins have them all ([CardAccess.all]).
  final Set<String> comBanners;
  final bool canManageHistory;
  final List<GameTime>? gameHistory;

  /// Messages in your DM with them: yours and theirs.
  final int dmMineCount;
  final int dmTheirsCount;

  /// The Twitch and YouTube channels they linked and chose to show.
  final List<LinkedChannel> channels;

  /// The app versions they last used, newest first: only sent to Destinova's owners and admins (null for anyone else).
  final List<AppSeen>? apps;

  /// The badges they chose to show: 'admin' (one of Destinova's admins), 'developer' (given by an owner), 'tester'
  /// (one of the app's testers) and 'supporter' (subscribed or given by an admin).
  final List<String> badges;
  final DateTime joinedAt;

  /// When they joined the server the card was opened in (null outside a server).
  final DateTime? serverJoinedAt;
  final List<GroupSummary> mutualServers;
  final List<User> mutualFriends;

  /// 'friends', 'incoming' (they asked you), 'outgoing' (you asked them) or null.
  final String? friend;
  final bool blocked;

  /// You restricted them: their DM goes to Restricted (Privacy & Security), and they can't see your status.
  final bool restricted;
  factory Profile.fromJson(Map<String, dynamic> json) {
    final user = json['user'] as Map<String, dynamic>;
    return Profile(
      comRanks: ComRank.list(json['comRanks']),
      comCard: ComCard.maybe(json['comCard']),
      comBanner: json['comBanner'] as String?,
      comBannerAuto: json['comBannerAuto'] as String?,
      comBanners: {...?(json['comBanners'] as List?)?.whereType<String>()},
      canManageHistory: json.containsKey('gameHistory'),
      gameHistory: (json['gameHistory'] as List?)
          ?.map((game) => GameTime.fromJson(game as Map<String, dynamic>))
          .toList(),
      user: User.fromJson(user),
      look: ProfileLook.fromJson(user),
      joinedAt: DateTime.fromMillisecondsSinceEpoch((user['joinedAt'] as num).toInt()),
      serverJoinedAt: switch (json['serverJoinedAt']) {
        final num ms => DateTime.fromMillisecondsSinceEpoch(ms.toInt()),
        _ => null,
      },
      mutualServers: [
        for (final g in json['mutualServers'] as List) GroupSummary(g['id'] as String, g['name'] as String, false, icon: g['icon'] as String?),
      ],
      mutualFriends: [for (final u in json['mutualFriends'] as List) User.fromJson(u as Map<String, dynamic>)],
      friend: json['friend'] as String?,
      blocked: json['blocked'] == true,
      restricted: json['restricted'] == true,
      badges: [for (final b in (user['badges'] as List?) ?? const []) b as String],
      channels: LinkedChannel.listFrom(user['channels']),
      apps: switch (json['apps']) {
        final List list => [for (final a in list) AppSeen.fromJson(a as Map<String, dynamic>)],
        _ => null,
      },      callTimeTogether: switch (json['callTimeTogether']) {
        final num ms => Duration(milliseconds: ms.toInt()),
        _ => null,
      },
      dmMineCount: ((json['dmMessages'] as Map?)?['mine'] as num?)?.toInt() ?? 0,
      dmTheirsCount: ((json['dmMessages'] as Map?)?['theirs'] as num?)?.toInt() ?? 0,
    );
  }
}

/// An app someone used: its platform ('windows', 'android', 'ios' or 'browser'), version name (null for apps from
/// before they sent it) and build number, and when they last used it.
class AppSeen {
  AppSeen(this.platform, this.version, this.build, this.lastAt);
  final String platform;
  final String? version;
  final int? build;
  final DateTime lastAt;
  factory AppSeen.fromJson(Map<String, dynamic> json) => AppSeen(
    json['platform'] as String,
    json['version'] as String?,
    (json['build'] as num?)?.toInt(),
    DateTime.fromMillisecondsSinceEpoch((json['lastAt'] as num).toInt()),
  );
}

/// A DM with one person, or a group chat with a few friends.
/// Someone calling you in a DM or group chat.
class IncomingCall {
  IncomingCall(this.chatId, this.title, this.isGroup, this.fromId, this.fromName);
  final String chatId;
  final String title;
  final bool isGroup;
  final String fromId;
  final String fromName;
  factory IncomingCall.fromJson(Map<String, dynamic> json) {
    final from = json['from'] as Map<String, dynamic>;
    return IncomingCall(
      json['chatId'] as String,
      json['title'] as String,
      json['isGroup'] == true,
      from['id'] as String,
      from['username'] as String,
    );
  }
}

class DmChat {
  DmChat({
    required this.id,
    required this.isGroup,
    required this.title,
    required this.name,
    required this.ownerId,
    required this.isOwner,
    required this.members,
    required this.channelId,
    required this.unread,
    this.lastText,
    this.lastAt,
    this.lastKind,
    this.lastFrom,
    this.lastFromName,
    this.lastMine = false,
    this.inCall = const [],
    this.streak = 0,
  });
  final String id;
  final bool isGroup;

  /// A DM's streak: days in a row you both talked in it, from 3 on; 0 when it isn't shown. Only the two of you see it.
  final int streak;

  /// Who's in this conversation's call right now.
  final List<User> inCall;

  /// What the list shows: the other person's name in a DM; the chat's name (or its people) in a group chat.
  final String title;
  final String? name;
  final String ownerId;
  final bool isOwner;
  final List<User> members;
  final String channelId;
  final int unread;
  final String? lastText;
  final int? lastAt;

  /// Set when the newest line is one the server wrote rather than a message: 'call' for a call's.
  final String? lastKind;
  final String? lastFrom;

  /// The name [lastFrom] shows (their display name), if they chose one.
  final String? lastFromName;
  final bool lastMine;

  User? other(String myId) => members.where((m) => m.id != myId).firstOrNull;

  /// This conversation with nothing unread (it was just opened).
  DmChat read() => withUnread(0);

  DmChat withUnread(int unread) => DmChat(
    id: id,
    isGroup: isGroup,
    title: title,
    name: name,
    ownerId: ownerId,
    isOwner: isOwner,
    members: members,
    channelId: channelId,
    unread: unread,
    lastText: lastText,
    lastAt: lastAt,
    lastKind: lastKind,
    lastFrom: lastFrom,
    lastFromName: lastFromName,
    lastMine: lastMine,
    inCall: inCall,
    streak: streak,
  );

  factory DmChat.fromJson(Map<String, dynamic> json) {
    final last = json['last'] as Map<String, dynamic>?;
    return DmChat(
      id: json['id'] as String,
      isGroup: json['kind'] == 'group',
      title: json['title'] as String,
      name: json['name'] as String?,
      ownerId: json['ownerId'] as String,
      isOwner: json['isOwner'] == true,
      members: [for (final m in json['members'] as List) User.fromJson(m as Map<String, dynamic>)],
      channelId: json['channelId'] as String,
      unread: (json['unread'] as num?)?.toInt() ?? 0,
      lastText: last == null ? null : (last['deleted'] == true ? 'Message deleted' : last['text'] as String?),
      lastAt: (last?['at'] as num?)?.toInt(),
      lastKind: last?['kind'] as String?,
      lastFrom: last?['username'] as String?,
      lastFromName: last?['displayName'] as String?,
      lastMine: last?['mine'] == true,
      inCall: [for (final u in (json['inCall'] as List? ?? [])) User.fromJson(u as Map<String, dynamic>)],
      streak: (json['streak'] as num?)?.toInt() ?? 0,
    );
  }
}

/// What a link in a message shows: the page's title, description and picture, and for well-known sites (YouTube,
/// Twitch, Spotify…) their name and colour.
class LinkPreview {
  LinkPreview({
    required this.url,
    required this.site,
    this.brand,
    this.color,
    this.title,
    this.author,
    this.description,
    this.image,
    this.icon,
    this.large = false,
    this.video = false,
    this.imageOnly = false,
  });
  final String url;
  final String site;
  final String? brand;
  final int? color;
  final String? title;
  final String? author;
  final String? description;
  final String? image; // a path on the server
  final String? icon;
  final bool large;
  final bool video;
  final bool imageOnly;

  factory LinkPreview.fromJson(Map<String, dynamic> j) {
    final hex = j['color'] as String?;
    final color = hex != null && RegExp(r'^#[0-9a-fA-F]{6}$').hasMatch(hex)
        ? 0xFF000000 | int.parse(hex.substring(1), radix: 16)
        : null;
    return LinkPreview(
      url: j['url'] as String,
      site: j['site'] as String? ?? '',
      brand: j['brand'] as String?,
      color: color,
      title: j['title'] as String?,
      author: j['author'] as String?,
      description: j['description'] as String?,
      image: j['image'] as String?,
      icon: j['icon'] as String?,
      large: j['large'] == true,
      video: j['video'] == true,
      imageOnly: j['imageOnly'] == true,
    );
  }

  /// As it came from the server, to keep it on the device ([LinkPreview.fromJson] reads it).
  Map<String, dynamic> toJson() => {
    'url': url,
    'site': site,
    'brand': ?brand,
    if (color case final color?) 'color': '#${(color & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}',
    'title': ?title,
    'author': ?author,
    'description': ?description,
    'image': ?image,
    'icon': ?icon,
    if (large) 'large': true,
    if (video) 'video': true,
    if (imageOnly) 'imageOnly': true,
  };
}

/// What an invite link leads to.
class InviteInfo {
  InviteInfo({
    required this.code,
    required this.groupId,
    required this.name,
    required this.members,
    required this.joined,
    this.icon,
    this.banner,
    this.online,
    this.button = const InviteButton(),
  });
  final String code;
  final String groupId;
  final String name;
  final int members;
  final bool joined;

  /// How many of its members are online (null: a server from before this).
  final int? online;

  /// How the server's owner styled the button on its invite cards.
  final InviteButton button;

  /// The server's icon and banner versions, if it has them (servers from before banners send neither).
  final String? icon;
  final String? banner;
  factory InviteInfo.fromJson(Map<String, dynamic> j) => InviteInfo(
    code: j['code'] as String,
    groupId: j['groupId'] as String,
    name: j['name'] as String,
    members: (j['members'] as num).toInt(),
    joined: j['joined'] == true,
    icon: j['icon'] as String?,
    banner: j['banner'] as String?,
    online: (j['online'] as num?)?.toInt(),
    button: InviteButton.fromJson(j['button']),
  );
}

/// The button on a server's invite cards: its [color] (0xRRGGBB; null: the app's accent) and [effect] ('' none,
/// 'shine', 'pulse', 'glow' or 'rainbow').
class InviteButton {
  const InviteButton({this.color, this.effect = ''});
  final int? color;
  final String effect;

  static const effects = {'': 'None', 'shine': 'Shine', 'pulse': 'Pulse', 'glow': 'Glow', 'rainbow': 'Rainbow'};

  factory InviteButton.fromJson(Object? j) => j is Map<String, dynamic>
      ? InviteButton(
          color: (j['color'] as num?)?.toInt(),
          effect: effects.containsKey(j['effect']) ? j['effect'] as String : '',
        )
      : const InviteButton();

  Map<String, Object?> toJson() => {'color': color, 'effect': effect};
}

/// A soundboard sound someone played in the room lately.
class SoundPlay {
  SoundPlay(this.id, this.name, this.emoji, this.url, this.by, this.age);

  /// This play's own id (each play of a sound has a new one), so an app plays it once.
  final String id;
  final String name;
  final String emoji;
  final String url;
  final User by;

  /// How long ago it was played, by the server's clock, when the answer was made.
  final Duration age;
}

/// The soundboard sounds played in a voice room lately, and the mark to wait on for the next.
class RoomSounds {
  RoomSounds({required this.mark, this.soundboard = const []});
  final String mark;

  /// Soundboard sounds played in the room in the last few seconds.
  final List<SoundPlay> soundboard;

  factory RoomSounds.fromJson(Map<String, dynamic> json, String baseUrl) {
    final base = baseUrl.replaceAll(RegExp(r'/$'), '');
    return RoomSounds(
      mark: json['mark'] as String? ?? '',
      soundboard: [
        for (final p in (json['soundboard'] as List? ?? []).cast<Map<String, dynamic>>())
          SoundPlay(
            p['id'] as String,
            p['name'] as String? ?? '',
            p['emoji'] as String? ?? '🔊',
            base + (p['url'] as String? ?? ''),
            User.fromJson(p['by'] as Map<String, dynamic>),
            Duration(milliseconds: ((json['now'] as num? ?? 0) - (p['at'] as num? ?? 0)).toInt()),
          ),
      ],
    );
  }
}

/// A GIF in the picker: a small moving preview, and the link that's sent.
/// Your favourite GIFs, newest first, and the folders you named for them.
class FavouriteGifs {
  const FavouriteGifs(this.folders, this.gifs);
  final List<GifFolder> folders;
  final List<FavouriteGif> gifs;

  static const empty = FavouriteGifs([], []);

  FavouriteGif? of(String url) => gifs.where((g) => g.url == url).firstOrNull;

  factory FavouriteGifs.fromJson(Map<String, dynamic> json) => FavouriteGifs(
    [
      for (final f in json['folders'] as List? ?? [])
        GifFolder((f as Map<String, dynamic>)['id'] as String, f['name'] as String),
    ],
    [
      for (final g in json['gifs'] as List? ?? [])
        FavouriteGif(
          (g as Map<String, dynamic>)['url'] as String,
          g['preview'] as String? ?? g['url'] as String,
          g['title'] as String? ?? '',
          g['folder'] as String?,
          tile: switch (g['tile']) {
            {'path': final String path, 'width': final int width, 'height': final int height} =>
              GifTile(path, width, height),
            _ => null,
          },
        ),
    ],
  );
}

class GifFolder {
  const GifFolder(this.id, this.name);
  final String id;
  final String name;
}

class FavouriteGif {
  const FavouriteGif(this.url, this.preview, this.title, this.folder, {this.tile});
  final String url;
  final String preview;
  final String title;
  final String? folder;
  final GifTile? tile; // of a big one, on servers that make them
}

/// A small moving copy of a GIF [width] by [height], for the picker: [pixels] wide.
class GifTile {
  const GifTile(this.path, this.width, this.height);
  static const pixels = 480;
  final String path;
  final int width;
  final int height;
}

/// A Critical Ops player, as /search shows them: totals over every season, and this season's ranked.
class CopsPlayer {
  CopsPlayer.fromJson(Map<String, dynamic> json)
    : name = json['name'] as String? ?? '',
      level = (json['level'] as num?)?.toInt() ?? 0,
      accountAge = json['accountAge'] as String?,
      banned = json['banned'] != null,
      bannedForGood = (json['banned'] as Map?)?['permanent'] == true,
      banDaysLeft = ((json['banned'] as Map?)?['daysLeft'] as num?)?.toInt() ?? 0,
      clanName = (json['clan'] as Map?)?['name'] as String?,
      clanTag = (json['clan'] as Map?)?['tag'] as String?,
      season = (json['season'] as num?)?.toInt(),
      ranked = _ints(json['ranked']),
      seasonRanked = _ints(json['seasonRanked']),
      total = _ints(json['total']);

  static Map<String, int> _ints(Object? json) => {
    for (final e in (json as Map? ?? {}).entries) e.key as String: (e.value as num?)?.toInt() ?? 0,
  };

  final String name;
  final int level;
  final String? accountAge;
  final bool banned;
  final bool bannedForGood;
  final int banDaysLeft;
  final String? clanName;
  final String? clanTag;
  final int? season;

  /// rank, highestRank, mmr, wins, losses, placementLeft, elitePosition.
  final Map<String, int> ranked;

  /// This season's ranked kills, deaths, assists (empty from servers before it was added).
  final Map<String, int> seasonRanked;

  /// kills, deaths, assists, wins, losses.
  final Map<String, int> total;
}

class Gif {
  Gif(this.id, this.title, this.url, this.preview);
  final String id;
  final String title;
  final String url;
  final String preview;

  factory Gif.fromJson(Map<String, dynamic> json) => Gif(
    json['id'] as String,
    json['title'] as String? ?? '',
    json['url'] as String,
    json['preview'] as String,
  );
}

/// Which requests go over the kept connection: only reads, unless said otherwise.
enum _Reuse {
  reads,

  /// This write too, but it's never sent again: one more could undo what came after it.
  once,

  /// This write too, and like a read it's sent again when the kept connection turned out to be gone: a second one
  /// changes nothing.
  again,
}

/// A connection several requests share (see Api._keptConnection). Closed once it's retired and the last request on it
/// has ended: closing it earlier would cut the others off.
class _KeptConnection {
  _KeptConnection(this.client);
  final http.Client client;
  DateTime lastUsed = DateTime.now();
  int _users = 0;
  int _uses = 0;
  bool _retired = false;

  /// Whether an earlier request went over it (so a failure may be the old connection's, not the network's).
  bool get usedBefore => _uses > 1;

  void use(DateTime now) {
    lastUsed = now;
    _users++;
    _uses++;
  }

  void done() {
    if (_users > 0) _users--;
    if (_retired && _users == 0) client.close();
  }

  void retire() {
    _retired = true;
    if (_users == 0) client.close();
  }
}
