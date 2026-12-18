part of 'card_styles.dart';

// Batch claude-1 (private, see card_upcoming_claude1.dart): casino, arcade, sport and city.

const _c1PlayStyles = <CardStyle>[
  CardStyle('claude1-high-roller', 'High roller', colors: [Color(0xFF0E4A30), Color(0xFF07291C), Color(0xFF020F0A)], decor: CardDecor.highroller),
  CardStyle('claude1-vegas-nights', 'Vegas nights', colors: [Color(0xFF2A0E3A), Color(0xFF160822), Color(0xFF07030D)], decor: CardDecor.vegas),
  CardStyle('claude1-gold-rush', 'Gold rush', colors: [Color(0xFF3A2A0A), Color(0xFF1E1608), Color(0xFF0A0704)], decor: CardDecor.goldrush),
  CardStyle('claude1-ace-high', 'Ace high', colors: [Color(0xFF1A1A20), Color(0xFF0F0F13), Color(0xFF060607)], frame: [Color(0xFFE8C06A), Color(0xFF6E5420), Color(0xFFFFF0C0), Color(0xFF6E5420)], turning: true, decor: CardDecor.acehigh),
  CardStyle('claude1-arcade', 'Arcade', colors: [Color(0xFF1E1A4A), Color(0xFF100E2C), Color(0xFF050412)], frame: [Color(0xFF4A3AB8), Color(0xFF140C2A), Color(0xFFFFC83C)], edge: FrameKind.pixel, decor: CardDecor.arcade),
  CardStyle('claude1-turbo', 'Turbo', colors: [Color(0xFF2A1010), Color(0xFF160A0C), Color(0xFF070405)], decor: CardDecor.turbo),
  CardStyle('claude1-champion', 'Champion', colors: [Color(0xFF1C2448), Color(0xFF10142C), Color(0xFF050712)], decor: CardDecor.champion),
  CardStyle('claude1-drop-zone', 'Drop zone', colors: [Color(0xFF1E4A6A), Color(0xFF123050), Color(0xFF061426)], decor: CardDecor.dropzone),
  CardStyle('claude1-neon-city', 'Neon city', colors: [Color(0xFF1C1040), Color(0xFF0E0A26), Color(0xFF04030E)], decor: CardDecor.neoncity),
  CardStyle('claude1-club-night', 'Club night', colors: [Color(0xFF220A3A), Color(0xFF120622), Color(0xFF06020E)], decor: CardDecor.clubnight),
];

const _c1PlayEffects = <CardDecor, _C1Effect>{
  CardDecor.highroller: _C1Effect('High roller', _c1PlayHighroller, _c1PlayHighrollerFront),
  CardDecor.vegas: _C1Effect('Vegas nights', _c1PlayVegas, _c1PlayVegasFront),
  CardDecor.goldrush: _C1Effect('Gold rush', _c1PlayGoldrush, _c1PlayGoldrushFront),
  CardDecor.acehigh: _C1Effect('Ace high', _c1PlayAcehigh, _c1PlayAcehighFront),
  CardDecor.arcade: _C1Effect('Arcade', _c1PlayArcade, _c1PlayArcadeFront),
  CardDecor.turbo: _C1Effect('Turbo', _c1PlayTurbo, _c1PlayTurboFront),
  CardDecor.champion: _C1Effect('Champion', _c1PlayChampion, _c1PlayChampionFront),
  CardDecor.dropzone: _C1Effect('Drop zone', _c1PlayDropzone, _c1PlayDropzoneFront),
  CardDecor.neoncity: _C1Effect('Neon city', _c1PlayNeoncity, _c1PlayNeoncityFront),
  CardDecor.clubnight: _C1Effect('Club night', _c1PlayClubnight, _c1PlayClubnightFront),
};

// ---- Shared by this group ----

/// Fast, then settling (an ease-out).
double _c1PlayEase(double x) => 1 - pow(1 - x.clamp(0, 1), 3).toDouble();

/// Slow, fast, slow.
double _c1PlaySmooth(double x) {
  final v = x.clamp(0.0, 1.0);
  return v * v * (3 - 2 * v);
}

/// The scene's own colour over the banner, fading out below it, so the scene's palette holds on any banner.
void _c1PlayWash(_C1 k, Color color, {double to = 46}) =>
    k.shade([color, color, color.withValues(alpha: 0)], area: Rect.fromLTRB(0, 0, k.w, to * k.u), stops: const [0, .77, 1]);

/// A disc with a thickness (a chip, a coin), [r] across, turned by [spin] round an axis lying in the card ([axis]: 0
/// upright, so it narrows sideways). [face] draws the side that shows, centred on zero, [r] in radius; the rim gets
/// [bands] stripes in [band].
void _c1PlayDisc(_C1 k, Offset c, double r, double spin, double axis, double thick, Color edge, Color band, void Function(double r, bool heads) face, {int bands = 0}) {
  final canvas = k.canvas;
  final cs = cos(spin), sn = sin(spin);
  final half = r * max(cs.abs(), .02);
  final dir = (cs >= 0 ? 1.0 : -1.0) * (sn >= 0 ? 1.0 : -1.0);
  final fx = dir * thick / 2 * sn.abs();
  canvas.save();
  canvas.translate(c.dx, c.dy);
  canvas.rotate(axis);
  k.fill(
    Path()
      ..addOval(Rect.fromCenter(center: Offset(-fx, 0), width: half * 2, height: r * 2))
      ..addRect(Rect.fromLTRB(min(-fx, fx), -r, max(-fx, fx), r)),
    edge,
  );
  if (bands > 0 && fx.abs() > r * .02) {
    final marks = Path();
    for (var i = 0; i < bands; i++) {
      final y1 = r * sin(-pi / 2 + pi * (i + .22) / bands), y2 = r * sin(-pi / 2 + pi * (i + .72) / bands);
      final e1 = -dir * half * sqrt(max(0, 1 - y1 * y1 / (r * r))), e2 = -dir * half * sqrt(max(0, 1 - y2 * y2 / (r * r)));
      marks
        ..moveTo(-fx + e1, y1)
        ..lineTo(fx + e1, y1)
        ..lineTo(fx + e2, y2)
        ..lineTo(-fx + e2, y2)
        ..close();
    }
    k.fill(marks, band);
  }
  canvas.translate(fx, 0);
  canvas.scale(half / r, 1);
  face(r, cs >= 0);
  // Darker as it turns away from the light, a flash as it faces it.
  k.disc(Offset.zero, r, Color.fromRGBO(0, 0, 0, .42 * (1 - cs.abs())));
  if (cs.abs() > .9) k.disc(Offset.zero, r, Color.fromRGBO(255, 255, 255, (cs.abs() - .9) * 2.2));
  canvas.restore();
}

// ---- High roller ----
// Green felt under a lamp with the fine gold lines of a table, a big chip in the upper right slowly turning on its
// edge, chips flipped up the card's sides, and tall stacks of chips along the bottom. In front: two chips tumbling
// past close to the eye and gold dust.

const _c1PlayChipRed = [Color(0xFFD8263C), Color(0xFF7E0F22), Color(0xFFF4D48A), Color(0xFFFFF4DC), Color(0xFFC9972E)];
const _c1PlayChipBlack = [Color(0xFF23252E), Color(0xFF0B0C10), Color(0xFFE8C06A), Color(0xFFE8C06A), Color(0xFF23252E)];
const _c1PlayChipViolet = [Color(0xFF7A3FE0), Color(0xFF3D1A82), Color(0xFFFFFFFF), Color(0xFFF1E8FF), Color(0xFF7A3FE0)];
const _c1PlayChipIvory = [Color(0xFFF6EBD0), Color(0xFFA8946A), Color(0xFFD8263C), Color(0xFFD8263C), Color(0xFFFFF4DC)];
const _c1PlayChipBlue = [Color(0xFF2B6CE8), Color(0xFF123A8C), Color(0xFFFFFFFF), Color(0xFFEAF2FF), Color(0xFF2B6CE8)];

/// A chip's face on zero, [r] in radius. [ink]: its colour, its shadow, the inserts round its rim, its inlay and the
/// mark on that.
void _c1PlayChipFace(_C1 k, double r, List<Color> ink, double turn, {bool fine = true}) {
  k.disc(Offset.zero, r, ink[0]);
  final inserts = Path();
  for (var i = 0; i < 8; i++) {
    final a = turn + i * pi / 4;
    inserts
      ..moveTo(cos(a - .15) * r * .76, sin(a - .15) * r * .76)
      ..lineTo(cos(a - .15) * r, sin(a - .15) * r)
      ..lineTo(cos(a) * r, sin(a) * r)
      ..lineTo(cos(a + .15) * r, sin(a + .15) * r)
      ..lineTo(cos(a + .15) * r * .76, sin(a + .15) * r * .76)
      ..close();
    // A pip between two inserts.
    inserts.addOval(Rect.fromCircle(center: Offset.fromDirection(a + pi / 8, r * .87), radius: r * .045));
  }
  k.fill(inserts, ink[2]);
  k.disc(Offset.zero, r * .6, ink[3]);
  // Far off, that is all the eye makes out.
  if (!fine) return;
  k.ring(Offset.zero, r * .7, ink[1], r * .06);
  k.ring(Offset.zero, r * .49, ink[4], r * .035);
  k.fill(_C1.sparklePath(Offset.zero, r * .38, turn + pi / 4, .36), ink[4]);
  k.disc(Offset.zero, r * .07, ink[3]);
}

/// A stack of [count] chips standing on [foot] (the middle of its bottom), [r] wide: striped rims, each chip a
/// little off the one under it, the top one's face showing. [dim] sinks it into the dark (the far row).
void _c1PlayChipStack(_C1 k, Offset foot, double r, int count, int seed, List<Color> ink, {double dim = 0}) {
  final random = Random(seed);
  const deep = Color(0xFF031A10);
  final colors = [for (final c in ink) Color.lerp(c, deep, dim)!];
  final ry = r * .34, th = r * .3;
  final body = Path(), seams = Path(), stripes = Path(), shadow = Path();
  var x = foot.dx, y = foot.dy;
  for (var j = 0; j < count; j++) {
    x = foot.dx + (random.nextDouble() - .5) * r * .18;
    y = foot.dy - j * th;
    final rim = Rect.fromCenter(center: Offset(x, y), width: r * 2, height: ry * 2);
    body
      ..addRect(Rect.fromLTRB(x - r, y - th, x + r, y))
      ..addOval(rim);
    seams.addArc(rim, 0, pi);
    shadow.addRect(Rect.fromLTRB(x + r * .45, y - th, x + r, y));
    final turn = random.nextDouble() * pi;
    for (var s = 0; s < 6; s++) {
      final a = (turn + s * pi / 3) % (2 * pi);
      if (a > pi) continue;
      final a1 = max(a - .17, 0.0), a2 = min(a + .17, pi);
      stripes
        ..moveTo(x + r * cos(a1), y + ry * sin(a1))
        ..lineTo(x + r * cos(a2), y + ry * sin(a2))
        ..lineTo(x + r * cos(a2), y + ry * sin(a2) - th)
        ..lineTo(x + r * cos(a1), y + ry * sin(a1) - th)
        ..close();
    }
  }
  k.fill(body, colors[0]);
  k.fill(stripes, colors[2]);
  k.fill(shadow, const Color(0x52000000));
  k.stroke(seams, colors[1], r * .06);
  if (dim == 0) k.line(Offset(foot.dx - r * .66, foot.dy - (count - .4) * th), Offset(foot.dx - r * .66, foot.dy + ry * .5), const Color(0x30FFFFFF), r * .13);
  k.canvas.save();
  k.canvas.translate(x, y - th);
  k.canvas.scale(1, .34);
  _c1PlayChipFace(k, r, colors, seed * .7, fine: dim == 0);
  if (dim == 0) k.canvas.drawArc(Rect.fromCircle(center: Offset.zero, radius: r * .9), pi * 1.05, pi * .45, false, k._pen..color = const Color(0x66FFFFFF)..strokeWidth = r * .07);
  k.canvas.restore();
}

/// A chip in the air: [life] 0 to 1 along a toss from [x0] at the card's bottom up to [peak] and down again [dx] on.
void _c1PlayTossedChip(_C1 k, double life, double x0, double dx, double peak, double r, List<Color> ink, double turns, {double alpha = 0}) {
  final u = k.u;
  final y0 = k.h + r * 1.3;
  final at = Offset((x0 + dx * life) * u, y0 + (peak * u - y0) * 4 * life * (1 - life));
  _c1PlayDisc(k, at, r, 2 * pi * (life * turns + x0), .5 + 1.1 * sin(2 * pi * life + x0), r * .26, ink[1], ink[2], (r, heads) {
    _c1PlayChipFace(k, r, ink, life * 3, fine: alpha == 0);
    if (alpha > 0) k.disc(Offset.zero, r, Color.fromRGBO(3, 26, 16, alpha));
  }, bands: 5);
}

void _c1PlayHighroller(_C1 k) {
  final u = k.u;
  const gold = Color(0xFFE8C06A);
  // The felt: lit by a lamp over the upper right, dark at the edges.
  _c1PlayWash(k, const Color(0xEB0F5536));
  k.glow(Offset(72 * u, 16 * u), 74 * u, const Color(0x7030B878));
  // The table's lines: a double arc through the banner, a fainter one under the words with the fields between.
  final ctr = Offset(50 * u, -34 * u);
  Offset on(double rx, double ry, double a) => ctr + Offset(rx * u * cos(a), ry * u * sin(a));
  final near = Path(), far = Path(), gems = Path();
  near
    ..addArc(Rect.fromCenter(center: ctr, width: 156 * u, height: 128 * u), .1 * pi, .8 * pi)
    ..addArc(Rect.fromCenter(center: ctr, width: 161 * u, height: 133 * u), .1 * pi, .8 * pi);
  far
    ..addArc(Rect.fromCenter(center: ctr, width: 208 * u, height: 200 * u), .1 * pi, .8 * pi)
    ..addArc(Rect.fromCenter(center: ctr, width: 213 * u, height: 205 * u), .1 * pi, .8 * pi);
  for (var i = 0; i < 5; i++) {
    final a = pi * (.26 + .12 * i);
    final p = on(80.5, 66.5, a), q = on(104, 100, a);
    far
      ..moveTo(p.dx, p.dy)
      ..lineTo(q.dx, q.dy);
    final g = on(79.2, 65.2, a + .06 * pi);
    gems.addPath(_C1.sparklePath(g, 2.1 * u, 0, .42), Offset.zero);
  }
  k.stroke(far, gold.withValues(alpha: .13), .32 * u);
  k.stroke(near, gold.withValues(alpha: .5), .34 * u);
  k.fill(gems, gold.withValues(alpha: .75));
  k.vignette(const Color(0xFF010A06), .7);

  // Chips flipped up the sides, far off.
  for (final (x0, dx, peak, phase, size, ink) in const [
    (91.0, -9.0, 30.0, .0, 3.8, _c1PlayChipIvory),
    (7.0, 9.0, 10.0, .37, 4.4, _c1PlayChipViolet),
    (60.0, -14.0, -2.0, .68, 3.2, _c1PlayChipBlue),
    (46.0, 8.0, 4.0, .21, 3.8, _c1PlayChipRed),
  ]) {
    _c1PlayTossedChip(k, k.loop(1, phase), x0, dx, peak, size * u, ink, 3, alpha: .3);
  }

  // The big chip, turning on its edge in the lamp's light.
  final hero = Offset(75 * u, 17.5 * u + .6 * u * k.wave(2)), r = 11.5 * u;
  k.glow(hero, r * 2.7, const Color(0x66FFD27A));
  k.glow(hero, r * 1.5, const Color(0x55FFF0C0));
  final spin = 2 * pi * k.loop(1);
  // Its shadow on the felt.
  k.canvas.drawOval(Rect.fromCenter(center: Offset(hero.dx + 1.5 * u, 31 * u), width: r * (.5 + 1.5 * cos(spin).abs()), height: r * .24), k._fill..color = const Color(0x55010A06));
  _c1PlayDisc(k, hero, r, spin, .16, r * .26, _c1PlayChipRed[1], _c1PlayChipRed[2], (r, heads) {
    _c1PlayChipFace(k, r, heads ? _c1PlayChipRed : _c1PlayChipBlack, heads ? .2 : .5);
    k.canvas.drawArc(Rect.fromCircle(center: Offset.zero, radius: r * .9), pi * 1.08, pi * .42, false, k._pen..color = const Color(0x8CFFFFFF)..strokeWidth = r * .055);
  }, bands: 7);
  // A glint each time a face comes round to the light.
  final glint = pow(cos(spin).abs(), 14).toDouble();
  k.sparkle(hero + Offset(-r * .52, -r * .6), r * .5 * glint, const Color(0xFFFFFBEA), turn: pi / 4 * k.loop(1), halo: gold);

  // The stacks: a far row in the dark, then the near one, tall at the card's edges and low under the words.
  final foot = k.h;
  k.shade(const [Color(0x00000000), Color(0xB0010A06)], area: Rect.fromLTRB(0, foot - 34 * u, k.w, foot));
  for (final (x, count, seed, ink) in const [
    (12.0, 12, 3, _c1PlayChipBlue),
    (25.0, 7, 5, _c1PlayChipRed),
    (38.0, 4, 8, _c1PlayChipIvory),
    (52.0, 3, 2, _c1PlayChipViolet),
    (64.0, 5, 6, _c1PlayChipBlack),
    (77.0, 9, 9, _c1PlayChipIvory),
    (89.0, 13, 4, _c1PlayChipRed),
  ]) {
    _c1PlayChipStack(k, Offset(x * u, foot - 5.5 * u), 5.2 * u, count, seed, ink, dim: .5);
  }
  for (final (x, count, seed, ink) in const [
    (5.0, 11, 11, _c1PlayChipRed),
    (19.0, 8, 12, _c1PlayChipBlack),
    (33.0, 4, 13, _c1PlayChipViolet),
    (46.5, 2, 14, _c1PlayChipRed),
    (59.0, 3, 15, _c1PlayChipBlue),
    (72.0, 5, 16, _c1PlayChipIvory),
    (84.5, 9, 17, _c1PlayChipViolet),
    (97.0, 12, 18, _c1PlayChipBlack),
  ]) {
    _c1PlayChipStack(k, Offset(x * u, foot + .5 * u), 6.6 * u, count, seed, ink);
  }
  // The lamp's light running over the stacks' tops.
  k.each(7, 23, (i, dice, life) {
    final x = k.w * dice.nextDouble();
    final y = foot - (4 + 20 * dice.nextDouble() * (2 * (x / k.w - .5).abs())) * u;
    k.sparkle(Offset(x, y), 2.2 * u * sin(pi * life), const Color(0xFFFFF6D8), turn: life * pi, halo: gold);
  }, speed: 2);
}

void _c1PlayHighrollerFront(_C1 k) {
  final u = k.u;
  // Two chips tumbling past, close: up the right edge and back, then over the lower left corner.
  final a = k.loop(1, .1);
  if (a < .5) _c1PlayTossedChip(k, a / .5, 99, -5, 26, 8.5 * u, _c1PlayChipBlack, 2.5);
  final b = k.loop(1, .58);
  if (b < .44) _c1PlayTossedChip(k, b / .44, -3, 9, 84, 7.5 * u, _c1PlayChipRed, 2);
  // Gold dust in the lamp's light, most of it near the edges.
  k.each(16, 41, (i, dice, life) {
    final inset = 30 * u * dice.nextDouble() * dice.nextDouble();
    final x = (i.isEven ? inset : k.w - inset) + 3 * u * sin(2 * pi * (life + dice.nextDouble()));
    final at = Offset(x, k.h * (dice.nextDouble() + .16 * life) % k.h);
    final blink = sin(pi * life) * (.5 + .5 * sin(2 * pi * (life * 3 + dice.nextDouble())));
    final size = (.5 + .9 * dice.nextDouble()) * u;
    if (i % 4 == 0) {
      k.sparkle(at, size * 2.4 * blink, const Color(0xFFFFF3C4), halo: const Color(0xFFE8C06A));
    } else {
      k.disc(at, size * .55, Color.fromRGBO(255, 214, 130, .8 * blink.clamp(0, 1)));
    }
  });
}

// ---- Vegas nights ----
// Neon signs over a night sky: a marquee arrow with bulbs chasing round it in the upper right, a diamond and a pair
// of cherries in glowing tubes down the right side, a starburst that flickers, and along the bottom the strip's
// skyline with a turning big wheel in a haze of light. In front: out-of-focus lights drifting and a run of bulbs
// chasing along the bottom edge.

/// A neon tube along [path]: a bright core in a coloured glow. [power] 0 (dark glass) to 1 (lit).
void _c1PlayTube(_C1 k, Path path, Color color, double width, [double power = 1]) {
  if (power > .05) {
    k.stroke(path, color.withValues(alpha: .13 * power), width * 5.5);
    k.stroke(path, color.withValues(alpha: .34 * power), width * 2.6);
  }
  k.stroke(path, Color.lerp(const Color(0xFF3A2A4A), color, power)!, width);
  if (power > .05) k.stroke(path, Color.lerp(color, const Color(0xFFFFFFFF), .82)!.withValues(alpha: power), width * .42);
}

/// A sign's stutter: lit most of the loop, with two fits of blinking.
double _c1PlayFlicker(_C1 k) {
  const lit = '111111111111101011111111111111111111001011011111111111111111111111111111';
  return lit.codeUnitAt((k.t * lit.length).floor() % lit.length) == 49 ? 1 : .08;
}

/// The corners of an arrow pointing left: [length] long, its shaft [shaft] and its head [head] to each side, the
/// head [neck] long, with a notch in its tail.
List<Offset> _c1PlayArrow(double length, double shaft, double head, double neck, double tip) => [
  Offset(length / 2, -shaft),
  Offset(-length / 2 + neck, -shaft),
  Offset(-length / 2 + neck, -head),
  Offset(-length / 2 + tip, 0),
  Offset(-length / 2 + neck, head),
  Offset(-length / 2 + neck, shaft),
  Offset(length / 2, shaft),
  Offset(length / 2 - shaft * .9, 0),
];

Path _c1PlayPolygon(List<Offset> points) => Path()..addPolygon(points, true);

void _c1PlayVegas(_C1 k) {
  final u = k.u;
  const pink = Color(0xFFFF3D8A), cyan = Color(0xFF4DE8FF), amber = Color(0xFFFFC24A), cream = Color(0xFFFFF3C8);
  const night = Color(0xFF0C0416);
  _c1PlayWash(k, const Color(0xF51A0930));
  // The strip's light in the sky.
  final ground = k.h;
  k.shade(const [Color(0x00C81E78), Color(0x5CC81E78), Color(0xD9FF7A3C)], area: Rect.fromLTRB(0, ground - 62 * u, k.w, ground), stops: const [0, .6, 1]);
  // A few stars and two searchlights from the strip.
  final stars = Path();
  final sky = Random(9);
  for (var i = 0; i < 16; i++) {
    stars.addOval(Rect.fromCircle(center: Offset(k.w * sky.nextDouble(), 40 * u * sky.nextDouble()), radius: (.15 + .22 * sky.nextDouble()) * u));
  }
  k.fill(stars, Color.fromRGBO(255, 230, 255, .35 + .2 * k.pulse(3)));
  for (final (x, lean, phase) in const [(30.0, -.15, .0), (64.0, .2, .45)]) {
    final a = -pi / 2 + lean + .32 * k.wave(1, phase);
    final from = Offset(x * u, ground - 8 * u);
    final beam = Path()
      ..moveTo(from.dx, from.dy)
      ..lineTo(from.dx + cos(a - .05) * k.h, from.dy + sin(a - .05) * k.h)
      ..lineTo(from.dx + cos(a + .05) * k.h, from.dy + sin(a + .05) * k.h)
      ..close();
    k.fill(beam, const Color(0x12FFC8F0));
  }

  // The starburst in the upper left: the tube that flickers.
  final burst = Offset(23 * u, 9.5 * u);
  final flicker = _c1PlayFlicker(k);
  final rays = Path();
  for (var i = 0; i < 8; i++) {
    final a = i * pi / 4 + pi / 8, far = (i.isEven ? 7.2 : 4.4) * u;
    final p = burst + Offset.fromDirection(a, 1.9 * u), q = burst + Offset.fromDirection(a, far);
    rays
      ..moveTo(p.dx, p.dy)
      ..lineTo(q.dx, q.dy);
  }
  k.glow(burst, 12 * u, amber.withValues(alpha: .3 * flicker));
  _c1PlayTube(k, rays, amber, .62 * u, flicker);
  _c1PlayTube(k, Path()..addOval(Rect.fromCircle(center: burst, radius: 1.1 * u)), pink, .55 * u, flicker);

  // The marquee arrow: a wine-red board hung from the top, bulbs chasing round its edge, a tube inside it.
  final c = k.canvas;
  final sign = Offset(72 * u, 16 * u + .35 * u * k.wave(1));
  k.glow(sign, 34 * u, const Color(0x55FF6A3C));
  k.line(Offset(62 * u, 0), sign + Offset(-9 * u, -5 * u), const Color(0xFF05020A), .7 * u);
  k.line(Offset(86 * u, 0), sign + Offset(13 * u, -5 * u), const Color(0xFF05020A), .7 * u);
  c.save();
  c.translate(sign.dx, sign.dy);
  c.rotate(-.2);
  final edge = _c1PlayArrow(41 * u, 5.2 * u, 11.2 * u, 14.5 * u, 0);
  final board = _c1PlayPolygon(edge);
  c.save();
  c.translate(.9 * u, 1.2 * u);
  k.fill(board, const Color(0xB005020A));
  c.restore();
  k.fill(board, const Color(0xFF5E0F2E));
  k.fill(_c1PlayPolygon(_c1PlayArrow(41 * u, 5.2 * u, 11.2 * u, 14.5 * u, 0).map((p) => Offset(p.dx, min(p.dy, -p.dy * .15))).toList()), const Color(0x2EFF9AB8));
  k.stroke(board, const Color(0xFFE0A23C), .55 * u);
  // The bulbs, set evenly along the board's edge; every third one is lit and the lit ones run round.
  final dim = Path(), lit = Path(), halo = Path();
  final step = 3.05 * u;
  var n = 0, carry = step / 2;
  final chase = (k.t * 18).floor();
  for (var i = 0; i < edge.length; i++) {
    final a = edge[i], b = edge[(i + 1) % edge.length];
    final len = (b - a).distance;
    var d = carry;
    while (d < len) {
      // Inside the edge, towards the middle of the board.
      final on = Offset.lerp(a, b, d / len)!;
      final inward = Offset(-(b - a).dy, (b - a).dx) / len * -1.35 * u;
      final at = on + inward;
      final phase = (n - chase) % 3;
      if (phase == 0) {
        lit.addOval(Rect.fromCircle(center: at, radius: .92 * u));
        halo.addOval(Rect.fromCircle(center: at, radius: 2.1 * u));
      } else {
        (phase == 1 ? dim : lit).addOval(Rect.fromCircle(center: at, radius: (phase == 1 ? .8 : .62) * u));
      }
      n++;
      d += step;
    }
    carry = d - len;
  }
  k.fill(halo, const Color(0x38FFB84A));
  k.fill(dim, const Color(0xFF9A5A1E));
  k.fill(lit, cream);
  // The tube inside.
  final inner = _c1PlayPolygon(_c1PlayArrow(33.4 * u, 2.2 * u, 5.4 * u, 11.6 * u, 3.4 * u));
  _c1PlayTube(k, inner, cyan, .6 * u, .82 + .18 * k.pulse(4));
  c.restore();

  // Down the right side: a diamond and a pair of cherries.
  final gem = Offset(86.5 * u, 45 * u + .5 * u * k.wave(1, .3)), g = 1.05 * u;
  Offset gp(double x, double y) => gem + Offset(x * g, y * g);
  final cut = Path()
    ..addPolygon([gp(-6.4, -2.6), gp(-3.6, -6.4), gp(3.6, -6.4), gp(6.4, -2.6), gp(0, 7.4)], true)
    ..addPolygon([gp(-6.4, -2.6), gp(6.4, -2.6)], false)
    ..addPolygon([gp(-3.6, -6.4), gp(-2.2, -2.6), gp(0, -6.4), gp(2.2, -2.6), gp(3.6, -6.4)], false)
    ..addPolygon([gp(-2.2, -2.6), gp(0, 7.4), gp(2.2, -2.6)], false);
  k.glow(gem, 13 * u, const Color(0x444DE8FF));
  _c1PlayTube(k, cut, cyan, .55 * u, .85 + .15 * k.pulse(2, .2));
  k.sparkle(gp(-4.6, -5.6), 2.6 * u * k.pulse(2, .4), const Color(0xFFFFFFFF), halo: cyan);

  final fruit = Offset(86 * u, 68 * u + .5 * u * k.wave(1, .7));
  Offset fp(double x, double y) => fruit + Offset(x * u, y * u);
  final cherries = Path()
    ..addOval(Rect.fromCircle(center: fp(-3.6, 3.2), radius: 3.3 * u))
    ..addOval(Rect.fromCircle(center: fp(3.8, 4.6), radius: 3.3 * u))
    ..addArc(Rect.fromCircle(center: fp(-3.6, 3.2), radius: 1.8 * u), pi * 1.05, pi * .45)
    ..addArc(Rect.fromCircle(center: fp(3.8, 4.6), radius: 1.8 * u), pi * 1.05, pi * .45);
  final stems = Path()
    ..moveTo(fp(-3.2, -.2).dx, fp(-3.2, -.2).dy)
    ..quadraticBezierTo(fp(-2.6, -5).dx, fp(-2.6, -5).dy, fp(2.4, -7.6).dx, fp(2.4, -7.6).dy)
    ..quadraticBezierTo(fp(2.2, -2.6).dx, fp(2.2, -2.6).dy, fp(3.6, 1.2).dx, fp(3.6, 1.2).dy)
    ..addPath(_C1.petalPath(fp(2.4, -7.6), -.25, 6 * u, 2.5 * u), Offset.zero);
  k.glow(fruit + Offset(0, 2 * u), 13 * u, const Color(0x44FF3D8A));
  _c1PlayTube(k, stems, const Color(0xFF5CFF8A), .5 * u, .9);
  _c1PlayTube(k, cherries, pink, .6 * u, .85 + .15 * k.pulse(2, .6));

  // The strip, far then near.
  final far = Path(), panes = Path();
  final dice = Random(14);
  for (var i = 0; i < 11; i++) {
    final x = (i - .3 + dice.nextDouble() * .5) * 10 * u, wide = (5.5 + 4 * dice.nextDouble()) * u;
    final tall = (9 + 13 * dice.nextDouble()) * u;
    far
      ..addRect(Rect.fromLTRB(x, ground - tall, x + wide, ground))
      ..addRect(Rect.fromLTRB(x + wide * .2, ground - tall - 1.6 * u, x + wide * .8, ground));
    for (var row = 0; row < 7; row++) {
      for (var col = 0; col < 3; col++) {
        if (dice.nextDouble() < .45) continue;
        final wx = x + wide * (.2 + .25 * col), wy = ground - tall + (1.4 + 2.2 * row) * u;
        if (wy < ground - 3 * u) panes.addRect(Rect.fromLTWH(wx, wy, wide * .13, .9 * u));
      }
    }
  }
  k.fill(far, const Color(0xFF4A1A5E));
  k.fill(panes, const Color(0xB3FFC98A));

  // The big wheel, turning, with a light on each gondola.
  final hub = Offset(15 * u, ground - 12.5 * u), wr = 10 * u;
  final spokes = Path(), cars = Path();
  final turn = 2 * pi * k.loop(1) / 12;
  for (var i = 0; i < 12; i++) {
    final rim = hub + Offset.fromDirection(turn + i * pi / 6, wr);
    spokes
      ..moveTo(hub.dx, hub.dy)
      ..lineTo(rim.dx, rim.dy);
    cars.addOval(Rect.fromCircle(center: rim, radius: .85 * u));
  }
  k.stroke(spokes, night, .3 * u);
  k.ring(hub, wr, night, .8 * u);
  k.ring(hub, wr * .72, night, .3 * u);
  k.ring(hub, wr, pink.withValues(alpha: .7 + .3 * k.pulse(2)), .34 * u);
  k.ring(hub, wr, pink.withValues(alpha: .2), 1.4 * u);
  k.fill(cars, cream);
  final legs = Path()
    ..moveTo(hub.dx, hub.dy)
    ..lineTo(hub.dx - 5 * u, ground)
    ..moveTo(hub.dx, hub.dy)
    ..lineTo(hub.dx + 5 * u, ground);
  k.stroke(legs, night, .9 * u);
  k.disc(hub, 1.3 * u, night);

  // The near row: a tower with a pod, a hotel with a sloping roof and a sign, a dome with a spire.
  final near = Path()
    ..addRect(Rect.fromLTRB(-2 * u, ground - 5 * u, k.w + 2 * u, ground + u))
    // The pod tower.
    ..addRect(Rect.fromLTRB(40.2 * u, ground - 22 * u, 41.8 * u, ground))
    ..addRRect(RRect.fromLTRBR(37 * u, ground - 21 * u, 45 * u, ground - 18.6 * u, Radius.circular(1.2 * u)))
    ..addRect(Rect.fromLTRB(40.8 * u, ground - 27 * u, 41.2 * u, ground - 21 * u))
    // The hotel.
    ..addPolygon([Offset(54 * u, ground), Offset(54 * u, ground - 13 * u), Offset(71 * u, ground - 18.5 * u), Offset(71 * u, ground)], true)
    ..addRect(Rect.fromLTRB(28 * u, ground - 9 * u, 37 * u, ground))
    ..addRect(Rect.fromLTRB(46 * u, ground - 7.5 * u, 54 * u, ground))
    // The dome.
    ..addOval(Rect.fromCenter(center: Offset(86 * u, ground - 6 * u), width: 17 * u, height: 14 * u))
    ..addRect(Rect.fromLTRB(85.7 * u, ground - 17 * u, 86.3 * u, ground - 12 * u))
    ..addRect(Rect.fromLTRB(73 * u, ground - 10.5 * u, 78 * u, ground))
    ..addRect(Rect.fromLTRB(95 * u, ground - 12 * u, 102 * u, ground));
  k.fill(near, night);
  final lights = Path(), neon = Path();
  final lamp = Random(21);
  for (var row = 0; row < 6; row++) {
    for (var col = 0; col < 7; col++) {
      if (lamp.nextDouble() < .35) continue;
      final x = (55.4 + 2.2 * col) * u, y = ground - (11.6 + col * .72 - row * 1.9) * u;
      if (y < ground - 1.5 * u) lights.addRect(Rect.fromLTWH(x, y, 1.1 * u, .8 * u));
    }
  }
  for (var i = 0; i < 4; i++) {
    lights
      ..addRect(Rect.fromLTWH((29.6 + 1.7 * i) * u, ground - 5.6 * u, .9 * u, 1.6 * u))
      ..addRect(Rect.fromLTWH((47.2 + 1.7 * i) * u, ground - 5.4 * u, .9 * u, 1.6 * u));
  }
  k.fill(lights, const Color(0xE6FFD08A));
  // Signs on the roofs, and the pod's and the dome's rim lights.
  neon
    ..addRect(Rect.fromLTWH(66.5 * u, ground - 16.4 * u, 1.1 * u, 9 * u))
    ..addRect(Rect.fromLTWH(29.5 * u, ground - 8 * u, 6 * u, 1 * u))
    ..addRect(Rect.fromLTWH(96.5 * u, ground - 11 * u, 1 * u, 6 * u));
  k.fill(neon, cyan.withValues(alpha: .65 + .35 * k.pulse(3)));
  k.line(Offset(37.6 * u, ground - 19.8 * u), Offset(44.4 * u, ground - 19.8 * u), pink, .5 * u);
  k.canvas.drawArc(Rect.fromCenter(center: Offset(86 * u, ground - 6 * u), width: 17 * u, height: 14 * u), pi * 1.08, pi * .84, false, k._pen..color = amber.withValues(alpha: .85)..strokeWidth = .35 * u);
  k.sparkle(Offset(41 * u, ground - 27 * u), 1.6 * u * (.4 + .6 * k.pulse(4)), const Color(0xFFFF7A7A));
  k.sparkle(Offset(86 * u, ground - 17 * u), 1.4 * u * (.4 + .6 * k.pulse(4, .5)), cream);

  // Out-of-focus lights over the strip.
  k.each(12, 6, (i, dice, life) {
    final at = Offset(k.w * (dice.nextDouble() + .08 * sin(2 * pi * life)), ground - (2 + 24 * dice.nextDouble()) * u - 6 * u * life);
    final r = (1.4 + 2.6 * dice.nextDouble()) * u, fade = sin(pi * life);
    final color = const [pink, amber, cyan, cream][i % 4];
    k.disc(at, r, color.withValues(alpha: .2 * fade));
    k.disc(at, r * .55, color.withValues(alpha: .12 * fade));
  });
}

void _c1PlayVegasFront(_C1 k) {
  final u = k.u;
  const pink = Color(0xFFFF3D8A), cyan = Color(0xFF4DE8FF), amber = Color(0xFFFFC24A);
  // Big out-of-focus lights drifting by, near the edges.
  k.each(6, 33, (i, dice, life) {
    final inset = (2 + 14 * dice.nextDouble()) * u;
    final x = (i.isEven ? inset : k.w - inset) + 5 * u * sin(2 * pi * (life + dice.nextDouble()));
    final at = Offset(x, k.h * (1.05 - 1.1 * ((dice.nextDouble() + life) % 1)));
    final r = (4 + 4.5 * dice.nextDouble()) * u, fade = sin(pi * life);
    final color = const [pink, amber, cyan][i % 3];
    // Six-sided, as a lens draws them.
    final blades = Path()..addPolygon([for (var s = 0; s < 6; s++) at + Offset.fromDirection(s * pi / 3 + i, r)], true);
    k.fill(blades, color.withValues(alpha: .1 * fade));
    k.stroke(blades, color.withValues(alpha: .2 * fade), .3 * u);
  });
  // The marquee's bulbs mirrored along the card's bottom edge, the lit ones running.
  final lit = Path(), dim = Path(), halo = Path();
  final chase = (k.t * 18).floor();
  for (var i = 0; i < 25; i++) {
    final at = Offset((2 + 4 * i) * u, k.h - 1.7 * u);
    if ((i + chase) % 3 == 0) {
      lit.addOval(Rect.fromCircle(center: at, radius: .8 * u));
      halo.addOval(Rect.fromCenter(center: at.translate(0, -1.2 * u), width: 2.6 * u, height: 6 * u));
    } else {
      dim.addOval(Rect.fromCircle(center: at, radius: .6 * u));
    }
  }
  k.fill(halo, const Color(0x30FFB84A));
  k.fill(dim, const Color(0xB37A4418));
  k.fill(lit, const Color(0xFFFFF3C8));
}

// ---- Gold rush ----
// A golden light bursting up from the bottom of the card with slowly turning rays, a heap of coins and gold bars
// lying in it, and coins thrown up out of the heap that turn over as they rise and fall. In front: a few big coins
// flipping past and glitter.

const _c1PlayGold = Color(0xFFFFC83C), _c1PlayGoldLight = Color(0xFFFFEEA8), _c1PlayGoldDeep = Color(0xFFB86E08), _c1PlayGoldDark = Color(0xFF6E3C04);

/// A coin's face on zero: a raised rim and a stamped mark (a lozenge on one side, a star on the other).
void _c1PlayCoinFace(_C1 k, double r, bool heads) {
  k.disc(Offset.zero, r, _c1PlayGold);
  k.disc(Offset.zero, r * .78, const Color(0xFFF2AE1E));
  k.ring(Offset.zero, r * .78, _c1PlayGoldDeep, r * .05);
  final mark = heads
      ? (Path()..addPolygon([Offset(0, -r * .52), Offset(r * .34, 0), Offset(0, r * .52), Offset(-r * .34, 0)], true))
      : _C1.starPath(Offset.zero, r * .5, inner: .5);
  // Stamped: a shadow under it, a light edge on it.
  k.canvas.save();
  k.canvas.translate(r * .05, r * .07);
  k.fill(mark, _c1PlayGoldDeep);
  k.canvas.restore();
  k.fill(mark, _c1PlayGoldLight);
  k.canvas.drawArc(Rect.fromCircle(center: Offset.zero, radius: r * .9), pi * 1.1, pi * .4, false, k._pen..color = const Color(0xB3FFFFFF)..strokeWidth = r * .07);
}

/// A coin turning in the air at [at].
void _c1PlayCoin(_C1 k, Offset at, double r, double spin, double axis) =>
    _c1PlayDisc(k, at, r, spin, axis, r * .2, _c1PlayGoldDeep, _c1PlayGoldDark, (r, heads) => _c1PlayCoinFace(k, r, heads), bands: 9);

/// An oval round [c], leaning by [tilt], added to [path].
void _c1PlayOval(Path path, Offset c, double rx, double ry, double tilt) {
  final ct = cos(tilt), st = sin(tilt);
  for (var i = 0; i < 16; i++) {
    final a = i * pi / 8, x = rx * cos(a), y = ry * sin(a);
    final p = Offset(c.dx + x * ct - y * st, c.dy + x * st + y * ct);
    i == 0 ? path.moveTo(p.dx, p.dy) : path.lineTo(p.dx, p.dy);
  }
  path.close();
}

/// A gold bar lying at [c], [length] long, turned by [turn]: a lit top, a front and an end in shadow.
void _c1PlayBar(_C1 k, Offset c, double length, double turn) {
  final tall = length * .2, taper = length * .07, back = Offset(length * .1, -length * .15);
  k.canvas.save();
  k.canvas.translate(c.dx, c.dy);
  k.canvas.rotate(turn);
  final a = Offset(-length / 2, 0), b = Offset(length / 2, 0);
  final ta = Offset(-length / 2 + taper, -tall), tb = Offset(length / 2 - taper, -tall);
  k.fill(Path()..addPolygon([b, tb, tb + back, b + back + Offset(-taper * .4, 0)], true), _c1PlayGoldDark);
  k.fill(Path()..addPolygon([a, b, tb, ta], true), const Color(0xFFD98E12));
  k.fill(Path()..addPolygon([ta, tb, tb + back, ta + back], true), const Color(0xFFFFDC6E));
  k.line(ta, tb, _c1PlayGoldLight, length * .016);
  k.fill(_C1.sparklePath(Offset(back.dx / 2, -tall + back.dy / 2), length * .07, 0, .4), _c1PlayGoldDeep);
  k.canvas.restore();
}

void _c1PlayGoldrush(_C1 k) {
  final u = k.u;
  final ground = k.h;
  _c1PlayWash(k, const Color(0xF5281A06));
  // The light: a glow from under the heap and two fans of rays turning against each other.
  final source = Offset(50 * u, ground + 4 * u);
  k.glow(source, 118 * u, const Color(0x70E08A10));
  for (final (count, way, alpha, wide) in const [(14, 1, .085, .1), (9, -1, .06, .16)]) {
    final rays = Path();
    final turn = way * 2 * pi * k.loop(1) / count;
    for (var i = 0; i < count; i++) {
      final a = turn + i * 2 * pi / count;
      rays
        ..moveTo(source.dx, source.dy)
        ..lineTo(source.dx + cos(a - wide) * k.h * 1.3, source.dy + sin(a - wide) * k.h * 1.3)
        ..lineTo(source.dx + cos(a + wide) * k.h * 1.3, source.dy + sin(a + wide) * k.h * 1.3)
        ..close();
    }
    k.fill(rays, Color.fromRGBO(255, 214, 110, alpha));
  }
  k.glow(source, 62 * u, const Color(0x99FFC040));
  k.vignette(const Color(0xFF080502), .62);

  // Coins thrown up out of the heap: far ones small, turning over as they go.
  for (final (dx, peak, phase, size, speed) in const [
    (-36.0, 12.0, .0, 4.4, 1),
    (33.0, 7.0, .16, 5.4, 1),
    (-20.0, 26.0, .3, 3.2, 2),
    (17.0, 19.0, .46, 3.8, 1),
    (43.0, 44.0, .6, 2.8, 2),
    (-45.0, 50.0, .74, 3.0, 2),
    (7.0, 3.0, .86, 4.0, 1),
    (-9.0, 34.0, .55, 2.6, 2),
    (26.0, 58.0, .08, 2.4, 2),
  ]) {
    final life = k.loop(speed, phase);
    final from = ground - 20 * u;
    final at = Offset((50 + dx * life) * u, from + (peak * u - from) * 4 * life * (1 - life) + 30 * u * life * life * life);
    _c1PlayCoin(k, at, size * u, 2 * pi * (life * 2.5 + phase), .4 + dx * .02 + sin(2 * pi * life));
  }

  // The one coin that matters, tossed over the banner: it turns end over end and catches the light.
  final hero = Offset(75 * u, 17 * u - 2.2 * u * k.wave(1)), hr = 10.5 * u;
  final flip = 2 * pi * k.loop(1);
  k.glow(hero, hr * 2.8, const Color(0x70FFC040));
  k.speedLines(hero, hr * 1.25, hr * 2.5, 18, 3, const Color(0x38FFE9A0), spin: -flip);
  _c1PlayCoin(k, hero, hr, flip, pi / 2 - .22);
  k.sparkle(hero + Offset(-hr * .7, -hr * .75), hr * .55 * pow(cos(flip).abs(), 10), const Color(0xFFFFFDF0), turn: pi / 4, halo: _c1PlayGold);
  for (var i = 0; i < 3; i++) {
    final a = 2 * pi * (k.loop(1) + i / 3);
    k.sparkle(hero + Offset(cos(a) * hr * 1.55, sin(a) * hr * 1.2), (1.2 + .9 * k.pulse(3, i / 3)) * u, _c1PlayGoldLight, turn: a);
  }

  // The heap: a mound of coins lying every way, row on row, with bars across it.
  final mound = Path()..moveTo(-2 * u, ground + u);
  for (var i = 0; i <= 20; i++) {
    final x = i / 20;
    mound.lineTo(k.w * x, ground - (4 + 19 * exp(-pow((x - .5) / .3, 2))) * u);
  }
  mound
    ..lineTo(k.w + 2 * u, ground + u)
    ..close();
  k.fill(mound, const Color(0xFF8A520A));
  final dice = Random(19);
  for (var row = 0; row < 5; row++) {
    final edges = Path(), faces = Path(), rings = Path(), shines = Path();
    final count = 5 + 2 * row, half = (15 + 10.5 * row) * u;
    for (var i = 0; i < count; i++) {
      final f = (i + .2 + .6 * dice.nextDouble()) / count * 2 - 1;
      final c = Offset(50 * u + f * half, ground - (22 - 5.2 * row) * u + f * f * (9 - 1.5 * row) * u + dice.nextDouble() * u);
      final rx = (5 + 1.1 * dice.nextDouble()) * u, ry = rx * (.36 + .26 * dice.nextDouble()), tilt = (dice.nextDouble() - .5) * .8;
      _c1PlayOval(edges, c + Offset(0, 1.35 * u), rx, ry, tilt);
      _c1PlayOval(faces, c, rx, ry, tilt);
      _c1PlayOval(rings, c, rx * .7, ry * .7, tilt);
      _c1PlayOval(shines, c + Offset(-rx * .3, -ry * .35), rx * .28, ry * .2, tilt);
    }
    k.fill(edges, _c1PlayGoldDeep);
    k.stroke(edges, _c1PlayGoldDark, .3 * u);
    k.fill(faces, Color.lerp(const Color(0xFFE39A16), _c1PlayGold, row / 4)!);
    k.stroke(faces, _c1PlayGoldDark, .3 * u);
    k.stroke(rings, const Color(0xCCA86208), .32 * u);
    k.fill(shines, const Color(0xB3FFF3C0));
    if (row == 1) {
      _c1PlayBar(k, Offset(35 * u, ground - 12.5 * u), 25 * u, -.1);
      _c1PlayBar(k, Offset(63 * u, ground - 12 * u), 25 * u, .08);
      _c1PlayBar(k, Offset(49 * u, ground - 18.5 * u), 23 * u, -.03);
    }
    if (row == 3) {
      _c1PlayBar(k, Offset(89 * u, ground - 2 * u), 22 * u, -.12);
      _c1PlayBar(k, Offset(8 * u, ground - 1.5 * u), 20 * u, .16);
    }
  }
  // The heap glittering.
  k.each(9, 27, (i, dice, life) {
    final x = dice.nextDouble();
    final at = Offset(k.w * x, ground - (1 + 22 * dice.nextDouble() * exp(-pow((x - .5) / .32, 2))) * u);
    k.sparkle(at, (1.6 + 1.8 * dice.nextDouble()) * u * sin(pi * life), const Color(0xFFFFFBE0), turn: life * pi / 2, halo: _c1PlayGold);
  }, speed: 2);
  // Motes of gold carried up in the light.
  k.each(14, 8, (i, dice, life) {
    final a = -pi / 2 + (dice.nextDouble() - .5) * 1.7;
    final at = source + Offset.fromDirection(a, (26 + 110 * life) * u);
    k.line(at, at + Offset.fromDirection(a, (1.2 + 2 * dice.nextDouble()) * u), Color.fromRGBO(255, 232, 160, .6 * sin(pi * life)), .28 * u);
  });
}

void _c1PlayGoldrushFront(_C1 k) {
  final u = k.u;
  // Big coins dropping past the eye, down the card's edges.
  for (final (x, phase, span, size) in const [(95.0, .05, .36, 8.5), (4.0, .5, .32, 7.5), (88.0, .72, .22, 5.5)]) {
    final life = k.loop(1, phase);
    if (life > span) continue;
    final f = life / span;
    final at = Offset((x + 4 * sin(2 * pi * f)) * u, -size * u + (k.h + 2 * size * u) * f * f);
    _c1PlayCoin(k, at, size * u, 2 * pi * (f * 2.2 + phase), x * .1 + 2 * f);
  }
  // Glitter coming down.
  k.each(14, 52, (i, dice, life) {
    final inset = 32 * u * dice.nextDouble() * dice.nextDouble();
    final x = (i.isEven ? inset : k.w - inset) + 2 * u * sin(2 * pi * (life * 2 + dice.nextDouble()));
    final at = Offset(x, k.h * (life * 1.1 - .05));
    final blink = sin(pi * life) * (.45 + .55 * sin(2 * pi * (life * 4 + dice.nextDouble())).abs());
    if (i % 3 == 0) {
      k.sparkle(at, (1.3 + 1.2 * dice.nextDouble()) * u * blink, const Color(0xFFFFF6CC), halo: _c1PlayGold);
    } else {
      // A flake seen edge on, then flat.
      final wide = (.5 + .5 * dice.nextDouble()) * u;
      k.canvas.drawOval(Rect.fromCenter(center: at, width: wide * 2, height: wide * 2 * sin(2 * pi * (life * 3 + i)).abs() + .2 * u), k._fill..color = Color.fromRGBO(255, 206, 90, .85 * blink));
    }
  });
}

// ---- Ace high ----
// Black and gold art deco: a gold sunburst and fine line work, the four suits drifting by embossed in the dark, and
// the four aces in the upper right that fan out, settle, and close again. In front: one card spinning past and gold
// glints.

/// A suit's shape [s] high, centred on [c]: 0 a spade, 1 a heart, 2 a club, 3 a diamond.
Path _c1PlaySuit(int suit, Offset c, double s) {
  final x = c.dx, y = c.dy;
  switch (suit) {
    case 0:
      return Path()
        ..moveTo(x, y - s * .5)
        ..cubicTo(x + s * .1, y - s * .26, x + s * .48, y - s * .1, x + s * .48, y + s * .13)
        ..cubicTo(x + s * .48, y + s * .37, x + s * .17, y + s * .4, x + s * .05, y + s * .2)
        ..lineTo(x + s * .17, y + s * .5)
        ..lineTo(x - s * .17, y + s * .5)
        ..lineTo(x - s * .05, y + s * .2)
        ..cubicTo(x - s * .17, y + s * .4, x - s * .48, y + s * .37, x - s * .48, y + s * .13)
        ..cubicTo(x - s * .48, y - s * .1, x - s * .1, y - s * .26, x, y - s * .5)
        ..close();
    case 1:
      return _C1.heartPath(c, s * .98);
    case 2:
      return Path()
        ..addOval(Rect.fromCircle(center: Offset(x, y - s * .24), radius: s * .22))
        ..addOval(Rect.fromCircle(center: Offset(x - s * .25, y + s * .08), radius: s * .22))
        ..addOval(Rect.fromCircle(center: Offset(x + s * .25, y + s * .08), radius: s * .22))
        ..addOval(Rect.fromCircle(center: Offset(x, y), radius: s * .14))
        ..moveTo(x, y)
        ..lineTo(x + s * .16, y + s * .5)
        ..lineTo(x - s * .16, y + s * .5)
        ..close();
    default:
      return Path()
        ..moveTo(x, y - s * .5)
        ..quadraticBezierTo(x + s * .13, y - s * .13, x + s * .38, y)
        ..quadraticBezierTo(x + s * .13, y + s * .13, x, y + s * .5)
        ..quadraticBezierTo(x - s * .13, y + s * .13, x - s * .38, y)
        ..quadraticBezierTo(x - s * .13, y - s * .13, x, y - s * .5)
        ..close();
  }
}

/// An ace lying on zero, [wide] by [tall]: a white face with a gold edge, its letter and suit in two corners and the
/// suit large in the middle.
void _c1PlayAce(_C1 k, double wide, double tall, int suit) {
  final c = k.canvas;
  final ink = suit.isEven ? const Color(0xFF17171C) : const Color(0xFFC8102E);
  final face = RRect.fromRectAndRadius(Rect.fromCenter(center: Offset.zero, width: wide, height: tall), Radius.circular(wide * .09));
  c.drawRRect(face.shift(Offset(wide * .05, wide * .07)), k._fill..color = const Color(0x73000000));
  c.drawRRect(face, k._fill..color = const Color(0xFFFFFCF2));
  c.drawRRect(face.deflate(wide * .055), k._pen..color = const Color(0xFFD9AE52)..strokeWidth = wide * .022);
  c.drawRRect(face, k._pen..color = const Color(0xFFE8C06A)..strokeWidth = wide * .04);
  for (var turn = 0; turn < 2; turn++) {
    final at = Offset(-wide * .32, -tall * .35), a = wide * .075, b = wide * .1;
    final letter = Path()
      ..moveTo(at.dx - a, at.dy + b)
      ..lineTo(at.dx, at.dy - b)
      ..lineTo(at.dx + a, at.dy + b)
      ..moveTo(at.dx - a * .55, at.dy + b * .35)
      ..lineTo(at.dx + a * .55, at.dy + b * .35);
    k.stroke(letter, ink, wide * .042);
    k.fill(_c1PlaySuit(suit, at + Offset(0, wide * .27), wide * .19), ink);
    c.rotate(pi);
  }
  k.fill(_c1PlaySuit(suit, Offset.zero, wide * .56), ink);
  if (suit == 0) {
    // The ace of spades is the grand one: gold inlaid in its pip.
    k.fill(_c1PlaySuit(3, Offset(0, wide * .03), wide * .2), const Color(0xFFE8C06A));
    k.ring(Offset.zero, wide * .4, const Color(0x80D9AE52), wide * .018);
  }
}

void _c1PlayAcehigh(_C1 k) {
  final u = k.u;
  const gold = Color(0xFFE8C06A), pale = Color(0xFFFFF0C0);
  final c = k.canvas;
  _c1PlayWash(k, const Color(0xF5121217));
  final pivot = Offset(73 * u, 38 * u);

  // The four suits, embossed in the dark and drifting up: a shadow below, a lit edge above.
  k.each(5, 15, (i, dice, life) {
    final s = (24 + 14 * dice.nextDouble()) * u;
    final at = Offset(k.w * (.1 + .8 * ((i * .23 + dice.nextDouble() * .1) % 1)) + 4 * u * sin(2 * pi * life), k.h + s - (k.h + 2 * s) * life);
    c.save();
    c.translate(at.dx, at.dy);
    c.rotate((dice.nextDouble() - .5) * .7 + .25 * sin(2 * pi * (life + i * .3)));
    final shape = _c1PlaySuit(i % 4, Offset.zero, s);
    c.translate(.5 * u, .6 * u);
    k.fill(shape, const Color(0x80000000));
    c.translate(-1 * u, -1.2 * u);
    k.fill(shape, const Color(0x24E8C06A));
    c.translate(.5 * u, .6 * u);
    k.fill(shape, const Color(0xFF16161B));
    c.restore();
  });

  // The sunburst behind the aces: gold rays stepping out from where the fan is held, a shimmer running across them.
  k.glow(pivot + Offset(0, -14 * u), 46 * u, const Color(0x40E8C06A));
  for (var band = 0; band < 3; band++) {
    final rays = Path();
    for (var i = band; i < 21; i += 3) {
      final a = -pi + (i + .5) * pi / 21, reach = (i.isEven ? 62 : 50) * u;
      rays
        ..moveTo(pivot.dx + cos(a) * 9 * u, pivot.dy + sin(a) * 9 * u)
        ..lineTo(pivot.dx + cos(a - .045) * reach, pivot.dy + sin(a - .045) * reach)
        ..lineTo(pivot.dx + cos(a + .045) * reach, pivot.dy + sin(a + .045) * reach)
        ..close();
    }
    k.fill(rays, gold.withValues(alpha: .1 + .1 * k.pulse(1, band / 3)));
  }
  final arcs = Path();
  for (final r in const [33.0, 34.4, 46.0]) {
    arcs.addArc(Rect.fromCircle(center: pivot, radius: r * u), pi, pi);
  }
  k.stroke(arcs, gold.withValues(alpha: .34), .3 * u);

  // Line work: fans of arcs along the bottom, stepped corners.
  final ground = k.h;
  for (var row = 3; row >= 0; row--) {
    final scales = Path();
    for (var i = -1; i < 11; i++) {
      final at = Offset((i + (row.isOdd ? .5 : 0)) * 10 * u + 5 * u, ground - row * 5 * u);
      for (final r in const [5.0, 3.4, 1.8]) {
        scales.addArc(Rect.fromCircle(center: at, radius: r * u), pi, pi);
      }
    }
    k.stroke(scales, gold.withValues(alpha: (.5 - .12 * row) * (.75 + .25 * k.pulse(1, row / 4))), .28 * u);
  }
  final steps = Path();
  for (final right in const [false, true]) {
    for (var i = 0; i < 3; i++) {
      final inset = (2.2 + 1.5 * i) * u, reach = (15 - 3.5 * i) * u;
      final x = right ? k.w - inset : inset, way = right ? -1.0 : 1.0;
      steps
        ..moveTo(x, 47 * u + reach * 2.2)
        ..lineTo(x, 47 * u)
        ..moveTo(x, ground - 24 * u - reach)
        ..lineTo(x, ground - 24 * u + reach * .2)
        ..moveTo(x + way * 0, 0);
    }
  }
  k.stroke(steps, gold.withValues(alpha: .3), .28 * u);
  k.shade(const [Color(0x00000000), Color(0x99050506)], area: Rect.fromLTRB(0, ground - 24 * u, k.w, ground));

  // The aces: fanned out with a little overshoot, held, then squared up again.
  final t = k.t;
  double spread(double at) {
    final x = at % 1;
    if (x < .14) {
      final f = x / .14 - 1;
      return 1 + 2.7 * f * f * f + 1.7 * f * f;
    }
    if (x < .78) return 1 + .025 * sin(2 * pi * (x - .14) / .64 * 2);
    if (x < .9) return 1 - _c1PlaySmooth((x - .78) / .12);
    return 0;
  }

  final wide = 15.5 * u, tall = 22 * u;
  final sway = -.06 + .035 * k.wave(1, .2);
  for (var i = 0; i < 4; i++) {
    final s = spread(t - i * .012);
    c.save();
    c.translate(pivot.dx + (i - 1.5) * .5 * u, pivot.dy);
    c.rotate(sway + (i - 1.5) * .47 * s);
    c.translate(0, -17 * u - .6 * u * s * (1.5 - (i - 1.5).abs()));
    _c1PlayAce(k, wide, tall, const [2, 3, 1, 0][i]);
    c.restore();
  }
  // Light catching the gold edges.
  final open = spread(t);
  k.sparkle(pivot + Offset(14.5 * u, -27 * u), 3.2 * u * open * k.pulse(2), pale, turn: pi / 4, halo: gold);
  k.sparkle(pivot + Offset(-13 * u, -22 * u), 2.2 * u * open * k.pulse(2, .45), pale, halo: gold);
  k.sparkle(pivot + Offset(1 * u, -30.5 * u), 1.8 * u * k.pulse(3, .7), pale, halo: gold);
}

void _c1PlayAcehighFront(_C1 k) {
  final u = k.u;
  const gold = Color(0xFFE8C06A);
  final c = k.canvas;
  // One card flicked across the lower right corner, turning over as it goes.
  final life = k.loop(1, .32);
  if (life < .36) {
    final f = life / .36;
    final at = Offset((112 - 74 * f) * u, k.h - (62 - 20 * f - 60 * f * f) * u);
    final flip = cos(2 * pi * (f * 1.5 + .1));
    c.save();
    c.translate(at.dx, at.dy);
    c.rotate(-.5 - 2.2 * f);
    c.scale(max(flip.abs(), .04), 1);
    final wide = 13 * u, tall = 18.5 * u;
    if (flip > 0) {
      _c1PlayAce(k, wide, tall, 1);
    } else {
      // Its back: wine red, a gold border and a lattice.
      final back = RRect.fromRectAndRadius(Rect.fromCenter(center: Offset.zero, width: wide, height: tall), Radius.circular(wide * .09));
      c.drawRRect(back, k._fill..color = const Color(0xFF6A0F24));
      final lattice = Path();
      for (var i = -3; i <= 3; i++) {
        lattice
          ..moveTo(i * wide * .16 - tall * .2, -tall * .4)
          ..lineTo(i * wide * .16 + tall * .2, tall * .4)
          ..moveTo(i * wide * .16 + tall * .2, -tall * .4)
          ..lineTo(i * wide * .16 - tall * .2, tall * .4);
      }
      c.save();
      c.clipRRect(back.deflate(wide * .1));
      k.stroke(lattice, const Color(0x99E8C06A), wide * .02);
      c.restore();
      c.drawRRect(back.deflate(wide * .09), k._pen..color = gold..strokeWidth = wide * .03);
      c.drawRRect(back, k._pen..color = const Color(0xFFFFF0C0)..strokeWidth = wide * .035);
    }
    c.restore();
  }
  // Gold glints, most near the edges.
  k.each(9, 77, (i, dice, life) {
    final inset = 28 * u * dice.nextDouble() * dice.nextDouble();
    final at = Offset(i.isEven ? inset : k.w - inset, k.h * ((dice.nextDouble() + .1 * life) % 1));
    final blink = sin(pi * life);
    k.sparkle(at, (1 + 1.7 * dice.nextDouble()) * u * blink, const Color(0xFFFFF6D0), turn: life * pi / 2, halo: gold);
  }, speed: 2);
}

// ---- Arcade ----
// A living 8-bit world, everything on a grid of pixels: a banded night sky with twinkling stars and a moon, clouds
// and two rows of hills scrolling by at their own speeds, coin blocks bobbing over the banner, and along the bottom
// a small hooded hero who runs and jumps for the coins coming at him. A faint scanline rolls down the screen. In
// front: pixel sparkles and the coins that pop out.

/// Adds [wide] by [tall] pixels at ([x], [y]) to the path of their colour in [ink] ([px]: a pixel's side).
void _c1PlayPx(Map<Color, Path> ink, double px, Color color, num x, num y, [num wide = 1, num tall = 1]) =>
    (ink[color] ??= Path()).addRect(Rect.fromLTWH(x * px, y * px, wide * px, tall * px));

/// Adds a sprite, its rows given as letters looked up in [palette] (any other letter is see-through), its top left
/// corner at ([x], [y]).
void _c1PlayPxSprite(Map<Color, Path> ink, double px, int x, int y, List<String> rows, Map<String, Color> palette) {
  for (var r = 0; r < rows.length; r++) {
    final row = rows[r];
    var c = 0;
    while (c < row.length) {
      final color = palette[row[c]];
      var end = c + 1;
      while (end < row.length && row[end] == row[c]) {
        end++;
      }
      if (color != null) _c1PlayPx(ink, px, color, x + c, y + r, end - c);
      c = end;
    }
  }
}

/// Draws what has been gathered in [ink], hard-edged, and empties it.
void _c1PlayPxFlush(_C1 k, Map<Color, Path> ink, Paint paint) {
  for (final entry in ink.entries) {
    k.canvas.drawPath(entry.value, paint..color = entry.key);
  }
  ink.clear();
}

const _c1PlayPxInk = <String, Color>{
  'K': Color(0xFF140C2A),
  'H': Color(0xFF2ED8C0),
  'h': Color(0xFF1A9A94),
  'F': Color(0xFFFFD9A8),
  'S': Color(0xFFFF6A3C),
  'B': Color(0xFFF2F2FF),
  'b': Color(0xFFB4B4E0),
  'L': Color(0xFF4A4AA0),
  'Y': Color(0xFFFFC83C),
  'y': Color(0xFFC8860E),
  'W': Color(0xFFFFF4B0),
  'R': Color(0xFFD85A3C),
  'r': Color(0xFFA03A2C),
  'G': Color(0xFF1E6A52),
  'g': Color(0xFF134438),
  'T': Color(0xFF3A2418),
  'C': Color(0xFF5A4AB4),
  'c': Color(0xFF8C7CE8),
  'D': Color(0xFF3E3090),
};

const _c1PlayPxHero = [
  '..KKKKK...',
  '.KHHHHHK..',
  'KHHHHHHHK.',
  'KHhFFFFFK.',
  'KHhFKFFKK.',
  'KHhFFFFFK.',
  '.KSSSSSK..',
  '..KBBBBK..',
  '..KBBbBK..',
  '..KBBbBK..',
];

/// The hero's legs: three steps of a run, then tucked up for a jump.
const _c1PlayPxLegs = [
  ['..KLK.KLK.', '.KLK...KLK'],
  ['...KLLK...', '...KLLK...'],
  ['..KLKKLK..', '.KLK..KLK.'],
  ['.KLLKKLK..', '.KKK..KK..'],
];

const _c1PlayPxCoin = [
  ['.yyy.', 'yYYYy', 'yYWYy', 'yYWYy', 'yYYYy', '.yyy.'],
  ['..y..', '.yYy.', '.yWy.', '.yWy.', '.yYy.', '..y..'],
  ['..y..', '..Y..', '..W..', '..W..', '..Y..', '..y..'],
];

const _c1PlayPxBlock = ['KKKKKKKK', 'KWYYYYYK', 'KYYWWYyK', 'KYWWWWyK', 'KYWWWWyK', 'KYYWWYyK', 'KYyyyyyK', 'KKKKKKKK'];
const _c1PlayPxBrick = ['KKKKKKKK', 'KRRRKRRK', 'KRRRKRRK', 'KrrrKrrK', 'KKKKKKKK', 'KRKRRRRK', 'KrKrrrrK', 'KKKKKKKK'];
const _c1PlayPxTree = ['..G..', '.GGG.', '.GgG.', 'GGGGG', 'GGgGg', '..T..', '..T..'];
const _c1PlayPxCloud = ['....cccc......', '..ccCCCCcc.cc.', '.cCCCCCCCCcCCc', 'cCCCCCCCCCCCCC', '.DDDDDDDDDDDD.'];

/// Where the arcade's grid sits on this card: a pixel's side, how many rows there are, and how far the grid is moved
/// up so that its last row ends on the card's bottom.
(double, int, double) _c1PlayPxGrid(_C1 k) {
  final px = k.w / 80;
  final rows = (k.h / px).ceil();
  return (px, rows, k.h - rows * px);
}

/// How far along the hero's coin is (0 to 1, four coins a loop): it reaches him at [_c1PlayPxCatch].
const _c1PlayPxCatch = .775;

void _c1PlayArcade(_C1 k) {
  final (px, rows, lift) = _c1PlayPxGrid(k);
  final ink = <Color, Path>{};
  final paint = Paint()..isAntiAlias = false;
  final c = k.canvas;
  c.save();
  c.translate(0, lift);
  void flush() => _c1PlayPxFlush(k, ink, paint);

  // The sky: flat bands, lighter towards the hills, a row of checks where two meet.
  const bands = [Color(0xFF0C0A2A), Color(0xFF120E3A), Color(0xFF19124C), Color(0xFF21175E), Color(0xFF2E1E74), Color(0xFF4A2A8E), Color(0xFF7A3A9E), Color(0xFFB8508E)];
  final ground = rows - 6;
  final edges = [0, 12, 28, (rows * .42).round(), (rows * .6).round(), ground - 30, ground - 20, ground - 12, rows];
  for (var i = 0; i < bands.length; i++) {
    _c1PlayPx(ink, px, bands[i], 0, edges[i] - (i == 0 ? 1 : 0), 80, edges[i + 1] - edges[i] + (i == 0 ? 1 : 0));
  }
  flush();
  for (var i = 1; i < bands.length; i++) {
    for (var x = 0; x < 80; x += 2) {
      _c1PlayPx(ink, px, bands[i], x, edges[i] - 1);
      _c1PlayPx(ink, px, bands[i - 1], x + 1, edges[i]);
    }
  }
  flush();

  // Stars: dots and little crosses, each blinking in steps.
  final sky = Random(5);
  for (var i = 0; i < 30; i++) {
    final x = sky.nextInt(80), y = sky.nextInt(max(ground - 30, 10));
    final beat = ((k.t * 12 + sky.nextDouble() * 12).floor() + i) % 6;
    final color = const [Color(0xFFFFFFFF), Color(0xFFFFF0A8), Color(0xFF9CE8FF)][i % 3];
    if (beat == 0) continue;
    _c1PlayPx(ink, px, color.withValues(alpha: beat == 1 ? .45 : .9), x, y);
    if (i % 5 == 0 && beat > 2) {
      _c1PlayPx(ink, px, color.withValues(alpha: .55), x - 1, y, 3);
      _c1PlayPx(ink, px, color.withValues(alpha: .55), x, y - 1, 1, 3);
    }
  }
  // The moon: a round of pixels with a shaded side and craters.
  const mx = 68, my = 10, mr = 6;
  for (var dy = -mr - 2; dy <= mr + 2; dy++) {
    final glow = sqrt(max(0, (mr + 2.4) * (mr + 2.4) - dy * dy)).round();
    if (glow > 0) _c1PlayPx(ink, px, const Color(0x1FFFF4B0), mx - glow, my + dy, glow * 2 + 1);
  }
  for (var dy = -mr; dy <= mr; dy++) {
    final half = sqrt((mr + .4) * (mr + .4) - dy * dy).floor();
    _c1PlayPx(ink, px, const Color(0xFFFFF2B8), mx - half, my + dy, half * 2 + 1);
    // Its shaded side, lower right.
    final shade = sqrt(max(0, (mr + .4) * (mr + .4) - (dy - 3) * (dy - 3))).floor();
    final from = mx - shade + 5;
    if (from <= mx + half && dy > -3) _c1PlayPx(ink, px, const Color(0xFFD9C27A), max(from, mx - half), my + dy, mx + half - max(from, mx - half) + 1);
  }
  flush();
  _c1PlayPx(ink, px, const Color(0xFFC4A860), mx - 3, my - 3, 2, 2);
  _c1PlayPx(ink, px, const Color(0xFFC4A860), mx + 1, my + 1, 2);
  _c1PlayPx(ink, px, const Color(0xFFC4A860), mx - 2, my + 3);
  _c1PlayPx(ink, px, const Color(0xFFFFFFFF), mx - 2, my - 5, 2);
  flush();

  // Clouds going by, the far ones slower.
  for (final (y, speed, phase) in const [(5, 1, .1), (22, 1, .62), (15, 2, .4)]) {
    final x = (96 * (1 - k.loop(speed, phase))).floor() - 15;
    _c1PlayPxSprite(ink, px, x, y + (speed == 2 ? (rows * .3).round() : 0), _c1PlayPxCloud, _c1PlayPxInk);
  }
  flush();

  // Two rows of hills: the far ones pass once a loop, the near ones twice.
  for (final (base, amp, speed, body, rim, seed) in const [
    (15, 6.0, 1, Color(0xFF3A2484), Color(0xFF5A3AA8), 1.0),
    (8, 5.0, 2, Color(0xFF1E1458), Color(0xFF34207C), 3.4),
  ]) {
    final scroll = (80 * k.loop(speed)).floor();
    for (var x = 0; x < 80; x++) {
      final wx = (x + scroll) % 80;
      final tall = (base + amp * sin(2 * pi * wx / 80 + seed) + amp * .5 * sin(2 * pi * wx / 40 + seed * 2.1)).round();
      _c1PlayPx(ink, px, body, x, ground - tall, 1, tall);
      _c1PlayPx(ink, px, rim, x, ground - tall);
      if (speed == 2 && wx % 16 == 5) _c1PlayPxSprite(ink, px, x - 2, ground - tall - 6, _c1PlayPxTree, _c1PlayPxInk);
    }
    flush();
  }

  // The ground: grass on earth, sliding under the hero's feet.
  final slide = (320 * k.t).floor();
  _c1PlayPx(ink, px, const Color(0xFF2E9A5A), 0, ground, 80, 2);
  _c1PlayPx(ink, px, const Color(0xFF5A3424), 0, ground + 2, 80, 5);
  for (var x = 0; x < 80; x++) {
    final wx = (x + slide) % 8;
    if (wx == 0 || wx == 3) _c1PlayPx(ink, px, const Color(0xFF5AE08A), x, ground);
    if (wx == 5) _c1PlayPx(ink, px, const Color(0xFF1E6A3E), x, ground + 1, 2);
    if (wx == 1) _c1PlayPx(ink, px, const Color(0xFF7A4A30), x, ground + 3, 2);
    if (wx == 6) _c1PlayPx(ink, px, const Color(0xFF3E2216), x, ground + 4, 2);
  }
  flush();

  // The blocks over the banner: the gold ones jump when a coin is knocked out of them.
  final knock = k.loop(2);
  for (var i = 0; i < 4; i++) {
    final gold = i.isEven;
    final hit = gold && (i == 0 ? knock : (knock + .5) % 1) < .1;
    final bob = hit ? -2 : (sin(2 * pi * (k.t * 2 + i * .25)) > .6 ? -1 : 0);
    _c1PlayPxSprite(ink, px, 30 + 8 * i, 16 + (gold ? bob : 0), gold ? _c1PlayPxBlock : _c1PlayPxBrick, _c1PlayPxInk);
  }
  flush();

  // The coin coming at the hero, turning; he jumps and takes it.
  final run = k.loop(4);
  final frame = (k.t * 48).floor();
  const heroX = 24;
  if (run < _c1PlayPxCatch) {
    final x = heroX + 3 + (80 * (_c1PlayPxCatch - run)).round();
    _c1PlayPxSprite(ink, px, x, ground - 19, _c1PlayPxCoin[const [0, 1, 2, 1][frame % 4]], _c1PlayPxInk);
  }
  final jump = (run - _c1PlayPxCatch + .2) / .4;
  final up = jump > 0 && jump < 1 ? (12 * 4 * jump * (1 - jump)).round() : 0;
  final feet = ground - up;
  _c1PlayPxSprite(ink, px, heroX, feet - 12, _c1PlayPxHero, _c1PlayPxInk);
  _c1PlayPxSprite(ink, px, heroX, feet - 2, _c1PlayPxLegs[up > 0 ? 3 : frame % 3], _c1PlayPxInk);
  // His scarf's tail, flapping behind him.
  _c1PlayPx(ink, px, _c1PlayPxInk['S']!, heroX - 2, feet - 6 + (frame.isEven ? 0 : 1), 3);
  _c1PlayPx(ink, px, _c1PlayPxInk['S']!, heroX - 4, feet - 5 - (frame.isEven ? 0 : 1) + (up > 0 ? 1 : 0), 2);
  flush();
  // Dust kicked up behind his feet.
  if (up == 0) {
    final puff = frame % 4;
    _c1PlayPx(ink, px, const Color(0x99B8B8E0), heroX - 1 - puff, ground - 1 - (puff > 1 ? 1 : 0));
    _c1PlayPx(ink, px, const Color(0x55B8B8E0), heroX - 3 - puff, ground - 1);
    flush();
  }

  // Scanlines, and the bright bar that rolls down an old screen.
  final lines = Path();
  for (var y = 0; y < rows; y += 2) {
    lines.addRect(Rect.fromLTWH(0, (y + .6) * px, k.w, px * .4));
  }
  c.drawPath(lines, paint..color = const Color(0x14000000));
  c.restore();
  for (var i = 0; i < 2; i++) {
    final bar = k.h * (((k.loop(1) + i * .5) % 1) * 1.2 - .1);
    k.shade(const [Color(0x00FFFFFF), Color(0x17C8D8FF), Color(0x00FFFFFF)], area: Rect.fromLTRB(0, bar - 9 * k.u, k.w, bar + 9 * k.u));
    k.line(Offset(0, bar), Offset(k.w, bar), const Color(0x1FE0E8FF), .35 * k.u);
  }
}

void _c1PlayArcadeFront(_C1 k) {
  final (px, rows, lift) = _c1PlayPxGrid(k);
  final ink = <Color, Path>{};
  final paint = Paint()..isAntiAlias = false;
  k.canvas.save();
  k.canvas.translate(0, lift);
  final ground = rows - 6;
  final frame = (k.t * 48).floor();
  // The coins knocked out of the gold blocks: up, a turn, and gone in a sparkle.
  final knock = k.loop(2);
  for (var i = 0; i < 2; i++) {
    final life = ((i == 0 ? knock : (knock + .5) % 1)) / .34;
    if (life >= 1) continue;
    final x = 31 + 16 * i, y = 9 - (9 * _c1PlayEase(life)).round();
    if (life < .75) {
      _c1PlayPxSprite(ink, px, x + 1, y, _c1PlayPxCoin[const [0, 1, 2, 1][frame % 4]], _c1PlayPxInk);
    } else {
      final reach = life < .88 ? 2 : 4;
      for (final (dx, dy) in const [(1, 0), (-1, 0), (0, 1), (0, -1)]) {
        _c1PlayPx(ink, px, const Color(0xFFFFF4B0), x + 3 + dx * reach, y + 3 + dy * reach);
      }
    }
  }
  // The hero's coin, taken: a burst where it was.
  final run = k.loop(4);
  if (run >= _c1PlayPxCatch && run < _c1PlayPxCatch + .14) {
    final reach = 1 + ((run - _c1PlayPxCatch) / .14 * 4).floor();
    for (final (dx, dy) in const [(1, 0), (-1, 0), (0, 1), (0, -1), (1, 1), (-1, -1), (1, -1), (-1, 1)]) {
      final far = dx != 0 && dy != 0 ? (reach * .7).round() : reach;
      _c1PlayPx(ink, px, dx == 0 || dy == 0 ? const Color(0xFFFFF4B0) : const Color(0xFFFFC83C), 29 + dx * far, ground - 17 + dy * far);
    }
  }
  // Sparkles in pixels: a dot, a cross, a bigger cross, four dots flying apart.
  k.each(9, 61, (i, dice, life) {
    final inset = (22 * dice.nextDouble() * dice.nextDouble()).floor();
    final x = i.isEven ? 1 + inset : 78 - inset, y = (rows * dice.nextDouble()).floor();
    final color = const [Color(0xFFFFF4B0), Color(0xFF9CE8FF), Color(0xFFFF9CD8)][i % 3];
    final step = (life * 5).floor();
    if (step == 0 || step == 4) {
      _c1PlayPx(ink, px, color, x, y);
    } else if (step == 3) {
      for (final (dx, dy) in const [(2, 0), (-2, 0), (0, 2), (0, -2)]) {
        _c1PlayPx(ink, px, color.withValues(alpha: .7), x + dx, y + dy);
      }
    } else {
      _c1PlayPx(ink, px, color, x - step, y, step * 2 + 1);
      _c1PlayPx(ink, px, color, x, y - step, 1, step * 2 + 1);
      _c1PlayPx(ink, px, const Color(0xFFFFFFFF), x, y);
    }
  }, speed: 2);
  _c1PlayPxFlush(k, ink, paint);
  k.canvas.restore();
}

// ---- Turbo ----
// Racing, in red, white and carbon black: a checkered ribbon waving along the top, a rev counter in the upper right
// whose needle sweeps up to the red line and drops back on each shift, with shift lights over it, and at the bottom
// a road rushing at the viewer under a red dusk, the tail lights of the cars ahead drawn out into streaks. In front:
// speed streaks at the edges and sparks.

/// How hard the engine is revving (0 to 1): up through a gear, a drop on the shift, three gears a loop.
double _c1PlayRevs(_C1 k) {
  final seg = k.loop(3);
  final revs = seg < .82 ? .28 + .68 * pow(seg / .82, .8) : .96 - .68 * _c1PlaySmooth((seg - .82) / .18);
  return revs + .012 * revs * k.wave(60);
}

void _c1PlayTurbo(_C1 k) {
  final u = k.u;
  final c = k.canvas;
  const red = Color(0xFFE5202E), hot = Color(0xFFFF5A3C), white = Color(0xFFF4F4F6), carbon = Color(0xFF0C0C10);
  _c1PlayWash(k, const Color(0xF5140A0C));
  // The road. Its far end is where everything rushes out of.
  final ground = k.h, horizon = ground - 33 * u, drop = ground - horizon;
  final far = Offset(50 * u, horizon);
  k.shade(const [Color(0x00E5202E), Color(0x47C81A2A), Color(0xB8FF5A3C)], area: Rect.fromLTRB(0, horizon - 30 * u, k.w, horizon), stops: const [0, .65, 1]);
  k.glow(far, 26 * u, const Color(0x99FFB48A));
  k.speedLines(far, 36 * u, k.h, 22, 4, const Color(0x0BFFFFFF), spin: (k.t * 24).floor() * .7);
  k.fill(k.ridgePath(horizon + .5 * u, 5 * u, 6, sharp: .2, shift: .3), const Color(0xFF1C0A0E));
  c.drawRect(Rect.fromLTRB(0, horizon, k.w, ground), k._fill..color = const Color(0xFF1C0A0E));
  double half(double y) => (1.2 + 78 * (y - horizon) / drop) * u;
  final road = Path()..addPolygon([Offset(far.dx - half(horizon), horizon), Offset(far.dx + half(horizon), horizon), Offset(far.dx + half(ground), ground), Offset(far.dx - half(ground), ground)], true);
  k.fill(road, const Color(0xFF15151B));
  k.shade(const [Color(0x66E5202E), Color(0x00E5202E)], area: Rect.fromLTRB(0, horizon, k.w, horizon + 12 * u));
  // Kerbs and lane dashes, coming at the viewer: evenly spaced along the road, so crowded near its far end.
  final flow = k.loop(6);
  final kerbRed = Path(), kerbWhite = Path(), dashes = Path();
  double screen(double z) => horizon + drop / z;
  void band(Path path, double z0, double z1, double from, double to) {
    if (z1 <= .5) return;
    final y0 = min(screen(max(z0, .5)), ground + u), y1 = screen(z1);
    for (final side in const [-1.0, 1.0]) {
      path.addPolygon([
        Offset(far.dx + side * half(y0) * from, y0),
        Offset(far.dx + side * half(y0) * to, y0),
        Offset(far.dx + side * half(y1) * to, y1),
        Offset(far.dx + side * half(y1) * from, y1),
      ], true);
    }
  }

  for (var j = 0; j < 9; j++) {
    final z = 2 * j - 2 * flow;
    band(kerbRed, z, z + 1, 1, 1.1);
    band(kerbWhite, z + 1, z + 2, 1, 1.1);
    band(dashes, z + .2, z + .9, .315, .35);
  }
  k.fill(kerbWhite, white);
  k.fill(kerbRed, red);
  k.fill(dashes, const Color(0xE6F4F4F6));
  band(Path(), 0, 0, 0, 0);
  k.stroke(Path()..addPolygon([Offset(far.dx - half(horizon), horizon), Offset(far.dx - half(ground), ground)], false), const Color(0x66FFFFFF), .3 * u);
  k.stroke(Path()..addPolygon([Offset(far.dx + half(horizon), horizon), Offset(far.dx + half(ground), ground)], false), const Color(0x66FFFFFF), .3 * u);

  // The cars ahead: two pairs of tail lights, each drawn out into streaks down the road.
  for (final (lane, phase, depth) in const [(-.66, .0, 5.2), (.02, .5, 8.0), (.68, .27, 11.0)]) {
    final z = depth + 1.2 * k.wave(1, phase), weave = lane + .05 * k.wave(2, phase);
    final yc = screen(z), yt = screen(z * .3);
    for (final lamp in const [-.085, .085]) {
      final a = Offset(far.dx + half(yc) * (weave + lamp), yc), b = Offset(far.dx + half(yt) * (weave + lamp), yt);
      final streak = Path()..addPolygon([a.translate(-.12 * u, 0), a.translate(.12 * u, 0), b.translate(half(yt) * .035, 0), b.translate(-half(yt) * .035, 0)], true);
      k.fill(streak, const Color(0x73FF2A3A));
      k.line(a, Offset.lerp(a, b, .55)!, const Color(0xD9FF6A5A), .22 * u);
      k.glow(a, half(yc) * .22 + u, const Color(0xCCFF2A3A));
      k.disc(a, half(yc) * .035 + .22 * u, const Color(0xFFFFD8D0));
    }
    // The car itself, a dark shape between its lights.
    c.drawRRect(RRect.fromRectAndRadius(Rect.fromCenter(center: Offset(far.dx + half(yc) * weave, yc - half(yc) * .07), width: half(yc) * .3, height: half(yc) * .17), Radius.circular(half(yc) * .04)), k._fill..color = const Color(0xFF07070A));
  }
  // The viewer's own lights on the road, and the dark at its edges.
  k.glow(Offset(50 * u, ground + 8 * u), 46 * u, const Color(0x30FFF0E0));

  // The checkered ribbon along the top, waving.
  const columns = 31;
  final step = k.w / (columns - 1), tall = 2.9 * u;
  double wave(double x) => 4.3 * u + 1.3 * u * sin(2 * pi * (x / (58 * u) - 2 * k.t)) + .6 * u * sin(2 * pi * (x / (23 * u) - 3 * k.t));
  final light = Path(), dark = Path(), shadow = Path(), top = Path(), bottom = Path();
  for (var i = -1; i < columns; i++) {
    final x0 = i * step, x1 = x0 + step, y0 = wave(x0), y1 = wave(x1);
    for (var row = 0; row < 2; row++) {
      ((i + row).isEven ? light : dark).addPolygon([Offset(x0, y0 + (row - 1) * tall), Offset(x1, y1 + (row - 1) * tall), Offset(x1, y1 + row * tall), Offset(x0, y0 + row * tall)], true);
    }
    // The folds that face away from the light.
    if (y1 - y0 > step * .14) shadow.addPolygon([Offset(x0, y0 - tall), Offset(x1, y1 - tall), Offset(x1, y1 + tall), Offset(x0, y0 + tall)], true);
    i == -1 ? top.moveTo(x0, y0 - tall) : top.lineTo(x0, y0 - tall);
    i == -1 ? bottom.moveTo(x0, y0 + tall) : bottom.lineTo(x0, y0 + tall);
  }
  c.save();
  c.translate(0, 1.1 * u);
  k.fill(Path()..addPath(light, Offset.zero)..addPath(dark, Offset.zero), const Color(0x8C000000));
  c.restore();
  k.fill(light, white);
  k.fill(dark, carbon);
  k.fill(shadow, const Color(0x52000000));
  k.stroke(top, red, .5 * u);
  k.stroke(bottom, red, .5 * u);

  // The rev counter.
  final dial = Offset(73.5 * u, 24.5 * u), r = 14.2 * u;
  final revs = _c1PlayRevs(k);
  final redline = ((revs - .8) / .16).clamp(0.0, 1.0);
  k.glow(dial, r * 2.3, Color.fromRGBO(255, 50, 50, .22 + .4 * redline));
  k.disc(dial + Offset(.6 * u, .9 * u), r * 1.02, const Color(0xA6000000));
  k.disc(dial, r, const Color(0xFF30323A));
  c.drawArc(Rect.fromCircle(center: dial, radius: r * .96), pi * 1.05, pi * .6, false, k._pen..color = const Color(0xB3C8CCD6)..strokeWidth = r * .05);
  k.disc(dial, r * .89, carbon);
  k.ring(dial, r * .89, const Color(0xFF07070A), r * .035);
  // Its scale: from the lower left round over the top to the lower right, the last stretch in red.
  double angle(double v) => pi * .75 + pi * 1.5 * v;
  final minor = Path(), major = Path(), danger = Path();
  for (var i = 0; i <= 32; i++) {
    final a = angle(i / 32), big = i % 4 == 0;
    final p = dial + Offset.fromDirection(a, r * .8), q = dial + Offset.fromDirection(a, r * (big ? .62 : .71));
    (i >= 26 ? danger : (big ? major : minor))
      ..moveTo(p.dx, p.dy)
      ..lineTo(q.dx, q.dy);
  }
  k.stroke(minor, const Color(0xFF8A8E98), r * .022);
  k.stroke(major, white, r * .05);
  k.stroke(danger, red, r * .05);
  c.drawArc(Rect.fromCircle(center: dial, radius: r * .82), angle(26 / 32), angle(1) - angle(26 / 32), false, k._pen..color = red..strokeWidth = r * .06);
  c.drawArc(Rect.fromCircle(center: dial, radius: r * .82), angle(0), angle(26 / 32) - angle(0), false, k._pen..color = const Color(0xFF5A5E68)..strokeWidth = r * .025);
  // The gear it is in: three pips, lit one more with each shift.
  final gear = (k.t * 3).floor() % 3;
  for (var i = 0; i < 3; i++) {
    c.drawRRect(
      RRect.fromRectAndRadius(Rect.fromCenter(center: dial + Offset((i - 1) * r * .2, r * .52), width: r * .14, height: r * .2), Radius.circular(r * .03)),
      k._fill..color = i <= gear ? hot : const Color(0xFF2A2C33),
    );
  }
  // The needle, with the light it throws.
  final a = angle(revs);
  final tip = dial + Offset.fromDirection(a, r * .76), side = Offset.fromDirection(a + pi / 2, r * .045), tail = dial - Offset.fromDirection(a, r * .16);
  k.line(dial, tip, const Color(0x40FF3A2A), r * .16);
  k.fill(Path()..addPolygon([tail + side, tail - side, tip], true), red);
  k.line(dial, Offset.lerp(dial, tip, .9)!, const Color(0xFFFFB0A0), r * .02);
  k.disc(dial, r * .13, const Color(0xFF1C1D22));
  k.ring(dial, r * .13, const Color(0xFF8A8E98), r * .025);
  k.disc(dial, r * .05, red);
  // Glass: a soft shine over the upper left.
  c.drawArc(Rect.fromCircle(center: dial, radius: r * .7), pi * 1.1, pi * .38, false, k._pen..color = const Color(0x14FFFFFF)..strokeWidth = r * .22);

  // The shift lights over it: green, amber, red as the revs climb, all flashing at the red line.
  final flash = revs > .92 && (k.t * 72).floor().isEven;
  for (var i = 0; i < 9; i++) {
    final at = dial + Offset.fromDirection(pi * (1.22 + .56 * i / 8), r * 1.17);
    final on = revs > .34 + i * .065;
    final color = flash ? const Color(0xFFBFE4FF) : const [Color(0xFF3CE86A), Color(0xFFFFC83C), red][i ~/ 3];
    k.disc(at, r * .075, const Color(0xFF07070A));
    if (on || flash) {
      k.disc(at, r * .13, color.withValues(alpha: .3));
      k.disc(at, r * .058, color);
    } else {
      k.disc(at, r * .05, const Color(0xFF2A2C33));
    }
  }
}

void _c1PlayTurboFront(_C1 k) {
  final u = k.u;
  final far = Offset(50 * u, k.h - 33 * u);
  // Speed streaks flung out past the edges.
  k.each(11, 13, (i, dice, life) {
    final side = i.isEven ? -1.0 : 1.0;
    final a = (side > 0 ? 0 : pi) + (dice.nextDouble() - .5) * 2.1;
    final from = (34 + 22 * dice.nextDouble()) * u + 60 * u * life * life;
    final len = (5 + 16 * life) * u;
    final p = far + Offset.fromDirection(a, from), q = far + Offset.fromDirection(a, from + len);
    final fade = sin(pi * life);
    k.line(p, q, (i % 3 == 0 ? const Color(0xFFFF4A3C) : const Color(0xFFFFFFFF)).withValues(alpha: .5 * fade), (.25 + .5 * life) * u);
  }, speed: 3);
  // Sparks off the kerbs, from the bottom corners.
  k.each(12, 29, (i, dice, life) {
    final side = i.isEven ? -1.0 : 1.0;
    final vx = side * (8 + 26 * dice.nextDouble()), vy = -(18 + 34 * dice.nextDouble());
    Offset where(double f) => Offset(k.w / 2 + side * 46 * u + vx * f * u, k.h - 2 * u + (vy * f + 50 * f * f) * u);
    final fade = 1 - life;
    k.line(where(life), where(max(0, life - .05)), Color.fromRGBO(255, 190, 90, fade), (.35 + .3 * dice.nextDouble()) * u);
    k.disc(where(life), .3 * u, Color.fromRGBO(255, 244, 214, fade));
  }, speed: 3);
}

// ---- Champion ----
// The winner's stage: a golden cup in the upper right with a laurel wreath behind it and a shine that sweeps across
// it, two spotlights swinging up from the bottom corners, and a crowd along the bottom holding up lights. In front:
// confetti and paper streamers coming down, turning as they fall.

void _c1PlayChampion(_C1 k) {
  final u = k.u;
  final c = k.canvas;
  const gold = Color(0xFFFFC83C), pale = Color(0xFFFFEEA8), deep = Color(0xFFB87410), dark = Color(0xFF7A4A06);
  _c1PlayWash(k, const Color(0xF50E1230));
  final ground = k.h;
  final cup = Offset(74 * u, 18.5 * u + .4 * u * k.wave(1));

  // The spotlights: each a wide soft beam with a brighter one inside it.
  for (final (x, lean, phase, tint) in const [(4.0, .42, .0, Color(0xFFBFD4FF)), (96.0, -.42, .5, Color(0xFFFFE2A0))]) {
    final a = -pi / 2 + lean + .22 * k.wave(1, phase);
    final from = Offset(x * u, ground + 6 * u);
    for (final (wide, alpha) in const [(.16, .055), (.07, .07)]) {
      k.fill(
        Path()..addPolygon([from, from + Offset.fromDirection(a - wide, k.h * 1.4), from + Offset.fromDirection(a + wide, k.h * 1.4)], true),
        tint.withValues(alpha: alpha),
      );
    }
  }
  // The light on the cup, and rays turning behind it.
  k.glow(cup, 40 * u, const Color(0x5CFFC040));
  k.speedLines(cup, 16 * u, 36 * u, 20, 8, const Color(0x1CFFD060), spin: 2 * pi * k.loop(1), thick: 3);

  // The wreath: two branches of laurel curving up round the cup.
  final wreath = cup + Offset(0, 1.2 * u);
  final leavesDark = Path(), leavesLight = Path(), stems = Path();
  for (final side in const [-1.0, 1.0]) {
    for (var j = 0; j < 10; j++) {
      final turn = pi / 2 - side * (.26 + j * .265);
      final at = wreath + Offset(cos(turn), sin(turn)) * (15.2 * u);
      final along = atan2(-cos(turn) * side, sin(turn) * side) + .05 * k.wave(2, j * .08 + (side > 0 ? .3 : 0));
      final length = (5.6 - j * .2) * u;
      leavesDark.addPath(_C1.petalPath(at, along + side * .62, length, 2.3 * u), Offset.zero);
      leavesLight.addPath(_C1.petalPath(at, along - side * .5, length * .92, 2.1 * u), Offset.zero);
    }
    stems.addArc(Rect.fromCircle(center: wreath, radius: 15.2 * u), pi / 2 - side * .2, -side * 2.5);
  }
  k.stroke(stems, const Color(0xFF14503A), .6 * u);
  k.fill(leavesDark, const Color(0xFF1C7A52));
  k.fill(leavesLight, const Color(0xFF3CC47E));
  k.stroke(leavesLight, const Color(0xFF14503A), .22 * u);

  // The cup. Handles first, then the bowl, its stem and its foot on a dark plinth.
  Offset p(double x, double y) => cup + Offset(x * u, y * u);
  final handles = Path();
  for (final side in const [-1.0, 1.0]) {
    handles
      ..moveTo(p(side * 6.9, -8.4).dx, p(0, -8.4).dy)
      ..cubicTo(p(side * 12.6, -9.6).dx, p(0, -9.6).dy, p(side * 12.2, -1.8).dx, p(0, -1.8).dy, p(side * 4.8, -1.4).dx, p(0, -1.4).dy);
  }
  k.stroke(handles, dark, 2.1 * u);
  k.stroke(handles, gold, 1.35 * u);
  k.stroke(handles, pale, .35 * u);
  k.fill(Path()..addPolygon([p(-6.6, 8.2), p(6.6, 8.2), p(7.4, 11.6), p(-7.4, 11.6)], true), const Color(0xFF0A0C1C));
  c.drawRect(Rect.fromPoints(p(-7.4, 11), p(7.4, 11.6)), k._fill..color = const Color(0xFF242A4A));
  c.drawRRect(RRect.fromRectAndRadius(Rect.fromPoints(p(-2.8, 9), p(2.8, 10.6)), Radius.circular(.3 * u)), k._fill..color = deep);
  final body = Path()
    ..moveTo(p(-7.2, -10.5).dx, p(0, -10.5).dy)
    ..lineTo(p(7.2, 0).dx, p(0, -10.5).dy)
    ..cubicTo(p(7.2, 0).dx, p(0, -3.5).dy, p(4.6, 0).dx, p(0, .3).dy, p(1.5, 0).dx, p(0, 1.5).dy)
    ..lineTo(p(1.1, 0).dx, p(0, 4.2).dy)
    ..cubicTo(p(1.1, 0).dx, p(0, 5.3).dy, p(3.8, 0).dx, p(0, 5.4).dy, p(4.4, 0).dx, p(0, 6.6).dy)
    ..lineTo(p(5.4, 0).dx, p(0, 6.6).dy)
    ..lineTo(p(5.4, 0).dx, p(0, 8.2).dy)
    ..lineTo(p(-5.4, 0).dx, p(0, 8.2).dy)
    ..lineTo(p(-5.4, 0).dx, p(0, 6.6).dy)
    ..lineTo(p(-4.4, 0).dx, p(0, 6.6).dy)
    ..cubicTo(p(-3.8, 0).dx, p(0, 5.4).dy, p(-1.1, 0).dx, p(0, 5.3).dy, p(-1.1, 0).dx, p(0, 4.2).dy)
    ..lineTo(p(-1.5, 0).dx, p(0, 1.5).dy)
    ..cubicTo(p(-4.6, 0).dx, p(0, .3).dy, p(-7.2, 0).dx, p(0, -3.5).dy, p(-7.2, 0).dx, p(0, -10.5).dy)
    ..close();
  k.fill(body, gold);
  c.save();
  c.clipPath(body);
  // Cel bands: a shadow down the right, a light strip on the left, then the shine that sweeps across.
  c.drawRect(Rect.fromPoints(p(2.6, -12), p(9, 9)), k._fill..color = const Color(0xFFE39A16));
  c.drawRect(Rect.fromPoints(p(5.2, -12), p(9, 9)), k._fill..color = deep);
  c.drawRect(Rect.fromPoints(p(-5.6, -12), p(-4.2, 9)), k._fill..color = pale);
  c.drawRect(Rect.fromPoints(p(-8, 6.6), p(8, 7.1)), k._fill..color = pale);
  final sweep = k.loop(1, .15) / .4;
  if (sweep < 1) {
    final x = -13 + 26 * _c1PlaySmooth(sweep);
    k.fill(Path()..addPolygon([p(x, -12), p(x + 2.6, -12), p(x - 2.4, 9), p(x - 5, 9)], true), const Color(0xCCFFFFFF));
    k.fill(Path()..addPolygon([p(x + 3.6, -12), p(x + 4.4, -12), p(x - .6, 9), p(x - 1.4, 9)], true), const Color(0x8CFFFFFF));
  }
  c.restore();
  k.stroke(body, dark, .34 * u);
  c.drawOval(Rect.fromCenter(center: p(0, 2.7), width: 4 * u, height: 1.7 * u), k._fill..color = gold);
  c.drawOval(Rect.fromCenter(center: p(0, 2.7), width: 4 * u, height: 1.7 * u), k._pen..color = dark..strokeWidth = .3 * u);
  // Its rim, with the dark inside of the bowl.
  c.drawOval(Rect.fromCenter(center: p(0, -10.5), width: 14.8 * u, height: 3 * u), k._fill..color = pale);
  c.drawOval(Rect.fromCenter(center: p(0, -10.4), width: 12.6 * u, height: 1.9 * u), k._fill..color = dark);
  c.drawOval(Rect.fromCenter(center: p(0, -10.5), width: 14.8 * u, height: 3 * u), k._pen..color = dark..strokeWidth = .3 * u);
  // The mark on it: a star, stamped.
  k.fill(_C1.starPath(p(.25, -4.5), 2.9 * u, inner: .48), deep);
  k.fill(_C1.starPath(p(0, -4.8), 2.9 * u, inner: .48), pale);
  k.sparkle(p(-5.4, -10.8), 3 * u * (.35 + .65 * k.pulse(2)), const Color(0xFFFFFFFF), turn: pi / 4, halo: gold);
  k.sparkle(p(6.2, -2), 1.8 * u * k.pulse(2, .5), const Color(0xFFFFFFFF), halo: gold);

  // A few far-off bits of confetti round the stage.
  k.each(10, 37, (i, dice, life) {
    final at = Offset(k.w * dice.nextDouble() + 3 * u * sin(2 * pi * (life * 2 + i)), 62 * u * life - 4 * u);
    final flip = sin(2 * pi * (life * 4 + dice.nextDouble()));
    c.save();
    c.translate(at.dx, at.dy);
    c.rotate(dice.nextDouble() * pi + life * 3);
    c.drawRect(Rect.fromCenter(center: Offset.zero, width: 1.5 * u, height: .9 * u * flip.abs() + .15 * u), k._fill..color = const [Color(0xFFFF5A8A), Color(0xFF4DD8FF), gold, Color(0xFFFFFFFF)][i % 4].withValues(alpha: .55 * sin(pi * life)));
    c.restore();
  });

  // The crowd: a far row and a near one, hands up, holding lights.
  k.shade(const [Color(0x00060814), Color(0xCC060814)], area: Rect.fromLTRB(0, ground - 26 * u, k.w, ground));
  final dice = Random(12);
  for (final (row, base, size, color) in const [(0, 9.5, 2.1, Color(0xFF1E2550)), (1, 3.4, 3.0, Color(0xFF05060F))]) {
    final heads = Path(), arms = Path();
    final count = row == 0 ? 20 : 14;
    for (var i = 0; i < count; i++) {
      final x = (i + .2 + .6 * dice.nextDouble()) / count * k.w;
      final y = ground - (base + 1.6 * dice.nextDouble()) * u + .4 * u * sin(2 * pi * (k.t * 2 + dice.nextDouble()));
      heads
        ..addOval(Rect.fromCircle(center: Offset(x, y), radius: size * u))
        ..addOval(Rect.fromCenter(center: Offset(x, y + size * 2.6 * u), width: size * 4.2 * u, height: size * 4 * u));
      if (dice.nextDouble() < .5) {
        final way = dice.nextBool() ? 1.0 : -1.0;
        final hand = Offset(x + way * size * 1.5 * u + .5 * u * sin(2 * pi * (k.t * 2 + i * .13)), y - size * 2.3 * u - .5 * u * k.pulse(2, i * .2));
        arms
          ..moveTo(x + way * size * 1.5 * u, y + size * 1.4 * u)
          ..lineTo(hand.dx, hand.dy);
        // The light in that hand.
        if (i % 2 == row) {
          k.disc(hand, size * .9 * u, const Color(0x38CFE2FF));
          k.disc(hand, size * .32 * u, const Color(0xFFF2F7FF));
        }
      }
    }
    k.fill(heads, color);
    k.stroke(arms, color, size * .75 * u);
  }
  // Cameras flashing in the crowd, and soft lights hanging over it.
  k.each(5, 44, (i, dice, life) {
    final at = Offset(k.w * dice.nextDouble(), ground - (3 + 8 * dice.nextDouble()) * u);
    if (life < .18) k.sparkle(at, 3.2 * u * sin(pi * life / .18), const Color(0xFFFFFFFF), halo: const Color(0xFFBFD4FF));
  }, speed: 2);
  k.each(9, 71, (i, dice, life) {
    final at = Offset(k.w * dice.nextDouble(), ground - (8 + 20 * dice.nextDouble()) * u - 5 * u * life);
    final fade = sin(pi * life), r = (1.2 + 2.2 * dice.nextDouble()) * u;
    k.disc(at, r, const [Color(0xFFFFD27A), Color(0xFF9CC0FF), Color(0xFFFF9CC8)][i % 3].withValues(alpha: .17 * fade));
  });
}

void _c1PlayChampionFront(_C1 k) {
  final u = k.u;
  final c = k.canvas;
  const inks = [Color(0xFFFF4A7A), Color(0xFF3CCBFF), Color(0xFFFFC83C), Color(0xFFFFFFFF), Color(0xFF7CF29A), Color(0xFFB07CFF)];
  // Confetti: slips of paper tumbling down, one side lighter than the other, most of it down the card's sides.
  k.each(16, 19, (i, dice, life) {
    final inset = 44 * u * dice.nextDouble() * dice.nextDouble();
    final x = (i.isEven ? inset : k.w - inset) + 5 * u * sin(2 * pi * (life * 2 + dice.nextDouble()));
    final at = Offset(x, k.h * (life * 1.12 - .06));
    final flip = cos(2 * pi * (life * (3 + i % 3) + dice.nextDouble()));
    final wide = (1.8 + 1.6 * dice.nextDouble()) * u, tall = wide * (.5 + .3 * dice.nextDouble());
    final ink = inks[i % inks.length];
    c.save();
    c.translate(at.dx, at.dy);
    c.rotate(dice.nextDouble() * pi + 2 * pi * life * (i.isEven ? 1 : -1));
    c.scale(1, max(flip.abs(), .08));
    if (i % 5 == 4) {
      // A paper triangle now and then.
      k.fill(Path()..addPolygon([Offset(-wide * .6, tall), Offset(wide * .6, tall), Offset(0, -tall)], true), flip > 0 ? ink : Color.lerp(ink, const Color(0xFF000000), .35)!);
    } else {
      c.drawRect(Rect.fromCenter(center: Offset.zero, width: wide, height: tall * 2), k._fill..color = flip > 0 ? ink : Color.lerp(ink, const Color(0xFF000000), .35)!);
      if (flip > 0) c.drawRect(Rect.fromLTWH(-wide / 2, -tall, wide, tall * .5), k._fill..color = const Color(0x59FFFFFF));
    }
    c.restore();
  });
  // Streamers: curls of ribbon winding down.
  for (final (x0, phase, ink, sway) in const [(3.0, .0, 2, .3), (95.0, .35, 0, -1.0), (88.0, .7, 1, 1.0)]) {
    final life = k.loop(1, phase);
    final top = k.h * (life * 1.5 - .4);
    final curl = Path(), lit = Path();
    for (var j = 0; j <= 22; j++) {
      final f = j / 22;
      final wind = 2 * pi * (f * 2.6 - life * 3);
      final at = Offset((x0 + sway * 4 * f) * u + 2.4 * u * sin(wind), top + 26 * u * f);
      j == 0 ? curl.moveTo(at.dx, at.dy) : curl.lineTo(at.dx, at.dy);
      // The ribbon's lit face: where it turns towards the eye.
      if (cos(wind) > 0) {
        final next = Offset((x0 + sway * 4 * (f + .03)) * u + 2.4 * u * sin(wind + .5), top + 26 * u * (f + .03));
        lit
          ..moveTo(at.dx, at.dy)
          ..lineTo(next.dx, next.dy);
      }
    }
    k.stroke(curl, Color.lerp(inks[ink], const Color(0xFF000000), .3)!, 1.1 * u);
    k.stroke(lit, inks[ink], 1.1 * u);
  }
}

// ---- Drop zone ----
// Falling towards the map: far below, an island in the sea under a faint grid, with the storm's wall closing in on
// it in electric violet; clouds between; supply crates under orange and white parachutes swinging as they drop away,
// the nearest hanging in the upper right. In front: a wisp of cloud going by and one parachute passing close.

/// A supply crate under its parachute. [top] is the middle of the canopy's rim, [s] the canopy's width, [swing] how
/// far it has swung (radians).
void _c1PlayChute(_C1 k, Offset top, double s, double swing, {double light = 1}) {
  final c = k.canvas;
  c.save();
  c.translate(top.dx, top.dy - s * .5);
  c.rotate(swing);
  c.translate(0, s * .5);
  const orange = Color(0xFFFF7A2A), cream = Color(0xFFFFF4E2);
  final tall = s * .56;
  Offset on(double m, double f) => Offset(m * s / 2 * sin(f * pi / 2), -tall * cos(f * pi / 2));
  const ribs = [-1.0, -.62, -.22, .22, .62, 1.0];
  // The canopy, gore by gore, its rim scalloped between the ribs.
  for (var i = 0; i < 5; i++) {
    final gore = Path()..moveTo(0, -tall);
    for (var j = 1; j <= 6; j++) {
      final p = on(ribs[i], j / 6);
      gore.lineTo(p.dx, p.dy);
    }
    final mid = (ribs[i] + ribs[i + 1]) / 2 * s / 2, end = on(ribs[i + 1], 1);
    gore.quadraticBezierTo(mid, -tall * .2, end.dx, end.dy);
    for (var j = 5; j >= 1; j--) {
      final p = on(ribs[i + 1], j / 6);
      gore.lineTo(p.dx, p.dy);
    }
    gore.close();
    final base = i.isEven ? orange : cream;
    k.fill(gore, Color.lerp(base, const Color(0xFF3A2A4A), (i > 2 ? .16 * (i - 2) : 0) + (1 - light) * .5)!);
  }
  // A light along its crown, the lines down to the crate.
  c.drawArc(Rect.fromCenter(center: Offset(0, -tall * .08), width: s * .7, height: tall * 1.6), pi * 1.2, pi * .3, false, k._pen..color = const Color(0x80FFFFFF)..strokeWidth = s * .03);
  final lines = Path();
  final box = Rect.fromCenter(center: Offset(0, s * .92), width: s * .44, height: s * .36);
  for (var i = 0; i < 6; i++) {
    final from = on(ribs[i], 1);
    lines
      ..moveTo(from.dx, from.dy)
      ..lineTo(i < 3 ? box.left + s * .04 : box.right - s * .04, box.top);
  }
  k.stroke(lines, const Color(0xCC1A2030), s * .014 + .12 * k.u);
  // The crate: planks, a frame with a brace across it, a lamp on its lid.
  final wood = Color.lerp(const Color(0xFFD9A860), const Color(0xFF3A2A4A), (1 - light) * .5)!;
  final frame = Color.lerp(const Color(0xFF7A4A22), const Color(0xFF2A1A30), (1 - light) * .5)!;
  c.drawRect(box, k._fill..color = wood);
  c.drawRect(Rect.fromLTRB(box.center.dx + box.width * .18, box.top, box.right, box.bottom), k._fill..color = const Color(0x40000000));
  final brace = Path()
    ..addRect(box.deflate(s * .02))
    ..moveTo(box.left, box.top)
    ..lineTo(box.right, box.bottom)
    ..moveTo(box.right, box.top)
    ..lineTo(box.left, box.bottom);
  k.stroke(brace, frame, s * .04);
  c.drawRect(Rect.fromLTRB(box.left - s * .02, box.top - s * .035, box.right + s * .02, box.top + s * .02), k._fill..color = frame);
  final lamp = Offset(0, box.top - s * .06);
  k.disc(lamp, s * .12 * k.pulse(6), const Color(0x6640E8FF));
  k.disc(lamp, s * .035, const Color(0xFFBFF6FF));
  c.restore();
}

void _c1PlayDropzone(_C1 k) {
  final u = k.u;
  final c = k.canvas;
  // The sea, far below.
  _c1PlayWash(k, const Color(0xF50F3E60), to: 70);
  // The island: shallows, a beach, grass, woods, a lake, a hill, roads between its few buildings.
  final isle = Offset(56 * u, 29 * u);
  c.save();
  c.translate(isle.dx, isle.dy);
  c.rotate(-.12 + .025 * k.wave(1));
  c.scale(1 + .015 * k.wave(1, .25));
  Path blob(double r, int seed, {Offset at = Offset.zero, double squash = .78, double rough = 1}) {
    final dice = Random(seed);
    final p1 = dice.nextDouble() * 6, p2 = dice.nextDouble() * 6, p3 = dice.nextDouble() * 6;
    final path = Path();
    for (var i = 0; i < 44; i++) {
      final a = i * 2 * pi / 44;
      final reach = r * (1 + rough * (.17 * sin(2 * a + p1) + .11 * sin(3 * a + p2) + .06 * sin(5 * a + p3) + .035 * sin(9 * a + p1)));
      final p = at + Offset(cos(a) * reach, sin(a) * reach * squash);
      i == 0 ? path.moveTo(p.dx, p.dy) : path.lineTo(p.dx, p.dy);
    }
    return path..close();
  }

  k.fill(blob(33 * u, 4), const Color(0x8C1F6E8E));
  k.fill(blob(30.5 * u, 4), const Color(0xFF3C93A6));
  k.fill(blob(28.6 * u, 4), const Color(0xFFCDBF8C));
  k.fill(blob(26.6 * u, 4), const Color(0xFF4E9A6A));
  k.fill(blob(9 * u, 7, at: Offset(-11 * u, -6 * u)), const Color(0xFF2F7A56));
  k.fill(blob(7 * u, 9, at: Offset(10 * u, 9 * u)), const Color(0xFF2F7A56));
  k.fill(blob(5.5 * u, 12, at: Offset(14 * u, -8 * u), rough: .6), const Color(0xFF8A8A7A));
  k.fill(blob(3 * u, 12, at: Offset(13.4 * u, -8.6 * u), rough: .6), const Color(0xFFC9CCC4));
  k.fill(blob(4.2 * u, 15, at: Offset(-4 * u, 7 * u), rough: .7), const Color(0xFF3C93A6));
  final roads = Path()
    ..moveTo(-19 * u, 4 * u)
    ..quadraticBezierTo(-8 * u, -2 * u, 2 * u, -3 * u)
    ..quadraticBezierTo(10 * u, -1 * u, 21 * u, 3 * u)
    ..moveTo(2 * u, -3 * u)
    ..quadraticBezierTo(3 * u, -11 * u, -3 * u, -16 * u)
    ..moveTo(4 * u, -2.6 * u)
    ..quadraticBezierTo(5 * u, 8 * u, 0, 15 * u);
  k.stroke(roads, const Color(0xB3E8DDB8), .45 * u);
  final towns = Path();
  for (final (x, y) in const [(2.0, -3.0), (-19.0, 4.0), (21.0, 3.0), (-3.0, -16.0), (0.0, 15.0)]) {
    towns
      ..addRect(Rect.fromCenter(center: Offset(x * u, y * u), width: 1.6 * u, height: 1.3 * u))
      ..addRect(Rect.fromCenter(center: Offset((x + 1.7) * u, (y + .9) * u), width: 1.1 * u, height: 1.1 * u))
      ..addRect(Rect.fromCenter(center: Offset((x - 1.2) * u, (y + 1.4) * u), width: 1 * u, height: .8 * u));
  }
  k.fill(towns, const Color(0xFFF2EBD8));
  c.restore();
  // The air between: the map goes blue with distance, and darker down the card, under the words.
  c.drawRect(Rect.fromLTRB(0, 0, k.w, 72 * u), k._fill..color = const Color(0x4D1A5A86));
  // The map's grid.
  final grid = Path();
  for (var i = 1; i < 10; i++) {
    grid
      ..moveTo(i * 10 * u, 0)
      ..lineTo(i * 10 * u, 70 * u);
    if (i < 7) {
      grid
        ..moveTo(0, (i * 10 + 1) * u)
        ..lineTo(k.w, (i * 10 + 1) * u);
    }
  }
  k.stroke(grid, const Color(0x1FFFFFFF), .22 * u);

  // The storm: everything outside its wall goes violet, and the wall closes on the ring it is heading for. As one
  // wall gets there the next one comes up out at the edge.
  final eye = Offset(60 * u, 27 * u);
  final life = k.loop(1);
  final crackle = Random((k.t * 30).floor());
  final next = ((life - .86) / .14).clamp(0.0, 1.0);
  for (final (reach, shown) in [((33 - 14 * _c1PlaySmooth(life / .8)) * u, 1 - next), (33 * u, next)]) {
    if (shown <= 0) continue;
    final wall = Path();
    for (var i = 0; i < 56; i++) {
      final a = i * 2 * pi / 56;
      final p = eye + Offset.fromDirection(a, reach + (crackle.nextDouble() - .5) * 1.5 * u);
      i == 0 ? wall.moveTo(p.dx, p.dy) : wall.lineTo(p.dx, p.dy);
    }
    wall.close();
    k.fill(
      Path()
        ..fillType = PathFillType.evenOdd
        ..addRect(Rect.fromLTRB(0, 0, k.w, 78 * u))
        ..addPath(wall, Offset.zero),
      Color.fromRGBO(98, 50, 230, .36 * shown),
    );
    k.stroke(wall, Color.fromRGBO(122, 92, 255, .3 * shown), 3 * u);
    k.stroke(wall, Color.fromRGBO(150, 120, 255, .9 * shown), 1 * u);
    k.stroke(wall, Color.fromRGBO(232, 224, 255, shown), .35 * u);
    // Sparks jumping off the wall.
    for (var i = 0; i < 3; i++) {
      final a = crackle.nextDouble() * 2 * pi;
      final from = eye + Offset.fromDirection(a, reach), to = eye + Offset.fromDirection(a + .25, reach + (2 + 5 * crackle.nextDouble()) * u);
      k.fill(_C1.boltPath(from, to, crackle.nextInt(999), width: 1.1 * u, forks: 1, joints: 4), Color.fromRGBO(214, 200, 255, .9 * shown));
    }
  }
  // Where it will stop: a thin white ring.
  final ring = Path();
  for (var i = 0; i < 28; i++) {
    ring.addArc(Rect.fromCircle(center: eye, radius: 18.2 * u), i * 2 * pi / 28 + 2 * pi * k.loop(1) / 28, pi / 28);
  }
  k.stroke(ring, const Color(0xB3FFFFFF), .3 * u);
  k.shade(const [Color(0x00102C4A), Color(0xD9102C4A), Color(0x00102C4A)], area: Rect.fromLTRB(0, 36 * u, k.w, 80 * u), stops: const [0, .62, 1]);
  k.shade(const [Color(0x000F2A46), Color(0xFF0F2A46)], area: Rect.fromLTRB(0, 62 * u, k.w, 79 * u));

  // Thin cloud between us and the map, each with its shadow on the sea.
  for (final (y, wide, phase, seed) in const [(13.0, 30.0, .15, 3), (36.0, 38.0, .6, 5), (25.0, 22.0, .85, 8)]) {
    final x = -30 * u + 160 * u * k.loop(1, phase);
    final cloud = _C1.cloudPath(Offset(x, y * u), wide * u, seed, lumps: 6);
    c.save();
    c.translate(3 * u, 4.5 * u);
    k.fill(cloud, const Color(0x1F04121E));
    c.restore();
    k.fill(cloud, const Color(0x61DCEEFF));
  }

  // Crates dropping away under their parachutes: they shrink towards the map as they fall.
  for (final (x0, y0, x1, y1, phase) in const [(-12.0, 4.0, 44.0, 30.0, .0), (112.0, 60.0, 66.0, 34.0, .38), (30.0, -16.0, 50.0, 22.0, .7)]) {
    final fall = k.loop(1, phase);
    final at = Offset.lerp(Offset(x0 * u, y0 * u), Offset(x1 * u, y1 * u), _c1PlayEase(fall))!;
    final size = (11 - 9.4 * _c1PlayEase(fall)) * u * (fall > .9 ? (1 - fall) / .1 : 1);
    if (size > .3 * u) _c1PlayChute(k, at, size, .3 * sin(2 * pi * (fall * 3 + phase)), light: .8);
  }
  // The nearest one, hanging in the upper right.
  final hero = Offset(77 * u + 1.2 * u * k.wave(1, .1), 12.5 * u + 1 * u * k.wave(2));
  c.drawOval(Rect.fromCenter(center: hero + Offset(-9 * u, 17 * u), width: 15 * u, height: 7 * u), k._fill..color = const Color(0x2604121E));
  _c1PlayChute(k, hero, 21 * u, .13 * k.wave(1, .35));

  // The air rushing up past us.
  k.each(10, 23, (i, dice, life) {
    final x = k.w * dice.nextDouble(), y = k.h * (1.1 - 1.3 * life);
    k.line(Offset(x, y), Offset(x, y + (4 + 7 * dice.nextDouble()) * u), Color.fromRGBO(220, 238, 255, .16 * sin(pi * life)), .28 * u);
  }, speed: 2);

  // A bank of cloud under us, along the bottom: two rows sliding against each other.
  final ground = k.h;
  for (final (lift, wide, speed, body, rim, seed) in const [
    (9.0, 44.0, 1, Color(0xFF2C5F8C), Color(0xFF5C96C4), 2),
    (1.0, 54.0, -1, Color(0xFF3E78A6), Color(0xFF9CCBEC), 6),
  ]) {
    final span = wide * 3 * u;
    for (var i = 0; i < 4; i++) {
      // Two shapes turn about; each moves on two places a loop, so the row joins up with itself.
      final x = ((i / 3 + speed * k.loop(1) * 2 / 3) % (4 / 3)) * span - wide * .5 * u;
      final at = Offset(x, ground - lift * u + 3 * u);
      k.fill(_C1.cloudPath(at.translate(0, -.9 * u), wide * u, seed + i % 2, lumps: 6, puff: 1.1), rim);
      k.fill(_C1.cloudPath(at, wide * u, seed + i % 2, lumps: 6, puff: 1.1), body);
    }
    c.drawRect(Rect.fromLTRB(0, ground - lift * u + 2 * u, k.w, ground), k._fill..color = body);
  }
}

void _c1PlayDropzoneFront(_C1 k) {
  final u = k.u;
  // A wisp of cloud blown across the bottom of the card.
  final x = -50 * u + 200 * u * k.loop(1, .3);
  final wisp = _C1.cloudPath(Offset(x, k.h - 3 * u + 2 * u * k.wave(1)), 46 * u, 17, lumps: 7, puff: .8);
  k.fill(wisp, const Color(0x33EAF4FF));
  // One parachute passing close: we fall faster than it does, so it goes up past us.
  final life = k.loop(1, .55);
  if (life < .34) {
    final f = life / .34;
    _c1PlayChute(k, Offset(93 * u - 5 * u * f, k.h + 30 * u - (k.h + 80 * u) * f), 30 * u, .12 * sin(2 * pi * f * 1.5));
  }
  // Wind streaks near the edges.
  k.each(7, 91, (i, dice, life) {
    final inset = 14 * u * dice.nextDouble();
    final x = i.isEven ? inset : k.w - inset, y = k.h * (1.15 - 1.4 * life);
    k.line(Offset(x, y), Offset(x, y + (6 + 8 * dice.nextDouble()) * u), Color.fromRGBO(235, 245, 255, .3 * sin(pi * life)), .32 * u);
  }, speed: 3);
}

// ---- Neon city ----
// A city of towers at three depths in magenta, cyan and deep violet: lit windows, signs in glowing tubes written in
// shapes that are no one's letters, a hologram flickering over the roofs in the upper right, flying cars drawing
// lines of light between the towers, rain, and the wet street at the bottom throwing the colours back. In front:
// rain close to the eye and a car's light going by.

/// A made-up sign for a neon board: a few strokes on a grid of three by three, [s] across, the same for the same [n].
void _c1PlayGlyph(Path path, int n, Offset c, double s) {
  final dice = Random(n * 31 + 7);
  Offset at(int i) => c + Offset((i % 3 - 1) * s / 2, (i ~/ 3 - 1) * s / 2);
  var from = dice.nextInt(9);
  for (var i = 0; i < 3; i++) {
    var to = dice.nextInt(9);
    if (to == from) to = (to + 4) % 9;
    path
      ..moveTo(at(from).dx, at(from).dy)
      ..lineTo(at(to).dx, at(to).dy);
    if (dice.nextBool()) from = to;
  }
  if (n % 3 == 0) path.addOval(Rect.fromCircle(center: at(dice.nextInt(9)), radius: s * .14));
}

/// A row of towers standing on the card's bottom: [count] of them, their roofs at [middle] (from the top) in the
/// middle of the card and at [sides] towards its edges. Adds their shapes to [body] and their lit windows to [cool]
/// and [warm].
void _c1PlayTowers(_C1 k, int seed, int count, double middle, double sides, Path body, Path cool, Path warm, {double pane = 1}) {
  final u = k.u;
  final dice = Random(seed);
  for (var i = 0; i < count; i++) {
    final x = (i - .2 + .4 * dice.nextDouble()) / count * k.w, wide = k.w / count * (.8 + .5 * dice.nextDouble());
    final edge = ((x + wide / 2) / k.w - .5).abs() * 2;
    final top = middle + (sides - middle) * pow(edge.clamp(0, 1), 1.4) + (dice.nextDouble() - .5) * 10 * u;
    body.addRect(Rect.fromLTRB(x, top, x + wide, k.h));
    // What stands on the roof: a narrower floor, a mast, or a sloping top.
    final kind = dice.nextInt(4);
    if (kind == 0) {
      body.addRect(Rect.fromLTRB(x + wide * .2, top - 4 * u, x + wide * .8, top));
    } else if (kind == 1) {
      body.addRect(Rect.fromLTRB(x + wide * .46, top - 8 * u, x + wide * .54, top));
    } else if (kind == 2) {
      body.addPolygon([Offset(x, top), Offset(x + wide, top - 5 * u), Offset(x + wide, top)], true);
    }
    final cell = 2.3 * u * pane;
    for (var wy = top + 1.6 * u; wy < k.h - 2 * u; wy += cell) {
      // Whole floors in the dark, the rest lit here and there.
      if (dice.nextDouble() < .35) continue;
      for (var wx = x + 1.2 * u * pane; wx < x + wide - 1.6 * u * pane; wx += cell) {
        final lit = dice.nextDouble();
        if (lit < .68) continue;
        (lit > .9 ? warm : cool).addRect(Rect.fromLTWH(wx, wy, cell * .5, cell * .34));
      }
    }
  }
}

/// A flying car at [at] heading [way] (1 right, -1 left), [s] long, with the line of light it leaves in [color].
void _c1PlayFlyer(_C1 k, Offset at, double way, double s, Color color) {
  final tail = at - Offset(way * s * 7, 0);
  k.fill(Path()..addPolygon([at.translate(0, -s * .16), at.translate(0, s * .16), tail], true), color.withValues(alpha: .3 * color.a));
  k.line(at, Offset.lerp(at, tail, .45)!, color, s * .11);
  k.canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromCenter(center: at + Offset(way * s * .3, -s * .06), width: s * 1.1, height: s * .3), Radius.circular(s * .14)), k._fill..color = const Color(0xFF05031A).withValues(alpha: color.a));
  k.disc(at + Offset(way * s * .86, 0), s * .12, const Color(0xFFFFFFFF).withValues(alpha: color.a));
}

void _c1PlayNeoncity(_C1 k) {
  final u = k.u;
  final c = k.canvas;
  const pink = Color(0xFFFF2E9A), cyan = Color(0xFF3CE8FF), violet = Color(0xFF8A5CFF), amber = Color(0xFFFFB84A);
  const night = Color(0xFF05031A);
  final ground = k.h, street = ground - 9 * u;
  _c1PlayWash(k, const Color(0xF5140A30));
  // The city's light on the low cloud.
  k.glow(Offset(22 * u, ground - 30 * u), 60 * u, const Color(0x52FF2E9A));
  k.glow(Offset(84 * u, ground - 44 * u), 56 * u, const Color(0x473CE8FF));
  k.glow(Offset(76 * u, 16 * u), 34 * u, const Color(0x383CE8FF));

  // The far towers, hazy, their windows faint.
  var body = Path(), cool = Path(), warm = Path();
  _c1PlayTowers(k, 5, 11, 54 * u, 6 * u, body, cool, warm, pane: .8);
  k.fill(body, const Color(0xFF2A1A5E));
  k.fill(cool, const Color(0x4078D8FF));
  k.fill(warm, const Color(0x59FF7AC8));
  k.shade(const [Color(0x00FF2E9A), Color(0x3DFF2E9A)], area: Rect.fromLTRB(0, ground - 60 * u, k.w, ground));

  // The hologram over the roofs: a pane of light thrown up from a mast, an eye that looks from side to side, a line
  // of signs under it. It stutters, and now and then a strip of it slips sideways.
  final holo = Rect.fromLTRB(57 * u, 5 * u, 93 * u, 28 * u);
  final power = _c1PlayFlicker(k) * (.82 + .18 * k.pulse(7));
  k.fill(Path()..addPolygon([Offset(75 * u, 40 * u), holo.bottomLeft + Offset(3 * u, 0), holo.bottomRight - Offset(3 * u, 0)], true), cyan.withValues(alpha: .1 * power));
  k.line(Offset(75 * u, 36 * u), Offset(75 * u, 44 * u), night, .8 * u);
  c.drawRect(holo, k._fill..color = cyan.withValues(alpha: .13 * power));
  final scan = Path();
  for (var i = 0; i < 12; i++) {
    final y = holo.top + ((i + k.loop(4)) / 12) * holo.height;
    scan.addRect(Rect.fromLTWH(holo.left, y, holo.width, .32 * u));
  }
  k.fill(scan, cyan.withValues(alpha: .2 * power));
  final eye = holo.center.translate(0, -2.6 * u), look = 2.6 * u * k.wave(1);
  final art = Path()
    ..moveTo(eye.dx - 11 * u, eye.dy)
    ..quadraticBezierTo(eye.dx, eye.dy - 9.5 * u, eye.dx + 11 * u, eye.dy)
    ..quadraticBezierTo(eye.dx, eye.dy + 9.5 * u, eye.dx - 11 * u, eye.dy)
    ..addOval(Rect.fromCircle(center: eye.translate(look, 0), radius: 3.6 * u))
    ..moveTo(eye.dx + look, eye.dy - 2 * u)
    ..lineTo(eye.dx + look, eye.dy + 2 * u)
    ..moveTo(eye.dx - 14 * u, eye.dy - 6 * u)
    ..lineTo(eye.dx - 14 * u, eye.dy + 6 * u)
    ..moveTo(eye.dx + 14 * u, eye.dy - 6 * u)
    ..lineTo(eye.dx + 14 * u, eye.dy + 6 * u);
  final words = Path();
  for (var i = 0; i < 6; i++) {
    _c1PlayGlyph(words, i + 3, Offset(holo.left + (5.5 + 5 * i) * u, holo.bottom - 4 * u), 2.6 * u);
  }
  c.save();
  c.translate(.5 * u, 0);
  k.stroke(art, pink.withValues(alpha: .55 * power), .5 * u);
  c.restore();
  _c1PlayTube(k, art, cyan, .5 * u, power);
  k.stroke(words, const Color(0xFFDFFBFF).withValues(alpha: .9 * power), .4 * u);
  c.drawRect(holo, k._pen..color = cyan.withValues(alpha: .7 * power)..strokeWidth = .3 * u);
  final slip = (k.t * 30).floor() % 15;
  if (slip < 2) {
    final y = holo.top + holo.height * (.2 + .5 * ((k.t * 30).floor() % 7) / 7);
    c.drawRect(Rect.fromLTWH(holo.left - 2.5 * u + slip * 4 * u, y, holo.width, 2.2 * u), k._fill..color = cyan.withValues(alpha: .3));
  }

  // Flying cars between the far towers and the nearer ones.
  for (final (y, way, phase, size, ink) in const [(31.0, 1.0, .0, 3.0, pink), (44.0, -1.0, .3, 2.4, cyan), (60.0, 1.0, .62, 3.4, amber), (17.0, -1.0, .8, 2.2, violet)]) {
    final f = k.loop(1, phase) * 1.7 - .35;
    _c1PlayFlyer(k, Offset(k.w * (way > 0 ? f : 1 - f), y * u + 1.2 * u * sin(2 * pi * f)), way, size * u, ink);
  }

  // The middle towers: darker, windows bright, and the signs.
  body = Path();
  cool = Path();
  warm = Path();
  _c1PlayTowers(k, 23, 7, ground - 26 * u, 38 * u, body, cool, warm);
  k.fill(body, const Color(0xFF160C3A));
  k.fill(cool, const Color(0x8C6AE0FF));
  k.fill(warm, const Color(0xBFFFC27A));
  // Signs: a tall board down the right and a long one over the roofs in the upper left, their strokes glowing.
  for (final (x, y, count, tall, ink, phase) in const [(88.0, 50.0, 5, true, pink, .0), (5.0, 4.5, 5, false, cyan, .5)]) {
    final board = RRect.fromRectAndRadius(
      tall ? Rect.fromLTWH((x - 3.2) * u, y * u, 6.4 * u, (count * 5 + 1.6) * u) : Rect.fromLTWH(x * u, y * u, (count * 5 + 1.6) * u, 6.4 * u),
      Radius.circular(1 * u),
    );
    c.drawRRect(board, k._fill..color = const Color(0xE605031A));
    final signs = Path();
    for (var i = 0; i < count; i++) {
      _c1PlayGlyph(signs, i + x.round(), tall ? Offset(x * u, (y + 3.3 + 5 * i) * u) : Offset((x + 3.3 + 5 * i) * u, (y + 3.2) * u), 3.2 * u);
    }
    k.glow(board.center, 16 * u, ink.withValues(alpha: .2));
    _c1PlayTube(k, signs, ink, .5 * u, .8 + .2 * k.pulse(3, phase));
    c.drawRRect(board, k._pen..color = ink.withValues(alpha: .8)..strokeWidth = .3 * u);
  }

  // A car passing in front of them, then the rain.
  final f = k.loop(1, .45) * 1.8 - .4;
  _c1PlayFlyer(k, Offset(k.w * (1 - f), ground - 36 * u - 3 * u * sin(pi * f)), -1, 4.4 * u, cyan);
  final rain = Path();
  final drops = Random(2);
  for (var i = 0; i < 46; i++) {
    final x = k.w * 1.2 * drops.nextDouble(), fall = (drops.nextDouble() + k.t * (2 + i % 2)) % 1;
    final y = k.h * 1.2 * fall - 10 * u, len = (4 + 4 * drops.nextDouble()) * u;
    rain
      ..moveTo(x - y * .14, y)
      ..lineTo(x - (y + len) * .14, y + len);
  }
  k.stroke(rain, const Color(0x33BCD8FF), .22 * u);

  // The nearest roofs: black against it all, masts with a red lamp, a tank, a sign along the left one.
  final near = Path()
    ..addRect(Rect.fromLTRB(-u, ground - 31 * u, 15 * u, ground))
    ..addRect(Rect.fromLTRB(2 * u, ground - 35 * u, 9 * u, ground))
    ..addRect(Rect.fromLTRB(4.6 * u, ground - 44 * u, 5.2 * u, ground))
    ..addRect(Rect.fromLTRB(15 * u, ground - 19 * u, 31 * u, ground))
    ..addRRect(RRect.fromLTRBR(19 * u, ground - 23.5 * u, 25 * u, ground - 19 * u, Radius.circular(1.2 * u)))
    ..addRect(Rect.fromLTRB(31 * u, ground - 13 * u, 62 * u, ground))
    ..addRect(Rect.fromLTRB(62 * u, ground - 21 * u, 80 * u, ground))
    ..addPolygon([Offset(62 * u, ground - 21 * u), Offset(80 * u, ground - 26 * u), Offset(80 * u, ground - 21 * u)], true)
    ..addRect(Rect.fromLTRB(80 * u, ground - 29 * u, 101 * u, ground))
    ..addRect(Rect.fromLTRB(92.7 * u, ground - 40 * u, 93.3 * u, ground));
  k.fill(near, night);
  final panes = Path();
  final lamps = Random(41);
  for (var i = 0; i < 26; i++) {
    final x = lamps.nextDouble() * 98 * u, y = ground - (10.5 + 16 * lamps.nextDouble() * (x < 14 * u || x > 81 * u ? 1 : (x < 31 * u || x > 62 * u ? .5 : .12))) * u;
    panes.addRect(Rect.fromLTWH(x, y, 1.4 * u, .8 * u));
  }
  k.fill(panes, const Color(0xB3FFD9A0));
  final shop = Path();
  for (var i = 0; i < 5; i++) {
    _c1PlayGlyph(shop, i + 50, Offset((37 + 4.6 * i) * u, ground - 15.6 * u), 2.8 * u);
  }
  _c1PlayTube(k, shop, amber, .45 * u, _c1PlayFlicker(k));
  k.line(Offset(63 * u, ground - 20 * u), Offset(79 * u, ground - 24.4 * u), pink, .4 * u);
  k.line(Offset(81 * u, ground - 28 * u), Offset(100 * u, ground - 28 * u), cyan, .4 * u);
  for (final (x, y, phase) in const [(4.9, 44.0, .0), (93.0, 40.0, .5)]) {
    k.sparkle(Offset(x * u, ground - y * u), 1.6 * u * (.3 + .7 * k.pulse(3, phase)), const Color(0xFFFF6A6A), halo: const Color(0xFFFF2A2A));
  }

  // The wet street: every light above it drawn out downwards and broken up by the ripples.
  c.drawRect(Rect.fromLTRB(0, street, k.w, ground), k._fill..color = const Color(0xFF0A0624));
  for (final (x, wide, ink) in const [(7.0, 7.0, cyan), (24.0, 4.0, pink), (46.0, 18.0, amber), (70.0, 12.0, pink), (88.0, 7.0, pink), (96.5, 5.0, cyan)]) {
    final smear = Path();
    for (var j = 0; j < 7; j++) {
      final y = street + (ground - street) * (j + .25) / 7;
      final reach = wide * (1 - j * .1) * (.86 + .14 * sin(2 * pi * (k.t * 2 + j * .23 + x * .07))) * u;
      final lean = .9 * u * sin(2 * pi * (k.t * 2 + j * .31 + x * .03));
      smear.addRRect(RRect.fromRectAndRadius(Rect.fromCenter(center: Offset(x * u + lean, y), width: reach, height: .62 * u), Radius.circular(.3 * u)));
    }
    k.fill(smear, ink.withValues(alpha: .5));
  }
  k.line(Offset(0, street), Offset(k.w, street), const Color(0x66FF8AD0), .25 * u);
  // Rings where the rain lands.
  k.each(8, 55, (i, dice, life) {
    final at = Offset(k.w * dice.nextDouble(), street + (ground - street) * (.15 + .8 * dice.nextDouble()));
    c.drawOval(Rect.fromCenter(center: at, width: 5 * u * life, height: 1.5 * u * life), k._pen..color = Color.fromRGBO(200, 230, 255, .5 * (1 - life))..strokeWidth = .2 * u);
  }, speed: 3);
}

void _c1PlayNeoncityFront(_C1 k) {
  final u = k.u;
  // Rain close to the eye: longer, brighter, fewer.
  final rain = Path();
  final drops = Random(8);
  for (var i = 0; i < 12; i++) {
    final x = k.w * 1.25 * drops.nextDouble(), fall = (drops.nextDouble() + k.t * 3) % 1;
    final y = k.h * 1.3 * fall - 20 * u, len = (9 + 8 * drops.nextDouble()) * u;
    rain
      ..moveTo(x - y * .16, y)
      ..lineTo(x - (y + len) * .16, y + len);
  }
  k.stroke(rain, const Color(0x4DD6E8FF), .34 * u);
  // A car going by close: a streak of light across the top of the card, and later one low down the other way.
  for (final (y, way, phase, ink) in const [(33.0, -1.0, .12, Color(0xFFFF2E9A)), (-14.0, 1.0, .64, Color(0xFF3CE8FF))]) {
    final life = k.loop(1, phase) / .13;
    if (life >= 1) continue;
    final at = Offset(k.w * (way > 0 ? -.3 + 2.2 * life : 1.3 - 2.2 * life), y < 0 ? k.h + y * u : y * u);
    _c1PlayFlyer(k, at, way, 6 * u, ink.withValues(alpha: .9));
  }
}

// ---- Club night ----
// A turntable in the upper right, its record going round under the tone arm; a mirror ball turning beside it and
// throwing spots of light across the card; lasers fanning down from the ceiling through the haze; and in the bottom
// left corner a speaker whose cone kicks on every beat. In front: spots of light crossing and haze.

/// How hard the beat is hitting (1 on the beat, dying away to 0 before the next): twelve beats a loop.
double _c1PlayKick(_C1 k) => exp(-k.loop(12) * 5);

void _c1PlayClubnight(_C1 k) {
  final u = k.u;
  final c = k.canvas;
  const pink = Color(0xFFFF2E9A), cyan = Color(0xFF3CE8FF), lime = Color(0xFF6BFF8A), violet = Color(0xFF8A5CFF);
  final ground = k.h;
  final kick = _c1PlayKick(k);
  _c1PlayWash(k, const Color(0xF5100620));
  // Haze, lit from the sides.
  for (final (x, y, r, ink, phase) in const [(12.0, .3, 46.0, Color(0x40FF2E9A), .0), (92.0, .55, 50.0, Color(0x383C7CFF), .4), (40.0, .95, 54.0, Color(0x38B03CFF), .7)]) {
    k.glow(Offset(x * u + 6 * u * k.wave(1, phase), k.h * y), r * u, ink);
  }

  // The lasers: a fan of thin beams from the ceiling, opening and closing as it swings.
  final rig = Offset(9 * u, -1.5 * u);
  final open = .42 + .2 * k.wave(1), swing = .14 * k.wave(1, .3);
  for (var i = 0; i < 5; i++) {
    final a = pi * .3 + swing + (i - 2) / 2 * open;
    final ink = const [lime, pink, cyan][i % 3];
    final end = rig + Offset.fromDirection(a, k.h * 1.5);
    k.fill(Path()..addPolygon([rig, rig + Offset.fromDirection(a - .012, k.h * 1.5), rig + Offset.fromDirection(a + .012, k.h * 1.5)], true), ink.withValues(alpha: .13));
    k.line(rig, end, ink.withValues(alpha: .3), .22 * u);
  }
  k.glow(rig, 7 * u, const Color(0x99FFFFFF));

  // Spots of light from the mirror ball, sliding round the room.
  final ball = Offset(43 * u, 10 * u), br = 6.3 * u;
  final spots = Path();
  for (var row = 0; row < 6; row++) {
    // Rows of them, as the ball's rows of mirrors throw them, each row sliding at its own pace.
    final y = .34 + .115 * row, size = (1.3 + .32 * row) * u;
    for (var i = 0; i < 4; i++) {
      final x = ((i / 4 + row * .19 + k.t * (row.isEven ? 1 : 2)) % 1) * 1.3 - .15;
      final at = Offset(k.w * x, k.h * (y + .045 * sin(pi * x)));
      spots.addPolygon([at + Offset(-size * 1.3, -size * .2), at + Offset(size * .3, -size * .8), at + Offset(size * 1.3, size * .2), at + Offset(-size * .3, size * .8)], true);
    }
  }
  k.fill(spots, const Color(0x2EE2D4FF));

  // The turntable: its deck, the platter with strobe dots on its rim, the record, the arm.
  final deck = RRect.fromRectAndRadius(Rect.fromLTRB(56 * u, 3.5 * u, 97 * u, 32 * u), Radius.circular(2.2 * u));
  c.drawRRect(deck.shift(Offset(.8 * u, 1.2 * u)), k._fill..color = const Color(0x99000000));
  c.drawRRect(deck, k._fill..color = const Color(0xFF1E1A2E));
  c.drawRRect(deck.deflate(.5 * u), k._pen..color = const Color(0xFF3C3658)..strokeWidth = .3 * u);
  c.drawRRect(RRect.fromRectAndRadius(Rect.fromLTRB(56 * u, 3.5 * u, 97 * u, 5.2 * u), Radius.circular(2.2 * u)), k._fill..color = const Color(0x383C3658));
  final hub = Offset(72.5 * u, 17.8 * u), r = 11.4 * u;
  final turn = 2 * pi * k.loop(3);
  k.disc(hub, r * 1.07, const Color(0xFF4A4668));
  final strobe = Path();
  for (var i = 0; i < 36; i++) {
    strobe.addOval(Rect.fromCircle(center: hub + Offset.fromDirection(turn / 3 + i * pi / 18, r * 1.035), radius: r * .016));
  }
  k.fill(strobe, const Color(0xFFD8D4F0));
  k.disc(hub, r, const Color(0xFF09080E));
  // Grooves: fine rings, the record a hair off centre so that they shimmer as it turns.
  final off = Offset.fromDirection(turn, r * .012);
  for (final (at, alpha) in const [(.95, .26), (.87, .18), (.8, .3), (.72, .16), (.64, .24), (.55, .16), (.47, .26)]) {
    k.ring(hub + off, r * at, Color.fromRGBO(190, 180, 230, alpha), r * .014);
  }
  // The light lying across the vinyl: two wedges that stay put while it turns.
  for (final a in const [-pi * .28, pi * .72]) {
    final shine = Path()
      ..moveTo(hub.dx + cos(a - .2) * r * .42, hub.dy + sin(a - .2) * r * .42)
      ..lineTo(hub.dx + cos(a - .2) * r * .98, hub.dy + sin(a - .2) * r * .98)
      ..lineTo(hub.dx + cos(a + .2) * r * .98, hub.dy + sin(a + .2) * r * .98)
      ..lineTo(hub.dx + cos(a + .2) * r * .42, hub.dy + sin(a + .2) * r * .42)
      ..close();
    k.fill(shine, const Color(0x1FFFFFFF));
    k.line(hub + Offset.fromDirection(a, r * .44), hub + Offset.fromDirection(a, r * .97), const Color(0x2EFFFFFF), r * .05);
  }
  // The label, going round: two colours, a ring, a mark.
  c.save();
  c.translate(hub.dx, hub.dy);
  c.rotate(turn);
  k.disc(Offset.zero, r * .37, pink);
  c.drawArc(Rect.fromCircle(center: Offset.zero, radius: r * .37), 0, pi, true, k._fill..color = const Color(0xFF7A1ED8));
  k.ring(Offset.zero, r * .27, const Color(0xFFFFE0F2), r * .025);
  k.fill(_C1.sparklePath(Offset(r * .18, -r * .1), r * .1, 0, .3), const Color(0xFFFFE0F2));
  c.drawRect(Rect.fromLTWH(-r * .26, r * .1, r * .3, r * .035), k._fill..color = const Color(0xFFFFE0F2));
  c.drawRect(Rect.fromLTWH(-r * .26, r * .17, r * .2, r * .035), k._fill..color = const Color(0xFFFFE0F2));
  c.restore();
  k.disc(hub, r * .045, const Color(0xFFD8D4F0));
  c.drawArc(Rect.fromCircle(center: hub, radius: r * .99), pi * 1.1, pi * .3, false, k._pen..color = const Color(0x66FFFFFF)..strokeWidth = r * .02);
  // The arm: a pivot with its weight, the tube, the head on the record, riding the grooves.
  final pivot = Offset(91 * u, 8.5 * u);
  final reach = pi * .5 + .47 + .012 * sin(turn);
  final head = pivot + Offset.fromDirection(reach, 14.5 * u), weight = pivot - Offset.fromDirection(reach, 4 * u);
  k.disc(pivot + Offset(.4 * u, .6 * u), 3 * u, const Color(0x80000000));
  k.disc(pivot, 2.9 * u, const Color(0xFF34304C));
  k.ring(pivot, 2.9 * u, const Color(0xFF5A5478), .3 * u);
  k.line(pivot + Offset(.5 * u, .7 * u), head + Offset(.5 * u, .7 * u), const Color(0x73000000), 1 * u);
  k.line(weight, pivot, const Color(0xFF8C88A8), 2.2 * u);
  k.line(pivot, head, const Color(0xFFD8D4F0), .9 * u);
  k.line(pivot, head, const Color(0xFFFFFFFF), .25 * u);
  final shell = head + Offset.fromDirection(reach + .45, 2.6 * u);
  k.line(head, shell, const Color(0xFF14121E), 1.9 * u);
  k.line(head, shell, pink, .4 * u);
  k.disc(pivot, 1.1 * u, const Color(0xFFD8D4F0));
  // A start button and a pitch slider on the deck.
  c.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(58.2 * u, 26.2 * u, 4.4 * u, 3.6 * u), Radius.circular(.7 * u)), k._fill..color = const Color(0xFF0D0B16));
  k.disc(Offset(60.4 * u, 28 * u), .9 * u, lime.withValues(alpha: .55 + .45 * kick));
  c.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(92.2 * u, 16 * u, 1.3 * u, 13 * u), Radius.circular(.6 * u)), k._fill..color = const Color(0xFF0D0B16));
  c.drawRRect(RRect.fromRectAndRadius(Rect.fromCenter(center: Offset(92.85 * u, (22.5 + 2 * k.wave(1, .6)) * u), width: 3 * u, height: 1.5 * u), Radius.circular(.4 * u)), k._fill..color = const Color(0xFFD8D4F0));

  // The mirror ball on its chain: rows of little mirrors going round, some of them catching the light.
  k.line(Offset(ball.dx, 0), ball - Offset(0, br), const Color(0xFF8C88A8), .35 * u);
  k.glow(ball, br * 2.6, const Color(0x40D8C8FF));
  k.disc(ball, br, const Color(0xFF4A4670));
  final dim = Path(), mid = Path(), bright = Path();
  final spin = k.loop(1);
  for (var row = 0; row < 8; row++) {
    final lat0 = -pi / 2 + pi * (row + .08) / 8, lat1 = -pi / 2 + pi * (row + .92) / 8;
    final count = max(4, (14 * cos((lat0 + lat1) / 2)).round());
    // Once round a loop.
    final shift = spin * count;
    for (var col = 0; col < count; col++) {
      final lon0 = ((col + shift) % count) / count * 2 * pi - pi, lon1 = lon0 + 2 * pi / count * .86;
      if (lon0 < -pi / 2 || lon1 > pi / 2) continue;
      Offset on(double lat, double lon) => ball + Offset(br * cos(lat) * sin(lon), br * sin(lat));
      final tone = (row * 7 + col * 13) % 9;
      (tone < 2 ? bright : (tone < 6 ? mid : dim)).addPolygon([on(lat0, lon0), on(lat0, lon1), on(lat1, lon1), on(lat1, lon0)], true);
    }
  }
  k.fill(dim, const Color(0xFF6E69A0));
  k.fill(mid, const Color(0xFFA9A4D6));
  k.fill(bright, const Color(0xFFF4F0FF));
  c.drawArc(Rect.fromCircle(center: ball, radius: br), -pi * .1, pi * .7, false, k._pen..color = const Color(0x8C1A1430)..strokeWidth = br * .2);
  k.ring(ball, br, const Color(0xFF1A1430), .3 * u);
  k.sparkle(ball + Offset(-br * .4, -br * .45), 2.6 * u * (.4 + .6 * k.pulse(4)), const Color(0xFFFFFFFF), turn: pi / 4, halo: violet);
  k.sparkle(ball + Offset(br * .5, br * .2), 1.8 * u * k.pulse(4, .5), const Color(0xFFFFFFFF), halo: cyan);

  // The speaker in the bottom left corner. Its cone jumps on the beat and pushes rings of air out.
  final box = RRect.fromRectAndRadius(Rect.fromLTRB(-3 * u, ground - 33 * u, 27 * u, ground + 3 * u), Radius.circular(2.4 * u));
  c.drawRRect(box, k._fill..color = const Color(0xFF0C0816));
  c.drawRRect(box.deflate(.6 * u), k._pen..color = const Color(0xFF34284E)..strokeWidth = .35 * u);
  final cone = Offset(11.5 * u, ground - 12.5 * u), cr = 9.6 * u;
  final beat = k.loop(12);
  for (final ring in const [0.0, .5]) {
    final life = (beat + ring) % 1;
    k.ring(cone, cr * (1.05 + .9 * life), pink.withValues(alpha: .28 * (1 - life)), .4 * u * (1 - life) + .1 * u);
  }
  k.disc(cone, cr, const Color(0xFF05040A));
  k.ring(cone, cr * .96, const Color(0xFF5A4C86), cr * .06);
  k.ring(cone, cr * 1.03, pink.withValues(alpha: .35 + .5 * kick), cr * .035);
  final push = 1 + .08 * kick;
  k.disc(cone, cr * .82 * push, const Color(0xFF342A52));
  k.ring(cone, cr * .82 * push, const Color(0xFF14101E), cr * .05);
  k.disc(cone, cr * .62 * push, const Color(0xFF241C3C));
  k.ring(cone, cr * .7 * push, const Color(0x33B8A8E8), cr * .02);
  k.ring(cone, cr * .5 * push, const Color(0x33B8A8E8), cr * .02);
  k.disc(cone, cr * .3 * push, const Color(0xFF3C3260));
  k.disc(cone + Offset(-cr * .07, -cr * .08) * push, cr * .15 * push, const Color(0xFF6A5CA0));
  c.drawArc(Rect.fromCircle(center: cone, radius: cr * .72 * push), pi * 1.1, pi * .35, false, k._pen..color = Color.fromRGBO(255, 255, 255, .12 + .2 * kick)..strokeWidth = cr * .07);
  // Its tweeter, and four screws.
  final tweeter = Offset(11.5 * u, ground - 27 * u);
  k.disc(tweeter, 3.2 * u, const Color(0xFF05040A));
  k.ring(tweeter, 3 * u, const Color(0xFF4A3E6E), .4 * u);
  k.disc(tweeter, 1.5 * u * (1 + .1 * kick), const Color(0xFF6A5CA0));
  final screws = Path();
  for (final (dx, dy) in const [(-1.0, -1.0), (1.0, -1.0), (-1.0, 1.0), (1.0, 1.0)]) {
    screws.addOval(Rect.fromCircle(center: cone + Offset(dx, dy) * (cr * .86), radius: .5 * u));
  }
  k.fill(screws, const Color(0xFF6A5CA0));
  // The floor's glow along the bottom.
  k.shade([const Color(0x00FF2E9A), pink.withValues(alpha: .16 + .12 * kick)], area: Rect.fromLTRB(27 * u, ground - 16 * u, k.w, ground));
}

void _c1PlayClubnightFront(_C1 k) {
  final u = k.u;
  // Spots from the mirror ball crossing in front, biggest near the eye.
  final spots = Path();
  for (var i = 0; i < 6; i++) {
    final top = i.isEven;
    final x = ((i / 6 + k.t) % 1) * 1.4 - .2, size = (2.6 + .5 * (i % 3)) * u;
    final at = Offset(k.w * x, k.h * ((top ? .1 : .9) + (top ? .1 : -.06) * sin(pi * x)));
    spots.addPolygon([at + Offset(-size * 1.3, -size * .2), at + Offset(size * .3, -size * .8), at + Offset(size * 1.3, size * .2), at + Offset(-size * .3, size * .8)], true);
  }
  k.fill(spots, const Color(0x38F0E6FF));
  // Haze drifting over the bottom of the card.
  for (final (phase, ink) in const [(.0, Color(0x24FF2E9A)), (.5, Color(0x243C7CFF))]) {
    final x = k.w * (1.5 * k.loop(1, phase) - .25);
    k.glow(Offset(x, k.h - 4 * u + 3 * u * k.wave(1, phase)), 30 * u, ink);
  }
}
