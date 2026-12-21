import 'package:destinova/api.dart';
import 'package:destinova/com.dart';
import 'package:destinova/l10n/language.dart';
import 'package:destinova/main.dart';
import 'package:destinova/state.dart';
import 'package:destinova/ui/com_view.dart';
import 'package:destinova/ui/theme.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _guest = {'id': 'other', 'username': 'Echo#1234'};
const _me = {'id': 'me', 'username': 'Scout#4567'};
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
  Map<String, dynamic>? match;

  @override
  Future<ComState> matchmaking(String groupId, [Map<String, dynamic>? action]) async {
    calls.add(action);
    switch (action?['action']) {
      case 'join':
        queued = action!['size'];
        waiting = 1;
      case 'leave':
        queued = null;
      case 'lobby':
        match = {..._match, 'lobby': action!['lobby'], 'password': action['password']};
      case 'accept':
        guest = true;
        invite = false;
    }
    return ComState.fromJson({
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
        if (guest) ...[_guest, _me],
      ],
    });
  }
}

Future<void> _open(WidgetTester tester, _Api api, Size size, {Locale? locale}) async {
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
        home: Scaffold(body: ComView(state, 'com')),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  for (final locale in AppLanguage.names.keys) {
    testWidgets('phone matchmaking in $locale keeps queue actions intact', (tester) async {
      final api = _Api();
      await _open(tester, api, const Size(320, 720), locale: locale);
      final strings = tester.element(find.byType(ComView)).l10n;
      final join = find.text(strings.comJoin('5v5'));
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
      expect(find.text('Join ${size}v$size'), findsOneWidget);
    }
    await tester.tap(find.text('Join 5v5'));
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
    await tester.tap(find.text('Accept'));
    await tester.pumpAndSettle();
    expect(find.text('Party  ·  2/5'), findsOneWidget);
    expect(find.text('Party too big'), findsOneWidget);
    expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Join 2v2')).onPressed, isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('room details and result reference the current match', (tester) async {
    final api = _Api()..match = _match;
    await _open(tester, api, const Size(360, 800));
    expect(find.text('Join Team A voice'), findsOneWidget);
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
}
