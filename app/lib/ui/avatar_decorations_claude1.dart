part of 'avatar_decorations.dart';

// Profile picture decorations of the batch claude-1: PRIVATE, like the rest of [upcomingAvatarDecors] (see the top
// of avatar_decorations.dart). Nothing in the app shows them yet.
//
// Each is drawn by hand on the canvas in two layers (behind the picture and in front of it) with the shapes of
// [_C1a] below: cel-shaded, bold enough to read on a 28 px picture, the middle of the picture left clear.

const _claude1AvatarDecors = <AvatarDecor>[
  // Dark fantasy / anime.
  AvatarDecor('claude1-demon-horns', 'Demon horns', behind: _c1aHornsBehind, front: _c1aHornsFront, spread: 1.9),
  AvatarDecor('claude1-cursed-flames', 'Cursed flames', behind: _c1aCursedBehind, front: _c1aCursedFront, spread: 1.7, period: Duration(seconds: 3)),
  AvatarDecor('claude1-blaze', 'Blaze', behind: _c1aBlazeBehind, front: _c1aBlazeFront, spread: 1.7, period: Duration(seconds: 3)),
  AvatarDecor('claude1-storm', 'Storm', behind: _c1aStormBehind, front: _c1aStormFront, spread: 1.7),
  AvatarDecor('claude1-raven', 'Raven', behind: _c1aRavenBehind, front: _c1aRavenFront, spread: 2, period: Duration(seconds: 6)),
  AvatarDecor('claude1-fallen-halo', 'Dark halo', behind: _c1aFallenBehind, front: _c1aFallenFront, spread: 2, period: Duration(seconds: 5)),
  // Girly / cute.
  AvatarDecor('claude1-angel', 'Angel', behind: _c1aAngelBehind, front: _c1aAngelFront, spread: 2.1),
  AvatarDecor('claude1-cat-ears', 'Cat ears', behind: _c1aCatEarsBehind, front: _c1aCatEarsFront, spread: 1.7, period: Duration(seconds: 5)),
  AvatarDecor('claude1-bunny-ears', 'Bunny ears', behind: _c1aBunnyBehind, front: _c1aBunnyFront, spread: 2.4),
  AvatarDecor('claude1-sakura', 'Sakura', behind: _c1aSakuraBehind, front: _c1aSakuraFront, spread: 2, period: Duration(seconds: 6)),
  AvatarDecor('claude1-butterflies', 'Butterflies', behind: _c1aButterfliesBehind, front: _c1aButterfliesFront, spread: 1.9, period: Duration(seconds: 6)),
  AvatarDecor('claude1-hearts', 'Heart orbit', behind: _c1aHeartsBehind, front: _c1aHeartsFront, spread: 1.8, period: Duration(seconds: 6)),
  AvatarDecor('claude1-star-tiara', 'Star tiara', behind: _c1aTiaraBehind, front: _c1aTiaraFront, spread: 1.8),
  AvatarDecor('claude1-sleepy-cat', 'Sleepy cat', behind: _c1aSleepyBehind, front: _c1aSleepyFront, spread: 2, period: Duration(seconds: 6)),
  // Gamer / gambling / fantasy.
  AvatarDecor('claude1-crown', 'Crown', behind: _c1aCrownBehind, front: _c1aCrownFront, spread: 1.9),
  AvatarDecor('claude1-headset', 'Headset', behind: _c1aHeadsetBehind, front: _c1aHeadsetFront, spread: 1.6),
  AvatarDecor('claude1-crosshair', 'Lock on', behind: _c1aLockBehind, front: _c1aLockFront, spread: 1.9),
  AvatarDecor('claude1-poker-chip', 'Chip', behind: _c1aChipBehind, front: _c1aChipFront, spread: 1.5),
  AvatarDecor('claude1-pixel', 'Pixel frame', behind: _c1aPixelBehind, front: _c1aPixelFront, spread: 2),
  AvatarDecor('claude1-wizard-hat', 'Wizard hat', behind: _c1aWizardBehind, front: _c1aWizardFront, spread: 2.3, period: Duration(seconds: 6)),
  AvatarDecor('claude1-dragon', 'Little dragon', behind: _c1aDragonBehind, front: _c1aDragonFront, spread: 1.9, period: Duration(seconds: 6)),
  AvatarDecor('claude1-laurel', 'Laurel', behind: _c1aLaurelBehind, front: _c1aLaurelFront, spread: 1.7),
];

const _c1aDeg = math.pi / 180;

/// What a decoration of this batch draws with. The canvas is moved and scaled so that the picture's middle is
/// (0, 0) and its rim 50 away, whatever its real size: every number in a painter is in hundredths of the picture's
/// width (x to the right, y down; -50 is the picture's top). Call [done] when finished. No blurs and no layers: a
/// soft light is a gradient ([glow]).
class _C1a {
  _C1a(this.canvas, Rect picture, this.t) {
    canvas.save();
    canvas.translate(picture.center.dx, picture.center.dy);
    canvas.scale(picture.width / 100);
  }
  final Canvas canvas;

  /// Where the loop is: 0 to 1, then round again.
  final double t;

  void done() => canvas.restore();

  /// 0 to 1, [n] times a loop ([n] whole, so there's no jump where the loop starts again), starting [phase] in.
  double loop(int n, [double phase = 0]) => (t * n + phase) % 1;

  /// -1 to 1 and back, [n] times a loop.
  double wave(int n, [double phase = 0]) => math.sin(2 * math.pi * (t * n + phase));

  /// 0 to 1 and back, [n] times a loop.
  double pulse(int n, [double phase = 0]) => .5 + .5 * wave(n, phase);

  /// 0 before [from], 1 after [to], eased in between: for something that happens once a loop.
  double span(double from, double to, [double? at]) {
    final x = (((at ?? t) - from) / (to - from)).clamp(0.0, 1.0);
    return x * x * (3 - 2 * x);
  }

  /// 1 for a moment round each of [times] (a blink, a twitch), [length] of the loop long, else 0.
  double beat(List<double> times, double length) {
    var best = 0.0;
    for (final at in times) {
      var d = (t - at).abs();
      if (d > .5) d = 1 - d;
      best = math.max(best, 1 - d / (length / 2));
    }
    return best.clamp(0.0, 1.0);
  }

  /// 0, up to 1 and back to 0 between [from] and [to]: one quick move (a twitch, a flick) at that place in the loop.
  double bump(double from, double to) {
    if (t <= from || t >= to) return 0;
    final x = math.sin(math.pi * (t - from) / (to - from));
    return x * x;
  }

  final _fill = Paint();
  final _pen = Paint()
    ..style = PaintingStyle.stroke
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round;

  void fill(Path path, Color color) => canvas.drawPath(path, _fill..color = color);

  void stroke(Path path, Color color, double width) => canvas.drawPath(
    path,
    _pen
      ..color = color
      ..strokeWidth = width,
  );

  /// A shape with its ink outline: [width] of [ink] round [color].
  void cel(Path path, Color color, Color ink, [double width = 3]) {
    stroke(path, ink, width);
    fill(path, color);
  }

  void line(Offset a, Offset b, Color color, double width) => canvas.drawLine(
    a,
    b,
    _pen
      ..color = color
      ..strokeWidth = width,
  );

  void disc(Offset c, double r, Color color) => canvas.drawCircle(c, r, _fill..color = color);

  void oval(Offset c, double w, double h, Color color) =>
      canvas.drawOval(Rect.fromCenter(center: c, width: w, height: h), _fill..color = color);

  void ring(Offset c, double r, Color color, double width) => canvas.drawCircle(
    c,
    r,
    _pen
      ..color = color
      ..strokeWidth = width,
  );

  /// Part of a circle round the picture's middle, from [from] over [sweep] (radians).
  void arc(double r, double from, double sweep, Color color, double width, [Offset c = Offset.zero]) => canvas.drawArc(
    Rect.fromCircle(center: c, radius: r),
    from,
    sweep,
    false,
    _pen
      ..color = color
      ..strokeWidth = width,
  );

  /// A soft light in [color] round [c], gone at [r] (a gradient, not a blur).
  void glow(Offset c, double r, Color color) => canvas.drawCircle(
    c,
    r,
    Paint()
      ..shader = RadialGradient(
        colors: [for (final a in const [1.0, .62, .26, .07, .0]) color.withValues(alpha: color.a * a)],
        stops: const [0, .28, .56, .8, 1],
      ).createShader(Rect.fromCircle(center: c, radius: r)),
  );

  /// A light round the picture's rim: nothing in the middle, strongest at the rim, gone at [r].
  void halo(double r, Color color, [double rim = 50]) => canvas.drawCircle(
    Offset.zero,
    r,
    Paint()
      ..shader = RadialGradient(
        colors: [color.withValues(alpha: 0), color, color.withValues(alpha: color.a * .3), color.withValues(alpha: 0)],
        stops: [rim / r * .8, rim / r, rim / r + (1 - rim / r) * .45, 1],
      ).createShader(Rect.fromCircle(center: Offset.zero, radius: r)),
  );

  /// A four-pointed sparkle, the sharp highlight of cel animation.
  void sparkle(Offset c, double r, Color color, [double turn = 0]) {
    if (r <= .05) return;
    fill(_c1aSparklePath(c, r, turn), color);
  }

  /// Draws [count] things that each live from 0 to 1 again and again ([speed] times a loop), each starting at a
  /// moment of its own. [draw] gets its number, its own dice (the same every frame) and its life.
  void each(int count, int seed, void Function(int i, math.Random dice, double life) draw, {int speed = 1}) {
    final random = math.Random(seed);
    for (var i = 0; i < count; i++) {
      final dice = math.Random(random.nextInt(1 << 30));
      draw(i, dice, (dice.nextDouble() + t * speed) % 1);
    }
  }

  /// Draws what [draw] draws mirrored as well: once as it is and once flipped left to right.
  void both(void Function(double side) draw) {
    draw(1);
    canvas.save();
    canvas.scale(-1, 1);
    draw(-1);
    canvas.restore();
  }

  /// Draws with (0, 0) at [at], turned by [turn] and [scale] times as big.
  void placed(Offset at, void Function() draw, {double turn = 0, double scale = 1, double scaleX = 1}) {
    canvas.save();
    canvas.translate(at.dx, at.dy);
    if (turn != 0) canvas.rotate(turn);
    if (scale != 1 || scaleX != 1) canvas.scale(scale * scaleX, scale);
    draw();
    canvas.restore();
  }
}

/// A point [r] from the picture's middle towards [angle] (0 right, a quarter turn down).
Offset _c1aPolar(double angle, double r) => Offset(math.cos(angle) * r, math.sin(angle) * r);

Path _c1aSparklePath(Offset c, double r, [double turn = 0, double waist = .17]) {
  final path = Path();
  for (var i = 0; i < 4; i++) {
    final a = turn + i * math.pi / 2;
    final tip = c + Offset.fromDirection(a, r), mid = c + Offset.fromDirection(a + math.pi / 4, r * waist);
    i == 0 ? path.moveTo(tip.dx, tip.dy) : path.lineTo(tip.dx, tip.dy);
    path.lineTo(mid.dx, mid.dy);
  }
  return path..close();
}

Path _c1aStarPath(Offset c, double r, {int points = 5, double inner = .47, double turn = -math.pi / 2}) {
  final path = Path();
  for (var i = 0; i < points * 2; i++) {
    final p = c + Offset.fromDirection(turn + i * math.pi / points, i.isEven ? r : r * inner);
    i == 0 ? path.moveTo(p.dx, p.dy) : path.lineTo(p.dx, p.dy);
  }
  return path..close();
}

/// A heart [s] wide, centred on [c].
Path _c1aHeartPath(Offset c, double s) {
  final x = c.dx, y = c.dy - s * .08;
  return Path()
    ..moveTo(x, y + s * .5)
    ..cubicTo(x - s * .72, y + s * .02, x - s * .46, y - s * .58, x, y - s * .2)
    ..cubicTo(x + s * .46, y - s * .58, x + s * .72, y + s * .02, x, y + s * .5)
    ..close();
}

/// Adds a petal, leaf or feather to [path]: from [base], [length] long towards [angle], [width] wide, notched at
/// its tip if [notch], its widest part [belly] of the way along.
void _c1aPetal(Path path, Offset base, double angle, double length, double width, {bool notch = false, double belly = .35}) {
  final d = Offset.fromDirection(angle), side = Offset(-d.dy, d.dx);
  Offset p(double along, double out) => base + d * (length * along) + side * (width * out);
  final tip = p(1, 0);
  final a = p(belly, -.62), b = p(.85, -.55), c = p(.85, .55), e = p(belly, .62);
  path.moveTo(base.dx, base.dy);
  if (notch) {
    final l = p(1, -.22), r = p(1, .22), n = p(.84, 0);
    path
      ..cubicTo(a.dx, a.dy, b.dx, b.dy, l.dx, l.dy)
      ..lineTo(n.dx, n.dy)
      ..lineTo(r.dx, r.dy)
      ..cubicTo(c.dx, c.dy, e.dx, e.dy, base.dx, base.dy);
  } else {
    path
      ..cubicTo(a.dx, a.dy, b.dx, b.dy, tip.dx, tip.dy)
      ..cubicTo(c.dx, c.dy, e.dx, e.dy, base.dx, base.dy);
  }
  path.close();
}

/// Adds a tongue of flame to [path]: standing on [base], [wide] to each side, drawn out [tall] towards [dir] into
/// a hooked point that leans by [lean] (-1 to 1).
void _c1aTongue(Path path, Offset base, Offset dir, double wide, double tall, double lean) {
  final side = Offset(-dir.dy, dir.dx);
  Offset p(double out, double up) => base + side * (wide * out) + dir * (tall * up);
  final tip = p(lean * 1.25, 1);
  final a = p(-1.3, .46), b = p(-.12 + lean * .15, .6), c = p(.12 + lean * .75, .62), e = p(1.28, .38);
  final from = p(-1, -.05), to = p(1, -.05);
  path
    ..moveTo(from.dx, from.dy)
    ..cubicTo(a.dx, a.dy, b.dx, b.dy, tip.dx, tip.dy)
    ..cubicTo(c.dx, c.dy, e.dx, e.dy, to.dx, to.dy)
    ..close();
}

/// Points along a curve from [p0] to [p3], pulled towards [p1] and [p2].
List<Offset> _c1aCurve(Offset p0, Offset p1, Offset p2, Offset p3, [int steps = 16]) => [
  for (var i = 0; i <= steps; i++)
    () {
      final f = i / steps, g = 1 - f;
      return p0 * (g * g * g) + p1 * (3 * g * g * f) + p2 * (3 * g * f * f) + p3 * (f * f * f);
    }(),
];

/// Points along a circle round [c] ([r] away, flattened by [squash]) from [from] to [to] (radians).
List<Offset> _c1aArcPoints(double r, double from, double to, {int steps = 16, Offset c = Offset.zero, double squash = 1}) => [
  for (var i = 0; i <= steps; i++) c + Offset(math.cos(from + (to - from) * i / steps) * r, math.sin(from + (to - from) * i / steps) * r * squash),
];

/// A band along a line of points ([spine]), as wide as [half] says at each place along it (0 to 1): a horn, a tail,
/// a branch, a ribbon. [band] gives a strip of it for cel shading (across: 0 one edge, 1 the other; the first edge
/// is the one on the right when going along the line).
class _C1aRibbon {
  _C1aRibbon(this.spine, double Function(double f) half) {
    final n = spine.length;
    for (var i = 0; i < n; i++) {
      final d = spine[math.min(i + 1, n - 1)] - spine[math.max(i - 1, 0)];
      final normal = Offset(-d.dy, d.dx) / math.max(d.distance, 1e-6);
      final h = half(i / (n - 1));
      _a.add(spine[i] + normal * h);
      _b.add(spine[i] - normal * h);
    }
  }
  final List<Offset> spine;
  final _a = <Offset>[], _b = <Offset>[];

  /// The place [along] it (0 to 1) and [across] it (0 to 1).
  Offset at(double along, [double across = .5]) {
    final x = along.clamp(0.0, 1.0) * (spine.length - 1);
    final i = math.min(x.floor(), spine.length - 2), f = x - i;
    return Offset.lerp(Offset.lerp(_a[i], _a[i + 1], f), Offset.lerp(_b[i], _b[i + 1], f), across)!;
  }

  /// Which way it runs at [along].
  double angle(double along) {
    final d = at(math.min(along + .02, 1)) - at(math.max(along - .02, 0));
    return d.direction;
  }

  Path band([double from = 0, double to = 1, double start = 0, double end = 1]) {
    final n = spine.length - 1;
    final stops = <double>[start, for (var i = (start * n).floor() + 1; i < end * n; i++) i / n, end];
    final path = Path();
    for (var i = 0; i < stops.length; i++) {
      final p = at(stops[i], from);
      i == 0 ? path.moveTo(p.dx, p.dy) : path.lineTo(p.dx, p.dy);
    }
    for (final s in stops.reversed) {
      final p = at(s, to);
      path.lineTo(p.dx, p.dy);
    }
    return path..close();
  }

  Path get path => band();
}

/// One bird's wing with its root at (0, 0), reaching up and out to the right: long flight feathers, a row of
/// shorter ones over them and the arm on top, in [tones] (ink, the long feathers, the short ones, the arm).
/// [flap] -1 (down) to 1 (up). [tattered]: ragged and thin, with feathers missing.
void _c1aWing(_C1a k, double flap, List<Color> tones, {bool tattered = false, int seed = 1, double ink = 2.6, Color? rim}) {
  final random = math.Random(seed);
  final lift = flap * .16;
  final wrist = Offset.fromDirection(-.82 - lift, 34);
  final long = Path(), short = Path();
  // The flight feathers fanning from the wrist, then those hanging from the arm.
  for (var i = 0; i < 6; i++) {
    final f = i / 5;
    var length = 44 - 14 * f + 4 * math.sin(f * math.pi);
    var width = 10.5;
    if (tattered) {
      length *= .6 + .5 * random.nextDouble();
      width = 7.5;
      if (i == 3) continue;
    }
    _c1aPetal(long, wrist + Offset(-2, 2) * f, -1.02 - lift * 1.5 + f * (1.5 - flap * .1), length, width, belly: .5);
  }
  for (var i = 0; i < 4; i++) {
    final f = (i + .4) / 4;
    var length = 25 + 9 * f;
    if (tattered) length *= .55 + .55 * random.nextDouble();
    _c1aPetal(long, Offset.lerp(Offset.zero, wrist, f)!, .98 - .42 * f - lift, length, tattered ? 8 : 11.5, belly: .5);
  }
  for (var i = 0; i < 5; i++) {
    final f = i / 4;
    _c1aPetal(short, wrist + Offset(-3, 1) * f, -.86 - lift * 1.4 + f * 1.45, (tattered ? 15 : 21) - 5 * f, tattered ? 6 : 8.5, belly: .5);
  }
  for (var i = 0; i < 4; i++) {
    final f = (i + .5) / 4;
    _c1aPetal(short, Offset.lerp(Offset.zero, wrist, f)!, .9 - .5 * f - lift, tattered ? 10 : 14, 9, belly: .5);
  }
  // The shoulder: small round feathers over the arm (a tattered wing shows the bare arm and its claw instead).
  var arm = Path();
  if (tattered) {
    arm = _C1aRibbon(
      _c1aCurve(const Offset(-8, 3), Offset(wrist.dx * .4, wrist.dy * .3 - 5), Offset(wrist.dx * .9 - 3, wrist.dy - 2), wrist + Offset.fromDirection(-1.25 - lift * 1.5, 13), 12),
      (f) => 3.6 - 3 * f,
    ).path;
  } else {
    for (var i = 0; i < 4; i++) {
      final f = i / 3;
      _c1aPetal(arm, Offset.lerp(const Offset(-8, 2), wrist, f * .8)!, wrist.direction + .25 - .3 * f, 15 - 2 * f, 10.5 - 2 * f, belly: .55);
    }
  }
  // A light caught on its outer edge, if it has one.
  if (rim != null) k.stroke(long, rim, ink + 2.6);
  k.stroke(long, tones[0], ink);
  k.fill(long, tones[1]);
  k.stroke(short, tones[0], ink * .55);
  k.fill(short, tones[2]);
  k.cel(arm, tones[3], tones[0], ink * .7);
}

// ---- Demon horns ----
// Two ridged horns curving up from the top of the picture, their ridges glowing like coals one after another;
// behind, a dark red light and embers rising.

void _c1aHornsBehind(Canvas canvas, Size size, Rect picture, double t) {
  final k = _C1a(canvas, picture, t);
  k.glow(const Offset(0, -22), 96, Color.fromRGBO(190, 14, 30, .5 + .16 * k.wave(1)));
  k.halo(70, Color.fromRGBO(255, 60, 30, .55 + .2 * k.wave(2)));
  k.each(12, 3, (i, dice, life) {
    final x = (dice.nextDouble() * 2 - 1) * 66 + 5 * math.sin(2 * math.pi * (life * 2 + dice.nextDouble()));
    final at = Offset(x, 46 - 132 * life);
    final r = 1.5 + 1.8 * dice.nextDouble(), fade = math.sin(math.pi * life);
    k.disc(at, r * 2.3, Color.fromRGBO(255, 70, 30, .3 * fade));
    k.disc(at, r, Color.fromRGBO(255, 196, 120, fade));
  });
  k.done();
}

void _c1aHornsFront(Canvas canvas, Size size, Rect picture, double t) {
  final k = _C1a(canvas, picture, t);
  const ink = Color(0xFF14030A), base = Color(0xFF5A101C), shadow = Color(0xFF2A0610), light = Color(0xFFA8222C), rim = Color(0xFFFF7A5A);
  k.both((side) {
    final spine = _c1aCurve(const Offset(30, -38), const Offset(58, -47), const Offset(74, -72), const Offset(50, -90), 20);
    final horn = _C1aRibbon(spine, (f) => 11.5 * math.pow(1 - f, .72) + .2);
    // Its foot is the round end of a cone, seen a little from below.
    final foot = Path()..addOval(Rect.fromCenter(center: Offset.zero, width: 9, height: 23));
    final shape = horn.path..addPath(foot.transform((Matrix4.translationValues(spine.first.dx, spine.first.dy, 0)..rotateZ(horn.angle(0))).storage), Offset.zero);
    k.cel(shape, base, ink, 3.4);
    k.fill(horn.band(.56, 1, 0, .97), shadow);
    k.fill(horn.band(.1, .34, .04, .9), light);
    k.fill(horn.band(0, .1, .02, .96), rim);
    // The ridges: dark grooves that light up like coals, one after the other towards the tip.
    for (var i = 0; i < 5; i++) {
      final s = .12 + i * .15;
      final heat = math.max(0.0, math.sin(2 * math.pi * (t * 2 - i * .13))).toDouble();
      k.fill(horn.band(0, 1, s, s + .05), Color.lerp(ink, const Color(0xFFFF8A3A), heat * heat * .95)!);
    }
    // The tip's sharp highlight.
    k.sparkle(horn.at(.93), 3.2 + 1.6 * k.pulse(2, side * .25), const Color(0xFFFFE0C0), math.pi / 4);
  });
  k.done();
}

// ---- Cursed flames ----
// Black cel flames with an electric blue rim wrapping the lower half of the picture and licking up its sides; a
// few tongues stand in front of its lower rim, and blue sparks rise.

/// The flames round the lower rim: each stands on the rim and sweeps up along it. [grow] makes every tongue that
/// much bigger (the rim colour), [band] shrinks them towards their foot (the heart).
Path _c1aCursedWall(_C1a k, double grow, double band) {
  final random = math.Random(8);
  final path = Path();
  const count = 13;
  for (var i = 0; i < count; i++) {
    // From upper right, round the bottom, to upper left.
    final angle = (-38 + 256 * i / (count - 1)) * _c1aDeg;
    final out = _c1aPolar(angle, 1), right = out.dx >= 0;
    final up = Offset(right ? -out.dy.abs() : out.dy.abs(), -out.dx.abs());
    final sideness = out.dx.abs();
    var dir = up * .9 + out * .5 + const Offset(0, -.35);
    dir = dir / dir.distance;
    final phase = random.nextDouble(), rate = 2 + random.nextInt(2);
    final lick = .78 + .22 * math.sin(2 * math.pi * (k.t * rate + phase));
    final lean = (right ? -1 : 1) * (.25 + .45 * math.sin(2 * math.pi * (k.t * 2 + phase * 1.7)));
    final tall = (17 + 30 * sideness + 8 * random.nextDouble()) * lick * band + grow * 1.6;
    final wide = (11 + 3.5 * random.nextDouble()) * (.4 + .6 * band) + grow;
    _c1aTongue(path, _c1aPolar(angle, 46), dir, wide, tall, lean);
  }
  return path;
}

void _c1aCursedBehind(Canvas canvas, Size size, Rect picture, double t) {
  final k = _C1a(canvas, picture, t);
  const rim = Color(0xFF38A8FF), body = Color(0xFF0E0B2A), heart = Color(0xFF4F34D0);
  k.glow(const Offset(0, 14), 84, Color.fromRGBO(40, 110, 255, .5 + .14 * k.wave(3)));
  // The bed the flames stand in, hugging the lower rim.
  k.arc(51, -30 * _c1aDeg, 240 * _c1aDeg, rim, 13);
  k.fill(_c1aCursedWall(k, 4.2, 1), rim);
  k.arc(51, -30 * _c1aDeg, 240 * _c1aDeg, body, 8);
  k.fill(_c1aCursedWall(k, 0, 1), body);
  k.fill(_c1aCursedWall(k, 0, .66), heart);
  k.fill(_c1aCursedWall(k, 0, .28), rim);
  // Licks that have come loose, rising up the sides.
  final licks = Path();
  k.each(5, 4, (i, dice, life) {
    final side = i.isEven ? -1.0 : 1.0;
    final at = Offset(side * (50 + 14 * dice.nextDouble()) + 3 * math.sin(2 * math.pi * (life + i / 5)), -18 - 62 * life);
    final s = (3.4 + 2.4 * dice.nextDouble()) * math.sin(math.pi * life);
    if (s < .4) return;
    _c1aTongue(licks, at, const Offset(0, -1), s * .6, s * 2.6, side * -.9);
  });
  k.fill(licks, rim);
  k.done();
}

void _c1aCursedFront(Canvas canvas, Size size, Rect picture, double t) {
  final k = _C1a(canvas, picture, t);
  const rim = Color(0xFF38A8FF), body = Color(0xFF0E0B2A), heart = Color(0xFF4F34D0), hot = Color(0xFFD6ECFF);
  // Tongues standing in front of the lower rim.
  final random = math.Random(5);
  final outer = Path(), inner = Path(), core = Path();
  for (final (x, tall, wide) in const [(-30.0, 15.0, 7.5), (-13.0, 20.0, 8.5), (5.0, 16.0, 7.5), (22.0, 21.0, 8.5), (37.0, 13.0, 6.5)]) {
    final phase = random.nextDouble();
    final lick = .75 + .25 * math.sin(2 * math.pi * (t * (2 + random.nextInt(2)) + phase));
    final lean = .55 * math.sin(2 * math.pi * (t * 2 + phase * 1.3));
    final base = Offset(x, math.sqrt(57 * 57 - x * x) + 2);
    _c1aTongue(outer, base, const Offset(0, -1), wide + 3, tall * lick + 5, lean);
    _c1aTongue(inner, base, const Offset(0, -1), wide, tall * lick, lean);
    _c1aTongue(core, base, const Offset(0, -1), wide * .55, tall * lick * .5, lean);
  }
  k.fill(outer, rim);
  k.fill(inner, body);
  k.fill(core, heart);
  // Blue sparks rising past the sides.
  k.each(8, 9, (i, dice, life) {
    final side = i.isEven ? -1.0 : 1.0;
    final at = Offset(side * (40 + 26 * dice.nextDouble()) + 4 * math.sin(2 * math.pi * (life * 2 + i / 8)), 52 - 120 * life);
    k.sparkle(at, (2.2 + 2.4 * dice.nextDouble()) * math.sin(math.pi * life), i % 3 == 0 ? hot : rim, math.pi / 4 * i);
  });
  k.done();
}

// ---- Blaze ----
// A ring of anime fire burning round the picture in three flat bands (crimson, orange, yellow), taller at the top,
// a white-hot rim, a few tongues licking over the lower rim and sparks flying up.

Path _c1aBlazeRing(_C1a k, double band) {
  final random = math.Random(21);
  final path = Path()..addOval(Rect.fromCircle(center: Offset.zero, radius: 49 + 4.5 * band));
  const count = 15;
  for (var i = 0; i < count; i++) {
    final angle = 2 * math.pi * (i + random.nextDouble() * .5) / count;
    final out = _c1aPolar(angle, 1);
    final topness = (1 - out.dy) / 2;
    // Outwards, drawn upwards by the heat and swept round the ring.
    var dir = out + Offset(0, -.75) + Offset(-out.dy, out.dx) * .35;
    dir = dir / dir.distance;
    final phase = random.nextDouble(), rate = 2 + random.nextInt(2);
    final lick = .76 + .24 * math.sin(2 * math.pi * (k.t * rate + phase));
    final lean = .15 + .6 * math.sin(2 * math.pi * (k.t * 2 + phase * 1.7));
    final tall = (15 + 17 * topness + 7 * random.nextDouble()) * lick * band;
    final wide = (9.5 + 3.5 * random.nextDouble()) * (.35 + .65 * band);
    _c1aTongue(path, _c1aPolar(angle, 46), dir, wide, tall, lean);
  }
  return path;
}

void _c1aBlazeBehind(Canvas canvas, Size size, Rect picture, double t) {
  final k = _C1a(canvas, picture, t);
  k.glow(const Offset(0, -8), 88, Color.fromRGBO(255, 96, 20, .5 + .12 * k.wave(3)));
  k.fill(_c1aBlazeRing(k, 1), const Color(0xFFD3142C));
  k.fill(_c1aBlazeRing(k, .74), const Color(0xFFFF7A1C));
  k.fill(_c1aBlazeRing(k, .46), const Color(0xFFFFD23C));
  k.done();
}

void _c1aBlazeFront(Canvas canvas, Size size, Rect picture, double t) {
  final k = _C1a(canvas, picture, t);
  const red = Color(0xFFD3142C), orange = Color(0xFFFF7A1C), yellow = Color(0xFFFFD23C);
  // The white-hot rim.
  k.ring(Offset.zero, 49.4, const Color(0xFFFFF3B8), 2.2);
  // Tongues licking up over the lower rim.
  final random = math.Random(6);
  final outer = Path(), mid = Path(), core = Path();
  for (final (x, tall, wide) in const [(-34.0, 12.0, 6.5), (-17.0, 17.0, 8.0), (2.0, 13.0, 7.0), (19.0, 18.0, 8.0), (35.0, 11.0, 6.0)]) {
    final phase = random.nextDouble();
    final lick = .72 + .28 * math.sin(2 * math.pi * (t * (2 + random.nextInt(2)) + phase));
    final lean = .6 * math.sin(2 * math.pi * (t * 2 + phase * 1.3));
    final base = Offset(x, math.sqrt(55 * 55 - x * x) + 2);
    _c1aTongue(outer, base, const Offset(0, -1), wide, tall * lick, lean);
    _c1aTongue(mid, base, const Offset(0, -1), wide * .72, tall * lick * .72, lean);
    _c1aTongue(core, base, const Offset(0, -1), wide * .42, tall * lick * .42, lean);
  }
  k.fill(outer, red);
  k.fill(mid, orange);
  k.fill(core, yellow);
  // Sparks thrown up.
  k.each(10, 2, (i, dice, life) {
    final a = (-90 + (dice.nextDouble() * 2 - 1) * 80) * _c1aDeg;
    final at = _c1aPolar(a, 52 + 30 * life) + Offset(4 * math.sin(2 * math.pi * (life * 2 + i / 10)), -10 * life);
    final r = (1.4 + 1.6 * dice.nextDouble()) * (1 - life * .6), fade = life < .15 ? life / .15 : 1 - (life - .15) / .85;
    k.disc(at, r * 2, orange.withValues(alpha: .4 * fade));
    k.disc(at, r, const Color(0xFFFFF0B0).withValues(alpha: fade));
  }, speed: 2);
  k.done();
}

// ---- Storm ----
// Angular lightning jumping round the rim: each arc flashes white, holds a few frames in blue and is gone, while a
// thin live wire crackles round the picture and charged sparks circle it.

/// A bolt bent round the picture from [from] to [to] (radians), [r] out, as an angular filled shape with a fork.
Path _c1aStormBolt(double from, double to, double r, int seed, double width) {
  final random = math.Random(seed);
  final joints = math.max(4, ((to - from).abs() / (13 * _c1aDeg)).round());
  final spine = <Offset>[
    for (var i = 0; i <= joints; i++)
      _c1aPolar(
        from + (to - from) * (i + (i == 0 || i == joints ? 0 : (random.nextDouble() - .5) * .5)) / joints,
        r + (i == 0 || i == joints ? 0 : (i.isEven ? 1 : -1) * (3.5 + 5 * random.nextDouble())),
      ),
  ];
  final path = _C1aRibbon(spine, (f) => width / 2 * (.3 + .7 * math.sin(math.pi * f))).path;
  // A fork thrown outwards from one of its joints.
  final at = spine[1 + random.nextInt(joints - 1)];
  final tip = at + (at / at.distance) * (11 + 8 * random.nextDouble()) + Offset(-at.dy, at.dx) / at.distance * ((random.nextDouble() - .5) * 14);
  final knee = Offset.lerp(at, tip, .5)! + Offset(-at.dy, at.dx) / at.distance * 3;
  final n = Offset(-at.dy, at.dx) / at.distance * (width * .32);
  return path
    ..moveTo(at.dx - n.dx, at.dy - n.dy)
    ..lineTo(knee.dx - n.dx * .6, knee.dy - n.dy * .6)
    ..lineTo(tip.dx, tip.dy)
    ..lineTo(knee.dx + n.dx * .6, knee.dy + n.dy * .6)
    ..lineTo(at.dx + n.dx, at.dy + n.dy)
    ..close();
}

const _c1aStormSteps = 12;

/// The bolts showing now: each strike picks its place by its number, flashes, holds and goes out.
void _c1aStormBolts(_C1a k, void Function(Path bolt, double life, int n) draw) {
  final at = k.t * _c1aStormSteps;
  for (var back = 0; back < 2; back++) {
    final step = (at.floor() - back) % _c1aStormSteps;
    final life = (at - at.floor() + back) / 1.6;
    if (life >= 1) continue;
    final random = math.Random(400 + step * 7);
    final from = random.nextDouble() * 2 * math.pi, sweep = (55 + 60 * random.nextDouble()) * _c1aDeg;
    draw(_c1aStormBolt(from, from + sweep, 54, 90 + step, 6.5), life, step);
  }
}

void _c1aStormBehind(Canvas canvas, Size size, Rect picture, double t) {
  final k = _C1a(canvas, picture, t);
  final flash = 1 - (t * _c1aStormSteps) % 1;
  k.glow(Offset.zero, 80, Color.fromRGBO(40, 120, 255, .4 + .3 * flash * flash));
  k.halo(72, Color.fromRGBO(90, 180, 255, .5 + .3 * flash));
  // The glow of each bolt, wide and soft, under the picture's rim.
  _c1aStormBolts(k, (bolt, life, n) => k.stroke(bolt, Color.fromRGBO(60, 150, 255, .5 * (1 - life)), 9));
  k.done();
}

void _c1aStormFront(Canvas canvas, Size size, Rect picture, double t) {
  final k = _C1a(canvas, picture, t);
  const blue = Color(0xFF3FA0FF), pale = Color(0xFFBFE6FF);
  // The live wire round the rim: short dashes that race round it.
  for (var i = 0; i < 5; i++) {
    final a = 2 * math.pi * (k.loop(1, i / 5) + .03 * math.sin(2 * math.pi * (t * 4 + i * .37)));
    k.arc(50.5, a, (14 + 10 * k.pulse(3, i / 5)) * _c1aDeg, i.isEven ? blue : pale, 2.4);
  }
  _c1aStormBolts(k, (bolt, life, n) {
    if (life < .3) {
      // The flash: white-hot with a blue edge.
      k.cel(bolt, Colors.white, blue, 3.2);
    } else {
      k.cel(bolt, pale.withValues(alpha: 1 - (life - .3) / .7 * .75), blue.withValues(alpha: 1 - (life - .3) / .7), 2.4);
    }
  });
  // Charged sparks circling.
  k.each(7, 13, (i, dice, life) {
    final a = 2 * math.pi * (dice.nextDouble() + (i.isEven ? 1 : -1) * t);
    final at = _c1aPolar(a, 60 + 8 * dice.nextDouble() + 3 * math.sin(2 * math.pi * life * 2));
    k.sparkle(at, (2.4 + 2.6 * dice.nextDouble()) * (.45 + .55 * math.sin(math.pi * life)), i % 3 == 0 ? Colors.white : pale, math.pi / 4 * i);
  }, speed: 3);
  k.done();
}

// ---- Raven ----
// A raven perched on top of the picture: it looks one way, turns its head to look the other, blinks, and a feather
// it has dropped drifts down past the picture.

/// A dropped feather about [length] long lying along x, its quill at the left.
void _c1aFeather(_C1a k, double length, Color color, Color light, Color ink) {
  final vane = Path();
  _c1aPetal(vane, Offset(-length * .42, 0), 0, length * .92, length * .34, notch: true, belly: .45);
  k.cel(vane, color, ink, 1.6);
  final sheen = Path();
  _c1aPetal(sheen, Offset(-length * .3, -length * .02), -.06, length * .62, length * .14, belly: .45);
  k.fill(sheen, light);
  k.line(Offset(-length * .56, 0), Offset(length * .42, 0), ink, 1.1);
}

void _c1aRavenBehind(Canvas canvas, Size size, Rect picture, double t) {
  final k = _C1a(canvas, picture, t);
  k.halo(66, Color.fromRGBO(120, 110, 255, .4 + .12 * k.wave(2)));
  // A pale moon rising behind the bird, so its black shape stands out.
  const moon = Offset(7, -56);
  k.glow(moon, 64, Color.fromRGBO(120, 120, 255, .5 + .1 * k.wave(1)));
  canvas.drawCircle(
    moon,
    33,
    Paint()
      ..shader = const RadialGradient(
        center: Alignment(-.4, -.5),
        radius: 1.1,
        colors: [Color(0xFFF2F0FF), Color(0xFFC9C6FF), Color(0xFF8F86F0)],
        stops: [0, .55, 1],
      ).createShader(Rect.fromCircle(center: moon, radius: 33)),
  );
  for (final (dx, dy, r) in const [(-17.0, -12.0, 5.5), (16.0, -18.0, 3.5), (-24.0, 6.0, 3.0), (22.0, 2.0, 4.5)]) {
    k.oval(moon + Offset(dx, dy), r * 2, r * 1.7, const Color(0x558478E0));
  }
  k.arc(31.6, 3.3, 1.9, const Color(0xCCFFFFFF), 1.6, moon);
  // A second feather falls behind the picture on the other side.
  final life = k.loop(1, .55);
  k.placed(
    Offset(-56 + 10 * math.sin(2 * math.pi * life * 2), -40 + 130 * life),
    () => _c1aFeather(k, 22, const Color(0xFF262A4C).withValues(alpha: math.sin(math.pi * life)), const Color(0xFF5560A8).withValues(alpha: math.sin(math.pi * life)), const Color(0xFF7480E0).withValues(alpha: math.sin(math.pi * life))),
    turn: 1.1 + .7 * math.sin(2 * math.pi * life * 2 + 1),
  );
  k.done();
}

void _c1aRavenFront(Canvas canvas, Size size, Rect picture, double t) {
  final k = _C1a(canvas, picture, t);
  const ink = Color(0xFF05050A), black = Color(0xFF151624), sheen = Color(0xFF2E3562), rim = Color(0xFF98A4FF), horn = Color(0xFF454960), hornLight = Color(0xFF9AA0BC);
  // Which way it looks: -1 left, 1 right; it turns twice a loop, dipping its head as it does.
  final look = -1 + 2 * k.span(.4, .46) - 2 * k.span(.8, .86);
  final turning = 1 - look.abs();
  final blink = k.beat(const [.14, .6, .66], .035) > 0;
  final breath = k.wave(2);
  k.placed(const Offset(5, -49.5), () {
    // Tail feathers, pointing down past the rim.
    final tail = Path();
    for (final (angle, length) in const [(.5, 30.0), (.62, 28.0), (.76, 24.0)]) {
      _c1aPetal(tail, const Offset(13, -11), angle, length, 6.5, belly: .6);
    }
    k.cel(tail, black, ink, 2.6);
    // Legs and toes gripping the rim.
    final legs = Path()
      ..moveTo(-1, -5)
      ..lineTo(-2, 0)
      ..lineTo(-6.5, 1.2)
      ..moveTo(-2, 0)
      ..lineTo(1.5, 1.6)
      ..moveTo(7, -5)
      ..lineTo(6, 0)
      ..lineTo(1.8, 1.2)
      ..moveTo(6, 0)
      ..lineTo(9.6, 1.6);
    k.stroke(legs, ink, 3.2);
    k.stroke(legs, horn, 1.7);
    // The body, breathing.
    final body = Path()
      ..moveTo(-10, -23)
      ..cubicTo(-17, -13 + breath * .3, -11, -2.5, 2, -2)
      ..cubicTo(12, -1.5, 22, -6, 25, -12)
      ..cubicTo(21, -22 - breath * .5, 7, -31 - breath * .5, -3, -31)
      ..close();
    k.cel(body, black, ink, 2.8);
    // The folded wing with its sheen and a lit upper edge.
    final wing = Path()
      ..moveTo(-4, -25)
      ..cubicTo(8, -30 - breath * .5, 23, -19, 34, -3)
      ..cubicTo(22, -5.5, 7, -7, -3, -14)
      ..close();
    k.cel(wing, sheen, ink, 2);
    k.stroke(
      Path()
        ..moveTo(-1, -25.5)
        ..cubicTo(9, -28.5 - breath * .5, 20, -19.5, 28, -9.5),
      rim,
      1.5,
    );
    k.stroke(
      Path()
        ..moveTo(4, -15)
        ..quadraticBezierTo(15, -13, 25, -6.5)
        ..moveTo(1, -19.5)
        ..quadraticBezierTo(13, -18.5, 21, -12.5),
      ink,
      1.2,
    );
    // The head: shaggy throat, beak and eye follow where it looks.
    final head = Offset(-7 + look * 2.2, -32 + turning * 2.2);
    final throat = Path()
      ..moveTo(head.dx + look * 4, head.dy + 4)
      ..lineTo(head.dx + look * 9, head.dy + 13)
      ..lineTo(head.dx + look * 2, head.dy + 9.5)
      ..lineTo(head.dx + look * 3.5, head.dy + 15.5)
      ..lineTo(head.dx - look * 5, head.dy + 7)
      ..close();
    k.cel(throat, black, ink, 2);
    final beak = Path()
      ..moveTo(head.dx + look * 5.5, head.dy - 4.6)
      ..quadraticBezierTo(head.dx + look * 16, head.dy - 4.2, head.dx + look * 23, head.dy + 3.2)
      ..lineTo(head.dx + look * 5.5, head.dy + 5.2)
      ..close();
    k.cel(beak, horn, ink, 2.4);
    k.stroke(
      Path()
        ..moveTo(head.dx + look * 8, head.dy - 3)
        ..quadraticBezierTo(head.dx + look * 15, head.dy - 2.6, head.dx + look * 19.5, head.dy + 1),
      hornLight,
      1.3,
    );
    k.line(Offset(head.dx + look * 8, head.dy + 2), Offset(head.dx + look * 20, head.dy + 2.6), ink, .9);
    k.disc(head, 11, ink);
    k.disc(head, 9.6, black);
    k.arc(8.6, -2.6, 1.5, rim, 1.4, head);
    final eye = head + Offset(look * 3.6, -2.2);
    if (blink) {
      k.line(eye + const Offset(-2, .3), eye + const Offset(2, .3), hornLight, 1.3);
    } else {
      k.disc(eye, 2.9, const Color(0xFFF4F6FF));
      k.disc(eye + Offset(look * .7, .1), 1.5, ink);
    }
  }, scale: 1.12);
  // The dropped feather, rocking as it falls past the right side.
  final life = k.loop(1, .1);
  final fade = math.sin(math.pi * life);
  k.placed(
    Offset(58 + 9 * math.sin(2 * math.pi * life * 2), -52 + 140 * life),
    () => _c1aFeather(k, 26, const Color(0xFF262A4C).withValues(alpha: fade), const Color(0xFF5560A8).withValues(alpha: fade), rim.withValues(alpha: fade)),
    turn: 2 + .8 * math.sin(2 * math.pi * life * 2 + 1.5),
  );
  k.done();
}

// ---- Dark halo ----
// A broken halo of dark iron floating above the picture, thorned, one piece of it adrift, lit violet from inside;
// behind, two small tattered black wings that stir, and dark motes sinking.

void _c1aFallenBehind(Canvas canvas, Size size, Rect picture, double t) {
  final k = _C1a(canvas, picture, t);
  k.glow(const Offset(0, -30), 94, Color.fromRGBO(120, 50, 220, .42 + .1 * k.wave(1)));
  k.halo(68, Color.fromRGBO(170, 90, 255, .42 + .14 * k.wave(2)));
  final flap = k.wave(1, .1) * .8 + .2 * k.wave(2);
  k.both((side) {
    k.placed(
      const Offset(30, 4),
      () => _c1aWing(k, flap, const [Color(0xFF0B0716), Color(0xFF2A2150), Color(0xFF3F3378), Color(0xFF5A4AA8)], tattered: true, seed: 4, ink: 2, rim: const Color(0xFF9466FF)),
      scale: 1.18,
      turn: .18,
    );
  });
  // Motes of dark feather sinking.
  k.each(7, 6, (i, dice, life) {
    final at = Offset((dice.nextDouble() * 2 - 1) * 84 + 5 * math.sin(2 * math.pi * (life * 2 + i / 7)), -30 + 110 * life);
    final fade = math.sin(math.pi * life);
    final mote = Path();
    _c1aPetal(mote, at, 1.2 + 2 * math.pi * life * (i.isEven ? 1 : -1), 7 + 4 * dice.nextDouble(), 3.6);
    k.cel(mote, const Color(0xFF15121F).withValues(alpha: fade), const Color(0xFF8A5CFF).withValues(alpha: fade * .8), 1.1);
  });
  k.done();
}

void _c1aFallenFront(Canvas canvas, Size size, Rect picture, double t) {
  final k = _C1a(canvas, picture, t);
  const ink = Color(0xFF07050E), iron = Color(0xFF30264C), ironDark = Color(0xFF1A1428), edge = Color(0xFFC29AFF), hot = Color(0xFFF0DCFF);
  final bob = 2.4 * k.wave(1);
  const rx = 37.0, ry = 10.5;
  Offset on(double deg) => Offset(math.cos(deg * _c1aDeg) * rx, math.sin(deg * _c1aDeg) * ry);
  void piece(double from, double to, bool near) {
    final box = Rect.fromCenter(center: Offset.zero, width: rx * 2, height: ry * 2);
    final a = from * _c1aDeg, sweep = (to - from) * _c1aDeg;
    canvas.drawArc(box, a, sweep, false, k._pen..color = ink..strokeWidth = near ? 11.5 : 8.5..strokeCap = StrokeCap.butt);
    canvas.drawArc(box, a, sweep, false, k._pen..color = near ? iron : ironDark..strokeWidth = near ? 8 : 5.5);
    canvas.drawArc(box.shift(Offset(0, near ? -2.4 : -1.6)), a + .06, sweep - .12, false, k._pen..color = near ? edge : const Color(0xFF6B4BC8)..strokeWidth = near ? 2.3 : 1.5);
    k._pen.strokeCap = StrokeCap.round;
  }

  void thorns(List<double> at, bool near) {
    final path = Path();
    for (final deg in at) {
      final p = on(deg), out = Offset(math.cos(deg * _c1aDeg), math.sin(deg * _c1aDeg) * .55 + (near ? .45 : -.7));
      final tip = p + out / out.distance * (near ? 13 : 11), along = Offset(-math.sin(deg * _c1aDeg) * rx, math.cos(deg * _c1aDeg) * ry);
      final half = along / along.distance * 4;
      path
        ..moveTo(p.dx - half.dx, p.dy - half.dy)
        ..lineTo(tip.dx, tip.dy)
        ..lineTo(p.dx + half.dx, p.dy + half.dy)
        ..close();
    }
    k.cel(path, near ? iron : ironDark, near ? ink : const Color(0xFF6B4BC8), near ? 2.4 : 1.6);
  }

  k.placed(Offset(0, -70 + bob), () {
    // The light inside it.
    k.glow(Offset.zero, 34, Color.fromRGBO(170, 90, 255, .5 + .2 * k.wave(2)));
    // The far half, then the near half over it, each broken.
    thorns(const [205, 240, 300, 335], false);
    piece(180, 252, false);
    piece(268, 360, false);
    thorns(const [8, 82, 112, 150, 175], true);
    piece(0, 26, true);
    piece(64, 180, true);
    // The broken ends glow.
    for (final (deg, phase) in const [(26.0, .0), (64.0, .4), (252.0, .2), (268.0, .7)]) {
      k.sparkle(on(deg), 3 + 2.2 * k.pulse(3, phase), hot, math.pi / 4);
    }
  }, turn: -.1);
  // The piece that broke away drifts by itself.
  k.placed(Offset(27 + 1.5 * k.wave(1, .3), -57 + bob * .4 + 2.5 * k.wave(2, .2)), () {
    final shard = Path()
      ..moveTo(-7, -2.5)
      ..lineTo(5, -4)
      ..lineTo(8, .5)
      ..lineTo(-4, 3.5)
      ..close();
    k.cel(shard, iron, ink, 2.4);
    k.line(const Offset(-5, -1.6), const Offset(4.5, -2.8), edge, 1.3);
  }, turn: .5 + .25 * k.wave(1, .6));
  k.done();
}

// ---- Angel ----
// White feathered wings behind the picture that flap gently, a golden halo floating above it with a glint running
// round, motes of light rising and a downy feather drifting down.

void _c1aAngelBehind(Canvas canvas, Size size, Rect picture, double t) {
  final k = _C1a(canvas, picture, t);
  k.glow(const Offset(0, -14), 104, Color.fromRGBO(255, 232, 170, .34 + .08 * k.wave(1)));
  k.halo(68, Color.fromRGBO(255, 246, 210, .55 + .12 * k.wave(1)));
  final flap = .75 * k.wave(1) + .25 * k.wave(2, .1);
  k.both((side) {
    k.placed(
      const Offset(30, 6),
      () => _c1aWing(k, flap, const [Color(0xFF8C9FE0), Color(0xFFD5E0FF), Color(0xFFF1F5FF), Color(0xFFFFFFFF)], ink: 2.4),
      scale: 1.16,
      turn: .1 - flap * .05,
    );
  });
  k.done();
}

void _c1aAngelFront(Canvas canvas, Size size, Rect picture, double t) {
  final k = _C1a(canvas, picture, t);
  const ink = Color(0xFF9A6410), gold = Color(0xFFFFD45A), dark = Color(0xFFE5A52E), light = Color(0xFFFFF6C8);
  final bob = 2.2 * k.wave(1, .15);
  k.placed(Offset(0, -69 + bob), () {
    final box = Rect.fromCenter(center: Offset.zero, width: 58, height: 16);
    k.glow(Offset.zero, 38, Color.fromRGBO(255, 220, 110, .55 + .15 * k.wave(2)));
    k._pen.strokeCap = StrokeCap.butt;
    // The far half of the ring, then the near half over it.
    canvas.drawArc(box, math.pi, math.pi, false, k._pen..color = ink..strokeWidth = 7.6);
    canvas.drawArc(box, math.pi, math.pi, false, k._pen..color = dark..strokeWidth = 4.6);
    canvas.drawArc(box, 0, math.pi, false, k._pen..color = ink..strokeWidth = 9);
    canvas.drawArc(box, 0, math.pi, false, k._pen..color = gold..strokeWidth = 6);
    canvas.drawArc(box.shift(const Offset(0, -1.6)), .35, math.pi - .7, false, k._pen..color = light..strokeWidth = 1.8);
    k._pen.strokeCap = StrokeCap.round;
    // A glint running round it.
    final a = 2 * math.pi * k.loop(1);
    k.sparkle(Offset(math.cos(a) * 29, math.sin(a) * 8), math.sin(a) > 0 ? 6.5 : 4, Colors.white, math.pi / 4 + a);
  });
  // Motes of light rising.
  k.each(7, 5, (i, dice, life) {
    final at = Offset((dice.nextDouble() * 2 - 1) * 78 + 4 * math.sin(2 * math.pi * (life + i / 7)), 40 - 110 * life);
    if (at.distance < 52) return;
    k.sparkle(at, (2.6 + 2.6 * dice.nextDouble()) * math.sin(math.pi * life), i.isEven ? light : Colors.white, math.pi / 4 * i);
  });
  // A downy feather drifting down past the left side.
  final life = k.loop(1, .3), fade = math.sin(math.pi * life);
  k.placed(
    Offset(-62 + 9 * math.sin(2 * math.pi * life * 2), -44 + 124 * life),
    () => _c1aFeather(k, 22, Colors.white.withValues(alpha: fade), const Color(0xFFD5E0FF).withValues(alpha: fade), const Color(0xFF8C9FE0).withValues(alpha: fade)),
    turn: 1.2 + .8 * math.sin(2 * math.pi * life * 2 + 1.5),
  );
  k.done();
}

// ---- Cat ears ----
// Two white cat ears with pink insides on top of the picture (one twitches twice, the other answers once), and a
// pink collar along the lower rim with a bow and a golden bell that swings.

/// A ribbon bow tied at (0, 0), each loop [s] long.
void _c1aBow(_C1a k, double s, Color color, Color dark, Color ink) {
  final tails = Path(), loops = Path(), folds = Path();
  for (final side in const [-1.0, 1.0]) {
    _c1aPetal(tails, Offset.zero, math.pi / 2 - side * .55, s * 1.05, s * .5, notch: true, belly: .6);
    loops
      ..moveTo(0, 0)
      ..cubicTo(side * s * .45, -s * .8, side * s * 1.25, -s * .7, side * s * 1.15, 0)
      ..cubicTo(side * s * 1.25, s * .65, side * s * .45, s * .65, 0, 0)
      ..close();
    _c1aPetal(folds, Offset(side * s * .1, 0), side > 0 ? 0 : math.pi, s * .72, s * .34, belly: .6);
  }
  k.cel(tails, dark, ink, 2.2);
  k.cel(loops, color, ink, 2.2);
  k.fill(folds, dark);
  k.disc(Offset.zero, s * .3, ink);
  k.disc(Offset.zero, s * .2, color);
}

/// The right ear, standing on the rim; [twitch] turns it about its foot.
void _c1aCatEar(_C1a k, double twitch) {
  const ink = Color(0xFF4A3558), white = Color(0xFFFFFFFF), shade = Color(0xFFD8D0F0), pink = Color(0xFFFF9EC4), deep = Color(0xFFF2709F);
  k.placed(const Offset(29, -37), () {
    final ear = Path()
      ..moveTo(-18, -9)
      ..quadraticBezierTo(-10, -31, 7, -39)
      ..quadraticBezierTo(11.5, -40.5, 13, -36)
      ..quadraticBezierTo(22, -14, 17, 15)
      ..quadraticBezierTo(-2, 8, -18, -9)
      ..close();
    k.cel(ear, white, ink, 3.2);
    k.fill(
      Path()
        ..moveTo(11, -38)
        ..quadraticBezierTo(22, -14, 17, 15)
        ..quadraticBezierTo(12, 12, 9, 9)
        ..quadraticBezierTo(15, -12, 11, -38)
        ..close(),
      shade,
    );
    final inner = Path()
      ..moveTo(-9, -8)
      ..quadraticBezierTo(-4, -22, 7, -30)
      ..quadraticBezierTo(12, -10, 9, 6)
      ..quadraticBezierTo(-1, 2, -9, -8)
      ..close();
    k.fill(inner, pink);
    k.fill(
      Path()
        ..moveTo(-9, -8)
        ..quadraticBezierTo(0, -6, 9.4, -2)
        ..lineTo(9, 6)
        ..quadraticBezierTo(-1, 2, -9, -8)
        ..close(),
      deep,
    );
    // Tufts of fur over the inside.
    k.fill(
      Path()
        ..moveTo(-11, -8)
        ..lineTo(-1, -15)
        ..lineTo(-3.5, -6)
        ..lineTo(4, -9)
        ..lineTo(1.5, 1)
        ..close(),
      white,
    );
  }, turn: twitch);
}

void _c1aCatEarsBehind(Canvas canvas, Size size, Rect picture, double t) {
  final k = _C1a(canvas, picture, t);
  k.halo(66, Color.fromRGBO(255, 150, 200, .42 + .12 * k.wave(1)));
  k.done();
}

void _c1aCatEarsFront(Canvas canvas, Size size, Rect picture, double t) {
  final k = _C1a(canvas, picture, t);
  const ink = Color(0xFF4A3558);
  final sway = .025 * k.wave(2);
  _c1aCatEar(k, sway + .3 * (k.bump(.5, .57) + k.bump(.59, .66)));
  canvas.save();
  canvas.scale(-1, 1);
  _c1aCatEar(k, -sway + .26 * k.bump(.08, .16));
  canvas.restore();
  // The collar along the lower rim.
  k._pen.strokeCap = StrokeCap.butt;
  k.arc(50, 38 * _c1aDeg, 104 * _c1aDeg, ink, 8.4);
  k.arc(50, 39 * _c1aDeg, 102 * _c1aDeg, const Color(0xFFFF6FA5), 5.4);
  k.arc(51.6, 41 * _c1aDeg, 98 * _c1aDeg, const Color(0xFFFFB3D0), 1.4);
  k._pen.strokeCap = StrokeCap.round;
  // The bow, and the bell swinging under it.
  final swing = .26 * k.wave(2, .1) + .5 * k.bump(.52, .7) * math.sin(2 * math.pi * t * 10);
  k.placed(const Offset(0, 50), () {
    k.placed(Offset.zero, () {
      const gold = Color(0xFFFFCB3D), goldDark = Color(0xFFE0951A), goldInk = Color(0xFF7A4A00);
      const bell = Offset(0, 14.5);
      k.disc(bell, 10.4, goldInk);
      k.disc(bell, 8.6, gold);
      canvas.drawArc(Rect.fromCircle(center: bell, radius: 8.6), .2, math.pi - .4, false, k._fill..color = goldDark);
      k.line(bell + const Offset(-8.4, 0), bell + const Offset(8.4, 0), goldInk, 1.5);
      k.disc(bell + const Offset(0, 3.6), 1.8, goldInk);
      k.line(bell + const Offset(0, 3.6), bell + const Offset(0, 8), goldInk, 1.6);
      k.oval(bell + const Offset(-3.6, -4.4), 4.4, 2.6, const Color(0xFFFFF6C8));
    }, turn: swing);
    _c1aBow(k, 10.5, const Color(0xFFFF6FA5), const Color(0xFFDB4583), ink);
  });
  // A twinkle off the bell now and then.
  k.sparkle(const Offset(11, 58), 5.5 * k.bump(.2, .36), Colors.white, math.pi / 4);
  k.sparkle(const Offset(-12, 68), 4.5 * k.bump(.7, .86), Colors.white, math.pi / 4);
  k.done();
}

// ---- Bunny ears ----
// Two long white ears on top of the picture, the left one upright and swaying, the right one flopped over and
// bobbing, with a little flower tucked at the foot of one and petals of light floating up.

/// A long ear along [spine]: narrow at its foot, widest past half way, round at its tip; pink inside if [inside].
void _c1aBunnyEar(_C1a k, List<Offset> spine, double width, {bool inside = true, double foot = .5}) {
  const ink = Color(0xFF574766), white = Color(0xFFFFFFFF), shade = Color(0xFFDAD4F0), pink = Color(0xFFFFA9C9), deep = Color(0xFFF583AE);
  double half(double f) => width * (foot + (1 - foot) * math.sin(math.pi * math.min(1, f * 1.25) * .5)) * math.pow(math.sin(math.pi * (.5 + .5 * math.pow(f, 2.2))), .55);
  final ear = _C1aRibbon(spine, half);
  k.cel(ear.path, white, ink, 3.2);
  k.fill(ear.band(.72, 1, .05, .98), shade);
  if (inside) {
    k.fill(ear.band(.26, .74, .1, .84), pink);
    k.fill(ear.band(.5, .74, .1, .8), deep);
  }
}

void _c1aBunnyBehind(Canvas canvas, Size size, Rect picture, double t) {
  final k = _C1a(canvas, picture, t);
  k.halo(66, Color.fromRGBO(255, 170, 210, .4 + .1 * k.wave(1)));
  k.done();
}

void _c1aBunnyFront(Canvas canvas, Size size, Rect picture, double t) {
  final k = _C1a(canvas, picture, t);
  const ink = Color(0xFF574766);
  final sway = k.wave(1), bob = k.wave(2, .2);
  // The upright ear, swaying from its foot.
  _c1aBunnyEar(k, _c1aCurve(const Offset(-19, -41), Offset(-27 + sway, -64), Offset(-32 + sway * 3, -92), Offset(-23 + sway * 5, -112 + sway.abs()), 18), 11.5);
  // The flopped ear: up to the fold, then its tip hanging over, seen from behind.
  final fold = Offset(31 + sway * 1.5, -84 + bob);
  _c1aBunnyEar(k, _c1aCurve(const Offset(18, -42), Offset(21, -56), Offset(27 + sway, -72), fold, 12), 13, foot: .55);
  final tip = Offset(64 + bob * 1.5, -62 + bob * 4);
  final flop = _C1aRibbon(
    _c1aCurve(fold + const Offset(-4, 2), fold + const Offset(8, -14), Offset(tip.dx - 6, tip.dy - 22), tip, 14),
    (f) => 11.5 * math.pow(math.sin(math.pi * (.5 + .5 * math.pow(f, 2))), .5) * (.8 + .2 * math.min(1, f * 3)),
  );
  k.cel(flop.path, Colors.white, ink, 3.2);
  k.fill(flop.band(0, .3, .1, .97), const Color(0xFFDAD4F0));
  // A little flower tucked at the foot of the upright ear.
  k.placed(const Offset(-33, -39), () {
    final leaves = Path();
    _c1aPetal(leaves, Offset.zero, 2.5, 13, 7);
    _c1aPetal(leaves, Offset.zero, -2.2, 12, 6.5);
    k.cel(leaves, const Color(0xFF6BCB7A), const Color(0xFF2E6B3E), 1.8);
    final petals = Path();
    for (var i = 0; i < 5; i++) {
      _c1aPetal(petals, Offset.zero, 2 * math.pi * i / 5 + .1 * sway, 8.6, 8, belly: .6);
    }
    k.cel(petals, const Color(0xFFFF7FB2), const Color(0xFFB03A72), 2);
    k.disc(Offset.zero, 2.9, const Color(0xFFFFE07A));
  }, turn: .12 * sway);
  // Soft lights floating up.
  k.each(6, 8, (i, dice, life) {
    final at = Offset((dice.nextDouble() * 2 - 1) * 70 + 4 * math.sin(2 * math.pi * (life + i / 6)), 30 - 100 * life);
    if (at.distance < 54) return;
    k.sparkle(at, (2.6 + 2.4 * dice.nextDouble()) * math.sin(math.pi * life), i.isEven ? const Color(0xFFFFD0E4) : Colors.white, math.pi / 4 * i);
  });
  k.done();
}

// ---- Sakura ----
// A cherry branch curving up round the left of the picture, in bloom: flowers and buds on it, some over the rim,
// and petals coming loose and falling past the sides.

/// A cherry blossom [r] across at (0, 0): five notched petals, a deep heart and its stamens.
void _c1aBlossom(_C1a k, double r, [double turn = 0]) {
  final petals = Path(), heart = Path();
  for (var i = 0; i < 5; i++) {
    final a = turn + 2 * math.pi * i / 5;
    _c1aPetal(petals, Offset.zero, a, r, r * .98, notch: true, belly: .55);
    _c1aPetal(heart, Offset.zero, a, r * .5, r * .3, belly: .5);
  }
  k.cel(petals, const Color(0xFFFFD3E4), const Color(0xFFD95C93), r * .17);
  k.fill(heart, const Color(0xFFF2609B));
  k.disc(Offset.zero, r * .17, const Color(0xFFFFE27A));
}

List<Offset> _c1aSakuraBranch(double sway) =>
    _c1aCurve(const Offset(-52, 66), Offset(-80, 18), Offset(-66 + sway, -44), Offset(-12 + sway * 2, -66 + sway), 22);

void _c1aSakuraBehind(Canvas canvas, Size size, Rect picture, double t) {
  final k = _C1a(canvas, picture, t);
  const ink = Color(0xFF2B1510), bark = Color(0xFF6A3E2E), barkLight = Color(0xFF9A6248);
  k.halo(68, Color.fromRGBO(255, 150, 195, .45 + .1 * k.wave(1)));
  final sway = k.wave(1);
  final branch = _C1aRibbon(_c1aSakuraBranch(sway), (f) => 5.6 - 4.2 * f);
  // Twigs off the branch, then the branch over them.
  final twigs = Path();
  for (final (at, angle, length) in const [(.3, -2.7, 17.0), (.52, -2.2, 20.0), (.74, -1.9, 16.0), (.9, -.2, 12.0)]) {
    final from = branch.at(at), to = from + Offset.fromDirection(angle + .04 * sway, length);
    final n = Offset.fromDirection(angle + math.pi / 2, 1.5);
    twigs
      ..moveTo(from.dx - n.dx, from.dy - n.dy)
      ..lineTo(to.dx, to.dy)
      ..lineTo(from.dx + n.dx, from.dy + n.dy)
      ..close();
  }
  k.cel(twigs, bark, ink, 2.2);
  k.cel(branch.path, bark, ink, 2.6);
  k.fill(branch.band(.12, .42, .03, .9), barkLight);
  // Flowers and buds on the outer side.
  for (final (at, angle, length, r) in const [(.3, -2.7, 19.0, 9.5), (.52, -2.2, 22.0, 11.0), (.74, -1.9, 18.0, 8.5), (.08, 3.0, 6.0, 8.0)]) {
    k.placed(branch.at(at) + Offset.fromDirection(angle + .04 * sway, length), () => _c1aBlossom(k, r, .3 * angle + .1 * sway));
  }
  final buds = Path();
  for (final (at, angle) in const [(.4, -2.9), (.63, -2.4), (.84, -1.2), (.97, -.5)]) {
    _c1aPetal(buds, branch.at(at), angle, 8.5, 5.4, belly: .55);
  }
  k.cel(buds, const Color(0xFFF2609B), const Color(0xFF9A2A5E), 1.8);
  k.done();
}

void _c1aSakuraFront(Canvas canvas, Size size, Rect picture, double t) {
  final k = _C1a(canvas, picture, t);
  final sway = k.wave(1);
  final branch = _C1aRibbon(_c1aSakuraBranch(sway), (f) => 5.6 - 4.2 * f);
  // Flowers that hang over the picture's rim.
  for (final (at, across, r, turn) in const [(.2, -1.6, 12.5, .2), (.44, -1.9, 10.0, .9), (.66, -2.2, 12.0, .5), (.86, -2.4, 9.0, 1.3), (1.0, 0.0, 10.0, .0)]) {
    final a = branch.angle(at) + math.pi / 2;
    k.placed(branch.at(at) - Offset.fromDirection(a, across * 5), () => _c1aBlossom(k, r, turn + .12 * k.wave(1, at)));
  }
  // Petals coming loose and falling past the sides, turning over as they go.
  k.each(9, 12, (i, dice, life) {
    final lane = i % 3 == 0 ? 48 + 26 * dice.nextDouble() : -(46 + 34 * dice.nextDouble());
    final at = Offset(lane + 7 * math.sin(2 * math.pi * (life * 2 + dice.nextDouble())) + 10 * life, -70 + 150 * life);
    final fade = life < .1 ? life / .1 : (life > .85 ? (1 - life) / .15 : 1.0);
    final flip = math.cos(2 * math.pi * (life * 3 + dice.nextDouble()));
    final petal = Path();
    _c1aPetal(petal, Offset.zero, 0, 8 + 3 * dice.nextDouble(), 6.5 * (.25 + .75 * flip.abs()), notch: true, belly: .55);
    k.placed(at, () => k.cel(petal, (flip > 0 ? const Color(0xFFFFD3E4) : const Color(0xFFFF9EC4)).withValues(alpha: fade), const Color(0xFFD95C93).withValues(alpha: fade), 1.2), turn: 2 * math.pi * (life + dice.nextDouble()));
  });
  k.done();
}

// ---- Butterflies ----
// Three butterflies: one settled on the rim, slowly opening and closing its wings, one fluttering round behind
// the picture and one in front of it, each trailing glitter.

/// A butterfly at (0, 0) heading up, about 30 across with its wings [open] (0 shut, 1 flat).
void _c1aButterfly(_C1a k, double open, Color wing, Color light, Color edge) {
  for (final side in const [-1.0, 1.0]) {
    k.canvas.save();
    k.canvas.scale(side * (.16 + .84 * open), 1);
    final outer = Path()
      ..moveTo(0, -3)
      ..cubicTo(5, -17, 19, -19, 17.5, -7)
      ..cubicTo(17, -2, 9, 0, 1, 0)
      ..cubicTo(8, 1, 13.5, 5, 11.5, 10.5)
      ..cubicTo(9.5, 15.5, 3, 12, 0, 3)
      ..close();
    k.fill(outer, edge);
    final inner = Path()
      ..moveTo(1.5, -4)
      ..cubicTo(6, -13.5, 15.5, -15, 14.3, -7.5)
      ..cubicTo(13.5, -3.5, 8, -2, 2, -1.6)
      ..close()
      ..moveTo(2, 1.6)
      ..cubicTo(7, 2.2, 10.5, 5.5, 9.2, 9.2)
      ..cubicTo(7.6, 12, 3.6, 9, 2, 1.6)
      ..close();
    k.fill(inner, wing);
    k.fill(
      Path()
        ..moveTo(2.2, -4.6)
        ..cubicTo(5, -10, 10, -11.5, 9.5, -7)
        ..cubicTo(8, -4.5, 5, -3.6, 2.2, -4.6)
        ..close(),
      light,
    );
    k.disc(const Offset(14.3, -12.6), 1.3, Colors.white);
    k.disc(const Offset(15.4, -8.6), 1, Colors.white);
    k.canvas.restore();
  }
  // Body and feelers.
  k.stroke(
    Path()
      ..moveTo(-.6, -7)
      ..quadraticBezierTo(-3, -12, -5.5, -13.5)
      ..moveTo(.6, -7)
      ..quadraticBezierTo(3, -12, 5.5, -13.5),
    edge,
    1,
  );
  k.canvas.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTRB(-1.7, -8, 1.7, 8), const Radius.circular(1.7)), k._fill..color = edge);
}

/// Where a butterfly that flutters round [c] is at [at] of its loop, and which way it heads.
(Offset, double) _c1aFlutter(Offset c, double rx, double ry, double at, double phase) {
  Offset where(double x) =>
      c + Offset(rx * math.sin(2 * math.pi * (x + phase)), ry * math.sin(2 * math.pi * (2 * x + phase * .5)) + 2.5 * math.sin(2 * math.pi * 6 * x));
  final here = where(at), d = where(at + .004) - where(at - .004);
  return (here, d.direction + math.pi / 2);
}

void _c1aFlier(_C1a k, Offset c, double rx, double ry, double phase, double scale, Color wing, Color light, Color edge) {
  final (at, heading) = _c1aFlutter(c, rx, ry, k.t, phase);
  // Glitter left behind on its way.
  for (var i = 1; i <= 4; i++) {
    final (was, _) = _c1aFlutter(c, rx, ry, k.t - i * .022, phase);
    k.sparkle(was + Offset(0, i * 1.5), (4.2 - i * .7) * (.6 + .4 * k.pulse(6, i * .3)), i.isOdd ? Colors.white : light, math.pi / 4 * i);
  }
  k.placed(at, () => _c1aButterfly(k, math.cos(2 * math.pi * (k.t * 15 + phase)).abs(), wing, light, edge), turn: heading * .55, scale: scale);
}

void _c1aButterfliesBehind(Canvas canvas, Size size, Rect picture, double t) {
  final k = _C1a(canvas, picture, t);
  k.halo(66, Color.fromRGBO(150, 200, 255, .36 + .1 * k.wave(1)));
  _c1aFlier(k, const Offset(-36, -52), 32, 14, .2, 1.4, const Color(0xFF4CBCFF), const Color(0xFFC4F0FF), const Color(0xFF16306E));
  k.done();
}

void _c1aButterfliesFront(Canvas canvas, Size size, Rect picture, double t) {
  final k = _C1a(canvas, picture, t);
  // The one settled on the rim, opening its wings slowly.
  final open = .3 + .7 * k.pulse(2);
  k.placed(_c1aPolar(-40 * _c1aDeg, 55), () {
    _c1aButterfly(k, open, const Color(0xFFFF7EC4), const Color(0xFFFFD0EA), const Color(0xFF7A1F5C));
  }, turn: .8, scale: 1.7);
  _c1aFlier(k, const Offset(-46, 46), 22, 13, .6, 1.4, const Color(0xFFFFB83A), const Color(0xFFFFEFB0), const Color(0xFF6B330A));
  // Glitter in the air.
  k.each(9, 14, (i, dice, life) {
    final at = _c1aPolar(2 * math.pi * dice.nextDouble(), 58 + 22 * dice.nextDouble()) + Offset(0, -8 * life);
    k.sparkle(at, (2.4 + 2.6 * dice.nextDouble()) * math.sin(math.pi * life), const [Colors.white, Color(0xFFFFE9A0), Color(0xFFC4F0FF)][i % 3], math.pi / 4 * i);
  }, speed: 2);
  k.done();
}

// ---- Heart orbit ----
// Glossy hearts circling the picture on a tilted ring: small as they pass behind it at the top, big as they come
// round in front of its lower rim, with twinkles strung along their way.

const _c1aHeartCount = 5;

/// Where something is on the hearts' ring at [a] (radians): its place, and how near it is (-1 far to 1 near).
(Offset, double) _c1aHeartOrbit(double a) {
  const tilt = -.17;
  final x = 67 * math.cos(a), y = 29 * math.sin(a);
  return (Offset(x * math.cos(tilt) - y * math.sin(tilt), 16 + x * math.sin(tilt) + y * math.cos(tilt)), math.sin(a) + 1e-9);
}

void _c1aHeartsLayer(_C1a k, bool front) {
  // Twinkles strung along the ring.
  for (var i = 0; i < 10; i++) {
    final (at, near) = _c1aHeartOrbit(2 * math.pi * (i + .5) / 10);
    if ((near >= 0) != front) continue;
    k.sparkle(at, (2.6 + near) * (.35 + .65 * k.pulse(3, i * .37)), i.isEven ? Colors.white : const Color(0xFFFFC4DC), math.pi / 4);
  }
  for (var i = 0; i < _c1aHeartCount; i++) {
    final (at, near) = _c1aHeartOrbit(2 * math.pi * (k.t + i / _c1aHeartCount));
    if ((near >= 0) != front) continue;
    final s = 17 + 5.5 * near;
    final (base, light, ink) = const [
      (Color(0xFFFF4F8E), Color(0xFFFF8DB6), Color(0xFF9E1248)),
      (Color(0xFFFF3B5C), Color(0xFFFF7E8E), Color(0xFF9A0F2C)),
      (Color(0xFFFF7FC0), Color(0xFFFFB4DA), Color(0xFFB02A78)),
    ][i % 3];
    k.placed(at, () {
      final heart = _c1aHeartPath(Offset.zero, s);
      k.cel(heart, base, ink, s * .14);
      k.fill(_c1aHeartPath(Offset(-s * .05, -s * .07), s * .74), light);
      k.fill(_c1aHeartPath(Offset(s * .02, s * .0), s * .6), base);
      // The gloss: a bright streak on the upper left lobe and a dot.
      k.placed(Offset(-s * .2, -s * .2), () => k.oval(Offset.zero, s * .26, s * .13, Colors.white), turn: -.7);
      k.disc(Offset(-s * .03, -s * .1), s * .04, Colors.white);
    }, turn: .16 * k.wave(2, i / _c1aHeartCount) - .1);
  }
}

void _c1aHeartsBehind(Canvas canvas, Size size, Rect picture, double t) {
  final k = _C1a(canvas, picture, t);
  k.halo(68, Color.fromRGBO(255, 100, 160, .45 + .12 * k.wave(2)));
  // Little hearts floating up behind the upper half.
  k.each(6, 17, (i, dice, life) {
    final at = _c1aPolar((-90 + (dice.nextDouble() * 2 - 1) * 75) * _c1aDeg, 50 + 32 * life) + Offset(3 * math.sin(2 * math.pi * (life * 2 + i / 6)), 0);
    final s = (7 + 4 * dice.nextDouble()) * math.sin(math.pi * math.min(1, life * 1.4));
    if (s < .6) return;
    k.cel(_c1aHeartPath(at, s), (i.isEven ? const Color(0xFFFF7FB0) : const Color(0xFFFFB4D4)).withValues(alpha: 1 - life * life), const Color(0xFFB02A68).withValues(alpha: 1 - life * life), 1.5);
  });
  _c1aHeartsLayer(k, false);
  k.done();
}

void _c1aHeartsFront(Canvas canvas, Size size, Rect picture, double t) {
  final k = _C1a(canvas, picture, t);
  _c1aHeartsLayer(k, true);
  k.done();
}

// ---- Star tiara ----
// A golden tiara on top of the picture: five points, a star gem on the tallest that pulses, round gems and pearls
// on the others, pink ribbons streaming from its ends behind the picture, twinkles.

void _c1aTiaraBehind(Canvas canvas, Size size, Rect picture, double t) {
  final k = _C1a(canvas, picture, t);
  k.halo(68, Color.fromRGBO(255, 190, 220, .45 + .1 * k.wave(1)));
  k.glow(const Offset(0, -62), 52, Color.fromRGBO(255, 230, 150, .4 + .15 * k.wave(2)));
  // The ribbons, rippling.
  k.both((side) {
    final phase = side > 0 ? .0 : .35;
    final spine = <Offset>[
      for (var i = 0; i <= 14; i++)
        () {
          final f = i / 14;
          return Offset(44 + 22 * f + 5 * f * math.sin(2 * math.pi * (f * 1.3 - t * 2 + phase)), -26 + 74 * f + 3 * f * math.cos(2 * math.pi * (f * 1.3 - t * 2 + phase)));
        }(),
    ];
    final ribbon = _C1aRibbon(spine, (f) => 5.2 + 1.2 * f);
    final end = ribbon.at(1), a = ribbon.angle(1);
    // A swallow-tailed end.
    final tail = Path()
      ..moveTo(ribbon.at(1, 0).dx, ribbon.at(1, 0).dy)
      ..lineTo((ribbon.at(1, 0) + Offset.fromDirection(a, 9)).dx, (ribbon.at(1, 0) + Offset.fromDirection(a, 9)).dy)
      ..lineTo((end + Offset.fromDirection(a, 2)).dx, (end + Offset.fromDirection(a, 2)).dy)
      ..lineTo((ribbon.at(1, 1) + Offset.fromDirection(a, 9)).dx, (ribbon.at(1, 1) + Offset.fromDirection(a, 9)).dy)
      ..lineTo(ribbon.at(1, 1).dx, ribbon.at(1, 1).dy)
      ..close();
    final shape = ribbon.path..addPath(tail, Offset.zero);
    k.cel(shape, const Color(0xFFFF8FC2), const Color(0xFFA8326E), 2.4);
    k.fill(ribbon.band(.6, 1), const Color(0xFFE5609C));
    k.fill(ribbon.band(.12, .3, .05, .95), const Color(0xFFFFC8E0));
  });
  k.done();
}

void _c1aTiaraFront(Canvas canvas, Size size, Rect picture, double t) {
  final k = _C1a(canvas, picture, t);
  const ink = Color(0xFF8A560A), gold = Color(0xFFFFD45A), dark = Color(0xFFE5A22C), light = Color(0xFFFFF6C8);
  // The tiara's outline: along the rim underneath, up and down its five points on top.
  const from = -152.0, to = -28.0;
  const peaks = [(-136.0, 10.0), (-114.0, 17.0), (-90.0, 28.0), (-66.0, 17.0), (-44.0, 10.0)];
  final shape = Path();
  final foot = _c1aArcPoints(46.5, from * _c1aDeg, to * _c1aDeg, steps: 20);
  shape.moveTo(foot.first.dx, foot.first.dy);
  for (final p in foot.skip(1)) {
    shape.lineTo(p.dx, p.dy);
  }
  var at = to;
  final end = _c1aPolar(to * _c1aDeg, 53.5);
  shape.lineTo(end.dx, end.dy);
  for (final (deg, tall) in peaks.reversed) {
    // Up the near side of the point, round its tip, down to the next dip.
    final dip = _c1aPolar((deg - 11) * _c1aDeg, 54.5), tip = _c1aPolar(deg * _c1aDeg, 53.5 + tall);
    final rise = _c1aPolar((at + deg) / 2 * _c1aDeg + .02, 54.5 + tall * .2), fall = _c1aPolar((deg - 5.5) * _c1aDeg, 54.5 + tall * .2);
    shape
      ..quadraticBezierTo(rise.dx, rise.dy, tip.dx, tip.dy)
      ..quadraticBezierTo(fall.dx, fall.dy, dip.dx, dip.dy);
    at = deg - 11;
  }
  final last = _c1aPolar(from * _c1aDeg, 53.5);
  shape
    ..lineTo(last.dx, last.dy)
    ..close();
  k.cel(shape, gold, ink, 3);
  // The band along its foot, and the light on it.
  k._pen.strokeCap = StrokeCap.butt;
  k.arc(48.6, from * _c1aDeg, (to - from) * _c1aDeg, dark, 4.2);
  k.arc(51.6, (from + 3) * _c1aDeg, (to - from - 6) * _c1aDeg, light, 1.5);
  k._pen.strokeCap = StrokeCap.round;
  // A shine sweeping across the band.
  final sweep = (from + (to - from) * k.loop(1)) * _c1aDeg;
  k.arc(48.6, sweep - .09, .18, Colors.white.withValues(alpha: math.sin(math.pi * k.loop(1))), 3.4);
  // Gems: pearls on the outer points, round gems on the next, the star on the tallest.
  for (final (deg, tall) in const [(-136.0, 10.0), (-44.0, 10.0)]) {
    final p = _c1aPolar(deg * _c1aDeg, 54.5 + tall);
    k.disc(p, 4.2, ink);
    k.disc(p, 3, Colors.white);
  }
  for (final (deg, color, phase) in const [(-114.0, Color(0xFFFF5FA8), .0), (-66.0, Color(0xFF5FC8FF), .5)]) {
    final p = _c1aPolar(deg * _c1aDeg, 58);
    k.disc(p, 5.2, ink);
    k.disc(p, 3.9, color);
    k.disc(p + const Offset(-1.3, -1.4), 1.3, Colors.white);
    k.sparkle(p + const Offset(2, -3), 5 * k.bump(phase + .1, phase + .3), Colors.white, math.pi / 4);
  }
  final star = const Offset(0, -76), beat = k.pulse(2);
  k.glow(star, 20 + 6 * beat, Color.fromRGBO(255, 150, 220, .55));
  k.cel(_c1aStarPath(star, 12.5 + beat, inner: .5), const Color(0xFFFF7FCB), const Color(0xFF9E1F74), 2.8);
  k.fill(_c1aStarPath(star + const Offset(-.6, -.8), 8, inner: .5), const Color(0xFFFFC4EA));
  k.sparkle(star + const Offset(-2.6, -3), 4.5 + 2.5 * beat, Colors.white, math.pi / 4);
  // Twinkles round it.
  k.each(7, 3, (i, dice, life) {
    final at = _c1aPolar((-90 + (dice.nextDouble() * 2 - 1) * 100) * _c1aDeg, 62 + 22 * dice.nextDouble());
    k.sparkle(at, (2.8 + 3 * dice.nextDouble()) * math.sin(math.pi * life), i.isEven ? Colors.white : light, math.pi / 4 * (i + life));
  }, speed: 2);
  k.done();
}

// ---- Sleepy cat ----
// A small ginger cat asleep on top of the picture: curled up along the rim, breathing, its tail hanging down the
// side and swishing, an ear flicking in its sleep, and little z's floating up.

void _c1aSleepyBehind(Canvas canvas, Size size, Rect picture, double t) {
  final k = _C1a(canvas, picture, t);
  k.halo(64, Color.fromRGBO(255, 190, 120, .34 + .1 * k.wave(2)));
  k.done();
}

void _c1aSleepyFront(Canvas canvas, Size size, Rect picture, double t) {
  final k = _C1a(canvas, picture, t);
  const ink = Color(0xFF5C2E10), fur = Color(0xFFF8A84C), stripe = Color(0xFFDB7A2A), cream = Color(0xFFFFEBCC), pink = Color(0xFFFF9EB0);
  final breath = k.wave(2), swish = k.wave(1), flick = k.wave(3, .2);
  // The tail, hanging down the right side.
  final tail = _C1aRibbon(
    _c1aCurve(const Offset(24, -52), const Offset(52, -56), Offset(66, -30), Offset(57 + 7 * swish, -2 + 2 * flick), 16) + [Offset(57 + 8.5 * swish + 2 * flick, 2 + 2 * flick)],
    (f) => 5.2 - 1.2 * f,
  );
  k.cel(tail.path, fur, ink, 3);
  for (final (from, to) in const [(.42, .5), (.6, .68), (.78, .86)]) {
    k.fill(tail.band(0, 1, from, to), stripe);
  }
  k.fill(tail.band(0, 1, .93, 1), cream);
  // The body, a loaf along the rim, rising and falling as it breathes.
  final rise = 1.6 * breath;
  final body = Path()
    ..moveTo(-33, -40)
    ..cubicTo(-22, -47, 18, -50, 36, -36)
    ..cubicTo(42, -46, 40, -60, 30, -66 - rise * .5)
    ..cubicTo(18, -75 - rise, -6, -75 - rise, -16, -66 - rise * .5)
    ..cubicTo(-26, -60, -38, -52, -33, -40)
    ..close();
  k.cel(body, fur, ink, 3);
  // Stripes down its back.
  final stripes = Path();
  for (final (x, lean) in const [(4.0, -.1), (15.0, .1), (25.0, .3)]) {
    _c1aPetal(stripes, Offset(x, -73.5 - rise * (x < 20 ? 1 : .7) + (x > 20 ? 3.5 : 0)), math.pi / 2 - lean, 13, 5.4, belly: .3);
  }
  k.fill(stripes, stripe);
  // The haunch tucked in at the right.
  k.stroke(
    Path()
      ..moveTo(17, -44)
      ..cubicTo(15, -56, 26, -62, 34, -55),
    ink,
    1.8,
  );
  // The head, resting at the left, with its ears.
  k.placed(Offset(-22, -59 - rise * .4), () {
    final ears = Path()
      ..moveTo(-14, -4)
      ..lineTo(-13 - 2.5 * k.bump(.3, .36), -20 + 3 * k.bump(.3, .36))
      ..lineTo(-2, -12)
      ..close()
      ..moveTo(3, -12.5)
      ..lineTo(11, -21)
      ..lineTo(14, -6)
      ..close();
    k.cel(ears, fur, ink, 3);
    k.fill(
      Path()
        ..moveTo(-11.5, -8)
        ..lineTo(-11.5 - 2 * k.bump(.3, .36), -16 + 2 * k.bump(.3, .36))
        ..lineTo(-5.5, -11.5)
        ..close()
        ..moveTo(6, -11.5)
        ..lineTo(10.3, -16.5)
        ..lineTo(11.6, -8)
        ..close(),
      pink,
    );
    final head = Path()..addOval(Rect.fromCenter(center: Offset.zero, width: 33, height: 26.5));
    k.cel(head, fur, ink, 3);
    final marks = Path();
    for (final x in const [-4.5, 0.0, 4.5]) {
      _c1aPetal(marks, Offset(x, -13.4), math.pi / 2, x == 0 ? 7.5 : 6, 2.8, belly: .3);
    }
    k.fill(marks, stripe);
    k.oval(const Offset(0, 5.6), 17, 11, cream);
    // Closed eyes, a nose, whisker dots and a blush.
    k.stroke(
      Path()
        ..moveTo(-10.5, -.6)
        ..quadraticBezierTo(-7.2, 3, -3.9, -.6)
        ..moveTo(3.9, -.6)
        ..quadraticBezierTo(7.2, 3, 10.5, -.6),
      ink,
      1.9,
    );
    k.fill(
      Path()
        ..moveTo(-1.8, 3)
        ..lineTo(1.8, 3)
        ..lineTo(0, 5.2)
        ..close(),
      const Color(0xFFE5607A),
    );
    k.stroke(
      Path()
        ..moveTo(0, 5.2)
        ..quadraticBezierTo(-1.4, 8, -3.6, 6.6)
        ..moveTo(0, 5.2)
        ..quadraticBezierTo(1.4, 8, 3.6, 6.6),
      ink,
      1.3,
    );
    k.oval(const Offset(-11.5, 4.6), 5.4, 3.2, const Color(0x99FF8FA0));
    k.oval(const Offset(11.5, 4.6), 5.4, 3.2, const Color(0x99FF8FA0));
  }, turn: -.16);
  // A paw peeping over the rim under its chin.
  final paw = Path()..addOval(Rect.fromCenter(center: const Offset(-13, -44), width: 14, height: 9.5));
  k.cel(paw, cream, ink, 2.6);
  k.stroke(
    Path()
      ..moveTo(-15.5, -41.5)
      ..lineTo(-15.5, -44)
      ..moveTo(-11, -41.3)
      ..lineTo(-11, -43.8),
    ink,
    1.1,
  );
  // z's floating up from it, each bigger than the last.
  for (var i = 0; i < 3; i++) {
    final life = k.loop(1, i / 3);
    final s = 3.2 + 5.5 * life, fade = life < .15 ? life / .15 : (1 - life) / .85;
    final at = Offset(-42 - 22 * life + 4 * math.sin(2 * math.pi * (life + i / 3)), -70 - 22 * life);
    final z = Path()
      ..moveTo(at.dx - s, at.dy - s)
      ..lineTo(at.dx + s, at.dy - s)
      ..lineTo(at.dx - s, at.dy + s)
      ..lineTo(at.dx + s, at.dy + s);
    k.stroke(z, const Color(0xFF3A4A8C).withValues(alpha: fade), 4.4);
    k.stroke(z, const Color(0xFFEAF0FF).withValues(alpha: fade), 2.2);
  }
  k.done();
}

// ---- Crown ----
// A golden crown sitting tilted on top of the picture: five points with a ball on each, a velvet cap showing
// between them, gems on its band that glint in turn and a shine sweeping across the gold.

void _c1aCrownBehind(Canvas canvas, Size size, Rect picture, double t) {
  final k = _C1a(canvas, picture, t);
  k.halo(68, Color.fromRGBO(255, 200, 80, .45 + .12 * k.wave(1)));
  k.glow(const Offset(-14, -58), 60, Color.fromRGBO(255, 210, 90, .36 + .1 * k.wave(2)));
  k.done();
}

void _c1aCrownFront(Canvas canvas, Size size, Rect picture, double t) {
  final k = _C1a(canvas, picture, t);
  const ink = Color(0xFF6B3A00), gold = Color(0xFFFFCB3D), dark = Color(0xFFE39A1C), light = Color(0xFFFFEE9A);
  canvas.save();
  canvas.rotate(-.24 + .012 * k.wave(1));
  // Tips and dips of its five points, left to right.
  const tips = [Offset(-41, -73), Offset(-21, -84), Offset(0, -92), Offset(21, -84), Offset(41, -73)];
  const dips = [Offset(-30, -62), Offset(-10.5, -66), Offset(10.5, -66), Offset(30, -62)];
  final left = _c1aPolar(-131 * _c1aDeg, 46.5), right = _c1aPolar(-49 * _c1aDeg, 46.5);
  // The velvet cap inside it.
  k.cel(
    Path()
      ..moveTo(-30, -56)
      ..quadraticBezierTo(0, -84, 30, -56)
      ..close(),
    const Color(0xFF9E1438),
    ink,
    2.4,
  );
  final shape = Path()..moveTo(left.dx, left.dy);
  for (final p in _c1aArcPoints(46.5, -131 * _c1aDeg, -49 * _c1aDeg, steps: 12).skip(1)) {
    shape.lineTo(p.dx, p.dy);
  }
  shape.lineTo(tips[4].dx, tips[4].dy);
  for (var i = 3; i >= 0; i--) {
    shape
      ..quadraticBezierTo(dips[i].dx + 3, dips[i].dy - 1, dips[i].dx, dips[i].dy)
      ..quadraticBezierTo(dips[i].dx - 3, dips[i].dy - 1, tips[i].dx, tips[i].dy);
  }
  shape.close();
  k.cel(shape, gold, ink, 3.2);
  // The shaded side of each point.
  final shades = Path();
  for (var i = 0; i < 5; i++) {
    final foot = Offset(tips[i].dx * .78, -58);
    final dip = i < 4 ? dips[i] : Offset(right.dx + 4, -56);
    shades
      ..moveTo(tips[i].dx, tips[i].dy + 2)
      ..lineTo(dip.dx - 1, dip.dy + 1)
      ..lineTo(foot.dx + 2, foot.dy)
      ..close();
  }
  k.fill(shades, dark);
  // The band along its foot.
  k._pen.strokeCap = StrokeCap.butt;
  k.arc(51.6, -130.5 * _c1aDeg, 81 * _c1aDeg, ink, 11.6);
  k.arc(51.6, -129.5 * _c1aDeg, 79 * _c1aDeg, dark, 8.4);
  k.arc(54.4, -128 * _c1aDeg, 76 * _c1aDeg, light, 1.7);
  k._pen.strokeCap = StrokeCap.round;
  // The shine sweeping across the gold.
  final sweep = k.loop(1);
  canvas.save();
  canvas.clipPath(shape);
  final x = -70 + 150 * sweep;
  k.fill(
    Path()
      ..moveTo(x, -100)
      ..lineTo(x + 8, -100)
      ..lineTo(x - 12, -30)
      ..lineTo(x - 20, -30)
      ..close(),
    Colors.white.withValues(alpha: .6),
  );
  k.fill(
    Path()
      ..moveTo(x + 13, -100)
      ..lineTo(x + 16, -100)
      ..lineTo(x - 4, -30)
      ..lineTo(x - 7, -30)
      ..close(),
    Colors.white.withValues(alpha: .45),
  );
  canvas.restore();
  // Balls on the points.
  for (final tip in tips) {
    k.disc(tip, 5.2, ink);
    k.disc(tip, 3.7, light);
  }
  // Gems on the band, each glinting in turn.
  for (final (deg, color, lit, phase) in const [
    (-113.0, Color(0xFF3FA2FF), Color(0xFFBFE2FF), .1),
    (-90.0, Color(0xFFFF3B5C), Color(0xFFFFB4C0), .4),
    (-67.0, Color(0xFF38D68A), Color(0xFFC2FFE0), .7),
  ]) {
    final p = _c1aPolar(deg * _c1aDeg, 51.6);
    k.placed(p, () {
      final gem = Path()
        ..moveTo(0, -4.6)
        ..lineTo(4.4, 0)
        ..lineTo(0, 4.6)
        ..lineTo(-4.4, 0)
        ..close();
      k.cel(gem, color, ink, 2.2);
      k.fill(
        Path()
          ..moveTo(0, -4.6)
          ..lineTo(-4.4, 0)
          ..lineTo(0, -.6)
          ..close(),
        lit,
      );
    }, turn: (deg + 90) * _c1aDeg);
    k.sparkle(p + const Offset(1.5, -2), 7.5 * k.bump(phase, phase + .2), Colors.white, math.pi / 4);
  }
  canvas.restore();
  // Twinkles round it.
  k.each(5, 9, (i, dice, life) {
    final at = _c1aPolar((-104 + (dice.nextDouble() * 2 - 1) * 70) * _c1aDeg, 66 + 26 * dice.nextDouble());
    k.sparkle(at, (3 + 3 * dice.nextDouble()) * math.sin(math.pi * life), i.isEven ? Colors.white : light, math.pi / 4 * (i + life));
  }, speed: 2);
  k.done();
}

// ---- Headset ----
// A gaming headset over the picture: the band over the top, a cup at each side, a mic on a boom at the lower left,
// and a light running through its trim in every colour.

Shader _c1aRgb(double turn) => SweepGradient(
  colors: const [Color(0xFFFF3B6B), Color(0xFFFFC23B), Color(0xFF4BFF8A), Color(0xFF3BD0FF), Color(0xFF7B5BFF), Color(0xFFFF3BD0), Color(0xFFFF3B6B)],
  transform: GradientRotation(turn),
).createShader(Rect.fromCircle(center: Offset.zero, radius: 80));

void _c1aHeadsetBehind(Canvas canvas, Size size, Rect picture, double t) {
  final k = _C1a(canvas, picture, t);
  k.halo(66, HSVColor.fromAHSV(.5 + .1 * k.wave(2), 360 * t, .75, 1).toColor());
  k.done();
}

void _c1aHeadsetFront(Canvas canvas, Size size, Rect picture, double t) {
  final k = _C1a(canvas, picture, t);
  const ink = Color(0xFF06070B), shell = Color(0xFF23262F), lit = Color(0xFF474C5E), pad = Color(0xFF14161C), metal = Color(0xFFA2A9C2);
  final rgb = Paint()
    ..style = PaintingStyle.stroke
    ..strokeCap = StrokeCap.round
    ..shader = _c1aRgb(2 * math.pi * t);
  // The band over the top, with its padding underneath and the light along its crest.
  k._pen.strokeCap = StrokeCap.butt;
  k.arc(57.5, -158 * _c1aDeg, 136 * _c1aDeg, ink, 13);
  k.arc(57.5, -157 * _c1aDeg, 134 * _c1aDeg, shell, 9.6);
  k.arc(53.6, -132 * _c1aDeg, 84 * _c1aDeg, pad, 4.2);
  k.arc(60, -150 * _c1aDeg, 120 * _c1aDeg, lit, 1.6);
  k._pen.strokeCap = StrokeCap.round;
  canvas.drawArc(Rect.fromCircle(center: Offset.zero, radius: 57.5), -140 * _c1aDeg, 100 * _c1aDeg, false, rgb..strokeWidth = 2.6);
  // The mic's boom, from the left cup round to the mouth.
  final boom = Path()
    ..moveTo(-58, 20)
    ..cubicTo(-62, 44, -44, 58, -24, 59);
  k.stroke(boom, ink, 6);
  k.stroke(boom, lit, 2.8);
  k.placed(const Offset(-19, 58.5), () {
    final mic = Path()..addRRect(RRect.fromRectAndRadius(const Rect.fromLTRB(-8, -5, 8, 5), const Radius.circular(5)));
    k.cel(mic, shell, ink, 2.6);
    k.line(const Offset(-3, -2.2), const Offset(3.4, -2.2), lit, 1.5);
    k.disc(const Offset(3.6, 1.4), 1.9, HSVColor.fromAHSV(1, (360 * t + 120) % 360, .8, 1).toColor());
  }, turn: -.1);
  // The cups.
  k.both((side) {
    // The slider from the band down to the cup.
    k.line(const Offset(52.5, -22), const Offset(55, -8), ink, 6.4);
    k.line(const Offset(52.5, -22), const Offset(55, -8), metal, 3);
    k.placed(const Offset(57, 8), () {
      final cup = Path()..addRRect(RRect.fromRectAndRadius(const Rect.fromLTRB(-9, -22, 13, 22), const Radius.circular(10)));
      k.cel(cup, shell, ink, 3.2);
      // The cushion against the head, then the lit side.
      k.fill(Path()..addRRect(RRect.fromRectAndRadius(const Rect.fromLTRB(-13, -18, -3, 18), const Radius.circular(5))), ink);
      k.fill(Path()..addRRect(RRect.fromRectAndRadius(const Rect.fromLTRB(-11.6, -16.6, -4.4, 16.6), const Radius.circular(3.6))), pad);
      k.line(const Offset(-9.6, -12), const Offset(-9.6, 12), lit, 1.3);
      k.line(const Offset(1.5, -16), const Offset(1.5, -6), lit, 2);
      canvas.drawLine(const Offset(8.4, -14), const Offset(8.4, 14), rgb..strokeWidth = 3);
    }, turn: .07);
  });
  k.done();
}

// ---- Lock on ----
// A tactical reticle: a ring of ticks turning round the picture, corner brackets that close in, snap shut and turn
// red when they lock, a pulse going out at that moment and a range pip settling on its mark.

/// How far the lock has got: 0 searching, 1 locked (it closes in over the first third, lets go at the end).
double _c1aLockAmount(double t) {
  double ease(double x) => x * x * (3 - 2 * x);
  if (t < .3) return ease(t / .3);
  if (t < .88) return 1;
  return 1 - ease((t - .88) / .12);
}

void _c1aLockBehind(Canvas canvas, Size size, Rect picture, double t) {
  final k = _C1a(canvas, picture, t);
  final lock = _c1aLockAmount(t);
  k.halo(66, (t >= .3 && t < .88 ? const Color(0xFFFF3048) : const Color(0xFF33E0C0)).withValues(alpha: (.3 + .25 * lock) + .08 * k.wave(4)));
  k.done();
}

void _c1aLockFront(Canvas canvas, Size size, Rect picture, double t) {
  final k = _C1a(canvas, picture, t);
  const ink = Color(0xE6050A0C), seek = Color(0xFF4AF5D2), red = Color(0xFFFF3048);
  final lock = _c1aLockAmount(t);
  final locked = t >= .3 && t < .88;
  final flash = t >= .3 ? math.max(0.0, 1 - (t - .3) / .07) : 0.0;
  final color = Color.lerp(locked ? red : seek, Colors.white, flash)!;
  // The ring of ticks, turning (a quarter turn a loop: it has four long ticks).
  final ticks = Path(), longs = Path();
  final turn = math.pi / 2 * t;
  for (var i = 0; i < 24; i++) {
    final a = turn + 2 * math.pi * i / 24;
    final long = i % 6 == 0;
    final from = _c1aPolar(a, long ? 54 : 58.5), to = _c1aPolar(a, 63);
    (long ? longs : ticks)
      ..moveTo(from.dx, from.dy)
      ..lineTo(to.dx, to.dy);
  }
  k._pen.strokeCap = StrokeCap.butt;
  k.ring(Offset.zero, 63, ink, 4.6);
  k.stroke(longs, ink, 6.2);
  k.ring(Offset.zero, 63, color, 2.2);
  k.stroke(ticks, color.withValues(alpha: .85), 2);
  k.stroke(longs, color, 3.6);
  // Two arcs counter-turning further out.
  for (final half in const [0.0, math.pi]) {
    k.arc(70, half - math.pi * t, 1.15, ink, 4.4);
    k.arc(70, half - math.pi * t + .03, 1.09, color.withValues(alpha: .8), 2.2);
  }
  k._pen.strokeCap = StrokeCap.round;
  // The corner brackets: closing in, overshooting a little as they snap, then breathing while locked.
  final snap = t >= .3 && t < .4 ? math.sin(math.pi * (t - .3) / .1) : 0.0;
  final reach = 84 - 24 * lock - 3.5 * snap + (locked ? .8 * k.wave(8) : 0);
  final brackets = Path();
  for (final (sx, sy) in const [(-1.0, -1.0), (1.0, -1.0), (1.0, 1.0), (-1.0, 1.0)]) {
    final corner = Offset(sx * reach * .72, sy * reach * .72);
    brackets
      ..moveTo(corner.dx - sx * 17, corner.dy)
      ..lineTo(corner.dx, corner.dy)
      ..lineTo(corner.dx, corner.dy - sy * 17);
  }
  k._pen.strokeJoin = StrokeJoin.miter;
  k.stroke(brackets, ink, 8);
  k.stroke(brackets, color, 4.6);
  k._pen.strokeJoin = StrokeJoin.round;
  // The pulse that goes out as it locks.
  if (t >= .3 && t < .52) {
    final life = (t - .3) / .22;
    k.ring(Offset.zero, 52 + 34 * (1 - (1 - life) * (1 - life)), red.withValues(alpha: 1 - life), 4 * (1 - life) + .6);
  }
  // The range scale at the right, its pip settling on the mark.
  final scale = Path();
  for (var i = -2; i <= 2; i++) {
    scale
      ..moveTo(76, i * 6.0)
      ..lineTo(i == 0 ? 83 : 80, i * 6.0);
  }
  k.stroke(scale, ink, 4);
  k.stroke(scale, color.withValues(alpha: .9), 1.8);
  final y = (1 - lock) * 11 * math.sin(2 * math.pi * t * 9) + (locked ? .6 * k.wave(8) : 0);
  final pip = Path()
    ..moveTo(84.5, y)
    ..lineTo(91, y - 4.2)
    ..lineTo(91, y + 4.2)
    ..close();
  k.cel(pip, color, ink, 2.2);
  k.done();
}

// ---- Chip ----
// The picture set in a casino chip: a red rim with white inserts and gold diamonds that turns slowly, lit from the
// upper left, a gold band round the picture and a bright glint running round both edges.

void _c1aChipBehind(Canvas canvas, Size size, Rect picture, double t) {
  final k = _C1a(canvas, picture, t);
  const ink = Color(0xFF2A0508), red = Color(0xFFD3142F), deep = Color(0xFF9E0B22), white = Color(0xFFFFF7EC), gold = Color(0xFFFFCB3D);
  k.glow(Offset.zero, 86, const Color(0x55FF3048));
  k.disc(Offset.zero, 70, ink);
  k.disc(Offset.zero, 67.6, red);
  k.ring(Offset.zero, 55.5, deep, 2.6);
  // Eight white inserts on its edge and a gold diamond between each two, turning an eighth of a turn a loop.
  final turn = 2 * math.pi * t / 8;
  final inserts = Path(), lines = Path(), diamonds = Path();
  for (var i = 0; i < 8; i++) {
    final a = turn + 2 * math.pi * i / 8;
    const half = 11.5 * _c1aDeg;
    final outer = _c1aArcPoints(67.6, a - half, a + half, steps: 5), inner = _c1aArcPoints(58, a + half * .8, a - half * .8, steps: 5);
    inserts.moveTo(outer.first.dx, outer.first.dy);
    for (final p in [...outer.skip(1), ...inner]) {
      inserts.lineTo(p.dx, p.dy);
    }
    inserts.close();
    for (final off in const [-.09, .09]) {
      final from = _c1aPolar(a + off, 60), to = _c1aPolar(a + off, 66);
      lines
        ..moveTo(from.dx, from.dy)
        ..lineTo(to.dx, to.dy);
    }
    final b = a + math.pi / 8, at = _c1aPolar(b, 62.4), out = _c1aPolar(b, 4.4), along = _c1aPolar(b + math.pi / 2, 3.2);
    diamonds
      ..moveTo(at.dx + out.dx, at.dy + out.dy)
      ..lineTo(at.dx + along.dx, at.dy + along.dy)
      ..lineTo(at.dx - out.dx, at.dy - out.dy)
      ..lineTo(at.dx - along.dx, at.dy - along.dy)
      ..close();
  }
  k.fill(inserts, white);
  k.stroke(lines, red, 1.5);
  k.cel(diamonds, gold, ink, 1.4);
  // The light on it: bright upper left, shaded lower right (it doesn't turn with the chip).
  k._pen.strokeCap = StrokeCap.butt;
  k.arc(62, 10 * _c1aDeg, 100 * _c1aDeg, const Color(0x3D200008), 11.4);
  k.arc(62, 190 * _c1aDeg, 80 * _c1aDeg, const Color(0x38FFFFFF), 11.4);
  k._pen.strokeCap = StrokeCap.round;
  // A glint running round its outer edge.
  final g = -2 * math.pi * t;
  k.arc(66.6, g, .5, Colors.white.withValues(alpha: .9), 1.8);
  k.sparkle(_c1aPolar(g + .25, 67), 5 + 2 * k.pulse(4), Colors.white, math.pi / 4);
  k.done();
}

void _c1aChipFront(Canvas canvas, Size size, Rect picture, double t) {
  final k = _C1a(canvas, picture, t);
  const ink = Color(0xFF2A0508), gold = Color(0xFFFFCB3D), dark = Color(0xFFD98E12), light = Color(0xFFFFF3B0);
  // The gold band round the picture.
  k.ring(Offset.zero, 50.5, ink, 6.4);
  k.ring(Offset.zero, 50.5, gold, 4);
  k.arc(50.5, 20 * _c1aDeg, 130 * _c1aDeg, dark, 4);
  k.arc(51.6, 185 * _c1aDeg, 90 * _c1aDeg, light, 1.4);
  // Beads set in it, turning with the chip.
  final beads = Path();
  final turn = 2 * math.pi * t / 8;
  for (var i = 0; i < 16; i++) {
    beads.addOval(Rect.fromCircle(center: _c1aPolar(turn + 2 * math.pi * i / 16, 50.5), radius: 1.25));
  }
  k.fill(beads, ink.withValues(alpha: .75));
  // The highlight sweeping round the gold.
  final g = 2 * math.pi * k.loop(1, .3);
  k.arc(50.5, g, .7, Colors.white.withValues(alpha: .55), 4);
  k.arc(50.5, g + .22, .26, Colors.white, 4);
  k.done();
}

// ---- Pixel frame ----
// A chunky 8-bit frame on a pixel grid: a bevelled border with lights running round it, the corners behind the
// round picture filled in, three pixel hearts above (the last one blinking) and pixel twinkles.

const _c1aPx = 100 / 14;

/// Adds the grid square at ([x], [y]) (in pixels of the frame, from the picture's middle) to [path].
void _c1aPixel(Path path, num x, num y, [double size = _c1aPx]) => path.addRect(Rect.fromLTWH(x * size, y * size, size + .06, size + .06));

/// The squares of the ring [ring] pixels out from the middle (7: the picture's own edge), clockwise from its top
/// left corner, with its corners cut off.
List<(int, int)> _c1aPixelRing(int ring) => [
  for (var x = -ring + 1; x < ring - 1; x++) (x, -ring),
  for (var y = -ring + 1; y < ring - 1; y++) (ring - 1, y),
  for (var x = ring - 2; x >= -ring + 1; x--) (x, ring - 1),
  for (var y = ring - 2; y >= -ring + 1; y--) (-ring, y),
];

void _c1aPixelBehind(Canvas canvas, Size size, Rect picture, double t) {
  final k = _C1a(canvas, picture, t);
  const panel = Color(0xFF121631), edge = Color(0xFF4B58E0), edgeLight = Color(0xFF8E9BFF), edgeDark = Color(0xFF2A2F86), ink = Color(0xFF070818);
  k.glow(Offset.zero, 96, const Color(0x554B58E0));
  // The outline, the panel behind the picture's corners, then the bevelled border.
  final outline = Path(), border = Path(), lightSide = Path(), darkSide = Path(), track = Path();
  for (final (x, y) in _c1aPixelRing(10)) {
    _c1aPixel(outline, x, y);
  }
  k.fill(outline, ink);
  canvas.drawRect(Rect.fromLTRB(-9 * _c1aPx, -9 * _c1aPx, 9 * _c1aPx, 9 * _c1aPx), k._fill..color = panel);
  for (final (x, y) in _c1aPixelRing(9)) {
    _c1aPixel(border, x, y);
    if (y == -9 || x == -9) _c1aPixel(lightSide, x, y);
    if (y == 8 || x == 8) _c1aPixel(darkSide, x, y);
  }
  // The corner squares the rings leave out.
  for (final (x, y) in const [(-9, -9), (8, -9), (8, 8), (-9, 8)]) {
    _c1aPixel(outline, x, y);
    _c1aPixel(border, x, y);
  }
  k.fill(border, edge);
  k.fill(lightSide, edgeLight);
  k.fill(darkSide, edgeDark);
  // The track the lights run round.
  final ring = _c1aPixelRing(8);
  for (final (x, y) in ring) {
    _c1aPixel(track, x, y);
  }
  k.fill(track, ink);
  // The lights: every fourth square lit, stepping round, each step fading into the next.
  final at = t * 16, step = at.floor(), frac = at - step;
  const colors = [Color(0xFFFFE14A), Color(0xFF4AF0FF), Color(0xFFFF5AD0), Color(0xFF6BFF7A)];
  for (var c = 0; c < colors.length; c++) {
    final now = Path(), next = Path();
    for (var i = 0; i < ring.length; i++) {
      if ((i - step) % 4 != 0 || (i ~/ 4) % colors.length != c) continue;
      _c1aPixel(now, ring[i].$1, ring[i].$2);
      final (nx, ny) = ring[(i + 1) % ring.length];
      _c1aPixel(next, nx, ny);
    }
    k.fill(now, colors[c].withValues(alpha: 1 - frac * .7));
    k.fill(next, colors[c].withValues(alpha: frac * .7));
  }
  k.done();
}

void _c1aPixelFront(Canvas canvas, Size size, Rect picture, double t) {
  final k = _C1a(canvas, picture, t);
  // Three hearts above the frame, bobbing a pixel in turn; the last one is running out and blinks.
  const rows = ['.XX.XX.', 'XXXXXXX', 'XXXXXXX', '.XXXXX.', '..XXX..', '...X...'];
  const px = 3.1;
  for (var h = 0; h < 3; h++) {
    final hop = ((t * 4 + h / 3) % 1) < .5 ? 0 : -1;
    final full = h < 2 || (t * 4) % 1 < .5;
    final body = Path(), shine = Path(), shade = Path();
    final x0 = (h - 1) * 27.5 - 3.5 * px, y0 = -77 - 6 * px + hop * px;
    for (var r = 0; r < rows.length; r++) {
      for (var c = 0; c < 7; c++) {
        if (rows[r][c] != 'X') continue;
        final cell = Rect.fromLTWH(x0 + c * px, y0 + r * px, px + .05, px + .05);
        body.addRect(cell);
        if ((r == 1 && c == 1) || (r == 0 && c == 1)) shine.addRect(cell);
        if (c >= 5 && r >= 1 || r >= 3 && c >= 4) shade.addRect(cell);
      }
    }
    k.stroke(body, const Color(0xFF14030A), 2.4);
    k.fill(body, full ? const Color(0xFFFF3B5C) : const Color(0xFF3A3F6E));
    if (full) {
      k.fill(shade, const Color(0xFFC21840));
      k.fill(shine, Colors.white);
    }
  }
  // Pixel twinkles at the corners: a plus that grows and goes, in steps.
  final twinkles = Path();
  for (final (x, y, phase) in const [(-11.0, -6.0, .0), (10.0, 3.0, .35), (-11.0, 7.0, .7), (10.0, -9.0, .5)]) {
    final stage = (((t * 2 + phase) % 1) * 4).floor();
    if (stage == 3) continue;
    const s = _c1aPx * .5;
    final c = Offset(x * _c1aPx, y * _c1aPx);
    twinkles.addRect(Rect.fromCenter(center: c, width: s, height: s));
    if (stage >= 1) {
      for (final d in const [Offset(1, 0), Offset(-1, 0), Offset(0, 1), Offset(0, -1)]) {
        twinkles.addRect(Rect.fromCenter(center: c + d * (s * (stage == 2 ? 2 : 1)), width: s, height: s));
      }
    }
  }
  k.fill(twinkles, Colors.white.withValues(alpha: .8 + .2 * k.wave(8)));
  k.done();
}

// ---- Wizard hat ----
// A crooked purple wizard hat on top of the picture, its point bent over with a little star swinging from it, a
// gold star buckle on its band, a twenty-sided die circling it (behind the hat, then in front) and magic sparks.

/// Where the die is on its way round the hat, and whether it is on the near side.
(Offset, bool) _c1aWizardDie(double t) {
  final a = 2 * math.pi * t;
  return (Offset(6 + 50 * math.cos(a), -84 + 11 * math.sin(a) - 7 * math.cos(a)), math.sin(a) >= -1e-9);
}

/// A twenty-sided die [r] big at (0, 0): the six-sided outline with the triangle facing us and its neighbours.
void _c1aDie(_C1a k, double r, double turn) {
  const ink = Color(0xFF0A2A3A), base = Color(0xFF2FC4D8), dark = Color(0xFF1A8AA8), light = Color(0xFF9AF2FF);
  Offset p(int i, [double f = 1]) => Offset.fromDirection(turn - math.pi / 2 + i * math.pi / 3, r * f);
  final hex = Path()..moveTo(p(0).dx, p(0).dy);
  for (var i = 1; i < 6; i++) {
    hex.lineTo(p(i).dx, p(i).dy);
  }
  hex.close();
  k.cel(hex, base, ink, 2.4);
  // The lower faces in shade, the face towards us lit.
  final a = p(0, .58), b = p(2, .58), c = p(4, .58);
  k.fill(
    Path()
      ..moveTo(p(2).dx, p(2).dy)
      ..lineTo(p(3).dx, p(3).dy)
      ..lineTo(p(4).dx, p(4).dy)
      ..lineTo(c.dx, c.dy)
      ..lineTo(b.dx, b.dy)
      ..close(),
    dark,
  );
  final face = Path()
    ..moveTo(a.dx, a.dy)
    ..lineTo(b.dx, b.dy)
    ..lineTo(c.dx, c.dy)
    ..close();
  k.fill(face, light);
  final edges = Path.from(face);
  for (final (from, to) in [(a, p(0)), (a, p(1)), (a, p(5)), (b, p(1)), (b, p(2)), (b, p(3)), (c, p(3)), (c, p(4)), (c, p(5))]) {
    edges
      ..moveTo(from.dx, from.dy)
      ..lineTo(to.dx, to.dy);
  }
  k.stroke(edges, ink, .9);
}

void _c1aWizardBehind(Canvas canvas, Size size, Rect picture, double t) {
  final k = _C1a(canvas, picture, t);
  k.halo(68, Color.fromRGBO(150, 90, 255, .42 + .1 * k.wave(1)));
  k.glow(const Offset(6, -70), 62, Color.fromRGBO(140, 90, 255, .36 + .1 * k.wave(2)));
  final (at, near) = _c1aWizardDie(t);
  if (!near) k.placed(at, () => _c1aDie(k, 9, 2 * math.pi * t), scale: 1 + .14 * math.sin(2 * math.pi * t));
  k.done();
}

void _c1aWizardFront(Canvas canvas, Size size, Rect picture, double t) {
  final k = _C1a(canvas, picture, t);
  const ink = Color(0xFF1C0C3E), cloth = Color(0xFF6B36CC), shade = Color(0xFF45218E), lit = Color(0xFF9B6DF2), gold = Color(0xFFFFCB3D), goldInk = Color(0xFF7A4A00);
  final sway = k.wave(1);
  canvas.save();
  canvas.translate(0, -46);
  canvas.rotate(-.1 + .025 * sway);
  // The brim, an oval seen from the front.
  final brim = Path()..addOval(Rect.fromCenter(center: Offset.zero, width: 92, height: 22));
  k.cel(brim, shade, ink, 3.2);
  // The crown of the hat: up, then bent over to the right, its tip nodding.
  final tip = Offset(34 + 2 * sway, -52 + 2.5 * k.wave(2, .1));
  final cone = _C1aRibbon(_c1aCurve(const Offset(0, 1), const Offset(-9, -30), Offset(4, -58), tip, 20), (f) => 25 * math.pow(1 - f, .85) + .3);
  k.cel(cone.path, cloth, ink, 3.2);
  k.fill(cone.band(0, .32, 0, .96), shade);
  k.fill(cone.band(.72, .92, .05, .8), lit);
  // Creases where it bends.
  k.stroke(
    Path()
      ..moveTo(cone.at(.56, .0).dx, cone.at(.56, .0).dy)
      ..lineTo(cone.at(.6, .55).dx, cone.at(.6, .55).dy)
      ..moveTo(cone.at(.7, .0).dx, cone.at(.7, .0).dy)
      ..lineTo(cone.at(.72, .45).dx, cone.at(.72, .45).dy),
    ink,
    1.5,
  );
  // Stars sewn on it.
  k.sparkle(cone.at(.36, .66), 5, const Color(0xFFFFE27A), math.pi / 4);
  k.sparkle(cone.at(.52, .34), 3.6, const Color(0xFFFFE27A), math.pi / 4);
  // The band and its star buckle.
  k.cel(cone.band(0, 1, .07, .2), const Color(0xFF2A1458), ink, 1.6);
  k.fill(cone.band(.7, 1, .07, .2), const Color(0xFF3E2280));
  // The front of the brim, over the hat's foot.
  final lip = Path()
    ..moveTo(-46, 0)
    ..cubicTo(-46, 14.6, 46, 14.6, 46, 0)
    ..cubicTo(30, 8.4, -30, 8.4, -46, 0)
    ..close();
  k.cel(lip, cloth, ink, 3);
  k.stroke(
    Path()
      ..moveTo(-38, 5)
      ..quadraticBezierTo(-18, 10.2, 0, 10.4),
    lit,
    1.7,
  );
  final buckle = cone.at(.135, .5) + const Offset(0, 1);
  k.cel(_c1aStarPath(buckle, 8.2 + .5 * k.wave(2), inner: .5), gold, goldInk, 2.4);
  k.sparkle(buckle + const Offset(-1.6, -2), 3 + 3.5 * k.bump(.1, .3), Colors.white, math.pi / 4);
  // The little star swinging from the tip.
  final swing = .5 * k.wave(2, .35);
  k.placed(tip, () {
    k.line(Offset.zero, const Offset(0, 9), goldInk, 1.4);
    k.cel(_c1aStarPath(const Offset(0, 13.5), 5.6, inner: .5), gold, goldInk, 1.8);
  }, turn: .1 + swing);
  canvas.restore();
  // The die, when it comes round the front.
  final (at, near) = _c1aWizardDie(t);
  if (near) k.placed(at, () => _c1aDie(k, 9, 2 * math.pi * t), scale: 1 + .14 * math.sin(2 * math.pi * t));
  // Sparks of magic drifting up from the brim.
  k.each(8, 7, (i, dice, life) {
    final at = Offset((dice.nextDouble() * 2 - 1) * 60 + 6 * math.sin(2 * math.pi * (life * 2 + i / 8)), -44 - 52 * life);
    k.sparkle(at, (2.6 + 2.8 * dice.nextDouble()) * math.sin(math.pi * life), const [Color(0xFFFFE27A), Color(0xFFC9A8FF), Colors.white][i % 3], math.pi / 4 * (i + life * 2));
  });
  k.done();
}

// ---- Little dragon ----
// A small green dragon curled round the bottom of the picture: its tail up the right side, the tip flicking, a
// little wing on its back, a paw over the rim, and its head resting on the left of the rim, blinking slowly and
// puffing smoke.

List<Offset> _c1aDragonSpine(double flick) => [
  for (var i = 0; i <= 30; i++)
    () {
      final f = i / 30;
      // From the tail's tip (upper right) round the bottom to the neck (left).
      final tail = math.max(0.0, .26 - f) / .26;
      final a = (-44 + 232 * f) * _c1aDeg + flick * .3 * tail * tail;
      return _c1aPolar(a, 59 + 4 * math.sin(math.pi * f) + 13 * tail * tail);
    }(),
];

void _c1aDragonBehind(Canvas canvas, Size size, Rect picture, double t) {
  final k = _C1a(canvas, picture, t);
  const ink = Color(0xFF0C3A2E), skin = Color(0xFF3FCB8A), dark = Color(0xFF22996E), belly = Color(0xFFFFEBAA), coral = Color(0xFFFF8A5C), coralDark = Color(0xFFD9562E);
  k.halo(68, Color.fromRGBO(80, 230, 160, .4 + .1 * k.wave(1)));
  final flick = k.wave(2) * (.45 + .55 * k.bump(.5, .9));
  final breath = k.wave(1, .2);
  double smooth(double a, double b, double x) {
    final v = ((x - a) / (b - a)).clamp(0.0, 1.0);
    return v * v * (3 - 2 * v);
  }

  final body = _C1aRibbon(_c1aDragonSpine(flick), (f) => 2.4 + (10.6 + .5 * breath) * smooth(.04, .5, f) - 2.4 * smooth(.82, 1, f));
  // The wing on its back, low at the left.
  k.placed(body.at(.8, .9), () {
    final flap = .1 * k.wave(2, .3);
    final wing = Path()
      ..moveTo(0, 0)
      ..lineTo(-22, 16 + flap * 30)
      ..quadraticBezierTo(-17, 9, -11, 11)
      ..quadraticBezierTo(-10, 16, -6, 22 + flap * 20)
      ..quadraticBezierTo(-4, 13, 2, 12)
      ..quadraticBezierTo(4, 16, 8, 20 + flap * 10)
      ..quadraticBezierTo(8, 8, 0, 0)
      ..close();
    k.cel(wing, coral, ink, 2.6);
    k.stroke(
      Path()
        ..moveTo(0, 0)
        ..lineTo(-22, 16 + flap * 30)
        ..moveTo(0, 0)
        ..lineTo(-6, 22 + flap * 20)
        ..moveTo(0, 0)
        ..lineTo(8, 20 + flap * 10),
      skin,
      2.4,
    );
  }, turn: 1.5, scale: 1.25);
  // Spines along its back (the outer side).
  final spines = Path();
  for (var i = 0; i < 9; i++) {
    final f = .14 + i * .095;
    final at = body.at(f, 1), next = body.at(f + .05, 1), out = at - body.at(f, .5);
    final tip = Offset.lerp(at, next, .2)! + out / out.distance * (4.5 + 3.5 * smooth(.1, .5, f));
    spines
      ..moveTo(at.dx, at.dy)
      ..lineTo(tip.dx, tip.dy)
      ..lineTo(next.dx, next.dy)
      ..close();
  }
  k.cel(spines, coral, ink, 2.4);
  // The spade on the tail's tip.
  k.placed(body.at(0), () {
    final spade = Path()
      ..moveTo(0, 2)
      ..lineTo(-7.5, 0)
      ..lineTo(0, -13)
      ..lineTo(7.5, 0)
      ..close();
    k.cel(spade, coral, ink, 2.4);
    k.fill(
      Path()
        ..moveTo(0, 2)
        ..lineTo(0, -13)
        ..lineTo(7.5, 0)
        ..close(),
      coralDark,
    );
  }, turn: body.angle(0) - math.pi / 2);
  // The body: green back, a shaded edge, and the pale belly against the picture with its plates.
  k.cel(body.path, skin, ink, 3);
  k.fill(body.band(.78, 1, .05, 1), dark);
  k.fill(body.band(0, .36, .1, 1), belly);
  final plates = Path();
  for (var i = 0; i < 11; i++) {
    final f = .16 + i * .078;
    final a = body.at(f, .36), b = body.at(f + .012, 0);
    plates
      ..moveTo(a.dx, a.dy)
      ..lineTo(b.dx, b.dy);
  }
  k.stroke(plates, const Color(0xFFD9B45C), 1.3);
  k.done();
}

void _c1aDragonFront(Canvas canvas, Size size, Rect picture, double t) {
  final k = _C1a(canvas, picture, t);
  const ink = Color(0xFF0C3A2E), skin = Color(0xFF3FCB8A), dark = Color(0xFF22996E), light = Color(0xFF8AF0BC), belly = Color(0xFFFFEBAA), coral = Color(0xFFFF8A5C);
  final breath = k.wave(1, .2);
  // A paw holding the lower rim.
  k.placed(_c1aPolar(118 * _c1aDeg, 51), () {
    final paw = Path()..addOval(Rect.fromCenter(center: Offset.zero, width: 17, height: 12));
    k.cel(paw, skin, ink, 2.6);
    final claws = Path();
    for (final x in const [-5.0, 0.0, 5.0]) {
      claws
        ..moveTo(x - 2, -4.6)
        ..lineTo(x, -9.6)
        ..lineTo(x + 2, -4.6)
        ..close();
    }
    k.cel(claws, belly, ink, 1.6);
  }, turn: 28 * _c1aDeg);
  // The head, lying along the left of the rim with its chin on it.
  final blink = k.beat(const [.22, .7, .76], .05) > 0;
  const head = Offset(-54, -22);
  const tilt = -.36, big = 1.3;
  k.placed(head + Offset(0, -.7 * breath), () {
    // Horns and the fin behind its cheek.
    final horns = Path()
      ..moveTo(-9, -9)
      ..lineTo(-16, -22)
      ..lineTo(-2, -12.5)
      ..close()
      ..moveTo(1, -12.5)
      ..lineTo(1, -24)
      ..lineTo(9, -11)
      ..close();
    k.cel(horns, belly, ink, 2.4);
    final fin = Path();
    _c1aPetal(fin, const Offset(-9, 2), 2.5, 15, 9, belly: .5);
    _c1aPetal(fin, const Offset(-9, 5), 1.9, 11, 7, belly: .5);
    k.cel(fin, coral, ink, 2.2);
    // Skull and snout as one shape.
    final shape = Path()
      ..addOval(Rect.fromCircle(center: Offset.zero, radius: 14))
      ..addOval(Rect.fromCenter(center: const Offset(13, 3.5), width: 23, height: 17));
    k.cel(shape, skin, ink, 3);
    k.oval(const Offset(-3, -8), 14, 6, light);
    k.oval(const Offset(13, 8), 17, 5.6, belly);
    k.arc(13.2, .5, 1.7, dark, 1.6);
    // The eye: big and sleepy, closing in a slow blink.
    const eye = Offset(2.5, -2.5);
    if (blink) {
      k.stroke(
        Path()
          ..moveTo(eye.dx - 4.6, eye.dy)
          ..quadraticBezierTo(eye.dx, eye.dy + 4, eye.dx + 4.6, eye.dy),
        ink,
        1.9,
      );
    } else {
      k.oval(eye, 8.6, 10.6, ink);
      k.disc(eye + const Offset(-1.2, -2.2), 2.1, Colors.white);
      k.disc(eye + const Offset(1.5, 2.2), 1, Colors.white);
    }
    // Nostril, a smile and a blush.
    k.disc(const Offset(20.5, 0), 1.3, ink);
    k.stroke(
      Path()
        ..moveTo(8, 8.6)
        ..quadraticBezierTo(15, 12, 22.5, 7),
      ink,
      1.4,
    );
    k.oval(const Offset(7, 5.2), 6, 3.4, const Color(0x99FF8FA0));
  }, turn: tilt, scale: big);
  // Puffs of smoke from its nose, rising and thinning.
  final nose = head + Offset.fromDirection(tilt, 23 * big) + const Offset(0, -3);
  for (var i = 0; i < 3; i++) {
    final life = k.loop(1, i / 3);
    final at = nose + Offset(5 * math.sin(2 * math.pi * (life + i / 3)) + 4 * life, -8 - 30 * life);
    final r = 2.4 + 5.5 * life, fade = life < .12 ? life / .12 : 1 - (life - .12) / .88;
    k.disc(at, r + .9, const Color(0xFF7A86A8).withValues(alpha: .55 * fade));
    k.disc(at + Offset(r * .7, r * .35), r * .7, const Color(0xFFD5DDF0).withValues(alpha: .9 * fade));
    k.disc(at, r, const Color(0xFFEEF2FC).withValues(alpha: .95 * fade));
  }
  k.done();
}

// ---- Laurel ----
// A golden victory wreath round the lower half of the picture, tied with a red bow at the bottom, the light
// running up its leaves in a wave, and a small star shining above.

void _c1aLaurelBehind(Canvas canvas, Size size, Rect picture, double t) {
  final k = _C1a(canvas, picture, t);
  k.halo(70, Color.fromRGBO(255, 205, 90, .45 + .12 * k.wave(1)));
  k.done();
}

void _c1aLaurelFront(Canvas canvas, Size size, Rect picture, double t) {
  final k = _C1a(canvas, picture, t);
  const ink = Color(0xFF6B3F00), tones = [Color(0xFFD98E12), Color(0xFFFFC93C), Color(0xFFFFEE9A), Color(0xFFFFFBE0)];
  k.both((side) {
    // The right branch: from the tie at the bottom up to the upper right, a pair of leaves at each node.
    const nodes = 9;
    final outlines = Path(), shades = Path(), veins = Path();
    final fills = [Path(), Path(), Path(), Path()];
    final stem = _c1aArcPoints(57, 84 * _c1aDeg, -46 * _c1aDeg, steps: 20);
    final stalk = Path()..moveTo(stem.first.dx, stem.first.dy);
    for (final p in stem.skip(1)) {
      stalk.lineTo(p.dx, p.dy);
    }
    k.stroke(stalk, ink, 4);
    k.stroke(stalk, tones[0], 1.8);
    for (var i = 0; i <= nodes; i++) {
      final f = i / nodes;
      final a = (74 - 118 * f) * _c1aDeg;
      // The way the branch runs here (up the side), and the light's wave reaching this node.
      final along = a - math.pi / 2;
      final wave = math.pow(k.pulse(1, -f * .75), 3).toDouble();
      final tone = 1 + (wave * 2.4).floor().clamp(0, 2);
      final grow = 1 - .22 * f;
      void leaf(Offset base, double angle, double length, double width) {
        _c1aPetal(outlines, base, angle, length, width, belly: .45);
        _c1aPetal(fills[tone], base, angle, length, width, belly: .45);
        // The lower half of each leaf is in shade.
        final d = Offset.fromDirection(angle), n = Offset.fromDirection(angle + math.pi / 2);
        final tip = base + d * length, mid = base + d * (length * .45) + n * (width * .5);
        shades
          ..moveTo(base.dx, base.dy)
          ..quadraticBezierTo(mid.dx, mid.dy, tip.dx, tip.dy)
          ..close();
        veins
          ..moveTo(base.dx, base.dy)
          ..lineTo(tip.dx, tip.dy);
      }

      if (i == nodes) {
        leaf(_c1aPolar(a, 57), along - .1, 19 * grow, 8.5);
      } else {
        leaf(_c1aPolar(a, 58), along + .62, 21 * grow, 9.5 * grow);
        leaf(_c1aPolar(a, 56), along - .5, 16 * grow, 7.5 * grow);
      }
    }
    k.stroke(outlines, ink, 2.6);
    for (var i = 1; i < 4; i++) {
      k.fill(fills[i], tones[i]);
    }
    k.fill(shades, const Color(0x59B86A00));
    k.stroke(veins, const Color(0x80703F00), .9);
  });
  // The bow that ties it.
  k.placed(const Offset(0, 58.5), () => _c1aBow(k, 8.6, const Color(0xFFE5304E), const Color(0xFFA8142E), const Color(0xFF4A0612)));
  // The star above.
  final beat = k.pulse(2);
  const star = Offset(0, -66);
  k.glow(star, 22 + 6 * beat, const Color(0x99FFD45A));
  k.placed(star, () {
    k.cel(_c1aStarPath(Offset.zero, 11.5 + beat, inner: .5), tones[1], ink, 2.8);
    k.fill(_c1aStarPath(const Offset(-.5, -.7), 7, inner: .5), tones[2]);
  }, turn: .08 * k.wave(1));
  k.sparkle(star + const Offset(-2.6, -3), 3.5 + 3 * beat, Colors.white, math.pi / 4);
  k.sparkle(star + const Offset(15, -8), 5 * k.bump(.3, .55), tones[3], math.pi / 4);
  k.sparkle(star + const Offset(-16, -3), 4.4 * k.bump(.65, .9), tones[3], math.pi / 4);
  k.done();
}
