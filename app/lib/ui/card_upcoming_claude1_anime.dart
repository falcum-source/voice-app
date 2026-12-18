part of 'card_styles.dart';

// Batch claude-1 (private, see card_upcoming_claude1.dart): anime effects.

const _c1AnimeStyles = <CardStyle>[
  CardStyle('claude1-cursed-aura', 'Cursed aura', colors: [Color(0xFF141A3A), Color(0xFF0A0D22), Color(0xFF04050E)], decor: CardDecor.cursedaura),
  CardStyle('claude1-crimson-slash', 'Crimson slash', colors: [Color(0xFF2A0C12), Color(0xFF14070C), Color(0xFF060305)], decor: CardDecor.crimsonslash),
  CardStyle('claude1-thunder-break', 'Thunder break', colors: [Color(0xFF1A2148), Color(0xFF0C1028), Color(0xFF04050F)], decor: CardDecor.thunderbreak),
  CardStyle('claude1-impact-frame', 'Impact frame', colors: [Color(0xFF1E1E24), Color(0xFF101014), Color(0xFF050507)], decor: CardDecor.impactframe),
  CardStyle('claude1-fire-wave', 'Fire wave', colors: [Color(0xFF3A1408), Color(0xFF1E0A08), Color(0xFF0A0405)], decor: CardDecor.firewave),
  CardStyle('claude1-void-shatter', 'Void shatter', colors: [Color(0xFF1B1140), Color(0xFF0D0A26), Color(0xFF04030D)], decor: CardDecor.voidshatter),
  CardStyle('claude1-spirit-burst', 'Spirit burst', colors: [Color(0xFF3A2A0C), Color(0xFF1C1408), Color(0xFF090604)], decor: CardDecor.spiritburst),
  CardStyle('claude1-wind-cutter', 'Wind cutter', colors: [Color(0xFF0E3A38), Color(0xFF072224), Color(0xFF030D10)], decor: CardDecor.windcutter),
  CardStyle('claude1-event-horizon', 'Event horizon', colors: [Color(0xFF14102A), Color(0xFF0A0818), Color(0xFF030208)], decor: CardDecor.eventhorizon),
];

const _c1AnimeEffects = <CardDecor, _C1Effect>{
  CardDecor.cursedaura: _C1Effect('Cursed aura', _c1AnimeCursedaura, _c1AnimeCursedauraFront),
  CardDecor.crimsonslash: _C1Effect('Crimson slash', _c1AnimeCrimsonslash),
  CardDecor.thunderbreak: _C1Effect('Thunder break', _c1AnimeThunderbreak),
  CardDecor.impactframe: _C1Effect('Impact frame', _c1AnimeImpactframe),
  CardDecor.firewave: _C1Effect('Fire wave', _c1AnimeFirewave),
  CardDecor.voidshatter: _C1Effect('Void shatter', _c1AnimeVoidshatter),
  CardDecor.spiritburst: _C1Effect('Spirit burst', _c1AnimeSpiritburst),
  CardDecor.windcutter: _C1Effect('Wind cutter', _c1AnimeWindcutter),
  CardDecor.eventhorizon: _C1Effect('Event horizon', _c1AnimeEventhorizon),
};

// ---- Cursed aura ----
// Dark energy pouring up the card's sides and along its bottom as cel-shaded flames (an electric blue rim, a black
// body, a violet heart), a black orb over the banner with ribbons of energy winding round it, crackles of lightning
// and shards of rubble lifting off. In front: sparks rising up the edges and a crackle now and then.

/// Flames up one side of the card ([right]: the right one), leaning upwards, in [colors] from the rim inwards.
void _c1AnimeAuraWall(_C1 k, bool right, double reach, List<Color> colors, int seed, {double from = 0, double to = 1}) {
  final c = k.canvas;
  c.save();
  if (right) {
    c.translate(k.w, 0);
    c.scale(-1, 1);
  }
  // The card's left edge becomes the line the flames stand on, running from its bottom up.
  c.translate(0, k.h);
  c.rotate(-pi / 2);
  const bands = [1.0, .78, .3];
  final tongues = max(4, (k.h * (to - from) / (15 * k.u)).round());
  for (var i = 0; i < colors.length; i++) {
    k.fill(k.flamesPath(-k.u * .5, k.h * from, k.h * to, reach, seed, tongues: tongues, band: bands[i], down: true), colors[i]);
  }
  c.restore();
}

void _c1AnimeCursedaura(_C1 k) {
  final u = k.u;
  const rim = Color(0xFF3F7BFF), body = Color(0xFF070616), heart = Color(0xFF7B3DFF), hot = Color(0xFFD6E6FF);
  // The light the aura throws: blue from below and the sides.
  k.shade(const [Color(0x003050FF), Color(0x662A48E8)], area: Rect.fromLTRB(0, k.h - 60 * u, k.w, k.h));
  k.shade(const [Color(0x5A2A48E8), Color(0x003050FF)], area: Rect.fromLTRB(0, 0, 26 * u, k.h), begin: Alignment.centerLeft, end: Alignment.centerRight);
  k.shade(const [Color(0x003050FF), Color(0x5A2A48E8)], area: Rect.fromLTRB(k.w - 26 * u, 0, k.w, k.h), begin: Alignment.centerLeft, end: Alignment.centerRight);

  // The orb over the banner: ribbons of energy winding round a black heart.
  final orb = Offset(73 * u, 17 * u), r = 8.5 * u;
  k.glow(orb, r * 4.2, const Color(0x993050FF));
  k.speedLines(orb, r * 1.5, r * 4.4, 26, 5, const Color(0x40A8C4FF), spin: 2 * pi * k.loop(1));
  for (var i = 0; i < 3; i++) {
    final turn = 2 * pi * (k.loop(2) + i / 3);
    final reach = r * (1.75 + .25 * k.wave(3, i / 3));
    k.fill(_C1.slashPath(orb, reach, turn, 2.5, r * 1.25, squash: .78), rim);
    k.fill(_C1.slashPath(orb, reach * 1.01, turn + .25, 2.0, r * .5, squash: .78), hot);
  }
  k.disc(orb, r * 1.12, rim);
  k.disc(orb, r, body);
  k.fill(_C1.crescentPath(orb, r * .86, .8, bite: .9, shift: .3), heart);
  k.sparkle(orb + Offset(-r * .34, -r * .36), r * (.42 + .12 * k.pulse(6)), hot, turn: pi / 4);

  // The aura: tall up the sides, low along the bottom, so the middle of the card stays clear.
  const colors = [rim, body, heart];
  for (final right in const [false, true]) {
    _c1AnimeAuraWall(k, right, 24 * u, const [Color(0x403F7BFF)], right ? 8 : 3);
    _c1AnimeAuraWall(k, right, 18 * u, colors, right ? 8 : 3);
  }
  k.fill(k.flamesPath(k.h + u, 0, k.w, 30 * u, 21, tongues: 5), const Color(0x403F7BFF));
  for (final (band, color) in const [(1.0, rim), (.8, body), (.34, heart), (.14, hot)]) {
    k.fill(k.flamesPath(k.h + u, 0, k.w, 23 * u, 21, tongues: 5, band: band), color);
  }

  // Licks of flame that have come loose, rising and thinning out.
  k.each(9, 4, (i, dice, life) {
    final side = i.isEven ? -1.0 : 1.0;
    final x = k.w / 2 + side * k.w * (.36 + .12 * dice.nextDouble()) + 2 * u * sin(2 * pi * (life * 2 + i));
    final at = Offset(x, k.h * (1.02 - life * 1.05));
    final size = (2.6 + 2 * dice.nextDouble()) * u * sin(pi * life);
    if (size <= .2) return;
    final lick = Path()..moveTo(at.dx, at.dy + size);
    lick
      ..cubicTo(at.dx - size * .9, at.dy + size * .3, at.dx - size * .1, at.dy - size * .6, at.dx + size * .5 * side, at.dy - size * 1.6)
      ..cubicTo(at.dx + size * .5, at.dy - size * .4, at.dx + size * .8, at.dy + size * .6, at.dx, at.dy + size);
    k.fill(lick, rim);
    k.canvas.save();
    k.canvas.translate(at.dx, at.dy + size * .2);
    k.canvas.scale(.6);
    k.canvas.translate(-at.dx, -at.dy);
    k.fill(lick, body);
    k.canvas.restore();
  });

  // Rubble lifting off the ground: dark shards with a lit edge.
  k.each(8, 12, (i, dice, life) {
    final x = k.w * (.1 + .8 * dice.nextDouble());
    final at = Offset(x, k.h * (1 - life * (.25 + .3 * dice.nextDouble())));
    final size = (.9 + 1.3 * dice.nextDouble()) * u * (1 - life * .5);
    k.canvas.save();
    k.canvas.translate(at.dx, at.dy);
    k.canvas.rotate(2 * pi * (life * (i.isEven ? 1 : -1) + dice.nextDouble()));
    final shard = Path()
      ..moveTo(-size, size * .2)
      ..lineTo(-size * .2, -size * .9)
      ..lineTo(size, -size * .1)
      ..lineTo(size * .3, size * .8)
      ..close();
    final fade = life < .85 ? 1.0 : (1 - life) / .15;
    k.fill(shard, body.withValues(alpha: fade));
    k.stroke(shard, rim.withValues(alpha: .9 * fade), u * .22);
    k.canvas.restore();
  });

  // Crackles of lightning between the flames: each holds for a few frames, then jumps.
  for (var i = 0; i < 3; i++) {
    final beat = k.t * 12 + i * .37, life = beat % 1;
    final dice = Random((beat.floor() % 12) * 7 + i);
    final left = dice.nextBool();
    final a = Offset(left ? (3 + dice.nextDouble() * 8) * u : k.w - (3 + dice.nextDouble() * 8) * u, k.h * (.25 + .7 * dice.nextDouble()));
    final b = a + Offset((left ? 1 : -1) * (6 + 10 * dice.nextDouble()) * u, -(8 + 12 * dice.nextDouble()) * u);
    final alpha = life < .55 ? 1.0 : (1 - life) / .45;
    k.fill(_C1.boltPath(a, b, dice.nextInt(999), width: 2.4 * u, forks: 1, joints: 5), rim.withValues(alpha: .55 * alpha));
    k.fill(_C1.boltPath(a, b, 0, width: 0, forks: 0), hot);
    k.fill(_C1.boltPath(a, b, dice.nextInt(999), width: 1.1 * u, forks: 1, joints: 5), hot.withValues(alpha: alpha));
  }
}

void _c1AnimeCursedauraFront(_C1 k) {
  final u = k.u;
  const rim = Color(0xFF3F7BFF), hot = Color(0xFFD6E6FF);
  // Sparks streaming up the edges, in front of everything.
  k.each(14, 31, (i, dice, life) {
    final side = i.isEven ? 0.0 : 1.0;
    final inset = (1.5 + 9 * dice.nextDouble() * dice.nextDouble()) * u;
    final x = side == 0 ? inset : k.w - inset;
    final at = Offset(x + 1.5 * u * sin(2 * pi * (life * 3 + i)), k.h * (1.03 - life * 1.1));
    final fade = sin(pi * life);
    final len = (1.6 + 2.4 * dice.nextDouble()) * u;
    k.line(at, at + Offset(0, len), rim.withValues(alpha: .55 * fade), u * .7);
    k.line(at, at + Offset(0, len * .5), hot.withValues(alpha: fade), u * .32);
  }, speed: 2);
  // The tips of the nearest flames, over the card's bottom corners.
  for (final (x0, x1, seed) in [(-4 * u, 24 * u, 51), (k.w - 24 * u, k.w + 4 * u, 52)]) {
    k.fill(k.flamesPath(k.h + u, x0, x1, 13 * u, seed, tongues: 2, speed: 3), rim.withValues(alpha: .92));
    k.fill(k.flamesPath(k.h + u, x0, x1, 13 * u, seed, tongues: 2, band: .74, speed: 3), const Color(0xF2070616));
  }
  // A glint where the orb catches the light.
  final orb = Offset(73 * u, 17 * u);
  k.sparkle(orb + Offset(8 * u, -6.5 * u), 2.4 * u * k.pulse(3, .2), hot);
}

// Crimson slash: not drawn yet.
void _c1AnimeCrimsonslash(_C1 k) {}

// Thunder break: not drawn yet.
void _c1AnimeThunderbreak(_C1 k) {}

// Impact frame: not drawn yet.
void _c1AnimeImpactframe(_C1 k) {}

// Fire wave: not drawn yet.
void _c1AnimeFirewave(_C1 k) {}

// Void shatter: not drawn yet.
void _c1AnimeVoidshatter(_C1 k) {}

// Spirit burst: not drawn yet.
void _c1AnimeSpiritburst(_C1 k) {}

// Wind cutter: not drawn yet.
void _c1AnimeWindcutter(_C1 k) {}

// Event horizon: not drawn yet.
void _c1AnimeEventhorizon(_C1 k) {}
