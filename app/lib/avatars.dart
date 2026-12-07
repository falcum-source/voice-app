// Profile pictures: fetched from the server by username, kept for a few minutes and shared by every Avatar on screen,
// and made small and square on this device before they're uploaded.
import 'dart:async';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

import 'api.dart';

class Avatars {
  Avatars._();
  static final instance = Avatars._();

  /// Set by the app's state; pictures aren't fetched without it.
  Api? api;

  static const _fresh = Duration(minutes: 5);
  final _pictures = <String, ValueNotifier<Uint8List?>>{};
  final _fetchedAt = <String, DateTime>{};
  final _loading = <String>{};

  /// Someone's picture (null while loading or when they have none). Fetched the first time it's asked for, and
  /// again once it's a few minutes old, so other people's changes show up.
  ValueListenable<Uint8List?> of(String username) {
    final key = username.toLowerCase();
    final picture = _pictures.putIfAbsent(key, () => ValueNotifier(null));
    final at = _fetchedAt[key];
    if (api != null && !_loading.contains(key) && (at == null || DateTime.now().difference(at) > _fresh)) {
      unawaited(_load(key, picture));
    }
    return picture;
  }

  Future<void> _load(String key, ValueNotifier<Uint8List?> picture) async {
    _loading.add(key);
    final asked = api;
    try {
      final bytes = await asked!.avatar(key);
      if (api == asked) picture.value = bytes;
    } catch (_) {
      // Offline or a server error: keep what's shown and try again later.
    } finally {
      _loading.remove(key);
      _fetchedAt[key] = DateTime.now();
    }
  }

  /// Shows a new picture (or none) at once, after you changed your own.
  void put(String username, Uint8List? bytes) {
    final key = username.toLowerCase();
    _pictures.putIfAbsent(key, () => ValueNotifier(null)).value = bytes;
    _fetchedAt[key] = DateTime.now();
  }

  /// Forgets every picture, when signing out or changing server.
  void clear() {
    for (final picture in _pictures.values) {
      picture.value = null;
    }
    _fetchedAt.clear();
  }
}

/// Crops a picture to a square from its middle and makes it [size] pixels across, as a PNG.
Future<Uint8List> squarePicture(Uint8List bytes, {int size = 256}) async {
  final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
  // Decoded at about twice the final size, so big phone photos don't use lots of memory.
  final codec = await ui.instantiateImageCodecWithSize(
    buffer,
    getTargetSize: (width, height) {
      final scale = size * 2 / min(width, height);
      if (scale >= 1) return ui.TargetImageSize(width: width, height: height);
      return ui.TargetImageSize(width: max(1, (width * scale).round()), height: max(1, (height * scale).round()));
    },
  );
  final image = (await codec.getNextFrame()).image;
  codec.dispose();
  final side = min(image.width, image.height).toDouble();
  final from = Rect.fromLTWH((image.width - side) / 2, (image.height - side) / 2, side, side);
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder).drawImageRect(
    image,
    from,
    Rect.fromLTWH(0, 0, size.toDouble(), size.toDouble()),
    ui.Paint()..filterQuality = ui.FilterQuality.high,
  );
  final square = await recorder.endRecording().toImage(size, size);
  image.dispose();
  final png = await square.toByteData(format: ui.ImageByteFormat.png);
  square.dispose();
  if (png == null) throw ApiException(0, 'That picture couldn’t be read.');
  return png.buffer.asUint8List();
}
