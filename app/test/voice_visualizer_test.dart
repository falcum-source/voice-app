import 'package:destinova/api.dart';
import 'package:destinova/ui/attachments_view.dart';
import 'package:destinova/ui/media_seek.dart';
import 'package:destinova/voice_messages.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('a drag previews locally, commits once, and ignores vertical scrolling', (tester) async {
    final seeks = <Duration>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: SizedBox(
            width: 200,
            height: 48,
            child: MediaSeek(
              position: Duration.zero,
              duration: const Duration(seconds: 10),
              onSeek: seeks.add,
              track: (part) => Text('$part'),
            ),
          ),
        ),
      ),
    );
    final left = tester.getTopLeft(find.byType(MediaSeek)) + const Offset(0, 24);
    final gesture = await tester.startGesture(left + const Offset(10, 0));
    await gesture.moveBy(const Offset(50, 0));
    await gesture.moveTo(left + const Offset(150, 0));
    await tester.pump();
    expect(find.text('0.75'), findsOneWidget);
    expect(seeks, isEmpty);
    await gesture.up();
    expect(seeks, [const Duration(milliseconds: 7500)]);
    await tester.drag(find.byType(MediaSeek), const Offset(0, 80));
    expect(seeks, hasLength(1));
    await tester.tapAt(left + const Offset(100, 0));
    expect(seeks.last, const Duration(seconds: 5));
  });

  testWidgets('voice levels only appear for active playback with motion enabled', (tester) async {
    final player = VoicePlayer.instance;
    addTearDown(() {
      player.current = null;
      player.playing = false;
    });
    final message = ChatMessage(
      id: '1',
      seq: 1,
      userId: 'u',
      username: 'name',
      mine: true,
      text: '',
      at: DateTime.now(),
      voice: ChatVoice('v', const Duration(seconds: 10), [1, 9, 3, 5]),
    );
    final api = Api('http://localhost:1');
    Future<void> render(bool reduced) => tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(disableAnimations: reduced),
          child: Material(
            child: Center(child: ChatVoiceBubble(message, api: api)),
          ),
        ),
      ),
    );
    player.current = 'v';
    player.playing = true;
    final levels = find.byType(TweenAnimationBuilder<double>);
    await render(false);
    expect(levels, findsOneWidget);
    await render(true);
    expect(levels, findsNothing);
    player.playing = false;
    await render(false);
    expect(levels, findsNothing);
  });
}
