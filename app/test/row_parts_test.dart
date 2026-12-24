// The parts of a message's row that do nothing most of the time: they look, take taps and are read out as Flutter's own
// widgets for the same thing do, and there is little of them.
import 'dart:io';
import 'dart:typed_data' show ByteData;

import 'package:destinova/ui/chat_view.dart' show ChatScreen;
import 'package:destinova/ui/home_screen.dart';
import 'package:destinova/ui/motion.dart' show Motion;
import 'package:destinova/ui/row_parts.dart';
import 'package:destinova/ui/theme.dart' show Avatar;
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/rendering.dart' show RenderLeaderLayer;
import 'package:flutter/semantics.dart' show SemanticsAction;
import 'package:flutter/services.dart' show FontLoader;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'home_server.dart';

void main() {
  testWidgets('a band changes its colour and corners as an AnimatedContainer does', (tester) async {
    const time = Duration(milliseconds: 110);
    Future<void> show(BoxDecoration decoration) => tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Column(
          children: [
            RowBand(decoration: decoration, duration: time, child: const SizedBox(height: 40)),
            AnimatedContainer(
              decoration: decoration,
              duration: time,
              curve: Motion.enter,
              child: const SizedBox(height: 40),
            ),
          ],
        ),
      ),
    );
    void same(String when) {
      final [mine, theirs] = tester
          .widgetList<DecoratedBox>(find.byType(DecoratedBox))
          .map((box) => box.decoration as BoxDecoration)
          .toList();
      if (theirs.color!.a == 0) {
        expect(mine, const BoxDecoration(), reason: '$when: nothing to draw');
      } else {
        expect(mine, theirs, reason: when);
      }
    }

    BoxDecoration band(double alpha, double top) => BoxDecoration(
      color: Colors.green.withValues(alpha: alpha),
      borderRadius: BorderRadius.vertical(top: Radius.circular(top), bottom: const Radius.circular(12)),
    );
    await show(band(0, 12));
    expect(tester.binding.hasScheduledFrame, isFalse);
    same('at first');
    // On, its corners changed on the way, off again before it was there, and at rest.
    for (final (decoration, steps) in [(band(.2, 12), 3), (band(.2, 0), 2), (band(0, 12), 4), (band(.2, 12), 14), (band(0, 12), 14)]) {
      await show(decoration);
      for (var i = 0; i < steps; i++) {
        same('$decoration, step $i');
        await tester.pump(const Duration(milliseconds: 10));
      }
      same('$decoration');
    }
    expect(tester.binding.hasScheduledFrame, isFalse);
    // Without motion: at once.
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(RowBand(decoration: band(0, 12), duration: Duration.zero, child: const SizedBox(height: 40)));
    await tester.pumpWidget(RowBand(decoration: band(.2, 12), duration: Duration.zero, child: const SizedBox(height: 40)));
    expect(tester.widget<DecoratedBox>(find.byType(DecoratedBox)).decoration, band(.2, 12));
  });

  testWidgets('a row takes a tap for itself only while it is told to', (tester) async {
    final semantics = tester.ensureSemantics();
    final taps = <String>[];
    var inside = 0;
    Future<void> show({required bool picking}) => tester.pumpWidget(
      MaterialApp(
        home: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: 300,
            height: 60,
            child: RowTap(
              onTap: picking ? () => taps.add('row') : null,
              child: Align(
                alignment: Alignment.centerLeft,
                child: _Counted(() => inside++, onTap: () => taps.add('inside')),
              ),
            ),
          ),
        ),
      ),
    );
    await show(picking: false);
    await tester.tapAt(const Offset(20, 30));
    await tester.tapAt(const Offset(250, 30));
    expect(taps, ['inside']);
    taps.clear();
    await show(picking: true);
    await tester.tapAt(const Offset(20, 30));
    await tester.tapAt(const Offset(250, 30));
    expect(taps, ['row', 'row']);
    taps.clear();
    final tapped = find.semantics.byPredicate(
      (node) => node.getSemanticsData().hasAction(SemanticsAction.tap),
      describeMatch: (_) => 'with a tap',
    );
    tester.semantics.tap(tapped);
    await tester.pump();
    expect(taps, ['row'], reason: 'the only one for a screen reader too');
    expect(find.semantics.byLabel('words'), findsOne);
    taps.clear();
    await show(picking: false);
    await tester.tapAt(const Offset(20, 30));
    expect(taps, ['inside']);
    expect(inside, 1, reason: 'and what is in it stays');
    semantics.dispose();
  });

  testWidgets('the time beside a message takes the room a text would, and shows with the pointer', (tester) async {
    final semantics = tester.ensureSemantics();
    const style = TextStyle(fontSize: 11.5, color: Colors.grey);
    final over = ValueNotifier(false);
    addTearDown(over.dispose);
    var hidden = false;
    Future<void> show(String time, {double scale = 1, bool bold = false, TextStyle around = const TextStyle()}) => tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(scale), boldText: bold),
          child: DefaultTextStyle(
            style: around,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                RowTime(
                  time,
                  key: const ValueKey('time'),
                  style: style,
                  over: over,
                  hidden: () => hidden,
                  gap: const EdgeInsets.only(left: 8, bottom: 10),
                ),
                Padding(
                  key: const ValueKey('text'),
                  padding: const EdgeInsets.only(left: 8, bottom: 10),
                  child: Text(time, style: style),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    Size size(String key) => tester.getSize(find.byKey(ValueKey(key)));
    for (final time in ['10:24', '9:05 PM', '10:24']) {
      for (final (scale, bold, around) in const [
        (1.0, false, TextStyle()),
        (1.3, false, TextStyle(height: 1.6)),
        (1.3, true, TextStyle(letterSpacing: 2)),
        (1.0, false, TextStyle()),
      ]) {
        await show(time, scale: scale, bold: bold, around: around);
        expect(size('time'), size('text'), reason: '$time at $scale');
      }
    }
    final time = find.byKey(const ValueKey('time'));
    int read() => find.semantics.byLabel('10:24').evaluate().length;
    expect(time, paintsNothing);
    expect(read(), 1, reason: 'the text to compare with');
    over.value = true;
    await tester.pump();
    expect(time, paints..paragraph(offset: tester.getTopLeft(time) + const Offset(8, 0)));
    expect(read(), 2);
    hidden = true;
    await show('10:24');
    expect(time, paintsNothing, reason: 'its message is lifted out');
    hidden = false;
    await show('10:24');
    expect(read(), 2);
    over.value = false;
    await tester.pump();
    expect(time, paintsNothing);
    expect(read(), 1);
    semantics.dispose();
  });

  testWidgets('a font that comes in while no message is on screen counts for the next ones', (tester) async {
    final over = ValueNotifier(false);
    addTearDown(over.dispose);
    const style = TextStyle(fontFamily: 'comes later', fontSize: 11.5);
    final chat = Directionality(
      textDirection: TextDirection.ltr,
      child: Column(
        children: [
          RowTime('10:24', style: style, over: over, hidden: () => false, gap: EdgeInsets.zero),
          const Text('10:24', style: style),
        ],
      ),
    );
    await tester.pumpWidget(chat);
    final before = tester.getSize(find.byType(RowTime));
    expect(before, tester.getSize(find.byType(Text)));
    await tester.pumpWidget(const SizedBox());
    final font = File('assets/fonts/Inter-Regular.ttf').readAsBytesSync();
    await tester.runAsync(() => (FontLoader('comes later')..addFont(Future.value(ByteData.sublistView(font)))).load());
    await tester.pump();
    await tester.pumpWidget(chat);
    expect(tester.getSize(find.byType(Text)), isNot(before));
    expect(tester.getSize(find.byType(RowTime)), tester.getSize(find.byType(Text)));
  });

  testWidgets('the first letters of a name look as in a CircleAvatar', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Center(child: Avatar('robin#1234', size: 40)),
      ),
    );
    final mine = tester.widget<RichText>(find.descendant(of: find.byType(Avatar), matching: find.byType(RichText)));
    final at = tester.getRect(find.byType(RichText)).center;
    expect(at, tester.getRect(find.byType(Avatar)).center);
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: SizedBox.square(
            dimension: 31,
            child: CircleAvatar(
              backgroundColor: Avatar.colorFor('robin#1234'),
              child: const Text(
                'RO',
                style: TextStyle(fontSize: 40 * .34, fontWeight: FontWeight.w700, color: Colors.white),
              ),
            ),
          ),
        ),
      ),
    );
    final theirs = tester.widget<RichText>(find.byType(RichText));
    expect(mine.text, theirs.text);
    expect((mine.textAlign, mine.textScaler, mine.maxLines), (theirs.textAlign, theirs.textScaler, theirs.maxLines));
  });

  final phones = TargetPlatformVariant({TargetPlatform.iOS, TargetPlatform.android});
  testWidgets('a plain message on a phone is made of few parts, until a mouse is over it', (tester) async {
    final server = HomeServer()..also['/api/channels/c0/read'] = () => <String, Object>{};
    await withHome(tester, server, size: const Size(400, 800), (state) async {
      await frames(tester, 40);
      openChannel(tester.element(find.byType(HomeScreen)), state, state.group!.channels.first);
      await frames(tester, 40);
      final row = find.ancestor(of: find.text('message 15 with a few more words in it'), matching: find.byWidgetPredicate((w) => '${w.runtimeType}' == '_MessageRow'));
      (int, int) parts(Element element) {
        var (all, boxes) = (1, element is RenderObjectElement ? 1 : 0);
        element.visitChildren((child) {
          final (a, b) = parts(child);
          all += a;
          boxes += b;
        });
        return (all, boxes);
      }

      final (all, boxes) = parts(row.evaluate().single);
      expect(all, lessThan(72));
      expect(boxes, lessThan(40));
      Iterable<RenderLeaderLayer> layers() =>
          tester.allRenderObjects.whereType<RenderLeaderLayer>().where((o) => o.attached && o.child != null);
      final before = layers().length;

      // An iPad with a trackpad, a phone with a mouse: its actions show, and the message is the one that was there.
      final words = tester.element(find.text('message 15 with a few more words in it'));
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      await mouse.moveTo(tester.getCenter(row));
      await tester.pump();
      await frames(tester, 6);
      expect(find.byIcon(Icons.undo_rounded), findsOneWidget);
      expect(layers().length, before + 1);
      expect(tester.element(find.text('message 15 with a few more words in it')), same(words));
      expect(find.byType(ChatScreen), findsOneWidget);
      await mouse.moveTo(Offset.zero);
      await frames(tester, 6);
      expect(find.byIcon(Icons.undo_rounded), findsNothing);
      await mouse.removePointer();
    });
  }, variant: phones);
}

/// Something in a row that can be tapped, and that counts how often it's made anew.
class _Counted extends StatefulWidget {
  const _Counted(this.made, {required this.onTap});
  final VoidCallback made;
  final VoidCallback onTap;

  @override
  State<_Counted> createState() => _CountedState();
}

class _CountedState extends State<_Counted> {
  @override
  void initState() {
    super.initState();
    widget.made();
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
    behavior: HitTestBehavior.opaque,
    onTap: widget.onTap,
    child: const SizedBox(width: 80, height: 40, child: Text('words')),
  );
}
