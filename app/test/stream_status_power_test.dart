import 'dart:async';

import 'package:destinova/stream_out.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('a slow broadcast poll does not pile up or redraw unchanged status', (tester) async {
    SharedPreferences.setMockInitialValues({});
    const stream = MethodChannel('destinova/stream');
    const mic = MethodChannel('destinova/mic');
    final messenger = tester.binding.defaultBinaryMessenger;
    var reads = 0;
    var buffered = 2;
    var ended = false;
    final slow = Completer<void>();
    var delayRead = false;
    messenger.setMockMethodCallHandler(mic, (_) async => null);
    messenger.setMockMethodCallHandler(stream, (call) async {
      if (call.method != 'status') return null;
      reads++;
      if (delayRead) await slow.future;
      return {
        'state': ended ? 'off' : 'live',
        'at': DateTime.now().millisecondsSinceEpoch / 1000,
        'replay': {'seconds': 60, 'buffered': buffered},
      };
    });
    final out = StreamOut.instance;
    await out.load();
    expect(out.state, 'live');
    var changed = 0;
    void count() => changed++;
    out.addListener(count);
    final initial = reads;
    delayRead = true;
    await tester.pump(const Duration(seconds: 4));
    expect(reads, initial + 1);
    delayRead = false;
    slow.complete();
    await tester.pump();
    expect(changed, 0);
    buffered = 5;
    await tester.pump(const Duration(seconds: 1));
    expect(out.buffered, 5);
    expect(changed, 1);
    ended = true;
    await tester.pump(const Duration(seconds: 1));
    expect(out.on, isFalse);
    expect(changed, 2);
    out.removeListener(count);
    messenger.setMockMethodCallHandler(stream, null);
    messenger.setMockMethodCallHandler(mic, null);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
}
