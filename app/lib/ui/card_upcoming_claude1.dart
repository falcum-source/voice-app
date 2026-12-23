part of 'card_styles.dart';

// Card styles of the batch claude-1: PRIVATE, for the shop later.
//
// Registered in [upcomingCardBatches] as 'claude-1': it comes in hidden, shown only to the owners and admins until the
// owner makes styles available in Settings → Admin → Cards. Not in [cardStyles] or the Customise menu's groups.
//
// Each style has an effect of its own ([CardDecor], private: see [CardDecor.isPrivate]) drawn in two layers: a scene
// behind the card's words (and over its banner), and for most a few things passing in front of the card for depth.
// The scenes are drawn by theme in card_upcoming_claude1_*.dart with the shapes in [_C1] below.

/// The private styles of this batch, by theme. Ids start with `claude1-`.
const upcomingClaude1CardStyles = <CardStyle>[
  ..._c1DarkStyles,
  ..._c1AnimeStyles,
  ..._c1CuteStyles,
  ..._c1GamerStyles,
  ..._c1PlayStyles,
  ..._c1QuestStyles,
];

/// The batch's effects: what each is called in the Customise menu once it's released, and what draws it.
const _claude1Effects = <CardDecor, _C1Effect>{
  ..._c1DarkEffects,
  ..._c1AnimeEffects,
  ..._c1CuteEffects,
  ..._c1GamerEffects,
  ..._c1PlayEffects,
  ..._c1QuestEffects,
};

class _C1Effect {
  const _C1Effect(this.back, [this.front]);

  /// The scene behind the card's words.
  final void Function(_C1 k) back;

  /// What passes in front of the card, if anything: sparse and light, so the words under it stay readable.
  final void Function(_C1 k)? front;
}

extension _Claude1 on _Frame {
  void _claude1(Canvas canvas, Size size, Rect? banner) {
    final effect = _claude1Effects[decor];
    if (effect == null || size.isEmpty) return;
    final k = _C1(canvas, size, time, banner, decor);
    if (layer != _Layer.front) effect.back(k);
    if (layer != _Layer.behind) effect.front?.call(k);
  }
}

/// One frame of what a style has behind the card's words, for the tests.
@visibleForTesting
void paintCardScene(Canvas canvas, Size size, CardStyle style, double time, {Rect? banner}) =>
    _Frame(null, 0, glow: false, radius: 18, decor: style.decor, tint: style.tint, time: time, banner: banner).paint(canvas, size);

/// What an effect of this batch draws with: the canvas (clipped to the card), the card's size and where its loop is,
/// and the hand-drawn shapes the effects share. No blurs and no layers: a soft edge is a gradient ([glow]) or a
/// wider, fainter stroke, as in the other effects, so a list of moving cards stays cheap to draw.
class _C1 {
  _C1(this.canvas, this.size, this.t, [this.banner, this.scene]);
  final Canvas canvas;

  /// Which effect this is, to tell its [still] pictures from another's.
  final CardDecor? scene;
  final Size size;

  /// Where the person's banner (a picture or a colour) is on this card, or null when the card has none (a card in a
  /// list, the picker's tile before it's laid out). The scene's backdrop (its sky, its wall, anything that fills
  /// the area) must stay out of it so the banner shows: draw those inside [backdrop]. What the scene has over the
  /// banner (its hero, creatures, glows, things that fly) is drawn as usual and must read on a light banner and on a
  /// dark one.
  final Rect? banner;

  /// Draws the scene's backdrop: everything [draw] paints is left out where the person's banner is.
  void backdrop(void Function() draw) {
    final b = banner;
    if (b == null) return draw();
    canvas.save();
    canvas.clipRect(b, clipOp: ClipOp.difference, doAntiAlias: false);
    draw();
    canvas.restore();
  }

  /// Draws [art], which must look the same all through the loop, from a kept picture of it (see [_Layers]). [part]
  /// tells the scene's pieces apart, and [box] is all it may draw in. What moves between two pieces stays between
  /// them, and so does the banner's cut ([backdrop]) round one: the banner can scroll. [hard]: it's all straight, hard
  /// edges, which stay hard on a card that isn't on a whole pixel of the screen.
  void still(int part, Rect box, void Function(_C1 k) art, {bool hard = false}) {
    final ratio = _Layers.pixelRatio;
    // From whole pixel to whole pixel, or every edge in it would be drawn softer.
    final left = (box.left * ratio).floor(), top = (box.top * ratio).floor();
    final width = (box.right * ratio).ceil() - left, height = (box.bottom * ratio).ceil() - top;
    final image = _Layers.of((scene, part, size, box, ratio), width, height, (kept) {
      kept
        ..translate(-left.toDouble(), -top.toDouble())
        ..scale(ratio);
      art(_C1(kept, size, 0, null, scene));
    });
    if (image == null) return art(this);
    // Exactly half a pixel off, either pixel is as near: a nudge takes the one a graphics card rounds its edges to.
    final nudge = hard ? 1 / 16 : 0.0;
    canvas.drawImageRect(
      image,
      Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
      Rect.fromLTWH((left - nudge) / ratio, (top - nudge) / ratio, width / ratio, height / ratio),
      Paint()
        ..isAntiAlias = !hard
        ..filterQuality = hard ? FilterQuality.none : FilterQuality.low,
    );
  }

  /// Where the loop is: 0 to 1, then round again (every 6 seconds).
  final double t;

  double get w => size.width;
  double get h => size.height;

  /// A hundredth of the card's width: sizes in it grow with the card.
  double get u => size.width / 100;
  Rect get rect => Offset.zero & size;

  /// A place on the card, both from 0 (left, top) to 1 (right, bottom).
  Offset at(double x, double y) => Offset(size.width * x, size.height * y);

  /// 0 to 1, [n] times a loop ([n] whole: no jump where the loop starts again), starting [phase] in.
  double loop(int n, [double phase = 0]) => (t * n + phase) % 1;

  /// -1 to 1 and back, [n] times a loop.
  double wave(int n, [double phase = 0]) => sin(2 * pi * (t * n + phase));

  /// 0 to 1 and back, [n] times a loop.
  double pulse(int n, [double phase = 0]) => .5 + .5 * wave(n, phase);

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

  void line(Offset a, Offset b, Color color, double width) => canvas.drawLine(
    a,
    b,
    _pen
      ..color = color
      ..strokeWidth = width,
  );

  void disc(Offset c, double r, Color color) => canvas.drawCircle(c, r, _fill..color = color);

  void ring(Offset c, double r, Color color, double width) => canvas.drawCircle(
    c,
    r,
    _pen
      ..color = color
      ..strokeWidth = width,
  );

  /// A soft light in [color] round [c], gone at [r] (a gradient, not a blur).
  void glow(Offset c, double r, Color color, {bool add = false}) => canvas.drawCircle(
    c,
    r,
    Paint()
      ..blendMode = add ? BlendMode.plus : BlendMode.srcOver
      ..shader = RadialGradient(
        colors: [for (final a in const [1.0, .62, .26, .07, .0]) color.withValues(alpha: color.a * a)],
        stops: const [0, .28, .56, .8, 1],
      ).createShader(Rect.fromCircle(center: c, radius: r)),
  );

  /// [colors] over [area] (the whole card if null), from [begin] to [end].
  void shade(List<Color> colors, {Rect? area, Alignment begin = Alignment.topCenter, Alignment end = Alignment.bottomCenter, List<double>? stops}) {
    final r = area ?? rect;
    final paint = Paint()..shader = LinearGradient(begin: begin, end: end, colors: colors, stops: stops).createShader(r);
    // A fill over most of the banner is backdrop, whatever the scene calls it.
    final b = banner;
    if (b != null && _area(r.intersect(b)) > _area(b) * .5) return backdrop(() => canvas.drawRect(r, paint));
    canvas.drawRect(r, paint);
  }

  static double _area(Rect r) => r.width <= 0 || r.height <= 0 ? 0 : r.width * r.height;

  /// [colors] over the whole card, from [c] outwards to [r].
  void radial(Offset c, double r, List<Color> colors, [List<double>? stops]) => backdrop(
    () => canvas.drawRect(
      rect,
      Paint()..shader = RadialGradient(colors: colors, stops: stops).createShader(Rect.fromCircle(center: c, radius: r)),
    ),
  );

  /// Darkens the card's edges (and so draws the eye to its middle).
  void vignette(Color color, [double strength = .6]) => radial(
    at(.5, .5),
    size.longestSide * .75,
    [color.withValues(alpha: 0), color.withValues(alpha: 0), color.withValues(alpha: strength)],
    const [0, .45, 1],
  );

  /// A letter or number drawn [size] high and centred on [c] (kept between frames, so use few sizes).
  void text(String text, Offset c, double size, Color color) => _Frame._glyph(canvas, text, color, size, c);

  /// Draws [count] things that each live from 0 to 1 again and again ([speed] times a loop, some twice that), each
  /// starting at a moment of its own. [draw] gets its number, its own dice (the same every frame) and its life.
  void each(int count, int seed, void Function(int i, Random dice, double life) draw, {int speed = 1}) {
    final random = Random(seed);
    for (var i = 0; i < count; i++) {
      final dice = Random(random.nextInt(1 << 30));
      draw(i, dice, (dice.nextDouble() + t * speed * (i % 3 == 0 ? 2 : 1)) % 1);
    }
  }

  // ---- Hand-drawn shapes ----

  /// A four-pointed sparkle with curved-in sides, [r] long, turned by [turn].
  static Path sparklePath(Offset c, double r, [double turn = 0, double waist = .16]) {
    final path = Path();
    for (var i = 0; i < 4; i++) {
      final a = turn + i * pi / 2;
      final tip = c + Offset.fromDirection(a, r), mid = c + Offset.fromDirection(a + pi / 4, r * waist);
      i == 0 ? path.moveTo(tip.dx, tip.dy) : path.lineTo(tip.dx, tip.dy);
      path.lineTo(mid.dx, mid.dy);
    }
    return path..close();
  }

  /// A sparkle with a light round it: the sharp highlight of cel animation.
  void sparkle(Offset c, double r, Color color, {double turn = 0, Color? halo}) {
    if (r <= 0) return;
    glow(c, r * 1.6, (halo ?? color).withValues(alpha: .55 * color.a));
    fill(sparklePath(c, r, turn), color);
  }

  /// A star with [points] points, [r] to its tips and [inner] of that to its valleys.
  static Path starPath(Offset c, double r, {int points = 5, double inner = .45, double turn = -pi / 2}) {
    final path = Path();
    for (var i = 0; i < points * 2; i++) {
      final p = c + Offset.fromDirection(turn + i * pi / points, i.isEven ? r : r * inner);
      i == 0 ? path.moveTo(p.dx, p.dy) : path.lineTo(p.dx, p.dy);
    }
    return path..close();
  }

  /// A heart [s] wide, centred on [c].
  static Path heartPath(Offset c, double s) {
    final x = c.dx, y = c.dy - s * .08;
    return Path()
      ..moveTo(x, y + s * .5)
      ..cubicTo(x - s * .72, y + s * .02, x - s * .46, y - s * .58, x, y - s * .2)
      ..cubicTo(x + s * .46, y - s * .58, x + s * .72, y + s * .02, x, y + s * .5)
      ..close();
  }

  /// A petal or a leaf from [base], [length] long towards [angle], [width] wide, notched at its tip if [notch].
  static Path petalPath(Offset base, double angle, double length, double width, {bool notch = false}) =>
      addPetal(Path(), base, Offset.fromDirection(angle), length, width, notch: notch);

  // Dense blossoms share a path and direction across petals of different sizes. Write the control points
  // straight to the destination so we don't allocate and copy a path for every petal.
  static Path addPetal(Path path, Offset base, Offset d, double length, double width, {bool notch = false}) {
    double x(double along, double out) => base.dx + d.dx * (length * along) - d.dy * (width * out);
    double y(double along, double out) => base.dy + d.dy * (length * along) + d.dx * (width * out);
    path.moveTo(base.dx, base.dy);
    final tip = notch ? -.2 : 0.0;
    path.cubicTo(x(.35, -.62), y(.35, -.62), x(.85, -.55), y(.85, -.55), x(1, tip), y(1, tip));
    if (notch) {
      path
        ..lineTo(x(.86, 0), y(.86, 0))
        ..lineTo(x(1, .2), y(1, .2));
    }
    return path
      ..cubicTo(x(.85, .55), y(.85, .55), x(.35, .62), y(.35, .62), base.dx, base.dy)
      ..close();
  }

  /// A crescent (a moon, a blade's sweep): the disc of [r] round [c] less one of [r] × [bite], moved towards [angle].
  static Path crescentPath(Offset c, double r, double angle, {double bite = .86, double shift = .34}) => Path.combine(
    PathOperation.difference,
    Path()..addOval(Rect.fromCircle(center: c, radius: r)),
    Path()..addOval(Rect.fromCircle(center: c + Offset.fromDirection(angle, r * shift), radius: r * bite)),
  );

  /// A cel-shaded cloud about [width] wide with a flat base on [c]'s height: the same lumps for the same [seed].
  static Path cloudPath(Offset c, double width, int seed, {int lumps = 5, double puff = 1}) {
    final random = Random(seed);
    final path = Path();
    final r0 = width / lumps * .62;
    for (var i = 0; i < lumps; i++) {
      final x = c.dx - width / 2 + width * (i + .5) / lumps;
      final middle = 1 - ((i + .5) / lumps - .5).abs() * 1.5;
      final r = r0 * (.75 + .5 * random.nextDouble()) * (.55 + .7 * middle) * puff;
      path.addOval(Rect.fromCircle(center: Offset(x, c.dy - r * .72), radius: r));
    }
    return path..addRRect(RRect.fromLTRBR(c.dx - width / 2, c.dy - r0 * .55, c.dx + width / 2, c.dy, Radius.circular(r0 * .5)));
  }

  /// A skyline of hills or peaks across the card: from [y] it rises up to [amp], rougher and more pointed with [sharp]
  /// (0 rolling hills, 1 crags), and is filled down to the card's bottom. [shift] slides it sideways (parallax).
  Path ridgePath(double y, double amp, int seed, {double sharp = 0, int steps = 48, double shift = 0}) {
    final random = Random(seed);
    final p1 = random.nextDouble() * 6, p2 = random.nextDouble() * 6, p3 = random.nextDouble() * 6;
    final path = Path()..moveTo(0, h);
    for (var i = 0; i <= steps; i++) {
      final x = i / steps, q = (x + shift) * 2 * pi;
      var v = .5 + .3 * sin(q * 1 + p1) + .2 * sin(q * 2 + p2) + .1 * sin(q * 5 + p3);
      if (sharp > 0) v = v * (1 - sharp) + sharp * (1 - (2 * ((q * 1.5 + p2) / pi % 1) - 1).abs()) * (.6 + .4 * sin(q * 3 + p1));
      path.lineTo(w * x, y - amp * v.clamp(0, 1.2));
    }
    return path
      ..lineTo(w, h)
      ..close();
  }

  /// A wall of hand-drawn flames standing on [y] from [x0] to [x1]: [tongues] big flames with smaller ones between
  /// them, each a fat belly drawn out into a hooked point, up to [height] tall, licking and leaning as the loop goes.
  /// Draw it again with a smaller [band] (1 the outline, then .78, .55, .3...) in lighter colours for cel-shaded
  /// bands, with the same [seed] each time: each flame shrinks towards its own foot. [down]: hanging from [y].
  Path flamesPath(double y, double x0, double x1, double height, int seed, {int tongues = 7, double band = 1, bool down = false, int speed = 2}) {
    final random = Random(seed);
    final step = (x1 - x0) / tongues;
    final dir = down ? 1.0 : -1.0;
    // The bed the flames stand in.
    final bed = y + dir * height * .14 * band;
    final path = Path()..addRect(Rect.fromLTRB(x0 - step, min(bed, y - dir * height), x1 + step, max(bed, y - dir * height)));
    for (var i = 0; i < tongues * 2; i++) {
      final big = i.isEven;
      final phase = random.nextDouble(), jitter = (random.nextDouble() - .5) * .5;
      final tall = (big ? .6 : .3) + .4 * random.nextDouble();
      final rate = speed + random.nextInt(2);
      final lick = .8 + .2 * sin(2 * pi * (t * rate + phase));
      final lean = .28 + .5 * sin(2 * pi * (t * speed + phase * 1.7));
      final hgt = height * tall * lick * band;
      final wide = step * (big ? .66 : .46) * (.85 + .3 * random.nextDouble()) * (.35 + .65 * band);
      final cx = x0 + step * (i / 2 + .5 + jitter);
      final tip = Offset(cx + lean * wide * 1.25, y + dir * hgt);
      path
        ..moveTo(cx - wide, y - dir * height * .05)
        // Out into a belly, then in under the hook to the point.
        ..cubicTo(cx - wide * 1.3, y + dir * hgt * .46, cx - wide * .12 + lean * wide * .15, y + dir * hgt * .6, tip.dx, tip.dy)
        ..cubicTo(cx + wide * .12 + lean * wide * .75, y + dir * hgt * .62, cx + wide * 1.28, y + dir * hgt * .38, cx + wide, y - dir * height * .05)
        ..close();
    }
    return path;
  }

  /// A lightning bolt from [a] to [b] as anime draws it: an angular filled shape, [width] thick where it starts and
  /// a point where it lands, with [forks] thinner branches. The same zigzag for the same [seed].
  static Path boltPath(Offset a, Offset b, int seed, {double width = 6, double jag = .16, int forks = 2, int joints = 7}) {
    final random = Random(seed);
    final along = b - a, length = along.distance;
    if (length <= 0) return Path();
    final dir = along / length, side = Offset(-dir.dy, dir.dx);
    final points = <Offset>[a];
    for (var i = 1; i < joints; i++) {
      final f = (i + (random.nextDouble() - .5) * .5) / joints;
      points.add(a + along * f + side * ((random.nextDouble() - .5) * 2 * jag * length * (i.isEven ? 1 : -.8)));
    }
    points.add(b);
    final path = Path();
    void ribbon(List<Offset> line, double thick) {
      final left = <Offset>[], right = <Offset>[];
      for (var i = 0; i < line.length; i++) {
        final d = i == line.length - 1 ? line[i] - line[i - 1] : line[i + 1] - line[i];
        final n = Offset(-d.dy, d.dx) / max(d.distance, 1e-6);
        final half = thick / 2 * (1 - i / (line.length - 1)) * (i.isOdd ? 1.25 : .8);
        left.add(line[i] + n * half);
        right.add(line[i] - n * half);
      }
      path.moveTo(left.first.dx, left.first.dy);
      for (final p in left.skip(1)) {
        path.lineTo(p.dx, p.dy);
      }
      for (final p in right.reversed) {
        path.lineTo(p.dx, p.dy);
      }
      path.close();
    }

    ribbon(points, width);
    for (var f = 0; f < forks; f++) {
      final from = 1 + random.nextInt(joints - 2);
      final reach = length * (.18 + .2 * random.nextDouble());
      final way = dir + side * ((random.nextBool() ? 1 : -1) * (.6 + .5 * random.nextDouble()));
      final end = points[from] + way / way.distance * reach;
      final knee = Offset.lerp(points[from], end, .5)! + side * ((random.nextDouble() - .5) * reach * .5);
      ribbon([points[from], knee, end], width * .55);
    }
    return path;
  }

  /// Speed lines: [count] thin wedges pointing at [c], from [inner] out to [outer], uneven like a manga panel's.
  /// [spin] turns them (give it a looping value to make them flicker round).
  void speedLines(Offset c, double inner, double outer, int count, int seed, Color color, {double spin = 0, double thick = 1}) {
    final random = Random(seed);
    final path = Path();
    for (var i = 0; i < count; i++) {
      final a = spin + (i + random.nextDouble() * .8) * 2 * pi / count;
      final from = inner * (1 + random.nextDouble() * .9), half = (.006 + .014 * random.nextDouble()) * thick;
      final tip = c + Offset.fromDirection(a, from);
      final l = c + Offset.fromDirection(a - half, outer), r = c + Offset.fromDirection(a + half, outer);
      path
        ..moveTo(tip.dx, tip.dy)
        ..lineTo(l.dx, l.dy)
        ..lineTo(r.dx, r.dy)
        ..close();
    }
    fill(path, color);
  }

  /// A ring of force spreading from [c]: thick when it starts, thin as it goes, flattened by [squash] (a ring seen
  /// from the side). [life] 0 to 1: where it is from [from] to [to], fading out at the end.
  void shockwave(Offset c, double from, double to, double life, Color color, {double thick = 5, double squash = 1}) {
    if (life <= 0 || life >= 1) return;
    final eased = 1 - pow(1 - life, 3).toDouble();
    final r = from + (to - from) * eased;
    final fade = (1 - life) * (life < .08 ? life / .08 : 1);
    final box = Rect.fromCenter(center: c, width: r * 2, height: r * 2 * squash);
    canvas.drawOval(
      box,
      _pen
        ..color = color.withValues(alpha: color.a * fade * .35)
        ..strokeWidth = thick * (1 - eased * .6) * 2.6,
    );
    canvas.drawOval(
      box,
      _pen
        ..color = color.withValues(alpha: color.a * fade)
        ..strokeWidth = thick * (1 - eased * .75) + .4,
    );
  }
}
