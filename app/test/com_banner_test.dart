import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:destinova/ui/card_styles.dart';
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tearDown(trimCardLayers);
  final all = [...newComBanners, ...cardComBanners];

  test('every COM card has its banner, and no two banners share an id', () {
    expect({for (final b in all) b.id}, hasLength(all.length));
    expect(cardComBanners.map((b) => b.id), upcomingComCardStyles.map((s) => s.id));
    expect(newComBanners.any((b) => allCardStyles.any((s) => s.id == b.id)), isFalse);
    for (final b in all) {
      // Words in its accent have to be readable on the dark below it.
      expect(b.accent.computeLuminance() - b.shade.computeLuminance(), greaterThan(.18), reason: b.id);
    }
  });

  testWidgets('every banner fills a wide window and a phone, and its loop has no seam', (tester) async {
    await tester.runAsync(() async {
      for (final banner in all) {
        for (final size in [const Size(680, 100), const Size(300, 100)]) {
          // The first pictures also make the kept artwork.
          for (int i = 0; i < 2; i++) {
            await _draw(banner, size, 0);
          }
          final start = await _draw(banner, size, 0);
          for (int i = 3; i < start.length; i += 4) {
            if (start[i] != 255) fail('${banner.id} leaves a hole at $size');
          }
          // One moves a step at a time, as old games do, and the other's lightning strikes as its loop starts.
          if (const {'insert-coin', 'com-storm'}.contains(banner.id)) continue;
          final end = await _draw(banner, size, 1 - 1e-7);
          var off = 0;
          for (int i = 0; i < start.length; i++) {
            off += (start[i] - end[i]).abs();
          }
          expect(off / start.length, lessThan(.4), reason: '${banner.id} jumps at $size');
        }
      }
    });
  });

  test('a profile shows the banner picked, else its card’s, else one that stays theirs', () {
    expect(comBannerOf('sigil', cardStyle: 'com-tide', player: 'a').id, 'sigil');
    expect(comBannerOf(null, cardStyle: 'com-tide', player: 'a').id, 'com-tide');
    expect(comBannerOf('from-a-newer-app', cardStyle: 'com-tide', player: 'a').id, 'com-tide');
    final own = comBannerOf(null, player: 'a');
    expect(newComBanners, contains(own));
    expect(comBannerOf(null, cardStyle: 'ocean', player: 'a').id, own.id);
    expect({for (int i = 0; i < 200; i++) comBannerOf(null, player: 'player$i').id}.length, greaterThan(7));
  });
}
