import 'dart:ui' show Rect;

import 'package:destinova/moving_picture.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

void main() {
  test('a moving picture is cropped every frame and keeps moving', () async {
    // 3 frames, 300×100: red on the left, blue on the right; a different green dot in each frame.
    final gif = img.Image(width: 300, height: 100, numChannels: 4);
    for (var f = 0; f < 3; f++) {
      final frame = f == 0 ? gif : img.Image(width: 300, height: 100, numChannels: 4);
      img.fillRect(frame, x1: 0, y1: 0, x2: 149, y2: 99, color: img.ColorRgb8(255, 0, 0));
      img.fillRect(frame, x1: 150, y1: 0, x2: 299, y2: 99, color: img.ColorRgb8(0, 0, 255));
      img.fillRect(frame, x1: 160 + f * 20, y1: 40, x2: 170 + f * 20, y2: 50, color: img.ColorRgb8(0, 255, 0));
      frame.frameDuration = 100;
      if (f > 0) gif.addFrame(frame);
    }
    final bytes = img.encodeGif(gif);
    // Keep the right half's left 100×100.
    final out = img.decodeGif(await cropMoving(bytes, const Rect.fromLTWH(.5, 0, 1 / 3, 1), width: 50, height: 50))!;
    expect((out.width, out.height), (50, 50));
    expect(out.numFrames, 3);
    expect(out.frames[1].frameDuration, 100);
    final corner = out.frames[0].getPixel(2, 2);
    expect((corner.r, corner.b), (0, 255), reason: 'blue: the right half');
  });
}
