import 'dart:async';

import 'package:destinova/api.dart';
import 'package:destinova/live.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

class _Api extends Api {
  _Api() : super('https://example.com');
  final waits = <Map<String, String>>[];
  int dropped = 0;
  ApiException failure = ApiException.unreachable();
  Completer<Map<String, String?>>? answers;
  final clients = <_Client>[];
  final waitedOn = <http.Client>[];

  @override
  http.Client newClient() {
    clients.add(_Client());
    return clients.last;
  }

  @override
  Future<Map<String, String?>> live(Map<String, String> marks, http.Client client) {
    waits.add(marks);
    waitedOn.add(client);
    if (waits.length <= dropped) return Future.error(failure);
    return (answers ?? Completer()).future;
  }
}

class _Client extends http.BaseClient {
  bool closed = false;
  @override
  void close() => closed = true;
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) => throw UnimplementedError();
}

void main() {
  test('when a proxy drops long polls, ordinary requests keep chat and calls moving', () {
    fakeAsync((clock) {
      final api = _Api()..dropped = 2;
      final live = LiveWatch(api);
      var calls = 0, pages = 0;
      live.follow('calls', () async => 'c${++calls}');
      live.follow('channel:a', () async => 'p${++pages}');
      clock.flushMicrotasks();
      expect(api.waits.single, {'calls': 'c1', 'channel:a': 'p1'});
      clock.elapse(const Duration(seconds: 2));
      expect(api.waits.last, {'calls': 'c2', 'channel:a': 'p2'});
      clock.elapse(const Duration(seconds: 4));
      expect(api.waits.last, {'calls': 'c3', 'channel:a': 'p3'});
      live.stop();
      expect(clock.nonPeriodicTimerCount, 0);
    });
  });

  test('a dropped wait does not wake background chats or revive a closed one', () {
    fakeAsync((clock) {
      final api = _Api()..dropped = 2;
      final live = LiveWatch(api);
      var calls = 0, pages = 0;
      LiveWatch.away = () => true;
      addTearDown(() => LiveWatch.away = () => false);
      live.follow('calls', () async => 'c${++calls}');
      live.follow('channel:a', () async => 'p${++pages}');
      clock.flushMicrotasks();
      clock.elapse(const Duration(seconds: 2));
      expect(api.waits.last, {'calls': 'c2', 'channel:a': 'p1'});
      live.unfollow('channel:a');
      clock.elapse(const Duration(seconds: 10));
      expect(pages, 1);
      expect(api.waits.last, {'calls': 'c2'});
      live.stop();
    });
  });

  test('a refresh knows whether the server just told of a change', () {
    fakeAsync((clock) {
      final api = _Api()..answers = Completer();
      final live = LiveWatch(api);
      final told = <String>[];
      for (final key in ['calls', 'group:a']) {
        live.follow(key, () async {
          told.add('$key ${live.announced}');
          return 'm${told.length}';
        });
      }
      void answer(Map<String, String> changed) {
        final wait = api.answers!;
        api.answers = Completer();
        wait.complete({...api.waits.last, ...changed});
        clock.flushMicrotasks();
      }

      clock.flushMicrotasks();
      expect(told, ['calls false', 'group:a false']);
      answer({'group:a': 'new'});
      expect(told.skip(2), ['group:a true']);
      answer({}); // nothing changed: everything is looked at again
      expect(told.skip(3), ['calls false', 'group:a false']);
      answer({'group:a': 'new'});
      live.reconnect();
      clock.flushMicrotasks();
      expect(told.skip(5), ['group:a true', 'calls false', 'group:a false']);
      expect(live.announced, isFalse);
      live.stop();
    });
  });

  group('the connection of a wait', () {
    tearDown(() => Api.wholeNetworkForTest('https://example.com', whole: false));

    /// Ends the wait that's out: everything is looked at again, and the next one starts.
    void answer(FakeAsync clock, _Api api) {
      final wait = api.answers!;
      api.answers = Completer();
      wait.complete({...api.waits.last});
      clock.flushMicrotasks();
    }

    test('is kept for the next one, on a network where connections can be', () {
      fakeAsync((clock) {
        final api = _Api()..answers = Completer();
        final live = LiveWatch(api)..follow('calls', () async => 'c');
        clock.flushMicrotasks();
        answer(clock, api);
        expect(api.waitedOn, api.clients, reason: 'not known yet: one each, closed after');
        expect([for (final c in api.clients) c.closed], [true, false]);
        Api.wholeNetworkForTest('https://example.com');
        answer(clock, api);
        answer(clock, api);
        expect(api.waitedOn, hasLength(4));
        expect([for (final c in api.clients) c.closed], [true, false]);
        // Another channel, the network and signing out each need the one that's waiting to end.
        live.follow('channel:a', () async => 'p');
        clock.flushMicrotasks();
        expect([for (final c in api.clients) c.closed], [true, true, false]);
        answer(clock, api);
        expect(api.waitedOn.last, api.clients[2]);
        api.networkChanged();
        answer(clock, api);
        expect([for (final c in api.clients) c.closed], [true, true, true, false]);
        live.stop();
        clock.flushMicrotasks();
        expect(api.clients.every((c) => c.closed), isTrue);
        expect(api.waitedOn, hasLength(7));
      });
    });

    test('is replaced at once when it turns out to be gone, and that is no failure', () {
      fakeAsync((clock) {
        Api.wholeNetworkForTest('https://example.com');
        final api = _Api()..answers = Completer();
        var pages = 0;
        final live = LiveWatch(api)..follow('channel:a', () async => 'p${++pages}');
        clock.flushMicrotasks();
        answer(clock, api);
        final wait = api.answers!;
        api.answers = Completer();
        wait.completeError(ApiException.unreachable());
        clock.flushMicrotasks();
        expect(api.waits, [{'channel:a': 'p1'}, {'channel:a': 'p2'}, {'channel:a': 'p2'}]);
        expect([for (final c in api.clients) c.closed], [true, false]);
        expect(clock.nonPeriodicTimerCount, 0);
        // The new one failing too is one, as always. So is an answer that says no.
        final again = api.answers!;
        api.answers = Completer();
        again.completeError(ApiException.unreachable());
        clock.flushMicrotasks();
        expect((api.waits.length, api.clients.last.closed), (3, true));
        clock.elapse(const Duration(seconds: 2));
        expect(api.waits, hasLength(4));
        answer(clock, api);
        final refused = api.answers!;
        api.answers = Completer();
        refused.completeError(ApiException(429, 'Too many requests'));
        clock.flushMicrotasks();
        expect((api.waits.length, api.clients.last.closed), (5, true));
        live.stop();
      });
    });
  });

  test('a rate limit does not cause extra reads while waiting to reconnect', () {
    fakeAsync((clock) {
      final api = _Api()
        ..dropped = 1
        ..failure = ApiException(429, 'Too many requests');
      final live = LiveWatch(api);
      var pages = 0;
      live.follow('channel:a', () async => 'p${++pages}');
      clock.elapse(const Duration(seconds: 2));
      expect(api.waits, [{'channel:a': 'p1'}, {'channel:a': 'p1'}]);
      live.stop();
    });
  });

  test('resume during a pending chat refresh retries immediately and only once', () {
    fakeAsync((clock) {
      final api = _Api();
      final live = LiveWatch(api);
      final old = Completer<String?>();
      var attempts = 0;
      live.follow('channel:a', () async => ++attempts == 1 ? await old.future : 'fresh');
      clock.flushMicrotasks();
      live.retry('channel:a');
      live.retry('channel:a');
      clock.flushMicrotasks();
      expect(attempts, 1);
      old.complete(null);
      clock.flushMicrotasks();
      expect(attempts, 2);
      expect(api.waits.single, {'channel:a': 'fresh'});
      live.stop();
      expect(clock.nonPeriodicTimerCount, 0);
    });
  });

  test('changing subscriptions shares a refresh that is already running', () {
    fakeAsync((clock) {
      final api = _Api();
      final live = LiveWatch(api);
      final result = Completer<String>();
      var requests = 0;
      live.follow('calls', () {
        requests++;
        return result.future;
      });
      clock.flushMicrotasks();
      live.follow('channel:a', () async => 'a');
      clock.flushMicrotasks();
      result.complete('c');
      clock.flushMicrotasks();
      expect(requests, 1);
      expect(api.waits, [
        {'calls': 'c', 'channel:a': 'a'},
      ]);
      live.stop();
    });
  });

  test('a channel retries independently while a healthy calls request is waiting', () {
    fakeAsync((clock) {
      final api = _Api();
      final live = LiveWatch(api);
      var requests = 0;
      live.follow('calls', () async => 'c');
      live.follow('channel:a', () async => ++requests == 1 ? null : 'a');
      clock.flushMicrotasks();
      expect(api.waits, [
        {'calls': 'c'},
      ]);
      clock.elapse(const Duration(seconds: 3));
      expect(requests, 2);
      expect(api.waits.last, {'calls': 'c', 'channel:a': 'a'});
      live.stop();
      expect(clock.nonPeriodicTimerCount, 0);
    });
  });

  test('a refresh that hangs does not keep new messages from the open chat', () {
    fakeAsync((clock) {
      final api = _Api()..answers = Completer();
      final live = LiveWatch(api);
      final stuck = Completer<String?>();
      var calls = 0, pages = 0;
      live.follow('calls', () async => ++calls == 1 ? 'c1' : await stuck.future);
      live.follow('channel:a', () async => 'p${++pages}');
      clock.flushMicrotasks();
      void answer(Map<String, String> changed) {
        final wait = api.answers!;
        api.answers = Completer();
        wait.complete({...api.waits.last, ...changed});
        clock.elapse(const Duration(milliseconds: 600));
      }

      answer({'calls': 'c2', 'channel:a': 'x'});
      expect(api.waits.last, {'channel:a': 'p2'});
      answer({'channel:a': 'y'}); // a message while the calls still hang
      expect((calls, pages), (2, 3));
      expect(api.waits.last, {'channel:a': 'p3'});
      stuck.complete('c3');
      clock.flushMicrotasks();
      expect(api.waits.last, {'calls': 'c3', 'channel:a': 'p3'});
      expect((calls, pages), (2, 3));
      live.stop();
      expect(clock.nonPeriodicTimerCount, 0);
    });
  });

  test('leaving a channel cancels scheduled retries', () {
    fakeAsync((clock) {
      final live = LiveWatch(_Api());
      var requests = 0;
      live.follow('channel:a', () async {
        requests++;
        throw ApiException(0, 'offline');
      });
      clock.flushMicrotasks();
      live.unfollow('channel:a');
      expect(clock.nonPeriodicTimerCount, 0);
      clock.elapse(const Duration(minutes: 2));
      expect(requests, 1);
    });
  });
}
