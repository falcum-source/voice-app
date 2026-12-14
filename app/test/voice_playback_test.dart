import 'package:destinova/api.dart';
import 'package:destinova/ui/attachments_view.dart';
import 'package:destinova/voice_messages.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  test('voice recording peaks preserve short, uneven and full-length buckets', () {
    for (final n in [0, 1, 39, 40, 41, 177, 9000]) {
      final levels = List.generate(n, (i) => (i * 13 % 107) / 106);
      final count = n < 40 ? n : 40;
      final expected = <int>[];
      for (var i = 0; i < count; i++) {
        final values = levels.sublist(i * n ~/ count, (i + 1) * n ~/ count);
        expected.add((values.reduce((a, b) => a > b ? a : b) * 9).round());
      }
      expect(bars(levels), expected);
    }
  });


  test('played bars match the original painter at each midpoint and on either side', () {
    for (final total in [1, 1000, 3245, 60000, 899999]) {
      for (final bars in [1, 7, 40, 73, 100]) {
        for (var i = 0; i < bars; i++) {
          final middle = ((i + .5) * total / bars).round();
          for (var ms = middle - 1; ms <= middle + 1; ms++) {
            var count = 0;
            while (count < bars && (count + .5) / bars <= ms / total) {
              count++;
            }
            expect(playedVoiceBars(bars, ms, total), count);
          }
        }
      }
    }
  });

  testWidgets('position checks follow bar boundaries and stop while hidden or paused', (tester) async {
    final visible = ValueNotifier(true);
    var position = Duration.zero;
    var reads = 0;
    final updater = VoicePositionUpdater(
      visible: visible,
      getPosition: () async {
        reads++;
        return position;
      },
    );
    final events = updater.positionStream.listen((at) => updater.schedule(at, const Duration(minutes: 1), 40));
    addTearDown(() async {
      await events.cancel();
      await updater.dispose();
      visible.dispose();
    });
    updater.start();
    await tester.pump();
    expect(reads, 1);
    position = const Duration(milliseconds: 32);
    await tester.pump(position);
    expect(reads, 2);
    await tester.pump(const Duration(milliseconds: 717));
    expect(reads, 2);
    position = const Duration(milliseconds: 750);
    await tester.pump(const Duration(milliseconds: 1));
    expect(reads, 3);
    visible.value = false;
    await tester.pump(const Duration(seconds: 10));
    expect(reads, 3);
    visible.value = true;
    await tester.pump();
    expect(reads, 4);
    updater.stop();
    await tester.pump(const Duration(seconds: 3));
    expect(reads, 4);
    await updater.update(); // Seek while paused.
    await tester.pump(const Duration(seconds: 3));
    expect(reads, 5);
  });

  testWidgets('only bubbles with a visible playback change rebuild', (tester) async {
    final player = VoicePlayer.instance;
    addTearDown(() async {
      await player.stop();
      player.length = null;
    });
    final api = Api('https://example.invalid');
    Widget bubble(String id) => ChatVoiceBubble(
      ChatMessage(
        id: id,
        seq: 1,
        userId: 'a',
        username: 'a',
        mine: false,
        text: '',
        at: DateTime(2026),
        voice: ChatVoice(id, const Duration(minutes: 1), const []),
      ),
      api: api,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: Column(children: [bubble('a'), bubble('b')])),
      ),
    );
    List<IconButton> buttons() => tester.widgetList<IconButton>(find.byType(IconButton)).toList();
    Future<void> advance(String id, int ms) async {
      player.current = id;
      player.playing = true;
      player.position = Duration(milliseconds: ms);
      // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
      player.notifyListeners();
      await tester.pump();
    }

    final initial = buttons();
    await advance('a', 100);
    final first = buttons();
    expect(first.first, isNot(same(initial.first)));
    expect(first.last, same(initial.last));
    await advance('a', 749);
    expect(buttons().first, same(first.first));
    await advance('a', 750);
    expect(buttons().first, isNot(same(first.first)));
    await advance('b', 2000);
    expect(buttons().first.tooltip, 'Play');
    expect(buttons().last.tooltip, 'Pause');
    expect(find.text('0:02'), findsOneWidget);
    await player.stop();
    await tester.pump();
    expect(find.text('1:00'), findsNWidgets(2));
  });
}
