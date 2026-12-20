// Banner pictures across the top of profile cards (and servers' channel lists and invites): fetched by user (or
// server) and version (so a new one is never mixed up with
// the old), kept for the most recently seen people, and made wide (3:1) on this device before they're uploaded (GIFs
// go as they are, to stay animated).
import 'dart:async';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

import 'api.dart';
import 'avatars.dart';
import 'image_resources.dart';
import 'media_budget.dart';
import 'moving_picture.dart';
import 'picture_cache.dart';

class Banners {
  Banners._();
  static final instance = Banners._();

  /// How many banners are kept in memory (most are a few hundred KB, a moving one up to 10 MB), and how many bytes
  /// in all.
  static const _keep = 24;
  final _pictures = <String, Uint8List>{}; // in the order they were last used
  final _loading = <String, Future<Uint8List?>>{};
  Api? _api;

  int _bytes = 0;
  bool _constrained = false;

  void setConstrained(bool value) {
    _constrained = value;
    if (value) _trim();
  }

  void forgetPictures() {
    retainedMedia.clear(this);
    _pictures.clear();
    _bytes = 0;
  }

  static String _key(String userId, String version) => '$userId@$version';

  // Pictures come from the server the app's signed in to, the same one profile pictures come from; a new server (or
  // signing out) starts afresh.
  Api? get _current {
    final api = Avatars.instance.api;
    if (!identical(api, _api)) {
      _api = api;
      forgetPictures();
      _loading.clear();
    }
    return api;
  }

  /// The banner if it's already here (so it shows without a flicker).
  Uint8List? ready(String userId, String version) => _ready(_key(userId, version));

  /// A server's banner if it's already here.
  Uint8List? readyServer(String groupId, String version) => _ready(_key('server:$groupId', version));

  Uint8List? _ready(String key) {
    _current;
    final bytes = _pictures.remove(key);
    if (bytes != null) {
      _pictures[key] = bytes;
      retainedMedia.touch(this, key);
    }
    return bytes;
  }

  /// Someone's banner picture, [version] from their ProfileLook. Null when they have none or it couldn't be loaded.
  Future<Uint8List?> of(String userId, String version) =>
      _of(_key(userId, version), (api) => api.banner(userId, version));

  /// A server's banner picture, [version] from its Group or InviteInfo.
  Future<Uint8List?> ofServer(String groupId, String version) =>
      _of(_key('server:$groupId', version), (api) => api.groupBanner(groupId, version));

  Future<Uint8List?> _of(String key, Future<Uint8List?> Function(Api api) fetch) {
    final have = _ready(key);
    if (have != null) return SynchronousFuture(have);
    final api = _current;
    if (api == null) return SynchronousFuture(null);
    return _loading[key] ??= () async {
      try {
        // A banner never changes under the same version, so one kept on this device from before is used as it is.
        final kept = await cachedPicture(api.baseUrl, 'banner:$key');
        if (kept != null) {
          if (identical(api, _api)) _put(key, kept.$1);
          return kept.$1;
        }
        final bytes = await fetch(api);
        if (bytes != null && identical(api, _api)) _put(key, bytes);
        if (bytes != null) unawaited(cachePicture(api.baseUrl, 'banner:$key', bytes));
        return bytes;
      } catch (_) {
        return null; // offline or a server error: the card shows its colour instead
      } finally {
        if (identical(api, _api)) _loading.remove(key);
      }
    }();
  }

  /// Keeps a banner you just uploaded, so your card shows it without downloading it again.
  void put(String userId, String version, Uint8List bytes) => _keepUploaded(_key(userId, version), bytes);

  /// Keeps a server banner you just uploaded.
  void putServer(String groupId, String version, Uint8List bytes) =>
      _keepUploaded(_key('server:$groupId', version), bytes);

  void _keepUploaded(String key, Uint8List bytes) {
    final api = _current;
    _put(key, bytes);
    if (api != null) unawaited(cachePicture(api.baseUrl, 'banner:$key', bytes));
  }

  void _put(String key, Uint8List bytes) {
    retainedMedia.remove(this, key);
    _remove(key);
    if (_constrained && bytes.length > _budget) return;
    _bytes += bytes.length;
    _pictures[key] = bytes;
    retainedMedia.keep(this, key, bytes, () => _remove(key));
    _trim();
  }

  int get _budget => _constrained ? 4 << 20 : retainedMedia.limit;

  void _remove(String key) {
    _bytes -= _pictures.remove(key)?.length ?? 0;
  }

  void _trim() {
    while (_pictures.length > _keep || _bytes > _budget) {
      final oldest = _pictures.keys.first;
      retainedMedia.remove(this, oldest);
      _remove(oldest);
    }
  }
}

/// The most a banner can be (moving ones go up as they are).
const maxBannerBytes = 10 * 1024 * 1024;

/// A GIF or a moving WebP: these go up as they are, so they keep moving.
bool isMovingBanner(Uint8List bytes) => isGif(bytes) || _isAnimatedWebp(bytes);

bool _isAnimatedWebp(Uint8List bytes) {
  if (bytes.length < 30) return false;
  if (String.fromCharCodes(bytes.sublist(0, 4)) != 'RIFF' || String.fromCharCodes(bytes.sublist(8, 12)) != 'WEBP') return false;
  // An extended WebP (VP8X) says in its flags whether it moves.
  return String.fromCharCodes(bytes.sublist(12, 16)) == 'VP8X' && bytes[20] & 0x02 != 0;
}

/// A banner's shape: 16:9, like 1920 x 1080.
const bannerAspect = 16 / 9;

/// Gets a chosen banner ready to upload: (bytes, type). GIFs stay as they are, so they keep moving (they're shown
/// cropped to fit; framed ones are cut to [area] at up to 960 x 540, so they stay small); anything else becomes a
/// 1920 x 1080 JPEG of [area] (see [widePicture]).
Future<(Uint8List, String)> prepareBanner(Uint8List bytes, {Rect? area}) async {
  if (isMovingBanner(bytes)) {
    // Cropped to [area] (every frame, as a GIF), or as it is without one or when the cropping can't read it.
    if (area != null) {
      try {
        final cropped = await cropMoving(bytes, area, width: 960, height: 540);
        if (cropped.length > maxBannerBytes) throw ApiException(413, 'That moving picture is too big. Banners can be up to 10 MB.');
        return (cropped, 'image/gif');
      } on ApiException {
        rethrow;
      } catch (_) {}
    }
    if (bytes.length > maxBannerBytes) throw ApiException(413, 'That moving picture is too big. Banners can be up to 10 MB.');
    return (bytes, isGif(bytes) ? 'image/gif' : 'image/webp');
  }
  try {
    return (await widePicture(bytes, area: area), 'image/jpeg');
  } catch (_) {
    throw ApiException(0, 'That file isn’t a picture the app can read. Try a JPEG, PNG or GIF.');
  }
}

/// Makes a picture a [width] x [height] JPEG (banners have no see-through parts, and a JPEG is far smaller). [area]: the part to keep, as fractions of the picture's width and height
/// (as the framing dialog gives it); without, the widest strip of the right shape from the middle.
Future<Uint8List> widePicture(Uint8List bytes, {int width = 1920, int height = 1080, Rect? area}) async {
  final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
  // Decoded at no more than about the final size of the part kept, so big phone photos don't use lots of memory.
  final codec = await ui.instantiateImageCodecWithSize(
    buffer,
    getTargetSize: (w, h) {
      final kept = area == null ? min(w.toDouble(), h * width / height) : area.width * w;
      final scale = width * 1.5 / kept;
      if (scale >= 1) return ui.TargetImageSize(width: w, height: h);
      return ui.TargetImageSize(width: max(1, (w * scale).round()), height: max(1, (h * scale).round()));
    },
  );
  final image = await takeFirstFrame(codec);
  final ByteData? rgba;
  try {
    final Rect from;
    if (area == null) {
      final w = min(image.width.toDouble(), image.height * width / height);
      final h = w * height / width;
      from = Rect.fromLTWH((image.width - w) / 2, (image.height - h) / 2, w, h);
    } else {
      from = Rect.fromLTWH(
        area.left * image.width,
        area.top * image.height,
        area.width * image.width,
        area.height * image.height,
      );
    }
    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder).drawImageRect(
      image,
      from,
      Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
      ui.Paint()..filterQuality = ui.FilterQuality.high,
    );
    rgba = await drawingBytes(recorder, width, height, format: ui.ImageByteFormat.rawRgba);
  } finally {
    image.dispose();
  }
  if (rgba == null) throw ApiException(0, 'That picture couldn’t be read.');
  return jpegOf(rgba.buffer.asUint8List(rgba.offsetInBytes, rgba.lengthInBytes), width, height);
}
