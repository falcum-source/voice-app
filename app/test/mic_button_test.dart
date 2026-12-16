import 'dart:async';

import 'package:destinova/ui/attachments_view.dart';
import 'package:destinova/voice_messages.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('releasing while waiting for microphone permission cancels only the current hold', (tester) async {
    final recorder = VoiceRecorder();
    addTearDown(recorder.dispose);
    final first = Completer<void>();
    final second = Completer<void>();
    var starts = 0;
    final events = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MicButton(
            recorder: recorder,
            onStart: () => (++starts == 1 ? first : second).future,
            onSend: () => events.add('send'),
            onCancel: () => events.add('cancel'),
          ),
        ),
      ),
    );
    final mic = tester.getCenter(find.byIcon(Icons.mic));
    final a = await tester.startGesture(mic);
    await tester.pump(const Duration(seconds: 1));
    await a.up();
    expect(events, ['cancel']);
    final b = await tester.startGesture(mic);
    await tester.pump(const Duration(seconds: 1));
    first.complete();
    await tester.pump();
    await b.up();
    second.complete();
    await tester.pump();
    expect(events, ['cancel', 'cancel']);
  }, variant: const TargetPlatformVariant({TargetPlatform.android, TargetPlatform.iOS}));


  testWidgets(
    'holding the iPhone mic starts recording, release sends and sliding cancels',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      final recorder = VoiceRecorder();
      final events = <String>[];
      try {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Center(
                child: MicButton(
                  recorder: recorder,
                  onStart: () async {
                    events.add('start');
                  },
                  onSend: () => events.add('send'),
                  onCancel: () => events.add('cancel'),
                ),
              ),
            ),
          ),
        );
        final mic = tester.getCenter(find.byIcon(Icons.mic));
        final first = await tester.startGesture(mic);
        await tester.pump(const Duration(seconds: 1));
        expect(events, ['start']);
        await first.up();
        await tester.pump();
        expect(events, ['start', 'send']);

        final second = await tester.startGesture(mic);
        await tester.pump(const Duration(seconds: 1));
        await second.moveBy(const Offset(-100, 0));
        await second.up();
        await tester.pump();
        expect(events, ['start', 'send', 'start', 'cancel']);
      } finally {
        debugDefaultTargetPlatformOverride = null;
        recorder.dispose();
      }
    },
  );
}
