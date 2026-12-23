part of 'card_styles.dart';

// Batch claude-1 (private, see card_upcoming_claude1.dart): casino, arcade, sport and city.

const _c1PlayStyles = <CardStyle>[
  CardStyle('claude1-high-roller', 'High roller', colors: [Color(0xFF0E4A30), Color(0xFF07291C), Color(0xFF020F0A)], decor: CardDecor.highroller),
  CardStyle('claude1-vegas-nights', 'Vegas nights', colors: [Color(0xFF2A0E3A), Color(0xFF160822), Color(0xFF07030D)], decor: CardDecor.vegas),
  CardStyle('claude1-gold-vault', 'Gold vault', colors: [Color(0xFF3A2A0A), Color(0xFF1E1608), Color(0xFF0A0704)], decor: CardDecor.goldvault),
  CardStyle('claude1-house-of-cards', 'House of cards', colors: [Color(0xFF1A1A20), Color(0xFF0F0F13), Color(0xFF060607)], frame: [Color(0xFFE8C06A), Color(0xFF6E5420), Color(0xFFFFF0C0), Color(0xFF6E5420)], turning: true, decor: CardDecor.houseofcards),
  CardStyle('claude1-pixel-quest', 'Pixel quest', colors: [Color(0xFF1E1A4A), Color(0xFF100E2C), Color(0xFF050412)], frame: [Color(0xFF4A3AB8), Color(0xFF140C2A), Color(0xFFFFC83C)], edge: FrameKind.pixel, decor: CardDecor.pixelquest),
  CardStyle('claude1-turbo', 'Turbo', colors: [Color(0xFF2A1010), Color(0xFF160A0C), Color(0xFF070405)], decor: CardDecor.turbo),
  CardStyle('claude1-champion', 'Champion', colors: [Color(0xFF1C2448), Color(0xFF10142C), Color(0xFF050712)], decor: CardDecor.champion),
  CardStyle('claude1-drop-zone', 'Drop zone', colors: [Color(0xFF1E4A6A), Color(0xFF123050), Color(0xFF061426)], decor: CardDecor.dropzone),
  CardStyle('claude1-neon-city', 'Neon city', colors: [Color(0xFF1C1040), Color(0xFF0E0A26), Color(0xFF04030E)], decor: CardDecor.neoncity),
  CardStyle('claude1-club-night', 'Club night', colors: [Color(0xFF220A3A), Color(0xFF120622), Color(0xFF06020E)], decor: CardDecor.clubnight),
];

const _c1PlayEffects = <CardDecor, _C1Effect>{
  CardDecor.highroller: _C1Effect(_c1PlayHighroller, _c1PlayHighrollerFront),
  CardDecor.vegas: _C1Effect(_c1PlayVegas, _c1PlayVegasFront),
  CardDecor.goldvault: _C1Effect(_c1PlayGoldvault, _c1PlayGoldvaultFront),
  CardDecor.houseofcards: _C1Effect(_c1PlayHouseofcards, _c1PlayHouseofcardsFront),
  CardDecor.pixelquest: _C1Effect(_c1PlayPixelquest, _c1PlayPixelquestFront),
  CardDecor.turbo: _C1Effect(_c1PlayTurbo, _c1PlayTurboFront),
  CardDecor.champion: _C1Effect(_c1PlayChampion, _c1PlayChampionFront),
  CardDecor.dropzone: _C1Effect(_c1PlayDropzone, _c1PlayDropzoneFront),
  CardDecor.neoncity: _C1Effect(_c1PlayNeoncity, _c1PlayNeoncityFront),
  CardDecor.clubnight: _C1Effect(_c1PlayClubnight, _c1PlayClubnightFront),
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
// Chips in flight over a felt table: green felt under a lamp with the fine gold lines of a table, a big chip in the
// upper right slowly turning on its edge, chips flipped up the card's sides, and along the bottom the table's
// printed layout with a few chips lying on it, one rolling in and spinning down flat, and a gold dealer button. In
// front: two chips tumbling past close to the eye and gold dust.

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

/// A chip lying flat on the felt, the middle of its near edge at [foot], [r] wide: a striped rim, and its face seen
/// from above at a low angle.
void _c1PlayLyingChip(_C1 k, Offset foot, double r, List<Color> ink, double turn) {
  final ry = r * .34, th = r * .3;
  final rim = Rect.fromCenter(center: foot, width: r * 2, height: ry * 2);
  k.canvas.drawOval(rim.shift(Offset(r * .14, ry * .4)), k._fill..color = const Color(0x73010A06));
  k.fill(
    Path()
      ..addRect(Rect.fromLTRB(foot.dx - r, foot.dy - th, foot.dx + r, foot.dy))
      ..addOval(rim),
    ink[0],
  );
  final stripes = Path();
  for (var s = 0; s < 6; s++) {
    final a = (turn + s * pi / 3) % (2 * pi);
    if (a > pi) continue;
    final a1 = max(a - .17, 0.0), a2 = min(a + .17, pi);
    stripes
      ..moveTo(foot.dx + r * cos(a1), foot.dy + ry * sin(a1))
      ..lineTo(foot.dx + r * cos(a2), foot.dy + ry * sin(a2))
      ..lineTo(foot.dx + r * cos(a2), foot.dy + ry * sin(a2) - th)
      ..lineTo(foot.dx + r * cos(a1), foot.dy + ry * sin(a1) - th)
      ..close();
  }
  k.fill(stripes, ink[2]);
  k.canvas.drawRect(Rect.fromLTRB(foot.dx + r * .45, foot.dy - th, foot.dx + r, foot.dy), k._fill..color = const Color(0x52000000));
  k.canvas.save();
  k.canvas.translate(foot.dx, foot.dy - th);
  k.canvas.scale(1, .34);
  _c1PlayChipFace(k, r, ink, turn);
  k.canvas.drawArc(Rect.fromCircle(center: Offset.zero, radius: r * .9), pi * 1.05, pi * .45, false, k._pen..color = const Color(0x66FFFFFF)..strokeWidth = r * .07);
  k.canvas.restore();
}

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
  k.backdrop(() => k.glow(Offset(72 * u, 16 * u), 74 * u, const Color(0x7030B878)));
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
  // (They are printed on the felt, and stay out of the person's banner with it.)
  k.backdrop(() {
    k.stroke(far, gold.withValues(alpha: .13), .32 * u);
    k.stroke(near, gold.withValues(alpha: .5), .34 * u);
    k.fill(gems, gold.withValues(alpha: .75));
  });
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
  k.glow(hero, r * 2.2, const Color(0x66FFD27A));
  k.glow(hero, r * 1.5, const Color(0x55FFF0C0));
  final spin = 2 * pi * k.loop(1);
  // Its shadow on the felt.
  k.canvas.drawOval(Rect.fromCenter(center: Offset(hero.dx + 1.5 * u, 35.4 * u), width: r * (.5 + 1.5 * cos(spin).abs()), height: r * .24), k._fill..color = const Color(0x55010A06));
  _c1PlayDisc(k, hero, r, spin, .16, r * .26, _c1PlayChipRed[1], _c1PlayChipRed[2], (r, heads) {
    _c1PlayChipFace(k, r, heads ? _c1PlayChipRed : _c1PlayChipBlack, heads ? .2 : .5);
    k.canvas.drawArc(Rect.fromCircle(center: Offset.zero, radius: r * .9), pi * 1.08, pi * .42, false, k._pen..color = const Color(0x8CFFFFFF)..strokeWidth = r * .055);
  }, bands: 7);
  // A glint each time a face comes round to the light.
  final glint = pow(cos(spin).abs(), 14).toDouble();
  k.sparkle(hero + Offset(-r * .52, -r * .6), r * .5 * glint, const Color(0xFFFFFBEA), turn: pi / 4 * k.loop(1), halo: gold);

  // The table's printed layout along the bottom: a double line, the boxes under it, a ring in each to set a chip
  // in.
  final foot = k.h;
  k.shade(const [Color(0x00000000), Color(0x99010A06)], area: Rect.fromLTRB(0, foot - 30 * u, k.w, foot));
  final low = Offset(50 * u, foot + 64 * u);
  final layout = Path(), spots = Path();
  for (final r in const [70.6, 72.2]) {
    layout.addArc(Rect.fromCircle(center: low, radius: r * u), -pi * .78, pi * .56);
  }
  for (var i = -4; i <= 4; i++) {
    final a = -pi / 2 + (i + .5) * .19;
    final p = low + Offset.fromDirection(a, 70.6 * u), q = low + Offset.fromDirection(a, 62 * u);
    layout
      ..moveTo(p.dx, p.dy)
      ..lineTo(q.dx, q.dy);
    final spot = low + Offset.fromDirection(a - .095, 66.4 * u);
    spots
      ..addOval(Rect.fromCenter(center: spot, width: 6.4 * u, height: 3.4 * u))
      ..addPath(_C1.sparklePath(spot, 1.1 * u, 0, .42), Offset.zero);
  }
  k.stroke(layout, gold.withValues(alpha: .42), .32 * u);
  k.stroke(spots, gold.withValues(alpha: .3), .26 * u);

  // Chips lying on it where they came to rest, and the dealer's gold button.
  _c1PlayLyingChip(k, Offset(12.5 * u, foot - 2.6 * u), 5.4 * u, _c1PlayChipRed, .4);
  _c1PlayLyingChip(k, Offset(68 * u, foot - 4.2 * u), 4.6 * u, _c1PlayChipBlue, 1.3);
  _c1PlayLyingChip(k, Offset(89 * u, foot - 1.6 * u), 5.8 * u, _c1PlayChipBlack, 2.2);
  final button = Offset(52 * u, foot - 2.4 * u);
  k.canvas.drawOval(Rect.fromCenter(center: button + Offset(.6 * u, .9 * u), width: 9.6 * u, height: 3.5 * u), k._fill..color = const Color(0x73010A06));
  k.canvas.drawOval(Rect.fromCenter(center: button, width: 9.2 * u, height: 3.3 * u), k._fill..color = const Color(0xFF8A641A));
  k.canvas.drawOval(Rect.fromCenter(center: button - Offset(0, .9 * u), width: 9.2 * u, height: 3.3 * u), k._fill..color = gold);
  k.canvas.drawOval(Rect.fromCenter(center: button - Offset(0, .9 * u), width: 7 * u, height: 2.4 * u), k._pen..color = const Color(0xFF8A641A)..strokeWidth = .28 * u);
  k.canvas.save();
  k.canvas.translate(button.dx, button.dy - .9 * u);
  k.canvas.scale(1, .36);
  k.fill(_C1.starPath(Offset.zero, 2.2 * u, inner: .5), const Color(0xFFFFF4D0));
  k.canvas.restore();
  k.sparkle(button + Offset(-3 * u, -1.6 * u), 2 * u * k.pulse(2, .3), const Color(0xFFFFFBEA), turn: pi / 4, halo: gold);

  // One chip rolling in along the line from the right: it slows, spins down flat like a coin, lies there a while,
  // and is drawn off to the left.
  final t = k.t, cr = 3.9 * u;
  final roll = _c1PlayEase(t / .3), down = _c1PlaySmooth((t - .3) / .16), away = t < .84 ? 0.0 : pow((t - .84) / .16, 2).toDouble();
  final at = Offset((108 - 74 * roll - 46 * away) * u, foot - 1.4 * u - cr * (1 - .56 * down));
  k.canvas.drawOval(Rect.fromCenter(center: Offset(at.dx + .6 * u, foot - 1.1 * u), width: cr * (1.2 + .9 * down), height: cr * .3), k._fill..color = const Color(0x66010A06));
  _c1PlayDisc(k, at, cr, .5 + .72 * down, 2.5 * pi * down, cr * .26, _c1PlayChipIvory[1], _c1PlayChipIvory[2], (r, heads) {
    _c1PlayChipFace(k, r, _c1PlayChipIvory, -74 * roll * u / cr);
  }, bands: 5);

  // The lamp's light glancing off the table.
  k.each(7, 23, (i, dice, life) {
    final at = Offset(k.w * dice.nextDouble(), foot - (1.5 + 6 * dice.nextDouble()) * u);
    k.sparkle(at, 2 * u * sin(pi * life), const Color(0xFFFFF6D8), turn: life * pi, halo: gold);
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
  // (The sky and what is in it stay out of the person's banner.)
  k.backdrop(() {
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
  });

  // The starburst in the upper left: the tube that flickers, on a round board of its own hung from the top (the
  // board carries it over a light banner).
  final burst = Offset(28 * u, 9.8 * u + .3 * u * k.wave(1, .4));
  k.line(Offset(28 * u, 0), burst + Offset(0, -8.6 * u), const Color(0xFF7A5A46), .55 * u);
  k.disc(burst + Offset(.7 * u, .9 * u), 8.8 * u, const Color(0x6605020A));
  k.disc(burst, 8.6 * u, const Color(0xFF2E0A26));
  k.ring(burst, 8.6 * u, const Color(0xFFE0A23C), .5 * u);
  k.ring(burst, 7.6 * u, const Color(0x66E0A23C), .2 * u);
  final flicker = _c1PlayFlicker(k);
  final rays = Path();
  for (var i = 0; i < 8; i++) {
    final a = i * pi / 4 + pi / 8, far = (i.isEven ? 6.7 : 4.2) * u;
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
  k.glow(sign, 27 * u, const Color(0x4DFF6A3C));
  k.line(Offset(62 * u, 0), sign + Offset(-9 * u, -5 * u), const Color(0xFF7A5A46), .55 * u);
  k.line(Offset(86 * u, 0), sign + Offset(13 * u, -5 * u), const Color(0xFF7A5A46), .55 * u);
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

// ---- Gold vault ----
// A gold vault: in the upper right a round vault door stands swung open, a thick steel door with a spoked wheel
// that keeps turning, and warm light pours out of the vault with slowly turning rays; gold bars are stacked inside,
// and a low bed of coins and bars lies along the bottom of the card. In front: glints and gold dust.

const _c1PlayGold = Color(0xFFFFC83C), _c1PlayGoldLight = Color(0xFFFFEEA8), _c1PlayGoldDeep = Color(0xFFB86E08), _c1PlayGoldDark = Color(0xFF6E3C04);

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

void _c1PlayGoldvault(_C1 k) {
  final u = k.u;
  final c = k.canvas;
  final ground = k.h;
  _c1PlayWash(k, const Color(0xF5241806));
  // The light: it pours out of the open vault, a fan of rays slowly turning, and the gold along
  // the bottom glows in it.
  final vault = Offset(66 * u, 18.5 * u);
  // The long rays light the wall and stay out of the person's banner with it; round the vault itself they are
  // drawn once more, short and fading out, as its own light.
  final near = Paint()
    ..shader = const RadialGradient(colors: [Color(0x4DFFD66E), Color(0x33FFD66E), Color(0x00FFD66E)], stops: [0, .5, 1]).createShader(Rect.fromCircle(center: vault, radius: 30 * u));
  final fans = <(Path, double)>[];
  for (final (count, way, alpha, wide) in const [(12, 1, .1, .12)]) {
    final rays = Path();
    final turn = way * 2 * pi * k.loop(1) / count;
    for (var i = 0; i < count; i++) {
      final a = turn + i * 2 * pi / count;
      rays
        ..moveTo(vault.dx, vault.dy)
        ..lineTo(vault.dx + cos(a - wide) * k.h * 1.3, vault.dy + sin(a - wide) * k.h * 1.3)
        ..lineTo(vault.dx + cos(a + wide) * k.h * 1.3, vault.dy + sin(a + wide) * k.h * 1.3)
        ..close();
    }
    fans.add((rays, alpha));
  }
  k.backdrop(() {
    k.glow(Offset(50 * u, ground + 4 * u), 46 * u, const Color(0x66E08A10));
    k.glow(vault, 66 * u, const Color(0x6BE08A10));
    for (final (rays, alpha) in fans) {
      k.fill(rays, Color.fromRGBO(255, 214, 110, alpha));
    }
  });
  k.glow(vault, 27 * u, const Color(0x80FFC040));
  c.save();
  c.clipRect(Rect.fromCircle(center: vault, radius: 30 * u));
  c.drawPath(fans[0].$1, near);
  c.restore();
  k.vignette(const Color(0xFF080502), .62);

  // The vault's mouth: a round steel frame in the wall, and inside, in the light, gold bars stacked in a pyramid.
  final rim = 12.6 * u, hole = 10.2 * u;
  const steel = Color(0xFF596070), steelLight = Color(0xFF959EAE), steelDark = Color(0xFF23262E);
  k.disc(vault + Offset(.9 * u, 1.1 * u), rim + .5 * u, const Color(0x8C000000));
  k.disc(vault, rim, steel);
  k.ring(vault, rim - .45 * u, steelLight, .45 * u);
  final studs = Path();
  for (var i = 0; i < 12; i++) {
    studs.addOval(Rect.fromCircle(center: vault + Offset.fromDirection(i * pi / 6 + pi / 12, (rim + hole) / 2), radius: .5 * u));
  }
  k.fill(studs, steelDark);
  c.save();
  c.clipPath(Path()..addOval(Rect.fromCircle(center: vault, radius: hole)));
  c.drawCircle(
    vault,
    hole + u,
    Paint()
      ..shader = const RadialGradient(colors: [Color(0xFFFFF6CC), Color(0xFFFFC23C), Color(0xFF8A5208)], stops: [0, .5, 1]).createShader(Rect.fromCircle(center: vault + Offset(0, 2 * u), radius: 14 * u)),
  );
  // Light standing in the vault's air.
  final shafts = Path();
  for (var i = 0; i < 7; i++) {
    final a = -pi / 2 + (i - 3) * .42 + .1 * k.wave(1, i * .17);
    shafts
      ..moveTo(vault.dx, vault.dy + 2 * u)
      ..lineTo(vault.dx + cos(a - .08) * 14 * u, vault.dy + 2 * u + sin(a - .08) * 14 * u)
      ..lineTo(vault.dx + cos(a + .08) * 14 * u, vault.dy + 2 * u + sin(a + .08) * 14 * u)
      ..close();
  }
  k.fill(shafts, const Color(0x38FFFFFF));
  c.drawRect(Rect.fromLTRB(vault.dx - hole, 27.4 * u, vault.dx + hole, vault.dy + hole), k._fill..color = _c1PlayGoldDark);
  final fronts = Path(), tops = Path(), ends = Path();
  for (var row = 0; row < 4; row++) {
    for (var i = 0; i < 4 - row; i++) {
      final a = Offset(vault.dx + ((i - (3 - row) / 2) * 6.5 - 3.5) * u, (27.6 - row * 1.45) * u), b = a + Offset(6.1 * u, 0);
      final ta = a + Offset(.45 * u, -1.45 * u), tb = b + Offset(-.45 * u, -1.45 * u), back = Offset(.95 * u, -.8 * u);
      ends.addPolygon([b, tb, tb + back, b + back], true);
      tops.addPolygon([ta, tb, tb + back, ta + back], true);
      fronts.addPolygon([a, b, tb, ta], true);
    }
  }
  k.fill(ends, _c1PlayGoldDark);
  k.fill(tops, const Color(0xFFFFE07A));
  k.fill(fronts, const Color(0xFFE39A16));
  k.stroke(fronts, _c1PlayGoldDark, .2 * u);
  k.stroke(tops, const Color(0x99B86E08), .16 * u);
  k.sparkle(vault + Offset(-4.2 * u, 4.4 * u), 2.6 * u * k.pulse(2), const Color(0xFFFFFDF0), turn: pi / 4, halo: _c1PlayGold);
  k.sparkle(vault + Offset(4.6 * u, 6.4 * u), 2 * u * k.pulse(2, .5), const Color(0xFFFFFDF0), halo: _c1PlayGold);
  c.restore();
  k.ring(vault, hole + .3 * u, steelDark, .7 * u);
  c.drawArc(Rect.fromCircle(center: vault, radius: rim - 1.3 * u), pi * 1.05, pi * .42, false, k._pen..color = const Color(0x8CFFFFFF)..strokeWidth = .4 * u);

  // The door, swung open on its hinges to the right and seen at an angle (it sways a little): thick steel, bolts
  // round its edge, and the spoked wheel that keeps turning.
  final wide = 8.3 * u * (1 + .05 * k.wave(1)), tall = 13.3 * u;
  final door = Offset(78.6 * u + wide, 18.5 * u);
  for (final dy in const [-7.2, 7.2]) {
    c.drawRRect(RRect.fromRectAndRadius(Rect.fromCenter(center: Offset(79 * u, (18.5 + dy) * u), width: 4.2 * u, height: 2.4 * u), Radius.circular(.6 * u)), k._fill..color = steelDark);
    k.line(Offset(79 * u, (18.5 + dy - 1.6) * u), Offset(79 * u, (18.5 + dy + 1.6) * u), steelLight, .7 * u);
  }
  c.drawOval(Rect.fromCenter(center: door - Offset(1.9 * u, 0), width: wide * 2, height: tall * 2), k._fill..color = const Color(0xFF30343D));
  c.save();
  c.translate(door.dx, door.dy);
  c.scale(wide / tall, 1);
  k.disc(Offset.zero, tall, steel);
  k.ring(Offset.zero, tall * .955, steelLight, tall * .04);
  k.disc(Offset.zero, tall * .72, const Color(0xFF474D5A));
  k.ring(Offset.zero, tall * .72, steelDark, tall * .03);
  final bolts = Path();
  for (var i = 0; i < 10; i++) {
    bolts.addOval(Rect.fromCircle(center: Offset.fromDirection(i * pi / 5 + .3, tall * .84), radius: tall * .055));
  }
  k.fill(bolts, const Color(0xFFB4BCCA));
  // The vault's light on the door's near edge, daylight on its far one.
  c.drawArc(Rect.fromCircle(center: Offset.zero, radius: tall * .9), pi * .72, pi * .56, false, k._pen..color = const Color(0xB3FFC860)..strokeWidth = tall * .05);
  c.drawArc(Rect.fromCircle(center: Offset.zero, radius: tall * .9), -pi * .32, pi * .3, false, k._pen..color = const Color(0x59FFFFFF)..strokeWidth = tall * .035);
  const brass = Color(0xFFE8B84A);
  final turn = 2 * pi * k.loop(1);
  final spokes = Path(), knobs = Path();
  for (var i = 0; i < 5; i++) {
    final dir = Offset.fromDirection(turn + i * 2 * pi / 5);
    spokes
      ..moveTo(0, 0)
      ..lineTo(dir.dx * tall * .52, dir.dy * tall * .52);
    knobs.addOval(Rect.fromCircle(center: dir * (tall * .54), radius: tall * .06));
  }
  k.stroke(spokes, const Color(0xFFB8860E), tall * .06);
  k.ring(Offset.zero, tall * .4, brass, tall * .075);
  k.fill(knobs, _c1PlayGoldLight);
  k.disc(Offset.zero, tall * .13, brass);
  k.disc(Offset.zero, tall * .055, steelDark);
  c.restore();
  k.sparkle(door + Offset(-wide * .3, -tall * .36), 2.4 * u * k.pulse(3, .3), const Color(0xFFFFFDF0), turn: pi / 4 * k.loop(1), halo: _c1PlayGold);

  // The heap: coins lying every way, row on row, low under the words and piled up in the two corners, with bars
  // half buried in it.
  double top(double f) => 7.2 + 9 * f * f * f * f;
  k.still(0, Rect.fromLTRB(0, ground - 20 * u, k.w, ground), (k) {
    final mound = Path()..moveTo(-2 * u, ground + u);
    for (var i = 0; i <= 20; i++) {
      final x = i / 20;
      mound.lineTo(k.w * x, ground - (top(2 * x - 1) - 1.4) * u);
    }
    mound
      ..lineTo(k.w + 2 * u, ground + u)
      ..close();
    k.fill(mound, const Color(0xFF8A520A));
    final dice = Random(19);
    for (var row = 0; row < 5; row++) {
      final edges = Path(), faces = Path(), rings = Path(), shines = Path();
      final count = 8 + row;
      for (var i = 0; i < count; i++) {
        final f = ((i + .2 + .6 * dice.nextDouble()) / count * 2 - 1) * 1.04;
        final c = Offset((50 + f * 50) * u, ground - (top(f.clamp(-1.0, 1.0)) - 2.6) * (1 - row * .22) * u + dice.nextDouble() * .8 * u);
        final rx = (5.9 + 1.2 * dice.nextDouble()) * u, ry = rx * (.34 + .2 * dice.nextDouble()), tilt = (dice.nextDouble() - .5) * .6;
        _c1PlayOval(edges, c + Offset(0, 1.35 * u), rx, ry, tilt);
        _c1PlayOval(faces, c, rx, ry, tilt);
        if (row > 1) _c1PlayOval(rings, c, rx * .7, ry * .7, tilt);
        _c1PlayOval(shines, c + Offset(-rx * .3, -ry * .35), rx * .28, ry * .2, tilt);
      }
      k.fill(edges, _c1PlayGoldDeep);
      k.fill(faces, Color.lerp(const Color(0xFFE39A16), _c1PlayGold, row / 4)!);
      k.stroke(faces, _c1PlayGoldDark, .3 * u);
      k.stroke(rings, const Color(0xCCA86208), .32 * u);
      k.fill(shines, const Color(0xB3FFF3C0));
      if (row == 1) {
        _c1PlayBar(k, Offset(3.5 * u, ground - 6 * u), 19 * u, .2);
        _c1PlayBar(k, Offset(96.5 * u, ground - 6.5 * u), 20 * u, -.18);
      }
      if (row == 2) {
        _c1PlayBar(k, Offset(30 * u, ground - .8 * u), 18 * u, -.06);
        _c1PlayBar(k, Offset(72 * u, ground - 1 * u), 18 * u, -.03);
        _c1PlayBar(k, Offset(52 * u, ground - .4 * u), 19 * u, .04);
      }
    }
  });
  // The heap glittering.
  k.each(9, 27, (i, dice, life) {
    final x = dice.nextDouble();
    final at = Offset(k.w * x, ground - (1 + (top(2 * x - 1) - 1.5) * dice.nextDouble()) * u);
    k.sparkle(at, (1.6 + 1.8 * dice.nextDouble()) * u * sin(pi * life), const Color(0xFFFFFBE0), turn: life * pi / 2, halo: _c1PlayGold);
  }, speed: 2);
  // Gold dust carried out of the vault on the light.
  k.each(14, 8, (i, dice, life) {
    final a = pi * .72 + (dice.nextDouble() - .5) * 2.3;
    final at = vault + Offset.fromDirection(a, (13 + 70 * life) * u);
    k.line(at, at + Offset.fromDirection(a, (1.2 + 2 * dice.nextDouble()) * u), Color.fromRGBO(255, 232, 160, .6 * sin(pi * life)), .28 * u);
  });
}

void _c1PlayGoldvaultFront(_C1 k) {
  final u = k.u;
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

// ---- House of cards ----
// Black and gold art deco: a gold sunburst and fine line work, the four suits drifting by embossed in the dark, and
// in the upper right a house of cards, three tiers high, that is built card by card once a loop, stands, and is
// carried off again; loose cards lie in the bottom corners. In front: one card drifting down past the edge and gold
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

/// A small card lying on zero, [wide] by [tall], drawn plainly (the tower's cards): [suit] 0 to 3 shows its face
/// with that suit, -1 its wine red back. [alpha] fades it.
void _c1PlayCard(_C1 k, double wide, double tall, int suit, [double alpha = 1]) {
  final c = k.canvas;
  const gold = Color(0xFFE8C06A);
  final shape = RRect.fromRectAndRadius(Rect.fromCenter(center: Offset.zero, width: wide, height: tall), Radius.circular(wide * .1));
  // A dark rim outside the gold edge: the card reads on a light banner too.
  c.drawRRect(shape.inflate(wide * .055), k._fill..color = const Color(0xFF2A1E0C).withValues(alpha: .8 * alpha));
  if (suit < 0) {
    c.drawRRect(shape, k._fill..color = const Color(0xFF7A1128).withValues(alpha: alpha));
    c.drawRRect(shape.deflate(wide * .15), k._pen..color = gold.withValues(alpha: .75 * alpha)..strokeWidth = wide * .04);
    k.fill(_c1PlaySuit(3, Offset.zero, wide * .46), gold.withValues(alpha: .85 * alpha));
  } else {
    c.drawRRect(shape, k._fill..color = const Color(0xFFFFFCF2).withValues(alpha: alpha));
    k.fill(_c1PlaySuit(suit, Offset.zero, wide * .54), (suit.isEven ? const Color(0xFF17171C) : const Color(0xFFC8102E)).withValues(alpha: alpha));
  }
  c.drawRRect(shape, k._pen..color = gold.withValues(alpha: alpha)..strokeWidth = wide * .06);
}

/// A card seen from the side and a little from above: its length runs from [foot] to [tip], its width goes back
/// into the picture along [depth].
void _c1PlayStoodCard(_C1 k, Offset foot, Offset tip, Offset depth, int suit, double alpha) {
  const wide = 10.0, tall = 14.0;
  final along = tip - foot, mid = foot + along / 2 + depth / 2;
  k.canvas.save();
  k.canvas.transform(Matrix4(depth.dx / wide, depth.dy / wide, 0, 0, -along.dx / tall, -along.dy / tall, 0, 0, 0, 0, 1, 0, mid.dx, mid.dy, 0, 1).storage);
  _c1PlayCard(k, wide, tall, suit, alpha);
  k.canvas.restore();
}

void _c1PlayHouseofcards(_C1 k) {
  final u = k.u;
  const gold = Color(0xFFE8C06A), pale = Color(0xFFFFF0C0);
  final c = k.canvas;
  _c1PlayWash(k, const Color(0xF5121217));
  final pivot = Offset(73 * u, 38 * u);

  // The four suits, embossed in the dark and drifting up: a shadow below, a lit edge above. (Backdrop: they stay
  // out of the person's banner.)
  k.backdrop(() => k.each(5, 15, (i, dice, life) {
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
  }));

  // The sunburst behind the house of cards: gold rays stepping out from under it, a shimmer running across them.
  // The wide one is backdrop and stays out of the person's banner; the house of cards stands in a pointed arch of
  // its own, dark with a gold rim, which carries the rays over any banner, light or dark.
  final bands = [
    for (var band = 0; band < 3; band++)
      () {
        final rays = Path();
        for (var i = band; i < 21; i += 3) {
          final a = -pi + (i + .5) * pi / 21, reach = (i.isEven ? 62 : 50) * u;
          rays
            ..moveTo(pivot.dx + cos(a) * 9 * u, pivot.dy + sin(a) * 9 * u)
            ..lineTo(pivot.dx + cos(a - .045) * reach, pivot.dy + sin(a - .045) * reach)
            ..lineTo(pivot.dx + cos(a + .045) * reach, pivot.dy + sin(a + .045) * reach)
            ..close();
        }
        return rays;
      }(),
  ];
  k.backdrop(() {
    k.glow(pivot + Offset(0, -14 * u), 46 * u, const Color(0x40E8C06A));
    for (var band = 0; band < 3; band++) {
      k.fill(bands[band], gold.withValues(alpha: .1 + .1 * k.pulse(1, band / 3)));
    }
    k.stroke(Path()..addArc(Rect.fromCircle(center: pivot, radius: 46 * u), pi, pi), gold.withValues(alpha: .34), .3 * u);
  });
  final spring = Offset(73.8 * u, 31.8 * u);
  Path pointed(double half, double high) {
    final r = (half * half + high * high) / (2 * half);
    return Path()
      ..moveTo(spring.dx - half, spring.dy)
      ..arcToPoint(spring + Offset(0, -high), radius: Radius.circular(r))
      ..arcToPoint(spring + Offset(half, 0), radius: Radius.circular(r))
      ..close();
  }

  final arch = pointed(20.5 * u, 31.2 * u);
  k.fill(arch, const Color(0xF2121217));
  c.save();
  c.clipPath(arch);
  k.glow(spring + Offset(0, -6 * u), 30 * u, const Color(0x38E8C06A));
  for (var band = 0; band < 3; band++) {
    k.fill(bands[band], gold.withValues(alpha: .16 + .16 * k.pulse(1, band / 3)));
  }
  c.restore();
  k.stroke(pointed(18.2 * u, 28.4 * u), gold.withValues(alpha: .4), .25 * u);
  k.stroke(arch, const Color(0xFF7A5A1E), .9 * u);
  k.stroke(arch, gold, .45 * u);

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

  // Loose cards lying in the bottom corners, one in each sliding a little over the other.
  for (final (x, y, turn, suit, slide) in const [(88.5, 4.6, .35, -1, .0), (93.0, 8.6, -.5, 1, 2.6), (9.0, 2.0, -.3, -1, .0), (3.4, 4.2, .7, 0, -2.2)]) {
    c.save();
    c.translate((x + slide * k.wave(1, x * .01)) * u, ground - y * u);
    c.scale(1, .6);
    c.rotate(turn + .05 * slide * k.wave(1, x * .01));
    if (suit < 0) {
      _c1PlayCard(k, 10.5 * u, 15 * u, -1);
    } else {
      _c1PlayAce(k, 10.5 * u, 15 * u, suit);
    }
    c.restore();
  }

  // The house of cards on its table: three tiers of cards leaning in pairs, flat cards between the tiers. It is
  // built card by card (each slides in and tips up into place), stands most of the loop, the top pair never quite
  // still, and is carried off again from the top down.
  final base = 33.2 * u, cx = 72 * u, t = k.loop(1, .45);
  const lean = 1.12;
  final long = 10.2 * u, half = long * cos(lean), rise = long * sin(lean) + .3 * u;
  final depth = Offset(3.6 * u, -1.9 * u);
  final table = Path()..addPolygon([Offset(53 * u, base), Offset(91 * u, base), Offset(96.5 * u, base - 2.9 * u), Offset(58.5 * u, base - 2.9 * u)], true);
  k.fill(table, const Color(0xFF1B1B21));
  k.stroke(table, gold.withValues(alpha: .5), .25 * u);
  k.line(Offset(53 * u, base + .8 * u), Offset(91 * u, base + .8 * u), gold.withValues(alpha: .8), .5 * u);
  var index = 0;
  // [kind]: 0 a card leaning to the right from its foot at ([x], [y]), 1 one leaning to the left, 2 one lying flat
  // with its middle there.
  void card(double x, double y, int kind, int suit) {
    final n = index++;
    final arrive = .02 + n * .014 + (n >= 6 ? .01 : 0) + (n >= 8 ? .01 : 0) + (n >= 12 ? .01 : 0) + (n >= 13 ? .01 : 0);
    final leave = .9 + (14 - n) * .004;
    if (t < arrive || t >= leave + .04) return;
    final come = (t - arrive) / .06, go = ((t - leave) / .04).clamp(0.0, 1.0);
    final slide = _c1PlayEase(come / .65), tip = _c1PlaySmooth((come - .45) / .55);
    final alpha = min(come * 5, 1.0) * (1 - go);
    final off = Offset(13 * u, -3.5 * u) * (1 - slide) + Offset(12 * u, -18 * u) * (go * go);
    if (kind == 2) {
      final a = -1.3 * go;
      final middle = Offset(x, y) + off, reach = Offset(cos(a), sin(a)) * (long * .51);
      _c1PlayStoodCard(k, middle - reach, middle + reach, depth, suit, alpha);
      return;
    }
    // The top pair rocks as it is set down, and keeps trembling.
    final settled = t - arrive - .06;
    final rock = n < 13 || settled < 0 ? 0.0 : .1 * sin(2 * pi * 16 * settled) * exp(-settled * 22) + .012 * sin(2 * pi * 5 * t);
    final a = .15 + (lean - .15) * tip + (kind == 0 ? rock : -rock) + 1.5 * go;
    final foot = Offset(x, y) + off;
    _c1PlayStoodCard(k, foot, foot + Offset((kind == 0 ? 1 : -1) * cos(a), -sin(a)) * long, depth, suit, alpha);
  }

  for (var tier = 0; tier < 3; tier++) {
    final y = base - tier * rise;
    for (var p = 0; p < 3 - tier; p++) {
      final x = cx + (p - (2 - tier) / 2) * 2 * half;
      card(x - half, y, 0, const [0, 1, 3, 2, 1, 0][tier * 2 + p]);
      card(x + half, y, 1, -1);
    }
    for (var p = 0; p < 2 - tier; p++) {
      card(cx + (p - (1 - tier) / 2) * 2 * half, y - rise + .3 * u, 2, const [3, 2, 0][tier + p]);
    }
  }
  // A breath of gold dust as the last pair goes on, and light catching the gold edges while it stands.
  final top = Offset(cx + depth.dx / 2, base - 3 * rise);
  final breath = (t - .3) / .3;
  if (breath > 0 && breath < 1) {
    final dust = Random(9);
    for (var i = 0; i < 10; i++) {
      final a = -pi / 2 + (dust.nextDouble() - .5) * 2.6, far = (3 + 12 * dust.nextDouble()) * _c1PlayEase(breath) * u;
      k.sparkle(top + Offset(cos(a) * far * 1.3, 4 * u + sin(a) * far), (.7 + 1.3 * dust.nextDouble()) * u * sin(pi * breath), pale, turn: breath * pi, halo: gold);
    }
  }
  final stands = _c1PlaySmooth((t - .3) / .05) * (1 - _c1PlaySmooth((t - .88) / .04));
  k.sparkle(top + Offset(0, -1.5 * u), 3 * u * stands * k.pulse(2), pale, turn: pi / 4, halo: gold);
  k.sparkle(Offset(cx - 2.6 * half, base - .8 * rise), 2.1 * u * stands * k.pulse(2, .45), pale, halo: gold);
  k.sparkle(Offset(cx + 2.4 * half + depth.dx, base - 1.4 * rise), 1.8 * u * stands * k.pulse(3, .7), pale, halo: gold);
}

void _c1PlayHouseofcardsFront(_C1 k) {
  final u = k.u;
  const gold = Color(0xFFE8C06A);
  final c = k.canvas;
  // One card drifting down past the right edge, rocking like a leaf and turning over as it falls.
  final life = k.loop(1, .45);
  if (life < .62) {
    final f = life / .62;
    final at = Offset((97 + 4.5 * sin(2 * pi * f * 2)) * u, -14 * u + (k.h + 28 * u) * f);
    final flip = cos(2 * pi * (f * 1.5 + .1));
    c.save();
    c.translate(at.dx, at.dy);
    c.rotate(.2 + .5 * sin(2 * pi * f * 2 + 1.2));
    c.scale(1, max(flip.abs(), .04));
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

// ---- Pixel quest ----
// A living 8-bit world, everything on a grid of pixels: a banded night sky with twinkling stars and a moon, clouds
// and two rows of hills scrolling by at their own speeds, two floating islands over the banner with gems turning
// on one and a heart on the other, a strip of hearts and gem blocks in the top left corner, and along the bottom a
// small hooded hero who runs and jumps for the gems coming at him. A faint scanline rolls down the screen. In
// front: the gems bursting into sparkles, and pixel sparkles.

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

/// Adds a sprite as [_c1PlayPxSprite] does, with a dark pixel round it, so that it reads on a light banner as well
/// as on a dark one. [ink] must be empty of the outline's colour or have it first: the outline goes underneath.
void _c1PlayPxOutlined(Map<Color, Path> ink, double px, int x, int y, List<String> rows, Map<String, Color> palette) {
  final dark = _c1PlayPxInk['K']!;
  for (var r = 0; r < rows.length; r++) {
    final row = rows[r];
    var c = 0;
    while (c < row.length) {
      var end = c + 1;
      while (end < row.length && palette.containsKey(row[end]) == palette.containsKey(row[c])) {
        end++;
      }
      if (palette.containsKey(row[c])) {
        _c1PlayPx(ink, px, dark, x + c - 1, y + r, end - c + 2);
        _c1PlayPx(ink, px, dark, x + c, y + r - 1, end - c, 3);
      }
      c = end;
    }
  }
  _c1PlayPxSprite(ink, px, x, y, rows, palette);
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
  'W': Color(0xFFFFF4B0),
  'E': Color(0xFFFF4A72),
  'e': Color(0xFFB02850),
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

/// A cut gem turning: face on, half turned, edge on.
const _c1PlayPxGem = [
  ['.AAA.', 'AWAAa', 'AAAaa', '.AAa.', '..a..'],
  ['..A..', '.WAa.', '.AAa.', '..A..', '..a..'],
  ['..A..', '..W..', '..A..', '..a..', '..a..'],
];

/// The gems' two colours: cyan and pink.
const _c1PlayPxGemInk = [
  <String, Color>{'A': Color(0xFF4FE3FF), 'a': Color(0xFF1A86C4), 'W': Color(0xFFFFFFFF)},
  <String, Color>{'A': Color(0xFFFF7AD0), 'a': Color(0xFFB03A92), 'W': Color(0xFFFFFFFF)},
];

const _c1PlayPxHeart = ['.EE.EE.', 'EWEEEEe', 'EEEEEEe', '.EEEEe.', '..EEe..', '...e...'];
const _c1PlayPxHeartSmall = ['EE.EE', 'EWEEe', 'EEEEe', '.EEe.', '..e..'];
const _c1PlayPxTree = ['..G..', '.GGG.', '.GgG.', 'GGGGG', 'GGgGg', '..T..', '..T..'];
const _c1PlayPxCloud = ['....cccc......', '..ccCCCCcc.cc.', '.cCCCCCCCCcCCc', 'cCCCCCCCCCCCCC', '.DDDDDDDDDDDD.'];

/// Where the arcade's grid sits on this card: a pixel's side, how many rows there are, and how far the grid is moved
/// up so that its last row ends on the card's bottom.
(double, int, double) _c1PlayPxGrid(_C1 k) {
  final px = k.w / 80;
  final rows = (k.h / px).ceil();
  return (px, rows, k.h - rows * px);
}

/// How far along the hero's gem is (0 to 1, four gems a loop): it reaches him at [_c1PlayPxCatch].
const _c1PlayPxCatch = .775;

/// How far the lower floating island has sunk this frame, in pixels (it rises and sinks twice a loop).
int _c1PlayPxBob(_C1 k, [double phase = 0]) => sin(2 * pi * (k.t * 2 + phase)) > .3 ? 1 : 0;

/// Adds a floating island to [ink], its top left corner at ([x], [y]): grass on a lump of stone that narrows
/// downwards.
void _c1PlayPxIsland(Map<Color, Path> ink, double px, int x, int y, int wide) {
  const stone = [Color(0xFF9088C4), Color(0xFF625A9C), Color(0xFF625A9C), Color(0xFF403874), Color(0xFF403874)];
  const inset = [1, 2, 3, 5, 7];
  for (var r = 0; r < 5; r++) {
    final across = wide - 2 * inset[r];
    if (across <= 0) break;
    _c1PlayPx(ink, px, stone[r], x + inset[r], y + 2 + r, across);
  }
  for (var i = 3; i < wide - 3; i += 5) {
    _c1PlayPx(ink, px, stone[3], x + i, y + 2, 2);
    _c1PlayPx(ink, px, const Color(0xFF7A72B4), x + i + 1, y + 3);
  }
  _c1PlayPx(ink, px, const Color(0xFF2E9A5A), x, y, wide, 2);
  for (var i = 0; i < wide; i++) {
    if (i % 4 == 1) _c1PlayPx(ink, px, const Color(0xFF5AE08A), x + i, y);
    if (i % 5 == 2) _c1PlayPx(ink, px, const Color(0xFF1E6A3E), x + i, y + 1, 1, 2);
  }
}

// Keep the checked sky and moon in their original draw order. Only the stars, clouds and foreground move.
class _PixelSky {
  static final _cache = <(double, int), _PixelSky>{};
  final _sky = <MapEntry<Color, Path>>[];
  final _moon = <MapEntry<Color, Path>>[];

  factory _PixelSky(double px, int rows) {
    final key = (px, rows);
    final cached = _cache[key];
    if (cached != null) return cached;
    if (_cache.length >= 4) _cache.remove(_cache.keys.first);
    return _cache[key] = _PixelSky._(px, rows);
  }

  _PixelSky._(double px, int rows) {
    final ground = rows - 6;
    final ink = <Color, Path>{};
    void flush(List<MapEntry<Color, Path>> target) {
      target.addAll(ink.entries);
      ink.clear();
    }

    // The sky: flat bands, lighter towards the hills, a row of checks where two meet.
    const bands = [Color(0xFF0C0A2A), Color(0xFF120E3A), Color(0xFF19124C), Color(0xFF21175E), Color(0xFF2E1E74), Color(0xFF4A2A8E), Color(0xFF7A3A9E), Color(0xFFB8508E)];
    final edges = [0, 12, 28, (rows * .42).round(), (rows * .6).round(), ground - 30, ground - 20, ground - 12, rows];
    for (var i = 0; i < bands.length; i++) {
      _c1PlayPx(ink, px, bands[i], 0, edges[i] - (i == 0 ? 1 : 0), 80, edges[i + 1] - edges[i] + (i == 0 ? 1 : 0));
    }
    flush(_sky);
    for (var i = 1; i < bands.length; i++) {
      for (var x = 0; x < 80; x += 2) {
        _c1PlayPx(ink, px, bands[i], x, edges[i] - 1);
        _c1PlayPx(ink, px, bands[i - 1], x + 1, edges[i]);
      }
    }
    flush(_sky);

    // The moon: a round of pixels with a shaded side and craters.
    const mx = 68, my = 10, mr = 6;
    for (var dy = -mr - 2; dy <= mr + 2; dy++) {
      final glow = sqrt(max(0, (mr + 2.4) * (mr + 2.4) - dy * dy)).round();
      if (glow > 0) _c1PlayPx(ink, px, const Color(0x1FFFF4B0), mx - glow, my + dy, glow * 2 + 1);
    }
    for (var dy = -mr - 1; dy <= mr + 1; dy++) {
      final rim = sqrt((mr + 1.5) * (mr + 1.5) - dy * dy).floor();
      _c1PlayPx(ink, px, _c1PlayPxInk['K']!, mx - rim, my + dy, rim * 2 + 1);
    }
    flush(_moon);
    for (var dy = -mr; dy <= mr; dy++) {
      final half = sqrt((mr + .4) * (mr + .4) - dy * dy).floor();
      _c1PlayPx(ink, px, const Color(0xFFFFF2B8), mx - half, my + dy, half * 2 + 1);
      // Its shaded side, lower right.
      final shade = sqrt(max(0, (mr + .4) * (mr + .4) - (dy - 3) * (dy - 3))).floor();
      final from = mx - shade + 5;
      if (from <= mx + half && dy > -3) _c1PlayPx(ink, px, const Color(0xFFD9C27A), max(from, mx - half), my + dy, mx + half - max(from, mx - half) + 1);
    }
    flush(_moon);
    _c1PlayPx(ink, px, const Color(0xFFC4A860), mx - 3, my - 3, 2, 2);
    _c1PlayPx(ink, px, const Color(0xFFC4A860), mx + 1, my + 1, 2);
    _c1PlayPx(ink, px, const Color(0xFFC4A860), mx - 2, my + 3);
    _c1PlayPx(ink, px, const Color(0xFFFFFFFF), mx - 2, my - 5, 2);
    flush(_moon);
  }

  void drawSky(Canvas canvas, Paint paint) {
    for (final entry in _sky) {
      canvas.drawPath(entry.value, paint..color = entry.key);
    }
  }

  void drawMoon(Canvas canvas, Paint paint) {
    for (final entry in _moon) {
      canvas.drawPath(entry.value, paint..color = entry.key);
    }
  }
}

void _c1PlayPixelquest(_C1 k) {
  final (px, rows, lift) = _c1PlayPxGrid(k);
  final ink = <Color, Path>{};
  final paint = Paint()..isAntiAlias = false;
  final c = k.canvas;
  void flush() => _c1PlayPxFlush(k, ink, paint);
  final ground = rows - 6;

  final staticArt = _PixelSky(px, rows);
  // What is in the sky: the moon and the clouds. Drawn with the backdrop, and once more over the person's banner,
  // where the sky itself is left out.
  void aloft() {
    staticArt.drawMoon(c, paint);

    // Clouds going by, the far ones slower.
    for (final (y, speed, phase) in const [(5, 1, .1), (22, 1, .62), (15, 2, .4)]) {
      final x = (96 * (1 - k.loop(speed, phase))).floor() - 15;
      _c1PlayPxSprite(ink, px, x, y + (speed == 2 ? (rows * .3).round() : 0), _c1PlayPxCloud, _c1PlayPxInk);
    }
    flush();
  }

  // The backdrop (the sky and its stars, the hills, the ground) stays out of the person's banner.
  k.backdrop(() {
    c.save();
    c.translate(0, lift);
    staticArt.drawSky(c, paint);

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
    flush();
    aloft();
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
    c.restore();
  });
  final banner = k.banner;
  if (banner != null) {
    c.save();
    c.clipRect(banner, doAntiAlias: false);
    c.translate(0, lift);
    aloft();
    c.restore();
  }
  c.save();
  c.translate(0, lift);

  // Two islands floating over the banner, each rising and sinking a pixel: gems turning on the lower one, a
  // heart beating on the higher one.
  final frame = (k.t * 48).floor();
  final low = 22 + _c1PlayPxBob(k), high = 14 + _c1PlayPxBob(k, .4);
  _c1PlayPxIsland(ink, px, 29, low, 21);
  _c1PlayPxIsland(ink, px, 49, high, 11);
  flush();
  _c1PlayPxOutlined(ink, px, 33, low - 7, _c1PlayPxGem[const [0, 1, 2, 1][frame % 4]], _c1PlayPxGemInk[0]);
  _c1PlayPxOutlined(ink, px, 41, low - 7, _c1PlayPxGem[const [0, 1, 2, 1][(frame + 2) % 4]], _c1PlayPxGemInk[1]);
  _c1PlayPxOutlined(ink, px, 51, high - 7 - (frame % 12 < 2 ? 1 : 0), _c1PlayPxHeart, _c1PlayPxInk);
  flush();

  // The strip in the top left corner: three hearts, and a block for each gem taken so far this loop.
  _c1PlayPx(ink, px, const Color(0xFF4A3AB8), 2, 2, 41, 9);
  _c1PlayPx(ink, px, const Color(0xFF7A6AE0), 2, 2, 41, 1);
  _c1PlayPx(ink, px, const Color(0xF2140C2A), 3, 3, 39, 7);
  flush();
  for (var i = 0; i < 3; i++) {
    _c1PlayPxSprite(ink, px, 4 + 6 * i, 4, _c1PlayPxHeartSmall, _c1PlayPxInk);
  }
  _c1PlayPxSprite(ink, px, 23, 4, _c1PlayPxGem[0], _c1PlayPxGemInk[0]);
  final run = k.loop(4);
  final taken = (k.t * 4 + 1 - _c1PlayPxCatch).floor();
  for (var i = 0; i < 4; i++) {
    final fresh = i == taken - 1 && (run - _c1PlayPxCatch) >= 0 && (run - _c1PlayPxCatch) < .1;
    final color = i >= taken ? const Color(0xFF2A2068) : (fresh ? const Color(0xFFFFFFFF) : _c1PlayPxGemInk[i % 2]['A']!);
    _c1PlayPx(ink, px, color, 30 + 3 * i, 5, 2, 3);
  }
  flush();

  // The gem coming at the hero, turning; he jumps and takes it.
  const heroX = 24;
  if (run < _c1PlayPxCatch) {
    final x = heroX + 3 + (80 * (_c1PlayPxCatch - run)).round();
    _c1PlayPxSprite(ink, px, x, ground - 19, _c1PlayPxGem[const [0, 1, 2, 1][frame % 4]], _c1PlayPxGemInk[(k.t * 4).floor() % 2]);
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
  c.restore();
  // Both belong to the screen, not to the person's banner.
  k.backdrop(() {
    c.drawPath(lines.shift(Offset(0, lift)), paint..color = const Color(0x14000000));
    for (var i = 0; i < 2; i++) {
      final bar = k.h * (((k.loop(1) + i * .5) % 1) * 1.2 - .1);
      c.drawRect(
        Rect.fromLTRB(0, bar - 9 * k.u, k.w, bar + 9 * k.u),
        Paint()
          ..shader = const LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0x00FFFFFF), Color(0x17C8D8FF), Color(0x00FFFFFF)])
              .createShader(Rect.fromLTRB(0, bar - 9 * k.u, k.w, bar + 9 * k.u)),
      );
      k.line(Offset(0, bar), Offset(k.w, bar), const Color(0x1FE0E8FF), .35 * k.u);
    }
  });
}

void _c1PlayPixelquestFront(_C1 k) {
  final (px, rows, lift) = _c1PlayPxGrid(k);
  final ink = <Color, Path>{};
  final paint = Paint()..isAntiAlias = false;
  k.canvas.save();
  k.canvas.translate(0, lift);
  final ground = rows - 6;
  // A glint on each of the islands' gems in turn: a cross that grows, then four dots flying apart.
  final glint = k.loop(2);
  for (var i = 0; i < 2; i++) {
    final life = ((glint + i * .5) % 1) / .2;
    if (life >= 1) continue;
    final x = 35 + 8 * i, y = 17 + _c1PlayPxBob(k);
    final step = (life * 4).floor();
    final color = _c1PlayPxGemInk[i]['A']!;
    if (step == 3) {
      for (final (dx, dy) in const [(3, -3), (-3, -3), (3, 3), (-3, 3)]) {
        _c1PlayPx(ink, px, color, x + dx, y + dy);
      }
    } else {
      _c1PlayPx(ink, px, const Color(0xFFFFFFFF), x - step - 1, y, step * 2 + 3);
      _c1PlayPx(ink, px, const Color(0xFFFFFFFF), x, y - step - 1, 1, step * 2 + 3);
    }
  }
  // The hero's gem, taken: it bursts into sparkles of its own colour where it was.
  final run = k.loop(4);
  if (run >= _c1PlayPxCatch && run < _c1PlayPxCatch + .18) {
    final burst = (run - _c1PlayPxCatch) / .18;
    final reach = 1 + (burst * 6).floor();
    final gem = _c1PlayPxGemInk[(k.t * 4).floor() % 2];
    for (final (dx, dy) in const [(1, 0), (-1, 0), (0, 1), (0, -1), (1, 1), (-1, -1), (1, -1), (-1, 1)]) {
      final far = dx != 0 && dy != 0 ? (reach * .7).round() : reach;
      _c1PlayPx(ink, px, dx == 0 || dy == 0 ? const Color(0xFFFFFFFF) : gem['A']!, 29 + dx * far, ground - 17 + dy * far, burst < .5 ? 2 : 1, burst < .5 ? 2 : 1);
    }
    if (burst < .34) {
      _c1PlayPx(ink, px, gem['A']!, 28, ground - 17, 3);
      _c1PlayPx(ink, px, gem['A']!, 29, ground - 18, 1, 3);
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
// Racing, in red, white and carbon black: a checkered ribbon waving along the top, a start-light gantry in the
// upper right whose five lamps come on red one by one, hold, and all go out at once with a flash of green, and at
// the bottom a road rushing at the viewer under a red dusk, the tail lights of the cars ahead drawn out into
// streaks that surge when the lights go out; tyre smoke and heat drift up off the road. In front: speed streaks at
// the edges and sparks.

void _c1PlayTurbo(_C1 k) {
  final u = k.u;
  final c = k.canvas;
  const red = Color(0xFFE5202E), hot = Color(0xFFFF5A3C), white = Color(0xFFF4F4F6), carbon = Color(0xFF0C0C10);
  _c1PlayWash(k, const Color(0xF5140A0C));
  // The road. Its far end is where everything rushes out of.
  final ground = k.h, horizon = ground - 33 * u, drop = ground - horizon;
  final far = Offset(50 * u, horizon);
  // The start: the lamps come on from a tenth of the loop in, and all go out at [go]; the cars surge then.
  final t = k.t;
  const go = .56;
  final surge = _c1PlaySmooth((t - go) / .04) * (1 - _c1PlaySmooth((t - go - .04) / .34));
  k.shade(const [Color(0x00E5202E), Color(0x47C81A2A), Color(0xB8FF5A3C)], area: Rect.fromLTRB(0, horizon - 30 * u, k.w, horizon), stops: const [0, .65, 1]);
  k.glow(far, 26 * u, const Color(0x99FFB48A));
  // (The dusk's own lines and smoke: they stay out of the person's banner.)
  k.backdrop(() {
    k.speedLines(far, 36 * u, k.h, 22, 4, const Color(0x0BFFFFFF), spin: (k.t * 24).floor() * .7);
    // Tyre smoke drifting up off the road into the dusk, and the heat standing over it: both faint.
    k.each(6, 31, (i, dice, life) {
      final x = (16 + 68 * dice.nextDouble() + 12 * (dice.nextDouble() - .5) * life) * u + 3 * u * sin(2 * pi * (life + dice.nextDouble()));
      k.glow(Offset(x, horizon - 2 * u - 40 * u * life), (7 + 13 * life) * u, Color.fromRGBO(226, 204, 208, .1 * sin(pi * life)));
    });
  });
  final shimmer = Path();
  for (var j = 0; j < 5; j++) {
    final y = horizon - (3.5 + 4.6 * j) * u;
    for (var x = -2.0; x <= 102; x += 4) {
      final at = Offset(x * u, y + .4 * u * sin(2 * pi * (x / 17 + j * .3 + k.loop(2))));
      x < 0 ? shimmer.moveTo(at.dx, at.dy) : shimmer.lineTo(at.dx, at.dy);
    }
  }
  k.stroke(shimmer, const Color(0x14FFB48A), .3 * u);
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
    final yc = screen(z), yt = screen(z * (.3 - .14 * surge));
    for (final lamp in const [-.085, .085]) {
      final a = Offset(far.dx + half(yc) * (weave + lamp), yc), b = Offset(far.dx + half(yt) * (weave + lamp), yt);
      final streak = Path()..addPolygon([a.translate(-.12 * u, 0), a.translate(.12 * u, 0), b.translate(half(yt) * .035, 0), b.translate(-half(yt) * .035, 0)], true);
      k.fill(streak, Color.fromRGBO(255, 42, 58, .45 + .3 * surge));
      k.line(a, Offset.lerp(a, b, .55)!, const Color(0xD9FF6A5A), .22 * u);
      k.glow(a, (half(yc) * .22 + u) * (1 + .5 * surge), const Color(0xCCFF2A3A));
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

  // The start lights: a dark gantry hung from the top, five lamps in it.
  final bar = Rect.fromLTRB(55 * u, 12.5 * u, 96 * u, 25.5 * u);
  final lit = t >= go ? 0 : ((t - .1) / .08 + 1).floor().clamp(0, 5);
  final green = t < go ? 0.0 : (1 - (t - go) / .14).clamp(0.0, 1.0);
  k.glow(bar.center, 34 * u, Color.fromRGBO(255, 40, 40, .07 * lit));
  if (green > 0) k.glow(bar.center, 40 * u, Color.fromRGBO(60, 232, 106, .42 * green));
  for (final x in const [63.5, 87.5]) {
    k.line(Offset(x * u, 0), Offset(x * u, 13 * u), const Color(0xFF4A4D57), 2.3 * u);
    k.line(Offset(x * u, 0), Offset(x * u, 13 * u), const Color(0xFF1C1D22), 1.7 * u);
    k.line(Offset((x - .45) * u, 0), Offset((x - .45) * u, 13 * u), const Color(0xFF5A5E68), .3 * u);
  }
  final shape = RRect.fromRectAndRadius(bar, Radius.circular(2.6 * u));
  c.drawRRect(shape.shift(Offset(.6 * u, 1 * u)), k._fill..color = const Color(0xA6000000));
  c.drawRRect(shape, k._fill..color = const Color(0xFF23252C));
  c.drawRRect(shape.deflate(1.1 * u), k._fill..color = carbon);
  c.drawRRect(shape, k._pen..color = const Color(0xFF4A4D57)..strokeWidth = .4 * u);
  k.line(Offset(58 * u, 13 * u), Offset(93 * u, 13 * u), const Color(0x66C8CCD6), .3 * u);
  for (var i = 0; i < 5; i++) {
    final at = Offset((60.1 + 7.7 * i) * u, 19 * u);
    final on = i < lit ? _c1PlayEase((t - .1 - .08 * i) / .012) : 0.0;
    k.disc(at, 3.3 * u, const Color(0xFF07070A));
    k.ring(at, 3.3 * u, const Color(0xFF3A3D46), .4 * u);
    // Its hood, keeping the daylight off the glass.
    c.drawArc(Rect.fromCircle(center: at, radius: 3.5 * u), pi * 1.12, pi * .76, false, k._pen..color = const Color(0xFF5A5E68)..strokeWidth = .7 * u);
    k.disc(at, 2.6 * u, const Color(0xFF2A1014));
    if (on > 0) {
      k.disc(at, 5 * u, red.withValues(alpha: .3 * on));
      k.disc(at, 2.6 * u, red.withValues(alpha: on));
      k.disc(at, 1.6 * u, hot.withValues(alpha: on));
      k.disc(at + Offset(-.8 * u, -.9 * u), .55 * u, const Color(0xFFFFE0D8).withValues(alpha: on));
    } else if (green > 0) {
      k.disc(at, 5 * u, const Color(0xFF3CE86A).withValues(alpha: .3 * green));
      k.disc(at, 2.6 * u, const Color(0xFF3CE86A).withValues(alpha: green));
      k.disc(at, 1.5 * u, const Color(0xFFD0FFDC).withValues(alpha: green));
    } else {
      c.drawArc(Rect.fromCircle(center: at, radius: 1.8 * u), pi * 1.1, pi * .4, false, k._pen..color = const Color(0x33FFFFFF)..strokeWidth = .35 * u);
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
// The winner's stage: a big gold star medal with a cut red stone at its heart, hanging in the upper right from a
// wide red and white ribbon that comes down from the top edge; it swings gently and a shine sweeps across it. Two
// spotlights swing up from the bottom corners, and a crowd along the bottom holds up lights. In front: confetti and
// paper streamers coming down, turning as they fall.

void _c1PlayChampion(_C1 k) {
  final u = k.u;
  final c = k.canvas;
  const gold = Color(0xFFFFC83C), pale = Color(0xFFFFEEA8), deep = Color(0xFFB87410), dark = Color(0xFF7A4A06);
  _c1PlayWash(k, const Color(0xF50E1230));
  final ground = k.h;
  // The medal hangs from above the top edge and swings a little.
  final hang = Offset(74 * u, -4 * u), swing = .06 * k.wave(1);
  final medal = hang + Offset(-sin(swing), cos(swing)) * (25.8 * u);

  // The spotlights: each a wide soft beam with a brighter one inside it.
  // (They light the hall, and stay out of the person's banner with it.)
  k.backdrop(() {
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
  });
  // The light on the medal, and small rays turning behind it.
  k.glow(medal, 29 * u, const Color(0x5CFFC040));
  k.speedLines(medal, 13.5 * u, 26 * u, 20, 8, const Color(0x24FFD060), spin: 2 * pi * k.loop(1), thick: 3);

  c.save();
  c.translate(hang.dx, hang.dy);
  c.rotate(swing);
  // The ribbon: two wide straps, red with a white middle, coming down to a gold clasp; the far one in shadow.
  const red = Color(0xFFE0203C), white = Color(0xFFF6F2EA);
  for (final side in const [1.0, -1.0]) {
    final dim = side > 0 ? .3 : 0.0;
    Path band(double from, double to) =>
        Path()..addPolygon([Offset(side * (12.5 - 5 * from) * u, 0), Offset(side * (12.5 - 5 * to) * u, 0), Offset(side * (2.5 - 5 * to) * u, 12.4 * u), Offset(side * (2.5 - 5 * from) * u, 12.4 * u)], true);
    k.fill(band(0, 1), Color.lerp(red, const Color(0xFF000000), dim)!);
    k.fill(band(.3, .7), Color.lerp(white, const Color(0xFF000000), dim)!);
    k.stroke(band(0, 1), const Color(0xFF6A0A1C), .26 * u);
  }
  c.drawRRect(RRect.fromRectAndRadius(Rect.fromCenter(center: Offset(0, 12.6 * u), width: 9.4 * u, height: 2.3 * u), Radius.circular(.6 * u)), k._fill..color = gold);
  c.drawRRect(RRect.fromRectAndRadius(Rect.fromCenter(center: Offset(0, 12.6 * u), width: 9.4 * u, height: 2.3 * u), Radius.circular(.6 * u)), k._pen..color = dark..strokeWidth = .3 * u);
  k.line(Offset(-3.8 * u, 12.1 * u), Offset(3.8 * u, 12.1 * u), pale, .4 * u);
  k.ring(Offset(0, 15 * u), 1.5 * u, dark, 1.1 * u);
  k.ring(Offset(0, 15 * u), 1.5 * u, gold, .6 * u);

  // The medal: a round plate, a five-pointed star on it with every point cut in a lit and a shaded half, and the
  // red stone in the middle.
  final at = Offset(0, 27 * u);
  c.translate(0, 25.8 * u);
  c.scale(1.1);
  c.translate(0, -27 * u);
  k.disc(at, 8.5 * u, deep);
  k.ring(at, 8.5 * u, dark, .34 * u);
  k.ring(at, 7.4 * u, pale, .28 * u);
  final beads = Path(), lit = Path(), shade = Path(), star = Path(), ridges = Path();
  for (var i = 0; i < 20; i++) {
    beads.addOval(Rect.fromCircle(center: at + Offset.fromDirection(i * pi / 10, 6.5 * u), radius: .42 * u));
  }
  k.fill(beads, gold);
  for (var i = 0; i < 5; i++) {
    final a = -pi / 2 + i * 2 * pi / 5;
    final tip = at + Offset.fromDirection(a, 11 * u), before = at + Offset.fromDirection(a - pi / 5, 4.9 * u), after = at + Offset.fromDirection(a + pi / 5, 4.9 * u);
    lit.addPolygon([at, before, tip], true);
    shade.addPolygon([at, tip, after], true);
    i == 0 ? star.moveTo(before.dx, before.dy) : star.lineTo(before.dx, before.dy);
    star.lineTo(tip.dx, tip.dy);
    ridges
      ..moveTo(at.dx, at.dy)
      ..lineTo(tip.dx, tip.dy);
  }
  star.close();
  k.fill(lit, gold);
  k.fill(shade, const Color(0xFFDE9414));
  k.stroke(ridges, pale, .24 * u);
  // The shine that sweeps across it.
  final sweep = k.loop(1, .15) / .4;
  if (sweep < 1) {
    c.save();
    c.clipPath(Path()
      ..addPath(star, Offset.zero)
      ..addOval(Rect.fromCircle(center: at, radius: 8.5 * u)));
    final x = -16 + 32 * _c1PlaySmooth(sweep);
    k.fill(Path()..addPolygon([at + Offset((x) * u, -12 * u), at + Offset((x + 2.6) * u, -12 * u), at + Offset((x - 3.4) * u, 12 * u), at + Offset((x - 6) * u, 12 * u)], true), const Color(0xB3FFFFFF));
    k.fill(Path()..addPolygon([at + Offset((x + 3.8) * u, -12 * u), at + Offset((x + 4.6) * u, -12 * u), at + Offset((x - 1.4) * u, 12 * u), at + Offset((x - 2.2) * u, 12 * u)], true), const Color(0x80FFFFFF));
    c.restore();
  }
  k.stroke(star, dark, .34 * u);
  k.disc(at, 4.4 * u, dark);
  k.disc(at, 4 * u, pale);
  final cuts = [Path(), Path(), Path()];
  for (var i = 0; i < 8; i++) {
    final a = i * pi / 4 + pi / 8;
    cuts[const [0, 1, 2, 2, 2, 1, 0, 0][i]].addPolygon([at, at + Offset.fromDirection(a, 3.4 * u), at + Offset.fromDirection(a + pi / 4, 3.4 * u)], true);
  }
  k.fill(cuts[0], const Color(0xFFFF6A80));
  k.fill(cuts[1], const Color(0xFFE0203C));
  k.fill(cuts[2], const Color(0xFFA00F2A));
  final table = Path();
  for (var i = 0; i < 8; i++) {
    final p = at + Offset.fromDirection(i * pi / 4 + pi / 8, 1.8 * u);
    i == 0 ? table.moveTo(p.dx, p.dy) : table.lineTo(p.dx, p.dy);
  }
  table.close();
  k.fill(table, const Color(0xFFF0405A));
  k.stroke(table, const Color(0x99FFC0CC), .2 * u);
  k.sparkle(at + Offset(-1 * u, -1.1 * u), 2.4 * u * (.3 + .7 * k.pulse(3, .2)), const Color(0xFFFFFFFF), turn: pi / 4, halo: const Color(0xFFFF8094));
  k.sparkle(at + Offset(-6.4 * u, -8.8 * u), 2.8 * u * (.35 + .65 * k.pulse(2)), const Color(0xFFFFFFFF), turn: pi / 4, halo: gold);
  k.sparkle(at + Offset(9.6 * u, 3 * u), 1.8 * u * k.pulse(2, .5), const Color(0xFFFFFFFF), halo: gold);
  c.restore();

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
    // One in four comes down the left, and only below the picture and the name; the rest keep to the right.
    final left = i % 4 == 0;
    final inset = (left ? 5 : 32) * u * dice.nextDouble() * dice.nextDouble();
    final x = (left ? inset : k.w - inset) + (left ? 2 : 5) * u * sin(2 * pi * (life * 2 + dice.nextDouble()));
    final at = Offset(x, left ? 62 * u + (k.h * 1.06 - 62 * u) * life : k.h * (life * 1.12 - .06));
    final flip = cos(2 * pi * (life * (3 + i % 3) + dice.nextDouble()));
    final wide = (1.8 + 1.6 * dice.nextDouble()) * u, tall = wide * (.5 + .3 * dice.nextDouble());
    final ink = inks[i % inks.length];
    c.save();
    c.translate(at.dx, at.dy);
    c.rotate(dice.nextDouble() * pi + 2 * pi * life * (i.isEven ? 1 : -1));
    if (left) c.scale(min(life * 12, 1.0));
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
  for (final (x0, phase, ink, sway) in const [(1.0, .0, 2, .2), (95.0, .35, 0, -1.0), (88.0, .7, 1, 1.0)]) {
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
// Looking down at the map: far below, an island in the sea under a faint grid, with the storm's wall closing in on
// it in electric violet; a dotted flight path crosses the island and a small plane follows it once a loop, squad
// markers dropping off it and gliding down to pulsing landing rings; thin pillars of light mark the loot; clouds
// drift between and a bank of cloud lies along the bottom. In front: wisps of cloud going by and wind streaks.

void _c1PlayDropzone(_C1 k) {
  final u = k.u;
  final c = k.canvas;
  // The sea, far below.
  _c1PlayWash(k, const Color(0xF50F3E60), to: 70);
  // The island: shallows, a beach, grass, woods, a lake, a hill, roads between its few buildings.
  // It lies low on the right, so that most of the person's banner stays free.
  final isle = Offset(63 * u, 36 * u);
  final turn = -.12 + .025 * k.wave(1), grow = .72 * (1 + .015 * k.wave(1, .25));
  c.save();
  c.translate(isle.dx, isle.dy);
  c.rotate(turn);
  c.scale(grow);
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

  final shore = blob(33 * u, 4);
  k.fill(shore, const Color(0x8C1F6E8E));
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
  // The island's outline on the card. What lies over the whole map (the blue of the air, the grid, the storm's
  // violet) is backdrop and stays out of the person's banner, except on the island itself, which would otherwise
  // change colour where the banner ends.
  final land = shore.transform(Matrix4(grow * cos(turn), grow * sin(turn), 0, 0, -grow * sin(turn), grow * cos(turn), 0, 0, 0, 0, 1, 0, isle.dx, isle.dy, 0, 1).storage);
  void over(void Function() draw) {
    k.backdrop(draw);
    final banner = k.banner;
    if (banner == null) return;
    c.save();
    c.clipRect(banner);
    c.clipPath(land);
    draw();
    c.restore();
  }

  // The air between: the map goes blue with distance, and darker down the card, under the words. And the map's
  // grid.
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
  over(() {
    c.drawRect(Rect.fromLTRB(0, 0, k.w, 72 * u), k._fill..color = const Color(0x4D1A5A86));
    k.stroke(grid, const Color(0x1FFFFFFF), .22 * u);
  });

  // The storm: everything outside its wall goes violet, and the wall closes on the ring it is heading for. As one
  // wall gets there the next one comes up out at the edge.
  final eye = Offset(66.5 * u, 34.5 * u);
  final life = k.loop(1);
  final crackle = Random((k.t * 30).floor());
  final next = ((life - .86) / .14).clamp(0.0, 1.0);
  for (final (reach, shown) in [((24.5 - 11 * _c1PlaySmooth(life / .8)) * u, 1 - next), (24.5 * u, next)]) {
    if (shown <= 0) continue;
    final wall = Path();
    for (var i = 0; i < 56; i++) {
      final a = i * 2 * pi / 56;
      final p = eye + Offset.fromDirection(a, reach + (crackle.nextDouble() - .5) * 1.5 * u);
      i == 0 ? wall.moveTo(p.dx, p.dy) : wall.lineTo(p.dx, p.dy);
    }
    wall.close();
    final outside = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(Rect.fromLTRB(0, 0, k.w, 78 * u))
      ..addPath(wall, Offset.zero);
    over(() => k.fill(outside, Color.fromRGBO(98, 50, 230, .36 * shown)));
    k.stroke(wall, Color.fromRGBO(122, 92, 255, .3 * shown), 2.4 * u);
    k.stroke(wall, Color.fromRGBO(150, 120, 255, .9 * shown), 1 * u);
    k.stroke(wall, Color.fromRGBO(232, 224, 255, shown), .35 * u);
    // Sparks jumping off the wall.
    for (var i = 0; i < 3; i++) {
      final a = crackle.nextDouble() * 2 * pi;
      final from = eye + Offset.fromDirection(a, reach), to = eye + Offset.fromDirection(a + .25, reach + (2 + 5 * crackle.nextDouble()) * u);
      k.fill(_C1.boltPath(from, to, crackle.nextInt(999), width: 1.1 * u, forks: 1, joints: 4), Color.fromRGBO(188, 166, 255, .9 * shown));
    }
  }
  // Where it will stop: a thin white ring.
  final ring = Path();
  for (var i = 0; i < 28; i++) {
    ring.addArc(Rect.fromCircle(center: eye, radius: 13.5 * u), i * 2 * pi / 28 + 2 * pi * k.loop(1) / 28, pi / 28);
  }
  k.stroke(ring, const Color(0xB3FFFFFF), .3 * u);
  // The flight path: a dotted line across the island. The plane is [along] it (it comes from off the card and
  // leaves it again); a squad leaves the plane at each of [leaves], bound for a ring at [lands].
  final t = k.t;
  final from = Offset(24 * u, 2 * u), to = Offset(104 * u, 46 * u);
  final along = -.25 + 1.5 * t;
  const leaves = [.3, .4, .5, .6];
  const squad = [Color(0xFF4FE3FF), Color(0xFFFFD84A), Color(0xFFFF7AC8), Color(0xFF8CFF6A)];
  final lands = [Offset(54 * u, 33 * u), Offset(63 * u, 40 * u), Offset(67.5 * u, 28.5 * u), Offset(75 * u, 38 * u)];
  final drops = [for (final s in leaves) (s + .25) / 1.5];
  // (Each dot has a dark rim: the line crosses the banner, which may be light.)
  final ahead = Path(), behind = Path(), rims = Path();
  for (var i = 0; i <= 30; i++) {
    final dot = from + (to - from) * (i / 30);
    (i / 30 > along ? ahead : behind).addOval(Rect.fromCircle(center: dot, radius: .42 * u));
    rims.addOval(Rect.fromCircle(center: dot, radius: .78 * u));
  }
  k.fill(rims, const Color(0x800C2238));
  k.fill(ahead, const Color(0xE6FFFFFF));
  k.fill(behind, const Color(0x66FFFFFF));
  // The landing rings: each shows once its squad has left the plane, and pulses.
  for (var i = 0; i < 4; i++) {
    final shown = _c1PlaySmooth((t - drops[i]) / .03) * (1 - _c1PlaySmooth((t - .9) / .06));
    if (shown <= 0) continue;
    final ping = k.loop(4, i * .25);
    k.ring(lands[i], (2.6 + .5 * k.wave(4, i * .25)) * u, squad[i].withValues(alpha: .9 * shown), .4 * u);
    k.ring(lands[i], (2.6 + 4.4 * ping) * u, squad[i].withValues(alpha: .6 * (1 - ping) * shown), .3 * u);
  }
  // Loot: thin pillars of light standing on the map.
  for (final (x, y, tall, ink, phase) in const [(58.0, 29.5, 6.0, Color(0xFFFFD84A), .0), (71.5, 33.5, 7.0, Color(0xFF7AF0FF), .3), (60.5, 42.0, 5.5, Color(0xFFC79CFF), .6), (77.0, 30.0, 5.5, Color(0xFFFFD84A), .8)]) {
    final at = Offset(x * u, y * u), high = tall * (.82 + .18 * k.pulse(2, phase)) * u;
    k.fill(Path()..addPolygon([at + Offset(-.7 * u, 0), at + Offset(.7 * u, 0), at + Offset(.15 * u, -high), at + Offset(-.15 * u, -high)], true), ink.withValues(alpha: .38));
    k.line(at, at + Offset(0, -high * .72), const Color(0xCCFFFFFF), .22 * u);
    k.disc(at, 1.5 * u, ink.withValues(alpha: .35));
    k.disc(at, .6 * u, const Color(0xFFFFFFFF));
  }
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
    // A grey-blue underside, so that the cloud is there on a light banner too.
    c.save();
    c.translate(0, .9 * u);
    k.fill(cloud, const Color(0x475A7C9C));
    c.restore();
    k.fill(cloud, const Color(0x70E6F2FF));
  }

  // The plane, high over the clouds, with its shadow on them and a thin trail behind; squad markers leave it one
  // by one and glide down to their rings.
  for (var i = 0; i < 4; i++) {
    final glide = (t - drops[i]) / .2;
    if (glide <= 0 || t > .97) continue;
    final ink = squad[i], gone = 1 - _c1PlaySmooth((t - .9) / .06);
    final left = from + (to - from) * leaves[i];
    // A curve down to the ring.
    Offset where(double g) => Offset.lerp(left, lands[i], _c1PlaySmooth(g))! + Offset(0, -5 * u * sin(pi * _c1PlaySmooth(g)));
    final at = where(glide);
    if (glide < 1) k.line(where(glide - .14), at, ink.withValues(alpha: .5), .35 * u);
    final size = (2.1 - .9 * _c1PlaySmooth(glide)) * u;
    final mark = Path()..addPolygon([at + Offset(0, -size), at + Offset(size * .8, 0), at + Offset(0, size), at + Offset(-size * .8, 0)], true);
    k.stroke(mark, const Color(0xFF0C2238).withValues(alpha: .7 * gone), .9 * u);
    k.fill(mark, ink.withValues(alpha: gone));
    k.stroke(mark, const Color(0xFFFFFFFF).withValues(alpha: .9 * gone), .25 * u);
  }
  final plane = from + (to - from) * along;
  for (final shadow in const [true, false]) {
    c.save();
    c.translate(plane.dx + (shadow ? 3.2 * u : 0), plane.dy + (shadow ? 4.6 * u : 0));
    c.rotate((to - from).direction);
    final body = Path()
      ..addPolygon([Offset(1.4 * u, 0), Offset(-.9 * u, -5.4 * u), Offset(-2.3 * u, -5.4 * u), Offset(-1 * u, 0), Offset(-2.3 * u, 5.4 * u), Offset(-.9 * u, 5.4 * u)], true)
      ..addPolygon([Offset(-3.3 * u, 0), Offset(-4.5 * u, -2.1 * u), Offset(-5.3 * u, -2.1 * u), Offset(-4.6 * u, 0), Offset(-5.3 * u, 2.1 * u), Offset(-4.5 * u, 2.1 * u)], true)
      ..addRRect(RRect.fromRectAndRadius(Rect.fromLTRB(-5 * u, -.8 * u, 4.6 * u, .8 * u), Radius.circular(.8 * u)));
    if (shadow) {
      k.fill(body, const Color(0x3804121E));
    } else {
      k.line(Offset(-5 * u, 0), Offset(-19 * u, 0), const Color(0x40FFFFFF), .5 * u);
      k.fill(body, const Color(0xFFF2F6FA));
      k.stroke(body, const Color(0xFF3E5670), .3 * u);
      k.disc(Offset(3.2 * u, 0), .45 * u, const Color(0xFF2A4A6A));
      k.disc(Offset(-1.6 * u, -5.4 * u), .5 * u * k.pulse(6), const Color(0xFFFF5A5A));
      k.disc(Offset(-1.6 * u, 5.4 * u), .5 * u * k.pulse(6, .5), const Color(0xFF6AFF9A));
    }
    c.restore();
  }

  // The air rushing up past us.
  k.each(10, 23, (i, dice, life) {
    final x = k.w * dice.nextDouble(), y = k.h * (1.1 - 1.3 * life);
    k.line(Offset(x, y), Offset(x, y + (4 + 7 * dice.nextDouble()) * u), Color.fromRGBO(220, 238, 255, .16 * sin(pi * life)), .28 * u);
  }, speed: 2);

  // A bank of cloud under us, along the bottom: two rows sliding against each other.
  final ground = k.h;
  for (final (lift, wide, speed, body, rim, seed) in const [
    (4.0, 44.0, 1, Color(0xFF2C5F8C), Color(0xFF4F88B6), 2),
    (-3.0, 54.0, -1, Color(0xFF3E78A6), Color(0xFF9CCBEC), 6),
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
  // Wisps of cloud blown past: one across the bottom of the card, a thinner one higher up.
  final x = -50 * u + 200 * u * k.loop(1, .3);
  k.fill(_C1.cloudPath(Offset(x, k.h - 3 * u + 2 * u * k.wave(1)), 46 * u, 17, lumps: 7, puff: .8), const Color(0x33EAF4FF));
  final x2 = 150 * u - 190 * u * k.loop(1, .75);
  k.fill(_C1.cloudPath(Offset(x2, k.h * .62 + 2 * u * k.wave(1, .4)), 34 * u, 29, lumps: 6, puff: .7), const Color(0x1FEAF4FF));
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
    final quiet = k.h > 100 * u;
    for (var wy = top + 1.6 * u; wy < k.h - 2 * u; wy += cell) {
      // Whole floors in the dark, the rest lit here and there.
      if (dice.nextDouble() < .35) continue;
      for (var wx = x + 1.2 * u * pane; wx < x + wide - 1.6 * u * pane; wx += cell) {
        final lit = dice.nextDouble();
        // Fewer behind the name and the words under it.
        if (lit < (quiet && wy > 42 * u && wy < 80 * u ? .87 : .68)) continue;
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
  // The far towers, hazy, their windows faint. (The skyline stays out of the person's banner: over it are only
  // the hologram, the hanging sign and what flies.)
  k.backdrop(
    () => k.still(0, k.rect, (k) {
      final body = Path(), cool = Path(), warm = Path();
      _c1PlayTowers(k, 5, 11, 54 * u, 6 * u, body, cool, warm, pane: .8);
      k.glow(Offset(22 * u, ground - 30 * u), 60 * u, const Color(0x52FF2E9A));
      k.glow(Offset(84 * u, ground - 44 * u), 56 * u, const Color(0x473CE8FF));
      k.fill(body, const Color(0xFF2A1A5E));
      k.fill(cool, const Color(0x4078D8FF));
      k.fill(warm, const Color(0x59FF7AC8));
    }),
  );
  k.glow(Offset(75 * u, 16.5 * u), 30 * u, const Color(0x333CE8FF));
  k.shade(const [Color(0x00FF2E9A), Color(0x3DFF2E9A)], area: Rect.fromLTRB(0, ground - 60 * u, k.w, ground));

  // The hologram over the roofs: a pane of light thrown up from a mast, an eye that looks from side to side, a line
  // of signs under it. It stutters, and now and then a strip of it slips sideways.
  final holo = Rect.fromLTRB(57 * u, 5 * u, 93 * u, 28 * u);
  final power = _c1PlayFlicker(k) * (.82 + .18 * k.pulse(7));
  k.fill(Path()..addPolygon([Offset(75 * u, 40 * u), holo.bottomLeft + Offset(3 * u, 0), holo.bottomRight - Offset(3 * u, 0)], true), cyan.withValues(alpha: .1 * power));
  k.line(Offset(75 * u, 36 * u), Offset(75 * u, 44 * u), night, .8 * u);
  // Its pane is dark glass under the light, so that the picture reads on a light banner as well as on a dark one.
  c.drawRect(holo, k._fill..color = const Color(0xC707122E));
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
  final body = Path(), cool = Path(), warm = Path();
  _c1PlayTowers(k, 23, 7, ground - 26 * u, 38 * u, body, cool, warm);
  k.backdrop(() {
    k.fill(body, const Color(0xFF160C3A));
    k.fill(cool, const Color(0x8C6AE0FF));
    k.fill(warm, const Color(0xBFFFC27A));
  });
  // Signs: a tall board down the right and a long one over the roofs in the upper left, their strokes glowing.
  for (final (x, y, count, tall, ink, phase) in const [(88.0, 50.0, 5, true, pink, .0), (5.0, 4.5, 5, false, cyan, .5)]) {
    final board = RRect.fromRectAndRadius(
      tall ? Rect.fromLTWH((x - 3.2) * u, y * u, 6.4 * u, (count * 5 + 1.6) * u) : Rect.fromLTWH(x * u, y * u, (count * 5 + 1.6) * u, 6.4 * u),
      Radius.circular(1 * u),
    );
    // The long one hangs from the top on two wires.
    if (!tall) {
      for (final wire in const [4.0, 22.6]) {
        k.line(Offset((x + wire) * u, 0), Offset((x + wire) * u, y * u), const Color(0xFF5A548A), .4 * u);
      }
    }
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

  // The wet street: every sign and lamp above it drawn out downwards into long soft smears of its colour, swaying
  // a little, with a few thin dark ripples running across.
  c.drawRect(Rect.fromLTRB(0, street, k.w, ground), k._fill..color = const Color(0xFF0A0624));
  final deep = ground - street;
  final smears = {cyan: Path(), pink: Path(), amber: Path()};
  final wet = Random(77);
  for (final (x, wide, ink) in const [(7.0, 7.0, cyan), (24.0, 4.0, pink), (46.0, 18.0, amber), (70.0, 12.0, pink), (88.0, 7.0, pink), (96.5, 5.0, cyan)]) {
    final count = max(1, (wide / 3).round());
    for (var s = 0; s < count; s++) {
      final sx = (x + (s - (count - 1) / 2) * wide / count) * u, half = wide / count * (.3 + .1 * wet.nextDouble()) * u;
      final reach = deep * (.78 + .5 * wet.nextDouble()), phase = wet.nextDouble();
      // One smear: down its left side and back up its right, narrowing, the sway growing with the depth.
      double sway(double f) => .45 * u * f * sin(2 * pi * (k.loop(1) + phase + f * .6));
      final path = smears[ink]!..moveTo(sx - half, street);
      for (var j = 1; j <= 5; j++) {
        final f = j / 5;
        path.lineTo(sx - half * (1 - .75 * f) + sway(f), street + reach * f);
      }
      for (var j = 5; j >= 0; j--) {
        final f = j / 5;
        path.lineTo(sx + half * (1 - .75 * f) + sway(f), street + reach * f);
      }
      path.close();
    }
  }
  final below = Rect.fromLTRB(0, street, k.w, ground + deep * .3);
  for (final entry in smears.entries) {
    c.drawPath(entry.value, Paint()..shader = LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [entry.key.withValues(alpha: .62), entry.key.withValues(alpha: .2), entry.key.withValues(alpha: 0)], stops: const [0, .55, 1]).createShader(below));
  }
  final ripples = Path();
  for (final (f, phase) in const [(.3, .0), (.56, .37), (.8, .71)]) {
    final y = street + deep * f;
    ripples.moveTo(-2 * u, y);
    for (var x = 0.0; x <= 104; x += 4) {
      ripples.lineTo(x * u, y + .22 * u * sin(2 * pi * (x / 26 + phase + k.loop(1))));
    }
  }
  k.stroke(ripples, const Color(0x990A0624), .3 * u);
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
// A big mirror ball hanging in the upper right on its chain, its tilted rows of little mirrors catching the light
// one after another as it turns, and throwing beams and spots of light across the card; lasers fanning down from
// the ceiling through the haze; and in the bottom right corner a speaker whose cone kicks on every beat. In front:
// spots of light crossing and haze.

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
  // (The room's haze stays out of the person's banner.)
  k.backdrop(() {
    for (final (x, y, r, ink, phase) in const [(12.0, .3, 46.0, Color(0x40FF2E9A), .0), (92.0, .55, 50.0, Color(0x383C7CFF), .4), (40.0, .95, 54.0, Color(0x38B03CFF), .7)]) {
      k.glow(Offset(x * u + 6 * u * k.wave(1, phase), k.h * y), r * u, ink);
    }
  });

  // The lasers: a fan of thin beams from the ceiling, opening and closing as it swings.
  final rig = Offset(9 * u, -1.5 * u);
  final open = .42 + .2 * k.wave(1), swing = .14 * k.wave(1, .3);
  for (var i = 0; i < 5; i++) {
    final a = pi * .3 + swing + (i - 2) / 2 * open;
    final ink = const [lime, pink, cyan][i % 3];
    final end = rig + Offset.fromDirection(a, k.h * 1.5);
    k.fill(Path()..addPolygon([rig, rig + Offset.fromDirection(a - .012, k.h * 1.5), rig + Offset.fromDirection(a + .012, k.h * 1.5)], true), ink.withValues(alpha: .13));
    k.line(rig, end, ink.withValues(alpha: .42), .26 * u);
  }
  k.glow(rig, 7 * u, const Color(0x99FFFFFF));

  // Spots of light from the mirror ball, sliding round the room.
  final ball = Offset(75 * u, 19.6 * u), br = 13.8 * u;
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

  // The mirror ball on its chain. Faint beams turn with it; its rows of little mirrors lean a little, and each
  // mirror flashes as it comes round to face one of the lamps (white from the upper left, pink from below).
  final spin = k.loop(1);
  final beams = Path();
  for (var i = 0; i < 9; i++) {
    final a = (i + spin) * 2 * pi / 9;
    beams.addPolygon([ball, ball + Offset.fromDirection(a - .035, k.h), ball + Offset.fromDirection(a + .035, k.h)], true);
  }
  k.backdrop(() => k.fill(beams, const Color(0x0DE2D4FF)));
  final links = Path();
  for (var y = 0.0; y < ball.dy - br - .4 * u; y += 1.5 * u) {
    links.addOval(Rect.fromCenter(center: Offset(ball.dx, y + .7 * u), width: .9 * u, height: 1.7 * u));
  }
  k.stroke(links, const Color(0xFFA09CC0), .3 * u);
  k.glow(ball, br * 2, const Color(0x4DD8C8FF));
  k.disc(ball + Offset(0, -br), 1.3 * u, const Color(0xFF8C88A8));
  k.disc(ball, br, const Color(0xFF3E3A62));
  final dim = Path(), mid = Path(), bright = Path(), rosy = Path(), cool = Path();
  c.save();
  c.translate(ball.dx, ball.dy);
  c.rotate(-.24);
  for (var row = 0; row < 11; row++) {
    final lat0 = -pi / 2 + pi * (row + .07) / 11, lat1 = -pi / 2 + pi * (row + .93) / 11, lat = (lat0 + lat1) / 2;
    final count = max(5, (22 * cos(lat)).round());
    // Once round a loop.
    final shift = spin * count;
    for (var col = 0; col < count; col++) {
      final lon0 = ((col + shift) % count) / count * 2 * pi - pi, lon1 = lon0 + 2 * pi / count * .88, lon = (lon0 + lon1) / 2;
      if (lon0 < -pi / 2 || lon1 > pi / 2) continue;
      Offset on(double lat, double lon) => Offset(br * cos(lat) * sin(lon), br * sin(lat));
      final tone = (row * 7 + col * 13) % 9;
      final lamp = (lon + .7).abs() < .2 && (lat + .45).abs() < .55, glow = (lon - .55).abs() < .17 && (lat - .5).abs() < .45;
      (lamp ? bright : (glow ? rosy : (tone < 1 ? bright : (tone == 4 ? cool : (tone < 6 ? mid : dim))))).addPolygon([on(lat0, lon0), on(lat0, lon1), on(lat1, lon1), on(lat1, lon0)], true);
    }
  }
  k.fill(dim, const Color(0xFF6A6498));
  k.fill(mid, const Color(0xFFA29CD0));
  k.fill(cool, const Color(0xFF8CDCF0));
  k.fill(rosy, const Color(0xFFFF8AC8));
  k.fill(bright, const Color(0xFFF7F4FF));
  c.restore();
  // Its dark side, and the lamps' light standing on it.
  c.drawArc(Rect.fromCircle(center: ball, radius: br * .93), -pi * .12, pi * .62, false, k._pen..color = const Color(0x731A1430)..strokeWidth = br * .14);
  k.ring(ball, br, const Color(0xFF1A1430), .35 * u);
  k.sparkle(ball + Offset(-br * .5, -br * .5), 4.2 * u * (.4 + .6 * k.pulse(4)), const Color(0xFFFFFFFF), turn: pi / 4, halo: violet);
  k.sparkle(ball + Offset(br * .42, br * .5), 3 * u * k.pulse(4, .5), const Color(0xFFFFFFFF), halo: pink);
  k.sparkle(ball + Offset(-br * .05, -br * .82), 2.2 * u * k.pulse(3, .3), const Color(0xFFFFFFFF), halo: cyan);
  k.sparkle(ball + Offset(br * .78, -br * .2), 2 * u * k.pulse(5, .7), const Color(0xFFFFFFFF), turn: pi / 4, halo: cyan);

  // The speaker in the bottom right corner. Its cone jumps on the beat and pushes rings of air out.
  final box = RRect.fromRectAndRadius(Rect.fromLTRB(80 * u, ground - 30 * u, 104 * u, ground + 3 * u), Radius.circular(2.4 * u));
  c.drawRRect(box, k._fill..color = const Color(0xFF0C0816));
  c.drawRRect(box.deflate(.6 * u), k._pen..color = const Color(0xFF34284E)..strokeWidth = .35 * u);
  final cone = Offset(91.5 * u, ground - 11 * u), cr = 8.6 * u;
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
  final tweeter = Offset(91.5 * u, ground - 24.6 * u);
  k.disc(tweeter, 3.2 * u, const Color(0xFF05040A));
  k.ring(tweeter, 3 * u, const Color(0xFF4A3E6E), .4 * u);
  k.disc(tweeter, 1.5 * u * (1 + .1 * kick), const Color(0xFF6A5CA0));
  final screws = Path();
  for (final (dx, dy) in const [(-1.0, -1.0), (1.0, -1.0), (-1.0, 1.0), (1.0, 1.0)]) {
    screws.addOval(Rect.fromCircle(center: cone + Offset(dx, dy) * (cr * .86), radius: .5 * u));
  }
  k.fill(screws, const Color(0xFF6A5CA0));
  // The floor's glow along the bottom.
  k.shade([const Color(0x00FF2E9A), pink.withValues(alpha: .16 + .12 * kick)], area: Rect.fromLTRB(0, ground - 16 * u, 80 * u, ground));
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
