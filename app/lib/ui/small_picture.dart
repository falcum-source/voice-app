import 'dart:math' as math;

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
  return sizedPreview(bytes, width: across, height: across, animated: pictureType(bytes) == 'image/gif');
}

/// Flutter counts the decoded frame, but a MemoryImage key also retains the
/// entire file. A tiny thumbnail can pin a multi-megabyte GIF and its codec
/// long after the download cache has evicted it.
ResizeImage sizedPreview(Uint8List bytes, {required int width, required int height, required bool animated}) {
  final image = MemoryImage(bytes);
  if (Desktop.available && (animated || bytes.lengthInBytes >= 64 << 10)) {
    return _VisiblePreview(image, width: width, height: height);
  }
  return ResizeImage(image, width: width, height: height, policy: ResizeImagePolicy.fit);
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
