part of 'card_styles.dart';

// Batch claude-1 (private, see card_upcoming_claude1.dart): gamer, tactical and guns.

const _c1GamerStyles = <CardStyle>[
  CardStyle('claude1-carbon', 'Carbon', colors: [Color(0xFF1C1D22), Color(0xFF121317), Color(0xFF08090B)], decor: CardDecor.carbon),
  CardStyle('claude1-tactical', 'Tactical', colors: [Color(0xFF10241A), Color(0xFF0A1711), Color(0xFF040A07)], decor: CardDecor.tactical),
  CardStyle('claude1-mech-core', 'Mech core', colors: [Color(0xFF2A2E36), Color(0xFF181B21), Color(0xFF0A0B0E)], decor: CardDecor.mechcore),
  CardStyle('claude1-neon-skull', 'Neon skull', colors: [Color(0xFF1A0A2C), Color(0xFF0E0619), Color(0xFF050209)], decor: CardDecor.neonskull),
  CardStyle('claude1-tracer-fire', 'Tracer fire', colors: [Color(0xFF2A1C10), Color(0xFF160F0A), Color(0xFF070504)], decor: CardDecor.tracers),
  CardStyle('claude1-marksman', 'Marksman', colors: [Color(0xFF0E2A30), Color(0xFF08181D), Color(0xFF03090B)], decor: CardDecor.marksman),
  CardStyle('claude1-camo', 'Night camo', colors: [Color(0xFF1E2A22), Color(0xFF121A15), Color(0xFF070B09)], decor: CardDecor.camo),
  CardStyle('claude1-engraved', 'Engraved gold', colors: [Color(0xFF151C2C), Color(0xFF0C111D), Color(0xFF05070D)], decor: CardDecor.engraved),
  CardStyle('claude1-rgb-room', 'RGB room', colors: [Color(0xFF16122A), Color(0xFF0C0A18), Color(0xFF040309)], decor: CardDecor.rgbroom),
  CardStyle('claude1-obsidian', 'Obsidian', colors: [Color(0xFF17171C), Color(0xFF0D0D11), Color(0xFF050506)], decor: CardDecor.obsidian),
];

const _c1GamerEffects = <CardDecor, _C1Effect>{
  CardDecor.carbon: _C1Effect('Carbon', _c1GamerCarbon, _c1GamerCarbonFront),
  CardDecor.tactical: _C1Effect('Tactical', _c1GamerTactical, _c1GamerTacticalFront),
  CardDecor.mechcore: _C1Effect('Mech core', _c1GamerMechcore, _c1GamerMechcoreFront),
  CardDecor.neonskull: _C1Effect('Neon skull', _c1GamerNeonskull, _c1GamerNeonskullFront),
  CardDecor.tracers: _C1Effect('Tracer fire', _c1GamerTracers, _c1GamerTracersFront),
  CardDecor.marksman: _C1Effect('Marksman', _c1GamerMarksman, _c1GamerMarksmanFront),
  CardDecor.camo: _C1Effect('Night camo', _c1GamerCamo, _c1GamerCamoFront),
  CardDecor.engraved: _C1Effect('Engraved gold', _c1GamerEngraved, _c1GamerEngravedFront),
  CardDecor.rgbroom: _C1Effect('RGB room', _c1GamerRgbroom, _c1GamerRgbroomFront),
  CardDecor.obsidian: _C1Effect('Obsidian', _c1GamerObsidian, _c1GamerObsidianFront),
};

// ---- Shapes and lights the gamer styles share ----

/// A gradient from [a] to [b] (places on the card), for a paint that fills any shape on it.
Shader _c1GamerBand(_C1 k, Offset a, Offset b, List<Color> colors, [List<double>? stops, TileMode tile = TileMode.clamp]) {
  Alignment at(Offset p) => Alignment(p.dx / k.w * 2 - 1, p.dy / k.h * 2 - 1);
  return LinearGradient(begin: at(a), end: at(b), colors: colors, stops: stops, tileMode: tile).createShader(k.rect);
}

/// A band of light lying across the card like a "/": its middle [pos] of the way from the top left corner (0) to the
/// bottom right one (1), [width] card widths wide. It lights [on] only (the whole card if null).
void _c1GamerSheen(_C1 k, double pos, double width, Color color, {Path? on, bool add = true, double lean = .5}) {
  final d = Offset(cos(lean), sin(lean));
  final mid = d * ((k.w * d.dx + k.h * d.dy) * pos), half = d * (k.w * width / 2);
  final paint = Paint()
    ..blendMode = add ? BlendMode.plus : BlendMode.srcOver
    ..shader = _c1GamerBand(k, mid - half, mid + half, [color.withValues(alpha: 0), color, color.withValues(alpha: 0)]);
  on == null ? k.canvas.drawRect(k.rect, paint) : k.canvas.drawPath(on, paint);
}

/// A hexagon [r] to its corners, the first one at [turn].
Path _c1GamerHex(Offset c, double r, [double turn = -pi / 2]) {
  final path = Path();
  for (var i = 0; i < 6; i++) {
    final p = c + Offset.fromDirection(turn + i * pi / 3, r);
    i == 0 ? path.moveTo(p.dx, p.dy) : path.lineTo(p.dx, p.dy);
  }
  return path..close();
}

/// A rectangle with its corners cut off.
Path _c1GamerChamfer(Rect r, double cut) => Path()
  ..moveTo(r.left + cut, r.top)
  ..lineTo(r.right - cut, r.top)
  ..lineTo(r.right, r.top + cut)
  ..lineTo(r.right, r.bottom - cut)
  ..lineTo(r.right - cut, r.bottom)
  ..lineTo(r.left + cut, r.bottom)
  ..lineTo(r.left, r.bottom - cut)
  ..lineTo(r.left, r.top + cut)
  ..close();

/// A socket-head bolt seen from above.
void _c1GamerBolt(_C1 k, Offset c, double r, {Color steel = const Color(0xFF41454E), double turn = .3}) {
  k.disc(c + Offset(r * .18, r * .26), r * 1.12, const Color(0x8C000000));
  k.fill(_c1GamerHex(c, r, turn), steel);
  k.fill(_c1GamerHex(c, r * .5, turn + pi / 6), const Color(0xFF08090B));
  k.canvas.drawArc(Rect.fromCircle(center: c, radius: r * .78), pi * 1.05, pi * .55, false, k._pen..color = const Color(0x8CFFFFFF)..strokeWidth = r * .18);
}

/// Adds [text] (digits, "-" and spaces) to [path] as the strokes of a seven-segment readout [size] high, its top
/// left corner at [at]. No text layout: a readout that changes every frame stays cheap.
void _c1GamerDigits(Path path, String text, Offset at, double size) {
  const segments = [0x3F, 0x06, 0x5B, 0x4F, 0x66, 0x6D, 0x7D, 0x07, 0x7F, 0x6F];
  final wide = size * .5, gap = size * .09;
  final y0 = at.dy, y1 = at.dy + size / 2, y2 = at.dy + size;
  var x = at.dx;
  void seg(double ax, double ay, double bx, double by) {
    path
      ..moveTo(ax, ay)
      ..lineTo(bx, by);
  }

  for (final unit in text.codeUnits) {
    final bits = unit >= 48 && unit <= 57 ? segments[unit - 48] : (unit == 45 ? 0x40 : 0);
    if (bits & 1 != 0) seg(x + gap, y0, x + wide - gap, y0);
    if (bits & 2 != 0) seg(x + wide, y0 + gap, x + wide, y1 - gap);
    if (bits & 4 != 0) seg(x + wide, y1 + gap, x + wide, y2 - gap);
    if (bits & 8 != 0) seg(x + gap, y2, x + wide - gap, y2);
    if (bits & 16 != 0) seg(x, y1 + gap, x, y2 - gap);
    if (bits & 32 != 0) seg(x, y0 + gap, x, y1 - gap);
    if (bits & 64 != 0) seg(x + gap, y1, x + wide - gap, y1);
    x += size * .86;
  }
}

/// A place near the card's edges (its words are in the middle): the same every frame for the same [dice].
Offset _c1GamerEdge(_C1 k, Random dice, [double depth = 14]) {
  final along = dice.nextDouble(), inset = depth * k.u * dice.nextDouble() * dice.nextDouble();
  return switch (dice.nextInt(4)) {
    0 => Offset(inset, k.h * along),
    1 => Offset(k.w - inset, k.h * along),
    2 => Offset(k.w * along, inset),
    _ => Offset(k.w * along, k.h - inset),
  };
}

/// Four corner brackets round [box], each arm [arm] long.
Path _c1GamerBrackets(Rect box, double arm) {
  final path = Path();
  for (final (x, sx) in [(box.left, 1.0), (box.right, -1.0)]) {
    for (final (y, sy) in [(box.top, 1.0), (box.bottom, -1.0)]) {
      path
        ..moveTo(x + sx * arm, y)
        ..lineTo(x, y)
        ..lineTo(x, y + sy * arm);
    }
  }
  return path;
}

// ---- Carbon ----
// A 2/2 twill carbon weave over the whole card, each tow lit along its middle, with a band of light that crosses it
// (the tows running down catch it a moment after the ones running across, as the real thing does). A red anodised
// rail with slots and socket bolts under the banner, and a brushed-metal plate with a machined emblem on the upper
// right. In front: a hairline of light crossing once a loop and a few glints of dust.

void _c1GamerCarbon(_C1 k) {
  final u = k.u, c = k.canvas;
  final s = 2.8 * u;
  final p1 = -.6 + 2.2 * k.loop(1), p2 = -.6 + 2.2 * k.loop(1, .5);
  // The tows running across, then the light they catch.
  c.drawRect(k.rect, Paint()..shader = _c1GamerBand(k, Offset.zero, Offset(0, s / 2), const [Color(0xFF07080A), Color(0xFF25272E)], null, TileMode.mirror));
  _c1GamerSheen(k, p1, .55, const Color(0x38C8D4FF));
  _c1GamerSheen(k, p2, .9, const Color(0x16C8D4FF));
  // The tows running down: over two, under two, a step along on each row (the twill's diagonal).
  final warp = Path();
  final cols = (k.w / s).ceil(), rows = (k.h / s).ceil();
  for (var i = 0; i < cols; i++) {
    for (var j = (4 - i % 4) % 4 - 4; j < rows; j += 4) {
      warp.addRect(Rect.fromLTWH(i * s, j * s, s, 2 * s));
    }
  }
  c.drawPath(warp, Paint()..shader = _c1GamerBand(k, Offset.zero, Offset(s / 2, 0), const [Color(0xFF090A0D), Color(0xFF2B2D35)], null, TileMode.mirror));
  _c1GamerSheen(k, p1 + .13, .5, const Color(0x40DCE4FF), on: warp);
  _c1GamerSheen(k, p2 + .2, .9, const Color(0x18DCE4FF), on: warp);
  // Darker towards the bottom and the edges, under the words.
  k.shade(const [Color(0x00000000), Color(0x73000000)], area: Rect.fromLTRB(0, 40 * u, k.w, k.h));
  k.vignette(const Color(0xFF000000), .5);

  // The red anodised rail under the banner: slots cut in it, a bolt between each run.
  final rail = Rect.fromLTRB(-u, 35.4 * u, k.w + u, 39 * u);
  c.drawRect(rail.translate(0, u * .7), k._fill..color = const Color(0x99000000));
  c.drawRect(
    rail,
    Paint()..shader = const LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0xFFFF7A66), Color(0xFFE0202E), Color(0xFFA40F1F), Color(0xFF5C0812)], stops: [0, .16, .68, 1]).createShader(rail),
  );
  final slots = Path();
  for (var x = 38.0; x < 100; x += 2.6) {
    if ((x - 46).abs() < 3 || (x - 70).abs() < 3 || (x - 94).abs() < 3) continue;
    slots.addRect(Rect.fromLTWH(x * u, rail.top + u * .9, u * 1.3, rail.height - u * 1.8));
  }
  c.save();
  c.translate(u * .25, u * .25);
  k.fill(slots, const Color(0x66FFB0A0));
  c.restore();
  k.fill(slots, const Color(0xFF3C050C));
  _c1GamerSheen(k, p1 + .05, .22, const Color(0x80FFD0C0), on: Path()..addRect(rail));
  for (final x in const [46.0, 70.0, 94.0]) {
    _c1GamerBolt(k, Offset(x * u, rail.center.dy), 1.25 * u, turn: x);
  }
  // A red pinstripe along the bottom, ending in a tab.
  k.line(Offset(6 * u, k.h - 3.6 * u), Offset(80 * u, k.h - 3.6 * u), const Color(0xD9D01C2A), u * .5);
  k.fill(_c1GamerChamfer(Rect.fromLTRB(80 * u, k.h - 5.2 * u, 94 * u, k.h - 2 * u), u * .9), const Color(0xFFB81424));
  k.line(Offset(81.2 * u, k.h - 4.7 * u), Offset(92.8 * u, k.h - 4.7 * u), const Color(0xB3FF8A78), u * .3);

  // The plate: brushed metal with a bevel, a bolt in each corner.
  final box = Rect.fromLTRB(57 * u, 6.5 * u, 95.5 * u, 28.5 * u);
  final plate = _c1GamerChamfer(box, 2.6 * u);
  k.fill(_c1GamerChamfer(box.translate(u * .7, u * 1.1), 2.6 * u), const Color(0xA6000000));
  c.drawPath(
    plate,
    Paint()..shader = const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xFFB4B9C3), Color(0xFF70757F), Color(0xFF979CA6), Color(0xFF50545D)], stops: [0, .38, .62, 1]).createShader(box),
  );
  c.save();
  c.clipPath(plate);
  final light = Path(), dark = Path();
  final random = Random(5);
  for (var i = 0; i < 44; i++) {
    final y = box.top + box.height * random.nextDouble(), x = box.left + box.width * (random.nextDouble() * 1.1 - .2);
    (i.isEven ? light : dark)
      ..moveTo(x, y)
      ..lineTo(x + box.width * (.2 + .6 * random.nextDouble()), y);
  }
  k.stroke(light, const Color(0x30FFFFFF), u * .16);
  k.stroke(dark, const Color(0x30000000), u * .16);
  _c1GamerSheen(k, p1 + .02, .2, const Color(0xB3FFFFFF));
  _c1GamerSheen(k, p2 + .1, .3, const Color(0x40FFFFFF));
  c.restore();
  k.stroke(plate, const Color(0xFF16181C), u * .5);
  k.line(Offset(box.left + 3 * u, box.top + u * .6), Offset(box.right - 3 * u, box.top + u * .6), const Color(0xB3FFFFFF), u * .28);
  k.line(Offset(box.left + 3 * u, box.bottom - u * .6), Offset(box.right - 3 * u, box.bottom - u * .6), const Color(0x73000000), u * .28);
  for (final corner in [box.topLeft + Offset(3.3 * u, 3.3 * u), box.topRight + Offset(-3.3 * u, 3.3 * u), box.bottomLeft + Offset(3.3 * u, -3.3 * u), box.bottomRight + Offset(-3.3 * u, -3.3 * u)]) {
    _c1GamerBolt(k, corner, 1.15 * u, steel: const Color(0xFF2B2E35), turn: corner.dx);
  }
  // The emblem machined into it: a hexagon round a triangle and a bore, a stepped wing on each side. Cut in, so
  // its lower right lip catches the light.
  final e = box.center;
  final wings = Path();
  for (final side in const [-1.0, 1.0]) {
    for (final (row, length) in const [(-1, 7.2), (0, 5.6), (1, 4.0)]) {
      final x = e.dx + side * 8.2 * u, y = e.dy + row * 2.5 * u, lean = side * u * .9;
      wings
        ..moveTo(x - lean, y - u * .8)
        ..lineTo(x + side * length * u - lean, y - u * .8)
        ..lineTo(x + side * (length - .9) * u + lean, y + u * .8)
        ..lineTo(x + lean, y + u * .8)
        ..close();
    }
  }
  final triangle = Path()
    ..moveTo(e.dx, e.dy - 3.7 * u)
    ..lineTo(e.dx + 3.3 * u, e.dy + 2.1 * u)
    ..lineTo(e.dx - 3.3 * u, e.dy + 2.1 * u)
    ..close();
  for (final (shift, groove, body) in const [(.3, Color(0xD9FFFFFF), Color(0xD9FFFFFF)), (.0, Color(0xFF1E2026), Color(0xFF282B32))]) {
    c.save();
    c.translate(shift * u, shift * u * 1.2);
    k.stroke(_c1GamerHex(e, 6.3 * u), groove, u * 1.05);
    k.stroke(triangle, groove, u * .8);
    k.disc(e + Offset(0, u * .15), 1.05 * u, groove);
    k.fill(wings, body);
    c.restore();
  }
}

void _c1GamerCarbonFront(_C1 k) {
  final u = k.u;
  // A hairline of light crossing the card once a loop.
  final life = k.loop(1, .18) / .3;
  if (life < 1) {
    final pos = -.1 + 1.2 * (1 - pow(1 - life, 2).toDouble());
    _c1GamerSheen(k, pos, .1, const Color(0x1FFFFFFF));
    _c1GamerSheen(k, pos, .012, Color.fromRGBO(255, 255, 255, .6 * sin(pi * life)));
  }
  // Dust catching the light near the edges.
  k.each(8, 17, (i, dice, life) {
    final at = _c1GamerEdge(k, dice) + Offset(3 * u * life, -5 * u * life);
    final size = (.9 + 1.1 * dice.nextDouble()) * u * sin(pi * life);
    k.sparkle(at, size, i % 3 == 0 ? const Color(0xFFFF9A8A) : const Color(0xFFF2F5FF), turn: pi / 4 * life);
  });
}

// ---- Tactical ----
// A night-vision display: contour lines of three hills drifting under a grid, a radar on the upper right whose
// contacts light as the beam passes, a readout of its bearing, and a bracket that travels from mark to mark and
// locks on. In front: a scan line going down the card and the display's corner brackets.

void _c1GamerTactical(_C1 k) {
  final u = k.u, c = k.canvas;
  const bright = Color(0xFFC8FFD4), green = Color(0xFF4CF07A);
  // The banner goes dark green too, and the tube glows in its middle.
  k.shade(const [Color(0xF005180D), Color(0xF005180D), Color(0x0005180D)], area: Rect.fromLTRB(0, 0, k.w, 48 * u), stops: const [0, .72, 1]);
  k.glow(k.at(.45, .45), 85 * u, const Color(0x3832C864));

  // The grid, with a cross where its lines meet.
  final grid = Path(), crosses = Path();
  const step = 12.5;
  for (var x = step; x < 100; x += step) {
    grid
      ..moveTo(x * u, 0)
      ..lineTo(x * u, k.h);
  }
  for (var y = step * u; y < k.h; y += step * u) {
    grid
      ..moveTo(0, y)
      ..lineTo(k.w, y);
    for (var x = step; x < 100; x += step) {
      crosses
        ..moveTo(x * u - u, y)
        ..lineTo(x * u + u, y)
        ..moveTo(x * u, y - u)
        ..lineTo(x * u, y + u);
    }
  }
  k.stroke(grid, const Color(0x174CF07A), u * .22);
  k.stroke(crosses, const Color(0x664CF07A), u * .28);

  // Contour lines: each hill a nest of rings of the same wobbly outline, slowly changing shape as it drifts.
  final thin = Path(), thick = Path();
  for (final (x, y, fromBottom, reach, phase) in const [(22.0, 72.0, false, 30.0, .0), (82.0, 30.0, true, 36.0, .37), (52.0, 62.0, true, 22.0, .71), (30.0, 6.0, false, 24.0, .19)]) {
    final centre = Offset(x * u + 3.5 * u * k.wave(1, phase), (fromBottom ? k.h - y * u : y * u) + 2.5 * u * k.wave(1, phase + .25));
    final a3 = .15 + .05 * k.wave(1, phase + .1), a5 = .08 + .04 * k.wave(2, phase), turn = .5 * k.wave(1, phase + .6);
    for (var level = 0; level < 6; level++) {
      final r = reach * u * (level + .6) / 6, path = level.isOdd ? thick : thin;
      for (var i = 0; i <= 40; i++) {
        final a = 2 * pi * i / 40;
        final wobble = 1 + a3 * sin(3 * a + turn + phase * 9 + level * .22) + a5 * sin(5 * a - turn * 1.6 + phase * 5 - level * .3);
        final p = centre + Offset(cos(a) * 1.25, sin(a)) * (r * wobble);
        i == 0 ? path.moveTo(p.dx, p.dy) : path.lineTo(p.dx, p.dy);
      }
    }
  }
  k.stroke(thin, const Color(0x3D4CF07A), u * .28);
  k.stroke(thick, const Color(0x6B4CF07A), u * .42);

  // Ticks up the left edge and along the bottom, a number at every fifth.
  final ticks = Path(), numbers = Path();
  for (var i = 1; i * 2.5 * u < k.h; i++) {
    final y = k.h - i * 2.5 * u;
    ticks
      ..moveTo(0, y)
      ..lineTo((i % 5 == 0 ? 3 : 1.5) * u, y);
    if (i % 10 == 0 && y > 50 * u) _c1GamerDigits(numbers, '${40 + i ~/ 2}', Offset(4 * u, y - 1.1 * u), 2.2 * u);
  }
  for (var i = 1; i < 40; i++) {
    ticks
      ..moveTo(i * 2.5 * u, k.h)
      ..lineTo(i * 2.5 * u, k.h - (i % 5 == 0 ? 3 : 1.5) * u);
    if (i % 10 == 0) _c1GamerDigits(numbers, '${17 + i ~/ 5}', Offset(i * 2.5 * u - 1.6 * u, k.h - 6.4 * u), 2.2 * u);
  }
  k.stroke(ticks, const Color(0x994CF07A), u * .3);

  // The marks, and the bracket that goes from one to the next: it slides over, closes in and locks.
  final marks = [Offset(45 * u, 12 * u), Offset(87 * u, 49 * u), Offset(58 * u, k.h - 13 * u), Offset(13 * u, k.h - 36 * u)];
  final leg = k.t * marks.length, f = leg % 1, n = leg.floor() % marks.length;
  final move = min(f / .42, 1.0), lock = ((f - .42) / .1).clamp(0.0, 1.0);
  final at = Offset.lerp(marks[(n + marks.length - 1) % marks.length], marks[n], 1 - pow(1 - move, 3).toDouble())!;
  final diamonds = Path();
  for (final m in marks) {
    diamonds
      ..moveTo(m.dx, m.dy - 1.3 * u)
      ..lineTo(m.dx + 1.3 * u, m.dy)
      ..lineTo(m.dx, m.dy + 1.3 * u)
      ..lineTo(m.dx - 1.3 * u, m.dy)
      ..close();
  }
  k.stroke(diamonds, const Color(0xB34CF07A), u * .35);
  final locked = lock >= 1;
  final blink = locked && f < .8 ? (.55 + .45 * k.wave(24)) : 1.0;
  final half = (6.2 - 2.4 * lock) * u;
  final guide = Path()
    ..moveTo(0, at.dy)
    ..lineTo(at.dx - half - u, at.dy)
    ..moveTo(at.dx + half + u, at.dy)
    ..lineTo(k.w, at.dy)
    ..moveTo(at.dx, 0)
    ..lineTo(at.dx, at.dy - half - u)
    ..moveTo(at.dx, at.dy + half + u)
    ..lineTo(at.dx, k.h);
  k.stroke(guide, const Color(0x2E4CF07A), u * .25);
  if (locked) {
    k.glow(at, half * 2.2, green.withValues(alpha: .28 * blink));
    k.fill(diamonds, bright.withValues(alpha: 0));
    k.disc(at, .75 * u, bright.withValues(alpha: blink));
  }
  final box = Rect.fromCircle(center: at, radius: half);
  k.stroke(_c1GamerBrackets(box, half * .5), green.withValues(alpha: .35 * blink), u * 1.3);
  k.stroke(_c1GamerBrackets(box, half * .5), (locked ? bright : green).withValues(alpha: blink), u * .55);
  // Where it is, read out beside it.
  _c1GamerDigits(numbers, '${(at.dx / u * 4).round().toString().padLeft(3, '0')} ${(at.dy / u * 4).round().toString().padLeft(3, '0')}', at + Offset(-5.2 * u, half + 1.6 * u), 1.9 * u);

  // The radar: rings, a beam going round twice a loop, and contacts that light as it passes and fade after.
  final radar = Offset(74 * u, 18.5 * u), r = 13 * u;
  k.glow(radar, r * 1.9, const Color(0x3832C864));
  k.disc(radar, r + 1.4 * u, const Color(0xF2020C06));
  final beam = 2 * pi * k.loop(2);
  c.drawCircle(
    radar,
    r,
    Paint()
      ..shader = SweepGradient(
        colors: const [Color(0x004CF07A), Color(0x004CF07A), Color(0x1F4CF07A), Color(0xB34CF07A)],
        stops: const [0, .55, .8, 1],
        transform: GradientRotation(beam),
      ).createShader(Rect.fromCircle(center: radar, radius: r)),
  );
  final dial = Path()
    ..addOval(Rect.fromCircle(center: radar, radius: r * .66))
    ..addOval(Rect.fromCircle(center: radar, radius: r * .33))
    ..moveTo(radar.dx - r, radar.dy)
    ..lineTo(radar.dx + r, radar.dy)
    ..moveTo(radar.dx, radar.dy - r)
    ..lineTo(radar.dx, radar.dy + r);
  for (var i = 0; i < 36; i++) {
    final d = Offset.fromDirection(i * pi / 18);
    dial
      ..moveTo(radar.dx + d.dx * r, radar.dy + d.dy * r)
      ..lineTo(radar.dx + d.dx * (r + (i % 9 == 0 ? 1.9 : .9) * u), radar.dy + d.dy * (r + (i % 9 == 0 ? 1.9 : .9) * u));
  }
  k.stroke(dial, const Color(0x804CF07A), u * .28);
  k.ring(radar, r, green, u * .5);
  k.line(radar, radar + Offset.fromDirection(beam, r), bright, u * .45);
  for (final (turn, far) in const [(.07, .56), (.3, .82), (.46, .36), (.68, .7), (.87, .5)]) {
    final age = (k.loop(2) - turn) % 1, lit = pow(1 - age, 2.5).toDouble();
    final blip = radar + Offset.fromDirection(2 * pi * turn, r * far);
    k.glow(blip, 3.2 * u * lit, green.withValues(alpha: .8 * lit));
    k.disc(blip, (.55 + .5 * lit) * u, Color.lerp(const Color(0xFF1C6B3A), bright, lit)!);
    if (age < .25) k.ring(blip, (1 + 9 * age) * u, bright.withValues(alpha: .7 * (1 - age / .25)), u * .25);
  }
  k.disc(radar, .8 * u, bright);
  // The beam's bearing, counted in fives.
  _c1GamerDigits(numbers, ((k.loop(2) * 72).floor() * 5).toString().padLeft(3, '0'), Offset(52.5 * u, 3 * u), 2.6 * u);
  k.stroke(numbers, const Color(0xCC6CF792), u * .34);

  // The tube: fine lines across it, dark round its rim.
  final lines = Path();
  for (var y = 0.0; y < k.h; y += 1.3 * u) {
    lines
      ..moveTo(0, y)
      ..lineTo(k.w, y);
  }
  k.stroke(lines, const Color(0x1F000000), u * .4);
  k.vignette(const Color(0xFF000603), .72);
}

void _c1GamerTacticalFront(_C1 k) {
  final u = k.u;
  // A scan line going down the display, a faint trail above it.
  final y = k.h * (k.loop(1) * 1.2 - .1);
  k.shade(const [Color(0x004CF07A), Color(0x244CF07A)], area: Rect.fromLTRB(0, y - 10 * u, k.w, y));
  k.line(Offset(0, y), Offset(k.w, y), const Color(0x99C8FFD4), u * .3);
  // The display's corners.
  final box = k.rect.deflate(2.6 * u);
  final corners = _c1GamerBrackets(box, 7 * u);
  k.stroke(corners, Color.fromRGBO(76, 240, 122, .18 + .2 * k.pulse(3)), u * 1.6);
  k.stroke(corners, Color.fromRGBO(200, 255, 212, .6 + .4 * k.pulse(3)), u * .6);
}

// ---- Mech core ----
// Gunmetal armour plates with seams and rivets, hazard stripes, a reactor on the upper right (two segmented rings
// turning against each other round a pulsing core, a conduit carrying its light down), strips of lights running,
// and two vents along the bottom letting out steam. In front: steam drifting up and sparks spitting from a seam.

void _c1GamerMechcore(_C1 k) {
  final u = k.u, c = k.canvas, h = k.h;
  const orange = Color(0xFFFF8A1E), hot = Color(0xFFFFE6B0), black = Color(0xFF07080A);
  final beat = k.pulse(3);
  // Plating over the whole card, the banner too: a lighter plate on the upper left, a darker one along the bottom.
  k.shade(const [Color(0xFF3D424C), Color(0xFF24272E), Color(0xFF121418)]);
  final upper = Path()
    ..moveTo(0, 0)
    ..lineTo(40 * u, 0)
    ..lineTo(40 * u, 10 * u)
    ..lineTo(48 * u, 18 * u)
    ..lineTo(48 * u, 37 * u)
    ..lineTo(0, 37 * u)
    ..close();
  final lower = Path()
    ..moveTo(0, h - 30 * u)
    ..lineTo(30 * u, h - 30 * u)
    ..lineTo(38 * u, h - 22 * u)
    ..lineTo(k.w, h - 22 * u)
    ..lineTo(k.w, h)
    ..lineTo(0, h)
    ..close();
  k.fill(upper, const Color(0x1FC8D6FF));
  k.fill(lower, const Color(0x59000000));
  // Wear: faint scuffs along the metal.
  final scuffs = Path();
  final random = Random(8);
  for (var i = 0; i < 26; i++) {
    final x = k.w * random.nextDouble(), y = h * random.nextDouble();
    scuffs
      ..moveTo(x, y)
      ..lineTo(x + (4 + 14 * random.nextDouble()) * u, y + (random.nextDouble() - .5) * u);
  }
  k.stroke(scuffs, const Color(0x12FFFFFF), u * .25);
  // The seams between the plates: a dark gap with a lit lip.
  final seams = Path()
    ..moveTo(40 * u, -u)
    ..lineTo(40 * u, 10 * u)
    ..lineTo(48 * u, 18 * u)
    ..lineTo(48 * u, 37 * u)
    ..moveTo(-u, 37 * u)
    ..lineTo(48 * u, 37 * u)
    ..lineTo(56 * u, 45 * u)
    ..lineTo(k.w + u, 45 * u)
    ..moveTo(88 * u, 45 * u)
    ..lineTo(88 * u, h - 22 * u)
    ..moveTo(-u, h - 30 * u)
    ..lineTo(30 * u, h - 30 * u)
    ..lineTo(38 * u, h - 22 * u)
    ..lineTo(k.w + u, h - 22 * u);
  c.save();
  c.translate(u * .5, u * .55);
  k.stroke(seams, const Color(0x38FFFFFF), u * .45);
  c.restore();
  k.stroke(seams, black, u * .9);
  // Rivets along them.
  final holes = Path(), heads = Path(), shine = Path();
  void rivet(double x, double y) {
    holes.addOval(Rect.fromCircle(center: Offset(x + u * .2, y + u * .3), radius: u * 1.05));
    heads.addOval(Rect.fromCircle(center: Offset(x, y), radius: u * .85));
    shine.addOval(Rect.fromCircle(center: Offset(x - u * .25, y - u * .3), radius: u * .3));
  }

  for (var x = 4.0; x < 46; x += 7) {
    rivet(x * u, 33.6 * u);
  }
  for (var x = 4.0; x < 30; x += 7) {
    rivet(x * u, h - 26.6 * u);
  }
  for (var y = 50 * u; y < h - 26 * u; y += 9 * u) {
    rivet(84.6 * u, y);
  }
  for (final y in const [4.0, 12.0, 22.0, 30.0]) {
    rivet(51.5 * u, y * u);
  }
  k.fill(holes, const Color(0x99000000));
  k.fill(heads, const Color(0xFF4A505B));
  k.fill(shine, const Color(0xB3DCE6FF));

  // Hazard stripes: a band along the lower seam and one across the top of the left plate.
  for (final band in [Rect.fromLTRB(38 * u, h - 21 * u, k.w, h - 16.6 * u), Rect.fromLTRB(0, 0, 39.4 * u, 4.2 * u)]) {
    c.save();
    c.clipRect(band);
    c.drawRect(band, k._fill..color = const Color(0xFFE8860F));
    final stripes = Path();
    for (var x = band.left - band.height; x < band.right + band.height; x += 5 * u) {
      stripes
        ..moveTo(x, band.bottom)
        ..lineTo(x + band.height, band.top)
        ..lineTo(x + band.height + 2.5 * u, band.top)
        ..lineTo(x + 2.5 * u, band.bottom)
        ..close();
    }
    k.fill(stripes, const Color(0xFF111215));
    k.shade(const [Color(0x40FFFFFF), Color(0x00000000), Color(0x8C000000)], area: band);
    c.restore();
    c.drawRect(band, k._pen..color = black..strokeWidth = u * .5);
  }

  // The vents: louvres over a hot glow, steam coming out.
  for (final x in const [7.0, 58.0]) {
    final vent = Rect.fromLTRB(x * u, h - 13 * u, (x + 27) * u, h - 3.6 * u);
    c.drawRRect(RRect.fromRectAndRadius(vent.inflate(u * .9), Radius.circular(u * 1.6)), k._fill..color = const Color(0xFF30343C));
    c.drawRRect(RRect.fromRectAndRadius(vent, Radius.circular(u)), k._fill..color = const Color(0xFF040506));
    k.shade([orange.withValues(alpha: 0), orange.withValues(alpha: .35 + .3 * k.pulse(3, x / 60))], area: vent);
    final louvres = Path(), lips = Path();
    for (var i = 0; i < 4; i++) {
      final y = vent.top + vent.height * (i + .2) / 4;
      louvres.addRect(Rect.fromLTRB(vent.left + u * .6, y, vent.right - u * .6, y + vent.height * .13));
      lips
        ..moveTo(vent.left + u * .6, y)
        ..lineTo(vent.right - u * .6, y);
    }
    k.fill(louvres, const Color(0xFF1C1F25));
    k.stroke(lips, const Color(0x80AEB8CC), u * .28);
    k.each(4, 40 + x.round(), (i, dice, life) {
      final at = Offset(vent.left + vent.width * (.15 + .7 * dice.nextDouble()) + 4 * u * sin(2 * pi * (life + dice.nextDouble())), vent.top + 3 * u - 30 * u * life);
      k.glow(at, (5 + 12 * life) * u, Color.fromRGBO(226, 232, 240, .24 * sin(pi * life)));
    });
  }

  // Strips of lights, the lit one running along each.
  void strip(Offset from, Offset step, int count, double phase) {
    final size = Size(step.dx == 0 ? 1.7 * u : 2.2 * u, step.dx == 0 ? 2.2 * u : 1.7 * u);
    for (var i = 0; i < count; i++) {
      final lit = pow(1 - (k.loop(2, phase) - i / count) % 1, 4).toDouble();
      final at = from + step * i.toDouble();
      if (lit > .4) k.glow(at, 3.4 * u * lit, orange.withValues(alpha: .7 * lit));
      c.drawRect(Rect.fromCenter(center: at, width: size.width, height: size.height), k._fill..color = Color.lerp(const Color(0xFF3A2410), hot, lit)!);
    }
  }

  strip(Offset(5 * u, 9 * u), Offset(3.4 * u, 0), 10, 0);
  strip(Offset(93.5 * u, 51 * u), Offset(0, 3.4 * u), max(3, ((h - 78 * u) / (3.4 * u)).floor()), .4);

  // The reactor. Its housing first, lit by the core, with a conduit going down to the seam.
  final core = Offset(74 * u, 19 * u), r = 14.6 * u;
  k.glow(core, r * 2.7, orange.withValues(alpha: .2 + .12 * beat), add: true);
  final conduit = Rect.fromLTRB(70.6 * u, 30 * u, 77.4 * u, 45 * u);
  c.drawRect(conduit, Paint()..shader = const LinearGradient(colors: [Color(0xFF14161A), Color(0xFF596070), Color(0xFF14161A)]).createShader(conduit));
  for (var i = 0; i < 4; i++) {
    final lit = pow(1 - (k.loop(3) - i / 4) % 1, 3).toDouble();
    c.drawRect(Rect.fromCenter(center: Offset(74 * u, (35.5 + i * 2.6) * u), width: 2.6 * u, height: 1.3 * u), k._fill..color = Color.lerp(const Color(0xFF4A2A0C), hot, lit)!);
  }
  k.disc(core + Offset(u * .6, u), r + 1.5 * u, const Color(0xA6000000));
  k.disc(core, r + 1.1 * u, black);
  c.drawCircle(
    core,
    r,
    Paint()..shader = const RadialGradient(center: Alignment(-.45, -.55), radius: 1.1, colors: [Color(0xFF6E7684), Color(0xFF343842), Color(0xFF17191E)], stops: [0, .5, 1]).createShader(Rect.fromCircle(center: core, radius: r)),
  );
  final studs = Path();
  for (var i = 0; i < 8; i++) {
    studs.addOval(Rect.fromCircle(center: core + Offset.fromDirection(i * pi / 4 + pi / 8, r * .89), radius: u * .85));
  }
  k.fill(studs, const Color(0xFF0C0D10));
  k.canvas.drawArc(Rect.fromCircle(center: core, radius: r - u * .5), pi * 1.05, pi * .5, false, k._pen..color = const Color(0x80FFFFFF)..strokeWidth = u * .4);
  // The well the rings turn in.
  final well = r * .76;
  k.disc(core, well, const Color(0xFF040405));
  k.glow(core, well, orange.withValues(alpha: .5 + .3 * beat));
  final cap = Paint()
    ..style = PaintingStyle.stroke
    ..strokeCap = StrokeCap.butt;
  Path arcs(double radius, int count, double turn, double part) {
    final path = Path();
    for (var i = 0; i < count; i++) {
      path.addArc(Rect.fromCircle(center: core, radius: radius), turn + i * 2 * pi / count, 2 * pi / count * part);
    }
    return path;
  }

  final outer = 2 * pi * k.loop(1) / 2, inner = -2 * pi * k.loop(1) * 3 / 4;
  c.drawPath(arcs(well * .84, 6, outer, .74), cap..color = const Color(0xFF8A93A3)..strokeWidth = 2.5 * u);
  c.drawPath(arcs(well * .84 - u * .9, 6, outer, .74), cap..color = const Color(0xFF2A2D35)..strokeWidth = .8 * u);
  c.drawPath(arcs(well * .84 + u * 1.05, 6, outer + .08, .5), cap..color = orange..strokeWidth = .5 * u);
  c.drawPath(arcs(well * .5, 4, inner, .62), cap..color = const Color(0xFF16181C)..strokeWidth = 2.6 * u);
  c.drawPath(arcs(well * .5, 4, inner + .1, .5), cap..color = Color.lerp(orange, hot, beat)!..strokeWidth = 1.1 * u);
  // The core itself.
  k.glow(core, well * .62, hot.withValues(alpha: .75 + .25 * beat), add: true);
  k.disc(core, well * (.19 + .03 * beat), const Color(0xFFFFF6E0));
  k.sparkle(core, well * (.42 + .1 * beat), const Color(0xE6FFF6E0), turn: 2 * pi * k.loop(1) / 4, halo: orange);
}

void _c1GamerMechcoreFront(_C1 k) {
  final u = k.u;
  const orange = Color(0xFFFF8A1E), hot = Color(0xFFFFE6B0);
  // Steam off the vents, drifting up past the card's lower corners.
  k.each(6, 61, (i, dice, life) {
    final x = (i.isEven ? 8 + 22 * dice.nextDouble() : 62 + 26 * dice.nextDouble()) * u + 5 * u * sin(2 * pi * (life + dice.nextDouble()));
    k.glow(Offset(x, k.h - 4 * u - 40 * u * life), (7 + 13 * life) * u, Color.fromRGBO(236, 240, 246, .13 * sin(pi * life)));
  });
  // Sparks spitting from the seam on the right, twice a loop.
  final spit = k.loop(2, .15) / .34;
  if (spit < 1) {
    final from = Offset(88 * u, 45 * u);
    k.glow(from, 7 * u * (1 - spit), orange.withValues(alpha: .8 * (1 - spit)), add: true);
    final random = Random(3 + (k.t * 2 + .15).floor() % 2);
    for (var i = 0; i < 11; i++) {
      final angle = pi * (.15 + .7 * random.nextDouble()), speed = (10 + 22 * random.nextDouble()) * u;
      final v = Offset.fromDirection(angle, speed) + Offset(0, -9 * u);
      Offset at(double f) => from + v * f + Offset(0, 26 * u * f * f);
      final fade = 1 - spit;
      k.line(at(spit), at(max(0, spit - .07)), orange.withValues(alpha: fade), u * .55);
      k.line(at(spit), at(max(0, spit - .03)), hot.withValues(alpha: fade), u * .3);
    }
  }
}

// ---- Neon skull ----
// A neon sign on a brick wall over the banner: a skull in magenta tubing with cyan eyes, two cyan bolts crossed
// behind it (one with a bad contact that buzzes), all humming and flickering like the real thing, its light lying in
// long streaks on a wet street along the bottom. Now and then the picture glitches: slices of the sign jump
// sideways. In front: slivers of the glitch at the card's edges and sparks dropping off the sign.

/// A neon tube along [path]: dark glass when off, and [lit] (0 to 1) a white-hot core in [color] with its glow.
void _c1GamerNeon(_C1 k, Path path, Color color, double width, double lit) {
  k.stroke(path, const Color(0xFF30263A), width);
  if (lit <= .02) return;
  k.stroke(path, color.withValues(alpha: .12 * lit), width * 5.6);
  k.stroke(path, color.withValues(alpha: .3 * lit), width * 2.6);
  k.stroke(path, color.withValues(alpha: lit), width);
  k.stroke(path, Color.fromRGBO(255, 255, 255, .92 * lit), width * .36);
}

/// How brightly a sign's tube burns right now: a steady hum, and a stutter for [stutter] of the loop from [phase].
double _c1GamerHum(_C1 k, int id, double phase, [double stutter = .08]) {
  final hum = .93 + .07 * k.wave(18, id * .31);
  if (k.loop(1, phase) > stutter) return hum;
  return Random((k.t * 75).floor() * 31 + id).nextDouble() < .45 ? .18 : hum;
}

/// When the picture glitches (twice a loop): the dice for this instant, or null.
Random? _c1GamerGlitch(_C1 k) => k.loop(2, .37) < .075 ? Random((k.t * 36).floor() * 13 + 5) : null;

void _c1GamerNeonskull(_C1 k) {
  final u = k.u, c = k.canvas, h = k.h;
  const magenta = Color(0xFFFF2BD6), cyan = Color(0xFF2BF0FF), wall = Color(0xFF120722);
  final skullLit = _c1GamerHum(k, 1, .1, .05), eyesLit = _c1GamerHum(k, 2, .55, .06), boltLit = _c1GamerHum(k, 3, .8, .05), badLit = _c1GamerHum(k, 4, .2, .34);
  final at = Offset(73 * u, 17 * u);

  // The wall, brick by brick, lit by the sign.
  k.shade(const [wall, wall, Color(0x00120722)], area: Rect.fromLTRB(0, 0, k.w, 52 * u), stops: const [0, .68, 1]);
  final bricks = Path();
  for (var row = 0; row * 3.7 < 32.5; row++) {
    final y = row * 3.7 * u;
    bricks
      ..moveTo(0, y)
      ..lineTo(k.w, y);
    for (var x = row.isEven ? 0.0 : 4.6; x < 100; x += 9.2) {
      bricks
        ..moveTo(x * u, y)
        ..lineTo(x * u, y + 3.7 * u);
    }
  }
  k.stroke(bricks, const Color(0xFF06020C), u * .55);
  c.save();
  c.translate(0, u * .45);
  k.stroke(bricks, const Color(0x1FB48CFF), u * .22);
  c.restore();
  k.shade(const [Color(0x00120722), wall], area: Rect.fromLTRB(0, 24 * u, k.w, 36.2 * u));
  k.glow(at, 46 * u, magenta.withValues(alpha: .36 * skullLit));
  k.glow(at + Offset(-15 * u, 2 * u), 20 * u, cyan.withValues(alpha: .2 * boltLit));
  k.glow(at + Offset(15 * u, 2 * u), 20 * u, cyan.withValues(alpha: .2 * badLit));

  // The sign's tubes, in the card's hundredths round the skull's middle.
  Offset p(double x, double y) => at + Offset(x * u, y * u);
  Path through(List<(double, double)> points, {bool close = false}) {
    final path = Path()..moveTo(p(points[0].$1, points[0].$2).dx, p(points[0].$1, points[0].$2).dy);
    for (final (x, y) in points.skip(1)) {
      path.lineTo(p(x, y).dx, p(x, y).dy);
    }
    if (close) path.close();
    return path;
  }

  final skull = Path()
    ..moveTo(p(-5.4, 6.2).dx, p(-5.4, 6.2).dy)
    ..cubicTo(p(-10.6, 4).dx, p(-10.6, 4).dy, p(-10.4, -11).dx, p(-10.4, -11).dy, at.dx, p(0, -11.2).dy)
    ..cubicTo(p(10.4, -11).dx, p(10.4, -11).dy, p(10.6, 4).dx, p(10.6, 4).dy, p(5.4, 6.2).dx, p(5.4, 6.2).dy)
    ..lineTo(p(5.4, 10.4).dx, p(5.4, 10.4).dy)
    ..quadraticBezierTo(p(5.4, 12.4).dx, p(5.4, 12.4).dy, p(3.6, 12.4).dx, p(3.6, 12.4).dy)
    ..lineTo(p(-3.6, 12.4).dx, p(-3.6, 12.4).dy)
    ..quadraticBezierTo(p(-5.4, 12.4).dx, p(-5.4, 12.4).dy, p(-5.4, 10.4).dx, p(-5.4, 10.4).dy)
    ..close();
  final teeth = Path();
  for (final x in const [-2.7, 0.0, 2.7]) {
    teeth
      ..moveTo(p(x, 8.6).dx, p(x, 8.6).dy)
      ..lineTo(p(x, 12.2).dx, p(x, 12.2).dy);
  }
  teeth.addPath(through(const [(-1.3, 5.6), (0, 2.9), (1.3, 5.6)]), Offset.zero);
  final eyes = Path()
    ..addPath(through(const [(-7.2, -3.4), (-1.8, -1.2), (-2.4, 2.3), (-6.4, 1.5)], close: true), Offset.zero)
    ..addPath(through(const [(7.2, -3.4), (1.8, -1.2), (2.4, 2.3), (6.4, 1.5)], close: true), Offset.zero);
  // Each bolt in two lengths: it passes behind the skull.
  final bolt = Path()
    ..addPath(through(const [(-17.5, -12), (-11.2, -7.2), (-13.6, -5.8), (-10.2, -2.6)]), Offset.zero)
    ..addPath(through(const [(7.4, 8.2), (11.8, 10.6), (9.6, 12), (16.5, 16.2)]), Offset.zero);
  final bad = Path()
    ..addPath(through(const [(17.5, -12), (11.2, -7.2), (13.6, -5.8), (10.2, -2.6)]), Offset.zero)
    ..addPath(through(const [(-7.4, 8.2), (-11.8, 10.6), (-9.6, 12), (-16.5, 16.2)]), Offset.zero);
  // What holds it to the wall.
  final mounts = Path();
  for (final (x, y) in const [(-10.2, -4.0), (10.2, -4.0), (0.0, 12.4), (-14.6, -9.8), (14.6, -9.8), (-13.0, 13.4), (13.0, 13.4)]) {
    mounts.addRect(Rect.fromCenter(center: p(x, y), width: 1.5 * u, height: 1.5 * u));
  }
  void sign() {
    k.fill(mounts, const Color(0xFF05020A));
    _c1GamerNeon(k, bolt, cyan, u * .95, boltLit);
    _c1GamerNeon(k, bad, cyan, u * .95, badLit);
    _c1GamerNeon(k, skull, magenta, u * 1.15, skullLit);
    _c1GamerNeon(k, teeth, magenta, u * .8, skullLit);
    _c1GamerNeon(k, eyes, cyan, u * .9, eyesLit);
  }

  sign();
  // The glitch: slices of the sign jump sideways for an instant.
  final glitch = _c1GamerGlitch(k);
  if (glitch != null) {
    for (var i = 0; i < 2; i++) {
      final slice = Rect.fromLTWH(46 * u, (2 + 27 * glitch.nextDouble()) * u, 54 * u, (1.4 + 2.6 * glitch.nextDouble()) * u);
      c.save();
      c.clipRect(slice);
      c.drawRect(slice, k._fill..color = wall);
      c.translate((glitch.nextDouble() - .5) * 13 * u, 0);
      sign();
      c.restore();
    }
  }

  // The wet street: the sign's colours drawn out into long streaks, broken by ripples.
  final street = Rect.fromLTRB(0, h - 30 * u, k.w, h);
  k.shade(const [Color(0x00030106), Color(0xB3030106)], area: street);
  c.save();
  c.clipRect(street);
  c.translate(0, street.top);
  c.scale(1, 3.2);
  k.glow(Offset(73 * u, 3 * u), 13 * u, magenta.withValues(alpha: .5 * skullLit));
  k.glow(Offset(56 * u, 2.5 * u), 7 * u, cyan.withValues(alpha: .4 * boltLit));
  k.glow(Offset(90 * u, 2.5 * u), 7 * u, cyan.withValues(alpha: .4 * badLit));
  k.glow(Offset(22 * u, 4 * u), 9 * u, const Color(0x333C6CFF));
  c.restore();
  final ripples = Path(), glints = Path();
  final random = Random(9);
  for (var i = 0; i < 22; i++) {
    final y = street.top + street.height * pow(random.nextDouble(), .8), length = (5 + 14 * random.nextDouble()) * u;
    final x = k.w * (.3 + .7 * random.nextDouble()) - length / 2 + 2.5 * u * k.wave(1 + i % 2, random.nextDouble());
    (i % 3 == 0 ? glints : ripples)
      ..moveTo(x, y)
      ..lineTo(x + length, y);
  }
  k.stroke(ripples, const Color(0xCC050209), u * .55);
  k.stroke(glints, Color.lerp(magenta, const Color(0xFFFFFFFF), .45)!.withValues(alpha: .3 + .25 * k.pulse(2)), u * .28);
  k.line(Offset(0, street.top), Offset(k.w, street.top), const Color(0x408A4AD0), u * .3);
}

void _c1GamerNeonskullFront(_C1 k) {
  final u = k.u;
  const magenta = Color(0xFFFF2BD6), cyan = Color(0xFF2BF0FF);
  // Slivers of the glitch at the card's edges.
  final glitch = _c1GamerGlitch(k);
  if (glitch != null) {
    for (var i = 0; i < 4; i++) {
      final y = k.h * glitch.nextDouble(), length = (8 + 22 * glitch.nextDouble()) * u, thick = (.4 + .9 * glitch.nextDouble()) * u;
      final x = i.isEven ? 0.0 : k.w - length;
      k.canvas.drawRect(Rect.fromLTWH(x, y, length, thick), k._fill..color = (i % 3 == 0 ? magenta : cyan).withValues(alpha: .75));
      k.canvas.drawRect(Rect.fromLTWH(x + (i.isEven ? 1 : -1) * 2 * u, y + thick, length * .6, thick * .5), k._fill..color = const Color(0xB3FFFFFF));
    }
  }
  // Sparks dropping off the bad bolt's ends, one after the other.
  for (final (phase, x, y, drift) in const [(.2, 90.0, 5.0, 3.0), (.62, 89.5, 33.0, -4.0), (.86, 56.5, 33.0, 2.0)]) {
    final life = k.loop(1, phase) / .46;
    if (life >= 1) continue;
    Offset where(double f) => Offset((x + drift * f) * u, y * u + (k.h - y * u - 3 * u) * f * f);
    final head = where(life), fade = life < .85 ? 1.0 : (1 - life) / .15;
    k.line(where(max(0, life - .09)), head, cyan.withValues(alpha: .55 * fade), u * .5);
    k.glow(head, 3.4 * u, cyan.withValues(alpha: .7 * fade));
    k.sparkle(head, (1.1 + .5 * k.wave(9, phase)) * u * fade, const Color(0xFFFFFFFF), turn: pi / 4);
  }
}

// ---- Tracer fire ----
// A rifle's barrel coming in from the upper right, firing bursts down across the banner: a star of flame at the
// muzzle on each shot that lights the scene for an instant, tracers streaking away with their smoke hanging behind,
// far tracers crossing the sky, brass tumbling out and lying spent along the bottom. In front: three casings
// falling past, close and big.

/// A spent casing [size] long with its middle at [c], turned by [turn]: brass with a lit side and a dark mouth,
/// [lit] 0 (in the dark) to 1. [fine]: with its rim and groove.
void _c1GamerCasing(_C1 k, Offset c, double size, double turn, {double lit = 1, bool fine = true}) {
  final cv = k.canvas, wide = size * .36;
  cv.save();
  cv.translate(c.dx, c.dy);
  cv.rotate(turn);
  final body = Rect.fromLTRB(-size / 2, -wide / 2, size / 2, wide / 2);
  cv.drawRRect(RRect.fromRectAndRadius(body, Radius.circular(wide * .14)), k._fill..color = Color.lerp(const Color(0xFF4E3210), const Color(0xFFDBA23A), lit)!);
  cv.drawRect(Rect.fromLTRB(body.left, wide * .14, body.right, wide / 2), k._fill..color = Color.lerp(const Color(0xFF2A1A08), const Color(0xFF8E5A1A), lit)!);
  cv.drawRect(Rect.fromLTRB(body.left + size * .14, -wide * .34, body.right - size * .1, -wide * .13), k._fill..color = Color.lerp(const Color(0xFF86662C), const Color(0xFFFFF2C0), lit)!);
  if (fine) {
    cv.drawRect(Rect.fromLTRB(body.left - size * .01, -wide * .58, body.left + size * .08, wide * .58), k._fill..color = Color.lerp(const Color(0xFF3A260C), const Color(0xFFB8822A), lit)!);
    cv.drawRect(Rect.fromLTRB(body.left + size * .12, -wide / 2, body.left + size * .16, wide / 2), k._fill..color = const Color(0xB32A1A08));
  }
  cv.drawOval(Rect.fromCenter(center: Offset(body.right, 0), width: size * .11, height: wide * .84), k._fill..color = const Color(0xFF160E05));
  cv.restore();
}

void _c1GamerTracers(_C1 k) {
  final u = k.u, c = k.canvas, h = k.h;
  const orange = Color(0xFFFF7A1E), yellow = Color(0xFFFFD24A), white = Color(0xFFFFF8E6);
  final muzzle = Offset(55 * u, 18 * u);
  const aim = pi - .36;
  // Three bursts a loop, three shots each. How bright the flash is now, and which shot it is.
  final volley = k.loop(3);
  var flash = 0.0, shot = 0;
  for (var i = 0; i < 3; i++) {
    final age = (volley - i * .075) / .05;
    if (age >= 0 && age < 1) {
      flash = 1 - age;
      shot = i + (k.t * 3).floor() * 3;
    }
  }

  // A warm dark over the banner, the haze of the firing and the light of the flash.
  k.shade(const [Color(0xEB160D08), Color(0xEB160D08), Color(0x00160D08)], area: Rect.fromLTRB(0, 0, k.w, 52 * u), stops: const [0, .66, 1]);
  k.glow(muzzle, 58 * u, const Color(0x38FF6A1E));
  k.glow(muzzle, 85 * u, orange.withValues(alpha: .42 * flash), add: true);

  // Banks of smoke drifting across, and a far ridge with the fight flickering behind it.
  for (final (y, width, phase, seed) in const [(30.0, 60.0, .0, 4), (47.0, 46.0, .55, 9)]) {
    k.fill(_C1.cloudPath(Offset(-35 * u + 170 * u * k.loop(1, phase), y * u), width * u, seed, lumps: 6), const Color(0x38050302));
  }
  k.shade(const [Color(0x00FF6A1E), Color(0x59E0501A)], area: Rect.fromLTRB(0, h - 34 * u, k.w, h - 8 * u));
  for (final (x, phase) in const [(.2, .0), (.55, .4), (.85, .7)]) {
    final burst = pow(k.pulse(4, phase), 6) * (.5 + .5 * k.pulse(1, phase));
    k.glow(Offset(k.w * x, h - 10 * u), 13 * u, Color.fromRGBO(255, 190, 110, .75 * burst));
  }
  k.fill(k.ridgePath(h - 7 * u, 7 * u, 15, sharp: .4), const Color(0xFF100905));
  // Far tracers crossing the sky.
  k.each(6, 14, (i, dice, life) {
    final from = Offset(-12 * u, (14 + 44 * dice.nextDouble()) * u), way = Offset.fromDirection(-.42 + .2 * dice.nextDouble());
    final head = from + way * (130 * u * life), length = (5 + 5 * dice.nextDouble()) * u;
    k.line(head - way * length, head, const Color(0x59FF5A3C), u * .45);
    k.line(head - way * (length * .4), head, const Color(0xCCFFC8A0), u * .28);
  });

  // Smoke hanging off the muzzle.
  k.each(7, 22, (i, dice, life) {
    final at = muzzle + Offset((-6 - 14 * dice.nextDouble()) * u * life + 2 * u * sin(2 * pi * (life + dice.nextDouble())), -24 * u * life);
    k.glow(at, (4 + 10 * life) * u, Color.fromRGBO(200, 190, 180, .2 * sin(pi * life)));
  });

  // The shots: the smoke each leaves, then the round itself, a white head on a long fading tail.
  for (var i = 0; i < 3; i++) {
    final f = (volley - i * .075) / .15;
    if (f < 0) continue;
    final way = Offset.fromDirection(aim + (i - 1) * .045), reach = 118 * u;
    if (f < 3.2) {
      final lift = Offset(0, -3.5 * u * f / 3.2);
      k.line(muzzle + way * (5 * u) + lift, muzzle + way * min(reach, reach * f) + lift, Color.fromRGBO(214, 200, 186, .15 * (1 - f / 3.2)), (1 + 1.4 * f / 3.2) * u);
    }
    if (f < 1) {
      final head = muzzle + way * (reach * f), tail = min(40 * u, reach * f);
      k.line(head - way * tail, head, orange.withValues(alpha: .3), u * 1.9);
      k.line(head - way * (tail * .55), head, yellow.withValues(alpha: .8), u * .95);
      k.line(head - way * (tail * .18), head, white, u * .5);
      k.glow(head, 4.5 * u, const Color(0xCCFFC060), add: true);
    }
  }

  // The barrel: a brake with ports, a sight on a gas block, the handguard's vents.
  c.save();
  c.translate(muzzle.dx, muzzle.dy);
  c.rotate(aim + pi);
  c.scale(u * 1.5);
  const steel = Color(0xFF22262E), edge = Color(0xFF5C6474), black = Color(0xFF07080A);
  final guard = Path()
    ..moveTo(24, -2.3)
    ..lineTo(26.2, -3.7)
    ..lineTo(64, -3.7)
    ..lineTo(64, 4.4)
    ..lineTo(27.5, 4.4)
    ..lineTo(24, 2.2)
    ..close();
  c.drawRect(const Rect.fromLTRB(5, -1.35, 26, 1.35), k._fill..color = steel);
  c.drawRect(const Rect.fromLTRB(5, -1.35, 26, -.55), k._fill..color = edge);
  c.drawRect(const Rect.fromLTRB(5, .6, 26, 1.35), k._fill..color = black);
  // The sight and its block.
  k.fill(
    Path()
      ..moveTo(15.4, -2.2)
      ..lineTo(16.3, -6.4)
      ..lineTo(17.5, -6.4)
      ..lineTo(18.2, -4)
      ..lineTo(19.6, -2.2)
      ..close(),
    const Color(0xFF14171C),
  );
  c.drawRect(const Rect.fromLTRB(14.6, -2.3, 20, 2.5), k._fill..color = const Color(0xFF2E333D));
  c.drawRect(const Rect.fromLTRB(14.6, -2.3, 20, -1.6), k._fill..color = edge);
  k.fill(guard, const Color(0xFF191C22));
  c.drawRect(const Rect.fromLTRB(26.2, -3.7, 64, -2.9), k._fill..color = const Color(0xFF4A5160));
  final vents = Path(), teethOnRail = Path();
  for (var x = 29.0; x < 62; x += 5.2) {
    vents.addRRect(RRect.fromLTRBR(x, -.8, x + 3.5, 1.1, const Radius.circular(.9)));
  }
  for (var x = 27.0; x < 63; x += 1.6) {
    teethOnRail.addRect(Rect.fromLTRB(x, -4.5, x + .9, -3.7));
  }
  k.fill(teethOnRail, const Color(0xFF2A2F38));
  c.save();
  c.translate(0, .35);
  k.fill(vents, const Color(0x597C8698));
  c.restore();
  k.fill(vents, black);
  // The brake.
  final brake = RRect.fromLTRBR(-.6, -2.35, 7.6, 2.35, const Radius.circular(.5));
  c.drawRRect(brake, k._fill..color = const Color(0xFF14171C));
  c.drawRect(const Rect.fromLTRB(-.2, -2.35, 7.2, -1.65), k._fill..color = edge);
  final ports = Path();
  for (final x in const [.8, 3.0, 5.2]) {
    ports
      ..addRect(Rect.fromLTRB(x, -1.3, x + 1.3, -.2))
      ..addRect(Rect.fromLTRB(x, .4, x + 1.3, 1.5));
  }
  k.fill(ports, Color.lerp(black, yellow, min(1, flash * 1.6))!);
  // The flash lights its near edges.
  if (flash > 0) {
    c.drawRRect(brake, k._pen..color = orange.withValues(alpha: flash)..strokeWidth = .45);
    k.line(const Offset(5, 1.5), const Offset(26, 1.5), orange.withValues(alpha: .8 * flash), .4);
    k.line(const Offset(27.5, 4.5), const Offset(64, 4.5), orange.withValues(alpha: .6 * flash), .4);
  }
  // The flash: a tongue of flame ahead, jets out of the ports, a star round the muzzle. Drawn pointing along -x.
  if (flash > 0) {
    final dice = Random(40 + shot), size = .55 + .45 * flash;
    final flame = Path()
      ..moveTo(0, -1.5)
      ..lineTo(-4.5, -3.4)
      ..lineTo(-7.5, -1.4)
      ..lineTo(-13 - 5 * dice.nextDouble(), 0)
      ..lineTo(-7.5, 1.4)
      ..lineTo(-4.5, 3.4)
      ..lineTo(0, 1.5)
      ..close();
    for (final side in const [-1.0, 1.0]) {
      final lean = 1.5 * dice.nextDouble(), tall = 6.5 + 3.5 * dice.nextDouble();
      flame
        ..moveTo(.6, side * 2)
        ..lineTo(3.4 - lean, side * tall)
        ..lineTo(6.4, side * 2)
        ..close();
    }
    flame.addPath(_C1.starPath(const Offset(-2.2, 0), 6.5 + 2 * dice.nextDouble(), points: 7, inner: .3, turn: dice.nextDouble() * 6), Offset.zero);
    k.glow(const Offset(-3, 0), 12 * size, yellow.withValues(alpha: .9 * flash), add: true);
    for (final (scale, color) in const [(1.0, orange), (.7, yellow), (.4, white)]) {
      c.save();
      c.translate(-1, 0);
      c.scale(scale * size);
      c.translate(1, 0);
      k.fill(flame, color);
      c.restore();
    }
  }
  c.restore();

  // Brass thrown out of the port, tumbling down the right of the card.
  final port = Offset(93 * u, 6 * u);
  k.each(5, 33, (i, dice, life) {
    final at = port + Offset((-26 + 28 * dice.nextDouble()) * u * life, -15 * u * life + (h + 12 * u) * life * life);
    _c1GamerCasing(k, at, 4.4 * u, 2 * pi * (life * (i.isEven ? 3 : -2) + dice.nextDouble()), lit: (.3 + .5 * (1 - life) + .5 * flash).clamp(0.0, 1.0), fine: false);
  }, speed: 2);
  // And lying where it fell, in the dark until the next flash.
  k.shade(const [Color(0x00070504), Color(0xD9070504)], area: Rect.fromLTRB(0, h - 16 * u, k.w, h));
  final random = Random(6);
  for (var i = 0; i < 8; i++) {
    final at = Offset(k.w * (i + .15 + .7 * random.nextDouble()) / 8, h - (1.4 + 2.6 * random.nextDouble()) * u);
    _c1GamerCasing(k, at, (4.6 + random.nextDouble()) * u, (random.nextDouble() - .5) * .9 + (random.nextBool() ? pi : 0), lit: .16 + .5 * flash, fine: false);
  }
  // Embers off the flash, cooling as they fall.
  k.each(9, 71, (i, dice, life) {
    final way = Offset.fromDirection(aim + (dice.nextDouble() - .5) * 1.5, (16 + 34 * dice.nextDouble()) * u);
    final at = muzzle + way * (1 - pow(1 - life, 2).toDouble()) + Offset(0, 16 * u * life * life);
    k.disc(at, (.3 + .35 * dice.nextDouble()) * u, Color.lerp(yellow, const Color(0xFFD03A10), life)!.withValues(alpha: 1 - life));
  }, speed: 3);
}

void _c1GamerTracersFront(_C1 k) {
  final u = k.u;
  // Three casings falling past, close to the eye: down the right, the left, the right again.
  for (final (phase, x, drift, spin, size) in const [(.0, 91.0, -5.0, 2.0, 10.5), (.36, 6.0, 5.0, -1.0, 12.5), (.7, 84.0, 9.0, 1.0, 9.0)]) {
    final life = k.loop(1, phase) / .46;
    if (life >= 1) continue;
    final at = Offset((x + drift * life) * u, -8 * u + (k.h + 16 * u) * (.35 * life + .65 * life * life));
    final turn = 2 * pi * (life * spin + phase);
    k.glow(at, size * u * .9, const Color(0x24FFB040));
    _c1GamerCasing(k, at, size * u, turn);
    // The light sliding along it as it turns.
    k.sparkle(at + Offset.fromDirection(turn, size * u * .22 * sin(2 * pi * life * 2)), 1.5 * u * (.6 + .4 * k.pulse(5, phase)), const Color(0xFFFFF6D8), halo: const Color(0xFFFFB040));
  }
}

// ---- Marksman ----
// Looking through a rifle scope on the upper right: a teal valley with ridges, a steel target and a pennant in the
// wind, heat shimmering off the ground, all swaying with the shooter's breath and settling. A fine reticle with range
// ticks and a lit amber chevron, the lens's rim with its turrets and the glare on the glass; misty ridges along the
// bottom of the card. In front: a flare off the lens and a range readout ticking at the bottom edge.

/// How far the scope's view is off its mark, in hundredths of the card's width: wide while breathing, nearly
/// still when the breath is held (half way round the loop).
Offset _c1GamerBreath(_C1 k) {
  final held = .14 + .86 * pow(k.pulse(1, .25), 1.5);
  return Offset(2.1 * k.wave(2, .1) + .25 * k.wave(7), 1.5 * k.wave(3) + .2 * k.wave(9, .3)) * held.toDouble();
}

void _c1GamerMarksman(_C1 k) {
  final u = k.u, c = k.canvas, h = k.h;
  const amber = Color(0xFFFFB03A), ink = Color(0xFF031014);
  final lens = Offset(72 * u, 19.5 * u), glass = 13.6 * u, rim = 16 * u;
  final sway = _c1GamerBreath(k) * u;

  // A teal dusk over the banner; far ridges in the mist along the bottom.
  k.shade(const [Color(0xF0071D23), Color(0xF0071D23), Color(0x00071D23)], area: Rect.fromLTRB(0, 0, k.w, 52 * u), stops: const [0, .66, 1]);
  k.glow(lens, 52 * u, const Color(0x4022B8B0));
  k.shade(const [Color(0x001A8A88), Color(0x591A8A88)], area: Rect.fromLTRB(0, h - 44 * u, k.w, h));
  k.fill(k.ridgePath(h - 13 * u, 15 * u, 12, sharp: .5), const Color(0xFF0F4347));
  for (var i = 0; i < 3; i++) {
    k.glow(Offset(k.w * ((i * .4 + k.loop(1, i * .3)) % 1.4 - .2), h - 12 * u), (20 + 5 * i) * u, const Color(0x3044C8C0));
  }
  k.fill(k.ridgePath(h - 6 * u, 11 * u, 31, sharp: .25), const Color(0xFF09292D));
  k.fill(k.ridgePath(h - 1.5 * u, 6 * u, 5), const Color(0xFF041518));
  // A range card's scale down the left edge.
  final scale = Path();
  for (var i = 0; i * 3 * u < h - 56 * u; i++) {
    scale
      ..moveTo(1.2 * u, 54 * u + i * 3 * u)
      ..lineTo((i % 4 == 0 ? 4.2 : 2.6) * u, 54 * u + i * 3 * u);
  }
  k.stroke(scale, const Color(0x6644C8C0), u * .3);

  // Through the glass: the view moves against the rifle's sway. (The scope is drawn a size up.)
  c.save();
  c.translate(lens.dx, lens.dy + 1.5 * u);
  c.scale(1.2);
  c.translate(-lens.dx, -lens.dy);
  c.save();
  c.clipPath(Path()..addOval(Rect.fromCircle(center: lens, radius: glass)));
  c.drawRect(
    Rect.fromCircle(center: lens, radius: glass),
    Paint()..shader = const LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0xFF2E8F96), Color(0xFF8FE6D6), Color(0xFFE2FFF0)], stops: [0, .42, .6]).createShader(Rect.fromCircle(center: lens, radius: glass)),
  );
  c.save();
  c.translate(-sway.dx, -sway.dy);
  final ground = lens.dy + 4.5 * u;
  k.disc(Offset(lens.dx - 5 * u, ground - 7.5 * u), 2.4 * u, const Color(0xE6FFFFF0));
  k.fill(k.ridgePath(ground - 1.5 * u, 9 * u, 44, sharp: .7, shift: .13), const Color(0xFF5FBFB6));
  k.fill(k.ridgePath(ground + u, 6 * u, 17, sharp: .35, shift: .4), const Color(0xFF2F8C8C));
  // The heat coming off the ground.
  final shimmer = Path();
  for (var row = 0; row < 4; row++) {
    final y = ground + (1.6 + row * 1.5) * u;
    for (var i = 0; i <= 24; i++) {
      final x = lens.dx - rim + rim * 2 * i / 24;
      final dy = .35 * u * sin(i * 1.3 + row * 2 + 2 * pi * k.loop(3 + row));
      i == 0 ? shimmer.moveTo(x, y + dy) : shimmer.lineTo(x, y + dy);
    }
  }
  final field = Path()
    ..moveTo(lens.dx - rim * 1.3, ground + 3.2 * u)
    ..quadraticBezierTo(lens.dx, ground + 1.2 * u, lens.dx + rim * 1.3, ground + 3.6 * u)
    ..lineTo(lens.dx + rim * 1.3, lens.dy + rim * 1.3)
    ..lineTo(lens.dx - rim * 1.3, lens.dy + rim * 1.3)
    ..close();
  k.fill(field, const Color(0xFF155A5E));
  k.stroke(shimmer, const Color(0x55D6FFF2), u * .3);
  // The steel target on its stand, and a pennant showing the wind.
  final mark = Offset(lens.dx, ground + 1.4 * u);
  k.canvas.drawRect(Rect.fromLTRB(mark.dx - .3 * u, mark.dy, mark.dx + .3 * u, mark.dy + 3.6 * u), k._fill..color = ink);
  k.canvas.drawRect(Rect.fromLTRB(mark.dx - 1.5 * u, mark.dy + 3.3 * u, mark.dx + 1.5 * u, mark.dy + 3.8 * u), k._fill..color = ink);
  k.disc(mark, 1.95 * u, ink);
  k.disc(mark, 1.6 * u, const Color(0xFFE8FFF6));
  k.ring(mark, 1.05 * u, const Color(0xFFE2503A), u * .38);
  k.disc(mark, .38 * u, const Color(0xFFE2503A));
  final pole = mark + Offset(6.6 * u, 3 * u), top = pole + Offset(0, -6.2 * u);
  k.line(pole, top, ink, u * .35);
  final flutter = k.wave(4), gust = .75 + .25 * k.wave(1, .4);
  k.fill(
    Path()
      ..moveTo(top.dx, top.dy)
      ..quadraticBezierTo(top.dx + 2 * u * gust, top.dy + (.2 + .7 * flutter) * u, top.dx + 4.2 * u * gust, top.dy + (1.3 - .6 * flutter) * u + (1 - gust) * 5 * u)
      ..quadraticBezierTo(top.dx + 2 * u * gust, top.dy + (1.5 - .5 * flutter) * u, top.dx, top.dy + 2 * u)
      ..close(),
    const Color(0xFFE2503A),
  );
  c.restore();
  // The reticle, fixed to the rifle: fine hairs with range ticks, heavy posts at the sides, a lit chevron.
  final hairs = Path(), posts = Path();
  for (final d in const [Offset(-1, 0), Offset(1, 0), Offset(0, 1)]) {
    hairs
      ..moveTo(lens.dx + d.dx * 1.6 * u, lens.dy + d.dy * 1.6 * u)
      ..lineTo(lens.dx + d.dx * glass, lens.dy + d.dy * glass);
    posts
      ..moveTo(lens.dx + d.dx * 7.6 * u, lens.dy + d.dy * 7.6 * u)
      ..lineTo(lens.dx + d.dx * glass, lens.dy + d.dy * glass);
  }
  hairs
    ..moveTo(lens.dx, lens.dy - 5 * u)
    ..lineTo(lens.dx, lens.dy - glass);
  for (var i = 1; i <= 4; i++) {
    final wide = (2.6 - i * .45) * u;
    hairs
      ..moveTo(lens.dx - wide, lens.dy + i * 1.45 * u + .2 * u)
      ..lineTo(lens.dx + wide, lens.dy + i * 1.45 * u + .2 * u);
    for (final side in const [-1.0, 1.0]) {
      hairs
        ..moveTo(lens.dx + side * (1.3 + i * 1.3) * u, lens.dy - .45 * u)
        ..lineTo(lens.dx + side * (1.3 + i * 1.3) * u, lens.dy + .45 * u);
    }
  }
  k.stroke(hairs, ink, u * .26);
  c.drawPath(
    posts,
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = u * .95
      ..color = ink,
  );
  final lit = .75 + .25 * k.pulse(6);
  k.glow(lens, 2.6 * u, amber.withValues(alpha: .5 * lit));
  k.stroke(
    Path()
      ..moveTo(lens.dx - 1.2 * u, lens.dy + 1.15 * u)
      ..lineTo(lens.dx, lens.dy)
      ..lineTo(lens.dx + 1.2 * u, lens.dy + 1.15 * u),
    amber.withValues(alpha: lit),
    u * .42,
  );
  // The glass: the tube's shadow round the view, a coating's tint and the glare on it.
  c.drawRect(
    Rect.fromCircle(center: lens, radius: glass),
    Paint()..shader = RadialGradient(colors: const [Color(0x00021014), Color(0x00021014), Color(0xF2021014)], stops: const [0, .7, 1]).createShader(Rect.fromCircle(center: lens - sway * .6, radius: glass * 1.06)),
  );
  k.fill(_C1.crescentPath(lens, glass * .93, pi * .25, bite: .97, shift: .16), const Color(0x38FFFFFF));
  k.fill(_C1.crescentPath(lens, glass * .9, pi * 1.2, bite: 1, shift: .1), const Color(0x2EB478FF));
  c.restore();

  // The scope itself: turrets on top and on the right, then the rim.
  for (final (turn, wide, tall) in const [(-pi / 2, 7.4, 4.6), (0.0, 6.4, 3.6)]) {
    c.save();
    c.translate(lens.dx, lens.dy);
    c.rotate(turn + pi / 2);
    final knob = Rect.fromLTRB(-wide / 2 * u, -rim - (tall - 1.2) * u, wide / 2 * u, -rim + 1.2 * u);
    c.drawRRect(RRect.fromRectAndRadius(knob, Radius.circular(u * .7)), Paint()..shader = const LinearGradient(colors: [Color(0xFF0A1418), Color(0xFF3C5A60), Color(0xFF0A1418)]).createShader(knob));
    final knurl = Path();
    for (var x = knob.left + u * .9; x < knob.right - u * .4; x += u * .9) {
      knurl
        ..moveTo(x, knob.top + u * .7)
        ..lineTo(x, knob.top + (tall - 1.6) * u);
    }
    k.stroke(knurl, const Color(0x99020A0C), u * .3);
    k.line(knob.topLeft + Offset(u * .8, u * .35), knob.topRight + Offset(-u * .8, u * .35), const Color(0x8CC8FFF4), u * .25);
    c.restore();
  }
  final thick = rim - glass;
  k.ring(lens, glass + thick / 2 + u * .5, const Color(0x80000000), thick + u);
  c.drawCircle(
    lens,
    glass + thick / 2,
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = thick
      ..shader = const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xFF4A6C72), Color(0xFF0C1A1E), Color(0xFF040C0E), Color(0xFF1C3438)], stops: [0, .35, .75, 1]).createShader(Rect.fromCircle(center: lens, radius: rim)),
  );
  k.ring(lens, glass + u * .25, const Color(0xFF010506), u * .5);
  c.drawArc(Rect.fromCircle(center: lens, radius: rim - u * .45), pi * 1.02, pi * .56, false, k._pen..color = const Color(0xB3C8FFF4)..strokeWidth = u * .4);
  c.drawArc(Rect.fromCircle(center: lens, radius: rim - u * .45), pi * .1, pi * .3, false, k._pen..color = const Color(0x4D5AD8D0)..strokeWidth = u * .4);
  c.restore();
  // The wind, read off beside the scope: more chevrons in a gust.
  final wind = Path();
  final strength = 1.6 + 1.4 * k.wave(1, .4);
  for (var i = 0; i < 3; i++) {
    if (i > strength) break;
    final x = (40 + i * 2.4) * u, y = 8 * u;
    wind
      ..moveTo(x, y - 1.3 * u)
      ..lineTo(x + 1.3 * u, y)
      ..lineTo(x, y + 1.3 * u);
  }
  k.stroke(wind, amber.withValues(alpha: .9), u * .45);
  final readout = Path()
    ..moveTo(37 * u, 4.6 * u)
    ..lineTo(49 * u, 4.6 * u)
    ..moveTo(37 * u, 11.4 * u)
    ..lineTo(49 * u, 11.4 * u);
  k.stroke(readout, const Color(0x6644C8C0), u * .25);
  k.vignette(const Color(0xFF010809), .5);
}

void _c1GamerMarksmanFront(_C1 k) {
  final u = k.u;
  const amber = Color(0xFFFFB03A);
  final lens = Offset(72 * u, 21 * u), sway = _c1GamerBreath(k) * u;
  // A flare off the lens: a long thin streak through its glare.
  final glare = lens + Offset(-9 * u, -9 * u) + sway * .4, strength = .55 + .45 * k.pulse(2, .1);
  final streak = Rect.fromCenter(center: glare, width: 62 * u * strength, height: u * .5);
  k.canvas.drawRect(streak, Paint()..shader = LinearGradient(colors: [const Color(0x00B4FFF0), Color.fromRGBO(210, 255, 244, .85 * strength), const Color(0x00B4FFF0)]).createShader(streak));
  k.sparkle(glare, 3.4 * u * strength, const Color(0xFFF4FFFA), halo: const Color(0xFF5AE0D6));
  // The range, ticking with the sway, and the elevation scale it's read against.
  final digits = Path();
  _c1GamerDigits(digits, '${846 + (sway.dy / u * 2.4).round()}', Offset(84 * u, k.h - 4.9 * u), 2.7 * u);
  k.stroke(digits, amber, u * .42);
  final marks = Path();
  for (var i = 0; i < 9; i++) {
    marks
      ..moveTo(k.w - (i % 4 == 0 ? 3 : 1.8) * u, k.h - (8 + i * 2.2) * u)
      ..lineTo(k.w - .6 * u, k.h - (8 + i * 2.2) * u);
  }
  k.stroke(marks, const Color(0xB35AE0D6), u * .3);
  final y = k.h - (16.8 + sway.dy / u * 3.2) * u;
  k.fill(
    Path()
      ..moveTo(k.w - 3.6 * u, y)
      ..lineTo(k.w - 5.6 * u, y - 1.1 * u)
      ..lineTo(k.w - 5.6 * u, y + 1.1 * u)
      ..close(),
    amber,
  );
}

// ---- Night camo ----
// A rifle's paint job: three coats of big clean-cut camouflage shapes in deep greens, slate and black sliding
// slowly over each other, a stencilled unit mark, chevrons and number on the upper right, the paint worn through to
// scratched steel along the card's edges, and a soft sheen crossing. In front: dust and a line of light.

/// Adds a camouflage shape to [path]: a smooth outline round [c], about [r] across, wider than tall, with lobes.
void _c1GamerBlob(Path path, Offset c, double r, Random random) {
  const count = 8;
  final lean = random.nextDouble() * pi, points = <Offset>[];
  for (var i = 0; i < count; i++) {
    final a = 2 * pi * i / count, reach = r * (.5 + .75 * random.nextDouble());
    final x = cos(a) * reach * 1.7, y = sin(a) * reach;
    points.add(c + Offset(x * cos(lean) - y * sin(lean), x * sin(lean) + y * cos(lean)));
  }
  final start = (points[0] + points[1]) / 2;
  path.moveTo(start.dx, start.dy);
  for (var i = 1; i <= count; i++) {
    final corner = points[i % count], next = (corner + points[(i + 1) % count]) / 2;
    path.quadraticBezierTo(corner.dx, corner.dy, next.dx, next.dy);
  }
  path.close();
}

void _c1GamerCamo(_C1 k) {
  final u = k.u, c = k.canvas, h = k.h;
  const paint = Color(0xFFB4C0A4);
  final sweep = -.6 + 2.2 * k.loop(1), sweep2 = -.6 + 2.2 * k.loop(1, .5);
  // The coats, the banner under them too: each slides its own way.
  k.shade(const [Color(0xFF1C2921), Color(0xFF131C17), Color(0xFF0B110E)]);
  for (final (seed, count, color, drift, phase, big) in const [(3, 7, Color(0xFF2B3D2D), 5.0, .0, 1.0), (8, 6, Color(0xFF44583C), 6.0, .2, .55), (11, 6, Color(0xFF2B3840), 7.0, .37, 1.0), (27, 6, Color(0xFF090D0B), 8.0, .7, 1.0)]) {
    final shapes = Path();
    final random = Random(seed);
    final slide = Offset(drift * u * k.wave(1, phase), drift * .6 * u * k.wave(1, phase + .25));
    for (var i = 0; i < count; i++) {
      final at = Offset(k.w * ((i * .41 + .25 * random.nextDouble() + phase) % 1.1 - .05), h * (i + random.nextDouble()) / count);
      _c1GamerBlob(shapes, at + slide, (11 + 9 * random.nextDouble()) * u * big, random);
    }
    // The coat's thickness: a lit lip on its upper edge.
    c.save();
    c.translate(-u * .3, -u * .35);
    k.fill(shapes, Color.lerp(color, const Color(0xFF9FB4A6), .22)!);
    c.restore();
    k.fill(shapes, color);
  }
  // Darker under the words.
  k.shade(const [Color(0x00050806), Color(0x80050806)], area: Rect.fromLTRB(0, 36 * u, k.w, h));

  // Stencils: a unit mark (a spearhead in a broken ring), three chevrons and a number, sprayed on and worn.
  final mark = Offset(80 * u, 16.5 * u);
  Offset p(double x, double y) => mark + Offset(x * u, y * u);
  final stencil = Path();
  for (final side in const [-1.0, 1.0]) {
    stencil
      ..moveTo(p(side * 3.7, -5).dx, p(0, -5).dy)
      ..lineTo(p(side * .5, -5).dx, p(0, -5).dy)
      ..lineTo(p(side * .5, -2.9).dx, p(0, -2.9).dy)
      ..lineTo(p(side * 3.7, -2.9).dx, p(0, -2.9).dy)
      ..close()
      ..moveTo(p(side * 3.7, -2).dx, p(0, -2).dy)
      ..lineTo(p(side * .5, -2).dx, p(0, -2).dy)
      ..lineTo(p(side * .5, 5.6).dx, p(0, 5.6).dy)
      ..lineTo(p(side * 3.7, -.2).dx, p(0, -.2).dy)
      ..close();
  }
  // Chevrons, each in two halves.
  for (var row = 0; row < 3; row++) {
    for (final side in const [-1.0, 1.0]) {
      final x = -21.5 + side * .45, y = -5.6 + row * 3.7;
      stencil
        ..moveTo(p(x, y).dx, p(x, y).dy)
        ..lineTo(p(x + side * 4.6, y + 3).dx, p(x, y + 3).dy)
        ..lineTo(p(x + side * 4.6, y + 5).dx, p(x, y + 5).dy)
        ..lineTo(p(x, y + 2).dx, p(x, y + 2).dy)
        ..close();
    }
  }
  final blunt = Paint()
    ..style = PaintingStyle.stroke
    ..strokeCap = StrokeCap.butt
    ..color = paint.withValues(alpha: .86);
  final ring = Path();
  for (var i = 0; i < 4; i++) {
    ring.addArc(Rect.fromCircle(center: mark, radius: 9 * u), i * pi / 2 + .12, pi / 2 - .24);
  }
  final number = Path();
  _c1GamerDigits(number, '07-3', p(-8.6, 11.6), 5 * u);
  number
    ..moveTo(p(-27, 12.6).dx, p(-27, 12.6).dy)
    ..lineTo(p(-11.5, 12.6).dx, p(-11.5, 12.6).dy)
    ..moveTo(p(-27, 15.6).dx, p(-27, 15.6).dy)
    ..lineTo(p(-16, 15.6).dx, p(-16, 15.6).dy);
  k.fill(stencil, paint.withValues(alpha: .86));
  c.drawPath(ring, blunt..strokeWidth = 1.5 * u);
  c.drawPath(number, blunt..strokeWidth = .9 * u);
  // Wear: scratches through the stencils, down to the coat under them.
  final nicks = Path();
  final worn = Random(19);
  for (var i = 0; i < 16; i++) {
    final at = p(-28 + 38 * worn.nextDouble(), -9 + 26 * worn.nextDouble()), way = Offset.fromDirection(-.5 + .5 * worn.nextDouble(), (1.5 + 5 * worn.nextDouble()) * u);
    nicks
      ..moveTo(at.dx, at.dy)
      ..lineTo(at.dx + way.dx, at.dy + way.dy);
  }
  k.stroke(nicks, const Color(0xE6182019), u * .4);

  // The paint worn off the edges: bare steel in jagged strips, deepest at the corners, and scratches running in.
  final steel = Path(), scratches = Path();
  final wear = Random(41);
  double depth(double along) => (.15 + 1.5 * wear.nextDouble() * wear.nextDouble() + 5.5 * pow((along - .5).abs() * 2, 9) * (.5 + wear.nextDouble())) * u;
  steel.moveTo(0, 0);
  for (var i = 0; i <= 30; i++) {
    steel.lineTo(k.w * i / 30, depth(i / 30));
  }
  steel.lineTo(k.w, 0);
  for (var i = 0; i <= 40; i++) {
    steel.lineTo(k.w - depth(i / 40), h * i / 40);
  }
  steel.lineTo(k.w, h);
  for (var i = 0; i <= 30; i++) {
    steel.lineTo(k.w * (1 - i / 30), h - depth(i / 30));
  }
  steel.lineTo(0, h);
  for (var i = 0; i <= 40; i++) {
    steel.lineTo(depth(i / 40), h * (1 - i / 40));
  }
  steel.close();
  steel.addRect(k.rect.inflate(u));
  steel.fillType = PathFillType.evenOdd;
  c.save();
  c.translate(u * .35, u * .4);
  k.fill(steel, const Color(0xB3020403));
  c.restore();
  c.drawPath(steel, Paint()..shader = _c1GamerBand(k, Offset.zero, k.at(1, 1), const [Color(0xFF8E999F), Color(0xFF4E575C), Color(0xFF7D888E), Color(0xFF3C4448)], const [0, .35, .65, 1]));
  _c1GamerSheen(k, sweep, .3, const Color(0x80FFFFFF), on: steel);
  for (var i = 0; i < 26; i++) {
    final from = _c1GamerEdge(k, wear, 3), length = (4 + 13 * wear.nextDouble() * wear.nextDouble()) * u;
    final way = Offset.fromDirection(.55 + .5 * wear.nextDouble() + (wear.nextBool() ? pi : 0), length);
    scratches
      ..moveTo(from.dx, from.dy)
      ..lineTo(from.dx + way.dx, from.dy + way.dy);
  }
  k.stroke(scratches, const Color(0x8CAEBABF), u * .22);
  // The sheen on the paint.
  _c1GamerSheen(k, sweep, .55, const Color(0x24C8E6D2));
  _c1GamerSheen(k, sweep2, .8, const Color(0x14C8E6D2));
  _c1GamerSheen(k, sweep2, .3, const Color(0x59FFFFFF), on: steel);
}

void _c1GamerCamoFront(_C1 k) {
  final u = k.u;
  // A line of light on the lacquer, crossing once a loop.
  final life = k.loop(1, .12) / .34;
  if (life < 1) _c1GamerSheen(k, -.1 + 1.2 * life, .014, Color.fromRGBO(226, 244, 232, .5 * sin(pi * life)));
  // Dust in the air.
  k.each(11, 29, (i, dice, life) {
    final at = _c1GamerEdge(k, dice, 22) + Offset(7 * u * life, (3 - 6 * dice.nextDouble()) * u * life);
    k.disc(at, (.3 + .45 * dice.nextDouble()) * u, Color.fromRGBO(206, 218, 200, .6 * sin(pi * life)));
  });
}

// ---- Engraved gold ----
// Blued steel engraved with scrollwork: stems winding into volutes with leaves and buds, growing in from the corners
// and from under a crowned crest on the upper right, each cut with a shadowed and a lit side and inlaid with gold
// that lights up as a highlight crosses it. The scrolls breathe, winding a little tighter and looser. In front: a
// slow glint on the crest and fine gold sparks.

/// One scroll of the engraving: a stem from [from] heading [angle] that winds [wind] turns into a volute, [size]
/// long, with leaves on its outside and smaller scrolls branching off it ([depth] of them deep). [flip] -1 mirrors
/// it. Its line goes in [stems] (by depth), its leaves and bud in [leaves], and where its bud is in [buds].
void _c1GamerScroll(List<Path> stems, Path leaves, List<Offset> buds, Offset from, double angle, double size, double wind, double flip, int depth) {
  const steps = 26;
  var at = from, heading = angle;
  final stem = stems[depth]..moveTo(from.dx, from.dy);
  final out = wind >= 0 ? -1.0 : 1.0;
  for (var i = 1; i <= steps; i++) {
    final s = i / steps;
    heading += wind * 2 * pi / steps * (.25 + 2.25 * s * s);
    at += Offset(flip * cos(heading), sin(heading)) * (size / steps * (1.55 - 1.3 * s));
    stem.lineTo(at.dx, at.dy);
    if (i % 4 == 2 && i < 20) {
      // A leaf leaning forward off the outside of the curve, its back fuller than its front.
      final a = heading + out * 1.05, length = size * .17 * (1.15 - s), wide = length * .5;
      final d = Offset(flip * cos(a), sin(a)), n = Offset(-d.dy, d.dx) * (out * flip);
      final tip = at + d * length, back = at + d * (length * .4) + n * wide, belly = at + d * (length * .55) - n * (wide * .3);
      leaves
        ..moveTo(at.dx, at.dy)
        ..quadraticBezierTo(back.dx, back.dy, tip.dx, tip.dy)
        ..quadraticBezierTo(belly.dx, belly.dy, at.dx, at.dy)
        ..close();
    }
    if (depth > 0 && (i == 6 || (i == 12 && depth > 1))) {
      _c1GamerScroll(stems, leaves, buds, at, heading + out * .95, size * .52, -wind * .9, flip, depth - 1);
    }
  }
  leaves.addOval(Rect.fromCircle(center: at, radius: size * .022 + .2));
  buds.add(at);
}

void _c1GamerEngraved(_C1 k) {
  final u = k.u, c = k.canvas, h = k.h;
  const gold = Color(0xFF8E6B22), bright = Color(0xFFFFE9A6);
  // Blued steel, the banner too: a deep blue that turns violet where the light is.
  k.shade(const [Color(0xF5151C2C), Color(0xF50F1522), Color(0x000F1522)], area: Rect.fromLTRB(0, 0, k.w, 54 * u), stops: const [0, .66, 1]);
  k.glow(k.at(.2, .3), 60 * u, const Color(0x30345CA8));
  k.glow(k.at(.85, .75), 70 * u, const Color(0x264A3A90));
  final grain = Path();
  final random = Random(2);
  for (var i = 0; i < 30; i++) {
    final x = k.w * random.nextDouble(), y = h * random.nextDouble();
    grain
      ..moveTo(x, y)
      ..lineTo(x + (8 + 30 * random.nextDouble()) * u, y);
  }
  k.stroke(grain, const Color(0x0FB4C8FF), u * .2);

  // The scrollwork.
  final stems = [Path(), Path(), Path()], leaves = Path(), buds = <Offset>[];
  final breath = 1 + .05 * k.wave(1), breath2 = 1 + .05 * k.wave(1, .5);
  _c1GamerScroll(stems, leaves, buds, Offset(1.5 * u, h + 2 * u), -1.32, 64 * u, 1.3 * breath, 1, 2);
  _c1GamerScroll(stems, leaves, buds, Offset(k.w - 1.5 * u, h + 2 * u), -1.32, 64 * u, 1.3 * breath2, -1, 2);
  _c1GamerScroll(stems, leaves, buds, Offset(-u, 2 * u), .2, 46 * u, 1.25 * breath2, 1, 2);
  _c1GamerScroll(stems, leaves, buds, Offset(85.5 * u, 28 * u), .5, 25 * u, -1.25 * breath, 1, 1);
  _c1GamerScroll(stems, leaves, buds, Offset(66.5 * u, 28 * u), .5, 25 * u, -1.25 * breath2, -1, 1);
  // A fine line round the card, cut and inlaid like the rest.
  stems[0].addRRect(RRect.fromRectAndRadius(k.rect.deflate(2.3 * u), Radius.circular(2.4 * u)));
  final sweep = -.3 + 1.6 * k.loop(1);
  final d = Offset(cos(.5), sin(.5)), mid = d * ((k.w * d.dx + h * d.dy) * sweep), half = d * (k.w * .17);
  final shine = Paint()..shader = _c1GamerBand(k, mid - half, mid + half, const [Color(0x00FFE9A6), bright, Color(0x00FFE9A6)]);
  void engrave(Path path, double width) {
    final line = width > 0;
    for (final (shift, color) in const [(-.3, Color(0xF2010204)), (.3, Color(0x8C5E7CB4))]) {
      c.save();
      c.translate(shift * u, shift * u);
      line ? k.stroke(path, color, width) : k.fill(path, color);
      c.restore();
    }
    line ? k.stroke(path, gold, width * .72) : k.fill(path, gold);
    c.drawPath(
      path,
      shine
        ..style = line ? PaintingStyle.stroke : PaintingStyle.fill
        ..strokeCap = StrokeCap.round
        ..strokeWidth = width * .72,
    );
  }

  engrave(stems[0], u * .55);
  engrave(stems[1], u * .8);
  engrave(stems[2], u * 1.15);
  engrave(leaves, 0);
  // The buds flash as the highlight reaches them.
  for (final bud in buds) {
    final lit = 1 - ((bud - mid).dx * d.dx + (bud - mid).dy * d.dy).abs() / (k.w * .15);
    if (lit > 0) k.sparkle(bud, 2.6 * u * lit, const Color(0xFFFFF6D6), halo: const Color(0xFFFFC850));
  }

  // The crest: a crowned shield, gold on a blued field, lit from the left.
  final crest = Offset(76 * u, 19 * u);
  final near = 1 - ((crest - mid).dx * d.dx + (crest - mid).dy * d.dy).abs() / (k.w * .2);
  c.save();
  c.translate(crest.dx, crest.dy);
  c.scale(u * 1.22);
  final shield = Path()
    ..moveTo(-6.6, -7.4)
    ..lineTo(-2.3, -6.2)
    ..lineTo(0, -7.8)
    ..lineTo(2.3, -6.2)
    ..lineTo(6.6, -7.4)
    ..lineTo(6.6, .4)
    ..cubicTo(6.6, 5, 3, 7.6, 0, 9)
    ..cubicTo(-3, 7.6, -6.6, 5, -6.6, .4)
    ..close();
  final crown = Path()
    ..moveTo(-4.3, -9.2)
    ..lineTo(-5, -13)
    ..lineTo(-2.2, -11)
    ..lineTo(0, -14.2)
    ..lineTo(2.2, -11)
    ..lineTo(5, -13)
    ..lineTo(4.3, -9.2)
    ..close()
    ..addOval(Rect.fromCircle(center: const Offset(0, -14.4), radius: .8))
    ..addOval(Rect.fromCircle(center: const Offset(-5.1, -13.2), radius: .65))
    ..addOval(Rect.fromCircle(center: const Offset(5.1, -13.2), radius: .65));
  k.glow(Offset.zero, 17, const Color(0x59D9A93A));
  c.save();
  c.translate(.5, .7);
  k.fill(shield, const Color(0xCC010204));
  k.fill(crown, const Color(0xCC010204));
  c.restore();
  const metal = Color(0xFFDDB552), lit = Color(0xFFFFEDB0), shadow = Color(0xFF8C621C);
  k.fill(shield, metal);
  k.fill(crown, metal);
  c.drawRect(const Rect.fromLTRB(-4.3, -9.3, 4.3, -8.4), k._fill..color = shadow);
  c.save();
  c.clipPath(shield);
  c.drawRect(const Rect.fromLTRB(0, -9, 8, 10), k._fill..color = shadow);
  c.drawRect(const Rect.fromLTRB(-8, -9, -5.4, 10), k._fill..color = lit);
  c.restore();
  c.save();
  c.scale(.8);
  c.translate(0, .15);
  k.fill(shield, const Color(0xFF101A30));
  c.clipPath(shield);
  c.drawRect(const Rect.fromLTRB(0, -9, 8, 10), k._fill..color = const Color(0xFF090F1E));
  c.restore();
  // Its charge: a chevron under a star.
  k.fill(
    Path()
      ..moveTo(-4.1, 2.6)
      ..lineTo(0, -.8)
      ..lineTo(4.1, 2.6)
      ..lineTo(4.1, 4.5)
      ..lineTo(0, 1.2)
      ..lineTo(-4.1, 4.5)
      ..close(),
    metal,
  );
  k.fill(_C1.sparklePath(const Offset(0, -3.3), 2.3, 0, .24), lit);
  k.stroke(shield, const Color(0xFF3A2808), .3);
  c.restore();
  k.sparkle(crest + Offset(-5.6 * u, -6 * u), 3.8 * u * near.clamp(0.0, 1.0), const Color(0xFFFFFAE6), halo: const Color(0xFFFFC850));
  k.vignette(const Color(0xFF020308), .5);
}

void _c1GamerEngravedFront(_C1 k) {
  final u = k.u;
  // A glint that swells and fades on the crown, slowly turning.
  k.sparkle(Offset(76 * u, 1.8 * u), 2.8 * u * pow(k.pulse(1, .3), 3).toDouble(), const Color(0xFFFFFAE6), turn: pi / 2 * k.loop(1), halo: const Color(0xFFFFC850));
  // Fine sparks of gold lifting off the engraving near the edges.
  k.each(9, 37, (i, dice, life) {
    final at = _c1GamerEdge(k, dice, 16) + Offset(2 * u * sin(2 * pi * (life + dice.nextDouble())), -9 * u * life);
    final size = (.6 + .9 * dice.nextDouble()) * u * sin(pi * life);
    i % 3 == 0 ? k.sparkle(at, size * 1.5, const Color(0xFFFFF2C4), halo: const Color(0xFFFFB830)) : k.disc(at, size * .45, const Color(0xE6FFD87A));
  });
}

// ---- RGB room ----
// A streamer's desk at night: hexagon lights on the wall over the banner lighting up one after the other as their
// colours turn, a strip of lights running round the card's edge, and along the bottom the desk in silhouette against
// its monitor's glow: a microphone on its arm, the screen, a headset on its stand. In front: a soft sweep of light
// and dust floating in it.

Color _c1GamerHue(double turn, [double alpha = 1, double value = 1, double rich = .82]) => HSVColor.fromAHSV(alpha, (turn % 1) * 360, rich, value).toColor();

void _c1GamerRgbroom(_C1 k) {
  final u = k.u, c = k.canvas, h = k.h;
  const night = Color(0xFF05040C);
  final base = k.loop(1);
  // The wall, in the dark.
  k.shade(const [Color(0xF50B0920), Color(0xF50B0920), Color(0x000B0920)], area: Rect.fromLTRB(0, 0, k.w, 54 * u), stops: const [0, .66, 1]);

  // The strip of lights round the edge: its colours run along it.
  final edge = RRect.fromRectAndRadius(k.rect.deflate(u * .3), Radius.circular(3 * u));
  final strip = Paint()
    ..style = PaintingStyle.stroke
    ..shader = SweepGradient(colors: [for (var i = 0; i <= 6; i++) _c1GamerHue(i / 6)], transform: GradientRotation(2 * pi * base)).createShader(k.rect);
  for (final (turn, begin, end) in const [(.0, Alignment.centerRight, Alignment.centerLeft), (.25, Alignment.bottomCenter, Alignment.topCenter), (.5, Alignment.centerLeft, Alignment.centerRight), (.75, Alignment.topCenter, Alignment.bottomCenter)]) {
    final color = _c1GamerHue(turn - base);
    final across = turn == 0 || turn == .5;
    final reach = 13 * u;
    final area = turn == 0
        ? Rect.fromLTRB(k.w - reach, 0, k.w, h)
        : turn == .25
        ? Rect.fromLTRB(0, h - reach, k.w, h)
        : across
        ? Rect.fromLTRB(0, 0, reach, h)
        : Rect.fromLTRB(0, 0, k.w, reach);
    k.shade([color.withValues(alpha: .34), color.withValues(alpha: .1), color.withValues(alpha: 0)], area: area, begin: begin, end: end, stops: const [0, .4, 1]);
  }
  c.drawRRect(edge, strip..strokeWidth = 1.2 * u);

  // The hexagon lights: each flares as its turn comes, then dims, in a colour a step along from the last one's.
  final centre = Offset(69.5 * u, 18 * u), size = 6 * u;
  k.glow(centre + Offset(3 * u, 0), 44 * u, _c1GamerHue(base + .2, .24));
  const cells = [(-1, 1), (-1, 0), (0, 0), (0, -1), (1, -1), (1, 0), (0, 1), (2, -1)];
  for (var i = 0; i < cells.length; i++) {
    final (q, r) = cells[i];
    final at = centre + Offset(size * 1.732 * (q + r / 2), size * 1.5 * r);
    final lit = .2 + .8 * pow(1 - (k.loop(2) - i / cells.length) % 1, 2.2);
    final color = _c1GamerHue(base + i * .06);
    k.glow(at, size * 2.7, color.withValues(alpha: .42 * lit), add: true);
    final panel = _c1GamerHex(at, size * .93);
    k.fill(_c1GamerHex(at + Offset(u * .5, u * .7), size * .93), const Color(0x99000000));
    k.fill(panel, Color.lerp(const Color(0xFF17142E), color, lit)!);
    k.fill(_c1GamerHex(at + Offset(-size * .07, -size * .09), size * .6), Color.lerp(color, const Color(0xFFFFFFFF), .6)!.withValues(alpha: .12 + .62 * lit));
    k.stroke(panel, Color.fromRGBO(255, 255, 255, .12 + .55 * lit), u * .3);
  }

  // The desk, against the monitor's glow.
  final desk = h - 4.6 * u;
  final screen = Rect.fromLTRB(30 * u, desk - 25 * u, 70 * u, desk - 4.6 * u);
  final glowing = _c1GamerHue(base + .55), second = _c1GamerHue(base + .75);
  k.glow(screen.center, 52 * u, glowing.withValues(alpha: .4));
  k.shade([glowing.withValues(alpha: 0), glowing.withValues(alpha: .2)], area: Rect.fromLTRB(0, desk - 14 * u, k.w, desk));
  // The microphone on its arm, from the left.
  final elbow = Offset(10 * u, desk - 36 * u), head = Offset(20.5 * u, desk - 24 * u);
  k.line(Offset(-2 * u, desk - 13 * u), elbow, night, 1.5 * u);
  k.line(elbow, head, night, 1.5 * u);
  k.line(Offset(-2 * u, desk - 13 * u) + Offset(u * .6, -u * .4), elbow + Offset(u * .2, -u * .7), glowing.withValues(alpha: .5), u * .3);
  k.disc(elbow, 1.6 * u, night);
  k.ring(Offset(20.5 * u, desk - 18.8 * u), 3.9 * u, night, u * .8);
  final mic = RRect.fromRectAndRadius(Rect.fromCenter(center: Offset(20.5 * u, desk - 18.8 * u), width: 4.6 * u, height: 10.6 * u), Radius.circular(2.3 * u));
  c.drawRRect(mic, k._fill..color = night);
  final grille = Path();
  for (var i = 0; i < 4; i++) {
    grille
      ..moveTo(19.1 * u, desk - (22.4 - i * 1.3) * u)
      ..lineTo(21.9 * u, desk - (22.4 - i * 1.3) * u);
  }
  k.stroke(grille, glowing.withValues(alpha: .55), u * .3);
  c.drawArc(mic.outerRect.deflate(u * .2), -pi * .45, pi * .45, false, k._pen..color = glowing.withValues(alpha: .8)..strokeWidth = u * .35);
  // The monitor: colours drifting across its screen.
  k.fill(
    Path()
      ..moveTo(47 * u, screen.bottom)
      ..lineTo(53 * u, screen.bottom)
      ..lineTo(54 * u, desk)
      ..lineTo(60 * u, desk + u)
      ..lineTo(40 * u, desk + u)
      ..lineTo(46 * u, desk)
      ..close(),
    night,
  );
  c.drawRRect(RRect.fromRectAndRadius(screen, Radius.circular(1.4 * u)), k._fill..color = night);
  final picture = screen.deflate(u);
  c.save();
  c.clipRect(picture);
  c.drawRect(picture, Paint()..shader = LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [_c1GamerHue(base + .55, 1, .5), _c1GamerHue(base + .75, 1, .26)]).createShader(picture));
  k.glow(picture.center + Offset(13 * u * k.wave(1), 5 * u * k.wave(2, .2)), 16 * u, second.withValues(alpha: .75));
  k.glow(picture.center + Offset(-12 * u * k.wave(1, .3), -4 * u * k.wave(2)), 12 * u, const Color(0x73FFFFFF));
  final skyline = k.ridgePath(picture.bottom - 2 * u, 9 * u, 77, sharp: .8, shift: k.loop(1));
  k.fill(skyline, const Color(0x59000008));
  c.restore();
  // The keyboard's lights and the desk's edge.
  c.drawRect(Rect.fromLTRB(0, desk, k.w, h), k._fill..color = night);
  c.drawRRect(RRect.fromLTRBR(36 * u, desk - 1.3 * u, 64 * u, desk + .4 * u, Radius.circular(u * .5)), k._fill..color = night);
  c.drawLine(Offset(37 * u, desk - 1.3 * u), Offset(63 * u, desk - 1.3 * u), strip..strokeWidth = u * .45..color = const Color(0xFFFFFFFF));
  k.line(Offset(0, desk), Offset(k.w, desk), glowing.withValues(alpha: .35), u * .3);
  // The headset on its stand.
  final stand = Offset(86.5 * u, desk);
  c.drawRRect(RRect.fromLTRBR(stand.dx - 5 * u, desk - 1.2 * u, stand.dx + 5 * u, desk + .4 * u, Radius.circular(u * .6)), k._fill..color = night);
  k.line(stand, stand + Offset(0, -21 * u), night, 1.3 * u);
  final band = Rect.fromCircle(center: stand + Offset(0, -15.5 * u), radius: 6.6 * u);
  c.drawArc(band, pi, pi, false, k._pen..color = night..strokeWidth = 1.7 * u);
  c.drawArc(band.inflate(u * .7), pi * 1.08, pi * .5, false, k._pen..color = second.withValues(alpha: .85)..strokeWidth = u * .35);
  for (final side in const [-1.0, 1.0]) {
    final cup = RRect.fromRectAndRadius(Rect.fromCenter(center: stand + Offset(side * 6.6 * u, -12 * u), width: 4.2 * u, height: 9 * u), Radius.circular(1.9 * u));
    c.drawRRect(cup, k._fill..color = night);
    c.drawRRect(cup.deflate(u * 1.1), k._fill..color = _c1GamerHue(base + .75, .55 + .3 * k.pulse(2), .9));
  }
}

void _c1GamerRgbroomFront(_C1 k) {
  final u = k.u;
  final base = k.loop(1);
  // A soft sweep of coloured light.
  _c1GamerSheen(k, -.4 + 1.8 * base, .7, _c1GamerHue(base + .3, .07));
  // Dust floating up through the light, taking its colour.
  k.each(12, 53, (i, dice, life) {
    final at = _c1GamerEdge(k, dice, 26) + Offset(4 * u * sin(2 * pi * (life + dice.nextDouble())), -12 * u * life);
    final fade = sin(pi * life), size = (.35 + .5 * dice.nextDouble()) * u;
    final color = _c1GamerHue(base + dice.nextDouble() * .3, 1, 1, .45);
    k.glow(at, size * 5, color.withValues(alpha: .4 * fade));
    k.disc(at, size, Color.fromRGBO(255, 255, 255, .85 * fade));
  });
}

// ---- Obsidian ----
// Black volcanic glass: a few large facets that catch a faint light one after the other, a polished black orb on
// the upper right in a hairline gold circle with two fine arcs turning round it, and one gold line that runs along
// the bottom, up the right side and sweeps over the orb, a bright point travelling along it. Gold dust settles on
// the line. In front: a few gold specks and a hairline glint.

void _c1GamerObsidian(_C1 k) {
  final u = k.u, c = k.canvas, h = k.h;
  const gold = Color(0xFFD9B45C), pale = Color(0xFFFFF0C4);
  k.shade(const [Color(0xF70C0C10), Color(0xF70C0C10), Color(0x000C0C10)], area: Rect.fromLTRB(0, 0, k.w, 56 * u), stops: const [0, .66, 1]);
  // The facets: each a shade lighter towards one corner, more so when the light is on it.
  const corners = [Offset(0, 0), Offset(.58, 0), Offset(1, 0), Offset(0, .22), Offset(.3, .36), Offset(1, .3), Offset(0, .66), Offset(.16, .78), Offset(.62, .62), Offset(1, .72), Offset(.4, 1), Offset(1, 1), Offset(0, 1)];
  const facets = [[0, 1, 4, 3], [1, 2, 5, 4], [3, 4, 7, 6], [4, 5, 9, 8], [4, 8, 7], [7, 8, 9, 11, 10], [6, 7, 10, 12]];
  final edges = Path();
  for (var i = 0; i < facets.length; i++) {
    final facet = Path();
    final points = [for (final n in facets[i]) k.at(corners[n].dx, corners[n].dy)];
    facet.moveTo(points[0].dx, points[0].dy);
    for (final p in points.skip(1)) {
      facet.lineTo(p.dx, p.dy);
    }
    facet.close();
    edges.addPath(facet, Offset.zero);
    final lit = .028 + .075 * pow(k.pulse(1, i * .143), 4);
    c.drawPath(facet, Paint()..shader = _c1GamerBand(k, points[i % points.length], points[(i + 2) % points.length], [Color.fromRGBO(200, 208, 255, lit), const Color(0x00C8D0FF)]));
  }
  k.stroke(edges, const Color(0x0DFFFFFF), u * .25);
  k.shade(const [Color(0x00000000), Color(0x66000000)], area: Rect.fromLTRB(0, 40 * u, k.w, h));

  // The orb: polished black, a soft window of light on its shoulder, a thin lit rim underneath.
  final orb = Offset(74 * u, 19.5 * u), r = 9.2 * u;
  k.glow(orb, r * 3.4, const Color(0x1FD9B45C));
  c.drawCircle(
    orb,
    r,
    Paint()..shader = const RadialGradient(center: Alignment(-.4, -.5), radius: 1.1, colors: [Color(0xFF2B2B36), Color(0xFF0B0B0F), Color(0xFF020203)], stops: [0, .55, 1]).createShader(Rect.fromCircle(center: orb, radius: r)),
  );
  k.fill(_C1.crescentPath(orb, r * .86, pi * .25, bite: .93, shift: .22), const Color(0x24DCE0FF));
  c.drawArc(Rect.fromCircle(center: orb, radius: r - u * .5), pi * .2, pi * .45, false, k._pen..color = const Color(0x40D9B45C)..strokeWidth = u * .3);
  k.sparkle(orb + Offset(-r * .42, -r * .46), r * (.2 + .06 * k.pulse(2)), const Color(0xE6FFFFFF), turn: pi / 4);
  // Gold: the circle, and two arcs turning slowly round it with a bead at the head of each.
  k.ring(orb, 11 * u, gold, u * .32);
  final turn = pi * k.loop(1);
  for (final side in const [0.0, pi]) {
    final from = turn + side;
    c.drawArc(Rect.fromCircle(center: orb, radius: 14.6 * u), from, pi * .42, false, k._pen..color = gold.withValues(alpha: .85)..strokeWidth = u * .28);
    final bead = orb + Offset.fromDirection(from + pi * .42, 14.6 * u);
    k.glow(bead, 2.2 * u, const Color(0x80FFD87A));
    k.disc(bead, .62 * u, pale);
  }

  // The one line: along the bottom, up the side, over the orb. A point of light runs its length once a loop.
  final line = Path()
    ..moveTo(7 * u, h - 4.6 * u)
    ..lineTo(92 * u, h - 4.6 * u)
    ..arcToPoint(Offset(96 * u, h - 8.6 * u), radius: Radius.circular(4 * u), clockwise: false)
    ..lineTo(96 * u, orb.dy)
    ..arcTo(Rect.fromCircle(center: orb, radius: 22 * u), 0, -pi * 1.22, false);
  k.stroke(line, gold.withValues(alpha: .7), u * .3);
  final metric = line.computeMetrics().first, length = metric.length;
  final end = orb + Offset.fromDirection(-pi * 1.22, 22 * u);
  k.fill(_C1.sparklePath(end, 1.5 * u, 0, .3), gold);
  final head = length * (k.loop(1) * 1.3 - .1);
  if (head > 0 && head - length * .16 < length) {
    k.stroke(metric.extractPath(max(0, head - length * .16), min(length, head)), gold, u * .6);
    k.stroke(metric.extractPath(max(0, head - length * .05), min(length, head)), pale, u * .5);
    final point = metric.getTangentForOffset(min(length, head))?.position;
    if (point != null && head < length) k.sparkle(point, 2.6 * u, pale, turn: pi / 4, halo: const Color(0xFFFFC850));
  }

  // Gold dust: falling slowly, and lying on the line where it settled.
  k.each(16, 23, (i, dice, life) {
    final at = Offset(k.w * (.08 + .88 * dice.nextDouble()) + 2 * u * sin(2 * pi * (life + dice.nextDouble())), (h - 5 * u) * life);
    final twinkle = .35 + .65 * (.5 + .5 * sin(2 * pi * (life * 5 + dice.nextDouble())));
    k.disc(at, (.2 + .3 * dice.nextDouble()) * u, gold.withValues(alpha: twinkle * min(1, (1 - life) * 8) * min(1, life * 8)));
  });
  final settled = Random(4);
  for (var i = 0; i < 16; i++) {
    final at = Offset((9 + 82 * settled.nextDouble()) * u, h - (4.9 + 1.1 * settled.nextDouble() * settled.nextDouble()) * u);
    k.disc(at, (.2 + .28 * settled.nextDouble()) * u, gold.withValues(alpha: .3 + .7 * k.pulse(2, settled.nextDouble())));
  }
}

void _c1GamerObsidianFront(_C1 k) {
  final u = k.u;
  // A hairline glint crossing the glass.
  final life = k.loop(1, .45) / .32;
  if (life < 1) _c1GamerSheen(k, -.1 + 1.2 * life, .007, Color.fromRGBO(255, 244, 214, .4 * sin(pi * life)));
  // A few specks of gold, close.
  k.each(6, 47, (i, dice, life) {
    final at = _c1GamerEdge(k, dice, 12) + Offset(1.5 * u * sin(2 * pi * (life + dice.nextDouble())), 8 * u * life);
    k.sparkle(at, (.9 + .9 * dice.nextDouble()) * u * sin(pi * life), const Color(0xFFFFE9A6), turn: pi * life, halo: const Color(0xFFFFB830));
  });
}
