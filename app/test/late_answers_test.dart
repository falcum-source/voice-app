// Two answers about the open server can come in another order than they were asked in, and one can be from before the
// server heard what you did here. What's on screen never goes back to something older.
import 'dart:async';
import 'dart:convert';

import 'package:destinova/api.dart';
import 'package:destinova/chat.dart' show ChatCache;
import 'package:destinova/state.dart';
import 'package:destinova/ui/window_active.dart' show windowActive;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

typedef _Json = Map<String, dynamic>;

/// A server with a few people and two channels, and a DM, as Destinova answers for them: what's unread for you has no
/// mark of its own, and what you read is only told to who follows that channel.
class _Server {
  String name = 'Team';
  final status = ['online', 'online', 'online'];
  final blocked = <String>[], words = <String>[];
  bool savesStatus = true;
  final newest = {'c0': 10, 'c1': 20, 'dm': 30}, read = {'c0': 10, 'c1': 20, 'dm': 30};
  int _version = 7;
  final _channels = {'c0': 7, 'c1': 7, 'dm': 7};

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

  bool unread(String channel) => newest[channel]! > read[channel]!;

  /// The next answer to [what] ('server', 'read', …) is held back: until this is completed.
  Completer<void> hold(String what) => late[what] = Completer<void>();

  /// The next time [what] is asked for gets there late: when this is completed.
  Completer<void> holdAsking(String what) => _asking[what] = Completer<void>();
  final _asking = <String, Completer<void>>{};

  Object? _answer(String method, List<String> path, _Json body) {
    switch ((method, path)) {
      case ('GET', ['me']):
        return {
          'user': {
            'id': 'u0', 'username': 'person0#0001', 'status': status[0],
            if (words.isNotEmpty) 'customStatus': {'text': words.last},
          },
        };
      case ('PUT', ['me', 'status']) when savesStatus:
        status[0] = body['status'] as String;
        return <String, Object>{};
      case ('GET', ['groups']):
        return {
          'groups': [
            {'id': 'team', 'name': 'Team', 'isOwner': false, 'unread': ['c0', 'c1'].any(unread)},
            {'id': 'other', 'name': 'Other', 'isOwner': false, 'unread': false},
          ],
        };
      case ('GET', ['groups', final id]):
        return {
          'group': {
            'id': id, 'name': name, 'inviteCode': 'code', 'rooms': <_Json>[],
            'members': [for (final (i, s) in status.indexed) {'id': 'u$i', 'username': 'person$i#0001', 'status': s}],
            'channels': [for (final c in ['c0', 'c1']) if (id == 'team') {'id': c, 'name': c, 'unread': unread(c) ? 1 : 0}],
          },
          'mark': 'b007.$_version',
        };
      case ('GET', ['dms']):
        return {
          'dms': [
            {
              'id': 'chat', 'kind': 'dm', 'title': 'person1', 'ownerId': 'u1', 'channelId': 'dm',
              'members': [for (var i = 0; i < 2; i++) {'id': 'u$i', 'username': 'person$i#0001', 'status': status[i]}],
              'unread': newest['dm']! - read['dm']!,
              'last': {'at': 1700000000000 + newest['dm']!, 'username': 'person1#0001', 'text': 'words'},
            },
          ],
        };
      case ('GET', ['blocks']):
        return {'blocked': [for (final id in blocked) {'id': id, 'username': 'person#0001'}]};
      case ('GET', ['restricts']):
        return {'restricted': <_Json>[]};
      case ('POST', ['blocks', final id]):
        blocked.add(id);
        return <String, Object>{};
      case ('PUT', ['me', 'custom-status']):
        words.add(body['text'] as String);
        return words.last.isEmpty ? null : {'customStatus': {'text': words.last}};
      case ('GET', ['friends']):
        return {'friends': [{'id': 'u1', 'username': 'person1#0001', 'status': status[1]}]};
      case ('PATCH', ['groups', final id, 'settings']):
        name = body['name'] as String;
        _version++;
        _tell();
        return {'group': (_answer('GET', ['groups', id], {})! as _Json)['group']};
      case ('GET', ['channels', final id, 'messages']):
        return {
          'channel': {'id': id, 'kind': id == 'dm' ? 'dm' : 'server', 'groupId': id == 'dm' ? 'chat' : 'team', 'name': id},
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
      case ('POST', ['channels', final id, 'unread']):
        return {'readSeq': read[id] = (body['seq'] as int) - 1};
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
      ['groups', 'team'] => 'server',
      ['channels', _, final what] => what,
      _ => path.join('/'),
    };
    asked.add(what);
    await _asking.remove(what)?.future;
    // What you did gets there late, an answer comes back late.
    final late = this.late.remove(what);
    if (request.method == 'POST') await late?.future;
    final said = _answer(request.method, path, request.body.isEmpty ? {} : jsonDecode(request.body) as _Json);
    if (request.method != 'POST') await late?.future;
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
        ..groups = [GroupSummary('team', 'Team', false), GroupSummary('other', 'Other', false)]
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

  testWidgets('nor does what a change of yours answers', (tester) async {
    final server = _Server();
    await open(tester, server, (state) async {
      final slow = server.hold('groups/team/settings');
      unawaited(state.api.saveServerSettings('team', {'name': 'Mine'}).then(state.setGroup));
      await tester.pump(const Duration(milliseconds: 100));
      server.change(1, 'dnd');
      await tester.pump(const Duration(milliseconds: 100));
      expect([state.group!.name, status(state)], ['Mine', 'dnd']);
      server.asked.clear();
      slow.complete();
      await tester.pump(const Duration(milliseconds: 100));
      expect([state.group!.name, status(state)], ['Mine', 'dnd']);
      expect(server.asked, ['server']);
    });
  });

  for (final first in ['your change', 'the server']) {
    testWidgets('what someone changes right after you shows, $first answered first', (tester) async {
      final server = _Server();
      await open(tester, server, (state) async {
        final asking = server.holdAsking('server');
        server.change(1, 'idle');
        await tester.pump(const Duration(milliseconds: 100));
        final slow = first == 'the server' ? server.hold('groups/team/settings') : null;
        unawaited(state.api.saveServerSettings('team', {'name': 'Mine'}).then(state.setGroup));
        await tester.pump(const Duration(milliseconds: 100));
        server.change(1, 'dnd');
        await tester.pump(const Duration(milliseconds: 100));
        expect([state.group!.name, status(state)], first == 'the server' ? ['Team', 'online'] : ['Mine', 'idle']);
        asking.complete();
        await tester.pump(const Duration(milliseconds: 100));
        slow?.complete();
        await tester.pump(const Duration(milliseconds: 100));
        expect([state.group!.name, status(state)], ['Mine', 'dnd']);
        expect(server.asked, ['server', 'groups/team/settings', 'server']);
      });
    });
  }

  testWidgets('a change of yours is not undone by an answer from before it', (tester) async {
    final server = _Server();
    await open(tester, server, (state) async {
      final slow = server.hold('server');
      unawaited(state.reloadGroup(quiet: true));
      await tester.pump();
      final next = server.hold('server');
      state.setGroup(await state.api.saveServerSettings('team', {'name': 'Mine'}));
      expect(state.group!.name, 'Mine');
      slow.complete();
      await tester.pump(const Duration(milliseconds: 100));
      expect(state.group!.name, 'Mine');
      next.complete();
      await tester.pump(const Duration(milliseconds: 100));
      expect([state.group!.name, server.asked], ['Mine', ['server', 'groups/team/settings', 'server']]);
      // One change after another, nothing on its way meanwhile: nothing more is asked for than what each brings.
      server.asked.clear();
      for (final name in ['One', 'Two', 'Three']) {
        state.setGroup(await state.api.saveServerSettings('team', {'name': name}));
        await tester.pump(const Duration(milliseconds: 100));
        expect(state.group!.name, name);
      }
      expect(server.asked, [for (var i = 0; i < 3; i++) ...['groups/team/settings', 'server']]);
    });
  });

  for (final (since, again) in [('nothing new since', false), ('something new since', true)]) {
    for (final (last, heard) in [('that', false), ('the server heard so', true)]) {
      testWidgets('a channel you read and left gets no dot by an answer from before $last, $since', (tester) async {
        final server = _Server();
        await open(tester, server, (state) async {
          state.openChannel(state.group!.channels.first);
          await tester.pump(const Duration(seconds: 1));
          // Someone writes there. You see it, but the server hasn't heard so when it's asked how things are.
          final read = server.hold('read');
          server.write('c0');
          await tester.pump(const Duration(milliseconds: 100));
          expect(state.chat!.messages.last.seq, server.newest['c0']);
          final slow = server.hold('server');
          server.change(1, 'dnd');
          await tester.pump(const Duration(milliseconds: 100));
          state.openChannel(state.group!.channels.last);
          await tester.pump(const Duration(milliseconds: 100));
          if (again) server.write('c0');
          for (final held in heard ? [read, slow] : [slow, read]) {
            expect(dots(state), [false, false]);
            server.asked.clear();
            held.complete();
            await tester.pump(const Duration(milliseconds: 100));
          }
          expect([status(state), dots(state)], ['dnd', [again, false]]);
          expect(server.asked.where((what) => what == 'server'), hasLength(1), reason: 'asked once more, to be sure');
          server.asked.clear();
          await tester.pump(const Duration(seconds: 10));
          expect([dots(state), server.asked.where((what) => what == 'server')], [[again, false], isEmpty]);
          await tester.pump(const Duration(seconds: 60));
          expect(dots(state), [again, false]);
        });
      });
    }
  }

  testWidgets('nor does its server in the list when you went to another one', (tester) async {
    final server = _Server();
    await open(tester, server, (state) async {
      state.openChannel(state.group!.channels.first);
      await tester.pump(const Duration(seconds: 1));
      final read = server.hold('read');
      server.write('c0');
      await tester.pump(const Duration(milliseconds: 100));
      unawaited(state.openGroup('other'));
      // A slow connection: the server hears about it after a while.
      await tester.pump(const Duration(seconds: 3));
      expect([for (final g in state.groups) g.unread], [false, false]);
      read.complete();
      await tester.pump(const Duration(seconds: 1));
      expect([for (final g in state.groups) g.unread], [false, false]);
      server.write('c0');
      await tester.pump(const Duration(seconds: 16));
      expect([for (final g in state.groups) g.unread], [true, false]);
    });
  });

  for (final (since, again) in [('nothing new since', false), ('something new since', true)]) {
    testWidgets('nor does a DM, $since', (tester) async {
      final server = _Server();
      await open(tester, server, (state) async {
        int unread() => state.dms.single.unread;
        await state.loadDms();
        state.openDmChat(state.dms.single);
        await tester.pump(const Duration(seconds: 1));
        final read = server.hold('read');
        server.write('dm');
        await tester.pump(const Duration(milliseconds: 100));
        expect(state.chat!.messages.last.seq, server.newest['dm']);
        state.closeChannel();
        await state.loadDms(poll: true);
        expect(unread(), 0, reason: 'asked for after you left, but before the server heard that you read it');
        if (again) {
          server.write('dm');
          await state.loadDms(poll: true);
          expect(unread(), greaterThan(0), reason: 'someone wrote again');
        }
        read.complete();
        await tester.pump(const Duration(milliseconds: 100));
        await state.loadDms(poll: true);
        expect(unread(), again ? 1 : 0);
        server.write('dm');
        await state.loadDms(poll: true);
        expect(unread(), again ? 2 : 1);
      });
    });
  }

  testWidgets('a DM you read and left without the server hearing so is unread again', (tester) async {
    final server = _Server();
    await open(tester, server, (state) async {
      await state.loadDms();
      state.openDmChat(state.dms.single);
      await tester.pump(const Duration(seconds: 1));
      final read = server.holdAsking('read');
      server.write('dm');
      await tester.pump(const Duration(milliseconds: 100));
      state.closeChannel();
      await state.loadDms(poll: true);
      expect(state.dms.single.unread, 0);
      read.completeError(http.ClientException('no connection'));
      await tester.pump(const Duration(milliseconds: 100));
      await state.loadDms(poll: true);
      expect(state.dms.single.unread, 1);
    });
  });

  for (final kept in [false, true]) {
    testWidgets('a DM left before its new messages came still counts them${kept ? ', with older ones to see' : ''}', (tester) async {
      final server = _Server();
      await open(tester, server, (state) async {
        addTearDown(() {
          ChatCache.prefs = null;
          ChatCache.forget('dm');
        });
        var told = 0; // (whoever wants to tell you of a message looks first whether you're to be left alone)
        final quiet = state.alerts.quiet;
        state.alerts.quiet = () {
          told++;
          return quiet();
        };
        List<int> numbers() => [state.dms.single.unread, state.alerts.count, told];
        Future<void> look({required int ms}) async {
          state.openDmChat(state.dms.single);
          expect(numbers().take(2), [0, 0]);
          await tester.pump(Duration(milliseconds: ms));
          state.closeChannel();
        }

        await state.loadDms();
        if (kept) {
          ChatCache.prefs = state.prefs;
          await look(ms: 1000);
        }
        server.write('dm');
        server.write('dm');
        await state.loadDms(poll: true);
        expect(numbers(), [2, 2, 1]);
        for (var times = 0; times < 2; times++) {
          final page = server.hold('messages'), list = server.hold('dms');
          final asked = state.loadDms(poll: true);
          await look(ms: 700);
          expect(state.dms.single.unread, 2);
          list.complete();
          await asked;
          page.complete();
          await tester.pump(const Duration(milliseconds: 100));
          expect(numbers(), [2, 2, 1], reason: 'the messages from before are no news');
        }
        expect(server.unread('dm'), isTrue);
        server.write('dm');
        await state.loadDms(poll: true);
        expect(numbers(), [3, 3, 2]);

        // Read at last, and looked into once more, with a list from before that on its way all the time.
        final list = server.hold('dms');
        final asked = state.loadDms(poll: true);
        await tester.pump();
        await look(ms: 1000);
        expect(server.unread('dm'), isFalse);
        final page = server.hold('messages');
        await look(ms: 700);
        expect(state.dms.single.unread, 0);
        list.complete();
        await asked;
        expect(numbers(), [0, 0, 2]);
        page.complete();
        await state.loadDms(poll: true);
        expect(numbers(), [0, 0, 2]);
      });
    });
  }

  testWidgets('nor does one count as read that closes while you are away', (tester) async {
    final server = _Server();
    await open(tester, server, (state) async {
      addTearDown(() => windowActive.value = true);
      server.write('dm');
      await state.loadDms();
      final page = server.hold('messages');
      state.openDmChat(state.dms.single);
      await tester.pump(const Duration(milliseconds: 100));
      windowActive.value = false;
      page.complete();
      await tester.pump(const Duration(milliseconds: 100));
      expect(state.chat!.messages.last.seq, server.newest['dm']);
      state.closeChannel();
      await state.loadDms(poll: true);
      expect([state.dms.single.unread, server.unread('dm')], [1, true]);
    });
  });

  testWidgets('and the number of one beside the page you are on is drawn again as that closes', (tester) async {
    final server = _Server();
    await open(tester, server, (state) async {
      server.write('dm');
      await state.loadDms();
      final page = server.hold('messages');
      final chat = state.openBeside(state.dms.single);
      await tester.pump(const Duration(milliseconds: 100));
      int? drawn;
      state.addListener(() => drawn = state.dmUnread);
      state.closeBeside(chat);
      expect(drawn, isNull, reason: 'its panel is still being taken away');
      await tester.pump();
      expect(drawn, 1);
      page.complete();
    });
  });

  testWidgets('a DM you marked unread and tap again while it is still open is read for the server too', (tester) async {
    final server = _Server();
    await open(tester, server, (state) async {
      await state.loadDms();
      state.openDmChat(state.dms.single);
      await tester.pump(const Duration(seconds: 1));
      await state.markUnread(state.chat!.messages.last);
      await tester.pump(const Duration(seconds: 1));
      expect(state.dms.single.unread, 1);
      expect(server.read['dm'], server.newest['dm']! - 1);
      state.openDmChat(state.dms.single);
      expect(state.dms.single.unread, 0);
      await tester.pump(const Duration(seconds: 1));
      expect(server.read['dm'], server.newest['dm'], reason: 'your other devices go by what the server knows');
      await state.loadDms(poll: true);
      expect(state.dms.single.unread, 0);
    });
  });

  testWidgets('someone in your DMs and your friends has the status either list said last', (tester) async {
    final server = _Server();
    await open(tester, server, (state) async {
      String? status() => state.statusOf(state.dms.single.members[1]);
      await state.loadDms();
      expect(status(), 'online');
      final slow = server.hold('friends');
      final friends = state.loadFriends();
      await tester.pump();
      server.change(1, 'dnd');
      await state.loadDms(poll: true);
      expect(status(), 'dnd');
      slow.complete();
      await friends;
      expect(status(), 'dnd');
      await state.loadDms(poll: true);
      expect(status(), 'dnd');
      server.change(1, 'idle');
      await state.loadFriends(poll: true);
      expect(status(), 'idle');
    });
  });

  for (final first in ['dms', 'friends']) {
    testWidgets('a status that only a list asked for earlier had yet shows with its next, unchanged answer ($first)', (tester) async {
      final server = _Server();
      await open(tester, server, (state) async {
        Future<void> load(String what) => what == 'dms' ? state.loadDms(poll: true) : state.loadFriends(poll: true);
        String? status() => state.statusOf(state.dms.single.members[1]);
        await load('dms');
        await load('friends');
        final asking = server.holdAsking(first);
        final slow = load(first);
        await tester.pump();
        server.change(1, 'idle');
        await load(first == 'dms' ? 'friends' : 'dms');
        expect(status(), 'idle');
        server.change(1, 'dnd');
        asking.complete();
        await slow;
        await load(first);
        expect(status(), 'dnd');
      });
    });
  }

  testWidgets('two people blocked one after the other both stay blocked', (tester) async {
    final server = _Server();
    await open(tester, server, (state) async {
      final slow = server.hold('blocks');
      final first = state.setBlocked('u1', true);
      await tester.pump();
      expect(server.asked, contains('blocks'));
      await state.setBlocked('u2', true);
      expect([state.isBlocked('u1'), state.isBlocked('u2')], [true, true]);
      slow.complete();
      await first;
      expect([state.isBlocked('u1'), state.isBlocked('u2')], [true, true]);
    });
  });

  testWidgets('your own words are the last ones you set', (tester) async {
    final server = _Server();
    await open(tester, server, (state) async {
      final slow = server.hold('me/custom-status');
      final both = [for (final words in ['lunch', 'back at two']) state.setCustomStatus(text: words)];
      await tester.pump(const Duration(seconds: 1));
      expect(server.words, ['lunch'], reason: 'the other could get there first');
      slow.complete();
      await Future.wait(both);
      expect([server.words.last, state.user!.customStatus!.text], ['back at two', 'back at two']);
      // One that fails doesn't stop the next.
      final failed = expectLater(state.setCustomStatus(), throwsA(isA<ApiException>()));
      await state.setCustomStatus(text: 'here');
      await failed;
      expect([server.words.last, state.user!.customStatus!.text], ['here', 'here']);
    });
  });

  testWidgets('what you choose as the app opens is not undone by who you were a moment before', (tester) async {
    final server = _Server();
    await open(tester, server, (state) async {
      List<String?> here() => [state.user!.status, state.user!.customStatus?.text];
      List<String?> there() => [server.status[0], server.words.last];
      server.words.add('at home');
      // Opens the app, and does [meanwhile] between the server's answer and its arrival.
      Future<void> opens(Future<void> Function() meanwhile) async {
        final slow = server.hold('me');
        final opening = state.resumeSession();
        await tester.pump(const Duration(milliseconds: 100));
        await meanwhile();
        slow.complete();
        await tester.pump(const Duration(milliseconds: 100));
        await opening;
      }

      await opens(() async {});
      expect(here(), ['online', 'at home']);
      await opens(() async {
        await state.setStatus('dnd');
        await state.setCustomStatus(text: 'at work');
      });
      expect(here(), ['dnd', 'at work']);
      expect(there(), here());

      // Only the one you chose: the other can be from another device.
      server.words.add('from the PC');
      await opens(() => state.setStatus('online'));
      expect(here(), ['online', 'from the PC']);
      server.change(0, 'idle');
      await opens(() => state.setCustomStatus(text: 'back'));
      expect(here(), ['idle', 'back']);
      expect(there(), here());

      // One that can't be saved is what the server has again, whichever answer comes first.
      server.change(0, 'dnd');
      await opens(() async {
        await state.setStatus('online');
        server.savesStatus = false;
        await expectLater(state.setStatus('offline'), throwsA(isA<ApiException>()));
      });
      expect(here(), ['online', 'back']);
      server.change(0, 'dnd');
      final saving = server.hold('me/status');
      late final Future<void> failed;
      await opens(() async {
        failed = expectLater(state.setStatus('offline'), throwsA(isA<ApiException>()));
      });
      expect(here(), ['offline', 'back']);
      saving.complete();
      await failed;
      expect(here(), ['dnd', 'back']);
    });
  });

  testWidgets('leaving a channel you read asks for nothing more', (tester) async {
    final server = _Server();
    await open(tester, server, (state) async {
      for (final (i, id) in ['c0', 'c1', 'c0', 'c1'].indexed) {
        state.openChannel(state.group!.channels[i % 2]);
        await tester.pump(const Duration(milliseconds: 500));
        server.write(id);
        await tester.pump(const Duration(milliseconds: 500));
        expect(server.read[id], server.newest[id]);
      }
      expect(server.asked.where((what) => what == 'server'), isEmpty);
      expect(dots(state), [false, false]);
    });
  });
}
