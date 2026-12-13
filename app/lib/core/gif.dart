import 'dart:typed_data';

import 'package:image/image.dart' as img;

import 'core.dart';

/// Reuse one input buffer for the whole animation. The last palette entry
/// is always transparent, so its first byte carries the channel count.
class GifMapper {
  GifMapper(this.palette, this.quantizer);
  final img.PaletteUint8 palette;
  final img.NeuralQuantizer quantizer;
  Uint8List? _input;

  void map(img.Image frame, Uint8List indices) {
    final channels = frame.numChannels;
    final size = 1024 + indices.length * channels;
    if (coreAvailable &&
        indices.length >= 1024 &&
        size <= 32 << 20 &&
        frame.format == img.Format.uint8 &&
        !frame.hasPalette &&
        (channels == 3 || channels == 4) &&
        frame.rowStride == frame.width * channels) {
      if (_input?.length != size) {
        _input = Uint8List(size)..setRange(0, 1020, palette.toUint8List());
      }
      final input = _input!;
      input[1020] = channels;
      input.setRange(1024, size, frame.toUint8List());
      final packed = CoreOp.gifIndices.bytes(input);
      if (packed != null && packed.length == (indices.length + 3) ~/ 4) {
        indices.setRange(0, indices.length, Uint8List.sublistView(packed));
        return;
      }
    }
    for (final p in frame) {
      indices[p.y * frame.width + p.x] = p.a < 128
          ? 255
          : quantizer.getColorIndexRgb(p.r.toInt(), p.g.toInt(), p.b.toInt());
    }
  }
}

/// A composited GIF canvas has four tightly packed byte channels. Copy
/// only the selected rectangle, reusing the bridge input across frames.
class GifCrop {
  GifCrop(this.x, this.y, this.width, this.height, this.outWidth, this.outHeight);
  final int x, y, width, height, outWidth, outHeight;
  Uint8List? _input;

  img.Image resize(img.Image canvas) {
    final resize = width != outWidth || height != outHeight;
    final size = width * height * 4 + 16;
    if (resize &&
        coreAvailable &&
        width * height >= 4096 &&
        size <= 8 << 20 &&
        canvas.numChannels == 4 &&
        !canvas.hasPalette &&
        canvas.format == img.Format.uint8) {
      final input = _input ??= Uint8List(size);
      final header = ByteData.sublistView(input, 0, 16);
      header.setUint32(0, width, Endian.little);
      header.setUint32(4, height, Endian.little);
      header.setUint32(8, outWidth, Endian.little);
      header.setUint32(12, outHeight, Endian.little);
      final pixels = canvas.toUint8List();
      final stride = canvas.rowStride;
      if (width * 4 == stride) {
        input.setRange(16, size, pixels, y * stride);
      } else {
        for (var row = 0; row < height; row++) {
          final at = 16 + row * width * 4;
          input.setRange(at, at + width * 4, pixels, (y + row) * stride + x * 4);
        }
      }
      final result = CoreOp.gifResize.bytes(input);
      if (result != null && result.length == outWidth * outHeight) {
        final image = img.Image(width: outWidth, height: outHeight, numChannels: 4);
        image.toUint8List().setAll(0, Uint8List.sublistView(result));
        return image;
      }
    }
    final crop = img.copyCrop(canvas, x: x, y: y, width: width, height: height);
    return resize
        ? img.copyResize(crop, width: outWidth, height: outHeight, interpolation: img.Interpolation.average)
        : crop;
  }
}

/// Copy RGB samples for palette training without constructing a pixel
/// object for each lookup. Keep the same RGB even behind transparent pixels.
img.Image gifSample(List<img.Image> frames) {
  final w = frames.first.width;
  final h = frames.first.height;
  final step = (frames.length + 15) ~/ 16;
  final count = (frames.length + step - 1) ~/ step;
  final sample = img.Image(width: w, height: h * count, numChannels: 3);
  final target = sample.toUint8List();
  for (var k = 0; k < count; k++) {
    final frame = frames[k * step];
    final channels = frame.numChannels;
    var at = k * w * h * 3;
    if (frame.format == img.Format.uint8 &&
        !frame.hasPalette &&
        frame.width == w &&
        frame.height == h &&
        frame.rowStride == w * channels &&
        (channels == 3 || channels == 4)) {
      final src = frame.toUint8List();
      if (channels == 3) {
        target.setRange(at, at + w * h * 3, src);
      } else {
        for (var i = 0; i < w * h * 4; i += 4) {
          target[at++] = src[i];
          target[at++] = src[i + 1];
          target[at++] = src[i + 2];
        }
      }
    } else {
      for (final p in frame) {
        sample.setPixelRgb(p.x, k * h + p.y, p.r, p.g, p.b);
      }
    }
  }
  return sample;
}

/// Composite only the changed rectangle. Bound scratch memory and leave
/// small frames to the local path where copying would dominate.
class GifCompositor {
  Uint8List? _input;

  bool draw(img.Image canvas, img.Image frame, int x, int y) {
    final w = frame.width;
    final h = frame.height;
    final count = w * h;
    if (!coreAvailable ||
        count < 4096 ||
        count > 1 << 20 ||
        x < 0 ||
        y < 0 ||
        x + w > canvas.width ||
        y + h > canvas.height ||
        canvas.numChannels != 4 ||
        canvas.format != img.Format.uint8 ||
        canvas.hasPalette ||
        !frame.hasPalette ||
        frame.rowStride != w ||
        frame.format != img.Format.uint8) {
      return false;
    }
    final size = 1024 + 5 * count;
    if (_input?.length != size) _input = Uint8List(size);
    final input = _input!;
    final palette = frame.palette!;
    input.fillRange(0, 1024, 0);
    for (var i = 0; i < palette.numColors && i < 256; i++) {
      if (palette.getAlpha(i) == 0) continue;
      input[4 * i] = palette.getRed(i).toInt();
      input[4 * i + 1] = palette.getGreen(i).toInt();
      input[4 * i + 2] = palette.getBlue(i).toInt();
      input[4 * i + 3] = 255;
    }
    input.setRange(1024, 1024 + count, frame.toUint8List());
    final pixels = canvas.toUint8List();
    final offset = y * canvas.rowStride + x * 4;
    for (var row = 0; row < h; row++) {
      final at = 1024 + count + row * w * 4;
      input.setRange(at, at + w * 4, pixels, offset + row * canvas.rowStride);
    }
    final result = CoreOp.gifComposite.bytes(input);
    if (result == null || result.length != count) return false;
    final bytes = Uint8List.sublistView(result);
    for (var row = 0; row < h; row++) {
      final at = offset + row * canvas.rowStride;
      pixels.setRange(at, at + w * 4, bytes, row * w * 4);
    }
    return true;
  }
}
