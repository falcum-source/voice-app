import 'dart:io';
import 'dart:ui' as ui;

import 'package:destinova/ui/card_styles.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart' show RenderCustomPaint, RenderRepaintBoundary, debugOnProfilePaint;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Future<Uint8List> _draw(ComBanner banner, Size size, double time) async {
  final recorder = ui.PictureRecorder();
  paintComBanner(Canvas(recorder), size, banner, time);
  final picture = recorder.endRecording();
  final image = await picture.toImage(size.width.round(), size.height.round());
  final data = await image.toByteData();
  image.dispose();
  picture.dispose();
  return data!.buffer.asUint8List();
}

/// What's on screen of the boundary with [key], in pixels.
Future<Uint8List> _shot(WidgetTester tester, GlobalKey key) async => (await tester.runAsync(() async {
  final image = await (key.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage(
    pixelRatio: tester.view.devicePixelRatio,
  );
  final data = await image.toByteData();
  image.dispose();
  return data!.buffer.asUint8List();
}))!;

/// How far the two pictures are apart where they differ most, over patches of 10 by 10: edges that fall a little
/// differently don't count, a missing piece does.
double _worstPatch(Uint8List a, Uint8List b, Size size) {
  const n = 10;
  final width = size.width.round(), height = size.height.round();
  var worst = 0.0;
  for (int top = 0; top + n <= height; top += n) {
    for (int left = 0; left + n <= width; left += n) {
      final off = [0, 0, 0];
      for (int y = top; y < top + n; y++) {
        for (int i = (y * width + left) * 4, x = 0; x < n; x++, i += 4) {
          off[0] += a[i] - b[i];
          off[1] += a[i + 1] - b[i + 1];
          off[2] += a[i + 2] - b[i + 2];
        }
      }
      final sum = off.fold(0, (sum, v) => sum + v.abs()) / (n * n);
      if (sum > worst) worst = sum;
    }
  }
  return worst;
}

/// Takes what's on screen away. A minute later nothing of the paintings is left.
Future<void> _gone(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 61));
  expect(comPaintingBytes, 0);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tearDown(trimCardLayers);
  final scenes = [...newComBanners, ...moreComBanners];
  final all = [...scenes, ...cardComBanners, ...styleComBanners, plainComBanner];

  test('every card has its banner, and no two banners share an id', () {
    expect({for (final b in all) b.id}, hasLength(all.length));
    expect(scenes, hasLength(141));
    expect(cardComBanners.map((b) => b.id), upcomingComCardStyles.map((s) => s.id));
    // Those of batch claude-2 are made of the banners themselves.
    expect(
      {for (final b in styleComBanners) b.id},
      {
        for (final s in allCardStyles)
          if (!const {'COM', 'claude-2'}.contains(cardBatchOf(s.id))) s.id,
      },
    );
    expect(scenes.any((b) => b.style != null || allCardStyles.any((s) => s.id == b.id)), isFalse);
    expect({for (final b in scenes) b.name.toLowerCase()}, hasLength(scenes.length));
    // Each belongs to a card: nobody has one without it.
    for (final b in all) {
      if (b != plainComBanner) expect(allCardStyles.any((s) => s.id == b.card), isTrue, reason: b.id);
      expect(b.id, matches(RegExp(r'^[a-z0-9][a-z0-9-]{0,47}$')));
      // Words in its accent have to be readable on the dark below it.
      expect(b.accent.computeLuminance() - b.shade.computeLuminance(), greaterThan(.18), reason: b.id);
    }
  });

  test('every scene is of one kind', () {
    final listed = [for (final kind in ComBannerKind.values) ...comBannersOf(kind)];
    expect(listed, hasLength(scenes.length));
    expect(listed.toSet(), scenes.toSet());
    for (final kind in ComBannerKind.values) {
      expect(comBannersOf(kind).length, greaterThan(4), reason: kind.name);
    }
  });

  // They all take a while: in parts, so one that hangs shows which.
  const parts = 6;
  for (int part = 0; part < parts; part++) {
    testWidgets('banners fill a window and a phone, loop without a seam and keep their pictures whole ($part)', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.runAsync(() async {
        final font = FontLoader('Inter');
        for (final name in ['Inter-Regular', 'Inter-Bold', 'Inter-ExtraBold']) {
          font.addFont(File('assets/fonts/$name.ttf').readAsBytes().then(ByteData.sublistView));
        }
        await font.load();
        final wrong = <String>[];
        for (int n = part; n < all.length; n += parts) {
          final banner = all[n];
          for (final size in [const Size(1020, 150), const Size(420, 140)]) {
            trimCardLayers();
            await readComPaintings(banner);
            final drawn = await _draw(banner, size, 0);
            for (int i = 3; i < drawn.length; i += 4) {
              if (drawn[i] == 255) continue;
              wrong.add('${banner.id} leaves a hole at $size');
              break;
            }
            // Drawn a few times, its still parts come from kept pictures.
            for (int i = 0; i < 2; i++) {
              await _draw(banner, size, 0);
            }
            final start = await _draw(banner, size, 0);
            final lost = _worstPatch(drawn, start, size);
            if (lost > 34) wrong.add('${banner.id} loses a piece at $size: ${lost.round()}');
            if (_jumps.contains(banner.id)) continue;
            final end = await _draw(banner, size, 1 - 1e-7);
            var off = 0;
            for (int i = 0; i < start.length; i++) {
              off += (start[i] - end[i]).abs();
            }
            final jump = off / start.length;
            if (jump > .6) wrong.add('${banner.id} jumps at $size: ${jump.toStringAsFixed(2)}');
          }
        }
        expect(wrong, isEmpty);
      });
    });
  }

  testWidgets('what changes size as it moves is not kept as a picture of every size', (tester) async {
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    // Each moment twice: a picture is made the second time it's asked for.
    int loop(ComBanner banner, double shift) {
      const steps = 8;
      for (int i = 0; i < steps * 2; i++) {
        final recorder = ui.PictureRecorder();
        paintComBanner(Canvas(recorder), const Size(390, 130), banner, (i % steps + shift) / steps);
        recorder.endRecording().dispose();
      }
      return cardLayerBytes;
    }

    final growing = <String>[];
    for (final banner in all) {
      trimCardLayers();
      await tester.runAsync(() => readComPaintings(banner));
      // Some pieces are only there for a part of the loop. After that, other moments have nothing of their own to keep.
      loop(banner, 0);
      final kept = loop(banner, .5), more = loop(banner, .23);
      if (more > kept) growing.add('${banner.id}: ${kept >> 10} KB, then ${more >> 10} KB');
    }
    expect(growing, isEmpty);
  });

  testWidgets('a painted banner waits for its picture in its own colours, then shows it', (tester) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    const size = Size(750, 150);
    final painted = paintedComBanners;
    expect(painted, hasLength(9));
    expect(painted, containsAll(comBannersOf(ComBannerKind.christmas)));
    // Whatever the tests before it read goes a while after the last banner on screen.
    await tester.pumpWidget(ComBannerView(painted.first, still: true));
    await _gone(tester);
    await tester.runAsync(() async {
      for (final banner in painted) {
        // Nothing read yet: no hole, only its colours.
        final waiting = await _draw(banner, size, .12);
        for (int i = 3; i < waiting.length; i += 4) {
          if (waiting[i] != 255) fail('${banner.id} leaves a hole while it waits');
        }
        await readComPaintings(banner);
        final there = await _draw(banner, size, .12);
        expect(_worstPatch(waiting, there, size), greaterThan(60), reason: banner.id);
        // It moves.
        expect(_worstPatch(there, await _draw(banner, size, .4), size), greaterThan(8), reason: banner.id);
      }
    });
    // They stay as long as something's drawn with them.
    await tester.pumpWidget(ComBannerView(painted.first, still: true));
    await tester.pump(const Duration(minutes: 5));
    expect(comPaintingBytes, greaterThan(40 << 20));
    await _gone(tester);
  });

  testWidgets('a painted banner opened again shows its painting in the first frame', (tester) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    const size = Size(750, 150);
    final key = GlobalKey();
    Future<Uint8List> open(ComBanner banner) async {
      await tester.pumpWidget(
        Center(
          child: RepaintBoundary(
            key: key,
            child: SizedBox.fromSize(size: size, child: ComBannerView(banner, still: true)),
          ),
        ),
      );
      return _shot(tester, key);
    }

    final painted = paintedComBanners, banner = painted.firstWhere((b) => b.id == 'rope-bridge');
    await _gone(tester);
    final waiting = await open(banner);
    await tester.runAsync(() => readComPaintings(banner, sample: true));
    await tester.pump();
    final there = await _shot(tester, key), read = comPaintingBytes;
    expect(_worstPatch(waiting, there, size), greaterThan(60));

    // Closed and opened again a little later, as often as you like: nothing is read again.
    for (int i = 0; i < 3; i++) {
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 40));
      expect(comPaintingBytes, read);
      expect(_worstPatch(there, await open(banner), size), lessThan(1));
    }
    // It doesn't go from under a banner on screen, also not when memory is short.
    await tester.pump(const Duration(minutes: 2));
    trimCardLayers();
    expect(comPaintingBytes, read);
    // Short of memory with none on screen, it goes at once.
    await tester.pumpWidget(const SizedBox());
    trimCardLayers();
    expect(comPaintingBytes, 0);

    // Of many banners only the last one's stay, and all of those.
    for (final banner in painted) {
      await open(banner);
      await tester.runAsync(() => readComPaintings(banner, sample: true));
      await tester.pump();
      await tester.pumpWidget(const SizedBox());
      expect(comPaintingBytes, lessThanOrEqualTo(10 << 20), reason: banner.id);
      final before = comPaintingBytes;
      final again = await open(banner);
      expect(comPaintingBytes, before, reason: banner.id);
      await tester.runAsync(() => readComPaintings(banner, sample: true));
      await tester.pump();
      expect(_worstPatch(again, await _shot(tester, key), size), lessThan(1), reason: banner.id);
    }
    await _gone(tester);
  });

  testWidgets('a still sample looks the same each time it comes into sight and keeps no pictures', (tester) async {
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final kept = <String>[], other = <String>[];
    final key = GlobalKey();
    for (final banner in all) {
      Uint8List? first;
      for (int i = 0; i < 3; i++) {
        // Another one stays, as the profile under the picker does: what's kept wouldn't go with the sample.
        await tester.pumpWidget(
          Column(
            children: [
              const SizedBox(width: 10, height: 2, child: ComBannerView(plainComBanner, still: true)),
              RepaintBoundary(
                key: key,
                child: SizedBox(width: 326, height: 65, child: ComBannerView(banner, still: true, key: UniqueKey())),
              ),
            ],
          ),
        );
        if (i == 1) continue;
        final seen = await _shot(tester, key);
        first ??= seen;
        if (!listEquals(first, seen)) other.add(banner.id);
      }
      if (cardLayerBytes > 0) kept.add('${banner.id}: ${cardLayerBytes >> 10} KB');
      trimCardLayers();
    }
    expect(kept, isEmpty);
    expect(other, isEmpty);
    await _gone(tester);
  });

  testWidgets('on a phone a moving list shows its samples as pictures and paints none of them again', (tester) async {
    tester.view
      ..devicePixelRatio = 3
      ..physicalSize = const Size(390 * 3, 700 * 3);
    addTearDown(tester.view.reset);
    final key = GlobalKey();
    Future<Uint8List> list(TargetPlatform platform, double from) async {
      debugDefaultTargetPlatformOverride = platform;
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(
        MaterialApp(
          home: RepaintBoundary(
            key: key,
            child: ListView.builder(
              controller: ScrollController(initialScrollOffset: from),
              itemExtent: 90,
              itemBuilder: (_, i) => Padding(
                padding: const EdgeInsets.all(6),
                child: ComBannerView(scenes[i * 5], still: true),
              ),
              itemCount: 25,
            ),
          ),
        ),
      );
      return _shot(tester, key);
    }

    final views = find.byType(ComBannerView);
    Set<bool> pictures() => {
      for (final w in tester.widgetList<SnapshotWidget>(find.descendant(of: views, matching: find.byType(SnapshotWidget))))
        w.controller.allowSnapshotting,
    };
    Set<String> showing() => {for (final w in tester.widgetList<ComBannerView>(views)) w.banner.id};

    final painted = <String>[];
    debugOnProfilePaint = (object) {
      final creator = object.debugCreator;
      if (object is! RenderCustomPaint || creator is! DebugCreator) return;
      final view = creator.element.findAncestorWidgetOfExactType<ComBannerView>();
      if (view != null) painted.add(view.banner.id);
    };
    try {
      for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
        painted.clear();
        await list(platform, 0);
        final before = showing();
        expect(painted.toSet(), before);
        expect(pictures(), {false});
        painted.clear();
        final finger = await tester.startGesture(const Offset(200, 500));
        for (int i = 0; i < 8; i++) {
          await finger.moveBy(const Offset(0, -25.3));
          await tester.pump(const Duration(milliseconds: 16));
          if (i > 1) expect(pictures(), {true}, reason: 'those that come into sight on the way too');
        }
        expect(painted.toSet().intersection(before), isEmpty);
        final more = painted.length;
        expect(more, greaterThan(0));
        expect(painted.toSet(), hasLength(more));
        await finger.up();
        await tester.pumpAndSettle();
        expect(pictures(), {false});
        expect(painted.toSet().intersection(before), isEmpty);
        expect(painted.toSet(), hasLength(painted.length));
        // At rest it's what it was without the pictures, as on a PC.
        final seen = await _shot(tester, key);
        final at = tester.state<ScrollableState>(find.byType(Scrollable)).position.pixels;
        expect(listEquals(seen, await list(TargetPlatform.windows, at)), isTrue);
        expect(pictures(), isEmpty);
      }
    } finally {
      debugOnProfilePaint = null;
      debugDefaultTargetPlatformOverride = null;
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a painting read while its list moves on a phone shows in the picture too', (tester) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      final banner = paintedComBanners.first, key = GlobalKey();
      const size = Size(750, 150);
      await _gone(tester);
      await tester.pumpWidget(
        MaterialApp(
          home: ListView(
            children: [
              Align(
                child: RepaintBoundary(
                  key: key,
                  child: SizedBox.fromSize(size: size, child: ComBannerView(banner, still: true)),
                ),
              ),
              const SizedBox(height: 2000),
            ],
          ),
        ),
      );
      final finger = await tester.startGesture(const Offset(200, 500));
      await finger.moveBy(const Offset(0, -30));
      await finger.moveBy(const Offset(0, -30));
      await tester.pump();
      final waiting = await _shot(tester, key);
      await tester.runAsync(() => readComPaintings(banner, sample: true));
      await tester.pump();
      expect(_worstPatch(waiting, await _shot(tester, key), size), greaterThan(60));
      await finger.up();
      await _gone(tester);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('a card and a sample that keep still show their picture once it’s read', (tester) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final style = cardStyleOf('claude2-christmas-village');
    final banner = comBannersOf(ComBannerKind.christmas).firstWhere((b) => b.id == 'christmas-village');
    final keys = [GlobalKey(), GlobalKey()];
    await _gone(tester);
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(data: MediaQuery.of(context).copyWith(disableAnimations: true), child: child!),
        home: Material(
          child: Center(
          child: Row(
            children: [
              RepaintBoundary(
                key: keys[0],
                child: SizedBox(
                  width: 340,
                  height: 500,
                  child: StyledCard(
                    style: style,
                    banner: Colors.indigo,
                    blur: false,
                    child: const Align(
                      alignment: Alignment.topCenter,
                      child: CardEffectOver(child: SizedBox(height: 120, width: 340, child: ColoredBox(color: Colors.indigo))),
                    ),
                  ),
                ),
              ),
              RepaintBoundary(
                key: keys[1],
                child: SizedBox(
                  width: 120,
                  height: 140,
                  child: CardStyleSample(style: style, banner: Colors.indigo, selected: false, still: true, onTap: () {}),
                ),
              ),
            ],
          ),
        ),
        ),
      ),
    );
    Future<List<(Uint8List, Size)>> shots() async => (await tester.runAsync(
      () async => [
        for (final key in keys)
          await () async {
            final image = await (key.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage();
            final data = (await image.toByteData())!.buffer.asUint8List();
            final size = Size(image.width.toDouble(), image.height.toDouble());
            image.dispose();
            return (data, size);
          }(),
      ],
    ))!;
    final waiting = await shots();
    await tester.runAsync(() => Future.wait([readComPaintings(banner), readComPaintings(banner, sample: true)]));
    await tester.pump();
    final there = await shots();
    for (final (i, (picture, size)) in there.indexed) {
      expect(_worstPatch(waiting[i].$1, picture, size), greaterThan(60), reason: i == 0 ? 'the card' : 'the sample');
    }
    await _gone(tester);
  });

  testWidgets('small samples of painted cards read the paintings small, and let go of them when they close', (tester) async {
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await _gone(tester);
    final painted = {for (final b in paintedComBanners) 'claude2-${b.id}'};
    await tester.pumpWidget(
      MaterialApp(
        home: Material(
          child: Wrap(
            children: [
              for (final style in allCardStyles)
                if (painted.contains(style.id))
                  CardStyleSample(style: style, banner: Colors.indigo, selected: false, still: true, onTap: () {}),
            ],
          ),
        ),
      ),
    );
    expect(find.byType(CardStyleSample), findsNWidgets(painted.length));
    for (int i = 0; i < 500 && comPaintingBytes < 19000000; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump();
    }
    // (All nine at their full size are 69 MB.)
    expect(comPaintingBytes, inInclusiveRange(19000000, 20 << 20));
    // Nothing else is drawn with them: they go with the samples, all of them a minute later.
    await tester.pumpWidget(const SizedBox());
    expect(comPaintingBytes, lessThanOrEqualTo(10 << 20));
    await tester.pump(const Duration(seconds: 61));
    expect(comPaintingBytes, 0);
  });

  test('a profile shows the banner picked, else the one the server gives, else the plain one', () {
    expect(comBannerOf('sigil', or: 'com-tide').id, 'sigil');
    expect(comBannerOf(null, or: 'com-tide').id, 'com-tide');
    expect(comBannerOf('from-a-newer-app', or: 'ocean').id, 'ocean');
    expect(comBannerOf('from-a-newer-app', or: 'another'), same(plainComBanner));
    expect(comBannerOf(null), same(plainComBanner));
    // Every one the server can name is drawn.
    for (final id in ['gas-station', 'gold', 'custom', 'christmas-village']) {
      expect(comBannerOf(id).id, id);
    }
    expect(scenes, isNot(contains(plainComBanner)));
  });
}

/// These start again with a jump on purpose: games that move a step at a time, blinking lights, flashes, lightning.
const _jumps = {
  'insert-coin', 'pixel-dungeon', 'pixel-racer', 'pixel-farm', 'pixel-space', 'pixel-dragon', 'glitch', 'ten-seconds', //
  'night-vision', 'com-storm', 'jackpot', 'crackleedge', 'claude1-cursed-aura', 'claude1-drop-zone', 'claude1-fire-wave',
  'claude1-impact-frame', 'claude1-neon-dagger', 'claude1-outbreak', 'claude1-pixel-quest', 'claude1-rgb-room',
  'claude1-spellbook', 'claude1-spirit-burst', 'claude1-vegas-nights', 'claude1-void-shatter',
};
