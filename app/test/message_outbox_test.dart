import 'dart:convert';

import 'package:destinova/api.dart';
import 'package:destinova/message_outbox.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  const host = 'https://test.invalid';
  const session = 'session-1';
  const tag = '12345678901234567890123456789012';
  late SharedPreferences prefs;
  final scope = MessageOutbox.scope(host, session, 'one');

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
  });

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
