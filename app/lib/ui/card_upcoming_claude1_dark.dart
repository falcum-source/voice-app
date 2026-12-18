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
  CardDecor.bloodmoon: _C1Effect(_c1DarkBloodmoon, _c1DarkBloodmoonFront),
  CardDecor.cursedblade: _C1Effect(_c1DarkCursedblade, _c1DarkCursedbladeFront),
  CardDecor.ravencourt: _C1Effect(_c1DarkRavencourt, _c1DarkRavencourtFront),
  CardDecor.necromancer: _C1Effect(_c1DarkNecromancer, _c1DarkNecromancerFront),
  CardDecor.demonsigil: _C1Effect(_c1DarkDemonsigil, _c1DarkDemonsigilFront),
  CardDecor.darkknight: _C1Effect(_c1DarkDarkknight, _c1DarkDarkknightFront),
  CardDecor.outbreak: _C1Effect(_c1DarkOutbreak, _c1DarkOutbreakFront),
};

// ---- Blood moon ----
// A huge crimson moon rising low behind a rocky ridge that runs along the foot of the banner, and on the ridge a
// wolf in silhouette against it: once a loop it lifts its head and howls, its breath steaming, its ears and tail
// never quite still. Below the ridge the slope falls away into mist; along the bottom, snowdrifts in deep crimson
// and black with snow blowing off their crests. In front: snow drifting on the wind and a few dark red leaves.

/// A wolf sitting with its front paws on [feet], facing left, about 1.25 [s] to the tips of its ears. [howl]: 0 its
/// head level, 1 thrown back with its jaws open. [ear]: its ears laid back (0 to 1). [tail]: the tip of its tail
/// lifted (-1 to 1). [blink]: its eye is shut.
void _c1DarkWolf(_C1 k, Offset feet, double s, double howl, double ear, double tail, {bool blink = false}) {
  Offset b(double x, double y) => feet + Offset(x, y) * s;
  // Its neck straightens as it howls, and its head tips back on top of it.
  final pivot = const Offset(.08, -.66) + Offset.fromDirection(-pi / 2 - .5 + .44 * howl, .22);
  final lift = -.1 + 1.2 * howl, cosL = 1.22 * cos(lift), sinL = 1.22 * sin(lift);
  Offset hd(double x, double y) => b(pivot.dx + x * cosL - y * sinL, pivot.dy + x * sinL + y * cosL);
  // Its parts, each filled by itself: overlapping shapes drawn in one path can cancel each other out.
  final parts = <Path>[];
  void part(List<Offset> points) => parts.add(Path()..addPolygon(points, true));
  // Front leg, the deep chest, its back and haunch, the hind foot tucked under it.
  final body = Path();
  void to(double x, double y) => body.lineTo(b(x, y).dx, b(x, y).dy);
  void curve(double x1, double y1, double x2, double y2, double x, double y) => body.cubicTo(b(x1, y1).dx, b(x1, y1).dy, b(x2, y2).dx, b(x2, y2).dy, b(x, y).dx, b(x, y).dy);
  body.moveTo(b(-.14, 0).dx, b(-.14, 0).dy);
  to(-.13, -.05);
  to(-.045, -.07);
  to(-.05, -.33);
  curve(-.1, -.37, -.19, -.47, -.09, -.6);
  to(.3, -.73);
  curve(.5, -.69, .68, -.45, .73, -.22);
  curve(.78, -.08, .75, 0, .62, 0);
  to(.2, 0);
  to(.19, -.045);
  to(.31, -.08);
  curve(.24, -.14, .22, -.24, .2, -.33);
  to(.075, -.3);
  to(.06, -.05);
  to(.075, 0);
  parts.add(body..close());
  // Its bushy tail lies behind it, the tip lifting.
  final lifted = .5 + .5 * tail;
  final upper = <Offset>[], lower = <Offset>[];
  for (var i = 0; i <= 7; i++) {
    final m = i / 7;
    final x = .64 + .52 * m, y = -.085 - (.03 + .14 * lifted) * m * m;
    final wide = .105 * sin(pi * (.16 + .84 * m));
    upper.add(b(x, y - wide));
    lower.add(b(x, min(y + wide, 0.0)));
  }
  part([...upper, ...lower.reversed]);
  // Its thick neck.
  part([b(-.1, -.55), hd(-.1, .09), hd(.13, -.1), b(.31, -.72)]);
  // Head: skull, muzzle, the jaw that drops as it howls, both ears, the ruff under its cheek.
  parts.add(Path()..addOval(Rect.fromCircle(center: hd(-.06, -.03), radius: .16 * s)));
  part([hd(-.08, -.15), hd(-.22, -.12), hd(-.3, -.085), hd(-.46, -.065), hd(-.49, -.02), hd(-.46, .012), hd(-.08, .05)]);
  final gape = -.3 * howl, cosJ = cos(gape), sinJ = sin(gape);
  Offset jaw(double x, double y) => hd(-.1 + (x + .1) * cosJ - (y - .03) * sinJ, .03 + (x + .1) * sinJ + (y - .03) * cosJ);
  part([jaw(-.1, 0), jaw(-.39, .02), jaw(-.37, .055), jaw(-.1, .11)]);
  part([hd(-.02, -.14), hd(.05 + .15 * ear, -.3 + .1 * ear), hd(.1, -.08)]);
  part([hd(-.12, -.13), hd(-.07 + .15 * ear, -.29 + .04 * ear), hd(-.02, -.15)]);
  part([hd(-.12, .07), hd(-.05, .2), hd(.02, .14), hd(.09, .22), hd(.16, .02)]);
  // The moon's light just catches its upper edge.
  for (final path in parts) {
    k.fill(path.shift(Offset(-.014 * s, -.02 * s)), const Color(0xFF7A1226));
  }
  for (final path in parts) {
    k.fill(path, const Color(0xFF0A0308));
  }
  if (!blink && howl < .3) k.disc(hd(-.19, -.06), .022 * s, const Color(0xFFFFD0A0));
}

void _c1DarkBloodmoon(_C1 k) {
  final u = k.u, c = k.canvas;
  final moon = Offset(68 * u, 27.5 * u), r = 23 * u;
  const black = Color(0xFF0A0308);
  // The ridge the wolf sits on runs along the foot of the person's banner: left to right, x then y.
  const top = <double>[0, 42, 6, 40.5, 12, 41.5, 20, 39, 28, 39.8, 36, 37, 42, 37.4, 47, 34.2, 51, 34.5, 54, 33.3, 57, 33.6, 59.5, 32.2, 66, 32, 72, 32.2, 78, 31.9, 81, 32.6, 84, 30.2, 87, 30.8, 89.5, 28.2, 92, 29.4, 95, 32.6, 100, 33.4];
  // The red of the sky stays off the banner; the moon keeps a halo of its own there.
  k.backdrop(() => k.glow(moon, r * 3.4, const Color(0x99C4142C)));
  k.glow(moon, r * 1.42, const Color(0x80FF4A3C));
  // The moon, huge and low, rising behind the ridge: lit from the upper left, a hard-edged shadow on its lower
  // right. What is below the ridge isn't drawn.
  c.save();
  c.clipRect(Rect.fromLTRB(0, 0, k.w, 35 * u));
  c.drawCircle(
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
  c.clipPath(Path()..addOval(Rect.fromCircle(center: moon, radius: r)));
  k.disc(moon + Offset(r * .66, r * .5), r * 1.02, const Color(0x7A4A0618));
  // Craters: a dark bowl with a lit lip on the far side.
  for (final (dx, dy, size) in const [(-.5, -.34, .17), (.06, -.62, .1), (.36, -.2, .2), (-.14, .02, .12), (-.7, .06, .08), (.56, -.52, .07), (.72, .02, .09), (-.3, -.7, .06)]) {
    final at = moon + Offset(dx * r, dy * r), cr = size * r;
    c.drawOval(Rect.fromCenter(center: at + Offset(cr * .12, cr * .12), width: cr * 2.1, height: cr * 1.8), k._fill..color = const Color(0x55FFC09A));
    c.drawOval(Rect.fromCenter(center: at, width: cr * 2, height: cr * 1.7), k._fill..color = const Color(0xA08C0F26));
  }
  // The lit rim.
  c.drawArc(Rect.fromCircle(center: moon, radius: r - u * .4), pi * .95, pi * .75, false, k._pen..color = const Color(0xCCFFD9B8)..strokeWidth = u * .8);
  c.restore();
  // Mist rising along the ridge in front of the moon's foot.
  for (var i = 0; i < 3; i++) {
    k.glow(Offset((50 + 17 * i + 4 * k.wave(1, i * .31)) * u, (33.5 - 1.2 * k.pulse(1, i * .4)) * u), (8 + 2 * i) * u, const Color(0x38FF9A86));
  }

  // The slope far below: snowdrifts in deep crimson and black, their crests catching the light, mist lying between
  // them and snow blowing off them.
  final ground = k.h;
  void mist(double y, double tall, double phase, Color color) {
    final path = Path()..moveTo(0, ground);
    for (var i = 0; i <= 28; i++) {
      final x = i / 28;
      final swell = .5 + .28 * sin(2 * pi * (2 * x + k.t + phase)) + .22 * sin(2 * pi * (3 * x - k.t + phase * 2.7));
      path.lineTo(k.w * x, y - tall * swell);
    }
    k.fill(path..lineTo(k.w, ground)..close(), color);
  }

  void drift(double y, double tall, int seed, Color snow, Color crest) {
    final path = k.ridgePath(y, tall, seed, sharp: .12);
    k.fill(path.shift(Offset(0, -.55 * u)), crest);
    k.fill(path, snow);
  }

  k.shade(const [Color(0x00B01830), Color(0x73B01830), Color(0xCCD0303A)], area: Rect.fromLTRB(0, ground - 54 * u, k.w, ground), stops: const [0, .6, 1]);
  drift(ground - 13 * u, 15 * u, 4, const Color(0xFF4A0C1C), const Color(0xFFB8454E));
  mist(ground - 12 * u, 8 * u, 0, const Color(0x40E0525A));
  drift(ground - 6 * u, 13 * u, 31, const Color(0xFF2A0812), const Color(0xFF8A2434));
  mist(ground - 5 * u, 7 * u, .37, const Color(0x38C02840));
  // Snow blown off the crests in long thin wisps.
  k.each(5, 13, (i, dice, life) {
    final y = ground - (7 + 20 * dice.nextDouble()) * u, long = (14 + 10 * dice.nextDouble()) * u;
    final x = k.w * (1.3 - 1.6 * life), there = sin(pi * life);
    final wisp = Path()
      ..moveTo(x, y)
      ..quadraticBezierTo(x + long * .5, y - 1.6 * u - 1.2 * u * sin(2 * pi * life * 2), x + long, y - .6 * u)
      ..quadraticBezierTo(x + long * .5, y - .5 * u - 1.2 * u * sin(2 * pi * life * 2), x, y)
      ..close();
    k.fill(wisp, Color.fromRGBO(255, 196, 190, .3 * there));
  });
  drift(ground - 1 * u, 8 * u, 23, black, const Color(0xFF5E1626));
  // Red mist creeping over the snow: each glow crosses the card and comes round again where none of it shows.
  for (var i = 0; i < 4; i++) {
    final x = k.w * (1.84 * k.loop(1, i * .25) - .42);
    k.glow(Offset(x, ground - 5 * u), (22 + 6 * i) * u, const Color(0x38D0203A));
  }

  // The ridge: black rock with the moon's light along its edge, fading into the mist of the slope below it.
  k.stroke(_c1DarkShape(Offset(0, -.3 * u), u, top, open: true), const Color(0xFFD23246), u * .55);
  c.drawPath(
    _c1DarkShape(Offset.zero, u, const [...top, 100, 72, 0, 72]),
    Paint()
      ..shader = const LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [black, black, Color(0x000A0308)], stops: [0, .3, 1]).createShader(Rect.fromLTRB(0, 28 * u, k.w, 72 * u)),
  );
  // Slabs of the rock that face the light, and snow lying in its hollows.
  k.fill(_c1DarkShape(Offset.zero, u, const [60, 33.4, 70, 33.2, 79, 33.4, 82.5, 34.6, 76, 36.8, 66, 36.2, 58.5, 35.2]), const Color(0xFF1C0710));
  k.fill(_c1DarkShape(Offset.zero, u, const [84.6, 31.2, 87, 31.6, 89.4, 29.6, 91.6, 30.8, 93.6, 34, 88, 35.6, 84, 34]), const Color(0xFF1C0710));
  k.fill(_c1DarkShape(Offset.zero, u, const [22, 40.2, 28, 40.6, 36, 38, 41, 38.4, 45, 36.4, 40, 41.6, 30, 43, 21, 42.4]), const Color(0xFF16050C));
  // The wolf: it sits a while, then lifts its head and howls.
  double ease(double x) {
    final v = x < 0 ? 0.0 : (x > 1 ? 1.0 : x);
    return v * v * (3 - 2 * v);
  }

  final howl = ease((k.t - .3) / .1) - ease((k.t - .7) / .12);
  final flick = pow(max(0.0, k.wave(3, .1)), 8).toDouble();
  final feet = Offset(63 * u, 32.3 * u), s = 16.5 * u * (1 + .006 * k.wave(4));
  _c1DarkWolf(k, feet, s, howl * (1 + .02 * k.wave(18)), .85 * howl + .5 * flick * (1 - howl), k.wave(2, .1), blink: k.loop(2, .15) < .04);
  // Its breath steaming in the cold: a long plume while it howls, a small puff now and then while it sits.
  final mouth = feet + Offset(-.2, -1.43) * s;
  for (var i = 0; i < 6; i++) {
    final life = (k.t - .4 - i * .05) / .22;
    if (life <= 0 || life >= 1) continue;
    final at = mouth + Offset(-(.8 + 5.5 * life) * u + .5 * u * sin(2 * pi * (life + i * .3)), -(.7 + 3.4 * life) * u);
    final size = (.6 + 1.5 * life) * u, there = sin(pi * life);
    k.disc(at, size, Color.fromRGBO(255, 236, 226, .3 * there));
    k.disc(at + Offset(size * .55, -size * .4), size * .65, Color.fromRGBO(255, 236, 226, .22 * there));
  }
  final nose = feet + Offset(-.64, -.83) * s;
  for (final start in const [.02, .16, .88]) {
    final life = (k.t - start) / .1;
    if (life <= 0 || life >= 1) continue;
    k.disc(nose + Offset(-(.6 + 2.2 * life) * u, -(.2 + 1.6 * life) * u), (.5 + 1.1 * life) * u, Color.fromRGBO(255, 236, 226, .26 * sin(pi * life)));
  }
}

void _c1DarkBloodmoonFront(_C1 k) {
  final u = k.u;
  // Snow drifting down slowly on the wind, tinted by the moon, the near flakes bigger.
  k.each(16, 5, (i, dice, life) {
    final x = k.w * (dice.nextDouble() * 1.2 - .05) + 5 * u * sin(2 * pi * (life + dice.nextDouble()));
    final size = (.3 + .6 * dice.nextDouble()) * u;
    final at = Offset(x - 16 * u * life, k.h * (life * 1.1 - .05));
    final fade = sin(pi * life);
    if (i % 4 == 0) {
      k.glow(at, size * 3.4, Color.fromRGBO(255, 170, 160, .4 * fade));
      k.disc(at, size * .8, Color.fromRGBO(255, 224, 216, .9 * fade));
    } else {
      k.disc(at, size, Color.fromRGBO(255, 190, 184, .6 * fade));
    }
  });
  // A few dark red leaves blown across on the wind, turning over as they go.
  k.each(3, 31, (i, dice, life) {
    final row = .16 + .66 * dice.nextDouble(), spin = dice.nextDouble();
    final at = Offset(k.w * (1.12 - 1.24 * life), k.h * row + 8 * u * sin(2 * pi * (life * 2 + spin)) + 16 * u * life);
    final long = (4.4 + 2 * dice.nextDouble()) * u;
    final angle = 2 * pi * (life * (i.isEven ? 2 : -3) + spin);
    // Seen edge-on now and then.
    final flat = .45 + .55 * cos(2 * pi * (life * 3 + spin)).abs();
    final d = Offset.fromDirection(angle);
    k.fill(_C1.petalPath(at, angle, long, long * .56 * flat), const Color(0xF2821224));
    k.fill(_C1.petalPath(at, angle + .16 * flat, long * .9, long * .26 * flat), const Color(0xF24E0A16));
    k.line(at - d * (long * .22), at + d * (long * .8), const Color(0xD9D0443E), u * .22);
  });
}

// ---- Shared by the scenes below ----

/// Darkens the top of the card, so a scene's hero has a stage of its own whatever the person's banner is.
void _c1DarkStage(_C1 k, Color color, [double depth = 52]) => k.shade(
  [color, color.withValues(alpha: color.a * .72), color.withValues(alpha: 0)],
  area: Rect.fromLTRB(0, 0, k.w, depth * k.u),
  stops: const [0, .55, 1],
);

/// A shape through [points] (x, y, x, y... in [s]s from [o]; [flip] -1 mirrors it), closed unless [open].
Path _c1DarkShape(Offset o, double s, List<double> points, {double flip = 1, bool open = false, Path? into}) {
  final path = into ?? Path();
  for (var i = 0; i < points.length; i += 2) {
    final x = o.dx + points[i] * s * flip, y = o.dy + points[i + 1] * s;
    i == 0 ? path.moveTo(x, y) : path.lineTo(x, y);
  }
  if (!open) path.close();
  return path;
}

/// A chain from [top], [links] links of [size], hanging towards [fall] (0 straight down) and swinging by [swing]:
/// the links seen flat go into [faces], the ones seen edge-on into [edges] (stroke both).
Offset _c1DarkChain(_C1 k, Offset top, int links, double size, Path faces, Path edges, {double swing = 0, double phase = 0, double fall = 0}) {
  var p = top;
  for (var j = 0; j < links; j++) {
    final s = j / links;
    final a = fall + swing * (.25 + .75 * s) * sin(2 * pi * (k.t + phase - s * .22));
    final d = Offset(sin(a), cos(a)), n = Offset(d.dy, -d.dx);
    final c = p + d * (size * .5);
    if (j.isEven) {
      final e = d * (size * .64), m = d * (size * .3), o = n * (size * .36);
      faces
        ..moveTo(c.dx - e.dx, c.dy - e.dy)
        ..lineTo(c.dx - m.dx + o.dx, c.dy - m.dy + o.dy)
        ..lineTo(c.dx + m.dx + o.dx, c.dy + m.dy + o.dy)
        ..lineTo(c.dx + e.dx, c.dy + e.dy)
        ..lineTo(c.dx + m.dx - o.dx, c.dy + m.dy - o.dy)
        ..lineTo(c.dx - m.dx - o.dx, c.dy - m.dy - o.dy)
        ..close();
    } else {
      edges
        ..moveTo(c.dx - d.dx * size * .56, c.dy - d.dy * size * .56)
        ..lineTo(c.dx + d.dx * size * .56, c.dy + d.dy * size * .56);
    }
    p += d * (size * .8);
  }
  return p;
}

// ---- Cursed blade ----
// A black greatsword hanging point-down over the right of the card: a bevelled blade with marks down its fuller that
// light up one after another, a winged guard with a slit gem, a wrapped grip. Black flames with a violet rim climb
// it, snapped chains hang from the top and from its guard, and a field of abandoned blades stands in the mist along
// the bottom. In front: violet embers rising and a glint that runs down the edge once a loop.

/// The marks down the blade: each a few strokes (x, y, x, y...) in a cell from -1 to 1.
const _c1DarkRunes = <List<List<double>>>[
  [
    [-.7, -1, .7, -.25, -.7, .5],
    [0, .1, 0, 1],
  ],
  [
    [-.7, -1, -.7, 1],
    [-.7, -.5, .8, -1],
    [-.7, .3, .8, -.2],
  ],
  [
    [0, -1, 0, 1],
    [-.8, -.4, 0, .35, .8, -.4],
  ],
  [
    [-.7, -1, .7, -1, -.7, 1, .7, 1],
  ],
  [
    [0, -1, .8, 0, 0, 1, -.8, 0, 0, -1],
    [0, -.3, 0, .3],
  ],
  [
    [-.8, -1, 0, -.1, .8, -1],
    [0, -.1, 0, 1],
    [-.6, .5, .6, .5],
  ],
  [
    [-.7, 1, -.7, -1, .8, -.1, -.7, .3],
  ],
];

/// Where the cursed blade hangs (the middle of its guard) and how far it leans, as the loop goes.
(Offset, double) _c1DarkBladePose(_C1 k) => (Offset(78 * k.u, (22 + .8 * k.wave(1)) * k.u), .09 + .012 * k.wave(1, .2));

/// How big the sword is drawn: its own measures times this, in hundredths of the card's width.
const _c1DarkBladeScale = 1.2;

/// Half the blade's width, [y] down from its guard (in the sword's own measures: its point is 38 down).
double _c1DarkBladeHalf(double y) => y < 30 ? 4.5 - .5 * y / 30 : 4.0 * (38 - y).clamp(0, 8) / 8;

/// The flames climbing the blade, in the sword's own frame: each is born near the point, grows as it rises and is
/// gone at the guard. [band] below 1 shrinks each towards its foot (for the cel bands).
Path _c1DarkBladeFlames(_C1 k, double band) {
  final random = Random(17);
  final path = Path();
  for (var i = 0; i < 14; i++) {
    final side = i.isEven ? -1.0 : 1.0;
    final life = (random.nextDouble() + k.t * (i % 3 == 0 ? 2 : 1)) % 1;
    final phase = random.nextDouble();
    final size = min(1.0, life * 5) * sqrt(1 - life) * band;
    final y0 = 42 - 40 * life;
    final reach = (5 + 4.5 * random.nextDouble()) * size;
    final hgt = (12 + 8 * random.nextDouble()) * (.82 + .18 * sin(2 * pi * (k.t * 3 + phase))) * size;
    final lean = .35 + .45 * sin(2 * pi * (k.t * 2 + phase * 1.7));
    final x0 = side * max(0.0, _c1DarkBladeHalf(y0) - 1.6);
    final tip = Offset(x0 + side * reach * (.55 + .5 * lean), y0 - hgt);
    path
      ..moveTo(x0, y0 + 2.4 * size)
      ..cubicTo(x0 + side * reach * 1.5, y0 + 1.2 * size, x0 + side * reach * 1.25, y0 - hgt * .5, tip.dx, tip.dy)
      ..cubicTo(x0 + side * reach * .55, y0 - hgt * .62, x0 + side * reach * .4, y0 - hgt * .3, x0, y0 - hgt * .42)
      ..close();
  }
  return path;
}

/// A sword left standing in the ground at [foot], [length] long and leaning by [lean], added to [path]; a [broken]
/// one is only the stump of its blade.
void _c1DarkPlantedBlade(Path path, Offset foot, double length, double lean, bool broken) {
  final d = Offset(sin(lean), -cos(lean)), n = Offset(-d.dy, d.dx);
  final wide = length * .09;
  Offset p(double along, double out) => foot + d * (length * along) + n * (wide * out);
  void shape(List<double> points) {
    for (var i = 0; i < points.length; i += 2) {
      final q = p(points[i], points[i + 1]);
      i == 0 ? path.moveTo(q.dx, q.dy) : path.lineTo(q.dx, q.dy);
    }
    path.close();
  }

  if (broken) {
    shape(const [-.1, -1, .34, -1, .5, -.2, .4, .3, .52, 1, -.1, 1]);
    return;
  }
  shape(const [-.1, -1, .6, -1, .58, -2.9, .63, -3.1, .66, -.45, .88, -.45, .93, -1.3, 1, 0, .93, 1.3, .88, .45, .66, .45, .69, 3.1, .64, 2.9, .6, 1, -.1, 1]);
}

void _c1DarkCursedblade(_C1 k) {
  final u = k.u, c = k.canvas;
  const rim = Color(0xFF9A5BFF), body = Color(0xFF0A0614), heart = Color(0xFF4A1C9C), hot = Color(0xFFEBDCFF);
  const steel = Color(0xFF3A3358), shadow = Color(0xFF1E1832), edge = Color(0xFF9388C8);
  final (guard, lean) = _c1DarkBladePose(k);
  _c1DarkStage(k, const Color(0xEB07040F));
  // The violet light the blade stands in, with rays of it wavering behind.
  final heartOfIt = guard + Offset(-2 * u, 16 * u);
  k.glow(heartOfIt, 50 * u, const Color(0x8C5A22C8));
  k.speedLines(heartOfIt, 12 * u, 44 * u, 26, 3, const Color(0x12B48CFF), spin: .1 * k.wave(1));

  // The field of blades along the bottom: mist, far blades, near blades.
  final ground = k.h;
  k.shade(const [Color(0x006B2BD9), Color(0x596B2BD9), Color(0xB38A4BEF)], area: Rect.fromLTRB(0, ground - 46 * u, k.w, ground), stops: const [0, .62, 1]);
  k.fill(k.ridgePath(ground - 5 * u, 9 * u, 6, sharp: .35), const Color(0xFF2A1A52));
  final far = Path(), near = Path();
  final random = Random(29);
  for (var i = 0; i < 9; i++) {
    final x = (i + .15 + .7 * random.nextDouble()) / 9 * k.w;
    _c1DarkPlantedBlade(far, Offset(x, ground - 3 * u), (9 + 7 * random.nextDouble()) * u, (random.nextDouble() - .5) * .7, i % 4 == 1);
  }
  for (final (x, length, tilt, broken) in const [(7.0, 30.0, -.2, false), (20.0, 15.0, .34, true), (33.0, 19.0, .16, false), (63.0, 13.0, -.4, true), (80.0, 21.0, -.3, false), (93.0, 27.0, .14, false)]) {
    _c1DarkPlantedBlade(near, Offset(x * u, ground + u), length * u, tilt, broken);
  }
  k.fill(far, const Color(0xFF1A1036));
  for (var i = 0; i < 3; i++) {
    final x = k.w * (1.84 * k.loop(1, i * .34) - .42);
    k.glow(Offset(x, ground - 7 * u), (20 + 5 * i) * u, const Color(0x337A3CF0));
  }
  k.fill(near, const Color(0xFF07040D));
  k.fill(k.ridgePath(ground - 1.5 * u, 5 * u, 14), const Color(0xFF07040D));

  // Snapped chains hanging from the top, the far ones fainter.
  for (final (x, links, size, swing, phase, tone) in const [(43.0, 6, 2.2, .1, .3, .5), (55.0, 10, 2.8, .16, .0, 1.0), (96.0, 13, 2.8, .12, .55, 1.0), (66.0, 4, 2.2, .1, .7, .5)]) {
    final faces = Path(), edges = Path();
    _c1DarkChain(k, Offset(x * u, -u), links, size * u, faces, edges, swing: swing, phase: phase);
    final iron = Color.lerp(const Color(0xFF120D1F), const Color(0xFF2B2542), tone)!;
    k.stroke(faces, iron, size * u * .4);
    k.stroke(edges, iron, size * u * .46);
    k.stroke(faces, const Color(0xFF8479B4).withValues(alpha: .25 + .6 * tone), size * u * .12);
  }

  // The sword, drawn in a frame of its own: the middle of the guard at 0, the point 45 below it.
  c.save();
  c.translate(guard.dx, guard.dy);
  c.rotate(lean);
  c.scale(u * _c1DarkBladeScale);
  k.fill(_c1DarkBladeFlames(k, 1.22), rim.withValues(alpha: .2));
  k.fill(_c1DarkBladeFlames(k, 1), rim);
  k.fill(_c1DarkBladeFlames(k, .76), body);
  k.fill(_c1DarkBladeFlames(k, .36), heart);
  // The blade: a lit flat and a dark one, a bright bevel on the lit edge, a nick in the other.
  const left = [-2.5, 1.0, -2.5, 5.0, -5.6, 6.4, -4.4, 8.6, -4.0, 30.0, 0.0, 38.0];
  final blade = _c1DarkShape(Offset.zero, 1, const [...left, 4.0, 30.0, 4.2, 21.4, 3.3, 20.5, 4.25, 19.4, 4.4, 8.6, 5.6, 6.4, 2.5, 5.0, 2.5, 1.0]);
  k.fill(blade, shadow);
  k.fill(_c1DarkShape(Offset.zero, 1, const [...left, 0.0, 1.0]), steel);
  k.fill(_c1DarkShape(Offset.zero, 1, const [-5.6, 6.4, -4.4, 8.6, -4.0, 30.0, 0.0, 38.0, 0.0, 35.8, -3.0, 29.6, -3.4, 9.6, -4.3, 6.7]), edge);
  k.fill(_c1DarkShape(Offset.zero, 1, const [4.4, 8.6, 4.0, 30.0, 0.0, 38.0, 0.0, 35.8, 3.0, 29.6, 3.4, 9.6]), const Color(0xFF120E20));
  k.stroke(_c1DarkShape(Offset.zero, 1, const [4.4, 8.8, 4.25, 19.2, 3.4, 20.5, 4.2, 21.6, 4.0, 30.0, 0.2, 37.6], open: true), rim.withValues(alpha: .75), .28);
  k.fill(_c1DarkShape(Offset.zero, 1, const [0, 8, 1.8, 10, 1.8, 27.4, 0, 29.8, -1.8, 27.4, -1.8, 10]), const Color(0xFF09060F));
  // The marks: all dim, then each lit as the curse runs down the blade.
  final dim = Path();
  for (var i = 0; i < 6; i++) {
    for (final line in _c1DarkRunes[i]) {
      _c1DarkShape(Offset(0, 11.6 + i * 3.0), 1.12, line, open: true, into: dim);
    }
  }
  k.stroke(dim, const Color(0xFF45288A), .4);
  for (var i = 0; i < 6; i++) {
    final at = Offset(0, 11.6 + i * 3.0);
    final mark = Path();
    for (final line in _c1DarkRunes[i]) {
      _c1DarkShape(at, 1.12, line, open: true, into: mark);
    }
    final since = (k.t - i / 8 + 1) % 1;
    final lit = since < .05 ? since / .05 : pow(1 - (since - .05) / .95, 2.6).toDouble();
    if (lit < .03) continue;
    k.glow(at, 3.4 + 2.2 * lit, rim.withValues(alpha: .75 * lit), add: true);
    k.stroke(mark, Color.lerp(rim, hot, lit)!.withValues(alpha: lit), .46);
  }
  // The guard: two wings sweeping out and down, each with a fang, and a slit gem between them.
  final wings = Path(), lit = Path();
  for (final side in const [-1.0, 1.0]) {
    wings
      ..moveTo(0, -2.3)
      ..quadraticBezierTo(side * 6, -4.4, side * 11.5, -2.5)
      ..quadraticBezierTo(side * 14.8, -1.2, side * 14.3, 4.4)
      ..quadraticBezierTo(side * 12.6, 1.3, side * 9.6, 1)
      ..lineTo(side * 7.7, 3.6)
      ..lineTo(side * 6.3, 1.1)
      ..quadraticBezierTo(side * 3.6, 1.3, side * 2.9, 2.8)
      ..lineTo(0, 2.8)
      ..close();
    lit
      ..moveTo(side * 1.5, -2.5)
      ..quadraticBezierTo(side * 6, -4.2, side * 11.4, -2.3)
      ..quadraticBezierTo(side * 14.2, -1.1, side * 14.1, 2.6);
  }
  k.fill(wings, steel);
  // Their undersides in shadow.
  final under = Path();
  for (final side in const [-1.0, 1.0]) {
    under
      ..moveTo(0, .2)
      ..quadraticBezierTo(side * 7, -1.6, side * 12.6, -.6)
      ..quadraticBezierTo(side * 14.6, .6, side * 14.3, 4.4)
      ..quadraticBezierTo(side * 12.6, 1.3, side * 9.6, 1)
      ..lineTo(side * 7.7, 3.6)
      ..lineTo(side * 6.3, 1.1)
      ..quadraticBezierTo(side * 3.6, 1.3, side * 2.9, 2.8)
      ..lineTo(0, 2.8)
      ..close();
  }
  k.fill(under, shadow);
  k.stroke(lit, edge, .5);
  k.glow(const Offset(0, .2), 6 + 1.6 * k.pulse(2), const Color(0x99A050FF), add: true);
  k.fill(_c1DarkShape(const Offset(0, .2), 1.28, const [0, -2.1, 1.7, 0, 0, 2.1, -1.7, 0]), const Color(0xFF0D0916));
  k.fill(_c1DarkShape(const Offset(0, .2), 1, const [0, -2.1, 1.7, 0, 0, 2.1, -1.7, 0]), rim);
  k.fill(_c1DarkShape(const Offset(0, .2), 1, const [0, -2.1, 0, 0, -1.7, 0]), const Color(0xFFD2B4FF));
  k.fill(_c1DarkShape(const Offset(0, .2), 1, const [0, -1.4, .38, 0, 0, 1.5, -.38, 0]), const Color(0xFF16062A));
  // The grip, wrapped, and the pommel.
  c.drawRect(const Rect.fromLTRB(-1.25, -9.6, 1.25, -2.2), k._fill..color = const Color(0xFF120D1D));
  final wrap = Path();
  for (var j = 0; j < 4; j++) {
    final y = -3.3 - j * 1.55;
    _c1DarkShape(Offset(0, y), 1, const [-1.25, 0, 1.25, -.9, 1.25, -1.5, -1.25, -.6], into: wrap);
  }
  k.fill(wrap, const Color(0xFF4B3F73));
  c.drawRect(const Rect.fromLTRB(-1.8, -10.5, 1.8, -9.4), k._fill..color = const Color(0xFF5A4E86));
  k.fill(_c1DarkShape(Offset.zero, 1, const [0, -14.8, 2.4, -11.9, 0, -10.3, -2.4, -11.9]), steel);
  k.fill(_c1DarkShape(Offset.zero, 1, const [0, -14.8, 0, -10.3, -2.4, -11.9]), const Color(0xFF5A4E86));
  k.disc(const Offset(0, -12.1), .62, rim);
  // A length of chain still wound round the blade under the guard.
  final faces = Path(), edges = Path();
  _c1DarkChain(k, const Offset(-4.2, 3.2), 6, 1.9, faces, edges, fall: 1.2);
  k.stroke(faces, const Color(0xFF0D0916), .8);
  k.stroke(edges, const Color(0xFF0D0916), .9);
  k.stroke(faces, const Color(0xFF8479B4), .24);
  c.restore();

  // Its snapped end swings from the guard's wing.
  final from = guard + Offset(cos(lean) * -13.6 - sin(lean) * 3.4, sin(lean) * -13.6 + cos(lean) * 3.4) * (u * _c1DarkBladeScale);
  final loose = Path(), looseEdges = Path();
  _c1DarkChain(k, from, 7, 2.3 * u, loose, looseEdges, swing: .3, phase: .2);
  k.stroke(loose, const Color(0xFF191327), u * .95);
  k.stroke(looseEdges, const Color(0xFF191327), u * 1.05);
  k.stroke(loose, const Color(0xFF8479B4), u * .28);
}

void _c1DarkCursedbladeFront(_C1 k) {
  final u = k.u;
  const rim = Color(0xFF9A5BFF), hot = Color(0xFFEBDCFF);
  // Violet embers rising, most of them up the sides.
  k.each(13, 41, (i, dice, life) {
    final spread = dice.nextDouble();
    final x = i % 3 == 0 ? (60 + 36 * spread) * u : (i.isEven ? 2 + 12 * spread * spread : 98 - 12 * spread * spread) * u;
    final at = Offset(x + 2.5 * u * sin(2 * pi * (life * 2 + spread)), k.h * (1.04 - life * (.7 + .4 * dice.nextDouble())));
    final fade = sin(pi * life), size = (.5 + .7 * dice.nextDouble()) * u;
    k.glow(at, size * 4.5, rim.withValues(alpha: .55 * fade));
    k.fill(_c1DarkShape(at, size, const [0, -1.5, .7, 0, 0, 1.5, -.7, 0]), hot.withValues(alpha: .95 * fade));
  });
  // A glint runs down the blade's lit edge, and flares at its point.
  final (guard, lean) = _c1DarkBladePose(k);
  Offset onBlade(double x, double y) => guard + Offset(cos(lean) * x - sin(lean) * y, sin(lean) * x + cos(lean) * y) * (u * _c1DarkBladeScale);
  final life = k.loop(1, .15);
  if (life < .3) {
    final f = life / .3, eased = f * f * (3 - 2 * f);
    final y = 8 + 29 * eased;
    final at = onBlade(-_c1DarkBladeHalf(y) + .4, y);
    k.line(onBlade(-_c1DarkBladeHalf(y - 6) + .4, y - 6), at, hot.withValues(alpha: .8 * sin(pi * f)), u * .5);
    k.sparkle(at, 3.4 * u * sin(pi * f), hot, turn: pi / 4 * f, halo: rim);
  } else if (life < .46) {
    final f = (life - .3) / .16;
    k.sparkle(onBlade(0, 37.6), 5.5 * u * sin(pi * f), hot, turn: pi / 4, halo: rim);
  }
}

// ---- Raven court ----
// A throne room at night: an empty high-backed throne on its dais over the banner, black against a blind arch, its
// spiked back rimmed with the light of two lancet windows whose shafts fall across the card, a tattered banner
// hanging beside it. Ravens hold court: the biggest on the top of the throne (it looks about, blinks, ruffles its
// feathers), three on a ledge along the bottom. In front: black feathers drifting down and dust in the light.

/// A raven perched with its feet on [feet], [s] tall, seen from the side. [turn]: where it looks, 1 the way it
/// faces, -1 over its shoulder. [facing] -1 mirrors the bird. [blink]: its eye is shut.
void _c1DarkRaven(_C1 k, Offset feet, double s, double turn, {double facing = 1, bool blink = false, Color rim = const Color(0xFF5E93A6)}) {
  const black = Color(0xFF04060A);
  final c = k.canvas;
  c.save();
  c.translate(feet.dx, feet.dy);
  c.scale(s * facing, s);
  final legs = Path()
    ..moveTo(-.02, -.12)
    ..lineTo(.02, 0)
    ..lineTo(.12, .01)
    ..moveTo(.02, 0)
    ..lineTo(-.05, .015)
    ..moveTo(-.13, -.1)
    ..lineTo(-.1, 0)
    ..lineTo(0, .012)
    ..moveTo(-.1, 0)
    ..lineTo(-.17, .015);
  k.stroke(legs, black, .035);
  final body = Path()
    ..moveTo(.2, -.78)
    ..cubicTo(.37, -.62, .35, -.34, .14, -.14)
    ..cubicTo(.06, -.06, -.06, -.04, -.16, -.06)
    ..lineTo(-.6, .27)
    ..lineTo(-.7, .2)
    ..lineTo(-.67, .1)
    ..cubicTo(-.46, -.14, -.4, -.5, -.14, -.8)
    ..cubicTo(-.06, -.92, 0, -.98, .1, -1)
    ..close()
    // The shaggy feathers of its throat.
    ..moveTo(.18, -.84)
    ..lineTo(.33, -.76)
    ..lineTo(.26, -.72)
    ..lineTo(.34, -.65)
    ..lineTo(.25, -.63)
    ..lineTo(.3, -.55)
    ..lineTo(.16, -.56)
    ..close();
  k.fill(body, black);
  // Its folded wing, a tone lighter, and the light along its back.
  final wing = Path()
    ..moveTo(.03, -.67)
    ..cubicTo(-.2, -.72, -.37, -.4, -.57, .07)
    ..lineTo(-.45, .05)
    ..lineTo(-.4, -.03)
    ..lineTo(-.3, -.06)
    ..cubicTo(-.16, -.14, .02, -.22, .11, -.45)
    ..close();
  k.fill(wing, const Color(0xFF121B28));
  final light = Path()
    ..moveTo(-.66, .1)
    ..cubicTo(-.46, -.14, -.4, -.5, -.14, -.8)
    ..moveTo(-.5, .0)
    ..cubicTo(-.34, -.36, -.22, -.6, .0, -.66);
  k.stroke(light, rim.withValues(alpha: .8), .022);
  // The head turns: its beak swings round, shorter as it points at you.
  final head = Offset(.05 + .06 * turn, -.87);
  k.disc(head, .165, black);
  final beak = Path()
    ..moveTo(head.dx + turn * .1, head.dy - .085)
    ..lineTo(head.dx + turn * .34, head.dy - .03)
    ..lineTo(head.dx + turn * .46, head.dy + .05)
    ..lineTo(head.dx + turn * .3, head.dy + .045)
    ..lineTo(head.dx + turn * .1, head.dy + .08)
    ..close();
  k.fill(beak, black);
  c.drawArc(Rect.fromCircle(center: head, radius: .15), pi * 1.05, pi * .7, false, k._pen..color = rim.withValues(alpha: .85)..strokeWidth = .024);
  final eye = head + Offset(.075 * turn, -.035);
  if (blink) {
    k.line(eye + const Offset(-.035, 0), eye + const Offset(.035, 0), const Color(0xFF7A5A2A), .016);
  } else {
    k.disc(eye, .034, const Color(0xFFFFC46B));
    k.disc(eye + Offset(.008 * turn, 0), .016, black);
  }
  c.restore();
}

/// A shaft of light from [a] and [b] (its two edges where it starts) towards [angle], fading out over [length].
void _c1DarkShaft(_C1 k, Offset a, Offset b, double angle, double length, Color color) {
  final from = Offset.lerp(a, b, .5)!, to = from + Offset.fromDirection(angle, length);
  final a2 = a + Offset.fromDirection(angle + .08, length), b2 = b + Offset.fromDirection(angle - .08, length);
  final left = to.dx < from.dx;
  k.canvas.drawPath(
    Path()
      ..moveTo(a.dx, a.dy)
      ..lineTo(b.dx, b.dy)
      ..lineTo(b2.dx, b2.dy)
      ..lineTo(a2.dx, a2.dy)
      ..close(),
    Paint()
      ..shader = LinearGradient(
        begin: left ? Alignment.topRight : Alignment.topLeft,
        end: left ? Alignment.bottomLeft : Alignment.bottomRight,
        colors: [color, color.withValues(alpha: color.a * .4), color.withValues(alpha: 0)],
        stops: const [0, .5, 1],
      ).createShader(Rect.fromPoints(from, to)),
  );
}

/// A pointed arch standing on [base] (the middle of its foot), [wide] and [tall], added to [path].
void _c1DarkLancet(Path path, Offset base, double wide, double tall) {
  final l = base.dx - wide / 2, r = base.dx + wide / 2, spring = base.dy - tall * .62, top = base.dy - tall;
  path
    ..moveTo(l, base.dy)
    ..lineTo(l, spring)
    ..quadraticBezierTo(l, top + tall * .12, base.dx, top)
    ..quadraticBezierTo(r, top + tall * .12, r, spring)
    ..lineTo(r, base.dy)
    ..close();
}

/// Where the court's light comes in (between its two windows), and the way it falls.
const _c1DarkCourtLight = Offset(45.75, 21);
const _c1DarkCourtFall = 1.2;

void _c1DarkRavencourt(_C1 k) {
  final u = k.u, c = k.canvas;
  const stone = Color(0xFF070A11), ink = Color(0xFF04060A), teal = Color(0xFFA8F0E4);
  _c1DarkStage(k, const Color(0xF005080F), 56);
  // The middle of the dais's top step: the throne is measured from here.
  final dais = Offset(73 * u, 44 * u);
  // The wall behind the throne, a tall blind arch in the haze: backdrop, so it stays off the person's banner.
  // Over the banner the throne has a pale halo of its own, to stand dark against whatever is there.
  k.backdrop(() {
    k.glow(Offset(73 * u, 30 * u), 42 * u, const Color(0x595FC8C8));
    final niche = Path();
    _c1DarkLancet(niche, dais, 30 * u, 49 * u);
    k.fill(niche, const Color(0x1F90E0DC));
    k.stroke(niche, const Color(0x803E6578), u * .4);
  });
  k.glow(Offset(73 * u, 19 * u), 27 * u, const Color(0x9996E6DC));
  // The light of the two lancet windows falls across the court: a wide shaft from each, a brighter streak in it.
  for (final (i, (x, left, low, right, high, strength)) in const [(41.5, -2.8, 31.0, 2.8, 14.0, .15), (50.0, -2.8, 31.0, 2.8, 14.0, .13), (41.5, -.4, 25.0, 1.6, 19.0, .11), (50.0, -2.2, 28.0, -.6, 23.0, .1)].indexed) {
    final shimmer = .62 + .38 * k.wave(1, i * .27);
    _c1DarkShaft(k, Offset((x + left) * u, low * u), Offset((x + right) * u, high * u), _c1DarkCourtFall + .012 * k.wave(1, i * .4), 150 * u, teal.withValues(alpha: strength * shimmer));
  }
  final lancets = Path(), bars = Path();
  for (final x in const [41.5, 50.0]) {
    _c1DarkLancet(lancets, Offset(x * u, 31 * u), 5.6 * u, 22 * u);
    bars
      ..moveTo(x * u, 10 * u)
      ..lineTo(x * u, 31 * u)
      ..moveTo((x - 2.8) * u, 22 * u)
      ..lineTo((x + 2.8) * u, 22 * u);
  }
  k.glow(Offset(45.7 * u, 21 * u), 16 * u, const Color(0x403F9AA0));
  k.fill(lancets, const Color(0xFF1C5560));
  c.save();
  c.clipPath(lancets);
  k.shade(const [Color(0xE6A8F0E4), Color(0x001C5560)], area: Rect.fromLTRB(36 * u, 9 * u, 54 * u, 26 * u));
  c.restore();
  k.stroke(bars, stone, u * .5);

  // The pillars at the sides, each with the foot of an arch springing from its capital: backdrop too.
  final pillars = Path()
    ..moveTo(0, 0)
    ..lineTo(27 * u, 0)
    ..quadraticBezierTo(8 * u, 9 * u, 4.6 * u, 35 * u)
    ..lineTo(6 * u, 35 * u)
    ..lineTo(6 * u, 38.5 * u)
    ..lineTo(4.4 * u, 38.5 * u)
    ..lineTo(4.4 * u, k.h)
    ..lineTo(0, k.h)
    ..close()
    ..moveTo(k.w, 0)
    ..lineTo(k.w - 9 * u, 0)
    ..quadraticBezierTo(k.w - 4.6 * u, 16 * u, k.w - 4.2 * u, 35 * u)
    ..lineTo(k.w - 5.6 * u, 35 * u)
    ..lineTo(k.w - 5.6 * u, 38.5 * u)
    ..lineTo(k.w - 4 * u, 38.5 * u)
    ..lineTo(k.w - 4 * u, k.h)
    ..lineTo(k.w, k.h)
    ..close();
  final lit = Path()
    ..moveTo(27 * u, 0)
    ..quadraticBezierTo(8 * u, 9 * u, 4.6 * u, 35 * u)
    ..moveTo(6 * u, 35 * u)
    ..lineTo(6 * u, 38.5 * u)
    ..moveTo(4.4 * u, 38.5 * u)
    ..lineTo(4.4 * u, k.h);
  k.backdrop(() {
    k.fill(pillars, stone);
    k.stroke(lit, const Color(0x8C3E6578), u * .4);
  });

  // A tattered banner hangs beside the throne and stirs. Across it from 0 to 1, and us down from its rod: the
  // lower, the more it sways.
  const rod = 2.2, drop = 25.0;
  Offset drape(double x, double y) {
    final m = y / drop;
    return Offset((88.4 + 6.8 * x + .9 * m * k.wave(1, -.7 * m) + .35 * m * k.wave(2, .3 + x * .25 - m)) * u, (rod + y + .35 * m * k.wave(2, x * .5)) * u);
  }

  Path cloth(List<double> xy) {
    final path = Path();
    for (var i = 0; i < xy.length; i += 2) {
      final p = drape(xy[i], xy[i + 1]);
      i == 0 ? path.moveTo(p.dx, p.dy) : path.lineTo(p.dx, p.dy);
    }
    return path..close();
  }

  k.fill(cloth(const [0, 0, 0, 4, 0, 8, 0, 12, 0, 16, 0, 20, 0, 24, .04, 30.5, .2, 25, .31, 27.6, .43, 23.4, .6, 29.2, .72, 24.4, .86, 26.6, 1, 21.6, 1, 20, 1, 16, 1, 12, 1, 8, 1, 4, 1, 0]), const Color(0xFF12383F));
  k.fill(cloth(const [0, 0, 0, 4, 0, 8, 0, 12, 0, 16, 0, 20, 0, 24, .04, 30.5, .2, 25, .26, 20, .26, 16, .26, 12, .26, 8, .26, 4, .26, 0]), const Color(0xFF1F5A62));
  k.fill(cloth(const [.66, 0, .66, 4, .66, 8, .66, 12, .66, 16, .66, 20, .72, 24.4, .86, 26.6, .84, 20, .84, 16, .84, 12, .84, 8, .84, 4, .84, 0]), const Color(0xFF0B262D));
  // A rent in it, and its mark: a hollow diamond.
  k.fill(cloth(const [.5, 13.4, .62, 16, .56, 19.6, .44, 17.2]), ink);
  k.stroke(cloth(const [.5, 4.4, .8, 7.6, .5, 10.8, .2, 7.6]), const Color(0xCC6FC8C4), u * .4);
  k.disc(drape(.5, 7.6), u * .5, const Color(0xCC6FC8C4));
  k.line(drape(0, 0), drape(.04, 30.5), teal.withValues(alpha: .4), u * .25);
  k.line(Offset(87.4 * u, rod * u), Offset(96.2 * u, rod * u), const Color(0xFF3E6578), u * .7);
  k.disc(Offset(87.4 * u, rod * u), u * .7, const Color(0xFF5E93A6));

  // The dais: three steps seen a little from above, a runner up the middle, their edges lit from the windows' side.
  for (var i = 0; i < 3; i++) {
    final half = 11.8 + 3.4 * i, run = 3.6 + .4 * i, y = 3.0 * i;
    k.fill(_c1DarkShape(dais, u, [-half + .8, y - .9, half - .8, y - .9, half, y, -half, y]), const Color(0xFF16252F));
    k.fill(_c1DarkShape(dais, u, [-run + .15, y - .9, run - .15, y - .9, run, y, -run, y]), const Color(0xFF1B4A54));
    c.drawRect(Rect.fromLTRB(dais.dx - half * u, dais.dy + y * u, dais.dx + half * u, dais.dy + (y + 2.1) * u), k._fill..color = const Color(0xFF080C14));
    c.drawRect(Rect.fromLTRB(dais.dx - run * u, dais.dy + y * u, dais.dx + run * u, dais.dy + (y + 2.1) * u), k._fill..color = const Color(0xFF0F2C35));
    k.line(dais + Offset(-half * u, y * u), dais + Offset(-half * .3 * u, y * u), teal.withValues(alpha: .55), u * .3);
  }
  // The empty throne, black against the arch, the wall showing through its back and under its seat. The top of
  // its tall back: horns curving out from the shoulders, pinnacles, a gable with crockets, the spire the raven
  // perches on, and the pointed heads of the three gaps in the back.
  const top = <double>[-6.5, -18.5, -6.5, -20.4, -8.6, -21, -11.2, -24.9, -8.4, -22.8, -7.6, -22.6, -7.3, -26, -6.2, -23.2, -5.4, -22.9, -4.4, -24.6, -3.9, -23.9, -1.3, -26.6, -.75, -29.9, -1.8, -29.9, -1.8, -30.7];
  const heads = <double>[3.9, -18.5, 3, -20, 2.1, -18.5, .9, -18.5, 0, -20.3, -.9, -18.5, -2.1, -18.5, -3, -20, -3.9, -18.5];
  k.fill(_c1DarkShape(dais, u, [...top, for (var i = top.length - 2; i >= 0; i -= 2) ...[-top[i], top[i + 1]], ...heads]), ink);
  for (final (l, r) in const [(-6.5, -3.9), (-2.1, -.9), (.9, 2.1), (3.9, 6.5)]) {
    c.drawRect(Rect.fromLTRB(dais.dx + l * u, dais.dy - 18.6 * u, dais.dx + r * u, dais.dy - 10.2 * u), k._fill..color = ink);
  }
  c.drawRect(Rect.fromLTRB(dais.dx - 6.5 * u, dais.dy - 10.3 * u, dais.dx + 6.5 * u, dais.dy - 7 * u), k._fill..color = ink);
  // Nobody sits there: the cushion catches a little light.
  k.fill(_c1DarkShape(dais, u, const [-5.8, -9.7, 5.8, -9.7, 7.4, -7, -7.4, -7]), const Color(0xFF1B4A54));
  k.fill(_c1DarkShape(dais, u, const [-5.8, -9.7, -1, -9.7, .6, -7, -7.4, -7]), Color.lerp(const Color(0xFF1B4A54), const Color(0xFF3C8E92), .5 + .25 * k.wave(1, .3))!);
  c.drawRect(Rect.fromLTRB(dais.dx - 7.4 * u, dais.dy - 7 * u, dais.dx + 7.4 * u, dais.dy - 4.8 * u), k._fill..color = ink);
  // Its arms run back to the stiles from two posts with a ball on each; the posts are its front legs.
  for (final flip in const [-1.0, 1.0]) {
    k.fill(_c1DarkShape(dais, u, const [7.4, -12.4, 10.2, -12.4, 8.7, -14.9, 6.5, -14.9], flip: flip), const Color(0xFF0D1B26));
    c.drawRect(Rect.fromLTRB(dais.dx + (flip > 0 ? 7.4 : -10.2) * u, dais.dy - 12.5 * u, dais.dx + (flip > 0 ? 10.2 : -7.4) * u, dais.dy), k._fill..color = ink);
    k.disc(dais + Offset(flip * 8.8 * u, -13.5 * u), 1.5 * u, ink);
  }
  c.drawRect(Rect.fromLTRB(dais.dx - 11.4 * u, dais.dy - 1.3 * u, dais.dx + 11.4 * u, dais.dy - .4 * u), k._fill..color = ink);
  // A stone set in the gable.
  k.fill(_c1DarkShape(dais, u, const [0, -24.3, .8, -23.2, 0, -22.1, -.8, -23.2]), const Color(0xFF2B6670));
  k.sparkle(dais + Offset(0, -23.2 * u), (.7 + .6 * k.pulse(2, .2)) * u, teal);
  // A faint rim of the windows' light up its left side.
  final rim = Path();
  _c1DarkShape(dais, u, const [-10.2, -.4, -10.2, -12.4], open: true, into: rim);
  _c1DarkShape(dais, u, const [-6.5, -15, -6.5, -20.4, -8.6, -21, -11.2, -24.9], open: true, into: rim);
  _c1DarkShape(dais, u, const [-7.6, -22.6, -7.3, -26], open: true, into: rim);
  _c1DarkShape(dais, u, const [-5.4, -22.9, -4.4, -24.6], open: true, into: rim);
  _c1DarkShape(dais, u, const [-3.9, -23.9, -1.3, -26.6, -.75, -29.9, -1.8, -29.9, -1.8, -30.7, 1.8, -30.7], open: true, into: rim);
  _c1DarkShape(dais, u, const [-7.4, -7, 7.4, -7], open: true, into: rim);
  for (final x in const [-2.1, .9, 3.9]) {
    _c1DarkShape(dais, u, [x, -10.6, x, -18.3], open: true, into: rim);
  }
  rim.addArc(Rect.fromCircle(center: dais + Offset(-8.8 * u, -13.5 * u), radius: 1.5 * u), pi * .75, pi * .7);
  k.stroke(rim, teal.withValues(alpha: .5), u * .3);

  double look(double from, double to, double phase) {
    // Looks one way, turns its head over a few frames, looks the other way, turns back.
    final t = k.loop(1, phase);
    double step(double at) => ((t - at) / .045).clamp(0, 1).toDouble();
    final turned = step(from) - step(to);
    return 1 - 2 * turned * turned * (3 - 2 * turned);
  }

  bool blinks(double phase) => k.loop(2, phase) < .035;
  final breath = .012 * k.wave(2);
  // The biggest raven holds the throne from the top of its back: it looks about, blinks, and ruffles its feathers
  // once a loop.
  final perch = dais + Offset(0, -30.7 * u);
  final ruffle = ((k.t - .6) / .13).clamp(0, 1).toDouble(), puff = sin(pi * ruffle);
  c.save();
  c.translate(perch.dx, perch.dy);
  c.rotate(.07 * puff * sin(2 * pi * 5 * ruffle));
  c.scale(1 + .13 * puff, 1 + .03 * puff);
  _c1DarkRaven(k, Offset.zero, 12 * u * (1 - breath), look(.16, .46, .1), facing: -1, blink: blinks(.8) || (ruffle > .1 && ruffle < .9), rim: teal);
  c.restore();

  // The court along the bottom: far arches in the haze, the ledge, and the ravens on it.
  final ground = k.h;
  k.shade(const [Color(0x005FB8C0), Color(0x4D5FB8C0), Color(0x807FD8D8)], area: Rect.fromLTRB(0, ground - 44 * u, k.w, ground), stops: const [0, .7, 1]);
  final arcade = Path();
  for (var i = 0; i < 5; i++) {
    _c1DarkLancet(arcade, Offset((12 + i * 19) * u, ground - 4 * u), 13 * u, 27 * u);
  }
  k.fill(arcade, const Color(0x2690E0DC));
  for (var i = 0; i < 3; i++) {
    final x = k.w * (1.84 * k.loop(1, i * .34) - .42);
    k.glow(Offset(x, ground - 9 * u), (18 + 5 * i) * u, const Color(0x2E8FE0DC));
  }
  final ledge = ground - 6.4 * u;
  c.drawRect(Rect.fromLTRB(0, ledge + 1.6 * u, k.w, ground), k._fill..color = stone);
  c.drawRect(Rect.fromLTRB(0, ledge, k.w, ledge + 1.8 * u), k._fill..color = const Color(0xFF0D141F));
  k.line(Offset(0, ledge), Offset(k.w, ledge), const Color(0xFF3E6578), u * .35);
  _c1DarkRaven(k, Offset(15 * u, ledge), 12 * u * (1 + breath), look(.12, .5, 0), blink: blinks(.3));
  _c1DarkRaven(k, Offset(31 * u, ledge), 9.5 * u * (1 - breath), look(.4, .86, .3), facing: -1, blink: blinks(.62));
  _c1DarkRaven(k, Offset(85 * u, ledge), 11 * u * (1 + breath), look(.3, .7, .55), facing: -1, blink: blinks(.05));
}

void _c1DarkRavencourtFront(_C1 k) {
  final u = k.u;
  // Black feathers rocking down, like leaves do.
  k.each(6, 23, (i, dice, life) {
    final swing = sin(2 * pi * (life * 3 + dice.nextDouble()));
    final x = (i.isEven ? 4 + 22 * dice.nextDouble() : 74 + 22 * dice.nextDouble()) * u + 7 * u * swing;
    final at = Offset(x, k.h * (life * 1.16 - .08) - 2 * u * swing.abs());
    final length = (7 + 4 * dice.nextDouble()) * u, angle = pi / 2 + .9 * cos(2 * pi * (life * 3 + dice.nextDouble())) + (i.isEven ? .5 : -.5);
    final fade = min(1.0, min(life, 1 - life) * 8);
    k.fill(_C1.petalPath(at, angle, length, length * .36, notch: true), Color.fromRGBO(20, 30, 42, fade));
    k.fill(_C1.petalPath(at, angle - .17, length * .82, length * .18), Color.fromRGBO(48, 72, 92, fade));
    k.line(at - Offset.fromDirection(angle, length * .22), at + Offset.fromDirection(angle, length * .8), Color.fromRGBO(150, 200, 212, .9 * fade), u * .25);
  });
  // Dust turning over in the light from the windows.
  final light = _c1DarkCourtLight * u;
  k.each(14, 9, (i, dice, life) {
    final along = dice.nextDouble(), off = (dice.nextDouble() - .5) * 20 * u;
    final at = light + Offset.fromDirection(_c1DarkCourtFall, (10 + 100 * along) * u) + Offset.fromDirection(_c1DarkCourtFall - pi / 2, off) + Offset(3 * u * sin(2 * pi * (life + along)), -5 * u * life);
    final twinkle = sin(pi * life) * (.5 + .5 * sin(2 * pi * (life * 3 + along)));
    k.disc(at, (.22 + .3 * dice.nextDouble()) * u, Color.fromRGBO(220, 255, 248, .7 * twinkle));
  });
}

// ---- Necromancer ----
// A hooded figure over the banner, two green eyes burning in the dark of its hood, a bony hand on a staff crowned
// with a skull in soul-fire. Near the bottom a summoning circle lies on the floor, its marks turning one way and
// its star the other; pale skulls rise out of it, soul-fire winds up both sides and old skulls lie heaped in the
// corners. In front: motes of soul-light and two wisps drifting up over the card.

/// One flame standing on [foot], [wide] and [tall], its point leaning with [sway] (-1 to 1).
Path _c1DarkFlame(Offset foot, double wide, double tall, double sway, [Path? into]) {
  final tip = Offset(foot.dx + sway * wide * .55, foot.dy - tall);
  return (into ?? Path())
    ..moveTo(foot.dx - wide * .5, foot.dy)
    ..cubicTo(foot.dx - wide * 1.05, foot.dy - tall * .36, foot.dx - wide * .1 + sway * wide * .2, foot.dy - tall * .56, tip.dx, tip.dy)
    ..cubicTo(foot.dx + wide * .12 + sway * wide * .5, foot.dy - tall * .6, foot.dx + wide * 1.05, foot.dy - tall * .3, foot.dx + wide * .5, foot.dy)
    ..quadraticBezierTo(foot.dx, foot.dy + wide * .4, foot.dx - wide * .5, foot.dy)
    ..close();
}

/// A skull seen from the front, its crown [r] round, centred on [at]: the bone into [bone], its sockets, nose and
/// the gaps of its teeth into [holes].
void _c1DarkSkull(Offset at, double r, Path bone, Path holes) {
  bone
    ..addOval(Rect.fromCenter(center: at.translate(0, -r * .18), width: r * 2, height: r * 1.8))
    ..moveTo(at.dx - r * .7, at.dy + r * .2)
    ..lineTo(at.dx - r * .56, at.dy + r * .92)
    ..quadraticBezierTo(at.dx, at.dy + r * 1.22, at.dx + r * .56, at.dy + r * .92)
    ..lineTo(at.dx + r * .7, at.dy + r * .2)
    ..close();
  for (final side in const [-1.0, 1.0]) {
    // A socket slanted into a scowl.
    holes
      ..moveTo(at.dx + side * r * .14, at.dy + r * .02)
      ..quadraticBezierTo(at.dx + side * r * .2, at.dy - r * .36, at.dx + side * r * .56, at.dy - r * .42)
      ..quadraticBezierTo(at.dx + side * r * .84, at.dy - r * .1, at.dx + side * r * .6, at.dy + r * .2)
      ..quadraticBezierTo(at.dx + side * r * .3, at.dy + r * .28, at.dx + side * r * .14, at.dy + r * .02)
      ..close();
  }
  holes
    ..moveTo(at.dx, at.dy + r * .22)
    ..lineTo(at.dx + r * .14, at.dy + r * .54)
    ..lineTo(at.dx, at.dy + r * .46)
    ..lineTo(at.dx - r * .14, at.dy + r * .54)
    ..close();
  for (final x in const [-.3, 0.0, .3]) {
    holes.addRect(Rect.fromLTWH(at.dx + (x - .045) * r, at.dy + r * .72, r * .09, r * .4));
  }
}

/// A ribbon of soul-fire winding up from [foot] to [top]: [sway] to each side, [wide] where it faces you and thin
/// where it turns its edge, [turns] winds in all, climbing as the loop goes ([phase] sets it apart from its twin).
Path _c1DarkSoulRibbon(_C1 k, Offset foot, double top, double sway, double wide, double turns, double phase) {
  const steps = 34;
  final left = <Offset>[], right = <Offset>[];
  for (var i = 0; i <= steps; i++) {
    final f = i / steps;
    final a = 2 * pi * (f * turns - k.t * 2 + phase);
    final taper = sin(pi * f) * (1 - f * .45);
    final x = foot.dx + sway * taper * sin(a), y = foot.dy + (top - foot.dy) * f;
    final half = wide * taper * (.16 + .84 * cos(a).abs()) / 2;
    left.add(Offset(x - half, y));
    right.add(Offset(x + half, y));
  }
  final path = Path()..moveTo(left.first.dx, left.first.dy);
  for (final p in left.skip(1)) {
    path.lineTo(p.dx, p.dy);
  }
  for (final p in right.reversed) {
    path.lineTo(p.dx, p.dy);
  }
  return path..close();
}

void _c1DarkNecromancer(_C1 k) {
  final u = k.u, c = k.canvas;
  const soul = Color(0xFF5CFF9A), mid = Color(0xFF22C777), deep = Color(0xFF0B6B4A), pale = Color(0xFFE2FFE8);
  const cloak = Color(0xFF07100F), bone = Color(0xFFCDE6C4);
  _c1DarkStage(k, const Color(0xF0030909), 58);
  final ground = k.h;
  final ring = Offset(50 * u, ground - 15 * u);
  // Mist drifting through the dark behind the figure.
  k.backdrop(() {
    for (var i = 0; i < 3; i++) {
      final x = k.w * (1.84 * k.loop(1, i * .34) - .42);
      k.glow(Offset(x, (22 + 9 * i) * u), (20 + 4 * i) * u, const Color(0x2422C777));
    }
  });

  // The light of the circle on the floor and in the air over it.
  k.shade(const [Color(0x0022C777), Color(0x4022C777), Color(0x7322C777)], area: Rect.fromLTRB(0, ground - 62 * u, k.w, ground), stops: const [0, .7, 1]);
  // Soul-fire winding up both sides, the ribbon behind darker.
  for (final (x, phase) in const [(9.0, .0), (91.0, .37)]) {
    for (final (twin, color) in const [(.5, deep), (.0, mid)]) {
      final area = Rect.fromLTRB((x - 9) * u, ground - 86 * u, (x + 9) * u, ground - 12 * u);
      c.drawPath(
        _c1DarkSoulRibbon(k, Offset(x * u, ground - 13 * u), ground - 86 * u, 5.5 * u, 4.6 * u, 3, phase + twin),
        Paint()..shader = LinearGradient(begin: Alignment.bottomCenter, end: Alignment.topCenter, colors: [color.withValues(alpha: .85), color.withValues(alpha: .5), color.withValues(alpha: 0)], stops: const [0, .55, 1]).createShader(area),
      );
    }
  }

  // The summoning circle, lying on the floor: drawn as rings, then flattened.
  c.save();
  c.translate(ring.dx, ring.dy);
  c.scale(u, u * .27);
  k.glow(Offset.zero, 56, const Color(0x8C22C777));
  final rings = Path()
    ..addOval(Rect.fromCircle(center: Offset.zero, radius: 45))
    ..addOval(Rect.fromCircle(center: Offset.zero, radius: 38.5))
    ..addOval(Rect.fromCircle(center: Offset.zero, radius: 17));
  final marks = Path();
  final turn = 2 * pi * k.loop(1) / 3;
  for (var i = 0; i < 21; i++) {
    final a = turn + i * 2 * pi / 21;
    final at = Offset.fromDirection(a, 41.8), out = Offset.fromDirection(a), along = Offset(-out.dy, out.dx);
    for (final line in _c1DarkRunes[i % 7]) {
      for (var j = 0; j < line.length; j += 2) {
        final p = at + along * (line[j] * 2.1) - out * (line[j + 1] * 2.2);
        j == 0 ? marks.moveTo(p.dx, p.dy) : marks.lineTo(p.dx, p.dy);
      }
    }
  }
  // The star inside turns the other way, a small ring on each of its points.
  final star = Path();
  final back = -2 * pi * k.loop(1) / 7;
  for (var i = 0; i < 7; i++) {
    final p = Offset.fromDirection(back + i * 6 * pi / 7, 38.5);
    i == 0 ? star.moveTo(p.dx, p.dy) : star.lineTo(p.dx, p.dy);
    rings.addOval(Rect.fromCircle(center: Offset.fromDirection(back + i * 2 * pi / 7, 27.8), radius: 3.4));
  }
  star.close();
  final beat = .64 + .22 * k.pulse(2);
  k.stroke(rings, mid.withValues(alpha: .3 * beat), 5);
  k.stroke(star, mid.withValues(alpha: .3 * beat), 4.4);
  k.stroke(rings, soul.withValues(alpha: beat), 1.5);
  k.stroke(star, soul.withValues(alpha: beat), 1.3);
  k.stroke(marks, pale.withValues(alpha: beat), 1.1);
  c.restore();

  // Skulls rising out of the circle, pale and half there.
  k.each(5, 19, (i, dice, life) {
    final x = (const [10.0, 90.0, 25.0, 76.0, 50.0][i] + 3 * sin(2 * pi * (life + i * .3))) * u;
    final at = Offset(x, ground - (13 + (i == 4 ? 26 : 44) * life) * u);
    final r = (i < 2 ? 5.4 : 4.2) * u * (.75 + .25 * life);
    final fade = sin(pi * life) * (i < 2 ? .78 : .42);
    final bones = Path(), holes = Path();
    _c1DarkSkull(at, r, bones, holes);
    k.glow(at, r * 2.6, mid.withValues(alpha: .4 * fade));
    k.fill(bones, const Color(0xFFA8F0C0).withValues(alpha: fade));
    k.fill(holes, const Color(0xFF052018).withValues(alpha: fade));
    for (final side in const [-1.0, 1.0]) {
      k.disc(at + Offset(side * r * .46, -r * .08), r * .13, pale.withValues(alpha: fade));
    }
  });

  // Old skulls heaped in the corners, their sockets still alight.
  final heap = Path(), sockets = Path(), brows = Path();
  for (final (x, y, r) in const [(5.5, 4.6, 5.6), (15.5, 2.6, 4.2), (94.5, 4.4, 5.8), (84.0, 2.4, 4.4), (24.0, .8, 3.2), (75.5, .6, 3.0)]) {
    final at = Offset(x * u, ground - y * u);
    _c1DarkSkull(at, r * u, heap, sockets);
    brows.addArc(Rect.fromCenter(center: at.translate(0, -r * u * .18), width: r * u * 2, height: r * u * 1.8), pi * 1.1, pi * .8);
  }
  k.fill(heap, const Color(0xFF12382E));
  k.stroke(brows, const Color(0xFF3BB884), u * .45);
  k.fill(sockets, const Color(0xFF020A08));
  for (final (i, (x, y, r)) in const [(5.5, 4.6, 5.6), (15.5, 2.6, 4.2), (94.5, 4.4, 5.8), (84.0, 2.4, 4.4)].indexed) {
    for (final side in const [-1.0, 1.0]) {
      k.disc(Offset((x + side * r * .46) * u, ground - (y + r * .1) * u), r * u * (.07 + .04 * k.pulse(2, i * .23)), soul);
    }
  }

  // The necromancer, floating a little: measures from here on are hundredths of the card.
  c.save();
  c.translate(0, .8 * u * k.wave(1));
  c.scale(u);
  k.glow(const Offset(48.4, 11), 26, const Color(0x8022C777));
  // The staff's soul-fire, behind its skull.
  const fire = Offset(48.4, 15.4);
  for (final (band, color) in const [(1.0, deep), (.76, mid), (.5, soul), (.24, pale)]) {
    final flames = _c1DarkFlame(fire, 9.4 * band, (15.5 + 1.6 * k.wave(3)) * band, k.wave(2));
    _c1DarkFlame(fire.translate(-3.4 * band, 0), 5 * band, (9.5 + 2 * k.wave(3, .4)) * band, k.wave(2, .3) - .5, flames);
    _c1DarkFlame(fire.translate(3.6 * band, 0), 5 * band, (11 + 2 * k.wave(4, .2)) * band, k.wave(2, .65) + .4, flames);
    k.fill(flames, color);
  }
  // The staff, the claw that holds its skull, and the skull.
  // Its shaft is lost in the dark further down.
  c.drawPath(
    Path()
      ..moveTo(47.4, 18)
      ..lineTo(49.6, 18)
      ..lineTo(51.4, 64)
      ..lineTo(49.6, 64)
      ..close(),
    Paint()..shader = const LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0xFF16443A), Color(0xFF0E2C26), Color(0x000E2C26)], stops: [0, .55, 1]).createShader(const Rect.fromLTRB(47, 18, 52, 64)),
  );
  c.drawPath(
    Path()
      ..moveTo(47.4, 18)
      ..lineTo(47.9, 18)
      ..lineTo(49.9, 64)
      ..lineTo(49.6, 64)
      ..close(),
    Paint()..shader = const LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0xFF38E08C), Color(0x0038E08C)], stops: [.2, .9]).createShader(const Rect.fromLTRB(47, 18, 52, 64)),
  );
  final claw = Path()
    ..moveTo(48.5, 20.8)
    ..quadraticBezierTo(43, 19.6, 43.4, 13.4)
    ..lineTo(45, 16.6)
    ..quadraticBezierTo(46.2, 18.5, 48.5, 18.7)
    ..quadraticBezierTo(50.8, 18.5, 52, 16.6)
    ..lineTo(53.6, 13.4)
    ..quadraticBezierTo(54, 19.6, 48.5, 20.8)
    ..close();
  k.fill(claw, const Color(0xFF16443A));
  final skull = Path(), holes = Path();
  _c1DarkSkull(const Offset(48.5, 12.4), 4.5, skull, holes);
  k.fill(skull, bone);
  c.save();
  c.clipPath(skull);
  k.disc(const Offset(51.6, 14.4), 4.4, const Color(0x8C5E9A80));
  c.restore();
  k.fill(holes, const Color(0xFF04140E));
  for (final x in const [46.4, 50.6]) {
    k.glow(Offset(x, 12), 2.4, soul.withValues(alpha: .9), add: true);
    k.disc(Offset(x, 12.05), .5 + .14 * k.pulse(4), pale);
  }

  // The cloak: shoulders, the hood, and its hem in tatters that stir.
  final robe = Path()
    ..moveTo(57, 46)
    ..cubicTo(57.4, 35, 61.5, 30.4, 67, 28.4)
    ..cubicTo(64.3, 22, 65, 12, 71, 7)
    ..cubicTo(73.6, 4.6, 76.4, 3.1, 80, 3.6)
    ..cubicTo(85.4, 5, 89.6, 12, 88.6, 21)
    ..cubicTo(88.3, 24.4, 87.6, 26.6, 86.6, 28.4)
    ..cubicTo(92.5, 30, 98.5, 33.4, 101, 40)
    ..lineTo(101, 47);
  final random = Random(5);
  for (var i = 10; i >= 0; i--) {
    final x = 57 + 4.4 * i, stir = .9 * sin(2 * pi * (k.t * 2 + i * .17));
    robe.lineTo(x + stir * .6, i.isEven ? 45.5 + 2 * random.nextDouble() : 51 + 4 * random.nextDouble() + stir);
  }
  robe.close();
  k.fill(robe, cloak);
  // Its arm reaching for the staff.
  final arm = Path()
    ..moveTo(62, 30.6)
    ..quadraticBezierTo(57, 27.4, 52.6, 27.6)
    ..lineTo(52, 34.4)
    ..quadraticBezierTo(57, 37.5, 60.5, 45)
    ..lineTo(66, 40)
    ..close();
  k.fill(arm, cloak);
  // The side of the hood and the shoulder that face the fire.
  final lit = Path()
    ..moveTo(67, 28.4)
    ..cubicTo(64.3, 22, 65, 12, 71, 7)
    ..cubicTo(73.6, 4.6, 76.4, 3.1, 80, 3.6)
    ..cubicTo(75.2, 5.8, 70.6, 9.4, 69.5, 15.4)
    ..cubicTo(68.7, 20, 69.3, 24.6, 70.6, 27.4)
    ..close()
    ..moveTo(57, 46)
    ..cubicTo(57.4, 35, 61.5, 30.4, 67, 28.4)
    ..lineTo(68.5, 29.6)
    ..cubicTo(63.5, 32, 60.4, 36, 59.6, 44)
    ..close()
    ..moveTo(62, 30.6)
    ..quadraticBezierTo(57, 27.4, 52.6, 27.6)
    ..lineTo(52.5, 29.2)
    ..quadraticBezierTo(57, 29.2, 61, 32)
    ..close();
  k.fill(lit, const Color(0xFF11392E));
  final rim = Path()
    ..moveTo(57, 46)
    ..cubicTo(57.4, 35, 61.5, 30.4, 67, 28.4)
    ..cubicTo(64.3, 22, 65, 12, 71, 7)
    ..cubicTo(73.6, 4.6, 76.4, 3.1, 80, 3.6)
    ..moveTo(62, 30.6)
    ..quadraticBezierTo(57, 27.4, 52.6, 27.6);
  k.stroke(rim, const Color(0xFF38E08C), .42);
  final farRim = Path()
    ..moveTo(80, 3.6)
    ..cubicTo(85.4, 5, 89.6, 12, 88.6, 21)
    ..cubicTo(88.3, 24.4, 87.6, 26.6, 86.6, 28.4)
    ..cubicTo(92.5, 30, 98.5, 33.4, 101, 40);
  k.stroke(farRim, const Color(0x99255C58), .36);
  // Folds, and the clasp at its throat.
  final folds = Path()
    ..moveTo(70.5, 30.5)
    ..quadraticBezierTo(77, 35.5, 84.5, 30.5)
    ..moveTo(73, 36)
    ..quadraticBezierTo(72, 42, 73.5, 48)
    ..moveTo(82.5, 35.5)
    ..quadraticBezierTo(84, 41, 82.6, 47)
    ..moveTo(91, 33.5)
    ..quadraticBezierTo(93.5, 39, 93, 45);
  k.stroke(folds, const Color(0xFF142C2A), .5);
  k.fill(_c1DarkShape(const Offset(77.4, 33.4), 1, const [0, -1.9, 1.5, 0, 0, 1.9, -1.5, 0]), bone);
  k.fill(_c1DarkShape(const Offset(77.4, 33.4), .5, const [0, -1.9, 1.5, 0, 0, 1.9, -1.5, 0]), mid);
  // The dark inside the hood, and the eyes in it.
  final face = Path()
    ..moveTo(69.6, 23)
    ..cubicTo(68.2, 16, 71, 9.4, 77.2, 8.6)
    ..cubicTo(83.2, 8.6, 86.6, 14, 85.2, 22.4)
    ..cubicTo(82.2, 27.6, 73, 28, 69.6, 23)
    ..close();
  k.fill(face, const Color(0xFF010303));
  k.stroke(face, const Color(0xFF0E2A26), .4);
  final flicker = .8 + .2 * k.pulse(5);
  final eyes = Path(), trails = Path();
  for (final (x, side) in const [(74.3, -1.0), (80.7, 1.0)]) {
    final at = Offset(x, 17.6);
    k.glow(at, 4.6 * flicker, soul.withValues(alpha: .75), add: true);
    eyes
      ..moveTo(x - side * 1.5, 18.3)
      ..quadraticBezierTo(x - side * .2, 16.3, x + side * 1.9, 16.2)
      ..quadraticBezierTo(x + side * .8, 18.5, x - side * 1.5, 18.3)
      ..close();
    // A lick of fire trailing from the corner of each.
    final lick = k.wave(3, side * .2);
    trails
      ..moveTo(x + side * .6, 17)
      ..quadraticBezierTo(x + side * 2.4, 16, x + side * (2.6 + .5 * lick), 13.4 - .5 * lick)
      ..quadraticBezierTo(x + side * 1.5, 15.4, x + side * 1.9, 16.2)
      ..close();
  }
  k.fill(trails, mid.withValues(alpha: .9));
  k.fill(eyes, pale);
  // The hand on the staff: four finger bones and a thumb.
  final fingers = Path();
  for (var i = 0; i < 4; i++) {
    fingers
      ..moveTo(52.3, 28.6 + i * 1.45)
      ..lineTo(47.6 - (i == 1 || i == 2 ? .4 : 0), 28.9 + i * 1.45);
  }
  fingers
    ..moveTo(52.4, 34.2)
    ..lineTo(50.6, 35.4);
  k.stroke(fingers, const Color(0xFF52806A), 1.2);
  k.stroke(fingers, bone, .78);
  c.restore();
}

void _c1DarkNecromancerFront(_C1 k) {
  final u = k.u;
  const soul = Color(0xFF5CFF9A), pale = Color(0xFFE2FFE8);
  // Motes of soul-light rising.
  k.each(13, 61, (i, dice, life) {
    final spread = dice.nextDouble();
    final x = (i % 3 == 0 ? 20 + 60 * spread : (i.isEven ? 2 + 14 * spread : 98 - 14 * spread)) * u;
    final at = Offset(x + 2.4 * u * sin(2 * pi * (life * 2 + spread)), k.h * (1.02 - life * (.6 + .5 * dice.nextDouble())));
    final fade = sin(pi * life), size = (.45 + .6 * dice.nextDouble()) * u;
    k.glow(at, size * 4.5, soul.withValues(alpha: .5 * fade));
    k.disc(at, size * .7, pale.withValues(alpha: .95 * fade));
  });
  // Two wisps: a round head with hollow eyes and a tail that wags behind it.
  for (final (phase, x0, lean) in const [(.0, 96.0, -1.0), (.5, 5.0, 1.0)]) {
    final life = k.loop(1, phase);
    if (life > .62) continue;
    final f = life / .62, fade = min(1.0, min(f, 1 - f) * 5);
    Offset where(double g) => Offset((x0 + lean * 4 * sin(2 * pi * g * 1.5)) * u, k.h * (1.05 - 1.15 * g));
    final head = where(f), r = 2.5 * u;
    final tail = Path();
    final edge = <Offset>[];
    for (var j = 0; j <= 8; j++) {
      final p = where(f - j * .0075), half = r * (1 - pow(j / 8, 1.6)) * .98;
      tail.lineTo(p.dx - half, p.dy);
      edge.add(Offset(p.dx + half, p.dy));
      if (j == 0) tail.moveTo(p.dx - half, p.dy);
    }
    for (final p in edge.reversed) {
      tail.lineTo(p.dx, p.dy);
    }
    k.glow(head, r * 3.2, soul.withValues(alpha: .5 * fade));
    k.fill(tail..close(), soul.withValues(alpha: .6 * fade));
    k.disc(head, r, pale.withValues(alpha: .92 * fade));
    for (final side in const [-1.0, 1.0]) {
      k.canvas.drawOval(Rect.fromCenter(center: head + Offset(side * r * .38, -r * .1), width: r * .36, height: r * .56), k._fill..color = const Color(0xFF063322).withValues(alpha: fade));
    }
  }
}

// ---- Demon sigil ----
// A burning mark over the banner: a horned sign inside rings of ticks and teeth that turn against each other,
// flames standing on its rim. Two great ridged horns hang down from the top corners, lit along their inner edges;
// along the bottom black rock is split by cracks of lava that pulse, under crags and rising heat. In front: embers
// flung upward.

/// A horn hanging from the card's top corner down its side: the horn into [horn], the band along its inner edge
/// that catches the light into [lit], the rim itself into [rim] and its ridges into [ridges]. [right]: the right one.
void _c1DarkHorn(_C1 k, bool right, Path horn, Path lit, Path rim, Path ridges) {
  final u = k.u;
  const steps = 22;
  Offset flip(Offset p) => right ? Offset(k.w - p.dx, p.dy) : p;
  final outer = <Offset>[], inner = <Offset>[], band = <Offset>[];
  for (var i = 0; i <= steps; i++) {
    final s = i / steps, m = 1 - s;
    // Down from the corner, out to the edge, then its point turning back in.
    const p0 = Offset(13, -8), p1 = Offset(1, 9), p2 = Offset(-3, 29), p3 = Offset(8, 47);
    final c = (p0 * (m * m * m) + p1 * (3 * m * m * s) + p2 * (3 * m * s * s) + p3 * (s * s * s)) * u;
    final d = (p1 - p0) * (3 * m * m) + (p2 - p1) * (6 * m * s) + (p3 - p2) * (3 * s * s);
    final n = Offset(-d.dy, d.dx) / d.distance;
    final half = 9.5 * u * pow(m, .8) + .1 * u;
    // (n points to the card's edge; the inner side is the other one.)
    outer.add(flip(c + n * half));
    inner.add(flip(c - n * half));
    band.add(flip(c - n * (half * .3)));
    if (i > 1 && i < steps - 1 && i.isEven) {
      final a = flip(c - n * half), b = flip(c + n * (half * .75)), bend = flip(c + d / d.distance * (half * .7));
      ridges
        ..moveTo(a.dx, a.dy)
        ..quadraticBezierTo(bend.dx, bend.dy, b.dx, b.dy);
    }
  }
  void run(Path path, List<Offset> there, List<Offset> andBack) {
    path.moveTo(there.first.dx, there.first.dy);
    for (final p in there.skip(1)) {
      path.lineTo(p.dx, p.dy);
    }
    for (final p in andBack.reversed) {
      path.lineTo(p.dx, p.dy);
    }
    path.close();
  }

  run(horn, outer, inner);
  run(lit, band, inner);
  rim.moveTo(inner.first.dx, inner.first.dy);
  for (final p in inner.skip(1)) {
    rim.lineTo(p.dx, p.dy);
  }
}

/// Where the sigil burns, and how big (hundredths of the card's width).
const _c1DarkSigilAt = Offset(61, 18);

void _c1DarkDemonsigil(_C1 k) {
  final u = k.u;
  const ember = Color(0xFFFF7A1A), hot = Color(0xFFFFD86B), white = Color(0xFFFFF4D0), blood = Color(0xFFB3121F);
  _c1DarkStage(k, const Color(0xEB0A0303), 56);
  final at = _c1DarkSigilAt * u, r = 13.2 * u * (1 + .02 * k.pulse(2));
  final ground = k.h;

  // The fire's light: round the sigil, and up from the lava below.
  k.glow(at, r * 3.4, const Color(0x99A8141A));
  k.glow(at, r * 1.7, const Color(0x80FF5A1A));
  k.shade(const [Color(0x00C4201A), Color(0x59C4201A), Color(0xB3FF5A1A)], area: Rect.fromLTRB(0, ground - 52 * u, k.w, ground), stops: const [0, .62, 1]);

  // Flames standing on the sigil's rim.
  for (final (band, color) in const [(1.0, blood), (.72, ember), (.4, hot)]) {
    final flames = Path();
    for (var i = 0; i < 9; i++) {
      final a = -pi + (i + .5) * pi / 9;
      final foot = at + Offset.fromDirection(a, r * .97);
      final tall = r * (.42 + .3 * sin(a).abs() + .1 * (i % 3)) * (.8 + .2 * k.wave(3, i * .37));
      _c1DarkFlame(foot.translate(0, r * .08), r * .3 * band, tall * band, k.wave(2, i * .29) + cos(a) * .6, flames);
    }
    k.fill(flames, color);
  }
  // The sigil: a dark disc, rings, ticks turning one way and teeth the other, then the horned sign itself.
  k.disc(at, r, const Color(0xB3070202));
  final rings = Path()
    ..addOval(Rect.fromCircle(center: at, radius: r))
    ..addOval(Rect.fromCircle(center: at, radius: r * .86))
    ..addOval(Rect.fromCircle(center: at, radius: r * .64));
  final turn = 2 * pi * k.loop(1) / 8;
  for (var i = 0; i < 24; i++) {
    final a = turn + i * pi / 12;
    final from = at + Offset.fromDirection(a, r * (i % 3 == 0 ? .86 : .92)), to = at + Offset.fromDirection(a, r);
    rings
      ..moveTo(from.dx, from.dy)
      ..lineTo(to.dx, to.dy);
  }
  for (var i = 0; i < 8; i++) {
    final a = -turn + i * pi / 4;
    final l = at + Offset.fromDirection(a - .16, r * .86), tip = at + Offset.fromDirection(a, r * .68), rr = at + Offset.fromDirection(a + .16, r * .86);
    rings
      ..moveTo(l.dx, l.dy)
      ..lineTo(tip.dx, tip.dy)
      ..lineTo(rr.dx, rr.dy);
  }
  final sign = Path();
  for (final line in const [
    [0.0, -.56, 0.0, -.2],
    [0.0, .2, 0.0, .58],
    [0.0, -.2, .14, 0.0, 0.0, .2, -.14, 0.0, 0.0, -.2],
    [-.4, -.56, -.3, -.3, 0.0, -.4, .3, -.3, .4, -.56],
    [-.34, .22, -.26, .34, .26, .34, .34, .22],
    [-.15, .44, 0.0, .58, .15, .44],
    [-.38, -.1, -.38, .08],
    [.38, -.1, .38, .08],
  ]) {
    _c1DarkShape(at, r, line, open: true, into: sign);
  }
  final burn = .78 + .22 * k.pulse(3);
  k.stroke(rings, blood.withValues(alpha: .55), u * 1.5);
  k.stroke(sign, blood.withValues(alpha: .7), u * 2.2);
  k.stroke(rings, ember.withValues(alpha: burn), u * .7);
  k.stroke(sign, ember, u * 1.15);
  k.stroke(rings, hot.withValues(alpha: .9 * burn), u * .25);
  k.stroke(sign, Color.lerp(hot, white, k.pulse(3))!, u * .45);
  k.glow(at, r * .34, white.withValues(alpha: .5 + .3 * k.pulse(3)), add: true);

  // The horns.
  final horn = Path(), lit = Path(), rim = Path(), ridges = Path();
  _c1DarkHorn(k, false, horn, lit, rim, ridges);
  _c1DarkHorn(k, true, horn, lit, rim, ridges);
  k.fill(horn, const Color(0xFF2A0F0C));
  k.fill(lit, Color.lerp(const Color(0xFF7A2414), const Color(0xFFA83A18), k.pulse(3))!);
  k.stroke(ridges, const Color(0xFF0C0403), u * .7);
  k.stroke(horn, const Color(0xFF0C0403), u * .5);
  k.stroke(rim, Color.lerp(ember, hot, .3 * k.pulse(3))!, u * .55);

  // The ground: crags against the glow, heat rising, then a crust of black rock with lava showing between its
  // plates, which get bigger towards you.
  k.fill(k.ridgePath(ground - 17 * u, 20 * u, 8, sharp: .9, steps: 64), const Color(0xFF300A0A));
  k.fill(k.ridgePath(ground - 15 * u, 11 * u, 31, sharp: .7, shift: .3, steps: 64), const Color(0xFF160505));
  k.each(6, 13, (i, dice, life) {
    final x = k.w * (i + .5) / 6 + 4 * u * sin(2 * pi * (life + i * .3));
    k.glow(Offset(x, ground - (10 + 34 * life) * u), (9 + 5 * dice.nextDouble()) * u, const Color(0xFFFF7A2A).withValues(alpha: .16 * sin(pi * life)));
  });
  final beat = k.pulse(2);
  final top = ground - 17.5 * u;
  k.shade([blood, ember, hot, const Color(0xFFFFE9A8)], area: Rect.fromLTRB(0, top, k.w, ground), stops: [0, .34 - .14 * beat, .8 - .16 * beat, 1]);
  final plates = Path();
  final random = Random(47);
  var y = top - u;
  for (final (tall, count, gap) in const [(3.4, 9, .45), (4.0, 7, .6), (5.2, 5, .8), (7.4, 4, 1.05)]) {
    final shift = random.nextDouble();
    double edge(int i) => i <= 0 ? -3 * u : (i >= count ? k.w + 3 * u : k.w * (i - .5 + shift + .3 * sin(i * 2.4 + count)) / count);
    for (var i = 0; i < count; i++) {
      final l = edge(i) + gap * u, r = edge(i + 1) - gap * u, t = y + gap * u, b = y + tall * u - gap * u;
      double jig(double by) => (random.nextDouble() - .5) * by * u;
      plates
        ..moveTo(l + jig(1.6), t + jig(1.5))
        ..lineTo((l + r) / 2 + jig(3), t + jig(2) - .5 * u)
        ..lineTo(r + jig(1.6), t + jig(1.5))
        ..lineTo(r + jig(1.2), b + jig(1.2))
        ..lineTo((l + r) / 2 + jig(3), b + jig(1.6) + .4 * u)
        ..lineTo(l + jig(1.2), b + jig(1.2))
        ..close();
    }
    y += tall * u;
  }
  k.fill(plates, const Color(0xFF0C0404));
  k.stroke(plates, const Color(0xFF4A0E0C), u * .3);
  // Lava welling up where the rock is widest apart.
  for (final (x, up, phase) in const [(16.0, 3.0, .0), (47.0, 8.0, .4), (82.0, 4.0, .7)]) {
    k.glow(Offset(x * u, ground - up * u), (8 + 4 * k.pulse(2, phase)) * u, const Color(0x66FF8A2A), add: true);
  }
}

void _c1DarkDemonsigilFront(_C1 k) {
  final u = k.u;
  const ember = Color(0xFFFF7A1A), hot = Color(0xFFFFE08A);
  // Embers flung up from the lava: fast at first, slowing, drifting off sideways as they die.
  k.each(15, 77, (i, dice, life) {
    final x0 = k.w * (i % 3 == 0 ? .15 + .7 * dice.nextDouble() : (i.isEven ? .22 * dice.nextDouble() : 1 - .22 * dice.nextDouble()));
    final rise = k.h * (.35 + .6 * dice.nextDouble()), drift = (dice.nextDouble() - .5) * 26 * u;
    Offset where(double f) {
      final eased = 1 - pow(1 - f, 2.4).toDouble();
      return Offset(x0 + drift * f + 2 * u * sin(2 * pi * (f * 2 + i * .3)), k.h + 2 * u - rise * eased);
    }

    final at = where(life), tail = where(max(0, life - .016));
    final fade = life < .1 ? life / .1 : pow(1 - life, .8).toDouble();
    final size = (.45 + .6 * dice.nextDouble()) * u;
    k.line(tail, at, ember.withValues(alpha: .5 * fade), size * .8);
    k.glow(at, size * 4, ember.withValues(alpha: .55 * fade));
    k.disc(at, size * .6, hot.withValues(alpha: fade));
  }, speed: 2);
}

// ---- Dark knight ----
// A black knight's helm over the banner: a ridged great helm with a brow like a scowl, breaths in its cheek, one
// cold eye burning in the slit and trailing light, a crimson crest streaming from its crown, pauldrons and gorget
// fading into the dark. A lance with a torn crimson pennon stands beside it; ash and snow blow past, and along the
// bottom spears and arrows stand in the fog under a far keep. In front: ash drifting and a slow glint sweeping by.

/// Where the knight's helm is (its middle, in hundredths of the card's width), and how big he is drawn.
const _c1DarkHelmAt = Offset(73, 21.5);
const _c1DarkHelmScale = 1.2;

/// A strip of cloth (or a tail of horsehair) streaming left from [from]: [long], [wide] where it is tied and [end]
/// of that at its tail, fuller in its middle by [swell], arcing up by [arc] on the way, rippling as the loop goes,
/// its tail cut into [tails] points. [fold] below 1: only its upper part (for shading).
Path _c1DarkStreamer(_C1 k, Offset from, double long, double wide, {double end = .6, int tails = 3, double rise = 0, double arc = 0, double swell = 0, double ripple = 1, double phase = 0, double fold = 1}) {
  const steps = 14;
  final upper = <Offset>[], lower = <Offset>[];
  for (var i = 0; i <= steps; i++) {
    final f = i / steps;
    final wave = ripple * f * sin(2 * pi * (f * 1.4 - k.t * 2 + phase));
    final x = from.dx - long * f, y = from.dy - rise * f * f - arc * 4 * f * (1 - f * 1.05) + wave * wide * .28;
    final half = wide * (1 + (end - 1) * f + swell * sin(pi * f)) / 2;
    upper.add(Offset(x, y - half));
    lower.add(Offset(x + wave * wide * .1, y - half + 2 * half * fold));
  }
  final path = Path()..moveTo(upper.first.dx, upper.first.dy);
  for (final p in upper.skip(1)) {
    path.lineTo(p.dx, p.dy);
  }
  // The torn tail: points with deep cuts between them.
  final a = upper.last, b = lower.last;
  for (var j = 1; j < tails * 2; j++) {
    final p = Offset.lerp(a, b, j / (tails * 2))!;
    path.lineTo(p.dx + (j.isOdd ? long * (.1 + .04 * (j % 3)) : -long * .03 * (j % 4)), p.dy);
  }
  for (final p in lower.reversed) {
    path.lineTo(p.dx, p.dy);
  }
  return path..close();
}

void _c1DarkDarkknight(_C1 k) {
  final u = k.u, c = k.canvas;
  const steel = Color(0xFF283346), shade = Color(0xFF141A26), plate = Color(0xFF46566E), shine = Color(0xFF9DB8DC), rim = Color(0xFFCFE4FF);
  const crimson = Color(0xFFB01E2E), wine = Color(0xFF620F1C), black = Color(0xFF05070B), eye = Color(0xFF58C8FF);
  _c1DarkStage(k, const Color(0xEB05070C), 58);
  final helm = _c1DarkHelmAt * u;
  final ground = k.h;
  // Cold light behind the helm, so it stands out of the night.
  k.glow(helm + Offset(-2 * u, -2 * u), 44 * u, const Color(0x73466A9C));
  k.glow(helm + Offset(0, -3 * u), 22 * u, const Color(0x597FA8D8));

  // Snow far off, blown down and to the left.
  final snow = Path();
  k.each(26, 3, (i, dice, life) {
    final x = k.w * (dice.nextDouble() * 1.3) - k.w * .3 * life, y = k.h * (life * 1.08 - .04) + 2 * u * sin(2 * pi * (life * 2 + i * .1));
    snow.addOval(Rect.fromCircle(center: Offset(x, y), radius: (.18 + .3 * dice.nextDouble()) * u));
  });
  k.fill(snow, const Color(0x66BFD4F0));

  // The field: a far keep in the fog, then spears and arrows left standing.
  k.shade(const [Color(0x004A6A9A), Color(0x4D4A6A9A), Color(0x8C7FA0CC)], area: Rect.fromLTRB(0, ground - 44 * u, k.w, ground), stops: const [0, .68, 1]);
  final keep = Path();
  for (final (x, wide, tall) in const [(20.0, 9.0, 21.0), (31.0, 14.0, 13.0), (45.0, 6.5, 25.0), (54.0, 12.0, 15.0), (68.0, 8.0, 19.0)]) {
    final l = (x - wide / 2) * u, t = ground - (tall + 4) * u, tooth = wide * u / 5;
    keep.addRect(Rect.fromLTRB(l, t, l + wide * u, ground));
    for (var j = 0; j < 5; j += 2) {
      keep.addRect(Rect.fromLTWH(l + tooth * j, t - 1.6 * u, tooth, 1.7 * u));
    }
  }
  k.fill(keep, const Color(0xFF223049));
  for (var i = 0; i < 3; i++) {
    final x = k.w * (1.84 * k.loop(1, i * .34) - .42);
    k.glow(Offset(x, ground - 8 * u), (20 + 5 * i) * u, const Color(0x337FA0CC));
  }
  final shafts = Path(), heads = Path();
  for (final (x, long, lean, kind) in const [(6.0, 34.0, -.12, 0), (15.0, 17.0, .42, 1), (27.0, 23.0, .2, 0), (38.0, 12.0, -.5, 1), (63.0, 14.0, .36, 1), (78.0, 26.0, -.24, 0), (88.0, 15.0, -.6, 1), (95.0, 36.0, .1, 0)]) {
    final foot = Offset(x * u, ground + u), d = Offset(sin(lean), -cos(lean)), n = Offset(-d.dy, d.dx);
    final tip = foot + d * (long * u);
    shafts
      ..moveTo(foot.dx, foot.dy)
      ..lineTo(tip.dx, tip.dy);
    Offset p(double along, double out) => tip + d * (along * u) + n * (out * u);
    if (kind == 0) {
      // A spear's leaf of a head.
      heads
        ..moveTo(p(-1.5, -.5).dx, p(-1.5, -.5).dy)
        ..lineTo(p(1.2, -1.15).dx, p(1.2, -1.15).dy)
        ..lineTo(p(5, 0).dx, p(5, 0).dy)
        ..lineTo(p(1.2, 1.15).dx, p(1.2, 1.15).dy)
        ..lineTo(p(-1.5, .5).dx, p(-1.5, .5).dy)
        ..close();
    } else {
      // An arrow's feathers.
      for (final side in const [-1.0, 1.0]) {
        heads
          ..moveTo(p(.4, 0).dx, p(.4, 0).dy)
          ..lineTo(p(-.6, side * 1.3).dx, p(-.6, side * 1.3).dy)
          ..lineTo(p(-3.4, side * 1.3).dx, p(-3.4, side * 1.3).dy)
          ..lineTo(p(-2.6, 0).dx, p(-2.6, 0).dy)
          ..close();
      }
    }
  }
  k.stroke(shafts, black, u * .75);
  k.fill(heads, black);
  k.fill(k.ridgePath(ground - 1.5 * u, 5 * u, 17), black);

  // The knight: measures from here on are hundredths of the card from the middle of his helm.
  c.save();
  c.translate(helm.dx, helm.dy + .5 * u * k.wave(1));
  c.scale(u * _c1DarkHelmScale);
  // His torn cape, streaming out behind his shoulder.
  final cape = _c1DarkStreamer(k, const Offset(-6, 10.5), 27, 11, end: .95, tails: 4, rise: 6.5, ripple: 1.3, phase: .5);
  k.fill(cape, const Color(0xFF8A1624));
  c.save();
  c.clipPath(cape);
  k.fill(_c1DarkStreamer(k, const Offset(-6, 14.5), 27, 5.5, end: .95, tails: 4, rise: 6.5, ripple: 1.3, phase: .58), const Color(0xFF4A0B16));
  k.fill(_c1DarkStreamer(k, const Offset(-6, 6.2), 27, 1.1, end: .6, tails: 1, rise: 6.5, ripple: 1.3, phase: .46), crimson);
  c.restore();
  // Chest and pauldrons' lower plates, lost in the dark further down.
  c.save();
  c.translate(0, -2);
  final lower = Path()
    ..moveTo(-10, 20)
    ..lineTo(1, 23.5)
    ..lineTo(10.5, 20)
    ..lineTo(14, 42)
    ..lineTo(-13, 42)
    ..close();
  for (final side in const [-1.0, 1.0]) {
    lower
      ..moveTo(side * 9, 25)
      ..lineTo(side * 27, 25)
      ..quadraticBezierTo(side * 27.4, 30.5, side * 24.5, 32.6)
      ..quadraticBezierTo(side * 17.5, 35.2, side * 11, 32.6)
      ..close();
  }
  const fade = LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0xFF222C3D), Color(0xE6222C3D), Color(0x00222C3D)], stops: [0, .45, 1]);
  c.drawPath(lower, Paint()..shader = fade.createShader(const Rect.fromLTRB(-28, 22, 28, 40)));
  final seams = Path()
    ..moveTo(1, 25.5)
    ..lineTo(1.4, 33)
    ..moveTo(-24.5, 32.6)
    ..quadraticBezierTo(-17.5, 35.2, -11, 32.6)
    ..moveTo(11, 32.6)
    ..quadraticBezierTo(17.5, 35.2, 24.5, 32.6);
  k.stroke(seams, const Color(0x66526684), .4);
  final pauldrons = Path(), trims = Path();
  for (final side in const [-1.0, 1.0]) {
    pauldrons
      ..moveTo(side * 7.5, 26.5)
      ..quadraticBezierTo(side * 7.6, 14.6, side * 17, 13.6)
      ..quadraticBezierTo(side * 27.5, 14.4, side * 28, 26.5)
      ..close();
    trims
      ..moveTo(side * 7.5, 26.5)
      ..lineTo(side * 28, 26.5)
      ..moveTo(side * 9.5, 22)
      ..quadraticBezierTo(side * 17.5, 18, side * 26.5, 22);
  }
  k.fill(pauldrons, steel);
  c.save();
  c.clipPath(pauldrons);
  // The light falls from the upper left: a lit plane on each, and shadow under the helm.
  k.disc(const Offset(-21, 13), 9, plate);
  k.disc(const Offset(13, 12), 6.5, plate.withValues(alpha: .7));
  k.disc(const Offset(0, 22), 13, shade);
  c.restore();
  k.stroke(trims, const Color(0xFF0B1019), .55);
  final edges = Path()
    ..moveTo(-27.6, 23)
    ..quadraticBezierTo(-27, 14.6, -17, 13.6)
    ..quadraticBezierTo(-11, 14.2, -9, 18)
    ..moveTo(9, 18)
    ..quadraticBezierTo(11, 14.2, 17, 13.6)
    ..quadraticBezierTo(27, 14.6, 27.6, 23);
  k.stroke(edges, rim.withValues(alpha: .8), .36);
  c.restore();
  // The gorget under his chin.
  k.fill(_c1DarkShape(Offset.zero, 1, const [-7.5, 9.5, 7, 9.5, 11, 17, 1, 20.5, -11.5, 17]), shade);
  k.stroke(_c1DarkShape(Offset.zero, 1, const [-11.5, 17, 1, 20.5, 11, 17], open: true), plate, .5);

  // The crest streaming from his crown.
  final crest = _c1DarkStreamer(k, const Offset(-.6, -12.4), 21, 3.6, end: .8, swell: 1.1, arc: 2.6, tails: 4, ripple: 1.1, phase: .3);
  k.fill(crest, crimson);
  c.save();
  c.clipPath(crest);
  k.fill(_c1DarkStreamer(k, const Offset(-.6, -10.6), 21, 2.4, end: .8, swell: 1.1, arc: 2.6, tails: 4, ripple: 1.1, phase: .36), wine);
  k.fill(_c1DarkStreamer(k, const Offset(-.6, -13.4), 21, .5, end: .5, swell: 1.6, arc: 2.6, tails: 1, ripple: 1.1, phase: .27), const Color(0xFFE2505A));
  c.restore();
  c.drawRect(const Rect.fromLTRB(-2.9, -14.8, -.1, -13), k._fill..color = plate);
  // The helm: its shape, the lit half left of the ridge, and the bands riveted over crown and brow.
  final shell = Path()
    ..moveTo(-9.7, -1)
    ..cubicTo(-10.2, -9, -5.6, -13.8, -.6, -13.8)
    ..cubicTo(4.6, -13.8, 9.8, -9, 9.5, -1)
    ..lineTo(9.1, 5)
    ..cubicTo(8.6, 9.2, 4.4, 12.6, -1, 14.4)
    ..cubicTo(-5.6, 12.6, -9.4, 9.2, -9.9, 5)
    ..close();
  k.fill(shell, shade);
  c.save();
  c.clipPath(shell);
  c.drawRect(const Rect.fromLTRB(-11, -15, -1.4, 16), k._fill..color = steel);
  // A band of light down the dome's left, and the reinforcing bands.
  k.fill(_c1DarkShape(Offset.zero, 1, const [-8.6, -6, -6.6, -10.4, -4.4, -12.4, -4.6, -9.6, -6.4, -6.2, -7, -2.6, -8.8, -2.4]), plate);
  k.fill(_c1DarkShape(Offset.zero, 1, const [-2.7, -15, -.3, -15, -.2, -1.2, -2.8, -1.2]), plate);
  k.fill(_c1DarkShape(Offset.zero, 1, const [-11, -4.8, -1.5, -2.2, 11, -4.8, 11, -2.6, -1.5, .2, -11, -2.6]), plate);
  k.fill(_c1DarkShape(Offset.zero, 1, const [-2.7, -15, -2.1, -15, -2.2, -2.2, -2.8, -2.2]), shine);
  k.fill(_c1DarkShape(Offset.zero, 1, const [-11, -4.8, -1.5, -2.2, -1.5, -1.85, -11, -4.45]), shine);
  c.restore();
  // The slit he looks out of, the ridge of the faceplate and the breaths in its cheek.
  k.fill(_c1DarkShape(Offset.zero, 1, const [-8.5, -2.4, -1.5, -.2, 8.1, -2.4, 7.9, -.4, -1.5, 2.2, -8.3, -.4]), const Color(0xFF020305));
  k.line(const Offset(-1.5, 2.2), const Offset(-1, 14.2), const Color(0xFF0A0E15), .5);
  k.line(const Offset(-1.9, 2.4), const Offset(-1.4, 13.8), shine.withValues(alpha: .7), .22);
  final breaths = Path();
  for (final (x, y, tall) in const [(2.2, 4.4, 2.6), (4.0, 4.0, 2.6), (5.8, 3.6, 2.4), (2.0, 8.2, 2.2), (3.7, 7.8, 2.0), (5.3, 7.3, 1.6)]) {
    breaths.addRRect(RRect.fromRectAndRadius(Rect.fromLTWH(x, y, .8, tall), const Radius.circular(.4)));
  }
  for (final (x, y) in const [(-7.2, 4.2), (-5.6, 6.2), (-7.0, 8.0)]) {
    breaths.addOval(Rect.fromCircle(center: Offset(x, y), radius: .5));
  }
  k.fill(breaths, const Color(0xFF05070B));
  final rivets = Path();
  for (final (x, y) in const [(-8.0, -3.6), (-5.0, -2.8), (2.0, -2.8), (5.0, -3.6), (8.0, -4.2), (-1.5, -6.5), (-1.5, -10.5)]) {
    rivets.addOval(Rect.fromCircle(center: Offset(x, y), radius: .34));
  }
  k.fill(rivets, shine);
  // The cold light along his far side.
  final back = Path()
    ..moveTo(2.4, -13.5)
    ..cubicTo(6.6, -12.6, 9.8, -8, 9.5, -1)
    ..lineTo(9.1, 5)
    ..cubicTo(8.6, 9.2, 4.4, 12.6, -.6, 14.2);
  k.stroke(back, rim.withValues(alpha: .85), .4);

  // His eyes: one faint, one burning, its light trailing off into the wind.
  final flicker = .85 + .15 * k.pulse(5);
  c.drawOval(Rect.fromCenter(center: const Offset(3.6, -.9), width: 2.2, height: .7), k._fill..color = const Color(0x8058C8FF));
  const from = Offset(-5, -.75);
  final upper = <Offset>[], under = <Offset>[];
  for (var i = 0; i <= 12; i++) {
    final g = i / 12;
    final at = from + Offset(-17 * g, -6 * pow(g, 1.4) + 1.3 * g * sin(2 * pi * (g * 1.5 - k.t * 3)));
    final half = .85 * pow(1 - g, 1.2) + .02;
    upper.add(at.translate(0, -half));
    under.add(at.translate(0, half));
  }
  final trail = Path()..moveTo(upper.first.dx, upper.first.dy);
  for (final p in [...upper.skip(1), ...under.reversed]) {
    trail.lineTo(p.dx, p.dy);
  }
  k.glow(from, 7 * flicker, eye.withValues(alpha: .8), add: true);
  k.fill(trail..close(), eye.withValues(alpha: .85));
  c.drawOval(Rect.fromCenter(center: from, width: 3.4, height: 1.25 * flicker), k._fill..color = const Color(0xFFF2FBFF));
  c.restore();
}

void _c1DarkDarkknightFront(_C1 k) {
  final u = k.u;
  // Ash and a few flakes of snow blowing past, close to the eye.
  k.each(12, 87, (i, dice, life) {
    final x = k.w * (dice.nextDouble() * 1.35) - k.w * .4 * life + 3 * u * sin(2 * pi * (life * 2 + i * .2));
    final at = Offset(x, k.h * (life * 1.1 - .05));
    final size = (.5 + .8 * dice.nextDouble()) * u, turn = 2 * pi * (life * (i.isEven ? 2 : -3) + dice.nextDouble());
    final fade = min(1.0, min(life, 1 - life) * 8);
    if (i % 3 == 0) {
      k.glow(at, size * 2.6, Color.fromRGBO(200, 225, 255, .3 * fade));
      k.disc(at, size * .6, Color.fromRGBO(232, 242, 255, .9 * fade));
    } else {
      final d = Offset.fromDirection(turn, size), n = Offset.fromDirection(turn + pi / 2, size * .55);
      k.fill(
        Path()
          ..moveTo(at.dx + d.dx, at.dy + d.dy)
          ..lineTo(at.dx + n.dx, at.dy + n.dy)
          ..lineTo(at.dx - d.dx * .8, at.dy - d.dy * .8)
          ..lineTo(at.dx - n.dx * .7, at.dy - n.dy * .7)
          ..close(),
        Color.fromRGBO(120, 136, 160, .8 * fade),
      );
    }
  });
  // A glint sweeps slowly over the card, as off a drawn blade, and catches on the helm as it passes.
  final life = k.loop(1, .2);
  if (life < .4) {
    final f = life / .4, x = k.w * (-.5 + 1.9 * (f * f * (3 - 2 * f)));
    final fade = sin(pi * f);
    for (final (wide, alpha) in const [(9.0, .035), (3.2, .07), (.7, .2)]) {
      k.fill(
        Path()
          ..moveTo(x, 0)
          ..lineTo(x + wide * u, 0)
          ..lineTo(x + wide * u - k.h * .42, k.h)
          ..lineTo(x - k.h * .42, k.h)
          ..close(),
        Color.fromRGBO(207, 228, 255, alpha * fade),
      );
    }
  }
  final catchLight = ((k.loop(1, .2) - .21) / .1).clamp(0, 1).toDouble();
  final helm = _c1DarkHelmAt * u;
  k.sparkle(helm + Offset(-6 * u, -9.4 * u) * _c1DarkHelmScale, (1.2 + .3 * k.pulse(2) + 3.6 * sin(pi * catchLight)) * u, const Color(0xFFF2FBFF), turn: pi / 4 * catchLight, halo: const Color(0xFF58C8FF));
}

// ---- Outbreak ----
// Quarantine has failed. Along the top a striped barrier beam drips with slime; a caged warning lamp flickers and
// turns under it, a clawed warning plate hangs from one bolt, the wall is scored with scratches. Along the bottom
// rotting arms reach up out of rolling green fog, fingers curling, with a crowd of shapes swaying behind them.
// In front: spores floating and a drip that falls now and then.

/// A rotting arm reaching up from [foot], its palm [s] wide, leaning by [lean]: it strains upward and its fingers
/// curl towards [side] (1 right, -1 left) as the loop goes. Arm and palm go into [flesh] (to fill), fingers and
/// thumb into [fingers] (to stroke, a fifth of [s] wide).
void _c1DarkReach(_C1 k, Offset foot, double s, double lean, double side, double phase, Path flesh, Path fingers) {
  final a0 = lean + .06 * k.wave(1, phase + .3);
  final d = Offset(sin(a0), -cos(a0)), n = Offset(-d.dy, d.dx);
  final wrist = foot + d * (s * (1.35 + .22 * k.wave(1, phase)));
  final knuckles = wrist + d * (s * .95);
  void shape(List<Offset> points) {
    flesh.moveTo(points.first.dx, points.first.dy);
    for (final p in points.skip(1)) {
      flesh.lineTo(p.dx, p.dy);
    }
    flesh.close();
  }

  // The forearm, with what is left of a sleeve hanging off it.
  shape([foot - n * (s * .44), wrist - n * (s * .3), wrist + n * (s * .3), foot + n * (s * .44)]);
  final cuff = Offset.lerp(foot, wrist, .45)!;
  shape([cuff - n * (s * .38), cuff - n * (s * .78) - d * (s * .5), cuff - n * (s * .42) - d * (s * .34), cuff - n * (s * .56) - d * (s * .9), cuff - n * (s * .4) - d * (s * .7)]);
  shape([cuff + n * (s * .36), cuff + n * (s * .7) - d * (s * .3), cuff + n * (s * .44) - d * (s * .3), cuff + n * (s * .62) - d * (s * .8), cuff + n * (s * .4) - d * (s * .6)]);
  // The palm.
  shape([wrist - n * (s * .3), wrist - n * (s * .5) + d * (s * .42), knuckles - n * (s * .5), knuckles + n * (s * .5), wrist + n * (s * .5) + d * (s * .48), wrist + n * (s * .3)]);
  // Four fingers of three bones each, hooking over, a ripple of curling running across them.
  for (final (j, (across, spread, long)) in const [(-.39, -.3, .92), (-.13, -.1, 1.12), (.13, .08, 1.04), (.39, .28, .8)].indexed) {
    final curl = .18 + .62 * k.pulse(2, phase + j * .09);
    var at = knuckles + n * (across * s) - d * (s * .06), angle = a0 + spread;
    fingers.moveTo(at.dx, at.dy);
    for (final (bone, bend) in const [(.44, .0), (.32, .7), (.26, 1.05)]) {
      angle += side * curl * bend;
      at += Offset(sin(angle), -cos(angle)) * (bone * long * s);
      fingers.lineTo(at.dx, at.dy);
    }
  }
  // The thumb, out to the other side.
  var at = wrist - n * (side * s * .4) + d * (s * .3), angle = a0 - side * (1.0 - .25 * k.pulse(2, phase));
  fingers.moveTo(at.dx, at.dy);
  for (final (bone, bend) in const [(.46, .0), (.36, .55)]) {
    angle += side * bend;
    at += Offset(sin(angle), -cos(angle)) * (bone * s);
    fingers.lineTo(at.dx, at.dy);
  }
}

/// A six-sided plate of [r] round [c], a point at its top.
Path _c1DarkHex(Offset c, double r) {
  final path = Path();
  for (var i = 0; i < 6; i++) {
    final p = c + Offset.fromDirection(-pi / 2 + i * pi / 3, r);
    i == 0 ? path.moveTo(p.dx, p.dy) : path.lineTo(p.dx, p.dy);
  }
  return path..close();
}

/// A scratch from [a] to [b]: a sliver pointed at both ends, [wide] in its middle.
void _c1DarkGouge(Path path, Offset a, Offset b, double wide) {
  final d = b - a, n = Offset(-d.dy, d.dx) / d.distance * (wide / 2);
  final m1 = Offset.lerp(a, b, .3)!, m2 = Offset.lerp(a, b, .6)!;
  path
    ..moveTo(a.dx, a.dy)
    ..lineTo(m1.dx + n.dx, m1.dy + n.dy)
    ..lineTo(m2.dx + n.dx * .8, m2.dy + n.dy * .8)
    ..lineTo(b.dx, b.dy)
    ..lineTo(m2.dx - n.dx * .8, m2.dy - n.dy * .8)
    ..lineTo(m1.dx - n.dx, m1.dy - n.dy)
    ..close();
}

/// Where the warning lamp hangs (the middle of its glass), in hundredths of the card's width.
const _c1DarkLampAt = Offset(81, 15.6);

/// How bright the lamp is just now: mostly on, with stutters. The same stutters every loop.
double _c1DarkLampOn(_C1 k) {
  final beat = (k.t * 36).floor() % 36;
  final chance = Random(beat * 13 + 5).nextDouble();
  return chance < .16 ? .22 : (chance < .3 ? .62 : 1);
}

void _c1DarkOutbreak(_C1 k) {
  final u = k.u, c = k.canvas;
  const toxic = Color(0xFF9DFF3A), slimy = Color(0xFF5EC81E), bile = Color(0xFF2E7A12), pus = Color(0xFFE5FF7A);
  const amber = Color(0xFFFFB020), alarm = Color(0xFFFF5A1E), black = Color(0xFF030603), metal = Color(0xFF10160D);
  _c1DarkStage(k, const Color(0xEB040803), 58);
  final ground = k.h;
  final lamp = _c1DarkLampAt * u, on = _c1DarkLampOn(k);

  // The lamp's light on the wall, and its beam turning through the murk.
  k.glow(lamp, 34 * u, alarm.withValues(alpha: .34 * on));
  final sweep = 2 * pi * k.loop(1);
  for (final a in [sweep, sweep + pi]) {
    final from = lamp + Offset.fromDirection(a - .2, 80 * u);
    c.drawPath(
      Path()
        ..moveTo(lamp.dx, lamp.dy)
        ..lineTo(from.dx, from.dy)
        ..arcTo(Rect.fromCircle(center: lamp, radius: 80 * u), a - .2, .4, false)
        ..close(),
      Paint()
        ..shader = RadialGradient(
          colors: [amber.withValues(alpha: .26 * on), alarm.withValues(alpha: .08 * on), alarm.withValues(alpha: 0)],
          stops: const [0, .45, 1],
        ).createShader(Rect.fromCircle(center: lamp, radius: 80 * u)),
    );
  }

  // Scratches scored down the wall: dark, with a lit lower lip.
  final gouges = Path(), lips = Path();
  for (final (x, y, long) in const [(37.0, 6.0, 22.0), (40.6, 5.0, 27.0), (44.4, 6.5, 24.0), (48.0, 9.0, 17.0)]) {
    final a = Offset(x * u, y * u), b = a + Offset(5.5 * u, long * u);
    _c1DarkGouge(lips, a.translate(.5 * u, .3 * u), b.translate(.5 * u, .3 * u), 1.5 * u);
    _c1DarkGouge(gouges, a, b, 1.5 * u);
  }
  k.fill(lips, const Color(0xFF4C7A26));
  k.fill(gouges, const Color(0xFF010201));

  // The warning plate, swinging from its one bolt: measures in hundredths of the card from the bolt.
  c.save();
  c.translate(57 * u, 8.4 * u);
  c.rotate(.2 + .05 * k.wave(1));
  c.scale(u * 1.22);
  const middle = Offset(0, 9.4);
  k.fill(_c1DarkHex(middle, 10.2), const Color(0xFF080B06));
  final face = _c1DarkHex(middle, 9.1);
  k.fill(face, const Color(0xFFD1A016));
  c.save();
  c.clipPath(face);
  k.disc(const Offset(5, 17), 10.5, const Color(0xFF9C720C));
  k.disc(const Offset(-7, 15), 2.6, const Color(0x66503408));
  k.disc(const Offset(6.6, 4), 1.5, const Color(0x66503408));
  c.restore();
  k.stroke(_c1DarkHex(middle, 7.6), const Color(0xFF080B06), .45);
  k.stroke(_c1DarkShape(middle, 9.1, const [-.866, -.5, 0, -1, .866, -.5], open: true), const Color(0xFFF6DA78), .4);
  // Its mark: a clawed hand, dripping.
  final mark = Path()..addRRect(RRect.fromLTRBR(-2.4, 9.4, 2.4, 13.2, const Radius.circular(1.1)));
  for (final (x, top) in const [(-1.8, 5.9), (-.6, 5.0), (.6, 5.3), (1.8, 6.4)]) {
    mark
      ..moveTo(x - .5, 10)
      ..lineTo(x - .5, top + 1)
      ..lineTo(x, top)
      ..lineTo(x + .5, top + 1)
      ..lineTo(x + .5, 10)
      ..close();
  }
  mark
    ..moveTo(-2.2, 10.6)
    ..lineTo(-4.5, 8.6)
    ..lineTo(-4.3, 7.7)
    ..lineTo(-1.6, 9.6)
    ..close()
    ..addRRect(RRect.fromLTRBR(-1.4, 12.6, -.6, 15.2, const Radius.circular(.4)))
    ..addRRect(RRect.fromLTRBR(.8, 12.6, 1.5, 14.3, const Radius.circular(.35)));
  k.fill(mark.shift(const Offset(-1.3, 0)), const Color(0xFF080B06));
  // Claws have been at it.
  final cuts = Path(), bare = Path();
  for (var j = 0; j < 3; j++) {
    final a = Offset(4.6 + 2 * j, 2.6 + 1.2 * j), b = Offset(2.6 + 2 * j, 17.4 - 1.5 * j);
    _c1DarkGouge(bare, a.translate(.3, 0), b.translate(.3, 0), .9);
    _c1DarkGouge(cuts, a, b, .9);
  }
  k.fill(bare, const Color(0xFFF6DA78));
  k.fill(cuts, const Color(0xFF1C1406));
  k.disc(Offset.zero, 1, const Color(0xFF080B06));
  k.disc(Offset.zero, .55, const Color(0xFF8C9A80));
  c.restore();

  // The barrier beam along the top, its stripes dulled with dirt.
  c.drawRect(Rect.fromLTRB(0, 0, k.w, 5.8 * u), k._fill..color = metal);
  final stripes = Path();
  for (var x = -6.0; x < 104; x += 9) {
    _c1DarkShape(Offset(x * u, 0), u, const [0, 4.8, 3, 1, 7.5, 1, 4.5, 4.8], into: stripes);
  }
  k.fill(stripes, const Color(0xFF9A7410));
  k.line(Offset(0, 5.8 * u), Offset(k.w, 5.8 * u), const Color(0xFF34442A), u * .35);
  // The lamp: stem, cap, glass, and a cage over it.
  c.drawRect(Rect.fromLTRB(lamp.dx - .9 * u, 5.8 * u, lamp.dx + .9 * u, 8.6 * u), k._fill..color = metal);
  k.fill(_c1DarkShape(lamp, u, const [-4.6, -7.2, 4.6, -7.2, 5.6, -4.8, -5.6, -4.8]), const Color(0xFF1B2416));
  k.line(lamp + Offset(-4.4 * u, -7.2 * u), lamp + Offset(4.4 * u, -7.2 * u), const Color(0xFF4A5E3C), u * .3);
  final glass = Path()
    ..moveTo(lamp.dx - 4.8 * u, lamp.dy - 4.8 * u)
    ..lineTo(lamp.dx + 4.8 * u, lamp.dy - 4.8 * u)
    ..lineTo(lamp.dx + 4.8 * u, lamp.dy + 1.2 * u)
    ..quadraticBezierTo(lamp.dx + 4.8 * u, lamp.dy + 6.2 * u, lamp.dx, lamp.dy + 6.2 * u)
    ..quadraticBezierTo(lamp.dx - 4.8 * u, lamp.dy + 6.2 * u, lamp.dx - 4.8 * u, lamp.dy + 1.2 * u)
    ..close();
  k.glow(lamp, 15 * u, alarm.withValues(alpha: .75 * on), add: true);
  k.fill(glass, Color.lerp(const Color(0xFF5A1408), alarm, on)!);
  c.drawOval(Rect.fromCenter(center: lamp.translate(0, .2 * u), width: 5.6 * u, height: 8 * u), k._fill..color = Color.lerp(const Color(0xFF8A2A0C), const Color(0xFFFFD890), on)!);
  c.drawOval(Rect.fromCenter(center: lamp.translate(-2.6 * u, -1.4 * u), width: 1.1 * u, height: 4 * u), k._fill..color = Colors.white.withValues(alpha: .25 + .4 * on));
  final cage = Path()
    ..moveTo(lamp.dx - 2.4 * u, lamp.dy - 4.8 * u)
    ..lineTo(lamp.dx - 2.4 * u, lamp.dy + 5.4 * u)
    ..moveTo(lamp.dx, lamp.dy - 4.8 * u)
    ..lineTo(lamp.dx, lamp.dy + 6.8 * u)
    ..moveTo(lamp.dx + 2.4 * u, lamp.dy - 4.8 * u)
    ..lineTo(lamp.dx + 2.4 * u, lamp.dy + 5.4 * u)
    ..moveTo(lamp.dx - 5.2 * u, lamp.dy - 1.4 * u)
    ..lineTo(lamp.dx + 5.2 * u, lamp.dy - 1.4 * u)
    ..moveTo(lamp.dx - 5 * u, lamp.dy + 2.2 * u)
    ..lineTo(lamp.dx + 5 * u, lamp.dy + 2.2 * u);
  k.stroke(cage, const Color(0xFF080B06), u * .6);
  k.stroke(glass, const Color(0xFF080B06), u * .6);

  // Slime hanging off the beam: a ragged skin along it, drips that stretch and shrink, one letting go.
  final slime = Path()..moveTo(0, 4.4 * u);
  for (var x = 0.0; x <= 100; x += 2) {
    slime.lineTo(x * u, (5.9 + .7 * sin(x * .55) + .4 * sin(x * 1.3 + 1)) * u);
  }
  slime
    ..lineTo(k.w, 4.4 * u)
    ..close();
  final gleam = Path();
  for (final (i, (x, long, wide)) in const [(9.0, 8.0, 2.0), (21.5, 4.0, 1.4), (35.5, 11.0, 2.4), (52.0, 3.4, 1.4), (67.5, 7.5, 2.0), (72.0, 4.0, 1.3), (93.5, 9.5, 2.2)].indexed) {
    final end = (5.8 + long * (.86 + .14 * k.wave(1, i * .21))) * u, half = wide * u / 2;
    slime
      ..addRRect(RRect.fromLTRBR(x * u - half, 5 * u, x * u + half, end, Radius.circular(half)))
      ..addOval(Rect.fromCenter(center: Offset(x * u, end - half * 1.1), width: half * 2.7, height: half * 3.2))
      ..moveTo(x * u - half * 2.6, 5.9 * u)
      ..quadraticBezierTo(x * u - half, 6.4 * u, x * u - half, 8.6 * u)
      ..lineTo(x * u + half, 8.6 * u)
      ..quadraticBezierTo(x * u + half, 6.4 * u, x * u + half * 2.6, 5.9 * u)
      ..close();
    gleam
      ..moveTo(x * u - half * .35, 7 * u)
      ..lineTo(x * u - half * .35, end - half * 2.6)
      ..addOval(Rect.fromCircle(center: Offset(x * u - half * .5, end - half * 1.5), radius: half * .34));
  }
  final fall = k.loop(1, .6);
  if (fall < .3) {
    final f = fall / .3;
    slime.addOval(Rect.fromCenter(center: Offset(67.5 * u, (13 + 34 * f * f) * u), width: 1.7 * u * (1 - f * .4), height: 2.8 * u));
  }
  k.fill(slime.shift(Offset(.5 * u, .5 * u)), bile);
  k.fill(slime, slimy);
  k.stroke(gleam, pus, u * .34);

  // The crowd far back in the fog, swaying.
  k.shade(const [Color(0x005EC81E), Color(0x475EC81E), Color(0x8C9DFF3A)], area: Rect.fromLTRB(0, ground - 46 * u, k.w, ground), stops: const [0, .66, 1]);
  final crowd = Path();
  for (final (i, (x, tall, tilt)) in const [(18.0, 19.0, .12), (33.0, 23.0, -.08), (41.0, 17.0, .2), (57.0, 21.0, -.16), (71.0, 24.0, .1), (86.0, 18.0, -.2)].indexed) {
    final sway = .8 * u * k.wave(1, i * .19), bob = .5 * u * k.wave(2, i * .31);
    final neck = Offset(x * u + sway, ground - tall * .72 * u + bob);
    final head = neck + Offset(tilt * tall * .3 * u, -tall * .2 * u);
    crowd
      ..addOval(Rect.fromCenter(center: head, width: tall * .2 * u, height: tall * .25 * u))
      ..moveTo(neck.dx - tall * .05 * u, neck.dy - tall * .06 * u)
      ..lineTo(neck.dx + tall * .05 * u, neck.dy - tall * .06 * u)
      ..lineTo(neck.dx + tall * (.23 + tilt * .2) * u, neck.dy + tall * .07 * u)
      ..lineTo(neck.dx + tall * .2 * u, ground)
      ..lineTo(neck.dx - tall * .2 * u, ground)
      ..lineTo(neck.dx - tall * (.23 - tilt * .2) * u, neck.dy + tall * .07 * u)
      ..close();
  }
  k.fill(crowd, const Color(0xFF12280D));
  // Fog rolling through, in bands that pass each other.
  void fog(double y, double wide, int count, int seed, Color color, int way) {
    final bank = Path();
    for (var i = 0; i < count; i++) {
      final f = (i / count + (way > 0 ? k.loop(1) : 1 - k.loop(1))) % 1;
      bank.addPath(_C1.cloudPath(Offset(-wide * u / 2 + (k.w + wide * u) * f, y), wide * u, seed + i, lumps: 6), Offset.zero);
    }
    k.fill(bank, color);
  }

  fog(ground - 9 * u, 62, 3, 60, const Color(0x383A8A1A), 1);
  // The arms: far ones paler in the fog, then the near ones, black with slime-light along one side.
  void arms(List<(double, double, double, double, double)> all, Color light, Color dark) {
    for (final (x, s, lean, side, phase) in all) {
      final flesh = Path(), fingers = Path();
      _c1DarkReach(k, Offset(x * u, ground + 2 * u), s * u, lean, side, phase, flesh, fingers);
      c.save();
      c.translate(-s * u * .07, -s * u * .06);
      k.fill(flesh, light);
      k.stroke(fingers, light, s * u * .2);
      c.restore();
      k.fill(flesh, dark);
      k.stroke(fingers, dark, s * u * .2);
    }
  }

  arms(const [(27.0, 5.6, -.2, 1.0, .3), (46.5, 4.8, .12, -1.0, .62), (64.0, 6.2, .24, -1.0, .15)], const Color(0xFF3F7A1E), const Color(0xFF0C1A09));
  fog(ground - 3 * u, 54, 3, 71, const Color(0x475EC81E), -1);
  arms(const [(10.0, 9.0, .14, 1.0, .0), (79.5, 7.2, -.1, 1.0, .5), (93.0, 9.6, -.2, -1.0, .78)], const Color(0xFF86D932), black);
  fog(ground + 1.5 * u, 46, 4, 82, toxic.withValues(alpha: .2), 1);
}

void _c1DarkOutbreakFront(_C1 k) {
  final u = k.u;
  const toxic = Color(0xFF9DFF3A), pus = Color(0xFFE5FF7A), slimy = Color(0xFF5EC81E);
  // Spores adrift: a fuzzy head with bristles, turning as it floats.
  k.each(9, 53, (i, dice, life) {
    final spread = dice.nextDouble();
    final x = (i % 3 == 0 ? 15 + 70 * spread : (i.isEven ? 2 + 15 * spread : 98 - 15 * spread)) * u + 5 * u * sin(2 * pi * (life + spread));
    final at = Offset(x, k.h * (.96 - life * (.5 + .45 * dice.nextDouble())) + 3 * u * sin(2 * pi * (life * 2 + i * .3)));
    final fade = sin(pi * life), r = (.85 + .75 * dice.nextDouble()) * u;
    final bristles = Path(), knobs = Path();
    for (var j = 0; j < 6; j++) {
      final a = 2 * pi * (j / 6 + life * (i.isEven ? 1 : -1));
      final from = at + Offset.fromDirection(a, r * .8), to = at + Offset.fromDirection(a, r * (1.55 + .25 * (j % 2)));
      bristles
        ..moveTo(from.dx, from.dy)
        ..lineTo(to.dx, to.dy);
      knobs.addOval(Rect.fromCircle(center: to, radius: r * .24));
    }
    k.glow(at, r * 4, toxic.withValues(alpha: .32 * fade));
    k.stroke(bristles, slimy.withValues(alpha: .9 * fade), r * .22);
    k.fill(knobs, pus.withValues(alpha: .9 * fade));
    k.disc(at, r, slimy.withValues(alpha: .95 * fade));
    k.disc(at + Offset(-r * .3, -r * .3), r * .38, pus.withValues(alpha: .9 * fade));
  });
  // A drip lets go of the beam and falls the height of the card.
  for (final (x, phase) in const [(35.5, .1), (93.5, .55)]) {
    final life = k.loop(1, phase);
    if (life > .26) continue;
    final f = life / .26;
    final at = Offset(x * u, (16 + f * f * 150) * u);
    final drop = Path()
      ..moveTo(at.dx, at.dy - 4.6 * u)
      ..quadraticBezierTo(at.dx + 1.5 * u, at.dy - .4 * u, at.dx + 1.25 * u, at.dy + .4 * u)
      ..arcToPoint(Offset(at.dx - 1.25 * u, at.dy + .4 * u), radius: Radius.circular(1.25 * u))
      ..quadraticBezierTo(at.dx - 1.5 * u, at.dy - .4 * u, at.dx, at.dy - 4.6 * u)
      ..close();
    k.glow(at, 5 * u, toxic.withValues(alpha: .4));
    k.fill(drop, slimy);
    k.disc(at + Offset(-.4 * u, .1 * u), .4 * u, pus);
  }
}
