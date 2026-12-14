import 'dart:typed_data';
import 'dart:ui' as ui;

/// Takes ownership of the codec. The caller owns the returned image.
Future<ui.Image> takeFirstFrame(ui.Codec codec) async {
  try {
    return (await codec.getNextFrame()).image;
  } finally {
    codec.dispose();
  }
}

/// Reads a finished drawing, releasing both native objects even when rasterizing
/// or encoding fails. The caller still owns any source images.
Future<ByteData?> drawingBytes(
  ui.PictureRecorder recorder,
  int width,
  int height, {
  ui.ImageByteFormat format = ui.ImageByteFormat.png,
}) async {
  final picture = recorder.endRecording();
  late final ui.Image image;
  try {
    image = await picture.toImage(width, height);
  } finally {
    picture.dispose();
  }
  try {
    return await image.toByteData(format: format);
  } finally {
    image.dispose();
  }
}
