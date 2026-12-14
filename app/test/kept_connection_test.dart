import 'package:destinova/api.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  const base = 'https://kept.invalid';
  tearDown(() => Api.wholeNetworkForTest(base, whole: false));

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
