part of 'card_styles.dart';

/// What drifts past each of [newComBanners] and [moreComBanners] (see [_comMotes]).
(_ComMote, int, int, bool)? bannerMotes(String id) => switch (id) {
  'clutch' => (_ComMote.shard, 0xffff3b47, 0xffffffff, false),
  'sigil' => (_ComMote.dust, 0xffffffff, 0xff9a9aa2, true),
  'starfall' => (_ComMote.ember, 0xffd8e4ff, 0xffffd6f5, false),
  'panels' => (_ComMote.leaf, 0xffff9db2, 0xffffc7d3, false),
  'jade-dragon' => (_ComMote.ember, 0xffffd879, 0xff8ff5c8, true),
  'last-train' => (_ComMote.ember, 0xffffe0a8, 0xffffc0a0, true),
  _ => _moreMotes[id],
};

// The banners that don't belong to a card. Each has a style of its own: torn comic paper, ink, manga panels, a
// woodblock print, pixels, a drawn plan.
extension _NewBanners on _BannerArt {
  void drawNew(String id) {
    switch (id) {
      case 'com':
        _plain();
      case 'clutch':
        _clutch();
      case 'sigil':
        _sigil();
      case 'starfall':
        _starfall();
      case 'panels':
        _panels();
      case 'great-wave':
        _greatWave();
      case 'jade-dragon':
        _jadeDragon();
      case 'insert-coin':
        _insertCoin();
      case 'last-train':
        _lastTrain();
      case 'site-plan':
        _sitePlan();
      case 'jelly-drift':
        _jellyDrift();
      default:
        drawMore(id);
    }
  }

  /// Slanted panes in the dark, with a light going slowly over them.
  void _plain() {
    const lean = 62.0, step = 74.0;
    Path pane(double x, double w) => _points([x + lean, 0, x + lean + w, 0, x + w, 150, x, 150]);
    still(1, () {
      _shadeDown(Path()..addRect(Rect.fromLTRB(-2, -2, end + 2, 152)), const [0xff232c3e, 0xff181f2d, 0xff0f131c], 0, 150);
      for (int i = -1; i * step < end; i++) {
        final x = i * step + 16 * any(i, 3), w = 22 + 46 * any(i, 4);
        c.drawPath(pane(x, w), pen(const [0x0cb9c6dc, 0x14b9c6dc, 0x1e8fa4c8][(any(i, 5) * 3).floor()]));
        line(x + lean, 0, x, 150, 0x22d4def0, .8);
      }
    });
    for (int i = -1; i * step < end; i++) {
      // Each lit in turn, from the left to the right.
      final on = max(0.0, cos(phase - i * step / end * 2 * pi));
      final x = i * step + 16 * any(i, 3), w = 22 + 46 * any(i, 4);
      c.drawPath(pane(x, w), pen(_thin(0xffa9bce0, .09 * on * on)));
      line(x + lean, 0, x, 150, _thin(0xffe4ecff, .26 * on * on), .9);
    }
    glow(mid, 40, 130, _thin(0xff8fa8d8, .13 + .03 * sin(phase)));
  }

  // ---- Shared ----

  Path _points(List<double> points, {bool close = true}) {
    final path = Path()..moveTo(points[0], points[1]);
    for (int i = 2; i < points.length; i += 2) {
      path.lineTo(points[i], points[i + 1]);
    }
    return close ? (path..close()) : path;
  }

  /// Printed dots every [step] units over [area], as big as [size] says (0 to 1) at each place.
  void _dots(Rect area, int color, double step, double Function(double x, double y) size) {
    final path = Path();
    var row = 0;
    for (double y = area.top; y <= area.bottom; y += step * .5) {
      for (double x = area.left + (row.isOdd ? step * .5 : 0); x <= area.right; x += step) {
        final r = size(x, y).clamp(0.0, 1.0) * step * .5;
        if (r > .2) path.addOval(Rect.fromCircle(center: Offset(x, y), radius: r));
      }
      row++;
    }
    c.drawPath(path, pen(color));
  }

  /// The edge of torn paper from ([x1], [y1]) to ([x2], [y2]), as points to go on from.
  List<double> _torn(double x1, double y1, double x2, double y2, double rough, int seed) {
    final steps = max(2, ((Offset(x2, y2) - Offset(x1, y1)).distance / 11).round());
    return [
      for (int i = 0; i <= steps; i++) ...[
        x1 + (x2 - x1) * (i + (i == 0 || i == steps ? 0 : .5 * (any(i, seed + 1) - .5))) / steps,
        y1 + (y2 - y1) * i / steps + (i == 0 || i == steps ? 0 : (any(i, seed) - .5) * 2 * rough),
      ],
    ];
  }

  /// An eye as drawn in comics, [s] half as wide. [fierce] narrows it; [flip] is the left one of a pair.
  void _eye(
    double x,
    double y,
    double s, {
    required int iris,
    required int glow,
    bool fierce = false,
    bool flip = false,
  }) {
    c.save();
    c.translate(x, y);
    c.scale(flip ? -s : s, s);
    // The inner corner is on the left.
    final white = fierce
        ? (Path()
            ..moveTo(-1, .3)
            ..quadraticBezierTo(-.3, -.2, .3, -.32)
            ..quadraticBezierTo(.8, -.38, 1.08, -.4)
            ..quadraticBezierTo(.86, .22, .3, .36)
            ..quadraticBezierTo(-.4, .46, -1, .3)
            ..close())
        : (Path()
            ..moveTo(-.95, .2)
            ..quadraticBezierTo(-.6, -.62, .1, -.64)
            ..quadraticBezierTo(.76, -.6, .98, .02)
            ..quadraticBezierTo(.72, .6, .06, .64)
            ..quadraticBezierTo(-.62, .6, -.95, .2)
            ..close());
    c.drawPath(white, pen(0xffffffff));
    c.save();
    c.clipPath(white);
    final ball = fierce
        ? Rect.fromCenter(center: const Offset(.16, -.02), width: .72, height: .86)
        : Rect.fromCenter(center: const Offset(.06, .02), width: .98, height: 1.26);
    c.drawOval(ball.inflate(.05), pen(0xff14080c));
    c.drawOval(
      ball,
      pen(0xffffffff)
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color.lerp(Color(iris), const Color(0xff000000), .55)!, Color(iris), Color(glow)],
        ).createShader(ball),
    );
    c.drawOval(
      Rect.fromCenter(center: ball.center, width: ball.width * .4, height: ball.height * .46),
      pen(0xff14080c),
    );
    c.drawOval(
      Rect.fromCenter(
        center: ball.center.translate(-ball.width * .2, -ball.height * .22),
        width: ball.width * .3,
        height: ball.height * .24,
      ),
      pen(0xffffffff),
    );
    c.drawCircle(ball.center.translate(ball.width * .22, ball.height * .26), ball.width * .08, pen(0xeeffffff));
    // The lid's shadow.
    c.drawRect(Rect.fromLTRB(-1.2, fierce ? -.5 : -.75, 1.2, fierce ? -.13 : -.36), pen(0x40203040));
    c.restore();
    final lid = fierce
        ? _points([
            -1.1,
            .36,
            -.5,
            -.02,
            .3,
            -.36,
            1.1,
            -.44,
            1.46,
            -.62,
            1.24,
            -.34,
            1.42,
            -.32,
            1.02,
            -.16,
            .3,
            -.18,
            -.4,
            .06,
          ])
        : (Path()
            ..moveTo(-1.02, .3)
            ..quadraticBezierTo(-.72, -.72, .1, -.8)
            ..quadraticBezierTo(.82, -.78, 1.08, -.24)
            ..lineTo(1.34, -.36)
            ..lineTo(1.12, -.02)
            ..lineTo(1.3, .02)
            ..lineTo(1, .12)
            ..quadraticBezierTo(.72, -.5, .1, -.56)
            ..quadraticBezierTo(-.6, -.5, -1.02, .3)
            ..close());
    c.drawPath(lid, pen(0xff14080c));
    c.drawPath(
      Path()
        ..moveTo(-.5, fierce ? .42 : .62)
        ..quadraticBezierTo(.2, fierce ? .5 : .76, .74, fierce ? .24 : .46),
      pen(0xff14080c, .05),
    );
    c.restore();
  }

  /// A round sight with its cross.
  void _sight(double x, double y, double r, int color, double width) {
    disc(x, y, r, color, width);
    for (int i = 0; i < 4; i++) {
      final d = Offset.fromDirection(i * pi / 2);
      line(x + d.dx * r * .42, y + d.dy * r * .42, x + d.dx * r * 1.3, y + d.dy * r * 1.3, color, width);
    }
    disc(x, y, width * .8, color);
  }

  // ---- Torn comic paper ----

  void _clutch() {
    const ink = 0xff0a0a0c, red = 0xfff01c2d;
    final tear = end * (end < 560 ? .4 : .44);
    still(200, () {
      box(0, 0, end, 150, ink);
      _dots(Rect.fromLTRB(0, 0, tear + 40, 150), 0xff24242a, 6, (x, y) => .8 * (y / 150) * (1.1 - x / (tear + 40)));
      poly(red, [0, 6, end * .1, 18, end * .16, 60, end * .05, 40]);
      poly(0xffffffff, [0, 2, end * .1, 14, end * .1, 18, 0, 6]);
      // The tear: a white rim, then what's behind the page.
      List<double> hole(double grow, int seed) => [
        ..._torn(tear - 26 - grow * 2, 78, end + 6, 6 - grow, 4.5, seed),
        ..._torn(end + 6, 147 + grow, tear - 26 - grow * 2, 78, 4.5, seed + 3),
      ];
      poly(0xffffffff, hole(6, 3));
      final behind = _points(hole(0, 8));
      c.drawPath(behind, pen(red));
      c.save();
      c.clipPath(behind);
      _dots(
        Rect.fromLTRB(tear - 30, 0, end, 150),
        0xff3a0510,
        7,
        (x, y) => 1.05 - (x - tear + 30) / (end - tear) * 1.5,
      );
      // Whoever is on the other side.
      final face = end - 190 * (end < 560 ? .62 : 1), s = end < 560 ? .66 : 1.0;
      place(face, 74, s, () {
        c.drawPath(
          Path()
            ..moveTo(-128, -90)
            ..quadraticBezierTo(-118, 10, -64, 92)
            ..lineTo(150, 92)
            ..quadraticBezierTo(170, 0, 150, -90)
            ..close(),
          pen(0xfffbf3f1),
        );
        _dots(const Rect.fromLTRB(-122, -40, -52, 90), 0xffd9b9b9, 5, (x, y) => .9 - (x + 122) / 70);
        // Mask up to the nose, a stripe and a sight on it.
        c.drawPath(
          Path()
            ..moveTo(-116, 26)
            ..quadraticBezierTo(0, 4, 26, 14)
            ..quadraticBezierTo(80, 8, 190, 24)
            ..lineTo(190, 100)
            ..lineTo(-116, 100)
            ..close(),
          pen(0xff131318),
        );
        c.drawPath(
          Path()
            ..moveTo(-116, 26)
            ..quadraticBezierTo(0, 4, 26, 14)
            ..quadraticBezierTo(80, 8, 190, 24),
          pen(0xffffffff, 1.6),
        );
        poly(red, [-110, 50, 190, 40, 190, 48, -106, 60]);
        _sight(-44, 58, 13, 0xffffffff, 2.2);
        for (int i = 0; i < 4; i++) {
          line(18 + i * 12, 22, 10 + i * 12, 34, 0xff3a3a44, 1.4);
        }
        _eye(-40, -12, 33, iris: red, glow: 0xffffb04a, fierce: true, flip: true);
        _eye(84, -12, 33, iris: red, glow: 0xffffb04a, fierce: true);
        poly(ink, [8, -24, -16, -27, -84, -50, -92, -47, -20, -18]);
        poly(ink, [38, -24, 62, -27, 128, -50, 138, -47, 66, -18]);
        line(18, -2, 12, 5, 0xffb58d8d, 1.4);
        poly(red, [50, 2, 58, 0, 74, 26, 66, 27]);
        // Hair falling over it.
        poly(ink, [
          -170,
          -90,
          -150,
          18,
          -132,
          -22,
          -124,
          62,
          -108,
          -26,
          -98,
          -8,
          -88,
          -44,
          -62,
          -30,
          -58,
          -60,
          -26,
          -34,
          -22,
          -64,
          6,
          -6,
          12,
          -58, //
          34,
          -40,
          40,
          -66,
          76,
          -36,
          80,
          -62,
          112,
          -34,
          118,
          -52,
          134,
          24,
          146,
          -30,
          156,
          70,
          176,
          -20,
          210,
          60,
          210,
          -90,
        ]);
        for (final (x, y, u, v) in [
          (-138.0, -60.0, -130.0, -4.0),
          (-104.0, -62.0, -103.0, -24.0),
          (-6.0, -66.0, 4.0, -26.0),
          (140.0, -60.0, 142.0, -8.0),
        ]) {
          line(x, y, u, v, 0xffffffff, 1.3);
        }
      });
      c.restore();
      // Slashes across the page.
      for (final (x, y, l) in [(.985, -6.0, 76.0), (.955, 4.0, 60.0), (.93, -8.0, 40.0)]) {
        final at = end * x;
        poly(0xffffffff, [at + 5, y, at - l * .55 - 2, y + l * 1.9, at + 12, y + 2]);
        poly(red, [at + 7, y, at - l * .5, y + l * 1.75, at + 11, y + 2]);
      }
    });
    // The title, sliding a hair back and forth.
    c.save();
    c.translate(1.2 * sin(phase), 0);
    still(201, () {
      final s = end < 560 ? .5 : (end / 1010).clamp(.7, 1.15);
      place(end * .05, end < 560 ? 40 : 48, s, () {
        void plate(String text, double x, double y, double size, double w) {
          final h = size * .62;
          poly(0xffffffff, [
            x - 34,
            y - h - 8,
            x + w + 8,
            y - h - 2,
            x + w + 66,
            y + 2,
            x + w + 4,
            y + h + 6,
            x - 10,
            y + h + 10,
          ]);
          poly(ink, [
            x - 26,
            y - h - 4,
            x + w + 6,
            y - h + 2,
            x + w + 54,
            y + 2,
            x + w + 2,
            y + h + 2,
            x - 7,
            y + h + 5,
          ]);
          poly(red, [
            x - 26,
            y - h - 4,
            x - 16,
            y - h - 3,
            x + 3,
            y + h - 5,
            x + w + 2,
            y + h - 7,
            x + w + 2,
            y + h + 2,
            x - 7,
            y + h + 5,
          ]);
          words(text, x + w / 2 - 4, y - 1, size, 0xffffffff, lean: -.16, spacing: -.5);
          disc(x + w + 24, y + 2, h * .62, 0xffffffff);
          disc(x + w + 24, y + 2, h * .52, ink);
          disc(x + w + 24, y + 2, h * .42, red);
          c.drawPath(spark(x + w + 24, y + 2, h * .4, waist: .3), pen(ink));
        }

        plate('CLUTCH', 30, 0, 56, 236);
        plate('OR KICK', 104, 56, 36, 166);
      });
    });
    c.restore();
  }

  // ---- Ink ----

  void _trunk(List<double> spine, double w1, double w2, int color, int bark, int seed) {
    final left = <double>[], right = <double>[];
    for (int i = 0; i < spine.length; i += 2) {
      final t = i / (spine.length - 2), half = (w1 + (w2 - w1) * t) / 2 * (.9 + .2 * any(i, seed));
      left.addAll([spine[i] - half, spine[i + 1]]);
      right.insertAll(0, [spine[i] + half, spine[i + 1]]);
    }
    poly(color, [...left, ...right]);
    for (int i = 0; i < 5; i++) {
      final path = Path();
      for (int j = 0; j < spine.length; j += 2) {
        final t = j / (spine.length - 2), half = (w1 + (w2 - w1) * t) / 2;
        final x = spine[j] + half * (-.7 + i * .35) + 2 * (any(j, seed + i) - .5);
        j == 0 ? path.moveTo(x, spine[j + 1]) : path.lineTo(x, spine[j + 1]);
      }
      c.drawPath(path, pen(bark, 1));
    }
  }

  void _twig(double x, double y, double a, double length, double width, int color, int seed) {
    final to = Offset(x, y) + Offset.fromDirection(a, length);
    line(x, y, to.dx, to.dy, color, width);
    if (length < 9) return;
    for (int i = 0; i < 2; i++) {
      _twig(
        to.dx,
        to.dy,
        a + (i == 0 ? -1 : 1) * (.25 + .5 * any(seed, i)),
        length * (.62 + .2 * any(seed, i + 3)),
        width * .66,
        color,
        seed * 2 + i + 1,
      );
    }
  }

  void _blade(double x, double y, double h, double bend, double w, int color) => c.drawPath(
    Path()
      ..moveTo(x - w, y)
      ..quadraticBezierTo(x - w * .4 + bend * .1, y - h * .8, x + bend, y - h)
      ..quadraticBezierTo(x + w + bend * .2, y - h * .62, x + w, y)
      ..close(),
    pen(color),
  );

  void _sigil() {
    final x = end * .5;
    still(200, () {
      sky(const [Color(0xff1a1a1e), Color(0xff4a4a52), Color(0xff85858e)]);
      glow(x, 72, 230, 0x99e4e4ee);
      fade(0, 70, 0xcc08080a);
      // A dead sun's rays, curling.
      for (int i = 0; i < 22; i++) {
        final a = i * 2 * pi / 22, r = i.isEven ? 98.0 : 72.0;
        c.save();
        c.translate(x, 72);
        c.rotate(a);
        c.drawPath(
          Path()
            ..moveTo(26, -7)
            ..cubicTo(44, -13, 56, 5, r, -4)
            ..cubicTo(58, 13, 44, -1, 26, 7)
            ..close(),
          pen(i.isEven ? 0xff2a2a30 : 0xff3a3a42),
        );
        c.restore();
      }
      disc(x, 72, 39, 0xff0d0d10);
      disc(x, 72, 42, 0xff0d0d10, 1.4);
      // Far trees, then the near ones leaning in.
      for (int i = 0; i * 47 < end; i++) {
        final at = i * 47.0 + 26 * any(i, 3);
        if ((at - x).abs() < 88) continue;
        _trunk(
          [at, 160, at + 5 * any(i, 1), 90, at - 4, 40, at + 9 * any(i, 2), -6],
          7 + 6 * any(i, 5),
          4,
          0xff3a3a41,
          0xff4c4c54,
          i,
        );
        _twig(at, 58 + 30 * any(i, 8), -pi / 2 + (i.isEven ? .8 : -.8), 19, 2.4, 0xff3a3a41, i + 2);
      }
    });
    still(201, () {
      for (final (at, lean, w) in [(.13, 46.0, 34.0), (.3, -34.0, 22.0), (.72, 38.0, 26.0), (.93, -52.0, 40.0)]) {
        final bx = end * at;
        _trunk(
          [bx, 164, bx + lean * .2, 110, bx + lean * .55, 56, bx + lean, -8],
          w,
          w * .52,
          0xff0b0b0d,
          0xff3c3c44,
          (at * 100).round(),
        );
        _twig(bx + lean * .3, 84, -pi / 2 - lean.sign * .95, 34, 5, 0xff0b0b0d, (at * 90).round());
        _twig(bx + lean * .6, 44, -pi / 2 + lean.sign * 1.1, 28, 4, 0xff0b0b0d, (at * 70).round());
      }
      for (int i = 0; i * 5 < end; i++) {
        final at = i * 5.0 + 5 * any(i, 1), away = ((at - x) / end * 2).abs();
        _blade(
          at,
          154,
          18 + 42 * away + 24 * any(i, 2),
          (any(i, 4) - .5) * 52,
          2 + 2.4 * any(i, 6),
          const [0xffc9c9d0, 0xff17171b, 0xff55555e, 0xff0c0c0f, 0xff8c8c95][i % 5],
        );
      }
    });
    still(203, () => fade(150, 96, 0xaa050506));
    // The mark: a blade through a pair of horns and a broken ring.
    final breath = .5 + .5 * sin(phase);
    glow(x, 72, 74 + 8 * breath, (((70 + 60 * breath).round()) << 24) | 0x00ffffff);
    still(202, () {
      const white = 0xfff7f7fa;
      c.save();
      c.translate(x, 72);
      poly(white, [0, -64, 5, -50, 3.4, 40, 0, 64, -3.4, 40, -5, -50]);
      _mirrored(0, 0, () {
        c.drawPath(
          Path()
            ..moveTo(0, -14)
            ..cubicTo(20, -16, 27, -32, 21, -54)
            ..cubicTo(40, -34, 34, -4, 0, -3)
            ..close(),
          pen(white),
        );
        c.drawPath(
          Path()
            ..moveTo(6, 12)
            ..cubicTo(30, 12, 34, 34, 15, 44)
            ..cubicTo(24, 34, 20, 21, 6, 21)
            ..close(),
          pen(white),
        );
        poly(white, [9, 27, 13, 22, 17, 27, 13, 32]);
        poly(white, [40, -10, 52, -13, 44, -6]);
        poly(white, [36, 2, 58, 4, 36, 7]);
        poly(white, [32, 16, 48, 24, 30, 20]);
      });
      c.restore();
    }, at: Rect.fromCenter(center: Offset(x, 72), width: 130, height: 134));
    for (int i = 0; i < end / 60; i++) {
      final t = (time + i * .618) % 1, at = end * any(i, 9), y = 10 + 100 * any(i, 5);
      final alpha = (150 * sin(t * pi)).round() << 24;
      line(at + t * 16, y + t * 9, at + 20 + t * 16, y + 9 + t * 9, alpha | 0x00ffffff, .8);
    }
  }

  // ---- Light ----

  static const _pearl = [
    Color(0xffc9f1ff),
    Color(0xffffffff),
    Color(0xfff3c9ff),
    Color(0xffa9b8ff),
    Color(0xffc8ffe9),
    Color(0xffffe4c8),
    Color(0xffc9f1ff),
  ];

  void _pearlStar(double x, double y, double r, double turn) {
    final star = spark(x, y, r, waist: .2, turn: turn);
    final rect = Rect.fromCircle(center: Offset(x, y), radius: r);
    c.drawPath(star, pen(0xffffffff, r * .09)..strokeJoin = StrokeJoin.round);
    c.drawPath(star, pen(0xffffffff)..shader = const SweepGradient(colors: _pearl).createShader(rect));
    c.drawPath(spark(x, y, r * .55, waist: .22, turn: turn), pen(0x88ffffff));
  }

  void _ribbon(Offset from, Offset to, double bend, double w, List<Color> colors) {
    final across = Offset(-(to - from).dy, (to - from).dx) / (to - from).distance;
    final middle = Offset.lerp(from, to, .5)! + across * bend;
    final a = middle + across * w, b = middle - across * w * .3;
    c.drawPath(
      Path()
        ..moveTo(from.dx, from.dy)
        ..quadraticBezierTo(a.dx, a.dy, to.dx + across.dx * w * .5, to.dy + across.dy * w * .5)
        ..lineTo(to.dx - across.dx * w * .5, to.dy - across.dy * w * .5)
        ..quadraticBezierTo(b.dx, b.dy, from.dx, from.dy)
        ..close(),
      pen(0xffffffff)..shader = LinearGradient(colors: colors).createShader(Rect.fromPoints(from, to)),
    );
  }

  void _starfall() {
    final head = Offset(mid - 40 * fit, 88);
    still(200, () {
      c.drawRect(
        Rect.fromLTRB(0, 0, end, 150),
        pen(0xffffffff)
          ..shader = const LinearGradient(
            colors: [
              Color(0xff0a1a5c),
              Color(0xff16246e),
              Color(0xff5a4fc0),
              Color(0xffb48be6),
              Color(0xff4a3b9c),
              Color(0xff141a4e),
            ],
            stops: [0, .22, .48, .66, .84, 1],
          ).createShader(Rect.fromLTRB(0, 0, end, 150)),
      );
      fade(0, 90, 0xaa070b2c);
      fade(150, 80, 0x99070b2c);
      // Shafts of light.
      for (final (x, w, lean, color) in [
        (.04, 26.0, 90.0, 0x88bcd8ff),
        (.11, 10.0, 90.0, 0x99ffffff),
        (.3, 40.0, 120.0, 0x33c9b8ff),
        (.86, 30.0, -100.0, 0x66d9c9ff),
        (.93, 12.0, -100.0, 0x99ffffff),
        (.99, 34.0, -100.0, 0x5588a8ff),
      ]) {
        final at = end * x;
        c.drawPath(
          _points([at, 160, at + w, 160, at + w + lean, -10, at + lean, -10]),
          pen(0xffffffff)
            ..shader = LinearGradient(
              begin: Alignment.bottomCenter,
              end: Alignment.topCenter,
              colors: [Color(color & 0x00ffffff), Color(color), Color(color & 0x00ffffff)],
            ).createShader(Rect.fromLTRB(0, 0, end, 150)),
        );
      }
      words('STARFALL', end * .5, 74, 176 * (end / 1010).clamp(.44, 1.2), 0x66e6ecff, to: 0x1a9db0ff, spacing: 4);
      for (int i = 0; i < 16; i++) {
        final r = 8 + 26 * any(i, 3);
        disc(end * any(i, 1), 96 + 60 * any(i, 7), r, i.isEven ? 0x1fffffff : 0x26c9b8ff);
        disc(end * any(i, 1), 96 + 60 * any(i, 7), r, 0x22ffffff, .8);
      }
    });
    stars((end / 6).round(), 0xddf2f5ff);
    still(201, () {
      // The comet's tail, from beyond the corner to its head.
      final from = Offset(end + 30, -34);
      for (final (bend, w, dx, dy, near, far) in [
        (-26.0, 58.0, 6.0, -5.0, 0x885fd8ff, 0x22705cff),
        (18.0, 46.0, 4.0, 5.0, 0x88ff9be8, 0x22ff9be8),
        (-6.0, 34.0, 2.0, 0.0, 0xccffffff, 0x33d9e4ff),
        (34.0, 12.0, 14.0, 15.0, 0xaaffe4b0, 0x00ffe4b0),
        (-44.0, 14.0, 16.0, -14.0, 0xaaa9ffe9, 0x00a9ffe9),
      ]) {
        _ribbon(from.translate(0, bend * .5), head.translate(dx, dy), bend, w, [Color(near), Color(far)]);
      }
      glow(head.dx, head.dy, 96, 0xccdfe8ff);
    });
    // Pieces of it left behind.
    for (int i = 0; i < 12; i++) {
      final t = (time + i / 12) % 1, along = .12 + .74 * any(i, 2);
      final x = head.dx + (end - head.dx) * along - 10 * t,
          y = head.dy - (head.dy + 30) * along + 34 * (any(i, 5) - .4) + 16 * t;
      final alpha = (255 * sin(t * pi)).round() << 24;
      c.drawPath(spark(x, y, 3 + 5 * any(i, 8), waist: .16), pen(alpha | 0x00ffffff));
    }
    sprite(202, head.dx, head.dy, const Rect.fromLTRB(-60, -60, 60, 60), () {
      glow(0, 0, 56, 0xeeffffff);
      _pearlStar(0, 0, 50, 0);
      c.drawPath(spark(0, 0, 26, waist: .3, turn: pi / 4), pen(0xccffffff));
    }, .06 * sin(phase));
  }

  /// Stars hanging over the banner's lower edge at both ends.
  void starfallEdge() {
    line(0, 150, end, 150, 0xffcfdcff, 2);
    bothEnds(() {
      for (final (x, y, r) in [(10.0, 138.0, 30.0), (64.0, 152.0, 42.0)]) {
        if (end < 560 && r > 40) continue;
        c.save();
        c.translate(x, y + 2 * sin(phase + x));
        _pearlStar(0, 0, end < 560 ? r * .7 : r, .05 * sin(phase + r));
        c.restore();
      }
    });
  }

  // ---- Manga ----

  void _panels() {
    const ink = 0xff17090e, pink = 0xffff8fa8, pale = 0xffffdbe3;
    final cuts = end < 560 ? const [0.0, .34, .74, 1.0] : const [0.0, .2, .375, .665, .84, 1.0];
    final order = end < 560 ? const [1, 2, 0] : const [0, 1, 2, 3, 4];
    still(200, () {
      box(0, 0, end, 150, 0xffffffff);
      for (int i = 0; i < order.length; i++) {
        final lean = i.isEven ? 15.0 : -15.0;
        final l = i == 0 ? -40.0 : end * cuts[i] + 3, r = i == order.length - 1 ? end + 40 : end * cuts[i + 1] - 3;
        final edge = _points([l + lean, 7, r - lean, 7, r + lean, 143, l - lean, 143]);
        c.save();
        c.clipPath(edge);
        final area = Rect.fromLTRB(max(l, 0), 7, min(r, end), 143);
        [_eyePanel, _scopePanel, _clashPanel, _catPanel, _heartPanel][order[i]](area, ink, pink, pale);
        c.restore();
        c.drawPath(edge, pen(ink, 2.6)..strokeJoin = StrokeJoin.miter);
      }
    });
    // A heartbeat in the last panel and a glint where the blades meet.
    final clash = order.indexOf(2), at = end * (cuts[clash] + cuts[clash + 1]) / 2;
    final beat = .5 + .5 * sin(phase * 2);
    c.drawPath(spark(at, 74, 26 + 10 * beat, points: 8, waist: .3), pen(0xffffffff));
    c.drawPath(spark(at, 74, 26 + 10 * beat, points: 8, waist: .3), pen(ink, 1.6));
    c.drawPath(spark(at, 74, 12 + 6 * beat, points: 8, waist: .34), pen(pink));
  }

  void _burst(Offset at, double from, double to, int count, int color, int seed) {
    final path = Path();
    for (int i = 0; i < count; i++) {
      final a = i * 2 * pi / count + .06 * any(i, seed), inner = from * (.8 + .6 * any(i, seed + 1));
      final half = .35 * pi / count * (.5 + any(i, seed + 2));
      final tip = at + Offset.fromDirection(a, inner);
      final p = at + Offset.fromDirection(a - half, to), q = at + Offset.fromDirection(a + half, to);
      path
        ..moveTo(tip.dx, tip.dy)
        ..lineTo(p.dx, p.dy)
        ..lineTo(q.dx, q.dy)
        ..close();
    }
    c.drawPath(path, pen(color));
  }

  void _eyePanel(Rect at, int ink, int pink, int pale) {
    c.drawRect(at.inflate(40), pen(pale));
    _dots(at.inflate(4), pink, 6, (x, y) => .95 * (y - 70) / 80);
    final x = at.center.dx + 8;
    _eye(x, 80, 46, iris: 0xffe8486f, glow: 0xffffb9c8);
    c.drawPath(
      Path()
        ..moveTo(x - 46, 30)
        ..quadraticBezierTo(x, 6, x + 54, 28)
        ..quadraticBezierTo(x, 15, x - 46, 30),
      pen(ink),
    );
    // Locks of hair across, and a drop of sweat.
    for (final (dx, w, to) in [(-86.0, 26.0, -58.0), (-48.0, 15.0, -44.0), (34.0, 18.0, 60.0), (70.0, 30.0, 66.0)]) {
      final lock = Path()
        ..moveTo(x + dx, -4)
        ..quadraticBezierTo(x + dx + w * .2, 60, x + to, 112)
        ..quadraticBezierTo(x + dx + w * 1.4, 56, x + dx + w, -4)
        ..close();
      c.drawPath(lock, pen(0xffffffff));
      c.drawPath(lock, pen(ink, 1.6));
      line(x + dx + w * .5, 0, x + dx + w * .62, 48, ink, .9);
    }
    c.drawPath(
      Path()
        ..moveTo(x + 40, 104)
        ..quadraticBezierTo(x + 52, 122, x + 40, 125)
        ..quadraticBezierTo(x + 28, 122, x + 40, 104),
      pen(0xffffffff),
    );
    c.drawPath(
      Path()
        ..moveTo(x + 40, 104)
        ..quadraticBezierTo(x + 52, 122, x + 40, 125)
        ..quadraticBezierTo(x + 28, 122, x + 40, 104),
      pen(ink, 1.4),
    );
  }

  void _scopePanel(Rect at, int ink, int pink, int pale) {
    c.drawRect(at.inflate(40), pen(ink));
    final o = at.center;
    c.save();
    c.clipPath(Path()..addOval(Rect.fromCircle(center: o, radius: 60)));
    c.drawRect(at.inflate(40), pen(0xffffffff));
    _dots(at.inflate(10), 0xff9a9299, 5, (x, y) => .7 - (y - 10) / 110);
    for (int i = 0; i < 9; i++) {
      final x = o.dx - 66 + i * 15, h = 22 + 34 * any(i, 6);
      box(x, 116 - h, 16, 60, i.isEven ? 0xff3d3339 : 0xff6d6168);
      for (int j = 0; j < 4; j++) {
        if (any(i * 5 + j, 2) > .45) box(x + 4 + j % 2 * 5, 121 - h + j * 7, 3, 4, 0xffffffff);
      }
    }
    // Someone on the roof.
    disc(o.dx + 1, 58, 5.4, ink);
    poly(ink, [o.dx - 8, 88, o.dx - 6, 66, o.dx + 8, 66, o.dx + 10, 88]);
    poly(ink, [o.dx + 2, 68, o.dx + 24, 64, o.dx + 24, 67, o.dx + 4, 73]);
    c.restore();
    disc(o.dx, o.dy, 60, 0xffffffff, 2.4);
    disc(o.dx, o.dy, 64, 0xff6d6168, 1);
    for (int i = 0; i < 4; i++) {
      final d = Offset.fromDirection(i * pi / 2);
      line(o.dx + d.dx * 12, o.dy + d.dy * 12, o.dx + d.dx * 60, o.dy + d.dy * 60, ink, 1.2);
      line(o.dx + d.dx * 32, o.dy + d.dy * 32, o.dx + d.dx * 60, o.dy + d.dy * 60, ink, 3.4);
    }
    disc(o.dx, o.dy, 2, 0xffe8304f);
  }

  void _clashPanel(Rect at, int ink, int pink, int pale) {
    c.drawRect(at.inflate(40), pen(pink));
    final o = Offset(at.center.dx, 74);
    _dots(at.inflate(6), 0xffff6f8f, 7, (x, y) => (Offset(x, y) - o).distance / 210);
    _burst(o, 46, 260, 74, 0xffffffff, 3);
    _burst(o, 84, 260, 46, ink, 7);
    // Two blades, crossed.
    for (final sign in [-1.0, 1.0]) {
      c.save();
      c.translate(o.dx, o.dy);
      c.scale(sign, 1);
      c.rotate(-.42);
      final blade = Path()
        ..moveTo(-124, 5)
        ..lineTo(96, 3)
        ..quadraticBezierTo(122, 0, 132, -10)
        ..quadraticBezierTo(112, -7, 96, -7)
        ..lineTo(-124, -6)
        ..close();
      c.drawPath(blade, pen(0xffffffff));
      c.drawPath(_points([-124, 5, 96, 3, 118, -3, 96, -1, -124, 1]), pen(0xffc7b4bb));
      c.drawPath(blade, pen(ink, 2)..strokeJoin = StrokeJoin.miter);
      c.drawRRect(
        RRect.fromRectAndRadius(const Rect.fromLTRB(-130, -14, -122, 13), const Radius.circular(3)),
        pen(ink),
      );
      box(-176, -6, 46, 11, ink);
      for (int i = 0; i < 6; i++) {
        poly(0xffffffff, [-172 + i * 7.5, 0, -169 + i * 7.5, -4, -166 + i * 7.5, 0, -169 + i * 7.5, 4]);
      }
      c.restore();
    }
  }

  void _catPanel(Rect at, int ink, int pink, int pale) {
    c.drawRect(at.inflate(40), pen(0xffffffff));
    _dots(at.inflate(6), 0xff8a8088, 6, (x, y) => .85 - (y - 6) / 84);
    c.save();
    c.translate(at.center.dx, 96);
    // A cat in a headset, pleased with itself.
    final head = Path()
      ..moveTo(-46, -16)
      ..lineTo(-44, -66)
      ..quadraticBezierTo(-28, -56, -18, -42)
      ..quadraticBezierTo(0, -47, 18, -42)
      ..quadraticBezierTo(28, -56, 44, -66)
      ..lineTo(46, -16)
      ..quadraticBezierTo(52, 26, 0, 30)
      ..quadraticBezierTo(-52, 26, -46, -16)
      ..close();
    final body = Path()
      ..moveTo(-44, 70)
      ..quadraticBezierTo(-40, 24, 0, 24)
      ..quadraticBezierTo(40, 24, 44, 70)
      ..close();
    c.drawPath(body, pen(ink));
    c.drawPath(head, pen(0xffffffff));
    c.drawPath(head, pen(ink, 3)..strokeJoin = StrokeJoin.round);
    poly(0xffffb3c2, [-39, -34, -38, -55, -25, -41]);
    poly(0xffffb3c2, [39, -34, 38, -55, 25, -41]);
    c.drawArc(const Rect.fromLTRB(-55, -58, 55, 38), pi * 1.08, pi * .84, false, pen(ink, 5));
    for (final sign in [-1.0, 1.0]) {
      c.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(center: Offset(sign * 50, -6), width: 15, height: 32),
          const Radius.circular(7),
        ),
        pen(ink),
      );
      c.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(center: Offset(sign * 51, -6), width: 5, height: 18),
          const Radius.circular(3),
        ),
        pen(pink),
      );
      // Half shut eyes.
      c.drawPath(
        Path()
          ..moveTo(sign * 9, -9)
          ..lineTo(sign * 33, -15)
          ..quadraticBezierTo(sign * 32, 4, sign * 20, 4)
          ..quadraticBezierTo(sign * 10, 3, sign * 9, -9),
        pen(ink),
      );
      disc(sign * 20 - 3, -7, 2.6, 0xffffffff);
      for (int i = 0; i < 2; i++) {
        line(sign * 27, 10 + i * 6, sign * 44, 7 + i * 8, ink, 1.2);
      }
      c.drawOval(Rect.fromCenter(center: Offset(sign * 27, 11), width: 13, height: 6), pen(0x99ff8fa8));
    }
    poly(ink, [-3, 6, 3, 6, 0, 9]);
    c.drawPath(
      Path()
        ..moveTo(-12, 12)
        ..quadraticBezierTo(-5, 19, 0, 11)
        ..quadraticBezierTo(8, 20, 17, 7),
      pen(ink, 2),
    );
    c.drawPath(
      Path()
        ..moveTo(-52, 8)
        ..quadraticBezierTo(-44, 30, -18, 25),
      pen(ink, 2.6),
    );
    c.drawOval(const Rect.fromLTRB(-20, 21, -9, 28), pen(ink));
    c.restore();
  }

  void _heart(double x, double y, double s, double turn, int color, int ink) {
    c.save();
    c.translate(x, y);
    c.rotate(turn);
    c.scale(s);
    final heart = Path()
      ..moveTo(0, 9)
      ..cubicTo(-18, -4, -9, -16, 0, -6)
      ..cubicTo(9, -16, 18, -4, 0, 9)
      ..close();
    c.drawPath(heart, pen(color));
    c.drawPath(heart, pen(ink, 2 / s)..strokeJoin = StrokeJoin.round);
    c.restore();
  }

  void _heartPanel(Rect at, int ink, int pink, int pale) {
    c.drawRect(at.inflate(40), pen(pale));
    final x = at.center.dx + 4;
    _dots(at.inflate(6), pink, 7, (u, v) => .9 - (v - 6) / 90);
    _heart(x - 38, 46, 2, -.3, 0xffffffff, ink);
    _heart(x + 44, 112, 1.5, .3, 0xffffffff, ink);
    _heart(x + 50, 34, 1, .2, pink, ink);
    // Two cards, fanned.
    for (final (dx, turn) in [(-13.0, -.24), (14.0, .16)]) {
      c.save();
      c.translate(x + dx, 84);
      c.rotate(turn);
      final card = RRect.fromRectAndRadius(const Rect.fromLTRB(-24, -34, 24, 34), const Radius.circular(5));
      c.drawRRect(card, pen(0xffffffff));
      c.drawRRect(card, pen(ink, 2.2));
      words('A', -15, -24, 13, ink);
      dx < 0 ? _heart(0, 1, 1.6, 0, 0xffe8486f, ink) : c.drawPath(spark(0, 0, 21, waist: .34), pen(ink));
      c.restore();
    }
    words('GG', x - 34, 122, 27, 0xffffffff, lean: -.2, width: 7);
    words('GG', x - 34, 122, 27, 0xffe8486f, lean: -.2);
  }

  // ---- A woodblock print ----

  /// A breaking wave along [crest], its foam reaching out as claws.
  void _breaker(Path shape, Path crest, int deep, int pale) {
    c.drawPath(shape, pen(deep));
    c.save();
    c.clipPath(shape);
    for (int i = 1; i <= 5; i++) {
      c.save();
      c.translate(-i * 11.0, i * 10.5);
      c.drawPath(crest, pen(i.isOdd ? 0xff3f7ba3 : 0xffa9cbd6, i.isOdd ? 4.4 : 2.6));
      c.restore();
    }
    c.restore();
    c.drawPath(shape, pen(0xff0c2238, 1.4));
    // Foam: a pale band along the crest, then its fingers.
    final metric = crest.computeMetrics().first;
    c.drawPath(crest, pen(0xff0c2238, 11));
    c.drawPath(crest, pen(pale, 8.4));
    for (double d = 6; d < metric.length; d += 7.5) {
      final at = metric.getTangentForOffset(d)!;
      final t = d / metric.length, i = (d / 7.5).round();
      final size = (4 + 10 * sin(t * pi * .92)) * (.75 + .5 * any(i, 3));
      c.save();
      c.translate(at.position.dx, at.position.dy);
      c.rotate(-at.angle);
      final claw = Path()
        ..moveTo(-3.4, 2)
        ..cubicTo(-4, -size * .7, size * .1, -size, size * .7, -size * .84)
        ..cubicTo(size * .3, -size * .66, size * .34, -size * .4, size * .86, -size * .3)
        ..cubicTo(size * .4, -size * .16, 3, 0, 3.4, 2)
        ..close();
      c.drawPath(claw, pen(pale));
      c.drawPath(claw, pen(0xff0c2238, .9));
      c.restore();
    }
  }

  void _oarBoat(double x, double y, double s, double turn) => place(x, y, s, () {
    final hull = Path()
      ..moveTo(-62, -10)
      ..quadraticBezierTo(-30, 8, 10, 7)
      ..quadraticBezierTo(44, 5, 70, -17)
      ..quadraticBezierTo(46, 17, 8, 17)
      ..quadraticBezierTo(-40, 17, -62, -10)
      ..close();
    for (int i = 0; i < 7; i++) {
      final at = -34 + i * 12.0;
      c.drawOval(Rect.fromCenter(center: Offset(at, 1), width: 10, height: 12), pen(0xff27496a));
      disc(at + 3, -6, 3.4, 0xfff0d9ae);
      disc(at + 3, -7.6, 2.6, 0xff14283c);
    }
    c.drawPath(hull, pen(0xffe2bd7e));
    c.drawPath(hull, pen(0xff0c2238, 1.4));
    line(-44, 3, 48, 4, 0xffb98a4c, 1.4);
  }, turn: turn);

  void _greatWave() {
    const pale = 0xfff6ecd2;
    final s = end < 560 ? .72 : 1.0;
    still(200, () {
      sky(const [Color(0xffc9a873), Color(0xffead3a4), Color(0xfff4e6c4)]);
      final speck = Path();
      for (int i = 0; i < end; i++) {
        speck.addRect(Rect.fromLTWH(end * any(i, 1), 150 * any(i, 4), .8 + any(i, 2), .7));
      }
      c.drawPath(speck, pen(0x33805a2a));
      // Bands of cloud, flat as in a print.
      for (int i = 0; i < end / 80; i++) {
        final x = end * any(i, 6), y = 14 + 62 * any(i, 9), w = 46 + 70 * any(i, 2);
        for (final (dx, dy, k) in [(0.0, 0.0, 1.0), (w * .22, 6.0, .76), (-w * .14, 12.0, .6)]) {
          c.drawRRect(
            RRect.fromRectAndRadius(Rect.fromLTWH(x + dx, y + dy, w * k, 6), const Radius.circular(3)),
            pen(i.isEven ? 0x99a58a63 : 0x99fbf1da),
          );
        }
      }
      disc(end < 560 ? end * .47 : mid + 128, 42, 19, 0xffc8402f);
      // The mountain, small and far.
      final m = mid + 30 * s;
      poly(0xff335d80, [m - 92, 118, m - 22, 58, m - 9, 50, m + 9, 50, m + 24, 60, m + 98, 118]);
      poly(pale, [
        m - 22,
        58,
        m - 9,
        50,
        m + 9,
        50,
        m + 24,
        60,
        m + 38,
        71,
        m + 26,
        69,
        m + 19,
        78,
        m + 9,
        67,
        m,
        81,
        m - 9,
        68,
        m - 20,
        77,
        m - 25,
        69,
        m - 36,
        70,
      ]);
      line(m - 92, 118, m - 22, 58, 0xff0c2238, 1.2);
      line(m + 24, 60, m + 98, 118, 0xff0c2238, 1.2);
    });
    for (int i = 0; i < 2; i++) {
      final wave = swell(114 + i * 9, phase + i * 2.2, 5);
      c.drawPath(wave, pen(i == 0 ? 0xff6b9ab4 : 0xff3f7ba3));
      c.drawPath(wave, pen(0xff0c2238, 1.1));
    }
    _oarBoat(mid + 58 * s, 124 + 2.4 * sin(phase), .8 * s, .08 * sin(phase + 1) + .1);
    if (end > 560) _oarBoat(end * .47, 128 + 2.4 * sin(phase + 2), .92, -.1 + .08 * sin(phase));
    c.save();
    c.translate(3 * sin(phase), 1.6 * cos(phase));
    still(201, () {
      place(end * (end < 560 ? -.08 : .06), 0, s, () {
        final crest = Path()
          ..moveTo(-60, 78)
          ..cubicTo(20, 60, 76, 10, 150, 17)
          ..cubicTo(212, 22, 244, 50, 234, 86);
        final shape = Path()
          ..moveTo(-90, 90)
          ..cubicTo(20, 60, 76, 10, 150, 17)
          ..cubicTo(212, 22, 244, 50, 234, 86)
          ..cubicTo(212, 60, 172, 62, 168, 98)
          ..cubicTo(166, 146, 250, 180, 400, 216)
          ..lineTo(400, 230)
          ..lineTo(-90, 220)
          ..close();
        _breaker(shape, crest, 0xff1a4a74, pale);
        for (int i = 0; i < 26; i++) {
          disc(200 + 78 * any(i, 3), 20 + 70 * any(i, 7), .9 + 1.7 * any(i, 5), pale);
        }
      });
      c.save();
      c.translate(end + (end < 560 ? 50 : 10), 30);
      c.scale(-.74 * s, .8);
      final crest = Path()
        ..moveTo(-60, 78)
        ..cubicTo(20, 60, 76, 10, 150, 17)
        ..cubicTo(212, 22, 244, 50, 234, 86);
      final shape = Path()
        ..moveTo(-90, 90)
        ..cubicTo(20, 60, 76, 10, 150, 17)
        ..cubicTo(212, 22, 244, 50, 234, 86)
        ..cubicTo(212, 60, 172, 62, 168, 98)
        ..cubicTo(166, 146, 250, 180, 400, 216)
        ..lineTo(400, 230)
        ..lineTo(-90, 220)
        ..close();
      _breaker(shape, crest, 0xff235c86, pale);
      c.restore();
    }, slide: 4);
    c.restore();
    for (int i = 0; i < 2; i++) {
      final wave = swell(136 + i * 8, phase + 1 + i * 1.7, 6);
      c.drawPath(wave, pen(i == 0 ? 0xff1a4a74 : 0xff0f3354));
      c.drawPath(wave, pen(pale, 2.4));
      c.drawPath(wave, pen(0xff0c2238, .8));
    }
    // The printer's label and seal.
    still(202, () {
      final x = end - (end < 560 ? 30.0 : 48.0);
      box(x, 10, 19, 62, pale);
      c.drawRect(Rect.fromLTWH(x, 10, 19, 62), pen(0xff0c2238, 1.4));
      c.drawRect(Rect.fromLTWH(x + 2.4, 12.4, 14.2, 57.2), pen(0xff0c2238, .7));
      for (int i = 0; i < 3; i++) {
        final y = 24 + i * 17.0;
        for (int k = 0; k < 3; k++) {
          disc(x + 9.5, y + 3, 5.4 - k * 1.8, 0xff0c2238, .9);
        }
        box(x + 3, y + 3.4, 13, 7, pale);
        line(x + 4, y + 3.4, x + 15, y + 3.4, 0xff0c2238, .9);
      }
      c.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(x - 1, 76, 21, 21), const Radius.circular(3)), pen(0xffc8402f));
      c.drawPath(
        Path()
          ..moveTo(x + 3, 91)
          ..cubicTo(x + 6, 79, x + 15, 78, x + 16, 86)
          ..cubicTo(x + 12, 82, x + 8, 87, x + 16, 92)
          ..close(),
        pen(pale),
      );
    });
  }

  // ---- The dragon ----

  void _curlCloud(double x, double y, double s, int fill, int edge) => place(x, y, s, () {
    final cloud = Path()
      ..moveTo(-46, 10)
      ..quadraticBezierTo(-52, -4, -36, -6)
      ..quadraticBezierTo(-32, -22, -14, -17)
      ..quadraticBezierTo(0, -32, 16, -18)
      ..quadraticBezierTo(34, -22, 36, -6)
      ..quadraticBezierTo(54, -4, 46, 10)
      ..close();
    c.drawPath(cloud, pen(fill));
    c.drawPath(cloud, pen(edge, 1.5));
    for (final (dx, dy, r, sign) in [(-26.0, 1.0, 7.0, 1.0), (1.0, -7.0, 10.0, -1.0), (28.0, 1.0, 7.0, -1.0)]) {
      final curl = Path();
      for (int i = 0; i <= 18; i++) {
        final a = i / 18 * pi * 3, d = r * (1 - i / 22);
        final p = Offset(dx + sign * d * cos(a), dy - d * sin(a));
        i == 0 ? curl.moveTo(p.dx, p.dy) : curl.lineTo(p.dx, p.dy);
      }
      c.drawPath(curl, pen(edge, 1.3));
    }
  });

  void _jadeDragon() {
    const gold = 0xfff2c65a, jade = 0xff2fae84;
    still(200, () {
      sky(const [Color(0xff03110f), Color(0xff0a3a33), Color(0xff1f7a62)]);
      glow(mid + 70 * fit, 66, 170, 0x99ffe49a);
      disc(mid + 70 * fit, 66, 52, 0xfff7e6b4);
      disc(mid + 70 * fit, 66, 58, 0x99f7e6b4, .9);
      for (final (dx, dy, r) in [(-18.0, -12.0, 9.0), (14.0, 14.0, 13.0), (20.0, -20.0, 6.0)]) {
        disc(mid + 70 * fit + dx, 66 + dy, r, 0x40d1a95a);
      }
      peaks(152, 58, 120, 9, 0xff08302a, 0xff0d3f36);
      for (int i = 0; i < end / 105; i++) {
        _curlCloud(end * ((i + .5) / (end / 105)), 24 + 26 * any(i, 3), .56 + .3 * any(i, 5), 0x660d4a40, 0x99c79a3e);
      }
    });
    stars((end / 13).round(), 0xaafff0c0);
    still(201, () {
      // Along its back from the tail, off to the right, to the neck.
      final headAt = Offset(end * (end < 560 ? .42 : .4), 62.0);
      final path = <Offset>[];
      const steps = 190;
      for (int i = 0; i <= steps; i++) {
        final t = i / steps;
        final x = end * 1.03 + (headAt.dx + 26 - end * 1.03) * t;
        final swing = (1 - .25 * t) * 41 * sin(t * pi * (end < 560 ? 3.2 : 5.2) + (end < 560 ? 2.2 : .9));
        path.add(Offset(x + 15 * sin(t * pi * (end < 560 ? 6.4 : 10.4)), 78 + swing));
      }
      double girth(double t) => 3 + 16 * pow(sin(min(1, t * 1.35 + .04) * pi / 2), .8).toDouble();
      Offset side(int i) {
        final d = path[min(i + 1, steps)] - path[max(i - 1, 0)];
        return Offset(-d.dy, d.dx) / d.distance;
      }

      // The up side of the body, wherever it's heading.
      final body = Path(), belly = Path();
      final up = [for (int i = 0; i <= steps; i++) path[i] + side(i) * girth(i / steps)];
      final low = [for (int i = 0; i <= steps; i++) path[i] - side(i) * girth(i / steps)];
      final inner = [for (int i = 0; i <= steps; i++) path[i] - side(i) * girth(i / steps) * .42];
      body.addPolygon([...up, ...low.reversed], true);
      belly.addPolygon([...inner, ...low.reversed], true);
      // Fins down the spine.
      for (int i = 6; i < steps - 2; i += 4) {
        final n = side(i), g = girth(i / steps), along = (path[i] - path[i - 2]) / (path[i] - path[i - 2]).distance;
        final root = path[i] + n * g * .9, tip = path[i] + n * (g * 1.62) - along * g * .8;
        poly(0xffd8483a, [
          root.dx - along.dx * 5,
          root.dy - along.dy * 5,
          tip.dx,
          tip.dy,
          root.dx + along.dx * 5,
          root.dy + along.dy * 5,
        ]);
        line(root.dx, root.dy, tip.dx, tip.dy, gold, .8);
      }
      // Legs, behind the body.
      for (final t in end < 560 ? [.42, .82] : [.3, .5, .72, .88]) {
        final i = (t * steps).round(), n = side(i) * -1, at = path[i] + n * girth(t) * .5;
        final knee = at + n * 20 + const Offset(9, 0), foot = knee + const Offset(-19, 13);
        line(at.dx, at.dy, knee.dx, knee.dy, 0xff1c7a5d, 10);
        line(knee.dx, knee.dy, foot.dx, foot.dy, 0xff1c7a5d, 6.4);
        for (int k = 0; k < 4; k++) {
          final d = Offset.fromDirection(pi * .62 + k * .5, 11);
          c.drawPath(
            Path()
              ..moveTo(foot.dx, foot.dy)
              ..quadraticBezierTo(foot.dx + d.dx * .8 + 3, foot.dy + d.dy * .5, foot.dx + d.dx, foot.dy + d.dy),
            pen(gold, 2.6),
          );
        }
      }
      c.drawPath(body, pen(jade));
      c.save();
      c.clipPath(body);
      // Scales: rows of arcs round the body.
      for (int i = 0; i < steps; i += 2) {
        final n = side(i), g = girth(i / steps), a = atan2(n.dy, n.dx);
        for (int k = 0; k < 4; k++) {
          final at = path[i] + n * g * (.92 - k * .42 - (i % 4 == 0 ? 0 : .21));
          c.drawArc(
            Rect.fromCircle(center: at, radius: g * .27),
            a + pi / 2 - 1.3,
            2.6,
            false,
            pen(k == 0 ? 0xff7fe8bd : 0xff14664e, 1),
          );
        }
      }
      c.restore();
      c.drawPath(belly, pen(0xfff0dba0));
      for (int i = 0; i < steps; i += 2) {
        line(inner[i].dx, inner[i].dy, low[i].dx, low[i].dy, 0xffb98f45, 1.1);
      }
      c.drawPath(body, pen(0xff062a22, 1.6));
      // Tail tuft.
      for (int i = 0; i < 5; i++) {
        final d = Offset.fromDirection(-.7 + i * .35, 26);
        line(path[0].dx, path[0].dy, path[0].dx + d.dx, path[0].dy + d.dy, 0xffd8483a, 2.4);
      }
      place(headAt.dx, headAt.dy + (path.last.dy - headAt.dy) * .8, end < 560 ? .92 : 1.12, _dragonHead);
    });
    // The pearl it's after.
    final pearl = Offset(end * (end < 560 ? .24 : .27), 66 + 3 * sin(phase));
    for (int i = 0; i < 7; i++) {
      final a = -pi / 2 + (i - 3) * .42, l = 22 + 5 * sin(phase * 2 + i * 2);
      final tip = pearl + Offset.fromDirection(a, l), w = Offset.fromDirection(a + pi / 2, 5);
      poly(i.isEven ? 0xccff8a3c : 0xccffd25a, [
        pearl.dx - w.dx,
        pearl.dy - w.dy,
        tip.dx,
        tip.dy,
        pearl.dx + w.dx,
        pearl.dy + w.dy,
      ]);
    }
    glow(pearl.dx, pearl.dy, 44, 0xaaffe9a8);
    disc(pearl.dx, pearl.dy, 11, 0xfffff6dc);
    disc(pearl.dx - 3, pearl.dy - 3, 4, 0xffffffff);
    disc(pearl.dx, pearl.dy, 11, gold, 1.2);
    for (int i = 0; i * 96 < end + 60; i++) {
      final x = i * 96.0 + 6 * sin(phase + i);
      sprite(210 + i % 6, x, 144 + 6.0 * (i % 2), const Rect.fromLTRB(-62, -40, 62, 18), () {
        _curlCloud(0, 0, const [1.15, .95, 1.05][i % 3], i.isEven ? 0xff0b3c34 : 0xff0f4d42, gold);
      });
    }
  }

  /// A dragon's head round the origin, looking left.
  void _dragonHead() {
    const jade = 0xff37bd90, dark = 0xff062a22, gold = 0xfff2c65a, red = 0xffd8483a;
    // Mane streaming back.
    for (int i = 0; i < 9; i++) {
      final y = -20 + i * 5.4, l = 46 + 12 * sin(i * 2.1);
      final lock = Path()
        ..moveTo(12, y)
        ..quadraticBezierTo(30, y - 14 + i * 2, 18 + l, y - 12 + i * 3.4)
        ..quadraticBezierTo(34, y + 4, 14, y + 8)
        ..close();
      c.drawPath(lock, pen(i.isEven ? red : 0xffef7a3d));
      c.drawPath(lock, pen(dark, .9));
    }
    // Horns.
    for (final (dx, dy) in [(7.0, 3.0), (0.0, 0.0)]) {
      final horn = Path()
        ..moveTo(4 + dx, -17 + dy)
        ..quadraticBezierTo(16 + dx, -38 + dy, 44 + dx, -45 + dy)
        ..quadraticBezierTo(24 + dx, -33 + dy, 21 + dx, -26 + dy)
        ..quadraticBezierTo(34 + dx, -32 + dy, 42 + dx, -30 + dy)
        ..quadraticBezierTo(24 + dx, -24 + dy, 13 + dx, -13 + dy)
        ..close();
      c.drawPath(horn, pen(dx > 0 ? 0xffb98f45 : gold));
      c.drawPath(horn, pen(dark, 1));
    }
    // The lower jaw, the mouth, then the upper one.
    final jaw = Path()
      ..moveTo(10, 12)
      ..lineTo(-20, 17)
      ..quadraticBezierTo(-38, 22, -47, 14)
      ..quadraticBezierTo(-40, 33, -16, 30)
      ..quadraticBezierTo(8, 30, 18, 20)
      ..close();
    c.drawPath(_points([6, 2, -44, 6, -42, 18, -16, 22, 10, 16]), pen(0xff5a1020));
    c.drawPath(
      Path()
        ..moveTo(-2, 15)
        ..quadraticBezierTo(-30, 8, -56, 18)
        ..quadraticBezierTo(-32, 15, -4, 21)
        ..close(),
      pen(0xffff6a6a),
    );
    c.drawPath(jaw, pen(0xff24946f));
    c.drawPath(jaw, pen(dark, 1.3));
    for (int i = 0; i < 4; i++) {
      poly(0xfffffdf0, [-40 + i * 8, 18 - i * .5, -37 + i * 8, 10, -34 + i * 8, 18.5 - i * .6]);
    }
    final skull = Path()
      ..moveTo(24, -8)
      ..quadraticBezierTo(16, -26, -4, -21)
      ..quadraticBezierTo(-14, -20, -22, -10)
      ..quadraticBezierTo(-34, -10, -44, -14)
      ..quadraticBezierTo(-60, -14, -58, -1)
      ..quadraticBezierTo(-56, 8, -44, 7)
      ..quadraticBezierTo(-22, 3, -4, 10)
      ..quadraticBezierTo(20, 18, 26, 6)
      ..close();
    c.drawPath(skull, pen(jade));
    c.drawPath(skull, pen(dark, 1.4));
    for (int i = 0; i < 5; i++) {
      poly(0xfffffdf0, [-52 + i * 9, 6 - i * .6, -48.5 + i * 9, 15.0 - i, -45 + i * 9, 5.4 - i * .5]);
    }
    c.drawPath(
      Path()
        ..moveTo(-58, -4)
        ..quadraticBezierTo(-50, -2, -46, -8)
        ..quadraticBezierTo(-30, -2, -14, -3),
      pen(0xff14664e, 1.3),
    );
    disc(-52, -7, 2.2, dark);
    // Brow and eye.
    poly(gold, [-22, -10, -4, -20, 12, -21, 2, -13, -12, -7]);
    c.drawPath(
      Path()
        ..moveTo(-17, -4)
        ..quadraticBezierTo(-8, -13, 4, -9)
        ..quadraticBezierTo(-4, 0, -17, -4),
      pen(0xfffff3b0),
    );
    c.drawOval(Rect.fromCenter(center: const Offset(-6, -6.6), width: 4.4, height: 7), pen(0xffc0281e));
    c.drawOval(Rect.fromCenter(center: const Offset(-6, -6.6), width: 1.6, height: 6), pen(dark));
    // Beard and whiskers.
    for (int i = 0; i < 4; i++) {
      c.drawPath(
        Path()
          ..moveTo(-24 + i * 9, 29)
          ..quadraticBezierTo(-22 + i * 9, 42, -8 + i * 10, 47 - i * 2)
          ..quadraticBezierTo(-14 + i * 9, 38, -15 + i * 9, 28)
          ..close(),
        pen(i.isEven ? red : 0xffef7a3d),
      );
    }
    c.drawPath(
      Path()
        ..moveTo(-54, -2)
        ..cubicTo(-76, 10, -72, 34, -94, 32)
        ..moveTo(-50, -12)
        ..cubicTo(-70, -30, -56, -44, -78, -48),
      pen(gold, 1.8),
    );
  }

  // ---- Pixels ----

  static const _sprites = <String, List<String>>{
    'moth': [
      '#..........#',
      '##.######.##',
      '############',
      '##.##..##.##',
      '.##########.',
      '..#.####.#..',
      '....#..#....',
    ],
    'eye': [
      '....####....',
      '.##########.',
      '###..##..###',
      '##...##...##',
      '.###....###.',
      '...######...',
      '....#..#....',
      '...#....#...',
    ],
    'hero': [
      '..gggg..',
      '.gggggg.',
      'GGGGGGGG',
      '.kccccc.',
      '.kkkkkk.',
      'GgnnnngG',
      'GgnyyngG',
      'wGnnnnGw',
      '..GGGG..',
      '..GGGG..',
      '.kk..kk.',
      '.kk..kk.',
    ],
    'slime': ['...gggg...', '..gggggg..', '.gggggggg.', '.gwkggwkg.', 'gggggggggg', 'gggggggggg', 'gGGGGGGGGg'],
    'heart': ['.rr.rr.', 'rwrrrrr', 'rrrrrrr', '.rrrrr.', '..rrr..', '...r...'],
    'coin': ['..yyyy..', '.yYYYYy.', 'yYywwyYy', 'yYywwyYy', 'yYywwyYy', 'yYywwyYy', '.yYYYYy.', '..yyyy..'],
    'chest': [
      '.nnnnnnnn.',
      'nNNNNNNNNn',
      'nNNNNNNNNn',
      'yyyyyyyyyy',
      'nNNywwyNNn',
      'nNNNyyNNNn',
      'nNNNNNNNNn',
      'nnnnnnnnnn',
    ],
    'cloud': ['.....cccc.......', '...cccccccc.cc..', '..ccccccccccccc.', '.cccccccccccccc.', 'cccccccccccccccc'],
  };
  static const _dye = {
    'r': 0xffff4d6a,
    'w': 0xffffffff,
    'k': 0xff1a1030,
    'b': 0xff4d8dff,
    'y': 0xffffd24a,
    'Y': 0xffe09a1e,
    'g': 0xff5ce08a,
    'G': 0xff2f9a5c,
    'n': 0xff7a4526,
    'N': 0xffb06a35,
    'c': 0xff6b4bb5,
    'K': 0xff2a0f3c,
    'R': 0xffff4fa3,
    'D': 0xffc02a7a,
    'W': 0xffffffff,
  };
  static const _type = <String, List<String>>{
    'A': ['.##.', '#..#', '####', '#..#', '#..#'],
    'C': ['.###', '#...', '#...', '#...', '.###'],
    'E': ['####', '#...', '###.', '#...', '####'],
    'I': ['###', '.#.', '.#.', '.#.', '###'],
    'N': ['#..#', '##.#', '#.##', '#..#', '#..#'],
    'O': ['.##.', '#..#', '#..#', '#..#', '.##.'],
    'P': ['###.', '#..#', '###.', '#...', '#...'],
    'R': ['###.', '#..#', '###.', '#.#.', '#..#'],
    'S': ['.###', '#...', '.##.', '...#', '###.'],
    'T': ['###', '.#.', '.#.', '.#.', '.#.'],
    'U': ['#..#', '#..#', '#..#', '#..#', '.##.'],
    '1': ['.#.', '##.', '.#.', '.#.', '###'],
    '0': ['.##.', '#..#', '#..#', '#..#', '.##.'],
    '3': ['###.', '...#', '.##.', '...#', '###.'],
    ' ': ['..', '..', '..', '..', '..'],
  };

  void _bits(List<String> rows, double x, double y, double p, [int? color]) {
    final paths = <int, Path>{};
    for (int j = 0; j < rows.length; j++) {
      for (int i = 0; i < rows[j].length; i++) {
        final bit = rows[j][i];
        if (bit == '.') continue;
        (paths[color ?? _dye[bit]!] ??= Path()).addRect(Rect.fromLTWH(x + i * p, y + j * p, p, p));
      }
    }
    for (final MapEntry(:key, :value) in paths.entries) {
      c.drawPath(value, pen(key));
    }
  }

  double _typed(String text, double x, double y, double p, int color, {bool draw = true}) {
    var at = x;
    for (final letter in text.split('')) {
      final rows = _type[letter]!;
      if (draw) _bits(rows, at, y, p, color);
      at += (rows.first.length + 1) * p;
    }
    return at - x - p;
  }

  void _insertCoin() {
    const p = 3.0;
    double grid(double v) => (v / p).floor() * p;
    still(200, () {
      const bands = [0xff120a2e, 0xff1b0f42, 0xff291558, 0xff411c6e, 0xff662582, 0xff96318c, 0xffd1478a, 0xffff7a7a];
      for (int i = 0; i < bands.length; i++) {
        box(0, i * 15.0, end, 150, bands[i]);
        // Dithered where two bands meet.
        final checks = Path();
        for (double x = 0; x < end; x += p * 2) {
          checks.addRect(Rect.fromLTWH(x + (i.isOdd ? p : 0), i * 15.0 - p, p, p));
        }
        if (i > 0) c.drawPath(checks, pen(bands[i]));
      }
      final sun = Offset(grid(mid + 96 * fit), 81);
      for (int j = -13; j <= 13; j++) {
        final half = grid(sqrt(max(0, 13.5 * 13.5 - j * j)) * p);
        if (j > 1 && (j - 1) % 3 == 0) continue;
        box(
          sun.dx - half,
          sun.dy + j * p,
          half * 2,
          p,
          j < -3
              ? 0xfffff0a8
              : j < 5
              ? 0xffffd24a
              : 0xffff9a4a,
        );
      }
      for (final (seed, height, step, color, cap) in [
        (3, 60.0, 78.0, 0xff4a2472, 0xffc9b0ff),
        (8, 36.0, 51.0, 0xff2c1650, 0),
      ]) {
        final rock = Path(), snow = Path();
        for (double x = 0; x < end; x += p) {
          final i = (x / step).floor(), along = (x % step) / step, top = height * (.6 + .4 * any(i + 5, seed));
          final h = grid(top * (1 - (along * 2 - 1).abs())) + 12;
          rock.addRect(Rect.fromLTWH(x, 132 - h, p + .5, h));
          if (cap != 0 && h > height * .62) snow.addRect(Rect.fromLTWH(x, 132 - h, p, p * (2 + (x ~/ p) % 2)));
        }
        c.drawPath(rock, pen(color)..isAntiAlias = false);
        c.drawPath(snow, pen(cap));
      }
      for (int i = 0; i < end / 130; i++) {
        _bits(_sprites['cloud']!, grid(end * any(i, 4)), grid(18 + 36 * any(i, 6)), p);
      }
      // Ground and a few ledges.
      box(0, 132, end, 18, 0xff8a4a2c);
      box(0, 132, end, p, 0xff7de06a);
      box(0, 135, end, p, 0xff3fa04a);
      box(0, 144, end, 1, 0xff5c2e1c);
      for (double x = 0; x < end; x += p * 6) {
        box(x + p * ((x ~/ (p * 6)).isEven ? 2 : 4), 135, p, p, 0xff7de06a);
        box(x + p * ((x ~/ (p * 6)).isEven ? 1 : 4), 139, p, p, 0xff5c2e1c);
        box(x + p * 3, 145, 1, 5, 0xff5c2e1c);
      }
      for (final (at, y, blocks) in _ledges) {
        for (int i = 0; i < blocks; i++) {
          final x = grid(end * at) + i * 12;
          box(x, y, 12, 12, 0xff1a1030);
          box(x, y, 11, 11, 0xffd9813c);
          box(x, y, 11, 2, 0xffffc07a);
          box(x, y, 2, 11, 0xffffc07a);
          box(x + 4, y + 4, 4, 4, 0xffa3552a);
        }
      }
      _bits(_sprites['chest']!, grid(end * .93), 108, p);
      // Lives and score.
      for (int i = 0; i < 3; i++) {
        _bits(_sprites['heart']!, grid(end * .045) + i * 24, 12, p);
      }
      final score = end < 560 ? '01300' : '1UP 01300', wide = _typed(score, 0, 0, p, 0, draw: false);
      _typed(score, grid(end - wide - end * .045), 12, p, 0xffffffff);
    });
    final step = (time * 8).floor();
    for (int i = 0; i < end / 7; i++) {
      final x = grid(end * any(i, 1)), y = grid(70 * any(i, 3));
      if ((i + step) % 9 != 0) box(x, y, i % 7 == 0 ? p : 1.5, i % 7 == 0 ? p : 1.5, 0xccffffff);
    }
    // The fleet marches a step at a time, there and back.
    final march = const [0, 1, 2, 3, 4, 3, 2, 1][step % 8] * p;
    final columns = end < 560 ? 3 : 7, left = grid(mid - columns * 21 - (end < 560 ? 36 : 60));
    for (int row = 0; row < 2; row++) {
      for (int i = 0; i < columns; i++) {
        final art = _sprites[row == 0 ? 'eye' : 'moth']!;
        final color = row == 0 ? 0xffff7ad9 : 0xff6bf0ff;
        final x = left + i * 42 + march, y = 9.0 + row * 30 + (step.isEven ? 0 : p);
        sprite(210 + row, x, y, const Rect.fromLTRB(0, 0, 36, 27), () => _bits(art, 0, 0, p, color));
      }
    }
    final hop = p * const [0, 2, 3, 3, 2, 0, 0, 0][step % 8];
    final hero = grid(end * _ledges.first.$1) + 9;
    sprite(
      220,
      hero,
      _ledges.first.$2 - 36 - hop,
      const Rect.fromLTRB(0, 0, 24, 36),
      () => _bits(_sprites['hero']!, 0, 0, p),
    );
    final shot = (time * 2) % 1;
    box(hero + 12, _ledges.first.$2 - 42 - grid(shot * 60), p, p * 3, 0xffffd24a);
    for (final (at, y, blocks) in _ledges.skip(1)) {
      for (int i = 0; i < blocks; i += 2) {
        final turn = (step + i) % 4;
        final wide = const [1.0, .6, .2, .6][turn];
        place(grid(end * at) + i * 12 + 6, y - 21 - (turn == 2 ? p : 0), 1, () {
          c.scale(wide, 1);
          c.scale(.75);
          sprite(221, 0, 0, const Rect.fromLTRB(-12, 0, 12, 24), () => _bits(_sprites['coin']!, -12, 0, p));
        });
      }
    }
    for (final (i, at) in const [.34, .56, .8].indexed) {
      final squash = (step + i).isEven;
      place(grid(end * at) + march * (i.isEven ? 1 : -1), 132, 1, () {
        if (squash) c.scale(1.08, .86);
        sprite(222, 0, 0, const Rect.fromLTRB(-15, -21, 15, 0), () => _bits(_sprites['slime']!, -15, -21, p));
      });
    }
    if (step % 4 != 3) {
      final size = end < 560 ? 2.0 : 3.0;
      final wide = _typed('INSERT COIN', 0, 0, size, 0, draw: false), x = grid(mid - wide / 2 + (end < 560 ? 0 : 20));
      box(x - 9, 90, wide + 18, size * 5 + 12, 0xffffd24a);
      box(x - 12, 93, wide + 24, size * 5 + 6, 0xffffd24a);
      box(x - 9, 93, wide + 18, size * 5 + 6, 0xff1a1030);
      _typed('INSERT COIN', x, 96, size, 0xffffd24a);
    }
  }

  List<(double, double, int)> get _ledges => end < 560
      ? const [(.31, 99.0, 4), (.47, 75.0, 3), (.84, 72.0, 4)]
      : const [(.31, 99.0, 4), (.44, 81.0, 3), (.76, 90.0, 5), (.87, 66.0, 3)];

  // ---- The train ----

  void _puff(double x, double y, double s, int color, int light) {
    for (final (dx, dy, r) in [
      (-44.0, 6.0, 15.0),
      (-24.0, -6.0, 21.0),
      (2.0, -14.0, 26.0),
      (29.0, -5.0, 20.0),
      (50.0, 6.0, 13.0),
    ]) {
      disc(x + dx * s, y + dy * s, r * s, color);
      c.save();
      c.clipRect(Rect.fromLTRB(x + (dx - r) * s, y + (dy - r) * s, x + (dx + r) * s, y + dy * s));
      disc(x + (dx + 2) * s, y + (dy - 2) * s, r * s * .82, light);
      c.restore();
    }
    c.drawRRect(
      RRect.fromRectAndRadius(Rect.fromLTWH(x - 70 * s, y + 4 * s, 146 * s, 17 * s), Radius.circular(8.5 * s)),
      pen(color),
    );
  }

  void _carriages(double from, bool glass) {
    for (int i = 0; i * 118 < end - from + 118; i++) {
      final x = from + i * 118.0;
      final body = i == 0
          ? (Path()
              ..moveTo(x + 22, 74)
              ..lineTo(x + 114, 74)
              ..lineTo(x + 114, 106)
              ..lineTo(x + 2, 106)
              ..quadraticBezierTo(x + 2, 82, x + 22, 74)
              ..close())
          : (Path()..addRRect(RRect.fromRectAndRadius(Rect.fromLTRB(x, 74, x + 114, 106), const Radius.circular(3))));
      if (!glass) {
        c.drawPath(body, pen(0xff2a1738));
        box(x + (i == 0 ? 20 : 2), 74, i == 0 ? 92 : 110, 3, 0xff6b3a5e);
        box(x + 4, 99, 109, 3, 0xffff7f6a);
        box(x + 114, 80, 4, 24, 0xff170d22);
        for (final wheel in [20.0, 34.0, 82.0, 96.0]) {
          disc(x + wheel, 107, 4, 0xff170d22);
        }
        box(x + 40, 69, 32, 5, 0xff1d1029);
        continue;
      }
      if (i == 0) poly(0xfffff0b8, [x + 9, 91, x + 17, 80, x + 25, 80, x + 25, 91]);
      for (int j = i == 0 ? 1 : 0; j < 5; j++) {
        final w = x + 8 + j * 21;
        if (j == 2) {
          box(w, 79, 13, 23, 0xffffd58a);
          line(w + 6.5, 79, w + 6.5, 102, 0xff2a1738, 1);
          continue;
        }
        box(w, 80, 16, 12, any(i * 5 + j, 3) > .16 ? 0xffffe7a6 : 0xff7a4a68);
        // Someone going home.
        if (any(i * 5 + j, 7) > .5) {
          disc(w + 6 + 4 * any(j, 2), 86, 2.4, 0xff4a2745);
          box(w + 3 + 4 * any(j, 2), 88.4, 6, 3.6, 0xff4a2745);
        }
      }
    }
  }

  void _lastTrain() {
    final from = end * (end < 560 ? .3 : .34);
    still(200, () {
      c.drawRect(
        Rect.fromLTRB(0, 0, end, 112),
        pen(0xffffffff)
          ..shader = const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xff241447), Color(0xff6a2f72), Color(0xffd8607a), Color(0xffffb27a), Color(0xffffe0a0)],
            stops: [0, .32, .62, .86, 1],
          ).createShader(Rect.fromLTRB(0, 0, end, 112)),
      );
      glow(end * .24, 108, 150, 0xccffe9b0);
      disc(end * .24, 104, 23, 0xfffff4cf);
      _puff(end * .52, 62, 1.35, 0xffb04f7a, 0xffe07f8a);
      _puff(end * .86, 58, 1.7, 0xff964574, 0xffd56f86);
      if (end > 560) _puff(end * .08, 70, 1.2, 0xffbc5a7c, 0xfff0958c);
      if (end > 560) _puff(end * .68, 74, 1, 0xffc9627c, 0xffff9f8a);
      crescent(end * (end < 560 ? .3 : .655), 24, 9, .45, 0xfffff0cf);
      peaks(112, 22, 74, 4, 0xff7a3a6e, 0xff914a78);
      box(0, 111, end, 40, 0xffd8707e);
      c.drawRect(
        Rect.fromLTRB(0, 111, end, 150),
        pen(0xffffffff)
          ..shader = const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xffffc48c), Color(0xffc75d7a), Color(0xff51295f)],
          ).createShader(Rect.fromLTRB(0, 111, end, 150)),
      );
      for (int i = 0; i < 9; i++) {
        final w = 34.0 - i * 2.4;
        line(end * .24 - w, 114 + i * 4, end * .24 + w, 114 + i * 4, 0xbbfff4cf, 1.6);
      }
    });
    stars((end / 14).round(), 0xccfff0dc);
    // The train and all it's mirrored in, swaying a little on its line.
    c.save();
    c.translate(3 * sin(phase), 0);
    still(201, () {
      c.save();
      c.translate(0, 222);
      c.scale(1, -1);
      _carriages(from, false);
      _carriages(from, true);
      c.restore();
      // Broken up by the ripples, only where the train is mirrored.
      for (int i = 0; i < 7; i++) {
        box(from + 2, 114 + i * 5.6, end, 2 + i * .35, 0x99c75d7a);
      }
      box(from + 2, 112, end, 38, 0x55c75d7a);
    }, slide: 4);
    still(202, () {
      _carriages(from, false);
      _carriages(from, true);
      poly(0x66fff0b8, [from + 3, 97, from - 130, 88, from - 130, 111, from + 3, 101]);
      glow(from + 4, 99, 22, 0xeefff4cf);
    }, slide: 4);
    c.restore();
    still(203, () {
      box(0, 110, end, 2.4, 0xff2a1738);
      for (double x = 6; x < end; x += 26) {
        box(x, 112, 2.6, 8, 0xff2a1738);
      }
      // Poles and their wires, near enough to pass in front.
      final gap = end < 560 ? 150.0 : 172.0;
      for (double x = gap * .3; x < end + gap; x += gap) {
        box(x - 1.6, 30, 3.2, 112, 0xff1d1029);
        box(x - 13, 36, 26, 2.4, 0xff1d1029);
        box(x - 10, 45, 20, 2, 0xff1d1029);
        for (final (dx, y) in [(-12.0, 34.0), (12.0, 34.0), (-9.0, 43.0), (9.0, 43.0)]) {
          disc(x + dx, y, 1.8, 0xff1d1029);
          c.drawPath(
            Path()
              ..moveTo(x + dx - gap, y)
              ..quadraticBezierTo(x + dx - gap / 2, y + 17, x + dx, y),
            pen(0xff1d1029, .8),
          );
        }
        line(x - 14, 143, x + 14, 143, 0x88ffe0a0, 1);
      }
    });
    for (int i = 0; i * 31 < end; i++) {
      final x = i * 31.0 + 9 * sin(phase + i * 2);
      line(x, 118 + i * 13 % 30, x + 20, 118 + i * 13 % 30, 0x66ffe9c0, 1);
    }
    for (int i = 0; i < 5; i++) {
      final x = end * .4 + i * 15 + 7 * sin(phase + i * .3),
          y = 34 + (i - 2).abs() * 5 + 2 * cos(phase + i),
          flap = 2.4 * sin(phase * 3 + i);
      c.drawPath(
        Path()
          ..moveTo(x - 5, y - flap)
          ..quadraticBezierTo(x - 2, y - 2, x, y)
          ..quadraticBezierTo(x + 2, y - 2, x + 5, y - flap),
        pen(0xff2a1738, 1.2),
      );
    }
  }

  // ---- The plan ----

  void _sitePlan() {
    const line1 = 0xffcfe8ff, thin = 0x668fd0ff, red = 0xffff6b6b, blue = 0xff6be0ff;
    // Drawn 640 wide, round the middle of the banner; the grid goes on past it.
    final s = end < 560 ? min(.72, end / 672) : 1.0, left = end < 560 ? (end - 652 * s) / 2 : mid - 300;
    void sheet(void Function() art) => place(left, 75, s, art, fromY: 75);
    still(200, () {
      sky(const [Color(0xff0a2a4e), Color(0xff0c3460), Color(0xff0a2747)]);
      glow(mid, 70, 260, 0x552f7fc4);
      for (double x = 0; x < end; x += 10) {
        line(x, 0, x, 150, (x ~/ 10) % 5 == 0 ? 0x338fd0ff : 0x188fd0ff, .7);
      }
      for (double y = 5; y < 150; y += 10) {
        line(0, y, end, y, ((y - 5) ~/ 10) % 5 == 0 ? 0x338fd0ff : 0x188fd0ff, .7);
      }
      for (int i = 0; i * 50 < end; i++) {
        line(i * 50.0, 0, i * 50.0, 5, line1, 1);
        line(i * 50.0 + 25, 0, i * 50.0 + 25, 3, line1, .8);
      }
      sheet(() {
        // Rooms: hatched blocks nobody can walk through, then the walls.
        const blocks = [
          [96.0, 20.0, 190.0, 20.0, 190.0, 58.0, 150.0, 58.0, 150.0, 48.0, 96.0, 48.0],
          [226.0, 14.0, 330.0, 14.0, 330.0, 50.0, 226.0, 50.0],
          [96.0, 84.0, 168.0, 84.0, 168.0, 104.0, 206.0, 104.0, 206.0, 134.0, 96.0, 134.0],
          [246.0, 84.0, 318.0, 84.0, 318.0, 112.0, 246.0, 112.0],
          [366.0, 14.0, 398.0, 14.0, 398.0, 60.0, 366.0, 60.0],
          [358.0, 92.0, 430.0, 92.0, 430.0, 136.0, 358.0, 136.0],
          [520.0, 22.0, 560.0, 22.0, 560.0, 62.0, 506.0, 62.0, 506.0, 48.0, 520.0, 48.0],
          [474.0, 92.0, 556.0, 92.0, 556.0, 116.0, 474.0, 116.0],
        ];
        for (final block in blocks) {
          final path = _points(block);
          c.drawPath(path, pen(0x442f7fc4));
          c.save();
          c.clipPath(path);
          for (double x = 60; x < 700; x += 6) {
            line(x, 150, x + 70, 0, 0x55cfe8ff, .7);
          }
          c.restore();
          c.drawPath(path, pen(line1, 2.2)..strokeJoin = StrokeJoin.miter);
        }
        c.drawPath(_points([40, 6, 612, 6, 612, 144, 40, 144]), pen(line1, 2.8)..strokeJoin = StrokeJoin.miter);
        // Doors: a gap and the arc it opens through.
        for (final (x, y, a) in [
          (190.0, 58.0, 0.0),
          (330.0, 50.0, 0.0),
          (206.0, 104.0, -pi / 2),
          (430.0, 92.0, -pi / 2),
          (506.0, 62.0, pi / 2),
        ]) {
          c.drawArc(Rect.fromCircle(center: Offset(x, y), radius: 20), a, pi / 2, false, pen(thin, 1));
          final d = Offset.fromDirection(a, 20);
          line(x, y, x + d.dx, y + d.dy, line1, 1.4);
        }
        // Crates.
        for (final (x, y, r) in [
          (412.0, 18.0, 12.0),
          (412.0, 32.0, 12.0),
          (478.0, 48.0, 13.0),
          (208.0, 72.0, 10.0),
          (330.0, 70.0, 12.0),
          (70.0, 104.0, 12.0),
          (586.0, 92.0, 14.0),
        ]) {
          c.drawRect(Rect.fromLTWH(x, y, r, r), pen(line1, 1.4));
          line(x, y, x + r, y + r, line1, .9);
          line(x + r, y, x, y + r, line1, .9);
        }
        for (final (x, y, name, color) in [(454.0, 40.0, 'A', red), (284.0, 125.0, 'B', red)]) {
          disc(x, y, 17, 0xff0c3460);
          disc(x, y, 17, color & 0x33ffffff);
          disc(x, y, 17, color, 1.6);
          words(name, x, y, 21, color);
        }
        // Smoke.
        for (final (x, y) in [(346.0, 74.0), (486.0, 76.0)]) {
          for (int i = 0; i < 6; i++) {
            final p = Offset(x, y) + Offset.fromDirection(i * pi / 3, 6);
            disc(p.dx, p.dy, 7, 0x44e6f2ff);
          }
        }
        // Measures along the edge.
        line(96, 139, 206, 139, thin, 1);
        line(358, 139.6, 430, 139.6, thin, 1);
      });
      // A compass and the corner stamp.
      if (end < 560) return;
      final x = end * .965;
      disc(x, 30, 14, thin, 1);
      poly(line1, [x, 12, x + 4, 30, x, 27, x - 4, 30]);
      poly(thin, [x, 48, x + 4, 30, x, 33, x - 4, 30]);
      if (end > 700) {
        final at = end * .03;
        c.drawRect(Rect.fromLTWH(at, 14, end * .13, 44), pen(line1, 1.4));
        words('SITE PLAN', at + end * .065, 27, 13, line1, spacing: 1);
        line(at, 38, at + end * .13, 38, line1, 1);
        words('5V5 / ROUND 13', at + end * .065, 48.4, 8, 0xff8fd0ff, spacing: .6);
      }
    });
    // Two ways in, drawn out as you watch, and who's walking them.
    sheet(() {
      const routes = [
        ([54.0, 70.0, 90.0, 66.0, 208.0, 68.0, 214.0, 62.0, 346.0, 60.0, 350.0, 78.0, 410.0, 76.0, 432.0, 54.0], blue),
        ([54.0, 76.0, 88.0, 74.0, 226.0, 76.0, 230.0, 96.0, 228.0, 124.0, 262.0, 128.0], blue),
        ([600.0, 74.0, 540.0, 78.0, 456.0, 80.0, 444.0, 76.0, 440.0, 62.0], red),
      ];
      for (final (i, (points, color)) in routes.indexed) {
        final path = Path()..moveTo(points[0], points[1]);
        for (int j = 2; j < points.length - 2; j += 2) {
          path.quadraticBezierTo(
            points[j],
            points[j + 1],
            (points[j] + points[j + 2]) / 2,
            (points[j + 1] + points[j + 3]) / 2,
          );
        }
        path.lineTo(points[points.length - 2], points[points.length - 1]);
        final metric = path.computeMetrics().first;
        final shift = time * 4 % 1 * 11;
        final dashes = Path();
        for (double d = shift - 11; d < metric.length; d += 11) {
          dashes.addPath(metric.extractPath(max(0, d), min(metric.length, d + 6.4)), Offset.zero);
        }
        c.drawPath(dashes, pen(color, 2.2));
        final tip = metric.getTangentForOffset(metric.length)!;
        final d = tip.vector / tip.vector.distance, n = Offset(-d.dy, d.dx), at = tip.position + d * 4;
        poly(color, [
          at.dx,
          at.dy,
          at.dx - d.dx * 9 + n.dx * 5,
          at.dy - d.dy * 9 + n.dy * 5,
          at.dx - d.dx * 9 - n.dx * 5,
          at.dy - d.dy * 9 - n.dy * 5,
        ]);
        final walker = metric.getTangentForOffset(metric.length * (.5 - .42 * cos(phase + i)))!;
        glow(walker.position.dx, walker.position.dy, 12, (color & 0x00ffffff) | 0x88000000);
        disc(walker.position.dx, walker.position.dy, 4, 0xffffffff);
        disc(walker.position.dx, walker.position.dy, 4, color, 1.8);
      }
      for (final (x, y) in [(52.0, 58.0), (60.0, 64.0), (50.0, 84.0), (62.0, 88.0)]) {
        disc(x, y, 3, blue);
      }
      for (final (x, y) in [(602.0, 62.0), (594.0, 56.0), (600.0, 84.0), (488.0, 26.0), (312.0, 134.0)]) {
        poly(red, [x - 3, y - 3, x + 3, y - 3, x + 3, y + 3, x - 3, y + 3]);
      }
      final pulse = time * 2 % 1;
      disc(454, 40, 17 + 16 * pulse, (((1 - pulse) * 170).round() << 24) | (red & 0x00ffffff), 1.4);
    });
  }

  // ---- The deep ----

  void _jelly(double x, double y, double s, int color, int light, double shift) {
    final pump = sin(phase * 2 + shift);
    c.save();
    c.translate(x, y + 5 * sin(phase + shift));
    c.scale(s);
    c.rotate(.1 * sin(phase + shift * 2));
    glow(0, 6, 78, (color & 0x00ffffff) | 0x66000000);
    final w = 30 + 2.4 * pump, h = 32 - 2 * pump;
    // Arms first: long threads, then the frilled ones in the middle.
    for (int i = 0; i < 9; i++) {
      final from = -w * .84 + i * w * .21;
      final path = Path()..moveTo(from, 6);
      for (int j = 1; j <= 9; j++) {
        final v = 6 + j * (9.5 + 1.6 * any(i, 3));
        path.lineTo(from * (1 - j * .02) + (1.4 + j * .72) * sin(phase + shift - j * .62 + i * .5), v);
      }
      c.drawPath(path, pen((light & 0x00ffffff) | 0x88000000, 1));
    }
    for (int i = 0; i < 4; i++) {
      final from = -11 + i * 7.4;
      final a = Path()..moveTo(from, 4);
      final back = <Offset>[];
      for (int j = 1; j <= 8; j++) {
        final v = 4 + j * 7.0, u = from + (1 + j * .7) * sin(phase + shift - j * .7 + i);
        final wide = 3.4 * (1 - j / 9) * (j.isEven ? 1.3 : .7);
        a.lineTo(u - wide, v);
        back.insert(0, Offset(u + wide, v));
      }
      for (final p in back) {
        a.lineTo(p.dx, p.dy);
      }
      c.drawPath(a..close(), pen((light & 0x00ffffff) | 0xaa000000));
    }
    final bell = Path()
      ..moveTo(-w, 6)
      ..cubicTo(-w, -h * .9, -w * .5, -h, 0, -h)
      ..cubicTo(w * .5, -h, w, -h * .9, w, 6);
    for (int i = 0; i < 6; i++) {
      final from = w - i * w / 3;
      bell.quadraticBezierTo(from - w / 6, 12 + pump, from - w / 3, 6);
    }
    c.drawPath(
      bell..close(),
      pen(0xffffffff)
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color((light & 0x00ffffff) | 0xee000000), Color((color & 0x00ffffff) | 0xaa000000)],
        ).createShader(Rect.fromLTRB(-w, -h, w, 10)),
    );
    c.drawPath(bell, pen((light & 0x00ffffff) | 0xcc000000, 1.2));
    for (final k in [-.62, -.22, .22, .62]) {
      c.drawPath(
        Path()
          ..moveTo(k * w, 5)
          ..quadraticBezierTo(k * w * 1.05, -h * .5, k * w * .3, -h * .84),
        pen(0x66ffffff, 1.1),
      );
    }
    for (int i = 0; i < 4; i++) {
      c.drawOval(
        Rect.fromCenter(center: Offset(-12 + i * 8, -10 - (i == 1 || i == 2 ? 3 : 0)), width: 6.4, height: 8.4),
        pen((color & 0x00ffffff) | 0xcc000000),
      );
    }
    c.drawOval(Rect.fromCenter(center: Offset(-w * .42, -h * .58), width: 11, height: 6), pen(0xaaffffff));
    c.restore();
  }

  void _jellyDrift() {
    still(200, () {
      sky(const [Color(0xff1463b0), Color(0xff13307e), Color(0xff080f38)]);
      for (int i = 0; i < 9; i++) {
        final x = end * (.02 + i * .125) + 20 * any(i, 3), w = 16 + 34 * any(i, 5), lean = (i - 4) * 9.0;
        c.drawPath(
          _points([x, -4, x + w, -4, x + w * 1.8 + lean, 132, x - w * .5 + lean, 132]),
          pen(0xffffffff)
            ..shader = const LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0x667fe0ff), Color(0x007fe0ff)],
            ).createShader(Rect.fromLTRB(0, 0, end, 132)),
        );
      }
      land(126, 12, 1, 0xff0c1a55);
      land(138, 9, 4, 0xff0a1444);
    });
    // A shoal passing behind.
    for (int i = 0; i < end / 22; i++) {
      final t = i / (end / 22),
          x = end * (.1 + .55 * t) + 12 * sin(phase + i),
          y = 34 + 26 * sin(t * 5 + 1) + 14 * (any(i, 4) - .5) + 2 * sin(phase * 2 + i);
      final wag = 1.6 * sin(phase * 4 + i);
      poly(0x998fc8ff, [
        x - 5,
        y,
        x,
        y - 2.2,
        x + 5,
        y,
        x + 9,
        y - 2.6 + wag,
        x + 9,
        y + 2.6 + wag,
        x + 5,
        y,
        x,
        y + 2.2,
      ]);
    }
    const kinds = [(0xffb04dff, 0xffffc2f4), (0xff2f9dff, 0xffb8f4ff), (0xffff5fa8, 0xffffd6e2)];
    for (final (x, y, s, kind)
        in end < 560
            ? const [(.44, 40.0, .5, 1), (.86, 34.0, .6, 2), (.65, 48.0, 1.05, 0)]
            : const [
                (.08, 40.0, .5, 1),
                (.27, 30.0, .42, 2),
                (.2, 62.0, .62, 0),
                (.96, 40.0, .5, 2),
                (.83, 28.0, .44, 0),
                (.41, 52.0, .84, 1),
                (.76, 54.0, .9, 2),
                (.59, 44.0, 1.18, 0),
              ]) {
      _jelly(end * x, y, s, kinds[kind].$1, kinds[kind].$2, x * 20);
    }
    still(201, () {
      // Reef along the bottom.
      for (int i = 0; i * 21 < end; i++) {
        final x = i * 21.0 + 10 * any(i, 2), h = 12 + 26 * any(i, 6);
        final color = const [0xff2a1c6b, 0xff4b2380, 0xff123a78, 0xff6b2a7a][i % 4];
        switch (i % 3) {
          case 0:
            for (int j = -2; j <= 2; j++) {
              _twig(x, 152, -pi / 2 + j * .3, h * .5, 4, color, i + j + 3);
            }
          case 1:
            c.drawArc(Rect.fromCircle(center: Offset(x, 152), radius: h * .7), pi, pi, true, pen(color));
            for (int j = 0; j < 4; j++) {
              disc(x - h * .4 + j * h * .27, 150 - h * .3, 1.4, 0x66ffffff);
            }
          default:
            for (int j = 0; j < 4; j++) {
              _blade(x + j * 4, 154, h + 10 * any(j, i), 8 * (any(i + j, 1) - .5), 2.4, color);
            }
        }
      }
      fade(150, 116, 0x88060b2c);
    }, top: 100);
    for (int i = 0; i < end / 26; i++) {
      final t = (time + i * .618) % 1, x = end * any(i, 8) + 5 * sin(phase * 2 + i), r = .9 + 2.2 * any(i, 5);
      final alpha = (200 * sin(t * pi)).round() << 24;
      disc(x, 150 * (1 - t), r, alpha | 0x00c8f4ff, .8);
      disc(x - r * .3, 150 * (1 - t) - r * .3, r * .25, alpha | 0x00ffffff);
    }
  }
}
