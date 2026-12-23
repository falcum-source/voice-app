// Going between servers and Home: everything is asked for again, and only drawn again when an answer says something
// that isn't on screen yet.
import 'dart:async';
import 'dart:convert';

import 'package:destinova/api.dart';
import 'package:destinova/state.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

typedef Json = Map<String, dynamic>;

/// Two servers, one DM and one friend. Everything in the answers can be changed.
class _Server {
  Json _team(String id) => {
    'id': id,
    'name': id,
    'isOwner': false,
    'ownerId': 'ben',
    'inviteCode': 'CODE',
    'channels': [
      {'id': '$id-one', 'name': 'one', 'unread': 0},
      {'id': '$id-two', 'name': 'two', 'unread': 0},
    ],
    'rooms': [
      {
        'id': '$id-lounge',
        'name': 'Lounge',
        'inVoice': [
          {'id': 'ben', 'username': 'ben#0001'},
        ],
      },
      {'id': '$id-games', 'name': 'Games', 'inVoice': <Json>[]},
    ],
    'members': [
      {'id': 'me', 'username': 'me#0001', 'status': 'online'},
      {'id': 'ben', 'username': 'ben#0001', 'status': 'online'},
    ],
    'roles': <Json>[],
    'permissions': <String>[],
  };

  late final teams = {
    for (final id in ['A', 'B']) id: _team(id),
  };
  List<Json> list = [
    for (final id in ['A', 'B']) {'id': id, 'name': id, 'isOwner': false},
  ];
  final dm = <String, dynamic>{
    'id': 'dm',
    'channelId': 'dm-channel',
    'kind': 'dm',
    'ownerId': 'me',
    'title': 'Ben',
    'members': [
      {'id': 'me', 'username': 'me#0001'},
      {'id': 'ben', 'username': 'ben#0001', 'status': 'online'},
    ],
    'unread': 0,
  };
  final friend = <String, dynamic>{'id': 'ben', 'username': 'ben#0001', 'status': 'online'};
  /// The DM's messages.
  final said = <Json>[];
  Json say(int seq) {
    final message = {'id': 'm$seq', 'seq': seq, 'userId': 'ben', 'username': 'ben#0001', 'text': 'hi $seq', 'at': 1000 * seq};
    said.add(message);
    return dm['last'] = {'text': 'hi $seq', 'at': 1000 * seq, 'username': 'ben#0001', 'mine': false};
  }

  final asked = <String>[];

  late final client = MockClient((request) async {
    final path = request.url.path;
    asked.add(path);
    await Future<void>.delayed(Duration(seconds: path == '/api/live' ? 25 : 0, milliseconds: 30));
    final team = path.startsWith('/api/groups/') ? teams[path.split('/').last] : null;
    final body = switch (path) {
      '/api/groups' => {'groups': list},
      '/api/dms' => {
        'dms': [dm],
      },
      '/api/friends' => {
        'friends': [friend],
        'incoming': <Json>[],
        'outgoing': <Json>[],
      },
      '/api/channels/dm-channel/messages' => {
        'channel': {'id': 'dm-channel', 'name': 'Ben', 'kind': 'dm', 'groupId': 'dm'},
        'messages': said,
        'more': false,
        'mark': 'a.${said.length}',
        'typing': <String>[],
        'reads': <Json>[],
        'members': 2,
        'readSeq': 0,
      },
      _ => team == null ? null : {'group': team, 'mark': 'mark'},
    };
    return http.Response(
      jsonEncode(body ?? {'error': 'Not here.'}),
      body == null ? 404 : 200,
      headers: {'content-type': 'application/json'},
    );
  });
}

void main() {
  Future<void> wait(WidgetTester tester, [int ms = 1600]) async {
    for (var i = 0; i < ms; i += 20) {
      await tester.pump(const Duration(milliseconds: 20));
    }
  }

  /// Runs [test] signed in to [server], with its lists here and its A open. [drawn]: how often the app said since the
  /// last time that there's something to draw.
  Future<void> run(
    WidgetTester tester,
    _Server server,
    Future<void> Function(AppState state, int Function() drawn) test,
  ) async {
    for (final name in ['FlutterWebRTC.Method', 'FlutterWebRTC.Event', 'destinova/audioRoutes', 'destinova/desktop']) {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        MethodChannel(name),
        (call) async => call.method == 'getSources' ? <String, Object>{'sources': <Object>[]} : null,
      );
    }
    SharedPreferences.setMockInitialValues({'alerts.notifications': false});
    await http.runWithClient(() async {
      final state = AppState(await SharedPreferences.getInstance(), Api('https://switch.invalid', token: 'one'))
        ..user = User('me', 'me#0001')
        ..wideLayout = true;
      var times = 0;
      state.addListener(() => times++);
      for (final load in [state.refreshGroups, state.loadDms, state.loadFriends]) {
        unawaited(load());
      }
      await wait(tester, 400);
      unawaited(state.openGroup('A'));
      await wait(tester);
      int drawn() {
        final now = times;
        times = 0;
        return now;
      }

      drawn();
      try {
        await test(state, drawn);
      } finally {
        state.dispose();
        await tester.pump(const Duration(minutes: 1));
      }
    }, () => server.client);
  }

  Future<void> go(WidgetTester tester, AppState state, String id) async {
    unawaited(state.openGroup(id));
    await wait(tester);
  }

  testWidgets('a server is drawn once when you go to it, each time, as long as nothing changed', (tester) async {
    final server = _Server();
    await run(tester, server, (state, drawn) async {
      for (final id in ['B', 'A', 'B', 'A', 'B', 'A']) {
        server.asked.clear();
        unawaited(state.openGroup(id));
        await tester.pump();
        expect((state.group!.id, drawn()), (id, 1), reason: 'the switch itself');
        await wait(tester);
        expect(drawn(), 0, reason: 'what came in after opening $id');
        expect(server.asked, containsAll(['/api/groups/$id', '/api/groups']));
      }
    });
  });

  testWidgets('what changed in a server while you were in another one comes in when you’re back', (tester) async {
    final server = _Server(), a = server.teams['A']!;
    await run(tester, server, (state, drawn) async {
      Future<void> away(void Function() change) async {
        await go(tester, state, 'B');
        change();
        await go(tester, state, 'A');
      }

      await away(() => a['members'][1]['status'] = 'dnd');
      expect(state.group!.memberById('ben')!.status, 'dnd');
      await away(() => a['channels'][1]['name'] = 'renamed');
      expect(state.group!.channels[1].name, 'renamed');
      await away(() => a['channels'][1]['unread'] = 3);
      expect(state.group!.channels[1].unread, 3);
      await away(() => a['rooms'][0]['inVoice'] = <Json>[]);
      expect(state.group!.rooms.first.inVoice, isEmpty);
      drawn();
      await away(() {});
      expect(drawn(), 2);
    });
  });

  testWidgets('a message the DM list has but the open chat missed is fetched, once', (tester) async {
    final server = _Server()..say(1);
    await run(tester, server, (state, drawn) async {
      state.openDmChat(state.dms.single);
      await wait(tester, 1000);
      expect(state.chat!.messages.map((m) => m.text), ['hi 1']);
      // The wait for news (25 seconds here) says nothing of it.
      server.say(2);
      await wait(tester, 11000);
      expect(state.chat!.messages.map((m) => m.text), ['hi 1', 'hi 2']);
      // One the chat never gets isn't asked for at each look at the list.
      server.dm['last'] = {...server.dm['last'] as Json, 'at': 9000};
      server.asked.clear();
      await wait(tester, 20000);
      expect(server.asked.where((path) => path.endsWith('/messages')).length, lessThanOrEqualTo(1));
    });
  });

  testWidgets('a message in a channel you read just before leaving gives it its dot back', (tester) async {
    final server = _Server(), two = (server.teams['A']!['channels'] as List)[1] as Json;
    two['unread'] = 1;
    await run(tester, server, (state, drawn) async {
      state.openChannel(state.group!.channels[1]);
      await wait(tester, 100);
      await go(tester, state, 'B');
      // One message was read and one came: the server says word for word what it said before.
      await go(tester, state, 'A');
      expect(state.group!.channels[1].unread, 1);

      // The same from channel to channel, without leaving the server.
      state.openChannel(state.group!.channels[1]);
      state.openChannel(state.group!.channels[0]);
      expect(state.group!.channels[1].unread, 0);
      unawaited(state.reloadGroup());
      await wait(tester, 100);
      expect(state.group!.channels[1].unread, 1);
    });
  });

  testWidgets('a move that never happened is put right after leaving and coming back', (tester) async {
    await run(tester, _Server(), (state, drawn) async {
      List<String> where() => [
        for (final room in state.group!.rooms)
          if (room.inVoice.any((u) => u.id == 'ben')) room.name,
      ];
      state.showMoved('A', User('ben', 'ben#0001'), 'A-games');
      expect(where(), ['Games']);
      await go(tester, state, 'B');
      await go(tester, state, 'A');
      expect(where(), ['Lounge']);
      // Also when they were moved in a server you're not looking at (you're in its call).
      await go(tester, state, 'B');
      state.showMoved('A', User('ben', 'ben#0001'), 'A-games');
      await go(tester, state, 'A');
      expect(where(), ['Lounge']);
    });
  });

  testWidgets('what an edit sent back gives way to what the server says after coming back', (tester) async {
    await run(tester, _Server(), (state, drawn) async {
      await go(tester, state, 'B');
      state.setGroup(Group(id: 'A', name: 'Edited', isOwner: false, inviteCode: '', rooms: [], members: []));
      unawaited(state.openGroup('A'));
      await tester.pump();
      expect(state.group!.name, 'Edited');
      await wait(tester);
      expect(state.group!.name, 'A');
    });
  });

  testWidgets('everything the server list shows is still put right after leaving a server', (tester) async {
    final server = _Server();
    await run(tester, server, (state, drawn) async {
      GroupSummary a() => state.groups.firstWhere((g) => g.id == 'A');
      final changes = <(String, Object, Object? Function())>[
        ('unread', true, () => a().unread),
        ('mentions', 2, () => a().mentions),
        ('tags', 1, () => a().tags),
        ('updates', 1, () => a().updates),
        ('voice', 2, () => a().voice),
        ('voicePeople', ['ben#0001'], () => a().voicePeople),
        ('voicePeople', ['me#0001'], () => a().voicePeople),
        ('icon', 'v2', () => a().icon),
        ('name', 'Alpha', () => a().name),
        ('isOwner', true, () => a().isOwner),
      ];
      for (final (i, (field, value, shown)) in changes.indexed) {
        await go(tester, state, i.isEven ? 'A' : 'B');
        unawaited(state.openGroup(i.isEven ? 'B' : 'A'));
        await wait(tester, 100);
        drawn();
        server.list.first[field] = value;
        await wait(tester);
        expect(shown(), value, reason: field);
        expect(drawn(), 1, reason: field);
      }
      final latest = {'from': 'ben#0001', 'text': 'Hello'};
      unawaited(state.openGroup('B'));
      await wait(tester, 100);
      drawn();
      server.list.first['latest'] = latest;
      await wait(tester);
      expect((a().latestText, drawn()), ('Hello', 1));

      // Out of the open server meanwhile.
      unawaited(state.openGroup('A'));
      await wait(tester, 100);
      server.list = [server.list.last];
      await wait(tester);
      expect(state.group, isNull);
      expect(state.groups.map((g) => g.id), ['B']);
    });
  });

  testWidgets('Home is drawn once when nothing in it changed, and shows what did', (tester) async {
    final server = _Server();
    await run(tester, server, (state, drawn) async {
      server.asked.clear();
      state.openHome();
      expect(drawn(), 1);
      await wait(tester);
      expect(drawn(), 0);
      expect(server.asked, containsAll(['/api/dms', '/api/friends', '/api/groups']));

      await go(tester, state, 'A');
      server.dm['unread'] = 2;
      server.friend['status'] = 'dnd';
      state.openHome();
      await wait(tester);
      expect(state.dms.single.unread, 2);
      expect(state.friends.friends.single.status, 'dnd');

      // From a server back to the DM that was open.
      state.openDmChat(state.dms.single);
      await wait(tester);
      await go(tester, state, 'A');
      drawn();
      state.openHome();
      expect((state.chat?.channelId, drawn()), ('dm-channel', 1));
      server.dm['title'] = 'Benjamin';
      await wait(tester);
      expect(state.dms.single.title, 'Benjamin');
    });
  });

  testWidgets('a message that came in a DM just as you left it is still counted in Home', (tester) async {
    final server = _Server();
    await run(tester, server, (state, drawn) async {
      Future<void> leave() async {
        state.openFriends();
        expect(state.dms.single.unread, 0); // read, as far as the app knows
        await wait(tester);
        expect(state.dms.single.unread, 1);
      }

      // The list has the message already, the chat hasn't shown it yet: the server goes on counting it.
      state.openDmChat(state.dms.single);
      await wait(tester);
      server.dm['unread'] = 1;
      unawaited(state.loadDms(poll: true));
      await wait(tester, 100);
      expect(state.dms.single.unread, 1);
      await leave();

      // The same with a list that's still on its way when you leave.
      server.dm['unread'] = 0;
      state.openDmChat(state.dms.single);
      unawaited(state.loadDms(poll: true));
      await wait(tester);
      server.dm['unread'] = 1;
      unawaited(state.loadDms(poll: true));
      await leave();
      drawn();
      unawaited(state.loadDms(poll: true));
      await wait(tester, 100);
      expect(drawn(), 0);
    });
  });
}
