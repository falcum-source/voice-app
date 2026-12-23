// Banner pictures across the top of profile cards (and servers' channel lists and invites): fetched by user (or
// server) and version (so a new one is never mixed up with
// the old) and as wide as they're shown, kept for the most recently seen people, and made wide (3:1) on this device before
// they're uploaded (GIFs go as they are, to stay animated).
import 'dart:async';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

import 'api.dart';
import 'avatars.dart';
import 'image_resources.dart';
import 'core/core.dart';
import 'moving_picture.dart';
import 'picture_cache.dart';

class Banners {
  Banners._();
  static final instance = Banners._();

  /// How many banners are kept in memory (most are a few hundred KB, a moving one up to 10 MB), and how many bytes
  /// in all.
  static const _keep = 24;
  static const _keepBytes = 20 << 20;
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
    _pictures.clear();
    _bytes = 0;
  }

  static String _key(String userId, String version) => '$userId@$version';

  /// How wide each copy of a banner that's here is ([bannerPixels]); the banners themselves have none.
  static final _copies = Expando<int>();

  /// How wide the last profile card showed its banner: the next one's starts loading before that card is there.
  int? cardWidth;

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

  Uint8List? _ready(String key) {
    _current;
    final bytes = _pictures.remove(key);
    if (bytes != null) _pictures[key] = bytes;
    return bytes;
  }

  /// The banner of someone (or of a [server]), [version] from their ProfileLook (its Group or InviteInfo), for a place
  /// [width] pixels across (see [bannerPixels]): a copy that wide, or the banner itself when that's here already, moves, or
  /// isn't much bigger. Null when there's none or it couldn't be loaded.
  Future<Uint8List?> of(String id, String version, int width, {bool server = false}) {
    final whole = _key(server ? 'server:$id' : id, version), copy = '$whole@$width';
    final have = _ready(whole) ?? _ready(copy);
    if (have != null) return SynchronousFuture(have);
    final api = _current;
    if (api == null) return SynchronousFuture(null);
    return _loading[copy] ??= () async {
      Uint8List keep(String key, Uint8List bytes) {
        if (key == copy) _copies[bytes] = width;
        if (identical(api, _api)) _put(key, bytes);
        return bytes;
      }

      try {
        // Another width of it is on its way. That may well be the banner itself (one that moves, up to 10 MB, has no
        // copies), which does for every place.
        final other = _loading.entries.where((e) => e.key.startsWith('$whole@')).firstOrNull;
        final came = await other?.value;
        if (came != null && _copies[came] == null) return came;
        // A banner never changes under the same version, so one kept on this device from before is used as it is.
        for (final key in [copy, whole]) {
          final kept = await cachedPicture(api.baseUrl, 'banner:$key');
          if (kept != null) return keep(key, kept.$1);
        }
        final (bytes, sized) = width > 1600
            ? (await (server ? api.groupBanner : api.banner)(id, version), false)
            : await (server ? api.groupBannerPreview : api.bannerPreview)(id, version, width);
        if (bytes == null) return null;
        unawaited(cachePicture(api.baseUrl, 'banner:${sized ? copy : whole}', bytes));
        return keep(sized ? copy : whole, bytes);
      } catch (_) {
        return null; // offline or a server error: the card shows its colour instead
      } finally {
        if (identical(api, _api)) _loading.remove(copy);
      }
    }();
  }

  /// What's here of it to show at once: what [of] gives, else a copy of another width until that's loaded.
  Uint8List? _here(String id, String version, int width, {required bool server}) {
    final whole = _key(server ? 'server:$id' : id, version);
    return _ready(whole) ??
        _ready('$whole@$width') ??
        _ready(_pictures.keys.lastWhere((key) => key.startsWith('$whole@'), orElse: () => ''));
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
    _bytes -= _pictures.remove(key)?.length ?? 0;
    if (_constrained && bytes.length > _budget) return;
    _bytes += bytes.length;
    _pictures[key] = bytes;
    _trim(key);
  }

  int get _budget => _constrained ? 4 << 20 : _keepBytes;

  void _trim([String? newest]) {
    final remove = evictionKeys(_pictures, _bytes, _keep, _budget, (id, data) => id == newest ? -1 : data.length);
    for (final oldest in remove) {
      _bytes -= _pictures.remove(oldest)!.length;
    }
  }
}

/// The banner that one place shows: loaded as wide as it is there, and again when it gets wider (a window or side bar made
/// bigger), with what it had shown until then. [changed] is called when another one is here.
class ShownBanner {
  ShownBanner(this._changed, {this.server = false});
  final VoidCallback _changed;

  /// A server's banner. The one before stays until a new one is here, so it doesn't flicker.
  final bool server;

  Uint8List? _bytes;
  (String, String)? _which;
  int _asked = 0, _got = 0; // how wide
  DateTime? _failed; // when it last couldn't be loaded
  Timer? _growing;

  /// The banner [version] of [id] for a place [width] pixels across; null until it's here.
  Uint8List? at(String id, String version, int width) {
    width = max(width, 192); // the narrowest there is
    final which = (id, version);
    if (which != _which) {
      _growing?.cancel();
      _which = which;
      _asked = width;
      _got = 0;
      _failed = null;
      final here = Banners.instance._here(id, version, width, server: server);
      if (here != null || !server) _bytes = here;
      if (here == null || (Banners._copies[here] ?? width) != width) _load(which, width);
    } else if (width > _asked &&
        (_bytes == null || Banners._copies[_bytes!] != null) &&
        (_failed == null || DateTime.now().difference(_failed!).abs() > const Duration(seconds: 10))) {
      // Only once it stays so.
      _asked = width;
      _growing?.cancel();
      _growing = Timer(const Duration(milliseconds: 250), () => _load(which, width));
    }
    return _bytes;
  }

  void _load((String, String) which, int width) {
    Banners.instance.of(which.$1, which.$2, width, server: server).then((bytes) {
      if (which != _which || width < _got) return;
      if (bytes == null) {
        // Tried again when it's drawn a while later.
        if (_asked == width) _asked = _got;
        _failed = DateTime.now();
        return;
      }
      _got = width;
      _failed = null;
      _bytes = bytes;
      _changed();
    });
  }

  void dispose() {
    _growing?.cancel();
    _which = null;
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
