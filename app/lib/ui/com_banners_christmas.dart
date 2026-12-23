part of 'card_styles.dart';

/// Christmas, collected by opening COM on the days around it (server/com-christmas.mjs). Each is a painted picture
/// (assets/com_banners, made by art/com-banners) with what moves drawn over it: snow, lights, smoke, the fire, the
/// sleigh. Everything over a picture counts in the picture's own units: 150 high and [_wide] wide.
extension _ChristmasBanners on _BannerArt {
  static const _wide = 1040.0;

  /// What the picture is about stands here, and at [mid] on the banner.
  static const _middle = 602.0;
  static const _bulbs = [0xffff3b2c, 0xffffb42a, 0xff36cf66, 0xff3f8cff, 0xffffd894];

  bool drawChristmas(String id) {
    switch (id) {
      case 'christmas-village':
        _painting(id, .84 + .1 * sin(phase * 2) + .05 * sin(phase * 5), (from, to) {
          _twinkles(from, to, 26, 11);
          for (final (x, y) in const [(452.0, 55.0), (697.0, 51.0), (566.0, 61.0), (499.0, 73.0)]) {
            _chimney(x, y, 0xffb9a8d6, .7);
          }
          _lightUp(_villageLights);
          _snowfall(from, to, 9);
        });
      case 'santa-flight':
        _painting(id, .8 + .12 * sin(phase * 2) + .05 * sin(phase * 5), (from, to) {
          _twinkles(from, to, 48, 13);
          for (final (x, y) in const [(224.0, 85.0), (485.0, 84.0), (737.0, 85.0)]) {
            _chimney(x, y, 0xff9db4dc, .6);
          }
          _sleighTeam();
          _snowfall(from, to, 10, wind: 60);
        });
      case 'christmas-hearth':
        final flicker = .74 + .13 * sin(phase * 7) + .08 * sin(phase * 11 + 1) + .06 * sin(phase * 17 + 2);
        _painting(id, flicker, (from, to) {
          for (final x in const [352.0, 905.0]) {
            c.save();
            c.clipRect(Rect.fromLTRB(x - 34, 22, x + 34, 72));
            _snowfall(x - 36, x + 36, 2.6, size: .55);
            c.restore();
          }
          _hearthFire(flicker);
          _lightUp(_hearthLights);
        });
      case 'christmas-fir':
        _painting(id, .8 + .13 * sin(phase * 2) + .05 * sin(phase * 5), (from, to) {
          _lightUp(_firLights);
          _snowfall(from, to, 9);
        });
      case 'christmas-cabin':
        _painting(id, .8 + .1 * sin(phase * 3) + .07 * sin(phase * 7 + 1), (from, to) {
          _twinkles(from, to, 26, 9);
          _chimney(634, 24, 0xffa8c4d4, 1.15);
          _lightUp(_cabinLights);
          _snowfall(from, to, 8);
        });
      default:
        return false;
    }
    return true;
  }

  /// The picture [name] with the light of its lamps on it, [lamps] from 0 to 1, and [over] it what moves. That gets
  /// the first and the last unit in sight: a narrow banner shows the part around [_middle].
  void _painting(String name, double lamps, void Function(double from, double to) over) {
    final picture = _Paintings.of(name), light = _Paintings.of('$name-light');
    sky([Color.lerp(banner.shade, banner.accent, .08)!, banner.shade, Color.lerp(banner.shade, banner.accent, .2)!]);
    if (picture == null || light == null) return;
    // Wider than the picture: closer to it, with less of its sky.
    final near = max(1.0, end / _wide), seen = end / near;
    final from = (_middle - mid / near).clamp(0.0, max(0.0, _wide - seen)).toDouble();
    c.save();
    c.scale(near);
    c.translate(-from, _BannerArt.high * (1 / near - 1) * .7);
    const all = Rect.fromLTWH(0, 0, _wide, _BannerArt.high);
    final paint = Paint()..filterQuality = FilterQuality.medium;
    c.drawImageRect(picture, _Paintings.whole(picture), all, paint);
    c.drawImageRect(
      light,
      _Paintings.whole(light),
      all,
      paint
        ..blendMode = BlendMode.plus
        ..color = Color.fromRGBO(255, 255, 255, lamps.clamp(0, 1)),
    );
    over(from, from + seen);
    c.restore();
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

  static int _faded(int color, double alpha) => color & 0xffffff | (alpha.clamp(0, 1) * 255).round() << 24;

  /// Snow, a flake for every [each] units: the near ones bigger and faster, blown [wind] to the left on their way.
  void _snowfall(double from, double to, double each, {double wind = 16, double size = 1}) {
    final flakes = <(double, double, double, int)>[], room = to - from + wind + 12;
    for (int i = 0; i < 150 * (to - from) / each / 100; i++) {
      final depth = (i * .381966 + .2) % 1, t = (time * (depth > .7 ? 2 : 1) + i * .5698403) % 1;
      final x = from - 6 + room * ((i + .5) * .7548777 % 1) - wind * t + 3 * sin(phase + i * 2.1);
      flakes.add((x, 158 * t - 4, (.9 + 1.5 * depth * depth) * size, _faded(0xfff4f6ff, .45 + .5 * depth)));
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
          _faded(0xfffff6e4, .15 + .7 * pow(.5 + .5 * sin(phase * (1 + i % 3) + i * 2.4), 2)),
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
          _faded(color, .62 * pow(1 - t, 1.2) * min(1, t * 9)),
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
          glows.add((x, y, 4.8, _faded(_bulbs[kind], .2 + .6 * on)));
          cores.add((x, y, 1.2, _mix(_bulbs[kind], 0xffffffff, .06 + .34 * on)));
        case 6:
          final s = 1 + .16 * sin(phase * 9 + i * 2), u = x + .35 * sin(phase * 5 + i);
          glows.add((x, y - 1, 8 * s, _faded(0xffffa040, .55)));
          cores
            ..add((x, y, 1.5, 0xffffa030))
            ..add((u, y - 1.7 * s, 1.1, 0xffffd060))
            ..add((u, y - 3 * s, .6, 0xffffe8a0));
        case 9:
          final on = .5 + .5 * sin(phase * 2);
          glows.add((x, y, 13 + 3 * on, _faded(0xffffd880, .5 + .2 * on)));
          stars.add((x, y, 6.5 + 2 * on, 0xfffff2c4));
        default:
          final on = .62 + .22 * sin(phase * 5 + i * 1.7) + .14 * sin(phase * 11 + i * 2.9);
          glows.add((x, y, kind == 7 ? 12 : 9, _faded(0xffff9a30, .5 * on)));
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

  void _hearthFire(double flicker) {
    final flames = _Paintings.of('flames');
    const x = 602.0, y = 113.0;
    _softDots(_Dot.glow, [(x, y - 12, 34, _faded(0xffff7a20, .5 * flicker))], plus: true);
    if (flames != null) {
      final paint = Paint()..filterQuality = FilterQuality.medium;
      _frame(flames, 24, time * 5, const Rect.fromLTRB(x - 26, y - 38, x + 26, y), paint);
    }
    _softDots(_Dot.flake, [
      for (int i = 0; i < 12; i++)
        if ((time * 3 + i * .618034) % 1 case final t)
          (
            x - 15 + 30 * any(i, 3) + 4 * sin(phase * 3 + i * 2),
            y - 8 - 26 * t,
            .8 * (1 - t * .5),
            _faded(0xffffc060, sin(t * pi)),
          ),
    ], plus: true);
  }

  /// Eight reindeer and the sleigh, in front of the moon.
  void _sleighTeam() {
    final deer = _Paintings.of('reindeer'), sleigh = _Paintings.of('sleigh');
    if (deer == null || sleigh == null) return;
    final x = 610 + 7 * sin(phase), y = 60 + 3 * sin(phase * 2 + 1);
    // Everything follows the same wave through the air, the sleigh last.
    double wave(double u) => y - u * .2 + 2.6 * sin(phase * 2 - u * .035);
    final dark = Paint()
      ..filterQuality = FilterQuality.medium
      ..colorFilter = const ColorFilter.mode(Color(0xff5c6088), BlendMode.modulate);
    final near = Paint()
      ..filterQuality = FilterQuality.medium
      ..colorFilter = const ColorFilter.mode(Color(0xffb4b4cc), BlendMode.modulate);
    const step = 17.0, back = -40.0;
    // What the sleigh leaves behind it.
    final trail = <(double, double, double, int)>[];
    for (int i = 0; i < 46; i++) {
      final t = (time * 2 + i * .618034) % 1, u = back - 12 - 150 * t;
      trail.add((
        x + u,
        wave(back) + 6 + 14 * t * t + (any(i, 5) - .5) * (4 + 22 * t) + 3 * sin(phase * 2 + t * 9),
        (1 + 2.4 * any(i, 6)) * (1 - .5 * t),
        _faded(i.isEven ? 0xffffe2a0 : 0xffffffff, pow(1 - t, 1.3) * (.55 + .45 * sin(phase * 6 + i * 2.2))),
      ));
    }
    _softDots(_Dot.star, trail, plus: true);
    final reins = Path()..moveTo(x + back + 8, wave(back) - 4);
    for (double u = back + 14; u <= 48; u += 4) {
      reins.lineTo(x + u, wave(u) - 3.2);
    }
    c.drawPath(reins, pen(0xff4a1c20, .55));
    void at(double u, double v, void Function() art) {
      c.save();
      c.translate(x + u, wave(u) + v);
      c.rotate(-.2 - .09 * cos(phase * 2 - u * .035));
      art();
      c.restore();
    }

    for (final (row, paint) in [(1, dark), (0, near)]) {
      for (int i = 0; i < 4; i++) {
        at(-9.0 + i * step + row * 2.4, -row * 2.2, () {
          _frame(deer, 16, time * 9 + i * .21 + row * .34, const Rect.fromLTWH(-11, -11, 22, 19.9), paint);
        });
      }
    }
    at(back, 0, () {
      c.drawImageRect(sleigh, _Paintings.whole(sleigh), const Rect.fromLTWH(-16, -16, 30, 25.2), near);
    });
    // The one in front shows the way.
    final u = -9 + 3 * step + 9.6;
    _softDots(_Dot.glow, [(x + u, wave(u) - 4.6, 6 + sin(phase * 4), 0xd0ff2a1c)]);
    _softDots(_Dot.flake, [(x + u, wave(u) - 4.6, 1.2, 0xffff4a34)]);
  }
}

/// What the shared picture of dots has side by side.
enum _Dot { glow, flake, star }

/// The painted pictures under the Christmas banners: read the first time one is drawn, gone with the last card on
/// screen.
class _Paintings {
  _Paintings._();

  static final _read = <String, Image>{};
  static final _reading = <String, Future<void>>{};

  /// Tells whoever drew without one that it's there.
  static final changes = ValueNotifier(0);

  static Rect whole(Image image) => Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble());

  /// The picture [name], or null until it's read.
  static Image? of(String name) {
    final image = _read[name];
    if (image == null) unawaited(read(name));
    return image;
  }

  static Future<void> read(String name) => _reading[name] ??= () async {
    try {
      final codec = await instantiateImageCodecFromBuffer(await rootBundle.loadBuffer('assets/com_banners/$name.webp'));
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

  static void clear() {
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
@visibleForTesting
int get comPaintingBytes => _Paintings._read.values.fold(0, (sum, image) => sum + image.width * image.height * 4);

/// Reads the pictures [banner] is painted with.
@visibleForTesting
Future<void> readComPaintings(ComBanner banner) async {
  if (!comBannersOf(ComBannerKind.christmas).contains(banner)) return;
  await Future.wait([
    for (final name in [banner.id, '${banner.id}-light', 'flames', 'reindeer', 'sleigh']) _Paintings.read(name),
  ]);
}

// Where the lights stand in the pictures: a kind below 5 is a bulb in that colour, 6 a candle, 7 a lantern, 8 a lamp post and 9 the star
// on the tree. Written by art/com-banners/export.py.
const _villageLights = <(double, double, int)>[
  (597.8, 118.6, 0),
  (613.0, 116.0, 1),
  (597.9, 114.4, 2),
  (609.8, 112.5, 3),
  (610.8, 110.8, 4),
  (600.1, 109.3, 0),
  (601.3, 107.8, 1),
  (599.9, 106.2, 2),
  (595.1, 104.7, 3),
  (602.3, 103.4, 4),
  (597.6, 101.9, 0),
  (598.1, 100.6, 1),
  (597.1, 99.2, 2),
  (597.5, 97.9, 3),
  (607.2, 96.6, 4),
  (601.3, 95.3, 0),
  (598.9, 94.0, 1),
  (603.8, 92.8, 2),
  (603.9, 91.6, 3),
  (604.3, 90.4, 4),
  (606.2, 89.1, 0),
  (598.9, 87.9, 1),
  (601.0, 86.8, 2),
  (600.4, 85.6, 3),
  (599.0, 84.4, 4),
  (600.1, 83.3, 0),
  (601.5, 82.1, 1),
  (601.6, 81.0, 2),
  (602.7, 79.9, 3),
  (602.0, 78.8, 4),
  (602.0, 72.5, 9),
  (560.0, 112.1, 8),
  (640.0, 109.2, 8),
  (520.0, 108.3, 8),
  (672.0, 104.5, 8),
  (545.0, 105.7, 8),
  (660.0, 101.6, 8),
  (470.0, 106.3, 8),
  (726.0, 106.3, 8),
];
const _hearthLights = <(double, double, int)>[
  (526.7, 48.8, 0),
  (532.2, 51.9, 1),
  (537.7, 54.2, 2),
  (543.1, 55.2, 3),
  (548.6, 54.8, 4),
  (554.0, 53.2, 0),
  (559.5, 50.4, 1),
  (565.0, 47.1, 2),
  (570.4, 50.4, 3),
  (575.9, 53.2, 4),
  (581.3, 54.8, 0),
  (586.8, 55.2, 1),
  (592.3, 54.2, 2),
  (597.7, 51.9, 3),
  (603.2, 48.8, 4),
  (608.7, 48.8, 0),
  (614.1, 51.9, 1),
  (619.6, 54.2, 2),
  (625.0, 55.2, 3),
  (630.5, 54.8, 4),
  (636.0, 53.2, 0),
  (641.4, 50.4, 1),
  (646.9, 47.1, 2),
  (652.3, 50.4, 3),
  (657.8, 53.2, 4),
  (663.3, 54.8, 0),
  (668.7, 55.2, 1),
  (674.2, 54.2, 2),
  (679.6, 51.9, 3),
  (685.1, 48.8, 4),
  (534.3, 28.7, 6),
  (542.7, 33.4, 6),
  (552.1, 36.7, 6),
  (675.9, 30.6, 6),
  (668.4, 35.3, 6),
  (799.7, 100.7, 1),
  (749.7, 99.8, 2),
  (796.5, 95.2, 4),
  (757.6, 94.1, 0),
  (755.9, 90.6, 2),
  (734.5, 88.2, 3),
  (744.5, 85.4, 0),
  (746.0, 83.9, 1),
  (741.8, 80.7, 3),
  (789.9, 79.2, 4),
  (747.1, 76.4, 1),
  (775.2, 75.1, 2),
  (778.9, 72.3, 4),
  (789.8, 70.5, 0),
  (757.1, 68.2, 2),
  (750.6, 66.7, 3),
  (744.5, 64.0, 0),
  (759.1, 62.8, 1),
  (774.7, 60.2, 3),
  (763.4, 59.0, 4),
  (748.5, 56.3, 1),
  (744.4, 55.0, 2),
  (743.6, 52.6, 4),
  (757.7, 51.4, 0),
  (777.6, 49.0, 2),
  (781.7, 47.7, 3),
  (781.7, 45.3, 0),
  (776.4, 44.2, 1),
  (747.4, 41.8, 3),
  (759.0, 40.7, 4),
  (775.7, 38.4, 1),
  (756.2, 37.2, 2),
  (755.0, 34.9, 4),
  (762.8, 33.8, 0),
  (767.5, 31.5, 2),
  (772.2, 30.4, 3),
  (769.3, 28.2, 0),
  (751.2, 27.1, 1),
  (762.9, 24.9, 3),
  (753.2, 23.8, 4),
  (752.7, 21.7, 1),
  (760.2, 20.5, 2),
  (763.6, 18.4, 4),
  (754.3, 17.4, 0),
  (759.5, 15.2, 2),
  (758.9, 14.2, 3),
  (765.1, 12.0, 0),
  (765.7, 11.0, 1),
  (759.1, 9.0, 3),
  (407.6, 80.2, 6),
  (14.1, 9.4, 1),
  (30.1, 13.7, 2),
  (46.1, 16.2, 3),
  (62.1, 17.1, 4),
  (78.2, 16.2, 0),
  (94.2, 13.7, 1),
  (110.2, 9.4, 2),
  (126.2, 3.4, 3),
  (142.3, 9.4, 4),
  (158.3, 13.7, 0),
  (174.3, 16.2, 1),
  (190.3, 17.1, 2),
  (206.4, 16.2, 3),
  (222.4, 13.7, 4),
  (238.4, 9.4, 0),
  (254.4, 3.4, 1),
  (270.5, 9.4, 2),
  (286.5, 13.7, 3),
  (302.5, 16.2, 4),
  (318.5, 17.1, 0),
  (334.6, 16.2, 1),
  (350.6, 13.7, 2),
  (366.6, 9.4, 3),
  (382.6, 3.4, 4),
  (398.7, 9.4, 0),
  (414.7, 13.7, 1),
  (430.7, 16.2, 2),
  (446.7, 17.1, 3),
  (462.8, 16.2, 4),
  (478.8, 13.7, 0),
  (494.8, 9.4, 1),
  (510.8, 3.4, 2),
  (526.9, 9.4, 3),
  (542.9, 13.7, 4),
  (558.9, 16.2, 0),
  (574.9, 17.1, 1),
  (591.0, 16.2, 2),
  (607.0, 13.7, 3),
  (623.0, 9.4, 4),
  (639.0, 3.4, 0),
  (655.1, 9.4, 1),
  (671.1, 13.7, 2),
  (687.1, 16.2, 3),
  (703.1, 17.1, 4),
  (719.2, 16.2, 0),
  (735.2, 13.7, 1),
  (751.2, 9.4, 2),
  (767.2, 3.4, 3),
  (783.3, 9.4, 4),
  (799.3, 13.7, 0),
  (815.3, 16.2, 1),
  (831.3, 17.1, 2),
  (847.4, 16.2, 3),
  (863.4, 13.7, 4),
  (879.4, 9.4, 0),
  (895.4, 3.4, 1),
  (911.5, 9.4, 2),
  (927.5, 13.7, 3),
  (943.5, 16.2, 4),
  (959.5, 17.1, 0),
  (975.6, 16.2, 1),
  (991.6, 13.7, 2),
  (1007.6, 9.4, 3),
  (1023.6, 3.4, 4),
  (1039.7, 9.4, 0),
];
const _firLights = <(double, double, int)>[
  (589.0, 124.3, 0),
  (634.2, 120.6, 1),
  (588.8, 119.2, 2),
  (626.9, 116.8, 3),
  (630.1, 114.6, 4),
  (595.4, 113.1, 0),
  (599.4, 111.3, 1),
  (594.1, 109.4, 2),
  (577.2, 107.2, 3),
  (602.9, 105.9, 4),
  (585.0, 104.0, 0),
  (586.3, 102.4, 1),
  (582.2, 100.7, 2),
  (583.0, 99.1, 3),
  (624.2, 97.5, 4),
  (598.7, 96.1, 0),
  (587.3, 94.5, 1),
  (610.8, 93.1, 2),
  (611.6, 91.6, 3),
  (614.1, 90.1, 4),
  (625.1, 88.5, 0),
  (583.2, 87.1, 1),
  (595.6, 85.7, 2),
  (590.4, 84.3, 3),
  (580.2, 82.9, 4),
  (585.7, 81.5, 0),
  (597.4, 80.1, 1),
  (597.4, 78.7, 2),
  (610.8, 77.4, 3),
  (601.1, 76.0, 4),
  (610.0, 74.7, 0),
  (589.0, 73.4, 1),
  (585.8, 72.1, 2),
  (594.5, 70.7, 3),
  (585.3, 69.6, 4),
  (596.6, 68.1, 0),
  (601.6, 66.8, 1),
  (613.9, 65.6, 2),
  (618.1, 64.4, 3),
  (585.9, 63.2, 4),
  (618.8, 62.0, 0),
  (613.0, 60.5, 1),
  (618.3, 59.6, 2),
  (588.6, 58.2, 3),
  (597.9, 56.8, 4),
  (603.5, 55.5, 0),
  (612.7, 54.4, 1),
  (595.7, 53.2, 2),
  (601.3, 51.9, 3),
  (594.8, 50.8, 4),
  (601.3, 49.5, 0),
  (603.6, 48.3, 1),
  (605.5, 47.2, 2),
  (609.7, 46.0, 3),
  (594.8, 44.9, 4),
  (607.2, 43.7, 0),
  (592.1, 42.8, 1),
  (606.3, 41.3, 2),
  (601.7, 40.2, 3),
  (593.8, 39.3, 4),
  (596.5, 38.0, 0),
  (593.4, 37.1, 1),
  (599.6, 35.6, 2),
  (600.4, 34.5, 3),
  (602.5, 33.4, 4),
  (594.9, 32.5, 0),
  (606.8, 31.2, 1),
  (599.1, 30.1, 2),
  (598.7, 29.0, 3),
  (607.8, 28.0, 4),
  (604.1, 26.8, 0),
  (604.8, 25.7, 1),
  (602.9, 24.6, 2),
  (599.1, 23.6, 3),
  (598.8, 22.5, 4),
  (599.4, 21.4, 0),
  (602.0, 10.4, 9),
];
const _cabinLights = <(double, double, int)>[
  (526.8, 94.3, 0),
  (533.2, 91.2, 1),
  (539.6, 84.9, 2),
  (546.0, 81.7, 3),
  (552.5, 75.4, 4),
  (558.9, 72.2, 0),
  (565.4, 65.9, 1),
  (571.9, 62.7, 2),
  (578.4, 56.3, 3),
  (584.9, 53.1, 4),
  (591.4, 46.7, 0),
  (598.0, 43.5, 1),
  (671.0, 94.5, 0),
  (664.3, 91.3, 1),
  (657.6, 84.8, 2),
  (650.9, 81.7, 3),
  (644.2, 75.2, 4),
  (637.6, 72.0, 0),
  (630.9, 65.6, 1),
  (624.3, 62.5, 2),
  (617.7, 56.1, 3),
  (611.1, 53.0, 4),
  (604.5, 46.6, 0),
  (598.0, 43.5, 1),
  (548.0, 142.3, 7),
  (664.0, 142.4, 7),
  (566.0, 133.1, 7),
  (652.0, 129.7, 7),
  (500.0, 138.5, 7),
  (712.0, 136.1, 7),
  (446.0, 145.1, 7),
  (770.0, 142.2, 7),
  (392.0, 136.8, 7),
  (838.0, 136.0, 7),
  (330.0, 141.0, 7),
  (905.0, 126.3, 7),
  (262.0, 135.1, 7),
  (972.0, 108.9, 7),
  (196.0, 131.4, 7),
  (60.0, 116.1, 7),
  (478.0, 129.7, 7),
  (738.0, 126.6, 7),
  (420.0, 127.6, 7),
  (806.0, 126.6, 7),
  (130.0, 113.2, 7),
  (1024.0, 92.5, 7),
];
