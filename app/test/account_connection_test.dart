import 'dart:async';
import 'dart:convert';

import 'package:destinova/api.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  const base = 'https://voice.example.test';
  const user = '{"id":"one","username":"player"}';
  const session = '{"token":"session","user":$user}';
  http.Response healthy() => http.Response('{"ok":true,"guests":false}', 200);
  http.Client offline() => MockClient((_) async => throw http.ClientException('Failed host lookup: private.example'));

  test(
    'a failed startup check selects a working HTTPS client before autofill submits, including verification and login',
    () async {
      final requests = <String>[];
      final health = Completer<http.Response>();
      final api = Api(
        base,
        alternateClient: () => MockClient((req) async {
          requests.add('${req.method} ${req.url.path}');
          expect(req.url.origin, base);
          switch (req.url.path) {
            case '/api/health':
              expect(req.headers.containsKey('authorization'), isFalse);
              expect(req.body, isEmpty);
              expect(req.followRedirects, isFalse);
              return health.future;
            case '/api/signup':
              expect(jsonDecode(req.body)['acceptedTerms'], true);
              return http.Response('{"verify":true}', 200);
            case '/api/signup/verify':
              expect(jsonDecode(req.body)['code'], '123456');
              return http.Response(session, 200);
            case '/api/login':
              expect(jsonDecode(req.body)['password'], 'password1234');
              return http.Response(session, 200);
            case '/api/me':
              expect(req.headers['authorization'], 'Bearer session');
              return http.Response('{"user":$user}', 200);
            default:
              throw StateError(req.url.path);
          }
        }),
      );
      await http.runWithClient(() async {
        final guests = api.guestsAllowed();
        final registering = api.signUp('me@example.com', 'player', 'password1234');
        health.complete(healthy());
        expect(await guests, isFalse);
        expect(await registering, isNull);
        expect((await api.verifySignUp('me@example.com', '123456')).$2.id, 'one');
        api.token = (await api.signIn('player', 'password1234')).$1;
        expect((await api.meAndAdmin()).$1.id, 'one');
        expect(requests, [
          'GET /api/health',
          'POST /api/signup',
          'POST /api/signup/verify',
          'POST /api/login',
          'GET /api/me',
        ]);
      }, offline);
    },
  );

  test('a saved session recovers only after an anonymous health check', () async {
    final paths = <String>[];
    final api = Api(
      base,
      token: 'saved',
      alternateClient: () => MockClient((req) async {
        paths.add(req.url.path);
        if (req.url.path == '/api/health') {
          expect(req.headers.containsKey('authorization'), isFalse);
          return healthy();
        }
        expect(req.headers['authorization'], 'Bearer saved');
        return http.Response('{"user":$user}', 200);
      }),
    );
    await http.runWithClient(() async {
      expect((await api.meAndAdmin()).$1.id, 'one');
      expect(paths, ['/api/health', '/api/me']);
    }, offline);
  });

  test('losing a reply never repeats a POST, even if the other client works', () async {
    final paths = <String>[];
    final api = Api(
      base,
      alternateClient: () => MockClient((req) async {
        paths.add(req.url.path);
        return healthy();
      }),
    );
    await http.runWithClient(
      () async {
        await expectLater(
          api.signUp('me@example.com', 'player', 'password1234'),
          throwsA(isA<ApiException>().having((e) => e.issue, 'reason', ConnectionIssue.switched)),
        );
        expect(paths, ['/api/signup', '/api/health']);
      },
      () => MockClient((req) async {
        paths.add(req.url.path);
        throw TimeoutException('lost reply');
      }),
    );
  });

  test('after a lost login response, only a deliberate second attempt sends credentials again', () async {
    var posts = 0;
    final api = Api(
      base,
      alternateClient: () => MockClient((req) async {
        if (req.method == 'GET') return healthy();
        posts++;
        return http.Response(session, 200);
      }),
    );
    await http.runWithClient(
      () async {
        expect(await api.guestsAllowed(), false);
        await expectLater(
          api.signIn('player', 'password1234'),
          throwsA(isA<ApiException>().having((e) => e.issue, 'reason', ConnectionIssue.switched)),
        );
        expect(posts, 1);
        expect((await api.signIn('player', 'password1234')).$2.id, 'one');
        expect(posts, 2);
      },
      () => MockClient((req) async {
        if (req.method == 'GET') return healthy();
        posts++;
        throw http.ClientException('Connection reset');
      }),
    );
  });

  test('TLS and timeout errors stay distinct if neither client can connect', () async {
    for (final (error, issue) in [
      (http.ClientException('HandshakeException: CERTIFICATE_VERIFY_FAILED'), ConnectionIssue.tls),
      (TimeoutException('deadline'), ConnectionIssue.timeout),
    ]) {
      final api = Api(base, alternateClient: offline);
      await http.runWithClient(() async {
        await expectLater(
          api.signIn('player', 'password1234'),
          throwsA(isA<ApiException>().having((e) => e.issue, 'reason', issue)),
        );
      }, () => MockClient((_) async => throw error));
    }
  });

  test('a change of network during the probe discards the result', () async {
    final started = Completer<void>();
    final reply = Completer<http.Response>();
    final api = Api(
      base,
      alternateClient: () => MockClient((req) async {
        started.complete();
        return reply.future;
      }),
    );
    await http.runWithClient(() async {
      final checked = expectLater(api.guestsAllowed(), throwsA(isA<ApiException>()));
      await started.future;
      api.networkChanged();
      reply.complete(healthy());
      await checked;
      await expectLater(api.ping(), throwsA(isA<ApiException>()));
    }, offline);
  });

  test('normal responses including wrong credentials, rate limits and mail errors never switch clients', () async {
    var alternate = 0;
    final api = Api(
      base,
      alternateClient: () {
        alternate++;
        return offline();
      },
    );
    var status = 200;
    await http.runWithClient(() async {
      expect(await api.guestsAllowed(), false);
      for (status in [401, 403, 429, 502]) {
        await expectLater(
          api.signIn('player', 'password1234'),
          throwsA(isA<ApiException>().having((e) => e.status, 'status', status)),
        );
      }
      expect(alternate, 0);
    }, () => MockClient((_) async => status == 200 ? healthy() : http.Response('{"error":"refused"}', status)));
  });

  test('a filter, redirect, missing service or bad response cannot select an unverified client', () async {
    for (final response in [
      http.Response('<html>Welcome</html>', 200),
      http.Response('{"ok":true}', 200),
      http.Response('{"ok":true,"guests":false}', 302),
      null,
    ]) {
      final api = Api(
        base,
        alternateClient: () {
          if (response == null) throw StateError('unavailable');
          return MockClient((_) async => response);
        },
      );
      await http.runWithClient(() async {
        await expectLater(
          api.guestsAllowed(),
          throwsA(
            isA<ApiException>()
                .having((e) => e.issue, 'reason', ConnectionIssue.dns)
                .having((e) => e.message, 'privacy', isNot(contains('private.example'))),
          ),
        );
      }, offline);
    }
  });

  test('a switch of server cancels a queued sign-in before sending credentials', () async {
    final started = Completer<void>();
    final reply = Completer<http.Response>();
    final paths = <String>[];
    final api = Api(
      base,
      alternateClient: () => MockClient((req) async {
        paths.add(req.url.path);
        started.complete();
        return reply.future;
      }),
    );
    await http.runWithClient(() async {
      final checked = expectLater(api.guestsAllowed(), throwsA(isA<ApiException>()));
      await started.future;
      final queued = expectLater(api.signIn('me', 'password1234'), throwsA(isA<ApiException>()));
      api.baseUrl = 'https://second.example.test';
      reply.complete(healthy());
      await Future.wait([checked, queued]);
      expect(paths, ['/api/health']);
    }, offline);
  });
}
