part of 'card_styles.dart';

// Batch claude-1 (private, see card_upcoming_claude1.dart): anime effects.

const _c1AnimeStyles = <CardStyle>[
  CardStyle('claude1-cursed-aura', 'Cursed aura', colors: [Color(0xFF26103C), Color(0xFF130820), Color(0xFF05030A)], decor: CardDecor.cursedaura),
  CardStyle('claude1-crimson-slash', 'Crimson slash', colors: [Color(0xFF2A0C12), Color(0xFF14070C), Color(0xFF060305)], decor: CardDecor.crimsonslash),
  CardStyle('claude1-thunder-break', 'Thunder break', colors: [Color(0xFF1A2148), Color(0xFF0C1028), Color(0xFF04050F)], decor: CardDecor.thunderbreak),
  CardStyle('claude1-impact-frame', 'Impact frame', colors: [Color(0xFF1E1E24), Color(0xFF101014), Color(0xFF050507)], decor: CardDecor.impactframe),
  CardStyle('claude1-fire-wave', 'Fire wave', colors: [Color(0xFF3A1408), Color(0xFF1E0A08), Color(0xFF0A0405)], decor: CardDecor.firewave),
  CardStyle('claude1-void-shatter', 'Void shatter', colors: [Color(0xFF1B1140), Color(0xFF0D0A26), Color(0xFF04030D)], decor: CardDecor.voidshatter),
  CardStyle('claude1-spirit-burst', 'Spirit burst', colors: [Color(0xFF3A2A0C), Color(0xFF1C1408), Color(0xFF090604)], decor: CardDecor.spiritburst),
  CardStyle('claude1-wind-cutter', 'Wind cutter', colors: [Color(0xFF0E3A38), Color(0xFF072224), Color(0xFF030D10)], decor: CardDecor.windcutter),
  CardStyle('claude1-comet', 'Comet', colors: [Color(0xFF1A1658), Color(0xFF0C0B30), Color(0xFF030310)], decor: CardDecor.comet),
];

const _c1AnimeEffects = <CardDecor, _C1Effect>{
  CardDecor.cursedaura: _C1Effect(_c1AnimeCursedaura, _c1AnimeCursedauraFront),
  CardDecor.crimsonslash: _C1Effect(_c1AnimeCrimsonslash, _c1AnimeCrimsonslashFront),
  CardDecor.thunderbreak: _C1Effect(_c1AnimeThunderbreak, _c1AnimeThunderbreakFront),
  CardDecor.impactframe: _C1Effect(_c1AnimeImpactframe, _c1AnimeImpactframeFront),
  CardDecor.firewave: _C1Effect(_c1AnimeFirewave, _c1AnimeFirewaveFront),
  CardDecor.voidshatter: _C1Effect(_c1AnimeVoidshatter, _c1AnimeVoidshatterFront),
  CardDecor.spiritburst: _C1Effect(_c1AnimeSpiritburst, _c1AnimeSpiritburstFront),
  CardDecor.windcutter: _C1Effect(_c1AnimeWindcutter, _c1AnimeWindcutterFront),
  CardDecor.comet: _C1Effect(_c1AnimeComet, _c1AnimeCometFront),
};

// ---- Cursed aura ----
// A black sun over the banner, wreathed in cursed flame: hooked tongues of black fire edged in violet and magenta
// curl round it, all the same way, and flare on each beat; nine small flames circle it slowly on a thin ring, and
// thick strokes of dry ink are slashed across the air behind it. Black flame licks up from the card's bottom corners
// and soot rises behind the words. In front: flecks of ink and violet embers drifting up the right edge.

/// The wreath round the black sun at [c]: [count] hooked tongues of flame off a circle of [r] and as many small
/// ones between them, each curling the same way round and up to [reach] long ([flare] more on a beat), and the sun's own disc. [band] 1 for the outline, less
/// for the bands inside it.
Path _c1AnimeCurseWreath(_C1 k, Offset c, double r, double reach, int count, double band, double flare) {
  final random = Random(3);
  final path = Path();
  Offset at(double radius, double angle) => c + Offset.fromDirection(angle, radius);
  for (var i = 0; i < count * 2; i++) {
    // A big tongue, then a small one between it and the next.
    final big = i.isEven;
    final phase = random.nextDouble(), size = random.nextDouble();
    final a = 2 * pi * (i + .3 * (phase - .5)) / (count * 2);
    final flick = .72 + .28 * sin(2 * pi * (k.t * (i % 3 == 0 ? 3 : 4) + phase));
    final long = reach * (big ? .7 + .3 * size : .34 + .2 * size) * flick * (1 + flare) * (.25 + .75 * band);
    final half = pi / count * (big ? .62 : .4) * (.5 + .5 * band);
    final lean = (big ? .62 : .4) * (1 + .3 * sin(2 * pi * (k.t * 2 + phase * 3))) * (.7 + .3 * band);
    final from = at(r * .9, a - half), to = at(r * .9, a + half), tip = at(r + long, a + lean);
    // Its back bellies out, then sweeps round to the tip; its front is hollow.
    final out1 = at(r + long * .34, a - half * 1.35), out2 = at(r + long * .96, a - half * .1 + lean * .3);
    final in1 = at(r + long * .58, a + lean * .94), in2 = at(r + long * .2, a + half + lean * .34);
    path
      ..moveTo(from.dx, from.dy)
      ..cubicTo(out1.dx, out1.dy, out2.dx, out2.dy, tip.dx, tip.dy)
      ..cubicTo(in1.dx, in1.dy, in2.dx, in2.dy, to.dx, to.dy)
      ..close();
  }
  return path..addOval(Rect.fromCircle(center: c, radius: r + 1.3 * k.u * band));
}

/// Adds a stroke of dry ink from [a] to [b], [wide] across, to [into]: bristles side by side, one body in the
/// middle and parting at both ends, which creep a little ([t]: where the loop is).
void _c1AnimeInkStroke(Path into, Offset a, Offset b, double wide, int seed, double t) {
  final random = Random(seed);
  final d = b - a, n = Offset(-d.dy, d.dx) / d.distance;
  const hairs = 9;
  for (var i = 0; i < hairs; i++) {
    final across = n * ((i / (hairs - 1) - .5) * wide);
    final from = .2 * random.nextDouble() + .012 * sin(2 * pi * (t * 2 + i * .31)), to = 1 - .26 * random.nextDouble() + .016 * sin(2 * pi * (t * 3 + i * .17));
    final half = n * (wide / hairs * (.7 + .3 * random.nextDouble()));
    final p = a + d * from + across, q = a + d * to + across;
    final full = Offset.lerp(p, q, .12)!, thin = Offset.lerp(p, q, .7)!;
    into.addPolygon([p, full + half, thin + half, q, thin - half, full - half], true);
  }
}

/// Adds the black flame of a bottom corner of the card ([right]: the right one) to [into]: tongues standing up off
/// the bottom edge, tallest in the corner. [band] 1 for the outline, less for the bands inside.
void _c1AnimeCurseFlames(_C1 k, Path into, bool right, double band) {
  final u = k.u;
  final random = Random(right ? 41 : 17);
  const count = 4;
  final side = right ? -1.0 : 1.0, base = k.h + u;
  for (var i = 0; i < count; i++) {
    final phase = random.nextDouble(), size = random.nextDouble();
    final corner = 1 - i / count;
    final x = (right ? k.w : 0) + side * (i * 6.6 - .5 + 1.5 * phase) * u;
    final full = (6 + 25 * pow(corner, 1.5)) * u * (.8 + .2 * size) * (.82 + .18 * sin(2 * pi * (k.t * (i.isEven ? 2 : 3) + phase)));
    final tall = full * (.4 + .6 * band), half = max(4.2 * u, full * .3) * (.3 + .7 * band);
    final lean = side * (1.5 * corner * u + (1.4 + 3 * corner) * u * sin(2 * pi * (k.t * 2 + phase + i * .13)));
    final tip = Offset(x + lean, base - tall);
    // A fat belly low down, drawn up into a point that sways.
    into
      ..moveTo(x - half, base)
      ..cubicTo(x - half * 1.5, base - tall * .42, x - half * .1 + lean * .3, base - tall * .62, tip.dx, tip.dy)
      ..cubicTo(tip.dx + half * .3, base - tall * .7, x + half * 1.5, base - tall * .46, x + half, base)
      ..close();
  }
}

void _c1AnimeCursedaura(_C1 k) {
  final u = k.u;
  const magenta = Color(0xFFFF38B4), violet = Color(0xFF8A2BE0), deep = Color(0xFF34106A), black = Color(0xFF08030F);
  final sun = Offset(74 * u, 18 * u), r = 6.2 * u;
  // Twice a loop the sun beats: the wreath draws in, then flares, and a ring goes out.
  final beat = k.loop(2), flare = .42 * pow(1 - beat, 3) - .16 * _c1AnimeRamp(.86, 1, beat);

  // The dark it throws: a violet light low in the corners (nothing is laid over the person's banner).
  k.shade(const [Color(0x00200838), Color(0x73200838)], area: Rect.fromLTRB(0, k.h - 46 * u, k.w, k.h));
  k.glow(Offset(0, k.h), 38 * u, const Color(0x669A2BE8));
  k.glow(Offset(k.w, k.h), 38 * u, const Color(0x669A2BE8));

  // Soot rising behind the words.
  final soot = Path();
  k.each(16, 12, (i, dice, life) {
    final x = k.w * dice.nextDouble() + 2.4 * u * sin(2 * pi * (life * 2 + dice.nextDouble()));
    final at = Offset(x, k.h * (1.04 - (.5 + .5 * dice.nextDouble()) * life));
    final size = (.35 + .6 * dice.nextDouble()) * u * sin(pi * life);
    soot.addPolygon([at.translate(0, -size * 1.6), at.translate(size, 0), at.translate(0, size * 1.6), at.translate(-size, 0)], true);
  });
  k.fill(soot, const Color(0xB3B45CFF));

  // Black flame in the bottom corners: a violet rim, a dark body, a black heart (four fat tongues a corner).
  for (final (band, color) in const [(1.0, Color(0xFFB03CFF)), (.84, Color(0xFF5A1AA8)), (.64, Color(0xFF24093F)), (.42, black)]) {
    final flames = Path();
    _c1AnimeCurseFlames(k, flames, false, band);
    _c1AnimeCurseFlames(k, flames, true, band);
    k.fill(flames, color);
  }

  // Strokes of dry ink slashed across the air behind the sun (violet round the black, so they read on a dark
  // banner as on a light one).
  final edge = Path(), ink = Path();
  for (final (x0, y0, x1, y1, wide, seed) in const [(45.0, 30.0, 102.0, 5.0, 5.6, 2), (60.0, 1.0, 93.0, 32.0, 3.4, 9), (50.0, 10.0, 68.0, 5.5, 1.9, 5)]) {
    _c1AnimeInkStroke(edge, Offset(x0 * u, y0 * u), Offset(x1 * u, y1 * u), wide * u * 1.3 + u, seed, k.t);
    _c1AnimeInkStroke(ink, Offset(x0 * u, y0 * u), Offset(x1 * u, y1 * u), wide * u, seed, k.t);
  }
  k.fill(edge, const Color(0xFF5A1E9E));
  k.fill(ink, black);

  // The black sun and its wreath of flame.
  k.glow(sun, (24 + 8 * flare) * u, const Color(0x80A02BFF));
  k.shockwave(sun, r, 27 * u, beat * 1.5, magenta, thick: 1.1 * u);
  for (final (band, color) in const [(1.0, magenta), (.78, violet), (.56, deep), (.34, black)]) {
    k.fill(_c1AnimeCurseWreath(k, sun, r, 8 * u, 8, band, flare), color);
  }
  // Its rim, lit from below.
  k.fill(_c1AnimeCrescent(sun, r * .98, 1.75, 1.9, r * .2), const Color(0xFFFF8FD8));
  k.fill(_c1AnimeCrescent(sun, r * .98, 2.3, .9, r * .1), const Color(0xFFFFE6F8));

  // Nine small flames circling it on a thin ring, a ninth of the way round each loop.
  const orbit = 15.6;
  k.ring(sun, orbit * u, const Color(0x99B050FF), u * .3);
  final wisps = Path(), hearts = Path();
  // Each is a flame drawn out along the ring behind it: a round head, a tail to a point.
  void wisp(Path into, double a, double head, double sweep, double swing) {
    const steps = 7;
    final outer = <Offset>[], inner = <Offset>[];
    for (var j = 0; j <= steps; j++) {
      final along = j / steps, wide = head * pow(along, .75);
      final at = a - sweep * (1 - along), far = orbit * u + swing * (1 - along) * (1 - along);
      outer.add(sun + Offset.fromDirection(at, far + wide));
      inner.add(sun + Offset.fromDirection(at, far - wide));
    }
    into
      ..addPolygon([...outer, ...inner.reversed], true)
      ..addOval(Rect.fromCircle(center: sun + Offset.fromDirection(a, orbit * u), radius: head));
  }

  for (var i = 0; i < 9; i++) {
    final a = 2 * pi * (i + k.t) / 9 - pi / 2, flick = sin(2 * pi * k.t * 5 + a * 2);
    final head = (1.45 + .2 * flick) * u, swing = 1.1 * u * sin(2 * pi * k.t * 4 + a * 3);
    wisp(wisps, a, head, .5 + .07 * flick, swing);
    wisp(hearts, a + .01, head * .42, .2, swing * .2);
  }
  k.fill(wisps, magenta);
  k.fill(hearts, const Color(0xFFFFD6F4));
}

void _c1AnimeCursedauraFront(_C1 k) {
  final u = k.u;
  // Flecks of ink drifting up the right edge, turning as they go.
  final rim = Path(), ink = Path();
  k.each(5, 33, (i, dice, life) {
    final x = k.w - (2 + 9 * dice.nextDouble()) * u + 1.6 * u * sin(2 * pi * (life * 2 + dice.nextDouble()));
    final at = Offset(x, k.h * (1.06 - 1.18 * life));
    final size = (1.2 + 1.4 * dice.nextDouble()) * u, spin = 2 * pi * (life * (i.isEven ? 1 : -1.3) + dice.nextDouble());
    List<Offset> blot(double s) => [for (var j = 0; j < 5; j++) at + Offset.fromDirection(spin + j * 2 * pi / 5, s * const [1.0, .55, .9, .45, .75][j])];
    rim.addPolygon(blot(size * 1.2), true);
    ink.addPolygon(blot(size * .86), true);
  });
  k.fill(rim, const Color(0xFF8A2BE0));
  k.fill(ink, const Color(0xFF1C0A36));
  // Violet embers among them, quicker.
  final embers = Path(), hot = Path();
  k.each(9, 57, (i, dice, life) {
    final x = k.w - dice.nextDouble() * dice.nextDouble() * 16 * u + 1.2 * u * sin(2 * pi * (life * 3 + i));
    final at = Offset(x, k.h * (1.04 - 1.12 * life));
    final size = (.45 + .5 * dice.nextDouble()) * u * sin(pi * life);
    embers.addPolygon([at.translate(0, -size * 2), at.translate(size, 0), at.translate(0, size * 2), at.translate(-size, 0)], true);
    hot.addPolygon([at.translate(0, -size), at.translate(size * .5, 0), at.translate(0, size), at.translate(-size * .5, 0)], true);
  }, speed: 2);
  k.fill(embers, const Color(0xE6C24BFF));
  k.fill(hot, const Color(0xFFFFD6F4));
}

// ---- Shapes the effects below share ----

/// 0 to 1, fast at first and settling (the follow-through of a move).
double _c1AnimeOut(double x) => 1 - pow(1 - x.clamp(0.0, 1.0), 3).toDouble();

/// 0 to 1 as [x] goes from [a] to [b].
double _c1AnimeRamp(double a, double b, double x) => ((x - a) / (b - a)).clamp(0.0, 1.0);

// The same eight blade profiles recur at different angles and sizes. Cache only the dimensionless samples.
final _c1BladeProfiles = <(double, int), List<(double, double, double)>>{};

List<(double, double, double)> _c1BladeProfile(double lead, int teeth) =>
    _c1BladeProfiles[(lead, teeth)] ??= List.generate(31, (i) {
      final f = i / 30;
      final g = f < lead ? f / lead : (1 - f) / (1 - lead);
      final body = pow(sin(g * pi / 2), 1.25).toDouble();
      final tooth = (f * teeth) % 1;
      final cut = teeth == 0 ? 1.0 : 1 - .46 * (tooth < .16 ? tooth / .16 : 1 - (tooth - .16) / .84);
      return (f, body, cut);
    });

/// A slash as anime draws it: a crescent whose keen edge is the arc of [r] round [c] from [a0] over [sweep]
/// (radians), up to [thick] deep towards [c], a point at both ends and deepest at [lead] of the way. [teeth] rags its
/// trailing edge into streaks; [grow] bulges the keen edge outwards.
Path _c1AnimeCrescent(Offset c, double r, double a0, double sweep, double thick, {double lead = .62, int teeth = 0, double grow = 0}) {
  final profile = _c1BladeProfile(lead, teeth);
  final path = Path();
  final inner = <Offset>[];
  for (var i = 0; i < profile.length; i++) {
    final (f, body, cut) = profile[i];
    final a = a0 + sweep * f, dx = cos(a), dy = sin(a);
    final outside = r + grow * body, inside = r - thick * body * cut;
    final x = c.dx + dx * outside, y = c.dy + dy * outside;
    i == 0 ? path.moveTo(x, y) : path.lineTo(x, y);
    inner.add(Offset(c.dx + dx * inside, c.dy + dy * inside));
  }
  for (var i = inner.length - 1; i >= 0; i--) {
    path.lineTo(inner[i].dx, inner[i].dy);
  }
  return path..close();
}

/// Adds a chunk of rock [s] big at [c], turned by [turn], to [into]: its lit face, its side and its dark face (three
/// paths, so a whole field of rubble is three fills).
void _c1AnimeRock(List<Path> into, Offset c, double s, double turn, [int kind = 0]) {
  const shapes = [
    [Offset(-1, .1), Offset(-.5, -.8), Offset(.3, -.95), Offset(1, -.2), Offset(.7, .7), Offset(-.4, .85), Offset(-.05, -.1)],
    [Offset(-.9, -.3), Offset(-.1, -1), Offset(.8, -.55), Offset(1, .35), Offset(.2, .9), Offset(-.75, .6), Offset(.1, -.15)],
    [Offset(-1, .4), Offset(-.7, -.5), Offset(.1, -.75), Offset(.95, -.45), Offset(.6, .5), Offset(-.2, .7), Offset(-.1, -.05)],
  ];
  final shape = shapes[kind % shapes.length];
  final cs = cos(turn) * s, sn = sin(turn) * s;
  Offset p(int i) => Offset(c.dx + shape[i].dx * cs - shape[i].dy * sn, c.dy + shape[i].dx * sn + shape[i].dy * cs);
  void face(Path path, List<int> corners) {
    final first = p(corners.first);
    path.moveTo(first.dx, first.dy);
    for (final i in corners.skip(1)) {
      final q = p(i);
      path.lineTo(q.dx, q.dy);
    }
    path.close();
  }

  face(into[0], const [0, 1, 2, 6]);
  face(into[1], const [2, 3, 4, 6]);
  face(into[2], const [4, 5, 0, 6]);
}

/// A drop flung through the air: a round head at [c] drawn out into a point behind it, against the way it flies.
void _c1AnimeDrop(Path into, Offset c, double angle, double r, double tail) {
  final d = Offset.fromDirection(angle), n = Offset(-d.dy, d.dx);
  final end = c - d * (r * tail);
  final a = c + n * r, b = c - n * r, head = c + d * r;
  into
    ..moveTo(end.dx, end.dy)
    ..quadraticBezierTo(a.dx - d.dx * r * .6, a.dy - d.dy * r * .6, a.dx, a.dy)
    ..quadraticBezierTo(head.dx + n.dx * r, head.dy + n.dy * r, head.dx, head.dy)
    ..quadraticBezierTo(head.dx - n.dx * r, head.dy - n.dy * r, b.dx, b.dy)
    ..quadraticBezierTo(b.dx - d.dx * r * .6, b.dy - d.dy * r * .6, end.dx, end.dy)
    ..close();
}

/// A streak from [a] to [b]: a hair at [a], [width] at [b] (one fill for many when added to the same path).
void _c1AnimeStreak(Path into, Offset a, Offset b, double width) {
  final d = b - a, length = d.distance;
  if (length <= 0) return;
  final n = Offset(-d.dy, d.dx) / length * (width / 2);
  into
    ..moveTo(a.dx, a.dy)
    ..lineTo(b.dx + n.dx, b.dy + n.dy)
    ..lineTo(b.dx - n.dx, b.dy - n.dy)
    ..close();
}

// ---- Crimson slash ----
// Great sword slashes cut across the banner and the top of the card one after another, each from another angle: a
// thin line where the cut will go, then the crescent (a white-hot edge, a crimson body, a dark red rim, afterimages
// trailing it), drops and sparks flung off it, and the cut left glowing in the air until it fades. In front: a glint
// crossing a corner and sparks falling.

/// The slashes: centre (x, y in u from the card's top left), radius, where it starts, how far it sweeps, how deep.
const _c1AnimeSlashes = <(double, double, double, double, double, double)>[
  (97, 88, 82, -1.36, -1.22, 11),
  (54, -62, 84, .82, 1.5, 9),
  (8, 84, 80, -1.78, 1.5, 11),
  (152, 54, 71, 3.92, -1.42, 9),
];

void _c1AnimeCrimsonslash(_C1 k) {
  final u = k.u;
  const white = Color(0xFFFFF6EE), hot = Color(0xFFFF7A6A), crimson = Color(0xFFE2142C), dark = Color(0xFF7A0618);
  // The air: a red haze over the banner, where the blade works, and mist along the ground.
  k.shade(const [Color(0xB0180509), Color(0x40180509), Color(0x00180509)], area: Rect.fromLTRB(0, 0, k.w, 60 * u));
  k.glow(Offset(78 * u, 12 * u), 44 * u, const Color(0x4DC0142C));
  for (var i = 0; i < 3; i++) {
    final x = k.w * ((i * .37 + k.loop(1, i * .31)) % 1.4 - .2);
    k.glow(Offset(x, k.h - 3 * u), (26 + 5 * i) * u, const Color(0x30D01830));
  }

  final pen = k._pen;
  for (var i = 0; i < _c1AnimeSlashes.length; i++) {
    final (cx, cy, radius, a0, sweep, deep) = _c1AnimeSlashes[i];
    final c = Offset(cx * u, cy * u), r = radius * u, thick = deep * u;
    final life = k.loop(1, 1.045 - i / _c1AnimeSlashes.length);
    const ready = .03, swing = .022, gone = .22, healed = .42;
    final box = Rect.fromCircle(center: c, radius: r);
    if (life < ready) {
      // The line the blade will follow, running ahead of it, and the glint of the edge.
      final p = life / ready, e = _c1AnimeOut(p);
      k.canvas.drawArc(box, a0, sweep * e, false, pen..color = white.withValues(alpha: .25 + .65 * p)..strokeWidth = u * .28);
      final tip = a0 + sweep * e;
      k.sparkle(c + Offset(cos(tip), sin(tip)) * r, 3.2 * u * sin(pi * p), white, turn: pi / 4, halo: hot);
      continue;
    }
    if (life > healed) continue;
    final open = _c1AnimeOut(_c1AnimeRamp(ready, ready + swing, life)), fade = _c1AnimeRamp(ready + swing, gone, life);
    final heal = _c1AnimeRamp(ready + swing, healed, life);
    // The flash of the hit.
    if (life < ready + .012) k.shade([crimson.withValues(alpha: .3), crimson.withValues(alpha: 0)], area: Rect.fromLTRB(0, 0, k.w, 70 * u));
    // The cut it leaves in the air.
    k.canvas.drawArc(box, a0, sweep * open, false, pen..color = crimson.withValues(alpha: .3 * (1 - heal))..strokeWidth = u * 2.4 * (1 - .5 * heal));
    k.canvas.drawArc(box, a0, sweep * open, false, pen..color = Color.lerp(white, crimson, heal)!.withValues(alpha: pow(1 - heal, 1.5).toDouble())..strokeWidth = u * (.6 - .3 * heal));
    if (fade < 1) {
      // The crescent: it opens along the cut, then thins from its tail and slides on as it dies.
      final from = a0 + sweep * .5 * fade * fade, over = sweep * open * (1 + .07 * _c1AnimeOut(fade)) - sweep * .5 * fade * fade;
      final depth = thick * (.35 + .65 * open) * pow(1 - fade, 1.3), push = 3 * u * _c1AnimeOut(fade);
      // Afterimages trailing behind it.
      for (final (lag, alpha) in const [(2.0, .2), (1.0, .38)]) {
        k.fill(_c1AnimeCrescent(c, r - lag * 2.6 * u * (.4 + fade), from - sweep * .05 * lag, over, depth * (1 + .18 * lag), teeth: 5), dark.withValues(alpha: alpha * (1 - fade * .6)));
      }
      k.fill(_c1AnimeCrescent(c, r + push + u * .7, from - sweep * .012, over * 1.02, depth + u * 1.6, teeth: 7, grow: u * .5), dark);
      k.fill(_c1AnimeCrescent(c, r + push, from, over, depth, teeth: 7), crimson);
      k.fill(_c1AnimeCrescent(c, r + push, from + over * .12, over * .88, depth * .56, teeth: 4, lead: .68), hot);
      k.fill(_c1AnimeCrescent(c, r + push, from + over * .3, over * .7, depth * .3 * (1 - fade), lead: .74), white);
    }
    // What the cut throws off: drops flung outwards and on along the blade's way, and sparks.
    final fly = _c1AnimeRamp(ready + swing * .4, .3, life);
    if (fly > 0 && fly < 1) {
      final drops = Path(), sparks = Path();
      final dice = Random(40 + i);
      final way = sweep.sign, reach = _c1AnimeOut(fly);
      for (var j = 0; j < 12; j++) {
        final f = .25 + .75 * dice.nextDouble(), a = a0 + sweep * f;
        final out = Offset(cos(a), sin(a)), along = Offset(-sin(a), cos(a)) * way;
        final speed = (6 + 16 * dice.nextDouble()) * u, lift = (dice.nextDouble() - .25) * 12 * u;
        final at = c + out * (r + lift * reach) + along * (speed * reach) + Offset(0, 9 * u * fly * fly);
        final v = along * speed * (1 - fly) + out * lift * (1 - fly) + Offset(0, 14 * u * fly);
        final size = (.7 + 1.5 * dice.nextDouble()) * u * (1 - fly * fly);
        if (j < 8) {
          _c1AnimeDrop(drops, at, v.direction, size, 2 + 5 * (1 - fly));
        } else {
          _c1AnimeStreak(sparks, at - v / max(v.distance, 1e-6) * (5 * u * (1 - fly) + u), at, size * .7);
        }
      }
      k.fill(drops, crimson.withValues(alpha: fly < .7 ? 1 : (1 - fly) / .3));
      k.fill(sparks, white.withValues(alpha: 1 - fly));
    }
  }

  // The field under it: grass against the red, bowing to each cut.
  var gust = 0.0;
  for (var i = 0; i < _c1AnimeSlashes.length; i++) {
    final since = k.loop(1, 1.045 - i / _c1AnimeSlashes.length) - .04;
    if (since > 0) gust += (i.isEven ? -1 : 1) * exp(-since * 16) * cos(since * 60);
  }
  final grass = [Path(), Path()];
  final field = Random(21);
  for (var i = 0; i < 64; i++) {
    final nearer = i.isOdd;
    final x = (i + field.nextDouble()) / 64 * k.w, edge = (x / k.w - .5).abs() * 2;
    final tall = (nearer ? 3.5 : 6) * u + (4 + 9 * edge * edge) * u * field.nextDouble(), wide = (nearer ? .75 : .55) * u + tall * .035;
    final bend = tall * (.22 * (field.nextDouble() - .5) + .1 * sin(2 * pi * (k.t * 2 + field.nextDouble())) + .5 * gust * (.6 + .4 * field.nextDouble()));
    grass[nearer ? 1 : 0]
      ..moveTo(x - wide, k.h + u)
      ..quadraticBezierTo(x - wide * .5 + bend * .25, k.h - tall * .6, x + bend, k.h - tall)
      ..quadraticBezierTo(x + wide * .6 + bend * .4, k.h - tall * .55, x + wide, k.h + u)
      ..close();
  }
  k.shade(const [Color(0x00C0142C), Color(0x59C0142C)], area: Rect.fromLTRB(0, k.h - 22 * u, k.w, k.h));
  k.fill(grass[0], const Color(0xFF5A0A16));
  k.fill(grass[1], const Color(0xFF0E0306));

  // Embers the cuts leave drifting up.
  final embers = Path();
  k.each(12, 9, (i, dice, life) {
    final x = k.w * dice.nextDouble() + 3 * u * sin(2 * pi * (life * 2 + i));
    final at = Offset(x, k.h * (1.04 - 1.1 * life * (.5 + .5 * dice.nextDouble())));
    final size = (.3 + .5 * dice.nextDouble()) * u * sin(pi * life);
    embers.addPolygon([at.translate(0, -size * 1.6), at.translate(size, 0), at.translate(0, size * 1.6), at.translate(-size, 0)], true);
  });
  k.fill(embers, const Color(0xCCFF5A4A));
}

void _c1AnimeCrimsonslashFront(_C1 k) {
  final u = k.u;
  const white = Color(0xFFFFF6EE), hot = Color(0xFFFF7A6A);
  // The glint of the blade: a thin line crossing a corner, twice a loop, each time another corner.
  for (final (phase, a, b) in [(.3, Offset(-4 * u, k.h - 30 * u), Offset(34 * u, k.h + 4 * u)), (.8, Offset(62 * u, -4 * u), Offset(104 * u, 22 * u))]) {
    final life = k.loop(1, phase);
    if (life > .07) continue;
    final p = life / .07, head = Offset.lerp(a, b, _c1AnimeOut(p))!, tail = Offset.lerp(a, b, _c1AnimeOut(p * p))!;
    k.line(tail, head, hot.withValues(alpha: .5 * (1 - p)), u * 1.1);
    k.line(tail, head, white.withValues(alpha: 1 - p * p), u * .35);
    k.sparkle(head, 2.6 * u * sin(pi * p), white, turn: pi / 4, halo: hot);
  }
  // Sparks falling past, near the edges.
  final sparks = Path();
  k.each(10, 17, (i, dice, life) {
    final edge = dice.nextDouble() * dice.nextDouble() * 22 * u;
    final x = (i.isEven ? edge : k.w - edge) - 6 * u * life;
    final at = Offset(x, k.h * (1.15 * life - .08));
    _c1AnimeStreak(sparks, at - Offset(-1.2 * u, (2.5 + 3 * dice.nextDouble()) * u), at, (.35 + .4 * dice.nextDouble()) * u * sin(pi * life));
  }, speed: 2);
  k.fill(sparks, const Color(0xE6FFB0A0));
}

// ---- Thunder break ----
// Storm clouds along the top, lit from inside, and thick angular bolts (a white core, a yellow body, a blue outline)
// striking from them down the right side into cracked ground: each strike is redrawn a few times, flashes, and leaves
// an afterimage; the crack in the ground stays lit, rubble lifts off it and small crackles never stop. In front:
// crackles at the card's edges and pebbles rising.

/// When each strike of the loop lands, and where from (x in u at the clouds) and to (x in u at the ground).
const _c1AnimeStrikes = <(double, double, double)>[(.215, 80, 86), (.465, 66, 74), (.715, 88, 80), (.965, 74, 90)];

/// A storm cloud hanging from [y]: [width] wide round [x], its lumps downwards.
Path _c1AnimeStormCloud(double x, double y, double width, int seed, {int lumps = 6, double puff = 1}) =>
    _C1.cloudPath(Offset(x, -y), width, seed, lumps: lumps, puff: puff).transform(Matrix4.diagonal3Values(1, -1, 1).storage);

void _c1AnimeThunderbreak(_C1 k) {
  final u = k.u;
  const white = Color(0xFFFFFFFF), yellow = Color(0xFFFFE23A), amber = Color(0xFFFF9E1A), blue = Color(0xFF2A5CFF), night = Color(0xFF070A1C);
  final ground = k.h;
  // How lit the scene is: full at a strike, dying away after it.
  var lit = 0.0;
  for (final (at, _, _) in _c1AnimeStrikes) {
    final since = k.loop(1, 1 - at);
    lit = max(lit, since < .075 ? 1 - .5 * since / .075 : .5 * (1 - _c1AnimeRamp(.075, .2, since)));
  }
  // The storm's dark over the banner, and its light.
  k.shade(const [Color(0xE6070A1C), Color(0x99070A1C), Color(0x00070A1C)], area: Rect.fromLTRB(0, 0, k.w, 64 * u), stops: const [0, .55, 1]);
  k.glow(Offset(79 * u, 5 * u), 36 * u, blue.withValues(alpha: .2 + .45 * lit));
  k.shade([blue.withValues(alpha: 0), blue.withValues(alpha: .16 + .3 * lit)], area: Rect.fromLTRB(0, ground - 46 * u, k.w, ground));

  // The clouds keep to a thin band along the very top, so the person's banner shows under them: only the one the
  // bolts leave from hangs lower. That one is lit from inside, and the light keeps to its shape (a cold rim under
  // it, brighter bellies).
  final sway = 2 * u * k.wave(1);
  const cold = Color(0xFFE6F0FF);
  Path far(double puff) => _c1AnimeStormCloud(79 * u - sway * .6, 1.5 * u, 50 * u, 8, lumps: 6, puff: puff);
  final body = far(1.25);
  k.fill(body.shift(Offset(0, u * 1.1)), Color.lerp(const Color(0xFF3A4A9C), cold, lit)!);
  k.fill(body, Color.lerp(const Color(0xFF27367A), const Color(0xFF5E7BE0), lit)!);
  k.fill(far(.92), Color.lerp(const Color(0xFF2C3C84), const Color(0xFF9DB6FA), lit)!);
  k.fill(far(.56), Color.lerp(const Color(0xFF30408C), const Color(0xFFD2E0FF), lit)!);

  // The bolts.
  for (var i = 0; i < _c1AnimeStrikes.length; i++) {
    final (at, x0, x1) = _c1AnimeStrikes[i];
    final since = k.loop(1, 1 - at);
    const held = .075, after = .14;
    final from = Offset(x0 * u, 9 * u), to = Offset(x1 * u, ground - 7 * u);
    if (since > 1 - .02) {
      // The leader feeling its way down just before the strike.
      final p = (since - (1 - .02)) / .02;
      final reach = Offset.lerp(from, to, p * .7)!;
      k.fill(_C1.boltPath(from, reach, 60 + i, width: 1.4 * u, forks: 1, joints: 6, jag: .1), white.withValues(alpha: .5 + .4 * p));
      continue;
    }
    if (since >= after) continue;
    // Redrawn every few frames while it holds: the same strike, never the same line twice.
    final take = (since * 360 / 5).floor(), seed = 200 + i * 17 + min(take, 5) * 31;
    final dying = _c1AnimeRamp(held, after, since);
    Path bolt(double width) => _C1.boltPath(from, to, seed, width: width * u, forks: 3, joints: 9, jag: .085);
    if (since < held) {
      if (since < .009) k.shade([white.withValues(alpha: .5), blue.withValues(alpha: .2)]);
      k.glow(to, 34 * u, yellow.withValues(alpha: .6));
      k.fill(bolt(12), blue.withValues(alpha: .35));
      k.fill(bolt(8.5), blue);
      k.fill(bolt(5.6), yellow);
      k.fill(bolt(2.4), white);
      // Where it lands: a burst, and a ring running out along the ground.
      final hit = since / held;
      k.fill(_C1.starPath(to, (13 - 4 * hit) * u, points: 7, inner: .32, turn: take * 1.3), yellow);
      k.fill(_C1.starPath(to, (8 - 3 * hit) * u, points: 7, inner: .36, turn: take * 1.3 + .3), white);
      k.shockwave(to.translate(0, 3 * u), 4 * u, 46 * u, hit, const Color(0xFFFFF6C0), thick: 1.6 * u, squash: .22);
    } else {
      // The afterimage: its outline thinning out.
      k.fill(bolt(7 * (1 - dying)), blue.withValues(alpha: .8 * (1 - dying)));
      k.fill(bolt(2.6 * (1 - dying)), const Color(0xFFBFD0FF).withValues(alpha: 1 - dying));
    }
  }

  // The near clouds: a dark band, with a lit underside.
  for (final (x, width, seed, lumps, drift) in const [(24.0, 62.0, 5, 10, 1.0), (75.0, 58.0, 12, 8, 1.4)]) {
    Path near(double puff) => _c1AnimeStormCloud(x * u + sway * drift, -2 * u, width * u, seed, lumps: lumps, puff: puff);
    final body = near(1.22);
    k.fill(body.shift(Offset(0, u * .9)), Color.lerp(const Color(0xFF3A4A9C), cold, lit)!);
    k.fill(body, const Color(0xFF141C4A));
    k.fill(near(.96), night);
  }

  // The ground: broken rock, split by a crack the lightning keeps alight.
  k.fill(k.ridgePath(ground - 3 * u, 9 * u, 6, sharp: .8), const Color(0xFF121A40));
  final crackFrom = Offset(96 * u, ground - 5.5 * u), crackTo = Offset(8 * u, ground - 2.5 * u);
  k.glow(Offset(70 * u, ground - 3 * u), 40 * u, amber.withValues(alpha: .25 + .45 * lit));
  k.fill(k.ridgePath(ground - 1 * u, 6.5 * u, 9, sharp: .9), night);
  k.fill(_C1.boltPath(crackFrom, crackTo, 77, width: 3.4 * u, jag: .035, forks: 3, joints: 11), amber.withValues(alpha: .55 + .45 * lit));
  k.fill(_C1.boltPath(crackFrom, crackTo, 77, width: 1.8 * u, jag: .035, forks: 3, joints: 11), Color.lerp(yellow, white, lit)!);

  // Rubble lifting off it, lit from below.
  final rocks = [Path(), Path(), Path()];
  k.each(10, 14, (i, dice, life) {
    final x = k.w * (.08 + .88 * dice.nextDouble());
    final rise = _c1AnimeOut(life) * (14 + 26 * dice.nextDouble()) * u;
    final size = (1.2 + 2.2 * dice.nextDouble()) * u * (life < .8 ? 1 : (1 - life) / .2);
    _c1AnimeRock(rocks, Offset(x, ground - 4 * u - rise), size, 2 * pi * (dice.nextDouble() + life * (i.isEven ? .6 : -.5)) + pi, i);
  });
  k.fill(rocks[0], Color.lerp(const Color(0xFFFFB02A), const Color(0xFFFFF0A0), lit)!);
  k.fill(rocks[1], const Color(0xFF27367A));
  k.fill(rocks[2], night);

  // Crackles that never stop: in the clouds and over the crack, each held a few frames.
  for (var i = 0; i < 4; i++) {
    final beat = k.t * 18 + i * .29, life = beat % 1;
    final dice = Random((beat.floor() % 18) * 5 + i * 3);
    final high = i < 2;
    final a = Offset((high ? 40 + 55 * dice.nextDouble() : 30 + 66 * dice.nextDouble()) * u, high ? (5 + 5 * dice.nextDouble()) * u : ground - (3 + 3 * dice.nextDouble()) * u);
    final b = a + Offset((dice.nextDouble() - .5) * 22 * u, (high ? 1 : -1) * (7 + 9 * dice.nextDouble()) * u);
    final seed = dice.nextInt(999), alpha = life < .6 ? 1.0 : (1 - life) / .4;
    k.fill(_C1.boltPath(a, b, seed, width: 2.6 * u, forks: 1, joints: 5), blue.withValues(alpha: .8 * alpha));
    k.fill(_C1.boltPath(a, b, seed, width: 1.2 * u, forks: 1, joints: 5), (high ? white : yellow).withValues(alpha: alpha));
  }
}

void _c1AnimeThunderbreakFront(_C1 k) {
  final u = k.u;
  const white = Color(0xFFFFFFFF), yellow = Color(0xFFFFE23A), blue = Color(0xFF2A5CFF);
  // Crackles running along the card's edges.
  for (var i = 0; i < 3; i++) {
    final beat = k.t * 12 + i * .41, life = beat % 1;
    final dice = Random((beat.floor() % 12) * 11 + i * 7);
    final side = dice.nextBool();
    final a = Offset(side ? (1 + 5 * dice.nextDouble()) * u : k.w - (1 + 5 * dice.nextDouble()) * u, k.h * (.08 + .88 * dice.nextDouble()));
    final b = a + Offset((side ? 1 : -1) * (2 + 6 * dice.nextDouble()) * u, (dice.nextBool() ? 1 : -1) * (7 + 8 * dice.nextDouble()) * u);
    final seed = dice.nextInt(999), alpha = life < .5 ? 1.0 : (1 - life) / .5;
    k.fill(_C1.boltPath(a, b, seed, width: 2.2 * u, forks: 1, joints: 5), blue.withValues(alpha: .7 * alpha));
    k.fill(_C1.boltPath(a, b, seed, width: 1 * u, forks: 1, joints: 5), Color.lerp(yellow, white, .5)!.withValues(alpha: alpha));
  }
  // Pebbles rising past, nearest of all.
  final rocks = [Path(), Path(), Path()];
  k.each(6, 23, (i, dice, life) {
    final edge = dice.nextDouble() * 24 * u;
    final at = Offset(i.isEven ? edge : k.w - edge, k.h * (1.06 - 1.2 * life));
    _c1AnimeRock(rocks, at, (1 + 1.4 * dice.nextDouble()) * u, 2 * pi * (life * (i.isEven ? 1.5 : -1.2) + dice.nextDouble()), i);
  });
  k.fill(rocks[0], const Color(0xFFFFD75A));
  k.fill(rocks[1], const Color(0xFF30408C));
  k.fill(rocks[2], const Color(0xFF070A1C));
}

// ---- Impact frame ----
// The frame a hit lands on, as manga inks it: a white-hot core in a black star-burst in a white burst, speed lines
// racing out of it over the whole card, a ring of force twice a loop (each hit first gathers, then flashes in
// negative), debris thrown outwards, hatching and screentone in the corners, black and white with one red.
// In front: debris streaking past and a thin ring crossing the card.

/// A jagged burst round [c]: [points] spikes of uneven length up to [r], the same for the same [seed].
Path _c1AnimeBurst(Offset c, double r, int points, int seed, {double inner = .5, double turn = 0}) {
  final random = Random(seed);
  final path = Path();
  for (var i = 0; i < points * 2; i++) {
    final a = turn + (i + (random.nextDouble() - .5) * .5) * pi / points;
    final reach = i.isEven ? r * (.62 + .38 * random.nextDouble()) : r * inner * (.75 + .4 * random.nextDouble());
    final p = c + Offset.fromDirection(a, reach);
    i == 0 ? path.moveTo(p.dx, p.dy) : path.lineTo(p.dx, p.dy);
  }
  return path..close();
}

/// Hatching: [count] strokes side by side from [from], each [length] long towards [angle], [gap] apart, uneven.
void _c1AnimeHatch(Path into, Offset from, double angle, double length, double gap, int count, int seed, double width) {
  final random = Random(seed);
  final d = Offset.fromDirection(angle), n = Offset(-d.dy, d.dx);
  for (var i = 0; i < count; i++) {
    final a = from + n * (gap * i) + d * (length * .3 * random.nextDouble());
    _c1AnimeStreak(into, a + d * (length * (.5 + .5 * random.nextDouble())), a, width);
  }
}

void _c1AnimeImpactframe(_C1 k) {
  final u = k.u;
  const white = Color(0xFFF8F6F0), black = Color(0xFF08080A), red = Color(0xFFFF2038);
  final focus = Offset(74 * u, 17 * u);
  // Where the hit is: it gathers (the lines pull in, the core shrinks to a point), lands, bursts out, settles.
  final life = k.loop(2, .03), gather = _c1AnimeRamp(.9, 1, life), flash = life < .028;
  // (A little smaller than it could be, and its swell too: over the person's banner at least half must stay free.)
  final burst = .86 * (life < .3 ? 1 + .42 * pow(1 - life / .3, 2) * sin(pi * min(1, life / .05) / 2) : 1 - .55 * gather * gather);
  // Drawn on threes: the lines boil rather than slide.
  final boil = (k.t * 120).floor();
  final far = k.size.longestSide * 1.3;

  // The banner's sky turns to ink, and the light of the hit falls over it.
  k.shade(const [Color(0xF208080A), Color(0xB308080A), Color(0x0008080A)], area: Rect.fromLTRB(0, 0, k.w, 70 * u), stops: const [0, .6, 1]);
  k.glow(focus, 44 * u, white.withValues(alpha: .16 + .1 * k.pulse(2)));
  // Speed lines over the card, out of the person's banner: faint behind the words, hard just under the hit.
  k.backdrop(() {
    k.speedLines(focus, 30 * u, far, 54, 3 + boil % 3, white.withValues(alpha: .1), spin: boil * .37, thick: 1.5);
    for (final (top, bottom, alpha) in const [(0.0, 39.0, .85), (39.0, 47.0, .45), (47.0, 56.0, .2)]) {
      k.canvas.save();
      k.canvas.clipRect(Rect.fromLTRB(0, top * u, k.w, bottom * u));
      k.speedLines(focus, (22 - 6 * gather) * u * burst, far, 40, 11 + boil % 4, white.withValues(alpha: alpha), spin: boil * .61, thick: 2.2);
      k.canvas.restore();
    }
  });

  // Screentone and hatching in the corners.
  final dots = Path();
  for (var row = 0; row < 9; row++) {
    for (var col = 0; col < 9 - row; col++) {
      final size = u * (1.05 - .11 * (row + col));
      if (size <= .1) continue;
      dots.addOval(Rect.fromCircle(center: Offset((3 + col * 3.2 + (row.isOdd ? 1.6 : 0)) * u, k.h - (3 + row * 2.8) * u), radius: size));
    }
  }
  final hatch = Path();
  _c1AnimeHatch(hatch, Offset(k.w - 2 * u, k.h - 30 * u), pi * .75, 17 * u, 2.6 * u, 12, 4, u * .55);
  _c1AnimeHatch(hatch, Offset(1 * u, 44 * u), pi * .25, 12 * u, 2.2 * u, 9, 6, u * .5);
  _c1AnimeHatch(hatch, Offset(4 * u, 3 * u), pi * .3, 13 * u, 2.4 * u, 10, 8, u * .5);
  k.backdrop(() {
    k.fill(dots, white.withValues(alpha: .2));
    k.fill(hatch, white.withValues(alpha: .26));
  });

  // The ring of force each hit sends out, with the red after it.
  k.shockwave(focus, 12 * u, far * .8, life * 1.6 - .04, red, thick: 2.2 * u);
  k.shockwave(focus, 10 * u, far * .8, life * 1.6, white, thick: 3 * u);

  // The hit itself.
  final turn = boil * 1.1;
  if (flash) {
    // The frame it lands on, in negative: a white sky, black lines, a black heart.
    k.shade(const [white, white, Color(0x00F8F6F0)], area: Rect.fromLTRB(0, 0, k.w, 50 * u), stops: const [0, .72, 1]);
    k.backdrop(() => k.speedLines(focus, 12 * u, far, 46, 21, black, spin: turn, thick: 3));
    // (A white edge round the black, a black one round the white below: the burst reads on any banner.)
    k.fill(_c1AnimeBurst(focus, 32.5 * u, 13, 5, inner: .45, turn: turn), white);
    k.fill(_c1AnimeBurst(focus, 30 * u, 13, 5, inner: .45, turn: turn), black);
    k.fill(_c1AnimeBurst(focus, 19 * u, 11, 6, inner: .5, turn: -turn), red);
    k.fill(_c1AnimeBurst(focus, 13 * u, 9, 7, inner: .5, turn: turn), white);
    k.disc(focus, 4.5 * u, black);
  } else {
    k.fill(_c1AnimeBurst(focus, 31 * u * burst + 1.6 * u, 15, 5 + boil % 2, inner: .45, turn: turn), black);
    k.fill(_c1AnimeBurst(focus, 31 * u * burst, 15, 5 + boil % 2, inner: .42, turn: turn), white);
    k.fill(_c1AnimeBurst(focus, 22.5 * u * burst, 13, 9, inner: .5, turn: -turn * .7), red);
    // Black lines cutting back into the white.
    k.canvas.save();
    k.canvas.clipPath(_c1AnimeBurst(focus, 31 * u * burst, 15, 5 + boil % 2, inner: .42, turn: turn));
    k.speedLines(focus, 19 * u * burst, 34 * u * burst, 30, 15 + boil % 3, black, spin: turn, thick: 2.4);
    k.canvas.restore();
    k.fill(_c1AnimeBurst(focus, 20.5 * u * burst, 13, 9 + boil % 2, inner: .46, turn: -turn * .7), black);
    k.fill(_c1AnimeBurst(focus, (10.5 - 7 * gather) * u * burst, 10, 12 + boil % 2, inner: .5, turn: turn * .5), white);
    k.disc(focus, (5.2 - 4 * gather) * u * burst, white);
    k.fill(_C1.sparklePath(focus, (15 + 2 * k.pulse(6)) * u * burst * (1 - gather), pi / 4 + .15 * k.wave(1), .1), white);
  }

  // Debris thrown out of it, each piece streaking.
  final rocks = [Path(), Path(), Path()], redBits = Path(), trails = Path();
  k.each(15, 8, (i, dice, bit) {
    final a = 2 * pi * dice.nextDouble(), reach = _c1AnimeOut(bit) * far * (.45 + .4 * dice.nextDouble());
    final at = focus + Offset.fromDirection(a, 12 * u + reach);
    final size = (1.2 + 2.2 * dice.nextDouble()) * u * (1 - bit * .6);
    final spin = a + 2 * pi * bit * (i.isEven ? 1.5 : -1) + dice.nextDouble();
    if (i % 5 == 0) {
      redBits.addPolygon([at + Offset.fromDirection(spin, size * 1.5), at + Offset.fromDirection(spin + 2.2, size), at + Offset.fromDirection(spin + 3.6, size * .9), at + Offset.fromDirection(spin + 4.9, size * .7)], true);
    } else {
      _c1AnimeRock(rocks, at, size, spin, i);
    }
    _c1AnimeStreak(trails, at - Offset.fromDirection(a, (10 + 12 * dice.nextDouble()) * u * (1 - bit)), at, size * .8);
  }, speed: 2);
  k.fill(trails, white.withValues(alpha: .3));
  for (final rock in rocks) {
    k.stroke(rock, black, u * .7);
  }
  k.fill(rocks[0], white);
  k.fill(rocks[1], const Color(0xFF8E8E96));
  k.fill(rocks[2], const Color(0xFF2A2A30));
  k.fill(redBits, red);
  // The dark closing in round the frame.
  k.vignette(black, .55);
}

void _c1AnimeImpactframeFront(_C1 k) {
  final u = k.u;
  const white = Color(0xFFF8F6F0), black = Color(0xFF08080A), red = Color(0xFFFF2038);
  final focus = Offset(74 * u, 17 * u), far = k.size.longestSide * 1.3;
  // The ring, thin by the time it crosses the words.
  final life = k.loop(2, .03);
  k.shockwave(focus, 30 * u, far, life * 1.3 - .12, white.withValues(alpha: .7), thick: .8 * u);
  // Debris streaking past the card's edges, nearest of all.
  final rocks = [Path(), Path(), Path()], trails = Path(), redBits = Path();
  k.each(7, 44, (i, dice, bit) {
    final a = pi * (.52 + .5 * dice.nextDouble()) + (i.isEven ? 0 : -.35), reach = bit * far * 1.1;
    final at = focus + Offset.fromDirection(a, 26 * u + reach) + Offset(i.isEven ? -14 * u : 16 * u, 0);
    final size = (1.8 + 1.6 * dice.nextDouble()) * u;
    final spin = 2 * pi * (bit * 2 + dice.nextDouble());
    if (i == 3) {
      redBits.addPolygon([at + Offset.fromDirection(spin, size * 1.5), at + Offset.fromDirection(spin + 2.2, size), at + Offset.fromDirection(spin + 3.6, size * .9), at + Offset.fromDirection(spin + 4.9, size * .7)], true);
    } else {
      _c1AnimeRock(rocks, at, size, spin, i);
    }
    _c1AnimeStreak(trails, at - Offset.fromDirection(a, 12 * u), at, size * .8);
  }, speed: 2);
  k.fill(trails, white.withValues(alpha: .3));
  for (final rock in rocks) {
    k.stroke(rock, black, u * .7);
  }
  k.fill(rocks[0], white);
  k.fill(rocks[1], const Color(0xFF8E8E96));
  k.fill(rocks[2], const Color(0xFF2A2A30));
  k.fill(redBits, red);
}

// ---- Fire wave ----
// A great wave of fire breaking over the card as a sea wave does: it runs low along the bottom, climbs the right side
// and curls over the banner, its lip a claw of flame, in hard bands (deep crimson, orange, yellow, a white heart),
// tongues of flame running up its face, flames blown back off its crest, drops of fire flung ahead of it and the
// dark of its heat round it. In front: embers, and drops of flame arcing over the card.

/// The wave's face from its trough (bottom left) to the tip of its lip, as points along it with, for each, the way
/// along the wave, the way out of it (into the air or the hollow of the curl), how far round the lip it is (0 below
/// it, 1 at its tip) and how far along the face it is. [swell] -1 to 1: the wave heaving. On an upright card (one
/// with words on it) it keeps low along the bottom and close to the right edge, clear of the words, and only
/// stands out from the edge over the banner; on a wide one (a sample) it sweeps up across the card.
List<(Offset, Offset, Offset, double, double)> _c1AnimeWaveFace(_C1 k, {double swell = 0}) {
  final u = k.u;
  final crest = Offset(72 * u, 25 * u), base = k.h - 5 * u, span = base - crest.dy;
  const sweeping = [(-14.0, 1.0), (18.0, .99), (43.0, .95), (64.0, .87), (79.0, .715), (87.5, .5), (90.5, .27)];
  const hugging = [(-14.0, 1.0), (22.0, .993), (50.0, .99), (72.0, .976), (84.0, .935), (89.0, .83), (90.5, .64), (91.0, .45), (90.5, .27)];
  final controls = <Offset>[
    for (final (x, f) in _c1AnimeWaveCalm(k, k.h) > 0 ? hugging : sweeping) Offset(x * u, crest.dy + span * f - swell * u * sin(pi * f) * 2),
  ];
  final body = controls.length;
  for (var j = 0; j < 11; j++) {
    final a = .3 - j * .42, r = (16.5 - 9.5 * pow(j / 10, 1.1)) * u * (1 + swell * .03);
    controls.add(crest + Offset.fromDirection(a, r));
  }
  const per = 8;
  final points = <Offset>[];
  for (var i = 0; i < controls.length - 1; i++) {
    final p0 = controls[max(i - 1, 0)], p1 = controls[i], p2 = controls[i + 1], p3 = controls[min(i + 2, controls.length - 1)];
    final a = p1 * 2, b = p2 - p0, c = p0 * 2 - p1 * 5 + p2 * 4 - p3, d = p1 * 3 - p0 - p2 * 3 + p3;
    for (var j = 0; j < per; j++) {
      final t = j / per, t2 = t * t, t3 = t2 * t;
      points.add((a + b * t + c * t2 + d * t3) * .5);
    }
  }
  points.add(controls.last);
  final lip = (body - 1) * per, last = points.length - 1;
  final face = <(Offset, Offset, Offset, double, double)>[];
  var run = 0.0;
  for (var i = 0; i <= last; i++) {
    final d = points[min(i + 1, last)] - points[max(i - 1, 0)];
    final along = d / max(d.distance, 1e-6);
    if (i > 0) run += (points[i] - points[i - 1]).distance;
    face.add((points[i], along, Offset(along.dy, -along.dx), ((i - lip) / (last - lip)).clamp(0.0, 1.0), run));
  }
  return face;
}

/// How far the wave has to keep out of the words' way at [y] down the card: 0 over the banner (and all over a wide
/// card, which has no words), 1 from a little under the banner down.
double _c1AnimeWaveCalm(_C1 k, double y) => k.h > k.w ? _c1AnimeRamp(34 * k.u, 50 * k.u, y) : 0;

/// How thick the wave's lip is, [lip] of the way round it: it thins to a point at its tip.
double _c1AnimeLipThick(double u, double lip) => 30 * u * pow(1 - lip, 3).toDouble() + 5.5 * u * pow(sin(pi * lip), .6).toDouble() * (1 - .3 * lip);

/// The tongues of flame on the wave this frame: [count] big ones with small ones between, running up its face
/// ([speed] places a loop), each with its foot, the way along and out there, its half width, height and lean.
/// [back]: the flames blown off the lip's back instead, streaming behind.
List<(Offset, Offset, Offset, double, double, double)> _c1AnimeWaveTongues(_C1 k, List<(Offset, Offset, Offset, double, double)> face, int seed, {int count = 14, int speed = 3, double tall = 1, bool back = false}) {
  final u = k.u;
  final random = Random(seed);
  final from = back ? face.firstWhere((p) => p.$4 > .16).$5 : 0.0, to = back ? face.firstWhere((p) => p.$4 > .93).$5 : face.last.$5;
  final tongues = <(Offset, Offset, Offset, double, double, double)>[];
  var index = 1;
  final places = <(double, int)>[for (var i = 0; i < count * 2; i++) (((i / 2 + speed * k.t * (back ? -1 : 1)) % count) / count, i)]..sort((a, b) => a.$1.compareTo(b.$1));
  final dice = [for (var i = 0; i < count * 2; i++) (random.nextDouble(), random.nextDouble(), random.nextDouble())];
  for (final (place, i) in places) {
    final run = from + (to - from) * place;
    while (index < face.length - 1 && face[index].$5 < run) {
      index++;
    }
    final a = face[index - 1], b = face[index];
    final f = ((run - a.$5) / max(b.$5 - a.$5, 1e-6)).clamp(0.0, 1.0);
    final lip = a.$4 + (b.$4 - a.$4) * f;
    final (phase, size, tilt) = dice[i];
    final big = i.isEven;
    final lick = .8 + .2 * sin(2 * pi * (k.t * (3 + i % 3) + phase));
    final lean = .55 + .4 * sin(2 * pi * (k.t * 2 + phase * 1.7)) + tilt * .35;
    var along = Offset.lerp(a.$2, b.$2, f)!, out = Offset.lerp(a.$3, b.$3, f)!;
    var foot = Offset.lerp(a.$1, b.$1, f)!;
    final ends = min(1.0, min(place, 1 - place) * 9);
    double height;
    if (back) {
      foot -= out * _c1AnimeLipThick(u, lip);
      along = -along;
      out = -out;
      height = (big ? 10.5 : 6) * u * (.65 + .5 * size) * (.4 + .6 * sin(pi * place)) * lick * tall;
    } else {
      // Low in the trough, tall where the wave stands up, small again inside the curl but for the claws at its tip.
      final rise = sin(pi * _c1AnimeRamp(.12, .78, place)) * (1 - lip), claws = exp(-pow((lip - .8) / .16, 2).toDouble());
      // Behind the words they stay small.
      final calm = _c1AnimeWaveCalm(k, foot.dy);
      height = ((big ? 7.5 - 3.9 * calm : 4.2 - 1.9 * calm) + (big ? 12 : 6.5) * rise * (1 - calm) - (big ? 4.2 : 2.2) * lip + (big ? 5.5 : 3) * claws) * u * (.7 + .45 * size) * lick * tall;
    }
    height *= ends;
    tongues.add((foot, along, out, height * (big ? .8 : .72) * (lip > 0 && !back ? .7 : 1), height, lean));
  }
  return tongues;
}

// The ten colour bands share the same face and thickness profile each frame.
typedef _WavePoint = ({Offset at, Offset out, double thick, double taper, double spread, bool lip});

/// One band of the wave as a shape: all of it below [depth] (in u) under its face, with its tongues shrunk to
/// [band] (1 whole, less for the hotter bands inside them, 0 for none: the bands of its body).
Path _c1AnimeWaveBand(_C1 k, List<_WavePoint> profile, List<(Offset, Offset, Offset, double, double, double)> tongues, double depth, double band) {
  final u = k.u;
  final path = Path();
  final back = <Offset>[];
  for (var i = 0; i < profile.length; i++) {
    final point = profile[i];
    final deep = min(depth * u * point.taper * point.spread, point.thick * .5);
    final x = point.at.dx - point.out.dx * deep, y = point.at.dy - point.out.dy * deep;
    i == 0 ? path.moveTo(x, y) : path.lineTo(x, y);
    if (point.lip) back.add(point.at - point.out * (point.thick - deep));
  }
  for (final p in back.reversed) {
    path.lineTo(p.dx, p.dy);
  }
  path
    ..lineTo(k.w + 40 * u, k.h + 40 * u)
    ..lineTo(-40 * u, k.h + 40 * u)
    ..close();
  if (band <= 0) return path;
  for (final (foot, along, out, wide0, height0, lean) in tongues) {
    final wide = wide0 * (.35 + .65 * band), height = height0 * band * (depth > 0 ? 1 - _c1AnimeWaveCalm(k, foot.dy) : 1);
    if (height < .3 * u) continue;
    // Each stands on its own band's edge, a little under it.
    final sink = min(depth * u, height0 * .3), low = -wide0 * .22, tall = height - low;
    Offset p(double x, double y) => foot + along * x + out * (y - sink);
    final a = p(-wide, low), tip = p(lean * wide * 1.25, height), b = p(wide, low);
    final c1 = p(-wide * 1.3, low + tall * .46), c2 = p(-wide * .12 + lean * wide * .15, low + tall * .6);
    final c3 = p(wide * .12 + lean * wide * .75, low + tall * .62), c4 = p(wide * 1.28, low + tall * .38);
    path
      ..moveTo(a.dx, a.dy)
      ..cubicTo(c1.dx, c1.dy, c2.dx, c2.dy, tip.dx, tip.dy)
      ..cubicTo(c3.dx, c3.dy, c4.dx, c4.dy, b.dx, b.dy)
      ..close();
  }
  return path;
}

void _c1AnimeFirewave(_C1 k) {
  final u = k.u;
  const deep = Color(0xFF7A0C10), crimson = Color(0xFFD81C14), orange = Color(0xFFFF7A14), yellow = Color(0xFFFFD43A), white = Color(0xFFFFF6D0);
  final crest = Offset(72 * u, 25 * u);
  // The heat: the banner darkens to embers, the fire's light climbs from the bottom right.
  k.shade(const [Color(0xD9160506), Color(0x73160506), Color(0x00160506)], area: Rect.fromLTRB(0, 0, k.w, 60 * u));
  k.glow(Offset(k.w, k.h), 95 * u, const Color(0x66FF5A14));
  k.glow(crest, 36 * u, Color.fromRGBO(255, 106, 20, .4 + .1 * k.pulse(3)));

  // The wave: the heat round it, its outline, then the hotter bands inside.
  final face = _c1AnimeWaveFace(k, swell: k.wave(1));
  final profile = List<_WavePoint>.generate(face.length, (i) {
    final (at, _, out, lip, _) = face[i];
    // Behind the words the hot bands stay at the card's very edge.
    final thick = _c1AnimeLipThick(u, lip);
    return (
      at: at, out: out, thick: thick, lip: lip > 0,
      taper: min(1.0, thick / (20 * u)), spread: 1 + 1.5 * _c1AnimeWaveCalm(k, at.dy),
    );
  });
  final tongues = [..._c1AnimeWaveTongues(k, face, 2), ..._c1AnimeWaveTongues(k, face, 3, count: 4, back: true)];
  final haze = [..._c1AnimeWaveTongues(k, face, 2, tall: 1.4), ..._c1AnimeWaveTongues(k, face, 3, count: 4, back: true, tall: 1.35)];
  k.fill(_c1AnimeWaveBand(k, profile, haze, -2.5, 1), const Color(0x66A8141A));
  k.fill(_c1AnimeWaveBand(k, profile, tongues, -1, 1.06), deep);
  for (final (depth, band, color) in const [(0.0, 1.0, crimson), (2.2, .78, orange), (4.6, .54, yellow), (6.8, .3, white), (9.2, 0.0, yellow), (11.0, 0.0, orange), (15.5, 0.0, Color(0xFFE2440E)), (21.0, 0.0, Color(0xFFB81E10))]) {
    k.fill(_c1AnimeWaveBand(k, profile, tongues, depth, band), color);
  }
  // The glow in the hollow of the curl.
  k.glow(crest + Offset(-2 * u, 2 * u), 12 * u, const Color(0x59FFD43A));

  // Drops of fire flung off the crest and off the face, ahead of the wave.
  final drops = Path(), hearts = Path();
  k.each(12, 6, (i, dice, life) {
    final high = i % 4 != 0;
    final from = high ? crest + Offset.fromDirection(-1.7 - 1.3 * dice.nextDouble(), (16 + 5 * dice.nextDouble()) * u) : Offset((62 + 22 * dice.nextDouble()) * u, k.h - (24 + 40 * dice.nextDouble()) * u);
    final v = Offset(-(16 + 30 * dice.nextDouble()) * u, -(high ? 4 + 14 * dice.nextDouble() : 14 + 16 * dice.nextDouble()) * u), fall = (high ? 46 : 38) * u;
    final at = from + v * life + Offset(0, fall * life * life);
    final way = (v + Offset(0, 2 * fall * life)).direction;
    final size = (1 + 1.5 * dice.nextDouble()) * u * (1 - life * life);
    _c1AnimeDrop(drops, at, way, size, 2.6);
    _c1AnimeDrop(hearts, at + Offset.fromDirection(way, size * .15), way, size * .52, 2);
  });
  k.fill(drops, orange);
  k.fill(hearts, yellow);
  // Sparks.
  final sparks = Path();
  k.each(14, 19, (i, dice, life) {
    final x = k.w * (.25 + .8 * dice.nextDouble()) - 26 * u * life;
    final at = Offset(x + 2 * u * sin(2 * pi * (life * 2 + i)), k.h * (1 - life * (.4 + .6 * dice.nextDouble())) - 6 * u);
    final size = (.3 + .45 * dice.nextDouble()) * u * sin(pi * life);
    sparks.addPolygon([at.translate(0, -size * 1.7), at.translate(size, 0), at.translate(0, size * 1.7), at.translate(-size, 0)], true);
  });
  k.fill(sparks, const Color(0xE6FFC44A));
}

void _c1AnimeFirewaveFront(_C1 k) {
  final u = k.u;
  // Drops of flame arcing over the card from the wave, near enough to see their hearts.
  final drops = Path(), hearts = Path();
  k.each(4, 27, (i, dice, life) {
    final from = Offset(k.w + 4 * u, k.h * (.5 + .4 * dice.nextDouble()));
    final v = Offset(-k.w * (.7 + .5 * dice.nextDouble()), -k.h * (.5 + .3 * dice.nextDouble())), fall = k.h * 1.1;
    final at = from + v * life + Offset(0, fall * life * life);
    final way = (v + Offset(0, 2 * fall * life)).direction;
    final size = (1.5 + 1.2 * dice.nextDouble()) * u * (1 - life * .5);
    _c1AnimeDrop(drops, at, way, size, 3.2);
    _c1AnimeDrop(hearts, at + Offset.fromDirection(way, size * .15), way, size * .5, 2.2);
  });
  k.fill(drops, const Color(0xF2FF7A14));
  k.fill(hearts, const Color(0xFFFFE06A));
  // Embers rising past.
  final embers = Path();
  k.each(12, 33, (i, dice, life) {
    final x = k.w * (.1 + 1.0 * dice.nextDouble()) - 22 * u * life + 2.5 * u * sin(2 * pi * (life * 3 + i));
    final at = Offset(x, k.h * (1.05 - 1.15 * life));
    final size = (.35 + .55 * dice.nextDouble()) * u * sin(pi * life);
    embers.addPolygon([at.translate(0, -size * 1.8), at.translate(size, 0), at.translate(0, size * 1.8), at.translate(-size, 0)], true);
  }, speed: 2);
  k.fill(embers, const Color(0xF2FFD06A));
}

// ---- Void shatter ----
// The card cracks like glass round a hit in the upper right: the cracks race out, the shards between them drift
// apart and tilt, and through the gaps a starry void shows, lit along the cracks in cyan and magenta; near the hit
// the pane is gone and small shards tumble in the dark. Before the loop ends the shards pull back together, and it
// breaks again. In front: a few shards of glass drifting over the card, catching the light.

void _c1AnimeVoidshatter(_C1 k) {
  final u = k.u, t = k.t;
  const cyan = Color(0xFF4DE8FF), magenta = Color(0xFFFF3DD4), white = Color(0xFFF2FBFF), dark = Color(0xFF05020F);
  final hit = Offset(72 * u, 17 * u);
  // The loop: the hit, the shards snapping apart and drifting on, then drawn back together for the next hit.
  // They never quite close: a faint web of cracks is left for the next hit to break open.
  const web = .14;
  final back = pow(_c1AnimeRamp(.84, .985, t), 2.5).toDouble();
  final apart = web + (1 - web) * (.5 * _c1AnimeOut(t / .05) + .5 * _c1AnimeRamp(.05, .8, t)) * (1 - back);
  final reach = (t < .5 ? _c1AnimeOut(t / .08) : 1 - back) * 200 * u;
  final lines = .4 + .6 * _c1AnimeRamp(web, .34, apart);

  // The cracks: spokes from the hit crossed by rough rings, wider apart the further out.
  const spokes = 11;
  final radii = [8.5, 18.0, 32.0, 53.0, 88.0, max(180.0, k.size.longestSide / u * 1.7)];
  final random = Random(12);
  final nodes = [
    for (var j = 0; j < radii.length; j++)
      [for (var i = 0; i < spokes; i++) hit + Offset.fromDirection(.3 + (i + (random.nextDouble() - .5) * (j == radii.length - 1 ? 0 : .78) + (j.isOdd ? .22 : 0)) * 2 * pi / spokes, radii[j] * u * (.78 + .44 * random.nextDouble()))],
  ];
  // Drawn as few times as possible, whatever the number of shards: one path for the gaps, one for each tone of
  // glass, one for each colour of edge. (This was the costliest style to draw before.)
  final gaps = Path()
    ..fillType = PathFillType.evenOdd
    ..addRect(k.rect.inflate(u));
  final panes = [Path(), Path()], near = Path(), reds = Path(), blues = Path();
  final shards = <(Rect, List<Offset>)>[];
  // The edges of a shard split in colour: magenta a little down and right of it, cyan up and left.
  final split = Offset(u * .32, u * .2);
  void shard(List<Offset> corners, int ring, int i, double scale, double turn, double push) {
    var c = Offset.zero;
    for (final p in corners) {
      c += p;
    }
    c = c / corners.length.toDouble();
    final away = c - hit, shift = away / max(away.distance, 1e-6) * push;
    final cs = cos(turn) * scale, sn = sin(turn) * scale;
    final moved = [for (final p in corners) c + shift + Offset((p.dx - c.dx) * cs - (p.dy - c.dy) * sn, (p.dx - c.dx) * sn + (p.dy - c.dy) * cs)];
    gaps.addPolygon(moved, true);
    if (scale < .02) return;
    var box = Rect.fromPoints(moved[0], moved[1]);
    for (var e = 2; e < moved.length; e++) {
      box = box.expandToInclude(Rect.fromPoints(moved[e], moved[e]));
    }
    shards.add((box, moved));
    // One in three is left clear, and so are the great ones far from the hit, behind the words (tinting those
    // would be most of the card painted twice for a difference nobody sees).
    final tone = (i * 2 + ring) % 3;
    if (tone > 0 && ring < 3) panes[tone - 1].addPolygon(moved, true);
    if (ring < 2) near.addPolygon(moved, true);
    final count = moved.length, middle = c + shift;
    if (ring < 2) {
      // Round the hit both colours run right round every shard.
      for (final (into, by) in [(reds, split), (blues, -split)]) {
        into.moveTo(moved[0].dx + by.dx, moved[0].dy + by.dy);
        for (var e = 1; e < count; e++) {
          into.lineTo(moved[e].dx + by.dx, moved[e].dy + by.dy);
        }
        into.close();
      }
      return;
    }
    // Further out each edge has the colour of the side it faces only: half the lines, and every crack still has
    // magenta on one side of it and cyan on the other. Furthest out (the great faint ones behind the words) a crack
    // is one line, in the one colour or the other.
    final faces = [
      for (var e = 0; e < count; e++) ((moved[e] + moved[(e + 1) % count]) / 2 - middle).dx * split.dx + ((moved[e] + moved[(e + 1) % count]) / 2 - middle).dy * split.dy > 0,
    ];
    var first = 0;
    while (first < count && faces[first] == faces[(first + count - 1) % count]) {
      first++;
    }
    final single = ring > 2, red = (i + ring).isEven;
    for (var s = 0; s < count; s++) {
      final e = (first + s) % count;
      if (single && !faces[e]) continue;
      final into = (single ? red : faces[e]) ? reds : blues, by = faces[e] ? split : -split;
      if (s == 0 || faces[e] != faces[(e + count - 1) % count]) into.moveTo(moved[e].dx + by.dx, moved[e].dy + by.dy);
      final to = moved[(e + 1) % count] + by;
      into.lineTo(to.dx, to.dy);
    }
  }

  // The piece the hit punched out, gone almost at once.
  shard(nodes[0], 0, 1, 1 - min(1.0, apart * 3.2), apart * 2, 0);
  const shrink = [.3, .2, .13, .085, .055], tilt = [.7, .42, .24, .13, .07], drift = [2.2, 1.6, 1.0, .6, .3];
  for (var j = 0; j < radii.length - 1; j++) {
    final open = web + (apart - web) * _c1AnimeRamp(radii[j] * u * .7, radii[j] * u * .7 + 16 * u, reach);
    for (var i = 0; i < spokes; i++) {
      final n = (i + 1) % spokes, lean = random.nextDouble() - .5, sway = random.nextDouble();
      final turn = open * lean * tilt[j] + .012 * (open > 0 ? 1 : 0) * sin(2 * pi * (t * 2 + sway));
      final scale = 1 - open * shrink[j] * (.7 + .6 * sway), push = open * drift[j] * u;
      final corners = [nodes[j][i], nodes[j][n], nodes[j + 1][n], nodes[j + 1][i]];
      if (j >= 2 ? (i + j).isEven : i % 3 == j) {
        // The big ones broke in two.
        shard([corners[0], corners[1], corners[2]], j, i, scale, turn, push);
        shard([corners[0], corners[2], corners[3]], j, i + 1, scale, -turn * .8, push * .7);
      } else {
        shard(corners, j, i, scale, turn, push);
      }
    }
  }

  // The void behind the pane, seen through the gaps: dark round the hit and thinner further out (where the words
  // are), a violet light in it, and two rings of light running out along the cracks. All of it is round the hit, so
  // it is one gradient, worked out here, filling the gaps (no clip but the banner's). Over the person's banner only
  // the rift itself is dark: further out the cracks are faint lines across the picture, and the glass has no tint.
  final pulses = [k.loop(2), k.loop(2, .5)];
  const far = 160.0;
  Paint brush(bool over) {
    Color voidAt(double r) {
      var alpha = over ? 1 - .7 * _c1AnimeRamp(11, 28, r) : 1 - .55 * _c1AnimeRamp(19.2, 64, r), red = dark.r, green = dark.g, blue = dark.b;
      void light(Color colour, double a) {
        final both = a + alpha * (1 - a);
        red = (colour.r * a + red * alpha * (1 - a)) / both;
        green = (colour.g * a + green * alpha * (1 - a)) / both;
        blue = (colour.b * a + blue * alpha * (1 - a)) / both;
        alpha = both;
      }

      // The violet light: as the kit's glow, 48u wide.
      const fade = [(.0, 1.0), (.28, .62), (.56, .26), (.8, .07), (1.0, .0)];
      for (var s = 0; s < fade.length - 1; s++) {
        final (from, a) = fade[s];
        final (to, b) = fade[s + 1];
        if (r >= from * 48 && r < to * 48) light(const Color(0xFF5A2BFF), .69 * (a + (b - a) * (r - from * 48) / ((to - from) * 48)));
      }
      for (final pulse in pulses) {
        final at = pulse * 150, strength = .55 * (1 - pulse) * (1 - .6 * _c1AnimeRamp(20, 64, at));
        light(cyan, strength * _c1AnimeRamp(at - 5.1, at - 4.5, r) * (1 - _c1AnimeRamp(at + 4.5, at + 5.1, r)));
      }
      return Color.from(alpha: alpha, red: red, green: green, blue: blue);
    }

    final marks = <double>[0, 13.44, over ? 11 : 19.2, 26.88, over ? 28 : 64, 38.4, 48, far, for (final pulse in pulses) ...[pulse * 150 - 5.1, pulse * 150 - 4.5, pulse * 150 + 4.5, pulse * 150 + 5.1]].where((r) => r >= 0 && r <= far).toList()..sort();
    return Paint()..shader = RadialGradient(colors: [for (final r in marks) voidAt(r)], stops: [for (final r in marks) r / far]).createShader(Rect.fromCircle(center: hit, radius: far * u));
  }

  // The panes of glass, each catching the light a little differently (below the banner only).
  void glass() {
    k.canvas.drawPath(gaps, brush(false));
    for (final (i, tone) in const [Color(0x1F8AB8FF), Color(0x26150A3A)].indexed) {
      k.fill(panes[i], tone.withValues(alpha: tone.a * lines));
    }
  }

  final banner = k.banner;
  if (banner == null) {
    glass();
  } else {
    if (banner.left <= 0 && banner.top <= 0 && banner.right >= k.w) {
      // The usual banner, right across the top: everything under it is one plain rectangle (cheaper to cut to).
      k.canvas.save();
      k.canvas.clipRect(Rect.fromLTRB(-u, banner.bottom, k.w + u, k.h + u), doAntiAlias: false);
      glass();
      k.canvas.restore();
    } else {
      k.backdrop(glass);
    }
    k.canvas.save();
    k.canvas.clipRect(banner, doAntiAlias: false);
    k.canvas.drawPath(gaps, brush(true));
    k.canvas.restore();
  }
  // Its stars, only where no glass is over them.
  final stars = Path(), bright = Path();
  final sky = Random(5);
  for (var i = 0; i < 70; i++) {
    final at = Offset((sky.nextDouble() + t * (i.isEven ? 1 : 2) * .5) % 1 * k.w, sky.nextDouble() * k.h);
    final size = (.25 + .5 * sky.nextDouble()) * u * (.6 + .4 * sin(2 * pi * (t * (2 + i % 3) + sky.nextDouble())));
    var covered = false;
    for (final (box, corners) in shards) {
      if (!box.contains(at)) continue;
      var inside = false;
      for (var e = 0, last = corners.length - 1; e < corners.length; last = e++) {
        final a = corners[e], b = corners[last];
        if ((a.dy > at.dy) != (b.dy > at.dy) && at.dx < a.dx + (b.dx - a.dx) * (at.dy - a.dy) / (b.dy - a.dy)) inside = !inside;
      }
      if (inside) {
        covered = true;
        break;
      }
    }
    if (covered) continue;
    (i % 4 == 0 ? bright : stars).addPolygon([at.translate(0, -size * 1.5), at.translate(size, 0), at.translate(0, size * 1.5), at.translate(-size, 0)], true);
  }
  k.fill(stars, const Color(0xCCB9A8FF));
  k.fill(bright, white);

  // The edges of the shards, lit: at full strength round the hit, over the banner, and fainter further out, where
  // the words are.
  final pen = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = u * .42;
  for (final (path, colour) in [(reds, magenta.withValues(alpha: .75 * lines)), (blues, cyan.withValues(alpha: .9 * lines))]) {
    pen.shader = RadialGradient(colors: [colour, colour, colour.withValues(alpha: colour.a * .4)], stops: const [0, .3, 1]).createShader(Rect.fromCircle(center: hit, radius: 64 * u));
    k.canvas.drawPath(path, pen);
  }
  pen
    ..shader = null
    ..strokeWidth = u * .4
    ..color = white.withValues(alpha: lines);
  k.canvas.drawPath(near, pen);

  // Small shards knocked loose, tumbling away from the hit.
  final loose = Path(), glints = Path();
  k.each(10, 31, (i, dice, life) {
    final a = 2 * pi * dice.nextDouble(), far = (9 + 34 * _c1AnimeOut(life) * (.5 + .5 * dice.nextDouble())) * u;
    final at = hit + Offset.fromDirection(a, far);
    final size = (1.1 + 1.7 * dice.nextDouble()) * u * sin(pi * life), spin = 2 * pi * (life * (i.isEven ? 1.5 : -1) + dice.nextDouble());
    final flat = .35 + .65 * cos(2 * pi * (life * 2 + dice.nextDouble())).abs();
    final corners = [at + Offset.fromDirection(spin, size * 1.5), at + Offset.fromDirection(spin + 2.3, size * flat), at + Offset.fromDirection(spin + 3.9, size * flat)];
    (flat > .9 ? glints : loose).addPolygon(corners, true);
  });
  k.fill(loose, const Color(0xB3261A5E));
  k.canvas.drawPath(
    loose,
    pen
      ..strokeWidth = u * .3
      ..color = cyan,
  );
  k.fill(glints, white);

  // The hit itself: the rift it left, and its flash.
  final flash = 1 - _c1AnimeRamp(0, .1, t), gather = _c1AnimeRamp(.93, 1, t);
  // (A dark of its own under it, and a dark edge round its flare, so it reads on a white banner too.)
  k.glow(hit, 15 * u, const Color(0xD9140838));
  k.glow(hit, (20 + 30 * flash) * u, cyan.withValues(alpha: .35 + .6 * flash));
  k.fill(_c1AnimeBurst(hit, (5.5 + 16 * flash + 1.2 * k.wave(4)) * u * (lines + gather * (1 - lines)), 9, 3, inner: .34, turn: .4 * k.wave(1)), magenta);
  k.fill(_c1AnimeBurst(hit, (4 + 13 * flash + k.wave(4, .2)) * u * (lines + gather * (1 - lines)), 9, 3, inner: .3, turn: .4 * k.wave(1) + .12), white);
  final flare = (7 + 22 * flash + 9 * gather) * u;
  k.fill(_C1.sparklePath(hit, flare * 1.14 + u, pi / 4, .22), const Color(0xFF2A0F6B));
  k.sparkle(hit, flare, white, turn: pi / 4, halo: cyan);
  k.shockwave(hit, 4 * u, 90 * u, t / .16, white, thick: 2 * u);
}

void _c1AnimeVoidshatterFront(_C1 k) {
  final u = k.u;
  const cyan = Color(0xFF4DE8FF), magenta = Color(0xFFFF3DD4), white = Color(0xFFF2FBFF);
  // Shards of glass drifting across, nearest of all: each turns, and flashes when it faces the light.
  final dim = Path(), reds = Path(), blues = Path();
  final flashes = <(Offset, double)>[];
  k.each(5, 71, (i, dice, life) {
    final from = Offset(k.w * (.55 + .5 * dice.nextDouble()), k.h * (.05 + .5 * dice.nextDouble()));
    final at = from + Offset(-k.w * (.5 + .4 * dice.nextDouble()), k.h * (.3 + .3 * dice.nextDouble())) * life;
    final size = (2.6 + 2.4 * dice.nextDouble()) * u * min(1.0, 5 * sin(pi * life)), spin = 2 * pi * (life * (i.isEven ? .7 : -.6) + dice.nextDouble());
    final face = cos(2 * pi * (life * 1.5 + dice.nextDouble())), flat = .25 + .75 * face.abs();
    final corners = [at + Offset.fromDirection(spin, size * 1.6), at + Offset.fromDirection(spin + 2.2, size * flat), at + Offset.fromDirection(spin + 3.3, size * .5 * flat), at + Offset.fromDirection(spin + 4.2, size * flat)];
    final lit = _c1AnimeRamp(.86, 1, face);
    if (lit > 0) {
      k.fill(Path()..addPolygon(corners, true), Color.lerp(const Color(0x66301E7A), white, lit)!);
      flashes.add((corners[0], lit));
    } else {
      dim.addPolygon(corners, true);
    }
    reds.addPolygon([for (final p in corners) p.translate(u * .25, u * .15)], true);
    blues.addPolygon([for (final p in corners) p.translate(-u * .25, -u * .15)], true);
  });
  k.fill(dim, const Color(0x66301E7A));
  final pen = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = u * .3
    ..color = magenta.withValues(alpha: .8);
  k.canvas.drawPath(reds, pen);
  k.canvas.drawPath(blues, pen..color = cyan);
  for (final (at, lit) in flashes) {
    k.sparkle(at, 3.4 * u * lit, white, halo: cyan);
  }
}

// ---- Spirit burst ----
// A golden power-up: a sphere of energy over the banner charges (light streams into it, it swells, it tightens),
// then bursts in rings; an aura of gold-white blades streams up both sides of the card, rocks float up off the
// ground, and the ground is lit from below by shafts of light. In front: gold sparks rising fast, and the ring of
// each burst passing over the card.

/// The aura up one side of the card ([right]: the right one): blades of light streaming upwards, [reach] wide, each
/// a long curve out to a point with a cut back under it. [band] 1 for the outline, less for the bands inside.
Path _c1AnimeBladeWall(_C1 k, bool right, double reach, double band, int seed, {int speed = 4}) {
  final u = k.u;
  final random = Random(seed);
  final count = max(4, (k.h / (15 * u)).round()), step = (k.h + 30 * u) / count;
  final path = Path();
  double x(double out) => right ? k.w - out : out;
  path.addRect(Rect.fromLTRB(x(0) - (right ? 0 : 2 * u), -2 * u, x(0) + (right ? 2 * u : 0), k.h + 2 * u));
  for (var i = 0; i < count * 2; i++) {
    final big = i.isEven;
    final phase = random.nextDouble(), size = random.nextDouble();
    final place = ((i / 2 + speed * k.t * (big ? 1 : 2) + phase * .3) % count) / count;
    final long = step * (big ? 2.1 : 1.3) * (.8 + .4 * size);
    final foot = k.h + 15 * u - (k.h + 30 * u) * (1 - place), tip = foot - long;
    // Wider low down, where the aura is strongest, and thinning out to nothing where the person's banner begins.
    final wide = reach * band * (big ? 1 : .6) * (.6 + .4 * size) * (.55 + .45 * place) * (.86 + .14 * sin(2 * pi * (k.t * 5 + phase))) * (k.banner == null ? 1 : _c1AnimeRamp(k.banner!.bottom, k.banner!.bottom + 34 * u, tip));
    final bed = reach * .16 * band;
    path
      ..moveTo(x(-u), foot)
      ..lineTo(x(bed), foot)
      ..cubicTo(x(bed + wide * .5), foot - long * .3, x(wide * .95), tip + long * .32, x(wide), tip)
      ..quadraticBezierTo(x(wide * .55), tip + long * .2, x(bed), tip + long * .34)
      ..lineTo(x(-u), tip + long * .34)
      ..close();
  }
  return path;
}

void _c1AnimeSpiritburst(_C1 k) {
  final u = k.u;
  const white = Color(0xFFFFFDF0), pale = Color(0xFFFFEE9A), gold = Color(0xFFFFC21A), amber = Color(0xFFF07A0A), dark = Color(0xFF2A1604);
  final orb = Offset(73 * u, 17 * u);
  // The loop, twice: it charges, tightens, bursts, and the next one starts to gather.
  final beat = k.loop(2), charge = _c1AnimeRamp(0, .7, beat), tight = _c1AnimeRamp(.62, .7, beat), burst = _c1AnimeRamp(.7, 1, beat);
  final surge = beat < .7 ? .25 * charge : 1 - .75 * burst;

  // The light: gold over the banner, and the ground lit from below.
  k.shade(const [Color(0xD9120A02), Color(0x80120A02), Color(0x00120A02)], area: Rect.fromLTRB(0, 0, k.w, 60 * u));
  k.glow(orb, (30 + 12 * surge) * u, gold.withValues(alpha: .34 + .3 * surge));
  k.shade([const Color(0x00FFC21A), gold.withValues(alpha: .2 + .1 * surge), pale.withValues(alpha: .55 + .2 * surge)], area: Rect.fromLTRB(0, k.h - 44 * u, k.w, k.h), stops: const [0, .78, 1]);
  // Shafts of light standing up out of the ground.
  for (final (x, wide, tall, phase) in const [(14.0, 9.0, 74.0, .0), (33.0, 5.0, 52.0, .37), (52.0, 11.0, 88.0, .71), (70.0, 6.0, 60.0, .19), (88.0, 9.0, 80.0, .55)]) {
    final top = k.h - tall * u * (.86 + .14 * k.wave(2, phase)), half = wide * u / 2;
    final shaft = Path()..addPolygon([Offset(x * u - half, k.h), Offset(x * u - half * .5, top), Offset(x * u + half * .5, top), Offset(x * u + half, k.h)], true);
    k.canvas.drawPath(shaft, Paint()..shader = LinearGradient(begin: Alignment.bottomCenter, end: Alignment.topCenter, colors: [pale.withValues(alpha: .34 + .12 * surge), pale.withValues(alpha: 0)]).createShader(Rect.fromLTRB(0, top, k.w, k.h)));
  }

  // The aura up both sides (it stays under the person's banner).
  k.backdrop(() {
    for (final right in const [false, true]) {
      final reach = (15 + 5 * surge) * u, seed = right ? 14 : 6;
      k.fill(_c1AnimeBladeWall(k, right, reach * 1.35, 1, seed), amber.withValues(alpha: .3));
      for (final (band, color) in const [(1.0, amber), (.76, gold), (.5, pale), (.24, white)]) {
        k.fill(_c1AnimeBladeWall(k, right, reach, band, seed), color);
      }
    }
  });

  // Rocks floating up off the ground, lit from below.
  final rocks = [Path(), Path(), Path()];
  k.each(10, 9, (i, dice, life) {
    final near = dice.nextDouble();
    final x = k.w * (.1 + .8 * dice.nextDouble()) + 1.5 * u * sin(2 * pi * (life * 2 + i));
    final rise = (life + .12 * sin(pi * life)) * (22 + 46 * near) * u;
    final size = (1.3 + 2.6 * near) * u * min(1.0, min(life * 8, (1 - life) * 4));
    _c1AnimeRock(rocks, Offset(x, k.h + 2 * u - rise), size, 2 * pi * (dice.nextDouble() + life * (i.isEven ? .4 : -.3)) + pi, i);
  });
  k.fill(rocks[0], const Color(0xFF7A4A12));
  k.fill(rocks[1], dark);
  k.fill(rocks[2], pale);

  // Light streaming into the sphere while it charges.
  final streams = Path();
  k.each(18, 4, (i, dice, life) {
    final a = 2 * pi * dice.nextDouble(), pull = life * life;
    final far = (40 - 34 * pull) * u, long = (4 + 9 * pull) * u;
    _c1AnimeStreak(streams, orb + Offset.fromDirection(a, far + long), orb + Offset.fromDirection(a, far), (.5 + .9 * dice.nextDouble()) * u * sin(pi * life));
  }, speed: 3);
  k.fill(streams, pale.withValues(alpha: .85 * (beat < .7 ? min(1.0, beat * 8) : 1 - min(1.0, burst * 5))));
  k.speedLines(orb, 16 * u, 46 * u, 30, 7, pale.withValues(alpha: .18 * (beat < .7 ? 1 : burst * burst)), spin: 2 * pi * k.loop(1));
  // Thrown outwards ahead of the rings when it bursts.
  if (beat >= .7) k.speedLines(orb, (10 + 52 * _c1AnimeOut(burst)) * u, (22 + 62 * _c1AnimeOut(burst)) * u, 26, 9, white.withValues(alpha: .75 * pow(1 - burst, 2)), thick: .9);

  // The rings of the burst.
  if (beat >= .7) {
    k.shockwave(orb, 6 * u, 60 * u, burst, white, thick: 3 * u);
    k.shockwave(orb, 4 * u, 44 * u, burst * 1.25 - .2, gold, thick: 2.2 * u, squash: .34);
    k.canvas.save();
    k.canvas.translate(orb.dx, orb.dy);
    k.canvas.rotate(-.9);
    k.shockwave(Offset.zero, 4 * u, 50 * u, burst * 1.2 - .1, pale, thick: 2 * u, squash: .22);
    k.canvas.restore();
  }
  // The sphere: it swells as it charges, tightens just before it bursts, and the next gathers as the rings go out.
  final r = (beat < .7 ? (3.2 + 5.6 * _c1AnimeOut(charge)) * (1 - .22 * tight) : 3.2 * burst + 15 * (1 - _c1AnimeRamp(0, .12, burst)) * _c1AnimeRamp(0, .03, burst)) * u * (1 + .04 * k.wave(9));
  // (A dark of its own behind it, and a dark edge to it and its arcs: on a white banner gold alone is lost.)
  const burnt = Color(0xFF8A3200);
  k.glow(orb, r * 4.4 + 4 * u, const Color(0xC72A1604));
  k.glow(orb, r * 3.4, gold.withValues(alpha: .8));
  for (var i = 0; i < 2; i++) {
    final turn = 2 * pi * (k.loop(3) + i / 2);
    k.fill(_c1AnimeCrescent(orb, r * 1.96, turn - .06, 2.42, r * .74, lead: .7), burnt);
    k.fill(_c1AnimeCrescent(orb, r * 1.9, turn, 2.3, r * .5, lead: .7), gold);
    k.fill(_c1AnimeCrescent(orb, r * 1.9, turn + .5, 1.6, r * .22, lead: .7), white);
  }
  k.disc(orb, r * 1.3, burnt);
  k.disc(orb, r * 1.16, amber);
  k.disc(orb, r, gold);
  k.disc(orb + Offset(-r * .1, -r * .12), r * .76, pale);
  k.disc(orb + Offset(-r * .16, -r * .2), r * .46, white);
  k.sparkle(orb, r * (1.5 + .5 * tight + 1.6 * (beat >= .7 ? 1 - burst : 0)), white, turn: pi / 4 + .3 * k.wave(2), halo: gold);
}

void _c1AnimeSpiritburstFront(_C1 k) {
  final u = k.u;
  const white = Color(0xFFFFFDF0), gold = Color(0xFFFFC21A);
  final orb = Offset(73 * u, 17 * u);
  // The ring of each burst, thin by the time it passes over the words.
  final beat = k.loop(2);
  k.shockwave(orb, 30 * u, k.size.longestSide * 1.1, (beat - .74) / .26, const Color(0xB3FFEE9A), thick: .9 * u);
  // Sparks streaming up, fastest at the edges.
  final glow = Path(), hot = Path();
  k.each(16, 61, (i, dice, life) {
    final edge = dice.nextDouble() * dice.nextDouble() * 30 * u;
    final x = (i.isEven ? edge : k.w - edge) + 1.2 * u * sin(2 * pi * (life * 3 + i));
    final at = Offset(x, k.h * (1.05 - 1.15 * life)), long = (2.5 + 4 * dice.nextDouble()) * u, wide = (.45 + .5 * dice.nextDouble()) * u * sin(pi * life);
    _c1AnimeStreak(glow, at.translate(0, long), at, wide * 1.8);
    _c1AnimeStreak(hot, at.translate(0, long * .6), at, wide * .8);
  }, speed: 3);
  k.fill(glow, gold.withValues(alpha: .7));
  k.fill(hot, white);
}

// ---- Wind cutter ----
// Blades of wind: crescents of air (a white edge, a teal body, a dark rim) wind in round an eye over the banner,
// long tapered ribbons of wind curve across the card towards it behind the words, and leaves and dust ride them.
// In front: a few leaves whipping past and a thin white streak.

/// Where the wind is, [along] (0 far out, 1 at the eye) the spiral that starts [turn] round the eye and [far] out.
Offset _c1AnimeWindAt(Offset eye, double turn, double far, double along) => eye + Offset.fromDirection(turn - 2.6 * along, far * pow(max(0.0, 1 - along), 1.35).toDouble() + far * .03);

/// A leaf at [c] pointing [angle], [size] long: two tones and a stalk.
void _c1AnimeLeaf(_C1 k, Offset c, double angle, double size, Color light, Color shade) {
  final base = c - Offset.fromDirection(angle, size / 2);
  k.fill(_C1.petalPath(base, angle, size, size * .46), light);
  k.fill(_C1.petalPath(base, angle + .2, size * .93, size * .24), shade);
  k.line(base - Offset.fromDirection(angle, size * .22), base + Offset.fromDirection(angle, size * .5), shade, size * .06);
}

/// A ribbon of wind along the spiral that starts [turn] round [eye] and [reach] out, from [tail] to [head] of the
/// way in: a hair at its tail, [wide] near its head. Its body and, a third as wide along one side, its bright edge.
(Path, Path)? _c1AnimeWindRibbon(Offset eye, double turn, double reach, double tail, double head, double wide) {
  final left = <Offset>[], right = <Offset>[], edge = <Offset>[];
  const steps = 22;
  for (var j = 0; j <= steps; j++) {
    final f = j / steps, along = tail + (head - tail) * f;
    if (along < 0 || along > 1) continue;
    final at = _c1AnimeWindAt(eye, turn, reach, along), next = _c1AnimeWindAt(eye, turn, reach, along + .01);
    final d = next - at, n = Offset(-d.dy, d.dx) / max(d.distance, 1e-6);
    // Thinner as it nears the eye.
    final half = wide * pow(f, .8) * pow(1 - f, .35) * 1.5 * (1 - .75 * along);
    left.add(at + n * half);
    right.add(at - n * half);
    edge.add(at + n * half * .35);
  }
  if (left.length < 3) return null;
  return (Path()..addPolygon([...left, ...right.reversed], true), Path()..addPolygon([...left, ...edge.reversed], true));
}

void _c1AnimeWindcutter(_C1 k) {
  final u = k.u;
  const white = Color(0xFFF2FFFC), mint = Color(0xFF9CF5E4), teal = Color(0xFF1FC7B4), deep = Color(0xFF0A5C63);
  final eye = Offset(72 * u, 18 * u), far = k.size.longestSide;
  // The air over the banner, and the light of the eye.
  k.shade(const [Color(0xD9031418), Color(0x73031418), Color(0x00031418)], area: Rect.fromLTRB(0, 0, k.w, 60 * u));
  k.glow(eye, 36 * u, const Color(0x661FC7B4));
  k.backdrop(() => k.speedLines(eye, 30 * u, far * 1.2, 34, 3, const Color(0x0F9CF5E4), spin: -2 * pi * k.loop(1), thick: 1.5));

  // Great slow sweeps of air behind everything, then the ribbons of wind curving across the card into the eye:
  // far ones faint, near ones with a white edge.
  for (var i = 0; i < 4; i++) {
    final dice = Random(60 + i);
    final life = k.loop(1, i / 4 + .1 * dice.nextDouble()), head = life * 1.7;
    final ribbon = _c1AnimeWindRibbon(eye, 2 * pi * (i / 4 + .2 * dice.nextDouble()), far * (1 + .4 * dice.nextDouble()), head - .7, head, (7 + 5 * dice.nextDouble()) * u);
    if (ribbon != null) k.fill(ribbon.$1, const Color(0x1A3FE0CC));
  }
  for (var i = 0; i < 9; i++) {
    final dice = Random(20 + i);
    final turn = 2 * pi * dice.nextDouble(), reach = far * (.7 + .55 * dice.nextDouble());
    final life = k.loop(i.isEven ? 1 : 2, dice.nextDouble()), head = life * 1.5;
    final ribbon = _c1AnimeWindRibbon(eye, turn, reach, head - .42 - .2 * dice.nextDouble(), head, (1.2 + 2.4 * dice.nextDouble()) * u);
    if (ribbon == null) continue;
    final nearer = i >= 4;
    // Bright over the banner, calmer behind the words.
    for (final (top, bottom, strength) in const [(-10.0, 44.0, 1.0), (44.0, 1000.0, .5)]) {
      k.canvas.save();
      k.canvas.clipRect(Rect.fromLTRB(0, top * u, k.w, bottom * u));
      k.fill(ribbon.$1, (nearer ? mint : teal).withValues(alpha: (nearer ? .5 : .36) * strength));
      k.fill(ribbon.$2, white.withValues(alpha: (nearer ? .8 : .3) * strength));
      k.canvas.restore();
    }
  }

  // Dust and leaves carried along the same wind.
  final dust = Path();
  k.each(24, 8, (i, dice, life) {
    final turn = 2 * pi * dice.nextDouble(), reach = far * (.5 + .6 * dice.nextDouble());
    final at = _c1AnimeWindAt(eye, turn, reach, life), behind = _c1AnimeWindAt(eye, turn, reach, life - .02);
    _c1AnimeStreak(dust, behind, at, (.35 + .6 * dice.nextDouble()) * u * sin(pi * life));
  });
  k.fill(dust, const Color(0xB3C8FFF2));
  k.each(10, 15, (i, dice, life) {
    final turn = 2 * pi * dice.nextDouble(), reach = far * (.55 + .5 * dice.nextDouble());
    final at = _c1AnimeWindAt(eye, turn, reach, life * .93), next = _c1AnimeWindAt(eye, turn, reach, life * .93 + .01);
    final size = (3.4 + 3 * dice.nextDouble()) * u * min(1.0, 6 * life) * (1 - pow(life, 4));
    _c1AnimeLeaf(k, at, (next - at).direction + 1.2 * sin(2 * pi * (life * 5 + dice.nextDouble())), size, i % 3 == 0 ? const Color(0xFFD9F27A) : const Color(0xFF6BE08C), i % 3 == 0 ? const Color(0xFF8FB32E) : const Color(0xFF1F9A5C));
  });

  // The blades: crescents of air winding in round the eye along one spiral, each thinner and quicker as it closes.
  const blades = 5;
  for (var i = 0; i < blades; i++) {
    final life = k.loop(2, i / blades), close = _c1AnimeOut(life) * .5 + life * .5;
    final r = (31 - 25 * close) * u, turn = -2 * pi * 2 * life;
    final thick = (7.4 - 4.2 * close) * u * min(1.0, min(life * 6, (1 - life) * 5)), sweep = -(2.3 - .5 * close);
    if (thick <= .1) continue;
    // The air it drags behind it.
    k.fill(_c1AnimeCrescent(eye, r - 1.4 * u, turn + .5, sweep * .9, thick * 1.25, teeth: 4), teal.withValues(alpha: .28));
    k.fill(_c1AnimeCrescent(eye, r + u * .7, turn + .04, sweep * 1.03, thick + u * 1.5, teeth: 3, grow: u * .4), deep);
    k.fill(_c1AnimeCrescent(eye, r, turn, sweep, thick, teeth: 3), teal);
    k.fill(_c1AnimeCrescent(eye, r, turn + sweep * .14, sweep * .86, thick * .56, lead: .68), mint);
    k.fill(_c1AnimeCrescent(eye, r, turn + sweep * .3, sweep * .7, thick * .26, lead: .74), white);
  }
  // The eye of it: a knot of light (in a dark of its own, so it reads on a white banner), two quick wisps turning
  // round it.
  k.glow(eye, 10 * u, const Color(0xE6063A40));
  for (var i = 0; i < 2; i++) {
    final turn = -2 * pi * (k.loop(4) + i / 2);
    k.fill(_c1AnimeCrescent(eye, 4.9 * u, turn + .08, -2.56, 2.5 * u), deep);
    k.fill(_c1AnimeCrescent(eye, 4.6 * u, turn, -2.4, 1.7 * u), mint);
  }
  k.glow(eye, 7 * u, white.withValues(alpha: .9));
  final glint = (5 + 1.4 * k.pulse(4)) * u, tilt = pi / 4 + .4 * k.wave(2);
  k.fill(_C1.sparklePath(eye, glint * 1.16 + .7 * u, tilt, .2), deep);
  k.disc(eye, (1.5 + .3 * k.wave(6)) * u, white);
  k.fill(_C1.sparklePath(eye, glint, tilt, .12), white);
}

void _c1AnimeWindcutterFront(_C1 k) {
  final u = k.u;
  // Leaves whipping past, nearest of all, each with the streak of its speed.
  k.each(3, 91, (i, dice, life) {
    if (life > .5) return;
    final p = life / .5;
    final from = Offset(-8 * u, k.h * (.35 + .6 * dice.nextDouble())), to = Offset(k.w + 8 * u, k.h * (.02 + .5 * dice.nextDouble()));
    final at = Offset.lerp(from, to, p)! + Offset(0, -14 * u * sin(pi * p));
    final way = (to - from).direction - .5 * cos(pi * p);
    final streak = Path();
    _c1AnimeStreak(streak, at - Offset.fromDirection(way, 15 * u), at, u * 1.1);
    k.fill(streak, const Color(0x59F2FFFC));
    _c1AnimeLeaf(k, at, way + 1.4 * sin(2 * pi * (p * 3 + dice.nextDouble())), (5.5 + 2.5 * dice.nextDouble()) * u, i == 1 ? const Color(0xFFD9F27A) : const Color(0xFF6BE08C), i == 1 ? const Color(0xFF8FB32E) : const Color(0xFF1F9A5C));
  });
  // Dust on the same wind, always passing.
  final dust = Path();
  k.each(7, 95, (i, dice, life) {
    final edge = dice.nextDouble() * dice.nextDouble() * .3;
    final at = Offset(k.w * (1.2 * life - .1), k.h * ((i.isEven ? edge : 1 - edge) - .12 * life));
    _c1AnimeStreak(dust, at.translate(-(2 + 3 * dice.nextDouble()) * u, .6 * u), at, (.4 + .5 * dice.nextDouble()) * u * sin(pi * life));
  }, speed: 2);
  k.fill(dust, const Color(0xCCC8FFF2));
  // A streak of wind crossing a corner.
  final streak = Path();
  for (final (phase, x0, y0, x1, y1) in const [(.15, -.1, .93, .55, 1.01), (.65, .5, -.01, 1.1, .1)]) {
    final life = k.loop(1, phase);
    if (life > .12) continue;
    final p = life / .12, head = _c1AnimeOut(p), tail = p * p;
    _c1AnimeStreak(streak, Offset(k.w * (x0 + (x1 - x0) * tail), k.h * (y0 + (y1 - y0) * tail)), Offset(k.w * (x0 + (x1 - x0) * head), k.h * (y0 + (y1 - y0) * head)), u * .8);
  }
  k.fill(streak, const Color(0xD9F2FFFC));
}

// ---- Comet ----
// (The style's name is the owner's to change; the scene is a great comet.) A comet's head over the banner, white-hot
// in an ice-blue coma, with two tails streaming off it across the card in hard bands: a straight narrow tail of blue
// gas, and a broad one of dust, peach and rose, curving away down the card behind the words. Crisp stars, a far
// planet's crescent low on the left. In front: meteors streaking past the right edge and along the bottom.

void _c1AnimeComet(_C1 k) {
  final u = k.u, t = k.t;
  const white = Color(0xFFFFFFFF), ice = Color(0xFFBFF2FF), blue = Color(0xFF4AA8FF), deep = Color(0xFF2B4FD8), navy = Color(0xFF1B2A7A);
  const cream = Color(0xFFFFE9C4), peach = Color(0xFFFFB48A);
  final head = Offset(77 * u, 14 * u);

  // The sky (under the person's banner only): stars that twinkle, a few of them with points.
  final stars = Path();
  final sky = Random(7);
  for (var i = 0; i < 18; i++) {
    final at = Offset(k.w * sky.nextDouble(), k.h * sky.nextDouble());
    final size = (.3 + .45 * sky.nextDouble()) * u * (.65 + .35 * sin(2 * pi * (t * (2 + i % 3) + sky.nextDouble())));
    i % 5 == 0 ? stars.addPath(_C1.sparklePath(at, size * 3.4, 0, .14), Offset.zero) : stars.addPolygon([at.translate(0, -size * 1.5), at.translate(size, 0), at.translate(0, size * 1.5), at.translate(-size, 0)], true);
  }
  k.backdrop(() => k.fill(stars, const Color(0xE6E4E8FF)));
  // A far planet low on the left, lit along the side that faces the comet.
  final planet = Offset(4 * u, k.h + 3 * u), size = 14 * u;
  k.disc(planet, size, const Color(0xFF1C1A52));
  k.ring(planet, size + u * .2, const Color(0x596A68D8), u * .45);
  k.fill(_c1AnimeCrescent(planet, size, -1.9, 2.1, size * .3), const Color(0xFF8480E0));
  k.fill(_c1AnimeCrescent(planet, size, -1.5, 1.3, size * .1), const Color(0xFFE6E4FF));

  // A tail: a ribbon from the head along a curve, opening out and then thinning to a point, its edges rippling away
  // from the head. Each band of it is narrower and shorter than the one round it.
  Path tail(Offset bend, Offset end, double wide, double band, double share, int ripples, double phase) {
    const steps = 26;
    final left = <Offset>[], right = <Offset>[];
    for (var j = 0; j <= steps; j++) {
      final g = j / steps, f = g * share;
      final a = Offset.lerp(head, bend, f)!, b = Offset.lerp(bend, end, f)!, at = Offset.lerp(a, b, f)!;
      final d = b - a, n = Offset(-d.dy, d.dx) / max(d.distance, 1e-6);
      final half = (3.6 * u * (1 - f) + wide * pow(f, .62).toDouble()) * band * pow(1 - g, .62).toDouble();
      left.add(at + n * (half * (1 + .16 * sin(2 * pi * (ripples * f - 3 * t + phase)))));
      right.add(at - n * (half * (1 + .16 * sin(2 * pi * (ripples * f - 2 * t + phase + .37)))));
    }
    return Path()..addPolygon([...left, ...right.reversed], true);
  }

  // The tail of dust: broad where it leaves the head, parting into three streamers that curve away down the card.
  final dustBend = Offset(50 * u, 23 * u), dustEnd = Offset(24 * u, 100 * u);
  for (final (band, share, color) in const [(1.0, 1.0, Color(0x8C6A3A8E)), (.76, .62, Color(0xCCD9628F)), (.5, .42, peach), (.26, .26, cream)]) {
    final dust = Path();
    for (final (bx, by, ex, ey, wide, phase) in const [(46.0, 20.0, 4.0, 84.0, 8.0, .0), (50.0, 23.0, 24.0, 100.0, 10.0, .3), (56.0, 27.0, 47.0, 92.0, 7.0, .6)]) {
      dust.addPath(tail(Offset(bx * u, by * u), Offset(ex * u, ey * u), wide * u, band, share, 4, phase), Offset.zero);
    }
    k.fill(dust, color);
  }
  // The tail of gas: narrow and straight.
  final gasBend = Offset(40 * u, 27 * u), gasEnd = Offset(2 * u, 40 * u);
  for (final (band, share, color) in const [(1.0, 1.0, Color(0xB31B2A7A)), (.72, .8, deep), (.44, .56, blue), (.2, .32, ice)]) {
    k.fill(tail(gasBend, gasEnd, 4.6 * u, band, share, 6, .5), color);
  }
  // Grains streaming down the dust, and chunks of ice breaking off the head.
  final grains = Path();
  k.each(14, 4, (i, dice, life) {
    final f = .08 + .8 * life, across = (dice.nextDouble() - .5) * 2;
    final a = Offset.lerp(head, dustBend, f)!, b = Offset.lerp(dustBend, dustEnd, f)!, at = Offset.lerp(a, b, f)!;
    final d = (b - a) / max((b - a).distance, 1e-6), n = Offset(-d.dy, d.dx);
    final p = at + n * (across * 12 * u * pow(f, .62) * (1 - f));
    _c1AnimeStreak(grains, p - d * ((2 + 4 * dice.nextDouble()) * u), p, (.4 + .5 * dice.nextDouble()) * u * sin(pi * life));
  }, speed: 2);
  k.fill(grains, const Color(0xCCFFF4DC));
  final rocks = [Path(), Path(), Path()];
  k.each(5, 21, (i, dice, life) {
    final way = Offset.fromDirection(2.45 + .7 * (dice.nextDouble() - .5));
    final at = head + way * ((5 + 34 * life) * u) + Offset(0, 5 * u * life * life);
    _c1AnimeRock(rocks, at, (.9 + 1.2 * dice.nextDouble()) * u * (1 - life), 2 * pi * (life * (i.isEven ? 2 : -1.5) + dice.nextDouble()), i);
  });
  k.fill(rocks[0], white);
  k.fill(rocks[1], blue);
  k.fill(rocks[2], navy);

  // The head: a dark of its own behind it (so it reads on a white banner), its light, the coma in bands, the shock
  // it pushes ahead of it and the glint of its heart.
  final way = (head - gasBend).direction, ahead = Offset.fromDirection(way);
  final throb = k.wave(4);
  k.glow(head, 17 * u, const Color(0xC00A0A3C));
  k.glow(head, (15 + 2 * throb) * u, const Color(0x994AA8FF));
  for (final (r, lead, color) in const [(6.2, .0, navy), (5.3, .2, deep), (4.2, .55, blue), (3.0, .9, ice)]) {
    final coma = Path();
    _c1AnimeDrop(coma, head + ahead * (lead * u), way, r * u, 2.3);
    k.fill(coma, color);
  }
  k.fill(_c1AnimeCrescent(head, (8.6 + .5 * throb) * u, way - 1.25, 2.5, 1.5 * u), blue);
  k.fill(_c1AnimeCrescent(head, (8.6 + .5 * throb) * u, way - .85, 1.7, .7 * u), white);
  k.disc(head + ahead * (1.1 * u), 1.9 * u, white);
  k.fill(_C1.sparklePath(head + ahead * (1.1 * u), (5.4 + 1.5 * k.pulse(2)) * u, way + .5 * k.wave(1), .12), white);
}

void _c1AnimeCometFront(_C1 k) {
  final u = k.u;
  // Meteors, nearest of all and quick: down past the right edge, and low along the bottom. A white head, a tail
  // of two tones.
  final tails = Path(), hot = Path(), heads = Path();
  k.each(4, 83, (i, dice, life) {
    const quick = .28;
    if (life > quick) return;
    final p = life / quick, low = i.isOdd;
    final from = low ? Offset(k.w * (.75 + .4 * dice.nextDouble()), k.h - (2 + 6 * dice.nextDouble()) * u) : Offset(k.w + 3 * u, k.h * (.18 + .4 * dice.nextDouble()));
    final way = Offset.fromDirection(low ? 3.05 + .08 * dice.nextDouble() : 1.9 + .18 * dice.nextDouble());
    final at = from + way * ((low ? 84 : 62) * u * p);
    final long = (11 + 7 * dice.nextDouble()) * u * min(1.0, 4 * p), wide = (1 + .6 * dice.nextDouble()) * u * min(1.0, (1 - p) * 5);
    _c1AnimeStreak(tails, at - way * long, at, wide);
    _c1AnimeStreak(hot, at - way * (long * .55), at, wide * .62);
    heads.addOval(Rect.fromCircle(center: at, radius: wide * .5));
  });
  k.fill(tails, const Color(0xD92B4FD8));
  k.fill(hot, const Color(0xFFBFF2FF));
  k.fill(heads, const Color(0xFFFFFFFF));
  // Dust of the same shower, always falling past the edge.
  final dust = Path();
  k.each(7, 95, (i, dice, life) {
    final edge = dice.nextDouble() * dice.nextDouble() * 14 * u;
    final at = Offset(k.w - edge - 16 * u * life, k.h * (1.25 * life - .12));
    _c1AnimeStreak(dust, at.translate(1.1 * u, -2.8 * u), at, (.35 + .4 * dice.nextDouble()) * u * sin(pi * life));
  }, speed: 2);
  k.fill(dust, const Color(0xB3BFF2FF));
}
