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
import 'pictures.dart' show pictureSizeOf;

class Avatars {
  Avatars._();
  static final instance = Avatars._();

  /// Set by the app's state; pictures aren't fetched without it.
  Api? api;

  static const _fresh = Duration(minutes: 5);

  /// How many people's pictures are kept (and how many bytes in all), besides the ones on screen: the ones used
  /// longest ago that nothing shows are forgotten, and fetched again if they show again.
  late final _shown = _Shelf(200, 25 << 20, _forget);

  /// The moving pictures (GIFs, up to 5 MB) of people whose [_shown] one is only its first frame: just the ones that
  /// play, and a few that did a moment ago.
  final _playing = _Shelf(8, 12 << 20);
  final _fetchedAt = <String, DateTime>{};
  final _loading = <String, Object>{};
  final _versions = <String, String?>{}; // null for someone without a picture
  _Check? _check;
  DateTime _checkedAt = DateTime(0);

  /// Someone's picture (null while loading or when they have none). Fetched the first time it's asked for, and
  /// again once it's a few minutes old, so other people's changes show up. Of a moving one it's the first frame (see
  /// [moves] and [playing]), or the GIF itself from a server that has no still ones.
  ValueListenable<Uint8List?> of(String username) {
    final key = username.toLowerCase();
    final picture = _shown.used(key);
    final at = _fetchedAt[key];
    if (api != null && !_loading.containsKey(key) && (at == null || DateTime.now().difference(at) > _fresh)) {
      unawaited(_load(key, picture));
    }
    return picture;
  }

  /// Whether what [of] gives for someone is the first frame of a moving picture.
  bool moves(String username) => _shown.pictures[username.toLowerCase()]?.moves ?? false;

  /// The moving picture of someone who [moves], to play: null until it's here (fetched once, then kept on this device
  /// until they change it).
  ValueListenable<Uint8List?> playing(String username) {
    final key = username.toLowerCase();
    final picture = _playing.used(key);
    final tried = picture.triedAt;
    if (api != null && picture.value == null && picture.loading == null && moves(key) &&
        (tried == null || DateTime.now().difference(tried).abs() > const Duration(seconds: 10))) {
      unawaited(_loadPlaying(key, picture));
    }
    return picture;
  }

  /// The one [playing] gave, if it's still here, without fetching it.
  Uint8List? played(String username) => _playing.pictures[username.toLowerCase()]?.value;

  void _forget(String key) {
    _loading.remove(key);
    _fetchedAt.remove(key);
    _versions.remove(key);
  }

  static String _keptKey(String key) => 'avatar:$key';
  static String _stillKey(String key) => 'avatar still:$key';

  /// [key]'s picture is now [bytes]: the first frame of a moving one, if it [moves].
  void _show(String key, _Picture picture, Uint8List? bytes, String? version, {bool moves = false}) {
    // Before the new one shows, and asks for its own to play.
    if (!moves || _playing.pictures[key]?.version != version) _playing.drop(key);
    picture.moves = moves;
    picture.value = bytes;
    _versions[key] = version;
    _shown.trim(key);
  }

  Future<void> _load(String key, _Picture picture) async {
    // A trim can remove and then recreate this entry before the old fetch finishes.
    final request = _loading[key] = Object();
    final asked = api!;
    bool current() => api == asked && identical(_loading[key], request) && identical(_shown.pictures[key], picture);
    final server = asked.baseUrl, kept = _keptKey(key), still = _stillKey(key), none = 'no avatar:$key';
    try {
      // The one kept on this device from before shows at once; the server is then asked only whether it changed.
      if (picture.value == null) {
        final frame = await cachedPicture(server, still);
        final had = frame ?? await cachedPicture(server, kept);
        if (had == null) {
          if (!_versions.containsKey(key) && await cachedPicture(server, none) != null && current()) _versions[key] = null;
        } else if (current() && picture.value == null) {
          var (bytes, version) = had;
          // A GIF kept by an app from before the first frame was kept by itself (or from a server without those): from
          // now on it's only read to play it.
          final first = frame == null && isGif(bytes) ? await _firstOf(bytes) : null;
          if (first != null) {
            bytes = first;
            unawaited(cachePicture(server, still, bytes, version: version));
          }
          if (current() && picture.value == null) _show(key, picture, bytes, version, moves: frame != null || first != null);
        }
      }
      if (!current()) return;
      // Someone new is asked for at once. For the others it's only whether they changed, asked for all of them together.
      final version = _versions[key];
      final known = _versions.containsKey(key) && (version == null) == (picture.value == null);
      final changed = known ? await _changed(asked, key, version) : null;
      if (!current() || (changed != null && !changed.containsKey(key))) return;
      final answer = changed != null && changed[key] == null
          ? (null, null, false)
          : await asked.avatarStill(key, version: picture.value == null ? null : version);
      // (Not if it was forgotten meanwhile: it would count towards the kept bytes.)
      if (answer != null && current()) {
        final (bytes, newest, moves) = answer;
        _show(key, picture, bytes, newest, moves: moves);
        if (bytes == null) {
          unawaited(uncachePicture(server, kept));
          unawaited(uncachePicture(server, still));
          unawaited(cachePicture(server, none, Uint8List(1)));
        } else {
          if (known && version == null) unawaited(uncachePicture(server, none));
          unawaited(cachePicture(server, moves ? still : kept, bytes, version: newest));
          unawaited(uncachePicture(server, moves ? kept : still)); // of the picture before
        }
      }
    } catch (_) {
      // Offline or a server error: keep what's shown and try again later.
    } finally {
      if (current()) _fetchedAt[key] = DateTime.now();
      if (identical(_loading[key], request)) _loading.remove(key);
    }
  }

  static Future<Uint8List?> _firstOf(Uint8List gif) async {
    try {
      final first = await stillOf(gif);
      return identical(first, gif) ? null : first;
    } catch (_) {
      return null;
    }
  }

  Future<void> _loadPlaying(String key, _Picture picture) async {
    final asked = api!, version = _versions[key], server = asked.baseUrl;
    final request = picture.loading = Object();
    picture.version = version;
    bool current() => api == asked && identical(picture.loading, request) && identical(_playing.pictures[key], picture);
    try {
      var bytes = switch (await cachedPicture(server, _keptKey(key))) {
        (final had, final its) when its == version && isGif(had) => had,
        _ => null,
      };
      if (!current()) return;
      if (bytes == null) {
        final answer = await asked.avatar(key);
        if (!current() || answer == null) return;
        if (answer.$2 != version) {
          // Changed since: the still one first.
          if (!_loading.containsKey(key)) unawaited(_load(key, _shown.used(key)));
          return;
        }
        bytes = answer.$1;
        if (bytes != null) unawaited(cachePicture(server, _keptKey(key), bytes, version: version));
      }
      picture.value = bytes;
      _playing.trim(key);
    } catch (_) {
      // The still one stays; tried again when it next plays.
      picture.triedAt = DateTime.now();
    } finally {
      if (identical(picture.loading, request)) picture.loading = null;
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
    final picture = _shown.used(key);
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
    _show(key, _shown.used(key), bytes, null);
    _versions.remove(key);
    _fetchedAt[key] = DateTime.now();
  }

  /// Your username changed: your picture goes with it, also one that moves.
  void renamed(String before, String after) {
    final (from, to) = (before.toLowerCase(), after.toLowerCase());
    final had = _shown.used(from), moving = _playing.pictures[from]?.value, version = _versions[from];
    put(after, had.value);
    if (!had.moves) return;
    _show(to, _shown.used(to), had.value, version, moves: true);
    if (moving != null) _playing.used(to)..version = version..value = moving;
  }

  /// Keep live notifiers intact when the OS asks for memory.
  void forgetUnused() {
    _shown.forgetUnused();
    _playing.forgetUnused();
  }

  /// Forgets every picture, when signing out or changing server.
  void clear() {
    _loading.clear();
    _shown.clear();
    _playing.clear();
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
  _Picture(this._shelf) : super(null);
  final _Shelf _shelf;
  bool moves = false; // the first frame of a moving one

  // Of one to play: whose version it is (or will be), its fetch, and when that last failed.
  String? version;
  Object? loading;
  DateTime? triedAt;
  bool get shown => hasListeners;

  @override
  set value(Uint8List? bytes) {
    _shelf.bytes += (bytes?.length ?? 0) - (value?.length ?? 0);
    super.value = bytes;
  }
}

/// Pictures by name, in the order they were last asked for: past [most] of them, or [mostBytes] in all, the ones used
/// longest ago that nothing shows are let go.
class _Shelf {
  _Shelf(this.most, this.mostBytes, [this.gone]);
  final int most, mostBytes;
  final void Function(String key)? gone;
  final pictures = <String, _Picture>{};
  int bytes = 0;

  /// [key]'s picture, now the last used.
  _Picture used(String key) {
    final picture = pictures.remove(key) ?? _Picture(this);
    pictures[key] = picture;
    trim(key);
    return picture;
  }

  void trim(String key) {
    final remove = evictionKeys(pictures, bytes, most, mostBytes,
        (id, p) => id == key || p.shown ? -1 : (p.value?.length ?? 0));
    for (final old in remove) {
      _remove(old);
    }
  }

  void _remove(String key) {
    pictures.remove(key)?.value = null; // counted out of [bytes]
    gone?.call(key);
  }

  /// [key]'s is another one now. Whatever shows it keeps listening.
  void drop(String key) {
    final picture = pictures[key];
    if (picture == null) return;
    if (!picture.shown) return _remove(key);
    picture
      ..loading = null
      ..triedAt = null
      ..value = null;
  }

  void forgetUnused() {
    for (final key in [for (final MapEntry(:key, :value) in pictures.entries) if (!value.shown) key]) {
      _remove(key);
    }
  }

  void clear() {
    for (final picture in pictures.values) {
      picture
        ..moves = false
        ..loading = null
        ..value = null;
    }
    pictures.removeWhere((_, picture) => !picture.shown); // (each already emptied, so [bytes] is 0)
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

/// The most bytes [squareGif] takes apart: a phone may not have the memory for the frames of a bigger one.
const _mostCropped = 20 << 20;

/// The most bytes of a GIF that [squareGif] can make fit [maxMb] MB: one with more is too big whatever is in it.
int mostForSquareGif(int maxMb) => kIsWeb ? maxMb << 20 : max(maxMb << 20, _mostCropped);

/// A picked GIF for a small square place it plays in all the time (the icon of a server, a folder or a role), up to [maxMb]
/// MB: its middle square, every frame, at most [size] across. Those places never show more of it, and every device in
/// the server would draw each whole frame. [tooBig] is said when it can't be made small enough.
Future<Uint8List> squareGif(Uint8List bytes, {required int size, required int maxMb, required String tooBig}) async {
  var gif = bytes;
  final (width, height) = pictureSizeOf(bytes) ?? (0, 0);
  final side = min(width, height), kept = min(side, size);
  // Only where it saves something. The website would stand still meanwhile.
  if (!kIsWeb && side > 0 && kept * kept <= width * height * .6 && bytes.length <= _mostCropped) {
    try {
      final middle = Rect.fromLTWH((width - side) / 2 / width, (height - side) / 2 / height, side / width, side / height);
      final cropped = await cropMoving(bytes, middle, width: size, height: size);
      if (cropped.length < bytes.length) gif = cropped;
    } catch (_) {} // one the cropping can't read goes up as it is
  }
  if (gif.length > maxMb << 20) throw tooBig;
  return gif;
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
