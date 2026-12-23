// Settings → Profile shows thirty-odd moving card samples: ones scrolled out of sight must not keep redrawing.
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:destinova/card_access.dart';
import 'package:destinova/ui/card_customiser.dart';
import 'package:destinova/ui/card_styles.dart';

import 'profile_scope.dart';

void main() {
  // Samples read paintings too: the next test starts without them.
  tearDown(trimCardLayers);

  testWidgets('long card names fit on one line and keep the same tile height', (tester) async {
    double? height;
    for (final name in ['Magma', 'Thunderhead', 'Cursed blade', 'Necromancer']) {
      await tester.pumpWidget(
        MaterialApp(
          home: Material(
            child: Center(
              child: CardStyleSample(
                still: true,
                style: cardStyles.first,
                label: name,
                banner: Colors.blue,
                selected: false,
                onTap: () {},
              ),
            ),
          ),
        ),
      );
      final tile = tester.getRect(find.byType(CardStyleSample));
      height ??= tile.height;
      expect(tile.height, height);
      final text = find.text(name);
      expect(tester.widget<Text>(text).maxLines, 1);
      expect(tester.getTopLeft(text).dx, greaterThanOrEqualTo(tile.left - 0.01));
      expect(tester.getBottomRight(text).dx, lessThanOrEqualTo(tile.right + 0.01));
    }
  });

  testWidgets('the pixel frame follows changes to size, corners and colours on the same card', (tester) async {
    final key = GlobalKey();
    for (final (width, radius, color) in [
      (160, 0.0, Colors.red),
      (160, 18.0, Colors.red),
      (192, 18.0, Colors.blue),
      (160, 0.0, Colors.green),
    ]) {
      await tester.pumpWidget(MaterialApp(
        home: Center(
          child: RepaintBoundary(
            key: key,
            child: StyledCard(
              style: CardStyle('test', 'Test', frame: [color], edge: FrameKind.pixel),
              banner: Colors.black,
              radius: radius,
              blur: false,
              child: SizedBox(width: width.toDouble(), height: 140),
            ),
          ),
        ),
      ));
      final boundary = key.currentContext!.findRenderObject() as RenderRepaintBoundary;
      final data = await tester.runAsync(() async {
        final image = await boundary.toImage();
        final bytes = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
        image.dispose();
        return bytes!;
      });
      final edge = (70 * width + width - 1) * 4;
      expect(data!.getUint8(3), radius == 0 ? 255 : 0);
      expect(data.getUint32(edge), ((color.toARGB32() & 0xFFFFFF) << 8) | 255);
    }
  });

  testWidgets('only the frame spills outside the rounded card', (tester) async {
    for (final frame in [null, 'neon', 'glowedge-purple', 'blazeedge']) {
      final key = GlobalKey();
      await tester.pumpWidget(
        MaterialApp(
          home: Center(
            child: RepaintBoundary(
              key: key,
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: StyledCard(
                  style: CardParts(frame: frame).style,
                  banner: Colors.red,
                  blur: false,
                  child: Container(width: 240, height: 160, color: Colors.red),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.getSize(find.byType(StyledCard)), const Size(240, 160));
      final boundary = key.currentContext!.findRenderObject() as RenderRepaintBoundary;
      final data = await tester.runAsync(() async {
        final image = await boundary.toImage();
        final bytes = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
        image.dispose();
        return bytes!;
      });
      int alpha(int x, int y) => data!.getUint8((y * 304 + x) * 4 + 3);
      expect(alpha(152, 112), 255);
      if (frame == 'neon' || frame == 'glowedge-purple') {
        // Sample the median across the edge so moving lights and petals do not skew the fade.
        final fade = <int>[];
        for (var y = 31; y >= 16; y--) {
          final row = [for (var x = 56; x < 248; x++) alpha(x, y)]..sort();
          fade.add(row[row.length ~/ 2]);
        }
        expect(fade.toSet().length, greaterThan(10), reason: '$frame: $fade');
        expect(fade.last, lessThan(5));
      }
      if (frame == null) {
        expect(alpha(32, 32), 0);
        expect(alpha(152, 28), 0);
      } else {
        expect([for (var x = 56; x < 248; x++) alpha(x, 28)], contains(greaterThan(5)), reason: frame);
      }
    }
  });

  test('legacy colours keep their exact IDs and every new tint round trips', () {
    for (final (id, effect, tint) in [
      ('glowpurple', CardDecor.glow, CardTint.purple),
      ('glowblue', CardDecor.glow, CardTint.blue),
      ('glowgreen', CardDecor.glow, CardTint.green),
      ('glowpink', CardDecor.glow, CardTint.pink),
      ('glowgold', CardDecor.glow, CardTint.gold),
      ('darkflame', CardDecor.darkflame, CardTint.white),
      ('darkflameblue', CardDecor.darkflame, CardTint.blue),
      ('darkflamered', CardDecor.darkflame, CardTint.red),
      ('darkflamepurple', CardDecor.darkflame, CardTint.purple),
      ('waterdragon', CardDecor.dragon, CardTint.blue),
      ('firedragon', CardDecor.dragon, CardTint.orange),
      ('thunderdragon', CardDecor.dragon, CardTint.purple),
    ]) {
      final saved = 'mix_midnight_darkedge-purple_$id';
      final parts = CardParts.of(saved).listed;
      expect((parts.decor, parts.tint, parts.id), (effect, tint, saved));
      expect(parts.copyWith(colours: 'forest').id, 'mix_forest_darkedge-purple_$id');
    }

    for (final effect in CardDecor.values.where((d) => d.defaultTint != null)) {
      for (final tint in CardTint.values) {
        final parts = CardParts(
          colours: 'custom',
          gradient: (0x123456, 0xabcdef),
          frame: 'glowedge-purple',
          decor: effect,
          tint: tint,
        );
        expect(parts.id, matches(RegExp(r'^[a-z0-9_-]{1,64}$')));
        final back = cardStyleOf(parts.id);
        expect((back.decor, back.tint), (effect, tint), reason: parts.id);
      }
    }
    for (final family in ['glowedge-purple', 'darkedge', 'copper']) {
      for (final id in CardParts.frameVariants(family)) {
        final saved = 'mix_midnight_${id}_glowcyan';
        final parts = CardParts.of(saved).listed;
        expect((parts.frameFamily, parts.frame, parts.id), (family, id, saved));
        expect(parts.style.frame, isNotNull);
      }
    }
  });

  testWidgets('frame and effect palettes save independently on a phone', (tester) async {
    tester.view.physicalSize = const Size(390, 740);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    String? saved = 'mix_midnight_darkedge-purple_glowgreen';
    await tester.pumpWidget(
      profileScope(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () async =>
                  saved = await customiseCard(context, start: saved, banner: const Color(0xFF336699)),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    Future<void> tap(Finder target) async {
      await tester.tap(target);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();
    }

    await tap(find.text('open'));
    await tap(find.text('Next'));
    expect(find.text('Dark flames colour'), findsOneWidget);
    await tap(find.bySemanticsLabel('Mint'));
    await tap(find.text('Next'));
    // Below the choices on screen, which are the only ones made.
    await tester.scrollUntilVisible(find.text('Glow'), 60, scrollable: find.byType(Scrollable).last);
    expect(find.text('Glow'), findsOneWidget);
    expect(find.text('Glow colour'), findsOneWidget);
    await tap(find.bySemanticsLabel('Rose'));
    await tap(find.text('Save'));
    expect(saved, 'mix_midnight_darkedge-mint_glowrose');
  });

  testWidgets('owners and admins find every new batch under Full cards, after the parts, and can pick one', (
    tester,
  ) async {
    CardAccess.take({'all': true});
    addTearDown(CardAccess.clear);
    String? saved;
    await tester.pumpWidget(
      profileScope(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () async => saved = await customiseCard(context, start: null, banner: const Color(0xFF336699)),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pump(const Duration(seconds: 1));
    // Not first: the colours step has none of them, and no batch is named after whoever made it.
    expect(find.textContaining('UNRELEASED'), findsNothing);
    await tester.tap(find.text('4. Full cards'));
    await tester.pump(const Duration(seconds: 1));
    for (final (i, batch) in upcomingCardBatches.keys.indexed) {
      expect(find.text('UNRELEASED SET ${i + 1} (HIDDEN FROM OTHERS)'), findsOneWidget, reason: batch);
      expect(find.textContaining(batch.toUpperCase()), findsNothing);
    }
    final first = upcomingCardBatches.values.first.first;
    await tester.tap(find.text(first.name).first);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Save'));
    await tester.pump(const Duration(seconds: 1));
    expect(saved, first.id);
  });

  testWidgets('a frame or effect picked after a full card starts from the plain card, so it saves', (tester) async {
    CardAccess.take({'all': true});
    addTearDown(CardAccess.clear);
    final full = upcomingCardBatches.values.first.first;
    final frame = [
      for (final (_, picks) in CardParts.frameGroups)
        for (final p in picks)
          if (p.id != CardParts.noFrame && cardStyleShown(p.id)) p,
    ].first;
    String? saved;
    await tester.pumpWidget(
      profileScope(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () async =>
                  saved = await customiseCard(context, start: full.id, banner: const Color(0xFF336699)),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.text('2. Frame'));
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.text(frame.name).first);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Save'));
    await tester.pump(const Duration(seconds: 1));
    expect(saved, isNotNull);
    expect(saved, matches(RegExp(r'^[a-z0-9_-]{1,64}$')));
    expect(saved, isNot(contains(full.id)));
  });

  test('each menu choice survives saving within the server style limit', () {
    final ids = cardStyles.map((style) => style.id).toSet();
    expect(ids.length, cardStyles.length);
    final valid = RegExp(r'^[a-z0-9_-]{1,64}$');
    void check(CardParts parts) {
      final id = parts.id!;
      expect(id, matches(valid));
      final saved = CardParts.of(id);
      expect((saved.colours, saved.frame, saved.decor), (parts.colours, parts.frame, parts.decor), reason: id);
    }

    for (final (_, choices) in CardParts.colourGroups) {
      for (final choice in choices) {
        check(CardParts(colours: choice.id, frame: 'circuit', decor: CardDecor.borealis));
      }
    }
    for (final (_, choices) in CardParts.frameGroups) {
      for (final choice in choices) {
        check(
          CardParts(
            colours: 'nebula',
            frame: choice.id == CardParts.noFrame ? null : choice.id,
            decor: CardDecor.stars,
          ),
        );
      }
    }
    for (final decor in CardDecor.selectable) {
      check(CardParts(colours: 'custom', gradient: (0x123456, 0xabcdef), frame: 'darkedge-purple', decor: decor));
    }
  });

  testWidgets('picker stills paint every effect and frame without running the clock', (tester) async {
    tester.view.physicalSize = const Size(1000, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final styles = [
      for (final decor in CardDecor.selectable) CardParts(colours: 'midnight', decor: decor).style,
      ...CardParts.frames,
    ];
    await tester.pumpWidget(
      MaterialApp(
        home: Material(
          child: Wrap(
            children: [
              for (final style in styles)
                CardStyleSample(still: true, style: style, banner: Colors.blue, selected: false, onTap: () {}),
            ],
          ),
        ),
      ),
    );
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(CardStyleSample), findsNWidgets(styles.length));
    expect(find.byType(StyledCard), findsNothing);
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('samples move only on screen', (tester) async {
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
    await tester.pump();
    expect(tester.binding.hasScheduledFrame, isFalse);
    await tester.drag(find.byType(SingleChildScrollView), const Offset(0, -3000));
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(tester.binding.hasScheduledFrame, isTrue);
  });

  // An effect behind the card's text is drawn over the banner too. It was drawn over the whole card there, so the
  // top half of the profile picture (which overlaps the banner) was under the flames.
  testWidgets('an effect over the banner stays under the profile picture and lets clicks through', (tester) async {
    // (An effect with a layer in front of the card passes over the picture on purpose; its clicks are checked in
    // card_upcoming_claude1_test.dart.)
    for (final decor in CardDecor.values.where((d) => d.behind && !d.front)) {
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
                      Positioned(
                        left: 10,
                        top: 110,
                        child: Container(width: 80, height: 80, color: const Color(0xFFFF0000)),
                      ),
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
        expect(
          [pixels!.getUint8(i), pixels.getUint8(i + 1), pixels.getUint8(i + 2)],
          [255, 0, 0],
          reason: '${decor.name} at $at',
        );
      }
    }
    // The paintings some of them are drawn with stay for a minute.
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 61));
  });

  testWidgets('a full scene plays over the banner once, then fades so the banner shows', (tester) async {
    expect(CardDecor.gpt1ThornOath.scene, isTrue);
    expect(CardDecor.fire.scene, isFalse);
    final key = GlobalKey();
    Future<void> showCard({bool keep = false}) => tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: RepaintBoundary(
            key: key,
            child: SizedBox(
              width: 300,
              height: 400,
              child: StyledCard(
                style: CardParts(colours: 'midnight', decor: CardDecor.gpt1ThornOath).style,
                banner: const Color(0xFF336699),
                blur: false,
                child: Stack(
                  children: [CardEffectOver(keepScene: keep, child: Container(height: 150, color: const Color(0xFF336699)))],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await showCard();
    Future<List<int>> banner() async {
      final boundary = key.currentContext!.findRenderObject() as RenderRepaintBoundary;
      final pixels = await tester.runAsync(() async {
        final image = await boundary.toImage();
        final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
        image.dispose();
        return data!;
      });
      final i = (60 * 300 + 150) * 4;
      return [pixels!.getUint8(i), pixels.getUint8(i + 1), pixels.getUint8(i + 2)];
    }

    await tester.pump(const Duration(milliseconds: 200));
    expect(await banner(), isNot([0x33, 0x66, 0x99]), reason: 'the scene first plays over the banner');
    await tester.pump(CardEffectOver.sceneShown);
    final overlay = find.descendant(of: find.byType(CardEffectOver), matching: find.byType(FadeTransition));
    final fade = tester.widget<FadeTransition>(overlay);
    await tester.pump(CardEffectOver.sceneFade ~/ 2);
    expect(tester.widget(overlay), same(fade));
    expect(fade.opacity.value, closeTo(.5, .01));
    await tester.pump(CardEffectOver.sceneFade ~/ 2 + const Duration(milliseconds: 100));
    expect(overlay, findsNothing);
    expect(await banner(), [0x33, 0x66, 0x99], reason: 'then the banner shows');

    await showCard(keep: true);
    await tester.pump(CardEffectOver.sceneShown);
    await tester.pump(CardEffectOver.sceneFade);
    expect(overlay, findsNothing);
    expect(await banner(), isNot([0x33, 0x66, 0x99]), reason: 'the scene stays visible when pinned');

    await showCard();
    expect(overlay, findsOneWidget);
    await tester.pump(CardEffectOver.sceneShown);
    await tester.pump(CardEffectOver.sceneFade);
    expect(await banner(), [0x33, 0x66, 0x99]);
  });

  testWidgets('continuous effects and frames advance on consecutive 60 Hz ticks', (tester) async {
    final styles = [
      // Opening animations settle, and Shootout has pauses between shots.
      for (final d in CardDecor.values)
        if (d != CardDecor.none && d != CardDecor.bullets && d.opening == null)
          CardParts(colours: 'midnight', decor: d),
      for (final frame in CardParts.frames)
        if (frame.turning) CardParts(colours: 'midnight', frame: frame.id),
    ];
    for (final parts in styles) {
      final key = GlobalKey();
      await tester.pumpWidget(
        MaterialApp(
          home: Center(
            child: RepaintBoundary(
              key: key,
              child: StyledCard(
                style: parts.style,
                banner: Colors.blue,
                blur: false,
                child: const SizedBox(width: 160, height: 190),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      final boundary = key.currentContext!.findRenderObject() as RenderRepaintBoundary;
      List<int>? previous;
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(microseconds: 16667));
        final pixels = await tester.runAsync(() async {
          final image = await boundary.toImage();
          final data = await image.toByteData();
          image.dispose();
          return data!.buffer.asUint8List();
        });
        expect(pixels, isNotNull);
        if (previous != null) expect(listEquals(previous, pixels), isFalse, reason: parts.id);
        previous = pixels;
      }
    }
    // The paintings some of them are drawn with stay for a minute.
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 61));
  });

  test('all decorative frames are listed separately from backgrounds', () {
    // Every frame drawn like an effect is listed in the menu, and none of them is a background.
    final listed = {
      for (final (_, picks) in CardParts.frameGroups)
        for (final p in picks) p.id,
    };
    for (final s in CardParts.frames.where((s) => s.edge != FrameKind.line && s.edge != FrameKind.pixel)) {
      expect(listed, contains(CardParts(frame: s.id).frameFamily));
      expect(CardParts.backgrounds.map((b) => b.id), isNot(contains(s.id)));
    }
  });

  test('a customised card is saved by the name older apps know when it matches one', () {
    expect(CardParts.of('neon').id, 'neon');
    expect(CardParts.of(null).id, null);
    expect(CardParts.of('custom-ff5f6d-ffc371').id, 'custom-ff5f6d-ffc371');
    expect(const CardParts(colours: 'midnight').id, 'midnight');
    final mixed = CardParts.of('neon')
        .copyWith(colours: 'custom', gradient: (0x112233, 0x445566), decor: CardDecor.snow);
    expect(mixed.id, 'mix_112233-445566_neon_snow');
    final back = CardParts.of(mixed.id);
    expect(
      (back.colours, back.gradient, back.frame, back.decor),
      ('custom', (0x112233, 0x445566), 'neon', CardDecor.snow),
    );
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
    expect(effects.toSet(), CardDecor.selectable.toSet());
    expect(effects.length, CardDecor.selectable.length);
    // Every listed one is a real background or frame, and every one left out opens on a listed one.
    final colourIds = {for (final p in colours) p.id}, frameIds = {for (final p in frames) p.id};
    expect(colourIds.difference({for (final s in CardParts.backgrounds) s.id, CardParts.customColours}), isEmpty);
    expect(frameIds.difference({for (final s in CardParts.frames) s.id, CardParts.noFrame}), isEmpty);
    for (final s in CardParts.backgrounds) {
      expect(colourIds, contains(CardParts(colours: s.id).listed.colours), reason: s.id);
    }
    for (final s in CardParts.frames) {
      expect(frameIds, contains(CardParts(frame: s.id).listed.frameFamily), reason: s.id);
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
      profileScope(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () async =>
                  saved = await customiseCard(context, start: 'christmas', banner: const Color(0xFF336699)),
              child: const Text('open'),
            ),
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
      profileScope(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () async =>
                  saved = await customiseCard(context, start: 'neon', banner: const Color(0xFF336699)),
              child: const Text('open'),
            ),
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
            child: Builder(
              builder: (context) {
                shown = DefaultTextStyle.of(context).style.color!;
                return const Text('About me');
              },
            ),
          ),
        ),
      ),
    );
    expect(shown.computeLuminance(), lessThan(.1));
  });
}
