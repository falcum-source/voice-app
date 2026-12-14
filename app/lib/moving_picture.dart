// Cropping a moving picture (a GIF or a moving WebP) to the part chosen in the framing dialog, every frame, so it
// keeps moving: for moving profile pictures, banners and emojis.
import 'dart:math';
import 'dart:typed_data' show Uint32List;
import 'dart:ui' show Rect;

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

import 'gif_palette_stub.dart'
    if (dart.library.ffi) 'gif_palette_io.dart'
    if (dart.library.js_interop) 'gif_palette_web.dart';

/// [bytes] cropped to [area] (fractions of the picture's width and height, as the framing dialog gives it) and made
/// at most [width] x [height] (never bigger than the part kept), every frame: a GIF. Done away from the screen's
/// thread where the platform allows, as a long GIF takes a moment.
Future<Uint8List> cropMoving(Uint8List bytes, Rect area, {required int width, required int height}) async {
  if (kIsWeb) await prepareGifMapper();
  return compute(_crop, (bytes, [area.left, area.top, area.width, area.height], width, height));
}

Uint8List _crop((Uint8List, List<double>, int, int) job) {
  final (bytes, a, width, height) = job;
  // A GIF whose frames have colour tables of their own is put together frame by frame in full colour (see _frames):
  // the image package draws each frame over the last in the new frame's colours only, which turned whole pictures
  // the wrong colours.
  final frames = _frames(bytes);
  if (frames != null) {
    final (w, h) = (frames.width, frames.height);
    final (x, y, cw, ch) = _area(a, w, h);
    final scale = min(1.0, min(width / cw, height / ch));
    final (sw, sh) = (max(1, (cw * scale).round()), max(1, (ch * scale).round()));
    final sized = <img.Image>[];
    withGifCanvas(cw, ch, sw, sh, (pixels, resize) {
      final canvas = pixels == null ? img.Image(width: cw, height: ch, numChannels: 4) : null;
      frames.each(x, y, cw, ch, pixels ?? canvas!.toUint8List(), (duration) {
        final img.Image frame;
        if (resize != null) {
          frame = img.Image(width: sw, height: sh, numChannels: 4);
          frame.toUint8List().setAll(0, resize());
        } else if (sw == cw && sh == ch) {
          frame = canvas!.clone();
        } else {
          frame = img.copyResize(canvas!, width: sw, height: sh, interpolation: img.Interpolation.average);
        }
        sized.add(frame..frameDuration = duration);
      });
    });
    return _encodeShared(sized);
  }
  final source = img.decodeImage(bytes);
  if (source == null) throw 'That moving picture couldn’t be read.';
  final (w, h) = (source.width, source.height);
  final (x, y, cw, ch) = _area(a, w, h);
  final cropped = img.copyCrop(source, x: x, y: y, width: cw, height: ch);
  final scale = min(1.0, min(width / cropped.width, height / cropped.height));
  final sized = scale >= 1
      ? cropped
      : img.copyResize(
          cropped,
          width: max(1, (cropped.width * scale).round()),
          height: max(1, (cropped.height * scale).round()),
          interpolation: img.Interpolation.average,
        );
  // A moving WebP comes in full colour: one colour table for every frame, so the colours don't flicker.
  if (!sized.hasPalette && sized.numFrames > 1) return _encodeShared([...sized.frames]);
  return img.encodeGif(sized);
}

/// The part of a [w] x [h] picture that [a] (fractions) keeps: x, y, width, height.
(int, int, int, int) _area(List<double> a, int w, int h) {
  final x = (a[0] * w).round().clamp(0, w - 1);
  final y = (a[1] * h).round().clamp(0, h - 1);
  return (x, y, max(1, min((a[2] * w).round(), w - x)), max(1, min((a[3] * h).round(), h - y)));
}

/// A GIF's frames drawn one over the other in full colour, as browsers show them; null when it isn't a moving GIF,
/// or when every frame uses the same colours (then the image package's own reading is exact).
_GifFrames? _frames(Uint8List bytes) {
  final gif = img.GifDecoder();
  if (gif.startDecode(bytes) == null || gif.numFrames() < 2) return null;
  final info = gif.info!;
  final first = gif.decodeFrame(0);
  if (first?.palette == null) return null;
  final colours = first!.palette!.toUint8List();
  var same = true;
  for (var i = 1; i < gif.numFrames() && same; i++) {
    final p = info.frames[i].colorMap;
    same = p == null || _equal(gif.decodeFrame(i)?.palette?.toUint8List(), colours);
  }
  return same ? null : _GifFrames(gif, info);
}

bool _equal(Uint8List? a, Uint8List b) {
  if (a == null || a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

class _GifFrames {
  _GifFrames(this.gif, this.info);
  final img.GifDecoder gif;
  final img.GifInfo info;
  int get width => info.width;
  int get height => info.height;

  /// Draw just the selected rectangle. GIF disposal and transparency affect
  /// only the same pixel in the following frame, so pixels outside never enter.
  void each(int left, int top, int w, int h, Uint8List rgba, void Function(int duration) use) {
    final pixels = Uint32List.view(rgba.buffer, rgba.offsetInBytes, w * h);
    final colors = Uint32List(256);
    final bytes = Uint8List.view(colors.buffer);
    for (var i = 0; i < gif.numFrames(); i++) {
      final frame = gif.decodeFrame(i);
      if (frame == null) break;
      final desc = info.frames[i];
      final x0 = max(left, desc.x);
      final x1 = min(left + w, desc.x + frame.width);
      final y0 = max(top, desc.y);
      final y1 = min(top + h, desc.y + frame.height);
      if (x1 <= x0 || y1 <= y0) {
        use(desc.duration * 10);
        continue;
      }
      final before = desc.disposal == 3 ? Uint32List.fromList(pixels) : null;
      final palette = frame.palette!;
      for (var c = 0; c < palette.numColors; c++) {
        if (palette.getAlpha(c) == 0) {
          colors[c] = 0;
        } else {
          bytes[c * 4] = palette.getRed(c).toInt();
          bytes[c * 4 + 1] = palette.getGreen(c).toInt();
          bytes[c * 4 + 2] = palette.getBlue(c).toInt();
          bytes[c * 4 + 3] = 255;
        }
      }
      final indices = frame.toUint8List();
      for (var y = y0; y < y1; y++) {
        var src = (y - desc.y) * frame.width + x0 - desc.x;
        var dst = (y - top) * w + x0 - left;
        for (var x = x0; x < x1; x++, dst++) {
          final c = indices[src++];
          if (c < palette.numColors && colors[c] != 0) pixels[dst] = colors[c];
        }
      }
      use(desc.duration * 10);
      if (before != null) {
        pixels.setAll(0, before);
      } else if (desc.disposal == 2) {
        for (var y = y0; y < y1; y++) {
          final start = (y - top) * w + x0 - left;
          pixels.fillRange(start, start + x1 - x0, 0);
        }
      }
    }
  }
}

/// Full colour [frames] as a GIF with one colour table for all of them (learnt from up to 16 of them), so the
/// colours stay right and don't flicker from frame to frame. The last colour is see-through.
Uint8List _encodeShared(List<img.Image> frames) {
  final (w, h) = (frames.first.width, frames.first.height);
  final step = max(1, (frames.length / 16).ceil());
  final picked = [for (var i = 0; i < frames.length; i += step) frames[i]];
  final sample = img.Image(width: w, height: h * picked.length, numChannels: 3);
  for (var k = 0; k < picked.length; k++) {
    for (final p in picked[k]) {
      sample.setPixelRgb(p.x, k * h + p.y, p.r, p.g, p.b);
    }
  }
  final quantizer = img.NeuralQuantizer(sample, numberOfColors: 255);
  final palette = img.PaletteUint8(256, 4);
  for (var i = 0; i < 255; i++) {
    final n = min(i, quantizer.palette.numColors - 1);
    palette.setRgba(i, quantizer.palette.getRed(n), quantizer.palette.getGreen(n), quantizer.palette.getBlue(n), 255);
  }
  palette.setRgba(255, 0, 0, 0, 0);
  return withGifMapper(quantizer.palette.toUint8List(), (map) {
    final encoder = img.GifEncoder();
    for (final frame in frames) {
      final out = img.Image(width: w, height: h, numChannels: 1, palette: palette);
      final indices = out.toUint8List();
      if (map != null && frame.format == img.Format.uint8 && (frame.numChannels == 3 || frame.numChannels == 4)) {
        map(frame.toUint8List(), indices, frame.numChannels);
      } else {
        for (final p in frame) {
          indices[p.y * w + p.x] = p.a < 128 ? 255 : quantizer.getColorIndexRgb(p.r.toInt(), p.g.toInt(), p.b.toInt());
        }
      }
      // In hundredths of a second; one with none (or almost none) shows as browsers show it, at 10 frames a second.
      final duration = frame.frameDuration ~/ 10;
      encoder.addFrame(out, duration: duration < 2 ? 10 : duration);
    }
    return encoder.finish()!;
  });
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
