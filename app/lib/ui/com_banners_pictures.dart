part of 'card_styles.dart';

/// The banners that are painted pictures (assets/com_banners, made by art/com-banners), and what each needs besides
/// its picture and the light of its lamps.
const _pictured = <String, List<String>>{
  'rope-bridge': [],
  'hot-spring': [],
  'starry-camp': ['flames'],
  'aurora-lake': ['aurora-lake-light-2', 'aurora-lake-light-3'],
  'christmas-village': [],
  'santa-flight': ['reindeer', 'sleigh'],
  'christmas-hearth': ['flames'],
  'christmas-fir': [],
  'christmas-cabin': [],
};

/// Painted pictures and what moves over them: snow, lights, smoke, fire. Everything over a picture counts in the
/// picture's own units: 150 high and [_wide] wide.
extension _PictureBanners on _BannerArt {
  static const _wide = 1040.0;

  /// What the picture is about stands here, and at [mid] on the banner.
  static const _middle = 602.0;
  static const _bulbs = [0xffff3b2c, 0xffffb42a, 0xff36cf66, 0xff3f8cff, 0xffffd894];

  /// The picture [name] with the light of its lamps on it, [lamps] from 0 to 1, and [over] it what moves. That gets
  /// the first and the last unit in sight: a narrow banner shows the part around [_middle]. [more] are other lights
  /// it has, and how far each is up.
  void _painting(
    String name,
    double lamps,
    void Function(double from, double to) over, {
    List<(String, double)> more = const [],
  }) {
    // A still sample in a list is small: half the picture's size shows it as well, for a quarter of the memory.
    final small = _Layers._direct && size.height * _Layers.pixelRatio <= 250;
    final picture = _Paintings.of(name, small: small);
    final lights = [
      for (final (light, on) in [('$name-light', lamps), ...more]) (_Paintings.of(light, small: small), on),
    ];
    if (picture == null || lights.any((light) => light.$1 == null)) {
      return sky([
        Color.lerp(banner.shade, banner.accent, .08)!,
        banner.shade,
        Color.lerp(banner.shade, banner.accent, .2)!,
      ]);
    }
    // Wider than the picture: closer to it, with less of its sky.
    final near = max(1.0, end / _wide), seen = end / near;
    final from = (_middle - mid / near).clamp(0.0, max(0.0, _wide - seen)).toDouble();
    void placed(void Function() art) {
      c.save();
      c.scale(near);
      c.translate(-from, _BannerArt.high * (1 / near - 1) * .7);
      art();
      c.restore();
    }

    // Kept at the size they show at: fitting big pictures into the banner again for every frame is what costs.
    void show(int part, Image image, [Paint? paint]) => still(
      part,
      () => placed(
        () => c.drawImageRect(
          image,
          _Paintings.whole(image),
          const Rect.fromLTWH(0, 0, _wide, _BannerArt.high),
          Paint()..filterQuality = FilterQuality.medium,
        ),
      ),
      at: Rect.fromLTWH(0, 0, end, _BannerArt.high),
      paint: paint,
    );
    show(0, picture);
    for (final (i, (light, on)) in lights.indexed) {
      if (on <= 0) continue;
      final paint = Paint()
        ..blendMode = BlendMode.plus
        ..color = Color.fromRGBO(255, 255, 255, on.clamp(0, 1));
      show(1 + i, light!, paint);
    }
    placed(() => over(from, from + seen));
  }

  /// Many soft [dots] in one go: x, y, how far they reach and their colour. [plus] adds their light to what's there.
  void _softDots(_Dot shape, List<(double, double, double, int)> dots, {bool plus = false}) {
    final at = Rect.fromLTWH(shape.index * 64, 0, 64, 64);
    c.drawAtlas(
      _Paintings.dots,
      [
        for (final (x, y, r, _) in dots)
          RSTransform.fromComponents(
            rotation: 0,
            scale: r / 32,
            anchorX: 32,
            anchorY: 32,
            translateX: x,
            translateY: y,
          ),
      ],
      List.filled(dots.length, at),
      [for (final (_, _, _, color) in dots) Color(color)],
      BlendMode.modulate,
      null,
      Paint()
        ..filterQuality = FilterQuality.medium
        ..blendMode = plus ? BlendMode.plus : BlendMode.srcOver,
    );
  }

  /// Snow, a flake for every [each] units: the near ones bigger and faster, blown [wind] to the left on their way.
  void _snowfall(double from, double to, double each, {double wind = 16, double size = 1}) {
    final flakes = <(double, double, double, int)>[], room = to - from + wind + 12;
    for (int i = 0; i < 150 * (to - from) / each / 100; i++) {
      final depth = (i * .381966 + .2) % 1, t = (time * (depth > .7 ? 2 : 1) + i * .5698403) % 1;
      final x = from - 6 + room * ((i + .5) * .7548777 % 1) - wind * t + 3 * sin(phase + i * 2.1);
      flakes.add((x, 158 * t - 4, (.9 + 1.5 * depth * depth) * size, _thin(0xfff4f6ff, .45 + .5 * depth)));
    }
    _softDots(_Dot.flake, flakes);
  }

  /// Stars that come and go, down to [low], beside what the picture is about.
  void _twinkles(double from, double to, double low, int seed) => _softDots(_Dot.star, [
    for (int i = 0; i < 16; i++)
      if ((40 + 960 * ((i + seed) * .7548777 % 1), 4 + low * ((i + seed) * .5698403 % 1)) case (final x, final y)
          when x > from - 4 && x < to + 4 && (x - _middle).abs() > 82)
        (
          x,
          y,
          1.6 + 1.6 * any(i, seed),
          _thin(0xfffff6e4, .15 + .7 * pow(.5 + .5 * sin(phase * (1 + i % 3) + i * 2.4), 2)),
        ),
  ], plus: true);

  /// Smoke out of the chimney at ([x], [y]).
  void _chimney(double x, double y, int color, double s) => _softDots(_Dot.glow, [
    for (int i = 0; i < 14; i++)
      if ((time + i / 14) % 1 case final t)
        (
          x + s * (22 * t * t + 7 * t + 2.2 * sin(phase * 2 + i * 1.3) * t),
          y - s * 34 * pow(t, .8),
          s * (2.6 + 9 * t),
          _thin(color, .62 * pow(1 - t, 1.2) * min(1, t * 9)),
        ),
  ]);

  /// The lights a picture has: x, y and what's there (see [_villageLights]).
  void _lightUp(List<(double, double, int)> lights) {
    final glows = <(double, double, double, int)>[], cores = <(double, double, double, int)>[];
    final stars = <(double, double, double, int)>[];
    for (final (i, (x, y, kind)) in lights.indexed) {
      switch (kind) {
        case < 5:
          final on = .5 + .5 * sin(phase * (1 + kind % 3) + i * 2.4);
          glows.add((x, y, 4.8, _thin(_bulbs[kind], .2 + .6 * on)));
          cores.add((x, y, 1.2, _mix(_bulbs[kind], 0xffffffff, .06 + .34 * on)));
        case 6:
          final s = 1 + .16 * sin(phase * 9 + i * 2), u = x + .35 * sin(phase * 5 + i);
          glows.add((x, y - 1, 8 * s, _thin(0xffffa040, .55)));
          cores
            ..add((x, y, 1.5, 0xffffa030))
            ..add((u, y - 1.7 * s, 1.1, 0xffffd060))
            ..add((u, y - 3 * s, .6, 0xffffe8a0));
        case 9:
          final on = .5 + .5 * sin(phase * 2);
          glows.add((x, y, 13 + 3 * on, _thin(0xffffd880, .5 + .2 * on)));
          stars.add((x, y, 6.5 + 2 * on, 0xfffff2c4));
        default:
          final on = .62 + .22 * sin(phase * 5 + i * 1.7) + .14 * sin(phase * 11 + i * 2.9);
          glows.add((x, y, kind == 7 ? 12 : 9, _thin(0xffff9a30, .5 * on)));
      }
    }
    _softDots(_Dot.glow, glows, plus: true);
    _softDots(_Dot.flake, cores);
    if (stars.isNotEmpty) _softDots(_Dot.star, stars, plus: true);
  }

  /// One of the [count] pictures side by side in [strip], [at] going from 0 to 1 through them, turning into the next.
  void _frame(Image strip, int count, double at, Rect place, Paint paint) {
    final w = strip.width / count, n = at % 1 * count, i = n.floor() % count;
    final alpha = paint.color.a;
    for (final (frame, share) in [(i, 1.0), ((i + 1) % count, n - n.floorToDouble())]) {
      c.drawImageRect(
        strip,
        Rect.fromLTWH(frame * w, 0, w, strip.height.toDouble()),
        place,
        paint..color = paint.color.withValues(alpha: alpha * share),
      );
    }
    paint.color = paint.color.withValues(alpha: alpha);
  }

  /// A fire burning at ([x], [y]), [w] wide, with sparks flying off it.
  void _flames(double x, double y, double w) {
    final flames = _Paintings.of('flames'), s = w / 52;
    if (flames != null) {
      final paint = Paint()..filterQuality = FilterQuality.medium;
      _frame(flames, 24, time * 5, Rect.fromLTRB(x - 26 * s, y - 38 * s, x + 26 * s, y), paint);
    }
    _softDots(_Dot.flake, [
      for (int i = 0; i < 12; i++)
        if ((time * 3 + i * .618034) % 1 case final t)
          (
            x + s * (-15 + 30 * any(i, 3) + 4 * sin(phase * 3 + i * 2)),
            y - s * (8 + 26 * t),
            .8 * (1 - t * .5),
            _thin(0xffffc060, sin(t * pi)),
          ),
    ], plus: true);
  }
}

/// What the shared picture of dots has side by side.
enum _Dot { glow, flake, star }

/// The painted pictures: read the first time one is drawn, gone with the last card on screen.
class _Paintings {
  _Paintings._();

  static final _read = <String, Image>{};
  static final _reading = <String, Future<void>>{};

  /// Tells whoever drew without one that it's there.
  static final changes = ValueNotifier(0);

  static Rect whole(Image image) => Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble());

  /// How long they stay after the last card or banner went away, and the most they may take together then: the same
  /// profile opened again has its painting in the first frame, instead of reading it again with only its colours to
  /// show until then.
  static const _after = Duration(minutes: 1);
  static const _mostAfter = 10 << 20;
  static Timer? _leaving;

  /// The picture [name], or null until it's read.
  static Image? of(String picture, {bool small = false}) {
    final name = small ? '$picture$_small' : picture;
    // The one shown last at the end.
    final image = _read.remove(name);
    if (image == null) {
      unawaited(read(name));
      return null;
    }
    return _read[name] = image;
  }

  /// After the name of one read at half its size.
  static const _small = '@half';

  static Future<void> read(String name) => _reading[name] ??= () async {
    try {
      final file = name.replaceFirst(_small, '');
      final codec = await instantiateImageCodecFromBuffer(
        await rootBundle.loadBuffer('assets/com_banners/$file.webp'),
        // The paintings are 450 high, their lights 225.
        targetHeight: file == name ? null : file.contains('-light') ? 112 : 225,
        allowUpscaling: false,
      );
      final frame = await codec.getNextFrame();
      codec.dispose();
      // Not wanted any more, or read again since.
      if (!_reading.containsKey(name) || _read.containsKey(name)) {
        frame.image.dispose();
        return;
      }
      _read[name] = frame.image;
      changes.value++;
    } catch (error) {
      // Its colours stay; it isn't read over and over.
      debugPrint('Banner picture $name: $error');
    }
  }();

  /// How many cards, banners and samples on screen may be drawn with them.
  static int _users = 0;

  static void hold() {
    _users++;
    stay();
  }

  static void release() {
    if (--_users == 0) leave();
  }

  /// Something is drawn with them again.
  static void stay() {
    _leaving?.cancel();
    _leaving = null;
  }

  /// Nothing is drawn with them any more.
  static void leave() {
    while (comPaintingBytes > _mostAfter) {
      _read.remove(_read.keys.first)!.dispose();
    }
    // What's still being read isn't wanted any more.
    _reading.removeWhere((name, _) => !_read.containsKey(name));
    stay();
    if (_read.isNotEmpty) _leaving = Timer(_after, clear);
  }

  static void clear() {
    stay();
    for (final image in _read.values) {
      image.dispose();
    }
    _read.clear();
    _reading.clear();
  }

  /// Small and always the same, so it stays.
  static final Image dots = () {
    final recorder = PictureRecorder(), canvas = Canvas(recorder);
    void soft(int i, List<double> stops, List<double> alphas) => canvas.drawRect(
      Rect.fromLTWH(i * 64, 0, 64, 64),
      Paint()
        ..shader = RadialGradient(
          stops: stops,
          colors: [for (final alpha in alphas) Color.fromRGBO(255, 255, 255, alpha)],
        ).createShader(Rect.fromLTWH(i * 64 + 1, 1, 62, 62)),
    );
    soft(0, const [0, .25, .55, 1], const [1, .55, .16, 0]);
    soft(1, const [0, .55, 1], const [1, .92, 0]);
    soft(2, const [0, .12, .4], const [1, .5, 0]);
    final star = Path()..moveTo(160, 1);
    for (final (x, y) in const [(191.0, 32.0), (160.0, 63.0), (129.0, 32.0), (160.0, 1.0)]) {
      star.quadraticBezierTo(160, 32, x, y);
    }
    canvas.drawPath(star, Paint()..color = const Color(0xd9ffffff));
    final picture = recorder.endRecording();
    final image = picture.toImageSync(192, 64);
    picture.dispose();
    return image;
  }();
}

/// How much the painted pictures take now, in bytes.
int get comPaintingBytes => _Paintings._read.values.fold(0, (sum, image) => sum + image.width * image.height * 4);

/// The banners that are painted pictures.
@visibleForTesting
List<ComBanner> get paintedComBanners => [
  for (final banner in moreComBanners)
    if (_pictured.containsKey(banner.id)) banner,
];

/// Reads the pictures [banner] is painted with, or those of its small [sample].
@visibleForTesting
Future<void> readComPaintings(ComBanner banner, {bool sample = false}) async {
  final more = _pictured[banner.id];
  if (more == null) return;
  await Future.wait([
    for (final name in [banner.id, '${banner.id}-light', ...more])
      _Paintings.read(sample && name.startsWith(banner.id) ? '$name${_Paintings._small}' : name),
  ]);
}
