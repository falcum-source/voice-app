part of 'card_styles.dart';

/// The parts of a card's artwork that don't change from frame to frame, kept as pictures the graphics card can draw
/// at once. Working out hundreds of shapes and blurs again for every frame is what made the COM cards stutter.
class _Layers {
  _Layers._();

  /// The most they may take together. Past it, what isn't on screen goes first; if everything is, the rest is drawn
  /// the slow way.
  static const _limit = 48 << 20;
  static const _idle = Duration(seconds: 2);
  // The least recently used first.
  static final _made = <Object, _LayerImage>{};
  static final _asked = <Object>{};
  static final _clock = Stopwatch()..start();
  static int _bytes = 0;
  static int _cards = 0;

  static void hold() => _cards++;

  /// The last card went away: nothing needs them any more.
  static void release() {
    if (--_cards > 0) return;
    clear();
    _Paintings.clear();
  }

  static void clear() {
    for (final layer in _made.values) {
      layer.image.dispose();
    }
    _made.clear();
    _asked.clear();
    _bytes = 0;
  }

  static double get pixelRatio =>
      WidgetsBinding.instance.platformDispatcher.views.firstOrNull?.devicePixelRatio ?? 1;

  /// The picture for [key], [width] by [height] pixels, made by [paint] the second time it's asked for: a still
  /// preview, or a card whose size is changing, never needs one. Null while there's none; draw it directly then.
  static Image? of(Object key, int width, int height, void Function(Canvas canvas) paint) {
    final made = _made.remove(key);
    if (made != null) {
      made.used = _clock.elapsed;
      _made[key] = made;
      return made.image;
    }
    if (width < 1 || height < 1 || width > 4096 || height > 4096) return null;
    if (_asked.add(key)) {
      if (_asked.length > 256) _asked.remove(_asked.first);
      return null;
    }
    final size = width * height * 4;
    while (_bytes + size > _limit) {
      final oldest = _made.entries.firstOrNull;
      if (oldest == null || _clock.elapsed - oldest.value.used < _idle) return null;
      _made.remove(oldest.key);
      _bytes -= oldest.value.bytes;
      oldest.value.image.dispose();
    }
    _asked.remove(key);
    final recorder = PictureRecorder();
    paint(Canvas(recorder));
    final picture = recorder.endRecording();
    final image = picture.toImageSync(width, height);
    picture.dispose();
    _made[key] = _LayerImage(image, size, _clock.elapsed);
    _bytes += size;
    return image;
  }
}

class _LayerImage {
  _LayerImage(this.image, this.bytes, this.used);
  final Image image;
  final int bytes;
  Duration used;
}

/// Frees the kept card artwork (the phone is short of memory). A card on screen makes its own again.
void trimCardLayers() => _Layers.clear();

/// How much the kept card artwork takes now, in bytes.
@visibleForTesting
int get cardLayerBytes => _Layers._bytes;
