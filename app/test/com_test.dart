import 'package:destinova/api.dart';
import 'package:destinova/com.dart';
import 'package:destinova/l10n/language.dart';
import 'package:destinova/main.dart';
import 'package:destinova/state.dart';
import 'package:destinova/ui/card_styles.dart';
import 'package:destinova/ui/com_view.dart';
import 'package:destinova/ui/profile_banner.dart';
import 'package:destinova/ui/home_screen.dart' show channelIcon, channelLabel;
import 'package:destinova/ui/theme.dart';
import 'package:flutter/services.dart';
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
const _match = {
  'id': 'game',
  'size': 1,
  'team': 'A',
  'captain': true,
  'players': [
    {..._me, 'captain': true, 'team': 'A'},
    {..._guest, 'captain': true, 'team': 'B'},
  ],
  'room': {'id': 'room', 'name': 'Team A'},
};

class _Api extends Api {
  _Api() : super('http://test', token: 'test');
  final calls = <Map<String, dynamic>?>[];
  int? queued;
  int waiting = 0;
  bool invite = false, guest = false;
  Map<String, dynamic>? match, result, roomNotice;
  bool hosted = false, fullParty = false;
  final profiles = <String>[];

  @override
  Future<Profile> profile(String userId, {String? serverId}) async {
    profiles.add(userId);
    final i = _party.indexWhere((p) => p['id'] == userId);
    final style = ['sakura', 'ocean', 'forest', 'midnight', 'sunset'][i];
    return Profile(
      user: User(userId, _party[i]['username']!),
      joinedAt: DateTime(2026),
      mutualFriends: [],
      mutualServers: [],
      friend: null,
      blocked: false,
      look: ProfileLook(cardStyle: style),
    );
  }

  String? gameName;
  int cooldown = 0;
  final readChannels = <String>[];
  final sent = <(String, String)>[];

  @override
  Future<ChatMessage> sendMessage(
    String channelId,
    String text, {
    String? replyTo,
    String? pictureId,
    List<String> morePictureIds = const [],
    bool forwarded = false,
    bool replyPing = true,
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
    return ChannelPage(name: channelId, messages: [], more: false, mark: '', typing: [], reads: [], members: 2);
  }

  @override
  Future<List<ComResult>> comHistory(String groupId) async => [
    ComResult.fromJson({
      'size': 2,
      'outcome': 'win',
      'ended': 1750000000000,
      'rating': 1016,
      'delta': 16,
      'scores': [13, 8],
      'kills': 12,
      'deaths': 4,
      'assists': 1,
      'damage': 1280,
    }),
    ComResult.fromJson({'size': 1, 'outcome': 'missed', 'ended': 1749000000000, 'rating': 900, 'delta': -100}),
  ];

  @override
  Future<ComState> comPlayer(String groupId, String name) {
    gameName = name;
    return matchmaking(groupId);
  }

  @override
  Future<List<ComStanding>> comLeaderboard(String groupId, int size) async => [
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
    switch (action?['action']) {
      case 'join':
        result = null;
        queued = action!['size'];
        waiting = 1;
      case 'leave':
        queued = null;
      case 'lobby':
        match = {..._match, 'lobby': action!['lobby'], 'password': action['password']};
      case 'decline':
        invite = false;
      case 'accept':
        guest = true;
        invite = false;
      case 'readRoomNotice':
        if (roomNotice?['id'] == action!['matchId']) roomNotice?['seen'] = 1;
    }
    return ComState.fromJson({
      'autoHost': hosted,
      'result': result,
      'roomNotice': roomNotice,
      'cooldown': cooldown,
      'gameName': gameName,
      'queues': [
        for (final size in [5, 2, 1])
          {
            'size': size,
            'waiting': size == queued ? waiting : 0,
            'rating': 1000,
            'title': 'Unranked',
            'wins': 0,
            'losses': 0,
          },
      ],
      'range': 100,
      'secondsLeft': 300,
      'queued': queued,
      'match': match,
      'invites': [if (invite) _guest],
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

Future<void> _open(WidgetTester tester, _Api api, Size size, {Locale? locale, String kind = 'com'}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues({});
  for (final name in ['FlutterWebRTC.Method', 'FlutterWebRTC.Event', 'destinova/audioRoutes', 'destinova/desktop']) {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      MethodChannel(name),
      (call) async => call.method == 'getSources' ? <String, Object>{'sources': <Object>[]} : null,
    );
  }
  final state = AppState(await SharedPreferences.getInstance(), api)
    ..user = User('me', 'Scout#4567')
    ..group = Group(
      id: 'com',
      name: 'COM',
      isOwner: true,
      inviteCode: 'test',
      rooms: [],
      channels: [
        for (final key in ['global', 'eu', 'na', 'sa', 'tr', 'asia']) TextChannel(key, key, kind: 'com-chat-$key'),
      ],
      members: [User('me', 'Scout#4567'), User('other', 'Echo#1234')],
    );
  addTearDown(state.dispose);
  await tester.pumpWidget(
    AppScope(
      state: state,
      child: MaterialApp(
        theme: buildTheme(),
        locale: locale,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLanguage.names.keys,
        home: Scaffold(body: ComView(state, 'com', kind: kind)),
      ),
    ),
  );
  await tester.pump(const Duration(milliseconds: 750)); // Let the voice controller finish its initial device check.
  await tester.pumpAndSettle();
}

void main() {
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
      expect(api.calls.last, {'action': 'join', 'size': 5});
      expect(find.text(strings.comSearching('5v5')), findsOneWidget);
      expect(find.text(strings.comCount('1')), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 3));
    });
  }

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
    expect(api.calls.last?['action'], 'pulse');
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

  testWidgets('a mode tap selects it and Find a match queues only that mode', (tester) async {
    final api = _Api();
    await _open(tester, api, const Size(780, 690));
    for (final n in [2, 1]) {
      await tester.tap(find.text('${n}v$n'));
      await tester.pumpAndSettle();
      expect(api.queued, isNull);
      await tester.tap(find.text('Find a match'));
      await tester.pumpAndSettle();
      expect(api.calls.last, {'action': 'join', 'size': n});
      expect(find.text('Searching ${n}v$n'), findsOneWidget);
      await tester.ensureVisible(find.text('Leave queue'));
      await tester.tap(find.text('Leave queue'));
      await tester.pumpAndSettle();
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });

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
    api.match = null;
    api.result = {
      'outcome': 'win',
      'size': 1,
      'kills': 7,
      'deaths': 4,
      'assists': 2,
      'damage': 700,
      'scores': [13, 8],
    };
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(find.textContaining('Victory'), findsOneWidget);
    expect(find.textContaining('7 kills'), findsOneWidget);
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
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('room details and result reference the current match', (tester) async {
    final api = _Api()..match = _match;
    await _open(tester, api, const Size(360, 800));
    expect(find.text('Join Team A voice'), findsNothing);
    await tester.tap(find.text('Share room details'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'Friendly');
    await tester.enterText(find.byType(TextField).last, '123');
    await tester.pump();
    await tester.tap(find.text('Share room'));
    await tester.pumpAndSettle();
    expect(api.calls.last?['lobby'], 'Friendly');
    expect(api.calls.last?['matchId'], 'game');
    await tester.ensureVisible(find.text('No contest'));
    await tester.tap(find.text('No contest'));
    await tester.pumpAndSettle();
    expect(api.calls.last?['vote'], 'void');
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
    expect(api.calls.where((a) => a?['action'] == 'readRoomNotice'), hasLength(1));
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

  testWidgets('History shows scores, Elo change and no-shows on a narrow phone', (tester) async {
    await _open(tester, _Api(), const Size(320, 640), kind: 'com-history');
    expect(find.textContaining('13 – 8'), findsOneWidget);
    expect(find.textContaining('(+16)'), findsOneWidget);
    expect(find.textContaining('12 kills'), findsOneWidget);
    expect(find.textContaining('(-100)'), findsOneWidget);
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
    expect(find.text('Join Team A voice'), findsNothing);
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
    api.result = {'size': 1, 'outcome': 'missed'};
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(find.text('Party queue timeout'), findsOneWidget);
    expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Find a match')).onPressed, isNull);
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
      await tester.pump(step);
      expect(left(), closeTo(last, 1));
      await tester.pump(step);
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
}
