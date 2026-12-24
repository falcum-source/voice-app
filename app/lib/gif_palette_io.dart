import 'dart:ffi';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

typedef _Bytes = Pointer<Uint8>;
typedef _Map = void Function(_Bytes, _Bytes, _Bytes, Pointer<Uint32>, int, int);
typedef _NativeMap = Void Function(
  _Bytes,
  _Bytes,
  _Bytes,
  Pointer<Uint32>,
  UintPtr,
  UintPtr,
);

DynamicLibrary _library() => Platform.isAndroid
    ? DynamicLibrary.open('libdestinova_mic.so')
    : DynamicLibrary.process();

_Map? _lookup() {
  try {
    return _library().lookupFunction<_NativeMap, _Map>(
      'destinova_gif_indices_v1',
    );
  } on ArgumentError {
    return null; // Local build without the optional Rust archive.
  }
}

final _native = _lookup();

/// A palette, cache and one small transfer buffer shared across all frames of
/// this export. The worker runs synchronously on the crop isolate.
T withGifMapper<T>(
  Uint8List palette,
  T Function(void Function(Uint8List, Uint8List, int)? map) encode,
) {
  final native = _native;
  if (native == null || palette.length < 255 * 3) return encode(null);
  return using((arena) {
    const chunk = 4096;
    final colors = arena<Uint8>(255 * 3);
    colors.asTypedList(255 * 3).setRange(0, 255 * 3, palette);
    final cache = arena<Uint32>(65536);
    cache.asTypedList(65536).fillRange(0, 65536, 0);
    final input = arena<Uint8>(chunk * 4);
    final output = arena<Uint8>(chunk);
    final pixels = input.asTypedList(chunk * 4);
    final indices = output.asTypedList(chunk);
    return encode((src, dst, channels) {
      if ((channels != 3 && channels != 4) ||
          src.length != dst.length * channels) {
        throw ArgumentError('Expected packed RGB or RGBA pixels.');
      }
      for (var start = 0; start < dst.length; start += chunk) {
        final count = min(chunk, dst.length - start);
        pixels.setRange(0, count * channels, src, start * channels);
        native(colors, input, output, cache, count, channels);
        dst.setRange(start, start + count, indices);
      }
    });
  });
}

typedef _Resize = void Function(_Bytes, _Bytes, int, int, int, int);
typedef _NativeResize = Void Function(
  _Bytes,
  _Bytes,
  UintPtr,
  UintPtr,
  UintPtr,
  UintPtr,
);

_Resize? _lookupResize() {
  try {
    return _library().lookupFunction<_NativeResize, _Resize>(
      'destinova_gif_resize_v1',
    );
  } on ArgumentError {
    return null;
  }
}

final _resize = _lookupResize();

/// Keep the cropped canvas in native memory while compositing. Neither view
/// may escape the synchronous callback. The caller copies each reduced frame.
T withGifCanvas<T>(
  int width,
  int height,
  int w,
  int h,
  T Function(Uint8List?, Uint8List Function()?) draw,
) {
  final resize = _resize;
  if (resize == null ||
      width == w && height == h ||
      width * height > 0x1fffffff ||
      width > 65535 ||
      height > 65535 ||
      w <= 0 ||
      h <= 0 ||
      w > width ||
      h > height) {
    return draw(null, null);
  }
  return using((arena) {
    final canvas = arena<Uint8>(width * height * 4);
    final output = arena<Uint8>(w * h * 4);
    final pixels = canvas.asTypedList(width * height * 4)
      ..fillRange(0, width * height * 4, 0);
    final reduced = output.asTypedList(w * h * 4);
    return draw(pixels, () {
      resize(canvas, output, width, height, w, h);
      return reduced;
    });
  });
}
