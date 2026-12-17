@TestOn('browser')
library;

import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:dart_webrtc/dart_webrtc.dart' show MediaStreamTrackWeb;
import 'package:destinova/noise_filter_web.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:livekit_client/livekit_client.dart';
import 'package:web/web.dart' as web;

void main() {
  test('a late mic is stopped, settings follow the latest mic and leaving cancels startup', () async {
    final old = globalContext['destinovaNoise'];
    addTearDown(() => globalContext['destinovaNoise'] = old);
    final started = List.generate(3, (_) => Completer<void>());
    final pending = <Completer<JSObject>>[];
    final stopped = <JSObject>[];
    final settings = <int>[];
    final bridge = JSObject();
    bridge['start'] = ((JSObject track, JSObject config) {
      final result = Completer<JSObject>();
      pending.add(result);
      started[pending.length - 1].complete();
      return result.future.toJS;
    }).toJS;
    bridge['stop'] = ((JSObject track) {
      stopped.add(track);
    }).toJS;
    bridge['set'] = ((JSObject track, JSObject config) {
      settings.add((config['strength'] as JSNumber).toDartInt);
    }).toJS;
    globalContext['destinovaNoise'] = bridge;
    final filter = newNoiseFilter(strength: 1, chain: {})!;
    // Only the event listener API is used by MediaStreamTrackWeb.
    final options = AudioProcessorOptions(
      track: MediaStreamTrackWeb(web.EventTarget() as web.MediaStreamTrack),
    );
    // A restart first waits for the previous capture to stop. If superseded
    // during that wait, it must never request another microphone.
    final superseded = filter.init(options);
    final first = filter.restart(options);
    await superseded;
    await started[0].future;
    expect(pending, hasLength(1));
    final second = filter.restart(options);
    await started[1].future;
    filter.set(strength: 3, chain: {'boost': 2});
    final current = web.EventTarget();
    pending[1].complete(current);
    await second;
    expect(settings, [3]);
    final lateTrack = web.EventTarget();
    pending[0].complete(lateTrack);
    await first;
    expect(stopped, [lateTrack]);
    expect(filter.processedTrack, isNotNull);
    final third = filter.restart(options);
    await started[2].future;
    await filter.destroy();
    final last = web.EventTarget();
    pending[2].complete(last);
    await third;
    expect(stopped, [lateTrack, current, last]);
    expect(pending, hasLength(3));
    expect(filter.processedTrack, isNull);
    final cancelled = filter.restart(options);
    await filter.destroy();
    await cancelled;
    expect(pending, hasLength(3));
    expect(filter.processedTrack, isNull);
  });
}
