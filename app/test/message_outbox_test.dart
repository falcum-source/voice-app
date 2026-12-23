import 'dart:convert';

import 'package:destinova/api.dart';
import 'package:destinova/chat.dart';
import 'package:destinova/live.dart';
import 'package:destinova/message_outbox.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Watch extends LiveWatch {
  _Watch(super.api);
  late Future<String?> Function() refresh;
  @override
  void follow(String key, Future<String?> Function() refresh) => this.refresh = refresh;
}

void main() {
  const host = 'https://test.invalid';
  const session = 'session-1';
  const tag = '12345678901234567890123456789012';
  late SharedPreferences prefs;
  final scope = MessageOutbox.scope(host, session, 'one');

  setUp(() async {
    ChatCache.clear(); // what the last test left unsent
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
  });

  for (final outcome in ['connection restored', 'sign out', 'older server', 'refused']) {
    final description = 'early send retries with the original id after a lost response · $outcome';
    Future<void> check(Future<void> Function(Duration) advance) async {
      final requests = <String>[];
      final client = MockClient((req) async {
        if (req.method == 'GET') {
          return http.Response(jsonEncode({
            'channel': {'kind': 'server', 'name': 'room'},
            'messages': [],
            'mark': 'first',
            'retrySafe': outcome != 'older server',
          }), 200);
        }
        requests.add(req.body);
        if (outcome == 'refused') return http.Response('{"error":"Not allowed"}', 403);
        if (requests.length < 3) throw http.ClientException('disconnected');
        return http.Response(jsonEncode({
          'message': {
            'id': 'saved', 'userId': 'u', 'username': 'me', 'mine': true,
            'text': 'one message', 'at': 1, 'seq': 1, 'sendTag': jsonDecode(req.body)['sendTag'],
          },
        }), 200);
      });
      await http.runWithClient(() async {
        final api = Api(host, token: session, prefs: prefs);
        final watch = _Watch(api);
        final chat = ChannelChat(api, 'one', channelName: 'room', myId: 'u', myName: 'me', live: watch);
        addTearDown(chat.dispose);
        await watch.refresh();
        await chat.send('one message');
        expect(requests, hasLength(1));
        if (outcome == 'sign out') api.token = null;
        await advance(const Duration(seconds: 2));
        await advance(const Duration(seconds: 6));
        expect(chat.messages, hasLength(1));
        if (outcome == 'connection restored') {
          expect(requests, hasLength(3));
          expect(requests.toSet(), hasLength(1));
          expect(chat.messages.single.id, 'saved');
          expect(chat.messages.single.failed, isFalse);
        } else {
          expect(requests, hasLength(1));
        }
      }, () => client);
    }

    // WebCrypto promises need the browser event loop outside the widget test clock.
    if (kIsWeb) {
      test(description, () => check((duration) => Future<void>.delayed(duration)));
    } else {
      testWidgets(description, (tester) => check(tester.pump));
    }
  }

  test(
    'lost response replays once after restart with identical request and tag',
    () async {
      final requests = <String>[];
      var supports = true;
      final client = MockClient((req) async {
        if (req.method == 'GET') {
          return http.Response(
            jsonEncode({
              'channel': {'kind': 'server', 'name': 'room'},
              'messages': [],
              'retrySafe': supports,
            }),
            200,
          );
        }
        requests.add(req.body);
        if (requests.length == 1) throw http.ClientException('disconnected');
        return http.Response(
          jsonEncode({
            'message': {
              'id': 'saved',
              'username': 'me',
              'userId': 'u',
              'mine': true,
              'at': 1,
              'text': 'secret',
              'seq': 1,
              'sendTag': tag,
            },
          }),
          200,
        );
      });
      await http.runWithClient(() async {
        final first = Api(host, token: session, prefs: prefs);
        await first.messages('one');
        await expectLater(
          first.sendMessage(
            'one',
            'secret',
            sendTag: tag,
            replyTo: 'answer',
            replyPing: false,
          ),
          throwsA(isA<ApiException>()),
        );
        expect(prefs.getKeys(), hasLength(1));
        expect(
          prefs.getString(prefs.getKeys().single),
          isNot(contains('secret')),
        );
        final second = Api(host, token: session, prefs: prefs);
        final received = <ChatMessage>[];
        Future<void> resume() => second.resumeSends(
          'one',
          () => true,
          received.add,
          (_, error) => fail(error.message),
        );
        supports = false;
        await second.messages('one');
        await resume();
        expect(requests, hasLength(1));
        supports = true;
        await second.messages('one');
        await Future.wait([resume(), resume()]);
        await resume();
        expect(received.single.id, 'saved');
        expect(requests, [requests.first, requests.first]);
        expect(prefs.getKeys(), isEmpty);
      }, () => client);
    },
  );

  test(
    'outbox isolates sessions, stops on transport failure and clears at logout',
    () async {
      final queue = MessageOutbox(prefs);
      final payload = {'sendTag': tag, 'cipher': 'abc', 'enc': 2};
      await queue.save(scope, session, payload);
      var calls = 0;
      Future<bool> retry(Map<String, dynamic> body) async {
        expect(body, payload);
        calls++;
        return false;
      }

      await queue.resume(
        MessageOutbox.scope(host, 'other', 'one'),
        'other',
        () => true,
        retry,
      );
      await queue.resume(
        MessageOutbox.scope(host, session, 'two'),
        session,
        () => true,
        retry,
      );
      await queue.resume(scope, session, () => false, retry);
      expect(calls, 0);
      await queue.resume(scope, session, () => true, retry);
      expect(calls, 1);
      expect(prefs.getKeys(), hasLength(1));
      MessageOutbox.clear(prefs);
      await queue.resume(scope, session, () => true, retry);
      expect(calls, 1);
      expect(prefs.getKeys(), isEmpty);
    },
  );

  test('corrupt records are never sent', () async {
    final queue = MessageOutbox(prefs);
    await queue.save(scope, session, {'sendTag': tag, 'text': 'body'});
    await prefs.setString(prefs.getKeys().single, 'tampered');
    await queue.resume(
      scope,
      session,
      () => true,
      (_) async => fail('unexpected replay'),
    );
    expect(prefs.getKeys(), isEmpty);
  });
}
