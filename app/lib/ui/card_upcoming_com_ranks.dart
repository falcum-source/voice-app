part of 'card_styles.dart';

// The second set of COM cards: five more for the Missions track and one for
// each COM rank (server/com-missions.mjs says what each one takes).

const comTrackCardStyles = <CardStyle>[
  CardStyle(
    'com-dune',
    'Long Caravan',
    colors: [Color(0xFF7A3B4E), Color(0xFF3A1B33), Color(0xFF170D1D)],
    frame: [Color(0xFFFF9A52), Color(0xFFFFE2A8)],
    turning: true,
    edge: FrameKind.braid,
    decor: CardDecor.comDune,
  ),
  CardStyle(
    'com-temple',
    'Lost Temple',
    colors: [Color(0xFF1C5A48), Color(0xFF0B2B28), Color(0xFF051614)],
    frame: [Color(0xFF3FBF7F), Color(0xFFE9FFB0)],
    turning: true,
    edge: FrameKind.ivy,
    decor: CardDecor.comTemple,
  ),
  CardStyle(
    'com-storm',
    'Stormwatch',
    colors: [Color(0xFF2C3E70), Color(0xFF131B3C), Color(0xFF080B1E)],
    frame: [Color(0xFF5C7BFF), Color(0xFFFFF0B8)],
    turning: true,
    edge: FrameKind.crackle,
    decor: CardDecor.comStorm,
  ),
  CardStyle(
    'com-orbit',
    'Orbital Drop',
    colors: [Color(0xFF4A2370), Color(0xFF1B1140), Color(0xFF090719)],
    frame: [Color(0xFFFF7AC6), Color(0xFF8BE3FF)],
    turning: true,
    edge: FrameKind.orbit,
    decor: CardDecor.comOrbit,
  ),
  CardStyle(
    'com-glass',
    'Glass Cathedral',
    colors: [Color(0xFF5B1838), Color(0xFF220C24), Color(0xFF0D0713)],
    frame: [Color(0xFFFF4D6D), Color(0xFFFFD27A), Color(0xFF6FC8FF)],
    turning: true,
    edge: FrameKind.deco,
    decor: CardDecor.comGlass,
  ),
];

/// One per rank from Striker up, lowest first.
const comRankCardStyles = <CardStyle>[
  CardStyle(
    'com-striker',
    'Crossed Steel',
    colors: [Color(0xFF4B535F), Color(0xFF1F242C), Color(0xFF0D0F13)],
    frame: [Color(0xFF8C9AAB), Color(0xFFFFB07A)],
    turning: true,
    edge: FrameKind.chain,
    decor: CardDecor.comStriker,
  ),
  CardStyle(
    'com-vanguard',
    'Shield Wall',
    colors: [Color(0xFF1F5560), Color(0xFF0E2830), Color(0xFF071418)],
    frame: [Color(0xFFC98650), Color(0xFFFFE0B5)],
    turning: true,
    edge: FrameKind.chevron,
    decor: CardDecor.comVanguard,
  ),
  CardStyle(
    'com-ace',
    'Winged Ace',
    colors: [Color(0xFF741A2A), Color(0xFF2D0B16), Color(0xFF11060B)],
    frame: [Color(0xFFFF3B53), Color(0xFFFFE9E4)],
    turning: true,
    edge: FrameKind.diamonds,
    decor: CardDecor.comAce,
  ),
  CardStyle(
    'com-elite',
    'Amethyst Crown',
    colors: [Color(0xFF47267F), Color(0xFF1C1142), Color(0xFF0B0720)],
    frame: [Color(0xFF9B6BFF), Color(0xFFF1E0FF)],
    turning: true,
    edge: FrameKind.deco,
    decor: CardDecor.comElite,
  ),
  CardStyle(
    'com-legend',
    'Golden Oath',
    colors: [Color(0xFF243D78), Color(0xFF101C40), Color(0xFF080D20)],
    frame: [Color(0xFFE0A02E), Color(0xFFFFF3BF)],
    turning: true,
    edge: FrameKind.pearls,
    decor: CardDecor.comLegend,
  ),
];

enum _ComMote { ember, streak, leaf, shard, dust }

/// What drifts past each scene: its shape, two colours, and whether it rises.
(_ComMote, int, int, bool)? _comMotes(CardDecor decor) => switch (decor) {
  CardDecor.comDune => (_ComMote.dust, 0xffffc987, 0xffffe7bd, false),
  CardDecor.comTemple => (_ComMote.ember, 0xffd8ff7a, 0xff7dffb6, true),
  CardDecor.comStorm => (_ComMote.streak, 0xff9fb8ff, 0xffdfe8ff, false),
  CardDecor.comOrbit => (_ComMote.dust, 0xffff9ad6, 0xff9ce9ff, true),
  CardDecor.comGlass => (_ComMote.shard, 0xffff6b86, 0xff7fd0ff, false),
  CardDecor.comStriker => (_ComMote.ember, 0xffff9148, 0xffffd29a, true),
  CardDecor.comVanguard => (_ComMote.leaf, 0xffd99258, 0xffffdca8, false),
  CardDecor.comAce => (_ComMote.leaf, 0xffff4a5f, 0xffffffff, false),
  CardDecor.comElite => (_ComMote.shard, 0xffb48aff, 0xfff0dcff, true),
  CardDecor.comLegend => (_ComMote.ember, 0xffffc64a, 0xfffff2b8, true),
  _ => null,
};

void _paintComMote(Canvas canvas, Paint paint, (_ComMote, int, int, bool) mote, Offset at, double r, double alpha,
    double turn, bool other) {
  final (shape, one, two, _) = mote;
  final color = Color(other ? two : one);
  paint
    ..style = PaintingStyle.fill
    ..color = color.withValues(alpha: alpha);
  switch (shape) {
    case _ComMote.dust:
      canvas.drawCircle(at, r * .7, paint);
    case _ComMote.ember:
      canvas.drawCircle(at, r * .8, paint);
      paint.color = color.withValues(alpha: alpha * .22);
      canvas.drawCircle(at, r * 2.6, paint);
    case _ComMote.streak:
      paint.strokeWidth = r * .5;
      canvas.drawLine(at, at.translate(-r * 1.6, r * 6), paint);
    case _ComMote.leaf || _ComMote.shard:
      canvas.save();
      canvas.translate(at.dx, at.dy);
      canvas.rotate(turn);
      final path = Path()..moveTo(0, -r * 2);
      if (shape == _ComMote.shard) {
        path
          ..lineTo(r, 0)
          ..lineTo(0, r * 1.5)
          ..lineTo(-r * .8, 0);
      } else {
        path
          ..quadraticBezierTo(1.6 * r, 0, 0, r * 2)
          ..quadraticBezierTo(-1.2 * r, 0, 0, -r * 2);
      }
      canvas.drawPath(path..close(), paint);
      canvas.restore();
  }
}

// Same print grid as the first five: 320 units wide, the scene centred on
// (160, 90), with spare sky and ground for tall party slots. Every movement
// uses whole turns of the shared clock, so the loop has no seam.
extension _ComRankArt on _ComArt {
  /// The scene. False when it isn't one of these.
  bool drawRank(CardDecor decor) {
    switch (decor) {
      case CardDecor.comDune:
        _dune();
      case CardDecor.comTemple:
        _temple();
      case CardDecor.comStorm:
        _lighthouse();
      case CardDecor.comOrbit:
        _drop();
      case CardDecor.comGlass:
        _cathedral();
      case CardDecor.comStriker:
        _striker();
      case CardDecor.comVanguard:
        _vanguard();
      case CardDecor.comAce:
        _ace();
      case CardDecor.comElite:
        _elite();
      case CardDecor.comLegend:
        _legend();
      default:
        return false;
    }
    return true;
  }

  /// The foot of the card, drawn up from its bottom edge.
  void footRank(CardDecor decor) {
    switch (decor) {
      case CardDecor.comDune:
        still(100, () {
          hills(1, -24, 0x66803c3c, 1);
          hills(-1, -12, 0x88401d30, 4);
        });
      case CardDecor.comTemple:
        for (int i = 0; i < 14; i++) {
          final x = i * 25.0, sway = 3 * sin(phase + i);
          _frond(x, 12, 34 + 12 * sin(i * 5), -.5 + sway * .02, 0xff06201c);
          _frond(x, 12, 30 + 10 * cos(i * 3), .5 + sway * .02, 0xff082a24);
        }
      case CardDecor.comStorm:
        for (int i = 0; i < 4; i++) {
          final wave = swell(-24 + i * 7, phase + i * .9, 6);
          c.drawPath(wave, pen(0x55152350));
          c.drawPath(wave, pen(0x667f9aff, .8));
        }
      case CardDecor.comOrbit:
        for (final r in [420.0, 428.0, 440.0]) {
          disc(160, 396, r, 0x55ff8fd2, .8);
        }
      case CardDecor.comGlass:
        still(100, () {
          for (int i = 0; i < 8; i++) {
            _arch(4 + i * 40.0, -34, 32, 50, 0x55ff7a90, .9);
          }
        });
      default:
        final (_, one, two, _) = _comMotes(decor)!;
        // The rank cards share one plinth, so they read as a set.
        for (int i = 0; i < 3; i++) {
          final y = -7.0 - i * 7, w = 150.0 - i * 34;
          line(160 - w, y, 160 - 13 + i * 2, y, (i == 0 ? two : one) & 0x77ffffff, .9);
          line(160 + w, y, 160 + 13 - i * 2, y, (i == 0 ? two : one) & 0x77ffffff, .9);
        }
        poly(one & 0xaaffffff, [160, -25, 168, -14, 160, -3, 152, -14]);
        poly(two & 0xccffffff, [160, -25, 168, -14, 160, -14]);
    }
  }

  // ---- Shared pieces ----

  void _rays(double x, double y, double r, int count, int color, double turn, [double width = .5]) {
    final path = Path();
    for (int i = 0; i < count; i++) {
      final a = turn + i * 2 * pi / count, half = pi / count * width;
      path
        ..moveTo(x, y)
        ..lineTo(x + r * cos(a - half), y + r * sin(a - half))
        ..lineTo(x + r * cos(a + half), y + r * sin(a + half))
        ..close();
    }
    c.drawPath(
      path,
      pen(0xffffffff)
        ..shader = RadialGradient(colors: [Color(color), Color(color & 0x00ffffff)])
            .createShader(Rect.fromCircle(center: Offset(x, y), radius: r)),
    );
  }

  /// One gem per rank above the emblem.
  void _pips(int count, int color, int light) {
    for (int i = 0; i < count; i++) {
      final a = -pi / 2 + (i - (count - 1) / 2) * .19;
      final x = 160 + 128 * cos(a), y = 152 + 128 * sin(a);
      final r = 3.6 + .5 * sin(phase + i);
      poly(color, [x, y - r * 1.3, x + r, y, x, y + r * 1.3, x - r, y]);
      poly(light, [x, y - r * 1.3, x + r, y, x, y]);
    }
  }

  /// A blade standing on its hilt at the origin, [h] tall.
  void _sword(double h, int steel, int light, int hilt, int gem) {
    poly(steel, [-5, 0, -5, -h + 12, 0, -h, 5, -h + 12, 5, 0]);
    poly(light, [-5, 0, -5, -h + 12, 0, -h, 0, 0]);
    line(0, -4, 0, -h + 18, 0x88303848, 1.1);
    poly(hilt, [-19, -4, -13, 1, 13, 1, 19, -4, 17, 5, -17, 5]);
    box(-2.6, 5, 5.2, 17, 0xff2a1c1c);
    for (int i = 0; i < 4; i++) {
      line(-2.6, 7 + i * 4, 2.6, 9 + i * 4, hilt, .9);
    }
    disc(0, 25, 4.4, hilt);
    disc(0, 25, 2.2, gem);
    disc(0, 1, 2.6, gem);
  }

  Path _feather(double length, double width) => Path()
    ..moveTo(0, 0)
    ..quadraticBezierTo(length * .35, -width, length, -width * .15)
    ..quadraticBezierTo(length * .6, width * .75, 0, width * .35)
    ..close();

  /// A right-hand wing from the origin: [count] feathers from angle [from] to
  /// [to] (0 points right, negative up), the longest [length].
  void _wing(int count, double from, double to, double length, double width, int near, int far, int edge) {
    for (int i = 0; i < count; i++) {
      final t = i / (count - 1);
      c.save();
      c.rotate(from + (to - from) * t);
      final feather = _feather(length * (1 - .48 * t), width * (1 - .25 * t));
      c.drawPath(feather, pen(Color.lerp(Color(far), Color(near), t)!.toARGB32()));
      c.drawPath(feather, pen(edge, .7));
      c.restore();
    }
  }

  void _mirrored(double x, double y, void Function() draw) {
    for (final sign in [-1.0, 1.0]) {
      c.save();
      c.translate(x, y);
      c.scale(sign, 1);
      draw();
      c.restore();
    }
  }

  void _frond(double x, double y, double length, double lean, int color) {
    c.save();
    c.translate(x, y);
    c.rotate(lean);
    final path = Path()..moveTo(0, 0);
    for (int i = 1; i <= 7; i++) {
      final v = -length * i / 7, w = length * .3 * sin(i * pi / 8);
      path
        ..lineTo(-w, v - 3)
        ..lineTo(-1, v);
    }
    for (int i = 7; i >= 1; i--) {
      final v = -length * i / 7, w = length * .3 * sin(i * pi / 8);
      path
        ..lineTo(1, v)
        ..lineTo(w, v - 3);
    }
    c.drawPath(path..close(), pen(color));
    c.restore();
  }

  void _arch(double x, double y, double w, double h, int color, [double width = 0]) {
    c.drawPath(
      Path()
        ..moveTo(x, y + h)
        ..lineTo(x, y + w * .5)
        ..quadraticBezierTo(x + w * .06, y + w * .12, x + w / 2, y - w * .22)
        ..quadraticBezierTo(x + w * .94, y + w * .12, x + w, y + w * .5)
        ..lineTo(x + w, y + h)
        ..close(),
      pen(color, width),
    );
  }

  void _cloud(int part, double x, double y, double s, int color) =>
      sprite(part, x, y, Rect.fromLTRB(-43 * s, -29 * s, 45 * s, 16 * s), () {
        final ink = pen(color);
        for (final (dx, dy, r) in [(-30.0, 3.0, 11.0), (-15.0, -4.0, 15.0), (3.0, -9.0, 18.0), (21.0, -2.0, 14.0), (34.0, 4.0, 9.0)]) {
          c.drawCircle(Offset(dx * s, dy * s), r * s, ink);
        }
        c.drawRRect(
          RRect.fromRectAndRadius(Rect.fromLTRB(-41 * s, -2 * s, 43 * s, 13 * s), Radius.circular(7 * s)),
          ink,
        );
      });

  // ---- Missions ----

  void _camel(double x, double y, double s, double step, bool rider) {
    c.save();
    c.translate(x, y + sin(step) * .5);
    c.scale(s);
    const body = 0xff1c0c1c;
    c.drawPath(
      Path()
        ..moveTo(-13, -13)
        ..quadraticBezierTo(-10, -19, -6, -18)
        ..quadraticBezierTo(-1, -28, 4, -18)
        ..quadraticBezierTo(10, -18, 13, -15)
        ..quadraticBezierTo(17, -14, 18, -24)
        ..lineTo(19, -28)
        ..lineTo(27, -26)
        ..lineTo(26, -23)
        ..lineTo(22, -23)
        ..quadraticBezierTo(22, -9, 11, -9)
        ..lineTo(-11, -9)
        ..close(),
      pen(body),
    );
    for (int i = 0; i < 4; i++) {
      final hip = const [-10.0, -7.0, 8.0, 11.0][i], swing = 3 * sin(step + i * pi / 2);
      line(hip, -10, hip + swing * .3, -4, body, 2);
      line(hip + swing * .3, -4, hip + swing, 1, body, 1.4);
    }
    line(-13, -14, -16, -7, body, 1);
    if (rider) {
      poly(0xff1c0c1c, [-4, -22, -2, -34, 3, -34, 6, -22]);
      disc(.5, -36, 3, 0xff1c0c1c);
      poly(0xffff6a4a, [-3, -36, 4, -36, 3, -33, -9 - 2 * sin(step), -30]);
    } else {
      poly(0xffb8443f, [-5, -20, 1, -25, 7, -19, 6, -12, -4, -12]);
      line(-4.5, -16, 6.5, -16, 0xffffc27a, 1);
    }
    c.restore();
  }

  double _crest(double x, double y, double height, double shift) =>
      y - height * (.5 + .5 * sin(x * .017 + shift)) - 3 * sin(x * .05 + shift);

  void _ridge(double y, double height, double shift, int light, int shade) {
    double top(double x) => _crest(x, y, height, shift);
    final path = Path()..moveTo(-4, 480);
    for (double x = -4; x <= end + 4; x += 4) {
      path.lineTo(x, top(x));
    }
    c.drawPath(
      path
        ..lineTo(end + 4, 480)
        ..close(),
      pen(light),
    );
    // The lee side of each crest falls into shadow.
    final lee = Path()..moveTo(-4, top(-4));
    for (double x = -4; x <= end + 4; x += 4) {
      lee.lineTo(x, top(x));
    }
    for (double x = end + 4; x >= -4; x -= 4) {
      lee.lineTo(x, top(x - 26) + 15 + height * .55 + 5 * sin(x * .031 + shift * 2));
    }
    c.drawPath(lee..close(), pen(shade));
  }

  /// The wind's marks on a [_ridge], creeping along it.
  void _ripples(double y, double height, double shift, int shade) {
    final ripples = Path();
    for (int i = 0; i < 3; i++) {
      for (double x = -4; x <= end + 4; x += 8) {
        final v = _crest(x, y, height, shift) + height * .7 + 20 + i * 6 + 1.6 * sin(x * .08 + i + phase);
        x < 0 ? ripples.moveTo(x, v) : ripples.lineTo(x, v);
      }
    }
    c.drawPath(ripples, pen(shade & 0x66ffffff, .8));
  }

  void _dune() {
    sky(const [Color(0xff221446), Color(0xffa63c61), Color(0xffffbd66)]);
    stars(38, 0xbbffe6c4);
    still(0, () {
      glow(214, 88, 116, 0xffff8a4a);
      disc(214, 86, 40, 0xffffd98c);
      disc(214, 86, 46, 0x88ffe9b8, .8);
      disc(70, 38, 13, 0xffffc9b0);
      disc(66, 35, 12, 0xff5a2656);
    });
    for (int i = 0; i < 4; i++) {
      final x = 130 + i * 22 + 10 * sin(phase + i);
      line(x, 66 + i * 9, x + 74, 66 + i * 9, 0x99ff9c6b, 2);
    }
    still(1, () {
      // Far mesas and a wind-cut arch.
      poly(0xff8c3a58, [0, 101, 18, 98, 26, 83, 58, 82, 68, 99, 100, 104, 320, 104, 320, 170, 0, 170]);
      c.drawPath(
        Path()
          ..moveTo(256, 122)
          ..quadraticBezierTo(258, 82, 270, 66)
          ..quadraticBezierTo(292, 50, 316, 62)
          ..lineTo(330, 60)
          ..lineTo(330, 122)
          ..lineTo(306, 122)
          ..quadraticBezierTo(308, 82, 293, 80)
          ..quadraticBezierTo(277, 82, 275, 122)
          ..close(),
        pen(0xff6b2a4a),
      );
      line(270, 67, 258, 106, 0xffffab70, 1.4);
      _ridge(121, 15, 2.2, 0xffe27a4d, 0xffa9484f);
    }, top: 56);
    _ripples(121, 15, 2.2, 0xffa9484f);
    still(2, () => _ridge(138, 14, .2, 0xffc45a48, 0xff7c2f48), top: 119);
    _ripples(138, 14, .2, 0xff7c2f48);
    for (int i = 0; i < 5; i++) {
      final x = 62 + i * 37.0;
      final y = 138 - 7 - 7 * sin(x * .017 + .2) - 3 * sin(x * .05 + .2);
      line(x + 16, y - 11, x + 34, y - 12, 0xff1c0c1c, .6);
      _camel(x, y, .82, phase * 3 + i * 1.7, i == 4 || i == 1);
    }
    still(3, () => _ridge(165, 17, 3.6, 0xff8a3547, 0xff4b1a37), top: 143);
    _ripples(165, 17, 3.6, 0xff4b1a37);
    for (int i = 0; i < 7; i++) {
      final x = (i * 57.0 + 20 * sin(phase + i * 2)) % 300;
      line(x, 128 + i * 6, x + 30, 126 + i * 6, 0x55ffdca8, .9);
    }
  }

  /// The temple's six steps, with a stair up the middle.
  void _steps() {
    for (int i = 0; i < 6; i++) {
      final y = 143.0 - i * 14, w = 92.0 - i * 13;
      box(160 - w, y, w * 2, 15, i.isEven ? 0xff2d5b4a : 0xff274f43);
      box(160 - w, y, w * 2, 2.4, 0xff9cc48a);
      box(160 + w * .45, y + 2.4, w * .55, 12.6, 0x55061f1c);
      for (int j = 0; j < 9 - i; j++) {
        final x = 160 - w + 6 + j * (w * 2 - 12) / (9 - i);
        line(x, y + 3, x, y + 14, 0x5507221d, .9);
      }
    }
  }

  /// The moss on [_steps] and the lit house on top.
  void _doorway() {
    for (int i = 0; i < 6; i++) {
      final y = 143.0 - i * 14, w = 92.0 - i * 13;
      for (int j = 0; j < 4; j++) {
        final x = 160 - w + ((i * 47 + j * 61) % (w * 2));
        line(x, y + 2, x + 1.5 * sin(phase + j), y + 7 + (j * 5 + i) % 9, 0xff5ac46b, 1.6);
      }
    }
    still(1, () {
      poly(0xff3b7058, [143, 158, 151, 73, 169, 73, 177, 158]);
      for (int i = 0; i < 17; i++) {
        final y = 76 + i * 5.0, w = 9 + (y - 73) * .095;
        line(160 - w, y, 160 + w, y, 0xff17392f, 1.3);
      }
      box(134, 46, 52, 28, 0xff2f6350);
      poly(0xff3f7c61, [128, 47, 137, 36, 183, 36, 192, 47]);
      poly(0xff2a5847, [139, 36, 145, 27, 175, 27, 181, 36]);
      line(128, 47, 192, 47, 0xffb8dc98, 1.6);
    }, at: const Rect.fromLTRB(126, 25, 194, 160));
    glow(160, 62, 30 + 3 * sin(phase * 2), 0xffffe36b);
    box(152, 52, 16, 22, 0xfffff0a0);
    poly(0xffffc94a, [152, 74, 155, 57, 165, 57, 168, 74]);
    for (final x in [142.0, 178.0]) {
      disc(x, 60, 4, 0xff17392f);
      disc(x, 60, 1.8, 0xff8dffb0);
    }
  }

  void _temple() {
    sky(const [Color(0xff06302f), Color(0xff1c8566), Color(0xffe3ff9c)]);
    glow(160, 56, 128, 0xffd9ff8f);
    _rays(160, 42, 190, 13, 0x55f4ffcf, .06 * sin(phase), .42);
    still(0, () {
      hills(1, 96, 0xff2b8a6a, 1);
      hills(-1, 104, 0xff1b6653, 3);
      _steps();
    });
    _doorway();
    // Falls on both sides.
    _mirrored(160, 0, () {
      still(2, () {
        poly(0xff14463b, [104, 70, 126, 60, 176, 52, 176, 190, 98, 190]);
        poly(0xff0d342e, [138, 58, 176, 50, 176, 190, 132, 190]);
        poly(0xffa9ffe6, [112, 69, 130, 63, 129, 168, 109, 168]);
        for (int i = 0; i < 6; i++) {
          line(113.4 + i * 3, 66, 112.6 + i * 3, 168, 0x552b9a8c, .8);
        }
      }, at: const Rect.fromLTRB(96, 49, 178, 191));
      for (int i = 0; i < 6; i++) {
        final x = 112 + i * 3.0, t = (phase / (2 * pi) * 3 + i * .37) % 1;
        line(x, 68 + t * 76, x, 84 + t * 82, 0xffffffff, 1.3);
      }
      glow(120, 160, 26, 0x99d8fff2);
    });
    box(0, 156, 320, 320, 0xff0b2f2a);
    for (int i = 0; i < 12; i++) {
      final x = 160 + 60 * sin(i * 7 + phase);
      line(x - 16, 158 + i * 2, x + 16, 158 + i * 2, 0x7787e8c0, 1);
    }
    // Leaves close to the eye.
    for (int side = 0; side < 2; side++) {
      c.save();
      if (side == 1) {
        c.translate(320, 0);
        c.scale(-1, 1);
      }
      final sway = .035 * sin(phase + side * 2);
      _frond(-4, 178, 96, .42 + sway, 0xff052420);
      _frond(6, 184, 82, .84 + sway, 0xff07302a);
      _frond(-10, 172, 104, .12 + sway, 0xff041c1a);
      _frond(-8, -14, 74, 2.25 - sway, 0xff041c1a);
      _frond(24, -20, 58, 2.75 - sway, 0xff07302a);
      c.restore();
    }
  }

  /// The lighthouse and the keeper's cottage on their cliff.
  void _tower() {
    poly(0xffe6eaf8, [221, 120, 225, 62, 239, 62, 244, 120]);
    for (int i = 0; i < 3; i++) {
      final y = 70 + i * 18.0, w = 7 + (y - 62) * .07;
      poly(0xffd8405a, [232 - w - .5, y, 232 + w - .3, y, 232 + w + .5, y + 9, 232 - w - 1, y + 9]);
    }
    poly(0x55101a40, [233, 62, 239, 62, 244, 120, 234, 120]);
    box(218, 59, 28, 4, 0xff0d1330);
    box(224, 43, 16, 16, 0xfffff2ae);
    line(232, 43, 232, 59, 0xff0d1330, 1);
    poly(0xffd8405a, [221, 43, 232, 32, 243, 43]);
    line(232, 32, 232, 26, 0xff0d1330, 1.2);
    box(230, 108, 7, 12, 0xff0d1330);
    box(254, 108, 24, 14, 0xff1a2450);
    poly(0xff0d1330, [250, 109, 266, 98, 282, 109]);
    box(261, 112, 5, 5, 0xffffd97a);
  }

  void _lighthouse() {
    sky(const [Color(0xff070a24), Color(0xff26346f), Color(0xff7c8fd0)]);
    stars(24, 0x88cdd8ff);
    // Two strikes a loop, each a short flicker.
    final beat = (phase / pi) % 1;
    final flash = beat < .12 ? (1 - beat / .12) * (.6 + .4 * cos(beat * 260)) : 0.0;
    if (flash > 0) glow(74, 40, 130, (((flash * 190).round() << 24) | 0x00c8d6ff));
    for (final (i, (x, y, s, color)) in const [
      (60.0, 24.0, 1.5, 0xff2a376f), (176.0, 14.0, 1.7, 0xff232f63), (290.0, 26.0, 1.4, 0xff2a376f),
      (18.0, 40.0, 1.1, 0xff35457f), (116.0, 34.0, 1.2, 0xff35457f),
    ].indexed) {
      _cloud(10 + i, x + 6 * sin(phase + y), y, s, color);
    }
    // Always some light in the cloud, brighter on the strike.
    final bolt = [78.0, 44.0, 66.0, 70.0, 78.0, 69.0, 60.0, 98.0, 74.0, 95.0, 58.0, 128.0];
    final path = Path()..moveTo(bolt[0], bolt[1]);
    for (int i = 2; i < bolt.length; i += 2) {
      path.lineTo(bolt[i], bolt[i + 1]);
    }
    final lit = (70 + flash * 185).round() << 24;
    c.drawPath(path, pen(lit | 0x008fa8ff, 4.5));
    c.drawPath(path, pen(lit | 0x00f4f7ff, 1.6));
    line(66, 70, 48, 88, lit | 0x00c4d2ff, 1.1);
    line(74, 95, 90, 110, lit | 0x00c4d2ff, 1.1);
    // The beam sweeps across the sea and back.
    c.save();
    c.translate(232, 50);
    for (final (reach, spread, alpha) in [(300.0, 34.0, 0x55), (280.0, 17.0, 0x88)]) {
      c.save();
      c.rotate(.22 * sin(phase) - .02);
      c.drawPath(
        Path()
          ..moveTo(0, -3)
          ..lineTo(-reach, -spread)
          ..lineTo(-reach, spread)
          ..lineTo(0, 3)
          ..close(),
        pen(0xffffffff)
          ..shader = LinearGradient(colors: [const Color(0x00fff0b0), Color((alpha << 24) | 0x00fff0b0)])
              .createShader(Rect.fromLTRB(-reach, -spread, 0, spread)),
      );
      c.restore();
    }
    c.restore();
    box(0, 124, 320, 360, 0xff16224d);
    for (int i = 0; i < 2; i++) {
      final wave = swell(127 + i * 9, phase + i * 2, 4);
      c.drawPath(wave, pen(i == 0 ? 0xff1b2b5e : 0xff142250));
      c.drawPath(wave, pen(0x887f9aff, 1));
    }
    still(0, () {
      // Cliff and tower.
      poly(0xff0d1330, [184, 190, 192, 152, 200, 146, 204, 128, 214, 120, 250, 116, 278, 124, 330, 112, 330, 480, 184, 480]);
      poly(0xff1e2a58, [204, 128, 214, 120, 250, 116, 278, 124, 330, 112, 330, 118, 276, 131, 248, 123, 216, 127, 206, 140]);
      _tower();
    }, at: Rect.fromLTRB(183, 24, 321, view.bottom + 1));
    glow(232, 51, 34 + 4 * sin(phase * 2), 0xccfff0a8);
    for (int i = 0; i < 4; i++) {
      final wave = swell(146 + i * 9, phase + i * 1.4, 6 + i * 1.5);
      c.drawPath(wave, pen(const [0xff1d2f69, 0xff16245a, 0xff101b46, 0xff0a1231][i]));
      c.drawPath(wave, pen(0xaa9db4ff, 1.3));
    }
    for (int i = 0; i < 5; i++) {
      final burst = .5 + .5 * sin(phase * 2 + i);
      disc(188 + i * 5, 149 - burst * (12 - i), 1.6 + burst, 0xccdfe8ff);
    }
    final rain = <double>[];
    for (int i = 0; i < 34; i++) {
      final t = (phase / (2 * pi) * 4 + i * .618) % 1;
      final x = (i * 41.0) % 340, y = -10 + t * 180;
      rain.addAll([x - y * .16, y, x - y * .16 - 2.4, y + 14]);
    }
    lines(rain, 0x449fb8ff, .8);
  }

  static const _planet = Offset(206, 66);
  static const _tilt = -.32;

  /// The ringed planet, back to front: the far half of its rings, [_globe], [_night], the near half.
  void _rings(bool front) {
    c.save();
    c.translate(_planet.dx, _planet.dy);
    c.rotate(_tilt);
    for (final (r, w, color) in [(62.0, 3.0, 0xccffc3ea), (70.0, 6.5, 0xbbd77adf), (79.0, 2.2, 0xcc9ce9ff), (86.0, 1.0, 0x99ffffff)]) {
      c.drawArc(Rect.fromCenter(center: Offset.zero, width: r * 2, height: r * .5), front ? 0 : pi, pi, false, pen(color, w));
    }
    c.restore();
  }

  void _globe() {
    glow(_planet.dx, _planet.dy, 74, 0xaaff7ac6);
    c.save();
    c.clipPath(Path()..addOval(Rect.fromCircle(center: _planet, radius: 42)));
    disc(_planet.dx, _planet.dy, 42, 0xffff9d7a);
    c.translate(_planet.dx, _planet.dy);
    c.rotate(_tilt);
    for (final (y, h, color) in [
      (-34.0, 9.0, 0xffffc08c), (-20.0, 6.0, 0xfff0708a), (-9.0, 11.0, 0xffffb58a), (6.0, 7.0, 0xffd9558f), (18.0, 5.0, 0xffff9f8f), (27.0, 12.0, 0xffb8428c),
    ]) {
      box(-50, y, 100, h, color);
    }
    c.restore();
  }

  /// Night on the planet's side away from the light.
  void _night() {
    c.save();
    c.clipPath(Path()..addOval(Rect.fromCircle(center: _planet, radius: 42)));
    c.drawPath(
      Path.combine(
        PathOperation.difference,
        Path()..addOval(Rect.fromCircle(center: _planet, radius: 43)),
        Path()..addOval(Rect.fromCircle(center: _planet.translate(-17, -13), radius: 47)),
      ),
      pen(0x99200a3c),
    );
    c.restore();
  }

  /// A troop carrier round the origin.
  void _carrier() {
    poly(0xff120a2c, [-46, 0, -30, -8, 34, -10, 58, -2, 40, 6, -34, 8]);
    poly(0xff3d2670, [-30, -8, 34, -10, 58, -2, -40, -2]);
    box(-8, -17, 20, 9, 0xff120a2c);
    box(-4, -14, 12, 2, 0xff8fe9ff);
    glow(-47, 1, 16, 0xff7fdcff);
  }

  /// A falling pod and its trail, [fade] its opacity as a colour's top byte.
  void _pod(int fade) {
    poly((fade ~/ 2 & 0xff000000) | 0x00ff7a4a, [-4, 0, 0, -56, 4, 0]);
    poly(fade | 0x00ffe08a, [-2, 0, 0, -32, 2, 0]);
    poly(fade | 0x00190f38, [-5, -5, 5, -5, 6, 4, 0, 11, -6, 4]);
    line(-4, 5, 0, 10, fade | 0x00ffb36b, 1.8);
    line(4, 5, 0, 10, fade | 0x00ffb36b, 1.8);
  }

  void _drop() {
    sky(const [Color(0xff0a0620), Color(0xff391a66), Color(0xffa13d8f)]);
    glow(60, 40, 110, 0x887a3dff);
    stars(80, 0xffffe2fb);
    still(0, () {
      _rings(false);
      _globe();
    }, at: Rect.fromCircle(center: _planet, radius: 88));
    c.save();
    c.translate(_planet.dx, _planet.dy);
    c.rotate(_tilt);
    c.drawOval(Rect.fromCenter(center: Offset(14 + 6 * sin(phase), 9), width: 18, height: 8), pen(0xffffe3c4));
    c.restore();
    const world = Offset(150, 477);
    still(1, () {
      _night();
      _rings(true);
      // The world below, its air lit along the edge.
      disc(150, 470, 344, 0x55ff8fd2);
      disc(150, 474, 342, 0xffffb7e6);
      disc(world.dx, world.dy, 341, 0xff2b1657);
      c.save();
      c.clipPath(Path()..addOval(Rect.fromCircle(center: world, radius: 341)));
      for (int i = 0; i < 9; i++) {
        final x = 20 + i * 36.0;
        line(x, 146 + 5 * cos(i * 2.0), x + 24, 145 + 5 * cos(i * 2.0), 0xaa6c3bb0, 3);
      }
      c.restore();
    }, top: 20);
    // City lights, on the world and not in the air above it.
    for (int i = 0; i < 9; i++) {
      for (int j = 0; j < 5; j++) {
        final at = Offset(20 + i * 36.0 + j * 5, 154 + (i * j * 7) % 14);
        if ((at - world).distance > 341) continue;
        disc(at.dx, at.dy, .9, sin(phase + i + j) > -.4 ? 0xffffd98a : 0x66ffd98a);
      }
    }
    // Carrier overhead.
    c.save();
    c.translate(66 + 3 * sin(phase), 34);
    still(2, _carrier, at: const Rect.fromLTRB(-64, -19, 60, 19));
    for (int i = 0; i < 6; i++) {
      disc(-24 + i * 11, 2, 1, sin(phase * 2 + i) > 0 ? 0xffffe08a : 0xff8fe9ff);
    }
    c.restore();
    // Pods falling to the surface.
    for (int i = 0; i < 5; i++) {
      final t = (phase / (2 * pi) * 2 + i * .39) % 1;
      final x = 58 + i * 17 + t * 46, y = 44 + t * 104, s = .7 + (i % 3) * .22;
      final fade = (sin(t * pi) * 255).round().clamp(0, 255) << 24;
      c.save();
      c.translate(x, y);
      c.rotate(-.42);
      c.scale(s);
      _pod(fade);
      c.restore();
    }
  }

  static const _glass = [0xffff3f5f, 0xffffc24d, 0xff3fa9ff, 0xffb14dff, 0xff34d6a4, 0xffff7a3d];

  /// Stained glass with the light behind it slowly changing.
  int _lit(int color, int i) {
    final t = .72 + .28 * sin(phase + i * 1.1);
    return Color.lerp(const Color(0xff2a0f28), Color(color), t)!.toARGB32();
  }

  /// The rose window round (160, 78): lit glass, then its leading and shine.
  void _rose() {
    c.save();
    c.translate(160, 78);
    const rose = Rect.fromLTRB(-104, -104, 104, 104);
    still(5, () {
      glow(0, 0, 104, 0xaaff5a6e);
      disc(0, 0, 64, 0xff130818);
      disc(0, 0, 62, 0xffc98a4a, 1.6);
    }, at: rose);
    final petal = Path()
      ..moveTo(0, -20)
      ..cubicTo(-14, -34, -13, -48, 0, -52)
      ..cubicTo(13, -48, 14, -34, 0, -20)
      ..close();
    for (int i = 0; i < 12; i++) {
      c.save();
      c.rotate(i * pi / 6);
      c.drawPath(petal, pen(_lit(_glass[i % 6], i)));
      c.rotate(pi / 12);
      disc(0, -54, 4.8, _lit(_glass[(i + 2) % 6], i + 3));
      c.restore();
    }
    still(6, () {
      for (int i = 0; i < 12; i++) {
        c.save();
        c.rotate(i * pi / 6);
        poly(0x55ffffff, [0, -24, -6, -40, 0, -49]);
        c.drawPath(petal, pen(0xff130818, 1.8));
        c.rotate(pi / 12);
        disc(0, -54, 4.8, 0xff130818, 1.3);
        c.restore();
      }
    }, at: const Rect.fromLTRB(-62, -62, 62, 62));
    for (int i = 0; i < 12; i++) {
      c.save();
      c.rotate(i * pi / 6 + pi / 12);
      poly(_lit(_glass[(i + 4) % 6], i + 5), [0, -29, -3.4, -23, 0, -17, 3.4, -23]);
      c.restore();
    }
    disc(0, 0, 17, 0xff130818);
    for (int i = 0; i < 8; i++) {
      c.save();
      c.rotate(i * pi / 4 + pi / 8);
      poly(_lit(_glass[i % 2], i), [0, 0, -5.4, -12, 0, -15, 5.4, -12]);
      c.restore();
    }
    disc(0, 0, 4.5, 0xfffff3c4);
    c.restore();
  }

  void _cathedral() {
    sky(const [Color(0xff0c0716), Color(0xff2a1130), Color(0xff57203c)]);
    still(0, () {
      // Vault ribs meeting over the window.
      for (int i = 0; i < 5; i++) {
        final x = i * 22.0;
        for (final sign in [-1, 1]) {
          c.drawPath(
            Path()
              ..moveTo(160 + sign * (170 - x * .3), 190)
              ..quadraticBezierTo(160 + sign * (150 - x), 10 - i * 6, 160, -46 - i * 10),
            pen(i.isEven ? 0xff3a1a38 : 0xff1a0b1f, 5),
          );
        }
      }
    });
    // Two lancets each side.
    _mirrored(160, 0, () {
      for (int k = 0; k < 2; k++) {
        final x = 82 + k * 38.0;
        still(1 + k, () => _arch(x - 3, 47 + k * 7, 32, 106, 0xff130818), at: Rect.fromLTRB(x - 4, 38 + k * 7, x + 30, 154 + k * 7));
        _arch(x, 52 + k * 7, 26, 97, _lit(_glass[k + 2], k));
        c.save();
        c.clipRect(Rect.fromLTWH(x, 62 + k * 7, 26, 86));
        for (int j = 0; j < 6; j++) {
          final y = 72 + k * 7 + j * 15.0;
          poly(_lit(_glass[(j + k) % 6], j + k), [x + 13, y - 9, x + 24, y, x + 13, y + 9, x + 2, y]);
        }
        c.restore();
        // The leading over the glass.
        still(3 + k, () {
          line(x + 13, 48 + k * 7, x + 13, 150, 0xff130818, 1.4);
          for (int j = 0; j < 6; j++) {
            line(x, 64 + k * 7 + j * 15, x + 26, 64 + k * 7 + j * 15, 0xff130818, 1.1);
          }
        }, at: Rect.fromLTRB(x - 1, 47 + k * 7, x + 27, 152));
      }
    });
    _rose();
    // Coloured light across the floor.
    box(0, 150, 320, 330, 0xff150a1b);
    for (int i = 0; i < 6; i++) {
      final x = 95 + i * 26.0, lean = (i - 2.5) * 13 + 5 * sin(phase);
      poly((_lit(_glass[i], i) & 0x00ffffff) | 0x3a000000, [x - 5, 92, x + 5, 92, x + 14 + lean, 186, x - 14 + lean, 186]);
      c.drawOval(Rect.fromCenter(center: Offset(x + lean * .8, 162), width: 30, height: 7), pen((_lit(_glass[i], i) & 0x00ffffff) | 0x99000000));
    }
    _mirrored(160, 0, () {
      still(7, () {
        for (int i = 0; i < 5; i++) {
          final x = 46 + i * 21.0, h = 11 + (i * 5) % 9;
          box(x, 158.0 - h, 4, h + 12, 0xffe9d3b4);
          glow(x + 2, 153.0 - h, 13, 0xaaffb04a);
        }
      }, at: const Rect.fromLTRB(34, 119, 146, 171));
      for (int i = 0; i < 5; i++) {
        final x = 46 + i * 21.0, h = 11 + (i * 5) % 9;
        final flick = 1.2 * sin(phase * 3 + i * 2);
        poly(0xffffe9a0, [x, 157.0 - h, x + 2 + flick * .5, 148.0 - h, x + 4, 157.0 - h]);
      }
    });
  }

  // ---- Ranks ----

  /// Crossed swords on a round, riveted target ring at (160, 88).
  void _steel() {
    disc(160, 88, 54, 0xff1b1f26);
    disc(160, 88, 52, 0xff59636f, 5);
    disc(160, 88, 44, 0xff2c323b);
    disc(160, 88, 43, 0xff8894a3, 1);
    for (int i = 0; i < 12; i++) {
      final p = const Offset(160, 88) + Offset.fromDirection(i * pi / 6 + pi / 12, 52);
      disc(p.dx, p.dy, 1.9, 0xffd3dce6);
    }
    for (final r in [30.0, 18.0]) {
      disc(160, 88, r, 0xff48515d, 1.6);
    }
    for (int i = 0; i < 2; i++) {
      c.save();
      c.translate(160, 88);
      c.scale(i == 0 ? -1 : 1, 1);
      c.rotate(.82);
      c.translate(0, 36);
      _sword(104, 0xff8b98a8, 0xfff0f5fa, 0xffb5753f, 0xffff6b35);
      c.restore();
    }
  }

  /// Sparks where the edges of [_steel] meet.
  void _sparks() {
    final spark = .6 + .4 * sin(phase * 3);
    glow(160, 86, 20 + 10 * spark, 0xffffb560);
    for (int i = 0; i < 10; i++) {
      final p = Offset.fromDirection(i * pi / 5 + .3, 7 + 13 * spark * (i.isEven ? 1 : .55));
      line(160 + p.dx * .3, 86 + p.dy * .3, 160 + p.dx, 86 + p.dy, 0xfffff0c8, 1.3);
    }
  }

  void _striker() {
    sky(const [Color(0xff14171d), Color(0xff363d48), Color(0xffa3512a)]);
    glow(160, 150, 150, 0xffff7a33);
    _rays(160, 88, 180, 16, 0x33cbd6e4, phase / 16, .5);
    still(0, _steel, at: const Rect.fromLTRB(60, -10, 260, 190));
    _sparks();
    _pips(1, 0xffb5753f, 0xffffd9b0);
    box(0, 158, 320, 320, 0xff0f1115);
    poly(0xff191d23, [64, 152, 256, 152, 236, 160, 208, 166, 208, 190, 112, 190, 112, 166, 84, 160]);
    line(64, 152, 256, 152, 0xffff9a52, 1.6);
  }

  void _vanguard() {
    sky(const [Color(0xff0b2a35), Color(0xff2f7c84), Color(0xffffcb8a)]);
    glow(160, 118, 140, 0xffffc27a);
    _rays(160, 118, 230, 18, 0x66fff0cf, phase / 18, .46);
    // Ranks of spears, every third one flying a pennant.
    (double, double) spear(int row, int i) {
      final x = 6 + i * 25.6 + row * 12;
      return (x, 38 + row * 14 + (x - 160).abs() * .13);
    }

    for (int row = 0; row < 2; row++) {
      still(row, () {
        if (row == 0) {
          hills(1, 122, 0xff2b6a70, 2);
          hills(-1, 132, 0xff1c4a52, 5);
        }
        for (int i = 0; i < 13; i++) {
          final (x, top) = spear(row, i);
          line(x, top, x, 200, row == 0 ? 0xff16383f : 0xff0c2329, row == 0 ? 1.6 : 2.2);
          poly(row == 0 ? 0xff7fb3b0 : 0xffe9c79a, [x, top - 11, x + 3.4, top, x, top + 4, x - 3.4, top]);
        }
      }, top: 25);
      for (int i = (3 - row) % 3; i < 13; i += 3) {
        final (x, top) = spear(row, i);
        final wave = 3 * sin(phase * 2 + i);
        c.drawPath(
          Path()
            ..moveTo(x, top + 7)
            ..quadraticBezierTo(x + 9, top + 3 + wave, x + 21, top + 9 - wave)
            ..lineTo(x + 14, top + 13)
            ..lineTo(x + 21, top + 18 - wave)
            ..quadraticBezierTo(x + 9, top + 15 + wave, x, top + 20)
            ..close(),
          pen(row == 0 ? 0xffb8663a : 0xffd98246),
        );
      }
    }
    still(2, () {
      // Wall of shields behind the great one.
      for (int i = 0; i < 9; i++) {
        if (i == 4) continue;
        final x = i * 40.0, y = 136 + (i - 4).abs() * 1.6;
        _shield(x, y, .52, 0xff1b4a52, 0xff27636a, 0xffb8794a);
      }
      _greatShield();
    }, top: 30);
    _glint();
    _pips(2, 0xffc98650, 0xffffe7c4);
    box(0, 172, 320, 300, 0xff081a1f);
  }

  /// The great shield with its two chevrons, at (160, 90).
  void _greatShield() {
    _shield(160, 90, 1.2, 0xff14535c, 0xff1f7b82, 0xffe0a064);
    c.save();
    c.translate(160, 90);
    for (int i = 0; i < 2; i++) {
      final y = -14 + i * 19.0;
      poly(0xffffdca8, [-23, y + 12, 0, y - 6, 23, y + 12, 23, y + 21, 0, y + 3, -23, y + 21]);
      poly(0xffc98650, [0, y - 6, 23, y + 12, 23, y + 21, 0, y + 3]);
    }
    c.restore();
  }

  /// A slow glint down the face of [_greatShield].
  void _glint() {
    c.save();
    c.translate(160, 90);
    c.save();
    c.clipPath(_shieldPath(1.2));
    final x = -90 + 180 * ((phase / pi) % 1);
    poly(0x44ffffff, [x, -60, x + 14, -60, x - 16, 70, x - 30, 70]);
    c.restore();
    c.restore();
  }

  Path _shieldPath(double s) => Path()
    ..moveTo(0, -48 * s)
    ..quadraticBezierTo(18 * s, -40 * s, 36 * s, -41 * s)
    ..quadraticBezierTo(41 * s, 18 * s, 0, 48 * s)
    ..quadraticBezierTo(-41 * s, 18 * s, -36 * s, -41 * s)
    ..quadraticBezierTo(-18 * s, -40 * s, 0, -48 * s)
    ..close();

  void _shield(double x, double y, double s, int dark, int light, int rim) {
    c.save();
    c.translate(x, y);
    c.drawPath(_shieldPath(s), pen(dark));
    c.save();
    c.clipRect(Rect.fromLTRB(-50 * s, -60 * s, 0, 60 * s));
    c.drawPath(_shieldPath(s), pen(light));
    c.restore();
    c.drawPath(_shieldPath(s), pen(rim, 4.2 * s));
    c.drawPath(_shieldPath(s * .86), pen(0x88ffe6c0, .9));
    c.restore();
  }

  /// The ace of spades on its beating wings, round (160, 90).
  void _wingedSpade() {
    final beat = .06 * sin(phase * 2);
    _mirrored(160, 92, () {
      c.translate(18, 4);
      sprite(0, 0, 0, const Rect.fromLTRB(-14, -110, 112, 70), () {
        _wing(9, -.86, .5, 108, 13, 0xffffffff, 0xffff8f92, 0x88701022);
      }, beat * .8);
      sprite(1, 0, 0, const Rect.fromLTRB(-12, -66, 66, 50), () {
        _wing(6, -.62, .5, 62, 11, 0xffffffff, 0xffffd2cf, 0x88701022);
      }, beat * .8);
    });
    Path spade(double s) => Path()
      ..moveTo(0, -46 * s)
      ..cubicTo(8 * s, -26 * s, 40 * s, -12 * s, 36 * s, 12 * s)
      ..cubicTo(33 * s, 30 * s, 12 * s, 28 * s, 6 * s, 16 * s)
      ..quadraticBezierTo(7 * s, 32 * s, 17 * s, 40 * s)
      ..lineTo(-17 * s, 40 * s)
      ..quadraticBezierTo(-7 * s, 32 * s, -6 * s, 16 * s)
      ..cubicTo(-12 * s, 28 * s, -33 * s, 30 * s, -36 * s, 12 * s)
      ..cubicTo(-40 * s, -12 * s, -8 * s, -26 * s, 0, -46 * s)
      ..close();
    c.save();
    c.translate(160, 90);
    still(2, () {
      c.drawPath(spade(1.13), pen(0xffffe9e4));
      c.drawPath(spade(1.04), pen(0xffb01230));
      c.drawPath(spade(.97), pen(0xff14060c));
      c.save();
      c.clipRect(const Rect.fromLTRB(-50, -60, 0, 60));
      c.drawPath(spade(.88), pen(0xff3a0d1a));
      c.restore();
      c.drawPath(spade(.88), pen(0xffff4a5f, .9));
      // A star cut into it.
      final star = Path();
      for (int i = 0; i < 10; i++) {
        final p = Offset.fromDirection(-pi / 2 + i * pi / 5, i.isEven ? 15 : 6.4).translate(0, 3);
        i == 0 ? star.moveTo(p.dx, p.dy) : star.lineTo(p.dx, p.dy);
      }
      c.drawPath(star..close(), pen(0xffffffff));
      poly(0xffff9aa0, [0, 3, 0, -12, 3.8, -2.2]);
    }, at: const Rect.fromLTRB(-46, -54, 46, 48));
    glow(0, 3, 24 + 3 * sin(phase), 0x88ff8a8f);
    c.restore();
  }

  void _ace() {
    sky(const [Color(0xff16050c), Color(0xff6b0f24), Color(0xffff5a4e)]);
    glow(160, 88, 140, 0xffff3d4f);
    _rays(160, 88, 220, 20, 0x66ffb0a8, phase / 20, .5);
    // Five contrails climbing away.
    for (int i = 0; i < 5; i++) {
      final x = 24 + i * 68.0;
      final y = 30 + (i * 37) % 42 + 5 * sin(phase + i);
      poly(0x66ffffff, [x - 60, y + 46, x, y, x - 56, y + 50]);
      poly(0xffffffff, [x + 5, y - 4, x - 5, y - 2, x - 2, y + 2, x - 1, y + 7]);
    }
    _wingedSpade();
    _pips(3, 0xffff4a5f, 0xffffffff);
    for (int i = 0; i < 4; i++) {
      final y = 158 + i * 9.0;
      _cloud(10 + i, i * 95.0 + 8 * sin(phase + i), y, 1.35, i.isEven ? 0xff4b0c1c : 0xff2d0813);
    }
    box(0, 168, 320, 300, 0xff1a060d);
  }

  void _gem(double x, double y, double w, double h, int dark, int mid, int light) {
    poly(mid, [x, y - h, x + w, y - h * .35, x + w * .72, y + h * .6, x, y + h, x - w * .72, y + h * .6, x - w, y - h * .35]);
    poly(light, [x, y - h, x - w, y - h * .35, x - w * .25, y - h * .1]);
    poly(dark, [x + w, y - h * .35, x + w * .72, y + h * .6, x, y + h, x + w * .22, y]);
    poly(light & 0xccffffff, [x, y - h, x - w * .25, y - h * .1, x + w * .22, y]);
    line(x, y - h, x + w * .22, y, 0xccffffff, .6);
    line(x + w * .22, y, x, y + h, 0x99ffffff, .6);
  }

  /// The floating crown and the stones circling it, round (160, 92).
  void _crown() {
    c.save();
    c.translate(160, 96 + 2 * sin(phase));
    const tips = [(-60.0, -20.0), (-27.0, -36.0), (0.0, -48.0), (27.0, -36.0), (60.0, -20.0)];
    still(1, () {
      // Crown: five points, each holding a stone.
      c.drawPath(
        Path()
          ..moveTo(-48, 30)
          ..lineTo(-60, -20)
          ..lineTo(-34, 2)
          ..lineTo(-27, -36)
          ..lineTo(-12, -4)
          ..lineTo(0, -48)
          ..lineTo(12, -4)
          ..lineTo(27, -36)
          ..lineTo(34, 2)
          ..lineTo(60, -20)
          ..lineTo(48, 30)
          ..quadraticBezierTo(0, 42, -48, 30)
          ..close(),
        pen(0xff5a2fb0),
      );
      for (final (x, y) in tips) {
        poly(0xffb48aff, [x, y, x * .8 - 9, 28, x * .8, 31]);
        poly(0xff7b49dd, [x, y, x * .8, 31, x * .8 + 9, 28]);
        line(x, y, x * .8, 31, 0xfff1e0ff, .8);
        disc(x, y - 3, 4.2, 0xfff1e0ff);
      }
      c.drawPath(
        Path()
          ..moveTo(-49, 25)
          ..quadraticBezierTo(0, 38, 49, 25)
          ..lineTo(46, 40)
          ..quadraticBezierTo(0, 53, -46, 40)
          ..close(),
        pen(0xffe4ccff),
      );
      c.drawPath(
        Path()
          ..moveTo(-47, 38)
          ..quadraticBezierTo(0, 51, 47, 38),
        pen(0xff7b49dd, 3),
      );
      _gem(0, 38, 9, 10, 0xff5b1fb8, 0xffa566ff, 0xffffffff);
      for (final x in [-29.0, 29.0]) {
        _gem(x, 35, 5.4, 6, 0xffb02a8a, 0xffff6fd0, 0xffffe0f6);
      }
    }, at: const Rect.fromLTRB(-66, -57, 66, 52));
    for (final (x, y) in tips) {
      glow(x, y - 3, 11 + 3 * sin(phase * 2 + x), 0xccd9b4ff);
    }
    c.restore();
    for (int i = 0; i < 6; i++) {
      final a = phase + i * pi / 3, depth = sin(a);
      c.save();
      c.translate(160 + 98 * cos(a), 92 + 24 * depth);
      c.scale((5 + depth * 1.6) / 6.6, (9 + depth * 3) / 12);
      still(2, () => _gem(0, 0, 6.6, 12, 0xff5b1fb8, 0xffa566ff, 0xfff5e8ff), at: const Rect.fromLTRB(-8, -13, 8, 13));
      c.restore();
    }
  }

  void _elite() {
    sky(const [Color(0xff0d0628), Color(0xff40209a), Color(0xffc886ff)]);
    glow(160, 86, 138, 0xffa566ff);
    stars(36, 0xccefe0ff);
    still(0, () {
      // Crystal walls rising on both sides.
      _mirrored(160, 0, () {
        for (int i = 0; i < 8; i++) {
          final x = 88 + i * 12.0, h = 34.0 + i * 11 + (i * 23) % 17, lean = 5 + i * 1.6;
          poly(i.isEven ? 0xff4a2796 : 0xff37197a, [x - 9, 190, x - 7 + lean, 176 - h, x + lean, 166 - h, x + 8 + lean, 178 - h, x + 11, 190]);
          poly(i.isEven ? 0xff8e5fe6 : 0xff7143cf, [x - 9, 190, x - 7 + lean, 176 - h, x + lean, 166 - h, x + 1, 190]);
          line(x + lean, 166 - h, x + 1, 190, 0x99e9d6ff, .7);
        }
      });
      box(0, 172, 320, 300, 0xff1b0f45);
      // Rings of light around the crown.
      for (int i = 0; i < 3; i++) {
        c.save();
        c.translate(160, 92);
        c.rotate((i - 1) * .5);
        c.drawOval(Rect.fromCenter(center: Offset.zero, width: 190 - i * 10, height: 44 + i * 9), pen(0x88dcbcff, .9));
        c.restore();
      }
    });
    _crown();
    _pips(4, 0xff9b6bff, 0xfff5e8ff);
  }

  /// The winged sword in its laurel, standing at (160, 118).
  void _oath() {
    final beat = .04 * sin(phase);
    _mirrored(160, 104, () {
      c.translate(8, -6);
      sprite(0, 0, 0, const Rect.fromLTRB(-14, -122, 126, 70), () {
        _wing(11, -.98, .34, 122, 14, 0xfffff3c4, 0xffc77f1e, 0x99693c0a);
      }, beat);
      sprite(1, 0, 0, const Rect.fromLTRB(-13, -78, 82, 52), () {
        _wing(8, -.8, .36, 78, 12, 0xffffffff, 0xffeeb23f, 0x99693c0a);
      }, beat);
    });
    still(2, () {
      // Laurel around the blade.
      _mirrored(160, 98, () {
        c.drawPath(
          Path()
            ..moveTo(3, 52)
            ..cubicTo(38, 46, 48, 8, 32, -26),
          pen(0xff8a5a14, 2),
        );
        for (int i = 0; i < 9; i++) {
          final t = i / 8, a = 1.42 - t * 1.95;
          final x = 41 * cos(a) + 1, y = 11 + 42 * sin(a);
          for (final side in [-1.0, 1.0]) {
            c.save();
            c.translate(x, y);
            c.rotate(a - pi / 2 + side * .75);
            c.drawPath(_feather(15 - t * 3, 5), pen(side < 0 ? 0xffffe08a : 0xffd8982c));
            c.restore();
          }
        }
      });
      c.save();
      c.translate(160, 118);
      _sword(98, 0xffb9c6de, 0xffffffff, 0xfff0b43c, 0xff3f8cff);
      c.restore();
    }, at: const Rect.fromLTRB(90, 10, 230, 160));
    // Crown over the point.
    c.save();
    c.translate(160, 118);
    final glint = -4 - 86 * ((phase / pi) % 1);
    line(-4, glint, 4, glint - 6, 0xffffffff, 1.6);
    c.restore();
  }

  void _legend() {
    sky(const [Color(0xff060b22), Color(0xff1d3a86), Color(0xffd89a3c)]);
    stars(60, 0xffffeebc);
    glow(160, 84, 150, 0xffffb938);
    _rays(160, 84, 240, 24, 0x77ffe39a, phase / 24, .44);
    disc(160, 84, 62, 0xccffdf8a, 1.4);
    disc(160, 84, 67, 0x88ffdf8a, .7);
    // A twelfth of a turn a loop: from one long tick to the next, so the loop has no jump.
    final ticks = <double>[];
    for (int i = 0; i < 48; i++) {
      final a = i * pi / 24 + phase / 12, r = i % 4 == 0 ? 75.0 : 71.0;
      ticks.addAll([160 + 68 * cos(a), 84 + 68 * sin(a), 160 + r * cos(a), 84 + r * sin(a)]);
    }
    lines(ticks, 0xccffdf8a, .9);
    _oath();
    _pips(5, 0xffe0a02e, 0xfffff6cf);
    for (int i = 0; i < 4; i++) {
      _cloud(10 + i, -6 + i * 110.0 + 7 * sin(phase + i), 166 + (i % 2) * 8, 1.4, i.isEven ? 0xff1a2c66 : 0xff13214f);
    }
    box(0, 184, 320, 300, 0xff0b1433);
  }
}
