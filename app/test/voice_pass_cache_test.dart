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
}
