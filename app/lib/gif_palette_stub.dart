import 'dart:typed_data';

/// Builds without a native mapper use package:image.
T withGifMapper<T>(
  Uint8List palette,
  T Function(void Function(Uint8List, Uint8List, int)? map) encode,
) => encode(null);

T withGifCanvas<T>(
  int width,
  int height,
  int w,
  int h,
  T Function(Uint8List?, Uint8List Function()?) draw,
) => draw(null, null);
