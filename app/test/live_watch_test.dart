import 'dart:async';

import 'package:destinova/api.dart';
import 'package:destinova/live.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

class _Api extends Api {
  _Api() : super('https://example.com');
  final waits = <Map<String, String>>[];

  @override
  Future<Map<String, String?>> live(Map<String, String> marks, http.Client client) {
    waits.add(marks);
    return Completer<Map<String, String?>>().future;
  }
}

void main() {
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
