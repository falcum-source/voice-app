import 'dart:async';

import 'package:destinova/voice_pass_cache.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the first successful pass starts preparation while other rooms load', () async {
    final cache = VoicePassCache<String>();
    final slow = Completer<String>();
    final ready = cache.warm('session', ['slow', 'fast'], (id) async => id == 'slow' ? slow.future : 'ready');
    expect(await ready.timeout(const Duration(seconds: 1)), 'ready');
    slow.complete('later');
    expect(await cache.take('session', 'slow', (_) async => 'extra'), 'later');
  });

  test('overlapping warmups and a join share one request, consumed once', () async {
    final cache = VoicePassCache<String>();
    final pending = Completer<String>();
    var calls = 0;
    Future<String> fetch(String id) => ++calls == 1 ? pending.future : Future.value('fresh');
    final first = cache.warm('session', ['room'], fetch);
    final second = cache.warm('session', ['room'], fetch);
    final join = cache.take('session', 'room', fetch);
    pending.complete('shared');
    expect(await join, 'shared');
    await Future.wait([first, second]);
    expect(calls, 1);
    expect(await cache.take('session', 'room', fetch), 'fresh');
    expect(calls, 2);
  });

  test('a failed warmup allows a fresh join request', () async {
    final cache = VoicePassCache<String>();
    final pending = Completer<String>();
    final ready = cache.warm('session', ['room'], (_) => pending.future);
    final join = cache.take('session', 'room', (_) async => 'retry');
    pending.completeError(StateError('offline'));
    expect(await ready, isNull);
    expect(await join, 'retry');
  });

  test('a room limit invalidates a pending pass even if it arrives late', () async {
    final cache = VoicePassCache<String>();
    final pending = Completer<String>();
    final ready = cache.warm('session', ['room'], (_) => pending.future);
    cache.drop('room');
    pending.complete('old');
    expect(await ready, isNull);
    expect(await cache.take('session', 'room', (_) async => 'checked'), 'checked');
  });

  test('passes cannot cross sessions', () async {
    final cache = VoicePassCache<String>();
    await cache.warm('first', ['room'], (_) async => 'old');
    expect(await cache.take('second', 'room', (_) async => 'new'), 'new');
  });

  test('an abandoned join never retries a failed pass', () async {
    final cache = VoicePassCache<String>();
    final pending = Completer<String>();
    final ready = cache.warm('session', ['room'], (_) => pending.future);
    var active = true;
    final join = cache.take('session', 'room', (_) async => 'unexpected retry', canRetry: () => active);
    active = false;
    pending.completeError(StateError('offline'));
    await expectLater(join, throwsStateError);
    expect(await ready, isNull);
  });

  test('a late failure cannot evict a replacement pass', () async {
    final cache = VoicePassCache<String>();
    final pending = Completer<String>();
    final old = cache.warm('session', ['room'], (_) => pending.future);
    cache.drop('room');
    await cache.warm('session', ['room'], (_) async => 'replacement');
    pending.completeError(StateError('offline'));
    expect(await old, isNull);
    expect(await cache.take('session', 'room', (_) async => 'extra'), 'replacement');
  });
}
