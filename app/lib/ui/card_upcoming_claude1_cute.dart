part of 'card_styles.dart';

// Batch claude-1 (private, see card_upcoming_claude1.dart): girly, cozy and calm.

const _c1CuteStyles = <CardStyle>[
  CardStyle('claude1-magical-girl', 'Magical girl', colors: [Color(0xFF6A2C72), Color(0xFF3A1C58), Color(0xFF1A0E30)], decor: CardDecor.magicalgirl),
  CardStyle('claude1-sakura-breeze', 'Sakura breeze', colors: [Color(0xFF5C2A48), Color(0xFF341A36), Color(0xFF160C1C)], decor: CardDecor.sakurabreeze),
  CardStyle('claude1-cotton-sky', 'Cotton candy sky', colors: [Color(0xFF4E3A7A), Color(0xFF5A3468), Color(0xFF2A1A40)], decor: CardDecor.cottonsky),
  CardStyle('claude1-crystal-wings', 'Crystal butterflies', colors: [Color(0xFF2A2A66), Color(0xFF1E1A48), Color(0xFF0C0A22)], decor: CardDecor.crystalwings),
  CardStyle('claude1-sweetheart', 'Sweetheart', colors: [Color(0xFF6E2444), Color(0xFF421632), Color(0xFF1C0A1A)], decor: CardDecor.sweetheart),
  CardStyle('claude1-moon-bunny', 'Moon bunny', colors: [Color(0xFF34306E), Color(0xFF201E4C), Color(0xFF0E0C26)], decor: CardDecor.moonbunny),
  CardStyle('claude1-kitty', 'Kitty', colors: [Color(0xFF6A3A4A), Color(0xFF3E2236), Color(0xFF1A0E1C)], decor: CardDecor.kitty),
  CardStyle('claude1-lofi', 'Lo-fi night', colors: [Color(0xFF2E2A52), Color(0xFF1C1A38), Color(0xFF0C0A1C)], decor: CardDecor.lofi),
  CardStyle('claude1-deep-ocean', 'Deep ocean', colors: [Color(0xFF0E3E5C), Color(0xFF07243E), Color(0xFF020C1A)], decor: CardDecor.deepocean),
  CardStyle('claude1-mist-forest', 'Misty forest', colors: [Color(0xFF1E3A34), Color(0xFF10231F), Color(0xFF060E0D)], decor: CardDecor.mistforest),
];

const _c1CuteEffects = <CardDecor, _C1Effect>{
  CardDecor.magicalgirl: _C1Effect(_c1CuteMagicalgirl, _c1CuteMagicalgirlFront),
  CardDecor.sakurabreeze: _C1Effect(_c1CuteSakurabreeze, _c1CuteSakurabreezeFront),
  CardDecor.cottonsky: _C1Effect(_c1CuteCottonsky, _c1CuteCottonskyFront),
  CardDecor.crystalwings: _C1Effect(_c1CuteCrystalwings, _c1CuteCrystalwingsFront),
  CardDecor.sweetheart: _C1Effect(_c1CuteSweetheart, _c1CuteSweetheartFront),
  CardDecor.moonbunny: _C1Effect(_c1CuteMoonbunny, _c1CuteMoonbunnyFront),
  CardDecor.kitty: _C1Effect(_c1CuteKitty, _c1CuteKittyFront),
  CardDecor.lofi: _C1Effect(_c1CuteLofi, _c1CuteLofiFront),
  CardDecor.deepocean: _C1Effect(_c1CuteDeepocean, _c1CuteDeepoceanFront),
  CardDecor.mistforest: _C1Effect(_c1CuteMistforest, _c1CuteMistforestFront),
};

// ---- Shared by the scenes of this group ----

/// A band round the line through [points], as wide as [width] says for how far along it is (0 to 1).
Path _c1CuteStrip(List<Offset> points, double Function(double f) width) {
  final left = <Offset>[], right = <Offset>[];
  final last = points.length - 1;
  for (var i = 0; i <= last; i++) {
    final d = points[min(i + 1, last)] - points[max(i - 1, 0)];
    final n = Offset(-d.dy, d.dx) / max(d.distance, 1e-6);
    final half = width(i / last) / 2;
    left.add(points[i] + n * half);
    right.add(points[i] - n * half);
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

/// The point [f] along the curve from [a] to [d] drawn towards [b] and [c].
Offset _c1CuteCurve(Offset a, Offset b, Offset c, Offset d, double f) {
  final g = 1 - f;
  return a * (g * g * g) + b * (3 * g * g * f) + c * (3 * g * f * f) + d * (f * f * f);
}

/// A ribbon along the curve from [a] to [d] (towards [b] and [c]) that ripples and twists as the loop goes, [wide]
/// at its widest. Only the part from [from] to [to] is drawn.
Path _c1CuteRibbon(_C1 k, Offset a, Offset b, Offset c, Offset d, double wide, {double waves = 3, double amp = 2, double phase = 0, double twists = 2, double from = 0, double to = 1, int steps = 40}) {
  final points = <Offset>[];
  for (var i = 0; i <= steps; i++) {
    final f = from + (to - from) * i / steps;
    final p = _c1CuteCurve(a, b, c, d, f), q = _c1CuteCurve(a, b, c, d, f + .01);
    final along = q - p, n = Offset(-along.dy, along.dx) / max(along.distance, 1e-6);
    points.add(p + n * (amp * k.u * sin(2 * pi * (f * waves - k.t + phase)) * min(1, f * 4)));
  }
  return _c1CuteStrip(points, (g) {
    final f = from + (to - from) * g;
    return wide * (.22 + .78 * cos(pi * (f * twists - k.t + phase)).abs()) * sin(pi * g.clamp(.02, .98));
  });
}

/// Paint in [color] that is full at the top of the card (the banner), [mid] of it behind the words and [low] of it
/// along the bottom edge: for things that cross the whole card and mustn't fight the words.
Paint _c1CuteCalm(_C1 k, Color color, {double mid = .3, double low = .8}) {
  final a = (36 * k.u / k.h).clamp(.05, .5), b = (54 * k.u / k.h).clamp(a + .02, .7), c = (1 - 16 * k.u / k.h).clamp(b + .02, .98);
  return Paint()
    ..shader = LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [color, color, color.withValues(alpha: color.a * mid), color.withValues(alpha: color.a * mid), color.withValues(alpha: color.a * low)],
      stops: [0, a, b, c, 1],
    ).createShader(k.rect);
}

/// Little four-pointed stars that twinkle where they are, all in one path: [count] of them over [area]. With a
/// [rim] they show on a light banner too.
void _c1CuteTwinkles(_C1 k, int count, int seed, Color color, {double size = 1, Rect? area, int speed = 2, Color? rim}) {
  final random = Random(seed);
  final r = area ?? k.rect;
  final path = Path();
  for (var i = 0; i < count; i++) {
    final at = Offset(r.left + r.width * random.nextDouble(), r.top + r.height * random.nextDouble());
    final big = (.5 + random.nextDouble()) * size * k.u;
    final s = big * pow(k.pulse(speed + i % 2, random.nextDouble()), 3);
    if (s > .12 * k.u) path.addPath(_C1.sparklePath(at, s), Offset.zero);
  }
  if (rim != null) k.stroke(path, rim, k.u * .55);
  k.fill(path, color);
}

/// A soft band of light or mist: a glow [rx] wide and [ry] high.
void _c1CuteHaze(_C1 k, Offset c, double rx, double ry, Color color, {bool add = false}) {
  k.canvas.save();
  k.canvas.translate(c.dx, c.dy);
  k.canvas.scale(1, ry / rx);
  k.glow(Offset.zero, rx, color, add: add);
  k.canvas.restore();
}

/// Tints the banner (the top of the card) with [colors], top to bottom, fading out under it: whatever colour the
/// person's banner is, the scene then sits in a sky of its own.
void _c1CuteSky(_C1 k, List<Color> colors, {double reach = 46}) {
  final last = colors.last;
  k.shade([...colors, last.withValues(alpha: 0)], area: Rect.fromLTRB(0, 0, k.w, reach * k.u), stops: [for (var i = 0; i < colors.length; i++) i / colors.length * .9, 1]);
}

// ---- Magical girl ----
// A star-and-crescent wand held at a slant over the banner: a jewelled star cradled in a gold crescent on a striped
// rod, a bow at its neck with two long ribbons spiralling down the card, a ring of little stars turning round the
// head, and a burst of sparkles from it once a loop. In front: ribbon ends and glitter drifting past the right edge.

void _c1CuteMagicalgirl(_C1 k) {
  final u = k.u, h = k.h;
  const pink = Color(0xFFFF6FB5), lilac = Color(0xFFC79BFF), gold = Color(0xFFFFD877), deep = Color(0xFFB8782C), white = Color(0xFFFFF2FA), plum = Color(0xFF8A1458);
  // The middle of the wand's crescent, and how the wand is turned: its rod points down and to the right.
  final c = Offset(60.5 * u, (14.5 + .7 * k.wave(1)) * u), turn = -.68 + .035 * k.wave(1, .3);
  // A point on the wand, [along] its rod from there.
  Offset on(double along) => c + Offset(-sin(turn), cos(turn)) * (along * u);
  final star = on(-5.4);
  _c1CuteSky(k, const [Color(0xB05A2A8C), Color(0x90A03C96)]);
  k.glow(star, 38 * u, const Color(0x70FF5FB0));
  k.glow(star, 19 * u, const Color(0x70FFC8E8));

  // The two ribbons from the bow, spiralling down the card: satin over the banner and along the bottom, faint
  // behind the words.
  final bow = on(14.2);
  for (final (b, cc, d, wide, color, phase) in [
    (Offset(26 * u, 30 * u), Offset(-14 * u, h * .6), Offset(34 * u, h + 6 * u), 7.0, pink, .0),
    (Offset(112 * u, 50 * u), Offset(74 * u, h * .72), Offset(106 * u, h - 2 * u), 6.0, lilac, .4),
  ]) {
    k.canvas.drawPath(_c1CuteRibbon(k, bow, b, cc, d, wide * u, phase: phase, amp: 2.4, twists: 3), _c1CuteCalm(k, Color.lerp(color, plum, .25)!.withValues(alpha: .95), mid: .2, low: .8));
    k.canvas.drawPath(_c1CuteRibbon(k, bow, b, cc, d, wide * u * .5, phase: phase, amp: 2.4, twists: 3), _c1CuteCalm(k, Color.lerp(color, white, .45)!.withValues(alpha: .95), mid: .24, low: .9));
  }
  _c1CuteHaze(k, Offset(k.w / 2, h + 4 * u), 70 * u, 20 * u, const Color(0x66FF5FB0));

  // The wand, drawn standing with its head at the top.
  k.canvas.save();
  k.canvas.translate(c.dx, c.dy);
  k.canvas.rotate(turn);
  final head = Offset(0, -5.4 * u);
  // The ring of little stars round its head: the far half first.
  const rx = 15, ry = 4.4, tilt = .42;
  void orbit(bool front) {
    k.canvas.save();
    k.canvas.translate(head.dx, head.dy + 1.5 * u);
    k.canvas.rotate(tilt);
    final box = Rect.fromCenter(center: Offset.zero, width: rx * 2 * u, height: ry * 2 * u);
    k.canvas.drawArc(box, front ? 0 : pi, pi, false, k._pen..color = gold.withValues(alpha: front ? .85 : .45)..strokeWidth = u * (front ? .4 : .28));
    final stars = Path();
    for (var i = 0; i < 9; i++) {
      final a = 2 * pi * (i + k.loop(1)) / 9;
      if ((sin(a) > 0) != front) continue;
      final near = .5 + .5 * sin(a);
      stars.addPath(_C1.starPath(Offset(rx * u * cos(a), ry * u * sin(a)), (1.3 + 1.1 * near) * u, inner: .5, turn: -pi / 2 - tilt - turn), Offset.zero);
    }
    k.stroke(stars, deep, u * .5);
    k.fill(stars, front ? gold : const Color(0xFFE9BC6C));
    k.canvas.restore();
  }

  orbit(false);

  // The rod: candy stripes climbing it, a gold ball on its end.
  final rod = RRect.fromLTRBR(-1.15 * u, 9 * u, 1.15 * u, 31.5 * u, Radius.circular(1.15 * u));
  k.canvas.drawRRect(rod.inflate(.45 * u), k._fill..color = plum);
  k.canvas.drawRRect(rod, k._fill..color = white);
  k.canvas.save();
  k.canvas.clipRRect(rod);
  final stripes = Path();
  for (var y = 6 * u + 3.4 * u * k.loop(1); y < 35 * u; y += 3.4 * u) {
    stripes.addPolygon([Offset(-1.3 * u, y), Offset(1.3 * u, y - 1.7 * u), Offset(1.3 * u, y - .1 * u), Offset(-1.3 * u, y + 1.6 * u)], true);
  }
  k.fill(stripes, pink);
  k.canvas.drawRect(Rect.fromLTRB(.4 * u, 9 * u, 1.2 * u, 32 * u), k._fill..color = const Color(0x40A02878));
  k.canvas.restore();
  k.disc(Offset(0, 32.2 * u), 2.5 * u, deep);
  k.disc(Offset(0, 32 * u), 2.05 * u, gold);
  k.disc(Offset(-.65 * u, 31.4 * u), .6 * u, white);
  // The crescent that cradles the star, its horns up, set with three small stones.
  final crescent = _C1.crescentPath(Offset.zero, 10.4 * u, -pi / 2, bite: .77, shift: .5);
  k.stroke(crescent, deep, u * 1.1);
  k.fill(crescent, gold);
  k.canvas.drawArc(Rect.fromCircle(center: Offset.zero, radius: 9.2 * u), pi * .56, pi * .4, false, k._pen..color = const Color(0xFFFFF4C8)..strokeWidth = u * .8);
  for (final (a, color) in const [(pi / 2 - .7, Color(0xFF8CE8FF)), (pi / 2, Color(0xFFFF6FB5)), (pi / 2 + .7, Color(0xFFC79BFF))]) {
    final at = Offset.fromDirection(a, 6.9 * u);
    k.disc(at, 1.3 * u, deep);
    k.disc(at, .98 * u, color);
    k.disc(at + Offset(-.3 * u, -.3 * u), .3 * u, white);
  }
  // Its collar, and the bow tied under it.
  k.canvas.drawRRect(RRect.fromLTRBR(-2.2 * u, 9.9 * u, 2.2 * u, 12.4 * u, Radius.circular(.8 * u)), k._fill..color = deep);
  k.canvas.drawRRect(RRect.fromLTRBR(-1.8 * u, 10.2 * u, 1.8 * u, 11.9 * u, Radius.circular(.6 * u)), k._fill..color = gold);
  final knot = Offset(0, 14.2 * u), flap = .1 * k.wave(2, .2);
  final loops = Path(), folds = Path();
  for (final side in const [-1.0, 1.0]) {
    final a = side > 0 ? -.2 + flap : pi + .2 - flap;
    loops.addPath(_C1.petalPath(knot, a, 6.4 * u, 5.2 * u), Offset.zero);
    folds.addPath(_C1.petalPath(knot + Offset.fromDirection(a, 1.2 * u), a, 3.8 * u, 2.4 * u), Offset.zero);
  }
  k.stroke(loops, plum, u * .9);
  k.fill(loops, pink);
  k.fill(folds, const Color(0xFFD63C8E));
  k.disc(knot, 1.75 * u, plum);
  k.disc(knot, 1.35 * u, const Color(0xFFFFA4D0));

  // The star: a pink stone cut in facets, in a gold setting.
  final setting = _C1.starPath(head, 7.4 * u, inner: .52);
  k.stroke(setting, deep, u * 2.4);
  k.stroke(setting, gold, u * 1.4);
  k.fill(setting, gold);
  final stone = _C1.starPath(head, 6 * u, inner: .52);
  k.stroke(stone, plum, u * .8);
  k.fill(stone, const Color(0xFFF2408F));
  final light = Path(), dark = Path();
  for (var i = 0; i < 5; i++) {
    final a = -pi / 2 + i * 2 * pi / 5;
    final tip = head + Offset.fromDirection(a, 6 * u);
    light.addPolygon([head, tip, head + Offset.fromDirection(a - pi / 5, 3.12 * u)], true);
    dark.addPolygon([head, tip, head + Offset.fromDirection(a + pi / 5, 3.12 * u)], true);
  }
  k.fill(light, const Color(0xFFFF8CC4));
  k.fill(dark, const Color(0xFFC21E78));
  k.fill(_C1.starPath(head, 2.7 * u, inner: .52), const Color(0xFFFFC6E2));
  // A gleam sliding across it.
  k.canvas.save();
  k.canvas.clipPath(stone);
  final gleam = head.dx - 13 * u + 26 * u * k.loop(1);
  k.fill(
    Path()
      ..moveTo(gleam, head.dy - 8 * u)
      ..lineTo(gleam + 2.4 * u, head.dy - 8 * u)
      ..lineTo(gleam - 2.4 * u, head.dy + 8 * u)
      ..lineTo(gleam - 4.8 * u, head.dy + 8 * u)
      ..close(),
    const Color(0x70FFFFFF),
  );
  k.canvas.restore();
  k.sparkle(head + Offset(-1.6 * u, -2.4 * u), (1.5 + .9 * k.pulse(3)) * u, Colors.white, halo: pink);
  orbit(true);
  k.canvas.restore();

  // Once a loop the star bursts: a ring of light and sparkles flying out of it.
  final life = k.loop(1, .12);
  if (life < .55) {
    final f = life / .55, out = 1 - pow(1 - f, 3).toDouble(), size = sin(pi * f);
    k.ring(star, (7 + 17 * out) * u, Color.fromRGBO(255, 216, 119, .85 * (1 - f) * min(1, f * 8)), u * 1.1 * (1 - f));
    final sparks = [Path(), Path(), Path()];
    for (var i = 0; i < 14; i++) {
      final at = star + Offset.fromDirection(i * 2 * pi / 14 + .2, (7 + (12 + 5 * (i % 3)) * out) * u);
      sparks[i % 3].addPath(_C1.sparklePath(at, (1.5 + .9 * (i % 2)) * u * size, f * 1.5), Offset.zero);
    }
    k.fill(sparks[0], gold);
    k.fill(sparks[1], pink);
    k.fill(sparks[2], white);
  }

  // Sparkles opening here and there down the card's sides, each with four specks flying off it.
  k.each(6, 17, (i, dice, life) {
    final at = Offset((i.isEven ? 4 + 14 * dice.nextDouble() : 82 + 14 * dice.nextDouble()) * u, h * (.34 + .64 * dice.nextDouble()));
    final grow = sin(pi * life);
    final color = const [pink, gold, lilac][i % 3];
    k.sparkle(at, (2.2 + 1.6 * dice.nextDouble()) * u * grow, Color.lerp(color, Colors.white, .55)!, turn: life * 1.2, halo: color);
    final specks = Path();
    for (var j = 0; j < 4; j++) {
      final p = at + Offset.fromDirection(pi / 4 + j * pi / 2 + life, (1.5 + 4.5 * life) * u);
      specks.addOval(Rect.fromCircle(center: p, radius: .45 * u * (1 - life)));
    }
    k.fill(specks, color);
  });
  // Light from below, with little stars drifting up through it.
  final rising = Path();
  k.each(12, 23, (i, dice, life) {
    final x = k.w * dice.nextDouble() + 2 * u * sin(2 * pi * (life + dice.nextDouble()));
    final s = (.7 + .9 * dice.nextDouble()) * u * sin(pi * life);
    rising.addPath(_C1.starPath(Offset(x, h - h * .34 * life), s, inner: .5, turn: life * 3), Offset.zero);
  });
  k.fill(rising, const Color(0xE6FFEEC0));
}

void _c1CuteMagicalgirlFront(_C1 k) {
  final u = k.u, h = k.h;
  _c1CuteTwinkles(k, 5, 41, const Color(0xE6FFFFFF), size: 1.5, area: Rect.fromLTRB(0, 36 * u, 12 * u, h));
  // Two ribbon ends reaching in past the right edge, rippling.
  for (final (y, reach, wide, color, light, phase) in const [
    (.4, 17.0, 4.6, Color(0xF2FF6FB5), Color(0xF2FFD0E8), .0),
    (.7, 13.0, 3.8, Color(0xF2B98CFF), Color(0xF2ECDCFF), .45),
  ]) {
    final a = Offset(108 * u, h * y), d = Offset((101 - reach) * u, h * y + (9 + 2 * k.wave(1, phase)) * u);
    final b = a + Offset(-reach * .35 * u, -5 * u), c = d + Offset(reach * .4 * u, -7 * u);
    k.fill(_c1CuteRibbon(k, a, b, c, d, wide * u, phase: phase, amp: 1.3, twists: 2, steps: 20), color);
    k.fill(_c1CuteRibbon(k, a, b, c, d, wide * u * .42, phase: phase, amp: 1.3, twists: 2, steps: 20), light);
  }
  // Glitter drifting down past that edge.
  final glitter = [Path(), Path()];
  k.each(14, 42, (i, dice, life) {
    final at = Offset((84 + 16 * dice.nextDouble()) * u - 8 * u * life + 1.5 * u * sin(2 * pi * (life * 2 + dice.nextDouble())), h * (.3 + .7 * dice.nextDouble()) + 14 * u * life);
    final s = (.6 + .9 * dice.nextDouble()) * u * sin(pi * life) * (.6 + .4 * sin(2 * pi * (life * 5 + dice.nextDouble())).abs());
    glitter[i % 2].addPath(_C1.sparklePath(at, s, life * 2), Offset.zero);
  });
  k.fill(glitter[0], const Color(0xF2FFE9B0));
  k.fill(glitter[1], const Color(0xF2FFFFFF));
}

// ---- Sakura breeze ----
// A weeping cherry: long strands of blossom hanging like a curtain from the top edge, longest down the right side
// and short over the picture, each swaying on its own; two paper lanterns glowing among them; the breeze drawn as
// faint streaks, petals falling at two distances, a twig in a bottom corner. In front: a few big petals tumbling
// across and one strand's tip swinging at the top right.

/// The paths a bunch of blossoms is gathered in, so that many are drawn at once: their shadows, petals, pinker
/// hearts, middles, stamens and the stamens' tips.
List<Path> _c1CuteBlooms() => [Path(), Path(), Path(), Path(), Path(), Path()];

/// Adds a cherry blossom to [to]: [r] to its petal tips, turned by [turn], five notched petals over a darker copy of
/// themselves, with stamens if [detail]; [plain]: only the petals and their shadow (all that is drawn far off).
void _c1CuteBloomAdd(List<Path> to, Offset c, double r, double turn, {bool detail = true, bool plain = false}) {
  final shadow = c + Offset(r * .06, r * .11);
  for (var i = 0; i < 5; i++) {
    final a = turn + i * 2 * pi / 5;
    final direction = Offset.fromDirection(a);
    _C1.addPetal(to[0], shadow, direction, r * 1.05, r * .68, notch: true);
    _C1.addPetal(to[1], c, direction, r, r * .62, notch: true);
    if (plain) continue;
    _C1.addPetal(to[2], c, direction, r * .5, r * .28);
    if (!detail) continue;
    for (final d in const [-.34, .0, .34]) {
      final tip = c + Offset.fromDirection(a + pi / 5 + d, r * (d == 0 ? .44 : .34));
      to[4]
        ..moveTo(c.dx, c.dy)
        ..lineTo(tip.dx, tip.dy);
      to[5].addOval(Rect.fromCircle(center: tip, radius: r * .055));
    }
  }
  if (!plain) to[3].addOval(Rect.fromCircle(center: c, radius: r * .12));
}

/// Draws the blossoms gathered in [from]; [far]: dimmer and plainer, for those further off.
void _c1CuteBloomsDraw(_C1 k, List<Path> from, {bool far = false, double stamen = .12}) {
  k.fill(from[0], far ? const Color(0xFF7E3C66) : const Color(0xFFCF4F8A));
  k.fill(from[1], far ? const Color(0xFFB878A0) : const Color(0xFFFFE0EE));
  if (far) return;
  k.fill(from[2], const Color(0xFFFF9CC4));
  k.fill(from[3], const Color(0xFFD63A78));
  k.stroke(from[4], const Color(0xFFE2457F), k.u * stamen);
  k.fill(from[5], const Color(0xFFFFE08A));
}

/// A cherry blossom on its own (see [_c1CuteBloomAdd]).
void _c1CuteBlossom(_C1 k, Offset c, double r, double turn, {bool detail = true}) {
  final one = _c1CuteBlooms();
  _c1CuteBloomAdd(one, c, r, turn, detail: detail);
  _c1CuteBloomsDraw(k, one, stamen: r / k.u * .035);
}

/// One hanging strand of a weeping cherry from the top edge at [x]: [length] long, swaying and rippling in its own
/// time ([phase]), blossoms down both sides of it that get smaller towards its tip, where it ends in buds. Its
/// stem goes to [stems], its blossoms to [blooms], its buds to [drops] and their cups to [cups].
void _c1CuteWeepingStrand(_C1 k, List<Path> blooms, Path stems, Path drops, Path cups, double x, double length, double phase, double scale, {bool detail = true}) {
  final u = k.u;
  final n = max(2, (length / (5.1 * scale)).round()), seg = length * u / n;
  final sway = .075 * k.wave(1, phase) + .03 * k.wave(2, phase * 2 + .3), lean = .1 * sin(phase * 9);
  var p = Offset(x * u, -2 * u);
  stems.moveTo(p.dx, p.dy);
  for (var j = 1; j <= n; j++) {
    final f = j / n;
    final a = pi / 2 + lean * f + sway * (.35 + f) + .13 * sin(2 * pi * (f * .8 - k.t + phase)) * f;
    final d = Offset.fromDirection(a), side = (j.isEven ? 1.0 : -1.0) * (phase > .5 ? 1 : -1);
    p += d * seg;
    stems.lineTo(p.dx, p.dy);
    final across = Offset(-d.dy, d.dx) * side;
    if (j > n - (n > 4 ? 2 : 1)) {
      // The tip: buds, pink drops in dark cups.
      final b = a + side * .5, tip = p + Offset.fromDirection(b, 1.3 * u * scale);
      cups
        ..moveTo(p.dx, p.dy)
        ..lineTo(tip.dx, tip.dy);
      drops.addPath(_C1.petalPath(tip, b, 2.6 * u * scale, 1.9 * u * scale), Offset.zero);
      continue;
    }
    final r = (3.5 - 1.7 * f) * scale * u;
    _c1CuteBloomAdd(blooms, p + across * (r * .5), r, phase * 7 + j * 1.3 + .16 * k.wave(1, phase + j * .13), detail: detail && r > 2.75 * u, plain: !detail);
  }
}

/// The weeping cherry's strands numbered [from] and every second one after it (neighbours overlap, so they are
/// drawn in two goes), each from the top edge: where, how long, its own time, how big its blossoms are.
void _c1CuteWeeping(_C1 k, List<(double, double, double, double)> strands, int from, {bool far = false}) {
  final blooms = _c1CuteBlooms(), stems = Path(), drops = Path(), cups = Path();
  for (var i = from; i < strands.length; i += 2) {
    final (x, length, phase, scale) = strands[i];
    _c1CuteWeepingStrand(k, blooms, stems, drops, cups, x, length, phase, scale, detail: !far);
  }
  k.stroke(stems, far ? const Color(0xFF4A2444) : const Color(0xFF3A1626), k.u * (far ? .4 : .55));
  k.fill(drops, far ? const Color(0xFFB06C94) : const Color(0xFFFF8FBC));
  k.stroke(cups, far ? const Color(0xFF4A2444) : const Color(0xFF6A2238), k.u * (far ? .5 : .8));
  _c1CuteBloomsDraw(k, blooms, far: far);
}

/// A paper lantern hung from the top edge at [x], [drop] down: ribbed, lit from inside, swinging a little.
void _c1CuteLantern(_C1 k, double x, double drop, double size, double phase) {
  final u = k.u, s = size * u;
  final swing = .07 * k.wave(1, phase) + .02 * k.wave(2, phase + .4);
  final top = Offset(x * u, -2 * u), at = top + Offset.fromDirection(pi / 2 + swing, drop * u);
  k.line(top, at, const Color(0xFF3A1626), u * .35);
  k.glow(at + Offset(0, s * .55), s * 2.6, Color.fromRGBO(255, 170, 90, .5 + .08 * k.wave(3, phase)));
  k.canvas.save();
  k.canvas.translate(at.dx, at.dy);
  k.canvas.rotate(swing * 1.3);
  final body = Rect.fromCenter(center: Offset(0, s * .58), width: s * .92, height: s);
  // A tassel under it.
  final tassel = Offset(s * .12 * k.wave(1, phase + .2), s * 1.62);
  k.line(Offset(0, s * 1.1), tassel, const Color(0xFFE0457F), u * .5);
  k.line(tassel, tassel + Offset(0, s * .22), const Color(0xFFFF8FB8), u * .9);
  k.canvas.drawOval(body, k._fill..color = const Color(0xFFF08A3C));
  k.canvas.drawOval(Rect.fromCenter(center: body.center + Offset(-s * .04, 0), width: s * .74, height: s * .94), k._fill..color = const Color(0xFFFFB45C));
  k.canvas.drawOval(Rect.fromCenter(center: body.center + Offset(-s * .06, s * .04), width: s * .44, height: s * .66), k._fill..color = const Color(0xFFFFE6A8));
  // Its ribs.
  final ribs = Path();
  for (final f in const [-.3, -.1, .1, .3]) {
    final half = s * .46 * sqrt(1 - pow(f / .5, 2));
    ribs
      ..moveTo(-half, body.center.dy + f * s)
      ..quadraticBezierTo(0, body.center.dy + f * s + s * .07, half, body.center.dy + f * s);
  }
  k.stroke(ribs, const Color(0x99D8662C), u * .28);
  // Dark caps top and bottom.
  for (final y in [s * .06, s * 1.06]) {
    k.canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromCenter(center: Offset(0, y), width: s * .46, height: s * .15), Radius.circular(s * .04)), k._fill..color = const Color(0xFF3A1626));
  }
  k.line(Offset(-s * .2, s * .02), Offset(s * .2, s * .02), const Color(0xFFC06078), u * .25);
  k.canvas.restore();
}

/// A cherry branch from [root] towards [angle], [length] long and bending by [bend] on the way, with [twigs] side
/// branches, blossoms and buds. [sway] (a small angle) bends it more the further out it is.
void _c1CuteCherry(_C1 k, Offset root, double angle, double length, double bend, int seed, double sway, {double thick = 3.2, int twigs = 5, double bloom = 1}) {
  final u = k.u;
  final random = Random(seed);
  final wood = Path(), light = Path();
  final blooms = <(Offset, double, double)>[], buds = <(Offset, double)>[];
  List<Offset> limb(Offset from, double a0, double len, double curve, double swing, int steps) {
    final points = <Offset>[from];
    var p = from;
    for (var i = 1; i <= steps; i++) {
      final f = i / steps;
      p += Offset.fromDirection(a0 + (curve + swing) * f, len / steps);
      points.add(p);
    }
    return points;
  }

  void draw(List<Offset> points, double wide) {
    wood.addPath(_c1CuteStrip(points, (f) => wide * (1 - .78 * f)), Offset.zero);
    light.addPath(_c1CuteStrip([for (final p in points) p + Offset(-wide * .1, -wide * .22)], (f) => wide * .3 * (1 - .78 * f)), Offset.zero);
  }

  const steps = 12;
  final main = limb(root, angle, length, bend, sway, steps);
  draw(main, thick * u);
  for (var i = 0; i < twigs; i++) {
    final f = .2 + .66 * i / max(1, twigs - 1);
    final at = main[(f * steps).round()];
    final side = i.isEven ? -1.0 : 1.0;
    final a = angle + (bend + sway) * f + side * (.5 + .45 * random.nextDouble());
    final twig = limb(at, a, length * (.2 + .16 * random.nextDouble()), -side * .35, sway * 1.5 + .035 * k.wave(2, random.nextDouble()), 5);
    draw(twig, thick * u * .42);
    blooms.add((twig.last, (3.5 + 1.9 * random.nextDouble()) * u * bloom, random.nextDouble() * 6));
    if (random.nextDouble() < .6) {
      blooms.add((twig[2] + Offset(0, -side * 1.2 * u), (2.6 + 1.2 * random.nextDouble()) * u * bloom, random.nextDouble() * 6));
    } else {
      buds.add((twig[3], a + side * .9));
    }
    buds.add((Offset.lerp(at, twig[1], .8)!, a - side * 1.1));
  }
  for (final f in const [.34, .58, .8, 1.0]) {
    final at = main[(f * steps).round()];
    blooms.add((at + Offset((random.nextDouble() - .5) * 3 * u, (random.nextDouble() - .5) * 3 * u), (3.2 + 2.2 * random.nextDouble()) * u * bloom, random.nextDouble() * 6));
  }
  k.fill(wood, const Color(0xFF2E141E));
  k.fill(light, const Color(0xFF7A4450));
  // Buds: a pink drop in a dark cup.
  final cups = Path(), drops = Path();
  for (final (at, a) in buds) {
    final tip = at + Offset.fromDirection(a, 1.6 * u * bloom);
    cups.addPath(_c1CuteStrip([at, tip], (f) => .5 * u), Offset.zero);
    cups.addOval(Rect.fromCircle(center: tip, radius: .85 * u * bloom));
    drops.addPath(_C1.petalPath(tip, a, 2.5 * u * bloom, 1.9 * u * bloom), Offset.zero);
  }
  k.fill(drops, const Color(0xFFFF8FBC));
  k.fill(cups, const Color(0xFF6A2238));
  var n = 0;
  for (final (at, r, turn) in blooms) {
    _c1CuteBlossom(k, at, r, turn + .12 * k.wave(1, n++ * .17), detail: r > 2.4 * u);
  }
}

/// A fallen petal at [c], [size] long, turned by [turn] and seen at [tilt] (1 flat on, 0 edge on): added to [light]
/// and its pinker heart to [dark].
void _c1CutePetal(Path light, Path dark, Offset c, double size, double turn, double tilt) {
  final base = c - Offset.fromDirection(turn, size / 2);
  final wide = size * .7 * (.25 + .75 * tilt.abs());
  final direction = Offset.fromDirection(turn);
  _C1.addPetal(light, base, direction, size, wide, notch: true);
  _C1.addPetal(dark, base, direction, size * .55, wide * .5);
}

const _c1CuteWeepingStrands = [
  (97.0, 66.0, .0, 1.0),
  (88.5, 53.0, .35, .95),
  (80.0, 41.0, .62, 1.0),
  (71.5, 33.0, .15, .9),
  (62.5, 26.0, .8, .95),
  (53.5, 20.0, .45, .85),
  (45.0, 14.0, .25, .8),
  (36.5, 9.5, .7, .7),
  (27.0, 7.0, .52, .62),
  (16.0, 6.0, .9, .6),
  (6.0, 8.0, .1, .62),
];

void _c1CuteSakurabreeze(_C1 k) {
  final u = k.u, h = k.h;
  _c1CuteSky(k, const [Color(0xA0B85A94), Color(0x90E88AA8)]);
  // Rosy light behind the curtain of blossom, deepest down the right side.
  k.glow(Offset(86 * u, 16 * u), 54 * u, const Color(0x66FF9CB8));
  _c1CuteHaze(k, Offset(98 * u, 44 * u), 26 * u, 44 * u, const Color(0x40FF8FB0));

  // The breeze: thin streaks sliding across, curling at their ends.
  k.each(5, 9, (i, dice, life) {
    final y = h * (.2 + .7 * dice.nextDouble()), len = (26 + 20 * dice.nextDouble()) * u;
    final x = k.w * 1.3 - (k.w * 1.6 + len) * life;
    final streak = Path()
      ..moveTo(x + len, y)
      ..cubicTo(x + len * .6, y - 3 * u, x + len * .3, y + 3 * u, x, y)
      ..cubicTo(x - 3 * u, y - 1.5 * u, x - 2 * u, y - 4.5 * u, x + .5 * u, y - 3.6 * u);
    k.stroke(streak, Color.fromRGBO(255, 226, 238, .16 * sin(pi * life)), u * .5);
  });

  // Petals far away: small and faint.
  final far = Path(), farHeart = Path();
  k.each(16, 3, (i, dice, life) {
    final x = k.w * (dice.nextDouble() * 1.3) - 30 * u * life + 2 * u * sin(2 * pi * (life * 2 + dice.nextDouble()));
    _c1CutePetal(far, farHeart, Offset(x, h * (life * 1.1 - .05)), (1.3 + .8 * dice.nextDouble()) * u, 2 * pi * (life * (i.isEven ? 2 : -1) + dice.nextDouble()), cos(2 * pi * (life * 3 + dice.nextDouble())));
  });
  k.fill(far, const Color(0x80FFC4DC));

  // A twig reaching up from the bottom right corner.
  _c1CuteCherry(k, Offset(108 * u, h - 1 * u), pi + .32, 30 * u, .3, 8, -(.045 * k.wave(1) + .015 * k.wave(2, .3)), thick: 2.2, twigs: 2, bloom: .86);

  // The weeping cherry: strands further off first, dim; then the near ones, and the lanterns hung among them.
  _c1CuteWeeping(k, const [(92.5, 42.0, .55, .8), (76.0, 27.0, .05, .75), (58.0, 16.0, .3, .7), (41.0, 8.0, .85, .6), (84.0, 22.0, .75, .7)], 0, far: true);
  _c1CuteWeeping(k, const [(92.5, 42.0, .55, .8), (76.0, 27.0, .05, .75), (58.0, 16.0, .3, .7), (41.0, 8.0, .85, .6), (84.0, 22.0, .75, .7)], 1, far: true);
  _c1CuteWeeping(k, _c1CuteWeepingStrands, 0);
  _c1CuteWeeping(k, _c1CuteWeepingStrands, 1);
  _c1CuteLantern(k, 67, 16, 8.8, .2);
  _c1CuteLantern(k, 84.5, 28, 7.6, .65);

  // Petals at a middle distance.
  final mid = Path(), midHeart = Path();
  k.each(10, 14, (i, dice, life) {
    final x = k.w * (.1 + dice.nextDouble() * 1.3) - 46 * u * life + 3 * u * sin(2 * pi * (life * 2 + dice.nextDouble()));
    _c1CutePetal(mid, midHeart, Offset(x, h * (life * 1.12 - .06)), (2.2 + 1.2 * dice.nextDouble()) * u, 2 * pi * (life * (i.isEven ? 1 : -2) + dice.nextDouble()), cos(2 * pi * (life * 2 + dice.nextDouble())));
  });
  k.fill(mid, const Color(0xD9FFD0E2));
  k.fill(midHeart, const Color(0xD9FF94BE));
  // A pink mist along the bottom.
  _c1CuteHaze(k, Offset(k.w * (.4 + .1 * k.wave(1)), h + 2 * u), 80 * u, 18 * u, const Color(0x55FF8FB8));
}

void _c1CuteSakurabreezeFront(_C1 k) {
  final u = k.u, h = k.h;
  // One strand's tip hangs in front of the rest at the top right, swinging.
  _c1CuteWeeping(k, const [(92.0, 21.0, .42, 1.3)], 0);
  // A few big petals close to the eye, tumbling across on the breeze.
  k.each(5, 27, (i, dice, life) {
    final light = Path(), dark = Path();
    final x = k.w * (.35 + dice.nextDouble() * 1.1) - 70 * u * life + 4 * u * sin(2 * pi * (life * 2 + dice.nextDouble()));
    final at = Offset(x, h * (life * 1.2 - .1));
    _c1CutePetal(light, dark, at, (4.2 + 2.2 * dice.nextDouble()) * u, 2 * pi * (life * (i.isEven ? 1 : -1) + dice.nextDouble()), cos(2 * pi * (life * 2 + dice.nextDouble())));
    k.fill(light.shift(Offset(.4 * u, .6 * u)), const Color(0x66A03468));
    k.fill(light, const Color(0xF2FFE0EE));
    k.fill(dark, const Color(0xF2FF9CC4));
  });
}

// ---- Cotton candy sky ----
// A pastel sunset over the banner: a rainbow standing on two fluffy clouds, a sleepy crescent moon in a nightcap,
// stars hung on strings from the top edge, and rows of cel clouds drifting at their own speeds down to a bright
// bank along the bottom. In front: tiny stars and a wisp of cloud passing low.

/// A fluffy cloud with its flat base on [c]: [rim] along its top, [body], and [shade] in scallops along its
/// underside (none if null).
void _c1CuteCloud(_C1 k, Offset c, double width, int seed, Color rim, Color body, Color? shade, {int lumps = 5, double puff = 1}) {
  final r0 = width / lumps * .62;
  k.fill(_C1.cloudPath(c, width, seed, lumps: lumps, puff: puff), rim);
  final inside = _C1.cloudPath(c, width * .95, seed, lumps: lumps, puff: puff);
  k.fill(inside, body);
  if (shade == null) return;
  k.canvas.save();
  k.canvas.clipPath(inside);
  k.fill(_C1.cloudPath(c + Offset(width * .03, r0 * 1.05 * puff), width * .92, seed + 1, lumps: lumps, puff: puff), shade);
  k.canvas.restore();
}

/// A row of the same cloud [gap] apart, sliding one gap to the right every loop (so it never jumps).
void _c1CuteCloudRow(_C1 k, double y, double width, double gap, int seed, double phase, Color rim, Color body, Color? shade, {int lumps = 5, bool left = false}) {
  final slide = left ? 1 - k.loop(1) : k.loop(1);
  for (var x = -gap + gap * ((slide + phase) % 1); x < k.w + width / 2; x += gap) {
    if (x > -width / 2) _c1CuteCloud(k, Offset(x, y), width, seed, rim, body, shade, lumps: lumps);
  }
}

/// A star on a string from the top edge at [x], hanging [drop] down and swinging (rimmed, so it shows on a light
/// banner too).
void _c1CuteHungStar(_C1 k, double x, double drop, double r, double phase, Color color, {double top = 0}) {
  final swing = .16 * k.wave(1, phase) + .05 * k.wave(2, phase * 3);
  final at = Offset(x, top) + Offset.fromDirection(pi / 2 + swing, drop);
  k.line(Offset(x, top), at, const Color(0xCCC0AEE6), k.u * .24);
  k.glow(at, r * 2.6, color.withValues(alpha: .4 + .25 * k.pulse(2, phase)));
  final star = _C1.starPath(at, r, inner: .52, turn: -pi / 2 + swing * 1.6);
  k.stroke(star, const Color(0xFFDC9C4C), r * .34);
  k.fill(star, color);
  k.fill(_C1.starPath(at + Offset(-r * .08, -r * .1), r * .5, inner: .52, turn: -pi / 2 + swing * 1.6), const Color(0xFFFFFFFF));
}

void _c1CuteCottonsky(_C1 k) {
  final u = k.u, h = k.h;
  const white = Color(0xFFFFFFFF), cream = Color(0xFFFFF0C4);
  // The sky: periwinkle down to pink and peach where the sun has just gone.
  _c1CuteSky(k, const [Color(0xF05A6CD0), Color(0xF09A78D8), Color(0xE6F08CC0), Color(0xD0FFAE9E), Color(0x90C06AA0)], reach: 62);
  _c1CuteHaze(k, Offset(70 * u, 40 * u), 70 * u, 16 * u, const Color(0x70FFD0A0));
  _c1CuteTwinkles(k, 9, 2, const Color(0xF2FFFFFF), size: 1, area: Rect.fromLTRB(0, 0, k.w, 22 * u), rim: const Color(0xFFB79AE8));

  // Far clouds behind the words: dark, slow, low contrast.
  for (final (y, width, gap, seed, phase, left) in [(h * .5 + 8 * u, 30.0, 100 / 3, 3, .0, true), (h * .72, 38.0, 50.0, 7, .4, false)]) {
    final slide = left ? 1 - k.loop(1) : k.loop(1);
    final row = Path();
    for (var x = -gap * u + gap * u * ((slide + phase) % 1); x < k.w + width * u / 2; x += gap * u) {
      row.addPath(_C1.cloudPath(Offset(x, y), width * u, seed), Offset.zero);
    }
    k.fill(row.shift(Offset(0, -.8 * u)), const Color(0x30D8A8F0));
    k.fill(row, const Color(0x383A2058));
  }

  // The rainbow, from one cloud to the other.
  final arc = Offset(77 * u, (39 + .5 * k.wave(1)) * u);
  const bands = [Color(0xF2FF8FA8), Color(0xF2FFBC8A), Color(0xF2FFE690), Color(0xF29CECB4), Color(0xF28AC8FF), Color(0xF2C4A0FF)];
  for (var i = 0; i < bands.length; i++) {
    k.canvas.drawArc(Rect.fromCircle(center: arc, radius: (28 - i * 1.55) * u), pi, pi, false, k._pen..color = bands[i]..strokeWidth = 1.7 * u);
  }
  // Light running along it.
  final run = pi + pi * k.loop(1);
  k.canvas.drawArc(Rect.fromCircle(center: arc, radius: 24.1 * u), run - .22, .44, false, k._pen..color = Color.fromRGBO(255, 255, 255, .3 * sin(pi * k.loop(1)))..strokeWidth = 9.4 * u);
  k.canvas.drawArc(Rect.fromCircle(center: arc, radius: 28.4 * u), pi, pi, false, k._pen..color = const Color(0x8CFFFFFF)..strokeWidth = .4 * u);

  // The sleepy moon, rocking a little.
  final moon = Offset(41 * u, 12.5 * u), r = 8.4 * u;
  k.glow(moon, r * 3, const Color(0x80FFF0B0));
  k.canvas.save();
  k.canvas.translate(moon.dx, moon.dy);
  k.canvas.rotate(.07 * k.wave(1, .1));
  final crescent = _C1.crescentPath(Offset.zero, r, -.25, bite: .82, shift: .46);
  k.fill(crescent, const Color(0xFFFFE9A6));
  k.canvas.save();
  k.canvas.clipPath(crescent);
  k.ring(Offset.zero, r * .93, const Color(0xFFF4C77C), r * .16);
  k.canvas.drawArc(Rect.fromCircle(center: Offset.zero, radius: r * .7), pi * .75, pi * .5, false, k._pen..color = white..strokeWidth = r * .09);
  k.canvas.restore();
  // Its face: a closed eye, a blush, a small smile.
  final eye = Offset(-r * .5, -r * .12);
  k.canvas.drawArc(Rect.fromCircle(center: eye, radius: r * .15), .15, pi - .3, false, k._pen..color = const Color(0xFF7A4A5C)..strokeWidth = r * .07);
  k.canvas.drawOval(Rect.fromCenter(center: Offset(-r * .62, r * .2), width: r * .3, height: r * .18), k._fill..color = const Color(0xCCFF9CB4));
  k.canvas.drawArc(Rect.fromCircle(center: Offset(-r * .36, r * .22), radius: r * .1), .2, pi - .6, false, k._pen..color = const Color(0xFF7A4A5C)..strokeWidth = r * .06);
  // Its nightcap, the tail flopping over with a bobble on the end.
  final tipTop = Offset(r * .05, -r * .96);
  final bobble = Offset(r * (.95 + .06 * k.wave(2)), -r * (.5 - .08 * k.wave(2)));
  final cap = Path()
    ..moveTo(-r * .46, -r * .78)
    ..quadraticBezierTo(tipTop.dx, tipTop.dy - r * .9, bobble.dx, bobble.dy)
    ..quadraticBezierTo(r * .5, -r * 1.25, r * .34, -r * .86)
    ..close();
  k.fill(cap, const Color(0xFFFF7EB2));
  k.stroke(
    Path()
      ..moveTo(-r * .12, -r * 1.12)
      ..quadraticBezierTo(r * .3, -r * 1.42, r * .7, -r * .9),
    const Color(0xFFFFC0DA),
    r * .1,
  );
  k.line(Offset(-r * .5, -r * .76), Offset(r * .38, -r * .86), white, r * .26);
  k.disc(bobble, r * .2, white);
  k.canvas.restore();
  // It's asleep.
  for (final (phase, size) in const [(.0, 2.6), (.5, 3.6)]) {
    final life = k.loop(1, phase);
    final at = moon + Offset((10 + 6 * life + 1.2 * sin(2 * pi * life)) * u, (-1 - 7 * life) * u), z = size * u * .4;
    k.stroke(
      Path()
        ..moveTo(at.dx - z, at.dy - z)
        ..lineTo(at.dx + z, at.dy - z)
        ..lineTo(at.dx - z, at.dy + z)
        ..lineTo(at.dx + z, at.dy + z),
      cream.withValues(alpha: sin(pi * life)),
      u * .5,
    );
  }

  // Stars on strings from the top edge.
  for (final (x, drop, size, phase) in const [(8.0, 7.0, 2.0, .1), (18.0, 12.0, 2.6, .55), (27.0, 6.0, 1.8, .8), (54.0, 9.0, 2.2, .3), (66.0, 5.5, 1.8, .7), (79.0, 8.0, 2.3, .0), (91.0, 5.0, 1.9, .45)]) {
    _c1CuteHungStar(k, x * u, drop * u, size * u, phase, cream);
  }

  // The clouds the rainbow stands on, and one drifting by the moon.
  _c1CuteCloud(k, Offset((23 + 2 * k.wave(1, .2)) * u, 18 * u), 15 * u, 12, const Color(0xE6FFFFFF), const Color(0xE6E4D0FF), null, lumps: 4);
  _c1CuteCloud(k, Offset((51 + 1.2 * k.wave(1, .6)) * u, (42 + .5 * k.wave(1)) * u), 31 * u, 4, white, const Color(0xFFFFE4F2), const Color(0xFFF2B4DC), lumps: 5, puff: 1.15);
  _c1CuteCloud(k, Offset((101 - 1.2 * k.wave(1, .3)) * u, (41 + .5 * k.wave(1, .5)) * u), 34 * u, 6, white, const Color(0xFFFFE4F2), const Color(0xFFE4B0E8), lumps: 5, puff: 1.15);

  // The bank along the bottom: two rows, the near one quicker and brighter.
  _c1CuteHaze(k, Offset(k.w / 2, h + 2 * u), 80 * u, 26 * u, const Color(0x80F07CC0));
  _c1CuteCloudRow(k, h - 3.5 * u, 40 * u, 50 * u, 15, .2, const Color(0xFFE6B4EC), const Color(0xFF9468C4), const Color(0xFF7850AC), left: true);
  _c1CuteCloudRow(k, h + 2.5 * u, 46 * u, 50 * u, 18, .0, white, const Color(0xFFFFC4E2), const Color(0xFFEA96D0), lumps: 6);
}

void _c1CuteCottonskyFront(_C1 k) {
  final u = k.u, h = k.h;
  _c1CuteTwinkles(k, 6, 51, const Color(0xF2FFFFFF), size: 1.3, area: Rect.fromLTRB(0, 34 * u, 10 * u, h - 8 * u));
  _c1CuteTwinkles(k, 6, 52, const Color(0xF2FFF0C4), size: 1.3, area: Rect.fromLTRB(k.w - 10 * u, 44 * u, k.w, h - 8 * u));
  // A wisp of cloud passing low.
  final x = -22 * u + (k.w + 44 * u) * k.loop(1, .35);
  _c1CuteCloud(k, Offset(x, h - 1.5 * u + .6 * u * k.wave(2)), 22 * u, 31, const Color(0xF2FFFFFF), const Color(0xF2FFE8F4), null, lumps: 4);
}

// ---- Crystal butterflies ----
// A big butterfly with stained-glass wings over the banner, slowly opening and closing them; smaller ones fluttering
// round the card on looping paths with glitter behind them; crystals growing in the bottom corners. In front: one
// butterfly crossing the card and glitter falling.

/// One pair of butterfly wings (fore and hind) on the right of a body at 0,0 that points up, [s] long.
(Path, Path) _c1CuteWings(double s) => (
  Path()
    ..moveTo(0, -.1 * s)
    ..cubicTo(.2 * s, -.7 * s, .7 * s, -1.08 * s, 1.04 * s, -.86 * s)
    ..cubicTo(1.2 * s, -.6 * s, .95 * s, -.12 * s, .1 * s, .04 * s)
    ..close(),
  Path()
    ..moveTo(0, 0)
    ..cubicTo(.5 * s, -.04 * s, .98 * s, .2 * s, .84 * s, .56 * s)
    ..cubicTo(.74 * s, .82 * s, .5 * s, .74 * s, .44 * s, .98 * s)
    ..cubicTo(.3 * s, .8 * s, .1 * s, .6 * s, .03 * s, .2 * s)
    ..close(),
);

/// A butterfly at [c] heading towards [heading] (0: up), its wings [s] long and opened by [open] (0 shut, 1 flat).
/// [glass]: the colours of its cells, light ones near the body and deep ones outside, in dark leading; with
/// [detail] each wing is cut into panes, else it is two flat bands.
void _c1CuteButterfly(_C1 k, Offset c, double s, double heading, double open, List<Color> glass, {bool detail = true, Color lead = const Color(0xFF120A2E)}) {
  final canvas = k.canvas;
  final (fore, hind) = _c1CuteWings(s);
  canvas.save();
  canvas.translate(c.dx, c.dy);
  canvas.rotate(heading);
  for (final side in const [-1.0, 1.0]) {
    canvas.save();
    canvas.scale(side * (.16 + .84 * open), 1);
    for (final (wing, root, a0, a1, n) in [(hind, Offset.zero, -.1, 1.5, 3), (fore, Offset(0, -.1 * s), -1.5, .1, 4)]) {
      if (!detail) {
        // Small and quick: two flat bands in a dark edge.
        k.fill(wing, glass[wing == hind ? 1 : 0]);
        canvas.save();
        canvas.translate(root.dx, root.dy);
        canvas.scale(.6);
        canvas.translate(-root.dx, -root.dy);
        k.fill(wing, Color.lerp(glass[wing == hind ? 2 % glass.length : 1], Colors.white, .5)!);
        canvas.restore();
        k.stroke(wing, lead, s * .1);
        continue;
      }
      k.stroke(wing, lead, s * .12);
      k.fill(wing, lead);
      canvas.save();
      canvas.clipPath(wing);
      final veins = Path();
      for (var i = 0; i < n; i++) {
        final b0 = a0 + (a1 - a0) * i / n, b1 = a0 + (a1 - a0) * (i + 1) / n;
        final p0 = root + Offset.fromDirection(b0, s * 1.6), p1 = root + Offset.fromDirection(b1, s * 1.6);
        final q0 = root + Offset.fromDirection(b0, s * .62), q1 = root + Offset.fromDirection(b1, s * .62);
        final deep = glass[(i + (wing == hind ? 2 : 0)) % glass.length], pale = Color.lerp(glass[(i + (wing == hind ? 3 : 1)) % glass.length], Colors.white, .45)!;
        {
          k.fill(
            Path()
              ..moveTo(root.dx, root.dy)
              ..lineTo(p0.dx, p0.dy)
              ..lineTo(p1.dx, p1.dy)
              ..close(),
            deep,
          );
          k.fill(
            Path()
              ..moveTo(root.dx, root.dy)
              ..lineTo(q0.dx, q0.dy)
              ..quadraticBezierTo((q0.dx + q1.dx) / 2 * 1.16 - root.dx * .16, (q0.dy + q1.dy) / 2 * 1.16 - root.dy * .16, q1.dx, q1.dy)
              ..close(),
            pale,
          );
          veins
            ..moveTo(q0.dx, q0.dy)
            ..quadraticBezierTo((q0.dx + q1.dx) / 2 * 1.16 - root.dx * .16, (q0.dy + q1.dy) / 2 * 1.16 - root.dy * .16, q1.dx, q1.dy);
        }
        veins
          ..moveTo(root.dx, root.dy)
          ..lineTo(p0.dx, p0.dy);
      }
      k.stroke(veins, lead, s * .055);
      // The dark border with its row of light spots.
      k.stroke(wing, lead, s * .16);
      final metric = wing.computeMetrics().first;
      final spots = Path();
      for (var i = 2; i < 9; i++) {
        final at = metric.getTangentForOffset(metric.length * (wing == hind ? .12 + i * .06 : .2 + i * .055))!.position;
        spots.addOval(Rect.fromCircle(center: at * .965 + root * .035, radius: s * .022));
      }
      k.fill(spots, const Color(0xFFFFFFFF));
      canvas.restore();
    }
    canvas.restore();
  }
  // The body, head and feelers.
  k.canvas.drawOval(Rect.fromCenter(center: Offset(0, s * .05), width: s * .13, height: s * .62), k._fill..color = lead);
  k.disc(Offset(0, -s * .3), s * .085, lead);
  final feelers = Path();
  for (final side in const [-1.0, 1.0]) {
    feelers
      ..moveTo(0, -s * .34)
      ..quadraticBezierTo(side * s * .08, -s * .6, side * s * .24, -s * .7);
    k.disc(Offset(side * s * .24, -s * .7), s * .035, lead);
  }
  k.stroke(feelers, lead, s * .035);
  canvas.restore();
}

/// A cluster of crystals growing from [base]: each a long facetted spike, lit on the left.
void _c1CuteCrystals(_C1 k, Offset base, List<(double, double, double)> spikes, Color light, Color mid, Color dark) {
  final u = k.u;
  final a = Path(), b = Path(), c = Path(), edge = Path();
  for (final (angle, length, wide) in spikes) {
    final d = Offset.fromDirection(angle - pi / 2), n = Offset(-d.dy, d.dx);
    final tip = base + d * (length * u), shoulder = base + d * (length * u * .74);
    final l0 = base - n * (wide * u / 2), r0 = base + n * (wide * u / 2);
    final l1 = shoulder - n * (wide * u / 2), r1 = shoulder + n * (wide * u / 2);
    final ridge = base + n * (wide * u * .12), ridge1 = shoulder + n * (wide * u * .12);
    a
      ..moveTo(l0.dx, l0.dy)
      ..lineTo(l1.dx, l1.dy)
      ..lineTo(tip.dx, tip.dy)
      ..lineTo(ridge1.dx, ridge1.dy)
      ..lineTo(ridge.dx, ridge.dy)
      ..close();
    b
      ..moveTo(ridge.dx, ridge.dy)
      ..lineTo(ridge1.dx, ridge1.dy)
      ..lineTo(tip.dx, tip.dy)
      ..lineTo(r1.dx, r1.dy)
      ..lineTo(r0.dx, r0.dy)
      ..close();
    c
      ..moveTo(l1.dx, l1.dy)
      ..lineTo(tip.dx, tip.dy)
      ..lineTo(ridge1.dx, ridge1.dy)
      ..close();
    edge
      ..moveTo(l0.dx, l0.dy)
      ..lineTo(l1.dx, l1.dy)
      ..lineTo(tip.dx, tip.dy);
  }
  k.fill(b, dark);
  k.fill(a, mid);
  k.fill(c, light);
  k.stroke(edge, Color.lerp(light, Colors.white, .5)!, u * .3);
}

const _c1CuteGlass = [Color(0xFF38D6FF), Color(0xFF8C6CFF), Color(0xFFFF5FD0), Color(0xFFFFD25A), Color(0xFF4CF0C0)];

/// Where the small butterfly [i] is at [t] on its looping path, and which way it is heading.
(Offset, double) _c1CuteFlutter(_C1 k, int i, double t) {
  const paths = [(.16, .64, .1, .1, .0), (.84, .56, .1, .12, .3), (.3, .9, .2, .05, .6), (.44, .14, .1, .05, .8), (.76, .86, .14, .06, .45)];
  final (cx, cy, ax, ay, phase) = paths[i % paths.length];
  Offset at(double t) => Offset(k.w * (cx + ax * sin(2 * pi * (t + phase))), k.h * (cy + ay * sin(2 * pi * (2 * t + phase * 2))) + k.u * 1.2 * sin(2 * pi * (t * 7 + phase)));
  final p = at(t), q = at(t + .004);
  return (p, atan2(q.dy - p.dy, q.dx - p.dx) + pi / 2);
}

void _c1CuteCrystalwings(_C1 k) {
  final u = k.u, h = k.h;
  _c1CuteSky(k, const [Color(0xC01E2A7A), Color(0xA04A2C96)]);
  final hero = Offset(71 * u, (19 + 1.2 * k.wave(1)) * u);
  // Coloured light falling through the wings.
  k.glow(hero, 44 * u, const Color(0x6638B8FF));
  k.glow(hero + Offset(-10 * u, 6 * u), 26 * u, const Color(0x50FF5FD0));
  k.glow(hero + Offset(12 * u, -4 * u), 24 * u, const Color(0x408C6CFF));
  _c1CuteHaze(k, Offset(k.w * .5, h + 2 * u), 80 * u, 26 * u, const Color(0x664A5CFF));

  // Crystals in the bottom corners.
  _c1CuteCrystals(k, Offset(4 * u, h + 3 * u), const [(-.5, 15, 6), (.62, 16, 6.5), (.28, 24, 7.5), (-.12, 30, 8)], const Color(0xFF8CE4FF), const Color(0xFF3C5CCC), const Color(0xFF1E2A7C));
  _c1CuteCrystals(k, Offset(95 * u, h + 3 * u), const [(.55, 13, 6), (-.7, 17, 6.5), (-.34, 26, 7.5), (.1, 21, 7)], const Color(0xFFE0A0FF), const Color(0xFF7A48D0), const Color(0xFF3A2088));
  for (final (x, y, phase) in const [(5.5, 27.0, .0), (15.0, 18.0, .4), (91.0, 21.0, .7), (86.0, 15.0, .2)]) {
    k.sparkle(Offset(x * u, h - y * u), 2.6 * u * pow(k.pulse(2, phase), 2), const Color(0xFFFFFFFF), halo: const Color(0xFF8CE4FF));
  }

  // Glitter hanging in the air.
  _c1CuteTwinkles(k, 16, 6, const Color(0xB0BFEFFF), size: .9);

  // The small ones, each trailing glitter.
  final trail = Path();
  for (var i = 0; i < 5; i++) {
    for (var j = 1; j < 9; j++) {
      final (p, _) = _c1CuteFlutter(k, i, k.t - j * .012);
      final wobble = Offset(sin(i * 3.0 + j * 2.1) * 1.4 * u, cos(i * 1.7 + j * 1.3) * 1.4 * u + j * .35 * u);
      trail.addPath(_C1.sparklePath(p + wobble, (1.5 - j * .14) * u * (.5 + .5 * sin(2 * pi * (k.t * 6 + j * .3 + i * .2)).abs())), Offset.zero);
    }
  }
  k.fill(trail, const Color(0xD9E6F8FF));
  for (var i = 0; i < 5; i++) {
    final (p, heading) = _c1CuteFlutter(k, i, k.t);
    final g = _c1CuteGlass;
    k.glow(p, 7 * u, g[i % g.length].withValues(alpha: .4));
    _c1CuteButterfly(k, p, (3.6 + (i % 3) * .7) * u, heading, sin(2 * pi * (k.t * 9 + i * .23)).abs(), [g[i % g.length], g[(i + 1) % g.length], g[(i + 2) % g.length]], detail: false);
  }

  // The big one: wings opening and closing slowly.
  final open = .5 + .5 * sin(2 * pi * (k.t * 2) - pi / 2);
  _c1CuteButterfly(k, hero, 17.5 * u, -.32 + .05 * k.wave(1, .25), .22 + .78 * (1 - pow(1 - open, 2).toDouble()), _c1CuteGlass);
  k.sparkle(hero + Offset(-13 * u, -9 * u), 3 * u * k.pulse(3), const Color(0xFFFFFFFF), halo: const Color(0xFF38D6FF));
  k.sparkle(hero + Offset(11 * u, -13 * u), 2.4 * u * k.pulse(3, .4), const Color(0xFFFFFFFF), halo: const Color(0xFFFF5FD0));
  k.sparkle(hero + Offset(9 * u, 9 * u), 2 * u * k.pulse(3, .7), const Color(0xFFFFFFFF), halo: const Color(0xFFFFD25A));
}

void _c1CuteCrystalwingsFront(_C1 k) {
  final u = k.u, h = k.h;
  // Glitter falling down the edges.
  final glitter = Path();
  k.each(14, 61, (i, dice, life) {
    final x = (i.isEven ? 2 + 9 * dice.nextDouble() : 89 + 9 * dice.nextDouble()) * u + 1.5 * u * sin(2 * pi * (life * 2 + dice.nextDouble()));
    glitter.addPath(_C1.sparklePath(Offset(x, h * (life * 1.1 - .05)), (.8 + dice.nextDouble()) * u * (.4 + .6 * sin(2 * pi * (life * 5 + dice.nextDouble())).abs()), life * 4), Offset.zero);
  });
  k.fill(glitter, const Color(0xE6E6F8FF));
  // One butterfly close to the eye: in over the right edge, up the side of the card and out again.
  final life = k.loop(1, .55);
  if (life < .6) {
    final f = life / .6;
    Offset at(double f) => Offset(k.w * (1.14 - .36 * sin(pi * f)) + 3 * u * sin(pi * f * 4), h * (.9 - .62 * f));
    final p = at(f), q = at(f + .01);
    final dust = Path();
    for (var j = 1; j < 10; j++) {
      final b = at(f - j * .022) + Offset(sin(j * 2.3) * 2 * u, j * .7 * u + cos(j * 1.9) * 1.5 * u);
      dust.addPath(_C1.sparklePath(b, (2 - j * .17) * u * (.5 + .5 * sin(2 * pi * (k.t * 8 + j * .37)).abs())), Offset.zero);
    }
    k.fill(dust, const Color(0xF2FFFFFF));
    _c1CuteButterfly(k, p, 8.5 * u, atan2(q.dy - p.dy, q.dx - p.dx) + pi / 2, sin(2 * pi * f * 7).abs(), const [Color(0xFFFF5FD0), Color(0xFF8C6CFF), Color(0xFF38D6FF)], detail: false);
  }
}

// ---- Sweetheart ----
// A big satin bow over the banner with a gold heart on its knot and tails that wave, jelly hearts floating up the
// sides like balloons, white lace along the bottom edge. In front: small hearts and sparkles rising past.

/// A glossy jelly heart [s] wide: a darker rim, a shadow side on the lower right, a highlight on the upper left.
void _c1CuteJellyHeart(_C1 k, Offset c, double s, Color base, {bool gloss = true}) {
  final hsl = HSLColor.fromColor(base);
  final rim = hsl.withLightness(hsl.lightness * .55).toColor(), shadow = hsl.withLightness(hsl.lightness * .78).toColor();
  k.fill(_C1.heartPath(c, s), rim.withValues(alpha: base.a));
  k.fill(_C1.heartPath(c + Offset(0, -s * .01), s * .88), shadow.withValues(alpha: base.a));
  k.fill(_C1.heartPath(c + Offset(-s * .04, -s * .05), s * .72), base);
  if (!gloss) return;
  k.fill(_C1.heartPath(c + Offset(-s * .06, -s * .1), s * .5), Color.lerp(base, Colors.white, .22)!);
  k.canvas.drawArc(Rect.fromCircle(center: c + Offset(-s * .19, -s * .17), radius: s * .13), pi * 1.02, pi * .56, false, k._pen..color = const Color(0xF2FFFFFF)..strokeWidth = s * .065);
  k.disc(c + Offset(-s * .33, -s * .04), s * .028, const Color(0xF2FFFFFF));
  k.canvas.drawArc(Rect.fromCircle(center: c + Offset(s * .12, s * .02), radius: s * .2), .25, .9, false, k._pen..color = const Color(0x66FFD0E4)..strokeWidth = s * .04);
}

/// A ribbon tail from [from] to [to], [wide], waving, with a swallow-tail cut at its end.
Path _c1CuteTail(_C1 k, Offset from, Offset to, double wide, double phase, {double band = 1, double shift = 0}) {
  const n = 10;
  final d = to - from, along = d / d.distance, across = Offset(-along.dy, along.dx);
  final left = <Offset>[], right = <Offset>[];
  var end = to;
  for (var i = 0; i <= n; i++) {
    final f = i / n;
    final half = wide / 2 * (.55 + .45 * f);
    final p = from + d * f + across * (wide * .34 * sin(2 * pi * (f * 1.1 - k.t + phase)) * f + shift * half * 2);
    left.add(p - across * (half * band));
    right.add(p + across * (half * band));
    end = p;
  }
  final notch = end - along * (wide * .7 * band);
  final path = Path()..moveTo(left.first.dx, left.first.dy);
  for (final p in left.skip(1)) {
    path.lineTo(p.dx, p.dy);
  }
  path.lineTo(notch.dx, notch.dy);
  for (final p in right.reversed) {
    path.lineTo(p.dx, p.dy);
  }
  return path..close();
}

/// A satin bow knotted at [c], each loop [s] long.
void _c1CuteBow(_C1 k, Offset c, double s) {
  const base = Color(0xFFFF6FA6), dark = Color(0xFFB8285F), mid = Color(0xFFE04484), light = Color(0xFFFFB6D2);
  // The tails first, behind the loops.
  for (final (to, phase) in [(Offset(-.78 * s, 1.55 * s), .0), (Offset(.5 * s, 1.75 * s), .4)]) {
    final tail = _c1CuteTail(k, c, c + to, s * .46, phase);
    k.fill(tail.shift(Offset(s * .05, s * .03)), dark);
    k.fill(tail, mid);
    k.fill(_c1CuteTail(k, c, c + to - to / to.distance * (s * .1), s * .46, phase, band: .3, shift: -.26), base);
  }
  final squash = 1 + .035 * k.wave(2);
  for (final side in const [-1.0, 1.0]) {
    k.canvas.save();
    k.canvas.translate(c.dx, c.dy);
    k.canvas.rotate(side * (.1 + .03 * k.wave(2, .25)));
    k.canvas.scale(side, squash);
    final loop = Path()
      ..moveTo(0, 0)
      ..cubicTo(.22 * s, -.74 * s, 1.08 * s, -.8 * s, 1.04 * s, -.08 * s)
      ..cubicTo(1.02 * s, .52 * s, .3 * s, .44 * s, 0, 0)
      ..close();
    k.fill(loop.shift(Offset(s * .03, s * .06)), dark);
    k.fill(loop, base);
    // The lower half lies in its own shade; through the loop you see the ribbon's back.
    k.fill(
      Path()
        ..moveTo(0, 0)
        ..cubicTo(.4 * s, .02 * s, .8 * s, .08 * s, 1.04 * s, -.08 * s)
        ..cubicTo(1.02 * s, .52 * s, .3 * s, .44 * s, 0, 0)
        ..close(),
      mid,
    );
    k.fill(
      Path()
        ..moveTo(.3 * s, -.1 * s)
        ..cubicTo(.4 * s, -.42 * s, .82 * s, -.44 * s, .82 * s, -.1 * s)
        ..cubicTo(.8 * s, .16 * s, .44 * s, .14 * s, .3 * s, -.1 * s)
        ..close(),
      dark,
    );
    // Pleats running out of the knot, and the sheen along the top.
    k.stroke(
      Path()
        ..moveTo(.08 * s, -.06 * s)
        ..quadraticBezierTo(.2 * s, -.2 * s, .32 * s, -.34 * s)
        ..moveTo(.1 * s, .04 * s)
        ..quadraticBezierTo(.2 * s, .1 * s, .34 * s, .2 * s),
      dark,
      s * .035,
    );
    k.stroke(
      Path()
        ..moveTo(.3 * s, -.5 * s)
        ..quadraticBezierTo(.72 * s, -.68 * s, .94 * s, -.3 * s),
      light,
      s * .07,
    );
    k.stroke(
      Path()
        ..moveTo(.52 * s, -.57 * s)
        ..quadraticBezierTo(.7 * s, -.6 * s, .8 * s, -.5 * s),
      const Color(0xFFFFFFFF),
      s * .04,
    );
    k.canvas.restore();
  }
  // The knot, with a gold heart pinned on it.
  final knot = RRect.fromRectAndRadius(Rect.fromCenter(center: c, width: s * .4, height: s * .46), Radius.circular(s * .14));
  k.canvas.drawRRect(knot.shift(Offset(s * .02, s * .04)), k._fill..color = dark);
  k.canvas.drawRRect(knot, k._fill..color = base);
  k.canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromCenter(center: c + Offset(0, s * .1), width: s * .4, height: s * .26), Radius.circular(s * .12)), k._fill..color = mid);
  k.fill(_C1.heartPath(c + Offset(0, s * .02), s * .3), const Color(0xFFB8782C));
  k.fill(_C1.heartPath(c, s * .26), const Color(0xFFFFD877));
  k.fill(_C1.heartPath(c + Offset(-s * .02, -s * .02), s * .13), const Color(0xFFFFF4C8));
}

void _c1CuteSweetheart(_C1 k) {
  final u = k.u, h = k.h;
  _c1CuteSky(k, const [Color(0xB0A02C5C), Color(0xA0D8487C)]);
  final bow = Offset(71 * u, (15.5 + .6 * k.wave(1)) * u);
  k.glow(bow, 44 * u, const Color(0x80FF6FA6));
  k.glow(bow, 20 * u, const Color(0x66FFD0E0));
  _c1CuteHaze(k, Offset(k.w / 2, h), 80 * u, 30 * u, const Color(0x70FF5C96));

  // Hearts far off: small, flat, slow.
  k.each(9, 4, (i, dice, life) {
    final x = k.w * dice.nextDouble() + 2.5 * u * sin(2 * pi * (life + dice.nextDouble()));
    final s = (3 + 2.5 * dice.nextDouble()) * u;
    final fade = min(1.0, min(life, 1 - life) * 6);
    _c1CuteJellyHeart(k, Offset(x, h * (1.08 - 1.2 * life)), s, const Color(0xFFC83C74).withValues(alpha: .5 * fade), gloss: false);
  });

  // The jelly hearts: up the sides like balloons, each on a string.
  const colors = [Color(0xFFFF5C94), Color(0xFFFF86B4), Color(0xFFFF4A6E), Color(0xFFF07CD0), Color(0xFFFFA0C0)];
  k.each(7, 13, (i, dice, life) {
    final left = i.isEven;
    final x = (left ? 2 + 13 * dice.nextDouble() : 85 + 13 * dice.nextDouble()) * u;
    final s = (8.5 + 5.5 * dice.nextDouble()) * u;
    final sway = sin(2 * pi * (life * 2 + dice.nextDouble()));
    final at = Offset(x + 2.2 * u * sway, h + s - (h + 2.4 * s) * life);
    final string = Path()..moveTo(at.dx, at.dy + s * .42);
    string.cubicTo(at.dx - s * .16 * sway, at.dy + s * .62, at.dx + s * .2 * sway, at.dy + s * .8, at.dx - s * .1 * sway, at.dy + s * 1.05);
    k.stroke(string, const Color(0x99FFD0E0), u * .28);
    k.canvas.save();
    k.canvas.translate(at.dx, at.dy);
    k.canvas.rotate(.14 * sway);
    _c1CuteJellyHeart(k, Offset.zero, s, colors[i % colors.length]);
    k.canvas.restore();
  });

  _c1CuteBow(k, bow, 16.5 * u);
  k.sparkle(bow + Offset(13 * u, -10 * u), 2.8 * u * k.pulse(2), const Color(0xFFFFFFFF), halo: const Color(0xFFFF6FA6));
  k.sparkle(bow + Offset(-15 * u, -7 * u), 2.2 * u * k.pulse(2, .5), const Color(0xFFFFFFFF), halo: const Color(0xFFFF6FA6));

  // Lace along the bottom: a pink row behind a white one, with holes cut in it.
  const count = 12;
  final step = k.w / count, r = step / 2;
  final back = Path()..addRect(Rect.fromLTRB(0, h - 3.2 * u, k.w, h));
  for (var i = 0; i <= count; i++) {
    back.addOval(Rect.fromCircle(center: Offset(i * step, h - 3.6 * u), radius: r * 1.06));
  }
  k.fill(back, const Color(0xFFF07CAE));
  final lace = Path()
    ..fillType = PathFillType.evenOdd
    ..moveTo(0, h + u)
    ..lineTo(0, h - 2.2 * u);
  for (var i = 0; i < count; i++) {
    lace.arcToPoint(Offset((i + 1) * step, h - 2.2 * u), radius: Radius.circular(r));
  }
  lace
    ..lineTo(k.w, h + u)
    ..close();
  for (var i = 0; i < count; i++) {
    final c = Offset((i + .5) * step, h - 2.6 * u);
    lace.addPath(_C1.heartPath(c + Offset(0, -1.2 * u), 2.3 * u), Offset.zero);
    for (final a in const [-2.5, -2.0, -1.57, -1.14, -.64]) {
      lace.addOval(Rect.fromCircle(center: c + Offset.fromDirection(a, r * .78), radius: .36 * u));
    }
    lace.addOval(Rect.fromCircle(center: Offset(i * step, h - 1.1 * u), radius: .55 * u));
  }
  k.fill(lace, const Color(0xFFFFF4F8));
}

void _c1CuteSweetheartFront(_C1 k) {
  final u = k.u, h = k.h;
  const colors = [Color(0xFFFF86B4), Color(0xFFFFFFFF), Color(0xFFFF5C94)];
  final sparks = Path();
  k.each(12, 77, (i, dice, life) {
    final x = (i.isEven ? 1.5 + 10 * dice.nextDouble() : 88.5 + 10 * dice.nextDouble()) * u + 1.6 * u * sin(2 * pi * (life * 2 + dice.nextDouble()));
    final at = Offset(x, h * (1.04 - 1.1 * life));
    final grow = sin(pi * life);
    if (i % 3 == 0) {
      sparks.addPath(_C1.sparklePath(at, (1 + dice.nextDouble()) * u * grow, life * 3), Offset.zero);
    } else {
      final s = (2.2 + 1.8 * dice.nextDouble()) * u * (.4 + .6 * grow);
      k.fill(_C1.heartPath(at, s), const Color(0x70901848));
      k.fill(_C1.heartPath(at + Offset(-s * .04, -s * .06), s * .82), colors[i % 3].withValues(alpha: .95));
      k.disc(at + Offset(-s * .2, -s * .16), s * .08, const Color(0xFFFFFFFF));
    }
  });
  k.fill(sparks, const Color(0xF2FFFFFF));
}

// ---- Moon bunny ----
// A big soft full moon over the banner and two white bunnies: one in mid-leap across it, ears streaming back, the
// other sitting on a lilac cloud below and looking up at it (ears that twitch, eyes that blink, a blush). Little
// clouds like stepping stones down the right side, stars that twinkle. In front: dandelion fluff drifting slowly
// and a few tiny stars.

const _c1CuteFur = Color(0xFFFFFFFF), _c1CuteFurShade = Color(0xFFD6CCF2), _c1CuteFurRim = Color(0xFFA894E0), _c1CuteFurPink = Color(0xFFFFA6C6), _c1CuteFurInk = Color(0xFF3A2A52);

/// Draws an animal built of [parts] (each a shape and its colour, back to front) with a soft line of [rim] round
/// the whole of it, so that white fur reads on a light banner as well as on a dark one.
void _c1CuteFurry(_C1 k, List<(Path, Color)> parts, Color rim, double width) {
  final all = Path();
  for (final (shape, _) in parts) {
    all.addPath(shape, Offset.zero);
  }
  k.stroke(all, rim, width);
  for (final (shape, color) in parts) {
    k.fill(shape, color);
  }
}

Path _c1CuteOval(Offset c, double rx, double ry) => Path()..addOval(Rect.fromCenter(center: c, width: rx * 2, height: ry * 2));

/// A sitting bunny, its head [e] in radius, sat on [seat]. It looks out at us, or towards [look] (-1 to 1 each
/// way). [twitch] turns one ear, [blink] (0 to 1) closes its eyes.
void _c1CuteBunny(_C1 k, Offset seat, double e, {double twitch = 0, double blink = 0, double breathe = 0, Offset look = Offset.zero}) {
  const fur = _c1CuteFur, shade = _c1CuteFurShade, pink = _c1CuteFurPink, ink = _c1CuteFurInk;
  final canvas = k.canvas;
  canvas.save();
  canvas.translate(seat.dx, seat.dy);
  final lift = breathe * .04 * e;
  final head = Offset(-.05 * e + look.dx * .16 * e, -2.52 * e - lift + look.dy * .1 * e);
  final parts = <(Path, Color)>[
    // Tail, body and feet.
    (_c1CuteOval(Offset(1.2 * e, -.62 * e), .42 * e, .42 * e), fur),
    (_c1CuteOval(Offset(0, -1.02 * e), 1.2 * e, 1.1 * e + lift), shade),
    (_c1CuteOval(Offset(-.1 * e, -1.1 * e), 1.06 * e, .98 * e + lift), fur),
    for (final side in const [-1.0, 1.0]) ...[
      (_c1CuteOval(Offset(side * .62 * e, -.14 * e), .5 * e, .27 * e), shade),
      (_c1CuteOval(Offset(side * .62 * e - .04 * e, -.19 * e), .44 * e, .21 * e), fur),
    ],
  ];
  // Ears, behind the head: they lie back when it looks up.
  final ears = <(Path, Color)>[];
  for (final (side, lean) in [(-1.0, -.24), (1.0, .3 + twitch)]) {
    final base = head + Offset(side * .5 * e, -.7 * e);
    final a = -pi / 2 + lean - look.dx * .5 * look.dy.abs();
    parts.add((_C1.petalPath(base, a, 2.36 * e, .8 * e), fur));
    ears.add((_C1.petalPath(base + Offset.fromDirection(a, .5 * e), a, 1.6 * e, .36 * e), pink));
  }
  parts
    ..addAll(ears)
    ..add((_c1CuteOval(head + Offset(.04 * e, .05 * e), 1.16 * e, 1.02 * e), shade))
    ..add((_c1CuteOval(head, 1.1 * e, .96 * e), fur))
    // Its front paws, together on its chest.
    ..add((_c1CuteOval(Offset(-.36 * e + look.dx * .1 * e, -1.36 * e), .26 * e, .22 * e), shade))
    ..add((_c1CuteOval(Offset(.2 * e + look.dx * .1 * e, -1.36 * e), .26 * e, .22 * e), shade));
  _c1CuteFurry(k, parts, _c1CuteFurRim, .16 * e);
  // Face.
  final open = 1 - .9 * blink, face = head + Offset(look.dx * .3 * e, look.dy * .26 * e);
  void oval(Offset c, double rx, double ry, Color color) => canvas.drawOval(Rect.fromCenter(center: c, width: rx * 2, height: ry * 2), k._fill..color = color);
  for (final side in const [-1.0, 1.0]) {
    final eye = face + Offset(side * .5 * e, .08 * e);
    oval(eye, .15 * e, .22 * e * open, ink);
    if (open > .5) k.disc(eye + Offset(-.05 * e + look.dx * .03 * e, -.08 * e), .06 * e, fur);
    oval(face + Offset(side * .8 * e, .42 * e), .22 * e, .13 * e, pink.withValues(alpha: .8));
  }
  oval(face + Offset(0, .33 * e), .08 * e, .06 * e, const Color(0xFFFF7CA8));
  k.stroke(
    Path()
      ..moveTo(face.dx - .14 * e, face.dy + .48 * e)
      ..quadraticBezierTo(face.dx - .07 * e, face.dy + .56 * e, face.dx, face.dy + .42 * e)
      ..quadraticBezierTo(face.dx + .07 * e, face.dy + .56 * e, face.dx + .14 * e, face.dy + .48 * e),
    ink,
    .05 * e,
  );
  canvas.restore();
}

/// A bunny in mid-leap, seen from the side and heading right: its head [e] in radius, its middle on [c], turned by
/// [turn]. [stretch] (-1 to 1) tucks its legs in or stretches them out, [flap] lifts its ears, [blink] closes its
/// eye.
void _c1CuteBunnyLeap(_C1 k, Offset c, double e, double turn, {double stretch = 0, double flap = 0, double blink = 0}) {
  const fur = _c1CuteFur, shade = _c1CuteFurShade, pink = _c1CuteFurPink, ink = _c1CuteFurInk;
  final canvas = k.canvas;
  canvas.save();
  canvas.translate(c.dx, c.dy);
  canvas.rotate(turn);
  final hip = Offset(-1.35 * e, .4 * e), back = pi - .14 - .22 * stretch;
  final foot = hip + Offset.fromDirection(back, 2.5 * e);
  final earBase = Offset(1.42 * e, -1.5 * e), near = pi + .2 + .12 * flap, far = pi + .52 + .12 * flap;
  final head = Offset(1.75 * e, -.82 * e);
  _c1CuteFurry(k, [
    // The far legs and ear, in shade.
    (_C1.petalPath(hip + Offset(-.2 * e, -.12 * e), back + .34, 2.3 * e, .8 * e), shade),
    (_C1.petalPath(Offset(1.05 * e, .42 * e), .62 - .25 * stretch, 1.8 * e, .52 * e), shade),
    (_C1.petalPath(earBase + Offset(.2 * e, .1 * e), far, 2.3 * e, .76 * e), shade),
    // Tail, body, the near legs.
    (_c1CuteOval(Offset(-2.1 * e, -.5 * e), .5 * e, .5 * e), fur),
    (_c1CuteOval(Offset(-.35 * e, 0), 1.95 * e, 1.1 * e), shade),
    (_c1CuteOval(Offset(-.4 * e, -.1 * e), 1.86 * e, .97 * e), fur),
    (_C1.petalPath(hip, back, 2.6 * e, 1.0 * e), fur),
    (_c1CuteOval(foot + Offset.fromDirection(back, .3 * e), .62 * e, .3 * e), fur),
    (_C1.petalPath(Offset(.8 * e, .55 * e), .34 - .25 * stretch, 2.0 * e, .58 * e), fur),
    // The near ear and the head.
    (_C1.petalPath(earBase, near, 2.5 * e, .82 * e), fur),
    (_C1.petalPath(earBase + Offset.fromDirection(near, .5 * e), near, 1.7 * e, .36 * e), pink),
    (_c1CuteOval(head + Offset(.03 * e, .06 * e), 1.1 * e, 1.0 * e), shade),
    (_c1CuteOval(head, 1.05 * e, .95 * e), fur),
    (_c1CuteOval(head + Offset(.72 * e, .3 * e), .46 * e, .4 * e), fur),
  ], _c1CuteFurRim, .16 * e);
  void oval(Offset at, double rx, double ry, Color color) => canvas.drawOval(Rect.fromCenter(center: at, width: rx * 2, height: ry * 2), k._fill..color = color);
  final eye = head + Offset(.42 * e, -.12 * e), open = 1 - .9 * blink;
  oval(eye, .16 * e, .23 * e * open, ink);
  if (open > .5) k.disc(eye + Offset(-.05 * e, -.09 * e), .065 * e, fur);
  oval(head + Offset(.22 * e, .42 * e), .25 * e, .14 * e, pink.withValues(alpha: .8));
  oval(head + Offset(1.14 * e, .2 * e), .09 * e, .07 * e, const Color(0xFFFF7CA8));
  k.stroke(
    Path()
      ..moveTo(head.dx + 1.1 * e, head.dy + .3 * e)
      ..quadraticBezierTo(head.dx + 1.02 * e, head.dy + .5 * e, head.dx + .82 * e, head.dy + .46 * e),
    ink,
    .05 * e,
  );
  canvas.restore();
}

/// Small stars that pulse where they are, each with a darker rim so they show on a light banner too.
void _c1CuteStars(_C1 k, List<(double, double, double, double)> stars, Color color, Color rim) {
  final path = Path();
  for (final (x, y, size, phase) in stars) {
    path.addPath(_C1.starPath(Offset(x * k.u, y * k.u), size * k.u * (.75 + .25 * k.wave(2, phase)), inner: .52, turn: -pi / 2 + .25 * k.wave(1, phase)), Offset.zero);
  }
  k.stroke(path, rim, k.u * .7);
  k.fill(path, color);
}

void _c1CuteMoonbunny(_C1 k) {
  final u = k.u, h = k.h;
  _c1CuteSky(k, const [Color(0xE01E2468), Color(0xD04A3C98), Color(0xB09A5CB0)], reach: 56);
  _c1CuteTwinkles(k, 10, 9, const Color(0x99D8CCFF), size: .8, area: Rect.fromLTRB(0, 40 * u, k.w, h));
  _c1CuteStars(k, const [(9.0, 7.0, 1.7, .1), (22.0, 13.0, 2.1, .6), (36.0, 5.5, 1.5, .85), (46.0, 14.0, 1.8, .35), (92.5, 6.0, 1.7, .5), (88.0, 20.0, 1.3, .2)], const Color(0xFFFFE9A6), const Color(0xFFD49A48));

  // The moon: full, soft, a little light of its own.
  final moon = Offset(67 * u, (15 + .5 * k.wave(1)) * u), r = 13.2 * u;
  k.glow(moon, r * 2.7, const Color(0x66FFE9A6));
  k.disc(moon, r * 1.07, const Color(0xFFEFC27C));
  k.disc(moon, r, const Color(0xFFFFEDB4));
  k.disc(moon + Offset(-r * .1, -r * .1), r * .84, const Color(0xFFFFF4CE));
  k.disc(moon + Offset(-r * .2, -r * .22), r * .58, const Color(0xFFFFF9E0));
  for (final (a, d, size) in const [(2.4, .62, .15), (.5, .55, .11), (4.2, .5, .09), (1.5, .74, .08), (5.4, .7, .07), (3.3, .2, .06)]) {
    final at = moon + Offset.fromDirection(a, r * d);
    k.disc(at + Offset(r * .015, r * .02), r * size, const Color(0xFFFFFBEA));
    k.disc(at, r * size * .9, const Color(0xFFF6D898));
  }

  // The bunny leaping across it: hanging in the air at the top of its jump.
  final hang = k.wave(1, .25);
  final wink = max(exp(-pow((k.t - .42) / .016, 2)), exp(-pow((k.t - .5) / .016, 2))).toDouble();
  _c1CuteBunnyLeap(k, moon + Offset((-.5 + 2.2 * k.wave(1)) * u, (1.2 - 1.7 * hang) * u), 2.75 * u, -.44 + .1 * k.wave(1, .5), stretch: k.wave(1, .1), flap: k.wave(3, .2), blink: wink);

  // The one on its cloud below, looking up.
  final cloud = Offset((85.5 + 1.2 * k.wave(1, .2)) * u, (44.5 + .5 * k.wave(1, .6)) * u);
  _c1CuteCloud(k, cloud, 29 * u, 5, const Color(0xFFD8CCFF), const Color(0xFF8E7EDC), const Color(0xFF6A5ABE), lumps: 5, puff: 1.1);
  final beat = .5 + .5 * cos(2 * pi * (k.t * 2 - .3));
  final twitch = .3 * pow(beat, 16) * sin(2 * pi * k.t * 14);
  final blink = max(exp(-pow((k.t - .2) / .016, 2)), exp(-pow((k.t - .78) / .016, 2))).toDouble();
  _c1CuteBunny(k, cloud + Offset(.5 * u, -6.2 * u), 3 * u, twitch: twitch, blink: blink, breathe: k.wave(2), look: Offset(-.8, -.9 + .1 * hang));
  _c1CuteCloud(k, cloud + Offset(-5 * u, 1.2 * u), 15 * u, 21, const Color(0xFFE6DCFF), const Color(0xFFA696EC), null, lumps: 4, puff: 1.05);

  // Little clouds like stepping stones down the right side, dim behind the words.
  final room = max(0.0, h - 78 * u);
  for (final (i, (x, f, width)) in const [(94.0, .0, 13.0), (85.0, .26, 11.0), (95.0, .5, 12.0), (86.0, .74, 13.0)].indexed) {
    final at = Offset((x + .8 * k.wave(1, i * .23)) * u, 62 * u + room * f + .7 * u * k.wave(1, i * .31));
    k.fill(_C1.cloudPath(at.translate(0, -.7 * u), width * u, 40 + i, lumps: 4), const Color(0xFF8676D0));
    k.fill(_C1.cloudPath(at, width * u, 40 + i, lumps: 4), const Color(0xFF4A3E92));
  }
  // Where they lead: a soft bank in the bottom corner.
  _c1CuteHaze(k, Offset(k.w * .6, h + 2 * u), 80 * u, 24 * u, const Color(0x707C6CE0));
  _c1CuteCloud(k, Offset((14 - 1.5 * k.wave(1, .4)) * u, h + 4 * u), 34 * u, 28, const Color(0xFF8A7AD8), const Color(0xFF40367E), const Color(0xFF2E2666));
  _c1CuteCloud(k, Offset((84 + 1.5 * k.wave(1, .1)) * u, h + 3 * u), 44 * u, 25, const Color(0xFFDCD0FF), const Color(0xFF7A6AC8), const Color(0xFF5A4CAC), lumps: 6);
}

void _c1CuteMoonbunnyFront(_C1 k) {
  final u = k.u, h = k.h;
  _c1CuteTwinkles(k, 5, 71, const Color(0xF2FFFFFF), size: 1.3, area: Rect.fromLTRB(0, 36 * u, 10 * u, h - 8 * u));
  _c1CuteTwinkles(k, 5, 72, const Color(0xF2FFF0C4), size: 1.3, area: Rect.fromLTRB(k.w - 10 * u, 50 * u, k.w, h - 8 * u));
  // Dandelion fluff drifting up slowly: a seed under a little crown of hairs.
  final hairs = Path(), tips = Path(), seeds = Path();
  k.each(6, 33, (i, dice, life) {
    final side = i.isEven ? 3 + 16 * dice.nextDouble() : 80 + 17 * dice.nextDouble();
    final at = Offset((side - 9 * life) * u + 2.5 * u * sin(2 * pi * (life * 2 + dice.nextDouble())), h * (.4 + .6 * dice.nextDouble()) - 34 * u * life);
    final s = (2.4 + 1.5 * dice.nextDouble()) * u * sqrt(sin(pi * life));
    final tilt = .5 * sin(2 * pi * (life * 2 + dice.nextDouble()));
    for (var j = 0; j < 9; j++) {
      final tip = at + Offset.fromDirection(-pi / 2 + tilt + (j - 4) * .36, s * (j.isEven ? 1 : .82));
      hairs
        ..moveTo(at.dx, at.dy)
        ..lineTo(tip.dx, tip.dy);
      tips.addOval(Rect.fromCircle(center: tip, radius: s * .08));
    }
    final seed = at + Offset.fromDirection(pi / 2 + tilt, s * .85);
    hairs
      ..moveTo(at.dx, at.dy)
      ..lineTo(seed.dx, seed.dy);
    seeds.addOval(Rect.fromCenter(center: seed, width: s * .2, height: s * .42));
  });
  k.stroke(hairs, const Color(0xCCFFFFFF), u * .18);
  k.fill(tips, const Color(0xF2FFFFFF));
  k.fill(seeds, const Color(0xFFE8C89A));
}

// ---- Kitty ----
// A cat peeking over the bottom edge: ears, big eyes that blink and follow a ball of yarn swinging in the upper
// right, its tail swishing up the side, paw prints walking up the other side one by one. In front: its paws on the
// edge, the yarn's loose end, little hearts.

/// Adds a paw print at [c] to [path]: a pad and four toes, [s] across, its toes towards [turn].
void _c1CutePawPrint(Path path, Offset c, double s, double turn) {
  final d = Offset.fromDirection(turn), n = Offset(-d.dy, d.dx);
  path.addOval(Rect.fromCircle(center: c - d * (s * .12), radius: s * .3));
  path.addOval(Rect.fromCircle(center: c - d * (s * .22) - n * (s * .16), radius: s * .2));
  path.addOval(Rect.fromCircle(center: c - d * (s * .22) + n * (s * .16), radius: s * .2));
  for (final (out, up, r) in const [(-.42, .12, .13), (-.16, .36, .14), (.16, .36, .14), (.42, .12, .13)]) {
    path.addOval(Rect.fromCircle(center: c + n * (s * out) + d * (s * up), radius: s * r));
  }
}

/// Where the ball of yarn hangs just now, and the angle of its string.
(Offset, double) _c1CuteYarn(_C1 k) {
  final swing = .34 * k.wave(2) + .05 * k.wave(4, .2);
  return (Offset(75 * k.u, -2 * k.u) + Offset.fromDirection(pi / 2 + swing, 23 * k.u), swing);
}

const _c1CuteCatFur = Color(0xFF55406A), _c1CuteCatShade = Color(0xFF3A2A4C), _c1CuteCatRim = Color(0xFFC0A0D8);

/// The middle of the cat's head (most of it is under the card's bottom edge).
Offset _c1CuteCat(_C1 k) => Offset(66 * k.u, k.h - (2.6 + .6 * k.wave(1)) * k.u);

void _c1CuteKitty(_C1 k) {
  final u = k.u, h = k.h;
  const fur = _c1CuteCatFur, shade = _c1CuteCatShade, rim = _c1CuteCatRim, pink = Color(0xFFFF8FB8), ink = Color(0xFF1A0E22);
  _c1CuteSky(k, const [Color(0xA08A4468), Color(0x90C0607C)]);
  final (yarn, swing) = _c1CuteYarn(k);
  k.glow(Offset(74 * u, 17 * u), 40 * u, const Color(0x70FF9CB8));
  _c1CuteHaze(k, Offset(62 * u, h + 2 * u), 70 * u, 34 * u, const Color(0x90E0608C));

  // Paw prints walking up the left side, one after the other.
  const steps = 8;
  for (var i = 0; i < steps; i++) {
    final life = k.loop(1, 1 - i / steps);
    final alpha = life < .08 ? life / .08 : max(0.0, 1 - (life - .08) / .62);
    if (alpha <= 0) continue;
    final f = i / (steps - 1);
    final at = Offset((9 + 5 * sin(f * 2.4) + (i.isEven ? -2.6 : 2.6)) * u, h - 14 * u - (h - 78 * u) * f);
    final print = Path();
    _c1CutePawPrint(print, at, 6.4 * u * (life < .08 ? .7 + .3 * life / .08 : 1), -pi / 2 + .5 * cos(f * 2.4) * .5 + (i.isEven ? -.22 : .22));
    k.fill(print, pink.withValues(alpha: .62 * alpha));
  }

  // A fish and a bell hung beside the yarn, swinging in their own time.
  for (final (x, drop, phase, fish) in const [(57.0, 12.0, .3, true), (92.0, 9.0, .65, false)]) {
    final a = .22 * k.wave(2, phase) + .04 * k.wave(4, phase);
    final top = Offset(x * u, -2 * u), at = top + Offset.fromDirection(pi / 2 + a, (drop + 2) * u);
    k.line(top, at, const Color(0xCCFFC4D8), u * .3);
    k.canvas.save();
    k.canvas.translate(at.dx, at.dy);
    k.canvas.rotate(a * 1.5);
    if (fish) {
      // A felt fish, head down.
      final body = _C1.petalPath(Offset(0, -.5 * u), pi / 2, 8.6 * u, 6 * u);
      final tail = Path()
        ..moveTo(0, .6 * u)
        ..lineTo(-2.8 * u, -2.6 * u)
        ..quadraticBezierTo(0, -1.6 * u, 2.8 * u, -2.6 * u)
        ..close();
      k.fill(tail, const Color(0xFF4CA8C0));
      k.fill(body.shift(Offset(.3 * u, .4 * u)), const Color(0xFF2A6A8A));
      k.fill(body, const Color(0xFF7CD8E0));
      k.fill(_C1.petalPath(Offset(-.5 * u, .6 * u), pi / 2, 5.6 * u, 2.6 * u), const Color(0xFFC4F4F0));
      k.disc(Offset(-.9 * u, 6 * u), .7 * u, ink);
      k.stroke(
        Path()
          ..moveTo(-1.9 * u, 3.6 * u)
          ..quadraticBezierTo(0, 4.6 * u, 1.9 * u, 3.6 * u),
        const Color(0xFF2A6A8A),
        u * .3,
      );
    } else {
      // A gold bell.
      final bell = Path()
        ..moveTo(-3 * u, 4.6 * u)
        ..quadraticBezierTo(-3.4 * u, -.6 * u, 0, -.8 * u)
        ..quadraticBezierTo(3.4 * u, -.6 * u, 3 * u, 4.6 * u)
        ..close();
      k.fill(bell.shift(Offset(.3 * u, .3 * u)), const Color(0xFFA86A28));
      k.fill(bell, const Color(0xFFFFD25A));
      k.canvas.drawRRect(RRect.fromLTRBR(-3.6 * u, 4 * u, 3.6 * u, 5.4 * u, Radius.circular(.7 * u)), k._fill..color = const Color(0xFFE8A83C));
      k.disc(Offset(1.2 * u * k.wave(2, phase + .2), 6 * u), .9 * u, const Color(0xFFA86A28));
      k.line(Offset(-1.5 * u, .6 * u), Offset(-1.8 * u, 3 * u), const Color(0xFFFFF4C8), u * .5);
    }
    k.canvas.restore();
  }

  // The ball of yarn on its string.
  const r = 8.2;
  k.line(Offset(75 * u, -2 * u), yarn, const Color(0xFFFFC4D8), u * .4);
  k.glow(yarn, r * 2.6 * u, const Color(0x70FF86B4));
  k.disc(yarn + Offset(.3 * u, .5 * u), (r + .5) * u, const Color(0xFFA8346A));
  k.disc(yarn, r * u, const Color(0xFFFF7CAE));
  k.canvas.save();
  k.canvas.clipPath(Path()..addOval(Rect.fromCircle(center: yarn, radius: r * u)));
  k.canvas.translate(yarn.dx, yarn.dy);
  k.canvas.rotate(swing * 1.4);
  k.disc(Offset(2.6 * u, 3 * u), r * u, const Color(0xFFE85A94));
  // Strands wound three ways.
  final dark = Path(), light = Path();
  for (var i = -3; i <= 3; i++) {
    dark.addArc(Rect.fromCircle(center: Offset(i * 2.1 * u, -13 * u), radius: 15 * u), pi * .3, pi * .4);
    light.addArc(Rect.fromCircle(center: Offset(-14 * u, i * 2.2 * u + 3 * u), radius: 15 * u), -pi * .2, pi * .4);
    if (i.isEven) dark.addArc(Rect.fromCircle(center: Offset(11 * u + i * 1.6 * u, 11 * u), radius: 15 * u), pi * 1.05, pi * .4);
  }
  k.stroke(dark, const Color(0xFFC23C78), u * .5);
  k.stroke(light, const Color(0xFFFFB4D0), u * .5);
  k.canvas.restore();
  k.canvas.drawArc(Rect.fromCircle(center: yarn, radius: (r - 1.5) * u), pi * 1.08, pi * .36, false, k._pen..color = const Color(0xE6FFFFFF)..strokeWidth = u * .9);
  k.disc(yarn + Offset.fromDirection(pi * 1.52, (r - 1.5) * u), .55 * u, const Color(0xE6FFFFFF));

  // The tail, swishing up the right side.
  final wag = k.wave(2, .1), wag2 = k.wave(2, .32);
  final a = Offset(88 * u, h + 3 * u), b = Offset((101 + 2 * wag) * u, h - 12 * u), c = Offset((87 + 4 * wag) * u, h - 22 * u), d = Offset((93 + 5 * wag2) * u, h - 34 * u);
  final tail = [for (var i = 0; i <= 16; i++) _c1CuteCurve(a, b, c, d, i / 16)];
  k.stroke(Path()..addPolygon(tail, false), shade, 5.6 * u);
  k.stroke(Path()..addPolygon(tail, false), fur, 4.4 * u);
  k.stroke(Path()..addPolygon(tail.sublist(13), false), const Color(0xFF8E74A6), 4.4 * u);
  k.stroke(Path()..addPolygon([for (final p in tail.sublist(2, 13)) p + Offset(-1.3 * u, -.4 * u)], false), const Color(0x66C0A0D8), .5 * u);

  // The cat: ears, the top of its head, its eyes.
  final head = _c1CuteCat(k);
  final flick = .22 * pow(.5 + .5 * cos(2 * pi * (k.t * 2 - .15)), 18) * sin(2 * pi * k.t * 12);
  for (final side in const [-1.0, 1.0]) {
    k.canvas.save();
    k.canvas.translate(head.dx + side * 9.2 * u, head.dy - 9.5 * u);
    k.canvas.rotate(side * .1 + (side > 0 ? flick : 0));
    k.canvas.scale(side, 1);
    final ear = Path()
      ..moveTo(-5.4 * u, 2.4 * u)
      ..quadraticBezierTo(-1.8 * u, -6 * u, 4.4 * u, -11.4 * u)
      ..quadraticBezierTo(5.8 * u, -12 * u, 6 * u, -10.4 * u)
      ..quadraticBezierTo(7.4 * u, -2 * u, 5.4 * u, 6 * u)
      ..close();
    k.fill(ear.shift(Offset(.5 * u, -.5 * u)), rim);
    k.fill(ear, fur);
    k.fill(
      Path()
        ..moveTo(-1.6 * u, 1.6 * u)
        ..quadraticBezierTo(1 * u, -4.4 * u, 4.3 * u, -8 * u)
        ..quadraticBezierTo(5.2 * u, -2 * u, 4 * u, 4.4 * u)
        ..close(),
      pink,
    );
    k.fill(
      Path()
        ..moveTo(-1.6 * u, 1.6 * u)
        ..quadraticBezierTo(.6 * u, -1 * u, 1.9 * u, 0)
        ..quadraticBezierTo(2.6 * u, -2 * u, 4 * u, -.4 * u)
        ..lineTo(4 * u, 4.4 * u)
        ..close(),
      fur,
    );
    k.canvas.restore();
  }
  final skull = Rect.fromCenter(center: head, width: 31 * u, height: 25 * u);
  k.canvas.drawOval(skull.shift(Offset(0, -.6 * u)), k._fill..color = rim);
  k.canvas.drawOval(skull, k._fill..color = fur);
  k.canvas.save();
  k.canvas.clipPath(Path()..addOval(skull));
  k.canvas.drawOval(skull.shift(Offset(5 * u, 7 * u)), k._fill..color = shade);
  // Tabby stripes on its brow.
  final stripes = Path();
  for (final (x, len) in const [(-2.6, 3.4), (0.0, 4.4), (2.6, 3.4)]) {
    stripes.addPath(_C1.petalPath(head + Offset(x * u, -12.8 * u), pi / 2, len * u, 1.5 * u), Offset.zero);
  }
  k.fill(stripes, shade);
  k.canvas.restore();
  // Eyes: wide, on the yarn; they blink twice a loop.
  final look = Offset(1.1 * u * (yarn.dx - head.dx) / (20 * u), -.7 * u);
  final shut = max(exp(-pow((k.t - .3) / .014, 2)), exp(-pow((k.t - .8) / .014, 2))).toDouble();
  for (final side in const [-1.0, 1.0]) {
    final eye = head + Offset(side * 6.6 * u, -5.4 * u);
    if (shut > .7) {
      k.canvas.drawArc(Rect.fromCenter(center: eye + Offset(0, -1 * u), width: 7 * u, height: 3.4 * u), .2, pi - .4, false, k._pen..color = ink..strokeWidth = u * .9);
      continue;
    }
    k.canvas.save();
    k.canvas.translate(eye.dx, eye.dy);
    k.canvas.scale(1, 1 - shut);
    k.canvas.drawOval(Rect.fromCenter(center: Offset.zero, width: 8.4 * u, height: 9 * u), k._fill..color = ink);
    final iris = Rect.fromCenter(center: Offset.zero, width: 7.2 * u, height: 7.8 * u);
    k.canvas.drawOval(iris, k._fill..color = const Color(0xFFFFD25A));
    k.canvas.save();
    k.canvas.clipPath(Path()..addOval(iris));
    k.disc(Offset(0, 3.4 * u), 3.6 * u, const Color(0xFFFFF2A8));
    k.canvas.drawOval(Rect.fromCenter(center: look, width: 4.6 * u, height: 5.6 * u), k._fill..color = ink);
    k.canvas.restore();
    k.disc(look + Offset(-1.3 * u, -1.6 * u), 1.15 * u, const Color(0xFFFFFFFF));
    k.disc(look + Offset(1.2 * u, 1.5 * u), .55 * u, const Color(0xE6FFFFFF));
    k.canvas.restore();
  }
  // A pale muzzle with a small pink nose, just over the edge.
  final nose = head + Offset(0, -1.5 * u);
  for (final side in const [-1.0, 1.0]) {
    k.canvas.drawOval(Rect.fromCenter(center: nose + Offset(side * 2.3 * u, 2.2 * u), width: 5.4 * u, height: 4.4 * u), k._fill..color = const Color(0xFF6E5886));
  }
  k.fill(
    Path()
      ..moveTo(nose.dx - 1.3 * u, nose.dy - .5 * u)
      ..quadraticBezierTo(nose.dx, nose.dy - .9 * u, nose.dx + 1.3 * u, nose.dy - .5 * u)
      ..quadraticBezierTo(nose.dx + .5 * u, nose.dy + 1.1 * u, nose.dx, nose.dy + 1.1 * u)
      ..quadraticBezierTo(nose.dx - .5 * u, nose.dy + 1.1 * u, nose.dx - 1.3 * u, nose.dy - .5 * u)
      ..close(),
    pink,
  );
  k.stroke(
    Path()
      ..moveTo(nose.dx, nose.dy + 1.1 * u)
      ..lineTo(nose.dx, nose.dy + 1.9 * u)
      ..moveTo(nose.dx - 1.9 * u, nose.dy + 2 * u)
      ..quadraticBezierTo(nose.dx - .9 * u, nose.dy + 3.1 * u, nose.dx, nose.dy + 1.9 * u)
      ..quadraticBezierTo(nose.dx + .9 * u, nose.dy + 3.1 * u, nose.dx + 1.9 * u, nose.dy + 2 * u),
    ink,
    u * .4,
  );
  // Whiskers.
  final whiskers = Path();
  for (final side in const [-1.0, 1.0]) {
    for (final (dy, lift) in const [(-1.6, -2.4), (.2, -.6)]) {
      whiskers
        ..moveTo(head.dx + side * 13 * u, head.dy + dy * u)
        ..quadraticBezierTo(head.dx + side * 18 * u, head.dy + (dy + lift * .3) * u, head.dx + side * 22.5 * u, head.dy + (dy + lift + .5 * k.wave(2, side * .2)) * u);
    }
  }
  k.stroke(whiskers, const Color(0xCCFFE6F0), u * .28);
}

void _c1CuteKittyFront(_C1 k) {
  final u = k.u, h = k.h;
  // Its paws on the edge.
  final head = _c1CuteCat(k);
  for (final side in const [-1.0, 1.0]) {
    final paw = Offset(head.dx + side * 16.5 * u, h - (1.2 + .3 * k.wave(1, .25 + side * .1)) * u);
    k.canvas.drawOval(Rect.fromCenter(center: paw + Offset(0, -.4 * u), width: 9.6 * u, height: 7.4 * u), k._fill..color = _c1CuteCatShade);
    k.canvas.drawOval(Rect.fromCenter(center: paw, width: 8.8 * u, height: 6.4 * u), k._fill..color = const Color(0xFFFFF4F8));
    k.canvas.drawOval(Rect.fromCenter(center: paw + Offset(.8 * u, 1.4 * u), width: 7 * u, height: 4 * u), k._fill..color = const Color(0xFFEAD4E6));
    k.line(paw + Offset(-1.5 * u, -1.6 * u), paw + Offset(-1.5 * u, -.2 * u), const Color(0xFFC8A4C4), u * .4);
    k.line(paw + Offset(1.5 * u, -1.6 * u), paw + Offset(1.5 * u, -.2 * u), const Color(0xFFC8A4C4), u * .4);
  }
  // The yarn's loose end, trailing behind the swing.
  final (yarn, swing) = _c1CuteYarn(k);
  final lag = .34 * k.wave(2, -.12);
  final from = yarn + Offset.fromDirection(pi / 2 + swing * 1.4 + .5, 7.8 * u);
  final end = from + Offset.fromDirection(pi / 2 + lag * 1.6, 11 * u);
  final strand = Path()
    ..moveTo(from.dx, from.dy)
    ..cubicTo(from.dx + 2 * u, from.dy + 4 * u, end.dx - 3 * u * (1 + lag), end.dy - 4 * u, end.dx, end.dy);
  k.stroke(strand, const Color(0xFFFF9CC0), u * .5);
  // Little hearts drifting up from the cat.
  k.each(5, 91, (i, dice, life) {
    final x = head.dx + (-22 + 44 * dice.nextDouble()) * u + 2 * u * sin(2 * pi * (life * 2 + dice.nextDouble()));
    final at = Offset(x, h - 16 * u - 26 * u * life);
    final s = (2.4 + 1.6 * dice.nextDouble()) * u * sin(pi * life);
    k.fill(_C1.heartPath(at, s), const Color(0xFFFF8FB8).withValues(alpha: .9 * sin(pi * life)));
  });
  k.sparkle(yarn + Offset(6 * u, -6 * u), 2.2 * u * k.pulse(3), const Color(0xFFFFFFFF), halo: const Color(0xFFFF86B4));
}

// ---- Lo-fi night ----
// A room at night: a window over the banner with a rainy city behind it, a cat asleep on the sill beside a plant,
// its tail hanging down; along the bottom a desk with a lamp throwing warm light, books and a steaming mug. In
// front: the steam curling up and dust drifting through the lamp light.

void _c1CuteLofi(_C1 k) {
  final u = k.u, h = k.h;
  const night = Color(0xFF141230), amber = Color(0xFFFFB45C), wood = Color(0xFF241C3C);
  _c1CuteSky(k, const [Color(0xC81E1C40), Color(0xB0241E48)]);
  // The lamp's warmth on the wall, from the bottom left.
  final lamp = Offset(19 * u, h - 27 * u);
  k.glow(lamp + Offset(8 * u, 14 * u), 62 * u, Color.fromRGBO(255, 150, 70, .3 + .02 * k.wave(3)));

  // The window: the city in the rain.
  final win = Rect.fromLTRB(49 * u, 4 * u, 95 * u, 31 * u);
  // Its light lying on the wall below, the bars' shadow across it.
  final patch = Path()..fillType = PathFillType.evenOdd;
  for (final (x0, x1, y0, y1) in const [(.0, .48, .0, .4), (.52, 1.0, .0, .4), (.0, .48, .45, 1.0), (.52, 1.0, .45, 1.0)]) {
    Offset cast(double x, double y) => Offset((20 + 36 * x - 16 * y) * u, (50 + 34 * y) * u);
    patch.addPolygon([cast(x0, y0), cast(x1, y0), cast(x1, y1), cast(x0, y1)], true);
  }
  k.fill(patch, Color.fromRGBO(140, 170, 255, .07 + .012 * k.wave(2)));
  k.canvas.save();
  k.canvas.clipRect(win);
  k.shade(const [Color(0xFF16204E), Color(0xFF2E428A), Color(0xFF8A56A0), Color(0xFFF08A7C)], area: win, stops: const [0, .45, .78, 1]);
  k.glow(Offset(84 * u, 9 * u), 9 * u, const Color(0x90CFE0FF));
  k.disc(Offset(84 * u, 9 * u), 2.6 * u, const Color(0xFFE8F0FF));
  for (final (seed, color, tall, lit) in const [(3, Color(0xFF2C3E7E), 15.0, Color(0x99FFD79A)), (8, Color(0xFF131A3E), 10.0, Color(0xFFFFC46A))]) {
    final random = Random(seed);
    final blocks = Path(), lights = Path();
    var x = win.left - 2 * u;
    while (x < win.right) {
      final wide = (3.5 + 3.5 * random.nextDouble()) * u, top = win.bottom - (tall * (.45 + .55 * random.nextDouble())) * u;
      blocks.addRect(Rect.fromLTRB(x, top, x + wide + .2 * u, win.bottom));
      if (random.nextBool()) blocks.addRect(Rect.fromLTRB(x + wide * .4, top - 1.6 * u, x + wide * .55, top));
      for (var wy = top + 1.2 * u; wy < win.bottom - 1 * u; wy += 1.9 * u) {
        for (var wx = x + .8 * u; wx < x + wide - .8 * u; wx += 1.5 * u) {
          if (random.nextDouble() < .38) lights.addRect(Rect.fromLTRB(wx, wy, wx + .75 * u, wy + .9 * u));
        }
      }
      x += wide;
    }
    k.fill(blocks, color);
    k.fill(lights, lit);
  }
  // A window or two flickering, as if someone's still up.
  for (final (x, y, phase) in const [(62.0, 25.0, .0), (77.5, 27.0, .4), (89.0, 24.5, .7)]) {
    k.canvas.drawRect(Rect.fromLTWH(x * u, y * u, .9 * u, 1.1 * u), k._fill..color = Color.fromRGBO(255, 230, 170, .3 + .7 * k.pulse(1, phase)));
  }
  // Rain slanting down, and drops running down the glass.
  final rain = Path();
  k.each(22, 5, (i, dice, life) {
    final x = win.left + win.width * (dice.nextDouble() * 1.2) - 5 * u * life, y = win.top - 4 * u + (win.height + 8 * u) * life;
    rain
      ..moveTo(x, y)
      ..lineTo(x - .9 * u, y + (3 + 2 * dice.nextDouble()) * u);
  }, speed: 4);
  k.stroke(rain, const Color(0x80BCD4FF), u * .25);
  k.each(5, 15, (i, dice, life) {
    final x = win.left + win.width * (.08 + .84 * dice.nextDouble()) + .4 * u * sin(life * 20);
    final y = win.top + win.height * pow(life, 1.6);
    k.line(Offset(x, y - 2.4 * u * life), Offset(x, y), const Color(0x70DCE8FF), u * .3);
    k.disc(Offset(x, y), .55 * u, const Color(0xCCDCE8FF));
  });
  k.shade(const [Color(0x30FFFFFF), Color(0x00FFFFFF)], area: Rect.fromLTRB(win.left, win.top, win.left + 12 * u, win.bottom), begin: Alignment.topLeft, end: Alignment.bottomRight);
  k.canvas.restore();
  // Its frame and bars, lit warm from the room.
  final frame = Path()
    ..addRect(win.inflate(1.5 * u))
    ..addRect(win)
    ..fillType = PathFillType.evenOdd;
  k.fill(frame, wood);
  final bars = Path()
    ..addRect(Rect.fromLTRB(win.center.dx - .6 * u, win.top, win.center.dx + .6 * u, win.bottom))
    ..addRect(Rect.fromLTRB(win.left, win.top + win.height * .42 - .5 * u, win.right, win.top + win.height * .42 + .5 * u));
  k.fill(bars, wood);
  final warm = Path()
    ..moveTo(win.left - 1.5 * u, win.top - 1.5 * u)
    ..lineTo(win.left - 1.5 * u, win.bottom + 1.5 * u)
    ..moveTo(win.center.dx - .6 * u, win.top)
    ..lineTo(win.center.dx - .6 * u, win.bottom)
    ..moveTo(win.left, win.top + win.height * .42 + .5 * u)
    ..lineTo(win.right, win.top + win.height * .42 + .5 * u);
  k.stroke(warm, const Color(0xB0E8935A), u * .35);
  // The sill.
  final sill = Rect.fromLTRB(45 * u, 32.5 * u, 99 * u, 35.4 * u);
  k.canvas.drawRect(sill, k._fill..color = const Color(0xFF1A1430));
  k.canvas.drawRect(Rect.fromLTRB(sill.left, sill.top, sill.right, sill.top + 1.1 * u), k._fill..color = const Color(0xFF4A3654));
  k.line(sill.topLeft, sill.topRight, const Color(0xD0F0A060), u * .35);

  // A plant in a pot on the sill.
  final pot = Offset(55.5 * u, sill.top);
  final leaves = Path(), veins = Path();
  for (final (angle, length, phase) in const [(-2.5, 7.5, .0), (-2.0, 10.0, .2), (-1.55, 11.5, .5), (-1.1, 9.5, .7), (-.6, 7.0, .9)]) {
    final a = angle + .05 * k.wave(1, phase);
    leaves.addPath(_C1.petalPath(pot + Offset(0, -4.4 * u), a, length * u, 3.6 * u), Offset.zero);
    final tip = pot + Offset(0, -4.4 * u) + Offset.fromDirection(a, length * u * .8);
    veins
      ..moveTo(pot.dx, pot.dy - 4.4 * u)
      ..lineTo(tip.dx, tip.dy);
  }
  k.fill(leaves, const Color(0xFF1E4A48));
  k.stroke(veins, const Color(0xFF3C8070), u * .3);
  final potPath = Path()
    ..moveTo(pot.dx - 3.2 * u, pot.dy - 5 * u)
    ..lineTo(pot.dx + 3.2 * u, pot.dy - 5 * u)
    ..lineTo(pot.dx + 2.4 * u, pot.dy)
    ..lineTo(pot.dx - 2.4 * u, pot.dy)
    ..close();
  k.fill(potPath, const Color(0xFF8A4A44));
  k.canvas.drawRect(Rect.fromLTRB(pot.dx - 3.5 * u, pot.dy - 5.4 * u, pot.dx + 3.5 * u, pot.dy - 4 * u), k._fill..color = const Color(0xFFB8685A));
  k.line(Offset(pot.dx - 3.3 * u, pot.dy - 5.2 * u), Offset(pot.dx - 2.5 * u, pot.dy - .3 * u), const Color(0xFFF0A070), u * .35);

  // A plant hanging in the other corner, its vines trailing down.
  final basket = Offset(14 * u, 9.5 * u + .2 * u * k.wave(1));
  k.line(Offset(14 * u, -1 * u), basket + Offset(-4 * u, -3 * u), const Color(0xFF4A3E66), u * .3);
  k.line(Offset(14 * u, -1 * u), basket + Offset(4 * u, -3 * u), const Color(0xFF4A3E66), u * .3);
  final vines = Path(), vineLeaves = Path(), vineLight = Path();
  for (final (x, len, phase) in const [(-3.6, 9.0, .0), (-1.4, 6.5, .3), (1.0, 10.5, .55), (3.4, 7.5, .8)]) {
    var p = basket + Offset(x * u, -2.6 * u);
    vines.moveTo(p.dx, p.dy);
    for (var j = 1; j <= 5; j++) {
      final f = j / 5;
      final q = basket + Offset((x * (1 + .5 * f) + .9 * k.wave(1, phase + f * .3) * f) * u, (-2.6 + len * f) * u);
      vines.lineTo(q.dx, q.dy);
      final side = j.isEven ? 1.0 : -1.0;
      vineLeaves.addPath(_C1.petalPath(q, pi / 2 + side * .9, 2.8 * u, 1.9 * u), Offset.zero);
      vineLight.addPath(_C1.petalPath(q, pi / 2 + side * .9, 1.7 * u, .8 * u), Offset.zero);
      p = q;
    }
  }
  k.stroke(vines, const Color(0xFF1E4A48), u * .4);
  k.fill(vineLeaves, const Color(0xFF24605A));
  k.fill(vineLight, const Color(0xFF4C9C84));
  final hung = Path()
    ..moveTo(basket.dx - 4.6 * u, basket.dy - 3 * u)
    ..lineTo(basket.dx + 4.6 * u, basket.dy - 3 * u)
    ..quadraticBezierTo(basket.dx + 4 * u, basket.dy + 2.4 * u, basket.dx, basket.dy + 2.4 * u)
    ..quadraticBezierTo(basket.dx - 4 * u, basket.dy + 2.4 * u, basket.dx - 4.6 * u, basket.dy - 3 * u)
    ..close();
  k.fill(hung, const Color(0xFF6A4460));
  k.line(basket + Offset(-4.4 * u, -2.8 * u), basket + Offset(4.4 * u, -2.8 * u), const Color(0xFFC88C8C), u * .5);
  final sprout = Path();
  for (final a in const [-2.4, -1.9, -1.2, -.7]) {
    sprout.addPath(_C1.petalPath(basket + Offset(0, -2.8 * u), a + .05 * k.wave(1, a), 5.4 * u, 2.6 * u), Offset.zero);
  }
  k.fill(sprout, const Color(0xFF24605A));

  // The cat asleep on the sill: a loaf, breathing, its tail hanging over the edge.
  final cat = Offset(80 * u, sill.top), breath = .35 * u * k.wave(1);
  const fur = Color(0xFF0E0C22), lit = Color(0xFFE8935A);
  final sway = k.wave(1, .15);
  final tailA = cat + Offset(8.5 * u, -1.6 * u), tailD = cat + Offset((10.5 + 1.6 * sway) * u, 10.5 * u);
  final catTail = [for (var i = 0; i <= 12; i++) _c1CuteCurve(tailA, cat + Offset(13 * u, -1 * u), cat + Offset((11.5 - 1.5 * sway) * u, 6 * u), tailD, i / 12)];
  k.stroke(Path()..addPolygon(catTail, false), fur, 2.1 * u);
  k.stroke(Path()..addPolygon([for (final p in catTail.sublist(3)) p + Offset(-.7 * u, 0)], false), lit.withValues(alpha: .7), .3 * u);
  final body = Path()
    ..moveTo(cat.dx - 9 * u, cat.dy)
    ..cubicTo(cat.dx - 9.6 * u, cat.dy - 4 * u, cat.dx - 5 * u, cat.dy - 6.4 * u - breath, cat.dx + 1 * u, cat.dy - 6.8 * u - breath)
    ..cubicTo(cat.dx + 7 * u, cat.dy - 7 * u - breath, cat.dx + 10.4 * u, cat.dy - 4 * u, cat.dx + 10 * u, cat.dy)
    ..close();
  // Head resting on its paws at the left, ears up.
  final face = cat + Offset(-7.2 * u, -2.9 * u + breath * .3);
  final headPath = Path()
    ..addOval(Rect.fromCenter(center: face, width: 7.6 * u, height: 6 * u))
    ..moveTo(face.dx - 3.5 * u, face.dy - 1.2 * u)
    ..lineTo(face.dx - 3 * u, face.dy - 5.2 * u)
    ..lineTo(face.dx - .5 * u, face.dy - 2.8 * u)
    ..close()
    ..moveTo(face.dx + .3 * u, face.dy - 2.8 * u)
    ..lineTo(face.dx + 2.9 * u, face.dy - 5.3 * u)
    ..lineTo(face.dx + 3.5 * u, face.dy - 1.2 * u)
    ..close();
  k.fill(body, fur);
  k.fill(headPath, fur);
  // Lamp light along its back and ears.
  k.stroke(
    Path()
      ..moveTo(cat.dx - 2 * u, cat.dy - 6.3 * u - breath)
      ..cubicTo(cat.dx + 4 * u, cat.dy - 7.2 * u - breath, cat.dx + 9.4 * u, cat.dy - 5.6 * u, cat.dx + 9.9 * u, cat.dy - 1.5 * u)
      ..moveTo(face.dx - 3.2 * u, face.dy - 1.6 * u)
      ..lineTo(face.dx - 2.9 * u, face.dy - 4.8 * u)
      ..moveTo(face.dx + 2.9 * u, face.dy - 5 * u)
      ..lineTo(face.dx + 3.4 * u, face.dy - 1.6 * u),
    lit.withValues(alpha: .75),
    .3 * u,
  );
  // Closed eyes.
  for (final side in const [-1.0, 1.0]) {
    k.canvas.drawArc(Rect.fromCircle(center: face + Offset(side * 1.6 * u, .1 * u), radius: .8 * u), .3, pi - .6, false, k._pen..color = const Color(0xFF8C7AA8)..strokeWidth = .3 * u);
  }

  // The desk along the bottom, and what's on it.
  final desk = h - 6 * u;
  // The lamp's cone of light.
  final cone = Path()
    ..moveTo(lamp.dx - 1 * u, lamp.dy + 1 * u)
    ..lineTo(lamp.dx + 6 * u, lamp.dy - 1 * u)
    ..lineTo(lamp.dx + 46 * u, desk)
    ..lineTo(lamp.dx - 13 * u, desk)
    ..close();
  k.canvas.drawPath(cone, Paint()..shader = LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [amber.withValues(alpha: .34), amber.withValues(alpha: .05)]).createShader(Rect.fromLTRB(0, lamp.dy, k.w, desk)));
  _c1CuteHaze(k, Offset(lamp.dx + 14 * u, desk + .5 * u), 34 * u, 5 * u, const Color(0x90FFC070));
  k.canvas.drawRect(Rect.fromLTRB(0, desk, k.w, h), k._fill..color = const Color(0xFF120E24));
  k.shade(const [Color(0xC0C87840), Color(0x00C87840)], area: Rect.fromLTRB(0, desk, 70 * u, desk + 2.4 * u), begin: Alignment.centerLeft, end: Alignment.centerRight);
  k.line(Offset(0, desk), Offset(k.w, desk), const Color(0xB0F0A060), u * .35);
  // Books in a pile.
  for (final (x0, x1, y, color, edge) in const [(40.0, 60.0, 0.0, Color(0xFF2E5A66), Color(0xFF7CC0B8)), (42.0, 58.5, 3.4, Color(0xFF7A3450), Color(0xFFE08AA0)), (44.5, 61.0, 6.6, Color(0xFF8A6A30), Color(0xFFFFD08A))]) {
    final book = Rect.fromLTRB(x0 * u, desk - (y + 3.2) * u, x1 * u, desk - y * u - .2 * u);
    k.canvas.drawRRect(RRect.fromRectAndRadius(book, Radius.circular(.5 * u)), k._fill..color = color);
    k.canvas.drawRect(Rect.fromLTRB(book.right - 1.2 * u, book.top + .7 * u, book.right, book.bottom - .7 * u), k._fill..color = const Color(0xFFE8DCC8));
    k.line(book.topLeft + Offset(.6 * u, 0), book.topRight - Offset(1.6 * u, 0), edge, u * .3);
    k.canvas.drawRect(Rect.fromLTRB(book.left + 2.5 * u, book.top, book.left + 3.3 * u, book.bottom), k._fill..color = edge.withValues(alpha: .6));
  }
  // The lamp: a foot, a jointed arm, a shade tipped towards the desk.
  final foot = Offset(8 * u, desk), elbow = Offset(5.5 * u, h - 21 * u);
  k.canvas.drawRRect(RRect.fromLTRBR(foot.dx - 5 * u, desk - 1.6 * u, foot.dx + 5 * u, desk, Radius.circular(.8 * u)), k._fill..color = night);
  k.line(foot + Offset(0, -1.4 * u), elbow, night, 1.3 * u);
  k.line(elbow, lamp + Offset(-3 * u, -2.6 * u), night, 1.3 * u);
  k.line(foot + Offset(.6 * u, -1.4 * u), elbow + Offset(.6 * u, 0), const Color(0x99F0A060), .3 * u);
  k.disc(elbow, 1.2 * u, const Color(0xFF3A2E54));
  k.canvas.save();
  k.canvas.translate(lamp.dx, lamp.dy);
  k.canvas.rotate(-.5);
  final hood = Path()
    ..moveTo(-2.2 * u, -6 * u)
    ..lineTo(2.2 * u, -6 * u)
    ..lineTo(6.2 * u, 1 * u)
    ..lineTo(-6.2 * u, 1 * u)
    ..close();
  k.fill(hood, const Color(0xFF3E6A72));
  k.fill(
    Path()
      ..moveTo(0, -6 * u)
      ..lineTo(2.2 * u, -6 * u)
      ..lineTo(6.2 * u, 1 * u)
      ..lineTo(1.6 * u, 1 * u)
      ..close(),
    const Color(0xFF2A4A56),
  );
  k.canvas.drawOval(Rect.fromCenter(center: Offset(0, 1 * u), width: 12.4 * u, height: 2.6 * u), k._fill..color = const Color(0xFFFFE6B0));
  k.canvas.restore();
  k.glow(lamp + Offset(.6 * u, 1.2 * u), 13 * u, Color.fromRGBO(255, 200, 120, .62 + .05 * k.wave(3)));
  // The mug, with a heart on it.
  final mug = Offset(84 * u, desk);
  k.ring(mug + Offset(5.4 * u, -4.8 * u), 2.4 * u, const Color(0xFFE8DCC8), 1.2 * u);
  k.canvas.drawRRect(RRect.fromLTRBAndCorners(mug.dx - 5 * u, mug.dy - 9 * u, mug.dx + 5 * u, mug.dy, bottomLeft: Radius.circular(2.2 * u), bottomRight: Radius.circular(2.2 * u)), k._fill..color = const Color(0xFFF2E8D8));
  k.canvas.drawRRect(RRect.fromLTRBAndCorners(mug.dx + 1.6 * u, mug.dy - 9 * u, mug.dx + 5 * u, mug.dy, bottomRight: Radius.circular(2.2 * u)), k._fill..color = const Color(0xFFC8B4B8));
  k.canvas.drawOval(Rect.fromCenter(center: mug + Offset(0, -9 * u), width: 10 * u, height: 2.2 * u), k._fill..color = const Color(0xFF5A3628));
  k.fill(_C1.heartPath(mug + Offset(-1.2 * u, -4.4 * u), 3.4 * u), const Color(0xFFE8607C));
  // Steam, far side.
  _c1CuteSteam(k, mug + Offset(0, -10 * u), 3, 47, .22);
}

/// Wisps of steam rising from [from], curling as they go.
void _c1CuteSteam(_C1 k, Offset from, int count, int seed, double strength) {
  final u = k.u;
  k.each(count, seed, (i, dice, life) {
    final x0 = from.dx + (dice.nextDouble() - .5) * 5 * u, side = i.isEven ? 1.0 : -1.0;
    final points = <Offset>[];
    final turn = dice.nextDouble();
    for (var j = 0; j <= 18; j++) {
      final f = j / 18, y = from.dy - (life * 14 + f * 11) * u;
      points.add(Offset(x0 + side * 1.5 * u * sin(2 * pi * (f * .7 + life * .8 + turn)) * (.4 + life), y));
    }
    k.fill(_c1CuteStrip(points, (f) => (1 + 1.6 * life) * u * sin(pi * f)), Color.fromRGBO(255, 240, 228, strength * sin(pi * life)));
  });
}

void _c1CuteLofiFront(_C1 k) {
  final u = k.u, h = k.h;
  _c1CuteSteam(k, Offset(84 * u, h - 16 * u), 2, 48, .42);
  // Dust drifting through the lamp's light.
  final dust = Path();
  k.each(14, 33, (i, dice, life) {
    final x = (6 + 46 * dice.nextDouble()) * u + 4 * u * sin(2 * pi * (life + dice.nextDouble()));
    final y = h - (8 + 24 * dice.nextDouble()) * u + 3 * u * cos(2 * pi * (life + dice.nextDouble()));
    dust.addOval(Rect.fromCircle(center: Offset(x, y), radius: (.25 + .3 * dice.nextDouble()) * u * sin(pi * life)));
  });
  k.fill(dust, const Color(0xD9FFE0A8));
}

// ---- Deep ocean ----
// Calm: three manta rays gliding in formation over the banner, seen from below (pale bellies, dark backs, wings
// slowly beating), sunbeams slanting down through blue water, a shoal of small fish wheeling together behind the
// words, and far below a sunken stone arch with softly glowing sea plants at its feet. In front: a slow stream of
// bubbles up the right edge, specks of plankton, and the shadow of one small manta crossing.

/// The outline of a manta ray seen from below, its nose to the top: [l] from its middle to a wing tip when the
/// wings are flat, the tips swung by [beat] (-1 to 1). [g] shrinks it (the pale belly inside the dark rim).
Path _c1CuteMantaPath(double l, double beat, [double g = 1]) {
  final s = l * g, tx = s * (1.02 - .15 * beat * beat), ty = s * (.1 + .2 * beat);
  return Path()
    ..moveTo(0, -.42 * s)
    ..quadraticBezierTo(.1 * s, -.43 * s, .17 * s, -.37 * s)
    ..cubicTo(.52 * s, -.5 * s, .84 * tx, ty - .3 * s, tx, ty)
    ..cubicTo(.66 * tx, ty + .02 * s, .3 * s, .08 * s, .09 * s, .44 * s)
    ..lineTo(-.09 * s, .44 * s)
    ..cubicTo(-.3 * s, .08 * s, -.66 * tx, ty + .02 * s, -tx, ty)
    ..cubicTo(-.84 * tx, ty - .3 * s, -.52 * s, -.5 * s, -.17 * s, -.37 * s)
    ..quadraticBezierTo(-.1 * s, -.43 * s, 0, -.42 * s)
    ..close();
}

/// A manta ray at [c] gliding towards [heading], its wings beating slowly ([phase] shifts the beat). [shadow]: only
/// its shape, in that colour.
void _c1CuteManta(_C1 k, Offset c, double l, double heading, double phase, {Color? shadow}) {
  final canvas = k.canvas, beat = k.wave(2, phase);
  canvas.save();
  canvas.translate(c.dx, c.dy);
  canvas.rotate(heading + pi / 2);
  final shape = _c1CuteMantaPath(l, beat);
  final tail = _c1CuteStrip([for (var i = 0; i <= 6; i++) Offset(l * .08 * sin(2 * pi * (k.t * 2 + phase) - i * .7) * i / 6, l * (.42 + .8 * i / 6))], (f) => l * (.065 * (1 - f) + .012));
  // The two fins at its mouth, curling in.
  final horns = Path();
  for (final side in const [-1.0, 1.0]) {
    horns.addPath(_C1.petalPath(Offset(side * .15 * l, -.35 * l), -pi / 2 - side * (.3 + .12 * beat), .22 * l, .11 * l), Offset.zero);
  }
  if (shadow != null) {
    k.fill(shape..addPath(tail, Offset.zero)..addPath(horns, Offset.zero), shadow);
    canvas.restore();
    return;
  }
  const back = Color(0xFF0C2E4E), belly = Color(0xFFE8F7FB), mark = Color(0xFF7FA9C0);
  k.fill(tail, back);
  k.fill(horns, back);
  k.fill(shape, back);
  final under = _c1CuteMantaPath(l, beat, .87);
  k.fill(under, belly);
  canvas.save();
  canvas.clipPath(under);
  // Darker towards the wing tips and along the trailing edges, as the wings curve away.
  final tx = l * .87 * (1.02 - .15 * beat * beat), ty = l * .87 * (.1 + .2 * beat);
  final tips = Path();
  for (final side in const [-1.0, 1.0]) {
    final tip = Offset(side * tx, ty);
    tips.addPath(_C1.petalPath(tip + Offset(side * .1 * l, 0), atan2(-ty + .1 * l, -side * tx), .62 * l, .3 * l), Offset.zero);
  }
  k.fill(tips, const Color(0xFFB4D4E2));
  k.fill(
    Path()
      ..moveTo(-tx, ty + .05 * l)
      ..cubicTo(-.6 * tx, ty - .12 * l, -.3 * l, -.06 * l, 0, .3 * l)
      ..cubicTo(.3 * l, -.06 * l, .6 * tx, ty - .12 * l, tx, ty + .05 * l)
      ..lineTo(tx, l)
      ..lineTo(-tx, l)
      ..close(),
    const Color(0xFFC6E2EC),
  );
  canvas.restore();
  // Gill slits, its mouth, a few spots.
  final gills = Path();
  for (final side in const [-1.0, 1.0]) {
    for (var i = 0; i < 4; i++) {
      final y = (-.17 + i * .07) * l;
      gills
        ..moveTo(side * .06 * l, y + .012 * l)
        ..quadraticBezierTo(side * .1 * l, y - .012 * l, side * (.165 - i * .016) * l, y - .006 * l);
    }
  }
  k.stroke(gills, mark, l * .02);
  canvas.drawOval(Rect.fromCenter(center: Offset(0, -.345 * l), width: .21 * l, height: .05 * l), k._fill..color = back);
  final spots = Path();
  for (final (x, y, r) in const [(.0, .1, .028), (-.07, .2, .02), (.08, .22, .024), (.02, .31, .016)]) {
    spots.addOval(Rect.fromCircle(center: Offset(x * l, y * l), radius: r * l));
  }
  k.fill(spots, mark);
  canvas.restore();
}

/// A tuft of sea plants growing from [root]: thin stalks that sway, each with a bulb of light on its tip. The
/// stalks go to [stems], the bulbs to [bulbs].
void _c1CuteSeaLights(_C1 k, Path stems, Path bulbs, Offset root, double height, int count, int seed) {
  final random = Random(seed);
  for (var i = 0; i < count; i++) {
    final fan = (i - (count - 1) / 2) / max(1, count - 1), tall = height * (.55 + .45 * random.nextDouble());
    final phase = random.nextDouble();
    final sway = (.12 * k.wave(1, phase) + .05 * k.wave(2, phase * 3)) * tall;
    final tip = root + Offset(fan * height * .9 + sway, -tall);
    stems
      ..moveTo(root.dx + fan * 1.2 * k.u, root.dy)
      ..quadraticBezierTo(root.dx + fan * height * .3, root.dy - tall * .6, tip.dx, tip.dy);
    bulbs.addOval(Rect.fromCircle(center: tip, radius: (.75 + .5 * random.nextDouble()) * k.u * (.85 + .15 * k.wave(2, phase))));
  }
}

void _c1CuteDeepocean(_C1 k) {
  final u = k.u, h = k.h;
  // The water: bright where the sun comes in at the top.
  _c1CuteSky(k, const [Color(0xE038B0D0), Color(0xD01C82B4), Color(0xA00E5C94)], reach: 66);
  // Sunbeams slanting down, each swaying a little: the wide ones are the water's, the two thin ones the rays swim
  // through.
  Path beams(List<(double, double, double)> of) {
    final path = Path();
    for (final (x, wide, phase) in of) {
      final lean = (16 + 5 * k.wave(1, phase)) * u, spread = wide * u * (1 + .15 * k.wave(2, phase));
      path.addPolygon([Offset(x * u, -2 * u), Offset(x * u + spread * .6, -2 * u), Offset(x * u + spread * 1.8 + lean * 2.2, 100 * u), Offset(x * u - spread * .2 + lean * 2.2, 100 * u)], true);
    }
    return path;
  }

  final sun = Paint()
    ..shader = LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: const [Color(0x5CD8FCFF), Color(0x26A8ECFF), Color(0x00A8ECFF)], stops: const [0, .42, 1]).createShader(Rect.fromLTRB(0, 0, k.w, 100 * u));
  k.backdrop(() => k.canvas.drawPath(beams(const [(8.0, 9.0, .0), (27.0, 15.0, .3), (62.0, 18.0, .8), (86.0, 10.0, .15)]), sun));
  k.canvas.drawPath(beams(const [(46.0, 5.0, .55), (70.0, 4.0, .05)]), sun..color = const Color(0xB0FFFFFF));

  // Marine snow, far off.
  final snow = Path();
  k.each(22, 12, (i, dice, life) {
    final at = Offset(k.w * dice.nextDouble() + 3 * u * sin(2 * pi * (life + dice.nextDouble())), h * ((dice.nextDouble() + life * .25) % 1));
    snow.addOval(Rect.fromCircle(center: at, radius: (.18 + .25 * dice.nextDouble()) * u * sin(pi * life)));
  });
  k.backdrop(() => k.fill(snow, const Color(0x70BFF4FF)));

  // The shoal: every fish keeps its place in it, a moment behind the one ahead, so it bends as it turns.
  final fish = Path(), glint = Path();
  final shoal = Random(5);
  Offset lead(double t) => Offset(k.w * (.5 + .34 * sin(2 * pi * t)), h * .56 + 8 * u * sin(4 * pi * t + .6));
  for (var i = 0; i < 26; i++) {
    final behind = shoal.nextDouble() * .05, off = Offset((shoal.nextDouble() - .5) * 20 * u, (shoal.nextDouble() - .5) * 13 * u);
    final p = lead(k.t - behind) + off, q = lead(k.t - behind + .004);
    final a = atan2(q.dy - (p.dy - off.dy), q.dx - (p.dx - off.dx));
    final size = (2.3 + 1.1 * shoal.nextDouble()) * u;
    final d = Offset.fromDirection(a);
    fish.addPath(_C1.petalPath(p - d * (size * .5), a, size, size * .42), Offset.zero);
    final back = p - d * (size * .45), n = Offset(-d.dy, d.dx);
    fish.addPolygon([back, back - d * (size * .42) + n * (size * .26), back - d * (size * .42) - n * (size * .26)], true);
    glint.addPath(_C1.petalPath(p - d * (size * .3) - Offset(0, size * .05), a, size * .6, size * .14), Offset.zero);
  }
  k.fill(fish, const Color(0x8A3C9CB8));
  k.fill(glint, Color.fromRGBO(190, 244, 255, .35 + .2 * k.wave(2)));

  // The sea floor far below, and the sunken arch standing on it.
  k.shade(const [Color(0x00020C1A), Color(0xD0020C1A)], area: Rect.fromLTRB(0, h - 44 * u, k.w, h));
  k.fill(k.ridgePath(h - 5 * u, 6 * u, 14), const Color(0xFF082A3C));
  final s = min(u, h / 132), base = Offset(60 * u, h - 4 * u);
  Offset spot(double x, double y) => base + Offset(x * s, -y * s);
  const stone = Color(0xFF14425C), dark = Color(0xFF0A2638), lit = Color(0xFF3E8AA4);
  final ring = Rect.fromCircle(center: spot(0, 17), radius: 15.5 * s);
  final thick = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 7 * s
    ..color = stone;
  // The arch itself, a stone missing near its top.
  for (final (from, sweep) in const [(pi, 1.78), (2 * pi - .92, .92)]) {
    k.canvas.drawArc(ring, from, sweep, false, thick);
    k.canvas.drawArc(ring.inflate(3.5 * s), from, sweep, false, k._pen..color = lit..strokeWidth = .8 * s);
    k.canvas.drawArc(ring.deflate(3.5 * s), from, sweep, false, k._pen..color = dark..strokeWidth = 1.1 * s);
  }
  final joints = Path(), blocks = Path();
  for (var i = 1; i < 9; i++) {
    final a = pi + i * pi / 9;
    if (a > pi + 1.78 && a < 2 * pi - .92) continue;
    final from = spot(0, 17) + Offset.fromDirection(a, 12.2 * s), to = spot(0, 17) + Offset.fromDirection(a, 18.8 * s);
    joints
      ..moveTo(from.dx, from.dy)
      ..lineTo(to.dx, to.dy);
  }
  // Its two pillars, a capstone on each, and a block that fell.
  for (final side in const [-1.0, 1.0]) {
    blocks
      ..addRect(Rect.fromPoints(spot(side * 12, 0), spot(side * 19, 17)))
      ..addRRect(RRect.fromRectAndRadius(Rect.fromPoints(spot(side * 11, 16), spot(side * 20, 18.6)), Radius.circular(.5 * s)));
    for (var y = 4.0; y < 16; y += 4) {
      joints
        ..moveTo(spot(side * 12, y).dx, spot(0, y).dy)
        ..lineTo(spot(side * 19, y).dx, spot(0, y).dy);
    }
  }
  blocks.addPolygon([spot(27, 0), spot(33.5, .8), spot(32.8, 5.2), spot(26.4, 4.4)], true);
  k.fill(blocks, stone);
  k.stroke(joints, dark, .45 * s);
  final edges = Path();
  for (final side in const [-1.0, 1.0]) {
    edges
      ..moveTo(spot(side * 11, 18.6).dx, spot(0, 18.6).dy)
      ..lineTo(spot(side * 20, 18.6).dx, spot(0, 18.6).dy)
      ..moveTo(spot(side * 15.5 - 3.5, 0).dx, spot(0, 0).dy)
      ..lineTo(spot(side * 15.5 - 3.5, 16).dx, spot(0, 16).dy);
  }
  edges
    ..moveTo(spot(26.4, 4.4).dx, spot(26.4, 4.4).dy)
    ..lineTo(spot(32.8, 5.2).dx, spot(32.8, 5.2).dy);
  k.stroke(edges, lit, .7 * s);

  // Sea plants with lights on their tips, at its feet and one tuft on top of it.
  for (final (x, y, tall, count, seed, color) in const [
    (-23.0, .0, 10.0, 6, 3, Color(0xFF8CFFE4)),
    (9.0, .0, 7.0, 5, 8, Color(0xFFD2B8FF)),
    (23.5, .0, 9.0, 5, 11, Color(0xFF8CFFE4)),
    (-15.0, 18.6, 5.0, 4, 17, Color(0xFFD2B8FF)),
    (-41.0, 1.0, 6.0, 4, 23, Color(0xFFD2B8FF)),
  ]) {
    final stems = Path(), bulbs = Path();
    _c1CuteSeaLights(k, stems, bulbs, spot(x, y), tall * s, count, seed);
    _c1CuteHaze(k, spot(x, y + tall * .7), tall * 1.5 * s, tall * s, color.withValues(alpha: .3 + .08 * k.wave(1, seed * .13)));
    k.stroke(stems, const Color(0xFF1E7C78), .45 * s);
    k.fill(bulbs, color);
  }
  k.fill(k.ridgePath(h + 1 * u, 5 * u, 31), const Color(0xFF020C16));

  // The rays: one leading, two behind it on either side, all drifting together.
  const heading = -pi + .5;
  final ahead = Offset.fromDirection(heading), across = Offset(-ahead.dy, ahead.dx);
  final glide = Offset(65 * u, 13.5 * u) + Offset(2.2 * u * k.wave(1, .1), 1.1 * u * k.wave(1, .35));
  _c1CuteManta(k, glide - ahead * (15.5 * u) + across * (9.5 * u) + Offset(.8 * u * k.wave(1, .6), 0), 8.2 * u, heading + .06 + .03 * k.wave(1, .7), .35);
  _c1CuteManta(k, glide - ahead * (18 * u) - across * (9.5 * u) + Offset(0, .8 * u * k.wave(1, .2)), 9.4 * u, heading - .05 + .03 * k.wave(1, .4), .7);
  _c1CuteManta(k, glide, 14.5 * u, heading + .03 * k.wave(1, .2), .0);
}

void _c1CuteDeepoceanFront(_C1 k) {
  final u = k.u, h = k.h;
  // The shadow of a small ray crossing between us and the card.
  final cross = k.loop(1, .55);
  _c1CuteManta(k, Offset(k.w * (1.16 - 1.32 * cross), h * (.74 - .2 * cross) + 2 * u * sin(4 * pi * cross)), 9 * u, -pi + .16, .2, shadow: const Color(0x7A031424));
  // A slow stream of bubbles wobbling up the right edge.
  final rings = Path(), shine = Path();
  k.each(12, 3, (i, dice, life) {
    final x = (87 + 9 * dice.nextDouble()) * u + 1.8 * u * sin(2 * pi * (life * 3 + dice.nextDouble()));
    final r = (.7 + 1.4 * dice.nextDouble()) * u * (.6 + .4 * life) * min(1.0, (1 - life) * 6);
    final at = Offset(x, h * (1.04 - .86 * life));
    rings.addOval(Rect.fromCircle(center: at, radius: r));
    shine.addArc(Rect.fromCircle(center: at, radius: r * .6), pi * 1.05, pi * .4);
  });
  k.fill(rings, const Color(0x2ED8FCFF));
  k.stroke(rings, const Color(0xD0D8FCFF), u * .3);
  k.stroke(shine, const Color(0xFFFFFFFF), u * .32);
  // Plankton: specks of light that glow and dim.
  final specks = Path();
  k.each(14, 44, (i, dice, life) {
    final at = Offset(k.w * dice.nextDouble() + 4 * u * sin(2 * pi * (life + dice.nextDouble())), h * (.3 + .7 * dice.nextDouble()) - 6 * u * life);
    specks.addOval(Rect.fromCircle(center: at, radius: (.3 + .35 * dice.nextDouble()) * u * sin(pi * life)));
  });
  k.fill(specks, const Color(0xE6A8FFF0));
}

// ---- Misty forest ----
// Calm: a pale sun in the mist over the banner with a stag standing against it on a far ridge (he lifts his head from
// grazing, looks round, lowers it again), rows of pines fading into fog, light falling between them, fog drifting
// through. In front: a few fireflies and a pine needle or two falling.

/// Adds a pine standing on [base] to [path]: [height] tall, [width] across its lowest boughs, in [tiers] drooping
/// tiers, leaning a little by [lean].
void _c1CutePine(Path path, Offset base, double height, double width, {int tiers = 6, double lean = 0}) {
  final top = base + Offset(lean * height * .1, -height);
  final right = <Offset>[], left = <Offset>[];
  for (var i = 1; i <= tiers; i++) {
    final f = i / tiers;
    final y = top.dy + height * .9 * f, half = width / 2 * (.16 + .84 * f) * (i.isEven ? 1 : .9);
    final cx = base.dx + lean * height * .1 * (1 - f);
    right
      ..add(Offset(cx + half, y + height * .035))
      ..add(Offset(cx + half * .46, y - height * .012));
    left
      ..add(Offset(cx - half * .95, y + height * .04))
      ..add(Offset(cx - half * .42, y - height * .01));
  }
  path.moveTo(top.dx, top.dy);
  for (final p in right) {
    path.lineTo(p.dx, p.dy);
  }
  path
    ..lineTo(base.dx + width * .05, base.dy - height * .1)
    ..lineTo(base.dx + width * .05, base.dy)
    ..lineTo(base.dx - width * .05, base.dy)
    ..lineTo(base.dx - width * .05, base.dy - height * .1);
  for (final p in left.reversed) {
    path.lineTo(p.dx, p.dy);
  }
  path.close();
}

/// A row of pines along [y] across the card, the same every frame for the same [seed]: about [height] tall, [gap]
/// apart, taller towards the card's sides by [sides]. [shift] slides the row sideways.
Path _c1CutePines(_C1 k, double y, double height, double gap, int seed, {double sides = 0, double shift = 0}) {
  final random = Random(seed);
  final path = Path();
  for (var x = -gap; x < k.w + gap; x += gap * (.7 + .6 * random.nextDouble())) {
    final edge = ((x / k.w - .5).abs() * 2).clamp(0.0, 1.0);
    final tall = height * (.7 + .5 * random.nextDouble()) * (1 + sides * edge * edge);
    _c1CutePine(path, Offset(x + shift, y + random.nextDouble() * height * .08), tall, tall * (.4 + .1 * random.nextDouble()), tiers: 5 + random.nextInt(3), lean: random.nextDouble() - .5);
  }
  return path;
}

/// A stag standing on [feet], facing left, [s] long in the body, its head raised by [up] (0 grazing, 1 high).
void _c1CuteStag(_C1 k, Offset feet, double s, double up, Color color, {double ear = 0}) {
  final path = Path(), limbs = Path(), parts = Path();
  Offset at(double x, double y) => feet + Offset(x * s, y * s);
  // Body: deep in the chest, lighter behind.
  path
    ..moveTo(at(-.5, -.86).dx, at(-.5, -.86).dy)
    ..cubicTo(at(-.2, -.98).dx, at(-.2, -.98).dy, at(.3, -.96).dx, at(.3, -.96).dy, at(.52, -.84).dx, at(.52, -.84).dy)
    ..cubicTo(at(.6, -.7).dx, at(.6, -.7).dy, at(.52, -.56).dx, at(.52, -.56).dy, at(.36, -.54).dx, at(.36, -.54).dy)
    ..cubicTo(at(.1, -.5).dx, at(.1, -.5).dy, at(-.2, -.46).dx, at(-.2, -.46).dy, at(-.44, -.5).dx, at(-.44, -.5).dy)
    ..cubicTo(at(-.6, -.56).dx, at(-.6, -.56).dy, at(-.62, -.78).dx, at(-.62, -.78).dy, at(-.5, -.86).dx, at(-.5, -.86).dy)
    ..close();
  // Legs: slim, the hind ones bent at the hock.
  void leg(List<(double, double)> joints, double thick) {
    final points = [for (final (x, y) in joints) at(x, y)];
    limbs.addPath(_c1CuteStrip(points, (f) => thick * s * (1 - .55 * f)), Offset.zero);
  }

  leg(const [(-.42, -.56), (-.43, -.28), (-.41, 0)], .1);
  leg(const [(-.3, -.54), (-.27, -.28), (-.3, 0)], .09);
  leg(const [(.4, -.62), (.5, -.34), (.43, -.2), (.45, 0)], .13);
  leg(const [(.3, -.6), (.36, -.34), (.3, -.2), (.31, 0)], .11);
  // A short tail.
  parts.addPath(_C1.petalPath(at(.54, -.82), .9, .16 * s, .09 * s), Offset.zero);
  // Neck and head: down to the grass, or up and alert.
  final shoulder = at(-.46, -.78);
  final a = pi + .62 - 1.5 * up;
  final head = shoulder + Offset.fromDirection(a, .46 * s);
  k.fill(_c1CuteStrip([shoulder + Offset(.06 * s, .04 * s), Offset.lerp(shoulder, head, .5)! + Offset(0, -.02 * s * up), head], (f) => (.3 - .17 * f) * s), color);
  final face = a - .9 + 1.25 * up;
  parts.addPath(_C1.petalPath(head + Offset.fromDirection(face, -.06 * s), face, .34 * s, .17 * s), Offset.zero);
  parts.addPath(_C1.petalPath(head, face + pi - .9 + ear, .17 * s, .08 * s), Offset.zero);
  k.fill(path, color);
  k.fill(limbs, color);
  k.fill(parts, color);
  // Antlers: two beams sweeping back, each with tines.
  final antlers = Path();
  for (final (lean, size) in const [(.0, 1.0), (.3, .88)]) {
    final back = face + pi - .95 + lean * .5;
    final root = head + Offset.fromDirection(face + pi / 2 + .2, -.02 * s);
    final m1 = root + Offset.fromDirection(back - .5, .2 * s * size), m2 = m1 + Offset.fromDirection(back - .1, .2 * s * size), tip = m2 + Offset.fromDirection(back + .45, .16 * s * size);
    antlers
      ..moveTo(root.dx, root.dy)
      ..quadraticBezierTo(m1.dx, m1.dy, m2.dx, m2.dy)
      ..lineTo(tip.dx, tip.dy);
    for (final (from, turn, len) in [(m1, -1.3, .13), (m2, -1.0, .15), (Offset.lerp(root, m1, .5)!, -1.6, .1)]) {
      final t = from + Offset.fromDirection(back + turn, len * s * size);
      antlers
        ..moveTo(from.dx, from.dy)
        ..lineTo(t.dx, t.dy);
    }
  }
  k.stroke(antlers, color, .045 * s);
}

void _c1CuteMistforest(_C1 k) {
  final u = k.u, h = k.h;
  const mist = Color(0xFFBFE0D0);
  // The sky: pale mist, a low sun in it.
  _c1CuteSky(k, const [Color(0xE08CB8A8), Color(0xD06A9C8C), Color(0x903C6C60)], reach: 52);
  final sun = Offset(71 * u, 14.5 * u);
  k.glow(sun, 38 * u, const Color(0x70F0F4C0));
  k.glow(sun, 20 * u, const Color(0x90FFFCDC));
  // A darker ring of mist round it, so that it shows on a light banner as well.
  k.disc(sun, 9.9 * u, const Color(0x8CA9C49A));
  k.disc(sun, 9.1 * u, const Color(0xFFDDE8B4));
  k.disc(sun, 8.2 * u, const Color(0xFFFFFDEC));

  // Light falling through the trees from the sun.
  final shafts = Path();
  for (final (a, wide, phase) in const [(2.2, .1, .0), (2.55, .07, .3), (1.86, .09, .6), (1.5, .06, .85), (2.9, .06, .45)]) {
    final dir = a + .03 * k.wave(1, phase), half = wide * (.8 + .2 * k.wave(2, phase));
    shafts.addPolygon([sun + Offset.fromDirection(dir, 9 * u), sun + Offset.fromDirection(dir - half, 150 * u), sun + Offset.fromDirection(dir + half, 150 * u)], true);
  }
  k.backdrop(() => k.canvas.drawPath(shafts, Paint()..shader = RadialGradient(colors: const [Color(0x50FBFFD0), Color(0x1EE8F8C0), Color(0x00E8F8C0)], stops: const [0, .45, 1]).createShader(Rect.fromCircle(center: sun, radius: 120 * u))));

  // The far ridges, each a little darker and nearer, sliding against each other as if we swayed.
  final sway = k.wave(1);
  const farthest = Color(0xFF86B4A2);
  k.canvas.drawPath(k.ridgePath(27 * u, 6 * u, 3, shift: .002 * sway), Paint()..shader = LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [farthest, farthest, farthest.withValues(alpha: 0)], stops: const [0, .4, 1]).createShader(Rect.fromLTRB(0, 20 * u, k.w, 44 * u)));
  k.fill(_c1CutePines(k, 25 * u, 6 * u, 4.5 * u, 4, shift: .3 * u * sway), const Color(0xFF86B4A2));
  k.backdrop(() => _c1CuteFog(k, 27 * u, 12 * u, 0, mist.withValues(alpha: .4)));
  // The stag's ridge: a knoll under the sun.
  final knoll = Offset((70 + .6 * sway) * u, 27.2 * u);
  final ridge = Path()
    ..moveTo(-2 * u, 34 * u)
    ..cubicTo(30 * u, 30 * u, knoll.dx - 22 * u, knoll.dy + 1 * u, knoll.dx - 8 * u, knoll.dy + .2 * u)
    ..cubicTo(knoll.dx + 6 * u, knoll.dy - 1 * u, knoll.dx + 16 * u, knoll.dy + 3 * u, 102 * u, 30 * u)
    ..lineTo(102 * u, 60 * u)
    ..lineTo(-2 * u, 60 * u)
    ..close();
  const far = Color(0xFF4E7E70);
  k.canvas.drawPath(ridge, Paint()..shader = LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [far, far, far.withValues(alpha: 0)], stops: const [0, .3, 1]).createShader(Rect.fromLTRB(0, 26 * u, k.w, 56 * u)));
  final copse = Path();
  for (final (x, tall) in const [(40.0, 9.0), (45.5, 12.0), (50.0, 8.0), (89.0, 11.0), (94.0, 14.0), (99.0, 10.0), (4.0, 9.0), (36.0, 6.0)]) {
    _c1CutePine(copse, Offset((x + .6 * sway) * u, (30.5 + (x > 60 ? -.6 : .6)) * u), tall * u, tall * u * .44);
  }
  k.fill(copse, far);
  // The stag: grazing, then head up and listening, then down again.
  final beat = k.t;
  double ease(double x) => x * x * (3 - 2 * x);
  final lift = beat < .18 ? 0.0 : beat < .3 ? ease((beat - .18) / .12) : beat < .8 ? 1.0 : beat < .94 ? 1 - ease((beat - .8) / .14) : 0.0;
  final graze = .08 + .035 * sin(2 * pi * beat * 10);
  final up = graze + (1 - graze) * lift * (1 - .04 * sin(2 * pi * (beat - .3) * 4));
  final ear = beat > .34 && beat < .74 ? .5 * pow(sin(2 * pi * (beat - .34) * 5).abs(), 8).toDouble() : 0.0;
  _c1CuteStag(k, knoll + Offset(1.5 * u, .3 * u), 11.5 * u, up, const Color(0xFF16332C), ear: ear);
  // Tufts of grass on the knoll.
  final grass = Path();
  for (var i = 0; i < 9; i++) {
    final x = knoll.dx + (-9 + i * 2.4) * u;
    grass.addPath(_C1.petalPath(Offset(x, knoll.dy + .8 * u + (i - 4).abs() * .12 * u), -pi / 2 + (i.isEven ? .3 : -.25) + .1 * k.wave(2, i * .13), 1.8 * u, .7 * u), Offset.zero);
  }
  k.fill(grass, const Color(0xFF2A5448));
  k.backdrop(() => _c1CuteFog(k, 35 * u, 11 * u, .4, mist.withValues(alpha: .38)));

  // Pines behind the words: dim rows going back into the fog.
  k.fill(_c1CutePines(k, h * .5 + 16 * u, 26 * u, 13 * u, 9, shift: 1 * u * sway), const Color(0x4A2C5A4E));
  _c1CuteFog(k, h * .5 + 12 * u, 12 * u, .7, mist.withValues(alpha: .07));
  k.fill(_c1CutePines(k, h + 2 * u, 30 * u, 12 * u, 13, sides: .5, shift: 1.6 * u * sway), const Color(0xFF1E4A3E));
  _c1CuteFog(k, h - 9 * u, 22 * u, .15, mist.withValues(alpha: .3));
  // The nearest: tall at the card's sides, low in the middle.
  k.fill(_c1CutePines(k, h + 3 * u, 20 * u, 15 * u, 21, sides: 1.9, shift: 2.6 * u * sway), const Color(0xFF07130F));
  k.fill(k.ridgePath(h + 1 * u, 5 * u, 6), const Color(0xFF050D0B));
  _c1CuteFog(k, h - 2 * u, 9 * u, .55, mist.withValues(alpha: .16));
}

/// A band of fog along [y], [thick] deep, drifting to the right for ever: the same three banks, one taking the
/// next one's place each loop.
void _c1CuteFog(_C1 k, double y, double thick, double phase, Color color) {
  final gap = k.w * .7;
  for (var i = -1; i < 2; i++) {
    final x = gap * (i + (k.t + phase) % 1) + k.w * .15;
    _c1CuteHaze(k, Offset(x, y + thick * .12 * sin(2 * pi * x / gap)), gap * .62, thick / 2, color);
  }
}

void _c1CuteMistforestFront(_C1 k) {
  final u = k.u, h = k.h;
  // Fireflies wandering near the edges, glowing and dimming.
  k.each(7, 19, (i, dice, life) {
    final cx = (i.isEven ? 4 + 14 * dice.nextDouble() : 82 + 14 * dice.nextDouble()) * u, cy = h * (.42 + .52 * dice.nextDouble());
    final at = Offset(cx + 4 * u * sin(2 * pi * (life + dice.nextDouble())), cy + 3 * u * sin(2 * pi * (life * 2 + dice.nextDouble())));
    final lit = pow(sin(pi * life), 2).toDouble();
    k.glow(at, 4.2 * u, Color.fromRGBO(220, 255, 130, .7 * lit));
    k.disc(at, .55 * u, Color.fromRGBO(250, 255, 200, lit));
  });
  // A pine needle or two, turning as they fall.
  k.each(3, 58, (i, dice, life) {
    final at = Offset(k.w * (.12 + .76 * dice.nextDouble()) + 6 * u * sin(2 * pi * (life * 2 + dice.nextDouble())), h * (life * 1.1 - .05));
    final a = 2 * pi * (life * 2 + dice.nextDouble()), d = Offset.fromDirection(a, 2.4 * u);
    k.line(at - d, at + d, const Color(0xE65A8A5C), u * .45);
    k.line(at - d, at - d + Offset.fromDirection(a + .5, 3.6 * u), const Color(0xE67CA870), u * .4);
  });
}
