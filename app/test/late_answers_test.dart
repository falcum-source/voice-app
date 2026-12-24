// Two answers about the open server can come in another order than they were asked in, and one can be from before the
// server heard what you did here. What's on screen never goes back to something older.
import 'dart:async';
import 'dart:convert';

import 'package:destinova/api.dart';
import 'package:destinova/state.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

typedef _Json = Map<String, dynamic>;

/// A server with a few people and two channels, as Destinova answers for it: what's unread for you has no mark of its
/// own, and what you read is only told to who follows that channel.
class _Server {
  final status = ['online', 'online', 'online'];
  final newest = {'c0': 10, 'c1': 20}, read = {'c0': 10, 'c1': 20};
  int _version = 7;
  final _channels = {'c0': 7, 'c1': 7};

  /// What was asked of it, and the answers and the reads that are held back on their way: once for each.
  final asked = <String>[];
  final late = <String, Completer<void>>{};
  final _waiting = <void Function()>[];

  /// Whoever waits for what changed hears it.
  void _tell() {
    for (final look in [..._waiting]) {
      look();
    }
  }

  /// Someone's status changes, which everyone with the server open hears.
  void change(int member, String to) {
    status[member] = to;
    _version++;
    _tell();
  }

  /// Someone writes in [channel]: whoever has it open hears that.
  void write(String channel) {
    newest[channel] = newest[channel]! + 1;
    _channels[channel] = _channels[channel]! + 1;
    _tell();
  }

  /// The next answer to [what] ('server', 'read') is held back: until this is completed.
  Completer<void> hold(String what) => late[what] = Completer<void>();

  Object? _answer(String method, List<String> path, _Json body) {
    switch ((method, path)) {
      case ('GET', ['me']):
        return {'user': {'id': 'u0', 'username': 'person0#0001', 'status': 'online'}};
      case ('GET', ['groups']):
        return {'groups': [{'id': 'team', 'name': 'Team', 'isOwner': false, 'unread': newest.keys.any((c) => newest[c]! > read[c]!)}]};
      case ('GET', ['groups', 'team']):
        return {
          'group': {
            'id': 'team', 'name': 'Team', 'inviteCode': 'code', 'rooms': <_Json>[],
            'members': [for (final (i, s) in status.indexed) {'id': 'u$i', 'username': 'person$i#0001', 'status': s}],
            'channels': [for (final c in newest.keys) {'id': c, 'name': c, 'unread': newest[c]! > read[c]! ? 1 : 0}],
          },
          'mark': 'b007.$_version',
        };
      case ('GET', ['channels', final id, 'messages']):
        return {
          'channel': {'id': id, 'kind': 'server', 'groupId': 'team', 'name': id},
          'messages': [
            for (var seq = newest[id]! - 3; seq <= newest[id]!; seq++)
              {'id': 'm$seq', 'seq': seq, 'userId': 'u1', 'username': 'person1#0001', 'text': 'words $seq', 'at': 1700000000000 + seq},
          ],
          'more': false, 'retrySafe': true, 'changes': true, 'mark': 'c4a7.${_channels[id]}',
          'typing': <String>[], 'reads': <_Json>[], 'members': 3, 'readSeq': read[id],
        };
      case ('POST', ['channels', final id, 'read']):
        if (body['seq'] as int > read[id]!) read[id] = body['seq'] as int;
        return <String, Object>{};
    }
    return null;
  }

  late final client = MockClient((request) async {
    final url = request.url, path = url.pathSegments.skip(1).toList();
    http.Response say(Object body, [int code = 200]) =>
        http.Response(jsonEncode(body), code, headers: {'content-type': 'application/json; charset=utf-8'});
    if (path case ['live']) {
      final want = (jsonDecode(url.queryParameters['w']!) as _Json).cast<String, String>();
      Map<String, String> marks() => {
        for (final key in want.keys)
          key: switch (key.split(':')) {
            ['group', _] => 'b007.$_version',
            ['channel', final id] => 'c4a7.${_channels[id]}',
            _ => want[key]!,
          },
      };
      bool same() => want.keys.every((key) => marks()[key] == want[key]);
      if (same()) {
        final news = Completer<void>();
        void look() => same() || news.isCompleted ? null : news.complete();
        _waiting.add(look);
        await news.future.timeout(const Duration(seconds: 25), onTimeout: () {});
        _waiting.remove(look);
      }
      return say({'marks': marks()});
    }
    final what = switch (path) {
      ['groups', _] => 'server',
      ['channels', _, final what] => what,
      _ => path.join('/'),
    };
    asked.add(what);
    // What you did gets there late, an answer comes back late.
    final late = this.late.remove(what);
    if (request.method == 'POST') await late?.future;
    final said = _answer(request.method, path, request.body.isEmpty ? {} : jsonDecode(request.body) as _Json);
    if (request.method == 'GET') await late?.future;
    return said == null ? say({'error': 'Not here'}, 404) : say(said);
  });
}

void main() {
  /// The app with that server open. (On a phone: no chat opens by itself.)
  Future<void> open(WidgetTester tester, _Server server, Future<void> Function(AppState state) test) async {
    for (final name in ['FlutterWebRTC.Method', 'FlutterWebRTC.Event', 'destinova/audioRoutes', 'destinova/desktop']) {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(MethodChannel(name),
          (call) async => call.method == 'getSources' ? <String, Object>{'sources': <Object>[]} : null);
    }
    SharedPreferences.setMockInitialValues({'alerts.notifications': false});
    await http.runWithClient(() async {
      final state = AppState(await SharedPreferences.getInstance(), Api('https://test.invalid', token: 'one'))
        ..user = User('u0', 'person0#0001')
        ..groups = [GroupSummary('team', 'Team', false)]
        ..wideLayout = false;
      unawaited(state.openGroup('team'));
      await tester.pump(const Duration(seconds: 1));
      expect(state.group?.id, 'team');
      server.asked.clear();
      try {
        await test(state);
      } finally {
        state.dispose();
        await tester.pump(const Duration(minutes: 1));
      }
    }, () => server.client);
  }

  String? status(AppState state) => state.group!.members[1].status;
  List<bool> dots(AppState state) => [for (final c in state.group!.channels) c.unread > 0];

  testWidgets('an answer from before a change never replaces the one with it', (tester) async {
    final server = _Server();
    await open(tester, server, (state) async {
      // You did something in the server (joined a room), so it's asked for, and that takes a while to get here.
      final slow = server.hold('server');
      unawaited(state.reloadGroup(quiet: true));
      await tester.pump();
      server.change(1, 'dnd');
      await tester.pump(const Duration(milliseconds: 100));
      expect(status(state), 'dnd');
      slow.complete();
      await tester.pump(const Duration(milliseconds: 100));
      expect(status(state), 'dnd', reason: 'the older answer came last');
      expect(server.asked, ['server', 'server']);
      await tester.pump(const Duration(seconds: 60));
      expect(status(state), 'dnd');
    });
  });

  testWidgets('nor when it had changed back in between', (tester) async {
    final server = _Server();
    await open(tester, server, (state) async {
      final shown = state.group;
      server.change(1, 'idle');
      final slow = server.hold('server');
      unawaited(state.reloadGroup(quiet: true));
      await tester.pump(const Duration(milliseconds: 100));
      final slower = server.hold('server');
      server.change(1, 'online');
      await tester.pump(const Duration(milliseconds: 100));
      slower.complete();
      await tester.pump(const Duration(milliseconds: 100));
      expect(status(state), 'online');
      slow.complete();
      await tester.pump(const Duration(milliseconds: 100));
      expect(status(state), 'online');
      expect(shown, isNotNull);
    });
  });

  testWidgets('what is unread goes by which answer was asked for last', (tester) async {
    final server = _Server();
    await open(tester, server, (state) async {
      final slow = server.hold('server');
      unawaited(state.reloadGroup(quiet: true));
      await tester.pump();
      server.write('c1'); // (nobody is told but who has that channel open)
      await state.reloadGroup(quiet: true);
      expect(dots(state), [false, true]);
      slow.complete();
      await tester.pump(const Duration(milliseconds: 100));
      expect(dots(state), [false, true]);
    });
  });

  testWidgets('a server asked for when a notification was tapped opens as it is by then', (tester) async {
    final server = _Server();
    await open(tester, server, (state) async {
      unawaited(state.resumeSession());
      await tester.pump(const Duration(seconds: 1));
      server.asked.clear();
      final early = server.hold('server');
      state.push.onWaiting!('group:team');
      await tester.pump();
      server.write('c1');
      await state.reloadGroup(quiet: true);
      expect(dots(state), [false, true]);
      unawaited(state.openGroup('team'));
      early.complete();
      await tester.pump(const Duration(milliseconds: 100));
      expect(dots(state), [false, true]);
      expect(server.asked.where((what) => what == 'server'), hasLength(2));
    });
  });
}
