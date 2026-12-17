import 'dart:async';

import 'package:destinova/api.dart';
import 'package:destinova/voice_pass_cache.dart';
import 'package:flutter_test/flutter_test.dart';

class _Api extends Api {
  _Api() : super('https://test.invalid', token: 'session');
  final requests = <Completer<VoicePass>>[];

  @override
  Future<VoicePass> voicePass(String roomId) {
    final request = Completer<VoicePass>();
    requests.add(request);
    return request.future;
  }
}

void main() {
  test('two warm-ups and a join share one request and consume its result once', () async {
    final api = _Api();
    final cache = VoicePassCache();
    final first = cache.warm(api, ['room', 'room']);
    final second = cache.warm(api, ['room']);
    final joining = cache.take(api, 'room');
    api.requests.single.complete(VoicePass('url', 'once', 'room'));
    expect((await joining).token, 'once');
    expect(await first, isNull);
    expect(await second, isNull);
    final next = cache.take(api, 'room');
    expect(api.requests, hasLength(2));
    api.requests.last.complete(VoicePass('url', 'again', 'room'));
    expect((await next).token, 'again');
    expect(await cache.warm(api, []), isNull);
  });

  test('a failed warm-up retries once on join and reports a live error', () async {
    final api = _Api();
    final cache = VoicePassCache();
    final warming = cache.warm(api, ['room']);
    final joining = cache.take(api, 'room');
    api.requests.single.completeError(StateError('offline'));
    expect(await warming, isNull);
    expect(api.requests, hasLength(2));
    final failed = expectLater(joining, throwsStateError);
    api.requests.last.completeError(StateError('denied'));
    await failed;
    expect(api.requests, hasLength(2));
  });

  test('a direct join checks expiry even without another warm-up', () async {
    final api = _Api();
    var now = DateTime.utc(2026);
    final cache = VoicePassCache(now: () => now);
    final warm = cache.warm(api, ['a', 'b']);
    api.requests.first.complete(VoicePass('url', 'valid', 'a'));
    api.requests.last.complete(VoicePass('url', 'expired', 'b'));
    await warm;
    now = now.add(const Duration(minutes: 9, seconds: 59));
    expect((await cache.take(api, 'a')).token, 'valid');
    now = now.add(const Duration(seconds: 1));
    final join = cache.take(api, 'b');
    expect(api.requests, hasLength(3));
    api.requests.last.complete(VoicePass('url', 'fresh', 'b'));
    expect((await join).token, 'fresh');
  });

  test('the first valid pass starts preparation while other rooms load', () async {
    final api = _Api();
    final cache = VoicePassCache();
    final ready = cache.warm(api, ['slow', 'failed', 'fast']);
    api.requests[1].completeError(StateError('offline'));
    api.requests[2].complete(VoicePass('url', 'ready', 'fast'));
    expect((await ready.timeout(const Duration(seconds: 1)))?.token, 'ready');
    api.requests.first.complete(VoicePass('url', 'later', 'slow'));
    expect((await cache.take(api, 'slow')).token, 'later');
    expect(api.requests, hasLength(3));
  });

  test('an abandoned join never retries a failed pass', () async {
    final api = _Api();
    final cache = VoicePassCache();
    final ready = cache.warm(api, ['room']);
    var active = true;
    final join = cache.take(api, 'room', canRetry: () => active);
    active = false;
    api.requests.single.completeError(StateError('offline'));
    await expectLater(join, throwsStateError);
    expect(await ready, isNull);
    expect(api.requests, hasLength(1));
  });

  test('a late failure cannot evict a replacement pass', () async {
    final api = _Api();
    final cache = VoicePassCache();
    final old = cache.warm(api, ['room']);
    cache.drop('room');
    final replacement = cache.warm(api, ['room']);
    api.requests.last.complete(VoicePass('url', 'replacement', 'room'));
    await replacement;
    api.requests.first.completeError(StateError('offline'));
    expect(await old, isNull);
    expect((await cache.take(api, 'room')).token, 'replacement');
  });

  test('sign-out discards an unfinished warm-up even if the same account signs back in', () async {
    final api = _Api();
    final cache = VoicePassCache();
    final old = cache.warm(api, ['room']);
    cache.clear();
    final fresh = cache.warm(api, ['room']);
    api.requests.first.complete(VoicePass('url', 'old', 'room'));
    expect(await old, isNull);
    api.requests.last.complete(VoicePass('url', 'new', 'room', muted: true));
    final ready = await fresh;
    expect(ready?.muted, isTrue);
    expect(await cache.take(api, 'room'), same(ready));
    expect(api.requests, hasLength(2));
  });

  test('a failed warm-up never retries under the next account', () async {
    final api = _Api();
    final cache = VoicePassCache();
    final warm = cache.warm(api, ['room']);
    final join = cache.take(api, 'room');
    api.token = 'new session';
    api.requests.single.completeError(StateError('offline'));
    await expectLater(join, throwsStateError);
    expect(await warm, isNull);
    expect(api.requests, hasLength(1));
  });
}
