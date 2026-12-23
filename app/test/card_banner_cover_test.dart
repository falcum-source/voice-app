// A card's effect isn't drawn under a solid banner. That must never show: no strip without the effect below the
// banner, wherever the banner is and whether or not anything moves.
import 'dart:typed_data';

import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:destinova/api.dart' show ProfileLook;
import 'package:destinova/ui/card_styles.dart';
import 'package:destinova/ui/profile_banner.dart';

const _size = Size(340, 520);
const _blue = Color(0xFF336699);
const _bannerHeight = 191.25;

/// Two cards in the same style next to each other: the first with [banner] as it is, the second with it in a box the
/// card doesn't know, so there the effect is drawn under it too.
class _Pair {
  final keys = [GlobalKey(), GlobalKey()];
  final scrolls = [ScrollController(), ScrollController()];

  static Widget over(int i, Widget banner) => CardEffectOver(child: i == 0 ? banner : SizedBox(child: banner));

  Widget card(int i, CardStyle style, Widget? banner) =>
      around(i, style, banner == null ? const SizedBox() : over(i, banner));

  Widget around(int i, CardStyle style, Widget banner) => RepaintBoundary(
    key: keys[i],
    child: SizedBox.fromSize(
      size: _size,
      child: StyledCard(
        style: style,
        banner: _blue,
        blur: false,
        child: SingleChildScrollView(
          controller: scrolls[i],
          child: Column(
            children: [banner, const SizedBox(height: 700)],
          ),
        ),
      ),
    ),
  );

  Future<void> pump(WidgetTester tester, CardStyle style, Widget? banner, {bool still = false}) => tester.pumpWidget(
    MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(disableAnimations: still),
        child: child!,
      ),
      home: Center(child: Row(children: [card(0, style, banner), card(1, style, banner)])),
    ),
  );

  void scrollTo(double offset) {
    for (final scroll in scrolls) {
      scroll.jumpTo(offset);
    }
  }

  /// How different the two look on average (0 to 255), without the rounded corners, where a hidden colour used to
  /// bleed through the smoothed edge: the whole card, and the rows under the banner, which ends at [end].
  Future<(double, double)> difference(WidgetTester tester, double end) async {
    final shots = <Uint8List>[];
    await tester.runAsync(() async {
      for (final key in keys) {
        final image = await (key.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage();
        shots.add((await image.toByteData())!.buffer.asUint8List());
        image.dispose();
      }
    });
    final width = _size.width.toInt(), first = end.floor() - 3;
    var all = 0, under = 0;
    for (var y = 0; y < _size.height; y++) {
      for (var x = 18; x < width - 18; x++) {
        for (var c = 0; c < 4; c++) {
          final i = (y * width + x) * 4 + c;
          final d = (shots[0][i] - shots[1][i]).abs();
          all += d;
          if (y >= first && y < first + 40) under += d;
        }
      }
    }
    return (all / shots[0].length, under / (width * 40 * 4));
  }
}

/// Where the first card's own copy of the effect starts when it draws now; null when it draws all of it.
double? _startsAt(WidgetTester tester) {
  final behind = tester.renderObject(
    find.byWidgetPredicate((w) => w is CustomPaint && '${w.painter.runtimeType}' == '_BehindPainter').first,
  );
  final canvas = TestRecordingCanvas();
  behind.paint(TestRecordingPaintingContext(canvas), Offset.zero);
  final first = canvas.invocations.map((c) => c.invocation).firstWhere((i) => i.memberName != #save);
  if (first.memberName != #clipRect) return null;
  final clip = first.positionalArguments.single as Rect;
  expect((clip.left, clip.right, clip.bottom), (0, _size.width, _size.height));
  return clip.top;
}

void main() {
  testWidgets('the effect is left out under a solid banner, and it does not show', (tester) async {
    for (final id in ['smoke', 'inferno', 'claude1-void-shatter', 'gpt1-soul-tax', 'gpt2-magma', 'com-storm']) {
      final style = id == 'inferno' ? CardParts(colours: 'midnight', decor: CardDecor.fire).style : cardStyleOf(id);
      expect(style.decor.behind, isTrue, reason: id);
      final pair = _Pair();
      await tester.pumpWidget(const SizedBox());
      await pair.pump(tester, style, Container(height: _bannerHeight, color: _blue));
      Future<void> same(double end) async {
        final (all, under) = await pair.difference(tester, end);
        expect(all, lessThan(.6), reason: '$id, banner to $end');
        expect(under, lessThan(1.2), reason: '$id, under the banner to $end');
        expect(_startsAt(tester), end.floor() - 1, reason: '$id, banner to $end');
      }

      await tester.pump(const Duration(milliseconds: 700));
      await same(_bannerHeight);
      pair.scrollTo(60.5);
      await tester.pump(const Duration(milliseconds: 16));
      await same(_bannerHeight - 60.5);
      pair.scrollTo(0);
      await tester.pump(const Duration(milliseconds: 16));
      await same(_bannerHeight);
      // A full scene has faded off the banner: the card's own copy is the only one left.
      await tester.pump(CardEffectOver.sceneShown);
      await tester.pump(CardEffectOver.sceneFade);
      await tester.pump(const Duration(milliseconds: 100));
      await same(_bannerHeight);
      pair.scrollTo(150.75);
      await tester.pump(const Duration(milliseconds: 16));
      await same(_bannerHeight - 150.75);
      // Out of sight: the whole card shows the effect.
      pair.scrollTo(200);
      await tester.pump(const Duration(milliseconds: 16));
      expect((await pair.difference(tester, 0)).$1, lessThan(.6), reason: id);
    }
  });

  // One whose scene is told where the banner is, and one that only leaves it out.
  for (final id in ['claude1-void-shatter', 'gpt1-soul-tax']) {
    testWidgets('a card that does not move follows its banner ($id)', (tester) async {
      final style = cardStyleOf(id);
      final pair = _Pair();
      Future<void> show(Widget? banner) async {
        await pair.pump(tester, style, banner, still: true);
        await tester.pump(const Duration(milliseconds: 16));
      }

      Future<void> same(double end, String reason) async {
        final (all, under) = await pair.difference(tester, end);
        expect(all, lessThan(.6), reason: reason);
        expect(under, lessThan(1.2), reason: reason);
      }

      await show(Container(height: _bannerHeight, color: _blue));
      expect(_startsAt(tester), 190);
      await tester.pump(const Duration(seconds: 1));
      expect(tester.binding.hasScheduledFrame, isFalse, reason: 'nothing moves');

      pair.scrollTo(120);
      await tester.pump();
      await same(_bannerHeight - 120, 'scrolled inside the card');
      pair.scrollTo(0);
      await tester.pump();
      await same(_bannerHeight, 'scrolled back');

      // The banner alone is laid out again.
      final height = ValueNotifier(_bannerHeight);
      addTearDown(height.dispose);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: true),
            child: child!,
          ),
          home: Center(
            child: Row(
              children: [
                for (var i = 0; i < 2; i++)
                  pair.around(
                    i,
                    style,
                    ValueListenableBuilder(
                      valueListenable: height,
                      builder: (_, height, _) => _Pair.over(i, Container(height: height, color: _blue)),
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 16));
      expect(_startsAt(tester), 190);
      height.value = 90;
      await tester.pump();
      await tester.pump();
      await same(90, 'a shorter banner');

      await show(Container(height: 90, color: _blue));
      await same(90, 'the same banner');
      await show(Container(height: 90, color: _blue.withValues(alpha: .5)));
      await same(90, 'a banner that turned see-through');
      expect(_startsAt(tester), isNull);
      await show(Container(height: 90, color: _blue));
      expect(_startsAt(tester), 89);
      await show(null);
      await same(0, 'no banner any more');
      expect(_startsAt(tester), isNull);
      expect(tester.binding.hasScheduledFrame, isFalse);
    });
  }

  testWidgets('only a banner that hides everything counts', (tester) async {
    final style = cardStyleOf('smoke');
    Future<double?> startsAt(Widget banner) async {
      final pair = _Pair();
      await pair.pump(tester, style, banner);
      await tester.pump(const Duration(milliseconds: 16));
      return _startsAt(tester);
    }

    ProfileBanner profile(int? color) =>
        ProfileBanner(userId: 'a', username: 'Ari#0001', look: ProfileLook(bannerColor: color), height: 100);

    expect(await startsAt(profile(null)), 99);
    expect(await startsAt(profile(0xFF336699)), 99);
    // The server takes any colour, see-through ones too.
    expect(await startsAt(profile(0xFE336699)), isNull);
    expect(await startsAt(profile(0x00336699)), isNull);
    expect(await startsAt(const SizedBox(height: 100, child: ColoredBox(color: _blue))), isNull);
    expect(await startsAt(Container(height: 100, color: _blue)), 99);
    expect(await startsAt(Container(height: 100, color: const Color(0x80336699))), isNull);
    expect(await startsAt(Container(height: 100)), isNull);
    // Not across the whole top of the card.
    expect(await startsAt(Container(height: 100, margin: const EdgeInsets.all(4), color: _blue)), isNull);
    expect(
      await startsAt(const Padding(padding: EdgeInsets.only(top: 4), child: SizedBox(height: 100))),
      isNull,
    );
  });
}
