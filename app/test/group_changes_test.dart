// A change in a big open server comes with only the members it's about, and gives the same server as fetching all of it.
import 'dart:convert';
import 'dart:math';

import 'package:destinova/api.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// A server as Destinova's keeps it: what changed since a mark is known per member.
class _Server {
  _Server(int people) {
    for (var i = 0; i < people; i++) {
      members.add({'id': 'u$i', 'username': 'person$i#0001', 'status': 'offline', 'nickname': r'{"id":"u7"}],\"', 'roleIds': <String>[]});
    }
  }
  final members = <Map<String, Object?>>[];
  final changedAt = <String, int>{};
  final asked = <Map<String, String>>[];
  var inVoice = <int>[];
  int version = 1, whole = 1;

  /// A server from before this, which doesn't know `have`.
  bool old = false;

  void change(int member, Map<String, Object?> to) {
    members[member] = {...members[member], ...to};
    changedAt['u$member'] = ++version;
  }

  void everything() => whole = ++version;

  late final client = MockClient((request) async {
    final query = request.url.queryParameters;
    asked.add(query);
    final since = int.tryParse('${query['have']}'.replaceFirst('boot.', ''));
    final some = !old && since != null && since >= whole;
    final answer = jsonEncode({
      'group': {
        'id': request.url.pathSegments.last, 'name': 'Team', 'inviteCode': 'code',
        'rooms': [{'id': 'r', 'name': 'Voice', 'inVoice': [for (final i in inVoice) members[i]]}],
        if (some) 'changedMembers': [for (final m in members) if ((changedAt[m['id']] ?? 0) > since) m],
        if (some) 'memberCount': members.length else 'members': members,
        'channels': [{'id': 'c', 'name': 'Chat', 'unread': 0}],
      },
      'mark': 'boot.$version',
    });
    final tag = '"${answer.hashCode}"';
    return request.headers['if-none-match'] == tag
        ? http.Response('', 304, headers: {'etag': tag})
        : http.Response(answer, 200, headers: {'etag': tag, 'content-type': 'application/json'});
  });
}

void main() {
  setUp(() => Api.wholeEvery = const Duration(seconds: 20));
  List<String> online(Group group) => [for (final m in group.members) if (m.status == 'online') m.id];
  Future<void> run(_Server server, Future<void> Function(Api api) body) =>
      http.runWithClient(() => body(Api('https://test.invalid', token: 'me')), () => server.client);

  test('only the changed members are asked for, and the rest of the server is always the new one', () async {
    final server = _Server(120);
    await run(server, (api) async {
      final (opened, _, first) = await api.groupWhenChanged('team', '');
      expect([opened.members.length, online(opened)], [120, isEmpty]);
      server
        ..change(3, {'status': 'online'})
        ..change(117, {'status': 'online'});
      final (second, mark, text) = await api.groupUpdate('team');
      expect(server.asked.last, {'dots': '1', 'mark': '', 'have': 'boot.1'});
      expect([online(second), mark], [['u3', 'u117'], 'boot.3']);
      expect([for (final m in second.members) m.id], [for (final m in opened.members) m.id]);
      expect(online(opened), isEmpty, reason: 'what was shown before stays as it was');
      expect(text, isNot(first));
      // The next one continues from there. Voice isn't about any member in the list.
      server
        ..inVoice = [5]
        ..change(3, {'status': 'offline'});
      final (third, _, thirdText) = await api.groupUpdate('team');
      expect(server.asked.last['have'], 'boot.3');
      expect([online(third), third.rooms.single.inVoice.single.id], [['u117'], 'u5']);
      expect({first, text, thirdText}, hasLength(3));
    });
  });

  test('fetching all of it after such changes shows whether there was anything more', () async {
    final server = _Server(120);
    await run(server, (api) async {
      await api.groupWhenChanged('team', '');
      server.change(3, {'status': 'online'});
      final (_, _, text) = await api.groupUpdate('team');
      for (var i = 0; i < 2; i++) {
        final (all, _, same) = await api.groupWhenChanged('team', '');
        expect([server.asked.last, online(all), same], [{'dots': '1', 'mark': ''}, ['u3'], text]);
      }
      // Something nobody was told about, in a member or in the rest.
      server.members[7] = {...server.members[7], 'nickname': 'Seven'};
      final (named, _, namedText) = await api.groupWhenChanged('team', '');
      expect(named.members[7].nickname, 'Seven');
      expect(namedText, isNot(text));
      server.change(3, {'status': 'offline'});
      final (_, _, before) = await api.groupUpdate('team');
      server.inVoice = [1];
      expect((await api.groupWhenChanged('team', '')).$3, isNot(before));
    });
  });

  test('whatever changes, it is the same as all of it, down to the text', () async {
    final server = _Server(110), random = Random(5);
    await run(server, (api) async {
      final other = Api('https://test.invalid', token: 'them');
      await api.groupWhenChanged('team', '');
      for (var round = 0; round < 60; round++) {
        for (var i = random.nextInt(4); i > 0; i--) {
          final who = [0, 109, 108, random.nextInt(110)][random.nextInt(4)];
          server.change(who, [
            {'status': random.nextBool() ? 'online' : 'away'},
            {'nickname': 'a "quoted" {name} \\'},
            {'roleIds': [if (random.nextBool()) 'r1']},
            {'activity': {'game': 'x' * random.nextInt(9), 'since': 1}},
          ][random.nextInt(4)]);
        }
        server.inVoice = [if (random.nextBool()) random.nextInt(110)];
        final (some, mark, text) = await api.groupUpdate('team');
        expect(server.asked.last.containsKey('have'), isTrue);
        final (all, sameMark, sameText) = await other.groupWhenChanged('team', '');
        expect((mark, text), (sameMark, sameText));
        expect([for (final m in some.members) (m.id, m.status, m.nickname, m.roleIds.join())],
            [for (final m in all.members) (m.id, m.status, m.nickname, m.roleIds.join())]);
      }
    });
  });

  test('all of it is fetched when the members are others, now and then, and for anything but the open server', () async {
    final server = _Server(120);
    await run(server, (api) async {
      Future<bool> partly([String id = 'team']) async {
        final before = server.asked.length;
        final (group, _, _) = await api.groupUpdate(id);
        expect(group.members.length, server.members.length);
        expect(server.asked.length - before, 1);
        return server.asked.last.containsKey('have');
      }

      expect(await partly(), isFalse);
      expect(await partly(), isTrue);
      // Someone joined, and the server says so by sending all of it.
      server
        ..members.add({'id': 'new', 'username': 'new#0001'})
        ..everything();
      expect(await partly(), isTrue);
      expect(await partly(), isTrue);
      // If ever the numbers don't match, all of it is fetched too.
      server.members.removeLast();
      final before = server.asked.length;
      expect((await api.groupUpdate('team')).$1.members, hasLength(120));
      expect([for (final q in server.asked.skip(before)) q.containsKey('have')], [true, false]);
      expect(await partly('other'), isFalse);
      expect(await partly(), isFalse);
      api.trimPolls();
      expect(await partly(), isFalse);
      Api.wholeEvery = Duration.zero;
      expect(await partly(), isFalse);
      Api.wholeEvery = const Duration(seconds: 20);
      expect(await partly(), isTrue);
      api.token = 'someone else';
      expect(await partly(), isFalse);
    });
  });

  test('a small server always comes whole, and so does any from a server that does not know this', () async {
    final small = _Server(12);
    await run(small, (api) async {
      await api.groupWhenChanged('team', '');
      small.change(3, {'status': 'online'});
      expect(online((await api.groupUpdate('team')).$1), ['u3']);
      expect(small.asked, [{'dots': '1', 'mark': ''}, {'dots': '1', 'mark': ''}]);
    });
    final server = _Server(120)..old = true;
    await run(server, (api) async {
      final (_, _, first) = await api.groupWhenChanged('team', '');
      expect((await api.groupUpdate('team')).$3, first);
      server.change(3, {'status': 'online'});
      final (group, _, text) = await api.groupUpdate('team');
      expect(online(group), ['u3']);
      expect(text, isNot(first));
      expect((await api.groupWhenChanged('team', '')).$3, text);
    });
  });
}
