import 'dart:async';
import 'dart:collection';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../desktop.dart';
import '../pictures.dart';

bool get mobilePictures => defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS;

/// A square thumbnail. For cover, preserve enough pixels on the shorter axis to
/// fill the crop. Keep the old 2x limit for extreme ratios and unknown formats.
ResizeImage smallPicture(BuildContext context, Uint8List bytes, double size, {bool cover = true}) {
  final pixels = size * MediaQuery.devicePixelRatioOf(context);
  var limit = pixels * 2;
  if (mobilePictures || Desktop.available) {
    if (!cover) {
      limit = pixels;
    } else {
      final dimensions = pictureSizeOf(bytes);
      if (dimensions != null) {
        final (w, h) = dimensions;
        limit = math.min(limit, pixels * math.max(w, h) / math.min(w, h));
      }
    }
  }
  final across = math.max(1, limit.ceil());
  return sizedPreview(bytes, width: across, height: across);
}

// Round to steps of 32 physical pixels so dragging a window edge doesn't
// restart the banner animation at every pixel.
ResizeImage bannerPicture(BuildContext context, Uint8List bytes, double width) {
  final pixels = width.isFinite ? (width * MediaQuery.devicePixelRatioOf(context) / 32).ceil() * 32 : 1920;
  return sizedPreview(bytes, width: pixels.clamp(1, 1920), height: 1080);
}

/// Flutter counts the decoded frame, but a MemoryImage key also retains the
/// entire file. A tiny thumbnail can pin a multi-megabyte GIF and its codec
/// long after the download cache has evicted it.
ResizeImage sizedPreview(Uint8List bytes, {required int width, required int height, bool? animated}) {
  if (Desktop.available && (bytes.lengthInBytes >= 64 << 10 || (animated ?? mayAnimate(bytes)))) {
    return _VisiblePreview(_LargeSource(bytes), width: width, height: height);
  }
  return ResizeImage(MemoryImage(bytes), width: width, height: height, policy: ResizeImagePolicy.fit);
}

class _VisiblePreview extends ResizeImage {
  const _VisiblePreview(super.imageProvider, {required super.width, required super.height})
      : super(policy: ResizeImagePolicy.fit);

  @override
  ImageStreamCompleter loadImage(ResizeImageKey key, ImageDecoderCallback decode) {
    final stream = super.loadImage(key, decode);
    // Keep sharing the decode across visible widgets. A cache clear can
    // also remove a pending listener, before the first frame was ready.
    stream.addOnLastListenerRemovedCallback(() {
      final cache = PaintingBinding.instance.imageCache;
      if (cache.statusForKey(key).keepAlive) cache.evict(key, includeLive: false);
    });
    return stream;
  }
}

// Wait before copying into an ImmutableBuffer. Loading a whole grid at
// once duplicates every file in native memory before the first decode.
// Release the slot on the first frame or error, even for an animation.
class _LargeSource extends MemoryImage {
  const _LargeSource(super.bytes);

  static const _parallel = 3;
  static int _inUse = 0;
  static final _waiting = Queue<Completer<void>>();

  Future<ui.Codec> _open(ImageDecoderCallback decode) async {
    if (_inUse == _parallel) {
      final ready = Completer<void>();
      _waiting.add(ready);
      await ready.future;
    } else {
      _inUse++;
    }
    return decode(await ui.ImmutableBuffer.fromUint8List(bytes));
  }

  @override
  ImageStreamCompleter loadImage(MemoryImage key, ImageDecoderCallback decode) {
    final stream = MultiFrameImageStreamCompleter(codec: _open(decode), scale: scale);
    late final ImageStreamListener listener;
    void ready() {
      stream.removeListener(listener);
      if (_waiting.isEmpty) {
        _inUse--;
      } else {
        _waiting.removeFirst().complete();
      }
    }

    listener = ImageStreamListener((image, _) {
      image.dispose();
      ready();
    }, onError: (_, _) => ready());
    stream.addListener(listener);
    return stream;
  }
}

// An animated PNG must declare acTL before the first image data chunk.
bool mayAnimate(Uint8List bytes) {
  switch (pictureType(bytes)) {
    case 'image/jpeg':
      return false;
    case 'image/webp':
      return bytes.length > 20 && bytes[12] == 0x56 && bytes[15] == 0x58 && (bytes[20] & 2) != 0;
    case 'image/png':
      final data = ByteData.sublistView(bytes);
      for (var i = 8; i + 8 <= bytes.length && i < 4096; i += data.getUint32(i) + 12) {
        final type = data.getUint32(i + 4);
        if (type == 0x49444154) return false; // IDAT
        if (type == 0x6163544c) return true; // acTL
      }
      return true;
    default:
      return true;
  }
}
