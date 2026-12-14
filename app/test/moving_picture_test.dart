import 'dart:convert';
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

  test('cropping local palettes restores and clears just the visible part of each frame', () async {
    // Six 16x10 frames with local palettes. A temporary patch on blue uses
    // restore-previous, followed by a 7x5 patch with restore-background.
    final input = base64Decode(
      'R0lGODlhEAAKAIEAAAAA/wAAAAAAAAAAACH5BAQKAAAALAAAAAAQAAoAAAgXAAEIHEiwoMGDCBMqXMiwocOHECMeDAgAIfkE'
      'DQwAAAAsAAAAABAACgCBAAAA/wAAAAAAAAAACB8AAQgcSLCgwYMGAygMgJDgQoYNBT6MSLGixYsYMQYEACH5BAkOAAAALAIA'
      'AgAHAAUAgQAAAACAAAAAAAAAAAgSAAEIHEiwoMAACAMMTKjwYMKAACH5BAUQAAAALAAAAAAQAAoAgQAAAP//AAAAAAAAAAge'
      'AAEIHEiwoMGDCBMqXMiwocOHBANIDMBwIsWFFgMCACH5BAUSAAAALAAAAAAQAAoAgQAAAIAAgAAAAAAAAAgfAAMIDACgoMGD'
      'BQcSRMhQIcOHECNKnEixosWLGA0GBAAh+QQFFAAAACwAAAAACwAGAIEAAAD/wMsAAAAAAAAIFgABCBxIsKDBgwgJBlgY4CDD'
      'hgYfBgQAOw==',
    );
    final bytes = await cropMoving(input, const Rect.fromLTWH(.25, .3, .5, .5), width: 16, height: 16);
    final gif = img.GifDecoder()..startDecode(bytes);
    expect(gif.numFrames(), 6);
    expect(gif.info!.frames.map((f) => f.duration), [10, 12, 14, 16, 18, 20]);
    expect(gif.decodeFrame(1)!.getPixel(0, 1).b, lessThan(128));
    expect(gif.decodeFrame(2)!.getPixel(0, 1).b, 255);
    final cleared = gif.decodeFrame(3)!;
    expect(cleared.getPixel(4, 1).a, 0);
    expect(cleared.getPixel(5, 1).a, 255);
    expect(gif.decodeFrame(4)!.getPixel(4, 1).a, 0);
    expect(gif.decodeFrame(5)!.getPixel(4, 1).a, 255);
  });
}
