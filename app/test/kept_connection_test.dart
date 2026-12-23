import 'dart:async';
import 'dart:typed_data';

import 'package:destinova/api.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  const base = 'https://kept.invalid';
  http.Response wholeProbe() => http.Response.bytes(Uint8List(48 * 1024), 200,
      headers: {'content-type': 'application/octet-stream'});
  tearDown(() => Api.wholeNetworkForTest(base, whole: false));

  test('changing networks retires pooled reads and retests transfers only once on the new network', () async {
    final api = Api(base, token: 't');
    addTearDown(api.networkChanged);
    final readers = <int>[];
    var probes = 0, made = 0;
    http.Client make() {
      final mine = ++made;
      return MockClient((req) async {
        if (req.url.path == '/api/probe') {
          if (req.headers.containsKey('range')) return http.Response('piece', 206);
          if (++probes == 1) return wholeProbe();
          return http.Response('<html>Wi-Fi sign-in</html>', 200);
        }
        if (req.url.path.endsWith('/stream')) return http.Response('{"url":"/play"}', 200);
        readers.add(mine);
        return http.Response('{"groups":[]}', 200);
      });
    }

    await http.runWithClient(() async {
      expect(await api.videoLink('sample'), '$base/play');
      await api.groups();
      await api.groups();
      expect(readers.toSet(), hasLength(1));
      api.networkChanged();
      expect(await Future.wait([api.videoLink('sample'), api.videoLink('sample')]), [null, null]);
      expect(probes, 2);
      await api.groups();
      await api.groups();
      expect(readers.toSet(), hasLength(3));
    }, make);
  });

  test('a late successful probe cannot enable connection reuse on the new Wi-Fi', () async {
    final api = Api(base, token: 't');
    addTearDown(api.networkChanged);
    final probe = Completer<http.Response>();
    var made = 0;
    await http.runWithClient(() async {
      final old = api.videoLink('sample');
      api.networkChanged();
      probe.complete(wholeProbe());
      await old;
      final before = made;
      await api.groups();
      await api.groups();
      expect(made - before, 2);
    }, () {
      made++;
      return MockClient((req) async {
        if (req.url.path == '/api/probe') return probe.future;
        if (req.url.path.endsWith('/stream')) return http.Response('{"url":"/play"}', 200);
        return http.Response('{"groups":[]}', 200);
      });
    });
  });

  test('reads share one connection once the network is known to be whole; writes keep their own', () async {
    var made = 0;
    final seen = <String>[];
    http.Client make() {
      final mine = ++made;
      return MockClient((req) async {
        seen.add('${req.method} $mine');
        return http.Response('{"groups":[]}', 200);
      });
    }

    await http.runWithClient(() async {
      final api = Api(base, token: 't');
      await api.groups();
      await api.groups();
      expect(made, 2, reason: 'not tested yet: a connection each, as before');
      Api.wholeNetworkForTest(base);
      await api.groups();
      await api.groups();
      await api.groups();
      expect(made, 3, reason: 'three reads, one connection');
      await api.setStatus('online');
      expect(made, 4);
      expect(seen.last, 'PUT 4');
    }, make);
  });

  test('a read that fails on a kept connection is asked again over a new one', () async {
    var made = 0;
    var calls = 0;
    http.Client make() {
      final mine = ++made;
      return MockClient((req) async {
        calls++;
        if (mine == 1 && calls == 2) throw http.ClientException('Connection closed before full header was received');
        return http.Response('{"groups":[]}', 200);
      });
    }

    await http.runWithClient(() async {
      Api.wholeNetworkForTest(base);
      final api = Api(base, token: 't');
      await api.groups();
      await api.groups(); // fails on the kept one, answered by a new one
      expect(made, 2);
      expect(calls, 3);
      await api.groups(); // and the failed one is not used again
      expect(made, 3);
    }, make);
  });

  test('sending, typing and marking read go over it too, and only what can be sent twice ever is', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final seen = <String>[], bodies = <String>[];
    var made = 0, retrySafe = true;
    String? gone; // what the kept connection turns out to be gone for
    http.Client make() {
      final mine = ++made;
      var uses = 0;
      return MockClient((req) async {
        final what = '${req.method} ${req.url.pathSegments.last}';
        seen.add('$what $mine');
        if (++uses > 1 && what == gone) throw http.ClientException('Connection closed before full header was received');
        if (req.method == 'POST') bodies.add(req.body);
        return http.Response(what == 'POST messages'
            ? '{"message":{"id":"m","seq":2,"userId":"me","username":"me#0001","text":"hi","at":1}}'
            : '{"channel":{"id":"c","kind":"server","groupId":"g","name":"room"},"messages":[],"more":false,"mark":"a.1",'
                '"typing":[],"reads":[],"members":2,"retrySafe":$retrySafe}', 200, headers: {'content-type': 'application/json'});
      });
    }

    await http.runWithClient(() async {
      final api = Api(base, token: 't', prefs: prefs);
      Api.wholeNetworkForTest(base);
      final tag = 'a' * 32;
      await api.messages('c');
      await api.setTyping('c', true);
      await api.sendMessage('c', 'hi', sendTag: tag);
      await api.markRead('c', 2);
      expect(seen, ['GET messages 1', 'POST typing 1', 'POST messages 1', 'POST read 1']);
      await api.sendMessage('c', 'hi'); // without a tag the server can't tell a second one
      expect(seen.last, 'POST messages 2');

      // Gone when it was needed: again over a new one, the same message with the same tag.
      seen.clear();
      gone = 'POST messages';
      await api.sendMessage('c', 'hello', sendTag: tag);
      expect(seen, ['POST messages 1', 'POST messages 3']);
      expect(bodies.last, allOf(contains(tag), contains('hello')));
      gone = 'POST read';
      seen.clear();
      await api.setTyping('c', true);
      await api.markRead('c', 2);
      expect(seen, ['POST typing 4', 'POST read 4', 'POST read 5']);
      // An old "typing" could come after a newer "stopped typing".
      gone = 'POST typing';
      seen.clear();
      await api.messages('c');
      await expectLater(api.setTyping('c', true), throwsA(isA<ApiException>()));
      expect(seen, ['GET messages 6', 'POST typing 6']);

      // A server that doesn't look at the tag.
      retrySafe = false;
      gone = null;
      seen.clear();
      await api.messages('c');
      await api.sendMessage('c', 'hi', sendTag: tag);
      expect(seen, ['GET messages 7', 'POST messages 8']);
    }, make);
  });

  test('with no connection at all, a read fails once as before', () async {
    var calls = 0;
    await http.runWithClient(() async {
      Api.wholeNetworkForTest(base);
      final api = Api(base, token: 't');
      await expectLater(api.groups(), throwsA(isA<ApiException>()));
      expect(calls, 1);
    }, () => MockClient((req) async {
      calls++;
      throw http.ClientException('no network');
    }));
  });
}
