// Settings → Profile shows thirty-odd moving card samples: ones scrolled out of sight must not keep redrawing.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:destinova/ui/card_customiser.dart';
import 'package:destinova/ui/card_styles.dart';

void main() {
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
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => saved = await customiseCard(context, start: 'christmas', banner: const Color(0xFF336699)),
            child: const Text('open'),
          ),
        ),
      ),
    );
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
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => saved = await customiseCard(context, start: 'neon', banner: const Color(0xFF336699)),
            child: const Text('open'),
          ),
        ),
      ),
    );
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
}
