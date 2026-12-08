import 'dart:ui' as ui;

import 'package:destinova/avatars.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('an emoji picture loses its see-through edges and is made square', (tester) async {
    await tester.runAsync(() async {
      // 100×100, see-through but for a 20×10 block.
      final recorder = ui.PictureRecorder();
      ui.Canvas(recorder).drawRect(const Rect.fromLTWH(30, 40, 20, 10), ui.Paint()..color = const Color(0xFFFF0000));
      final source = await recorder.endRecording().toImage(100, 100);
      final png = (await source.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
      final out = await emojiPicture(png);
      final codec = await ui.instantiateImageCodec(out);
      final image = (await codec.getNextFrame()).image;
      expect((image.width, image.height), (20, 20));
      final pixels = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
      expect(pixels.getUint8((2 * 20 + 10) * 4 + 3), 0, reason: 'the padding is see-through');
      expect(pixels.getUint8((10 * 20 + 10) * 4 + 3), 255, reason: 'the block is in the middle');
    });
  });
}
