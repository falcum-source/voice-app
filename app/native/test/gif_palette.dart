// Run with run_gif.sh. Compare the actual native binding with package:image,
// including palette ties, opacity cutoffs, chunk tails and cache reuse.
// ignore_for_file: avoid_print

import 'dart:math';
import 'dart:typed_data';

import 'package:destinova/gif_palette_io.dart' if (dart.library.js_interop) 'package:destinova/gif_palette_web.dart';
import 'package:image/image.dart' as img;

Future<void> main() async {
  await prepareGifMapper();
  if (const bool.fromEnvironment('GIF_FALLBACK')) {
    withGifMapper<void>(Uint8List(765), (map) {
      if (map != null) throw StateError('Expected fallback');
    });
    print('GIF fallback OK');
    return;
  }
  if (!const bool.fromEnvironment('dart.library.js_interop')) checkResize();
  final random = Random(31);
  for (final mask in [255, 240, 128, 0]) {
    final sample = img.Image(width: 257, height: 153, numChannels: 3);
    final data = sample.toUint8List();
    for (var i = 0; i < data.length; i++) {
      data[i] = random.nextInt(256) & mask;
    }
    final quantizer = img.NeuralQuantizer(sample, numberOfColors: 255);
    final colors = quantizer.palette.toUint8List();
    final dart = Stopwatch(), rust = Stopwatch();
    var count = 0;
    withGifMapper<void>(colors, (map) {
      if (map == null) throw StateError('Rust symbol missing');
      for (final channels in [3, 4, 4, 3]) {
        final image = img.Image(width: 521, height: 251, numChannels: channels);
        final bytes = image.toUint8List();
        for (var i = 0; i < bytes.length; i++) {
          bytes[i] = channels == 4 && i % 4 == 3 ? [0, 127, 128, 255][(i ~/ 4) % 4] : random.nextInt(256) & mask;
        }
        final expected = Uint8List(image.width * image.height);
        final actual = Uint8List(expected.length);
        dart.start();
        for (final p in image) {
          expected[p.y * image.width + p.x] = p.a < 128
              ? 255
              : quantizer.getColorIndexRgb(p.r.toInt(), p.g.toInt(), p.b.toInt());
        }
        dart.stop();
        rust.start();
        map(bytes, actual, channels);
        rust.stop();
        for (var i = 0; i < actual.length; i++) {
          if (actual[i] != expected[i]) throw StateError('mask $mask, channels $channels, pixel $i');
        }
        count += actual.length;
      }
    });
    print(
      'Mask $mask, $count identical indices. Dart ${dart.elapsedMicroseconds} us, Rust ${rust.elapsedMicroseconds} us',
    );
  }
}

void checkResize() {
  final random = Random(387);
  final dart = Stopwatch(), rust = Stopwatch();
  var count = 0;
  for (final (width, height, w, h) in [
    (1920, 1080, 320, 180),
    (1023, 715, 256, 179),
    (181, 181, 180, 180),
    (142, 1, 21, 1),
    (1, 153, 1, 50),
    (203, 117, 1, 1),
    for (var i = 0; i < 50; i++) (100 + i, 101 + i, 3 + i, 98 - i),
  ]) {
    final image = img.Image(width: width, height: height, numChannels: 4);
    final bytes = image.toUint8List();
    for (var i = 0; i < bytes.length; i++) {
      bytes[i] = random.nextInt(256);
    }
    withGifCanvas(width, height, w, h, (src, resize) {
      if (src == null || resize == null) throw StateError('Rust resize missing');
      src.setAll(0, bytes);
      dart.start();
      final expected = img
          .copyResize(image, width: w, height: h, interpolation: img.Interpolation.average)
          .toUint8List();
      dart.stop();
      rust.start();
      final actual = Uint8List.fromList(resize());
      rust.stop();
      for (var i = 0; i < actual.length; i++) {
        if (actual[i] != expected[i]) throw StateError('resize $width x $height to $w x $h, byte $i');
      }
      count += actual.length;
    });
  }
  print('Resize: $count identical bytes. Dart ${dart.elapsedMicroseconds} us, Rust ${rust.elapsedMicroseconds} us');
}
