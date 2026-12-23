// Profile pictures: fetched from the server by username, kept for a few minutes and shared by every Avatar on screen,
// and made small and square on this device before they're uploaded (GIFs go as they are, to stay animated).
import 'dart:async';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

import 'api.dart';
import 'desktop.dart';
import 'image_resources.dart';
import 'core/core.dart';
import 'moving_picture.dart';
import 'picture_cache.dart';

class Avatars {
  Avatars._();
  static final instance = Avatars._();

  /// Set by the app's state; pictures aren't fetched without it.
  Api? api;

  static const _fresh = Duration(minutes: 5);

  /// How many people's pictures are kept (and how many bytes in all), besides the ones on screen: the ones used
  /// longest ago that nothing shows are forgotten, and fetched again if they show again.
  static const _keep = 200;
  static const _keepBytes = 25 << 20;
  final _pictures = <String, _Picture>{}; // in the order they were last asked for
  int _bytes = 0; // of the pictures in [_pictures]
  final _fetchedAt = <String, DateTime>{};
  final _loading = <String, Object>{};
  final _versions = <String, String?>{}; // null for someone without a picture
  _Check? _check;
  DateTime _checkedAt = DateTime(0);

  /// Someone's picture (null while loading or when they have none). Fetched the first time it's asked for, and
  /// again once it's a few minutes old, so other people's changes show up.
  ValueListenable<Uint8List?> of(String username) {
    final key = username.toLowerCase();
    final picture = _used(key);
    final at = _fetchedAt[key];
    if (api != null && !_loading.containsKey(key) && (at == null || DateTime.now().difference(at) > _fresh)) {
      unawaited(_load(key, picture));
    }
    return picture;
  }

  /// [key]'s picture, now the last used, and the oldest unshown ones forgotten past [_keep] or [_keepBytes].
  _Picture _used(String key) {
    final picture = _pictures.remove(key) ?? _Picture();
    _pictures[key] = picture;
    _trim(key);
    return picture;
  }

  void _trim(String key) {
    final remove = evictionKeys(_pictures, _bytes, _keep, _keepBytes,
        (id, p) => id == key || p.shown ? -1 : (p.value?.length ?? 0));
    for (final old in remove) {
      final p = _pictures[old]!;
      _pictures.remove(old);
      p.value = null; // counted out of [_bytes]
      _forget(old);
    }
  }

  void _forget(String key) {
    _loading.remove(key);
    _fetchedAt.remove(key);
    _versions.remove(key);
  }

  Future<void> _load(String key, ValueNotifier<Uint8List?> picture) async {
    // A trim can remove and then recreate this entry before the old fetch finishes.
    final request = _loading[key] = Object();
    final asked = api!;
    bool current() => api == asked && identical(_loading[key], request) && identical(_pictures[key], picture);
    final server = asked.baseUrl, kept = 'avatar:$key', none = 'no avatar:$key';
    try {
      // The one kept on this device from before shows at once; the server is then asked only whether it changed.
      if (picture.value == null) {
        final had = await cachedPicture(server, kept);
        if (had == null) {
          if (!_versions.containsKey(key) && await cachedPicture(server, none) != null && current()) _versions[key] = null;
        } else if (current() && picture.value == null) {
          picture.value = had.$1;
          _versions[key] = had.$2;
          _trim(key);
        }
      }
      if (!current()) return;
      // Someone new is asked for at once. For the others it's only whether they changed, asked for all of them together.
      final version = _versions[key];
      final known = _versions.containsKey(key) && (version == null) == (picture.value == null);
      final changed = known ? await _changed(asked, key, version) : null;
      if (!current() || (changed != null && !changed.containsKey(key))) return;
      final answer = changed != null && changed[key] == null
          ? (null, null)
          : await asked.avatar(key, version: picture.value == null ? null : version);
      // (Not if it was forgotten meanwhile: it would count towards the kept bytes.)
      if (answer != null && current()) {
        picture.value = answer.$1;
        _versions[key] = answer.$2;
        _trim(key);
        final bytes = answer.$1;
        if (bytes == null) {
          unawaited(uncachePicture(server, kept));
          unawaited(cachePicture(server, none, Uint8List(1)));
        } else {
          if (known && version == null) unawaited(uncachePicture(server, none));
          unawaited(cachePicture(server, kept, bytes, version: answer.$2));
        }
      }
    } catch (_) {
      // Offline or a server error: keep what's shown and try again later.
    } finally {
      if (current()) _fetchedAt[key] = DateTime.now();
      if (identical(_loading[key], request)) _loading.remove(key);
    }
  }

  /// Whose pictures changed since [key]'s [version] and those of whoever else is due at the same moment (everyone on
  /// screen when the app starts), or null when that has to be asked per person. One request each also meant a
  /// connection each. Going through a long list brings new people with every frame: those are asked about every half a
  /// second (their pictures from this device already show).
  Future<Map<String, String?>?> _changed(Api api, String key, String? version) {
    var check = _check;
    if (check == null || check.api != api || check.known.length >= 200) {
      final recent = DateTime.now().difference(_checkedAt).abs() < const Duration(milliseconds: 500);
      check = _check = _Check(api, Duration(milliseconds: recent ? 500 : 20), () {
        _check = null;
        _checkedAt = DateTime.now();
      });
    }
    check.known[key] = version;
    return check.answer.future;
  }

  /// Someone's picture as a still image (a GIF's first frame), for a notification: the one already here if it's
  /// fresh, else fetched (waiting a few seconds at most). Null when they have none or it can't be had.
  Future<Uint8List?> still(String username) async {
    final key = username.toLowerCase();
    final picture = _used(key);
    final at = _fetchedAt[key];
    if (api != null && (at == null || DateTime.now().difference(at) > _fresh) && !_loading.containsKey(key)) {
      await _load(key, picture).timeout(const Duration(seconds: 5), onTimeout: () {});
    }
    final bytes = picture.value;
    if (bytes == null) return null;
    final gif = bytes.length > 3 && bytes[0] == 0x47 && bytes[1] == 0x49 && bytes[2] == 0x46;
    try {
      return gif ? await stillOf(bytes) : bytes;
    } catch (_) {
      return null;
    }
  }

  /// Shows a new picture (or none) at once, after you changed your own.
  void put(String username, Uint8List? bytes) {
    final key = username.toLowerCase();
    _loading.remove(key);
    _versions.remove(key);
    _used(key).value = bytes;
    _trim(key);
    _fetchedAt[key] = DateTime.now();
  }

  /// Keep live notifiers intact when the OS asks for memory.
  void forgetUnused() {
    _pictures.removeWhere((key, picture) {
      if (picture.shown) return false;
      picture.value = null;
      _forget(key);
      return true;
    });
  }

  /// Forgets every picture, when signing out or changing server.
  void clear() {
    _loading.clear();
    for (final picture in _pictures.values) {
      picture.value = null;
    }
    _pictures.removeWhere((_, picture) => !picture.shown); // (each already emptied, so [_bytes] is 0)
    _fetchedAt.clear();
    _versions.clear();
  }
}

/// The people whose pictures are asked about in one request, and the answer. More can join for a moment.
class _Check {
  _Check(this.api, Duration open, void Function() closed) {
    final server = api.baseUrl, session = api.token;
    Timer(open, () {
      closed();
      answer.complete(server == api.baseUrl && session == api.token ? api.avatarVersions(known) : null);
    });
  }
  final Api api;
  final known = <String, String?>{};
  final answer = Completer<Map<String, String?>?>();
}

/// A picture, and whether anything on screen is showing it.
class _Picture extends ValueNotifier<Uint8List?> {
  _Picture() : super(null);
  bool get shown => hasListeners;

  @override
  set value(Uint8List? bytes) {
    Avatars.instance._bytes += (bytes?.length ?? 0) - (value?.length ?? 0);
    super.value = bytes;
  }
}

/// The first frame of a moving picture (a GIF), as a PNG: what's shown while it isn't playing. Made once per picture.
final _stills = Expando<Uint8List>();
final _stilling = Expando<Future<Uint8List>>();

Uint8List? stillReady(Uint8List gif) => _stills[gif];

Future<Uint8List> stillOf(Uint8List gif) {
  final ready = stillReady(gif);
  if (ready != null) return SynchronousFuture(ready);
  return _stilling[gif] ??= _firstFrame(gif).whenComplete(() => _stilling[gif] = null);
}

Future<Uint8List> _firstFrame(Uint8List gif) async {
  // Only the still preview is kept at this size. Playback uses the original GIF.
  final bounded = Desktop.available ||
      defaultTargetPlatform == TargetPlatform.iOS ||
      defaultTargetPlatform == TargetPlatform.android;
  final codec = await ui.instantiateImageCodecWithSize(
    await ui.ImmutableBuffer.fromUint8List(gif),
    getTargetSize: (w, h) {
      if (!bounded || max(w, h) <= 512) return ui.TargetImageSize(width: w, height: h);
      return w >= h ? const ui.TargetImageSize(width: 512) : const ui.TargetImageSize(height: 512);
    },
  );

  final image = await takeFirstFrame(codec);
  try {
    // A multi-frame GIF can ignore the requested decode size. Limit the
    // cached still even then, without touching any animation frames.
    final largest = max(image.width, image.height);
    final ByteData? png;
    if (bounded && largest > 512) {
      final w = max(1, (image.width * 512 / largest).round());
      final h = max(1, (image.height * 512 / largest).round());
      final recorder = ui.PictureRecorder();
      ui.Canvas(recorder).drawImageRect(
        image,
        Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
        Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
        ui.Paint()..filterQuality = ui.FilterQuality.medium,
      );
      png = await drawingBytes(recorder, w, h);
    } else {
      png = await image.toByteData(format: ui.ImageByteFormat.png);
    }
    if (png == null) return gif;
    return _stills[gif] = Uint8List.sublistView(png);
  } finally {
    image.dispose();
  }
}

/// GIFs up to this size are uploaded as they are, so they stay animated.
const maxGifBytes = 5 * 1024 * 1024;

bool isGif(Uint8List bytes) =>
    bytes.length > 6 &&
    bytes[0] == 0x47 && bytes[1] == 0x49 && bytes[2] == 0x46 && // GIF
    bytes[3] == 0x38 && (bytes[4] == 0x37 || bytes[4] == 0x39) && bytes[5] == 0x61; // 87a or 89a

/// Gets a chosen picture ready to upload: (bytes, type). A GIF stays a GIF, so it keeps moving: cropped to [area]
/// (every frame), or as it is without one; anything else becomes a small square PNG of [area] (see [squarePicture]).
Future<(Uint8List, String)> preparePicture(Uint8List bytes, {Rect? area}) async {
  if (isGif(bytes)) {
    var gif = bytes;
    if (area != null) {
      try {
        gif = await cropMoving(bytes, area, width: 256, height: 256);
      } catch (_) {} // one the cropping can't read goes up as it is
    }
    if (gif.length > maxGifBytes) throw ApiException(413, 'That GIF is too big. Profile pictures can be up to 5 MB.');
    return (gif, 'image/gif');
  }
  try {
    return (await squarePicture(bytes, area: area), 'image/png');
  } catch (_) {
    throw ApiException(0, 'That file isn’t a picture the app can read. Try a JPEG, PNG or GIF.');
  }
}

/// Makes a picture a [size] pixels square PNG. [area]: the square to keep, as fractions of the picture's width and
/// height (as the framing dialog gives it); without, the middle.
Future<Uint8List> squarePicture(Uint8List bytes, {int size = 256, Rect? area}) async {
  final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
  // Decoded at about twice the final size of the part kept, so big phone photos don't use lots of memory.
  final codec = await ui.instantiateImageCodecWithSize(
    buffer,
    getTargetSize: (width, height) {
      final kept = area == null ? min(width, height) : area.width * width;
      final scale = size * 2 / kept;
      if (scale >= 1) return ui.TargetImageSize(width: width, height: height);
      return ui.TargetImageSize(width: max(1, (width * scale).round()), height: max(1, (height * scale).round()));
    },
  );
  final image = await takeFirstFrame(codec);
  try {
    final side = min(image.width, image.height).toDouble();
    final from = area == null
        ? Rect.fromLTWH((image.width - side) / 2, (image.height - side) / 2, side, side)
        : Rect.fromLTWH(
            area.left * image.width,
            area.top * image.height,
            area.width * image.width,
            area.height * image.height,
          );
    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder).drawImageRect(
      image,
      from,
      Rect.fromLTWH(0, 0, size.toDouble(), size.toDouble()),
      ui.Paint()..filterQuality = ui.FilterQuality.high,
    );
    final png = await drawingBytes(recorder, size, size);
    if (png == null) throw ApiException(0, 'That picture couldn’t be read.');
    return png.buffer.asUint8List();
  } finally {
    image.dispose();
  }
}

/// Gets a picture ready to frame as an emoji: the see-through edges around what's drawn are cut off (they make an
/// emoji look small), and it's made square with see-through sides, so all of it shows at first. A PNG.
Future<Uint8List> emojiPicture(Uint8List bytes) async {
  final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
  // Decoded at most 512 across: an emoji is shown small.
  final codec = await ui.instantiateImageCodecWithSize(
    buffer,
    getTargetSize: (width, height) {
      final scale = 512 / max(width, height);
      if (scale >= 1) return ui.TargetImageSize(width: width, height: height);
      return ui.TargetImageSize(width: max(1, (width * scale).round()), height: max(1, (height * scale).round()));
    },
  );
  final image = await takeFirstFrame(codec);
  try {
    final pixels = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    if (pixels == null) throw ApiException(0, 'That picture couldn’t be read.');
    final (w, h) = (image.width, image.height);
    final drawn = _emojiBounds(pixels, w, h);
    final side = max(drawn.width, drawn.height);
    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder).drawImageRect(
      image,
      drawn,
      Rect.fromLTWH((side - drawn.width) / 2, (side - drawn.height) / 2, drawn.width, drawn.height),
      ui.Paint()..filterQuality = ui.FilterQuality.high,
    );
    final png = await drawingBytes(recorder, side.round(), side.round());
    if (png == null) throw ApiException(0, 'That picture couldn’t be read.');
    return png.buffer.asUint8List();
  } finally {
    image.dispose();
  }
}

Rect _emojiBounds(ByteData pixels, int w, int h) {
  if (coreAvailable) {
    final input = Uint8List(pixels.lengthInBytes + 4);
    ByteData.sublistView(input).setUint32(0, w, Endian.little);
    input.setRange(4, input.length, Uint8List.sublistView(pixels));
    final box = CoreOp.bounds.bytes(input);
    if (box != null) {
      return Rect.fromLTRB(box[0].toDouble(), box[1].toDouble(), box[2].toDouble(), box[3].toDouble());
    }
  }
  var (left, top, right, bottom) = (w, h, -1, -1);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      if (pixels.getUint8((y * w + x) * 4 + 3) > 8) {
        if (x < left) left = x;
        if (x > right) right = x;
        if (y < top) top = y;
        if (y > bottom) bottom = y;
      }
    }
  }
  // All see-through: keep it as it is.
  return right < 0
      ? Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble())
      : Rect.fromLTRB(left.toDouble(), top.toDouble(), right + 1.0, bottom + 1.0);
}
