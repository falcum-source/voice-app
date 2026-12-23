part of 'card_styles.dart';

/// Shapes written as in an SVG path (M, L, H, V, C, S, Q, T and Z, small letters for steps from where it is), kept
/// for the next frame.
final _shapes = <String, Path>{};
final _shapePieces = RegExp(r'([A-Za-z])|(-?(?:\d+\.?\d*|\.\d+))');

Path _shapeOf(String text) => _shapes[text] ??= _readShape(text);

Path _readShape(String text) {
  final path = Path();
  final pieces = _shapePieces.allMatches(text).map((m) => m[0]!).toList();
  double x = 0, y = 0, startX = 0, startY = 0, handleX = 0, handleY = 0;
  String command = 'M';
  int at = 0;
  double next() => double.parse(pieces[at++]);
  while (at < pieces.length) {
    final letter = pieces[at];
    final fresh = letter.codeUnitAt(0) >= 65;
    if (fresh) {
      command = letter;
      at++;
    }
    final kind = command.toUpperCase(), steps = command != kind;
    final fromX = steps ? x : 0.0, fromY = steps ? y : 0.0;
    double u() => fromX + next();
    double v() => fromY + next();
    switch (kind) {
      case 'M':
        x = u();
        y = v();
        path.moveTo(x, y);
        (startX, startY) = (x, y);
        command = steps ? 'l' : 'L';
      case 'L':
        x = u();
        y = v();
        path.lineTo(x, y);
      case 'H':
        x = u();
        path.lineTo(x, y);
      case 'V':
        y = v();
        path.lineTo(x, y);
      case 'C' || 'S':
        final a = kind == 'C' ? u() : 2 * x - handleX, b = kind == 'C' ? v() : 2 * y - handleY;
        final e = u(), f = v();
        x = u();
        y = v();
        path.cubicTo(a, b, e, f, x, y);
        (handleX, handleY) = (e, f);
        continue;
      case 'Q' || 'T':
        final a = kind == 'Q' ? u() : 2 * x - handleX, b = kind == 'Q' ? v() : 2 * y - handleY;
        x = u();
        y = v();
        path.quadraticBezierTo(a, b, x, y);
        (handleX, handleY) = (a, b);
        continue;
      default:
        path.close();
        (x, y) = (startX, startY);
    }
    (handleX, handleY) = (x, y);
  }
  return path;
}

/// What stands on the banners: each thing drawn round its own origin, some 45 units to each side.
extension _Props on _BannerArt {
  /// The shape [text] says (see [_shapeOf]), filled, or its outline [stroke] wide.
  void shape(int color, String text, [double stroke = 0]) => c.drawPath(_shapeOf(text), pen(color, stroke));

  void oval(double x, double y, double rx, double ry, int color, [double stroke = 0]) =>
      c.drawOval(Rect.fromCenter(center: Offset(x, y), width: rx * 2, height: ry * 2), pen(color, stroke));

  void round(double x, double y, double w, double h, double r, int color, [double stroke = 0]) => c.drawRRect(
    RRect.fromRectAndRadius(Rect.fromLTWH(x, y, w, h), Radius.circular(r)),
    pen(color, stroke),
  );

  void arc(double x, double y, double r, double from, double sweep, int color, double width) =>
      c.drawArc(Rect.fromCircle(center: Offset(x, y), radius: r), from, sweep, false, pen(color, width));

  /// [art] and its mirror image over the line x = 0.
  void twice(void Function() art) {
    art();
    c.save();
    c.scale(-1, 1);
    art();
    c.restore();
  }

  /// [art] [n] times round the origin.
  void ring(int n, void Function(int i) art, [double turn = 0]) {
    for (int i = 0; i < n; i++) {
      c.save();
      c.rotate(turn + i * 2 * pi / n);
      art(i);
      c.restore();
    }
  }

  /// [art], which doesn't move by itself, drawn round its origin and stood at ([x], [y]). Kept as picture [part].
  void stand(int part, double x, double y, double s, void Function() art, {double turn = 0, double r = 72}) =>
      place(x, y, s, () => still(part, art, at: Rect.fromLTRB(-r, -r, r, r)), turn: turn);

  /// Light from [a] at the top left to [b] at the bottom right over [area], for the next [shape] or path.
  void shaded(Path path, Rect area, List<int> colors, {Alignment begin = Alignment.topLeft, Alignment end = Alignment.bottomRight}) =>
      c.drawPath(
        path,
        pen(0xffffffff)
          ..shader = LinearGradient(begin: begin, end: end, colors: [for (final color in colors) Color(color)]).createShader(area),
      );

  /// A gleam that comes and goes, [n] times a loop.
  void gleam(double x, double y, double r, int color, {int n = 2, double shift = 0}) {
    final on = pow(.5 + .5 * sin(phase * n + shift), 3).toDouble();
    if (on < .02) return;
    glow(x, y, r * 1.7 * on, _thin(color, .5 * on));
    c.drawPath(spark(x, y, r * on, waist: .16), pen(color));
  }

  /// Snow, petals or sparks on their way down (or up), [n] of them over the whole banner.
  void falling(int n, int color, {double size = 1.6, int speed = 1, bool up = false, double sway = 10}) {
    final path = Path();
    for (int i = 0; i < n; i++) {
      final t = (time * speed + _strewn(i, 71)) % 1, r = size * (.5 + .8 * _strewn(i, 72));
      final x = end * _strewn(i, 73) + sway * sin(phase + i * 1.7), y = -6 + 162 * (up ? 1 - t : t);
      path.addOval(Rect.fromCircle(center: Offset(x, y), radius: r));
    }
    c.drawPath(path, pen(color));
  }

  // ---- What stands on the banners of the first card styles ----

  void _cabin(int wood, int dark, int lamp) {
    shape(dark, 'M-44 40V4H20V40Z');
    shape(wood, 'M20 40V4L36-16L48 4V40Z');
    for (int i = 0; i < 5; i++) {
      line(-44, 9.0 + i * 7, 20, 9.0 + i * 7, _mix(dark, 0xff000000, .3), 1);
    }
    shape(_mix(wood, 0xffffffff, .12), 'M-52 6L-32-22H38L18 6Z');
    shape(_mix(dark, 0xff000000, .4), 'M38-22L56 6H50L36-15L20 6H18Z');
    box(-26, -36, 9, 18, dark);
    for (final x in [-34.0, -6.0]) {
      box(x, 14, 14, 13, lamp);
      line(x + 7, 14, x + 7, 27, dark, 1.4);
      line(x, 20.5, x + 14, 20.5, dark, 1.4);
    }
    box(29, 18, 11, 22, lamp);
    box(31, 20, 7, 20, _mix(dark, 0xff000000, .3));
  }

  void _whaleTail(int body, int light) {
    shape(body, 'M-9 48C-10 26-7 10-3-2C-10-16-26-24-44-24C-34-34-14-34 0-18C14-34 34-34 44-24C26-24 10-16 3-2C7 10 10 26 9 48Z');
    shape(light, 'M-44-24C-34-34-14-34 0-18C-12-26-28-28-44-24Z');
    shape(light, 'M-3-2C-7 10-9 26-9 48H-3C-4 28-3 12 0 0Z');
  }

  void _palm(double lean, int color, int leaf) {
    c.drawPath(
      Path()
        ..moveTo(-3, 50)
        ..quadraticBezierTo(-2 + lean * .2, 10, lean, -22)
        ..lineTo(lean + 3, -21)
        ..quadraticBezierTo(4 + lean * .2, 12, 4, 50)
        ..close(),
      pen(color),
    );
    for (int i = 0; i < 7; i++) {
      final a = -pi + i * pi / 6 + .07 * sin(phase + i), l = 30.0 + 5 * (i % 2);
      final tip = Offset(lean + cos(a) * l, -22 + sin(a) * l * .55 + 10);
      c.drawPath(
        Path()
          ..moveTo(lean, -22)
          ..quadraticBezierTo(lean + cos(a) * l * .5, -36 + sin(a) * l * .5, tip.dx, tip.dy)
          ..quadraticBezierTo(lean + cos(a) * l * .5, -27 + sin(a) * l * .4, lean, -19)
          ..close(),
        pen(leaf),
      );
    }
    disc(lean - 2, -19, 3, color);
    disc(lean + 4, -18, 3, color);
  }

  void _paperLantern(int color, int light, int ink) {
    oval(0, 0, 21, 25, color);
    oval(-3, 0, 12, 24, _mix(color, light, .5));
    for (int i = -2; i <= 2; i++) {
      final y = i * 9.0, w = 21 * sqrt(1 - (y / 25) * (y / 25));
      line(-w, y, w, y, _thin(ink, .35), 1);
    }
    box(-9, -28, 18, 5, ink);
    box(-9, 23, 18, 5, ink);
    line(0, -44, 0, -28, ink, 1.4);
    for (int i = -1; i <= 1; i++) {
      line(i * 3, 28, i * 3.4, 42, color, 1.6);
    }
  }

  void _ingot(double x, double y, int a, int b, int d) => place(x, y, 1, () {
    shape(b, 'M-22 10L-16-8H16L22 10Z');
    shape(a, 'M-16-8L-10-14H22L16-8Z');
    shape(d, 'M16-8L22-14L28 4L22 10Z');
    shape(_mix(b, d, .3), 'M-14 5L-10-4H10L14 5Z');
  });

  void _goldCrown(int a, int b, int jewel) {
    shape(b, 'M-30 22L-36-14L-18 2L0-26L18 2L36-14L30 22Z');
    shape(a, 'M-30 22L-36-14L-18 2L0-26V22Z');
    box(-30, 18, 60, 9, b);
    box(-30, 18, 30, 9, a);
    for (final (x, y) in [(-36.0, -16.0), (0.0, -29.0), (36.0, -16.0)]) {
      disc(x, y, 4.4, jewel);
    }
    for (int i = -2; i <= 2; i++) {
      disc(i * 11.0, 22.5, 2.6, i.isEven ? jewel : 0xffffffff);
    }
  }

  void _discRainbow() {
    const rainbow = [0xffff6f9f, 0xffffc36b, 0xfff7ff8f, 0xff6bffb8, 0xff6bc7ff, 0xffb98bff];
    disc(0, 0, 42, 0xffcfd6ea);
    c.drawCircle(
      Offset.zero,
      42,
      pen(0xffffffff)
        ..shader = SweepGradient(
          colors: [for (int i = 0; i < 13; i++) Color(i.isEven ? _thin(0xffffffff, .1) : rainbow[i ~/ 2 % 6])],
        ).createShader(Rect.fromCircle(center: Offset.zero, radius: 42)),
    );
    for (final r in [38.0, 30.0, 22.0]) {
      disc(0, 0, r, 0x44ffffff, .7);
    }
    disc(0, 0, 14, 0xffe9edf8);
    disc(0, 0, 14, 0x883a3a55, 1);
    disc(0, 0, 6, 0xff14121f);
  }

  void _campfire(int a, int b) {
    for (final (h, color, k) in [(56.0, a, 1.0), (40.0, b, .7), (24.0, 0xfffff3c4, .42)]) {
      final sway = 5 * sin(phase * 3 + h), w = 24 * k;
      c.drawPath(
        Path()
          ..moveTo(-w, 24)
          ..cubicTo(-w * 1.3, 8, -w * .5, 0, -w * .55, 24 - h * .7)
          ..cubicTo(-w * .1, 24 - h * .6, sway * .4, 24 - h * .8, sway, 24 - h)
          ..cubicTo(w * .3, 24 - h * .6, w * .7, 24 - h * .7, w * .65, 24 - h * .5)
          ..cubicTo(w * 1.3, 6, w * 1.2, 14, w, 24)
          ..close(),
        pen(color),
      );
    }
    for (final turn in [-.32, .32]) {
      c.save();
      c.translate(0, 28);
      c.rotate(turn);
      round(-32, -4, 64, 9, 4, 0xff3a2016);
      disc(turn > 0 ? 31 : -31, .5, 4.4, 0xffb0794a);
      c.restore();
    }
  }

  void _bauble(double x, double y, double r, int color, int light) {
    line(x, y - r - 60, x, y - r, 0xaaffffff, .8);
    box(x - 3.4, y - r - 5, 6.8, 6, 0xffd9b25a);
    disc(x, y, r, color);
    c.drawPath(
      Path.combine(
        PathOperation.difference,
        Path()..addOval(Rect.fromCircle(center: Offset(x, y), radius: r)),
        Path()..addOval(Rect.fromCircle(center: Offset(x - r * .24, y - r * .2), radius: r * .96)),
      ),
      pen(_mix(color, 0xff000000, .3)),
    );
    for (int i = -1; i <= 1; i++) {
      final w = sqrt(r * r - pow(r * .26 * i, 2)) * .96;
      line(x - w, y + r * .26 * i, x + w, y + r * .26 * i, light, i == 0 ? 3 : 1.2);
    }
    oval(x - r * .4, y - r * .46, r * .2, r * .13, 0xddffffff);
  }

  void _gift(int paper, int ribbon) {
    box(-24, -4, 48, 34, paper);
    box(2, -4, 22, 34, _mix(paper, 0xff000000, .2));
    box(-27, -14, 54, 12, _mix(paper, 0xffffffff, .14));
    box(-5, -14, 10, 44, ribbon);
    twice(() => shape(ribbon, 'M0-14C6-32 26-34 25-23C24-16 10-13 0-14ZM5-16C12-17 20-19 20-24C19-28 9-24 5-16Z'));
  }

  void _candyCane(int red) {
    final path = _shapeOf('M-6 44V-14C-6-34 22-34 22-14V-6');
    c.drawPath(path, pen(0xffffffff, 12));
    final metric = path.computeMetrics().first;
    for (double at = 4; at < metric.length; at += 15) {
      c.drawPath(metric.extractPath(at, at + 7), pen(red, 12)..strokeCap = StrokeCap.butt);
    }
    ink.strokeCap = StrokeCap.round;
  }

  void _gingerHouse() {
    const cookie = 0xffb56f3c, dark = 0xff8a4b24, ice = 0xfffff6ee;
    shape(cookie, 'M-30 40V2L0-24L30 2V40Z');
    shape(dark, 'M8 40V-17L30 2V40Z');
    shape(ice, 'M-40 8C-42 2-36-2-32-4L0-34L32-4C36-2 42 2 40 8C38 13 32 11 30 7C28 11 22 11 21 5C18 8 12 5 13 0C8 2 4-3 5-8C2-6-2-6-5-8C-4-3-8 2-13 0C-12 5-18 8-21 5C-22 11-28 11-30 7C-32 11-38 13-40 8Z');
    round(-8, 16, 16, 24, 8, 0xff5a2c14);
    round(-8, 16, 16, 24, 8, ice, 2);
    disc(4, 29, 1.6, 0xffffd35a);
    for (final x in [-20.0, 20.0]) {
      round(x - 6, 14, 12, 11, 2, 0xffffd98a);
      round(x - 6, 14, 12, 11, 2, ice, 2);
      line(x, 14, x, 25, ice, 1.4);
    }
    for (final (x, y, color) in [(-22.0, -4.0, 0xffff5a6f), (-11.0, -14.0, 0xff5ad08a), (0.0, -24.0, 0xffffd35a), (11.0, -14.0, 0xff5ab4ff), (22.0, -4.0, 0xffff5a6f)]) {
      disc(x, y, 3.4, color);
      disc(x - 1, y - 1, 1, 0xccffffff);
    }
  }

  void _snowman() {
    disc(0, 26, 22, 0xffeef5ff);
    disc(0, -4, 16, 0xfff8fbff);
    disc(0, -28, 12, 0xffffffff);
    shape(0x33507fb8, 'M8 5C16 12 22 24 14 43C26 36 24 12 8 5ZM8-18C16-12 16 4 6 11C18 8 20-12 8-18Z');
    line(-15, -8, -36, -22, 0xff4a2c1c, 2.6);
    line(15, -8, 37, -16, 0xff4a2c1c, 2.6);
    line(-29, -17, -33, -27, 0xff4a2c1c, 2);
    line(30, -13, 36, -5, 0xff4a2c1c, 2);
    shape(0xffff8a3a, 'M-1-29L-19-24L-1-25Z');
    disc(-5, -32, 1.7, 0xff10182a);
    disc(4, -32, 1.7, 0xff10182a);
    for (int i = 0; i < 3; i++) {
      disc(-1, -10.0 + i * 8, 1.8, 0xff10182a);
    }
    shape(0xffd8344a, 'M-13-19C-6-13 8-13 13-19L14-13C7-7-6-7-14-13ZM7-13L16-12L20 8L10 9Z');
    box(-16, -41, 32, 4, 0xff182238);
    box(-10, -60, 20, 20, 0xff182238);
    box(-10, -46, 20, 4, 0xffd8344a);
  }

  void _snowflake(int color, double r) => ring(6, (_) {
    line(0, 0, 0, -r, color, r * .07);
    for (final (at, l) in [(.36, .24), (.6, .28), (.82, .15)]) {
      line(0, -r * at, -r * l, -r * (at + l * .8), color, r * .055);
      line(0, -r * at, r * l, -r * (at + l * .8), color, r * .055);
    }
  });

  void _smokeCan(int body, int band) {
    round(-13, -14, 26, 50, 5, body);
    round(3, -14, 10, 50, 5, _mix(body, 0xff000000, .3));
    box(-13, 2, 26, 7, band);
    box(-7, -22, 14, 9, _mix(body, 0xffffffff, .2));
    shape(_mix(body, 0xffffffff, .3), 'M6-22L20-18L22 12L18 12L15-13L6-15Z');
    disc(-13, -20, 5, _mix(body, 0xffffffff, .4), 2);
  }

  void _oni(int skin, int dark, int horn) {
    twice(() {
      shape(horn, 'M10-26C14-42 26-50 38-58C36-42 32-28 22-18Z');
      shape(_mix(horn, 0xff000000, .25), 'M16-24C22-36 30-46 38-58C36-42 32-28 22-18Z');
      shape(skin, 'M0-30C16-32 30-24 32-6C34 10 26 24 16 36C10 42 4 44 0 44Z');
      shape(dark, 'M4-4C12-14 22-16 30-14C26-6 16 0 6 2Z');
      shape(0xffffe066, 'M10-3C15-8 21-10 25-10C22-5 16-1 10-3Z');
      shape(_mix(skin, 0xff000000, .25), 'M4-10C12-20 24-22 30-18C22-18 12-14 6-6Z');
      shape(dark, 'M0 20C8 17 18 18 24 14C22 26 12 34 0 34Z');
      shape(0xfffff6e0, 'M20 15L16 4L12 18ZM14 32L11 22L7 33Z');
      shape(_mix(skin, 0xff000000, .3), 'M0 6C4 6 8 9 8 12C5 14 2 13 0 13Z');
    });
  }

  void _surfer(int suit, int board) {
    shape(board, 'M-46 30C-30 20 24 16 50 20C34 30-20 38-46 30Z');
    shape(_mix(board, 0xffffffff, .5), 'M-40 29C-20 23 20 20 44 21C20 26-20 32-40 29Z');
    shape(suit, 'M-16 24C-18 12-10 4-4 2C-8-6-4-16 4-20C10-22 14-16 12-10L6 2C14 4 18 14 16 20L10 20C10 14 6 10 0 10C-6 12-10 18-10 24Z');
    shape(0xfff0b48a, 'M8-18C18-20 26-26 34-24C28-18 20-12 10-12ZM0-14C-10-16-20-12-28-4C-18-6-8-6-1-7Z');
    disc(8, -28, 7, 0xfff0b48a);
    shape(0xff3a2016, 'M1-28C0-38 14-40 16-30C12-33 6-32 1-28Z');
  }

  void _die(int face, int side, int top, int pip, List<(double, double)> pips) {
    shape(face, 'M-22-10L8-2V32L-22 22Z');
    shape(side, 'M8-2L30-14V18L8 32Z');
    shape(top, 'M-22-10L2-24L30-14L8-2Z');
    for (final (x, y) in pips) {
      oval(x, y, 3.2, 3.8, pip);
    }
    oval(19, -2, 2.8, 3.8, pip);
    oval(19, 16, 2.8, 3.8, pip);
    oval(4, -13, 4, 2.2, pip);
  }

  void _slots() {
    round(-44, -40, 82, 82, 10, 0xffc8202f);
    round(20, -40, 18, 82, 10, 0xff941524);
    round(-38, -34, 70, 14, 5, 0xffffd35a);
    for (int i = 0; i < 9; i++) {
      disc(-34.0 + i * 7.8, -27, 2, (i + (time * 12).floor()).isEven ? 0xffffffff : 0xffc27a10);
    }
    round(-38, -14, 70, 32, 4, 0xff2a0610);
    for (int i = 0; i < 3; i++) {
      box(-34.0 + i * 22, -10, 18, 24, 0xfffff6e0);
    }
    round(-38, 24, 70, 12, 4, 0xff5a0e1a);
    box(38, -8, 8, 5, 0xffb0b6c8);
    line(46, -6, 46, -30, 0xffd8dcea, 3.4);
    disc(46, -33, 6, 0xffff5a5a);
  }

  /// A playing card, [suit] as in [_suit].
  void _pokerCard(int suit, String mark) {
    final color = suit < 2 ? 0xffd8263a : 0xff181a26;
    round(-17, -25, 34, 50, 4, 0xfffffaf0);
    round(-17, -25, 34, 50, 4, 0x33000000, .8);
    _suit(suit, 0, 3, 11, color);
    words(mark, -10.5, -17, 11, color);
    _suit(suit, 11, 18, 3.6, color);
  }

  void _rouletteWheel(double turn) {
    disc(0, 0, 45, 0xff5a3214);
    disc(0, 0, 45, 0xffe0b05a, 2);
    ring(24, (i) {
      c.drawPath(
        Path()
          ..moveTo(0, 0)
          ..lineTo(-5.2, -40)
          ..lineTo(5.2, -40)
          ..close(),
        pen(i == 0 ? 0xff1f9a58 : i.isEven ? 0xffc8202f : 0xff16161a),
      );
      line(-5.2, -40, 0, 0, 0xffe0b05a, .6);
    }, turn);
    disc(0, 0, 25, 0xff6e3e1a);
    disc(0, 0, 25, 0xffe0b05a, 1.6);
    ring(4, (_) {
      line(0, 0, 0, -18, 0xffe0b05a, 3);
      disc(0, -18, 3.4, 0xfffff0c0);
    }, -turn);
    disc(0, 0, 7, 0xffffe39a);
    final a = -turn * 2;
    disc(33 * cos(a), 33 * sin(a), 3.4, 0xffffffff);
  }

  void _cylinder(int steel, int dark, int brass, double turn) {
    disc(0, 0, 40, dark);
    disc(-1.5, -1.5, 37, steel);
    ring(6, (i) {
      oval(0, -40, 6, 5, dark);
      disc(0, -21, 10, dark);
      disc(0, -21, 8.4, brass);
      disc(0, -21, 8.4, _mix(brass, 0xff000000, .35), 1);
      disc(0, -21, 3, _mix(brass, 0xff000000, .3));
    }, turn);
    disc(0, 0, 7, dark);
    disc(0, 0, 3, _mix(steel, 0xffffffff, .5));
  }

  void _pixelHeart(double p) => _bits(const [
    '..KKK...KKK..', //
    '.KRRRK.KRRRK.',
    'KRWWRRKRRRRRK',
    'KRWRRRRRRRRDK',
    'KRRRRRRRRRRDK',
    'KRRRRRRRRRRDK',
    '.KRRRRRRRRDK.',
    '..KRRRRRRDK..',
    '...KRRRRDK...',
    '....KRRDK....',
    '.....KDK.....',
    '......K......',
  ], -6.5 * p, -6 * p, p);

  void _galaxy(int a, int b) {
    for (int arm = 0; arm < 2; arm++) {
      for (int i = 0; i < 46; i++) {
        final t = i / 46, turn = arm * pi + t * 5.2, r = 5 + 62 * t;
        final spread = 7 * t + 1;
        for (int j = 0; j < 3; j++) {
          final x = cos(turn) * r + spread * (_strewn(i * 3 + j, arm) - .5) * 2, y = sin(turn) * r + spread * (_strewn(i * 3 + j, arm + 5) - .5) * 2;
          disc(x, y, .7 + 2.6 * (1 - t) * _strewn(i + j * 7, 3), _thin(_mix(b, a, t), .9 - .5 * t));
        }
      }
    }
    glow(0, 0, 26, _thin(b, .9));
    disc(0, 0, 6, 0xffffffff);
  }

  /// A suspension bridge from [from] to [to] with its deck at [y].
  void _bridge(double from, double to, double y, int color, int lamp) {
    box(from, y, to - from, 5, color);
    final towers = [from + (to - from) * .22, from + (to - from) * .78];
    final cable = Path()
      ..moveTo(from, y)
      ..quadraticBezierTo((from + towers[0]) / 2, y - 8, towers[0], y - 66)
      ..quadraticBezierTo((towers[0] + towers[1]) / 2, y + 48, towers[1], y - 66)
      ..quadraticBezierTo((towers[1] + to) / 2, y - 8, to, y);
    c.drawPath(cable, pen(color, 2));
    final span = towers[1] - towers[0];
    for (double x = towers[0] + 10; x < towers[1] - 4; x += 10) {
      final t = (x - towers[0]) / span;
      final v = (1 - t) * (1 - t) * (y - 66) + 2 * t * (1 - t) * (y + 48) + t * t * (y - 66);
      line(x, v, x, y, color, .8);
      if ((x ~/ 10).isEven) disc(x, y - 2, 1.4, lamp);
    }
    for (final x in towers) {
      box(x - 6, y - 72, 4, 110, color);
      box(x + 3, y - 72, 4, 110, color);
      for (int i = 0; i < 4; i++) {
        box(x - 6, y - 66 + i * 17, 12, 3, color);
      }
      disc(x, y - 76, 2.4, lamp);
    }
  }

  void _steamTrain(int body, int trim, int lamp) {
    box(-58, -18, 32, 38, body);
    box(-62, -24, 40, 7, trim);
    box(-52, -11, 18, 13, lamp);
    round(-28, -10, 72, 30, 8, body);
    for (final x in [-10.0, 8.0, 26.0]) {
      box(x, -10, 3, 30, trim);
    }
    shape(body, 'M28-10V-26L24-32H42L38-26V-10Z');
    box(23, -34, 20, 4, trim);
    shape(trim, 'M0-10C0-18 12-18 12-10Z');
    disc(44, 2, 6, lamp);
    shape(_mix(body, 0xff000000, .3), 'M-60 20H50L62 34H46L42 26H-60Z');
    for (final (x, r) in [(-44.0, 12.0), (-16.0, 12.0), (12.0, 12.0), (36.0, 8.0)]) {
      disc(x, 40 - r, r, _mix(body, 0xff000000, .45));
      disc(x, 40 - r, r - 2.4, trim, 1.8);
      disc(x, 40 - r, 2.4, trim);
    }
  }

  void _fruitBough(int wood, int leaf, int fruit) {
    shape(wood, 'M-64-34C-30-40 10-34 48-14L46-10C10-28-30-34-64-28Z');
    for (final (x, y, a) in [(-44.0, -36.0, -.7), (-14.0, -37.0, -.5), (14.0, -29.0, -.3), (44.0, -14.0, .5), (-30.0, -32.0, 1.9), (0.0, -32.0, 1.7), (30.0, -20.0, 1.6)]) {
      place(x, y, 1, () {
        shape(leaf, 'M0 0C6-14 22-16 32-6C22 6 8 8 0 0Z');
        shape(_mix(leaf, 0xff000000, .25), 'M0 0C10 0 22-2 32-6C22 6 8 8 0 0Z');
      }, turn: a);
    }
    for (final (x, y, r) in [(-20.0, 2.0, 15.0), (12.0, 10.0, 18.0), (36.0, 14.0, 13.0)]) {
      line(x, y - r, x - 3, y - r - 16, wood, 1.6);
      disc(x, y, r, fruit);
      disc(x - r * .3, y - r * .3, r * .45, _mix(fruit, 0xffffffff, .35));
      arc(x + r * .5, y, r * 1.02, 2.2, 1.7, _mix(fruit, 0xff7a1a1a, .4), 1.4);
    }
  }

  void _moth(int wing, int light, int body) {
    twice(() {
      shape(wing, 'M2-8C10-34 34-44 56-34C52-14 36 0 4 2Z');
      shape(_mix(wing, light, .35), 'M8-10C16-28 34-36 48-31C42-18 28-6 8-4Z');
      shape(wing, 'M3 2C18 2 30 12 30 24C24 34 22 30 20 44C10 36 4 20 2 8Z');
      disc(34, -22, 6, light);
      disc(34, -22, 3, body);
      disc(19, 16, 4, light);
      line(2, -14, 14, -34, body, 1.6);
      line(8, -24, 14, -27, body, 1);
    });
    oval(0, -10, 5, 7, body);
    oval(0, 8, 4.4, 15, _mix(body, light, .3));
  }

  void _amphora(int clay, int dark, int light) {
    twice(() => shape(dark, 'M8-34C26-36 30-18 20-6L16-10C22-18 20-28 8-28Z'));
    shape(clay, 'M-9-42H9L8-26C22-18 28-6 24 10C20 26 10 34 8 42H-8C-10 34-20 26-24 10C-28-6-22-18-8-26Z');
    shape(dark, 'M4-42H9L8-26C22-18 28-6 24 10C20 26 10 34 8 42H2C10 26 16 10 14-4C13-14 8-22 3-26Z');
    box(-12, -45, 24, 5, light);
    box(-11, 40, 22, 5, dark);
    line(-25, -4, 25, -4, light, 1.6);
    line(-24, 12, 24, 12, light, 1.6);
    for (int i = -2; i <= 2; i++) {
      shape(light, 'M${i * 9 - 4} 8L${i * 9} 0L${i * 9 + 4} 8Z');
    }
  }

  /// A round flower of [n] petals in [rows] rings.
  void _blossom(double x, double y, double r, int n, int rows, int outer, int inner, int heart, [double turn = 0]) => place(x, y, r / 40, () {
    for (int row = 0; row < rows; row++) {
      final k = 1 - row / rows * .72;
      ring(n, (_) {
        final color = _mix(outer, inner, row / max(1, rows - 1));
        place(0, 0, k, () {
          shape(color, 'M0 0C-14-10-13-34 0-40C13-34 14-10 0 0Z');
          shape(_mix(color, 0xff000000, .16), 'M0 0C3-14 3-28 0-40C13-34 14-10 0 0Z');
        });
      }, turn + row * pi / n);
    }
    disc(0, 0, 8, heart);
  });

  void _redRose(int a, int b, int leaf) {
    shape(_mix(leaf, 0xff000000, .2), 'M-2 16C-2 34 2 46 6 60L10 58C6 46 4 34 4 16Z');
    shape(leaf, 'M4 40C14 26 30 26 38 32C30 44 16 48 4 40ZM0 34C-10 22-24 22-32 28C-24 40-10 42 0 34Z');
    shape(b, 'M-28-10C-34 10-18 26 0 26C18 26 34 10 28-10C20-26-20-26-28-10Z');
    shape(a, 'M-24-16C-30 4-16 18 0 20C-8 8-10-6-4-20C-12-24-20-22-24-16Z');
    shape(_mix(a, 0xffffffff, .14), 'M24-16C30 4 16 18 0 20C8 8 8-4 2-12C8-24 18-24 24-16Z');
    shape(b, 'M-14-20C-16-34 14-36 15-20C12-8 4-4-2-4C-10-6-14-12-14-20Z');
    shape(a, 'M-9-21C-9-30 9-31 10-21C6-14-4-13-9-21Z');
    shape(b, 'M-4-21C-3-26 5-26 5-21C2-17-2-18-4-21Z');
  }

  void _balloon(int a, int b, int basket) {
    shape(a, 'M0-52C30-52 42-30 38-10C34 8 14 20 8 30H-8C-14 20-34 8-38-10C-42-30-30-52 0-52Z');
    shape(b, 'M0-52C14-48 18-28 16-10C14 8 6 20 4 30H-4C-6 20-14 8-16-10C-18-28-14-48 0-52Z');
    shape(_mix(a, 0xff000000, .2), 'M0-52C30-52 42-30 38-10C34 8 14 20 8 30H6C12 18 26 4 28-10C30-30 20-48 0-52Z');
    line(-7, 30, -6, 42, basket, 1.2);
    line(7, 30, 6, 42, basket, 1.2);
    round(-8, 41, 16, 12, 3, basket);
    box(-9, 41, 18, 3, _mix(basket, 0xffffffff, .3));
  }

  void _stones(int stone, int moss) {
    twice(() {
      shape(stone, 'M20 46L16-18L34-22L42 46Z');
      shape(_mix(stone, 0xff000000, .3), 'M32 46L28-20L34-22L42 46Z');
    });
    shape(_mix(stone, 0xffffffff, .08), 'M-44-20L-38-38L40-40L46-22Z');
    shape(moss, 'M-40-34L-38-38L40-40L43-31C36-26 32-34 26-29C20-25 16-33 8-30C0-27-6-34-14-30C-22-26-28-33-34-28C-38-26-41-30-40-34Z');
    twice(() => shape(moss, 'M14 46C14 38 24 36 28 40C36 34 46 38 48 46Z'));
  }

  void _iceberg(int a, int b, int d) {
    shape(b, 'M-46 6L-30-22L-16-14L-2-46L16-20L28-28L48 6Z');
    shape(a, 'M-46 6L-30-22L-24-6L-16-14L-2-46L2-14L-8 6Z');
    shape(_mix(a, 0xffffffff, .5), 'M-30-22L-24-6L-16-14ZM-2-46L2-14L8-31Z');
    shape(d, 'M-52 10H54L34 38L12 60L-6 44L-28 52Z');
    shape(_mix(d, a, .3), 'M-52 10H-8L-6 44L-28 52Z');
  }

  void _scorpion(int body, int light) {
    twice(() {
      for (int i = 0; i < 4; i++) {
        c.drawPath(
          Path()
            ..moveTo(6, 6.0 + i * 5)
            ..lineTo(24 + i * 2, 0.0 + i * 8)
            ..lineTo(32 + i * 2, 12.0 + i * 9),
          pen(body, 3),
        );
      }
      shape(body, 'M6-2C14-14 24-14 28-22L32-20C30-10 18-6 10 4Z');
      shape(body, 'M28-20C22-32 28-44 38-46C34-38 36-34 38-32C40-38 44-40 48-40C48-28 40-18 30-18Z');
    });
    for (final (y, r) in [(2.0, 11.0), (12.0, 12.0), (22.0, 10.0), (31.0, 8.0)]) {
      oval(0, y, r, 6.4, body);
      arc(0, y, r * .7, pi + .5, pi - 1, light, 1);
    }
    for (final (x, y, r) in [(6.0, 40.0, 5.5), (16.0, 44.0, 5.0), (26.0, 40.0, 4.6), (32.0, 31.0, 4.2)]) {
      disc(x, y, r, body);
    }
    shape(light, 'M28 28C32 16 28 8 20 6C28 2 40 12 37 28Z');
    disc(-3.4, -2, 1.7, light);
    disc(3.4, -2, 1.7, light);
  }

  void _angler(int body, int light, int teeth) {
    shape(body, 'M-44 4C-40-22-10-34 18-26C30-22 38-14 44-6L62-20C58-4 60 10 64 24L44 12C34 28 10 36-10 32C-30 28-42 18-44 4Z');
    shape(_mix(body, light, .16), 'M-44 4C-40-22-10-34 18-26C26-22 32-18 36-14C10-18-20-14-44 4Z');
    shape(0xff05060e, 'M-46 2C-30 0-14 4-6 12C-12 22-28 24-40 18C-44 14-46 8-46 2Z');
    for (int i = 0; i < 7; i++) {
      final x = -42.0 + i * 5;
      poly(teeth, [x, 2.0 + i * .9, x + 5, 3.0 + i * .9, x + 3, 11.0 + i * .8]);
      poly(teeth, [x + 1, 17.0 + i * .3, x + 6, 18.0 - i * .4, x + 2.4, 10.0 + i * .2]);
    }
    disc(-16, -10, 7, teeth);
    disc(-18, -10, 3.4, 0xff05060e);
    shape(_mix(body, light, .3), 'M2 6C14 0 24 4 26 14C16 20 6 16 2 6Z');
    c.drawPath(_shapeOf('M-6-30C-10-52-34-58-46-40'), pen(body, 2.4));
  }

  void _oyster(int shell, int dark, int pearl, int light) {
    shape(dark, 'M-44 16C-40 38 40 38 44 16C30 24-30 24-44 16Z');
    for (int i = -4; i <= 4; i++) {
      final a = -pi / 2 + i * .34;
      c.drawPath(
        Path()
          ..moveTo(0, 14)
          ..quadraticBezierTo(cos(a - .2) * 42, 14 + sin(a - .2) * 46, cos(a - .15) * 48, 14 + sin(a - .15) * 50)
          ..quadraticBezierTo(cos(a) * 56, 14 + sin(a) * 58, cos(a + .15) * 48, 14 + sin(a + .15) * 50)
          ..quadraticBezierTo(cos(a + .2) * 42, 14 + sin(a + .2) * 46, 0, 14)
          ..close(),
        pen(i.isEven ? shell : _mix(shell, dark, .35)),
      );
    }
    shape(shell, 'M-46 14C-40 6 40 6 46 14C40 30-40 30-46 14Z');
    shape(_mix(shell, dark, .5), 'M-38 14C-30 9 30 9 38 14C30 22-30 22-38 14Z');
    disc(0, 6, 13, pearl);
    disc(3, 8, 10, _mix(pearl, dark, .2));
    disc(-3, 3, 8, pearl);
    disc(-5, 1, 3, light);
  }

  void _vase(int body, int blue) {
    shape(body, 'M-10-40H10C10-34 6-32 6-26C22-20 28-4 24 12C20 28 12 34 12 42H-12C-12 34-20 28-24 12C-28-4-22-20-6-26C-6-32-10-34-10-40Z');
    shape(_mix(body, blue, .16), 'M4-40H10C10-34 6-32 6-26C22-20 28-4 24 12C20 28 12 34 12 42H2C12 24 18 8 14-6C12-16 6-20 2-24C2-32 4-34 4-40Z');
    line(-7, -27, 7, -27, blue, 2);
    line(-13, 38, 13, 38, blue, 2);
    line(-24, 14, 24, 14, blue, 1.4);
    _blossom(0, -4, 13, 6, 2, blue, _mix(blue, 0xffffffff, .5), body);
    twice(() => shape(blue, 'M13-4C18-8 22-6 22 0C18 4 15 2 13-4ZM8 26C12 18 18 18 20 20C18 28 12 30 8 26Z'));
  }

  void _milk(int glass, int milk, int leaf) {
    shape(glass, 'M-9-42H9V-24C18-18 20-10 20 0V34C20 40 16 42 12 42H-12C-16 42-20 40-20 34V0C-20-10-18-18-9-24Z');
    shape(milk, 'M-17-4C-8-8 8 0 17-4V33C17 37 14 39 11 39H-11C-14 39-17 37-17 33Z');
    shape(_mix(milk, leaf, .25), 'M8 0C12 0 14-2 17-4V33C17 37 14 39 11 39H6C10 30 10 14 8 0Z');
    round(-11, -48, 22, 8, 3, leaf);
    line(-13, 2, -13, 28, 0xccffffff, 2.4);
    for (final (x, y, a) in [(28.0, 34.0, -.5), (30.0, 38.0, .2), (-30.0, 36.0, 3.4)]) {
      place(x, y, .8, () {
        shape(leaf, 'M0 0C6-16 26-18 36-8C28 8 10 12 0 0Z');
        line(2, -1, 28, -7, _mix(leaf, 0xffffffff, .5), 1.2);
      }, turn: a);
    }
  }

  void _swan(int body, int shade, int beak) {
    shape(body, 'M-20-6C-32-14-38-34-26-44C-16-50-6-42-10-34C-14-40-22-38-22-32C-22-20-8-14-6 0C10-14 32-16 48-22C44-4 34 22 6 26C-14 28-30 14-20-6Z');
    shape(shade, 'M0 8C14-4 32-10 48-22C44-4 34 22 6 26C-6 26-10 18 0 8Z');
    shape(body, 'M4 8C16 0 30-4 42-12C36 4 24 16 8 16Z');
    shape(beak, 'M-27-40L-42-34L-28-33Z');
    disc(-20, -41, 1.6, 0xff181a26);
  }

  void _lavender(double x, double y, double h, int stem, int flower, double lean) {
    c.drawPath(
      Path()
        ..moveTo(x, y)
        ..quadraticBezierTo(x, y - h * .5, x + lean, y - h),
      pen(stem, 1.8),
    );
    for (int i = 0; i < 9; i++) {
      final t = .5 + i * .06, u = 1 - t, px = u * u * x + 2 * u * t * x + t * t * (x + lean), py = y - h * t, r = 4.2 - i * .28;
      disc(px - r * .8, py, r, _mix(flower, 0xff000000, .12));
      disc(px + r * .8, py - 1, r, flower);
    }
  }

  void _popsicle(int a, int b, int stick) {
    round(-5, 22, 10, 30, 4, stick);
    round(-20, -44, 40, 72, 18, a);
    c.save();
    c.clipRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(-20, -44, 40, 72), const Radius.circular(18)));
    box(-20, -4, 40, 40, b);
    shape(a, 'M-20-6C-14 2-8 2-4-4C0 2 8 4 12-3C16 1 20 0 20-6Z');
    for (final (x, y) in [(-7.0, -24.0), (9.0, 13.0)]) {
      disc(x, y, 11, 0xfffff8d6);
      for (int i = 0; i < 6; i++) {
        final a = i * pi / 3;
        c.drawPath(
          Path()
            ..moveTo(x, y)
            ..arcTo(Rect.fromCircle(center: Offset(x, y), radius: 9), a + .1, pi / 3 - .2, false)
            ..close(),
          pen(0xffffe05a),
        );
      }
    }
    round(-15, -36, 5, 40, 2.5, 0x99ffffff);
    c.restore();
  }

  void _gear(double x, double y, double r, int teeth, int color, int dark, double turn, {int holes = 5}) => place(x, y, r / 40, () {
    ring(teeth, (_) => shape(color, 'M-5-36L-3.6-46H3.6L5-36Z'), turn);
    disc(0, 0, 38, color);
    disc(0, 0, 30, dark, 3);
    ring(holes, (_) => shape(dark, 'M-6-12L-9-26H9L6-12Z'), turn);
    disc(0, 0, 9, dark);
    disc(0, 0, 4.4, _mix(color, 0xffffffff, .4));
  });

  /// A cut stone seen from the side, wide on top.
  void _diamond(int a, int b, int d) {
    shape(b, 'M-28-24H28L46-4L0 46L-46-4Z');
    shape(a, 'M-28-24H-8L-20-4H-46ZM-20-4H20L0 46Z');
    shape(_mix(a, 0xffffffff, .6), 'M-28-24H-8L-20-4ZM8-24L20-4H-20L-8-24Z');
    shape(d, 'M28-24L46-4H20ZM20-4H46L0 46Z');
    shape(_mix(b, 0xffffffff, .3), 'M8-24H28L20-4Z');
  }

  /// A round stone with its light inside, cut on its edge.
  void _roundGem(List<int> colors, int light) {
    shaded(Path()..addOval(const Rect.fromLTRB(-34, -40, 34, 40)), const Rect.fromLTRB(-34, -40, 34, 40), colors);
    ring(10, (i) => shape(_thin(i.isEven ? 0xffffffff : 0xff000000, .12), 'M0 0L-12-40H12Z'));
    shaded(Path()..addOval(const Rect.fromLTRB(-23, -28, 23, 28)), const Rect.fromLTRB(-23, -28, 23, 28), colors.reversed.toList());
    oval(0, 0, 34, 40, light, 2.4);
    shape(0xaaffffff, 'M-17-16C-12-26-2-28 4-26C-6-22-12-14-14-4C-18-6-19-10-17-16Z');
  }

  void _orchid(int a, int b, int lip) {
    for (final (turn, k) in [(0.0, 1.0), (2.2, .94), (-2.2, .94)]) {
      place(0, 0, k, () {
        shape(a, 'M0 2C-14-10-12-34 0-44C12-34 14-10 0 2Z');
        line(0, -6, 0, -36, _mix(a, b, .7), 1);
      }, turn: turn);
    }
    twice(() {
      shape(b, 'M0 0C8-24 34-30 44-14C44 4 20 14 0 0Z');
      line(4, -3, 34, -13, _mix(b, lip, .4), 1);
      line(5, -1, 30, -4, _mix(b, lip, .4), 1);
    });
    shape(lip, 'M0-6C10-4 14 6 10 16C6 26-6 26-10 16C-14 6-10-4 0-6Z');
    shape(_mix(lip, 0xffffffff, .5), 'M0-4C5 0 5 8 0 14C-5 8-5 0 0-4Z');
  }

  void _bottle(int glass, int light, int paper) {
    shape(glass, 'M-46-13H14C24-13 26-6 36-6H50V6H36C26 6 24 13 14 13H-46C-52 13-54 8-54 0C-54-8-52-13-46-13Z');
    round(48, -7, 12, 14, 3, 0xffb07a4a);
    shape(paper, 'M-38-8H4V8H-38C-34 4-34-4-38-8Z');
    disc(4, 0, 8, _mix(paper, 0xff000000, .15));
    disc(4, 0, 4, paper);
    box(-20, -9, 5, 18, 0xffd8344a);
    shape(_thin(light, .8), 'M-44-10H12C18-10 22-7 26-5H20C14-6-20-7-46-6Z');
  }

  void _sun(double turn, int a, int b) {
    ring(12, (i) => shape(i.isEven ? a : b, i.isEven ? 'M-8-28C-4-40 4-42 1-56C12-44 12-36 8-28Z' : 'M-5-28L0-44L5-28Z'), turn);
    disc(0, 0, 30, a);
    disc(0, 0, 26, b);
    disc(-5, -5, 18, _mix(b, 0xffffffff, .45));
  }

  void _decoFan(double x, double y, double s, int gold, int dark) => place(x, y, s, () {
    c.drawArc(const Rect.fromLTRB(-46, -46, 46, 46), pi, pi, true, pen(dark));
    for (int i = 0; i <= 10; i++) {
      final a = pi + i * pi / 10;
      line(0, 0, 40 * cos(a), 40 * sin(a), gold, 1.4);
      disc(40 * cos(a), 40 * sin(a), 2, gold);
    }
    for (final r in [46.0, 14.0]) {
      arc(0, 0, r, pi, pi, gold, 2);
    }
    c.drawArc(const Rect.fromLTRB(-8, -8, 8, 8), pi, pi, true, pen(gold));
  });

  void _robot(int shell, int dark, int light) {
    line(0, -36, 0, -48, dark, 3);
    disc(0, -50, 4.6, light);
    twice(() => round(32, -10, 10, 22, 4, dark));
    round(-34, -36, 68, 60, 16, shell);
    round(8, -36, 26, 60, 16, _mix(shell, dark, .3));
    round(-26, -26, 52, 32, 11, 0xff0a1220);
    for (final x in [-12.0, 12.0]) {
      round(x - 6, -19, 12, 18, 6, light);
    }
    for (int i = 0; i < 5; i++) {
      round(-15.0 + i * 6.4, 12, 4, 7, 1.4, dark);
    }
    shape(dark, 'M-20 26H20L28 48H-28Z');
    disc(0, 38, 5, light);
  }

  void _patch(int cloth, int thread) {
    shape(cloth, 'M0 38C-40 12-42-26-20-30C-8-32 0-22 0-16C0-22 8-32 20-30C42-26 40 12 0 38Z');
    shape(_mix(cloth, 0xff000000, .14), 'M8 32C36 10 34-18 22-30C42-26 40 12 0 38Z');
    final metric = _shapeOf('M0 31C-33 8-35-21-19-24C-9-26 0-16 0-8C0-16 9-26 19-24C35-21 33 8 0 31Z').computeMetrics().first;
    for (double at = 0; at < metric.length; at += 11) {
      c.drawPath(metric.extractPath(at, at + 6.4), pen(thread, 2.2));
    }
    c.drawPath(_shapeOf('M30 14C50 6 56 30 40 34C28 38 34 52 52 44'), pen(thread, 1.6));
    shape(0xffe6ebf5, 'M50 48L70 14L73 16L54 50C51 52 49 51 50 48Z');
  }

  void _ringed(int a, int b, int halo) {
    c.save();
    c.rotate(-.32);
    c.drawArc(const Rect.fromLTRB(-58, -15, 58, 15), pi, pi, false, pen(_thin(halo, .7), 5));
    c.restore();
    disc(0, 0, 32, a);
    c.save();
    c.clipPath(Path()..addOval(const Rect.fromLTRB(-32, -32, 32, 32)));
    for (final (y, h, k) in [(-22.0, 7.0, .3), (-8.0, 10.0, .6), (8.0, 6.0, .2), (19.0, 9.0, .5)]) {
      c.save();
      c.rotate(-.32);
      box(-40, y, 80, h, _mix(a, b, k));
      c.restore();
    }
    disc(12, 10, 36, 0x33000010);
    disc(-10, -10, 24, 0x18ffffff);
    c.restore();
    c.save();
    c.rotate(-.32);
    c.drawArc(const Rect.fromLTRB(-58, -15, 58, 15), 0, pi, false, pen(halo, 5));
    c.drawArc(const Rect.fromLTRB(-50, -12, 50, 12), 0, pi, false, pen(_thin(halo, .6), 1.4));
    c.restore();
  }

  void _padlock(int a, int b) {
    arc(0, -14, 17, pi, pi, b, 8);
    line(-17, -14, -17, 0, b, 8);
    line(17, -14, 17, 0, b, 8);
    round(-28, -4, 56, 44, 8, a);
    round(6, -4, 22, 44, 8, b);
    disc(0, 14, 6, 0xff1a120a);
    shape(0xff1a120a, 'M-3 16H3L5 30H-5Z');
    round(-24, 0, 6, 34, 3, 0x66ffffff);
  }

  void _links(double x, double y, int n, double turn, int a, int b) => place(x, y, 1, () {
    for (int i = 0; i < n; i++) {
      if (i.isEven) {
        round(i * 19.0 - 14, -9, 28, 18, 9, b, 6);
        round(i * 19.0 - 14, -9, 28, 18, 9, a, 3);
      } else {
        round(i * 19.0 - 14, -3.4, 28, 6.8, 3.4, a);
        round(i * 19.0 - 14, .4, 28, 3, 1.5, b);
      }
    }
  }, turn: turn);

  void _rosette(int a, int b, int heart) {
    shape(b, 'M-16 18L-26 58L-12 50L-4 60L4 20Z');
    shape(_mix(b, 0xff000000, .2), 'M16 18L26 58L12 50L4 60L-4 20Z');
    ring(16, (i) => shape(i.isEven ? a : _mix(a, 0xff000000, .18), 'M-8-26C-9-38 9-38 8-26L0 0Z'));
    disc(0, 0, 24, b);
    disc(0, 0, 19, heart);
    c.drawPath(spark(0, 1, 14, points: 5, waist: .46), pen(b));
  }

  void _tape(int shell, int label, int dark, double turn) {
    round(-46, -30, 92, 60, 7, shell);
    round(-38, -23, 76, 34, 4, label);
    box(-38, -9, 76, 4, _mix(label, 0xffff5a7a, .7));
    box(-38, -4, 76, 4, _mix(label, 0xff5ac8ff, .7));
    round(-26, -14, 52, 18, 9, dark);
    for (final x in [-17.0, 17.0]) {
      place(x, -5, 1, () {
        disc(0, 0, 7.4, 0xfff4f0e4);
        ring(6, (_) => box(-1.2, -7, 2.4, 3.6, dark), turn);
        disc(0, 0, 3, dark);
      });
    }
    shape(_mix(shell, 0xff000000, .3), 'M-28 30L-23 15H23L28 30Z');
    for (final x in [-15.0, 0.0, 15.0]) {
      disc(x, 23, 2.4, dark);
    }
  }

  void _racer(int body, int dark, int glass) {
    shape(dark, 'M-60 16C-62 6-50 2-40 0L56 4C64 8 64 14 62 18H-58Z');
    shape(body, 'M-58 10C-58 0-44-4-28-6C-16-18 14-20 26-6C42-4 60 0 62 10L56 14H-54Z');
    shape(_mix(body, 0xffffffff, .35), 'M-52 4C-44-2-32-4-24-5L20-5C36-4 50-1 58 5C30 1-26 1-52 4Z');
    shape(glass, 'M-20-7C-10-16 12-17 20-6L2-5Z');
    shape(dark, 'M44-4L48-16H64V-12H54L52-2Z');
    shape(0xfffff3c0, 'M-58 6L-48 3L-50 8L-58 10Z');
    box(57, 5, 5, 4, 0xffff4a4a);
    for (final x in [-36.0, 38.0]) {
      disc(x, 15, 11, 0xff0b0c14);
      disc(x, 15, 6.4, 0xffc8cede);
      disc(x, 15, 2.6, 0xff0b0c14);
    }
  }

  void _ivyLeaf(double x, double y, double s, double turn, int color, int vein) => place(x, y, s, () {
    shape(color, 'M0 12C-4 8-14 14-18 8C-14 4-16 0-22-4C-14-10-8-6-6-8C-8-14-4-22 0-28C4-22 8-14 6-8C8-6 14-10 22-4C16 0 14 4 18 8C14 14 4 8 0 12Z');
    line(0, 12, 0, -18, vein, 1.2);
    line(0, 4, -12, -2, vein, .9);
    line(0, 4, 12, -2, vein, .9);
  }, turn: turn);

  void _lotus(int a, int b, int heart) {
    for (final (turn, k) in [(-1.25, .9), (1.25, .9), (-.85, 1.0), (.85, 1.0), (-.44, 1.08), (.44, 1.08), (0.0, 1.14)]) {
      place(0, 24, k, () {
        shape(turn == 0 ? _mix(a, 0xffffffff, .3) : a, 'M0 0C-16-10-14-34 0-50C14-34 16-10 0 0Z');
        shape(b, 'M0 0C-7-8-6-20 0-30C6-20 7-8 0 0Z');
      }, turn: turn);
    }
    disc(0, 14, 6, heart);
    shape(_mix(b, 0xff103040, .5), 'M-44 26C-30 20 30 20 44 26C30 34-30 34-44 26Z');
  }

  void _fiddlehead(double x, double y, double s, int color, int light) => place(x, y, s, () {
    final path = Path()..moveTo(0, 60);
    path.cubicTo(-6, 30, -14, 10, -10, -10);
    for (int i = 0; i <= 44; i++) {
      final t = i / 44, a = pi + t * 4.6 * pi / 2 * 1.5, r = 20 * (1 - t * .86);
      path.lineTo(10 + cos(a) * r, -12 + sin(a) * r);
    }
    c.drawPath(path, pen(color, 7));
    c.drawPath(path, pen(light, 2));
    for (int i = 0; i < 6; i++) {
      line(-6 - i * .8, 34.0 - i * 7, -20 - i * .6, 28.0 - i * 7, color, 3);
      line(-6 - i * .8, 34.0 - i * 7, 6 - i * .8, 26.0 - i * 7, color, 3);
    }
  });

  void _sunflower(int petal, int heart, int leaf) {
    shape(leaf, 'M-3 30H3V80H-3ZM3 58C12 44 30 46 36 54C26 64 12 66 3 58ZM-3 64C-12 50-28 52-34 60C-26 70-12 72-3 64Z');
    ring(18, (i) => shape(i.isEven ? petal : _mix(petal, 0xffb85a10, .4), 'M0-10C-9-22-8-36 0-46C8-36 9-22 0-10Z'));
    disc(0, 0, 19, heart);
    for (int i = 0; i < 60; i++) {
      final a = i * 2.39996, r = 2.2 * sqrt(i);
      disc(cos(a) * r, sin(a) * r, 1, _mix(heart, petal, .5));
    }
  }

  void _crystalBall(int a, int b, int stand) {
    shape(stand, 'M-24 28C-14 34 14 34 24 28L32 48H-32Z');
    shape(_mix(stand, 0xffffffff, .25), 'M-24 28C-14 34 14 34 24 28L26 33C14 39-14 39-26 33Z');
    c.drawCircle(
      const Offset(0, -4),
      36,
      pen(0xffffffff)
        ..shader = RadialGradient(center: const Alignment(-.3, -.3), colors: [Color(_mix(b, 0xffffffff, .5)), Color(b), Color(a)]).createShader(
          Rect.fromCircle(center: const Offset(0, -4), radius: 36),
        ),
    );
    shape(0x88ffffff, 'M-26-14C-22-28-10-34 0-34C-12-28-18-18-20-6C-25-6-27-10-26-14Z');
  }

  void _koi(int a, int b) {
    shape(b, 'M-6-14C4-28 16-28 22-24C18-16 14-12 12-8ZM0 10C6 24 16 26 22 24C18 16 14 12 10 8Z');
    shape(a, 'M-46 0C-38-14-12-18 10-12C24-8 34-4 40 0C34 4 24 8 10 12C-12 18-38 14-46 0Z');
    shape(b, 'M-30-10C-22-16-8-16-4-12C-6-2-16 2-26-1ZM8-12C16-11 24-7 28-4C22 2 12 0 8-12Z');
    shape(a, 'M36 0C46-10 58-18 70-20C64-10 64-4 66 0C64 4 64 10 70 20C58 18 46 10 36 0Z');
    line(48, -4, 62, -12, b, 1.2);
    line(48, 4, 62, 12, b, 1.2);
    disc(-36, -4, 2, 0xff101018);
    line(-44, 3, -52, 8, a, 1.2);
  }

  void _starShape(int a, int b, double r) {
    final path = spark(0, 0, r, points: 5, waist: .48);
    c.drawPath(path, pen(a)..strokeJoin = StrokeJoin.round);
    for (int i = 0; i < 5; i++) {
      final t = -pi / 2 + i * 2 * pi / 5;
      c.drawPath(
        Path()
          ..moveTo(0, 0)
          ..lineTo(cos(t) * r, sin(t) * r)
          ..lineTo(cos(t + pi / 5) * r * .48, sin(t + pi / 5) * r * .48)
          ..close(),
        pen(b),
      );
    }
  }

  void _jar(int glass, int lid) {
    round(-26, -26, 52, 66, 12, _thin(glass, .3));
    round(-26, -26, 52, 66, 12, _thin(glass, .8), 2);
    round(-22, -38, 44, 13, 4, lid);
    box(-22, -32, 44, 3, _mix(lid, 0xff000000, .25));
    round(-20, -18, 5, 40, 2.5, 0x66ffffff);
    shape(_thin(0xff2a6a3a, .8), 'M-24 38C-22 26-18 28-16 36C-14 22-8 24-6 36C-2 20 6 22 6 36C10 24 16 26 16 36C20 28 24 28 24 38Z');
  }

  void _mask(int face, int dark, int mark) {
    shape(face, 'M0-42C28-42 36-22 34-2C32 20 18 36 0 44C-18 36-32 20-34-2C-36-22-28-42 0-42Z');
    shape(_mix(face, 0xff000000, .18), 'M0-42C28-42 36-22 34-2C32 20 18 36 0 44C14 26 20 6 18-10C16-28 10-38 0-42Z');
    twice(() {
      shape(dark, 'M6-4C12-14 24-14 29-8C24 2 12 4 6-4Z');
      shape(dark, 'M6-18C14-26 24-26 30-20C22-22 14-20 7-13Z');
    });
    shape(dark, 'M-16 16C-8 20 8 20 16 16C12 28 6 30 0 30C-6 30-12 28-16 16Z');
    shape(mark, 'M-22 4L-18 26L-15 5ZM-24-34L-10-4L-16-36Z');
  }

  void _katana(int blade, int edge, int grip, int guard) {
    shape(blade, 'M-62 26C-30 12 10-6 26-16L30-10C12 2-30 20-60 30Z');
    shape(edge, 'M-62 26C-30 12 10-6 26-16L27-14C10-3-28 15-61 28Z');
    shape(guard, 'M22-22L36-4L40-7L27-25Z');
    shape(grip, 'M31-17L62-36L66-29L36-10Z');
    for (int i = 0; i < 4; i++) {
      line(39.0 + i * 7, -21.0 - i * 4.2, 42.0 + i * 7, -15.0 - i * 4.2, _mix(grip, 0xffffffff, .5), 1.6);
    }
  }

  void _allSeeing(int iris, int dark, int light) {
    shape(light, 'M-54 0C-30-32 30-32 54 0C30 32-30 32-54 0Z');
    disc(0, 0, 24, iris);
    ring(18, (_) => line(0, -11, 0, -22, _mix(iris, light, .5), 1.4));
    oval(0, 0, 6, 19, dark);
    disc(-8, -10, 4, 0xffffffff);
    shape(dark, 'M-54 0C-30-32 30-32 54 0C30-24-30-24-54 0Z');
    shape(dark, 'M-54 0C-30 32 30 32 54 0L56 2C32 38-32 38-56 2Z');
  }

  void _wolfHead(int fur, int light, int eye) {
    twice(() {
      shape(fur, 'M0-20L14-28L26-52L34-22L42 2L32 4L36 18L22 18L14 36L0 46Z');
      shape(light, 'M20-26L26-42L30-22ZM0-6L10-14L20 2L14 24L6 34L0 36Z');
      shape(eye, 'M9-4L22-10L19-1L12 2Z');
      shape(_mix(fur, 0xff000000, .3), 'M0 26L8 24L4 34L0 36Z');
    });
    shape(0xff06070c, 'M-7 22H7L3 29H-3Z');
  }

  void _tyre(int rim, double turn) {
    disc(0, 0, 40, 0xff14121a);
    ring(20, (_) => shape(0xff2b2833, 'M-4-40L-2-36H4L3-40Z'), turn);
    disc(0, 0, 30, rim);
    ring(6, (_) => shape(0xff14121a, 'M-8-10L-11-25C-5-28 5-28 11-25L8-10Z'), turn);
    disc(0, 0, 8, 0xff14121a);
    disc(0, 0, 4, rim);
  }

  /// Bolts from the middle of a glass ball to its edge.
  void _plasma(double r, int a, int b) {
    for (int i = 0; i < 7; i++) {
      final angle = i * 2 * pi / 7 + phase, jump = (time * 24).floor() + i * 5;
      final path = Path()..moveTo(0, 0);
      for (int j = 1; j <= 5; j++) {
        final at = Offset.fromDirection(angle + (j == 5 ? 0 : .5 * (_strewn(jump * 7 + j, i) - .5)), r * j / 5);
        path.lineTo(at.dx, at.dy);
      }
      c.drawPath(path, pen(_thin(a, .5), 4));
      c.drawPath(path, pen(b, 1.4));
    }
    glow(0, 0, r * .55, _thin(a, .9));
    disc(0, 0, r * .16, 0xffffffff);
  }

  void _trident(int a, int b) {
    box(-3, -10, 6, 74, b);
    shape(a, 'M-4-14V-40L-9-38L0-60L9-38L4-40V-14Z');
    twice(() => shape(a, 'M3-14C18-14 24-22 22-38L17-36L26-54L34-37L29-38C32-18 22-6 3-6Z'));
    round(-10, -14, 20, 8, 4, b);
    disc(0, -10, 4, 0xffffffff);
  }

  void _brush(int hair, int stick, int band) {
    shape(hair, 'M-5 14C-14 26-12 42 0 56C12 42 14 26 5 14Z');
    box(-6, 4, 12, 12, band);
    shape(stick, 'M-5 4L-3-56C-2-60 2-60 3-56L5 4Z');
    shape(_mix(stick, 0xffffffff, .3), 'M-3 4L-1.6-56L0-58V4Z');
  }
}
