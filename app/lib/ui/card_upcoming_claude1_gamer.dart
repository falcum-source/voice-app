part of 'card_styles.dart';

// Batch claude-1 (private, see card_upcoming_claude1.dart): gamer, tactical and guns.

const _c1GamerStyles = <CardStyle>[
  CardStyle('claude1-carbon', 'Carbon', colors: [Color(0xFF1C1D22), Color(0xFF121317), Color(0xFF08090B)], decor: CardDecor.carbon),
  CardStyle('claude1-tactical', 'Tactical', colors: [Color(0xFF14233A), Color(0xFF0C1626), Color(0xFF050A12)], decor: CardDecor.tactical),
  CardStyle('claude1-mech-core', 'Mech core', colors: [Color(0xFF2A2E36), Color(0xFF181B21), Color(0xFF0A0B0E)], decor: CardDecor.mechcore),
  CardStyle('claude1-neon-dagger', 'Neon dagger', colors: [Color(0xFF1A0A2C), Color(0xFF0E0619), Color(0xFF050209)], decor: CardDecor.neondagger),
  CardStyle('claude1-tracer-fire', 'Tracer fire', colors: [Color(0xFF101A2E), Color(0xFF0A101E), Color(0xFF04060C)], decor: CardDecor.tracers),
  CardStyle('claude1-marksman', 'Marksman', colors: [Color(0xFF2B2140), Color(0xFF171226), Color(0xFF07060D)], decor: CardDecor.marksman),
  CardStyle('claude1-camo', 'Night camo', colors: [Color(0xFF1E2A22), Color(0xFF121A15), Color(0xFF070B09)], decor: CardDecor.camo),
  CardStyle('claude1-engraved', 'Engraved gold', colors: [Color(0xFF151C2C), Color(0xFF0C111D), Color(0xFF05070D)], decor: CardDecor.engraved),
  CardStyle('claude1-rgb-room', 'RGB room', colors: [Color(0xFF16122A), Color(0xFF0C0A18), Color(0xFF040309)], decor: CardDecor.rgbroom),
  CardStyle('claude1-obsidian', 'Obsidian', colors: [Color(0xFF17171C), Color(0xFF0D0D11), Color(0xFF050506)], decor: CardDecor.obsidian),
];

const _c1GamerEffects = <CardDecor, _C1Effect>{
  CardDecor.carbon: _C1Effect(_c1GamerCarbon, _c1GamerCarbonFront),
  CardDecor.tactical: _C1Effect(_c1GamerTactical, _c1GamerTacticalFront),
  CardDecor.mechcore: _C1Effect(_c1GamerMechcore, _c1GamerMechcoreFront),
  CardDecor.neondagger: _C1Effect(_c1GamerNeondagger, _c1GamerNeondaggerFront),
  CardDecor.tracers: _C1Effect(_c1GamerTracers, _c1GamerTracersFront),
  CardDecor.marksman: _C1Effect(_c1GamerMarksman, _c1GamerMarksmanFront),
  CardDecor.camo: _C1Effect(_c1GamerCamo, _c1GamerCamoFront),
  CardDecor.engraved: _C1Effect(_c1GamerEngraved, _c1GamerEngravedFront),
  CardDecor.rgbroom: _C1Effect(_c1GamerRgbroom, _c1GamerRgbroomFront),
  CardDecor.obsidian: _C1Effect(_c1GamerObsidian, _c1GamerObsidianFront),
};

// ---- Shapes and lights the gamer styles share ----

/// A gradient from [a] to [b] (places on the card), for a paint that fills any shape on it.
Shader _c1GamerBand(_C1 k, Offset a, Offset b, List<Color> colors, [List<double>? stops, TileMode tile = TileMode.clamp]) {
  Alignment at(Offset p) => Alignment(p.dx / k.w * 2 - 1, p.dy / k.h * 2 - 1);
  return LinearGradient(begin: at(a), end: at(b), colors: colors, stops: stops, tileMode: tile).createShader(k.rect);
}

/// A band of light lying across the card like a "/", [width] card widths wide: [at] 0 to 1 is one crossing, and at 1
/// the next band is where this one began (no jump where the loop starts again). Only the band itself is drawn, not
/// the whole card. It lights [on] only when given.
void _c1GamerSheen(_C1 k, double at, double width, Color color, {Path? on, bool add = true, double lean = .5}) {
  final d = Offset(cos(lean), sin(lean)), along = Offset(-d.dy, d.dx) * (k.w + k.h);
  final span = k.w * d.dx + k.h * d.dy, period = span * 1.2, half = k.w * width / 2;
  for (var middle = period * ((at - .5) % 1) - period; middle - half < span; middle += period) {
    if (middle + half < 0) continue;
    final a = d * (middle - half), b = d * (middle + half);
    final paint = Paint()
      ..blendMode = add ? BlendMode.plus : BlendMode.srcOver
      ..shader = _c1GamerBand(k, a, b, [color.withValues(alpha: 0), color, color.withValues(alpha: 0)]);
    if (on != null) {
      k.canvas.drawPath(on, paint);
    } else {
      k.canvas.drawPath(Path()..addPolygon([a - along, a + along, b + along, b - along], true), paint);
    }
  }
}

/// A hairline of light lying across the card as [_c1GamerSheen]'s band does, [pos] of the way across: just a line.
void _c1GamerHairline(_C1 k, double pos, double width, Color color, {double lean = .5}) {
  final d = Offset(cos(lean), sin(lean)), along = Offset(-d.dy, d.dx) * (k.w + k.h);
  final mid = d * ((k.w * d.dx + k.h * d.dy) * pos);
  k.line(mid - along, mid + along, color, width);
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
// A 2/2 twill carbon weave over the card below the banner, each tow lit along its middle, with a band of light that
// crosses it, and a red anodised rail with slots and socket bolts where the banner ends. Over the banner only a
// brushed-metal plate with a machined emblem, on the upper right. In front: a hairline of light crossing once a
// loop and a few glints of dust.

void _c1GamerWeave(_C1 k) {
  final u = k.u, c = k.canvas;
  // Whole pixels and hard edges: thousands of little tows, and every soft edge would cost.
  final s = max(2.0, (2.8 * u).roundToDouble()), a = (s * .2).roundToDouble(), inset = (s * .1).roundToDouble();
  final cols = (k.w / s).ceil(), rows = (k.h / s).ceil();
  // Black between the tows; the tows running down as the strip of light along each one's middle.
  c.drawRect(k.rect, k._fill..color = const Color(0xFF08090B));
  final warp = Path(), over = Path(), weft = Path();
  for (var i = 0; i < cols; i++) {
    warp.addRect(Rect.fromLTRB(i * s + a, 0, (i + 1) * s - a, k.h));
  }
  // The tows running across go over two and under two, a step along on each row (the twill's diagonal): where
  // one lies on top it hides the tows under it, and has its own strip of light.
  for (var j = 0; j < rows; j++) {
    for (var i = (6 - j % 4) % 4 - 4; i < cols; i += 4) {
      over.addRect(Rect.fromLTRB(i * s, j * s, (i + 2) * s, (j + 1) * s));
      weft.addRect(Rect.fromLTRB(i * s + inset, j * s + a, (i + 2) * s - inset, (j + 1) * s - a));
    }
  }
  // Lit from above: the fibres go dark towards the bottom, under the words.
  Paint fibre(List<Color> colors) => Paint()
    ..isAntiAlias = false
    ..shader = _c1GamerBand(k, Offset.zero, Offset(0, k.h), colors, const [0, .3, 1]);
  c.drawPath(warp, fibre(const [Color(0xFF2B2D35), Color(0xFF2B2D35), Color(0xFF111215)]));
  c.drawPath(over, Paint()..color = const Color(0xFF08090B)..isAntiAlias = false);
  c.drawPath(weft, fibre(const [Color(0xFF22242B), Color(0xFF22242B), Color(0xFF0D0E11)]));
}

void _c1GamerCarbon(_C1 k) {
  final u = k.u, c = k.canvas;
  final sweep = k.loop(1);
  // The weave is the card's own cloth: it stays below the person's banner.
  k.backdrop(() {
    k.still(0, k.rect, _c1GamerWeave, hard: true);
    // The band of light that crosses it.
    _c1GamerSheen(k, sweep, .55, const Color(0x30C8D4FF));
  });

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
  _c1GamerSheen(k, sweep + .04, .22, const Color(0x80FFD0C0), on: Path()..addRect(rail));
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
  final light = Path(), dark = Path();
  final random = Random(5);
  for (var i = 0; i < 44; i++) {
    final y = box.top + box.height * random.nextDouble(), length = (box.width - 6 * u) * (.2 + .6 * random.nextDouble());
    final x = box.left + 3 * u + (box.width - 6 * u - length) * random.nextDouble();
    (i.isEven ? light : dark)
      ..moveTo(x, y)
      ..lineTo(x + length, y);
  }
  k.stroke(light, const Color(0x30FFFFFF), u * .16);
  k.stroke(dark, const Color(0x30000000), u * .16);
  _c1GamerSheen(k, sweep + .02, .2, const Color(0xB3FFFFFF), on: plate);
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
    _c1GamerHairline(k, pos, 7 * u, Color.fromRGBO(255, 255, 255, .07 * sin(pi * life)));
    _c1GamerHairline(k, pos, .55 * u, Color.fromRGBO(255, 255, 255, .6 * sin(pi * life)));
  }
  // Dust catching the light near the edges.
  k.each(8, 17, (i, dice, life) {
    final at = _c1GamerEdge(k, dice) + Offset(3 * u * life, -5 * u * life);
    final size = (.9 + 1.1 * dice.nextDouble()) * u * sin(pi * life);
    k.sparkle(at, size, i % 3 == 0 ? const Color(0xFFFF9A8A) : const Color(0xFFF2F5FF), turn: pi / 4 * life);
  });
}

// ---- Tactical ----
// A breach plan in cold steel blue: over the banner a blueprint board with a building's floor plan (rooms, doors
// with their swing, stairs), the squad's routes drawn on it as amber dashes that advance room to room, door marks
// that pulse as each is reached, rooms that tint once cleared, corner brackets and a mission clock in seven-segment
// strokes. Below the banner the drawing sheet: a grid fading out and the plan's dimension line. In front: a slow
// scan line and two amber route chevrons sliding up the right edge.

/// Adds the dashes of a route through [points] to [dashes], as far as [part] (0 to 1) of its length, the dashes
/// marching on with [shift] (0 to 1: one dash further). Gives where the route has got to and which way it heads.
(Offset, Offset) _c1GamerRoute(Path dashes, List<Offset> points, double part, double dash, double gap, double shift) {
  var total = 0.0;
  for (var i = 1; i < points.length; i++) {
    total += (points[i] - points[i - 1]).distance;
  }
  final period = dash + gap;
  var left = total * part.clamp(0.0, 1.0), done = 0.0, tip = points.first, way = const Offset(1, 0);
  for (var i = 1; i < points.length && left > 0; i++) {
    final a = points[i - 1], span = (points[i] - a).distance;
    if (span <= 0) continue;
    way = (points[i] - a) / span;
    final reach = min(span, left);
    for (var x = -((done - shift * period) % period); x < reach; x += period) {
      final from = a + way * max(x, 0.0), to = a + way * min(x + dash, reach);
      if (x + dash <= 0) continue;
      dashes
        ..moveTo(from.dx, from.dy)
        ..lineTo(to.dx, to.dy);
    }
    tip = a + way * reach;
    left -= reach;
    done += span;
  }
  return (tip, way);
}

void _c1GamerTactical(_C1 k) {
  final u = k.u, c = k.canvas, h = k.h, t = k.t;
  const steel = Color(0xFF8CBCEB), amber = Color(0xFFFFB02E), ink = Color(0xFF0B1A2E);
  Offset p(double x, double y) => Offset(x * u, y * u);

  // The drawing sheet, below the person's banner: a grid fading out, the plan's dimension line, corner marks.
  k.backdrop(() {
    final grid = Path();
    for (var x = 4.0; x < 100; x += 6) {
      grid
        ..moveTo(x * u, 0)
        ..lineTo(x * u, 66 * u);
    }
    for (var y = 3.4; y < 66; y += 6) {
      grid
        ..moveTo(0, y * u)
        ..lineTo(k.w, y * u);
    }
    c.drawPath(
      grid,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = u * .22
        ..shader = _c1GamerBand(k, Offset.zero, Offset(0, 66 * u), [steel.withValues(alpha: .22), steel.withValues(alpha: .15), steel.withValues(alpha: 0)], const [0, .55, 1]),
    );
    final dims = Path()
      ..moveTo(49 * u, 32 * u)
      ..lineTo(49 * u, 40.4 * u)
      ..moveTo(96.4 * u, 32 * u)
      ..lineTo(96.4 * u, 40.4 * u)
      ..moveTo(49 * u, 38.6 * u)
      ..lineTo(66.5 * u, 38.6 * u)
      ..moveTo(79 * u, 38.6 * u)
      ..lineTo(96.4 * u, 38.6 * u);
    for (final (x, side) in const [(49.0, 1.0), (96.4, -1.0)]) {
      dims
        ..moveTo((x + side * 2.2) * u, 37.7 * u)
        ..lineTo(x * u, 38.6 * u)
        ..lineTo((x + side * 2.2) * u, 39.5 * u);
    }
    _c1GamerDigits(dims, '14-60', p(67.9, 37.3), 2.6 * u);
    k.stroke(dims, steel.withValues(alpha: .5), u * .26);
    k.stroke(_c1GamerBrackets(Rect.fromLTRB(3 * u, 3 * u, k.w - 3 * u, h - 3 * u), 4.5 * u), steel.withValues(alpha: .32), u * .4);
  });

  // The board the plan is on: the scene's own, so the plan reads on any banner.
  final box = Rect.fromLTRB(49 * u, 3.6 * u, 96.4 * u, 31.2 * u);
  final board = _c1GamerChamfer(box, 1.8 * u);
  k.fill(_c1GamerChamfer(box.translate(u * .6, u * .9), 1.8 * u), const Color(0x80000000));
  k.fill(board, ink);
  final fine = Path();
  for (var x = 53.0; x < 96; x += 4) {
    fine
      ..moveTo(x * u, box.top)
      ..lineTo(x * u, box.bottom);
  }
  for (var y = 8.5; y < 31; y += 4) {
    fine
      ..moveTo(box.left, y * u)
      ..lineTo(box.right, y * u);
  }
  k.stroke(fine, steel.withValues(alpha: .1), u * .18);
  k.stroke(board, const Color(0xFF5E86B0), u * .5);
  k.stroke(_c1GamerBrackets(box.deflate(1.2 * u), 2.4 * u), amber.withValues(alpha: .85), u * .36);

  // When each part of the plan happens (in loops), and how much of it is still on the board: it wipes clean at the
  // end and starts again.
  final live = t < .88 ? 1.0 : (t < .97 ? 1 - (t - .88) / .09 : 0.0);
  double since(double moment) => t - moment;

  // Rooms tint once cleared.
  for (final (l, top, r, bottom, moment) in const [(78.0, 8.5, 93.0, 15.0, .2), (67.0, 18.5, 80.0, 28.0, .3), (65.0, 8.5, 78.0, 15.0, .42), (80.0, 18.5, 93.0, 28.0, .46), (53.0, 18.5, 67.0, 28.0, .62), (53.0, 8.5, 65.0, 15.0, .68)]) {
    final age = since(moment);
    if (age <= 0 || live <= 0) continue;
    final flash = age < .07 ? 1 - age / .07 : 0.0;
    c.drawRect(Rect.fromLTRB(l * u, top * u, r * u, bottom * u), k._fill..color = amber.withValues(alpha: live * (.13 * min(1, age / .03) + .3 * flash)));
  }

  // The floor plan: outer walls, a corridor through the middle, three rooms either side, stairs in the corner.
  final walls = Path()
    ..addRect(Rect.fromLTRB(53 * u, 8.5 * u, 93 * u, 28 * u))
    ..moveTo(53 * u, 15 * u)
    ..lineTo(93 * u, 15 * u)
    ..moveTo(53 * u, 18.5 * u)
    ..lineTo(93 * u, 18.5 * u);
  for (final (x, from, to) in const [(65.0, 8.5, 15.0), (78.0, 8.5, 15.0), (67.0, 18.5, 28.0), (80.0, 18.5, 28.0)]) {
    walls
      ..moveTo(x * u, from * u)
      ..lineTo(x * u, to * u);
  }
  k.stroke(walls, const Color(0xFFC4DDF6), u * .5);
  final stairs = Path();
  for (var x = 87.6; x < 92.6; x += 1.1) {
    stairs
      ..moveTo(x * u, 9.4 * u)
      ..lineTo(x * u, 14.1 * u);
  }
  stairs
    ..moveTo(87.6 * u, 9.4 * u)
    ..lineTo(92 * u, 9.4 * u)
    ..moveTo(87.6 * u, 14.1 * u)
    ..lineTo(92 * u, 14.1 * u);
  // Doors: a gap in the wall, the leaf standing open and the arc it swings through.
  const gap = 2.3;
  const doors = [(93.0, 15.6, 0.0, 1.0, 1.0, 0.0), (82.85, 15.0, 1.0, 0.0, 0.0, -1.0), (70.35, 15.0, 1.0, 0.0, 0.0, -1.0), (57.85, 15.0, 1.0, 0.0, 0.0, -1.0), (58.85, 18.5, 1.0, 0.0, 0.0, 1.0), (72.35, 18.5, 1.0, 0.0, 0.0, 1.0), (80.0, 22.35, 0.0, 1.0, 1.0, 0.0)];
  final gaps = Path(), leaves = Path();
  for (final (x, y, ax, ay, sx, sy) in doors) {
    final hinge = p(x, y);
    gaps
      ..moveTo(hinge.dx, hinge.dy)
      ..lineTo(hinge.dx + ax * gap * u, hinge.dy + ay * gap * u);
    leaves
      ..moveTo(hinge.dx, hinge.dy)
      ..lineTo(hinge.dx + sx * gap * u, hinge.dy + sy * gap * u)
      ..arcTo(Rect.fromCircle(center: hinge, radius: gap * u), atan2(sy, sx), (sx * ay - sy * ax) * pi / 2, false);
  }
  c.drawPath(
    gaps,
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = u * 1.1
      ..color = ink,
  );
  k.stroke(leaves, steel.withValues(alpha: .85), u * .24);
  k.stroke(stairs, steel.withValues(alpha: .7), u * .2);

  // The title strip: the mission clock counting the loop down, a label line, and the scale under the plan.
  final left = 6 * (1 - t), seconds = left.floor(), hundredths = ((left - seconds) * 100).floor();
  final clock = Path();
  _c1GamerDigits(clock, '${seconds.toString().padLeft(2, '0')}-${hundredths.toString().padLeft(2, '0')}', p(53, 4.7), 2.5 * u);
  k.stroke(clock, amber, u * .34);
  final title = Path()
    ..moveTo(66 * u, 5.2 * u)
    ..lineTo(79 * u, 5.2 * u)
    ..moveTo(66 * u, 6.9 * u)
    ..lineTo(74 * u, 6.9 * u)
    ..moveTo(53 * u, 29.7 * u)
    ..lineTo(65 * u, 29.7 * u);
  for (var x = 53.0; x <= 65; x += 3) {
    title
      ..moveTo(x * u, 29 * u)
      ..lineTo(x * u, 30.4 * u);
  }
  k.stroke(title, steel.withValues(alpha: .55), u * .26);
  k.disc(p(91.2, 6), .8 * u, amber.withValues(alpha: .35 + .65 * k.pulse(6)));

  if (live <= 0) return;
  // The routes: each sets off when the one before has made its door, its dashes marching.
  final dashes = Path(), tips = Path(), ends = Path();
  final march = k.loop(6);
  const routes = [
    (.03, .2, [(95.8, 16.75), (84.0, 16.75), (84.0, 11.6)]),
    (.14, .46, [(84.0, 16.75), (73.5, 16.75), (73.5, 23.4), (86.6, 23.4)]),
    (.3, .42, [(73.5, 16.75), (71.5, 16.75), (71.5, 11.6)]),
    (.42, .62, [(71.5, 16.75), (60.0, 16.75), (60.0, 23.4)]),
    (.56, .68, [(60.0, 16.75), (59.0, 16.75), (59.0, 11.6)]),
  ];
  for (final (from, to, points) in routes) {
    if (t <= from) continue;
    final part = min(1.0, (t - from) / (to - from));
    final (tip, way) = _c1GamerRoute(dashes, [for (final (x, y) in points) p(x, y)], part, 1.5 * u, 1.1 * u, march);
    if (part < 1) {
      // Still going: an arrowhead.
      final side = Offset(-way.dy, way.dx) * (1.1 * u), back = tip - way * (1.3 * u);
      tips
        ..moveTo(tip.dx + way.dx * 1.2 * u, tip.dy + way.dy * 1.2 * u)
        ..lineTo(back.dx + side.dx, back.dy + side.dy)
        ..lineTo(back.dx - side.dx, back.dy - side.dy)
        ..close();
    } else {
      ends.addOval(Rect.fromCircle(center: tip, radius: .95 * u));
    }
  }
  k.stroke(dashes, amber.withValues(alpha: live), u * .55);
  k.fill(tips, Color.lerp(amber, const Color(0xFFFFFFFF), .35)!.withValues(alpha: live));
  k.fill(ends, amber.withValues(alpha: live));
  // Door marks: a ring that pulses out as the squad reaches the door, and stays.
  for (final (x, y, moment) in const [(93.0, 16.75, .07), (84.0, 15.0, .168), (73.5, 18.5, .27), (71.5, 15.0, .362), (80.0, 23.5, .391), (60.0, 18.5, .565), (59.0, 15.0, .613)]) {
    final age = since(moment);
    if (age <= 0) continue;
    final at = p(x, y);
    k.ring(at, 1.25 * u, amber.withValues(alpha: .9 * live), u * .3);
    if (age < .1) k.ring(at, (1.25 + 4 * age / .1) * u, amber.withValues(alpha: (1 - age / .1) * live), u * .4);
  }
}

void _c1GamerTacticalFront(_C1 k) {
  final u = k.u, h = k.h;
  const steel = Color(0xFF8CBCEB), amber = Color(0xFFFFB02E);
  // A slow scan line going down the card, once a loop.
  final scan = k.loop(1, .5), y = h * scan, fade = sin(pi * scan);
  k.shade([steel.withValues(alpha: 0), steel.withValues(alpha: .09 * fade)], area: Rect.fromLTRB(0, y - 9 * u, k.w, y));
  k.line(Offset(0, y), Offset(k.w, y), steel.withValues(alpha: .34 * fade), u * .28);
  // Route chevrons sliding up the right edge, one pair after the other.
  for (final phase in const [.0, .5]) {
    final life = k.loop(1, phase) / .8;
    if (life >= 1) continue;
    final top = h - 6 * u - (h - 46 * u) * life, shown = sin(pi * life) * (.6 + .4 * k.pulse(6));
    final chevrons = Path();
    for (var i = 0; i < 2; i++) {
      final tip = top + i * 2.3 * u;
      chevrons
        ..moveTo(93.6 * u, tip + 1.7 * u)
        ..lineTo(95.4 * u, tip)
        ..lineTo(97.2 * u, tip + 1.7 * u);
    }
    k.stroke(chevrons, Color.fromRGBO(26, 14, 0, .6 * shown), u * 1.1);
    k.stroke(chevrons, amber.withValues(alpha: .9 * shown), u * .55);
  }
}

// ---- Mech core ----
// Gunmetal armour plates with seams and rivets below the banner, a hazard band, strips of lights running, and two
// vents along the bottom letting out steam. Over the banner only the reactor: two segmented rings turning against
// each other round a pulsing core, on a hazard-striped arm from the card's edge, a conduit carrying its light down.
// In front: steam drifting up and sparks spitting from a seam.

void _c1GamerMechcore(_C1 k) {
  final u = k.u, c = k.canvas, h = k.h;
  const orange = Color(0xFFFF8A1E), hot = Color(0xFFFFE6B0), black = Color(0xFF07080A);
  final beat = k.pulse(3);
  // A band of hazard stripes.
  void hazard(Rect band) {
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

  k.backdrop(() {
    // Plating over the card below the banner: a darker plate along the bottom.
    k.shade(const [Color(0xFF3D424C), Color(0xFF24272E), Color(0xFF121418)]);
    final lower = Path()
      ..moveTo(0, h - 30 * u)
      ..lineTo(30 * u, h - 30 * u)
      ..lineTo(38 * u, h - 22 * u)
      ..lineTo(k.w, h - 22 * u)
      ..lineTo(k.w, h)
      ..lineTo(0, h)
      ..close();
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
      rivet(x * u, 40.2 * u);
    }
    for (var x = 4.0; x < 30; x += 7) {
      rivet(x * u, h - 26.6 * u);
    }
    for (var y = 50 * u; y < h - 26 * u; y += 9 * u) {
      rivet(84.6 * u, y);
    }
    k.fill(holes, const Color(0x99000000));
    k.fill(heads, const Color(0xFF4A505B));
    k.fill(shine, const Color(0xB3DCE6FF));

    // Hazard stripes along the lower seam.
    hazard(Rect.fromLTRB(38 * u, h - 21.2 * u, k.w, h - 18.4 * u));

    // The vents: louvres over a hot glow, steam coming out.
    for (final x in const [7.0, 58.0]) {
      final vent = Rect.fromLTRB(x * u, h - 7.6 * u, (x + 27) * u, h - 2.6 * u);
      c.drawRRect(RRect.fromRectAndRadius(vent.inflate(u * .9), Radius.circular(u * 1.6)), k._fill..color = const Color(0xFF30343C));
      c.drawRRect(RRect.fromRectAndRadius(vent, Radius.circular(u)), k._fill..color = const Color(0xFF040506));
      k.shade([orange.withValues(alpha: 0), orange.withValues(alpha: .28 + .22 * k.pulse(3, x / 60))], area: vent);
      final louvres = Path(), lips = Path();
      for (var i = 0; i < 3; i++) {
        final y = vent.top + vent.height * (i + .2) / 3;
        louvres.addRect(Rect.fromLTRB(vent.left + u * .6, y, vent.right - u * .6, y + vent.height * .17));
        lips
          ..moveTo(vent.left + u * .6, y)
          ..lineTo(vent.right - u * .6, y);
      }
      k.fill(louvres, const Color(0xFF1C1F25));
      k.stroke(lips, const Color(0x80AEB8CC), u * .28);
      k.each(4, 40 + x.round(), (i, dice, life) {
        final at = Offset(vent.left + vent.width * (.15 + .7 * dice.nextDouble()) + 4 * u * sin(2 * pi * (life + dice.nextDouble())), vent.top + 3 * u - 30 * u * life);
        k.glow(at, (5 + 12 * life) * u, Color.fromRGBO(226, 232, 240, .15 * sin(pi * life)));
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

    strip(Offset(57.6 * u, 40.6 * u), Offset(3.4 * u, 0), 4, 0);
    strip(Offset(80.6 * u, 40.6 * u), Offset(3.4 * u, 0), 3, .5);
    strip(Offset(93.5 * u, 51 * u), Offset(0, 3.4 * u), max(3, ((h - 78 * u) / (3.4 * u)).floor()), .4);

  });

  // The reactor. Its housing first, lit by the core, with a conduit going down to the seam.
  final core = Offset(74 * u, 19 * u), r = 14.6 * u;
  k.glow(core, r * 2.7, orange.withValues(alpha: .2 + .12 * beat), add: true);
  // The arm that holds it, from the card's edge: gunmetal with a hazard band.
  final arm = Rect.fromLTRB(84 * u, 11.5 * u, k.w + u, 26.5 * u);
  c.drawRect(arm.translate(0, u * .8), k._fill..color = const Color(0x8C000000));
  c.drawRect(arm, Paint()..shader = const LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0xFF596070), Color(0xFF2A2D35), Color(0xFF14161A)]).createShader(arm));
  hazard(Rect.fromLTRB(arm.left, 15.6 * u, arm.right, 22.4 * u));
  c.drawRect(arm, k._pen..color = black..strokeWidth = u * .6);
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

// ---- Neon dagger ----
// A neon sign on its own dark board over the banner: a dagger pointing down in magenta tubing with a cyan fuller,
// a cyan wing either side (one with a bad contact that buzzes), all humming and flickering like the real thing.
// Below the banner the brick wall it hangs on, lit by it, and its light lying in streaks on a wet street along the
// bottom. Now and then the picture glitches: slices of the sign jump sideways. In front: slivers of the glitch at
// the card's edges and sparks dropping off the sign.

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

void _c1GamerNeondagger(_C1 k) {
  final u = k.u, c = k.canvas, h = k.h;
  const magenta = Color(0xFFFF2BD6), cyan = Color(0xFF2BF0FF), wall = Color(0xFF120722), tin = Color(0xFF0D0616);
  final daggerLit = _c1GamerHum(k, 1, .1, .05), fullerLit = _c1GamerHum(k, 2, .55, .06), wingLit = _c1GamerHum(k, 3, .8, .05), badLit = _c1GamerHum(k, 4, .2, .34);
  final at = Offset(73 * u, 16.6 * u);

  // The wall the sign hangs on, brick by brick, lit by it: below the person's banner.
  k.backdrop(() {
    k.shade(const [wall, wall, Color(0x00120722)], area: Rect.fromLTRB(0, 0, k.w, 61 * u), stops: const [0, .75, 1]);
    final bricks = Path();
    for (var row = 0; row * 3.7 < 45; row++) {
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
    k.shade(const [Color(0x00120722), wall], area: Rect.fromLTRB(0, 35 * u, k.w, 45.6 * u));
    k.glow(Offset(at.dx, 33 * u), 30 * u, magenta.withValues(alpha: .3 * daggerLit));
    k.glow(Offset(at.dx - 18 * u, 33 * u), 16 * u, cyan.withValues(alpha: .16 * badLit));
    k.glow(Offset(at.dx + 18 * u, 33 * u), 16 * u, cyan.withValues(alpha: .16 * wingLit));
  });

  // The sign, in the card's hundredths round the dagger's guard.
  Offset p(double x, double y) => at + Offset(x * u, y * u);
  Path through(List<(double, double)> points, {bool close = false}) {
    final path = Path()..moveTo(p(points[0].$1, points[0].$2).dx, p(points[0].$1, points[0].$2).dy);
    for (final (x, y) in points.skip(1)) {
      path.lineTo(p(x, y).dx, p(x, y).dy);
    }
    if (close) path.close();
    return path;
  }

  // Its board, cut to the sign's shape: a bar behind the wings, a long tongue behind the blade.
  final board = through(const [(-4.6, -15), (4.6, -15), (6, -13.4), (22.6, -13.4), (24.6, -11.4), (24.6, -3.2), (21.8, -.4), (6, -.4), (6, 10.4), (0, 16.6), (-6, 10.4), (-6, -.4), (-21.8, -.4), (-24.6, -3.2), (-24.6, -11.4), (-22.6, -13.4), (-6, -13.4)], close: true);
  final dagger = through(const [(-2.5, -3.6), (2.5, -3.6), (2.5, 7.4), (0, 14.4), (-2.5, 7.4)], close: true)
    ..addPath(through(const [(-5.2, -4.5), (-4.3, -5.7), (4.3, -5.7), (5.2, -4.5)]), Offset.zero)
    ..addPath(through(const [(-1.05, -7.4), (-1.05, -10.6), (1.05, -10.6), (1.05, -7.4)]), Offset.zero)
    ..addOval(Rect.fromCircle(center: p(0, -12.2), radius: 1.15 * u));
  final fuller = through(const [(0, -1.4), (0, 8.4)]);
  const feathers = <(double, double)>[(6.9, -5.4), (11.6, -9.6), (16.6, -11.3), (22, -11.4), (19.3, -8.9), (20.6, -7.5), (16.3, -6.5), (17.2, -5.1), (12.7, -4.4), (13.2, -3), (6.9, -2.6)];
  final wing = through(feathers, close: true), bad = through([for (final (x, y) in feathers) (-x, y)], close: true);
  // What holds the tubes to it, and the rods it hangs by.
  final mounts = Path();
  for (final (x, y) in const [(-2.5, 1.8), (2.5, 1.8), (0.0, 14.4), (-5.2, -4.5), (5.2, -4.5), (-9.4, -7.6), (9.4, -7.6), (-19.6, -10.9), (19.6, -10.9), (-10.2, -2.8), (10.2, -2.8)]) {
    mounts.addRect(Rect.fromCenter(center: p(x, y), width: 1.4 * u, height: 1.4 * u));
  }
  final rods = Path()
    ..moveTo(p(-15, -13.4).dx, p(-15, -13.4).dy)
    ..lineTo(p(-15, -18).dx, p(-15, -18).dy)
    ..moveTo(p(15, -13.4).dx, p(15, -13.4).dy)
    ..lineTo(p(15, -18).dx, p(15, -18).dy);
  void sign() {
    k.fill(board, tin);
    k.stroke(board, const Color(0xFF3B2A55), u * .5);
    k.fill(mounts, const Color(0xFF2C2140));
    _c1GamerNeon(k, wing, cyan, u * .9, wingLit);
    _c1GamerNeon(k, bad, cyan, u * .9, badLit);
    _c1GamerNeon(k, dagger, magenta, u * 1.1, daggerLit);
    _c1GamerNeon(k, fuller, cyan, u * .8, fullerLit);
  }

  k.glow(at + Offset(0, -2 * u), 28 * u, magenta.withValues(alpha: .2 * daggerLit));
  k.stroke(rods, const Color(0xFF2C2140), u * .7);
  c.save();
  c.translate(u * .6, u);
  k.fill(board, const Color(0x73000000));
  c.restore();
  sign();
  // The glitch: slices of the sign jump sideways for an instant.
  final glitch = _c1GamerGlitch(k);
  if (glitch != null) {
    for (var i = 0; i < 2; i++) {
      final slice = Rect.fromLTWH(44 * u, (2 + 28 * glitch.nextDouble()) * u, 58 * u, (1.4 + 2.6 * glitch.nextDouble()) * u);
      c.save();
      c.clipRect(slice);
      k.fill(board, tin);
      c.translate((glitch.nextDouble() - .5) * 13 * u, 0);
      sign();
      c.restore();
    }
  }

  // The wet street: the sign's colours drawn out into long streaks, broken by ripples, darker where the card's
  // last words are.
  final street = Rect.fromLTRB(0, h - 30 * u, k.w, h);
  c.save();
  c.clipRect(street);
  c.translate(0, street.top);
  c.scale(1, 3.2);
  k.glow(Offset(73 * u, 2 * u), 12 * u, magenta.withValues(alpha: .36 * daggerLit));
  k.glow(Offset(55 * u, 1.6 * u), 6.5 * u, cyan.withValues(alpha: .26 * badLit));
  k.glow(Offset(91 * u, 1.6 * u), 6.5 * u, cyan.withValues(alpha: .26 * wingLit));
  c.restore();
  k.shade(const [Color(0x33030106), Color(0xD9030106)], area: street, stops: const [0, .62]);
  final ripples = Path(), glints = Path();
  final random = Random(9);
  for (var i = 0; i < 22; i++) {
    final glint = i % 3 == 0;
    final y = street.top + street.height * (glint ? .34 : 1) * pow(random.nextDouble(), .8), length = (5 + 14 * random.nextDouble()) * u;
    final x = k.w * (.3 + .7 * random.nextDouble()) - length / 2 + 2.5 * u * k.wave(1 + i % 2, random.nextDouble());
    (glint ? glints : ripples)
      ..moveTo(x, y)
      ..lineTo(x + length, y);
  }
  k.stroke(ripples, const Color(0xCC050209), u * .55);
  k.stroke(glints, Color.lerp(magenta, const Color(0xFFFFFFFF), .45)!.withValues(alpha: .22 + .2 * k.pulse(2)), u * .28);
  k.line(Offset(0, street.top), Offset(k.w, street.top), const Color(0x408A4AD0), u * .3);
}

void _c1GamerNeondaggerFront(_C1 k) {
  final u = k.u;
  const magenta = Color(0xFFFF2BD6), cyan = Color(0xFF2BF0FF);
  // Slivers of the glitch at the card's edges.
  final glitch = _c1GamerGlitch(k);
  if (glitch != null) {
    for (var i = 0; i < 4; i++) {
      final y = k.h * .72 * glitch.nextDouble(), length = (8 + 22 * glitch.nextDouble()) * u, thick = (.4 + .9 * glitch.nextDouble()) * u;
      final x = i.isEven ? 0.0 : k.w - length;
      k.canvas.drawRect(Rect.fromLTWH(x, y, length, thick), k._fill..color = (i % 3 == 0 ? magenta : cyan).withValues(alpha: .75));
      k.canvas.drawRect(Rect.fromLTWH(x + (i.isEven ? 1 : -1) * 2 * u, y + thick, length * .6, thick * .5), k._fill..color = const Color(0xB3FFFFFF));
    }
  }
  // Sparks dropping off the buzzing wing and the blade's point, one after the other.
  for (final (phase, x, y, drift) in const [(.2, 51.5, 5.4, -3.0), (.62, 73.0, 31.4, 2.5), (.86, 60.0, 14.0, 2.0)]) {
    final life = k.loop(1, phase) / .4;
    if (life >= 1) continue;
    Offset where(double f) => Offset((x + drift * f) * u, (y + 44 * f * f) * u);
    final head = where(life), fade = life < .6 ? 1.0 : (1 - life) / .4;
    k.line(where(max(0, life - .09)), head, cyan.withValues(alpha: .55 * fade), u * .5);
    k.glow(head, 3.4 * u, cyan.withValues(alpha: .7 * fade));
    k.sparkle(head, (1.1 + .5 * k.wave(9, phase)) * u * fade, const Color(0xFFFFFFFF), turn: pi / 4);
  }
}

// ---- Tracer fire ----
// A night sky of tracers: red and green rounds rising in bursts from behind a dark ridge just under the banner and
// curving away across it (bright heads, fading dashed tails), a parachute flare drifting down that lights the ridge
// and the haze, and far flashes on the horizon. In front: close tracers streaking past the top corners and
// drifting smoke.

void _c1GamerTracers(_C1 k) {
  final u = k.u, c = k.canvas;
  const red = Color(0xFFFF3B30), green = Color(0xFF52FF7A), warm = Color(0xFFFFB86A);
  Offset p(double x, double y) => Offset(x * u, y * u);

  // The flare: it pops, burns as it drifts down under its canopy, and dies; then the next one.
  final burn = k.loop(1, .06);
  final lit = burn < .05 ? burn / .05 : (burn < .78 ? 1.0 : (burn < .9 ? 1 - (burn - .78) / .12 : 0.0));
  final flicker = lit * (.84 + .16 * k.wave(29, .3) * k.wave(7));
  final flare = p(87 - 27 * burn + 1.6 * sin(6 * pi * burn), 3.6 + 23.4 * burn);

  // The night behind it all, below the person's banner (the banner is its sky): haze on the horizon, lit by the
  // flare.
  k.backdrop(() {
    k.shade(const [Color(0xFF0A1122), Color(0xFF121B33), Color(0xFF262843)], area: Rect.fromLTRB(0, 0, k.w, 45 * u));
    final stars = Path();
    final random = Random(23);
    for (var i = 0; i < 16; i++) {
      stars.addOval(Rect.fromCircle(center: p(100 * random.nextDouble(), 30 * random.nextDouble()), radius: (.18 + .2 * random.nextDouble()) * u));
    }
    k.fill(stars, const Color(0x99DCE6FF));
    if (lit > 0) k.glow(Offset(flare.dx, 40 * u), 36 * u, warm.withValues(alpha: .22 * flicker));
  });
  // Far flashes on the horizon.
  for (final (x, phase) in const [(22.0, .08), (61.0, .43), (93.0, .77)]) {
    final flash = k.loop(2, phase) / .07;
    if (flash < 1) k.glow(p(x, 39.5), 13 * u, Color.fromRGBO(255, 222, 170, .6 * sin(pi * flash)));
  }

  // The tracers: each gun behind the ridge fires a burst, its rounds one behind the other on an arc that bends
  // away and slows as it goes far. Three lengths of tail, each fainter; a round near its end has only the faint ones.
  final under = Path(), heads = Path();
  final tails = [for (var i = 0; i < 6; i++) Path()];
  void dash(Path path, Offset a, Offset b) => path
    ..moveTo(a.dx, a.dy)
    ..lineTo(b.dx, b.dy);
  for (final (i, (x, lean, times, phase, colour)) in const [(24.0, .9, 2, .0, 1), (41.0, 1.0, 1, .32, 0), (57.0, -.5, 2, .23, 1), (76.0, .55, 1, .8, 0), (92.0, -1.0, 2, .48, 0)].indexed) {
    final burst = k.loop(times, phase);
    final random = Random(90 + i);
    for (var round = 0; round < 5; round++) {
      final spread = random.nextDouble() - .5, age = (burst - round * .045) / .42;
      if (age <= 0 || age >= 1) continue;
      final from = p(x, 45), over = from + p(lean * 9, -42), end = from + p(lean * (44 + 5 * spread), -50 + 4 * spread);
      Offset where(double a) {
        final f = 1 - pow(1 - a.clamp(0.0, 1.0), 2).toDouble();
        return from * ((1 - f) * (1 - f)) + over * (2 * f * (1 - f)) + end * (f * f);
      }

      // How far gone: 0 near, 1 at three quarters, 2 at the end (each drops the brightest length left).
      final gone = age < .72 ? 0 : (age < .88 ? 1 : 2);
      for (var length = 0; length + gone < 3; length++) {
        final a = where(age - length * .045), b = where(age - length * .045 - .03);
        dash(tails[colour * 3 + length + gone], a, b);
        if (length + gone == 0) dash(under, a, b);
      }
      if (gone == 0) heads.addOval(Rect.fromCircle(center: where(age), radius: .45 * u));
    }
  }
  k.stroke(under, const Color(0x8005070D), u * 1.7);
  for (final (i, colour) in const [red, green].indexed) {
    k.stroke(tails[i * 3 + 2], colour.withValues(alpha: .3), u * .5);
    k.stroke(tails[i * 3 + 1], colour.withValues(alpha: .62), u * .6);
    k.stroke(tails[i * 3], colour.withValues(alpha: .26), u * 2);
    k.stroke(tails[i * 3], colour, u * .8);
  }
  k.fill(heads, const Color(0xFFFFFFFF));

  // The ridge they come from behind, its crest caught by the flare's light.
  k.backdrop(() {
    final ridge = k.ridgePath(43 * u, 7 * u, 31, sharp: .35, steps: 30);
    c.save();
    c.clipRect(Rect.fromLTRB(0, 30 * u, k.w, 62 * u));
    if (lit > 0) {
      c.save();
      c.clipRect(Rect.fromLTRB(0, 30 * u, k.w, 47 * u));
      c.translate(0, -u * .55);
      c.drawPath(
        ridge,
        Paint()
          ..shader = RadialGradient(
            colors: [warm.withValues(alpha: .95 * flicker), warm.withValues(alpha: 0)],
          ).createShader(Rect.fromCircle(center: Offset(flare.dx, 38 * u), radius: 42 * u)),
      );
      c.restore();
    }
    c.drawPath(ridge, Paint()..shader = _c1GamerBand(k, Offset(0, 35 * u), Offset(0, 62 * u), const [Color(0xFF04070E), Color(0xFF060A14), Color(0x00060A14)], const [0, .46, 1]));
    c.restore();
  });

  // The flare itself: a dark halo so it reads on a light banner, then the burn; its canopy and smoke above it.
  if (lit <= 0) return;
  final sway = sin(6 * pi * burn + 1);
  for (var i = 1; i <= 4; i++) {
    k.glow(flare + p(1.4 * i + sway * i * .5, -3 * i - 1.5), (2.2 + i * .9) * u, Color.fromRGBO(190, 184, 176, .16 * lit * (1 - i / 5)));
  }
  final top = flare + p(1.3 * sway, -8);
  final canopy = Path()
    ..moveTo(top.dx - 3.3 * u, top.dy + 1.8 * u)
    ..quadraticBezierTo(top.dx, top.dy - 2.8 * u, top.dx + 3.3 * u, top.dy + 1.8 * u)
    ..quadraticBezierTo(top.dx, top.dy + .7 * u, top.dx - 3.3 * u, top.dy + 1.8 * u)
    ..close();
  final strings = Path();
  for (final x in const [-3.1, 0.0, 3.1]) {
    strings
      ..moveTo(top.dx + x * u, top.dy + (x == 0 ? 1.2 : 1.8) * u)
      ..lineTo(flare.dx, flare.dy - u);
  }
  k.stroke(strings, Color.fromRGBO(120, 126, 138, .8 * lit), u * .22);
  k.stroke(canopy, Color.fromRGBO(16, 20, 28, lit), u * .8);
  k.fill(canopy, Color.fromRGBO(226, 230, 238, lit));
  k.glow(flare, 11 * u, Color.fromRGBO(48, 22, 6, .55 * lit));
  k.glow(flare, 17 * u, warm.withValues(alpha: .5 * flicker), add: true);
  k.glow(flare, 6 * u, Color.fromRGBO(255, 233, 184, flicker));
  k.sparkle(flare, (2.7 + .8 * k.wave(13)) * u * lit, const Color(0xFFFFFFFF), turn: pi / 4 * k.wave(5), halo: const Color(0xFFFF9A3C));
}

void _c1GamerTracersFront(_C1 k) {
  final u = k.u;
  const red = Color(0xFFFF3B30), green = Color(0xFF52FF7A);
  // Close rounds streaking past the top corners.
  for (final (phase, x0, y0, x1, y1, colour) in const [(.12, -8.0, 31.0, 47.0, -7.0, red), (.47, 108.0, 25.0, 60.0, -7.0, green), (.8, -8.0, 13.0, 30.0, -7.0, red)]) {
    final life = k.loop(1, phase) / .065;
    if (life >= 1) continue;
    Offset where(double f) => Offset(x0 + (x1 - x0) * f, y0 + (y1 - y0) * f) * u;
    final head = where(life), tail = where(max(0, life - .5));
    k.line(tail, head, const Color(0x7305070D), u * 2.6);
    k.line(tail, head, colour.withValues(alpha: .4), u * 2.2);
    k.line(tail, head, colour, u * 1.1);
    k.line(where(max(0, life - .14)), head, const Color(0xFFFFFFFF), u * .5);
  }
  // Smoke drifting across.
  k.each(5, 77, (i, dice, life) {
    final at = Offset(k.w * (-.2 + 1.4 * life), (38 + 34 * dice.nextDouble()) * u + 3 * u * sin(2 * pi * (life + dice.nextDouble())));
    k.glow(at, (9 + 7 * dice.nextDouble()) * u, Color.fromRGBO(170, 178, 196, .075 * sin(pi * life)));
  });
}

// ---- Marksman ----
// A steel plate rack on a range at dusk: over the banner a rail on two trestles with five round steel plates that
// are hit one after another (a flash, sparks, the ring of it spreading as the plate swings back), then all tip up
// again, and two range flags stirring in the wind. Below the banner the far berm against the last light, and a row
// of rifle rounds standing in the bottom corner. In front: the sparks coming off the plates and a thin wisp of smoke.

/// When plate [i] of the rack is hit (in loops), and how far up it stands at [t]: 1 up, 0 knocked flat.
double _c1GamerPlate(int i, double t) {
  final age = t - (.06 + i * .11);
  if (age < 0 || t >= .84) return 1;
  if (t >= .72) {
    // The reset bar tips them all up again, a little too far, then back.
    final rise = (t - .72) / .12;
    return rise < .7 ? 1.1 * (1 - pow(1 - rise / .7, 2).toDouble()) : 1.1 - .1 * (rise - .7) / .3;
  }
  if (age < .05) return 1 - pow(age / .05, 2).toDouble();
  // Flat, with one small bounce off the stop.
  return age < .1 ? .16 * sin(pi * (age - .05) / .05) : 0;
}

void _c1GamerMarksman(_C1 k) {
  final u = k.u, c = k.canvas, h = k.h, t = k.t;
  const outline = Color(0xFF0B0C10);
  Offset p(double x, double y) => Offset(x * u, y * u);

  // The range, below the person's banner (the banner is its sky): the last light on the horizon and the far berm.
  k.backdrop(() {
    k.shade(const [Color(0xFF221A3A), Color(0xFF55304F), Color(0xFFD06C3C)], area: Rect.fromLTRB(0, 0, k.w, 38 * u), stops: const [0, .62, 1]);
    final berm = k.ridgePath(39 * u, 4.8 * u, 12, steps: 22);
    c.save();
    c.clipRect(Rect.fromLTRB(0, 30 * u, k.w, 60 * u));
    c.save();
    c.clipRect(Rect.fromLTRB(0, 30 * u, k.w, 44 * u));
    c.translate(0, -u * .4);
    k.fill(berm, const Color(0xFFB86A4A));
    c.restore();
    c.drawPath(berm, Paint()..shader = _c1GamerBand(k, Offset(0, 34 * u), Offset(0, 60 * u), const [Color(0xFF3A2946), Color(0xFF1E162E), Color(0x001E162E)], const [0, .4, 1]));
    c.restore();
  });

  // The flags: a pennant on a pole, and a smaller one further off.
  for (final (x, top, foot, length, tall, colour, phase) in const [(36.4, 20.5, 37.0, 3.8, 1.5, Color(0xFFE8B23A), .4), (40.2, 7.6, 38.5, 6.2, 2.3, Color(0xFFE8502A), .0)]) {
    k.line(p(x, top - .8), p(x, foot), outline, u * .75);
    k.line(p(x, top - .8), p(x, foot), const Color(0xFF8A93A3), u * .3);
    final upper = <Offset>[], lower = <Offset>[];
    for (var i = 0; i <= 6; i++) {
      final along = i / 6, gust = 1 + .5 * k.wave(1, phase);
      final lift = (sin(2 * pi * (t * 3 + phase - along * .9)) * .22 * gust + .35) * tall * along;
      upper.add(p(x + length * along, top + lift));
      lower.add(p(x + length * along, top + lift + tall * 2 * (1 - along * .92)));
    }
    final pennant = Path()..addPolygon([...upper, ...lower.reversed], true);
    k.stroke(pennant, outline, u * .7);
    k.fill(pennant, colour);
  }

  // The rack: a rail on two trestles standing on the berm.
  final rail = Rect.fromLTRB(44.6 * u, 24.6 * u, 95.6 * u, 26.4 * u);
  final legs = Path();
  for (final x in const [47.0, 93.2]) {
    legs
      ..moveTo(x * u, rail.center.dy)
      ..lineTo((x - 2.7) * u, 38.4 * u)
      ..moveTo(x * u, rail.center.dy)
      ..lineTo((x + 2.7) * u, 38.4 * u)
      ..moveTo((x - 1.5) * u, 32.2 * u)
      ..lineTo((x + 1.5) * u, 32.2 * u);
  }
  k.stroke(legs, outline, u * 1.6);
  k.stroke(legs, const Color(0xFF5B6270), u * .8);

  // The plates on their hinges behind it: each stands until it's hit, swings back flat, and waits for the reset.
  for (var i = 0; i < 5; i++) {
    final x = (51.6 + i * 9.4) * u, up = _c1GamerPlate(i, t), r = 4.1 * u;
    final age = t - (.06 + i * .11), hinge = rail.top, tall = max(up, .17);
    final middle = Offset(x, hinge - (1.3 * u + r) * up);
    k.line(Offset(x, hinge), Offset(x, hinge - 1.5 * u * up), outline, u * 1.1);
    final face = Rect.fromCenter(center: middle, width: r * 2, height: r * 2 * tall);
    c.drawOval(face.inflate(u * .45), k._fill..color = outline);
    c.drawOval(face, k._fill..color = Color.lerp(const Color(0xFF8A919E), const Color(0xFFDADFE6), up.clamp(0.0, 1.0))!);
    if (up > .3) {
      // Lit from the upper left; old hits in its paint, and this loop's.
      c.drawOval(Rect.fromCenter(center: middle - Offset(r * .22, r * .26 * tall), width: r * 1.2, height: r * 1.15 * tall), k._fill..color = const Color(0x59FFFFFF));
      final marks = Path();
      final random = Random(40 + i);
      for (var m = 0; m < 3; m++) {
        final at = Offset.fromDirection(2 * pi * random.nextDouble(), r * (.25 + .5 * random.nextDouble()));
        marks.addOval(Rect.fromCircle(center: middle + Offset(at.dx, at.dy * tall), radius: u * (.4 + .3 * random.nextDouble())));
      }
      k.fill(marks, const Color(0x8C3C424C));
    }
    if (age <= 0) continue;
    // The hit: a flash on the plate, and its ring spreading.
    final at = Offset(x, hinge - 1.3 * u - r);
    if (age < .035) {
      final flash = 1 - age / .035;
      k.glow(at, 10 * u * flash, Color.fromRGBO(255, 190, 96, .8 * flash));
      k.sparkle(at, 5.4 * u * flash, const Color(0xFFFFFFFF), turn: i * .7, halo: const Color(0xFFFF9A3C));
    }
    for (final (delay, reach) in const [(.0, 9.0), (.03, 6.5)]) {
      k.shockwave(at, r * .8, r + reach * u, (age - delay) / .13, const Color(0xD9FFE2B0), thick: u * .7);
    }
  }
  // The rail in front of their hinges.
  c.drawRect(rail.inflate(u * .4), k._fill..color = outline);
  c.drawRect(rail, k._fill..color = const Color(0xFF4A505C));
  k.line(rail.topLeft + Offset(u * .4, u * .35), rail.topRight + Offset(-u * .4, u * .35), const Color(0xFFAEB8C8), u * .3);

  // Rifle rounds standing in the bottom corner, a glint passing along the row.
  final brass = Path(), bullets = Path(), rims = Path();
  for (var i = 0; i < 6; i++) {
    final x = (80.6 + i * 2.9) * u, foot = h - 2.4 * u, shoulder = foot - (4 + (i % 3) * .25) * u;
    brass.addRect(Rect.fromLTRB(x - .95 * u, shoulder, x + .95 * u, foot));
    bullets
      ..moveTo(x - .95 * u, shoulder)
      ..lineTo(x - .6 * u, shoulder - .9 * u)
      ..quadraticBezierTo(x - .55 * u, shoulder - 2.6 * u, x, shoulder - 3.1 * u)
      ..quadraticBezierTo(x + .55 * u, shoulder - 2.6 * u, x + .6 * u, shoulder - .9 * u)
      ..lineTo(x + .95 * u, shoulder)
      ..close();
    rims
      ..moveTo(x - 1.1 * u, foot)
      ..lineTo(x + 1.1 * u, foot);
    final glint = pow(k.pulse(2, -i / 9), 6).toDouble();
    k.line(Offset(x - .4 * u, shoulder + .5 * u), Offset(x - .4 * u, foot - .6 * u), Color.fromRGBO(255, 236, 190, .12 + .5 * glint), u * .3);
  }
  k.stroke(brass, outline, u * .5);
  k.stroke(bullets, outline, u * .5);
  k.fill(brass, const Color(0xFF7E6630));
  k.fill(bullets, const Color(0xFF8C5232));
  k.stroke(rims, const Color(0xFF4E3F1E), u * .5);
}

void _c1GamerMarksmanFront(_C1 k) {
  final u = k.u, h = k.h, t = k.t;
  // The sparks off each plate as it's hit, falling in front of the card.
  final hot = Path(), cooling = Path();
  for (var i = 0; i < 5; i++) {
    final life = (t - (.06 + i * .11)) / .15;
    if (life <= 0 || life >= 1) continue;
    final from = Offset((51.6 + i * 9.4) * u, 19.2 * u);
    final random = Random(60 + i);
    for (var spark = 0; spark < 7; spark++) {
      final v = Offset.fromDirection(-pi * (.08 + .84 * random.nextDouble()), (12 + 22 * random.nextDouble()) * u);
      Offset where(double f) => from + v * f + Offset(0, 30 * u * f * f);
      final a = where(life), b = where(max(0, life - .09));
      (life < .5 ? hot : cooling)
        ..moveTo(a.dx, a.dy)
        ..lineTo(b.dx, b.dy);
    }
  }
  k.stroke(hot, const Color(0x99301606), u * .9);
  k.stroke(hot, const Color(0xFFFFD27A), u * .45);
  k.stroke(cooling, const Color(0x99FF8A32), u * .4);
  // A thin wisp of smoke rising along the right edge.
  final wisp = Path();
  for (var i = 0; i <= 16; i++) {
    final y = h - 12 * u - i * 3 * u, x = 94 * u + (.5 + i * .2) * u * sin(2 * pi * (t * 2 - i * .11));
    i == 0 ? wisp.moveTo(x, y) : wisp.lineTo(x, y);
  }
  k.canvas.drawPath(
    wisp,
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..strokeWidth = u * .7
      ..shader = _c1GamerBand(k, Offset(0, h - 60 * u), Offset(0, h - 12 * u), const [Color(0x00C8CCD6), Color(0x38C8CCD6), Color(0x00C8CCD6)], const [0, .7, 1]),
  );
}

// ---- Night camo ----
// A rifle's paint job: three coats of big clean-cut camouflage shapes in deep greens, slate and black sliding
// slowly over each other below the banner, the paint worn through to scratched steel along the card's edges, and a
// soft sheen crossing. Over the banner only a painted steel tag: a stencilled unit mark, chevrons and number, worn.
// In front: dust and a line of light.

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

/// The camouflage coats, each sliding its own way: over the whole card, or [big] times the size round [middle].
void _c1GamerCoats(_C1 k, {Offset? middle, double big = 1}) {
  final u = k.u, c = k.canvas, h = middle == null ? k.h : k.w * .5 * big;
  for (final (seed, count, color, drift, phase, size) in const [(3, 7, Color(0xFF2B3D2D), 5.0, .0, 1.0), (8, 6, Color(0xFF44583C), 6.0, .2, .55), (11, 6, Color(0xFF2B3840), 7.0, .37, 1.0), (27, 6, Color(0xFF090D0B), 8.0, .7, 1.0)]) {
    if (middle != null && seed == 3) continue;
    final shapes = Path();
    final random = Random(seed);
    final slide = Offset(drift * u * k.wave(1, phase), drift * .6 * u * k.wave(1, phase + .25)) * big;
    final corner = middle == null ? Offset.zero : middle - Offset(k.w * big / 2, h / 2);
    final shown = middle == null ? count : 3;
    for (var i = 0; i < shown; i++) {
      final at = Offset(k.w * big * ((i * .41 + .25 * random.nextDouble() + phase) % 1.1 - .05), h * (i + random.nextDouble()) / shown);
      _c1GamerBlob(shapes, corner + at + slide, (11 + 9 * random.nextDouble()) * u * size * big, random);
    }
    // The upper coats' thickness: a lit lip on their upper edge.
    if (seed > 10 && middle == null) {
      c.save();
      c.translate(-u * .3, -u * .35);
      k.fill(shapes, Color.lerp(color, const Color(0xFF9FB4A6), .22)!);
      c.restore();
    }
    k.fill(shapes, color);
  }
}

void _c1GamerCamo(_C1 k) {
  final u = k.u, c = k.canvas, h = k.h;
  const paint = Color(0xFFC3CFB2);
  final sweep = k.loop(1);
  // The paint job is the card's own: it stays below the person's banner.
  k.backdrop(() {
    c.drawRect(k.rect, k._fill..color = const Color(0xFF16201A));
    _c1GamerCoats(k);
    // Darker under the words.
    k.shade(const [Color(0x00050806), Color(0x80050806)], area: Rect.fromLTRB(0, 36 * u, k.w, h));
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
    k.fill(steel, const Color(0xFF687278));
    _c1GamerSheen(k, sweep, .3, const Color(0x8CFFFFFF), on: steel);
    for (var i = 0; i < 26; i++) {
      final from = _c1GamerEdge(k, wear, 3), length = (4 + 13 * wear.nextDouble() * wear.nextDouble()) * u;
      final way = Offset.fromDirection(.55 + .5 * wear.nextDouble() + (wear.nextBool() ? pi : 0), length);
      scratches
        ..moveTo(from.dx, from.dy)
        ..lineTo(from.dx + way.dx, from.dy + way.dy);
    }
    k.stroke(scratches, const Color(0x8CAEBABF), u * .22);
    // The sheen on the paint.
    _c1GamerSheen(k, sweep, .6, const Color(0x26C8E6D2));
  });

  // The tag over the banner: a steel plate in the same paint, a bolt hole at each end.
  final box = Rect.fromLTRB(49 * u, 4.6 * u, 95.6 * u, 30.4 * u);
  final tag = _c1GamerChamfer(box, 2.4 * u);
  k.fill(_c1GamerChamfer(box.translate(u * .6, u * .9), 2.4 * u), const Color(0x80000000));
  k.fill(tag, const Color(0xFF1B271F));
  c.save();
  c.clipPath(tag);
  _c1GamerCoats(k, middle: box.center, big: .5);
  c.restore();
  _c1GamerSheen(k, sweep + .03, .3, const Color(0x38C8E6D2), on: tag);
  k.stroke(tag, const Color(0xFF7C878C), u * .7);
  k.stroke(_c1GamerChamfer(box.deflate(u * .75), 2 * u), const Color(0xB3070A08), u * .3);

  // Stencils: a unit mark (a spearhead in a broken ring), three chevrons and a number, sprayed on and worn.
  final mark = Offset(82.5 * u, 15.4 * u);
  Offset p(double x, double y) => mark + Offset(x * u, y * u);
  final stencil = Path();
  for (final side in const [-1.0, 1.0]) {
    stencil
      ..moveTo(p(side * 3.4, -4.6).dx, p(0, -4.6).dy)
      ..lineTo(p(side * .45, -4.6).dx, p(0, -4.6).dy)
      ..lineTo(p(side * .45, -2.7).dx, p(0, -2.7).dy)
      ..lineTo(p(side * 3.4, -2.7).dx, p(0, -2.7).dy)
      ..close()
      ..moveTo(p(side * 3.4, -1.9).dx, p(0, -1.9).dy)
      ..lineTo(p(side * .45, -1.9).dx, p(0, -1.9).dy)
      ..lineTo(p(side * .45, 5.1).dx, p(0, 5.1).dy)
      ..lineTo(p(side * 3.4, -.2).dx, p(0, -.2).dy)
      ..close();
  }
  // Chevrons, each in two halves.
  for (var row = 0; row < 3; row++) {
    for (final side in const [-1.0, 1.0]) {
      final x = -21.5 + side * .45, y = -8.4 + row * 3.6;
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
    ..color = paint.withValues(alpha: .9);
  final ring = Path();
  for (var i = 0; i < 4; i++) {
    ring.addArc(Rect.fromCircle(center: mark, radius: 8.2 * u), i * pi / 2 + .12, pi / 2 - .24);
  }
  final number = Path();
  _c1GamerDigits(number, '07-3', p(-29.6, 7.4), 4.4 * u);
  number
    ..moveTo(p(-11, 10.4).dx, p(-11, 10.4).dy)
    ..lineTo(p(-13.6, 10.4).dx, p(-13.6, 10.4).dy)
    ..moveTo(p(-11, 8).dx, p(-11, 8).dy)
    ..lineTo(p(-13.6, 8).dx, p(-13.6, 8).dy);
  k.fill(stencil, paint.withValues(alpha: .9));
  c.drawPath(ring, blunt..strokeWidth = 1.4 * u);
  c.drawPath(number, blunt..strokeWidth = .85 * u);
  // Wear: scratches through the stencils, down to the coat under them.
  final nicks = Path();
  final worn = Random(19);
  for (var i = 0; i < 14; i++) {
    final at = p(-30 + 38 * worn.nextDouble(), -9 + 20 * worn.nextDouble()), way = Offset.fromDirection(-.5 + .5 * worn.nextDouble(), (1.5 + 4.5 * worn.nextDouble()) * u);
    nicks
      ..moveTo(at.dx, at.dy)
      ..lineTo(at.dx + way.dx, at.dy + way.dy);
  }
  k.stroke(nicks, const Color(0xE6182019), u * .4);
  for (final x in [box.left + 3 * u, box.right - 3 * u]) {
    _c1GamerBolt(k, Offset(x, box.bottom - 3 * u), .95 * u, steel: const Color(0xFF59646A), turn: x);
  }
}

void _c1GamerCamoFront(_C1 k) {
  final u = k.u;
  // A line of light on the lacquer, crossing once a loop.
  final life = k.loop(1, .12) / .34;
  if (life < 1) _c1GamerHairline(k, -.1 + 1.2 * life, .6 * u, Color.fromRGBO(226, 244, 232, .5 * sin(pi * life)));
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
  const steps = 22;
  var at = from, heading = angle;
  final stem = stems[depth]..moveTo(from.dx, from.dy);
  final out = wind >= 0 ? -1.0 : 1.0;
  for (var i = 1; i <= steps; i++) {
    final s = i / steps;
    heading += wind * 2 * pi / steps * (.25 + 2.25 * s * s);
    at += Offset(flip * cos(heading), sin(heading)) * (size / steps * (1.55 - 1.3 * s));
    stem.lineTo(at.dx, at.dy);
    if (i % 4 == 2 && i < 17) {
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
    if (depth > 0 && (i == 5 || (i == 10 && depth > 1))) {
      _c1GamerScroll(stems, leaves, buds, at, heading + out * .95, size * .52, -wind * .9, flip, depth - 1);
    }
  }
  leaves.addOval(Rect.fromCircle(center: at, radius: size * .022 + .2));
  buds.add(at);
}

void _c1GamerEngraved(_C1 k) {
  final u = k.u, c = k.canvas, h = k.h;
  const gold = Color(0xFF8E6B22), bright = Color(0xFFFFE9A6);
  // Blued steel (the card's own colour): a deep blue that turns violet where the light is.
  k.shade(const [Color(0x2E3C68B8), Color(0x003C68B8), Color(0x24503E9A), Color(0x99020308)], begin: Alignment.topLeft, end: Alignment.bottomRight, stops: const [0, .45, .75, 1]);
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
  // Along the bottom they keep low and to the right: the card's last words are there.
  _c1GamerScroll(stems, leaves, buds, Offset(-u, h - 1.4 * u), -.1, 25 * u, -1.25 * breath, 1, 1);
  _c1GamerScroll(stems, leaves, buds, Offset(k.w - 1.5 * u, h + 2 * u), -1.32, 50 * u, 1.3 * breath2, -1, 2);
  _c1GamerScroll(stems, leaves, buds, Offset(-u, 2 * u), .2, 46 * u, 1.25 * breath2, 1, 2);
  _c1GamerScroll(stems, leaves, buds, Offset(85.5 * u, 28 * u), .5, 25 * u, -1.25 * breath, 1, 1);
  _c1GamerScroll(stems, leaves, buds, Offset(66.5 * u, 28 * u), .5, 25 * u, -1.25 * breath2, -1, 1);
  // A fine line round the card, cut and inlaid like the rest.
  stems[0].addRRect(RRect.fromRectAndRadius(k.rect.deflate(2.3 * u), Radius.circular(2.4 * u)));
  final sweep = -.3 + 1.6 * k.loop(1);
  final d = Offset(cos(.5), sin(.5)), mid = d * ((k.w * d.dx + h * d.dy) * sweep), half = d * (k.w * .17);
  final shine = Paint()..shader = _c1GamerBand(k, mid - half, mid + half, const [Color(0x00FFE9A6), bright, Color(0x00FFE9A6)]);
  // Every cut has a wall in shadow (up and left of it) and a lit one, then the gold laid in it, then the shine on
  // the gold. The stems share their two walls' strokes: one path, one width.
  final cuts = Path()
    ..addPath(stems[0], Offset.zero)
    ..addPath(stems[1], Offset.zero)
    ..addPath(stems[2], Offset.zero);
  final pen = Paint()
    ..style = PaintingStyle.stroke
    ..strokeJoin = StrokeJoin.bevel;
  for (final (shift, color) in const [(-.3, Color(0xF2010204)), (.3, Color(0x8C5E7CB4))]) {
    c.save();
    c.translate(shift * u, shift * u);
    c.drawPath(
      cuts,
      pen
        ..color = color
        ..strokeWidth = u * .85,
    );
    if (shift < 0) k.fill(leaves, color);
    c.restore();
  }
  // The gold dulls to bronze along the bottom, where the card's last words are, and the shine stops short of it.
  final inlay = _c1GamerBand(k, Offset(0, h - 34 * u), Offset(0, h - 12 * u), const [gold, Color(0xFF4E3C15)]);
  pen.shader = inlay;
  c.drawPath(stems[0], pen..strokeWidth = u * .4);
  c.drawPath(stems[1], pen..strokeWidth = u * .58);
  c.drawPath(stems[2], pen..strokeWidth = u * .84);
  c.drawPath(leaves, Paint()..shader = inlay);
  // The shine, only where its band is.
  final along = Offset(-d.dy, d.dx) * (k.w + h);
  c.save();
  c.clipRect(Rect.fromLTRB(0, 0, k.w, h - 22 * u));
  c.clipPath(Path()..addPolygon([mid - half - along, mid - half + along, mid + half + along, mid + half - along], true), doAntiAlias: false);
  c.drawPath(
    cuts,
    shine
      ..style = PaintingStyle.stroke
      ..strokeJoin = StrokeJoin.bevel
      ..strokeWidth = u * .6,
  );
  c.drawPath(leaves, shine..style = PaintingStyle.fill);
  c.restore();
  // The buds flash as the highlight reaches them.
  for (final bud in buds) {
    final lit = 1 - ((bud - mid).dx * d.dx + (bud - mid).dy * d.dy).abs() / (k.w * .15);
    if (lit > 0 && bud.dy < h - 22 * u) k.sparkle(bud, 2.6 * u * lit, const Color(0xFFFFF6D6), halo: const Color(0xFFFFC850));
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
  k.glow(screen.center, 52 * u, glowing.withValues(alpha: .2));
  k.shade([glowing.withValues(alpha: 0), glowing.withValues(alpha: .1)], area: Rect.fromLTRB(0, desk - 14 * u, k.w, desk));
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
  // The monitor: colours drifting across its screen, turned down low (the card's last words are in front of it).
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
  c.drawRect(picture, Paint()..shader = LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [_c1GamerHue(base + .55, 1, .26), _c1GamerHue(base + .75, 1, .12)]).createShader(picture));
  k.glow(picture.center + Offset(13 * u * k.wave(1), 5 * u * k.wave(2, .2)), 16 * u, second.withValues(alpha: .32));
  k.glow(picture.center + Offset(-12 * u * k.wave(1, .3), -4 * u * k.wave(2)), 12 * u, const Color(0x1FFFFFFF));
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
    c.drawRRect(cup.deflate(u * 1.1), k._fill..color = _c1GamerHue(base + .75, .3 + .2 * k.pulse(2), .9));
  }
}

void _c1GamerRgbroomFront(_C1 k) {
  final u = k.u;
  final base = k.loop(1);
  // A soft sweep of coloured light.
  _c1GamerSheen(k, base, .7, _c1GamerHue(base + .3, .07));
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
  if (life < 1) _c1GamerHairline(k, -.1 + 1.2 * life, .35 * u, Color.fromRGBO(255, 244, 214, .4 * sin(pi * life)));
  // A few specks of gold, close.
  k.each(6, 47, (i, dice, life) {
    final at = _c1GamerEdge(k, dice, 12) + Offset(1.5 * u * sin(2 * pi * (life + dice.nextDouble())), 8 * u * life);
    k.sparkle(at, (.9 + .9 * dice.nextDouble()) * u * sin(pi * life), const Color(0xFFFFE9A6), turn: pi * life, halo: const Color(0xFFFFB830));
  });
}
