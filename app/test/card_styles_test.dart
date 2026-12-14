// Settings → Profile shows thirty-odd moving card samples: ones scrolled out of sight must not keep redrawing.
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:destinova/ui/card_customiser.dart';
import 'package:destinova/ui/card_styles.dart';

import 'profile_scope.dart';

void main() {
  testWidgets('sampled and pixel frames follow size and corner changes', (tester) async {
    for (final edge in [FrameKind.tide, FrameKind.pixel]) {
      final style = CardStyle('sample', 'Sample', edge: edge, frame: const [Color(0xFF443399), Color(0xFF22AADD)]);
      Future<CustomPainter> painter(double radius) async {
        await tester.pumpWidget(MaterialApp(
          home: Center(
            child: StyledCard(
              style: style,
              radius: radius,
              blur: false,
              banner: const Color(0xFF111111),
              child: const SizedBox(width: 180, height: 110),
            ),
          ),
        ));
        return tester.widgetList<CustomPaint>(find.descendant(
          of: find.byType(StyledCard),
          matching: find.byType(CustomPaint),
        )).firstWhere((paint) => paint.foregroundPainter != null).foregroundPainter!;
      }

      Future<List<int>> pixels(CustomPainter frame, int width) async {
        final recorder = ui.PictureRecorder();
        frame.paint(ui.Canvas(recorder), Size(width.toDouble(), 110));
        final picture = recorder.endRecording();
        final image = await picture.toImage(width, 110);
        final data = await image.toByteData();
        image.dispose();
        picture.dispose();
        return data!.buffer.asUint8List();
      }

      final frame = await painter(8);
      final reference = await painter(8);
      final rounded = await painter(32);
      expect(rounded.shouldRepaint(frame), isTrue);
      await tester.runAsync(() async {
        final first = await pixels(frame, 180);
        final small = await pixels(frame, 103);
        expect(await pixels(frame, 180), first);
        expect(await pixels(reference, 103), small);
        expect(await pixels(rounded, 180), isNot(first));
      });
    }
  });

  testWidgets('samples move only on screen', (tester) async {
    var rebuilds = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Material(
          child: SizedBox(
            height: 200,
            child: SingleChildScrollView(
              child: Column(
                children: [
                  const SizedBox(height: 3000),
                  Wrap(
                    children: [
                      for (final s in cardStyles)
                        CardStyleSample(style: s, banner: const Color(0xFF336699), selected: false, onTap: () {}),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(seconds: 2));
    debugOnRebuildDirtyWidget = (e, _) {
      if (e.widget is AnimatedBuilder) rebuilds++;
    };
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 34));
    }
    final off = rebuilds;
    await tester.drag(find.byType(SingleChildScrollView), const Offset(0, -3000));
    await tester.pump(const Duration(seconds: 1));
    rebuilds = 0;
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 34));
    }
    debugOnRebuildDirtyWidget = null;
    expect(off, 0);
    expect(rebuilds, greaterThan(0));
  });

  // An effect behind the card's text is drawn over the banner too. It was drawn over the whole card there, so the
  // top half of the profile picture (which overlaps the banner) was under the flames.
  testWidgets('an effect over the banner stays under the profile picture and lets clicks through', (tester) async {
    for (final decor in CardDecor.values.where((d) => d.behind)) {
      final key = GlobalKey();
      var taps = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Center(
            child: RepaintBoundary(
              key: key,
              child: SizedBox(
                width: 300,
                height: 400,
                child: StyledCard(
                  style: CardParts(colours: 'forest', decor: decor).style,
                  banner: const Color(0xFF336699),
                  blur: false,
                  child: Stack(
                    children: [
                      CardEffectOver(
                        child: GestureDetector(
                          onTap: () => taps++,
                          child: Container(height: 150, color: const Color(0xFF336699)),
                        ),
                      ),
                      Positioned(left: 10, top: 110, child: Container(width: 80, height: 80, color: const Color(0xFFFF0000))),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));
      // The banner keeps its size, and a click on it reaches it.
      expect(tester.getSize(find.byType(GestureDetector)), const Size(300, 150), reason: decor.name);
      await tester.tapAt(tester.getTopLeft(find.byType(GestureDetector)) + const Offset(200, 20));
      expect(taps, 1, reason: decor.name);
      final boundary = key.currentContext!.findRenderObject() as RenderRepaintBoundary;
      final pixels = await tester.runAsync(() async {
        final image = await boundary.toImage();
        final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
        image.dispose();
        return data!;
      });
      // The picture, where it's over the banner and where it's under it: as it is, nothing drawn on top.
      for (final at in const [Offset(50, 120), Offset(20, 140), Offset(80, 145), Offset(50, 180)]) {
        final i = (at.dy.toInt() * 300 + at.dx.toInt()) * 4;
        expect([pixels!.getUint8(i), pixels.getUint8(i + 1), pixels.getUint8(i + 2)], [255, 0, 0], reason: '${decor.name} at $at');
      }
    }
  });

  test('an effect drawn frame by frame stays on a frame until the next is due', () {
    for (final decor in CardDecor.values) {
      final steps = decor.steps;
      if (steps == null) {
        expect(decor.timeAt(.123), .123, reason: decor.name);
        continue;
      }
      // The whole of a step gives one time, and that time is inside the step (so the effect picks that frame).
      for (var step = 0; step < steps; step++) {
        final from = decor.timeAt((step + .001) / steps), to = decor.timeAt((step + .999) / steps);
        expect(from, to, reason: '${decor.name} $step');
        expect((from * steps).floor(), step, reason: '${decor.name} $step');
      }
      expect(decor.timeAt(1), decor.timeAt(0), reason: decor.name);
    }
  });

  test('frames drawn frame by frame hold each drawing for its whole step and loop round', () {
    for (final kind in FrameKind.values) {
      final steps = kind.steps;
      if (steps == null) {
        expect(kind.timeAt(.123), .123, reason: kind.name);
        continue;
      }
      for (var step = 0; step < steps; step++) {
        final from = kind.timeAt((step + .001) / steps), to = kind.timeAt((step + .999) / steps);
        expect(from, to, reason: '${kind.name} $step');
        expect((from * steps).floor(), step, reason: '${kind.name} $step');
      }
      expect(kind.timeAt(1), kind.timeAt(0), reason: kind.name);
    }
    // Every frame drawn like an effect is listed in the menu, and none of them is a background.
    final listed = {for (final (_, picks) in CardParts.frameGroups) for (final p in picks) p.id};
    for (final s in CardParts.frames.where((s) => s.edge != FrameKind.line && s.edge != FrameKind.pixel)) {
      expect(listed, contains(s.id));
      expect(CardParts.backgrounds.map((b) => b.id), isNot(contains(s.id)));
    }
  });

  test('a customised card is saved by the name older apps know when it matches one', () {
    expect(CardParts.of('neon').id, 'neon');
    expect(CardParts.of(null).id, null);
    expect(CardParts.of('custom-ff5f6d-ffc371').id, 'custom-ff5f6d-ffc371');
    expect(const CardParts(colours: 'midnight').id, 'midnight');
    final mixed = CardParts.of('neon').copyWith(colours: 'custom', gradient: (0x112233, 0x445566), decor: CardDecor.snow);
    expect(mixed.id, 'mix_112233-445566_neon_snow');
    final back = CardParts.of(mixed.id);
    expect((back.colours, back.gradient, back.frame, back.decor), ('custom', (0x112233, 0x445566), 'neon', CardDecor.snow));
    final style = cardStyleOf('mix_candy-cane_royal-flush_lightning');
    expect(style.colors, cardStyleOf('candy-cane').colors);
    expect(style.frame, cardStyleOf('royal-flush').frame);
    expect(style.decor, CardDecor.lightning);
    expect(CardParts.of('mix_plain_none_none').id, null);
    expect(cardStyleOf('mix_what_ever_this').plain, true);
  });

  test('the Customise menu lists each look once, under a name of its own', () {
    final colours = [for (final (_, picks) in CardParts.colourGroups) ...picks];
    final frames = [for (final (_, picks) in CardParts.frameGroups) ...picks];
    final effects = [for (final (_, effects) in CardParts.effectGroups) ...effects];
    for (final picks in [colours, frames]) {
      expect({for (final p in picks) p.id}.length, picks.length);
      expect({for (final p in picks) p.name}.length, picks.length);
    }
    expect(effects.toSet(), CardDecor.values.toSet());
    expect(effects.length, CardDecor.values.length);
    // Every listed one is a real background or frame, and every one left out opens on a listed one.
    final colourIds = {for (final p in colours) p.id}, frameIds = {for (final p in frames) p.id};
    expect(colourIds.difference({for (final s in CardParts.backgrounds) s.id, CardParts.customColours}), isEmpty);
    expect(frameIds.difference({for (final s in CardParts.frames) s.id, CardParts.noFrame}), isEmpty);
    for (final s in CardParts.backgrounds) {
      expect(colourIds, contains(CardParts(colours: s.id).listed.colours), reason: s.id);
    }
    for (final s in CardParts.frames) {
      expect(frameIds, contains(CardParts(frame: s.id).listed.frame), reason: s.id);
    }
    // The Christmas style's frame is the gold one: it's listed as Gold, once.
    expect(CardParts.of('christmas').listed.frame, 'gold');
    expect(frames.where((p) => p.name.contains('Christmas')), isEmpty);
  });

  testWidgets('a card the menu lists differently stays as saved until something is changed', (tester) async {
    tester.view.physicalSize = const Size(1200, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    String? saved = 'nothing yet';
    await tester.pumpWidget(profileScope(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => saved = await customiseCard(context, start: 'christmas', banner: const Color(0xFF336699)),
            child: const Text('open'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('RED AND PURPLE'), findsOneWidget);
    expect(find.text('Christmas'), findsNothing);
    await tester.tap(find.text('Save'));
    await tester.pump(const Duration(seconds: 1));
    expect(saved, 'christmas');
    await tester.tap(find.text('open'));
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.text('Forest'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Save'));
    await tester.pump(const Duration(seconds: 1));
    expect(saved, 'mix_forest_gold_lights');
  });

  testWidgets('the Customise menu goes colours, frame, effect and saves what was picked', (tester) async {
    tester.view.physicalSize = const Size(1200, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    String? saved = 'nothing yet';
    await tester.pumpWidget(profileScope(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => saved = await customiseCard(context, start: 'neon', banner: const Color(0xFF336699)),
            child: const Text('open'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.text('Custom gradient'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Top'), findsOneWidget);
    await tester.tap(find.text('Next'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Gold'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Next'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Snow'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Save'));
    await tester.pump(const Duration(seconds: 1));
    expect(saved, 'mix_ff5f6d-ffc371_gold_snow');
  });

  test('a white card stays white and gets dark words; coloured ones are shaded as before', () {
    final white = customCardStyle(0xFFFFFF, 0xFFFFFF);
    expect(white.background(Colors.black), [const Color(0xFFFFFFFF), const Color(0xFFFFFFFF)]);
    expect(white.light(Colors.black), isTrue);
    final yellow = customCardStyle(0xFDE68A, 0xFDE68A);
    expect(yellow.light(Colors.black), isFalse);
    expect(yellow.background(Colors.black)!.first, isNot(const Color(0xFFFDE68A)));
    final banner = cardStyleOf('banner');
    expect(banner.light(Colors.white), isTrue);
    expect(banner.background(Colors.white)!.first, Colors.white);
    expect(banner.light(const Color(0xFF8AA8FF)), isFalse);
    expect(cardStyleOf(null).light(Colors.white), isFalse);
  });

  testWidgets('words on a white card are dark', (tester) async {
    late Color shown;
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: Material(
          child: StyledCard(
            style: customCardStyle(0xFFFFFF, 0xEEF0F4),
            banner: Colors.black,
            blur: false,
            child: Builder(builder: (context) {
              shown = DefaultTextStyle.of(context).style.color!;
              return const Text('About me');
            }),
          ),
        ),
      ),
    );
    expect(shown.computeLuminance(), lessThan(.1));
  });
}
