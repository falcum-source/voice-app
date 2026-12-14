import 'dart:async';

import 'package:destinova/stream_out.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('Android skips identical replay and stream updates but keeps errors and progress', (tester) async {
    final out = StreamOut.instance;
    var changed = 0;
    void count() => changed++;
    out.addListener(count);
    addTearDown(() => out.removeListener(count));
    Future<void> send(String method, Map<String, Object> args) async {
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        'destinova/stream',
        const StandardMethodCodec().encodeMethodCall(MethodCall(method, args)),
        (_) {},
      );
    }

    for (var i = 0; i < 3; i++) {
      await send('state', {'state': 'local'});
      await send('replay', {'replay': {'seconds': 60, 'buffered': 60, 'full': true}});
    }
    expect(changed, 2);
    expect(out.fullRecording, isTrue);
    await send('replay', {'replay': {'seconds': 60, 'buffered': 59, 'full': true}});
    expect(out.buffered, 59);
    await send('state', {'state': 'off'});
    await send('state', {'state': 'off', 'error': 'Disk full'});
    await send('replay', {'replay': {'message': 'Recording saved'}});
    expect(changed, 6);
    expect(out.error, 'Disk full');
    expect(out.replayStatus, 'Recording saved');
    expect(out.fullRecording, isTrue);
    await send('state', {'state': 'off'});
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('iOS export polling shares an outstanding read and resumes once it settles', (tester) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    const stream = MethodChannel('destinova/stream');
    final pending = Completer<String>();
    var reads = 0;
    messenger.setMockMethodCallHandler(stream, (call) async {
      expect(call.method, 'replayExport');
      reads++;
      return reads == 1 ? await pending.future : 'Saved';
    });
    addTearDown(() => messenger.setMockMethodCallHandler(stream, null));
    final out = StreamOut.instance;
    final first = out.refreshExport();
    final second = out.refreshExport();
    expect(reads, 1);
    pending.complete('Saving');
    await Future.wait([first, second]);
    expect(out.exportStatus, 'Saving');
    await out.refreshExport();
    expect(reads, 2);
    expect(out.exportStatus, 'Saved');
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets('a slow broadcast poll does not pile up or redraw unchanged status', (tester) async {
    SharedPreferences.setMockInitialValues({});
    const stream = MethodChannel('destinova/stream');
    const mic = MethodChannel('destinova/mic');
    final messenger = tester.binding.defaultBinaryMessenger;
    var reads = 0;
    var buffered = 2;
    var ended = false;
    var exportMessage = '';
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
        'exportStatus': exportMessage,
        'replay': {'seconds': 60, 'buffered': buffered},
      };
    });
    messenger.setMockMethodCallHandler(const MethodChannel('destinova/device'), (_) async => 'iPad13,8');
    final out = StreamOut.instance;
    await out.load();
    expect(out.state, 'live');
    var changed = 0;
    void count() => changed++;
    out.addListener(count);
    final initial = reads;
    expect(initial, 1);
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
    exportMessage = 'Saving video…';
    await tester.pump(const Duration(seconds: 1));
    expect(out.exportStatus, exportMessage);
    await tester.pump(const Duration(seconds: 1));
    expect(changed, 2);
    ended = true;
    await tester.pump(const Duration(seconds: 1));
    expect(out.on, isFalse);
    expect(changed, 3);
    out.removeListener(count);
    messenger.setMockMethodCallHandler(stream, null);
    messenger.setMockMethodCallHandler(mic, null);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
}
