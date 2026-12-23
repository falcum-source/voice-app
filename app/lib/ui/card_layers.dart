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

  static void hold() {
    _cards++;
    _Paintings.stay();
  }

  /// The last card went away: nothing needs them any more.
  static void release() {
    if (--_cards > 0) return;
    clear();
    _Paintings.leave();
  }

  static void clear() {
    for (final layer in _made.values) {
      layer.dispose();
    }
    _made.clear();
    _asked.clear();
    _bytes = 0;
  }

  static double get pixelRatio =>
      WidgetsBinding.instance.platformDispatcher.views.firstOrNull?.devicePixelRatio ?? 1;

  static bool _direct = false;

  /// Runs [paint] without any kept pictures. For a still sample in a list, which is drawn once each time its row comes
  /// into sight: it would look a little different the second time, and its picture could stay with no card open.
  static void directly(void Function() paint) {
    _direct = true;
    try {
      paint();
    } finally {
      _direct = false;
    }
  }

  /// The picture for [key], [width] by [height] pixels, made by [paint] the second time it's asked for: a still
  /// preview, or a card whose size is changing, never needs one. Null while there's none; draw it directly then.
  static Image? of(Object key, int width, int height, void Function(Canvas canvas) paint) =>
      layer(key, width, height, paint)?.image;

  /// [of], with what's kept along with the picture.
  static _LayerImage? layer(Object key, int width, int height, void Function(Canvas canvas) paint) {
    if (_direct) return null;
    final made = _made.remove(key);
    if (made != null) {
      made.used = _clock.elapsed;
      _made[key] = made;
      return made;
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
      oldest.value.dispose();
    }
    _asked.remove(key);
    final recorder = PictureRecorder();
    paint(Canvas(recorder));
    final picture = recorder.endRecording();
    final image = picture.toImageSync(width, height);
    picture.dispose();
    _bytes += size;
    return _made[key] = _LayerImage(image, size, _clock.elapsed);
  }
}

class _LayerImage {
  _LayerImage(this.image, this.bytes, this.used);
  final Image image;
  final int bytes;
  Duration used;

  /// The picture as a paint, for drawing it on a mesh. It holds on to the picture's memory, so it goes with it.
  ImageShader get shader => _shader ??= ImageShader(
    image, TileMode.clamp, TileMode.clamp, Matrix4.identity().storage,
    filterQuality: FilterQuality.low,
  );
  ImageShader? _shader;

  /// The meshes this picture of a glow is drawn on, by the size of the card's edge. Null the first time a size is
  /// asked for: a card whose size is changing never needs one.
  final meshes = <Rect, _GlowMesh?>{};

  void dispose() {
    _shader?.dispose();
    image.dispose();
  }
}

/// Frees the kept card artwork (the phone is short of memory). A card on screen makes its own again; the paintings
/// it's drawn with only go once there's none.
void trimCardLayers() {
  _Layers.clear();
  if (_Layers._cards == 0) _Paintings.clear();
}

/// How much the kept card artwork takes now, in bytes.
@visibleForTesting
int get cardLayerBytes => _Layers._bytes;
