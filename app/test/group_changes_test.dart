// A change in a big open server comes with only the members it's about, and gives the same server as fetching all of it.
import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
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

  /// The answer the app said it expects ([tagOf]) with each of those, and how many bytes it got.
  final expected = <String?>[];
  final sent = <int>[];

  /// An answer that is held back once it's made: the next one to have to do with this waits for it.
  Completer<void>? late;
  var inVoice = <int>[];
  int version = 1, whole = 1;
  int unread = 0; // (nobody is told of it: it has no version)

  /// A server from before this, which doesn't know `have`.
  bool old = false;

  void change(int member, Map<String, Object?> to) {
    members[member] = {...members[member], ...to};
    changedAt['u$member'] = ++version;
  }

  void everything() => whole = ++version;

  /// Express's tag for an answer.
  static String tagOf(String answer) {
    final bytes = utf8.encode(answer);
    return 'W/"${bytes.length.toRadixString(16)}-${base64.encode(sha1.convert(bytes).bytes).substring(0, 27)}"';
  }

  String answer(String id, {int? since}) => jsonEncode({
    'group': {
      'id': id, 'name': 'Tëam 🎮', 'inviteCode': 'code',
      'rooms': [{'id': 'r', 'name': 'Voice', 'inVoice': [for (final i in inVoice) members[i]]}],
      if (since != null) 'changedMembers': [for (final m in members) if ((changedAt[m['id']] ?? 0) > since) m],
      if (since != null) 'memberCount': members.length else 'members': members,
      'channels': [{'id': 'c', 'name': 'Chat', 'unread': unread}],
    },
    'mark': 'boot.$version',
  });

  late final client = MockClient((request) async {
    final query = request.url.queryParameters;
    asked.add(query);
    expected.add(request.headers['if-none-match']);
    final since = int.tryParse('${query['have']}'.replaceFirst('boot.', ''));
    final said = answer(request.url.pathSegments.last, since: !old && since != null && since >= whole ? since : null);
    final wait = late;
    late = null;
    await wait?.future;
    final tag = tagOf(said), same = request.headers['if-none-match'] == tag;
    final bytes = same ? <int>[] : utf8.encode(said);
    sent.add(bytes.length);
    return http.Response.bytes(bytes, same ? 304 : 200, headers: {'etag': tag, 'content-type': 'application/json; charset=utf-8'});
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

  test('all of it is fetched when the members are others, and for anything but the open server', () async {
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
      // When it's been a while, whoever shows it asks for all of it beside that: this alone doesn't.
      expect(api.wholeDue('team'), isFalse);
      Api.wholeEvery = Duration.zero;
      expect([api.wholeDue('team'), api.wholeDue('other')], [isTrue, isFalse]);
      expect(await partly(), isTrue);
      expect(await partly(), isTrue);
      Api.wholeEvery = const Duration(seconds: 20);
      api.token = 'someone else';
      expect(await partly(), isFalse);
    });
  });

  test('once changes were put into it, the server only has to say that the rest is right too', () async {
    final server = _Server(120);
    await run(server, (api) async {
      await api.groupWhenChanged('team', '');
      server.change(3, {'status': 'online', 'displayName': 'Bén 日本 👩‍👩‍👧'});
      final (_, mark, text) = await api.groupUpdate('team');
      for (var i = 0; i < 2; i++) {
        final (all, sameMark, sameText) = await api.groupWhenChanged('team', '');
        expect(server.expected.last, _Server.tagOf(server.answer('team')));
        expect([server.sent.last, online(all), sameMark, sameText], [0, ['u3'], mark, text]);
      }
      // Changes go on from there.
      server.change(3, {'status': 'offline'});
      expect(online((await api.groupUpdate('team')).$1), isEmpty);
      expect(server.asked.last['have'], mark);
      // Something nobody was told about: it's sent, and the changes go on from that.
      server.members[7] = {...server.members[7], 'nickname': 'Seven'};
      expect((await api.groupWhenChanged('team', '')).$1.members[7].nickname, 'Seven');
      expect(server.sent.last, greaterThan(5000));
      server.change(4, {'status': 'online'});
      final (after, _, _) = await api.groupUpdate('team');
      expect([online(after), after.members[7].nickname], [['u4'], 'Seven']);
      // A name learned from an older answer elsewhere gives way to the one here, as it would to an answer that was sent.
      learnNames({'username': 'person3#0001', 'displayName': 'Before'});
      expect(User('u3', 'person3#0001').name, 'Before');
      await api.groupWhenChanged('team', '');
      expect([server.sent.last, User('u3', 'person3#0001').name], [0, 'Bén 日本 👩‍👩‍👧']);

      // Nothing of it is said once the app has let go of it, or for someone or somewhere else.
      for (final forget in [api.trimPolls, () => api.token = 'someone else', () => api.baseUrl = 'https://other.invalid']) {
        await api.groupWhenChanged('team', '');
        server.change(3, {'status': 'online'});
        await api.groupUpdate('team');
        forget();
        await api.groupWhenChanged('team', '');
        expect(server.expected.last, isNull);
        await api.groupWhenChanged('other', '');
        expect(server.expected.last, isNull);
      }
    });
  });

  test('answers that come in another order than they were asked in never put anything back', () async {
    final server = _Server(120);
    await run(server, (api) async {
      Future<void> settle() => Future<void>.delayed(Duration.zero);
      await api.groupWhenChanged('team', '');
      server.change(1, {'status': 'online'});
      await api.groupUpdate('team');

      // All of it, made before a change that's shown by the time it comes.
      final first = server.late = Completer();
      final all = api.groupWhenChanged('team', '');
      await settle();
      server.change(2, {'status': 'online'});
      final (_, mark, text) = await api.groupUpdate('team');
      first.complete();
      final (late, lateMark, lateText) = await all;
      expect([online(late), lateMark, lateText], [['u1', 'u2'], mark, text]);

      // A change, asked for before all of it came with something nobody was told about: that stays.
      server.change(3, {'status': 'online'});
      final second = server.late = Completer();
      final some = api.groupUpdate('team');
      await settle();
      server.members[7] = {...server.members[7], 'nickname': 'Seven'};
      final (_, _, whole) = await api.groupWhenChanged('team', '');
      second.complete();
      final (changed, _, changedText) = await some;
      expect([online(changed), changed.members[7].nickname, changedText], [['u1', 'u2', 'u3'], 'Seven', whole]);

      // And a change that comes after a later one.
      server.change(4, {'status': 'online'});
      final third = server.late = Completer();
      final older = api.groupUpdate('team');
      await settle();
      server.change(4, {'status': 'offline'});
      server.change(5, {'status': 'online'});
      final (_, _, newest) = await api.groupUpdate('team');
      third.complete();
      final (group, _, olderText) = await older;
      expect([online(group), olderText], [['u1', 'u2', 'u3', 'u5'], newest]);
      final (last, _, lastText) = await api.groupWhenChanged('team', '');
      expect([online(last), lastText, server.sent.last], [['u1', 'u2', 'u3', 'u5'], newest, 0]);

      // What's unread for you has no mark of its own: the one that was asked for last is right.
      for (final wholeFirst in [true, false]) {
        Future<(Group, String, String)> ask({required bool whole}) =>
            whole ? api.groupWhenChanged('team', '') : api.groupUpdate('team');
        final late = server.late = Completer();
        final before = ask(whole: wholeFirst);
        await settle();
        server.unread = server.unread == 0 ? 1 : 0;
        final (now, _, nowText) = await ask(whole: !wholeFirst);
        expect(now.channels.single.unread, server.unread);
        late.complete();
        final (then, _, thenText) = await before;
        expect([then.channels.single.unread, thenText], [server.unread, nowText]);
        expect((await api.groupWhenChanged('team', '')).$3, nowText);
        expect(server.sent.last, 0);
      }
    });
  });

  test('a change is never put into an older copy than the one it was asked with', () async {
    final server = _Server(120);
    await run(server, (api) async {
      Future<void> settle() => Future<void>.delayed(Duration.zero);
      await api.groupWhenChanged('team', '');
      final first = server.late = Completer();
      final all = api.groupWhenChanged('team', '');
      await settle();
      server.change(1, {'status': 'online'});
      expect(online((await api.groupUpdate('team')).$1), ['u1']);
      server.change(2, {'status': 'online'});
      final second = server.late = Completer();
      final some = api.groupUpdate('team');
      await settle();
      // The app lets go of what it has (a phone short of memory), and then all of it comes from before the first change.
      api.trimPolls();
      first.complete();
      await all;
      second.complete();
      final (group, mark, _) = await some;
      expect([online(group), mark], [['u1', 'u2'], 'boot.3']);
      server.change(3, {'status': 'online'});
      expect(online((await api.groupUpdate('team')).$1), ['u1', 'u2', 'u3']);
      await api.groupWhenChanged('team', '');
      expect(server.sent.last, 0);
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
