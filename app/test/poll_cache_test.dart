import 'dart:async';
import 'dart:convert';

import 'package:destinova/api.dart';
import 'package:destinova/e2ee.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Its conversations open with [_Keys.key], once it has one.
class _Locked extends Api {
  _Locked(SharedPreferences prefs) : keys = _Keys(prefs), super('https://test.invalid', token: 'first', prefs: prefs);
  final _Keys keys;
  @override
  E2ee get e2ee => keys;
}

class _Keys extends E2ee {
  _Keys(super.prefs);
  String? key;
  @override
  Future<String?> decryptText(String chatId, int epoch, String text) async => key == null ? null : '$key $text';
}

void main() {
  const person = {'id': 'u', 'username': 'person#4821', 'displayName': 'One', 'nameFont': 'serif'};
  http.Response ok(Object json, [String tag = '"one"']) =>
      http.Response(jsonEncode(json), 200, headers: {'etag': tag, 'content-type': 'application/json'});
  http.Response unchanged() => http.Response('', 304);
  http.Response group(String id, {int read = 2}) => ok({
    'group': {
      'id': id,
      'name': 'Friends',
      'inviteCode': 'code',
      'members': [person],
      'rooms': [
        {
          'id': 'r',
          'name': 'Voice',
          'inVoice': [person],
        },
      ],
      'channels': [
        {'id': 'c', 'name': 'Chat', 'unread': read},
      ],
    },
    'mark': '$id.$read',
  }, '"$id.$read"');

  http.Response chat(String id, {String text = 'hello', String kind = 'server', String tag = '"one"'}) => ok({
    'channel': {'id': id, 'kind': kind, 'name': 'room', 'groupId': 'g'},
    'retrySafe': true, 'mark': 'm.1', 'typing': [], 'members': 2, 'reads': [],
    'messages': [{'id': 'one', 'seq': 1, 'userId': 'u', 'username': 'person#4821', 'text': text, 'at': 1,
      if (kind != 'server') ...{'cipher': 'words', 'enc': 1}}],
  }, tag);

  test('only an authenticated 304 can reuse the matching sidebar', () async {
    final api = Api('https://test.invalid', token: 'first');
    final validators = <String?>[];
    final client = MockClient((req) async {
      validators.add(req.headers['if-none-match']);
      if (validators.length == 2) return http.Response('', 304);
      if (validators.length == 3) return http.Response('{}', 403);
      return http.Response('{"groups":[{"id":"g","name":"room"}]}', 200, headers: {'etag': '"v1"'});
    });
    await http.runWithClient(() async {
      final original = await api.groups();
      final unchanged = await api.groups();
      expect(unchanged.$2, original.$2);
      expect(unchanged.$1.single.name, 'room');
      await expectLater(api.groups(), throwsA(isA<ApiException>()));
      api.token = 'second';
      await api.groups();
      api.baseUrl = 'https://other.invalid';
      await api.groups();
    }, () => client);
    expect(validators, [null, '"v1"', '"v1"', null, null]);
  });

  test('COM revalidates idle polls per server, group and session and never reuses live state', () async {
    final api = Api('https://test.invalid', token: 'first');
    final validators = <String?>[];
    final client = MockClient((req) async {
      validators.add(req.headers['if-none-match']);
      if (req.method == 'POST') {
        expect(jsonDecode(req.body), {'action': 'pulse'});
        return ok({'queued': 5});
      }
      return switch (validators.length) {
        2 => unchanged(),
        3 => ok({'queued': 1}),
        4 => ok({
          'roomNotice': {'id': 'private', 'size': 2},
        }),
        5 => ok({
          'invites': [person],
        }),
        6 => ok({
          'result': {'outcome': 'win', 'size': 5},
        }),
        8 => http.Response('{}', 403),
        _ => ok({'liveMatches': 2}),
      };
    });
    await http.runWithClient(() async {
      final initial = await api.matchmaking('one');
      expect(await api.matchmaking('one'), same(initial));
      expect((await api.matchmaking('one')).queued, 1);
      expect((await api.matchmaking('one')).roomNotice?.id, 'private');
      expect((await api.matchmaking('one')).invites.single.id, 'u');
      expect((await api.matchmaking('one')).result?.outcome, 'win');
      expect((await api.matchmaking('one')).liveMatches, 2);
      await expectLater(api.matchmaking('one'), throwsA(isA<ApiException>()));
      await api.matchmaking('two');
      api.token = 'second';
      await api.matchmaking('two');
      api.baseUrl = 'https://other.invalid';
      await api.matchmaking('two');
      expect((await api.matchmaking('two', {'action': 'pulse'})).queued, 5);
    }, () => client);
    expect(validators, [null, '"one"', '"one"', null, null, null, null, '"one"', null, null, null, null]);
  });

  test('a validated server reuses members but restores local moves and read markers', () async {
    final api = Api('https://test.invalid', token: 'first');
    final validators = <String?>[];
    final client = MockClient((req) async {
      validators.add(req.headers['if-none-match']);
      return switch (validators.length) {
        1 || 3 => group('a'),
        4 => group('a', read: 4),
        5 => group('b'),
        6 => group('b', read: 3),
        7 => http.Response('{}', 404),
        _ => unchanged(),
      };
    });
    await http.runWithClient(() async {
      final (first, mark, raw) = await api.groupWhenChanged('a', '');
      first.rooms.single.inVoice.clear();
      first.channels[0] = first.channels.single.read();
      for (var i = 0; i < 2; i++) {
        final (next, nextMark, nextRaw) = await api.groupWhenChanged('a', '');
        expect(next.members.single, same(first.members.single));
        expect(next.rooms.single.inVoice.single.id, 'u');
        expect(next.channels.single.unread, 2);
        expect((nextMark, nextRaw), (mark, raw));
      }
      final (changed, nextMark, nextRaw) = await api.groupWhenChanged('a', '');
      expect(changed.channels.single.unread, 4);
      expect(nextMark, isNot(mark));
      expect(nextRaw, isNot(raw));
      expect((await api.groupWhenChanged('b', '')).$1.id, 'b');
      expect((await api.groupWhenChanged('b', 'b.2')).$2, 'b.3');
      await expectLater(
        api.groupWhenChanged('b', ''),
        throwsA(isA<ApiException>().having((e) => e.status, 'status', 404)),
      );
      api.trimPolls();
      await expectLater(api.groupWhenChanged('b', ''), throwsA(isA<ApiException>()));
    }, () => client);
    expect(validators, [null, '"a.2"', '"a.2"', '"a.2"', null, null, '"b.2"', null]);
  });

  test('the text of a server is the same exactly when nothing but its mark changed', () async {
    final api = Api('https://test.invalid', token: 'first');
    Map<String, dynamic> server({String name = 'Tëam 🎮 ","mark":"x"}', int unread = 2}) => {
      'id': 'a', 'name': name, 'ownerId': 'u', 'isOwner': false, 'inviteCode': 'code', 'rooms': [],
      'members': [{'id': 'u', 'username': 'me', 'status': 'online'}],
      'channels': [{'id': 'c', 'name': 'general', 'unread': unread}],
    };
    final answers = [
      {'group': server(), 'mark': 'a.1'},
      {'group': server(), 'mark': 'a.2'},
      {'group': server(unread: 3), 'mark': 'a.3'},
      {'group': server(name: 'Other'), 'mark': 'a.4'},
      // Put together in another way, and from a server that says more or no mark.
      {'mark': 'a.5', 'group': server()},
      {'group': server(), 'mark': 'a.6', 'more': 1},
      {'group': server()},
    ].map(jsonEncode).toList();
    final texts = <String>[];
    await http.runWithClient(() async {
      while (answers.isNotEmpty) {
        final (group, _, text) = await api.groupWhenChanged('a', '');
        expect(jsonDecode(text), containsPair('name', group.name));
        texts.add(text);
      }
    }, () => MockClient((req) async => http.Response.bytes(utf8.encode(answers.removeAt(0)), 200,
        headers: {'content-type': 'application/json; charset=utf-8'})));
    expect(texts[1], texts[0]);
    expect({texts[0], texts[2], texts[3]}, hasLength(3));
    expect(texts.sublist(4), everyElement(texts[0]));
  });

  test('a late 304 uses its own snapshot without replacing a newer response', () async {
    final api = Api('https://test.invalid', token: 'first');
    final waiting = Completer<void>(), release = Completer<void>();
    var sent = 0;
    final client = MockClient((req) async {
      switch (++sent) {
        case 1:
          return group('a');
        case 2:
          waiting.complete();
          await release.future;
          return unchanged();
        case 3:
          return group('a', read: 5);
        default:
          expect(req.headers['if-none-match'], '"a.5"');
          return unchanged();
      }
    });
    await http.runWithClient(() async {
      await api.groupWhenChanged('a', '');
      final slow = api.groupWhenChanged('a', '');
      await waiting.future;
      expect((await api.groupWhenChanged('a', '')).$2, 'a.5');
      release.complete();
      expect((await slow).$2, 'a.2');
      expect((await api.groupWhenChanged('a', '')).$2, 'a.5');
    }, () => client);
  });

  test('a trim also retires a first poll that has not finished yet', () async {
    final api = Api('https://test.invalid', token: 'first');
    final waiting = Completer<void>(), release = Completer<void>();
    var sent = 0;
    final client = MockClient((req) async {
      expect(req.headers['if-none-match'], isNull);
      if (++sent == 1) {
        waiting.complete();
        await release.future;
      }
      return group('a');
    });
    await http.runWithClient(() async {
      final slow = api.groupWhenChanged('a', '');
      await waiting.future;
      api.trimPolls();
      release.complete();
      await slow;
      await api.groupWhenChanged('a', '');
    }, () => client);
  });

  test('friend polls restore names and fonts after another response, and isolate the inbox', () async {
    final api = Api('https://test.invalid', token: 'user');
    final validators = <String?>[];
    final client = MockClient((req) async {
      validators.add(req.headers['if-none-match']);
      if (validators.last != null) return unchanged();
      if (req.url.path == '/api/friends') {
        return ok({
          'friends': [person],
        }, '"friends"');
      }
      return ok({'dms': []}, '"dms"');
    });
    await http.runWithClient(() async {
      final first = (await api.friends()).$1;
      final initial = await api.dms();
      expect((await api.friends()).$1.friends.single, same(first.friends.single));
      expect((await api.dms()).$1, same(initial.$1));
      learnNames({'username': 'person#4821', 'displayName': 'Another'});
      expect((await api.dms()).$1, same(initial.$1));
      await api.friends();
      expect(shownName('person#4821'), 'One');
      expect(nameFontOf('person#4821'), 'serif');
      api.token = 'second';
      await api.dms();
      api.baseUrl = 'https://other.invalid';
      await api.dms();
    }, () => client);
    expect(validators, [null, null, '"friends"', '"dms"', '"dms"', '"friends"', null, null]);
  });

  test('an unreadable message request can be opened again when its key arrives', () async {
    final api = Api('https://test.invalid', token: 'first');
    final body = {
      'dms': [],
      'requests': [
        {
          'id': 'd',
          'ownerId': 'me',
          'title': 'DM',
          'members': [person],
          'channelId': 'c',
          'last': {'text': unreadableText},
        },
      ],
    };
    await http.runWithClient(
      () async {
        final first = await api.dms();
        expect((await api.dms()).$2.single, isNot(same(first.$2.single)));
      },
      () => MockClient((req) async {
        expect(req.headers['if-none-match'], isNull);
        return ok(body);
      }),
    );
  });

  test('an idle chat only comes again when something in it changed', () async {
    final api = Api('https://test.invalid', token: 'first');
    final asked = <(String, String?)>[];
    var answer = chat('c');
    final client = MockClient((req) async {
      asked.add(('${req.url.pathSegments[2]}?${req.url.query}', req.headers['if-none-match']));
      return answer;
    });
    await http.runWithClient(() async {
      final first = await api.messages('c');
      answer = unchanged();
      for (var i = 0; i < 2; i++) {
        final again = await api.messages('c');
        expect((again.mark, again.messages.single.text, again.messages.single.username), ('m.1', 'hello', 'person#4821'));
        // Reactions and the like are written into these: they're never the ones of the last page.
        expect(again.messages.single, isNot(same(first.messages.single)));
      }
      answer = chat('c', text: 'edited', tag: '"two"');
      expect((await api.messages('c')).messages.single.text, 'edited');
      // Older messages, a wait, changes, another chat and another account ask as before.
      await api.messages('c', before: 1);
      await api.messages('c', mark: 'm.1');
      await api.channelChanges('c', 'm.1', reads: [], members: 2);
      answer = chat('d');
      await api.messages('d');
      await api.messages('c');
      await api.messages('c');
      api.token = 'second';
      await api.messages('c');
      api.trimPolls();
      await api.messages('c');
    }, () => client);
    expect(asked, [
      ('c?', null), ('c?', '"one"'), ('c?', '"one"'), ('c?', '"one"'),
      ('c?before=1', null), ('c?mark=m.1', null), ('c?since=m.1', null),
      ('d?', null), ('c?', null), ('c?', '"one"'), ('c?', null), ('c?', null),
    ]);
  });

  test('an idle chat opens its messages once their key has arrived, also when nothing changed', () async {
    SharedPreferences.setMockInitialValues({});
    final api = _Locked(await SharedPreferences.getInstance());
    var answer = chat('c', kind: 'dm');
    await http.runWithClient(() async {
      expect((await api.messages('c')).messages.single.text, unreadableText);
      answer = unchanged();
      api.keys.key = 'opened';
      expect((await api.messages('c')).messages.single.text, 'opened words');
      api.keys.key = null;
      expect((await api.messages('c')).messages.single.text, unreadableText);
    }, () => MockClient((_) async => answer));
  });

  test('large responses and unauthenticated requests do not seed a validator', () async {
    final api = Api('https://test.invalid');
    var n = 0;
    await http.runWithClient(
      () async {
        await api.groups();
        await api.groups();
        api.token = 'first';
        await api.groups();
        await api.groups();
      },
      () => MockClient((req) async {
        expect(req.headers['if-none-match'], isNull);
        return ok({'groups': [], if (++n == 3) 'pad': 'x' * (512 * 1024)});
      }),
    );
  });

  test('a mismatched validator is dropped and a wildcard is never sent', () async {
    final api = Api('https://test.invalid', token: 'first');
    final validators = <String?>[];
    final client = MockClient((req) async {
      validators.add(req.headers['if-none-match']);
      if (validators.last != null) expect(req.headers['cache-control'], 'max-age=0');
      return switch (validators.length) {
        1 => ok({'groups': []}, 'W/"one"'),
        2 => http.Response('', 304, headers: {'etag': '"one"'}),
        3 => http.Response('', 304, headers: {'etag': '"two"'}),
        4 => ok({'groups': []}, '*'),
        _ => ok({'groups': []}),
      };
    });
    await http.runWithClient(() async {
      await api.groups();
      await api.groups();
      await expectLater(api.groups(), throwsA(isA<ApiException>()));
      await api.groups();
      await api.groups();
    }, () => client);
    expect(validators, [null, 'W/"one"', 'W/"one"', null, null]);
  });

  test('a large inbox keeps its opened previews only until memory is trimmed', () async {
    final api = Api('https://test.invalid', token: 'first');
    final body = {'dms': [], 'pad': 'x' * (512 * 1024)};
    final client = MockClient((req) async => req.headers['if-none-match'] == null ? ok(body) : unchanged());
    await http.runWithClient(() async {
      final opened = await api.dms();
      expect((await api.dms()).$1, same(opened.$1));
      api.trimPolls();
      expect((await api.dms()).$1, isNot(same(opened.$1)));
    }, () => client);
  });
}
