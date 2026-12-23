part of 'card_styles.dart';

// The same unlocked look follows the player from the lineup to their Destinova
// card. Each motif has a dedicated frame and a layer drawn on the shared clock.
const upcomingComCardStyles = <CardStyle>[
  CardStyle(
    'com-tide',
    'Moonwake',
    colors: [Color(0xFF0C4760), Color(0xFF061B30), Color(0xFF02101F)],
    frame: [Color(0xFF1379BA), Color(0xFF38E4F9), Color(0xFFE2FEFF)],
    turning: true,
    edge: FrameKind.tide,
    decor: CardDecor.comTide,
  ),
  CardStyle(
    'com-ascent',
    'Crimson Steps',
    colors: [Color(0xFF78362F), Color(0xFF321217), Color(0xFF100B13)],
    frame: [Color(0xFFFF6248), Color(0xFFFFE6B9)],
    turning: true,
    edge: FrameKind.lotus,
    decor: CardDecor.comAscent,
  ),
  CardStyle(
    'com-neon',
    'Neon Ronin',
    colors: [Color(0xFF50286C), Color(0xFF1E1034), Color(0xFF0D0820)],
    frame: [Color(0xFFB974FF), Color(0xFFFFBDEA)],
    turning: true,
    edge: FrameKind.circuit,
    decor: CardDecor.comNeon,
  ),
  CardStyle(
    'com-frost',
    'Whiteout',
    colors: [Color(0xFF426788), Color(0xFF152B41), Color(0xFF061327)],
    frame: [Color(0xFF7BBFFF), Color(0xFFF0FDFF)],
    turning: true,
    edge: FrameKind.frostleaf,
    decor: CardDecor.comFrost,
  ),
  CardStyle(
    'com-eclipse',
    'Golden Eclipse',
    colors: [Color(0xFF623613), Color(0xFF241608), Color(0xFF0F0907)],
    frame: [Color(0xFFFF9429), Color(0xFFFFEFA0)],
    turning: true,
    edge: FrameKind.sunburst,
    decor: CardDecor.comEclipse,
  ),
  ...comTrackCardStyles,
  ...comRankCardStyles,
];

/// The reward picker shows one frame of the real scene and rim. No banner
/// overlay, frame clock or second pass through the artwork for a thumbnail.
class ComCardThumbnail extends CustomPainter {
  ComCardThumbnail(this.style);
  final CardStyle style;

  @override
  void paint(Canvas canvas, Size size) {
    const phase = .12;
    _Frame(
      style.frame,
      phase,
      radius: 8,
      glow: style.glow,
      edge: style.edge,
      decor: style.decor,
      time: phase,
      banner: Offset.zero & size,
      layer: _Layer.both,
    ).paint(canvas, size);
  }

  @override
  bool shouldRepaint(ComCardThumbnail old) => style != old.style;
}

/// One frame of a COM scene, without its rim, for the tests.
@visibleForTesting
void paintComScene(Canvas canvas, Size size, CardStyle style, double time, {Rect? banner, bool clear = false}) =>
    _paintCom(canvas, size, style.decor, time, banner, clear);

/// One frame of a style's rim, for the tests.
@visibleForTesting
void paintCardRim(Canvas canvas, Size size, CardStyle style, double time) =>
    _Frame(style.frame, time, radius: 18, glow: style.glow, edge: style.edge, time: time).paint(canvas, size);

/// The dark each scene fades into behind the text.
Color _comShade(CardDecor decor) => Color(switch (decor) {
  CardDecor.comAscent => 0xff210b15,
  CardDecor.comEclipse => 0xff180f0c,
  CardDecor.comNeon => 0xff100c25,
  CardDecor.comDune => 0xff2c1229,
  CardDecor.comTemple => 0xff06201d,
  CardDecor.comStorm => 0xff0a1231,
  CardDecor.comOrbit => 0xff150c33,
  CardDecor.comGlass => 0xff150a1b,
  CardDecor.comStriker => 0xff101216,
  CardDecor.comVanguard => 0xff081a1f,
  CardDecor.comAce => 0xff1a060d,
  CardDecor.comElite => 0xff140b33,
  CardDecor.comLegend => 0xff0b1433,
  _ => 0xff06162b,
});

void _paintCom(Canvas canvas, Size size, CardDecor decor, double time, Rect? banner, bool clear) {
  final w = size.width, h = size.height;
  final paint = Paint()..strokeCap = StrokeCap.round;
  final phase = time * pi * 2;
  // A banner that stays in view gets the scene underneath, behind the text.
  final below = clear && banner != null;
  final bounds = below
      ? Rect.fromLTRB(0, min(banner.bottom, h), w, h)
      : banner ?? Rect.fromLTWH(0, 0, w, min(h, w * .56));
  if (bounds.isEmpty) return;
  _ComArt(canvas, phase, decor).draw(bounds, size);
  if (below) {
    final shade = _comShade(decor);
    canvas.drawRect(
      bounds,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [shade.withValues(alpha: .4), shade.withValues(alpha: .74)],
        ).createShader(bounds),
    );
  }
  for (int i = 0; i < 21; i++) {
    final t = (time + i * .618) % 1;
    final side = i.isEven ? 1 : -1;
    final edge = w * (.02 + .24 * (.5 + .5 * sin(i * 5 + phase)));
    final x = side > 0 ? edge : w - edge;
    final r = (w / 320).clamp(.45, 1.4) * (1 + i % 4 * .42);
    final alpha = .72 * sin(t * pi);
    paint.style = PaintingStyle.fill;
    switch (decor) {
      case CardDecor.comTide:
        paint
          ..color = const Color(0xFF9BFFFF).withValues(alpha: alpha)
          ..strokeWidth = r * .52
          ..style = PaintingStyle.stroke;
        final p = Offset(x, h * (1 - t));
        canvas.drawCircle(p, r * 1.35, paint);
        canvas.drawCircle(p.translate(-r * .45, -r * .45), r * .18, paint);
      case CardDecor.comAscent:
        canvas.save();
        canvas.translate(x, h * t);
        canvas.rotate(phase + i);
        paint.color = (i.isEven ? const Color(0xFFFF5844) : const Color(0xFFFFD1A2)).withValues(alpha: alpha);
        canvas.drawPath(
          Path()
            ..moveTo(0, -r * 2)
            ..quadraticBezierTo(2 * r, 0, 0, r * 2)
            ..quadraticBezierTo(-2 * r, 0, 0, -r * 2),
          paint,
        );
        canvas.restore();
      case CardDecor.comNeon:
        final p = Offset(x, h * t);
        paint
          ..color = (i % 3 == 0 ? const Color(0xFF92FCFF) : const Color(0xFFFF7FF2)).withValues(alpha: alpha)
          ..strokeWidth = r * .76;
        canvas.drawLine(p, p.translate(-r * 1.4, r * 5), paint);
      case CardDecor.comFrost:
        paint
          ..color = Colors.white.withValues(alpha: alpha)
          ..strokeWidth = .85;
        final p = Offset(x, h * t);
        for (int j = 0; j < 3; j++) {
          final ray = Offset.fromDirection(j * pi / 3 + phase, r * 1.5);
          canvas.drawLine(p - ray, p + ray, paint);
        }
      case CardDecor.comEclipse:
        final p = Offset(x, h * (1 - t));
        paint.color = const Color(0xFFFFB632).withValues(alpha: alpha * .25);
        canvas.drawCircle(p, r * 2.7, paint);
        paint.color = const Color(0xFFFFEF91).withValues(alpha: alpha);
        canvas.drawOval(Rect.fromCenter(center: p, width: r * 1.3, height: r * 2.8), paint);
      default:
        final mote = _comMotes(decor);
        if (mote == null) break;
        _paintComMote(canvas, paint, mote, Offset(x, h * (mote.$4 ? 1 - t : t)), r, alpha, phase + i, i % 3 == 0);
    }
  }
}

// The illustrations use a 320-unit print grid. Tall party slots get more
// sky and foreground so circles stay round and the focal point stays in view.
class _ComArt {
  _ComArt(this.c, this.phase, this.decor);
  Canvas c;
  final CardDecor decor;
  final double phase;
  final Paint ink = Paint()..strokeCap = StrokeCap.round;
  static const dark = 0xff090a1a;

  /// Which artwork this is, to tell its [still] pictures from another's.
  Object get scene => decor;

  /// How far right the art goes: the grid of a card is 320 units wide, a banner's is wider (see [_BannerArt]).
  double get end => 320;

  /// What of the print grid shows, and how many screen pixels one of its units takes.
  Rect view = Rect.zero;
  double _across = 1, _down = 1;

  void _area(Rect visible, double across, double down) {
    final ratio = _Layers.pixelRatio;
    view = visible;
    _across = across * ratio;
    _down = down * ratio;
  }

  /// Draws [art], which must not depend on [phase], from a kept picture of it (see [_Layers]). [part] tells the
  /// scene's pieces apart. [at] is where it draws; without it, everything in view from [top] down. Pieces that move
  /// as a whole are drawn round their own origin on a moved canvas. [paint] is how it goes over what's there.
  void still(
    int part,
    void Function() art, {
    Rect? at,
    double top = double.negativeInfinity,
    double slide = 0,
    Paint? paint,
  }) {
    final seen = view.inflate(1);
    final box = at ?? Rect.fromLTRB(seen.left - slide, max(seen.top, top), seen.right + slide, seen.bottom);
    if (box.isEmpty) return;
    final width = (box.width * _across).ceil(), height = (box.height * _down).ceil();
    final image = _Layers.of((scene, part, box, width, height), width, height, (canvas) {
      final card = c;
      c = canvas
        ..scale(width / box.width, height / box.height)
        ..translate(-box.left, -box.top);
      art();
      c = card;
    });
    if (image == null) {
      if (paint == null) return art();
      c.saveLayer(box, paint);
      art();
      return c.restore();
    }
    c.drawImageRect(
      image,
      Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
      box,
      (paint ?? Paint())..filterQuality = FilterQuality.low,
    );
  }

  /// [still] with its origin at ([x], [y]).
  void sprite(int part, double x, double y, Rect at, void Function() art, [double turn = 0]) {
    c.save();
    c.translate(x, y);
    if (turn != 0) c.rotate(turn);
    still(part, art, at: at);
    c.restore();
  }

  Paint pen(int color, [double stroke = 0]) => ink
    ..shader = null
    ..color = Color(color)
    ..style = stroke == 0 ? PaintingStyle.fill : PaintingStyle.stroke
    ..strokeWidth = stroke;

  void line(double x, double y, double u, double v, int color, [double width = 1]) =>
      c.drawLine(Offset(x, y), Offset(u, v), pen(color, width));

  /// Separate lines in one go, four numbers each.
  void lines(List<double> ends, int color, double width) =>
      c.drawRawPoints(PointMode.lines, Float32List.fromList(ends), pen(color, width));

  void box(double x, double y, double w, double h, int color) => c.drawRect(Rect.fromLTWH(x, y, w, h), pen(color));

  void disc(double x, double y, double r, int color, [double width = 0]) =>
      c.drawCircle(Offset(x, y), r, pen(color, width));

  void poly(int color, List<double> points, [double width = 0]) {
    final path = Path()..moveTo(points[0], points[1]);
    for (int i = 2; i < points.length; i += 2) {
      path.lineTo(points[i], points[i + 1]);
    }
    c.drawPath(path, pen(color, width));
  }

  void glow(double x, double y, double r, int color) {
    final rect = Rect.fromCircle(center: Offset(x, y), radius: r);
    c.drawRect(
      rect,
      pen(0xffffffff)..shader = RadialGradient(colors: [Color(color), Color(color & 0x00ffffff)]).createShader(rect),
    );
  }

  void sky(List<Color> colors) {
    final rect = Rect.fromLTRB(0, -10, end, 172);
    c.drawRect(
      Rect.fromLTRB(0, -300, end, 480),
      pen(0xffffffff)
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: colors,
        ).createShader(rect),
    );
  }

  void stars(int count, int color) {
    for (int i = 0; i < count; i++) {
      final x = end * (i * .618034 % 1), y = 116 * ((i + 1) * .4132 % 1);
      final r = .55 + .3 * sin(phase + i * 14);
      disc(x, y, r, color);
      if (i % 11 == 0) {
        line(x - 3 * r, y, x + 3 * r, y, color, .7);
        line(x, y - 5 * r, x, y + 5 * r, color, .7);
      }
    }
  }

  void draw(Rect rect, Size size) {
    final scale = min(rect.width / 320, rect.height / 145);
    c.save();
    c.clipRect(rect.inflate(.65), doAntiAlias: false);
    c.translate(rect.center.dx, rect.center.dy);
    c.scale(scale);
    c.translate(-160, -90);
    // The shallow picker samples need to fill the whole strip.
    if (rect.width / scale > 320) {
      c.translate(160, 0);
      c.scale(rect.width / scale / 320, 1);
      c.translate(-160, 0);
    }
    final tall = rect.height / scale / 2;
    _area(Rect.fromLTRB(0, 90 - tall, 320, 90 + tall), rect.width / 320, scale);
    switch (decor) {
      case CardDecor.comTide:
        sea();
      case CardDecor.comAscent:
        shrine();
      case CardDecor.comNeon:
        city();
      case CardDecor.comFrost:
        north();
      case CardDecor.comEclipse:
        orrery();
      default:
        drawRank(decor);
    }
    c.restore();

    if (size.height - rect.bottom < 14) return;
    // A soft transition into the text area, including on tall party cards.
    final seam = Rect.fromLTRB(0, rect.bottom - rect.height * .18, size.width, rect.bottom + size.width * .26);
    final shade = _comShade(decor);
    c.drawRect(
      seam,
      pen(0xffffffff)
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          stops: [0, (rect.bottom - seam.top) / seam.height, 1],
          colors: [shade.withValues(alpha: 0), shade, shade.withValues(alpha: 0)],
        ).createShader(seam),
    );
    c.save();
    c.translate(0, size.height);
    c.scale(size.width / 320);
    // Keep the horizon below names and subtitles on compact card previews.
    final squash = size.height < size.width * 1.15 ? .47 : 1.0;
    c.scale(1, squash);
    // The foot's own pieces count from 100, all within its bottom strip.
    _area(const Rect.fromLTRB(0, -90, 320, 1), size.width / 320, size.width / 320 * squash);
    switch (decor) {
      case CardDecor.comTide:
        for (int i = 0; i < 5; i++) {
          final wave = swell(-29 + i * 6, phase + i * .72, 9);
          c.drawPath(wave, pen(0x441d8fac));
          c.drawPath(wave, pen(0x703de4fa, .8));
        }
      case CardDecor.comAscent:
        still(100, () {
          hills(-1, -18, 0x55200616, 2);
          hills(1, -28, 0x66200616, 4);
          for (final sign in [-1, 1]) {
            c.save();
            if (sign < 0) {
              c.translate(320, 0);
              c.scale(-1, 1);
            }
            branch(0, -45, .55);
            c.restore();
          }
        });
      case CardDecor.comNeon:
        still(100, () => buildings(-3, 0xff180f32, .4));
        windows([(-3, .4)]);
        line(0, -9, 320, -9, 0x77ed4ccc);
      case CardDecor.comFrost:
        still(100, () {
          for (int i = 0; i < 30; i++) {
            pine(i * 11, 5, 12 + pow(cos(i * pi / 30), 4) * 32 + 10 * sin(i * 4), 0xff071024);
          }
        });
      case CardDecor.comEclipse:
        for (final x in [0.0, 320.0]) {
          for (final r in [69.0, 73.0, 95.0]) {
            disc(x, 15, r, 0x88ffc960, .7);
            final p = Offset(x, 15) + Offset.fromDirection(-pi / 2 + sin(phase + r) * .95, r);
            disc(p.dx, p.dy, 1.9, 0xffffd477);
          }
        }
      default:
        footRank(decor);
    }
    c.restore();
  }

  Path swell(double y, double shift, double amplitude) {
    final path = Path()..moveTo(-2, 360);
    for (double x = -2; x <= end + 6; x += 4) {
      path.lineTo(x, y + amplitude * (sin(x * .044 + shift) + .44 * sin(x * .085 - shift)));
    }
    return path
      ..lineTo(end + 4, 360)
      ..close();
  }

  void sea() {
    sky(const [Color(0xff061333), Color(0xff0a5479), Color(0xff50ede8)]);
    stars(56, 0xccaeffff);
    sprite(0, 188, 63 + 3 * sin(phase), const Rect.fromLTRB(-98, -98, 98, 98), () {
      glow(0, 0, 98, 0xb644ecff);
      disc(0, 0, 39, 0x80a2fcff, .6);
      disc(0, 0, 34, 0xffcdffff);
      disc(-10, -10, 23, 0x66ffffff);
    });
    for (int i = 0; i < 5; i++) {
      final x = 180 + i * 10 + 12 * sin(phase + i * .3);
      line(x, 77 + i * 5, x + 65, 77 + i * 5, 0x662a99b6, 2);
    }
    still(1, () {
      poly(0xff0e4568, [0, 76, 45, 103, 84, 86, 151, 117, 268, 113, 320, 76, 320, 155, 0, 155]);
      poly(0xff0c2e52, [0, 97, 30, 90, 67, 113, 260, 116, 302, 90, 320, 108, 320, 150, 0, 150]);
    }, at: const Rect.fromLTRB(0, 75, 320, 116));
    box(0, 115, 320, 350, 0xff0a7290);
    for (int i = 0; i < 16; i++) {
      final x = 188 + 14 * sin(i * 4 + phase);
      final width = 22 + 18 * cos(i + phase);
      line(x - width, 116 + i * 2, x + width, 116 + i * 2, 0xa9aafff8, 1.4);
    }
    boat();
    for (int i = 0; i < 5; i++) {
      final path = swell(135 + i * 10, phase + i * 1.35, 6 + i * 1.6);
      c.drawPath(path, pen(const [0xff104a71, 0xff0c7596, 0xff09284e, 0xff0c4163, 0xff041833][i]));
      c.drawPath(path, pen(0xbb6efafa, 1.4));
    }
    for (int i = 0; i < 2; i++) {
      c.save();
      if (i == 1) {
        c.translate(320, 22);
        c.scale(-.8, .92);
      }
      c.translate(6 * sin(phase + i), 5 * cos(phase + i));
      still(2, () {
        final curl = Path()
          ..moveTo(-15, 142)
          ..cubicTo(32, 133, 30, 64, 96, 98)
          ..cubicTo(65, 91, 44, 138, 130, 172)
          ..lineTo(-15, 204)
          ..close();
        c.drawPath(curl, pen(0xff093962));
        c.drawPath(curl, pen(0xff67f5f0, 2.4));
        for (int j = 0; j < 5; j++) {
          c.drawPath(
            Path()
              ..moveTo(-10, 147 + j * 7)
              ..quadraticBezierTo(22 + j * 5, 143 + j * 6, 56, 101 + j * 5),
            pen(0xff1998b4, 1.5),
          );
        }
      }, at: const Rect.fromLTRB(-18, 78, 134, 208));
      for (int j = 0; j < 5; j++) {
        disc(83.0 + 6 * j, 93 - 9 * sin(j + .5 + phase), 2.3 - j * .3, 0xffc7fffc);
      }
      c.restore();
    }
  }

  /// A small lateen-rigged boat rocking against the moon.
  void boat() {
    c.save();
    c.translate(136 + 5 * cos(phase), 124 + 2 * sin(phase * 2));
    c.rotate(.064 * sin(phase * 2));
    poly(0xff04132b, [-38, -4, 16, 0, 37, -6, 26, 6, -24, 7]);
    line(-31, -1, 22, 3, 0xff33dbe5);
    line(0, 1, 0, -66, dark, 1.7);
    line(-35, -5, 0, -61, dark, .7);
    c.drawPath(
      Path()
        ..moveTo(-3, -58)
        ..quadraticBezierTo(-17 - 6 * cos(phase), -39, -30, -10)
        ..lineTo(-3, -6)
        ..close(),
      pen(0xff07233a),
    );
    c.drawPath(
      Path()
        ..moveTo(3, -54)
        ..quadraticBezierTo(24 + 4 * sin(phase), -29, 29, -10)
        ..lineTo(3, -6)
        ..close(),
      pen(0xff103756),
    );
    for (int i = 0; i < 4; i++) {
      line(3, -14 - i * 9, 25 - i * 4, -18 - i * 9, 0xff2788a0, .8);
    }
    poly(0xffff8964, [0, -65, -22, -62 + 2 * sin(phase), 0, -59]);
    c.restore();
  }

  void hills(int sign, double y, int color, double shift) {
    final path = Path()..moveTo(0, 360);
    for (double x = 0; x <= 320; x += 4) {
      path.lineTo(x, y + sign * (x - 160) * .14 + 8 * sin(x * .045 + shift) + 3 * cos(x * .17) + 2 * sin(x * .6));
    }
    c.drawPath(
      path
        ..lineTo(320, 360)
        ..close(),
      pen(color),
    );
  }

  void branch(double x, double y, double scale) {
    c.save();
    c.translate(x, y);
    c.scale(scale);
    poly(0xff160d1a, [-10, -10, 38, 10, 57, 4, 126, 17, 64, 10, 96, 30, 52, 10, 31, 20, -10, 8]);
    for (int i = 0; i < 44; i++) {
      final dx = (i * 37) % 120;
      final dy = dx * .14 + sin(i * 25) * 12;
      final leaf = Path()
        ..moveTo(dx * 1.0, dy)
        ..relativeLineTo(8, -5)
        ..relativeLineTo(6, 3)
        ..relativeLineTo(-7, 6)
        ..close();
      c.drawPath(leaf, pen(const [0xff801c2d, 0xffce2728, 0xfffa5634, 0xff4c1324][i % 4]));
    }
    c.restore();
  }

  void shrine() {
    sky(const [Color(0xff85192e), Color(0xfff64432), Color(0xffffcb7c)]);
    sprite(0, 160, 75 + 3 * cos(phase), const Rect.fromLTRB(-120, -120, 120, 120), () {
      glow(0, 0, 120, 0xffff9a43);
      disc(0, 0, 52, 0xaaffffd0, .8);
      disc(0, 0, 46, 0xffffe2a2);
    });
    for (int i = 0; i < 4; i++) {
      final x = 15 + i * 11 + 19 * cos(phase + i * .25);
      line(x, 65 + 9.0 * i, x + 96, 65 + 9.0 * i, 0x99ff9764, 2);
      line(320 - x, 55 + 9.0 * i, 238 - x, 55 + 9.0 * i, 0xaaff784e, 3);
    }
    still(1, () {
      hills(1, 107, 0xffd95339, 0);
      hills(-1, 119, 0xff96303a, 3.8);
      hills(1, 137, 0xff591e31, 2);
      hills(-1, 157, 0xff291126, 4);
      for (int side = 0; side < 2; side++) {
        c.save();
        if (side == 1) {
          c.translate(320, 0);
          c.scale(-1, 1);
        }
        branch(0, side == 0 ? 12 : 2, side == 0 ? 1.12 : .9);
        for (int i = 0; i < 9; i++) {
          pine(i * 13, 160, 40 + sin(i * 34) * 16, 0xff311125);
        }
        poly(0xff270e17, [99, 55, 111, 55, 106, 148, 91, 148]);
        line(110, 65, 105, 141, 0xfffa6238, 2);
        box(91, 124, 18, 24, 0xff140e18);
        c.restore();
      }
    });
    for (int side = 0; side < 2; side++) {
      c.save();
      if (side == 1) {
        c.translate(320, 0);
        c.scale(-1, 1);
      }
      final x = 86 + 2 * sin(phase);
      line(86, 57, x, 78, 0xff290d17);
      sprite(2, x, 84, const Rect.fromLTRB(-22, -22, 22, 22), () {
        glow(0, 0, 22, 0xffff5d2a);
        c.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(-6, -7, 12, 16), const Radius.circular(5)), pen(0xfffa4020));
        line(0, -5, 0, 7, 0xffffe195, 4);
        line(0, 10, 0, 16, 0xffad2224, 2);
      });
      c.restore();
    }
    still(3, gate, at: const Rect.fromLTRB(58, 30, 262, 76));
    still(4, () {
      box(0, 145, 320, 250, 0xff160d19);
      for (int i = 0; i < 9; i++) {
        final y = 144 + i * 2.7 + i * i * .77;
        final w = 38 + i * i * 1.8;
        line(160 - w, y, 160 + w, y, 0xffb63630, 2);
        line(160 - w, y, 160 - w * .25, y, 0xffff8050, 1);
      }
    }, top: 142);
  }

  /// The shrine gate's beams, over its two posts.
  void gate() {
    c.drawPath(
      Path()
        ..moveTo(60, 32)
        ..quadraticBezierTo(160, 53, 260, 32)
        ..lineTo(249, 49)
        ..quadraticBezierTo(160, 65, 71, 49)
        ..close(),
      pen(0xff1a0c1a),
    );
    c.drawPath(
      Path()
        ..moveTo(63, 39)
        ..quadraticBezierTo(160, 59, 257, 39),
      pen(0xffbe3028, 2),
    );
    box(77, 51, 166, 7, 0xff421320);
    box(83, 68, 154, 6, 0xff25101b);
    box(154, 51, 12, 22, 0xff551323);
    box(157, 55, 6, 14, 0xffffa43a);
  }

  double _roof(int i, double scale) => (45 + 24 * sin(i * 7.7) + 15 * cos(i * 24)) * scale;

  int get _blocks => (end / 18).ceil() + 1;

  void buildings(double y, int color, double scale) {
    for (int i = 0; i < _blocks; i++) {
      final x = i * 18.0, h = _roof(i, scale);
      final light = i % 3 == 0 ? 0xff61eaff : 0xfffa53bc;
      box(x, y - h, 19, h + 34, color);
      box(x + 3, y - h - 5, 10, 6, color);
      line(x + 6, y - h, x + 6, y - h - 16 * scale, color);
      line(x, y - h, x + 14, y - h, light, .8);
      if (i % 2 == 0) line(x + 4, y - h + 5, x + 4, y - h + 5 + h * .35, light, 2);
    }
  }

  /// The windows going on and off in rows of [buildings], given back to front as their foot and scale: only what
  /// shows above the row in front.
  void windows(List<(double, double)> rows) {
    final blue = Path(), pink = Path(), off = Path();
    for (int row = 0; row < rows.length; row++) {
      final (y, scale) = rows[row];
      for (int i = 1; i < _blocks; i += 2) {
        final top = y - _roof(i, scale);
        final hidden = row + 1 < rows.length ? rows[row + 1].$1 - _roof(i, rows[row + 1].$2) - 5 : double.infinity;
        for (int j = 0; j < 4; j++) {
          final v = top + 4 + j * 5;
          if (v >= hidden) break;
          (sin(j + i + phase) <= 0 ? off : i % 3 == 0 ? blue : pink)
              .addRect(Rect.fromLTRB(i * 18.0 + 3, v, i * 18.0 + 13, min(v + 1.5, hidden)));
        }
      }
    }
    c.drawPath(off, pen(0x66937fe7));
    c.drawPath(blue, pen(0xff61eaff));
    c.drawPath(pink, pen(0xfffa53bc));
  }

  void city() {
    sky(const [Color(0xff18093d), Color(0xff782ac0), Color(0xffff5522)]);
    stars(31, 0xc0ffbaff);
    still(0, () {
      glow(175, 78, 101, 0xffff2cba);
      disc(175, 78, 53, 0xfffc74cf);
      disc(175, 78, 59, 0xfffc74cf, .7);
    }, at: const Rect.fromLTRB(74, -23, 276, 179));
    for (int i = 0; i < 7; i++) {
      final y = 69 + i * 9 + 2 * cos(phase);
      final x = sqrt(53 * 53 - pow(y - 78, 2));
      line(175 - x, y, 175 + x, y, 0xffaa349e, 1 + i * .7);
    }
    still(1, () {
      buildings(164, 0xff4b216f, .89);
      buildings(184, 0xff1a1038, 1.1);
    }, top: 50);
    windows([(164, .89), (184, 1.1)]);
    still(2, () {
      for (final x in [9.0, 281.0]) {
        final y = x < 100 ? 41.0 : 61.0;
        box(x, y, 28, 133, 0xff120d2a);
        line(x + 6, y, x + 6, y - 51, 0xff100c27, 2);
        box(x + 4, y + 9, 20, 65, 0xff8a197d);
        for (int i = 0; i < 4; i++) {
          final top = y + 13 + i * 14;
          line(x + 8, top, x + 20, top, 0xffff94da, 2);
          line(x + 14, top - 3, x + 14, top + 9, 0xffff94da, 1.5);
          line(x + 8, top + 8, x + 20, top + 4, 0xffff94da, 1.5);
        }
        line(x, y, x, y + 130, 0xff5fe1ff, 2);
      }
      for (int i = 0; i < 3; i++) {
        final y = i * 7.0;
        c.drawPath(
          Path()
            ..moveTo(0, 12 + y)
            ..quadraticBezierTo(83, 90 + y, 129, 0),
          pen(dark, 1.5),
        );
        c.drawPath(
          Path()
            ..moveTo(220, y - 8)
            ..quadraticBezierTo(251, 52 + y, 320, y + 23),
          pen(dark, 1.6),
        );
      }
      // Backlit swordsman on the ridge, wind lifting both tails of the scarf.
      box(0, 163, 320, 220, dark);
      poly(dark, [23, 184, 113, 143, 214, 145, 288, 180]);
      line(22, 183, 113, 143, 0xff5bfaff, 1.7);
      line(213, 145, 280, 174, 0xffff457b, 2);
      ronin();
    });
    scarf();
  }

  /// The backlit swordsman, without [scarf].
  void ronin() {
    poly(dark, [
      156,
      70,
      169,
      70,
      174,
      82,
      186,
      87,
      201,
      117,
      185,
      120,
      194,
      149,
      177,
      149,
      162,
      129,
      152,
      149,
      122,
      149,
      144,
      116,
      126,
      113,
      140,
      88,
      154,
      83,
    ]);
    line(140, 88, 126, 113, 0xff8ffaff, 1.8);
    line(186, 87, 201, 117, 0xfffd6897, 1.8);
    disc(164, 68, 13, dark);
    poly(dark, [122, 68, 162, 45, 204, 67, 171, 66, 156, 70]);
    line(122, 68, 162, 45, 0xffa3ffff, 1.3);
    line(162, 45, 204, 67, 0xffff96cb, 1.5);
    for (int i = 0; i < 4; i++) {
      line(162, 46, 134 + i * 12, 65, 0xff402453, .9);
    }
  }

  /// The swordsman's scarf in the wind, and his blade.
  void scarf() {
    for (int i = 0; i < 2; i++) {
      final d = sin(phase * 2 + i) * 9;
      c.drawPath(
        Path()
          ..moveTo(174, 77)
          ..cubicTo(201, 83, 217, 58 + d, 247, 60 - d)
          ..quadraticBezierTo(263, 62 - d, 277, 49 + d)
          ..cubicTo(238, 86 - d, 226, 54 + d, 194, 85 + i * 4)
          ..lineTo(148, 85)
          ..lineTo(149, 77)
          ..close(),
        pen(i == 0 ? 0xffe91383 : 0xffff487b),
      );
    }
    line(145, 114, 176, 112, 0xff7c4cba, 3);
    line(174, 113, 203, 121, dark, 5);
    line(200, 114, 196, 126, 0xfffd659f, 3);
    c.drawPath(
      Path()
        ..moveTo(199, 120)
        ..quadraticBezierTo(236, 135, 270, 131),
      pen(0xff77e9ff, 3),
    );
    c.drawPath(
      Path()
        ..moveTo(199, 119)
        ..quadraticBezierTo(236, 134, 270, 130),
      pen(0xffefffff, 1),
    );
  }

  void pine(double x, double y, double h, int color) {
    final path = Path()..moveTo(x, y - h);
    for (int side = 0; side < 2; side++) {
      final sign = side == 0 ? 1 : -1;
      for (int i = 1; i <= 5; i++) {
        final n = side == 0 ? i : 6 - i;
        final u = sign * n * h * .039;
        final v = y - h + n * h * .2;
        if (side == 1) path.lineTo(x + u * .36, v - .1 * h);
        path.lineTo(x + u, v);
        if (side == 0) path.lineTo(x + u * .36, v - .1 * h);
      }
    }
    c.drawPath(path..close(), pen(color));
  }

  /// A snowy peak at ([x], [y]), [w] to each side, down to 150.
  void summit(double x, double y, double w) {
    poly(0xff142e5a, [
      x - w,
      150,
      x - w * .4,
      y + 32,
      x - w * .27,
      y + 30,
      x,
      y,
      x + w * .44,
      y + 33,
      x + w * .54,
      y + 31,
      x + w,
      150,
    ]);
    poly(0xffd1fffc, [
      x - w,
      150,
      x - w * .4,
      y + 32,
      x - w * .27,
      y + 30,
      x,
      y,
      x + w * .44,
      y + 33,
      x + w * .54,
      y + 31,
      x + w * .78,
      y + 58,
      x + w * .46,
      y + 39,
      x + w * .35,
      y + 40,
      x + w * .12,
      y + 17,
      x + w * .23,
      y + 40,
      x,
      y + 20,
      x - w * .16,
      y + 51,
      x - w * .12,
      y + 26,
    ]);
    poly(0xff638ecd, [
      x - w,
      150,
      x - w * .44,
      y + 49,
      x - w * .12,
      y + 26,
      x - w * .22,
      y + 52,
      x - w * .36,
      y + 55,
      x - w * .42,
      150,
    ]);
  }

  void north() {
    still(0, () {
      sky(const [Color(0xff050d33), Color(0xff234786), Color(0xff9bfefb)]);
      glow(210, 84, 108, 0x9900ffd8);
    });
    for (int j = 0; j < 3; j++) {
      final shift = phase + j * 1.1;
      double curtain(double x) => 38 + j * 15 + 23 * sin(x * .023 + shift) + 9 * sin(x * .046 - shift) - x * .05;
      final ribbon = Path()..moveTo(0, -120);
      for (double x = 0; x <= 320; x += 4) {
        ribbon.lineTo(x, curtain(x));
      }
      final tint = const [0xffab7aff, 0xff49fff4, 0xff6dffbb][j];
      c.drawPath(
        ribbon
          ..lineTo(320, -120)
          ..close(),
        pen(0xffffffff)
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(tint & 0x00ffffff), Color(tint).withValues(alpha: .64)],
          ).createShader(const Rect.fromLTRB(0, -12, 320, 76)),
      );
      final strands = <double>[];
      for (double x = 0; x < 320; x += 3) {
        final y = curtain(x);
        strands.addAll([x, y, x + 8, y - 22 - 17 * sin(x * 3 + phase)]);
      }
      lines(strands, tint & 0x29ffffff, 1.6);
    }
    stars(73, 0xffe0faff);
    still(1, () {
      disc(246, 46, 15, 0xffd0ffff);
      glow(246, 46, 40, 0x99a3fdff);
      poly(0xff627ab4, [0, 102, 54, 76, 108, 133, 181, 70, 223, 105, 279, 79, 320, 119, 320, 155, 0, 155]);
      for (final (x, y, w) in [(56.0, 88.0, 76.0), (221.0, 93.0, 95.0), (137.0, 62.0, 112.0)]) {
        summit(x, y, w);
      }
      hills(1, 151, 0xff144165, 3);
      hills(-1, 166, 0xff0c2343, 2);
      box(0, 158, 320, 240, 0xff081934);
      for (int i = 0; i < 26; i++) {
        final x = i * 13.0;
        pine(x, 170, 15 + pow(cos(i * pi / 25), 4) * 64 + sin(25 * i) * 12, 0xff061632);
      }
    }, top: 5);
    for (int i = 0; i < 8; i++) {
      final x = 160 + 32 * sin(phase + i * 19);
      line(x - 21, 160 + i * 3, x + 20, 160 + i * 3, 0x775bb7de);
    }
  }

  /// The dark sun in its turning dials, round (160, 84).
  void eclipse() {
    c.save();
    c.translate(160, 84);
    still(0, () {
      glow(0, 0, 116, 0xffffa12c);
      for (final r in [55.0, 62.0, 76.0, 80.0, 114.0, 118.0]) {
        disc(0, 0, r, 0xbfffd979, r == 80 ? 1.6 : .6);
      }
    }, at: const Rect.fromLTRB(-119, -119, 119, 119));
    for (int j = 0; j < 2; j++) {
      c.save();
      c.rotate(j == 0 ? phase / 12 : -phase / 12);
      final r = j == 0 ? 63.0 : 114.0;
      still(1 + j, () {
        c.save();
        for (int i = 0; i < 96; i++) {
          final tick = i % 8 == 0 ? 12 : i.isEven ? 7 : 4;
          line(0, r, 0, r + tick, 0xfffac766, i % 8 == 0 ? 1.5 : .65);
          if (i % 8 == 0) poly(0xffffe095, [0, r + 11, -3, r + 17, 0, r + 24, 3, r + 17]);
          c.rotate(pi / 48);
        }
        c.restore();
      }, at: Rect.fromCircle(center: Offset.zero, radius: r + 25));
      c.restore();
    }
    final corona = Path();
    for (int i = 0; i < 72; i++) {
      final r = 39 + sin(phase * 2 + i * 3) * 3, tip = r + 6 + 4 * sin(phase + i * 14);
      final u = cos(i * pi / 36), v = sin(i * pi / 36);
      corona
        ..moveTo(-3 * u - r * v, -3 * v + r * u)
        ..lineTo(-tip * v, tip * u)
        ..lineTo(3 * u - r * v, 3 * v + r * u)
        ..close();
    }
    c.drawPath(corona, pen(0xffffb340));
    still(3, () {
      glow(0, 0, 67, 0xfffff179);
      disc(0, 0, 41, 0xffffef9f);
      disc(0, -1.4, 39, 0xff120d10);
      disc(0, -1.4, 35, 0x886b461f, .7);
    }, at: const Rect.fromLTRB(-67, -67, 67, 67));
    glow(0, 40, 19 + 3 * cos(phase), 0xffffea6d);
    for (int i = 0; i < 4; i++) {
      c.rotate(pi / 2);
      poly(0xfffff9c4, [0, 26, -2, 40, 0, 56, 2, 40]);
    }
    c.restore();
  }

  void orrery() {
    sky(const [Color(0xff0d0815), Color(0xff472317), Color(0xffbf5d17)]);
    stars(55, 0xffffdf91);
    eclipse();
    still(4, () {
      for (int j = 0; j < 2; j++) {
        c.save();
        if (j == 1) {
          c.translate(320, 0);
          c.scale(-1, 1);
        }
        for (int i = 0; i < 5; i++) {
          final x = i * 31.0, y = 61 + i * 26.0;
          poly(0xff130f13, [x - 52, 205, x, y, x + 69, 205, x + 69, 380, x - 52, 380]);
          poly(0xff532813, [x, y, x + 69, 205, x + 24, 205]);
          line(x, y, x + 69, 205, 0xffffbf58, 1.35);
          for (int n = 0; n < 3; n++) {
            line(x, y + 11 + n * 6, x + 22, 205, 0x99ffcb62, .7);
          }
        }
        c.restore();
      }
    }, top: 58);
  }
}
