// The server dashboard's number tiles: COM's counts, and rows that are filled and even, on a computer and a phone.
import 'dart:io' show File, Platform;
import 'dart:ui' as ui;

import 'package:destinova/api.dart';
import 'package:destinova/l10n/language.dart';
import 'package:destinova/main.dart';
import 'package:destinova/state.dart';
import 'package:destinova/ui/server_dashboard.dart';
import 'package:destinova/ui/theme.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Api extends Api {
  _Api(this.com) : super('http://test', token: 'test');
  final Map<String, dynamic> com;

  /// The member log's answer after its first page; none here.
  Map<String, dynamic>? older;
  bool offline = false;

  @override
  Future<Map<String, dynamic>> serverMemberLog(
    String groupId, {
    String filter = 'all',
    int? before,
    String search = '',
  }) async {
    if (offline) throw ApiException(0, 'offline');
    if (older == null) return {'events': <Object>[]};
    return before != null
        ? older!
        : {
            'events': [
              {'at': 2000, 'kind': 'join', 'user': {'id': 'a', 'name': 'Alex', 'username': 'alex#0001'}},
            ],
            'next': 2000,
          };
  }

  @override
  Future<Map<String, dynamic>> serverDashboard(String groupId, String range) async => {
    'label': 'last 7 days',
    'now': {'members': 157, 'online': 40, 'inVoice': 9, 'roomsInUse': 2},
    'summary': {
      'now': {
        'joins': 155, 'leaves': 5, 'net': 150, 'messages': 745, 'chatters': 48, 'voiceHours': 22, 'voiceUsers': 23, //
        'voicePeak': 9, 'newAccounts': 89, 'kicks': 0, 'bans': 1, 'unbans': 0, 'mutes': 2,
      },
      'before': {
        'joins': 0, 'leaves': 0, 'net': 0, 'messages': 0, 'chatters': 0, 'voiceHours': 0, 'voiceUsers': 0, //
        'voicePeak': 0, 'newAccounts': 0, 'kicks': 0, 'bans': 0, 'unbans': 0, 'mutes': 0,
      },
    },
    'com': com,
  };
}

const _com = {
  'total': 38, 'period': 31, 'ongoing': 1, 'queued': 8, //
  'players': 64, 'playersPeriod': 52, 'searchers': 97, 'searchersPeriod': 80,
  'modes': [
    {
      'size': 5,
      'bands': [
        {'low': 900, 'players': 12},
        {'low': 1000, 'players': 40},
      ],
    },
  ],
};

Future<void> _open(WidgetTester tester, Size size, Map<String, dynamic> com, {_Api? api}) async {
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = size;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues({});
  for (final name in ['FlutterWebRTC.Method', 'FlutterWebRTC.Event', 'destinova/audioRoutes', 'destinova/desktop']) {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      MethodChannel(name),
      (call) async => call.method == 'getSources' ? <String, Object>{'sources': <Object>[]} : null,
    );
  }
  final state = AppState(await SharedPreferences.getInstance(), api ?? _Api(com))
    ..user = User('me', 'me#0001')
    ..group = Group(
      id: 'com',
      name: 'COM',
      isOwner: true,
      inviteCode: 'test',
      rooms: [],
      channels: [],
      members: [User('me', 'me#0001')],
    );
  addTearDown(state.dispose);
  await tester.pumpWidget(
    AppScope(
      state: state,
      child: MaterialApp(
        theme: buildTheme(),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const RepaintBoundary(key: ValueKey('shot'), child: ServerDashboard()),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(seconds: 1));
}

/// The tile around [label].
Rect _tile(WidgetTester tester, String label) =>
    tester.getRect(find.ancestor(of: find.text(label), matching: find.byType(Container)).first);

Future<void> _shot(WidgetTester tester, String name) async {
  final folder = Platform.environment['SHOTS'];
  if (folder == null) return;
  await tester.runAsync(() async {
    final image = await tester.renderObject<RenderRepaintBoundary>(find.byKey(const ValueKey('shot'))).toImage();
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    await File('$folder/$name.png').writeAsBytes(png!.buffer.asUint8List());
  });
}

void main() {
  setUpAll(() async {
    for (final (family, files) in [
      ('Inter', ['Inter-Regular', 'Inter-Medium', 'Inter-SemiBold', 'Inter-Bold']),
    ]) {
      final loader = FontLoader(family);
      for (final f in files) {
        loader.addFont(rootBundle.load('assets/fonts/$f.ttf'));
      }
      await loader.load();
    }
  });

  for (final (name, size) in [('computer', const Size(900, 1500)), ('phone', const Size(375, 1500))]) {
    testWidgets('COM counts who played and queued, in even rows on a $name', (tester) async {
      await _open(tester, size, _com);
      await _shot(tester, name);
      expect(tester.takeException(), isNull);
      expect(find.text('64'), findsOneWidget);
      expect(find.text('52 in the selected period'), findsOneWidget);
      expect(find.text('97'), findsOneWidget);
      expect(find.text('80 in the selected period'), findsOneWidget);
      // The last row reaches as far as the first, and a taller neighbour doesn't leave the others shorter.
      final edge = name == 'phone' ? 'Played a game' : 'Queued for a game';
      expect(_tile(tester, 'Players in queue').right, moreOrLessEquals(_tile(tester, edge).right));
      final beside = name == 'phone' ? 'People in voice' : 'Most in voice at once';
      final row = name == 'phone' ? 'Most in voice at once' : 'New accounts joining';
      expect(_tile(tester, beside).height, _tile(tester, row).height);
    });
  }

  testWidgets('a server from before these counts shows only what it knows', (tester) async {
    await _open(tester, const Size(900, 1500), {
      for (final k in ['total', 'period', 'ongoing', 'queued', 'modes']) k: _com[k],
    });
    expect(find.text('Rated games'), findsOneWidget);
    expect(find.text('Played a game'), findsNothing);
    expect(find.text('Queued for a game'), findsNothing);
  });

  testWidgets('the member log’s error goes once older entries load', (tester) async {
    final api = _Api(_com)
      ..older = {
        'events': [
          {'at': 1000, 'kind': 'join', 'user': {'id': 'b', 'name': 'Sam', 'username': 'sam#0001'}},
        ],
      };
    await _open(tester, const Size(900, 5000), _com, api: api);
    Finder text(String part) => find.textContaining(part, findRichText: true);
    expect(text('Alex'), findsWidgets);
    api.offline = true;
    await tester.tap(find.text('Show older'));
    await tester.pumpAndSettle();
    expect(find.text('offline'), findsOneWidget);
    api.offline = false;
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(text('Sam'), findsWidgets);
    expect(find.text('offline'), findsNothing);
  });
}
