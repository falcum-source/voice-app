import 'dart:async';

import 'package:destinova/api.dart';
import 'package:destinova/screen_adaptation.dart';
import 'package:destinova/voice.dart';
import 'package:destinova/voice_join.dart';
import 'package:destinova/voice_pass_cache.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' show RTCRtpEncoding, RTCRtpParameters, RTCRtpSender;

// The native plugin caches the attempted parameters before it hears back.
class _ScreenSender extends Fake implements RTCRtpSender {
  @override
  RTCRtpParameters parameters = RTCRtpParameters(encodings: [
    RTCRtpEncoding(rid: 'q', scaleResolutionDownBy: 3, maxFramerate: 30, maxBitrate: 800000),
    RTCRtpEncoding(rid: 'f', scaleResolutionDownBy: 1.5, maxFramerate: 30, maxBitrate: 5000000),
  ]);
  final attempted = <int?>[];
  Future<bool> Function() reply = () async => true;

  @override
  Future<bool> setParameters(RTCRtpParameters params) {
    parameters = params;
    attempted.add(params.encodings!.last.maxBitrate);
    return reply();
  }
}

class _PassApi extends Api {
  _PassApi() : super('https://test.invalid', token: 'first');

  final calls = <Completer<VoicePass>>[];

  @override
  Future<VoicePass> voicePass(String roomId) {
    final request = Completer<VoicePass>();
    calls.add(request);
    return request.future;
  }
}

void main() {
  test('a rejected 1080p60 recovery is retried and accepted limits are left alone', () async {
    final sender = _ScreenSender();
    Future<bool> recover() => applyScreenLimits(
      sender, sourceHeight: 1080, fullScale: 1, fps: 60, bitrate: 12000000, smallerRates: [800000],
    );
    sender.reply = () async => false;
    expect(await recover(), isFalse);
    sender.reply = () async => true;
    expect(await recover(), isTrue);
    expect(await recover(), isFalse);
    expect(sender.attempted, [12000000, 12000000]);
    final layers = sender.parameters.encodings!;
    expect(layers.first.maxBitrate, 800000);
    expect(layers.last.scaleResolutionDownBy, 1);
    expect(layers.every((e) => e.maxFramerate == 60), isTrue);
  });

  test('a failed sender call restores the old limits without undoing viewer changes', () async {
    final sender = _ScreenSender();
    sender.reply = () async {
      sender.parameters.encodings!.first.active = false;
      throw StateError('renegotiating');
    };
    Future<bool> lower() => applyScreenLimits(
      sender, sourceHeight: 1440, fullScale: 2, fps: 24, bitrate: 3000000, smallerRates: [800000],
    );
    await expectLater(lower(), throwsStateError);
    final layers = sender.parameters.encodings!;
    expect(layers.first.active, isFalse);
    expect(layers.first.scaleResolutionDownBy, 3);
    expect(layers.last.scaleResolutionDownBy, 1.5);
    expect(layers.last.maxFramerate, 30);
    expect(layers.last.maxBitrate, 5000000);
    sender.reply = () async => true;
    expect(await lower(), isTrue);
    expect(sender.attempted, [3000000, 3000000]);
    expect(sender.parameters.encodings!.first.active, isFalse);
  });

  test('1080p60 to 720p30 and back preserves the 360p and 720p copies and viewer choices', () async {
    final sender = _ScreenSender();
    sender.parameters.encodings = [
      RTCRtpEncoding(rid: 'q', scaleResolutionDownBy: 3, maxFramerate: 60, maxBitrate: 1000000),
      RTCRtpEncoding(rid: 'h', scaleResolutionDownBy: 1.5, maxFramerate: 60, maxBitrate: 3500000, active: false),
      RTCRtpEncoding(rid: 'f', scaleResolutionDownBy: 1, maxFramerate: 60, maxBitrate: 12000000, active: false),
    ];
    Future<bool> quality(bool high) => applyScreenLimits(
      sender,
      sourceHeight: 1080,
      fullScale: high ? 1 : 1.5,
      fps: high ? 60 : 30,
      bitrate: high ? 12000000 : 3000000,
      smallerRates: [1000000, 3500000],
    );
    List<double> heights() => [for (final e in sender.parameters.encodings!) 1080 / e.scaleResolutionDownBy!];
    List<int?> rates() => [for (final e in sender.parameters.encodings!) e.maxBitrate];
    expect(await quality(false), isTrue);
    expect(heights(), [360, 720, 720]);
    expect(rates(), [800000, 2500000, 3000000]);
    sender.reply = () async => false;
    expect(await quality(true), isFalse);
    expect(heights(), [360, 720, 720]);
    expect(rates(), [800000, 2500000, 3000000]);
    sender.reply = () async => true;
    expect(await quality(true), isTrue);
    expect(heights(), [360, 720, 1080]);
    expect(rates(), [1000000, 3500000, 12000000]);
    expect(sender.parameters.encodings!.map((e) => e.active), [true, false, false]);
    expect(await quality(true), isFalse);
  });

  test('a 540p window has no oversized layers and a single AV1 screen keeps its full budget', () async {
    final sender = _ScreenSender();
    sender.parameters.encodings!.insert(1, RTCRtpEncoding(rid: 'h', maxBitrate: 2500000));
    await applyScreenLimits(sender, sourceHeight: 540, fullScale: 1, fps: 60, bitrate: 3000000, smallerRates: [800000, 2500000]);
    expect(sender.parameters.encodings!.map((e) => e.scaleResolutionDownBy), [1.5, 1, 1]);
    sender.parameters.encodings = [RTCRtpEncoding()];
    await applyScreenLimits(sender, sourceHeight: 1080, fullScale: 1, fps: 60, bitrate: 12000000, smallerRates: []);
    final only = sender.parameters.encodings!.single;
    expect((only.scaleResolutionDownBy, only.maxFramerate, only.maxBitrate), (1, 60, 12000000));
  });

  test('Windows starts the pass before setup and records only phase timings', () async {
    final api = _PassApi();
    final events = <String>[];
    final timing = VoiceJoin(events.add);
    final take = timing.prepare(() => api.voicePass('private'), overlapStartup: true);
    expect(api.calls, hasLength(1));
    api.calls.single.complete(VoicePass('url', 'secret', 'private'));
    await Future<void>.delayed(Duration.zero);
    expect(events.last, endsWith('pass ready'));
    expect((await take()).token, 'secret');
    expect(api.calls, hasLength(1));
    timing.remoteMicrophone();
    timing.remoteMicrophone();
    expect(events.where((e) => e.contains('subscribed')), hasLength(1));
    expect(events.join(), isNot(contains('secret')));
    expect(events.join(), isNot(contains('private')));
  });

  test('deferred call passes do not ring before setup', () async {
    final api = _PassApi();
    final take = VoiceJoin(null).prepare(() => api.voicePass('dm'), overlapStartup: false);
    expect(api.calls, isEmpty);
    final result = take();
    api.calls.single.complete(VoicePass('url', 'token', 'dm'));
    expect((await result).token, 'token');
  });

  test('an early failure stays available to the join without an unhandled error', () async {
    final api = _PassApi();
    final take = VoiceJoin(null).prepare(() => api.voicePass('a'), overlapStartup: true);
    api.calls.single.completeError(StateError('offline'));
    await Future<void>.delayed(Duration.zero);
    await expectLater(take(), throwsStateError);
    expect(api.calls, hasLength(1));
  });

  test('warm-ups and a join share one request and consume the result once', () async {
    final api = _PassApi();
    final cache = VoicePassCache();
    final warm = cache.warm(api, ['a', 'a']);
    final also = cache.warm(api, ['a']);
    final joining = cache.take(api, 'a');
    expect(api.calls.length, 1);
    api.calls.first.complete(VoicePass('url', 'old', 'a'));
    expect((await joining).token, 'old');
    expect(await warm, isNull);
    expect(await also, isNull);
    final next = cache.take(api, 'a');
    expect(api.calls.length, 2);
    api.calls.last.complete(VoicePass('url', 'new', 'a'));
    expect((await next).token, 'new');
  });

  test('joining during a failed warm-up still tries a fresh pass', () async {
    final api = _PassApi();
    final cache = VoicePassCache();
    final warm = cache.warm(api, ['a']);
    final joining = cache.take(api, 'a');
    api.calls.first.completeError(StateError('offline'));
    expect(await warm, isNull);
    await Future<void>.delayed(Duration.zero); // Let both listeners handle the failed request.
    expect(api.calls.length, 2);
    api.calls.last.complete(VoicePass('url', 'retry', 'a'));
    expect((await joining).token, 'retry');
  });

  test('failed or invalidated warm-up cannot replace a new pass', () async {
    final api = _PassApi();
    final cache = VoicePassCache();
    final failed = cache.warm(api, ['a']);
    api.calls.first.completeError(StateError('offline'));
    expect(await failed, isNull);
    final old = cache.warm(api, ['a']);
    cache.drop('a');
    final newer = cache.warm(api, ['a']);
    api.calls.last.complete(VoicePass('url', 'active', 'a'));
    api.calls[1].complete(VoicePass('url', 'invalid', 'a'));
    expect(await old, isNull);
    expect((await newer)?.token, 'active');
    api.token = 'second';
    final switched = cache.take(api, 'a');
    expect(api.calls.length, 4);
    api.calls.last.complete(VoicePass('url', 'switched', 'a'));
    expect((await switched).token, 'switched');
  });

  test('only sustained low traffic and FPS reduce automatic desktop FPS', () {
    final traffic = ScreenTraffic();
    void sample(int at, {double kbps = 60, int fps = 2, bool free = true}) {
      traffic.sample(
        Duration(seconds: at),
        sent: null,
        lost: null,
        fps: fps,
        kbps: kbps,
        unconstrained: free,
      );
    }

    sample(0);
    sample(5);
    sample(10, free: false);
    sample(15);
    sample(20);
    expect(traffic.still, isFalse);
    sample(25);
    expect(traffic.fpsCap(60, heat: 0, autoDesktop: true), 30);
    expect(traffic.fpsCap(60, heat: 0, autoDesktop: false), 60);
    sample(26, fps: 25);
    expect(traffic.still, isFalse);
    sample(30);
    sample(35);
    sample(40, kbps: 1000);
    expect(traffic.still, isFalse);
  });

  test('thermal limits never increase FPS and recover when cool', () {
    final traffic = ScreenTraffic();
    int cap(int state, [int requested = 30]) => traffic.fpsCap(requested, heat: state, autoDesktop: false);
    expect([cap(1), cap(2), cap(3), cap(3, 10), cap(0)], [24, 20, 15, 10, 30]);
    for (final heat in [1, 2, 3]) {
      expect(cap(heat, 12), 12);
    }
  });

  test('phone camera preserves inactive and low-rate layers and restores the original rates', () async {
    final caps = PhoneCameraRates();
    final sender = _ScreenSender();
    final layers = sender.parameters.encodings!;
    layers.first
      ..active = false
      ..maxFramerate = 12;
    layers.add(RTCRtpEncoding(rid: 'extra', maxFramerate: null));
    expect(await caps.apply(sender, 0), isFalse);
    expect(await caps.apply(sender, 1), isTrue);
    expect(layers.map((e) => e.maxFramerate), [12, 24, null]);
    expect(await caps.apply(sender, 1), isFalse);
    expect(await caps.apply(sender, 3), isTrue);
    expect(layers.map((e) => e.maxFramerate), [12, 15, null]);
    expect(layers.first.active, isFalse);
    expect(layers[1].scaleResolutionDownBy, 1.5);
    expect(layers[1].maxBitrate, 5000000);
    expect(await caps.apply(sender, 0), isTrue);
    expect(layers.map((e) => e.maxFramerate), [12, 30, null]);
    expect(sender.attempted, hasLength(3));
  });

  test('camera rejection retries without changing LiveKit flags or a replacement camera', () async {
    final caps = PhoneCameraRates();
    final sender = _ScreenSender();
    final layer = sender.parameters.encodings!.last;
    sender.reply = () async {
      layer.active = false;
      return false;
    };
    expect(await caps.apply(sender, 2), isFalse);
    expect(layer.active, isFalse);
    expect(layer.maxFramerate, 30);
    sender.reply = () async => true;
    expect(await caps.apply(sender, 2), isTrue);
    expect(layer.maxFramerate, 20);
    final replacement = _ScreenSender();
    replacement.parameters.encodings!.last.maxFramerate = 18;
    await caps.apply(replacement, 3);
    await caps.apply(replacement, 0);
    expect(replacement.parameters.encodings!.last.maxFramerate, 18);
    expect(layer.maxFramerate, 20);
    await caps.apply(sender, 0);
    expect(layer.maxFramerate, 30);
  });

  test('cooling never raises a camera rate lowered by the SDK during a call', () async {
    final caps = PhoneCameraRates();
    final sender = _ScreenSender();
    final top = sender.parameters.encodings!.last;
    await caps.apply(sender, 1);
    expect(top.maxFramerate, 24);
    top.maxFramerate = 18;
    await caps.apply(sender, 2);
    expect(top.maxFramerate, 18);
    await caps.apply(sender, 3);
    expect(top.maxFramerate, 15);
    await caps.apply(sender, 0);
    expect(top.maxFramerate, 18);
  });

  test('sustained packet loss limits the sender and reset counters are ignored', () {
    final traffic = ScreenTraffic();
    final pressure = ScreenPressure();
    void sample(int at, int sent, int lost) {
      final now = Duration(seconds: at);
      final loss = traffic.sample(now, sent: sent, lost: lost, fps: 60, kbps: 8000, unconstrained: true);
      pressure.sample(now, const StreamHealth(level: StreamLevel.good, targetFps: 60), 1080, lossy: loss);
    }

    sample(0, 1000, 100);
    sample(5, 2000, 200);
    sample(10, 0, 0);
    sample(15, 1000, 100);
    sample(20, 2000, 200);
    expect(pressure.cap(ScreenLimit.none), ScreenLimit.none);
    sample(25, 3000, 300);
    expect(pressure.cap(ScreenLimit.none), ScreenLimit.p720fps60);
    for (var i = 1; i <= 5; i++) {
      sample(25 + i * 5, 3000 + i * 1000, 300);
    }
    expect(pressure.cap(ScreenLimit.none), ScreenLimit.none);
  });
}
