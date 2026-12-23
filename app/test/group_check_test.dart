// What changes in a big open server comes on its own and is shown at once, also what only changed for you. For what nobody is told about, all of the
// server is checked now and then beside that: mostly a few bytes, as the app says which answer it would expect.
import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:destinova/api.dart';
import 'package:destinova/state.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

typedef _Json = Map<String, dynamic>;

/// A server with 120 people, as Destinova's answers for it: with only who changed since a mark, and with Express's tag.
class _Server {
  _Server([this.people = 120]);
  final int people;
  late final members = <_Json>[
    for (var i = 0; i < people; i++) {'id': 'u$i', 'username': 'person$i#0001', 'status': 'offline', 'nickname': 'Zoë "$i" 🎮'},
  ];
  final channels = <_Json>[for (var i = 0; i < 3; i++) {'id': 'c$i', 'name': 'channel$i', 'unread': 0, 'mentions': 0}];
  var inVoice = <int>[];
  var groups = <_Json>[
    {'id': 'team', 'name': 'Team', 'isOwner': false},
    {'id': 'other', 'name': 'Other', 'isOwner': false},
  ];
  final _changedAt = <String, int>{};
  int _version = 1, _whole = 1;

  /// A server from before a big one's changes came on their own, and one from before only a dot was asked for.
  bool old = false, counts = false;

  /// The marks waited from, and what the answers for the server were: all of it, some of it, or "still the same".
  final answers = <String>[];
  int get sent => answers.length;

  /// How long an answer is on its way there and back.
  Future<void> Function(Uri asked, {required bool back})? way;
  int failing = 0;
  bool gone = false;
  final _waiting = <Completer<void>>[];

  /// Something about [member] changed (or only who's in voice): whoever has the server open is told.
  void tell(int? member, [_Json to = const {}]) {
    _version++;
    if (member != null) {
      members[member] = {...members[member], ...to};
      _changedAt['u$member'] = _version;
    }
    _wake();
  }

  void everything() {
    _whole = ++_version;
    _wake();
  }

  void _wake() {
    for (final one in [..._waiting]) {
      one.complete();
    }
    _waiting.clear();
  }

  _Json server(String id, {int? since, bool dots = false}) => {
    'group': {
      'id': id, 'name': 'Team', 'inviteCode': 'code',
      'rooms': [{'id': 'r', 'name': 'Voice', 'inVoice': [for (final i in inVoice) members[i]]}],
      if (since != null) 'changedMembers': [for (final m in members) if ((_changedAt[m['id']] ?? 0) > since) m],
      if (since != null) 'memberCount': members.length else 'members': members,
      'channels': [for (final c in channels) {...c, if (dots) 'unread': min(1, c['unread'] as int)}],
    },
    'mark': 'b007.$_version',
  };

  late final client = MockClient((request) async {
    final url = request.url, path = url.path;
    http.Response say(Object body, [int status = 200]) {
      final bytes = utf8.encode(jsonEncode(body));
      final tag = 'W/"${bytes.length.toRadixString(16)}-${base64.encode(sha1.convert(bytes).bytes).substring(0, 27)}"';
      final same = request.headers['if-none-match'] == tag;
      if (path == '/api/groups/team') answers.add(same ? 'same' : url.queryParameters.containsKey('have') && !old ? 'some' : 'all');
      return http.Response.bytes(same ? [] : bytes, same ? 304 : status,
          headers: {'etag': tag, 'content-type': 'application/json; charset=utf-8'});
    }

    if (path == '/api/live') {
      final marks = (jsonDecode(url.queryParameters['w']!) as _Json).cast<String, String>();
      if (marks['group:team'] == 'b007.$_version' || !marks.containsKey('group:team')) {
        final news = Completer<void>();
        _waiting.add(news);
        await news.future.timeout(const Duration(seconds: 25), onTimeout: () {});
        _waiting.remove(news);
      }
      return say({'marks': {for (final key in marks.keys) key: key == 'group:team' ? 'b007.$_version' : marks[key]}});
    }
    if (path == '/api/groups') return say({'groups': groups});
    if (path == '/api/groups/other') return say(server('other'));
    if (path != '/api/groups/team') return say({'error': 'Not here'}, 404);
    await way?.call(url, back: false);
    if (gone) return say({'error': 'This server is gone.'}, 404);
    final have = int.tryParse((url.queryParameters['have'] ?? '').replaceFirst('b007.', ''));
    if (failing > 0 && have == null) {
      failing--;
      return say({'error': 'Not now'}, 500);
    }
    final answer = say(server('team', since: old || have == null || have < _whole ? null : have,
        dots: !old && !counts && url.queryParameters.containsKey('dots')));
    await way?.call(url, back: true);
    return answer;
  });
}

void main() {
  setUp(() => Api.wholeEvery = const Duration(seconds: 20));
  tearDown(() => Api.wholeEvery = const Duration(seconds: 20));

  /// The app with that server open.
  Future<void> open(WidgetTester tester, _Server server, Future<void> Function(AppState state) test) async {
    for (final name in ['FlutterWebRTC.Method', 'FlutterWebRTC.Event', 'destinova/audioRoutes', 'destinova/desktop']) {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(MethodChannel(name),
          (call) async => call.method == 'getSources' ? <String, Object>{'sources': <Object>[]} : null);
    }
    SharedPreferences.setMockInitialValues({'alerts.notifications': false});
    await http.runWithClient(() async {
      final state = AppState(await SharedPreferences.getInstance(), Api('https://test.invalid', token: 'one'))
        ..user = User('u0', 'person0#0001')
        ..groups = [for (final g in server.groups) GroupSummary.fromJson(g)]
        ..wideLayout = false;
      unawaited(state.openGroup('team'));
      await tester.pump(const Duration(seconds: 1));
      expect(state.group?.id, 'team');
      // (The other servers are fetched ahead once the list has been asked for: all of this one comes once more then.)
      await tester.pump(const Duration(seconds: 16));
      server.tell(0);
      await tester.pump(const Duration(seconds: 1));
      server.answers.clear();
      try {
        await test(state);
      } finally {
        state.dispose();
        server._wake();
        await tester.pump(const Duration(minutes: 1));
      }
    }, () => server.client);
  }

  User person(AppState state, int i) => state.group!.members[i];

  testWidgets('a change is shown before all of the server is checked, and that finds what nobody was told', (tester) async {
    final server = _Server();
    await open(tester, server, (state) async {
      var drawn = 0;
      state.addListener(() => drawn++);
      // Not long since all of it came: only what changed.
      server.tell(3, {'status': 'online'});
      await tester.pump(const Duration(seconds: 1));
      expect([person(state, 3).status, drawn, server.answers], ['online', 1, ['some']]);

      // A while since: that first, and then all of it, which is just what the app has.
      Api.wholeEvery = Duration.zero;
      server.answers.clear();
      final check = Completer<void>();
      server.way = (asked, {required back}) async {
        if (!back && !asked.queryParameters.containsKey('have')) await check.future;
      };
      server.tell(4, {'status': 'online'});
      await tester.pump(const Duration(seconds: 1));
      expect([person(state, 4).status, drawn, server.answers], ['online', 2, ['some']]);
      // Another change while it's asked: shown at once too, and not checked twice.
      server.tell(5, {'status': 'idle'});
      await tester.pump(const Duration(seconds: 1));
      expect([person(state, 5).status, drawn, server.answers], ['idle', 3, ['some', 'some']]);
      check.complete();
      await tester.pump(const Duration(seconds: 1));
      expect([drawn, server.answers], [3, ['some', 'some', 'all']], reason: 'it had changed since it was asked');
      server.answers.clear();
      server.way = null;
      server.tell(5, {'status': 'online'});
      await tester.pump(const Duration(seconds: 1));
      expect([drawn, server.answers], [4, ['some', 'same']]);

      // Something nobody was told about.
      server.answers.clear();
      server.members[7] = {...server.members[7], 'nickname': 'Seven'};
      server.tell(5, {'status': 'offline'});
      await tester.pump(const Duration(seconds: 1));
      expect([person(state, 5).status, person(state, 7).nickname, drawn], ['offline', 'Seven', 6]);
      expect(server.answers, ['some', 'all']);
    });
  });

  testWidgets('what nobody was told gets there from a server where something changes all the time', (tester) async {
    final server = _Server();
    await open(tester, server, (state) async {
      Api.wholeEvery = Duration.zero;
      // All of it always takes longer than it is until the next change.
      server.way = (asked, {required back}) async {
        if (back && !asked.queryParameters.containsKey('have')) await Future<void>.delayed(const Duration(milliseconds: 700));
      };
      server.members[7] = {...server.members[7], 'nickname': 'Seven'};
      for (var i = 0; i < 10; i++) {
        final who = 20 + i % 3;
        server.tell(who, {'status': i.isEven ? 'online' : 'idle', 'nickname': 'told $i'});
        await tester.pump(const Duration(milliseconds: 300));
        expect([person(state, who).status, person(state, who).nickname], [i.isEven ? 'online' : 'idle', 'told $i']);
        if (i >= 3) expect(person(state, 7).nickname, 'Seven', reason: 'after $i more');
      }
      expect([for (final m in state.group!.members) (m.status, m.nickname)],
          [for (final m in server.members) (m['status'], m['nickname'])]);
      // The app's copy is right to the letter.
      server.way = null;
      await tester.pump(const Duration(seconds: 1));
      server.answers.clear();
      server.tell(20, {'status': 'dnd'});
      await tester.pump(const Duration(seconds: 1));
      expect(server.answers, ['some', 'same']);
    });
  });

  testWidgets('with nothing going on all of it is looked at every 25 seconds, for a few bytes', (tester) async {
    final server = _Server();
    await open(tester, server, (state) async {
      server.tell(3, {'status': 'online'});
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 26));
      await tester.pump(const Duration(seconds: 26));
      expect(server.answers, ['some', 'same', 'same']);
      server.members[7] = {...server.members[7], 'nickname': 'Seven'};
      await tester.pump(const Duration(seconds: 26));
      expect([person(state, 7).nickname, server.answers.last], ['Seven', 'all']);
    });
  });

  testWidgets('a check that fails takes nothing away, and one that says the server is gone closes it', (tester) async {
    final server = _Server();
    await open(tester, server, (state) async {
      Api.wholeEvery = Duration.zero;
      server
        ..failing = 1
        ..members[7] = {...server.members[7], 'nickname': 'Seven'}
        ..tell(3, {'status': 'online'});
      await tester.pump(const Duration(seconds: 1));
      expect([person(state, 3).status, person(state, 7).nickname], ['online', isNot('Seven')]);
      expect(server.failing, 0);
      // The next change asks again.
      server.tell(3, {'status': 'idle'});
      await tester.pump(const Duration(seconds: 1));
      expect([person(state, 3).status, person(state, 7).nickname], ['idle', 'Seven']);

      server.way = (asked, {required back}) async {
        if (back && asked.queryParameters.containsKey('have')) server.gone = true;
      };
      server.groups = [];
      server.tell(3, {'status': 'online'});
      await tester.pump(const Duration(seconds: 1));
      expect([state.group, state.groups], [isNull, isEmpty]);
    });
  });

  testWidgets('a check that comes back after you went to another server leaves that one alone', (tester) async {
    final server = _Server();
    await open(tester, server, (state) async {
      Api.wholeEvery = Duration.zero;
      final check = Completer<void>();
      server.way = (asked, {required back}) async {
        if (back && !asked.queryParameters.containsKey('have')) await check.future;
      };
      server.tell(3, {'status': 'online'});
      await tester.pump(const Duration(seconds: 1));
      unawaited(state.openGroup('other'));
      await tester.pump(const Duration(seconds: 1));
      final shown = state.group;
      expect(shown?.id, 'other');
      check.complete();
      await tester.pump(const Duration(seconds: 1));
      expect(state.group, same(shown));
    });
  });

  for (final (kind, people, old, answer) in [
    ('a big one only what changed', 120, false, 'some'), ('a small one', 20, false, 'all'), ('an older one', 120, true, 'all'),
  ]) {
    testWidgets('a mention elsewhere in the open server is shown at once, and brings of $kind', (tester) async {
      final server = _Server(people)..old = old;
      await open(tester, server, (state) async {
        Future<void> mentions(int count) async {
          server.channels[2] = {...server.channels[2], 'unread': 1, 'mentions': count};
          server.groups = [{...server.groups[0], 'mentions': count}, server.groups[1]];
          await state.refreshGroups(poll: true);
          await tester.pump(const Duration(seconds: 1));
          expect((state.group!.channels[2].mentions, state.group!.channels[2].unread), (count, 1));
        }

        await mentions(1);
        expect(server.answers, [answer]);
        // Something nobody was told about isn't seen that way: only by all of it, which is asked for when that's been a while.
        server.members[7] = {...server.members[7], 'nickname': 'Seven'};
        await mentions(2);
        expect(person(state, 7).nickname, answer == 'some' ? isNot('Seven') : 'Seven');
        Api.wholeEvery = Duration.zero;
        await mentions(3);
        expect(person(state, 7).nickname, 'Seven');
        Api.wholeEvery = const Duration(seconds: 20);

        // Without quiet (you asked for it, or changed something): always all of it.
        server.answers.clear();
        server.members[7] = {...server.members[7], 'nickname': 'Eight'};
        await state.reloadGroup();
        expect([person(state, 7).nickname, server.answers], ['Eight', ['all']]);

        // Someone added to it.
        server.members.add({'id': 'new', 'username': 'new#0001', 'status': 'online'});
        server.everything();
        await state.reloadGroup(quiet: true);
        expect(state.group!.members.last.id, 'new');

        server
          ..gone = true
          ..groups = [];
        await state.reloadGroup(quiet: true);
        expect(state.group, isNull);
      });
    });
  }

  // What the app shows of the server, and what the server says now.
  List<Object?> shown(AppState state) => [
    for (final m in state.group!.members) (m.id, m.status, m.nickname),
    for (final c in state.group!.channels) (c.id, c.unread, c.mentions),
    for (final u in state.group!.rooms.single.inVoice) u.id,
  ];
  List<Object?> now(_Server server) => [
    for (final m in server.members) (m['id'], m['status'], m['nickname']),
    for (final c in server.channels) (c['id'], server.old || server.counts ? c['unread'] : min(1, c['unread'] as int), c['mentions']),
    for (final i in server.inVoice) 'u$i',
  ];

  for (final (kind, old, counts) in [('this server', false, false), ('an older one', true, false), ('one without dots', false, true)]) {
    testWidgets('$kind: whatever changes, told or not, the app shows the server as it is after every check', (tester) async {
      final server = _Server()..old = old..counts = counts;
      final random = Random(11), net = Random(12);
      await open(tester, server, (state) async {
        // Answers take any time, so they also come in another order than they were asked in.
        server.way = (_, {required back}) => Future<void>.delayed(Duration(milliseconds: 5 + net.nextInt(net.nextInt(4) == 0 ? 900 : 60)));
        for (var round = 0; round < 60; round++) {
          final busy = random.nextInt(3) > 0;
          Api.wholeEvery = busy ? Duration.zero : const Duration(seconds: 20);
          final story = <String>[];
          var untold = false;
          for (var n = 1 + random.nextInt(8); n > 0; n--) {
            final who = [1, 119, random.nextInt(120)][random.nextInt(3)];
            switch (random.nextInt(10)) {
              case 0: // nobody is told
                server.members[who] = {...server.members[who], 'nickname': 'n${random.nextInt(99)}'};
                untold = true;
              case 1:
                final c = server.channels[random.nextInt(3)];
                c['unread'] = random.nextInt(3) == 0 ? 0 : (c['unread'] as int) + 1;
                c['mentions'] = random.nextInt(4);
                untold = true;
              case 2:
                server.inVoice = [for (var i = random.nextInt(3); i > 0; i--) random.nextInt(120)];
                server.tell(null);
              case 3:
                server.members[who] = {...server.members[who], 'nickname': 'told ${random.nextInt(99)}'};
                server.everything();
              case 4:
                unawaited(state.reloadGroup(quiet: true));
              default:
                server.tell(who, {'status': ['online', 'idle', 'dnd', 'offline'][random.nextInt(4)]});
            }
            await tester.pump(Duration(milliseconds: random.nextInt(4) * 40));
          }
          // What everyone is told, once the answers are in.
          server.tell(2, {'status': round.isEven ? 'online' : 'idle'});
          for (var i = 0; i < 40; i++) {
            await tester.pump(const Duration(milliseconds: 100));
          }
          final told = [for (final m in state.group!.members) (m.id, m.status)];
          expect(told, [for (final m in server.members) (m['id'], m['status'])], reason: 'round $round, $story');
          expect([for (final u in state.group!.rooms.single.inVoice) u.id], [for (final i in server.inVoice) 'u$i']);
          // The rest too, by the first check after it: beside a change when that was a while ago, else after 25 seconds.
          if (untold && busy) server.tell(3, {'status': round.isEven ? 'online' : 'idle'});
          if (untold && !busy) await tester.pump(const Duration(seconds: 26));
          await tester.pump(const Duration(seconds: 4));
          expect(shown(state), now(server), reason: 'round $round, busy $busy');
        }
      });
      if (!old) expect(['some', 'same'].every(server.answers.contains), isTrue);
    });
  }
}
