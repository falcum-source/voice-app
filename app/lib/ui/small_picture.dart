import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../pictures.dart';

bool get mobilePictures => defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS;

/// A square thumbnail. For cover, preserve enough pixels on the shorter axis to
/// fill the crop. Keep the old 2x limit for extreme ratios and unknown formats.
ResizeImage smallPicture(BuildContext context, Uint8List bytes, double size, {bool cover = true}) {
  final pixels = size * MediaQuery.devicePixelRatioOf(context);
  var limit = pixels * 2;
  if (mobilePictures) {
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
  return ResizeImage(MemoryImage(bytes), width: across, height: across, policy: ResizeImagePolicy.fit);
}
