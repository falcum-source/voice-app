import 'dart:io';
import 'dart:ui' as ui;

import 'package:destinova/ui/card_styles.dart';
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tearDown(trimCardLayers);
  final everyone = [...newComBanners, ...moreComBanners];
  final all = [...everyone, ...cardComBanners, ...styleComBanners];

  test('every card has its banner, and no two banners share an id', () {
    expect({for (final b in all) b.id}, hasLength(all.length));
    expect(everyone, hasLength(116));
    expect(cardComBanners.map((b) => b.id), upcomingComCardStyles.map((s) => s.id));
    // Those of batch claude-2 are made of the banners themselves.
    expect(
      {for (final b in styleComBanners) b.id},
      {
        for (final s in allCardStyles)
          if (!const {'COM', 'claude-2'}.contains(cardBatchOf(s.id))) s.id,
      },
    );
    expect(everyone.any((b) => b.style != null || allCardStyles.any((s) => s.id == b.id)), isFalse);
    expect({for (final b in everyone) b.name.toLowerCase()}, hasLength(everyone.length));
    for (final b in all) {
      expect(b.id, matches(RegExp(r'^[a-z0-9][a-z0-9-]{0,47}$')));
      // Words in its accent have to be readable on the dark below it.
      expect(b.accent.computeLuminance() - b.shade.computeLuminance(), greaterThan(.18), reason: b.id);
    }
  });

  test('every banner for everyone is of one kind', () {
    final listed = [for (final kind in ComBannerKind.values) ...comBannersOf(kind)];
    expect(listed, hasLength(everyone.length));
    expect(listed.toSet(), everyone.toSet());
    for (final kind in ComBannerKind.values) {
      expect(comBannersOf(kind).length, greaterThan(5), reason: kind.name);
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

  test('a profile shows the banner picked, else its card’s, else one that stays theirs', () {
    expect(comBannerOf('sigil', cardStyle: 'com-tide', player: 'a').id, 'sigil');
    expect(comBannerOf('gas-station', cardStyle: 'com-tide', player: 'a').id, 'gas-station');
    expect(comBannerOf(null, cardStyle: 'com-tide', player: 'a').id, 'com-tide');
    expect(comBannerOf('from-a-newer-app', cardStyle: 'com-tide', player: 'a').id, 'com-tide');
    expect(comBannerOf(null, cardStyle: 'ocean', player: 'a').id, 'ocean');
    // One of batch claude-2 goes with the banner it's made of, a mix with its colours' or its frame's.
    expect(comBannerOf(null, cardStyle: 'claude2-gas-station', player: 'a').id, 'gas-station');
    expect(comBannerOf(null, cardStyle: 'mix_ocean_gold_none', player: 'a').id, 'ocean');
    expect(comBannerOf(null, cardStyle: 'mix_plain_gold_none', player: 'a').id, 'gold');
    expect(comBannerOf(null, cardStyle: 'custom-102030-405060', player: 'a').id, 'custom');
    final own = comBannerOf(null, player: 'a');
    expect(newComBanners, contains(own));
    for (final style in ['plain', 'banner', 'from-a-newer-app']) {
      expect(comBannerOf(null, cardStyle: style, player: 'a').id, own.id);
    }
    expect({for (int i = 0; i < 200; i++) comBannerOf(null, player: 'player$i').id}.length, greaterThan(7));
  });
}

/// These start again with a jump on purpose: games that move a step at a time, blinking lights, flashes, lightning.
const _jumps = {
  'insert-coin', 'pixel-dungeon', 'pixel-racer', 'pixel-farm', 'pixel-space', 'pixel-dragon', 'glitch', 'ten-seconds', //
  'night-vision', 'com-storm', 'jackpot', 'crackleedge', 'claude1-cursed-aura', 'claude1-drop-zone', 'claude1-fire-wave',
  'claude1-impact-frame', 'claude1-neon-dagger', 'claude1-outbreak', 'claude1-pixel-quest', 'claude1-rgb-room',
  'claude1-spellbook', 'claude1-spirit-burst', 'claude1-vegas-nights', 'claude1-void-shatter',
};
