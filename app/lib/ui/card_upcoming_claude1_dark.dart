part of 'card_styles.dart';

// Batch claude-1 (private, see card_upcoming_claude1.dart): dark fantasy and horror.

const _c1DarkStyles = <CardStyle>[
  CardStyle('claude1-blood-moon', 'Blood moon', colors: [Color(0xFF2A0A14), Color(0xFF16060F), Color(0xFF07030A)], decor: CardDecor.bloodmoon),
  CardStyle('claude1-cursed-blade', 'Cursed blade', colors: [Color(0xFF1B1030), Color(0xFF0F0A1F), Color(0xFF06040D)], decor: CardDecor.cursedblade),
  CardStyle('claude1-raven-court', 'Raven court', colors: [Color(0xFF1A2230), Color(0xFF0E131D), Color(0xFF05070C)], decor: CardDecor.ravencourt),
  CardStyle('claude1-necromancer', 'Necromancer', colors: [Color(0xFF0D2420), Color(0xFF08171A), Color(0xFF030A0C)], decor: CardDecor.necromancer),
  CardStyle('claude1-demon-sigil', 'Demon sigil', colors: [Color(0xFF2C0B0B), Color(0xFF170707), Color(0xFF070303)], decor: CardDecor.demonsigil),
  CardStyle('claude1-dark-knight', 'Dark knight', colors: [Color(0xFF1C2230), Color(0xFF10141E), Color(0xFF06080D)], decor: CardDecor.darkknight),
  CardStyle('claude1-outbreak', 'Outbreak', colors: [Color(0xFF1B2A14), Color(0xFF0E170D), Color(0xFF050905)], decor: CardDecor.outbreak),
];

const _c1DarkEffects = <CardDecor, _C1Effect>{
  CardDecor.bloodmoon: _C1Effect('Blood moon', _c1DarkBloodmoon, _c1DarkBloodmoonFront),
  CardDecor.cursedblade: _C1Effect('Cursed blade', _c1DarkCursedblade),
  CardDecor.ravencourt: _C1Effect('Raven court', _c1DarkRavencourt),
  CardDecor.necromancer: _C1Effect('Necromancer', _c1DarkNecromancer),
  CardDecor.demonsigil: _C1Effect('Demon sigil', _c1DarkDemonsigil),
  CardDecor.darkknight: _C1Effect('Dark knight', _c1DarkDarkknight),
  CardDecor.outbreak: _C1Effect('Outbreak', _c1DarkOutbreak),
};

// ---- Blood moon ----
// A huge crimson moon over the banner with craters and a hard cel shadow, dark clouds sliding across it, bats
// crossing its face, crooked spires and bare trees along the bottom in a red mist. In front: ash drifting down and
// two big bats that swoop over the card once a loop.

/// A bat seen from the front, [span] wide, its wings at [flap] (-1 down to 1 up).
Path _c1DarkBat(Offset c, double span, double flap) {
  final path = Path();
  final lift = flap * span * .22;
  for (final side in const [-1.0, 1.0]) {
    final tip = Offset(c.dx + side * span / 2, c.dy - lift);
    final elbow = Offset(c.dx + side * span * .22, c.dy - span * .1 - lift * .5);
    path
      ..moveTo(c.dx, c.dy - span * .05)
      ..quadraticBezierTo(c.dx + side * span * .1, c.dy - span * .14, elbow.dx, elbow.dy)
      ..quadraticBezierTo(c.dx + side * span * .4, c.dy - span * .16 - lift, tip.dx, tip.dy)
      // The wing's scalloped trailing edge, back to the body.
      ..quadraticBezierTo(c.dx + side * span * .4, c.dy - lift * .6, c.dx + side * span * .33, c.dy + span * .09 - lift * .3)
      ..quadraticBezierTo(c.dx + side * span * .27, c.dy - span * .02, c.dx + side * span * .2, c.dy + span * .1 - lift * .15)
      ..quadraticBezierTo(c.dx + side * span * .13, c.dy, c.dx + side * span * .06, c.dy + span * .11)
      ..lineTo(c.dx, c.dy + span * .08)
      ..close();
  }
  // Head and ears.
  return path
    ..addOval(Rect.fromCenter(center: c, width: span * .12, height: span * .2))
    ..moveTo(c.dx - span * .05, c.dy - span * .07)
    ..lineTo(c.dx - span * .045, c.dy - span * .16)
    ..lineTo(c.dx, c.dy - span * .08)
    ..lineTo(c.dx + span * .045, c.dy - span * .16)
    ..lineTo(c.dx + span * .05, c.dy - span * .07)
    ..close();
}

/// A bare, crooked tree growing from [root], [height] tall, leaning to [lean] (-1 left, 1 right).
Path _c1DarkDeadTree(Offset root, double height, double lean, int seed) {
  final random = Random(seed);
  final path = Path();
  void limb(Offset from, double angle, double length, double thick, int depth) {
    final bend = angle + (random.nextDouble() - .5) * .5;
    final to = from + Offset.fromDirection(bend, length);
    final n = Offset.fromDirection(bend + pi / 2, thick / 2);
    path
      ..moveTo(from.dx - n.dx, from.dy - n.dy)
      ..lineTo(to.dx - n.dx * .45, to.dy - n.dy * .45)
      ..lineTo(to.dx + n.dx * .45, to.dy + n.dy * .45)
      ..lineTo(from.dx + n.dx, from.dy + n.dy)
      ..close();
    if (depth == 0) return;
    final twigs = depth > 1 ? 2 : 2 + random.nextInt(2);
    for (var i = 0; i < twigs; i++) {
      final spread = (i - (twigs - 1) / 2) * (.75 + random.nextDouble() * .3);
      limb(Offset.lerp(from, to, .55 + .45 * random.nextDouble())!, bend + spread, length * (.55 + .2 * random.nextDouble()), thick * .55, depth - 1);
    }
  }

  limb(root, -pi / 2 + lean * .35, height * .5, height * .085, 3);
  return path;
}

void _c1DarkBloodmoon(_C1 k) {
  final u = k.u;
  final moon = Offset(71 * u, 19 * u), r = 16.5 * u;
  const black = Color(0xFF0A0308);
  // The sky: a red glow round the moon and a darker top-left corner.
  k.glow(moon, r * 4.6, const Color(0xB0C4142C));
  k.glow(moon, r * 2.1, const Color(0x90FF4A3C));
  // The moon: lit from the upper left, with a hard-edged shadow on its lower right.
  k.canvas.drawCircle(
    moon,
    r,
    Paint()
      ..shader = const RadialGradient(
        center: Alignment(-.45, -.5),
        radius: 1.15,
        colors: [Color(0xFFFFB08A), Color(0xFFF04A3A), Color(0xFFC0182E), Color(0xFF7A0A22)],
        stops: [0, .35, .7, 1],
      ).createShader(Rect.fromCircle(center: moon, radius: r)),
  );
  k.canvas.save();
  k.canvas.clipPath(Path()..addOval(Rect.fromCircle(center: moon, radius: r)));
  k.disc(moon + Offset(r * .62, r * .58), r * 1.02, const Color(0x7A4A0618));
  // Craters: a dark bowl with a lit lip on the far side.
  for (final (dx, dy, size) in const [(-.42, -.2, .2), (.1, -.5, .12), (.28, .05, .25), (-.2, .42, .15), (-.62, .22, .09), (.52, -.38, .08), (0.0, .0, .07)]) {
    final c = moon + Offset(dx * r, dy * r), cr = size * r;
    k.canvas.drawOval(Rect.fromCenter(center: c + Offset(cr * .12, cr * .12), width: cr * 2.1, height: cr * 1.8), k._fill..color = const Color(0x55FFC09A));
    k.canvas.drawOval(Rect.fromCenter(center: c, width: cr * 2, height: cr * 1.7), k._fill..color = const Color(0xA08C0F26));
  }
  // Clouds sliding across its face.
  for (final (row, width, speed, phase) in const [(.22, 34.0, 1, .1), (-.38, 26.0, 1, .62)]) {
    final x = -40 * u + 190 * u * k.loop(speed, phase);
    final at = Offset(x, moon.dy + row * r);
    k.fill(_C1.cloudPath(at.translate(0, -u * .7), width * u, 31 + width.round(), lumps: 6), const Color(0xFF7A1226));
    k.fill(_C1.cloudPath(at, width * u, 31 + width.round(), lumps: 6), const Color(0xF21A060F));
  }
  k.canvas.restore();
  // The lit rim.
  k.canvas.drawArc(Rect.fromCircle(center: moon, radius: r - u * .35), pi * .95, pi * .75, false, k._pen..color = const Color(0xCCFFD9B8)..strokeWidth = u * .7);
  k.ring(moon, r * 1.22, const Color(0x30FF6A5A), u * .35);

  // A flock of bats crossing the moon.
  k.each(5, 7, (i, dice, life) {
    final y = moon.dy - r * .6 + dice.nextDouble() * r * 1.3 + 2 * u * sin(2 * pi * (life * 2 + i));
    final at = Offset(k.w * 1.15 - k.w * 1.35 * life, y - 6 * u * life);
    k.fill(_c1DarkBat(at, (4.5 + 2.5 * dice.nextDouble()) * u, sin(2 * pi * (k.t * 12 + i * .3))), black);
  });

  // The far hills, then spires and bare trees along the bottom, each row darker.
  final ground = k.h;
  // A red glow low in the sky, so the skyline stands out against it.
  k.shade(const [Color(0x00B01830), Color(0x8CB01830), Color(0xE6E0382E)], area: Rect.fromLTRB(0, ground - 58 * u, k.w, ground), stops: const [0, .6, 1]);
  k.fill(k.ridgePath(ground - 8 * u, 15 * u, 4, sharp: .55), const Color(0xFF4A0C1C));
  final spires = Path();
  final random = Random(11);
  for (var i = 0; i < 9; i++) {
    final x = (i + .2 + random.nextDouble() * .6) / 9 * k.w;
    final edge = (x / k.w - .5).abs() * 2;
    final tall = (9 + 16 * edge * edge + 5 * random.nextDouble()) * u, wide = (2.2 + random.nextDouble() * 1.6) * u;
    spires
      ..moveTo(x - wide, ground)
      ..lineTo(x - wide, ground - tall * .62)
      ..lineTo(x - wide * .55, ground - tall * .7)
      ..lineTo(x, ground - tall)
      ..lineTo(x + wide * .55, ground - tall * .7)
      ..lineTo(x + wide, ground - tall * .62)
      ..lineTo(x + wide, ground)
      ..close();
    // A lit window.
    if (i.isEven) k.canvas.drawRect(Rect.fromCenter(center: Offset(x, ground - tall * .45), width: wide * .5, height: wide * .9), k._fill..color = Color.fromRGBO(255, 120, 80, .35 + .35 * k.pulse(2, i * .3)));
  }
  k.fill(spires, const Color(0xFF1E0610));
  k.fill(_c1DarkDeadTree(Offset(7 * u, ground + u), 46 * u, .5, 3), black);
  k.fill(_c1DarkDeadTree(Offset(94 * u, ground + u), 38 * u, -.6, 9), black);
  k.fill(k.ridgePath(ground - 1.5 * u, 6 * u, 23), black);
  // Red mist creeping over the ground.
  for (var i = 0; i < 4; i++) {
    final x = k.w * ((i * .31 + k.loop(1, i * .25)) % 1.3 - .15);
    k.glow(Offset(x, ground - 5 * u), (22 + 6 * i) * u, const Color(0x38D0203A));
  }
}

void _c1DarkBloodmoonFront(_C1 k) {
  final u = k.u;
  // Ash and embers drifting down, the near ones bigger.
  k.each(16, 5, (i, dice, life) {
    final x = k.w * dice.nextDouble() + 5 * u * sin(2 * pi * (life + dice.nextDouble()));
    final size = (.35 + .75 * dice.nextDouble()) * u;
    final at = Offset(x - 8 * u * life, k.h * (life * 1.1 - .05));
    final fade = sin(pi * life);
    if (i % 4 == 0) {
      k.glow(at, size * 4, Color.fromRGBO(255, 90, 60, .5 * fade));
      k.disc(at, size * .7, Color.fromRGBO(255, 190, 150, .95 * fade));
    } else {
      k.disc(at, size, Color.fromRGBO(30, 8, 14, .7 * fade));
    }
  });
  // Two big bats swoop across, close to the eye.
  for (final (phase, y0, dir) in const [(.0, .34, 1.0), (.5, .62, -1.0)]) {
    final life = k.loop(1, phase);
    if (life > .42) continue;
    final f = life / .42;
    final x = dir > 0 ? k.w * (-.15 + 1.3 * f) : k.w * (1.15 - 1.3 * f);
    final y = k.h * y0 - 18 * u * sin(pi * f);
    k.fill(_c1DarkBat(Offset(x, y), 15 * u, sin(2 * pi * f * 5)), const Color(0xF2060205));
  }
}

// Cursed blade: not drawn yet.
void _c1DarkCursedblade(_C1 k) {}

// Raven court: not drawn yet.
void _c1DarkRavencourt(_C1 k) {}

// Necromancer: not drawn yet.
void _c1DarkNecromancer(_C1 k) {}

// Demon sigil: not drawn yet.
void _c1DarkDemonsigil(_C1 k) {}

// Dark knight: not drawn yet.
void _c1DarkDarkknight(_C1 k) {}

// Outbreak: not drawn yet.
void _c1DarkOutbreak(_C1 k) {}
