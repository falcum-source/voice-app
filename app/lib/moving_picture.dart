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
    frames.each((canvas, duration) {
      final cropped = img.copyCrop(canvas, x: x, y: y, width: cw, height: ch);
      final frame = scale >= 1
          ? cropped
          : img.copyResize(cropped, width: sw, height: sh, interpolation: img.Interpolation.average);
      sized.add(frame..frameDuration = duration);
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

  /// Calls [use] with each frame as shown (a full colour picture of the whole GIF, reused for the next frame: copy
  /// what's kept) and how long it shows (ms). One frame at a time, so a long GIF doesn't need them all in memory.
  void each(void Function(img.Image canvas, int duration) use) {
    var canvas = img.Image(width: width, height: height, numChannels: 4); // clear: see-through
    img.Image? before; // the picture before the last frame, for a frame that puts it back (disposal 3)
    img.GifImageDesc? last;
    for (var i = 0; i < gif.numFrames(); i++) {
      final frame = gif.decodeFrame(i);
      if (frame == null) break;
      final desc = info.frames[i];
      if (last?.disposal == 2) {
        _clear(canvas, last!);
      } else if (last?.disposal == 3 && before != null) {
        canvas = before;
      }
      before = desc.disposal == 3 ? canvas.clone() : null;
      final palette = frame.palette!;
      final indices = frame.toUint8List();
      for (var y = 0; y < frame.height; y++) {
        final cy = y + desc.y;
        if (cy >= height) break;
        for (var x = 0; x < frame.width; x++) {
          final cx = x + desc.x;
          if (cx >= width) break;
          final c = indices[y * frame.width + x];
          if (c >= palette.numColors || palette.getAlpha(c) == 0) continue;
          canvas.setPixelRgba(cx, cy, palette.getRed(c), palette.getGreen(c), palette.getBlue(c), 255);
        }
      }
      use(canvas, desc.duration * 10);
      last = desc;
    }
  }

  static void _clear(img.Image canvas, img.GifImageDesc frame) {
    for (var y = frame.y; y < min(frame.y + frame.height, canvas.height); y++) {
      for (var x = frame.x; x < min(frame.x + frame.width, canvas.width); x++) {
        canvas.setPixelRgba(x, y, 0, 0, 0, 0);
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
  final encoder = img.GifEncoder();
  for (final frame in frames) {
    final out = img.Image(width: w, height: h, numChannels: 1, palette: palette);
    final indices = out.toUint8List();
    for (final p in frame) {
      indices[p.y * w + p.x] = p.a < 128
          ? 255
          : quantizer.getColorIndexRgb(p.r.toInt(), p.g.toInt(), p.b.toInt());
    }
    // In hundredths of a second; one with none (or almost none) shows as browsers show it, at 10 frames a second.
    final duration = frame.frameDuration ~/ 10;
    encoder.addFrame(out, duration: duration < 2 ? 10 : duration);
  }
  return encoder.finish()!;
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
