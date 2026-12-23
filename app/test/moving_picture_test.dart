import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' show Rect;

import 'package:destinova/core/core.dart';
import 'package:destinova/core/gif.dart';
import 'package:destinova/moving_picture.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

void main() {
  test('shared GIF output matches the package through LZW resets, transparency and short delays', () {
    final random = Random(53);
    final frames = List.generate(4, (i) {
      final image = img.Image(width: 191, height: 93, numChannels: 4)..frameDuration = [0, 10, 20, 2670][i];
      for (final p in image) {
        final gray = i.isEven ? random.nextInt(256) : 11;
        p.setRgba(gray, gray, gray, p.x == i ? 0 : 255);
      }
      return image;
    });
    final q = img.NeuralQuantizer(gifSample(frames), numberOfColors: 255);
    final palette = img.PaletteUint8(256, 4);
    for (var i = 0; i < 255; i++) {
      palette.setRgba(i, q.palette.getRed(i), q.palette.getGreen(i), q.palette.getBlue(i), 255);
    }
    final mapper = GifMapper(palette, q);
    final encoder = img.GifEncoder();
    for (final frame in frames) {
      final image = img.Image(width: frame.width, height: frame.height, numChannels: 1, palette: palette);
      mapper.map(frame, image.toUint8List());
      encoder.addFrame(image, duration: frame.frameDuration < 20 ? 10 : frame.frameDuration ~/ 10);
    }
    final bytes = encodeMappedGif(frames, mapper);
    expect(bytes, encoder.finish());
    expect(img.decodeGif(bytes)!.numFrames, frames.length);
  });

  test('local GIF palettes preserve transparent pixels and the surrounding canvas', () {
    final canvas = img.Image(width: 102, height: 83, numChannels: 4);
    final original = canvas.toUint8List()..fillRange(0, 102 * 83 * 4, 51);
    final expected = Uint8List.fromList(original);
    final compositor = GifCompositor();
    for (final red in [100, 207]) {
      final palette = img.PaletteUint8(256, 4)
        ..setRgba(0, 14, 21, 33, 0)
        ..setRgba(1, red, 64, 128, 255);
      final frame = img.Image(width: 83, height: 61, numChannels: 1, palette: palette);
      final indices = frame.toUint8List();
      for (var i = 0; i < indices.length; i += 3) {
        indices[i] = 1;
        if (coreAvailable) expected.setAll(4 * ((i ~/ 83 + 4) * 102 + i % 83 + 7), [red, 64, 128, 255]);
      }
      expect(compositor.draw(canvas, frame, 7, 4), coreAvailable);
      expect(original, expected);
      expect(compositor.draw(canvas, frame, 30, 4), isFalse);
    }
  });

  test('GIF compression samples the same RGB even under transparent pixels', () {
    final frames = List.generate(35, (i) {
      final image = img.Image(width: 11, height: 7, numChannels: i.isEven ? 3 : 4);
      for (final pixel in image) {
        pixel.setRgba(pixel.x, pixel.y, i, 0);
      }
      return image;
    });
    final sample = gifSample(frames);
    expect(sample.height, 7 * 12);
    for (final pixel in sample) {
      expect((pixel.r, pixel.g, pixel.b), (pixel.x, pixel.y % 7, (pixel.y ~/ 7) * 3));
    }
  });

  test('cropping and downsampling repeated RGBA frames matches image byte for byte', () {
    final random = Random(21);
    final src = img.Image(width: 149, height: 139, numChannels: 4);
    for (final (x, y, w, h, dw, dh) in [
      (0, 3, 149, 122, 64, 55),
      (5, 6, 123, 123, 41, 41),
      (4, 2, 143, 127, 123, 101),
    ]) {
      final crop = GifCrop(x, y, w, h, dw, dh);
      for (var i = 0; i < 2; i++) {
        final raw = src.toUint8List();
        for (var j = 0; j < raw.length; j++) {
          raw[j] = random.nextInt(256);
        }
        final area = img.copyCrop(src, x: x, y: y, width: w, height: h);
        final expected = img.copyResize(area, width: dw, height: dh, interpolation: img.Interpolation.average);
        expect(crop.resize(src).toUint8List(), expected.toUint8List());
      }
    }
  });

  test('shared GIF palette matches the Dart encoder for RGB, alpha, ties and odd frame sizes', () {
    final random = Random(87);
    final sample = img.Image(width: 71, height: 63, numChannels: 3);
    for (final p in sample) {
      p.setRgb(random.nextInt(256), random.nextInt(8) * 32, random.nextInt(256));
    }
    final q = img.NeuralQuantizer(sample, numberOfColors: 255);
    final palette = img.PaletteUint8(256, 4);
    for (var i = 0; i < 255; i++) {
      palette.setRgba(i, q.palette.getRed(i), q.palette.getGreen(i), q.palette.getBlue(i), 255);
    }
    final mapper = GifMapper(palette, q);
    for (final channels in [3, 4, 4]) {
      final frame = img.Image(width: 101, height: 103, numChannels: channels);
      final expected = Uint8List(frame.width * frame.height);
      for (final p in frame) {
        p.setRgba(random.nextInt(256), random.nextInt(256), random.nextInt(256), p.x.isEven ? 127 : 128);
        expected[p.y * frame.width + p.x] = p.a < 128 ? 255 : q.getColorIndexRgb(p.r.toInt(), p.g.toInt(), p.b.toInt());
      }
      final actual = Uint8List(expected.length);
      mapper.map(frame, actual);
      expect(actual, expected);
    }
  });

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

  test('a moving WebP is cropped every frame into a GIF, anything else is refused', () async {
    // 3 frames, 128x64: white on the left; red, then green, then blue on the right.
    final webp = base64Decode(
      'UklGRt4AAABXRUJQVlA4WAoAAAACAAAAfwAAPwAAQU5JTQYAAAAAAAAAAABBTk1GNgAAAAAAAAAAAH8AAD8AAGQAAAJWUDhMHQAAAC9/wA8A'
      'DzD/8z//8x9aEAsm85cOoiei/1FVBbA7AEFOTUY2AAAAAAAAAAAAfwAAPwAAZAAAAlZQOEwdAAAAL3/ADwAPMP/zP//zH2kQCybzlw6iJ6L/'
      'UVUFsDsAQU5NRjYAAAAAAAAAAAB/AAA/AABkAAACVlA4TB0AAAAvf8APAA8w//M///MfPBALJvOXDqInov9RVQWwOwA=',
    );
    final out = img.decodeGif(await cropMoving(webp, const Rect.fromLTWH(.5, 0, .5, 1), width: 32, height: 32))!;
    expect((out.width, out.height), (32, 32));
    expect((out.numFrames, out.frames[0].frameDuration), (3, 100));
    for (final (i, wanted) in [(255, 0, 0), (0, 255, 0), (0, 0, 255)].indexed) {
      final p = out.frames[i].getPixel(16, 16);
      expect((p.r, p.g, p.b), wanted);
    }
    final still = img.encodePng(img.Image(width: 8, height: 8));
    await expectLater(cropMoving(still, const Rect.fromLTWH(0, 0, 1, 1), width: 8, height: 8), throwsA(isA<String>()));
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
