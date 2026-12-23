import 'dart:async';
import 'dart:io' show File;
import 'dart:math' show min;
import 'dart:ui' as ui;

import 'package:destinova/api.dart';
import 'package:destinova/card_access.dart';
import 'package:destinova/com.dart';
import 'package:destinova/l10n/language.dart';
import 'package:destinova/main.dart';
import 'package:destinova/state.dart';
import 'package:destinova/ui/call_banner.dart';
import 'package:destinova/ui/card_styles.dart';
import 'package:destinova/ui/com_emblem.dart';
import 'package:destinova/ui/com_recap_motion.dart';
import 'package:destinova/ui/com_view.dart';
import 'package:destinova/ui/chat_view.dart';
import 'package:destinova/ui/game_overlay.dart' show GameChat;
import 'package:destinova/ui/profile_banner.dart';
import 'package:destinova/ui/home_screen.dart' show channelIcon, channelLabel;
import 'package:destinova/ui/theme.dart';
import 'package:destinova/ui/unsaved_work.dart';
import 'package:destinova/ui/window_active.dart' show windowActive, windowShown;
import 'package:flutter/services.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _guest = {'id': 'other', 'username': 'Echo#1234'};
const _me = {'id': 'me', 'username': 'Scout#4567'};
const _party = [
  _me,
  _guest,
  {'id': 'nova', 'username': 'Nova#7729'},
  {'id': 'ace', 'username': 'Ace#1477'},
  {'id': 'zen', 'username': 'Zen#6731'},
];
const _offer = {'id': 'offer42', 'size': 1, 'mode': 'Elimination', 'accepted': 0, 'seconds': 20, 'maps': []};
const _maps = [
  {'name': 'Impasse', 'votes': 0},
  {'name': 'Overhaul', 'votes': 0},
  {'name': 'Warehouse', 'votes': 0},
];
const _match = {
  'id': 'game',
  'closeVote': {'a': 0, 'b': 0, 'needed': 1, 'voted': false},
  'size': 1,
  'team': 'A',
  'captain': true,
  'players': [
    {..._me, 'captain': true, 'team': 'A'},
    {..._guest, 'captain': true, 'team': 'B'},
  ],
  'room': {'id': 'room', 'name': 'Team A'},
};

Map<String, dynamic> _finalBoard(int size, {bool won = true}) {
  const handles = ['Scout', 'Nova', 'Ace', 'Zen', 'Blaze', 'Echo', 'Orion', 'Luna', 'Atlas', 'Iris'];
  return {
    'size': size,
    'matchId': 'game',
    'outcome': won ? 'win' : 'loss',
    'map': size == 1 ? 'Warehouse' : 'Castello',
    'mode': size == 1 ? 'Elimination' : 'Tournament',
    'team': 'A',
    'firstTeam': 'B',
    'scores': won ? [8, 13] : [13, 8],
    'rating': won ? 1216 : 1184,
    'delta': won ? 16 : -16,
    'performance': won ? 2 : -2,
    'kills': 21,
    'deaths': 12,
    'assists': 7,
    'damage': 2300,
    'scoreboard': [
      for (final (i, name) in handles.indexed)
        if (i % 5 < size)
          {
            'id': i == 0
                ? 'me'
                : i == 5
                ? 'other'
                : 'p$i',
            'username': '$name#1234',
            'gameName': name,
            'team': i < 5 ? 'A' : 'B',
            'kills': 21 - i,
            'deaths': 12 + i,
            'assists': 7 - i % 6,
            'damage': 2300 - 129 * i,
            'delta': (i < 5) == won ? 16 : -16,
          },
    ],
  };
}

class _Api extends Api {
  int? games; // won in every mode
  _Api() : super('http://test', token: 'test');
  final calls = <Map<String, dynamic>?>[];
  bool admin = false, readyCheck = true, seenInvite = false, shownInvite = false;
  bool pending = false, paused = false;
  final claims = <String>{};
  String? equipped, viewed;
  int missionReads = 0;
  bool failMissions = false;

  /// With missions whose XP is still to claim: what was claimed, by mission and day.
  bool unclaimed = false;
  final xpClaims = <(String, int?)>[];
  Completer<void>? readGate, writeGate;

  @override
  Future<List<Map<String, dynamic>>> comTickets(String groupId, {int? close, int? before}) async => [
    if (!admin)
      {
        'id': 3, 'target': 'other', 'username': 'Echo', 'reporter': 'Scout', 'proof': 'My old report', 'closed': true,
        'game': {'size': 5, 'at': 1750000000000, 'id': 'game'},
      }
    else if (close != 7)
      {
        'id': 7, 'target': 'other', 'username': 'Echo', 'reporter': 'Scout', 'proof': 'Clip at 00:45',
        'reason': 'teamkill',
        'game': {'size': 5, 'at': 1750000000000, 'id': 'game'},
      },
  ];

  /// What the open report's game was like: over, still played, or not known by this server (null).
  Map<String, dynamic>? about = {
    'target': {..._guest, 'gameName': 'EchoGame'},
    'reporter': _me,
    'game': {'size': 5, 'at': 1750000000000, 'id': 'game', 'map': 'Castello'},
    'live': false,
    'result': _finalBoard(5, won: false),
  };
  int aboutReads = 0;

  @override
  Future<ComReport> comReportAbout(String groupId, String channelId) async {
    aboutReads++;
    if (about == null) throw ApiException(404, 'Not found');
    return ComReport.fromJson(about!);
  }

  final staffCalls = <Map<String, dynamic>>[];
  final logReads = <(String, String, int?)>[];
  bool watching = false, staffGame = true;
  Map<String, dynamic>? boost;

  @override
  Future<Map<String, dynamic>> comStaff(String groupId, [Map<String, dynamic>? action]) async {
    if (action != null) staffCalls.add(action);
    if (action?['action'] == 'join') watching = true;
    if (action?['action'] == 'close') staffGame = false;
    if (action?['action'] == 'boost') boost = {'elo': action!['elo'], 'xp': action['xp'], 'until': 1750000000000};
    if (action?['action'] == 'endBoost') boost = null;
    final team = [
      for (final (i, p) in [..._party, ..._party].indexed)
        {...p, 'id': 'p$i', 'team': i < 5 ? 'A' : 'B', 'rating': 1000 + i, 'gameName': 'A long game name', 'joined': i != 3},
    ];
    return {
      'canClose': true,
      'canBoost': true,
      'boost': boost,
      'christmas': christmas,
      'paused': false,
      'day': {'found': 9, 'ended': 7, 'cancelled': 2},
      'queue': [
        {
          'size': 2,
          'started': 1750000000000,
          'players': [
            {..._guest, 'rating': 1234, 'gameName': 'Echo'},
          ],
        },
      ],
      'timeouts': [
        {..._guest, 'until': 1750000000000, 'reason': 'toxicity'},
      ],
      'games': [
        if (staffGame)
          {
            'id': 'aaaa1111-long',
            'size': 5,
            'created': 1750000000000,
            'map': 'Castello',
            'stage': 'playing',
            'scores': [3, 5],
            'maps': [],
            'lobby': 'ABCD',
            'votes': {'a': 1, 'b': 0, 'needed': 3},
            'rooms': [
              {'team': 'A', 'id': 'com-a', 'name': 'A'},
              {'team': 'B', 'id': 'com-b', 'name': 'B'},
            ],
            'watchers': [if (watching) _me],
            'watching': watching,
            'playing': false,
            'players': team,
          },
      ],
    };
  }

  /// Holds the log's older entries back.
  Completer<void>? logWait;

  @override
  Future<Map<String, dynamic>> comStaffLog(String groupId, {String topic = 'all', String search = '', int? before}) async {
    logReads.add((topic, search, before));
    if (before != null) await logWait?.future;
    Map<String, dynamic> row(int id, String kind, [Map<String, dynamic> more = const {}]) => {
      'id': id, 'at': 1750000000000, 'kind': kind, ...more,
    };
    return {
      'more': before == null,
      'canCorrect': canCorrect,
      'events': before != null
          ? [row(1, 'found', {'size': 1, 'matchId': 'old-game'})]
          : [
              if (cancelled)
                row(32, 'cancelled', {
                  'why': 'expired', 'size': 5, 'matchId': 'cccc3333-long',
                  'players': [{..._guest, 'team': 'B', 'rating': 1014}], 'waiting': [_guest],
                }),
              if (corrected)
                row(31, 'result', {
                  'actor': _me, 'winner': 'B', 'left': 'A', 'size': 5, 'scores': [1, 13], 'matchId': 'bbbb2222-long',
                  'players': [{..._guest, 'team': 'B', 'rating': 1016, 'delta': 16}],
                }),
              row(30, 'close', {'actor': _me, 'reason': 'toxicity', 'note': 'Fighting', 'matchId': 'aaaa1111-long', 'size': 5}),
              row(29, 'ended', {
                'why': 'won', 'winner': 'A', 'size': 1, 'matchId': 'bbbb2222-long', 'map': 'Warehouse', 'scores': [7, 2],
                'players': [
                  {..._me, 'team': 'A', 'rating': 1016, 'delta': 16, 'kills': 9, 'deaths': 2, 'assists': 0, 'damage': 900},
                  {'id': null, 'username': null, 'team': 'B', 'rating': 984, 'delta': -16},
                ],
              }),
              row(28, 'account', {'target': _guest, 'name': 'EchoGame'}),
            ],
    };
  }

  bool canCorrect = true, corrected = false, cancelled = false;

  /// Whether the game has a result to void.
  bool voidable = false;
  int? resultError;
  final resultCalls = <Map<String, dynamic>>[];

  @override
  Future<Map<String, dynamic>> comResult(String groupId, Map<String, dynamic> body) async {
    resultCalls.add(body);
    if (resultError case final status?) throw ApiException(status, '');
    if (body['confirm'] != null) {
      corrected = true;
      return {'applied': true};
    }
    final players = [
      for (var i = 0; i < 9; i++)
        {
          'id': 'p$i', 'username': 'Player with a long name#$i', 'gameName': 'A long game name', 'team': i < 5 ? 'A' : 'B',
          'kills': i == 0 ? 3 : null, 'deaths': null, 'assists': null, 'damage': null,
        },
      {'id': null, 'username': null, 'team': 'B', 'kills': null, 'deaths': null, 'assists': null, 'damage': null},
    ];
    if (body['void'] == true) {
      return {
        'version': 'v2',
        'changes': [
          for (final (i, p) in players.take(9).indexed)
            {'id': p['id'], 'username': p['username'], 'size': 5, 'before': i < 5 ? 1016 : 984, 'after': 1000},
        ],
      };
    }
    if (body['winner'] == null) {
      return {
        'id': body['matchId'], 'size': 5, 'map': 'Bureau', 'winner': null, 'left': false, 'scores': [], 'players': players,
        'rated': voidable, 'voided': false,
      };
    }
    return {
      'version': 'v1',
      'changes': [
        for (final p in players.take(9))
          {...p, 'before': 1000, 'after': p['team'] == body['winner'] ? 1016 : 968},
      ],
    };
  }

  @override
  Future<String?> comReport(String groupId, String target, String game, String proof, String reason) async {
    calls.add({'target': target, 'game': game, 'proof': proof, 'reason': reason});
    return 'report7';
  }

  @override
  Future<DmChat> startDm(List<String> userIds, {String? name, bool group = false}) async => DmChat(
    id: 'dm-${userIds.single}',
    isGroup: false,
    title: 'Echo',
    name: null,
    ownerId: 'me',
    isOwner: false,
    members: [User('me', 'Scout#4567'), User('other', 'Echo#1234')],
    channelId: 'dm-channel',
    unread: 0,
  );

  int friendReads = 0;
  bool failFriends = false;
  List<Map<String, dynamic>> friendRows = [
    {'id': 'zen', 'username': 'Zen#6731', 'status': 'offline', 'member': true},
    {'id': 'ace', 'username': 'Ace#1477', 'status': 'idle', 'member': true},
    {'id': 'nova', 'username': 'Nova#7729', 'status': 'online', 'member': true, 'activity': 'party', 'party': 3},
    {'id': 'other', 'username': 'Echo#1234', 'status': 'online', 'member': true, 'activity': 'queue', 'size': 5},
    {'id': 'orion', 'username': 'Orion#2222', 'status': 'dnd', 'member': true, 'activity': 'match', 'size': 2, 'score': [8, 5]},
  ];

  @override
  Future<List<ComFriend>> comFriends(String groupId) async {
    friendReads++;
    if (failFriends) throw ApiException.unreachable();
    return [for (final f in friendRows) ComFriend.fromJson(f)];
  }

  @override
  Future<List<ComOpponent>> comOpponents(String groupId) async => [
    ComOpponent(User('third', 'Nova#1111'), [
      {'size': 2, 'at': 1750000000000, 'id': 'older'},
    ]),
    ComOpponent(User('other', 'Echo#1234'), [
      {'size': 5, 'at': 1750000000000, 'id': 'game'},
    ]),
  ];

  /// How long someone's COM profile takes.
  Duration? profileWait;

  @override
  Future<ComMemberStats> comProfile(String groupId, String id) async {
    viewed = id;
    if (profileWait case final wait?) await Future<void>.delayed(wait);
    return ComMemberStats.fromJson({
      if (result != null)
        'encounters': [
          {'size': 5, 'at': 1750000000000, 'id': 'game'},
        ],
      'queues': [
        for (final size in [5, 2, 1])
          {'size': size, 'rating': 1427, 'title': 'Legend', 'wins': 6, 'losses': 2, 'place': 4},
      ],
      'history': [
        {'size': 5, 'rating': 1427, 'outcome': 'win', 'kills': 20, 'delta': 14, 'ended': 1750000000000},
      ],
    });
  }

  @override
  Future<ComMissions> comMissions(String groupId, [Map<String, dynamic>? action]) async {
    if (action == null) {
      missionReads++;
      if (readGate != null) await readGate!.future;
      if (failMissions) throw ApiException.unreachable();
    } else if (writeGate != null) {
      await writeGate!.future;
    }
    if (action?['action'] == 'claim') claims.add(action!['reward'] as String);
    if (action?['action'] == 'equip') equipped = action!['reward'] as String;
    if (action?['action'] == 'xp') xpClaims.add((action!['mission'] as String, action['day'] as int?));
    final today = DateTime.now().millisecondsSinceEpoch ~/ Duration.millisecondsPerDay;
    int taken(String id, [int? day]) => xpClaims.contains((id, day)) ? 1 : 0;
    const values = {
      'games': [12, 1, 10, 50],
      'wins': [7, 1, 5, 25],
      'streak': [3, 2, 3, 5],
      'best': [12, 5, 10, 20],
      'kills': [76, 10, 100, 500],
      'assists': [13, 3, 20, 75],
      'damage': [8400, 1000, 10000, 50000],
      'elo': [1088, 1050, 1150, 1300],
      'modes': [2, 1, 2, 3],
    };
    return ComMissions.fromJson({
      'xp': 1500 + (unclaimed ? 100 * taken('kills') + 25 * taken('wins', today) + 20 * taken('games', today - 1) : 0),
      'level': 5,
      'xpPerTier': 100,
      if (equipped != null) 'profile': {'cardStyle': equipped},
      'missions': [
        for (final e in values.entries)
          {
            'id': e.key,
            'value': e.value.first,
            'targets': e.value.sublist(1),
            'completed': e.value.skip(1).where((n) => e.value.first >= n).length,
            if (unclaimed && e.key == 'kills') 'claimed': taken('kills'),
          },
      ],
      if (unclaimed) ...{
        'nextDaily': 5 * 3600 + 750,
        'daily': [
          for (final (id, day, value, target, xp) in [
            ('wins', today, 2, 2, 25),
            ('damage', today, 1200, 5000, 20),
            ('games', today - 1, 3, 3, 20),
          ])
            if (day == today || taken(id, day) == 0)
              {
                'id': id, 'day': day, 'value': value, 'targets': [target], 'xp': xp,
                'completed': value >= target ? 1 : 0, 'claimed': taken(id, day),
              },
        ],
      },
      'rewards': [
        for (final (i, name) in [
          'tide', 'dune', 'ascent', 'temple', 'neon', 'storm', 'frost', 'orbit', 'eclipse', 'glass',
        ].indexed)
          {
            'id': 'com-$name',
            'xp': [200, 400, 600, 900, 1200, 1600, 2000, 2500, 3000, 3500][i],
            'level': i + 1,
            'claimed': claims.contains('com-$name'),
            'equipped': equipped == 'com-$name',
          },
      ],
      'peak': 1088,
      'divisions': [
        for (final (i, title) in ComEmblem.titles.indexed)
          {
            'title': title,
            'elo': comRanks[min(i, comRanks.length - 1)].elo,
            if (title == comTopRank) 'top': 100,
            if (i > 1) 'id': 'com-${title.toLowerCase()}',
            'claimed': claims.contains('com-${title.toLowerCase()}'),
            'equipped': equipped == 'com-${title.toLowerCase()}',
          },
      ],
    });
  }

  final adminCalls = <Map<String, dynamic>>[];
  String? targetRole;
  int? targetUntil;
  bool staff = false;
  @override
  Future<Map<String, dynamic>> comAdmin(String groupId, Map<String, dynamic> action) async {
    adminCalls.add(action);
    if (action['action'] == 'inspect') {
      return {
        'admin': targetRole == 'admin',
        'role': targetRole,
        'until': ?targetUntil,
        if (targetUntil != null) 'reason': 'toxicity',
        'offences': [
          {'reason': 'teamkill', 'steps': [30, 120, 720, 1440, 4320, 10080], 'count': 1},
          {'reason': 'toxicity', 'steps': [30, 120, 720, 1440, 4320, 10080], 'count': 0},
        ],
        'queues': [
          for (final size in [5, 2, 1]) {'size': size, 'title': 'Unranked', 'rating': 1000, 'wins': 0, 'losses': 0},
        ],
        'games': [
          {
            'id': 'g1',
            'size': 2,
            'map': 'Raid',
            'outcome': 'win',
            'ended': 1750000000000,
            'scores': [9, 3],
          },
        ],
      };
    }
    if (action['confirm'] == 'version') return {'applied': true};
    return {
      'version': 'version',
      if (action['action'] == 'timeout') ...{'minutes': action['minutes'] ?? 120, 'offence': 2},
      'games': action['reverse'] == true ? 21 : 0,
      'changes': [
        {..._guest, 'size': 1, 'before': 1020, 'after': 1000},
        {..._me, 'size': 1, 'before': 980, 'after': 1000},
      ],
    };
  }

  int? queued, secondsLeft = 300, range = 100;
  int waiting = 0;
  int? fill;
  int partyUnread = 0;
  bool failing = false;
  bool invite = false, guest = false;
  Map<String, dynamic>? match, result, roomNotice, offer;
  bool hosted = false, fullParty = false;
  // What the server answers to starting a search, if it refuses.
  ApiException? refusal, answerFailure;
  final profiles = <String>[];
  String? peerStyle;
  ComCard? comCard, peerComCard;
  String? comBanner, peerComBanner;

  /// The banners that are yours, and the ones the server gives without a pick.
  Set<String> comBanners = {};
  String? comBannerAuto, peerComBannerAuto;
  Map<String, dynamic>? christmas;

  @override
  Future<String?> setComBanner(String groupId, String? banner) async {
    calls.add({'comBanner': banner});
    return comBanner = banner;
  }

  @override
  Future<ComCard?> setComCard(String groupId, {String? style, bool? keepBannerEffect, bool same = false}) async {
    calls.add({'comStyle': style, 'cover': keepBannerEffect, 'same': same});
    return comCard = same ? null : ComCard(style, keepBannerEffect ?? false);
  }

  @override
  Future<Profile> profile(String userId, {String? serverId}) async {
    profiles.add(userId);
    final i = _party.indexWhere((p) => p['id'] == userId);
    final style = (userId == 'other' ? peerStyle : null) ?? ['sakura', 'ocean', 'forest', 'midnight', 'sunset'][i];
    return Profile(
      user: User(userId, _party[i]['username']!),
      joinedAt: DateTime(2026),
      mutualFriends: [],
      mutualServers: [],
      friend: null,
      blocked: false,
      look: ProfileLook(cardStyle: style, banner: bannerVersion),
      comCard: userId == 'me' ? comCard : userId == 'other' ? peerComCard : null,
      comBanner: userId == 'me' ? comBanner : userId == 'other' ? peerComBanner : null,
      comBannerAuto: userId == 'me' ? comBannerAuto : userId == 'other' ? peerComBannerAuto : null,
      comBanners: userId == 'me' ? {...comBanners, ...?(christmas?['banners'] as List?)?.cast<String>()} : const {},
    );
  }

  String? bannerVersion;
  int historyReads = 0, officialReads = 0;
  bool rated = false, noHistory = false;
  @override
  Future<CopsPlayer> copsPlayer(String name) async {
    officialReads++;
    return CopsPlayer.fromJson({
      'name': name,
      'level': 78,
      'clan': {'name': 'Legends', 'tag': 'LEG'},
      'season': 14,
      'ranked': {'rank': 5, 'highestRank': 6, 'mmr': 1670, 'wins': 28, 'losses': 12},
      'seasonRanked': {'kills': 623, 'deaths': 411, 'assists': 188},
      'total': {'kills': 4321, 'deaths': 3000, 'assists': 1570, 'wins': 187, 'losses': 145},
    });
  }

  String? gameName;
  bool partyVoice = true;
  int cooldown = 0;
  String? timeoutReason, timeoutPlayer;
  final readChannels = <String>[];
  final sent = <(String, String)>[];
  // What others wrote in the open chat, and how far the app said you've seen it.
  final written = <ChatMessage>[];
  final seen = <(String, int)>[];

  void write(int seq) => written.add(
    ChatMessage(
      id: 'm$seq',
      seq: seq,
      userId: 'other',
      username: 'Echo#1234',
      mine: false,
      text: 'Message $seq',
      at: DateTime.now(),
    ),
  );

  @override
  Future<void> markRead(String channelId, int seq) async => seen.add((channelId, seq));

  @override
  Future<ChatMessage> sendMessage(
    String channelId,
    String text, {
    String? replyTo,
    String? pictureId,
    List<String> morePictureIds = const [],
    bool forwarded = false,
    bool replyPing = true,
    String? storyId,
    String? fallback,
    String? sendTag,
  }) async {
    sent.add((channelId, text));
    return ChatMessage(
      id: 'sent',
      seq: 1,
      userId: 'me',
      username: 'Scout#4567',
      mine: true,
      text: text,
      at: DateTime.now(),
      sendTag: sendTag,
    );
  }

  @override
  Future<ChannelPage> messages(String channelId, {int? before, String? mark}) async {
    readChannels.add(channelId);
    return ChannelPage(name: channelId, messages: [...written], more: false, mark: '', typing: [], reads: [], members: 2);
  }

  @override
  Future<List<ComResult>> comHistory(String groupId) async {
    historyReads++;
    if (noHistory) throw ApiException(403, 'COM is unavailable here.');
    return [
      ComResult.fromJson({
        'size': 2,
        'outcome': 'win',
        'ended': 1750000000000,
        'rating': 1016,
        'delta': 16,
        'team': 'A',
        'scoreboard': _finalBoard(2)['scoreboard'],
        'scores': [13, 8],
        'map': 'Raid',
        'kills': 12,
        'deaths': 4,
        'assists': 1,
        'damage': 1280,
      }),
      ComResult.fromJson({'size': 1, 'outcome': 'missed', 'ended': 1749000000000, 'rating': 900, 'delta': -100}),
      if (rated)
        ComResult.fromJson({
          'size': 2,
          'outcome': 'loss',
          'ended': 1749000100000,
          'rating': 1000,
          'delta': -14,
          'kills': 6,
          'damage': 0,
        }),
    ];
  }

  @override
  Future<ComState> comPlayer(String groupId, String name) {
    gameName = name;
    return matchmaking(groupId);
  }

  @override
  Future<List<ComStanding>> comLeaderboard(String groupId, int size, {bool self = false}) async => [
    if (rated)
      ComStanding.fromJson({
        ..._me,
        'place': 12,
        'size': size,
        'rating': 1016,
        'title': 'Striker',
        'wins': 3,
        'losses': 1,
      }),
    ComStanding.fromJson({
      ..._guest,
      'place': 1,
      'size': size,
      'rating': 1000 + size,
      'title': 'Striker',
      'wins': size,
      'losses': 3,
    }),
  ];

  @override
  Future<ComState> matchmaking(String groupId, [Map<String, dynamic>? action]) async {
    calls.add(action);
    if (failing) throw ApiException.unreachable();
    if (answerFailure != null && '${action?['action']}'.endsWith('Match')) throw answerFailure!;
    switch (action?['action']) {
      case 'setMatchmaking':
        paused = action!['enabled'] == false;
        if (paused) queued = null;
      case 'joinReady':
        if (refusal != null) throw refusal!;
        result = null;
        queued = action!['size'];
        waiting = 1;
      case 'leave':
        queued = null;
      case 'closeMap':
        match = {
          ...match!,
          'closeVote': {'a': action!['vote'] == true ? 1 : 0, 'b': 0, 'needed': 1, 'voted': action['vote']},
        };
      case 'lobby':
        match = {..._match, 'lobby': action!['lobby'], 'password': action['password']};
      case 'decline':
        invite = false;
      case 'accept':
        guest = true;
        invite = false;
      case 'acceptMatch':
        offer = {...offer!, 'accepted': 1, 'ready': true};
      case 'declineMatch':
        offer = null;
      case 'pickMap':
        offer = {
          ...offer!,
          'picked': action!['vote'],
          'maps': [
            for (final m in _maps) {...m, 'votes': m['name'] == action['vote'] ? 1 : 0},
          ],
        };
      case 'readNotifications':
        if (roomNotice?['id'] == action!['matchId']) roomNotice?['seen'] = 1;
        if (action['invites'] != null) seenInvite = true;
      case 'invite':
        pending = true;
      case 'revoke':
        pending = false;
      case 'inviteShown':
        shownInvite = true;
      case 'dismissResult':
        if (result?['matchId'] == action!['matchId']) result = null;
      case 'dismissRoomNotice':
        if (roomNotice?['id'] == action!['matchId']) roomNotice = null;
    }
    return ComState.fromJson({
      'autoHost': hosted,
      'readyCheck': readyCheck,
      'isAdmin': admin,
      'isStaff': staff,
      'canReview': admin || staff,
      'boost': boost,
      'christmas': christmas,
      'paused': paused,
      'result': result,
      'roomNotice': roomNotice,
      'cooldown': cooldown,
      'timeoutReason': timeoutReason,
      'timeoutPlayer': timeoutPlayer,
      'gameName': gameName,
      'queues': [
        for (final size in [5, 2, 1])
          {
            'size': size,
            'waiting': size == queued ? waiting : 0,
            'rating': rated && size == 2 ? 1016 : 1000,
            'title': rated && size == 2 ? 'Striker' : 'Unranked',
            'wins': games ?? (rated && size == 2 ? 3 : 0),
            'losses': rated && size == 2 ? 1 : 0,
          },
      ],
      'range': range,
      'fill': fill,
      'secondsLeft': secondsLeft,
      'queued': queued,
      'match': match,
      'offer': offer,
      'invites': [
        if (invite) {..._guest, 'seen': seenInvite, 'shown': shownInvite},
      ],
      'appearanceVersions': {'other': peerStyle ?? 'initial'},
      'pending': [if (pending) _guest],
      if (fullParty || guest) 'partyChatId': 'party1',
      'partyUnread': partyUnread,
      if (partyVoice && (fullParty || guest)) 'partyVoiceId': 'com-party-party1',
      'party': [
        if (fullParty)
          for (final (i, p) in _party.indexed)
            {
              ...p,
              'gameName': p['username'],
              'ranks': [
                for (final size in [5, 2, 1])
                  {'size': size, 'rating': 1000 + 25 * i, 'title': 'Striker', 'wins': i + 1, 'losses': 1},
              ],
            }
        else if (guest) ...[_guest, _me],
      ],
    });
  }
}

class _LongLists extends _Api {
  @override
  Future<List<ComStanding>> comLeaderboard(String groupId, int size, {bool self = false}) async => [
    for (int i = 1; i <= 101; i++)
      ComStanding.fromJson({
        'id': 'user$i',
        'username': 'Player$i',
        'place': i,
        'size': size,
        'rating': 1600 - i,
        'title': 'Legend',
        'wins': 5,
        'losses': 1,
      }),
  ];

  @override
  Future<List<ComResult>> comHistory(String groupId) async => [
    for (int i = 1; i <= 50; i++)
      ComResult.fromJson({'size': 2, 'map': 'Arena $i', 'outcome': 'win', 'rating': 1500 - i, 'delta': 1}),
  ];
}

class _Editor extends StatefulWidget {
  const _Editor();
  @override
  State<_Editor> createState() => _EditorState();
}

class _EditorState extends State<_Editor> with UnsavedWork {
  @override
  Widget build(BuildContext context) => const Scaffold(body: Text('Story'));
}

const _cheaterBanned = {
  'matchId': 'cheated',
  'size': 5,
  'outcome': 'void',
  'cheater': true,
  'map': 'Bureau',
  'mode': 'Defuse',
  'rating': 1235,
  'delta': 0,
  'scores': <int>[],
};

const _mapFiles = [
  'bureau',
  'canals',
  'castello',
  'grounded',
  'legacy',
  'plaza',
  'port',
  'raid',
  'soar',
  'village',
  'impasse',
  'overhaul',
  'warehouse',
];

/// The picture of [map] on screen, decoded whole or at half its size.
Finder _mapPicture(String map, {bool whole = true}) {
  final file = AssetImage('assets/com_maps/$map.webp');
  return find.image(whole ? file : ResizeImage(file, width: 432));
}

/// Someone who has played a game on every map.
class _PlayedAll extends _Api {
  @override
  Future<List<ComResult>> comHistory(String groupId) async => [
    for (final (i, map) in _mapFiles.indexed)
      ComResult.fromJson({
        'size': 2,
        'outcome': 'win',
        'ended': 1750000000000 - i * 1000,
        'rating': 1016,
        'delta': 16,
        'scores': [13, 8],
        'map': map,
      }),
  ];
}

/// The COM server. [others]: Echo's status.
Group _server({
  bool play = false,
  String kind = 'com',
  bool owner = true,
  String? others,
  Map<String, ({int unread, int mentions})> chats = const {},
}) => Group(
  id: 'com',
  name: 'COM',
  isOwner: owner,
  inviteCode: 'test',
  rooms: [],
  channels: [
    if (play) TextChannel('play-id', 'play', kind: 'com'),
    if (play && kind != 'com') TextChannel('page-id', 'page', kind: kind),
    for (final key in ['global', 'eu', 'na', 'sa', 'tr', 'asia'])
      TextChannel(
        key,
        key,
        kind: 'com-chat-$key',
        unread: chats[key]?.unread ?? 0,
        mentions: chats[key]?.mentions ?? 0,
      ),
  ],
  members: [User('me', 'Scout#4567'), User('other', 'Echo#1234', status: others)],
);

Future<void> _open(
  WidgetTester tester,
  _Api api,
  Size size, {
  Locale? locale,
  String kind = 'com',
  bool owner = true,
  bool? phoneRoute,
  bool inFront = false,
  double ratio = 1,
  Map<String, ({int unread, int mentions})> chats = const {},
}) async {
  tester.view.physicalSize = size * ratio;
  tester.view.devicePixelRatio = ratio;
  addTearDown(tester.view.reset);
  // Hold the endless search gradient still, so pumpAndSettle can settle.
  windowActive.value = inFront;
  addTearDown(() => windowActive.value = true);
  SharedPreferences.setMockInitialValues({});
  for (final name in ['FlutterWebRTC.Method', 'FlutterWebRTC.Event', 'destinova/audioRoutes', 'destinova/desktop']) {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      MethodChannel(name),
      (call) async => call.method == 'getSources' ? <String, Object>{'sources': <Object>[]} : null,
    );
  }
  final state = AppState(await SharedPreferences.getInstance(), api)
    ..user = User('me', 'Scout#4567')
    ..group = _server(play: phoneRoute != null, kind: kind, owner: owner, chats: chats);
  addTearDown(state.dispose);
  if (phoneRoute != null) state.openChannel(state.group!.channels.firstWhere((c) => c.kind == kind));
  await tester.pumpWidget(
    AppScope(
      state: state,
      child: MaterialApp(
        theme: buildTheme(),
        locale: locale,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLanguage.names.keys,
        home: phoneRoute == null
            ? Scaffold(body: ComView(state, 'com', kind: kind))
            : phoneRoute
            ? ChatScreen(state, state.chat!)
            : ListenableBuilder(
                listenable: state,
                builder: (_, _) => Scaffold(body: ChatView(state, state.chat!, key: ObjectKey(state.chat))),
              ),
      ),
    ),
  );
  await tester.pump(const Duration(milliseconds: 750)); // Let the voice controller finish its initial device check.
  await tester.pumpAndSettle();
}

const _freeCards = ['custom', 'midnight', 'sunset', 'ocean', 'forest'];

void main() {
  // The card artwork animates continuously while visible.
  Future<void> step(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 560));
    await tester.pump(const Duration(milliseconds: 560));
  }

  testWidgets('Missions shares a pending read, pauses art during the slide and refreshes on rating changes', (
    tester,
  ) async {
    final api = _Api()..readGate = Completer<void>();
    await _open(tester, api, const Size(1540, 1020));
    expect(api.missionReads, 0);
    final gesture = await tester.startGesture(tester.getCenter(find.byTooltip('Missions')));
    expect(api.missionReads, 1);
    await gesture.up();
    await tester.pump();
    expect(api.missionReads, 1);
    api.readGate!.complete();
    await tester.pump(const Duration(milliseconds: 60));
    await tester.pump();
    final preview = find.byWidgetPredicate((w) => w is StyledCard && w.style.id == 'com-tide');
    final tiles = find.byWidgetPredicate((w) => w is CustomPaint && w.painter is ComCardThumbnail);
    expect(tiles, findsNWidgets(15));
    expect(TickerMode.valuesOf(tester.element(preview)).enabled, isFalse);
    await step(tester);
    expect(TickerMode.valuesOf(tester.element(preview)).enabled, isTrue);
    await tester.tap(find.byTooltip('Close'));
    await step(tester);
    await tester.tap(find.byTooltip('Missions'));
    await tester.pump();
    expect(find.text('Moonwake'), findsOneWidget);
    expect(api.missionReads, 1);
    await step(tester);
    final original = tester.widget(tiles.first);
    await tester.pump(const Duration(seconds: 4));
    await tester.pump();
    expect(tester.widget(tiles.first), same(original));
    expect(api.missionReads, 1);
    api.rated = true;
    await tester.pump(const Duration(seconds: 4));
    await step(tester);
    expect(api.missionReads, 2);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Missions retries a failed prefetch and keeps a pending claim across close and reopen', (tester) async {
    final api = _Api()..failMissions = true;
    await _open(tester, api, const Size(1350, 960));
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer();
    await mouse.moveTo(tester.getCenter(find.byTooltip('Missions')));
    await tester.pump();
    expect(api.missionReads, 1);
    await mouse.removePointer();
    await tester.tap(find.byTooltip('Missions'));
    await step(tester);
    expect(api.missionReads, 1);
    api.failMissions = false;
    await tester.tap(find.text('Retry'));
    await step(tester);
    expect(api.missionReads, 2);
    api.writeGate = Completer<void>();
    await tester.tap(find.text('Claim'));
    await tester.pump();
    await tester.tap(find.byTooltip('Close'));
    await step(tester);
    await tester.tap(find.byTooltip('Missions'));
    await step(tester);
    expect(api.claims, isEmpty);
    expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Claim')).onPressed, isNull);
    api.writeGate!.complete();
    await step(tester);
    expect(find.text('Equip'), findsOneWidget);
    expect(api.missionReads, 2);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Missions coalesces changes during a read and drops the previous session', (tester) async {
    final api = _Api()..readGate = Completer<void>();
    await _open(tester, api, const Size(1400, 980));
    await tester.tap(find.byTooltip('Missions'));
    await step(tester);
    api.rated = true;
    await tester.pump(const Duration(seconds: 4));
    await step(tester);
    expect(api.missionReads, 1);
    api.readGate!.complete();
    await step(tester);
    expect(api.missionReads, 2);
    expect(find.text('Moonwake'), findsOneWidget);
    api.token = 'new session';
    api.readGate = Completer<void>();
    await tester.pump(const Duration(seconds: 4));
    await step(tester);
    expect(api.missionReads, 3);
    expect(find.text('Moonwake'), findsNothing);
    api.readGate!.complete();
    await step(tester);
    expect(find.text('Moonwake'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final size in [const Size(320, 740), const Size(1540, 1020)]) {
    testWidgets('Missions lists every rank with its emblem and hands out the cards reached on $size', (tester) async {
      final api = _Api();
      await _open(tester, api, size);
      await tester.tap(find.byTooltip('Missions'));
      await step(tester);
      final list = find.descendant(of: find.byType(CustomScrollView).last, matching: find.byType(Scrollable)).first;
      for (final title in ComEmblem.titles) {
        final emblem = find.byWidgetPredicate((w) => w is ComEmblem && w.title == title && w.size == 40);
        await tester.scrollUntilVisible(emblem, 160, scrollable: list);
        expect(emblem, findsOneWidget);
      }
      Future<void> preview(String name) async {
        final tile = find.byTooltip('Preview $name');
        await tester.ensureVisible(tile);
        await tester.pump();
        await tester.tap(tile);
        await step(tester);
      }

      await preview('Shield Wall');
      expect(find.text('Reach Vanguard at 1225 Elo in a rated match'), findsOneWidget);
      expect(find.text('Claim'), findsNothing);
      expect(find.text('From 1800 Elo'), findsOneWidget);
      expect(find.text('Top 100 of a queue, from 1800 Elo'), findsOneWidget);
      await preview('Golden Oath');
      expect(find.text('Finish a rated match in the top 100 of a queue, with at least 1800 Elo'), findsOneWidget);
      expect(find.text('Claim'), findsNothing);
      await preview('Crossed Steel');
      await tester.ensureVisible(find.text('Claim'));
      await tester.pump();
      await tester.tap(find.text('Claim'));
      await step(tester);
      expect(api.claims, {'com-striker'});
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  test('every rank the server can give has a card and an emblem of its own', () {
    final server = File('../server/com-missions.mjs').readAsStringSync();
    final rows = RegExp(r"\{ title: '(\w+)', elo: \d+(?:, top: \d+)?(?:, card: '([a-z-]+)')? \}").allMatches(server).toList();
    expect([for (final m in rows) m[1]], ComEmblem.titles);
    final ids = {for (final s in upcomingComCardStyles) s.id};
    expect([for (final m in rows) ?m[2]], [for (final s in comRankCardStyles) s.id]);
    for (final m in RegExp(r"\['(com-[a-z]+)', \d+\]").allMatches(server)) {
      expect(ids, contains(m[1]));
    }
    expect(ids.length, 15);
  });

  testWidgets('after a game the Missions button shows how many have XP to claim', (tester) async {
    final api = _Api()
      ..unclaimed = true
      ..match = _match;
    await _open(tester, api, const Size(1540, 1020));
    expect(api.missionReads, 0);
    api.match = null;
    await tester.pump(const Duration(seconds: 4));
    await step(tester);
    expect(api.missionReads, 1);
    expect(find.descendant(of: find.byTooltip('Missions'), matching: find.text('3')), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Missions leaves queue heartbeats and new matches active', (tester) async {
    final api = _Api()..queued = 1;
    await _open(tester, api, const Size(320, 740));
    await tester.tap(find.byTooltip('Missions'));
    await step(tester);
    await tester.pump(const Duration(seconds: 4));
    await step(tester);
    expect(api.calls.last, {'action': 'pulse'});
    expect(api.missionReads, 1);
    api.queued = null;
    api.match = _match;
    await tester.pump(const Duration(seconds: 4));
    await step(tester);
    expect(find.text('Moonwake'), findsNothing);
    expect(find.text('Missions'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final (kind, first, last) in [('com-ranks', '#1', '#101'), ('com-history', 'Arena 1', 'Arena 50')]) {
    testWidgets('$kind builds visible rows and can scroll to the last entry', (tester) async {
      await _open(tester, _LongLists(), const Size(320, 640), kind: kind);
      expect(find.textContaining(first), findsWidgets);
      final end = find.textContaining(last);
      expect(end, findsNothing);
      final list = find.descendant(of: find.byType(CustomScrollView), matching: find.byType(Scrollable)).first;
      await tester.scrollUntilVisible(end, 420, scrollable: list);
      await tester.pumpAndSettle();
      expect(end.hitTestable(), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  for (final phone in [false, true]) {
    final size = phone ? const Size(320, 740) : const Size(1540, 1020);
    testWidgets('Missions previews and equips owned card styles on $size', (tester) async {
      final api = _Api();
      await _open(tester, api, size);
      await tester.tap(find.byTooltip('Missions'));
      await step(tester);
      expect(find.text('Moonwake'), findsOneWidget);
      final list = find.descendant(of: find.byType(CustomScrollView).last, matching: find.byType(Scrollable)).first;
      if (phone) expect(find.text('Peak Elo in any queue'), findsNothing);
      for (final title in ['Longest win streak', 'Peak Elo in any queue']) {
        await tester.scrollUntilVisible(find.text(title), 260, scrollable: list);
        expect(find.text(title), findsOneWidget);
      }
      await tester.scrollUntilVisible(find.text('Claim').hitTestable(), -260, scrollable: list);
      await tester.pump();
      await tester.tap(find.text('Claim'));
      await step(tester);
      expect(api.claims, {'com-tide'});
      expect(api.equipped, isNull);
      await tester.tap(find.text('Equip'));
      await step(tester);
      expect(api.equipped, 'com-tide');
      expect(find.text('Equipped'), findsOneWidget);
      final last = find.byTooltip('Preview Golden Eclipse');
      await tester.ensureVisible(last);
      await tester.pump();
      await tester.tap(last);
      await step(tester);
      expect(find.text('Golden Eclipse'), findsOneWidget);
      expect(find.text('Claim'), findsNothing);
      await tester.tap(find.byTooltip('Close'));
      await step(tester);
      if (!phone) {
        expect(tester.widget<StyledCard>(find.byType(StyledCard)).style.id, 'com-tide');
      }
      await tester.pumpWidget(const SizedBox.shrink());
    });
    testWidgets('Missions shows the daily ones and hands out XP only when claimed on $size', (tester) async {
      final api = _Api()..unclaimed = true;
      final today = DateTime.now().millisecondsSinceEpoch ~/ Duration.millisecondsPerDay;
      await _open(tester, api, size);
      await tester.tap(find.byTooltip('Missions'));
      await step(tester);
      expect(find.text('1500 XP'), findsOneWidget);
      final list = find.descendant(of: find.byType(CustomScrollView).last, matching: find.byType(Scrollable)).first;
      Future<void> show(Finder finder) async {
        await tester.scrollUntilVisible(finder, 200, scrollable: list);
        await tester.ensureVisible(finder);
        await tester.pump();
      }

      await show(find.text('Daily missions'));
      expect(find.text('New missions in 5 h 12 min'), findsOneWidget);
      Future<void> claim(String xp, (String, int?) mission) async {
        await show(find.text('Claim $xp XP'));
        await tester.tap(find.text('Claim $xp XP'));
        await tester.pump(const Duration(milliseconds: 100));
        expect(api.xpClaims.last, mission);
        expect(find.text('Claim $xp XP'), findsNothing);
      }

      await claim('25', ('wins', today));
      expect(find.text('+25 XP'), findsOneWidget);
      await step(tester);
      expect(find.text('+25 XP'), findsNothing);
      await show(find.textContaining('+20 XP'));
      await show(find.textContaining('Yesterday'));
      await claim('20', ('games', today - 1));
      await step(tester);
      expect(find.textContaining('Yesterday'), findsNothing);
      await show(find.text('Milestones'));
      await claim('100', ('kills', null));
      await step(tester);
      expect(api.xpClaims.length, 3);
      expect(api.missionReads, 1);
      if (!phone) expect(find.text('1645 XP'), findsOneWidget);
      expect(find.text('Different maps played'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    });
    testWidgets('Pending invites reserve a seat and cancel on $size', (tester) async {
      final api = _Api()..pending = true;
      await _open(tester, api, size);
      expect(find.byTooltip('Echo#1234'), findsOneWidget);
      expect(find.text('Pending'), findsOneWidget);
      expect(find.text('Party  ·  1/5'), findsOneWidget);
      await tester.tap(find.byTooltip('Cancel invitation'));
      await step(tester);
      expect(api.calls.last, {'action': 'revoke', 'other': 'other'});
      expect(find.text('Pending'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    });
    testWidgets('Open a teammate’s COM stats and manage them on $size', (tester) async {
      final api = _Api()..fullParty = true;
      await _open(tester, api, size);
      final player = find.byTooltip('Echo#1234');
      await tester.tap(player);
      await step(tester);
      expect(api.viewed, 'other');
      expect(find.text('#4'), findsOneWidget);
      expect(find.text('Elo history'), findsOneWidget);
      expect(api.historyReads, 0);
      await tester.tap(find.byTooltip('Close').last);
      await step(tester);
      for (final (label, action) in [('Kick from party', 'kick'), ('Make party leader', 'transfer')]) {
        if (phone) {
          await tester.longPress(player);
        } else {
          await tester.tap(player, kind: PointerDeviceKind.mouse, buttons: 2);
        }
        await step(tester);
        await tester.tap(find.text(label));
        await step(tester);
        expect(api.calls.lastWhere((a) => a?['action'] == action), {'action': action, 'other': 'other'});
      }
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  for (final locale in AppLanguage.names.keys) {
    testWidgets('phone matchmaking in $locale keeps queue actions intact', (tester) async {
      final api = _Api()
        ..hosted = true
        ..gameName = 'A long player name from Critical Ops';
      await _open(tester, api, const Size(320, 720), locale: locale);
      final context = tester.element(find.byType(ComView));
      final strings = context.l10n;
      final play = TextChannel('play-id', 'play', kind: 'com');
      final history = TextChannel('history-id', 'history', kind: 'com-history');
      final board = TextChannel('board-id', 'rank-leaderboards', kind: 'com-ranks');
      expect(channelLabel(context, play), strings.comPlay);
      expect(channelLabel(context, history), strings.comHistory);
      expect(channelLabel(context, board), strings.comBoards);
      expect({channelIcon(play), channelIcon(history), channelIcon(board)}, hasLength(3));
      expect(channelLabel(context, TextChannel('text', 'play')), 'play');
      final join = find.text(strings.comFind);
      await tester.ensureVisible(join);
      await tester.tap(join);
      await tester.pumpAndSettle();
      expect(api.calls.last, {'action': 'joinReady', 'size': 5});
      expect(find.text(strings.comSearching('5v5')), findsOneWidget);
      expect(find.text(strings.comCount('1')), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 3));
    });
  }

  testWidgets('a refused search says which party members it is about', (tester) async {
    final api = _Api()..fullParty = true;
    await _open(tester, api, const Size(1350, 900));
    const away = 'A party member is unavailable.', timeout = 'Your party has a matchmaking timeout.';
    const tooNew = 'Critical Ops accounts have to be at least a month old to play COM.';
    for (final (message, players, shown) in [
      (away, ['Echo#1234'], 'Echo is unavailable.'),
      (away, ['Echo#1234', 'Nova#7729'], 'These players are unavailable: Echo, Nova'),
      (timeout, ['Nova#7729'], 'Nova has a matchmaking timeout.'),
      (timeout, ['Echo#1234', 'Nova#7729'], 'These players have a matchmaking timeout: Echo, Nova'),
      ('That Critical Ops player is already playing.', ['Ace#1477'], 'Ace is already queued or playing.'),
      (
        tooNew,
        ['Nova#7729'],
        'Nova can’t play COM yet. Their Critical Ops account has to be at least a month old.',
      ),
      (
        tooNew,
        ['Echo#1234', 'Nova#7729'],
        'These players can’t play COM yet, their Critical Ops accounts have to be at least a month old: Echo, Nova',
      ),
      // From a server that doesn't say who, or a search on your own.
      (away, <String>[], away),
      (timeout, <String>[], 'A party member has a matchmaking timeout.'),
      (tooNew, <String>[], 'Your Critical Ops account has to be at least a month old to play COM.'),
    ]) {
      api.refusal = ApiException(409, message, players: players);
      await tester.tap(find.text('Find a match'));
      await tester.pumpAndSettle();
      expect(find.text(shown), findsOneWidget);
      await tester.pump(const Duration(seconds: 10));
      await tester.pumpAndSettle();
      expect(find.text(shown), findsNothing);
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('phone shows live search count, widening range, remaining time and leave', (tester) async {
    final api = _Api();
    await _open(tester, api, const Size(320, 720));
    for (final size in [1, 2, 5]) {
      expect(find.text('${size}v$size'), findsOneWidget);
    }
    await tester.tap(find.text('Find a match'));
    await tester.pumpAndSettle();
    expect(find.text('1 in queue'), findsOneWidget);
    expect(find.text('Searching 5v5'), findsOneWidget);
    expect(find.textContaining('±100 Elo'), findsOneWidget);
    api.waiting = 6;
    await tester.pump(const Duration(seconds: 4));
    await tester.pump();
    expect(find.text('6 in queue'), findsOneWidget);
    expect(find.text('4 more needed for 10 players'), findsOneWidget);
    // Eleven are searching, but only four of them could play together with you.
    api.waiting = 11;
    api.fill = 4;
    await tester.pump(const Duration(seconds: 4));
    await tester.pump();
    expect(find.text('11 in queue'), findsNothing);
    expect(find.text('4 of 10 players found'), findsOneWidget);
    expect(find.text('6 more needed for 10 players'), findsOneWidget);
    expect(find.textContaining('two balanced teams'), findsNothing);
    expect(api.calls.last?['action'], 'pulse');
    await tester.ensureVisible(find.text('Leave queue'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Leave queue'));
    await tester.pumpAndSettle();
    expect(find.text('Find a match'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('desktop party selection, acceptance and leader-only controls', (tester) async {
    final api = _Api();
    await _open(tester, api, const Size(940, 780));
    await tester.tap(find.text('Invite'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Echo#1234'));
    await tester.pumpAndSettle();
    expect(api.calls.last, {'action': 'invite', 'other': 'other'});
    api.invite = true;
    await tester.pump(const Duration(seconds: 4));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 330));
    await tester.tap(find.text('Accept'));
    await tester.pumpAndSettle();
    expect(find.text('Party  ·  2/5'), findsOneWidget);
    expect(find.text('Party too big'), findsOneWidget);
    expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Find a match')).onPressed, isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final reduced in [false, true]) {
    testWidgets('map press returns to rest after cancellation, reduced motion = $reduced', (tester) async {
      final platform = tester.binding.platformDispatcher;
      platform.accessibilityFeaturesTestValue = FakeAccessibilityFeatures(disableAnimations: reduced);
      addTearDown(platform.clearAccessibilityFeaturesTestValue);
      final api = _Api()..offer = {..._offer, 'accepted': 2, 'ready': true, 'seconds': 15, 'maps': _maps};
      await _open(tester, api, const Size(1400, 800));
      final name = find.text('Overhaul');
      final card = find.ancestor(of: name, matching: find.byType(AnimatedScale));
      final rest = tester.getRect(card);
      final gesture = await tester.startGesture(tester.getCenter(name));
      await tester.pump(const Duration(milliseconds: 150));
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.widget<AnimatedScale>(card).scale, reduced ? 1 : .97);
      expect(tester.getRect(card), rest);
      await gesture.cancel();
      await tester.pumpAndSettle();
      expect(tester.widget<AnimatedScale>(card).scale, 1);
      expect(api.calls.where((c) => c?['action'] == 'pickMap'), isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('a mode tap selects it and Find a match queues only that mode', (tester) async {
    final api = _Api();
    await _open(tester, api, const Size(780, 690));
    for (final n in [2, 1]) {
      await tester.tap(find.text('${n}v$n'));
      await tester.pumpAndSettle();
      expect(api.queued, isNull);
      await tester.tap(find.text('Find a match'));
      await tester.pumpAndSettle();
      expect(api.calls.lastWhere((a) => a?['action'] != 'pulse'), {'action': 'joinReady', 'size': n});
      expect(find.text('Searching ${n}v$n'), findsOneWidget);
      await tester.ensureVisible(find.text('Leave queue'));
      await tester.tap(find.text('Leave queue'));
      await tester.pumpAndSettle();
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('the party invite scroll bar stays beside the invite icons', (tester) async {
    await _open(tester, _Api(), const Size(940, 780));
    final members = AppScope.of(tester.element(find.byType(ComView))).group!.members;
    for (int i = 0; i < 20; i++) {
      members.add(User('m$i', 'Member$i#0001'));
    }
    await tester.tap(find.text('Invite'));
    await tester.pumpAndSettle();
    final list = find.descendant(of: find.byType(AlertDialog), matching: find.byType(ListView));
    final bar = find.descendant(of: list, matching: find.byType(Scrollbar));
    final theme = buildTheme().scrollbarTheme;
    final thumb = theme.thickness!.resolve({})! + theme.crossAxisMargin!;
    final icon = find.descendant(of: list, matching: find.byIcon(Icons.person_add_alt)).first;
    expect(tester.getRect(icon).right, lessThan(tester.getRect(bar).right - thumb));
    await tester.pumpWidget(const SizedBox.shrink());
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('Play searches COM members and invites directly', (tester) async {
    final api = _Api();
    await _open(tester, api, const Size(330, 720));
    await tester.tap(find.text('Invite'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'something else');
    await tester.pump();
    expect(find.text('No matching members.'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'ech');
    await tester.pump();
    await tester.tap(find.text('Echo#1234'));
    await tester.pumpAndSettle();
    expect(api.calls.last, {'action': 'invite', 'other': 'other'});
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Rank Leaderboards loads real places and switches modes', (tester) async {
    final api = _Api();
    await _open(tester, api, const Size(320, 680), kind: 'com-ranks');
    expect(find.text('#1'), findsOneWidget);
    expect(find.text('1005 Elo'), findsOneWidget);
    expect(find.text('5W · 3L'), findsOneWidget);
    await tester.tap(find.text('1v1'));
    await tester.pumpAndSettle();
    expect(find.text('1001 Elo'), findsOneWidget);
    expect(find.text('Find a match'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('one-time game name and hosted results replace captain controls', (tester) async {
    final api = _Api()..hosted = true;
    await _open(tester, api, const Size(320, 720));
    await tester.tap(find.widgetWithText(FilledButton, 'Critical Ops name'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'ScoutInGame');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(api.gameName, 'ScoutInGame');
    expect(find.text('Find a match'), findsOneWidget);
    api.match = {
      ..._match,
      'autoHost': true,
      'lobby': 'COM01',
      'password': '654321',
      'scores': [3, 5],
    };
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(find.text('Share room details'), findsNothing);
    expect(find.text('No contest'), findsNothing);
    expect(find.text('3 – 5'), findsOneWidget);
    expect(find.text('Join Coalition in Critical Ops.'), findsOneWidget);
    expect(find.text('1v1 · Start on Coalition'), findsOneWidget);
    expect(find.text('Coalition  ·  Your side'), findsOneWidget);
    expect(find.text('The Breach'), findsOneWidget);
    api.match = null;
    api.result = _finalBoard(1);
    windowActive.value = true;
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(find.text('Victory'), findsOneWidget);
    expect(find.text('13 – 8'), findsOneWidget);
    expect(find.text('1200  →  1216'), findsOneWidget);
    expect(find.text('+16 Elo'), findsOneWidget);
    expect(find.text('Scoreboard'), findsOneWidget);
    expect(find.text('109.5 damage / round · 1.00 kills / round'), findsOneWidget);
    expect(find.text('21'), findsNWidgets(2));
    expect(find.text('Find a match'), findsNothing);
    await tester.tap(find.text('Exit to Play'));
    await tester.pumpAndSettle();
    expect(api.calls.whereType<Map>().last, {'action': 'dismissResult', 'matchId': 'game'});
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(find.text('Find a match'), findsOneWidget);
    expect(find.text('Victory'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final width in [320.0, 1440.0]) {
    testWidgets('a player sees what the Elo boost added to their win at $width', (tester) async {
      final api = _Api()..result = {..._finalBoard(1), 'rating': 1048, 'delta': 48, 'boost': 30};
      await _open(tester, api, Size(width, 800), inFront: true);
      expect(find.text('+48 Elo'), findsOneWidget);
      expect(find.text('Match +16  ·  Performance +2'), findsOneWidget);
      expect(find.text('Elo boost +30'), findsOneWidget);
      expect(tester.takeException(), isNull);
      // Without it, or from an older server, there's no such line.
      await tester.pumpWidget(const SizedBox.shrink());
      await _open(tester, _Api()..result = _finalBoard(1), Size(width, 800), inFront: true);
      expect(find.text('Match +14  ·  Performance +2'), findsOneWidget);
      expect(find.textContaining('Elo boost'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  for (final width in [320.0, 1440.0]) {
    testWidgets('a player sees what playing on with fewer players gave back at $width', (tester) async {
      final api = _Api()..result = {..._finalBoard(5, won: false), 'rating': 1192, 'delta': -8, 'shortBonus': 8};
      await _open(tester, api, Size(width, 800), inFront: true);
      expect(find.text('Match -14  ·  Performance -2'), findsOneWidget);
      expect(find.text('Fewer players bonus +8'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  for (final width in [320.0, 1440.0]) {
    testWidgets('5v5 recap restores both teams on a defeat with aligned stats at $width', (tester) async {
      final api = _Api()..result = _finalBoard(5, won: false);
      await _open(tester, api, Size(width, 800), inFront: true);
      expect(find.text('Defeat'), findsOneWidget);
      expect(find.text('8 – 13'), findsOneWidget);
      expect(find.text('-16 Elo'), findsOneWidget);
      expect(find.text('Match -14  ·  Performance -2'), findsOneWidget);
      expect(find.text('Coalition  ·  Your side'), findsOneWidget);
      expect(find.text('The Breach'), findsNWidgets(2));
      expect(find.text('1200  →  1184'), findsOneWidget);
      expect(find.text('-16'), findsNWidgets(5));
      expect(find.text('+16'), findsNWidgets(5));
      expect(find.text('You'), findsOneWidget);
      expect(find.text('Exit to Play').hitTestable(), findsOneWidget);
      final scout = find.text('Scout'), echo = find.text('Echo');
      if (width > 1000) {
        expect(tester.getCenter(scout).dy, closeTo(tester.getCenter(echo).dy, 2));
      } else {
        expect(tester.getCenter(scout).dx, closeTo(tester.getCenter(echo).dx, 12));
      }
      // The banner on their profile moves as long as the window is in front.
      windowActive.value = false;
      await tester.ensureVisible(echo);
      await tester.tap(echo);
      await tester.pumpAndSettle();
      expect(api.viewed, 'other');
      await tester.tap(find.byTooltip('Report player'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, 'Clip at 00:45');
      await tester.pump();
      final send = find.widgetWithText(FilledButton, 'Send').last;
      expect(tester.widget<FilledButton>(send).onPressed, isNull);
      await tester.tap(find.text('What did they do?'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Team killing').last);
      await tester.pumpAndSettle();
      await tester.ensureVisible(send);
      await tester.tap(send);
      await tester.pumpAndSettle();
      expect(api.calls.last, {'target': 'other', 'game': 'game', 'proof': 'Clip at 00:45', 'reason': 'teamkill'});
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      expect(find.text('Defeat'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  test('the app knows the ranks as the server has them', () {
    final server = File('../server/com-missions.mjs').readAsStringSync();
    final rows = RegExp(r"\{ title: '(\w+)', elo: (\d+)").allMatches(server);
    expect(
      [for (final r in rows) (r[1], int.parse(r[2]!))],
      [for (final r in comRanks) (r.rank, r.elo), (comTopRank, comRanks.last.elo)],
    );
    expect(ComEmblem.titles, [for (final r in comRanks) r.rank, comTopRank]);
    expect([for (final title in ComEmblem.titles) comRankOrder(title)], [0, 1, 2, 3, 4, 5, 6]);
    expect(comRankOrder(null), -1);
  });

  test('the Elo stops at the new rank until its badge is there', () {
    final up = RecapScene(from: 1218, to: 1236, outcome: 'win', before: 'Striker', after: 'Vanguard');
    expect([up.rating(0), up.rating(up.hit), up.rating(up.end)], [1218, 1225, 1236]);
    expect([up.title(up.hit - .01), up.title(up.hit)], ['Striker', 'Vanguard']);
    expect(up.bar(up.hit - .01).high, 1225);
    expect(up.bar(up.end), (low: 1225, high: 1500, solid: 0.0, change: 11 / 275));
    final down = RecapScene(from: 1506, to: 1490, outcome: 'loss', before: 'Ace', after: 'Vanguard');
    expect([down.rating(0), down.rating(down.hit), down.rating(down.end)], [1506, 1500, 1490]);
    expect(down.bar(down.end), (low: 1225, high: 1500, solid: 265 / 275, change: 1.0));
    final first = RecapScene(from: 1000, to: 984, outcome: 'loss', after: 'Scout');
    expect([first.rises, first.title(0), first.title(first.end)], [true, null, 'Scout']);
    final top = RecapScene(from: 2800, to: 2816, outcome: 'win', before: 'Legend', after: 'Legend');
    expect(top.bar(top.end).change, 1);
  });

  test('entering or leaving the top 100 changes the badge once the Elo is there', () {
    RecapScene scene(int from, int to, String before, String after) =>
        RecapScene(from: from, to: to, outcome: to > from ? 'win' : 'loss', before: before, after: after);
    final up = scene(1810, 1826, 'Elite', 'Legend'), down = scene(1826, 1810, 'Legend', 'Elite');
    expect([up.rises, up.rating(0), up.rating(up.hit), up.rating(up.end)], [true, 1810, 1826, 1826]);
    expect([down.rises, down.rating(0), down.rating(down.hit), down.rating(down.end)], [false, 1826, 1810, 1810]);
    expect(up.bar(up.end), (low: 1800, high: 2000, solid: 10 / 200, change: 26 / 200));
    expect(down.bar(down.end), (low: 1800, high: 2000, solid: 10 / 200, change: 26 / 200));
    // Straight from Ace, while fewer than 100 have the Elo, it waits at that Elo as for any rank.
    expect(scene(1792, 1808, 'Ace', 'Legend').rating(up.hit), 1800);
    expect(scene(1808, 1792, 'Legend', 'Ace').rating(down.hit), 1800);
    // Won, but passed by someone else in the same game.
    expect(scene(1810, 1812, 'Legend', 'Elite').rises, isFalse);
    final result = {'size': 5, 'outcome': 'win', 'rating': 1826, 'delta': 16};
    (String?, String?) ranks(Map<String, Object> more) => ComResult.fromJson({...result, ...more}).ranks;
    expect(ranks({}), ('Elite', 'Elite'));
    expect(ranks({'legend': [false, true]}), ('Elite', 'Legend'));
    expect(ranks({'legend': [true, true]}), ('Legend', 'Legend'));
    expect(ranks({'legend': [false, true], 'rating': 1790}), ('Ace', 'Ace'));
  });

  testWidgets('a game that just ended plays its results once', (tester) async {
    final api = _Api()..games = 3;
    await _open(tester, api, const Size(390, 844));
    api.result = {..._finalBoard(5), 'rating': 1235, 'delta': 16};
    await tester.pump(const Duration(seconds: 4));
    // Not while you're still in the game.
    await tester.pump(const Duration(seconds: 8));
    double seen(String text) =>
        tester.widget<Opacity>(find.ancestor(of: find.text(text), matching: find.byType(Opacity)).first).opacity;
    expect(seen('Victory'), 0);
    expect(find.text('1219'), findsOneWidget);
    windowActive.value = true;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1200));
    expect(seen('Victory'), 1);
    expect(find.text('1219'), findsOneWidget);
    expect(find.text('Striker'), findsOneWidget);
    // You can leave without waiting for it.
    expect(find.text('Exit to Play').hitTestable(), findsOneWidget);
    await tester.pumpAndSettle();
    expect(find.text('Striker'), findsNothing);
    expect(find.text('Vanguard'), findsOneWidget);
    expect(find.text('Rank up'), findsOneWidget);
    expect(find.text('1235'), findsOneWidget);
    expect(tester.takeException(), isNull);
    // Coming back to it shows where it ended.
    final state = tester.widget<AppScope>(find.byType(AppScope)).state;
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(
      AppScope(
        state: state,
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: Scaffold(body: ComView(state, 'com')),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(find.text('1235'), findsOneWidget);
    expect(find.text('Vanguard'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final size in [const Size(320, 700), const Size(1440, 900)]) {
    testWidgets('a game that closed on a cheater’s ban plays that once you’re back, at ${size.width}', (tester) async {
      final api = _Api()..games = 3;
      await _open(tester, api, size);
      api.result = _cheaterBanned;
      await tester.pump(const Duration(seconds: 4));
      await tester.pump(const Duration(seconds: 8));
      double seen(String text) =>
          tester.widget<Opacity>(find.ancestor(of: find.text(text), matching: find.byType(Opacity)).first).opacity;
      final ban = find.byWidgetPredicate((w) => w is CustomPaint && w.painter is RecapBan);
      expect(ban, findsOneWidget);
      expect(seen('Cheater banned'), 0);
      windowActive.value = true;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 1000));
      expect(seen('Cheater banned'), 0);
      await tester.pump(const Duration(milliseconds: 400));
      expect(seen('Cheater banned'), 1);
      expect(find.text('Exit to Play').hitTestable(), findsOneWidget);
      for (var i = 0; i < 40; i++) {
        await tester.pump(const Duration(milliseconds: 80));
        expect(tester.takeException(), isNull);
      }
      await tester.pumpAndSettle();
      expect(seen('This match doesn’t count. Your Elo is safe.'), 1);
      expect(find.text('0 Elo'), findsOneWidget);
      expect(find.text('Rank up'), findsNothing);
      await tester.tap(find.text('Exit to Play'));
      await tester.pumpAndSettle();
      expect(api.calls.whereType<Map>().last, {'action': 'dismissResult', 'matchId': 'cheated'});
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('with animations off the results are there at once', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    final api = _Api()..games = 3;
    await _open(tester, api, const Size(390, 844));
    api.result = {..._finalBoard(5, won: false), 'rating': 1490, 'delta': -16};
    windowActive.value = true;
    await tester.pump(const Duration(seconds: 4));
    await tester.pump();
    await tester.pump();
    expect(find.text('1490'), findsOneWidget);
    expect(find.text('Rank down'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3)); // the sound of the rank
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('all phone party circles share a center line, including empty seats', (tester) async {
    final api = _Api();
    await _open(tester, api, const Size(320, 720));
    final center = tester.getCenter(find.byType(Avatar)).dy;
    final plus = find.byIcon(Icons.add_rounded);
    expect(plus, findsNWidgets(4));
    for (var i = 0; i < 4; i++) {
      expect(tester.getCenter(plus.at(i)).dy, closeTo(center, .1));
    }
    api.fullParty = true;
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    final seats = find.byType(Avatar);
    expect(seats, findsNWidgets(5));
    for (var i = 0; i < 5; i++) {
      expect(tester.getCenter(seats.at(i)).dy, closeTo(tester.getCenter(seats.first).dy, .1));
    }
    expect(api.profiles, isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('desktop uses each party member’s own profile style and keeps it across polls', (tester) async {
    final api = _Api()..fullParty = true;
    await _open(tester, api, const Size(940, 780));
    expect(find.byType(ProfileBanner), findsNWidgets(5));
    final styles = tester.widgetList<StyledCard>(find.byType(StyledCard)).map((w) => w.style.id);
    expect(styles, ['midnight', 'ocean', 'sakura', 'forest', 'sunset']);
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(api.profiles, hasLength(5));
    expect(find.text('1100 Elo'), findsOneWidget);
    api.peerStyle = 'com-ascent';
    await tester.pump(const Duration(seconds: 4));
    await tester.pump();
    await tester.pump();
    expect(api.profiles, hasLength(6));
    expect(api.profiles.last, 'other');
    expect(tester.widgetList<StyledCard>(find.byType(StyledCard)).elementAt(1).style.id, 'com-ascent');
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('party seats wear the COM card, the profile card stays as it is', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    final api = _Api()
      ..fullParty = true
      ..comCard = const ComCard('com-neon', false)
      ..peerComCard = const ComCard(null, false);
    await _open(tester, api, const Size(940, 780));
    final styles = tester.widgetList<StyledCard>(find.byType(StyledCard)).map((w) => w.style.id);
    expect(styles, ['midnight', cardStyleOf(null).id, 'com-neon', 'forest', 'sunset']);
    final cards = AppScope.of(tester.element(find.byType(StyledCard).first)).profileCards;
    expect(cards.myLook!.cardStyle, 'sakura');
    expect(cards.myComLook!.cardStyle, 'com-neon');
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final size in [const Size(320, 740), const Size(1540, 900)]) {
    testWidgets('your COM profile sets and resets a separate card at ${size.width}', (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
      final api = _Api()
        ..comCard = const ComCard('com-neon', true)
        ..bannerVersion = 'v1';
      await _open(tester, api, size, phoneRoute: size.width < 700);
      await tester.tap(find.byTooltip('Profile'));
      await tester.pumpAndSettle();
      final id = find.byType(StyledCard);
      expect(tester.widgetList<StyledCard>(id).last.style.id, 'com-neon');
      final show = find.text('Show my banner');
      await tester.ensureVisible(show);
      await tester.pumpAndSettle();
      await tester.tap(show);
      await tester.pumpAndSettle();
      expect(api.calls.last, {'comStyle': 'com-neon', 'cover': false, 'same': false});
      final reset = find.text('Use my profile card');
      await tester.ensureVisible(reset);
      await tester.pumpAndSettle();
      await tester.tap(reset);
      await tester.pumpAndSettle();
      expect(api.calls.last!['same'], true);
      expect(reset, findsNothing);
      expect(find.text('Show my banner'), findsNothing);
      expect(tester.widgetList<StyledCard>(id).last.style.id, 'sakura');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('a COM profile without a pick has the banner the server gives, not the card’s by itself', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    CardAccess.take({'all': false});
    addTearDown(CardAccess.clear);
    for (final auto in [null, 'sakura', 'from-a-newer-app']) {
      final api = _Api()
        ..comCard = const ComCard('sakura', false)
        ..comBannerAuto = auto;
      await _open(tester, api, const Size(1400, 900), phoneRoute: false);
      await tester.tap(find.byTooltip('Profile'));
      await tester.pumpAndSettle();
      final shown = tester.widget<ComBannerView>(find.byType(ComBannerView).first).banner.id;
      expect(shown, auto == 'sakura' ? 'sakura' : plainComBanner.id);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  for (final size in [const Size(320, 740), const Size(1540, 900)]) {
    testWidgets('your COM profile wears the banner you pick at ${size.width}', (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
      CardAccess.take({
        'all': false,
        'added': ['com-neon', 'claude2-site-plan', 'claude2-sigil'],
      });
      addTearDown(CardAccess.clear);
      final phone = size.width < 700;
      // The cards that are yours, not all those you may wear: Sakura isn't.
      final api = _Api()
        ..comCard = const ComCard('com-tide', false)
        ..comBannerAuto = 'com-tide'
        ..comBanners = {'com-tide', 'com-neon', 'site-plan', 'sigil', for (final id in _freeCards) id};
      await _open(tester, api, size, phoneRoute: phone);
      await tester.tap(find.byTooltip('Profile'));
      await tester.pumpAndSettle();
      final hero = find.byType(ComBannerView);
      String shown() => tester.widget<ComBannerView>(hero.first).banner.id;
      expect(hero, findsOneWidget);
      expect(tester.getSize(hero).width, greaterThan(size.width * .9));
      expect(shown(), 'com-tide'); // The one that goes with the card.

      Future<void> pick(String name) async {
        await tester.tap(phone ? find.byTooltip('Change banner') : find.text('Change banner'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField).last, name.toLowerCase());
        await tester.pumpAndSettle();
        final tile = find.ancestor(
          of: find.byWidgetPredicate((w) => w is ComBannerView && w.still && w.banner.name == name).last,
          matching: find.byType(InkWell),
        );
        await tester.ensureVisible(tile.first);
        await tester.pumpAndSettle();
        await tester.tap(tile.first);
        await tester.pumpAndSettle();
      }

      await pick('Site Plan');
      expect(api.calls.last, {'comBanner': 'site-plan'});
      expect(find.text('Choose your COM banner'), findsNothing);
      expect(shown(), 'site-plan');
      await pick(cardStyleOf('com-neon').name);
      expect(api.calls.last, {'comBanner': 'com-neon'});
      expect(shown(), 'com-neon');
      await tester.tap(phone ? find.byTooltip('Change banner') : find.text('Change banner'));
      await tester.pumpAndSettle();
      // Those whose card you don't have don't show, nor does a kind you have none of.
      for (final name in [cardStyleOf('com-legend').name, cardStyleOf('sakura').name, 'Jade Dragon', 'Christmas Village']) {
        await tester.enterText(find.byType(TextField).last, name);
        await tester.pumpAndSettle();
        expect(find.text('No banner by that name.'), findsOneWidget, reason: name);
      }
      expect(find.widgetWithText(ChoiceChip, 'Painted landscapes'), findsNothing);
      expect(find.widgetWithText(ChoiceChip, 'Christmas'), findsNothing);
      await tester.enterText(find.byType(TextField).last, 'no such banner');
      await tester.pumpAndSettle();
      expect(find.text('No banner by that name.'), findsOneWidget);
      await tester.enterText(find.byType(TextField).last, '');
      await tester.pumpAndSettle();
      // By kind, and only what's in sight is built. Cards that aren't out yet don't show, nor do their banners.
      final ink = find.widgetWithText(ChoiceChip, 'Ink');
      await tester.ensureVisible(ink);
      await tester.pumpAndSettle();
      await tester.tap(ink);
      await tester.pumpAndSettle();
      expect(find.text('Night Sigil'), findsOneWidget);
      expect(find.text('Automatic'), findsNothing);
      final cards = find.widgetWithText(ChoiceChip, 'From player cards');
      await tester.ensureVisible(cards);
      await tester.pumpAndSettle();
      await tester.tap(cards);
      await tester.pumpAndSettle();
      expect(tester.widgetList(find.byWidgetPredicate((w) => w is ComBannerView && w.still)).length, lessThan(30));
      await tester.enterText(find.byType(TextField).last, cardStyleOf('ocean').name);
      await tester.pumpAndSettle();
      expect(find.byWidgetPredicate((w) => w is ComBannerView && w.banner.id == 'ocean'), findsOneWidget);
      await tester.enterText(find.byType(TextField).last, upcomingGpt1CardStyles.first.name);
      await tester.pumpAndSettle();
      expect(find.text('No banner by that name.'), findsOneWidget);
      await tester.enterText(find.byType(TextField).last, '');
      await tester.pumpAndSettle();
      final all = find.widgetWithText(ChoiceChip, 'All');
      await tester.ensureVisible(all);
      await tester.pumpAndSettle();
      await tester.tap(all);
      await tester.pumpAndSettle();
      // The first one is the automatic one.
      final auto = find.ancestor(
        of: find.byWidgetPredicate((w) => w is ComBannerView && w.still).first,
        matching: find.byType(InkWell),
      );
      await tester.ensureVisible(auto.first);
      await tester.pumpAndSettle();
      await tester.tap(auto.first);
      await tester.pumpAndSettle();
      expect(api.calls.last, {'comBanner': null});
      expect(shown(), 'com-tide');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('the keyboard sliding in over the banner picker makes none of its samples anew', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    CardAccess.take({'all': true});
    addTearDown(CardAccess.clear);
    await _open(tester, _Api()..comCard = const ComCard('com-tide', false), const Size(390, 840), phoneRoute: true);
    await tester.tap(find.byTooltip('Profile'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Change banner'));
    await tester.pumpAndSettle();
    final samples = find.byWidgetPredicate((w) => w is ComBannerView && w.still);
    final list = find.ancestor(of: samples.first, matching: find.byType(CustomScrollView));
    final before = tester.widgetList(samples).toList();
    final tall = tester.getSize(list).height;
    for (int height = 40; height <= 320; height += 40) {
      tester.view.viewInsets = FakeViewPadding(bottom: height * tester.view.devicePixelRatio);
      await tester.pump(const Duration(milliseconds: 16));
    }
    await tester.pumpAndSettle();
    expect(tester.getSize(list).height, lessThan(tall - 150));
    final after = tester.widgetList(samples).toList();
    expect(after, isNotEmpty);
    for (final (i, sample) in after.indexed) {
      expect(sample, same(before[i]));
    }
    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    // It's another list for another width and another size of text.
    final first = samples.at(1);
    final size = tester.getSize(first), name = tester.getSize(find.text('Automatic')).height;
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    await tester.pumpAndSettle();
    expect(tester.getSize(find.text('Automatic')).height, greaterThan(name));
    tester.view.physicalSize = Size(360 * tester.view.devicePixelRatio, 840 * tester.view.devicePixelRatio);
    await tester.pumpAndSettle();
    expect(tester.getSize(first).width, size.width - 30);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('without a card that has a banner, a COM profile has the plain one and the picker says why', (
    tester,
  ) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    addTearDown(CardAccess.clear);
    CardAccess.take({
      'all': false,
      'hidden': [for (final s in cardStyles) s.id],
    });
    final api = _Api()..comCard = const ComCard('plain', false);
    await _open(tester, api, const Size(1400, 900), phoneRoute: false);
    await tester.tap(find.byTooltip('Profile'));
    await tester.pumpAndSettle();
    expect(tester.widget<ComBannerView>(find.byType(ComBannerView).first).banner, same(plainComBanner));
    await tester.tap(find.text('Change banner'));
    await tester.pumpAndSettle();
    expect(find.byWidgetPredicate((w) => w is ComBannerView && w.still), findsOneWidget);
    expect(find.text('Automatic'), findsOneWidget);
    expect(find.byType(ChoiceChip), findsNothing);
    expect(find.textContaining('Banners come with player cards.'), findsOneWidget);
    // The owners and admins have them all.
    CardAccess.take({'all': true});
    await tester.pumpAndSettle();
    for (final name in ['Christmas', 'Painted landscapes', 'Pixel', 'From COM cards', 'From player cards']) {
      expect(find.widgetWithText(ChoiceChip, name), findsOneWidget, reason: name);
    }
    for (final banner in [...moreComBanners.reversed.take(5), ...cardComBanners.take(2)]) {
      await tester.enterText(find.byType(TextField).last, banner.name);
      await tester.pumpAndSettle();
      expect(find.byWidgetPredicate((w) => w is ComBannerView && w.still && w.banner == banner), findsOneWidget);
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final size in [const Size(320, 640), const Size(1400, 900)]) {
    testWidgets('opening COM shows the Christmas banner of the day once at ${size.width}', (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(
        disableAnimations: true,
      );
      addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
      CardAccess.take({'all': false, 'added': const <String>[]});
      addTearDown(CardAccess.clear);
      final phone = size.width < 700;
      final until = DateTime.now().add(const Duration(days: 4)).millisecondsSinceEpoch;
      final api = _Api()
        ..christmas = {
          'banners': ['christmas-village', 'santa-flight'],
          'today': 'santa-flight',
          'total': 5,
          'until': until,
        };
      await _open(tester, api, size, phoneRoute: phone);
      expect(find.text('You got a Christmas banner'), findsOneWidget);
      expect(find.text('Santa’s Flight'), findsOneWidget);
      expect(find.text('2 of 5 collected. Open COM tomorrow for the next one.'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('Use it'));
      await tester.pumpAndSettle();
      expect(api.calls.last, {'comBanner': 'santa-flight'});
      expect(find.text('You got a Christmas banner'), findsNothing);
      // Not again at the next answers.
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      expect(find.text('You got a Christmas banner'), findsNothing);
      await tester.tap(find.byTooltip('Profile'));
      await tester.pumpAndSettle();
      expect(tester.widget<ComBannerView>(find.byType(ComBannerView).first).banner.id, 'santa-flight');
      // Both can be picked, though their cards aren't out.
      await tester.tap(phone ? find.byTooltip('Change banner') : find.text('Change banner'));
      await tester.pumpAndSettle();
      for (final (name, there) in [('Christmas Village', true), ('Santa’s Flight', true), ('The Great Fir', false)]) {
        await tester.enterText(find.byType(TextField).last, name);
        await tester.pumpAndSettle();
        expect(
          find.byWidgetPredicate((w) => w is ComBannerView && w.still && w.banner.name == name),
          there ? findsOneWidget : findsNothing,
          reason: name,
        );
      }
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('the Christmas banner waits while you’re in a match', (tester) async {
    final api = _Api()
      ..match = _match
      ..christmas = {
        'banners': ['christmas-village'],
        'today': 'christmas-village',
      };
    await _open(tester, api, const Size(1400, 900));
    expect(find.text('You got a Christmas banner'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('someone else’s COM profile shows their banner, without a way to change it', (tester) async {
    final api = _Api()..peerComBanner = 'jade-dragon';
    await _open(tester, api, const Size(1400, 980), kind: 'com-report', phoneRoute: false);
    await tester.tap(find.text('Echo  ·  EchoGame'));
    await tester.pumpAndSettle();
    expect(tester.widget<ComBannerView>(find.byType(ComBannerView)).banner.id, 'jade-dragon');
    expect(find.text('Change banner'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('room details and result reference the current match', (tester) async {
    final api = _Api()..match = _match;
    await _open(tester, api, const Size(360, 800));
    expect(find.text('Join Coalition voice'), findsNothing);
    await tester.tap(find.text('Share room details'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'Friendly');
    await tester.enterText(find.byType(TextField).last, '123');
    await tester.pump();
    await tester.tap(find.text('Share room'));
    await tester.pumpAndSettle();
    expect(api.calls.last?['lobby'], 'Friendly');
    expect(api.calls.last?['matchId'], 'game');
    expect(find.text('No contest'), findsNothing);
    await tester.ensureVisible(find.text('Vote to close map'));
    await tester.tap(find.text('Vote to close map'));
    await tester.pumpAndSettle();
    expect(api.calls.last, {'action': 'closeMap', 'matchId': 'game', 'vote': true});
    expect(find.text('Coalition  1/1'), findsOneWidget);
    expect(find.text('The Breach  0/1'), findsOneWidget);
    await tester.tap(find.text('Withdraw vote'));
    await tester.pumpAndSettle();
    expect(api.calls.last?['vote'], false);
    api.match = {..._match, 'closeVote': null};
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(find.text('Vote to close map'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final size in const [Size(320, 720), Size(1280, 900)]) {
    testWidgets('streamer mode covers the room and password on $size', (tester) async {
      final api = _Api()..hosted = true;
      await _open(tester, api, size);
      // Turned on from Play, before there's a match.
      await tester.ensureVisible(find.text('Streamer mode'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Streamer mode'));
      await tester.pumpAndSettle();
      expect(find.text('Streamer mode is on'), findsOneWidget);
      expect((await SharedPreferences.getInstance()).getBool('streamerMode'), true);
      Future<void> show(String lobby, String password) async {
        api.match = {..._match, 'autoHost': true, 'lobby': lobby, 'password': password};
        await tester.pump(const Duration(seconds: 4));
        await tester.pumpAndSettle();
      }

      await show('COM01', '654321');
      final room = find.textContaining('COM01', findRichText: true);
      final password = find.textContaining('654321', findRichText: true);
      expect(room, findsNothing);
      expect(password, findsNothing);
      expect(find.text('Room  ·  ••••••••'), findsOneWidget);
      expect(find.text('Password  ·  ••••••••'), findsOneWidget);

      // Copying works without showing it.
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String;
        return null;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
      await tester.ensureVisible(find.byTooltip('Copy Password'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Copy Password'));
      await tester.pump();
      expect(copied, '654321');
      expect(password, findsNothing);

      // The eye shows only that one, for ten seconds.
      await tester.tap(find.byTooltip('Show password'));
      await tester.pump();
      expect(password, findsOneWidget);
      expect(room, findsNothing);
      await tester.pump(const Duration(seconds: 11));
      expect(password, findsNothing);

      // A new room starts covered, even while the last one was showing.
      await tester.tap(find.byTooltip('Show room'));
      await tester.pump();
      expect(room, findsOneWidget);
      await show('COM02', '111222');
      expect(find.textContaining('COM02', findRichText: true), findsNothing);
      expect(find.textContaining('111222', findRichText: true), findsNothing);

      // Off shows both. On again covers them, whatever was showing.
      await tester.ensureVisible(find.text('Streamer mode is on'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Streamer mode is on'));
      await tester.pumpAndSettle();
      expect(find.text('Room  ·  COM02'), findsOneWidget);
      expect(find.text('Password  ·  111222'), findsOneWidget);
      expect(find.byTooltip('Show password'), findsNothing);
      await tester.tap(find.text('Streamer mode'));
      await tester.pumpAndSettle();
      expect(find.textContaining('111222', findRichText: true), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('streamer mode covers the room while you share it', (tester) async {
    final api = _Api()..match = _match;
    await _open(tester, api, const Size(360, 800));
    await tester.tap(find.text('Streamer mode'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Share room details'));
    await tester.pumpAndSettle();
    expect(tester.widgetList<TextField>(find.byType(TextField)).map((f) => f.obscureText), [true, true]);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('invite timer runs once, then Notifications still accepts', (tester) async {
    final api = _Api();
    await _open(tester, api, const Size(1350, 900));
    api.invite = true;
    await tester.pump(const Duration(seconds: 4));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(tester.getCenter(find.text('Accept')).dx, greaterThan(900));
    final meter = find.byType(LinearProgressIndicator);
    expect(tester.widget<LinearProgressIndicator>(meter).value, closeTo(.9, .02));
    await tester.pump(const Duration(seconds: 5));
    expect(tester.widget<LinearProgressIndicator>(meter).value, closeTo(.4, .02));
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(find.text('Accept'), findsNothing);
    await tester.tap(find.byTooltip('Notifications'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Accept'));
    await tester.pumpAndSettle();
    expect(api.guest, isTrue);
    expect(find.text('No notifications yet.'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a server without acceptance support cannot start a 1v1 until it upgrades', (tester) async {
    final api = _Api()..readyCheck = false;
    await _open(tester, api, const Size(1350, 970));
    await tester.tap(find.text('1v1'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Waiting for the COM server update'), findsOneWidget);
    final button = find.widgetWithText(FilledButton, 'Find a match');
    expect(tester.widget<FilledButton>(button).onPressed, isNull);
    api.readyCheck = true;
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(find.textContaining('Waiting for the COM server update'), findsNothing);
    await tester.tap(find.text('Find a match'));
    await tester.pumpAndSettle();
    expect(api.calls.last, {'action': 'joinReady', 'size': 1});
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('fresh sessions keep opened invites and room notices read, without repeating the toast', (tester) async {
    final api = _Api()
      ..roomNotice = {'id': 'game', 'size': 1, 'seen': 0}
      ..invite = true;
    final bell = find.byTooltip('Notifications');
    final badge = find.descendant(of: bell, matching: find.byType(Badge));
    Future<void> reload() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await _open(tester, api, const Size(1350, 900));
    }

    await reload();
    expect(api.shownInvite, true);
    await reload();
    expect(find.text('Accept'), findsNothing);
    expect(tester.widget<Badge>(badge).isLabelVisible, true);
    await tester.tap(bell);
    await tester.pumpAndSettle();
    expect(api.seenInvite, true);
    expect(tester.widget<Badge>(badge).isLabelVisible, false);
    await reload();
    expect(find.text('Accept'), findsNothing);
    expect(tester.widget<Badge>(badge).isLabelVisible, false);
    await tester.tap(bell);
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.done_all_rounded), findsOneWidget);
    expect(find.text('Accept'), findsOneWidget);
    await tester.tap(find.byTooltip('Dismiss notification'));
    await tester.pumpAndSettle();
    expect(find.textContaining('closed early'), findsNothing);
    await reload();
    await tester.tap(bell);
    await tester.pumpAndSettle();
    expect(find.textContaining('closed early'), findsNothing);
    expect(api.calls.where((a) => a?['action'] == 'readNotifications'), hasLength(1));
    expect(api.calls.where((a) => a?['action'] == 'inviteShown'), hasLength(1));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a previous room failure appears only in Notifications and stays read across queue refreshes', (
    tester,
  ) async {
    final api = _Api()
      ..result = {'outcome': 'failed', 'size': 1}
      ..roomNotice = {'id': 'legacy', 'size': 1, 'seen': 0};
    await _open(tester, api, const Size(1350, 900));
    final bell = find.byTooltip('Notifications');
    final badge = find.descendant(of: bell, matching: find.text('1'));
    final failure = find.textContaining('closed early');
    expect(failure, findsNothing);
    expect(badge, findsOneWidget);
    await tester.tap(bell);
    await tester.pumpAndSettle();
    expect(failure, findsOneWidget);
    expect(find.textContaining('1v1  ·  Critical Ops room'), findsOneWidget);
    expect(badge, findsNothing);
    await tester.tap(bell);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Find a match'));
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(failure, findsNothing);
    expect(badge, findsNothing);
    await tester.tap(bell);
    await tester.pumpAndSettle();
    expect(failure, findsOneWidget);
    expect(api.calls.where((a) => a?['action'] == 'readNotifications'), hasLength(1));
    expect(find.text('Searching 1v1'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('closing an active room leaves no fallback banner and shares the phone inbox with invites', (
    tester,
  ) async {
    final api = _Api()..match = _match;
    await _open(tester, api, const Size(320, 680));
    api.match = null;
    api.invite = true;
    api.result = {'outcome': 'failed', 'size': 1};
    api.roomNotice = {'id': 'game', 'size': 1, 'ended': 1750000000000, 'seen': 0};
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(find.textContaining('Match closed'), findsNothing);
    expect(find.textContaining('closed early'), findsNothing);
    final bell = find.byTooltip('Notifications');
    expect(find.descendant(of: bell, matching: find.text('2')), findsOneWidget);
    await tester.tap(bell);
    await tester.pumpAndSettle();
    expect(find.text('Accept'), findsOneWidget);
    expect(find.textContaining('closed early'), findsOneWidget);
    expect(api.calls.last?['matchId'], 'game');
    api.roomNotice = {'id': 'second', 'size': 2, 'ended': 1750001000000, 'seen': 0};
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(find.textContaining('2v2  ·  Critical Ops room'), findsOneWidget);
    expect(api.calls.last?['matchId'], 'second');
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('mobile notifications and regional conversations stay alongside the search', (tester) async {
    final api = _Api()..invite = true;
    await _open(tester, api, const Size(320, 680));
    expect(find.text('Accept'), findsNothing);
    await tester.tap(find.byTooltip('Notifications'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Decline'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Find a match'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Chat'));
    await tester.pumpAndSettle();
    expect(api.readChannels, contains('global'));
    await tester.tap(find.text('Global'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<PopupMenuItem<String>>(find.widgetWithText(PopupMenuItem<String>, 'Party chat')).enabled,
      isFalse,
    );
    for (final region in ['Europe', 'North America', 'South America', 'Turkey', 'Asia']) {
      expect(find.text(region), findsOneWidget);
    }
    await tester.tap(find.text('Turkey'));
    await tester.pumpAndSettle();
    expect(api.readChannels, contains('tr'));
    await tester.enterText(find.byType(TextField).last, 'Ready?');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await tester.tap(find.text('Send'));
    await tester.pump();
    expect(api.sent, [('tr', 'Ready?')]);
    await tester.pump(const Duration(seconds: 4));
    expect(api.calls.last?['action'], 'pulse');
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final size in [const Size(320, 680), const Size(1450, 980)]) {
    testWidgets('the Chat tab only counts messages that tag you at $size', (tester) async {
      final badge = find.descendant(of: find.byTooltip('Chat'), matching: find.byType(Badge));
      await _open(tester, _Api(), size, chats: {'global': (unread: 40, mentions: 0), 'eu': (unread: 7, mentions: 0)});
      expect(tester.widget<Badge>(badge).isLabelVisible, isFalse);
      await tester.pumpWidget(const SizedBox.shrink());

      await _open(tester, _Api(), size, chats: {'global': (unread: 40, mentions: 0), 'tr': (unread: 9, mentions: 2)});
      expect(tester.widget<Badge>(badge).isLabelVisible, isTrue);
      expect(find.descendant(of: badge, matching: find.text('2')), findsOneWidget);
      await tester.tap(find.byTooltip('Chat'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Global'));
      await tester.pumpAndSettle();
      // The list says which chat it's in, and nothing about the ones that are only busy.
      expect(
        find.descendant(of: find.widgetWithText(PopupMenuItem<String>, 'Turkey'), matching: find.text('2')),
        findsOneWidget,
      );
      expect(find.descendant(of: find.byType(PopupMenuItem<String>), matching: find.byType(Badge)), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  for (final size in [const Size(390, 844), const Size(1450, 980)]) {
    testWidgets('the Chat tab counts every new party message until you read them at $size', (tester) async {
      final badge = find.descendant(of: find.byTooltip('Chat'), matching: find.byType(Badge));
      final api = _Api()
        ..guest = true
        ..partyUnread = 3;
      await _open(tester, api, size, chats: {'eu': (unread: 7, mentions: 0)});
      expect(find.descendant(of: badge, matching: find.text('3')), findsOneWidget);
      await tester.tap(find.byTooltip('Chat'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Global'));
      await tester.pumpAndSettle();
      final party = find.widgetWithText(PopupMenuItem<String>, 'Party chat');
      expect(find.descendant(of: party, matching: find.text('3')), findsOneWidget);
      await tester.tap(party);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      // Read, also before the next check says so.
      expect(tester.widget<Badge>(badge).isLabelVisible, isFalse);
      api.partyUnread = 1;
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
      expect(find.descendant(of: badge, matching: find.text('1')), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  // Side by side 132 wide, on a phone 116. Not where half would look softer than the whole picture.
  for (final (size, ratio, width) in [
    (const Size(1280, 4000), 1.0, 432),
    (const Size(1280, 4000), 2.625, 432),
    (const Size(390, 4000), 3.0, 432),
    (const Size(1280, 4000), 3.0, 864),
    (const Size(390, 4000), 3.5, 864),
  ]) {
    testWidgets('History decodes its map pictures $width wide at ${size.width} x $ratio', (tester) async {
      final cache = PaintingBinding.instance.imageCache..clear();
      await _open(tester, _PlayedAll(), size, ratio: ratio, kind: 'com-history');
      for (var i = 0; i < 200 && (i < 5 || cache.pendingImageCount > 0); i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump();
      }
      for (final map in _mapFiles) {
        final shown = find.descendant(of: _mapPicture(map, whole: width == 864), matching: find.byType(RawImage));
        final picture = tester.widget<RawImage>(shown).image!;
        expect((picture.width, picture.height), (width, width * 9 ~/ 16), reason: map);
      }
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('History shows scores, Elo change and no-shows on a narrow phone', (tester) async {
    await _open(tester, _Api(), const Size(320, 640), kind: 'com-history');
    expect(find.textContaining('13 – 8'), findsOneWidget);
    expect(find.textContaining('Raid'), findsOneWidget);
    expect(find.text('61.0 damage / round · 0.57 kills / round'), findsOneWidget);
    expect(find.textContaining('(+16)'), findsOneWidget);
    expect(find.textContaining('12 kills'), findsOneWidget);
    expect(find.textContaining('(-100)'), findsOneWidget);
    await tester.ensureVisible(find.textContaining('13 – 8'));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('13 – 8'));
    await tester.pumpAndSettle();
    expect(find.text('Scoreboard'), findsOneWidget);
    expect(find.text('Echo'), findsOneWidget);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    expect(find.text('Scoreboard'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('whoever leaves a 5v5 by themselves is told what it costs, before and after', (tester) async {
    final api = _Api()
      ..hosted = true
      ..gameName = 'Scout'
      ..match = {..._match, 'size': 5, 'autoHost': true, 'lobby': 'JOIN', 'started': true, 'scores': [4, 2], 'room': null};
    await _open(tester, api, const Size(320, 720));
    expect(find.textContaining('If you leave and don’t come back'), findsOneWidget);
    expect(find.textContaining('If your whole team leaves'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    for (final (won, delta, text) in [(true, 0, 'Left early, no Elo'), (false, -32, 'Left early, double Elo lost')]) {
      final api = _Api()
        ..result = {..._finalBoard(5, won: won), 'leaver': true, 'delta': delta, 'rating': 1200 + delta, 'performance': null};
      await _open(tester, api, const Size(320, 800), inFront: true);
      expect(find.text(won ? 'Victory' : 'Defeat'), findsOneWidget);
      expect(find.text(text), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('a team that walks out sees what it costs, and the other one what it wins', (tester) async {
    final api = _Api()
      ..hosted = true
      ..gameName = 'Scout'
      ..match = {
        ..._match,
        'autoHost': true,
        'lobby': 'JOIN',
        'started': true,
        'scores': [4, 2],
        'room': null,
      };
    await _open(tester, api, const Size(320, 720));
    expect(find.textContaining('If your whole team leaves before the end'), findsOneWidget);
    expect(find.textContaining('The other team left'), findsNothing);
    for (final (team, text) in [
      ('B', 'The other team left. You win if they don’t come back in time.'),
      ('A', 'Your team left the game. Rejoin in time, or you lose double Elo and can’t queue for a while.'),
    ]) {
      api.match = {
        ...api.match!,
        'walkout': {'team': team, 'seconds': 115},
      };
      await tester.pump(const Duration(seconds: 4));
      await tester.pump();
      expect(find.text(text), findsOneWidget);
      expect(find.text('1:55'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
    api.match = null;
    api.cooldown = 300;
    api.result = {..._finalBoard(1, won: false), 'left': true, 'delta': -32, 'rating': 968, 'performance': null};
    windowActive.value = true;
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(find.text('Defeat'), findsOneWidget);
    expect(find.text('Left early, double Elo lost'), findsOneWidget);
    expect(find.text('-32 Elo'), findsOneWidget);
    expect(tester.takeException(), isNull);
    api.result = {..._finalBoard(1), 'left': true, 'matchId': 'next'};
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('1v1 shows live roster, chat and no voice button, timeout blocks new searches', (tester) async {
    final api = _Api()
      ..hosted = true
      ..gameName = 'Scout'
      ..match = {
        ..._match,
        'chatId': 'match1',
        'autoHost': true,
        'lobby': 'JOIN',
        'joinSeconds': 230,
        'started': true,
        'scores': [0, 0],
        'room': null,
        'players': [
          {..._me, 'gameName': 'Scout', 'team': 'A', 'captain': true, 'joined': true},
          {..._guest, 'gameName': 'Echo', 'team': 'B', 'captain': true, 'joined': false},
        ],
      };
    await _open(tester, api, const Size(1200, 820));
    expect(find.text('In room'), findsOneWidget);
    expect(find.text('Missing'), findsOneWidget);
    expect(find.text('1/2 in the room'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(find.text('Vote to close map'), findsOneWidget);
    expect(find.textContaining('Until everyone has joined'), findsOneWidget);
    expect(find.text('Join Coalition voice'), findsNothing);
    await tester.tap(find.text('Match chat'));
    await tester.pumpAndSettle();
    expect(api.readChannels, contains('match1'));
    await tester.enterText(find.byType(TextField).last, 'Ready?');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await tester.tap(find.text('Send'));
    await tester.pump();
    expect(api.sent, [('match1', 'Ready?')]);
    api.match = null;
    api.cooldown = 300;
    api.result = {'size': 1, 'outcome': 'missed', 'matchId': 'game', 'delta': -100, 'rating': 900};
    windowActive.value = true;
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(find.text('-100 Elo'), findsOneWidget);
    expect(find.text('Scoreboard'), findsNothing);
    await tester.tap(find.text('Exit to Play'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(find.text('Find a match'), findsNothing);
    final blocked = find.widgetWithText(FilledButton, 'You can’t search for a match');
    expect(tester.widget<FilledButton>(blocked).onPressed, isNull);
    expect(find.textContaining('Missed a game · '), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final glass in [false, true]) {
    testWidgets('desktop uses the Appearance palette and keeps the angled action (glass $glass)', (tester) async {
      final look = Appearance.instance;
      final previous = (look.season, look.accentColor, look.frosted);
      addTearDown(() {
        look.setSeason(previous.$1);
        look.setAccent(previous.$2);
        look.setFrosted(previous.$3);
      });
      if (glass) {
        look.setAccent(accentChoices.firstWhere((c) => c.$1 == 'Orange').$2);
      } else {
        look.setSeason('winter');
      }
      look.setFrosted(glass);
      await _open(tester, _Api(), const Size(1650, 1050));
      expect(tester.widget<Text>(find.text('COM')).style!.color, accent);
      final modes = tester.widgetList<MotionSurface>(find.byType(MotionSurface)).toList();
      expect(modes.map((m) => m.color), [cardColor, surfaceColor, surfaceColor]);
      final button = find.widgetWithText(FilledButton, 'Find a match');
      final material = tester.widget<Material>(find.descendant(of: button, matching: find.byType(Material)).first);
      expect(material.color, accent);
      expect(material.shape, isA<BeveledRectangleBorder>());
      final body = find.ancestor(of: find.text('COM'), matching: find.byType(DecoratedBox));
      expect(
        tester
            .widgetList<DecoratedBox>(body)
            .where((b) => b.decoration is BoxDecoration && (b.decoration as BoxDecoration).gradient != null),
        isEmpty,
      );
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  for (final width in [375.0, 1350.0]) {
    testWidgets('COM ease-in-out drawer slides both ways at width $width', (tester) async {
      await _open(tester, _Api(), Size(width, 860));
      await tester.tap(find.byTooltip('Notifications'));
      await tester.pump();
      final title = find.text('Notifications');
      double left() => tester.getTopLeft(title).dx;
      final start = left();
      const step = Duration(milliseconds: 70);
      await tester.pump(step);
      final first = left();
      await tester.pump(step);
      final middle = left();
      await tester.pump(step);
      final last = left();
      await tester.pump(step);
      final end = left();
      final distance = start - end;
      expect(distance, greaterThan(300));
      expect(start - first, inExclusiveRange(0.0, distance * .2));
      expect(start - middle, closeTo(distance * .5, distance * .05));
      expect(last - end, inExclusiveRange(0.0, distance * .2));

      await tester.tap(find.byTooltip('Close'));
      await tester.pump();
      const exitStep = Duration(milliseconds: 56);
      await tester.pump(exitStep);
      expect(left(), closeTo(last, 1));
      await tester.pump(exitStep);
      expect(left(), closeTo(middle, 1));
      await tester.pumpAndSettle();
      expect(title, findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('a quick reversal keeps one conversation active and the queue mounted', (tester) async {
    final api = _Api();
    await _open(tester, api, const Size(1350, 880));
    await tester.tap(find.text('Find a match'));
    await tester.pumpAndSettle();
    final chat = find.byTooltip('Chat');
    await tester.tap(chat);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 170));
    await tester.tap(chat);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tap(chat);
    await tester.pumpAndSettle();
    expect(api.readChannels.where((id) => id == 'global'), hasLength(1));
    expect(find.text('Global'), findsOneWidget);
    await tester.tap(find.byTooltip('Notifications'));
    await tester.pumpAndSettle();
    expect(find.text('Notifications'), findsOneWidget);
    expect(find.text('Searching 5v5'), findsOneWidget);
    expect(api.queued, 5);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('the COM drawer opens immediately when animations are disabled', (tester) async {
    final platform = tester.binding.platformDispatcher;
    platform.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(platform.clearAccessibilityFeaturesTestValue);
    await _open(tester, _Api(), const Size(1350, 880));
    await tester.tap(find.byTooltip('Notifications'));
    await tester.pump();
    expect(tester.getTopLeft(find.text('Notifications')).dx, lessThan(1000));
    await tester.tap(find.byTooltip('Close'));
    await tester.pump();
    await tester.pump();
    expect(find.text('Notifications'), findsNothing);
    await tester.tap(find.byTooltip('Missions'));
    await tester.pump();
    await tester.pump();
    expect(find.text('Moonwake').hitTestable(), findsOneWidget);
    await tester.tap(find.byTooltip('Close'));
    await tester.pump();
    await tester.pump();
    expect(find.text('Moonwake'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final phone in [false, true]) {
    testWidgets('COM replaces the chat header and opens Profile on ${phone ? "phone" : "desktop"}', (tester) async {
      final api = _Api()
        ..rated = true
        ..gameName = 'ScoutInGame';
      await _open(tester, api, phone ? const Size(320, 740) : const Size(1830, 1100), phoneRoute: phone);
      expect(find.byTooltip('Search messages'), findsNothing);
      expect(find.byTooltip('Pinned messages'), findsNothing);
      expect(find.text('Play'), findsNothing);
      expect(find.byType(BackButton), phone ? findsOneWidget : findsNothing);
      final profile = find.byTooltip('Profile');
      if (!phone) expect(tester.getCenter(profile).dy, lessThan(tester.getCenter(find.byTooltip('Notifications')).dy));
      await tester.tap(profile);
      await tester.pumpAndSettle();
      expect(find.text('Your matches in this mode will appear here.'), findsOneWidget);
      await tester.tap(find.text('2v2').last);
      await tester.pumpAndSettle();
      expect(find.text('75.0%'), findsOneWidget);
      expect(find.text('#12'), findsOneWidget);
      expect(find.textContaining('13 – 8'), findsOneWidget);
      expect(find.textContaining('13 – 8  ·  Raid'), findsOneWidget);
      expect(find.text('61.0 damage / round · 0.57 kills / round'), findsOneWidget);
      expect(find.text('9.0'), findsOneWidget);
      expect(find.text('640.0'), findsOneWidget);
      expect(find.text('3.00'), findsOneWidget);
      expect(find.textContaining('1670'), findsNothing);
      expect(find.textContaining('Ranked, season'), findsNothing);
      expect(find.text('Lifetime stats'), findsOneWidget);
      expect(tester.getTopRight(find.text('4321 / 3000')).dx, closeTo(tester.getTopRight(find.text('1570')).dx, 1));
      expect(tester.getTopRight(find.text('187 / 145')).dx, closeTo(tester.getTopRight(find.text('78')).dx, 1));
      expect(find.textContaining('Elo change  +2'), findsOneWidget);
      expect(find.textContaining('12 kills'), findsOneWidget);
      expect(find.textContaining('6 kills · – deaths'), findsOneWidget);
      await tester.ensureVisible(find.textContaining('13 – 8'));
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('13 – 8'));
      await tester.pumpAndSettle();
      expect(find.text('Scoreboard'), findsOneWidget);
      expect(find.text('Echo'), findsOneWidget);
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      expect(find.text('Scoreboard'), findsNothing);
      final graph = find.byKey(const ValueKey('com-elo-plot'));
      await tester.ensureVisible(graph);
      await tester.pumpAndSettle();
      await tester.tapAt(tester.getTopLeft(graph) + const Offset(10, 30));
      await tester.pumpAndSettle();
      expect(find.text('1014 Elo'), findsOneWidget);
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
      expect(api.historyReads, 1);
      expect(api.officialReads, 1);
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      expect(find.text('Elo history'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('COM panels reach the edges of a phone with their contents clear of them', (tester) async {
    const screen = Rect.fromLTWH(0, 0, 402, 874);
    tester.view.padding = const FakeViewPadding(top: 59, bottom: 34);
    tester.view.viewPadding = const FakeViewPadding(top: 59, bottom: 34);
    await _open(tester, _Api()..admin = true, screen.size, phoneRoute: true);
    expect(tester.getRect(find.byType(BackButton)).top, greaterThanOrEqualTo(59));
    for (final (panel, title) in [
      ('Chat', 'Chat'),
      ('Notifications', 'Notifications'),
      ('Friends', 'Friends'),
      ('Profile', 'Profile'),
      ('Missions', 'Missions'),
      ('COM Admin', 'COM Admin'),
    ]) {
      await tester.tap(find.byTooltip(panel).first);
      await step(tester);
      final heading = find.text(title).last;
      final surface = find.ancestor(of: heading, matching: find.byType(Material)).first;
      expect(tester.getRect(surface), screen, reason: panel);
      expect(tester.getRect(heading).top, greaterThanOrEqualTo(59), reason: panel);
      expect(tester.getRect(find.byTooltip('Close').last).top, greaterThanOrEqualTo(59), reason: panel);
      if (panel == 'Chat') {
        final box = tester.getRect(find.byType(TextField).last);
        expect(box.bottom, lessThan(screen.bottom));
        expect(box.bottom, greaterThan(screen.bottom - 34 - 30));
      }
      await tester.tap(find.byTooltip('Close').last);
      await step(tester);
    }
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('In a call, the bar back to it fills the top of COM on a phone and the chat starts under it', (
    tester,
  ) async {
    tester.view.padding = const FakeViewPadding(top: 59, bottom: 34);
    tester.view.viewPadding = const FakeViewPadding(top: 59, bottom: 34);
    await _open(tester, _Api(), const Size(402, 874), phoneRoute: true);
    final state = tester.widget<ChatScreen>(find.byType(ChatScreen)).state;
    state.voice.connecting = true;
    // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
    state.notifyListeners();
    await step(tester);
    final call = tester.getRect(
      find.ancestor(of: find.byIcon(Icons.volume_up_rounded), matching: find.byType(Material)).first,
    );
    expect(call.top, 0);
    expect(tester.getRect(find.byIcon(Icons.volume_up_rounded)).top, greaterThanOrEqualTo(59));
    // The space behind the status bar isn't kept twice.
    expect(tester.getRect(find.byType(BackButton)).top, inInclusiveRange(call.bottom, call.bottom + 30));
    await tester.tap(find.byTooltip('Chat'));
    await step(tester);
    final chat = find.ancestor(of: find.text('Chat').last, matching: find.byType(Material)).first;
    expect(tester.getRect(chat), Rect.fromLTRB(0, call.bottom, 402, 874));
    state.voice.connecting = false;
    // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
    state.notifyListeners();
    await step(tester);
    expect(tester.getRect(chat), const Rect.fromLTWH(0, 0, 402, 874));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('COM on a tablet keeps its page, buttons and chat below the status bar', (tester) async {
    tester.view.padding = const FakeViewPadding(top: 24, bottom: 20);
    tester.view.viewPadding = const FakeViewPadding(top: 24, bottom: 20);
    await _open(tester, _Api(), const Size(1194, 834), phoneRoute: false);
    expect(tester.getRect(find.byTooltip('Profile')).top, greaterThanOrEqualTo(24));
    await tester.tap(find.byTooltip('Chat'));
    await tester.pumpAndSettle();
    final chat = find.ancestor(of: find.text('Chat').last, matching: find.byType(Material)).first;
    expect(tester.getRect(chat), const Rect.fromLTRB(1194 - 58 - 390 + 12, 24, 1194 - 58 - 12, 834 - 20));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('profile handles inaccessible history, retries, and yields to a new match while searching', (
    tester,
  ) async {
    final api = _Api()..noHistory = true;
    await _open(tester, api, const Size(1200, 850));
    await tester.tap(find.text('Find a match'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Profile'));
    await tester.pumpAndSettle();
    expect(find.text('Retry'), findsOneWidget);
    api.noHistory = false;
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(api.historyReads, 2);
    expect(api.officialReads, 0);
    expect(find.text('Elo history'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(api.calls.last?['action'], 'pulse');
    api.queued = null;
    api.match = _match;
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(find.text('Elo history'), findsNothing);
    expect(find.text('Share room details'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  test('per-round stats weight by played rounds, prefer host counts and skip unknown samples', () {
    ComResult game(Map<String, dynamic> stats) => ComResult.fromJson({'size': 1, 'outcome': 'loss', ...stats});
    final old = game({
      'scores': [4, 9],
      'kills': 4,
      'damage': 629,
    });
    final current = game({
      'scores': [8, 9],
      'rounds': 18,
      'kills': 10,
    });
    final empty = game({
      'scores': [0, 0],
      'damage': 80,
      'kills': 4,
    });
    expect(ComResult.perRound([old], (g) => g.kills, 2), '0.31');
    expect(ComResult.perRound([old, current, empty], (g) => g.damage, 1), '48.4');
    expect(ComResult.perRound([old, current, empty], (g) => g.kills, 2), '0.45');
    expect(ComResult.perRound([empty], (g) => g.damage, 1), '–');
  });

  test('search sound plays only on confirmed joins, including a party leader starting the search', () async {
    final cues = ComCues(), api = _Api()..guest = true;
    final idle = await api.matchmaking('com');
    expect(cues.change(null, idle), isNull);
    expect(cues.change(idle, idle), isNull);
    api.queued = 5;
    final queued = await api.matchmaking('com');
    expect(cues.change(idle, queued), ComCue.searching);
    expect(cues.change(null, queued), isNull);
    expect(cues.change(queued, queued), isNull);
    expect(cues.change(queued, idle), ComCue.queueEnded);
    expect(cues.change(queued, idle, action: 'leave'), ComCue.leaving);
    expect(cues.change(idle, idle, action: 'leave'), isNull);
    expect(cues.change(idle, queued), ComCue.searching);
    api.queued = null;
    api.offer = _offer;
    expect(cues.change(idle, await api.matchmaking('com')), ComCue.found);
  });

  for (final reduced in [false, true]) {
    testWidgets('the search button flows until the search ends, reduced motion $reduced', (tester) async {
      if (reduced) {
        final platform = tester.binding.platformDispatcher;
        platform.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
        addTearDown(platform.clearAccessibilityFeaturesTestValue);
      }
      final api = _Api();
      await _open(tester, api, const Size(1350, 1020));
      windowActive.value = true;
      final flow = find.byWidgetPredicate((w) => w is CustomPaint && '${w.painter.runtimeType}' == '_SearchFlow');
      expect(flow, findsNothing);
      await tester.tap(find.text('Find a match'));
      await tester.pump();
      expect(flow, findsOneWidget);
      await tester.pump(const Duration(milliseconds: 330));
      final button = tester.renderObject(flow);
      var paints = 0;
      final painter = tester.widget<CustomPaint>(flow).painter!;
      void count() => paints++;
      painter.addListener(count);
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(paints, reduced ? 0 : greaterThan(5));
      painter.removeListener(count);
      expect(tester.renderObject(flow), same(button));
      expect(find.text('Leave queue').hitTestable(), findsOneWidget);
      await tester.tap(find.text('Leave queue'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 330));
      expect(flow, findsNothing);
      expect(find.text('Find a match').hitTestable(), findsOneWidget);
      await tester.pumpAndSettle();
      expect(api.queued, isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('the search button turns to glass with the look, and back', (tester) async {
    final look = Appearance.instance;
    addTearDown(() => look.setFrosted(false));
    final api = _Api();
    await _open(tester, api, const Size(1350, 1020));
    await tester.tap(find.text('Find a match'));
    await tester.pumpAndSettle();
    Color? ink() => DefaultTextStyle.of(tester.element(find.text('Searching 5v5'))).style.color;
    expect(ink(), accentInk);
    look.setFrosted(true);
    await tester.pumpAndSettle();
    expect(ink(), Colors.white);
    look.setFrosted(false);
    await tester.pumpAndSettle();
    expect(ink(), accentInk);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  test('search gradient takes the accent, or the seasonal colors while a season is on', () {
    for (final (_, accent) in accentChoices) {
      expect(searchColors(accent, null).first, accent);
    }
    for (final season in seasonalThemes) {
      expect(searchColors(season.accent, season.glows).toSet(), season.glows.toSet());
      for (final tone in searchTones(searchColors(season.accent, season.glows), const Color(0xFF182509))) {
        expect(tone.computeLuminance(), greaterThan(.2));
      }
    }
  });

  test('search gradient stays readable and loops without a seam on any accent', () {
    for (var hue = 0; hue < 360; hue += 15) {
      for (final light in [.25, .5, .75]) {
        final accent = HSLColor.fromAHSL(1, hue.toDouble(), .8, light).toColor();
        final ink = accent.computeLuminance() > .35 ? Color.lerp(Colors.black, accent, .14)! : Colors.white;
        final tones = searchTones(searchColors(accent, null), ink);
        expect(tones.first, tones.last);
        for (final tone in tones) {
          final a = tone.computeLuminance() + .05, b = ink.computeLuminance() + .05;
          expect(a > b ? a / b : b / a, greaterThanOrEqualTo(4.49), reason: '$accent');
        }
      }
    }
  });

  test('ready sounds are distinct and never replay on repeated state or channel changes', () async {
    final cues = ComCues();
    final api = _Api()..offer = {..._offer};
    final initial = await api.matchmaking('com');
    expect(cues.change(null, initial), ComCue.found);
    expect(cues.change(initial, initial), isNull);
    expect(cues.change(null, initial), isNull);
    final accepted = await api.matchmaking('com', {'action': 'acceptMatch'});
    expect(cues.change(initial, accepted), ComCue.accepted);
    expect(cues.change(accepted, accepted), isNull);
    api.offer = null;
    expect(cues.change(accepted, await api.matchmaking('com')), ComCue.cancelled);
    api.match = _match;
    expect(cues.change(accepted, await api.matchmaking('com')), isNull);
    for (final cue in ComCue.values) {
      final audio = await rootBundle.load('assets/sounds/com_${cue.name}.mp3');
      expect(audio.lengthInBytes, greaterThan(4000));
    }
  });

  test('results, ranks, parties and invites each sound once', () {
    ComState at({
      Map<String, dynamic>? result,
      int rating = 1000,
      String title = 'Striker',
      int wins = 1,
      int party = 1,
      Object? invites,
      Object? offer,
    }) => ComState.fromJson({
      'readyCheck': true,
      'queues': [
        {'size': 5, 'title': title, 'rating': rating, 'wins': wins, 'losses': 0},
      ],
      'party': [
        for (int i = 0; i < party; i++) {'id': '$i', 'username': 'p$i', 'gameName': 'p$i'},
      ],
      'invites': invites,
      'result': result,
      'offer': offer,
    });
    final idle = at();
    for (final (outcome, cue) in [
      ('win', ComCue.win),
      ('loss', ComCue.loss),
      ('missed', ComCue.missed),
      ('void', ComCue.closed),
    ]) {
      final cues = ComCues(), ended = at(result: {'matchId': outcome, 'size': 5, 'outcome': outcome});
      expect(cues.change(idle, ended), cue);
      expect(cues.change(ended, ended), isNull);
      expect(cues.change(null, ended), isNull);
    }
    // A cheater's ban waits for Play when another page hears of it first.
    final cheated = at(result: {'matchId': 'c', 'size': 5, 'outcome': 'void', 'cheater': true}), later = ComCues();
    expect(later.change(idle, cheated, play: false), isNull);
    expect(later.change(null, cheated), ComCue.cheater);
    expect(later.change(null, cheated), isNull);
    ComCue? rank(int rating, int delta, {int wins = 3, String outcome = 'win', List<bool>? legend}) => ComCues.rank(
      at(
        wins: wins,
        result: {
          'matchId': 'a',
          'size': 5,
          'outcome': outcome,
          'rating': rating,
          'delta': delta,
          'legend': ?legend,
        },
      ),
    );
    expect(rank(1235, 18), ComCue.rankUp);
    expect(rank(1225, 1), ComCue.rankUp);
    expect(rank(1850, 18, legend: [false, true]), ComCue.rankUp);
    expect(rank(1850, 1, legend: [true, false]), ComCue.rankDown);
    expect(rank(1850, 18, legend: [true, true]), isNull);
    expect(rank(990, -16, outcome: 'loss'), ComCue.rankDown);
    expect(rank(1000, -16, outcome: 'loss'), isNull);
    expect(rank(1010, 8), isNull);
    expect(rank(984, -16, wins: 1, outcome: 'loss'), isNull); // your first rank
    expect(rank(900, -100, wins: 0, outcome: 'missed'), isNull);
    final cues = ComCues();
    expect(cues.change(idle, at(party: 2)), ComCue.partyJoin);
    expect(cues.change(at(party: 2), idle), ComCue.partyLeave);
    final invited = at(
      invites: [
        {'id': 'x', 'username': 'X', 'sent': 1},
      ],
    );
    expect(cues.change(idle, invited), ComCue.invite);
    expect(cues.change(null, invited), isNull);
    ComState check(int accepted) => at(
      offer: {'id': 'o', 'size': 5, 'mode': 'Defuse', 'ready': false, 'accepted': accepted, 'seconds': 9, 'maps': []},
    );
    expect(cues.change(idle, check(0)), ComCue.found);
    expect(cues.change(check(0), check(1)), ComCue.playerAccept);
    expect(cues.change(check(1), check(2), action: 'acceptMatch'), ComCue.youAccept);
    expect(cues.change(check(2), check(2)), isNull);
  });

  test('every COM map has a bundled widescreen screenshot', () async {
    for (final map in _mapFiles) {
      final bytes = await rootBundle.load('assets/com_maps/$map.webp');
      final codec = await ui.instantiateImageCodec(bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes));
      addTearDown(codec.dispose);
      final image = (await codec.getNextFrame()).image;
      addTearDown(image.dispose);
      expect(image.width / image.height, closeTo(16 / 9, .01), reason: map);
    }
  });

  for (final width in [320.0, 1440.0]) {
    testWidgets('ready check, live acceptance, vote and selected map at $width', (tester) async {
      final api = _Api()..offer = {..._offer};
      await _open(tester, api, Size(width, 750));
      expect(find.text('Match found'), findsOneWidget);
      expect(find.text('0 of 2 accepted'), findsOneWidget);
      expect(find.text('If you don’t accept, you can’t queue for 2 minutes.'), findsOneWidget);
      await tester.tap(find.text('Accept match'));
      await tester.pumpAndSettle();
      expect(api.calls.where((c) => c?['action'] == 'acceptMatch').single?['matchId'], 'offer42');
      expect(find.text('1 of 2 accepted'), findsOneWidget);
      expect(find.text('Accept match'), findsNothing);
      expect(find.textContaining('you can’t queue'), findsNothing);
      api.offer = {..._offer, 'accepted': 2, 'ready': true, 'seconds': 15, 'maps': _maps};
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(find.text('Vote for a map'), findsOneWidget);
      expect(find.text('Impasse'), findsOneWidget);
      expect(find.text('Overhaul'), findsOneWidget);
      for (final map in ['impasse', 'overhaul', 'warehouse']) {
        final thumbnail = _mapPicture(map, whole: width > 400); // the ballot's cards are wide there
        expect(thumbnail, findsOneWidget);
        final size = tester.getSize(thumbnail);
        expect(size.width / size.height, closeTo(16 / 9, .01));
      }
      await tester.ensureVisible(find.text('Warehouse'));
      await tester.tap(find.text('Warehouse'));
      await tester.pumpAndSettle();
      expect(api.calls.where((c) => c?['action'] == 'pickMap').single, {
        'action': 'pickMap',
        'matchId': 'offer42',
        'vote': 'Warehouse',
      });
      expect(find.text('1 of 2 voted'), findsOneWidget);
      api.offer = null;
      api.match = {..._match, 'mode': 'Elimination', 'map': 'Warehouse'};
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(find.textContaining('Elimination  ·  Warehouse'), findsOneWidget);
      expect(_mapPicture('warehouse', whole: false), findsOneWidget);
      expect(find.textContaining('Match cancelled'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  for (final (kind, entry) in [('com-ranks', '1005 Elo'), ('com-history', '13 – 8')]) {
    testWidgets('$kind keeps showing its own list during a game, which is only on Play', (tester) async {
      final api = _Api()..match = {..._match};
      await _open(tester, api, const Size(1540, 1020), kind: kind);
      expect(find.textContaining(entry), findsOneWidget);
      expect(find.text('Critical Ops room'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      await _open(tester, api, const Size(1540, 1020));
      expect(find.text('Critical Ops room'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    for (final phone in [false, true]) {
      testWidgets('a game that starts on $kind opens Play on a ${phone ? 'phone' : 'PC'}', (tester) async {
        final api = _Api()..offer = {..._offer};
        await _open(tester, api, phone ? const Size(402, 874) : const Size(1540, 1020), kind: kind, phoneRoute: phone);
        final state = tester.widget<ChatView>(find.byType(ChatView)).state;
        expect(state.chat!.channelId, 'page-id');
        await tester.tap(find.text('Accept match'));
        await tester.pumpAndSettle();
        api
          ..offer = null
          ..match = {..._match};
        await tester.pump(const Duration(seconds: 1));
        await tester.pumpAndSettle();
        expect(state.chat!.channelId, 'play-id');
        expect(find.text('Critical Ops room'), findsOneWidget);
        await tester.pumpWidget(const SizedBox.shrink());
      });
    }
  }

  testWidgets('a failed ready check dismisses the prompt and restores Play', (tester) async {
    final api = _Api()..offer = {..._offer};
    await _open(tester, api, const Size(1150, 760));
    await tester.tap(find.text('Accept match'));
    await tester.pumpAndSettle();
    api.offer = null;
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(find.text('Match found'), findsNothing);
    expect(find.text('Find a match'), findsOneWidget);
    expect(find.textContaining('Match cancelled'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a match someone else didn’t accept goes back to the search and says why', (tester) async {
    final api = _Api()..offer = {..._offer};
    await _open(tester, api, const Size(1150, 760));
    await tester.tap(find.text('Accept match'));
    await tester.pumpAndSettle();
    api
      ..offer = null
      ..queued = 1;
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Match found'), findsNothing);
    expect(find.text('Leave queue'), findsOneWidget);
    expect(find.textContaining('Match cancelled'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('the notification widget and chat overlay Play without moving or resizing it', (tester) async {
    await _open(tester, _Api(), const Size(1450, 980));
    final card = tester.getRect(find.byType(ProfileBanner));
    final action = tester.getRect(find.text('Find a match'));
    for (final panel in ['Notifications', 'Chat']) {
      await tester.tap(find.byTooltip(panel));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 140));
      expect(tester.getRect(find.byType(ProfileBanner)), card);
      await tester.pumpAndSettle();
      expect(tester.getRect(find.byType(ProfileBanner)), card);
      expect(tester.getRect(find.text('Find a match')), action);
      if (panel == 'Notifications') {
        final drawer = find.ancestor(of: find.text(panel), matching: find.byType(Material)).first;
        expect(tester.getRect(drawer), const Rect.fromLTWH(1450 - 58 - 366, 0, 366, 980));
        expect(tester.widget<Material>(drawer).elevation, 0);
      }
    }
    await tester.tapAt(const Offset(95, 190));
    await tester.pumpAndSettle();
    expect(find.text('Global'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final size in [const Size(320, 740), const Size(412, 850), const Size(1450, 980)]) {
    testWidgets('Friends shows who is in a match, queue or party and keeps up while open at $size', (tester) async {
      final api = _Api()..admin = true;
      await _open(tester, api, size);
      await tester.pump(const Duration(seconds: 6));
      expect(api.friendReads, 0);
      await tester.tap(find.byTooltip('Friends'));
      await tester.pumpAndSettle();
      final order = [
        'In COM  ·  3',
        'In game  ·  2v2  ·  8 – 5',
        'In queue  ·  5v5',
        'In party  ·  3/5',
        'Online  ·  1',
        'Ace',
        'Offline  ·  1',
        'Zen',
      ].map((text) => tester.getTopLeft(find.text(text)).dy).toList();
      expect(order, [...order]..sort());
      api.friendRows = [
        {..._guest, 'status': 'online', 'member': true, 'activity': 'match', 'size': 5},
      ];
      await tester.pump(const Duration(seconds: 5));
      await tester.pump();
      expect(find.text('In game  ·  5v5'), findsOneWidget); // no score until everyone has joined
      api.friendRows = [
        {..._guest, 'status': 'online', 'member': true},
      ];
      await tester.pump(const Duration(seconds: 5));
      await tester.pump();
      expect(find.text('In queue  ·  5v5'), findsNothing);
      expect(find.text('Online  ·  1'), findsOneWidget);
      api.failFriends = true;
      await tester.pump(const Duration(seconds: 5));
      await tester.pump();
      expect(find.text('Echo'), findsNothing);
      api.failFriends = false;
      await tester.tap(find.text('Retry'));
      await tester.pump();
      await tester.tap(find.text('Echo'));
      await tester.pumpAndSettle();
      expect(api.viewed, 'other');
      final reads = api.friendReads;
      await tester.pump(const Duration(seconds: 10));
      expect(api.friendReads, reads);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  for (final size in [const Size(320, 740), const Size(1450, 980)]) {
    testWidgets('a friend can be invited to the party from Friends at $size', (tester) async {
      final api = _Api()
        ..friendRows = [
          {..._guest, 'status': 'online', 'member': true},
          {'id': 'nova', 'username': 'Nova#7729', 'status': 'online', 'member': true, 'activity': 'party', 'party': 3},
          {'id': 'out', 'username': 'Out#1111', 'status': 'online', 'member': false},
          {'id': 'zen', 'username': 'Zen#6731', 'status': 'offline', 'member': true},
        ];
      await _open(tester, api, size);
      await tester.tap(find.byTooltip('Friends'));
      await tester.pumpAndSettle();
      final row = find.ancestor(of: find.text('Echo'), matching: find.byType(ListTile));
      final invite = find.descendant(of: find.byType(ListTile), matching: find.byTooltip('Invite to party'));
      expect(invite, findsOneWidget);
      expect(find.byTooltip('Message'), findsNWidgets(4));
      await tester.tap(invite);
      await tester.pumpAndSettle();
      expect(api.calls.any((c) => c?['action'] == 'invite' && c?['other'] == 'other'), isTrue);
      expect(find.descendant(of: row, matching: find.byTooltip('Pending')), findsOneWidget);
      expect(invite, findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('a friend’s DM opens beside COM without leaving the queue at $size', (tester) async {
      final api = _Api()..queued = 5;
      await _open(tester, api, size);
      final state = tester.widget<ComView>(find.byType(ComView)).state;
      await tester.tap(find.byTooltip('Friends'));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));
      // Nobody can be invited while you're searching.
      expect(find.descendant(of: find.byType(ListTile), matching: find.byTooltip('Invite to party')), findsNothing);
      final row = find.ancestor(of: find.text('Echo'), matching: find.byType(ListTile));
      await tester.tap(find.descendant(of: row, matching: find.byTooltip('Message')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(api.readChannels, contains('dm-channel'));
      expect(state.besideChat?.channelId, 'dm-channel');
      expect(state.showFriends, isFalse);
      api.calls.clear();
      await tester.pump(const Duration(seconds: 5));
      expect(api.calls.any((c) => c?['action'] == 'pulse'), isTrue);
      await tester.tap(find.byTooltip('Back'));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));
      expect(state.besideChat, isNull);
      expect(find.text('Echo'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  group('a check with nothing new but the time left', () {
    // How often the page was drawn while three checks came in. (The clock on the wall stands still meanwhile, so the
    // seconds that are left stay the same too.)
    Future<int> drawn(WidgetTester tester) async {
      var times = 0;
      debugOnRebuildDirtyWidget = (element, _) {
        if ('${element.widget.runtimeType}' == '_ComFrame') times++;
      };
      for (var i = 0; i < 3; i++) {
        await tester.pump(const Duration(seconds: 4));
        await tester.pump();
      }
      debugOnRebuildDirtyWidget = null;
      return times;
    }

    Future<void> check(WidgetTester tester) async {
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
    }

    Map<String, dynamic> game({int join = 230, int walkout = 100, String gone = 'B', List<int> scores = const [2, 1]}) => {
      ..._match,
      'autoHost': true,
      'lobby': 'JOIN',
      'joinSeconds': join,
      'walkout': {'team': gone, 'seconds': walkout},
      'scores': scores,
    };
    void searching(_Api api) => api
      ..queued = 5
      ..waiting = 1;
    void inParty(_Api api) => api.guest = true;
    void playing(_Api api) => api.match = game();

    for (final (where, start, tick) in [
      ('a search', searching, (_Api api) => api.secondsLeft = 299),
      ('a party', inParty, (_Api api) {}),
      ('a game', playing, (_Api api) => api.match = game(join: 229, walkout: 99)),
    ]) {
      testWidgets('leaves the page alone during $where', (tester) async {
        final api = _Api();
        start(api);
        await _open(tester, api, const Size(1350, 900));
        expect(await drawn(tester), 0);
        tick(api);
        api.calls.clear();
        expect(await drawn(tester), 0);
        expect(api.calls.length, 3);
        await tester.pumpWidget(const SizedBox.shrink());
      });
    }

    Finder badge(String tip, String count) =>
        find.descendant(of: find.byTooltip(tip), matching: find.widgetWithText(Badge, count));
    for (final (what, start, change, shows) in <(String, void Function(_Api), void Function(_Api), Finder Function())>[
      ('who else is searching', searching, (api) => api.waiting = 3, () => find.text('3 in queue')),
      ('the match you could be in', searching, (api) => api.fill = 4, () => find.text('4 of 10 players found')),
      ('a wider range', searching, (api) => api.range = 150, () => find.textContaining('±150 Elo')),
      ('a time the server moved', searching, (api) => api.secondsLeft = 200, () => find.text('3:20')),
      ('the end of the search', searching, (api) => api.queued = null, () => find.text('Find a match')),
      ('a match found', searching, (api) => api.offer = _offer, () => find.text('Match found')),
      ('an invitation', searching, (api) => api.invite = true, () => badge('Notifications', '1')),
      (
        'a notice',
        searching,
        (api) => api.roomNotice = {'id': 'legacy', 'size': 1, 'seen': 0},
        () => badge('Notifications', '1'),
      ),
      ('a whole party', inParty, (api) => api.fullParty = true, () => find.text('Party  ·  5/5')),
      ('a message in the party', inParty, (api) => api.partyUnread = 1, () => badge('Chat', '1')),
      ('a timeout', inParty, (api) => api.cooldown = 300, () => find.text('You can’t search for a match')),
      ('the score', playing, (api) => api.match = game(scores: [3, 1]), () => find.text('3 – 1')),
      ('less time to join', playing, (api) => api.match = game(join: 90), () => find.text('1:30')),
      ('less time to come back', playing, (api) => api.match = game(walkout: 40), () => find.text('0:40')),
      (
        'the other team being gone',
        playing,
        (api) => api.match = game(gone: 'A'),
        () => find.textContaining('Your team'),
      ),
      ('the game’s end', playing, (api) => api.match = null, () => find.text('Find a match')),
    ]) {
      testWidgets('one with $what is shown', (tester) async {
        final api = _Api();
        start(api);
        await _open(tester, api, const Size(1350, 900));
        await check(tester);
        expect(shows(), findsNothing);
        change(api);
        await check(tester);
        expect(shows(), findsOneWidget);
        await check(tester);
        expect(shows(), findsOneWidget);
        await tester.pumpWidget(const SizedBox.shrink());
      });
    }

    testWidgets('a message in the party after you read its chat is counted', (tester) async {
      final api = _Api()..guest = true;
      await _open(tester, api, const Size(1350, 900));
      await tester.tap(find.byTooltip('Chat'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Global'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(PopupMenuItem<String>, 'Party chat'));
      await tester.pumpAndSettle();
      await check(tester);
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      await check(tester);
      api.partyUnread = 1;
      await check(tester);
      expect(badge('Chat', '1'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('an error goes with the next answer, also when that says the same as before', (tester) async {
      final api = _Api();
      searching(api);
      await _open(tester, api, const Size(1350, 900));
      await check(tester);
      api.failing = true;
      await check(tester);
      expect(find.text('Retry'), findsOneWidget);
      api.failing = false;
      await check(tester);
      expect(find.text('Retry'), findsNothing);
      expect(await drawn(tester), 0);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    // A phone's page isn't drawn again by itself for what changed in the server: these come with a check.
    for (final phone in [true, false]) {
      testWidgets('what’s new in the server itself still comes on a ${phone ? 'phone' : 'PC'}', (tester) async {
        final api = _Api()..guest = true;
        searching(api);
        await _open(tester, api, phone ? const Size(390, 844) : const Size(1350, 900), phoneRoute: phone);
        final state = tester.widget<ComView>(find.byType(ComView)).state;
        final busy = find.byWidgetPredicate((w) => w is Avatar && w.name == 'Echo#1234' && w.status == 'dnd');
        await check(tester);
        expect(busy, findsNothing);
        state.setGroup(_server(play: true, others: 'dnd', chats: {'eu': (unread: 3, mentions: 2)}));
        await check(tester);
        expect(badge('Chat', '2'), findsOneWidget);
        if (!phone) expect(busy, findsWidgets); // (a phone's party shows no statuses)
        expect(await drawn(tester), 0);
        await tester.pumpWidget(const SizedBox.shrink());
      });
    }
  });

  testWidgets('a covered Windows queue still detects a match and stops polling after cancellation', (tester) async {
    final api = _Api()..queued = 5;
    await _open(tester, api, const Size(1350, 900));
    addTearDown(() => windowShown.value = true);
    windowShown.value = false;
    api.queued = null;
    api.offer = _offer;
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(find.text('Match found'), findsOneWidget);
    api.offer = null;
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    final count = api.calls.length;
    await tester.pump(const Duration(seconds: 5));
    expect(api.calls.length, count);
    await tester.pumpWidget(const SizedBox.shrink());
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  // Away from COM: the search goes on without its page, and what it finds shows over whatever is open.
  Future<(AppState, List<String>)> leave(WidgetTester tester, _Api api) async {
    await _open(tester, api, const Size(1350, 900));
    final state = tester.widget<ComView>(find.byType(ComView)).state;
    final opened = <String>[];
    state.showFromNotification = opened.add;
    state.comWatch.onMatch = (target) => opened.add('match:$target');
    addTearDown(() => windowShown.value = true);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLanguage.names.keys,
        home: Scaffold(body: IncomingCallBanner(state)),
      ),
    );
    await tester.pumpAndSettle();
    return (state, opened);
  }

  testWidgets('a search goes on in another server and its match can be accepted there', (tester) async {
    final api = _Api()..queued = 1;
    final (state, opened) = await leave(tester, api);
    state.comWatch.follow('com', (await api.matchmaking('com')), target: 'group:com:play');
    api.calls.clear();
    await tester.pump(const Duration(seconds: 4));
    expect(api.calls, [
      {'action': 'pulse'},
    ]);
    expect(find.text('Match found'), findsNothing);
    api
      ..queued = null
      ..offer = _offer;
    // The server wakes the app when it finds one: no waiting for the next check.
    await state.comWatch.refresh();
    await tester.pumpAndSettle();
    expect(find.text('Match found'), findsOneWidget);
    expect(find.text('1v1  ·  Elimination'), findsOneWidget);
    expect(opened, ['match:group:com:play']);
    await tester.pump(const Duration(seconds: 2));
    expect(opened, hasLength(1)); // not again with every check
    await tester.tap(find.bySemanticsLabel('Accept match'));
    await tester.pumpAndSettle();
    expect(api.calls, contains(equals({'action': 'acceptMatch', 'matchId': 'offer42'})));
    expect(opened, ['match:group:com:play', 'group:com:play']);
    expect(find.text('Match found'), findsNothing);
    // Everyone accepted and the map is chosen: the game's room is on Play.
    api
      ..offer = null
      ..match = {..._match};
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(opened, ['match:group:com:play', 'group:com:play', 'match:group:com:play']);
    await tester.pump(const Duration(seconds: 20));
    expect(opened, hasLength(3));
    state.comWatch.stop();
  });

  for (final phone in [false, true]) {
    testWidgets('a match found while another page covers Play closes that page on a ${phone ? 'phone' : 'PC'}', (
      tester,
    ) async {
      final api = _Api()..queued = 1;
      await _open(tester, api, phone ? const Size(402, 874) : const Size(1540, 1020), phoneRoute: phone);
      final navigator = tester.state<NavigatorState>(find.byType(Navigator).first);
      for (final text in ['Settings', 'Sound']) {
        unawaited(navigator.push(MaterialPageRoute<void>(builder: (_) => Scaffold(body: Text(text)))));
        await tester.pumpAndSettle();
      }
      api
        ..queued = null
        ..offer = _offer;
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
      expect(find.text('Sound'), findsNothing);
      expect(find.text('Settings'), findsNothing);
      expect(find.text('Accept match'), findsOneWidget);
      expect(navigator.canPop(), isFalse);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('a match found over unsaved work leaves it open, with the card to accept on', (tester) async {
    final api = _Api()..queued = 1;
    await _open(tester, api, const Size(1540, 1020), phoneRoute: false);
    final state = tester.widget<ChatView>(find.byType(ChatView)).state;
    final navigator = tester.state<NavigatorState>(find.byType(Navigator).first);
    unawaited(navigator.push(MaterialPageRoute<void>(builder: (_) => const _Editor())));
    await tester.pumpAndSettle();
    api
      ..queued = null
      ..offer = _offer;
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(find.byType(_Editor), findsOneWidget);
    expect(state.comWatch.offer?.id, 'offer42');
    navigator.pop();
    await tester.pumpAndSettle();
    expect(state.comWatch.offer, isNull); // Play shows it itself
    expect(find.text('Accept match'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('an answer to a match that a restarting server missed can be given again', (tester) async {
    final api = _Api()..queued = 1;
    final (state, _) = await leave(tester, api);
    api
      ..queued = null
      ..offer = _offer;
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    api.answerFailure = ApiException(502, 'Bad gateway');
    await tester.tap(find.bySemanticsLabel('Decline'));
    await tester.pumpAndSettle();
    expect(find.text('Match found'), findsOneWidget);
    api.answerFailure = null;
    await tester.tap(find.bySemanticsLabel('Decline'));
    await tester.pumpAndSettle();
    expect(find.text('Match found'), findsNothing);
    state.comWatch.stop();
  });

  testWidgets('declining a match away from COM ends the checks', (tester) async {
    final api = _Api()..queued = 1;
    final (_, opened) = await leave(tester, api);
    api
      ..queued = null
      ..offer = _offer;
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('Decline'));
    await tester.pumpAndSettle();
    expect(api.calls, contains(equals({'action': 'declineMatch', 'matchId': 'offer42'})));
    expect(find.text('Match found'), findsNothing);
    expect(opened, isEmpty);
    final count = api.calls.length;
    await tester.pump(const Duration(seconds: 20));
    expect(api.calls.length, count);
  });

  testWidgets('a search goes on out of sight, an idle COM does not', (tester) async {
    final api = _Api()..queued = 1;
    final (state, _) = await leave(tester, api);
    windowShown.value = false;
    var count = api.calls.length;
    await tester.pump(const Duration(seconds: 8));
    expect(api.calls.length, count + 2);
    api.queued = null; // the search ran out
    await tester.pump(const Duration(seconds: 4));
    count = api.calls.length;
    await tester.pump(const Duration(seconds: 30));
    expect(api.calls.length, count);
    expect(state.comWatch.offer, isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('Android keeps a search going behind its notification', (tester) async {
    const channel = MethodChannel('destinova/search');
    final notices = <Object?>[];
    var allowed = true;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      notices.add(call.method == 'show' ? (call.arguments as Map)['title'] : call.method);
      return call.method == 'show' ? allowed : null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));
    Future<void> press(String button) => tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      channel.name,
      channel.codec.encodeMethodCall(MethodCall(button)),
      (_) {},
    );

    allowed = false; // Android said no: it's asked again with the next check
    final api = _Api()..queued = 2;
    final (state, _) = await leave(tester, api);
    expect(notices.toSet(), {'Searching 2v2'});
    allowed = true;
    await tester.pump(const Duration(seconds: 4));
    notices.clear();
    await tester.pump(const Duration(seconds: 4));
    expect(notices, isEmpty);

    // In a game: three checks a minute keep the place in the queue.
    windowShown.value = false;
    api.calls.clear();
    await tester.pump(const Duration(seconds: 60));
    expect(api.calls.length, 3);
    // The server wakes the app for a match, which is then followed closely.
    api
      ..queued = null
      ..offer = _offer;
    await state.comWatch.refresh();
    await tester.pump();
    expect(notices, ['Match found']);
    api.calls.clear();
    await tester.pump(const Duration(seconds: 5));
    expect(api.calls.length, 5);

    // Someone didn't accept: back to searching, and out of it with the notification's button.
    api
      ..queued = 2
      ..offer = null;
    await tester.pump(const Duration(seconds: 1));
    expect(notices.last, 'Searching 2v2');
    api
      ..queued = null
      ..calls.clear();
    await press('leave');
    await tester.pump();
    expect(api.calls, [
      {'action': 'leave'},
    ]);
    expect(notices.last, 'hide');
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('a match chat is only seen by someone who is there to see it', (tester) async {
    final api = _Api()
      ..match = {..._match, 'chatId': 'match1'}
      ..write(1);
    await _open(tester, api, const Size(1400, 980));
    windowActive.value = true;
    final state = tester.widget<ComView>(find.byType(ComView)).state;
    Future<void> arrives(int seq) async {
      api.write(seq);
      state.live.retry('channel:match1');
      await step(tester);
    }

    // On Play with the chat closed, nothing is read.
    await step(tester);
    expect(api.readChannels, isEmpty);
    expect(api.seen, isEmpty);

    await tester.tap(find.text('Match chat'));
    await step(tester);
    expect(find.text('Message 1'), findsOneWidget);
    expect(api.seen, [('match1', 1)]);
    await arrives(2);
    expect(api.seen.last, ('match1', 2));

    // Left open beside Play while they're playing: shown, but nobody has seen it.
    await tester.pump(const Duration(seconds: 40));
    await arrives(3);
    expect(find.text('Message 3'), findsOneWidget);
    expect(api.seen.last, ('match1', 2));

    // Back at the mouse.
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: const Offset(300, 300));
    await mouse.moveTo(const Offset(320, 300));
    await step(tester);
    expect(api.seen.last, ('match1', 3));

    // A page over it hides it too.
    final navigator = tester.state<NavigatorState>(find.byType(Navigator).first);
    unawaited(navigator.push(PageRouteBuilder<void>(pageBuilder: (_, _, _) => const Scaffold(body: Text('Settings')))));
    await step(tester);
    await arrives(4);
    expect(api.seen.last, ('match1', 3));
    navigator.pop();
    await step(tester);
    expect(api.seen.last, ('match1', 4));

    // So does typing in the in-game chat over a game, a window of its own.
    final box = GameChat.instance
      ..open = true
      ..viewId = 99;
    addTearDown(() => box
      ..open = false
      ..viewId = null);
    await arrives(5);
    expect(api.seen.last, ('match1', 4));
    box
      ..open = false
      ..viewId = null;
    await tester.tap(find.text('Message 5'));
    await step(tester);
    expect(api.seen.last, ('match1', 5));
    await tester.pumpWidget(const SizedBox.shrink());
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('COM party chat sends to the private channel', (tester) async {
    final api = _Api()..fullParty = true;
    await _open(tester, api, const Size(1400, 980));
    for (final item in [find.byTooltip('Chat'), find.text('Global'), find.text('Party chat')]) {
      await tester.tap(item);
      await tester.pumpAndSettle();
    }
    expect(api.readChannels, contains('party1'));
    await tester.enterText(find.byType(TextField).last, 'Ready?');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await tester.tap(find.text('Send'));
    await tester.pump();
    expect(api.sent, [('party1', 'Ready?')]);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final (size, locale) in [
    (const Size(1400, 980), null),
    (const Size(402, 874), null),
    (const Size(320, 740), const Locale('fr')),
    (const Size(320, 740), const Locale('nl')),
  ]) {
    testWidgets('Party voice shows who is in it and asks before joining at $size $locale', (tester) async {
      final api = _Api()..fullParty = true;
      await _open(tester, api, size, locale: locale);
      final state = tester.widget<ComView>(find.byType(ComView)).state;
      final strings = AppLocalizations.of(tester.element(find.byType(ComView)))!;
      final join = find.widgetWithText(TextButton, strings.joinVoice);
      expect(join, findsOneWidget);
      expect(tester.takeException(), isNull);
      state.group!.rooms.add(VoiceRoom('com-party-party1', 'Party voice', [User('other', 'Echo#1234'), User('nova', 'Nova#7729')]));
      // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
      state.notifyListeners();
      await tester.pump();
      final row = find.ancestor(of: join, matching: find.byType(Row)).first;
      expect(find.descendant(of: row, matching: find.byType(Avatar)), findsNWidgets(2));
      expect(tester.takeException(), isNull);
      // It asks first, naming the party's voice.
      await tester.tap(join);
      await tester.pumpAndSettle();
      expect(find.text(strings.joinRoom(strings.comPartyVoice)), findsOneWidget);
      await tester.tap(find.widgetWithText(TextButton, strings.cancel));
      await tester.pumpAndSettle();
      // Not again while it connects.
      state.voice.connecting = true;
      // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
      state.voice.notifyListeners();
      await tester.pump();
      expect(tester.widget<TextButton>(join).onPressed, isNull);
      state.voice.connecting = false;
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('Party voice is beside the party chat during a match', (tester) async {
    final api = _Api()
      ..fullParty = true
      ..match = {..._match, 'chatId': 'game'};
    await _open(tester, api, const Size(402, 874));
    expect(find.text('Join voice'), findsNothing);
    await tester.tap(find.byTooltip('Chat'));
    await tester.pumpAndSettle();
    expect(find.text('Join voice'), findsNothing);
    await tester.tap(find.text('Match chat').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Party chat'));
    await tester.pumpAndSettle();
    expect(find.text('Join voice'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('No party voice button from a server without it', (tester) async {
    final api = _Api()
      ..fullParty = true
      ..partyVoice = false;
    await _open(tester, api, const Size(402, 874));
    expect(find.text('Join voice'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final size in [const Size(1400, 980), const Size(320, 740)]) {
    testWidgets('Staff start and stop a boost for everyone on $size', (tester) async {
      final api = _Api()..staff = true;
      await _open(tester, api, size, kind: 'com-log');
      Future<void> tap(Finder finder) async {
        await tester.ensureVisible(finder);
        await tester.pumpAndSettle();
        await tester.tap(finder);
        await tester.pumpAndSettle();
      }

      await tap(find.text('Start boost'));
      await tap(find.text('+15'));
      await tap(find.text('3×'));
      await tester.enterText(find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField)), '90');
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tap(find.widgetWithText(FilledButton, 'Start boost').last);
      expect(api.staffCalls.last, {'action': 'boost', 'elo': 15, 'xp': 3, 'minutes': 90});
      expect(find.text('+15 Elo per win · 3× mission XP'), findsOneWidget);
      await tap(find.text('Stop boost'));
      expect(api.staffCalls.last, {'action': 'endBoost'});
      expect(find.text('Start boost'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('Players see the boost that is on for everyone on $size', (tester) async {
      await _open(tester, _Api()..boost = {'elo': 10, 'xp': 1, 'until': 1750000000000}, size);
      expect(find.textContaining('+10 Elo per win · Until'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('Staff can review and close a private COM ticket in chat', (tester) async {
    final api = _Api()..admin = true;
    await _open(tester, api, const Size(1400, 980));
    for (final item in [find.byTooltip('Chat'), find.text('Global'), find.text('#tickets')]) {
      await tester.tap(item);
      await tester.pumpAndSettle();
    }
    expect(find.text('Clip at 00:45'), findsOneWidget);
    await tester.tap(find.text('Close ticket'));
    await tester.pumpAndSettle();
    expect(find.text('No open reports'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('The ticket channel opens a report with the report form and lists your own', (tester) async {
    for (final size in [const Size(1400, 980), const Size(360, 740)]) {
      final api = _Api();
      await _open(tester, api, size, kind: 'com-ticket', owner: false);
      expect(find.text('My old report'), findsOneWidget);
      expect(find.text('Closed'), findsOneWidget);
      expect(find.text('Close ticket'), findsNothing);
      expect(find.text('Review player'), findsNothing);
      await tester.tap(find.text('Open a report'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Nova#1111'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Echo#1234').last);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, 'Clip at 00:45');
      await tester.pump();
      final send = find.widgetWithText(FilledButton, 'Send').last;
      expect(tester.widget<FilledButton>(send).onPressed, isNull);
      await tester.tap(find.text('What did they do?'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Team killing').last);
      await tester.pumpAndSettle();
      await tester.ensureVisible(send);
      await tester.tap(send);
      await tester.pumpAndSettle();
      expect(api.calls.whereType<Map<String, dynamic>>().last, {'target': 'other', 'game': 'game', 'proof': 'Clip at 00:45', 'reason': 'teamkill'});
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('A report shows who it is about, opens their COM profile and shows how the game went', (tester) async {
    for (final size in [const Size(1400, 980), const Size(360, 740)]) {
      final phone = size.width < 700;
      final api = _Api();
      await _open(tester, api, size, kind: 'com-report', phoneRoute: phone);
      Future<void> tap(Finder f) async {
        await tester.tap(f);
        await tester.pumpAndSettle();
      }

      expect(find.text('Reported player'), findsOneWidget);
      expect(find.textContaining('Castello'), findsOneWidget);
      expect(find.text('Defeat  ·  8 – 13'), findsOneWidget); // Their own score first.
      expect(find.text('21 kills · 12 deaths · 7 assists · 2300 damage'), findsOneWidget);

      await tap(find.text('Echo  ·  EchoGame'));
      expect(api.viewed, 'other');
      expect(find.text('Profile'), findsOneWidget);
      expect(find.text('75.0%'), findsOneWidget);
      await tap(find.byTooltip('Close'));
      expect(find.text('75.0%'), findsNothing);

      await tap(find.text('21 kills · 12 deaths · 7 assists · 2300 damage'));
      expect(find.text('Scoreboard'), findsOneWidget);
      expect(find.text('Orion'), findsOneWidget);
      expect(tester.takeException(), isNull);
      // A name on that scoreboard opens their profile over it.
      api.viewed = null;
      final orion = find.text('Orion');
      await tester.ensureVisible(orion);
      await tester.pumpAndSettle();
      await tap(orion);
      expect(api.viewed, 'p6');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('A COM profile that slides in on a phone moves its banner only once it is there', (tester) async {
    final api = _Api()..profileWait = const Duration(milliseconds: 60);
    await _open(tester, api, const Size(360, 740), kind: 'com-report', phoneRoute: true);
    await tester.tap(find.text('Echo  ·  EchoGame'));
    final banner = find.byType(ComBannerView);
    bool moves(Finder f) => TickerMode.valuesOf(tester.element(f)).enabled;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 10));
    expect(moves(find.byType(CircularProgressIndicator)), isTrue);
    for (var ms = 40; ms <= 250; ms += 30) {
      await tester.pump(const Duration(milliseconds: 30));
      if (ms >= 100) expect(moves(banner), isFalse, reason: 'at $ms ms');
    }
    await tester.pump(const Duration(milliseconds: 30));
    await tester.pump();
    expect(moves(banner), isTrue);

    // Away again: still while the finger or the button takes it out.
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Close'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(moves(banner), isFalse);
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox.shrink());
  }, variant: const TargetPlatformVariant({TargetPlatform.iOS, TargetPlatform.android}));

  testWidgets('Staff see who reported the player, and the stats come once the game is over', (tester) async {
    final api = _Api();
    final over = api.about!;
    api.about = {...over, 'reporter': {'id': 'nova', 'username': 'Nova#7729'}, 'live': true, 'result': null};
    await _open(tester, api, const Size(1400, 980), kind: 'com-report', phoneRoute: false);
    expect(find.text('Reported player  ·  Reported by Nova'), findsOneWidget);
    expect(find.text('Still being played. The stats show here once it ends.'), findsOneWidget);
    expect(find.byIcon(Icons.leaderboard_outlined), findsNothing);
    final state = tester.widget<ComReportBar>(find.byType(ComReportBar)).state;
    api.about = over;
    final group = state.group!;
    state.group = Group(
      id: group.id,
      name: group.name,
      isOwner: true,
      inviteCode: 'test',
      rooms: [],
      channels: group.channels,
      members: group.members,
    );
    // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
    state.notifyListeners();
    await tester.pumpAndSettle();
    expect(find.text('21 kills · 12 deaths · 7 assists · 2300 damage'), findsOneWidget);
    expect(api.aboutReads, 2);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final size in [const Size(1400, 980), const Size(1000, 800), const Size(360, 740)]) {
    testWidgets('COM admins void the reported game from its report, or change its result (${size.width})', (tester) async {
      final api = _Api()
        ..admin = true
        ..voidable = true;
      final over = api.about!;
      api.about = {...over, 'canCorrect': true, 'reason': 'cheating'};
      await _open(tester, api, size, kind: 'com-report', phoneRoute: size.width < 700);
      Future<void> tap(Finder f) async {
        await tester.ensureVisible(f);
        await tester.tap(f);
        await tester.pumpAndSettle();
      }

      final editor = find.byType(Dialog);
      Finder inside(Finder what) => find.descendant(of: editor, matching: what);
      await tap(find.text('Change result'));
      expect(api.resultCalls.single, {'matchId': 'game'});
      expect(inside(find.text('Score')), findsOneWidget);
      await tap(inside(find.byTooltip('Close')));
      expect(api.aboutReads, 1);

      await tap(find.text('Void game'));
      expect(inside(find.text('Score')), findsNothing);
      // What the player was reported for, and it can be something else.
      expect(tester.widget<ChoiceChip>(inside(find.widgetWithText(ChoiceChip, 'Cheating'))).selected, true);
      await tap(inside(find.widgetWithText(ChoiceChip, 'Griefing')));
      await tap(inside(find.widgetWithText(FilledButton, 'Review changes')));
      final request = {'matchId': 'game', 'void': true, 'reason': 'griefing', 'note': ''};
      expect(api.resultCalls.last, request);
      expect(inside(find.text('Void game · Griefing')), findsOneWidget);
      expect(inside(find.text('1016 → 1000 Elo')), findsNWidgets(5));
      expect(inside(find.text('984 → 1000 Elo')), findsNWidgets(4));
      api.about = {...api.about!, 'result': {'size': 5, 'outcome': 'reverted', 'map': 'Castello', 'mode': 'Tournament', 'ended': 1750000000000}};
      await tap(inside(find.widgetWithText(FilledButton, 'Confirm changes')));
      expect(api.resultCalls.last, {...request, 'confirm': 'v2'});
      expect(editor, findsNothing);
      // The report says so at once. It can still get a result, but not be voided again.
      expect(find.text('Match voided'), findsOneWidget);
      expect(find.text('This game no longer counts for anyone.'), findsOneWidget);
      expect(find.text('Void game'), findsNothing);
      expect(find.text('Change result'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('Whoever can’t change results has no buttons for it over a report', (tester) async {
    await _open(tester, _Api(), const Size(1400, 980), kind: 'com-report', phoneRoute: false);
    expect(find.text('Reported player'), findsOneWidget);
    expect(find.text('Change result'), findsNothing);
    expect(find.text('Void game'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('A report from a server that doesn’t say what it is about is just its conversation', (tester) async {
    await _open(tester, _Api()..about = null, const Size(1400, 980), kind: 'com-report', phoneRoute: false);
    expect(find.text('Reported player'), findsNothing);
    expect(find.byType(TextField), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Staff see and close open reports in the ticket channel', (tester) async {
    final api = _Api()..admin = true;
    await _open(tester, api, const Size(1400, 980), kind: 'com-ticket');
    expect(find.text('Clip at 00:45'), findsOneWidget);
    await tester.tap(find.text('Close ticket'));
    await tester.pumpAndSettle();
    expect(find.text('No open reports'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Reviewing a reported player opens on a timeout for what they were reported for', (tester) async {
    final api = _Api()..staff = true;
    await _open(tester, api, const Size(1400, 980), owner: false);
    api.admin = true; // for the ticket
    await tester.pump(const Duration(seconds: 4));
    for (final item in [find.byTooltip('Chat'), find.text('Global'), find.text('#tickets')]) {
      await tester.tap(item);
      await tester.pumpAndSettle();
    }
    expect(find.text('Team killing'), findsOneWidget);
    await tester.tap(find.text('Review player'));
    await tester.pumpAndSettle();
    expect(find.text('2 h · Offence 2'), findsOneWidget);
    expect(tester.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'Team killing ×1')).selected, true);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a timeout takes over the search button with its reason and the time left', (tester) async {
    final api = _Api()
      ..hosted = true
      ..gameName = 'Scout'
      ..timeoutReason = 'teamkill';
    for (final (size, seconds, left) in [
      (const Size(1400, 980), 6 * 86400 + 5 * 3600 + 60, '6 d 5 h'),
      (const Size(360, 740), 2 * 3600 + 5, '2:00:05'),
      (const Size(360, 740), 65, '1:05'),
    ]) {
      api.cooldown = seconds;
      await _open(tester, api, size);
      expect(find.text('Find a match'), findsNothing);
      final button = find.widgetWithText(FilledButton, 'You can’t search for a match');
      expect(tester.widget<FilledButton>(button).onPressed, isNull);
      expect(find.descendant(of: button, matching: find.text('Team killing · $left left')), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    }
    // Someone else's in the party: who, not what for.
    api
      ..guest = true
      ..timeoutReason = null
      ..timeoutPlayer = 'other';
    await _open(tester, api, const Size(1400, 980));
    expect(find.text('Echo can’t search for a match'), findsOneWidget);
    expect(find.text('1:05 left'), findsOneWidget);
    api.cooldown = 0;
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(find.text('Find a match'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Only the COM owner can pause and resume search from Admin', (tester) async {
    final api = _Api()..admin = true;
    await _open(tester, api, const Size(1400, 980));
    Future<void> tap(Finder f) async {
      await tester.tap(f);
      await tester.pumpAndSettle();
    }

    final admin = find.byTooltip('COM Admin');
    final toggle = find.byType(SwitchListTile);
    final button = find.ancestor(of: find.text('Find a match'), matching: find.bySubtype<FilledButton>());
    await tap(admin);
    expect(tester.widget<SwitchListTile>(toggle).value, true);
    await tap(toggle);
    expect(api.calls.last, {'action': 'setMatchmaking', 'enabled': false});
    expect(tester.widget<SwitchListTile>(toggle).value, false);
    await tap(admin);
    expect(find.text('Matchmaking is paused.'), findsOneWidget);
    expect(tester.widget<FilledButton>(button).onPressed, isNull);
    await tap(admin);
    await tap(toggle);
    expect(api.calls.last, {'action': 'setMatchmaking', 'enabled': true});
    await tap(admin);
    expect(find.text('Matchmaking is paused.'), findsNothing);
    expect(tester.widget<FilledButton>(button).onPressed, isNotNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('A COM admin on mobile sees a paused queue without an owner switch', (tester) async {
    final api = _Api()
      ..admin = true
      ..paused = true
      ..readyCheck = false;
    await _open(tester, api, const Size(320, 680), owner: false);
    expect(find.text('Matchmaking is paused.'), findsOneWidget);
    expect(find.textContaining('Waiting for the COM server'), findsNothing);
    await tester.tap(find.byTooltip('COM Admin'));
    await tester.pumpAndSettle();
    expect(find.byType(SwitchListTile), findsNothing);
    expect(find.widgetWithText(ListTile, 'Echo#1234'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final size in [const Size(320, 715), const Size(1500, 1000)]) {
    testWidgets('COM admin reviews a cheating ban, can opt out, and confirms the displayed preview at $size', (
      tester,
    ) async {
      final api = _Api()..admin = true;
      await _open(tester, api, size);
      Future<void> tap(Finder f) async {
        await tester.ensureVisible(f);
        await tester.tap(f);
        await tester.pumpAndSettle();
      }

      await tap(find.byTooltip('COM Admin'));
      if (size.width < 400) {
        tester.view.physicalSize = const Size(320, 320);
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField), 'Echo');
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        tester.view.physicalSize = size;
        await tester.pumpAndSettle();
      }
      await tap(find.widgetWithText(ListTile, 'Echo#1234'));
      expect(find.text('Grant COM Admin'), findsOneWidget);
      await tap(find.text('Ban from COM'));
      await tap(find.text('Cheating'));
      expect(tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value, true);
      await tap(find.byType(SwitchListTile));
      expect(tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value, false);
      await tap(find.byType(SwitchListTile));
      await tap(find.text('Review changes'));
      expect(api.adminCalls.last, {'action': 'ban', 'reason': 'cheating', 'reverse': true, 'target': 'other'});
      expect(find.text('Rated matches to reverse · 21'), findsOneWidget);
      expect(find.textContaining('980 →'), findsOneWidget);
      await tap(find.text('Confirm changes'));
      expect(api.adminCalls.last['confirm'], 'version');
      expect(find.widgetWithText(ListTile, 'Echo#1234'), findsNothing);
      api.admin = false;
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
      expect(find.byTooltip('COM Admin'), findsNothing);
      expect(find.text('Find a match'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('COM staff only get queue timeouts', (tester) async {
    final api = _Api()..staff = true;
    await _open(tester, api, const Size(320, 715), owner: false);
    Future<void> tap(Finder f) async {
      await tester.ensureVisible(f);
      await tester.pumpAndSettle();
      await tester.tap(f);
      await tester.pumpAndSettle();
    }

    expect(find.byTooltip('COM Admin'), findsNothing);
    await tap(find.byTooltip('COM Staff'));
    await tap(find.widgetWithText(ListTile, 'Echo#1234'));
    expect(find.text('Queue timeout'), findsOneWidget);
    for (final label in ['Ban from COM', 'Set Elo', 'Void a game', 'Make COM Staff', 'Grant COM Admin']) {
      expect(find.text(label), findsNothing);
    }
    expect(find.text('30 min · Offence 1'), findsOneWidget);
    await tap(find.text('Team killing ×1'));
    expect(find.text('2 h · Offence 2'), findsOneWidget);
    expect(find.textContaining('30 min → 2 h → 12 h → 1 d → 3 d → 7 d'), findsOneWidget);
    await tap(find.text('Review changes'));
    // The server picks the preset time.
    expect(api.adminCalls.last, {'action': 'timeout', 'reason': 'teamkill', 'target': 'other'});
    expect(find.text('Queue timeout · 2 h · Team killing · Offence 2'), findsOneWidget);
    expect(find.textContaining('lasts longer'), findsNothing);
    await tap(find.byTooltip('Back'));
    await tap(find.text('Custom time'));
    await tester.enterText(find.byType(TextField), '90');
    await tester.pump();
    await tap(find.text('Review changes'));
    expect(api.adminCalls.last, {'action': 'timeout', 'reason': 'teamkill', 'minutes': 90, 'target': 'other'});
    expect(find.text('Queue timeout · 1 h 30 min · Team killing · Offence 2'), findsOneWidget);
    // 'Other' has no preset, so it always needs a time.
    await tap(find.byTooltip('Back'));
    await tap(find.text('Other'));
    expect(find.text('Custom time'), findsNothing);
    await tester.enterText(find.byType(TextField), '');
    await tester.pump();
    expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Review changes')).onPressed, isNull);
    // One that lasts longer stays. Lifting it says what that does.
    await tap(find.byTooltip('Back'));
    api.targetUntil = DateTime.now().add(const Duration(days: 2)).millisecondsSinceEpoch;
    await tap(find.widgetWithText(ListTile, 'Echo#1234'));
    await tap(find.text('Lift queue timeout'));
    expect(find.textContaining('takes the offence back'), findsOneWidget);
    await tap(find.text('Queue timeout'));
    await tap(find.text('Review changes'));
    expect(find.textContaining('lasts longer'), findsOneWidget);
    api.staff = false;
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(find.byTooltip('COM Staff'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('The COM owner gives and removes the staff role', (tester) async {
    final api = _Api()..admin = true;
    await _open(tester, api, const Size(1500, 1000));
    Future<void> tap(Finder f) async {
      await tester.ensureVisible(f);
      await tester.tap(f);
      await tester.pumpAndSettle();
    }

    await tap(find.byTooltip('COM Admin'));
    await tap(find.widgetWithText(ListTile, 'Echo#1234'));
    expect(find.text('Grant COM Admin'), findsOneWidget);
    await tap(find.text('Make COM Staff'));
    expect(find.textContaining('COM staff can handle reports'), findsOneWidget);
    await tap(find.text('Review changes'));
    expect(api.adminCalls.last, {'action': 'staff', 'target': 'other'});
    await tap(find.text('Confirm changes'));
    api.targetRole = 'staff';
    await tap(find.widgetWithText(ListTile, 'Echo#1234'));
    expect(find.text('Make COM Staff'), findsNothing);
    expect(find.text('Grant COM Admin'), findsOneWidget);
    await tap(find.text('Remove COM Staff'));
    await tap(find.text('Review changes'));
    expect(api.adminCalls.last, {'action': 'revoke', 'target': 'other'});
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('desktop card hover and clicks skip the cut corners for all five seats', (tester) async {
    await _open(tester, _Api()..fullParty = true, const Size(1800, 1200));
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer();
    for (final user in _party) {
      final ink = find.descendant(of: find.byTooltip(user['username']!), matching: find.byType(InkWell));
      await mouse.moveTo(tester.getCenter(ink));
      await tester.pump(const Duration(milliseconds: 200));
      expect(ink.hitTestable(), findsOneWidget);
      for (final corner in [const Alignment(.97, -.98), const Alignment(-.97, .98), const Alignment(.97, .98)]) {
        expect(ink.hitTestable(at: corner), findsNothing);
      }
    }
    await mouse.removePointer();
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a changed rating refreshes the open profile once without reloading on ordinary polls', (tester) async {
    final api = _Api();
    await _open(tester, api, const Size(1350, 900));
    await tester.tap(find.byTooltip('Profile'));
    await tester.pumpAndSettle();
    expect(api.historyReads, 1);
    api.rated = true;
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(api.historyReads, 2);
    await tester.pump(const Duration(seconds: 4));
    expect(api.historyReads, 2);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('desktop 1440p fills the play area and still fits all controls', (tester) async {
    final api = _Api()
      ..hosted = true
      ..gameName = 'Scout';
    await _open(tester, api, const Size(2200, 1340));
    expect(tester.getSize(find.byType(ProfileBanner)).width, greaterThan(255));
    expect(tester.getSize(find.byType(StyledCard)).height, greaterThan(450));
    expect(tester.getBottomLeft(find.text('Find a match')).dy, lessThan(1320));
    expect(find.byIcon(Icons.add_rounded), findsNWidgets(4));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final (locale, size) in [
    (const Locale('en'), const Size(1540, 1020)),
    (const Locale('en'), const Size(320, 640)),
    (const Locale('de'), const Size(320, 640)),
  ]) {
    testWidgets('staff follow a game, join its chat, close it and read the log ($locale, ${size.width})', (tester) async {
      final api = _Api()..admin = true;
      await _open(tester, api, size, kind: 'com-log', locale: locale);
      final s = tester.element(find.byType(ComView)).l10n;
      Future<void> tap(Finder what) async {
        await tester.ensureVisible(what);
        await tester.pump();
        await tester.tap(what);
        await tester.pumpAndSettle();
      }

      expect(find.text(s.comStaffDay('9', '7', '2')), findsOneWidget);
      await tap(find.text('5v5 · Castello'));
      expect(find.textContaining('3 – 5'), findsOneWidget);
      // On a phone the room is further down the page.
      if (size.width > 1000) {
        expect(find.text(s.comStaffGameRoom('ABCD')), findsOneWidget);
        tester.widget<ComView>(find.byType(ComView)).state.setStreamerMode(true);
        await tester.pumpAndSettle();
        expect(find.textContaining('ABCD', findRichText: true), findsNothing);
      }
      expect(find.text(s.comStaffClose), findsOneWidget);
      await tap(find.text(s.comStaffClose));
      expect(find.text(s.comStaffCloseHint), findsOneWidget);
      await tap(find.text(s.comToxicity));
      await tap(find.widgetWithText(FilledButton, s.comStaffClose));
      expect(api.staffCalls.single, {'action': 'close', 'matchId': 'aaaa1111-long', 'reason': 'toxicity', 'note': ''});
      expect(find.text(s.comStaffNoGames), findsOneWidget);

      await tap(find.text(s.comStaffEvents));
      expect(find.text(s.comLogClose), findsOneWidget);
      final won = find.text(s.comLogWon(s.comSideCoalition));
      await tap(won);
      expect(find.text('1016 (+16)'), findsOneWidget);
      expect(find.textContaining(s.comLogDeleted), findsOneWidget);
      await tap(find.text(s.comStaffPlayers));
      expect(api.logReads.last, ('player', '', null));
      await tester.enterText(find.byType(TextField), 'Echo');
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(api.logReads.last, ('player', 'Echo', null));
      final list = find.descendant(of: find.byType(ListView).last, matching: find.byType(Scrollable)).first;
      await tester.scrollUntilVisible(find.text(s.more), 100, scrollable: list);
      await tap(find.text(s.more));
      expect(api.logReads.last, ('player', 'Echo', 28));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  for (final (locale, size) in [
    (const Locale('en'), const Size(1540, 1020)),
    (const Locale('en'), const Size(320, 640)),
    (const Locale('de'), const Size(320, 640)),
  ]) {
    testWidgets('admins set the result of a finished game from the log ($locale, ${size.width})', (tester) async {
      final api = _Api()..admin = true;
      await _open(tester, api, size, kind: 'com-log', locale: locale);
      final s = tester.element(find.byType(ComView)).l10n;
      Future<void> tap(Finder what) async {
        await tester.ensureVisible(what);
        await tester.pump();
        await tester.tap(what);
        await tester.pumpAndSettle();
      }

      await tap(find.text(s.comStaffEvents));
      await tap(find.text(s.comLogWon(s.comSideCoalition)));
      await tap(find.text(s.comResultChange));
      expect(api.resultCalls.single, {'matchId': 'bbbb2222-long'});
      final editor = find.byType(Dialog);
      expect(tester.widget<Dialog>(editor).backgroundColor, pageDialogColor);
      Finder inside(Finder what) => find.descendant(of: editor, matching: what);
      final review = inside(find.widgetWithText(FilledButton, s.comReview));
      expect(tester.widget<FilledButton>(review).onPressed, isNull); // Nobody won yet.
      await tap(inside(find.widgetWithText(ChoiceChip, s.comSideBreach)));
      await tap(inside(find.byType(Switch)));
      await tester.enterText(inside(find.widgetWithText(TextField, s.comSideBreach)), '13');
      final kills = inside(find.widgetWithText(TextField, 'K'));
      expect(kills, findsNWidgets(9)); // Not for the deleted account.
      await tester.ensureVisible(kills.at(5));
      await tester.enterText(kills.at(5), '15');
      await tap(review);
      Map<String, dynamic> stats(int i, int? kills) =>
          {'id': 'p$i', 'kills': kills, 'deaths': null, 'assists': null, 'damage': null};
      final result = {
        'matchId': 'bbbb2222-long', 'winner': 'B', 'left': true, 'scores': [0, 13], 'note': '',
        'players': [for (var i = 0; i < 9; i++) stats(i, i == 0 ? 3 : i == 5 ? 15 : null)],
      };
      expect(api.resultCalls.last, result);
      expect(inside(find.text('1000 → ${s.comEloValue('1016')}')), findsNWidgets(4));
      expect(inside(find.text('1000 → ${s.comEloValue('968')}')), findsNWidgets(5));
      // Back keeps what was filled in.
      await tap(inside(find.byTooltip(s.back)));
      expect(inside(find.text('15')), findsOneWidget);
      await tap(review);
      await tap(inside(find.widgetWithText(FilledButton, s.comConfirm)));
      expect(api.resultCalls.last, {...result, 'confirm': 'v1'});
      expect(editor, findsNothing);
      expect(find.text(s.comLogResult(s.comSideBreach)), findsOneWidget);
      expect(find.textContaining(s.comResultLeft), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('the owner voids a finished game from the log, or picks it as who won', (tester) async {
    final api = _Api()
      ..admin = true
      ..voidable = true;
    await _open(tester, api, const Size(1350, 900), kind: 'com-log');
    Future<void> tap(Finder f) async {
      await tester.ensureVisible(f);
      await tester.tap(f);
      await tester.pumpAndSettle();
    }

    await tap(find.text('Log'));
    await tap(find.text('Coalition won'));
    await tap(find.text('Void game'));
    final nobody = find.widgetWithText(ChoiceChip, 'Nobody, void the game');
    expect(tester.widget<ChoiceChip>(nobody).selected, true);
    await tap(find.byTooltip('Close').last);
    await tap(find.text('Change result'));
    expect(tester.widget<ChoiceChip>(nobody).selected, false);
    await tap(nobody);
    await tap(find.widgetWithText(FilledButton, 'Review changes'));
    await tap(find.widgetWithText(FilledButton, 'Confirm changes'));
    expect(api.resultCalls.last,
        {'matchId': 'bbbb2222-long', 'void': true, 'reason': 'other', 'note': '', 'confirm': 'v2'});
    expect(find.byType(Dialog), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('changing a result is only for admins who didn’t play in the game, and the owner', (tester) async {
    Future<void> open(_Api api, {bool owner = false}) async {
      await _open(tester, api, const Size(1350, 900), kind: 'com-log', owner: owner);
      await tester.tap(find.text('Log'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Coalition won'));
      await tester.pumpAndSettle();
    }

    await open(_Api()..admin = true);
    expect(find.text('Change result'), findsNothing); // You played in it.
    await tester.pumpWidget(const SizedBox.shrink());
    // Also on a server from before this.
    await open(_Api()..admin = true..canCorrect = false, owner: true);
    expect(find.text('Change result'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    // One that was cancelled may have been played all the same.
    final other = _Api()..admin = true..cancelled = true;
    await _open(tester, other, const Size(1350, 900), kind: 'com-log', owner: false);
    await tester.tap(find.text('Log'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancelled: not everyone accepted'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Change result'));
    await tester.pumpAndSettle();
    expect(other.resultCalls.single, {'matchId': 'cccc3333-long'});
    await tester.pumpWidget(const SizedBox.shrink());
    final api = _Api()..admin = true;
    await open(api, owner: true);
    api.resultError = 409;
    await tester.tap(find.text('Change result'));
    await tester.pumpAndSettle();
    expect(find.text('The details changed. Review the action again.'), findsOneWidget);
    expect(find.text('Review changes'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('older log entries still come when they take longer than the next check for new ones', (tester) async {
    final api = _Api()..admin = true;
    await _open(tester, api, const Size(1350, 900), kind: 'com-log');
    await tester.tap(find.text('Log'));
    await tester.pumpAndSettle();
    api.logWait = Completer();
    final list = find.descendant(of: find.byType(ListView).last, matching: find.byType(Scrollable)).first;
    await tester.scrollUntilVisible(find.text('More'), 100, scrollable: list);
    await tester.tap(find.text('More'));
    await tester.pump(const Duration(seconds: 6));
    api.logWait!.complete();
    await tester.pumpAndSettle();
    expect(find.textContaining('old'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('the staff log stays closed to players', (tester) async {
    await _open(tester, _Api(), const Size(1350, 900), kind: 'com-log');
    expect(find.text('Live games'), findsNothing);
    expect(find.text('COM is unavailable here.'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
