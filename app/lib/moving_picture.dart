// Cropping a moving picture (a GIF or a moving WebP) to the part chosen in the framing dialog, every frame, so it
// keeps moving: for moving profile pictures, banners and emojis.
import 'dart:math';
import 'dart:ui' show Rect;

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

/// [bytes] cropped to [area] (fractions of the picture's width and height, as the framing dialog gives it) and made
/// at most [width] x [height] (never bigger than the part kept), every frame: a GIF. Done away from the screen's
/// thread where the platform allows, as a long GIF takes a moment.
Future<Uint8List> cropMoving(Uint8List bytes, Rect area, {required int width, required int height}) =>
    compute(_crop, (bytes, [area.left, area.top, area.width, area.height], width, height));

Uint8List _crop((Uint8List, List<double>, int, int) job) {
  final (bytes, a, width, height) = job;
  final source = img.decodeImage(bytes);
  if (source == null) throw 'That moving picture couldn’t be read.';
  final (w, h) = (source.width, source.height);
  final x = (a[0] * w).round().clamp(0, w - 1);
  final y = (a[1] * h).round().clamp(0, h - 1);
  final cropped = img.copyCrop(
    source,
    x: x,
    y: y,
    width: max(1, min((a[2] * w).round(), w - x)),
    height: max(1, min((a[3] * h).round(), h - y)),
  );
  final scale = min(1.0, min(width / cropped.width, height / cropped.height));
  final sized = scale >= 1
      ? cropped
      : img.copyResize(
          cropped,
          width: max(1, (cropped.width * scale).round()),
          height: max(1, (cropped.height * scale).round()),
          interpolation: img.Interpolation.average,
        );
  return img.encodeGif(sized);
}

/// [rgba] pixels ([width] x [height]) as a JPEG: a wide photo is many times smaller than as a PNG, so banners load
/// quickly. Done away from the screen's thread where the platform allows.
Future<Uint8List> jpegOf(Uint8List rgba, int width, int height, {int quality = 88}) =>
    compute(_jpeg, (rgba, width, height, quality));

Uint8List _jpeg((Uint8List, int, int, int) job) {
  final (rgba, width, height, quality) = job;
  final image = img.Image.fromBytes(width: width, height: height, bytes: rgba.buffer, numChannels: 4);
  return img.encodeJpg(image, quality: quality);
}
