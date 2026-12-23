// The home screen in front of a server that changes: what happens there reaches the app as it does for real (the open
// server's answer again, once the one waiting request says it changed). For home_rebuild_test.dart and others.
import 'dart:async';
import 'dart:convert';
import 'dart:math' show min;

import 'package:destinova/api.dart';
import 'package:destinova/calm.dart';
import 'package:destinova/l10n/language.dart';
import 'package:destinova/main.dart' show AppScope, DestinovaApp;
import 'package:destinova/state.dart';
import 'package:destinova/ui/home_screen.dart' show HomeScreen;
import 'package:destinova/ui/theme.dart' show buildTheme;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart' show MaterialApp;
import 'package:shared_preferences/shared_preferences.dart';

typedef Json = Map<String, dynamic>;

/// A server with people `u0` (you) and on, the messages in its channel by `u1` to `u4`, and `u6` in its only role.
class HomeServer {
  HomeServer({int members = 12, int channels = 6, int rooms = 3, this.messages = 20})
    // (through text, so every map in it can be changed to anything)
    : group = jsonDecode(jsonEncode({
        'id': 'team',
        'name': 'Team',
        'ownerId': 'u1',
        'isOwner': false,
        'inviteCode': 'CODE',
        'permissions': <String>[],
        'members': [
          for (var i = 0; i < members; i++)
            {'id': 'u$i', 'username': 'person$i#100$i', 'status': i.isEven ? 'online' : 'idle', 'roleIds': i == 6 ? ['red'] : <String>[]},
        ],
        'roles': [
          {'id': 'red', 'name': 'Red', 'color': 0xff0000, 'auto': false, 'permissions': <String>[]},
        ],
        'categories': [
          {'id': 'talk', 'name': 'Talk'},
        ],
        'channels': [
          for (var i = 0; i < channels; i++)
            {'id': 'c$i', 'name': 'channel$i', 'kind': 'text', 'position': i, 'unread': 0, 'mentions': 0, 'canSend': true},
        ],
        'rooms': [
          for (var i = 0; i < rooms; i++)
            {'id': 'r$i', 'name': 'Room $i', 'position': i, 'categoryId': 'talk', 'inVoice': <Json>[]},
        ],
        'emojis': <Json>[],
      })) as Json;

  /// What GET /api/groups/team answers. Change it with [change].
  Json group;
  List<Json> groups = [
    {'id': 'team', 'name': 'Team', 'isOwner': false},
    {'id': 'other', 'name': 'Other', 'isOwner': false},
  ];
  int messages;

  /// How far you have read, where that isn't all of it.
  int? readSeq;

  /// How long an answer takes, by path.
  final takes = <String, Duration Function()>{};

  /// How long the answer is then on its way back, by path: it says how things were before that.
  final back = <String, Duration>{};

  /// What the app asked for, by path.
  final asked = <String>[];

  /// What a message has besides its words, by its id.
  final withIt = <String, Json>{};

  /// What it answers to anything else, by path.
  final also = <String, Object Function()>{};

  /// What the newest message in the channel says.
  String newest = 'the last words here';
  int _mark = 1;
  Completer<void> _changed = Completer();

  Json member(String id) => (group['members'] as List).cast<Json>().firstWhere((m) => m['id'] == id);
  Json channel(String id) => (group['channels'] as List).cast<Json>().firstWhere((c) => c['id'] == id);
  Json room(String id) => (group['rooms'] as List).cast<Json>().firstWhere((r) => r['id'] == id);

  /// Something happened in the server: its next answer has it, and the app hears of it at once.
  void change([void Function()? edit]) {
    edit?.call();
    _mark++;
    final waiting = _changed;
    _changed = Completer();
    waiting.complete();
  }

  /// The 25 seconds the one waiting request takes are over with no news: the app looks at the open server again.
  void quiet() {
    _mark--;
    change();
  }

  http.Response _json(Object body) =>
      http.Response.bytes(utf8.encode(jsonEncode(body)), 200, headers: {'content-type': 'application/json'});

  Future<http.Response> _answer(http.Request request) async {
    final path = request.url.path;
    asked.add(path);
    final answer = await _now(request, path);
    if (back[path] case final way?) await Future<void>.delayed(way);
    return answer;
  }

  Future<http.Response> _now(http.Request request, String path) async {
    if (takes[path] case final wait?) await Future<void>.delayed(wait());
    if (path == '/api/live') {
      final marks = jsonDecode(request.url.queryParameters['w']!) as Json;
      if (!marks.containsKey('group:team') || marks['group:team'] == '$_mark') await _changed.future;
      return _json({
        'marks': {for (final key in marks.keys) key: key == 'group:team' ? '$_mark' : marks[key]},
      });
    }
    if (path == '/api/groups') return _json({'groups': groups});
    if (path == '/api/groups/team') {
      final dots = request.url.queryParameters.containsKey('dots');
      final channels = [
        for (final c in (group['channels'] as List).cast<Json>()) {...c, if (dots) 'unread': min(1, c['unread'] as int)},
      ];
      return _json({'group': {...group, 'channels': channels}, 'mark': '$_mark'});
    }
    if (path.endsWith('/messages')) {
      return _json({
        'channel': {'id': 'c0', 'name': 'channel0', 'kind': 'server', 'groupId': 'team'},
        'more': false,
        'readSeq': readSeq ?? messages,
        'members': (group['members'] as List).length,
        'typing': <String>[],
        'reads': <Json>[],
        'mark': 'm',
        'messages': [
          for (var i = 0; i < messages; i++)
            {
              'id': 'm$i',
              'seq': i,
              'userId': 'u${i % 4 + 1}',
              'username': 'person${i % 4 + 1}#100${i % 4 + 1}',
              'displayName': ?member('u${i % 4 + 1}')['displayName'],
              'text': i == messages - 1 ? newest : 'message $i with a few more words in it',
              'at': 1700000000000 + i * 1000,
              'mine': false,
              ...?withIt['m$i'],
            },
        ],
      });
    }
    if (also[path] case final answer?) return _json(answer());
    return http.Response('{"error":"Not here"}', 404, headers: {'content-type': 'application/json'});
  }

  late final client = MockClient(_answer);
}

/// Some frames, for a page or an answer to come in and settle.
Future<void> frames(WidgetTester tester, [int n = 12]) async {
  for (var i = 0; i < n; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

/// Runs [test] with the home screen of [server] on screen, its server open (on a channel, on a wide screen); [whole]
/// with all of the app around it (its colours, its language).
Future<void> withHome(
  WidgetTester tester,
  HomeServer server,
  Future<void> Function(AppState state) test, {
  Size size = const Size(1440, 900),
  Map<String, Object> prefs = const {},
  bool whole = false,
}) async {
  for (final name in ['FlutterWebRTC.Method', 'FlutterWebRTC.Event', 'destinova/audioRoutes', 'destinova/desktop']) {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      MethodChannel(name),
      (call) async => call.method == 'getSources' ? <String, Object>{'sources': <Object>[]} : null,
    );
  }
  // The framework (in a debug build only) says a member's hover shade can't be seen on the list's own colour.
  final report = FlutterError.onError;
  FlutterError.onError = (details) {
    if (!details.toString().contains('ListTile background color or ink splashes')) report?.call(details);
  };
  addTearDown(() => FlutterError.onError = report);
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues(prefs);
  await http.runWithClient(() async {
    final state = AppState(await SharedPreferences.getInstance(), Api('https://home.invalid', token: 'test'))
      ..user = User('u0', 'person0#1000', status: 'online')
      ..groups = [for (final g in server.groups) GroupSummary.fromJson(g)]
      ..showMembers = prefs['showMembers'] as bool? ?? true
      ..wideLayout = size.width >= 820;
    await tester.pumpWidget(whole ? DestinovaApp(state) : AppScope(
      state: state,
      child: MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLanguage.names.keys,
        theme: buildTheme(),
        navigatorObservers: [Calm()],
        home: const HomeScreen(),
      ),
    ));
    unawaited(state.openGroup('team'));
    await frames(tester);
    try {
      await test(state);
    } finally {
      await tester.pumpWidget(const SizedBox());
      state.dispose();
      server.change();
      await tester.pump(const Duration(minutes: 1));
    }
  }, () => server.client);
}

/// How many frames the app asks for in a second with nothing going on.
Future<int> framesAsked(WidgetTester tester) async {
  var asked = 0;
  for (var i = 0; i < 100; i++) {
    await tester.binding.delayed(const Duration(milliseconds: 10));
    if (!tester.binding.hasScheduledFrame) continue;
    asked++;
    await tester.pump();
  }
  return asked;
}

/// How often widgets of the types [T] names were built during [act].
Future<Map<String, int>> built(Set<String> types, Future<void> Function() act) async {
  final counts = <String, int>{};
  final before = debugOnRebuildDirtyWidget;
  debugOnRebuildDirtyWidget = (element, _) {
    final type = '${element.widget.runtimeType}';
    if (types.isEmpty || types.contains(type)) counts[type] = (counts[type] ?? 0) + 1;
  };
  try {
    await act();
  } finally {
    debugOnRebuildDirtyWidget = before;
  }
  return counts;
}
