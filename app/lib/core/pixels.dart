import 'dart:typed_data';

import 'package:image/image.dart' as img;

import 'core.dart';

/// The native desktop channels return packed BGRA with the top row first.
img.Image fromBgra(int width, int height, Uint8List pixels) {
  final bytes = Uint8List.sublistView(pixels, 0, width * height * 4);
  final rgba = CoreOp.bgra.bytes(bytes);
  if (rgba != null && rgba.length == width * height) {
    final image = img.Image(width: width, height: height, numChannels: 4);
    image.toUint8List().setAll(0, Uint8List.sublistView(rgba));
    return image;
  }
  return img.Image.fromBytes(
    width: width,
    height: height,
    bytes: pixels.buffer,
    bytesOffset: pixels.offsetInBytes,
    numChannels: 4,
    rowStride: width * 4,
    order: img.ChannelOrder.bgra,
  );
}
