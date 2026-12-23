import 'dart:async';
import 'dart:collection';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../desktop.dart';
import '../memory_trim.dart';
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
ResizeImage bannerPicture(BuildContext context, Uint8List bytes, double width) =>
    sizedPreview(bytes, width: bannerPixels(context, width), height: 1080);

/// How many pixels a banner [width] wide is decoded at, and loaded at (see ShownBanner).
int bannerPixels(BuildContext context, double width) =>
    (width.isFinite ? (width * MediaQuery.devicePixelRatioOf(context) / 32).ceil() * 32 : 1920).clamp(1, 1920);

/// Flutter counts the decoded frame, but a MemoryImage key also retains the
/// entire file. A tiny thumbnail can pin a multi-megabyte GIF and its codec
/// long after the download cache has evicted it. Photos on phones and the
/// website stay in Flutter's cache, so they show at once on scrolling back.
ResizeImage sizedPreview(Uint8List bytes, {required int width, required int height, bool? animated}) {
  final moving = animated ?? mayAnimate(bytes);
  // The apps always decode a moving picture at its own size. Asked for at one size everywhere, it is decoded once for
  // all the places showing it. The website's decoder does make its frames smaller.
  if (!kIsWeb && moving && _movingGif(bytes)) width = height = 1024;
  if (moving || (Desktop.available && bytes.lengthInBytes >= 64 << 10)) {
    return _VisiblePreview(_LargeSource(bytes), width: width, height: height);
  }
  return ResizeImage(MemoryImage(bytes), width: width, height: height, policy: ResizeImagePolicy.fit);
}

/// Has a moving [preview] start over the next time it plays. Whatever still shows it carries on.
void forgetPreview(ResizeImage preview) =>
    preview.obtainKey(ImageConfiguration.empty).then((key) => _PreviewStream._current[key]?._forget());

/// Lets go of previews out of view past what may be kept now (see [_PreviewStream]).
void trimHiddenPreviews() => _PreviewStream._trim();

class _VisiblePreview extends ResizeImage {
  const _VisiblePreview(super.imageProvider, {required super.width, required super.height})
      : super(policy: ResizeImagePolicy.fit);

  @override
  ImageStreamCompleter loadImage(ResizeImageKey key, ImageDecoderCallback decode) =>
      (super.loadImage(key, decode) as _PreviewStream).._follow(key, (imageProvider as MemoryImage).bytes);
}

/// A preview that leaves Flutter's cache when nothing shows it any more: at
/// once on Windows, on phones and the website once the ones hidden since take
/// too much memory, so scrolling back a little shows them right away.
///
/// A picture that pauses (chat scrolling, another window in front) stops
/// listening too, but keeps a handle on its stream. Count those, or a GIF
/// still on screen would be decoded again and start over each time.
class _PreviewStream extends MultiFrameImageStreamCompleter {
  _PreviewStream({required super.codec, required super.scale});

  // The stream the cache has for each preview, the hidden ones, longest ago first, and those hidden just now.
  static final _current = <Object, _PreviewStream>{};
  static final _hidden = <_PreviewStream>{};
  static final _leaving = <_PreviewStream>{};
  static int _hiddenBytes = 0;
  static int get _limit => Desktop.available ? 0 : MemoryTrim.hiddenPreviews;

  Object? _key;
  int _cost = 0;
  int _handles = 0;
  bool _forgotten = false;

  void _follow(Object key, Uint8List file) {
    final (w, h) = pictureSizeOf(file) ?? (512, 512);
    _key = key;
    // The file here, the decoder's copy of it, and three frames in the apps: the one shown, the next one, and the one
    // the decoder goes on from.
    _cost = file.lengthInBytes * 2 + w * h * 4 * (kIsWeb ? 1 : 3);
    _current[key]?._shown(); // cleared from the cache meanwhile
    _current[key] = this;
  }

  @override
  void addListener(ImageStreamListener listener) {
    _shown();
    super.addListener(listener);
  }

  @override
  void removeListener(ImageStreamListener listener) {
    super.removeListener(listener);
    // The cache lets go of its handle for pictures in use after this frame.
    _check(1);
  }

  @override
  ImageStreamCompleterHandle keepAlive() {
    _handles++;
    return _Handle(super.keepAlive(), () {
      _handles--;
      _check(0);
    });
  }

  @override
  void onDisposed() {
    _shown();
    if (identical(_current[_key], this)) _current.remove(_key);
    super.onDisposed();
  }

  void _check(int leaving) {
    if (hasListeners || !identical(_current[_key], this)) return;
    final cache = PaintingBinding.instance.imageCache;
    final status = cache.statusForKey(_key!);
    if (_handles > leaving + (status.keepAlive ? 1 : 0) + (status.live ? 1 : 0)) return;
    if (!status.keepAlive) {
      // With animations off, a picture is looked up without being listened to. Flutter then counts it as in use for
      // good, also once nothing shows it.
      if (status.live) cache.evict(_key!);
      return;
    }
    if (_leaving.contains(this) || _hidden.contains(this)) return;
    // One that takes more than all of them may would only push the others out first.
    if (_forgotten || _cost > _limit) return _drop();
    if (_leaving.isEmpty) scheduleMicrotask(_left);
    _leaving.add(this);
  }

  /// A page that closes hides all of its pictures at once, the first in its list first. Those are the ones in view when
  /// it's opened again (a chat's list starts with the newest message), so they're the last to go.
  static void _left() {
    for (final stream in _leaving.toList().reversed) {
      _hidden.add(stream);
      _hiddenBytes += stream._cost;
    }
    _leaving.clear();
    _trim();
  }

  void _forget() {
    _forgotten = true;
    if (_leaving.contains(this) || _hidden.contains(this)) _drop();
  }

  void _shown() {
    _leaving.remove(this);
    if (_hidden.remove(this)) _hiddenBytes -= _cost;
  }

  void _drop() {
    _shown();
    PaintingBinding.instance.imageCache.evict(_key!);
  }

  static void _trim() {
    while (_hiddenBytes > _limit) {
      _hidden.first._drop();
    }
  }
}

class _Handle implements ImageStreamCompleterHandle {
  _Handle(this._handle, this._released);
  final ImageStreamCompleterHandle _handle;
  final VoidCallback _released;

  @override
  void dispose() {
    _handle.dispose();
    _released();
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
    return _decode(decode);
  }

  Future<ui.Codec> _decode(ImageDecoderCallback decode) async =>
      decode(await ui.ImmutableBuffer.fromUint8List(bytes));

  @override
  ImageStreamCompleter loadImage(MemoryImage key, ImageDecoderCallback decode) {
    // Phones and the website start them all at once, like any other picture.
    if (!Desktop.available) return _PreviewStream(codec: _decode(decode), scale: scale);
    final stream = _PreviewStream(codec: _open(decode), scale: scale);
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

// Whether this is a GIF with at least two whole frames. A picture with only one is decoded at the size asked for.
final _twoFrames = Expando<bool>();
bool _movingGif(Uint8List bytes) =>
    pictureType(bytes) == 'image/gif' && (_twoFrames[bytes] ??= _hasTwoFrames(bytes));

bool _hasTwoFrames(Uint8List b) {
  int colours(int flags) => flags & 0x80 == 0 ? 0 : 3 << ((flags & 7) + 1);
  if (b.length < 13) return false;
  var i = 13 + colours(b[10]);
  for (var frames = 0; i + 10 < b.length;) {
    final block = b[i];
    if (block == 0x2C) {
      i += 11 + colours(b[i + 9]); // its place and size, its own colours, the code size
    } else if (block == 0x21) {
      i += 2;
    } else {
      return false;
    }
    // Then pieces of up to 255 bytes, until an empty one.
    while (i < b.length && b[i] != 0) {
      i += b[i] + 1;
    }
    if (++i > b.length) return false;
    if (block == 0x2C && ++frames == 2) return true;
  }
  return false;
}
