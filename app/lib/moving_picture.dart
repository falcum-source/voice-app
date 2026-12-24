// Cropping a moving picture (a GIF or a moving WebP) to the part chosen in the framing dialog, every frame, so it
// keeps moving: for moving profile pictures, banners and emojis.
import 'dart:math';
import 'dart:typed_data' show Uint32List;
import 'dart:ui' show Rect;

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

import 'core/gif.dart';
import 'gif_palette_stub.dart' if (dart.library.ffi) 'gif_palette_io.dart';

/// [bytes] cropped to [area] (fractions of the picture's width and height, as the framing dialog gives it) and made
/// at most [width] x [height] (never bigger than the part kept), every frame: a GIF. Done away from the screen's
/// thread where the platform allows, as a long GIF takes a moment.
///
/// A phone closes an app that takes too much memory, so there no more than [phoneKeeps] bytes of small full colour
/// frames are kept to go through them once (a banner's 100 are 200 MB): of a picture with more they're drawn a second
/// time instead, which takes longer. A browser and Windows keep them all.
Future<Uint8List> cropMoving(
  Uint8List bytes,
  Rect area, {
  required int width,
  required int height,
  @visibleForTesting int phoneKeeps = 128 << 20,
}) {
  final phone =
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.iOS ||
          defaultTargetPlatform == TargetPlatform.android);
  return compute(_crop, (
    bytes,
    [area.left, area.top, area.width, area.height],
    width,
    height,
    phone ? phoneKeeps : null,
  ));
}

Uint8List _crop((Uint8List, List<double>, int, int, int?) job) {
  final (bytes, a, width, height, keeps) = job;
  // A moving picture is put together frame by frame here: the image package unpacks every frame first, at the picture's
  // own size, which for a screen recording is more memory than a phone gives an app.
  final gif = _gifFrames(bytes, anyLength: keeps != null);
  final frames = gif ?? _webpFrames(bytes);
  if (frames != null) {
    final (w, h) = (frames.width, frames.height);
    final (x, y, cw, ch) = _area(a, w, h);
    final scale = min(1.0, min(width / cw, height / ch));
    final (sw, sh) = (
      max(1, (cw * scale).round()),
      max(1, (ch * scale).round()),
    );
    if (gif != null && gif.same) return _cropSame(gif, (x, y, cw, ch), sw, sh);
    final made = withGifCanvas(cw, ch, sw, sh, (pixels, resize) {
      // Every [step]th frame, cut and made small, one at a time.
      Iterable<img.Image> small([int step = 1]) sync* {
        var i = 0;
        // A small selection needs only its own pixels. For large selections
        // of a GIF use the shared Rust compositor when no direct resize is available.
        if (gif == null || resize != null || cw * ch * 2 < w * h) {
          final canvas = pixels == null
              ? img.Image(width: cw, height: ch, numChannels: 4)
              : null;
          final drawn = frames.eachCrop(x, y, cw, ch, pixels ?? canvas!.toUint8List());
          for (final duration in drawn) {
            if (i++ % step != 0) continue;
            final img.Image frame;
            if (resize != null) {
              frame = img.Image(width: sw, height: sh, numChannels: 4);
              frame.toUint8List().setAll(0, resize());
            } else if (sw == cw && sh == ch) {
              frame = canvas!.clone();
            } else {
              frame = img.copyResize(
                canvas!,
                width: sw,
                height: sh,
                interpolation: img.Interpolation.average,
              );
            }
            yield frame..frameDuration = duration;
          }
          return;
        }
        final crop = GifCrop(x, y, cw, ch, sw, sh);
        for (final (canvas, duration) in gif.each()) {
          if (i++ % step == 0) yield crop.resize(canvas)..frameDuration = duration;
        }
      }

      final count = frames.count;
      if (keeps != null && sw * sh * 4 * count > keeps) {
        // First only the ones the colours are learnt from, then each on its way into the GIF.
        final some = small((count + 15) ~/ 16).toList();
        return gif == null && some.length < 2 ? null : _encodeShared(_colours(some), small(), sw, sh);
      }
      final sized = small().toList();
      return gif == null && sized.length < 2 ? null : _encodeShared(_colours(sized), sized, sw, sh);
    });
    // Nothing: a damaged WebP with not even two frames that can be read.
    if (made != null) return made;
  }
  // Only GIFs and moving WebPs come here. img.decodeImage knows ten more formats, which would all stay in the app.
  final still = img.GifDecoder();
  final source = (still.isValidFile(bytes) ? still : img.WebPDecoder()).decode(bytes);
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
  // The image package gives every frame it makes the first one's time.
  for (var i = 0; i < sized.numFrames; i++) {
    sized.frames[i].frameDuration = source.frames[i].frameDuration;
  }
  return img.encodeGif(sized);
}

/// The part of a [w] x [h] picture that [a] (fractions) keeps: x, y, width, height.
(int, int, int, int) _area(List<double> a, int w, int h) {
  final x = (a[0] * w).round().clamp(0, w - 1);
  final y = (a[1] * h).round().clamp(0, h - 1);
  return (
    x,
    y,
    max(1, min((a[2] * w).round(), w - x)),
    max(1, min((a[3] * h).round(), h - y)),
  );
}

/// A GIF whose frames all have the same colours, its part [area] (x, y, width, height) made [sw] x [sh], the pixels
/// staying the numbers they are. Just what the image package makes of it, but only the pixels that are kept are drawn,
/// one frame at a time.
Uint8List _cropSame(_GifFrames frames, (int, int, int, int) area, int sw, int sh) {
  final (x, y, w, h) = area;
  final columns = [for (var i = 0; i < sw; i++) x + i * w ~/ sw];
  final palette = frames.colors.getPalette();
  final drawn = [for (var i = 0; i < 256; i++) i < palette.numColors && palette.getAlpha(i) != 0];
  final clear = frames.clear;
  var canvas = Uint8List(sw * sh)..fillRange(0, sw * sh, clear);
  final encoder = img.GifEncoder()..repeat = frames.loops;
  for (var i = 0; i < frames.count; i++) {
    final frame = frames.gif.decodeFrame(i)!, desc = frames.info.frames[i];
    final pixels = frame.toUint8List();
    // The columns and rows of what's kept that this frame has pixels for.
    final left = columns.where((c) => c < desc.x).length;
    final right = columns.where((c) => c < desc.x + frame.width).length;
    final rows = [
      for (var row = 0; row < sh; row++)
        if (y + row * h ~/ sh - desc.y case final r when r >= 0 && r < frame.height) (row * sw, r * frame.width - desc.x),
    ];
    final before = desc.disposal == 3 ? Uint8List.fromList(canvas) : null;
    for (final (to, from) in rows) {
      for (var c = left; c < right; c++) {
        final number = pixels[from + columns[c]];
        if (drawn[number]) canvas[to + c] = number;
      }
    }
    final out = img.Image(width: sw, height: sh, numChannels: 1, palette: palette)..toUint8List().setAll(0, canvas);
    // The image package gives one that's left on its own no time.
    encoder.addFrame(out, duration: frames.count > 1 ? desc.duration : null);
    if (before != null) {
      canvas = before;
    } else if (desc.disposal == 2) {
      for (final (to, _) in rows) {
        canvas.fillRange(to + left, to + right, clear);
      }
    }
  }
  return encoder.finish()!;
}

/// A moving picture's frames drawn one over the other, as browsers show them.
abstract class _Frames {
  int get width;
  int get height;

  /// How many frames there are to draw.
  int get count;

  /// Draws just the selected rectangle in [rgba], frame by frame, and gives how long each shows (ms). What a frame does
  /// affects only the same pixel in the following one, so pixels outside never enter.
  Iterable<int> eachCrop(int left, int top, int w, int h, Uint8List rgba);
}

/// Null when it isn't a moving WebP, or one the image package is to say no to: past its own limit.
_WebpFrames? _webpFrames(Uint8List bytes) {
  final webp = img.WebPDecoder(), info = webp.startDecode(bytes);
  if (info == null || !info.hasAnimation || info.frames.length < 2) return null;
  final long = info.width * info.height * info.frames.length > img.Decoder.defaultMaxPixels;
  return long ? null : _WebpFrames(webp, info);
}

class _WebpFrames implements _Frames {
  _WebpFrames(this.webp, this.info);
  final img.WebPDecoder webp;
  final img.WebPInfo info;
  @override
  int get width => info.width;
  @override
  int get height => info.height;
  @override
  int get count => info.frames.length;

  /// Just what the image package makes of them all at once.
  @override
  Iterable<int> eachCrop(int left, int top, int w, int h, Uint8List rgba) sync* {
    final pixels = Uint32List.view(rgba.buffer, rgba.offsetInBytes, w * h)..fillRange(0, w * h, 0);
    final mixed = img.Image(width: 1, height: 1, numChannels: 4), mixedPixel = Uint32List.sublistView(mixed.toUint8List());
    for (var i = 0; i < count; i++) {
      final frame = webp.decodeFrame(i);
      if (frame == null) continue; // damaged: left out
      final desc = info.frames[i], from = Uint32List.sublistView(frame.toUint8List());
      final x0 = max(left, desc.x), x1 = min(left + w, desc.x + frame.width);
      final y0 = max(top, desc.y), y1 = min(top + h, desc.y + frame.height);
      if (x1 <= x0 || y1 <= y0) {
        yield desc.duration;
        continue;
      }
      for (var y = y0; y < y1; y++) {
        var src = (y - desc.y) * frame.width + x0 - desc.x;
        var dst = (y - top) * w + x0 - left;
        for (var x = x0; x < x1; x++, src++, dst++) {
          final color = from[src], alpha = color >> 24;
          if (alpha == 255 || !desc.blendFrame) {
            pixels[dst] = color;
          } else if (alpha != 0) {
            // Partly see-through, over what's there: the image package mixes the two.
            mixedPixel[0] = pixels[dst];
            img.drawPixel(mixed, 0, 0, frame.getPixel(x - desc.x, y - desc.y));
            pixels[dst] = mixedPixel[0];
          }
        }
      }
      yield desc.duration;
      if (!desc.clearFrame) continue;
      for (var y = y0; y < y1; y++) {
        final start = (y - top) * w + x0 - left;
        pixels.fillRange(start, start + x1 - x0, 0);
      }
    }
  }
}

/// Null when it isn't a moving GIF, or one the image package is to say no to: past its own limit, unless it's to be of
/// [anyLength].
_GifFrames? _gifFrames(Uint8List bytes, {required bool anyLength}) {
  final gif = img.GifDecoder();
  if (gif.startDecode(bytes) == null || gif.numFrames() < 2) return null;
  final info = gif.info!;
  // startDecode already read every colour table and transparency index.
  // Inspect those directly instead of decompressing each frame twice.
  final first = info.frames.first.colorMap ?? info.globalColorMap;
  if (first == null) return null;
  final colours = first.getPalette().toUint8List();
  var same = true;
  for (var i = 1; i < gif.numFrames() && same; i++) {
    final p = info.frames[i].colorMap ?? info.globalColorMap;
    same = _equal(p?.getPalette().toUint8List(), colours);
  }
  final frames = _GifFrames(gif, info, bytes, same: same);
  final long = info.width * info.height * gif.numFrames() > img.Decoder.defaultMaxPixels;
  return frames.count == 0 || same && long && !anyLength ? null : frames;
}

bool _equal(Uint8List? a, Uint8List b) {
  if (a == null || a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

class _GifFrames implements _Frames {
  _GifFrames(this.gif, this.info, this.bytes, {required this.same});
  final img.GifDecoder gif;
  final img.GifInfo info;
  final Uint8List bytes;

  /// Whether every frame uses the same colours. With colours of their own they can only be drawn over each other in
  /// full colour: the image package does it in the new frame's, which turned whole pictures the wrong colours.
  final bool same;
  @override
  int get width => info.width;
  @override
  int get height => info.height;

  /// Not all that are in it: the decoder stops at one that sticks out of the picture.
  @override
  late final count = info.frames.takeWhile((f) => f.x + f.width <= width && f.y + f.height <= height).length;

  /// How often it plays, 0 for on and on. The image package gives it only together with every frame.
  int get loops {
    const tag = [0x21, 0xff, 11, 78, 69, 84, 83, 67, 65, 80, 69, 50, 46, 48, 3, 1]; // NETSCAPE2.0
    for (var i = bytes.indexOf(0x21); i >= 0 && i + tag.length + 2 <= bytes.length; i = bytes.indexOf(0x21, i + 1)) {
      var n = 1;
      while (n < tag.length && bytes[i + n] == tag[n]) {
        n++;
      }
      if (n == tag.length) return bytes[i + n] | bytes[i + n + 1] << 8;
    }
    return 0;
  }

  /// With the [same] colours in every frame: those.
  late final colors = (info.frames.first.colorMap ?? info.globalColorMap)!;

  /// The number of the colour of [colors] for where nothing is drawn: the see-through one, or the background's.
  int get clear {
    final through = colors.transparent, all = info.globalColorMap, back = info.backgroundColor?.r.toInt() ?? 0;
    if (through != null && through < colors.numColors) return through;
    if (all == null || back >= all.numColors) return 0;
    return colors.findColor(all.red(back), all.green(back), all.blue(back), 255);
  }

  @override
  Iterable<int> eachCrop(
    int left,
    int top,
    int w,
    int h,
    Uint8List rgba,
  ) sync* {
    final pixels = Uint32List.view(rgba.buffer, rgba.offsetInBytes, w * h)
      ..fillRange(0, w * h, 0);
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
        yield desc.duration * 10;
        continue;
      }
      final before = desc.disposal == 3 ? Uint32List.fromList(pixels) : null;
      final palette = frame.palette!;
      colors.fillRange(palette.numColors, 256, 0);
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
          final color = colors[indices[src++]];
          if (color != 0) pixels[dst] = color;
        }
      }
      yield desc.duration * 10;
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

  /// Each frame as shown (a full colour picture of the whole GIF, reused for the next frame: copy what's kept) and how
  /// long it shows (ms). One frame at a time, so a long GIF doesn't need them all in memory.
  Iterable<(img.Image, int)> each() sync* {
    var canvas = img.Image(
      width: width,
      height: height,
      numChannels: 4,
    ); // clear: see-through
    img.Image? before; // the picture before the last frame, for a frame that puts it back (disposal 3)
    final compositor = GifCompositor();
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
      if (!compositor.draw(canvas, frame, desc.x, desc.y)) {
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
            canvas.setPixelRgba(
              cx,
              cy,
              palette.getRed(c),
              palette.getGreen(c),
              palette.getBlue(c),
              255,
            );
          }
        }
      }
      yield (canvas, desc.duration * 10);
      last = desc;
    }
  }

  static void _clear(img.Image canvas, img.GifImageDesc frame) {
    final end = min(frame.x + frame.width, canvas.width);
    if (frame.x >= end) return;
    final pixels = canvas.toUint8List();
    for (var y = frame.y; y < min(frame.y + frame.height, canvas.height); y++) {
      final row = y * canvas.rowStride;
      pixels.fillRange(row + frame.x * 4, row + end * 4, 0);
    }
  }
}

/// The colours for a GIF of full colour [frames], learnt from up to 16 of them.
img.NeuralQuantizer _colours(List<img.Image> frames) => img.NeuralQuantizer(gifSample(frames), numberOfColors: 255);

/// Full colour [frames] ([width] x [height]) as a GIF with one colour table for all of them (see [_colours]), so the
/// colours stay right and don't flicker from frame to frame. The last colour is see-through.
Uint8List _encodeShared(img.NeuralQuantizer quantizer, Iterable<img.Image> frames, int width, int height) {
  final palette = img.PaletteUint8(256, 4);
  for (var i = 0; i < 255; i++) {
    final n = min(i, quantizer.palette.numColors - 1);
    palette.setRgba(
      i,
      quantizer.palette.getRed(n),
      quantizer.palette.getGreen(n),
      quantizer.palette.getBlue(n),
      255,
    );
  }
  palette.setRgba(255, 0, 0, 0, 0);
  return withGifMapper(
    quantizer.palette.toUint8List(),
    (map) => encodeMappedGif(
      frames,
      GifMapper(palette, quantizer, map),
      width: width,
      height: height,
    ),
  );
}

/// [rgba] pixels ([width] x [height]) as a JPEG: a wide photo is many times smaller than as a PNG, so banners load
/// quickly. Done away from the screen's thread where the platform allows.
Future<Uint8List> jpegOf(
  Uint8List rgba,
  int width,
  int height, {
  int quality = 88,
}) => compute(_jpeg, (rgba, width, height, quality));

Uint8List _jpeg((Uint8List, int, int, int) job) {
  final (rgba, width, height, quality) = job;
  final image = img.Image.fromBytes(
    width: width,
    height: height,
    bytes: rgba.buffer,
    numChannels: 4,
  );
  return img.encodeJpg(image, quality: quality);
}
