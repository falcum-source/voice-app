import 'dart:convert';
import 'dart:io' show ProcessInfo;
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' show Rect;

import 'package:destinova/api.dart';
import 'package:destinova/avatars.dart' as avatars show preparePicture;
import 'package:destinova/avatars.dart' show squareGif;
import 'package:destinova/banners.dart' show prepareBanner;
import 'package:destinova/core/core.dart';
import 'package:destinova/core/gif.dart';
import 'package:destinova/moving_picture.dart';
import 'package:destinova/pictures.dart' show preparePicture;
import 'package:flutter/foundation.dart' show TargetPlatform, debugDefaultTargetPlatformOverride;
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

/// A frame of [_gifOf]: where it's drawn, what's done with it afterwards (0 to 3), how long it shows (1/100 s), its
/// colours if they're its own, the one that's see-through, and what its pixels are of.
typedef _Part = ({int x, int y, int w, int h, int disposal, int time, List<int>? colors, int? through, int Function(int) pixel});

/// A GIF byte by byte, with what image's own encoder never writes: frames that are only a part of the picture, any
/// disposal, one table for all. [loops]: null leaves out how often it plays.
Uint8List _gifOf(int width, int height, List<int> colors, List<_Part> parts, {int back = 0, int? loops}) {
  List<int> two(int n) => [n & 255, n >> 8];
  int size(List<int> table) => (table.length ~/ 3).bitLength - 2; // 2 colours: 0, 256: 7
  final out = BytesBuilder()
    ..add([...'GIF89a'.codeUnits, ...two(width), ...two(height), 0x80 | size(colors), back, 0, ...colors]);
  if (loops != null) out.add([0x21, 0xff, 11, ...'NETSCAPE2.0'.codeUnits, 3, 1, ...two(loops), 0]);
  for (final p in parts) {
    out
      ..add([0x21, 0xf9, 4, p.disposal << 2 | (p.through == null ? 0 : 1), ...two(p.time), p.through ?? 0, 0])
      ..add([0x2c, ...two(p.x), ...two(p.y), ...two(p.w), ...two(p.h), p.colors == null ? 0 : 0x80 | size(p.colors!), ...?p.colors, 8]);
    // Not made smaller: every pixel its own 9 bits, starting over before they'd become 10.
    var bits = 0, held = 0;
    final data = <int>[];
    void code(int n) {
      bits |= n << held;
      for (held += 9; held >= 8; held -= 8, bits >>= 8) {
        data.add(bits & 255);
      }
    }

    for (var i = 0; i < p.w * p.h; i++) {
      if (i % 250 == 0) code(256);
      code(p.pixel(i));
    }
    code(257);
    if (held > 0) data.add(bits & 255);
    for (var i = 0; i < data.length; i += 255) {
      final block = data.sublist(i, min(i + 255, data.length));
      out.add([block.length, ...block]);
    }
    out.addByte(0);
  }
  return (out..addByte(0x3b)).takeBytes();
}

/// A moving WebP put together by hand, with what image's own encoder never writes: frames that are only a part of the
/// picture (at even places, as the format has it), drawn over what's there or instead of it, and left there or taken
/// away. [lossy]: as a photo's; without a see-through pixel it then has no alpha at all.
Uint8List _webpOf(int width, int height, List<({img.Image picture, int x, int y, int time, bool blend, bool clear, bool lossy})> frames) {
  List<int> bytes(int n, int count) => [for (var i = 0; i < count; i++) n >> 8 * i & 255];
  List<int> chunk(String tag, List<int> data) => [...tag.codeUnits, ...bytes(data.length, 4), ...data, if (data.length.isOdd) 0];
  final all = [
    ...'WEBP'.codeUnits,
    ...chunk('VP8X', [0x12, 0, 0, 0, ...bytes(width - 1, 3), ...bytes(height - 1, 3)]),
    ...chunk('ANIM', [255, 255, 255, 255, 0, 0]),
    for (final f in frames)
      ...chunk('ANMF', [
        ...bytes(f.x ~/ 2, 3), ...bytes(f.y ~/ 2, 3), ...bytes(f.picture.width - 1, 3), ...bytes(f.picture.height - 1, 3),
        ...bytes(f.time, 3), (f.blend ? 0 : 2) | (f.clear ? 1 : 0),
        // A picture of its own, without the front of the file.
        ...() {
          final still = img.WebPEncoder(lossless: !f.lossy, method: 0).encode(f.picture);
          return still.sublist(String.fromCharCodes(still, 12, 16) == 'VP8X' ? 30 : 12);
        }(),
      ]),
  ];
  return Uint8List.fromList([...'RIFF'.codeUnits, ...bytes(all.length, 4), ...all]);
}

void main() {
  test('a GIF with one colour table is cropped into just what the image package makes of all its frames at once', () async {
    final random = Random(8);
    for (var round = 0; round < 40; round++) {
      final w = 20 + random.nextInt(60), h = 20 + random.nextInt(60), many = const [4, 16, 256][round % 3];
      final colors = [for (var i = 0; i < many * 3; i++) random.nextInt(256)];
      final through = round.isEven ? random.nextInt(many) : null;
      final bytes = _gifOf(w, h, colors, back: random.nextInt(many), loops: const [null, 0, 1, 700][round % 4], [
        for (var f = 0; f < 2 + round % 7; f++)
          () {
            final x = f == 0 && round % 3 != 0 ? 0 : random.nextInt(w), y = f == 0 && round % 3 != 0 ? 0 : random.nextInt(h);
            return (
              x: x, y: y, w: 1 + random.nextInt(w - x), h: 1 + random.nextInt(h - y),
              disposal: random.nextInt(4), time: random.nextInt(300), colors: null, through: through,
              // Some numbers the table hasn't got a colour for.
              pixel: (_) => random.nextInt(many == 4 ? 6 : many),
            );
          }(),
      ]);
      final area = Rect.fromLTWH(random.nextDouble() * .6, random.nextDouble() * .6, .1 + random.nextDouble() * .3, .1 + random.nextDouble() * .3);
      final (width, height) = (5 + random.nextInt(30), 5 + random.nextInt(30));

      final whole = img.GifDecoder().decode(bytes)!;
      final (x, y) = ((area.left * w).round(), (area.top * h).round());
      final cut = img.copyCrop(whole, x: x, y: y, width: max(1, min((area.width * w).round(), w - x)), height: max(1, min((area.height * h).round(), h - y)));
      final scale = min(1.0, min(width / cut.width, height / cut.height));
      final small = scale >= 1 ? cut : img.copyResize(cut, width: max(1, (cut.width * scale).round()), height: max(1, (cut.height * scale).round()));
      for (var i = 0; i < small.numFrames; i++) {
        small.frames[i].frameDuration = whole.frames[i].frameDuration;
      }
      expect(await cropMoving(bytes, area, width: width, height: height), img.encodeGif(small), reason: 'round $round');
    }
  });

  // Every frame with colours of its own, the last one sticking out of the picture: that one can't be drawn.
  Uint8List own(int frames) {
    final random = Random(3);
    return _gifOf(90, 70, [0, 0, 0, 255, 255, 255], [
      for (var f = 0; f <= frames; f++)
        (
          x: f % 9, y: f % 7, w: f == frames ? 90 : 80 - f % 5, h: 60, disposal: f % 4, time: 5 + f % 3, through: f.isOdd ? 7 : null,
          colors: [for (var i = 0; i < 48; i++) random.nextInt(256)], pixel: (i) => (i ~/ 7 + f) % 16,
        ),
    ]);
  }

  test('on a phone a GIF too long to keep all its small frames comes out the same, drawn a second time', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    for (final frames in [3, 16, 17, 49]) {
      final bytes = own(frames);
      for (final (area, size) in [
        (const Rect.fromLTWH(.1, .2, .4, .5), 24), // a small part
        (const Rect.fromLTWH(.1, .2, .4, .5), 60), // as it is
        (const Rect.fromLTWH(0, 0, 1, 1), 40),
      ]) {
        final once = await cropMoving(bytes, area, width: size, height: size);
        expect(img.decodeGif(once)!.numFrames, frames);
        expect(await cropMoving(bytes, area, width: size, height: size, phoneKeeps: 24 * 24 * 4 * 2), once, reason: '$frames of $area');
      }
    }
  });

  test('a phone crops a GIF of any length, a computer leaves one alone past what the image package unpacks', () async {
    // 12000 x 12000: 144 MB for each of its frames, if they were unpacked.
    final bytes = _gifOf(12000, 12000, [0, 0, 0, 255, 0, 0, 0, 255, 0, 0, 0, 255], [
      for (var f = 0; f < 20; f++)
        (x: 0, y: 0, w: 24, h: 24, disposal: 1, time: 10, colors: null, through: null, pixel: (_) => f % 4),
    ]);
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    Future<Uint8List> crop() => cropMoving(bytes, const Rect.fromLTWH(0, 0, .002, .002), width: 12, height: 12);
    for (final phone in [TargetPlatform.iOS, TargetPlatform.android]) {
      debugDefaultTargetPlatformOverride = phone;
      final gif = img.decodeGif(await crop())!;
      expect((gif.width, gif.height, gif.numFrames), (12, 12, 20));
      expect([for (final frame in gif.frames.take(4)) frame.getPixel(6, 6).index], [0, 1, 2, 3]);
    }
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    await expectLater(crop(), throwsA(isA<img.ImageException>()));
  });

  // The phones' pickers hand a GIF over as it was picked (.github/picked-gif-as-is.py), however big it is.
  test('a GIF goes to each place as it is up to what may be sent there, and no bigger', () async {
    final gif = _gifOf(4000, 3000, [0, 0, 0, 255, 255, 255], [
      for (var f = 0; f < 2; f++)
        (x: 0, y: 0, w: 20, h: 20, disposal: 1, time: 10, colors: null, through: null, pixel: (i) => (i + f) % 2),
    ]);
    Uint8List of(int size) => Uint8List(size)..setAll(0, gif);
    final sent = <(int, Future<Uint8List> Function(Uint8List))>[
      (20, (bytes) async {
        final picture = await preparePicture(bytes);
        expect((picture.type, picture.width, picture.height), ('image/gif', 4000, 3000));
        return picture.bytes;
      }),
      (5, (bytes) async => (await avatars.preparePicture(bytes)).$1),
      (10, (bytes) async => (await prepareBanner(bytes)).$1),
    ];
    for (final (mb, send) in sent) {
      final most = of(mb << 20);
      expect(await send(most), same(most));
      await expectLater(send(of((mb << 20) + 1)), throwsA(isA<ApiException>().having((e) => e.message, 'message', contains('$mb MB'))));
    }
  });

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
    final bytes = encodeMappedGif(frames, mapper, width: 191, height: 93);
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

  test('a GIF with the same colours in every frame keeps how long each one shows', () async {
    final palette = img.PaletteUint8(4, 3);
    for (var i = 0; i < 4; i++) {
      palette.setRgb(i, i * 80, 40, 200 - i * 60);
    }
    final gif = img.Image(width: 80, height: 40, numChannels: 1, palette: palette);
    const times = [70, 60, 300, 40];
    for (final (f, time) in times.indexed) {
      final frame = f == 0 ? gif : gif.addFrame(img.Image(width: 80, height: 40, numChannels: 1, palette: palette));
      for (final p in frame..frameDuration = time) {
        p.index = (p.x ~/ 8 + p.y ~/ 8 + f) % 4;
      }
    }
    final bytes = img.encodeGif(gif);
    for (final size in [40, 20]) {
      final out = img.decodeGif(await cropMoving(bytes, const Rect.fromLTWH(.25, 0, .5, 1), width: size, height: size))!;
      expect(out.width, size);
      expect([for (final f in out.frames) f.frameDuration], times);
    }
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

  // [frames] frames of grain, some of it (partly) see-through, each a part of a [w] x [h] picture.
  Uint8List grainyWebp(Random random, int w, int h, int frames) => _webpOf(w, h, [
    for (var f = 0; f < frames; f++)
      () {
        final whole = f == 0 || random.nextInt(4) == 0;
        final x = whole ? 0 : random.nextInt(w ~/ 2) * 2, y = whole ? 0 : random.nextInt(h ~/ 2) * 2;
        final picture = img.Image(
          width: whole ? w : 1 + random.nextInt(w - x), height: whole ? h : 1 + random.nextInt(h - y),
          numChannels: 3 + random.nextInt(2),
        );
        for (final p in picture) {
          p.setRgba(random.nextInt(256), random.nextInt(256), random.nextInt(256), const [0, 0, 1, 90, 200, 254, 255, 255][random.nextInt(8)]);
        }
        return (
          picture: picture, x: x, y: y, time: 10 + random.nextInt(400),
          blend: random.nextInt(3) > 0, clear: random.nextInt(3) == 0, lossy: random.nextBool(),
        );
      }(),
  ]);

  // What was made of one when the image package unpacked all its frames first.
  Uint8List unpackedFirst(Uint8List bytes, Rect area, int width, int height) {
    final whole = img.WebPDecoder().decode(bytes)!;
    final (w, h) = (whole.width, whole.height);
    final (x, y) = ((area.left * w).round(), (area.top * h).round());
    final cut = img.copyCrop(whole, x: x, y: y, width: max(1, min((area.width * w).round(), w - x)), height: max(1, min((area.height * h).round(), h - y)));
    final scale = min(1.0, min(width / cut.width, height / cut.height));
    final small = scale >= 1
        ? cut
        : img.copyResize(cut, width: max(1, (cut.width * scale).round()), height: max(1, (cut.height * scale).round()), interpolation: img.Interpolation.average);
    for (var i = 0; i < small.numFrames; i++) {
      small.frames[i].frameDuration = whole.frames[i].frameDuration;
    }
    final q = img.NeuralQuantizer(gifSample(small.frames), numberOfColors: 255), palette = img.PaletteUint8(256, 4);
    for (var i = 0; i < 255; i++) {
      palette.setRgba(i, q.palette.getRed(i), q.palette.getGreen(i), q.palette.getBlue(i), 255);
    }
    return encodeMappedGif(small.frames, GifMapper(palette, q), width: small.width, height: small.height);
  }

  test('a moving WebP is cropped into just what the image package makes of all its frames at once', () async {
    final random = Random(12);
    for (var round = 0; round < 40; round++) {
      final w = 20 + random.nextInt(60), h = 20 + random.nextInt(60);
      final bytes = grainyWebp(random, w, h, 2 + round % 7);
      final area = round % 5 == 0
          ? const Rect.fromLTWH(0, 0, 1, 1)
          : Rect.fromLTWH(random.nextDouble() * .6, random.nextDouble() * .6, .1 + random.nextDouble() * .3, .1 + random.nextDouble() * .3);
      final (width, height) = (5 + random.nextInt(80), 5 + random.nextInt(80));
      expect(await cropMoving(bytes, area, width: width, height: height), unpackedFirst(bytes, area, width, height), reason: 'round $round');
    }
  });

  test('a moving WebP is sent as it is up to what a story takes, a still one only when it’s small', () async {
    // [length] bytes, by a chunk no one knows.
    Uint8List long(Uint8List webp, int length) {
      final out = Uint8List(length)..setAll(0, webp)..setAll(webp.length, 'JUNK'.codeUnits);
      ByteData.sublistView(out)
        ..setUint32(4, length - 8, Endian.little)
        ..setUint32(webp.length + 4, length - webp.length - 8, Endian.little);
      return out;
    }

    final moving = grainyWebp(Random(6), 60, 40, 3);
    for (final bytes in [moving, long(moving, 3 << 20), long(moving, 10 << 20)]) {
      final sent = await preparePicture(bytes);
      expect((sent.type, sent.width, sent.height), ('image/webp', 60, 40));
      expect(identical(sent.bytes, bytes), isTrue);
    }
    // Bigger, or very wide: a still picture of it, as ever.
    final wide = _webpOf(2600, 20, [
      for (var f = 0; f < 2; f++)
        (picture: img.Image(width: 2600, height: 20), x: 0, y: 0, time: 50, blend: true, clear: false, lossy: false),
    ]);
    for (final (bytes, width) in [(long(moving, (10 << 20) + 2), 60), (wide, 1600)]) {
      final sent = await preparePicture(bytes);
      expect((sent.type, sent.width), ('image/png', width));
      expect(sent.length, lessThan(100000));
    }
    // One that stands still, the same kind of file or not.
    final plain = img.WebPEncoder().encode(img.Image(width: 60, height: 40)..clear(img.ColorRgb8(9, 8, 7)));
    final extended = img.WebPEncoder(lossless: false).encode(img.Image(width: 60, height: 40, numChannels: 4));
    expect([for (final still in [plain, extended]) String.fromCharCodes(still, 12, 16)], ['VP8L', 'VP8X']);
    for (final still in [plain, extended]) {
      expect((await preparePicture(still)).type, 'image/webp');
      expect((await preparePicture(long(still, 2 << 20))).type, 'image/webp');
      expect((await preparePicture(long(still, (2 << 20) + 2))).type, isNot('image/webp'));
    }
  });

  test('a WebP’s frames aren’t unpacked all at once', () async {
    // 12000 x 5000: 240 MB for each of its frames, if they were unpacked.
    final bytes = _webpOf(12000, 5000, [
      for (var f = 0; f < 4; f++)
        (picture: img.Image(width: 24, height: 24)..clear(img.ColorRgb8(60 * f, 0, 0)), x: 0, y: 0, time: 50, blend: true, clear: false, lossy: false),
    ]);
    final before = ProcessInfo.maxRss;
    final gif = img.decodeGif(await cropMoving(bytes, const Rect.fromLTWH(0, 0, .002, .0048), width: 24, height: 24))!;
    expect(ProcessInfo.maxRss - before, lessThan(200 << 20));
    expect((gif.width, gif.height), (24, 24));
    expect([for (final frame in gif.frames) frame.getPixel(6, 6).r], [0, 60, 120, 180]);
  });

  test('a phone draws a WebP too long to keep all its small frames a second time', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    const area = Rect.fromLTWH(.1, .2, .6, .5);
    for (final frames in [3, 16, 17, 49]) {
      final bytes = grainyWebp(Random(frames), 90, 70, frames);
      final once = unpackedFirst(bytes, area, 24, 24);
      expect(img.decodeGif(once)!.numFrames, frames);
      expect(await cropMoving(bytes, area, width: 24, height: 24, phoneKeeps: 24 * 24 * 4 * 2), once, reason: '$frames');
    }
  });

  test('a damaged frame of a WebP is left out, and one past what the image package unpacks is refused, as before', () async {
    final random = Random(4), bytes = grainyWebp(random, 40, 30, 5);
    // Where each frame's own picture starts.
    final starts = [
      for (var i = 0; i < bytes.length - 4; i++)
        if (const {'VP8 ', 'VP8L'}.contains(String.fromCharCodes(bytes, i, i + 4))) i,
    ];
    expect(starts.length, 5);
    const area = Rect.fromLTWH(0, 0, 1, 1);
    for (final spoilt in [[1], [0], [4], [0, 1, 3]]) {
      final damaged = Uint8List.fromList(bytes);
      for (final i in spoilt) {
        damaged.setAll(starts[i], 'NONE'.codeUnits);
      }
      expect(img.WebPDecoder().decode(damaged)!.numFrames, 5 - spoilt.length);
      final out = await cropMoving(damaged, area, width: 40, height: 30);
      expect(out, unpackedFirst(damaged, area, 40, 30), reason: '$spoilt');
    }
    // A single one left: a picture that stands still. None: no picture.
    for (final i in [0, 1, 2, 3]) {
      bytes.setAll(starts[i], 'NONE'.codeUnits);
    }
    expect(img.decodeGif(await cropMoving(bytes, area, width: 40, height: 30))!.numFrames, 1);
    bytes.setAll(starts[4], 'NONE'.codeUnits);
    await expectLater(cropMoving(bytes, area, width: 40, height: 30), throwsA(isA<String>()));

    final dot = img.Image(width: 1, height: 1);
    final long = _webpOf(12000, 12000, [
      for (var f = 0; f < 2; f++) (picture: dot, x: 0, y: 0, time: 50, blend: true, clear: false, lossy: false),
    ]);
    await expectLater(cropMoving(long, area, width: 40, height: 30), throwsA(isA<img.ImageException>()));
  });

  // Six 16x10 frames with local palettes. A temporary patch on blue uses
  // restore-previous, followed by a 7x5 patch with restore-background.
  final smallTables = base64Decode(
    'R0lGODlhEAAKAIEAAAAA/wAAAAAAAAAAACH5BAQKAAAALAAAAAAQAAoAAAgXAAEIHEiwoMGDCBMqXMiwocOHECMeDAgAIfkE'
    'DQwAAAAsAAAAABAACgCBAAAA/wAAAAAAAAAACB8AAQgcSLCgwYMGAygMgJDgQoYNBT6MSLGixYsYMQYEACH5BAkOAAAALAIA'
    'AgAHAAUAgQAAAACAAAAAAAAAAAgSAAEIHEiwoMAACAMMTKjwYMKAACH5BAUQAAAALAAAAAAQAAoAgQAAAP//AAAAAAAAAAge'
    'AAEIHEiwoMGDCBMqXMiwocOHBANIDMBwIsWFFgMCACH5BAUSAAAALAAAAAAQAAoAgQAAAIAAgAAAAAAAAAgfAAMIDACgoMGD'
    'BQcSRMhQIcOHECNKnEixosWLGA0GBAAh+QQFFAAAACwAAAAACwAGAIEAAAD/wMsAAAAAAAAIFgABCBxIsKDBgwgJBlgY4CDD'
    'hgYfBgQAOw==',
  );

  // [frames] frames of coloured grain, which doesn't get small, red at the left end and blue at the right.
  Uint8List grain(int width, int height, int frames) {
    final random = Random(5);
    final gif = img.Image(width: width, height: height);
    for (var f = 0; f < frames; f++) {
      final frame = f == 0 ? gif : gif.addFrame(img.Image(width: width, height: height));
      for (final p in frame..frameDuration = 60 + 20 * f) {
        final x = p.x * 4 ~/ width;
        p.setRgb(x == 0 ? 255 : random.nextInt(200), random.nextInt(x == 0 || x == 3 ? 40 : 256), x == 3 ? 255 : random.nextInt(200));
      }
    }
    return img.encodeGif(gif, samplingFactor: 100);
  }

  Future<Uint8List> icon(Uint8List bytes, {int size = 256, int maxMb = 5}) =>
      squareGif(bytes, size: size, maxMb: maxMb, tooBig: 'too big');

  test('a wide GIF for a small square place goes as its middle square, every frame as long as it was', () async {
    final bytes = grain(560, 300, 4);
    final out = await icon(bytes);
    expect(out.length, lessThan(bytes.length));
    final gif = img.decodeGif(out)!;
    expect((gif.width, gif.height), (256, 256));
    expect([for (final f in gif.frames) f.frameDuration], [60, 80, 100, 120]);
    // Its middle 300 of 560: 10 of the red end on the left, and as much of the blue one on the right.
    final frame = gif.frames[1];
    expect(frame.getPixel(2, 100).r, greaterThan(220));
    expect(frame.getPixel(253, 100).b, greaterThan(220));
    expect(frame.getPixel(30, 100).r, lessThan(220));
    expect(frame.getPixel(225, 100).b, lessThan(220));
    expect(img.decodeGif(await icon(bytes, size: 128, maxMb: 1))!.width, 128);
    // A tall one likewise.
    final tall = img.decodeGif(await icon(grain(200, 520, 2), size: 128))!;
    expect((tall.width, tall.height, tall.numFrames), (128, 128, 2));
  });

  test('a GIF that wouldn’t get much smaller, or can’t be read, goes as it is', () async {
    final small = grain(128, 128, 2), hardly = grain(300, 300, 2);
    expect(await icon(small), same(small));
    expect(await icon(small, size: 128), same(small));
    expect(await icon(hardly), same(hardly)); // 73% of its pixels
    // With all the colours a GIF can have this one would take more bytes than it does with its four.
    expect(await icon(smallTables, size: 8), same(smallTables));
    final broken = Uint8List(5000)..setAll(0, grain(400, 200, 2).sublist(0, 13));
    expect(await icon(broken), same(broken));
  });

  test('only what a GIF goes up as counts for how big it may be', () async {
    final bytes = grain(800, 420, 6);
    expect(bytes.length, greaterThan(1 << 20));
    expect((await icon(bytes, size: 128, maxMb: 1)).length, lessThan(1 << 20));
    await expectLater(icon(grain(700, 700, 6), size: 700, maxMb: 1), throwsA('too big'));
    // Too big to take apart on a phone: refused without trying.
    final huge = Uint8List(21 << 20)..setAll(0, bytes);
    await expectLater(icon(huge, size: 128, maxMb: 1), throwsA('too big'));
  });

  test('cropping local palettes restores and clears just the visible part of each frame', () async {
    final input = smallTables;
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
