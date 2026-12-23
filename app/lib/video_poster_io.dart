import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;
import 'package:path_provider/path_provider.dart';

import 'core/pixels.dart';
import 'pictures.dart' show pictureSizeOf, pictureType;

/// The longest side of a video's first frame.
const posterSide = 640;

// Android and iPhone/iPad: a JPEG (MainActivity.kt, AppDelegate.swift). Windows: its pixels, from Windows' own
// thumbnail of the file (flutter_window.cpp, desktop.cpp).
const _files = MethodChannel('destinova/files');
const _desktop = MethodChannel('destinova/desktop');

Future<Uint8List?> videoPoster(Uint8List video, String type) async {
  if (!Platform.isAndroid && !Platform.isIOS && !Platform.isWindows) return null;
  File? file;
  try {
    // Each platform reads the video from a file (with an ending that says what it is).
    final ending = switch (type) {
      'video/quicktime' => 'mov',
      'video/webm' => 'webm',
      _ => 'mp4',
    };
    file = File('${(await getTemporaryDirectory()).path}/first-frame-${DateTime.now().microsecondsSinceEpoch}.$ending');
    await file.writeAsBytes(video);
    final args = {'path': file.path, 'size': posterSide};
    final reading = (Platform.isWindows ? _desktop : _files).invokeMethod<Object?>('videoFrame', args);
    final got = await reading.timeout(
      const Duration(seconds: 20),
      onTimeout: () {
        // Windows may still have the video open then, and not let it be deleted below: once it's done with it, too.
        reading.whenComplete(() => file?.delete()).ignore();
        return null;
      },
    );
    if (got is Uint8List && got.isNotEmpty) {
      if (readyVideoPoster(got)) return got;
      return await compute(_fromPicture, got);
    }
    if (got is Map) {
      final (width, height, pixels) = (got['width'], got['height'], got['pixels']);
      if (width is int && height is int && pixels is Uint8List && pixels.length >= width * height * 4) {
        return await compute(_fromPixels, (width, height, pixels));
      }
    }
    return null;
  } catch (_) {
    return null;
  } finally {
    file?.delete().ignore();
  }
}

/// The platform thumbnailers already return a scaled JPEG on modern
/// phones. Reserve room for the encrypted nonce and tag in the 1 MiB cap.
@visibleForTesting
bool readyVideoPoster(Uint8List jpeg) {
  if (jpeg.length + 28 > 1 << 20 ||
      pictureType(jpeg) != 'image/jpeg' ||
      jpeg[jpeg.length - 2] != 0xff ||
      jpeg.last != 0xd9) {
    return false;
  }
  final size = pictureSizeOf(jpeg);
  return size != null && math.max(size.$1, size.$2) <= posterSide;
}

Uint8List? _fromPicture(Uint8List bytes) {
  // Phones give a JPEG. Not img.decodeImage, which keeps the decoders of a dozen formats in the app.
  final image = img.decodeJpg(bytes);
  return image == null ? null : _jpeg(image);
}

/// Windows' pixels: blue, green, red and (unused) alpha, top row first.
Uint8List? _fromPixels((int, int, Uint8List) frame) {
  final (width, height, pixels) = frame;
  final image = fromBgra(width, height, pixels);
  return _jpeg(image);
}

Uint8List _jpeg(img.Image image) {
  final long = math.max(image.width, image.height);
  final fit = long <= posterSide
      ? image
      : image.width >= image.height
      ? img.copyResize(image, width: posterSide)
      : img.copyResize(image, height: posterSide);
  return img.encodeJpg(fit.numChannels == 4 ? fit.convert(numChannels: 3) : fit, quality: 80);
}
