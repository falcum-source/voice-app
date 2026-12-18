part of 'card_styles.dart';

// Batch claude-1 (private, see card_upcoming_claude1.dart): fantasy adventure, tabletop and myth.

const _c1QuestStyles = <CardStyle>[
  CardStyle(
    'claude1-legendary-loot',
    'Legendary loot',
    colors: [Color(0xFF2E2210), Color(0xFF1A130C), Color(0xFF0A0705)],
    frame: [Color(0xFFFF8A1E), Color(0xFFFFC53A), Color(0xFFFFF2C0), Color(0xFFFFC53A), Color(0xFFFF8A1E)],
    turning: true,
    glow: true,
    decor: CardDecor.loot,
  ),
  CardStyle('claude1-natural-20', 'Natural 20', colors: [Color(0xFF2A1048), Color(0xFF160A2A), Color(0xFF07040F)], decor: CardDecor.nat20),
  CardStyle('claude1-dungeon-crawl', 'Dungeon crawl', colors: [Color(0xFF2A2420), Color(0xFF17130F), Color(0xFF080605)], decor: CardDecor.dungeon),
  CardStyle('claude1-spellbook', 'Spellbook', colors: [Color(0xFF1A1E4A), Color(0xFF0E1030), Color(0xFF05061A)], decor: CardDecor.spellbook),
  CardStyle('claude1-dragon-hoard', 'Dragon hoard', colors: [Color(0xFF3A1A0A), Color(0xFF1E0E08), Color(0xFF0A0504)], decor: CardDecor.hoard),
  CardStyle('claude1-ronin', 'Ronin', colors: [Color(0xFF2A1012), Color(0xFF170A0C), Color(0xFF0A0506)], decor: CardDecor.ronin),
  CardStyle('claude1-corsair', 'Corsair', colors: [Color(0xFF12304A), Color(0xFF0A1C2E), Color(0xFF040B14)], decor: CardDecor.corsair),
  CardStyle('claude1-phoenix', 'Phoenix', colors: [Color(0xFF3A1206), Color(0xFF1E0A06), Color(0xFF0A0403)], decor: CardDecor.phoenix),
];

const _c1QuestEffects = <CardDecor, _C1Effect>{
  CardDecor.loot: _C1Effect('Legendary loot', _c1QuestLoot, _c1QuestLootFront),
  CardDecor.nat20: _C1Effect('Natural 20', _c1QuestNat20, _c1QuestNat20Front),
  CardDecor.dungeon: _C1Effect('Dungeon crawl', _c1QuestDungeon, _c1QuestDungeonFront),
  CardDecor.spellbook: _C1Effect('Spellbook', _c1QuestSpellbook, _c1QuestSpellbookFront),
  CardDecor.hoard: _C1Effect('Dragon hoard', _c1QuestHoard, _c1QuestHoardFront),
  CardDecor.ronin: _C1Effect('Ronin', _c1QuestRonin, _c1QuestRoninFront),
  CardDecor.corsair: _C1Effect('Corsair', _c1QuestCorsair, _c1QuestCorsairFront),
  CardDecor.phoenix: _C1Effect('Phoenix', _c1QuestPhoenix, _c1QuestPhoenixFront),
};

// ---- Shared by this group ----

/// Fast at first, then settling: 0 to 1.
double _c1QuestEase(double x) {
  final left = 1 - x.clamp(0.0, 1.0);
  return 1 - left * left * left;
}

/// Draws [draw] with the canvas moved to [at], turned by [turn] and stretched by [sx] and [sy].
void _c1QuestAt(_C1 k, Offset at, double turn, void Function() draw, {double sx = 1, double sy = 1}) {
  k.canvas.save();
  k.canvas.translate(at.dx, at.dy);
  if (turn != 0) k.canvas.rotate(turn);
  if (sx != 1 || sy != 1) k.canvas.scale(sx, sy);
  draw();
  k.canvas.restore();
}

/// [path] filled with [colors] from [from] to [to] (a gradient on a shape, not on a rectangle).
void _c1QuestShadeFill(_C1 k, Path path, Offset from, Offset to, List<Color> colors, [List<double>? stops, bool add = false]) => k.canvas.drawPath(
  path,
  Paint()
    ..blendMode = add ? BlendMode.plus : BlendMode.srcOver
    ..shader = _c1QuestLine(from, to, colors, stops),
);

Shader _c1QuestLine(Offset from, Offset to, List<Color> colors, List<double>? stops) {
  final box = Rect.fromLTRB(min(from.dx, to.dx), min(from.dy, to.dy), max(from.dx, to.dx) + .01, max(from.dy, to.dy) + .01);
  Alignment on(Offset p) => Alignment((p.dx - box.left) / box.width * 2 - 1, (p.dy - box.top) / box.height * 2 - 1);
  return LinearGradient(begin: on(from), end: on(to), colors: colors, stops: stops).createShader(box);
}

/// A teardrop flame standing on [base], [height] tall and [width] wide, its tip leaning by [lean] (of its width).
Path _c1QuestFlame(Offset base, double height, double width, double lean) {
  final tip = Offset(base.dx + lean * width, base.dy - height);
  return Path()
    ..moveTo(base.dx, base.dy)
    ..cubicTo(base.dx - width * .95, base.dy - height * .05, base.dx - width * .7, base.dy - height * .55, tip.dx, tip.dy)
    ..cubicTo(base.dx + width * .25 + lean * width * .4, base.dy - height * .55, base.dx + width * .95, base.dy - height * .1, base.dx, base.dy)
    ..close();
}

// ---- Natural 20 ----
// A big twenty-sided die of purple crystal over the banner, rocking so its faces catch the light, its top face
// showing 20. Behind it a golden burst that swells twice a loop, with star sparks flying off. Dice of other shapes
// tumble slowly in the dark round the card. In front: gold sparks rising up the edges and one die tumbling past.

/// A solid for a die: its corners, its flat faces (corner numbers, anticlockwise seen from outside) and, per face,
/// which way is up for a number written on it (a corner and 1, or -1 for away from that corner).
({List<List<double>> v, List<List<int>> f, List<(int, double)> up}) _c1QuestSolid(List<List<double>> v, [List<List<int>>? faces]) {
  List<double> minus(List<double> a, List<double> b) => [a[0] - b[0], a[1] - b[1], a[2] - b[2]];
  List<double> cross(List<double> a, List<double> b) => [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]];
  double dot(List<double> a, List<double> b) => a[0] * b[0] + a[1] * b[1] + a[2] * b[2];
  final f = <List<int>>[];
  if (faces != null) {
    for (final face in faces) {
      final n = cross(minus(v[face[1]], v[face[0]]), minus(v[face[2]], v[face[0]]));
      f.add(dot(n, v[face[0]]) > 0 ? face : face.reversed.toList());
    }
  } else {
    // Every three corners with all the others behind them are a face.
    for (var a = 0; a < v.length; a++) {
      for (var b = a + 1; b < v.length; b++) {
        for (var c = b + 1; c < v.length; c++) {
          final n = cross(minus(v[b], v[a]), minus(v[c], v[a]));
          var front = 0, behind = 0;
          for (final p in v) {
            final side = dot(n, minus(p, v[a]));
            if (side > 1e-6) front++;
            if (side < -1e-6) behind++;
          }
          if (front == 0) f.add([a, b, c]);
          if (behind == 0) f.add([a, c, b]);
        }
      }
    }
  }
  // The faces towards the eye first; a number's top is where the face is highest.
  double mid(List<int> face, int axis) => face.fold(0.0, (sum, i) => sum + v[i][axis]) / face.length;
  f.sort((a, b) => mid(b, 2).compareTo(mid(a, 2)));
  final up = <(int, double)>[];
  for (final face in f) {
    var best = (face[0], 1.0), height = -1e9;
    for (final i in face) {
      for (final sign in const [1.0, -1.0]) {
        final y = (v[i][1] - mid(face, 1)) * sign;
        if (y > height) {
          height = y;
          best = (i, sign);
        }
      }
    }
    up.add(best);
  }
  return (v: v, f: f, up: up);
}

/// [v] turned round the z axis, then x, then y.
List<List<double>> _c1QuestTurn(List<List<double>> v, double ax, double ay, double az) {
  final cx = cos(ax), sx = sin(ax), cy = cos(ay), sy = sin(ay), cz = cos(az), sz = sin(az);
  return [
    for (final p in v)
      () {
        final x1 = p[0] * cz - p[1] * sz, y1 = p[0] * sz + p[1] * cz;
        final y2 = y1 * cx - p[2] * sx, z2 = y1 * sx + p[2] * cx;
        return [x1 * cy + z2 * sy, y2, -x1 * sy + z2 * cy];
      }(),
  ];
}

const _c1QuestPhi = 1.618033988749895;

/// The twenty-sided die, turned so one face looks at the eye with a corner up.
final _c1QuestD20 = _c1QuestSolid(
  _c1QuestTurn(
    _c1QuestTurn(const [
      [0, 1, _c1QuestPhi], [0, -1, _c1QuestPhi], [0, 1, -_c1QuestPhi], [0, -1, -_c1QuestPhi],
      [1, _c1QuestPhi, 0], [-1, _c1QuestPhi, 0], [1, -_c1QuestPhi, 0], [-1, -_c1QuestPhi, 0],
      [_c1QuestPhi, 0, 1], [-_c1QuestPhi, 0, 1], [_c1QuestPhi, 0, -1], [-_c1QuestPhi, 0, -1],
    ], 0, -atan2(_c1QuestPhi, 2 * _c1QuestPhi + 1), 0),
    0,
    0,
    pi / 2,
  ),
);
final _c1QuestD8 = _c1QuestSolid(const [[1, 0, 0], [-1, 0, 0], [0, 1, 0], [0, -1, 0], [0, 0, 1], [0, 0, -1]]);
final _c1QuestD4 = _c1QuestSolid(const [[1, 1, 1], [1, -1, -1], [-1, 1, -1], [-1, -1, 1]]);
final _c1QuestD6 = _c1QuestSolid(
  const [[-1, -1, -1], [1, -1, -1], [1, 1, -1], [-1, 1, -1], [-1, -1, 1], [1, -1, 1], [1, 1, 1], [-1, 1, 1]],
  const [[0, 1, 2, 3], [4, 5, 6, 7], [0, 1, 5, 4], [2, 3, 7, 6], [1, 2, 6, 5], [0, 3, 7, 4]],
);

/// The numbers on the twenty-sided die's faces, the nearest first.
const _c1QuestD20Numbers = ['20', '8', '14', '2', '12', '10', '16', '6', '18', '4', '17', '3', '15', '5', '11', '9', '19', '13', '7', '1'];

/// [number] in hand-drawn figures one high, centred on the origin (to be stroked): what's cut into a die's face.
Path _c1QuestNumber(String number) {
  final path = Path();
  const wide = .6, gap = .2;
  var x = -(number.length * wide + (number.length - 1) * gap) / 2;
  for (final code in number.codeUnits) {
    final y = -.5;
    void move(double dx, double dy) => path.moveTo(x + dx, y + dy);
    void to(double dx, double dy) => path.lineTo(x + dx, y + dy);
    void bend(double ax, double ay, double bx, double by, double cx, double cy) => path.cubicTo(x + ax, y + ay, x + bx, y + by, x + cx, y + cy);
    switch (code - 48) {
      case 0:
        path.addOval(Rect.fromLTRB(x, y, x + wide, y + 1));
      case 1:
        move(.12, .24);
        to(.34, 0);
        to(.34, 1);
      case 2:
        move(.04, .26);
        bend(.04, -.08, .58, -.08, .56, .28);
        bend(.54, .5, .1, .7, .02, 1);
        to(.6, 1);
      case 3:
        move(.04, .14);
        bend(.2, -.08, .6, -.02, .54, .26);
        bend(.5, .44, .3, .47, .22, .47);
        bend(.4, .47, .62, .56, .58, .76);
        bend(.54, 1.06, .1, 1.04, 0, .82);
      case 4:
        move(.46, 1);
        to(.46, 0);
        to(0, .7);
        to(.62, .7);
      case 5:
        move(.54, 0);
        to(.1, 0);
        to(.06, .44);
        bend(.3, .3, .62, .42, .58, .7);
        bend(.54, 1.06, .1, 1.04, 0, .84);
      case 6:
        move(.5, .04);
        bend(.2, .1, .02, .4, .04, .7);
        bend(.06, 1.08, .58, 1.06, .58, .7);
        bend(.58, .36, .1, .36, .05, .66);
      case 7:
        move(.02, 0);
        to(.58, 0);
        to(.24, 1);
      case 8:
        path.addOval(Rect.fromLTRB(x + .08, y, x + .52, y + .46));
        path.addOval(Rect.fromLTRB(x + .02, y + .46, x + .58, y + 1));
      case 9:
        move(.1, .96);
        bend(.4, .9, .58, .6, .56, .3);
        bend(.54, -.08, .02, -.06, .02, .3);
        bend(.02, .64, .5, .64, .55, .34);
    }
    x += wide + gap;
  }
  return path;
}

/// A die: [solid] seen from the front at [c], [r] to its corners, turned by [ax], [ay] and [az]. Its faces are flat,
/// in [tones] from the darkest to the one that faces the light (upper left), with [edge] lines between them.
/// [numbers]: what's written on its faces, in [ink]; [facets] draws a lighter facet inside each face (cut crystal).
/// [spin] turns it round its own upright axis first. Returns its outline.
Path _c1QuestDie(
  _C1 k,
  ({List<List<double>> v, List<List<int>> f, List<(int, double)> up}) solid,
  Offset c,
  double r,
  double ax,
  double ay,
  double az,
  List<Color> tones,
  Color edge,
  double pen, {
  List<String>? numbers,
  Color ink = const Color(0xFFFFFFFF),
  bool facets = false,
  double spin = 0,
}) {
  final p = _c1QuestTurn(spin == 0 ? solid.v : _c1QuestTurn(solid.v, 0, spin, 0), ax, ay, az);
  final first = solid.v[0];
  final scale = r / sqrt(first[0] * first[0] + first[1] * first[1] + first[2] * first[2]);
  final fills = [for (final _ in tones) Path()];
  final lines = Path(), inner = Path(), outline = Path();
  final written = <(int, double, double, double)>[];
  for (var n = 0; n < solid.f.length; n++) {
    final face = solid.f[n];
    final a = p[face[0]], b = p[face[1]], d = p[face[2]];
    final nx = (b[1] - a[1]) * (d[2] - a[2]) - (b[2] - a[2]) * (d[1] - a[1]);
    final ny = (b[2] - a[2]) * (d[0] - a[0]) - (b[0] - a[0]) * (d[2] - a[2]);
    final nz = (b[0] - a[0]) * (d[1] - a[1]) - (b[1] - a[1]) * (d[0] - a[0]);
    if (nz <= 0) continue;
    final length = sqrt(nx * nx + ny * ny + nz * nz);
    final lit = ((-.5 * nx + .68 * ny + .54 * nz) / length * .5 + .5).clamp(0.0, .999);
    final path = fills[(lit * lit * tones.length).floor()];
    var gx = 0.0, gy = 0.0;
    for (final i in face) {
      gx += c.dx + p[i][0] * scale;
      gy += c.dy - p[i][1] * scale;
    }
    gx /= face.length;
    gy /= face.length;
    for (var i = 0; i < face.length; i++) {
      final x = c.dx + p[face[i]][0] * scale, y = c.dy - p[face[i]][1] * scale;
      if (i == 0) {
        path.moveTo(x, y);
        lines.moveTo(x, y);
        if (facets) inner.moveTo(gx + (x - gx) * .66, gy + (y - gy) * .66);
      } else {
        path.lineTo(x, y);
        lines.lineTo(x, y);
        if (facets) inner.lineTo(gx + (x - gx) * .66, gy + (y - gy) * .66);
      }
    }
    path.close();
    lines.close();
    if (facets) inner.close();
    if (numbers != null && nz / length > .34) written.add((n, gx, gy, nz / length));
  }
  for (var i = 0; i < tones.length; i++) {
    k.fill(fills[i], tones[i]);
    outline.addPath(fills[i], Offset.zero);
  }
  if (facets) k.fill(inner, const Color(0x16FFFFFF));
  k.stroke(lines, edge.withValues(alpha: edge.a * .3), pen * 2.6);
  k.stroke(lines, edge, pen);
  if (written.isEmpty) return outline;
  final near = Path(), far = Path();
  for (final (n, gx, gy, facing) in written) {
    final face = solid.f[n];
    final (corner, sign) = solid.up[n];
    var mx = 0.0, my = 0.0, mz = 0.0;
    for (final i in face) {
      mx += p[i][0] / face.length;
      my += p[i][1] / face.length;
      mz += p[i][2] / face.length;
    }
    // Up on this face, and to its right (up crossed with the way it faces: the middle of a face of these solids).
    var ux = (p[corner][0] - mx) * sign, uy = (p[corner][1] - my) * sign, uz = (p[corner][2] - mz) * sign;
    final ul = sqrt(ux * ux + uy * uy + uz * uz), ml = sqrt(mx * mx + my * my + mz * mz);
    ux /= ul;
    uy /= ul;
    uz /= ul;
    final rx = (uy * mz - uz * my) / ml, ry = (uz * mx - ux * mz) / ml;
    final s = r * (n == 0 ? .42 : .3);
    (facing > .8 ? near : far).addPath(_c1QuestNumber(numbers![n]), Offset.zero, matrix4: Matrix4(rx * s, -ry * s, 0, 0, -ux * s, uy * s, 0, 0, 0, 0, 1, 0, gx, gy, 0, 1).storage);
  }
  k.stroke(far, ink.withValues(alpha: .5), pen * 1.5);
  k.stroke(near, const Color(0x99160830), pen * 4.6);
  k.stroke(near, ink, pen * 2.5);
  return outline;
}

const _c1QuestCrystal = [Color(0xFF200C4A), Color(0xFF34167C), Color(0xFF5229B8), Color(0xFF7A49EE), Color(0xFFAE8CFF)];
const _c1QuestDimCrystal = [Color(0xFF160A30), Color(0xFF22104A), Color(0xFF331A6C), Color(0xFF47278E)];

void _c1QuestNat20(_C1 k) {
  final u = k.u;
  const gold = Color(0xFFFFC94A), pale = Color(0xFFFFF1C2);
  final die = Offset(71 * u, 18.5 * u), r = 14.5 * u;
  // The dark behind the die, so the banner's own colour doesn't wash it out.
  k.shade(const [Color(0xF01A0A36), Color(0xD01A0A36), Color(0x001A0A36)], area: Rect.fromLTRB(0, 0, k.w, 52 * u), stops: const [0, .62, 1]);
  k.glow(die, r * 4.4, const Color(0x808A3CFF));

  // Dice of other shapes tumbling far off, dim so the words stay clear.
  for (final (n, x, y, size, phase) in const [(0, 13.0, 9.0, 5.0, .0), (1, 43.0, 7.0, 4.2, .3), (2, 95.0, 42.0, 4.6, .55), (1, 6.0, 64.0, 5.4, .7), (0, 93.0, 78.0, 6.0, .15), (2, 10.0, 100.0, 5.0, .4)]) {
    if (y * u > k.h + size * u) continue;
    final at = Offset(x * u + 1.5 * u * k.wave(1, phase), y * u + 2.5 * u * k.wave(1, phase + .25));
    final solid = [_c1QuestD6, _c1QuestD8, _c1QuestD4][n];
    final turn = 2 * pi * k.loop(1, phase);
    _c1QuestDie(k, solid, at, size * u, turn, turn + phase * 6, phase * 4, _c1QuestDimCrystal, const Color(0x8C9A78E0), u * .3);
  }
  // Two bigger ones turning in the bottom corners.
  _c1QuestDie(k, _c1QuestD6, Offset(8 * u, k.h - 6 * u + u * k.wave(1)), 10 * u, 2 * pi * k.loop(1) + .6, 2 * pi * k.loop(1, .2), .3, _c1QuestDimCrystal, const Color(0xA0A888F0), u * .4);
  _c1QuestDie(k, _c1QuestD8, Offset(91 * u, k.h - 5 * u + u * k.wave(1, .5)), 10 * u, -2 * pi * k.loop(1, .4), 2 * pi * k.loop(1, .1), .5, _c1QuestDimCrystal, const Color(0xA0A888F0), u * .4);
  k.shade(const [Color(0x00FFB030), Color(0x30FFB030)], area: Rect.fromLTRB(0, k.h - 30 * u, k.w, k.h));

  // The critical hit: a burst of gold that swells twice a loop.
  final beat = k.loop(2);
  final swell = beat < .18 ? _c1QuestEase(beat / .18) : pow(1 - (beat - .18) / .82, 1.6).toDouble();
  k.glow(die, r * (2.6 + .9 * swell), gold.withValues(alpha: .45 + .3 * swell));
  k.speedLines(die, r * 1.2, r * (2.7 + .6 * swell), 30, 9, pale.withValues(alpha: .16 + .2 * swell), spin: .22 * k.wave(1), thick: 1.4);
  k.fill(_C1.starPath(die, r * (1.85 + .45 * swell), points: 12, inner: .52, turn: 2 * pi * k.loop(1) / 12), const Color(0xFFB8720C).withValues(alpha: .8));
  k.fill(_C1.starPath(die, r * (1.56 + .38 * swell), points: 12, inner: .56, turn: 2 * pi * k.loop(1) / 12 + pi / 12), gold.withValues(alpha: .92));
  k.fill(_C1.starPath(die, r * (1.3 + .3 * swell), points: 8, inner: .6, turn: -2 * pi * k.loop(1) / 8), pale);
  k.shockwave(die, r * 1.1, r * 3, beat, pale.withValues(alpha: .8), thick: u * 1.2);
  // Star sparks thrown out by it.
  k.each(11, 20, (i, dice, life) {
    final a = dice.nextDouble() * 2 * pi, far = r * (1.3 + 2.4 * _c1QuestEase(life));
    final at = die + Offset.fromDirection(a, far) + Offset(0, 5 * u * life * life);
    final size = (1.2 + 1.6 * dice.nextDouble()) * u * sin(pi * life);
    if (i % 3 == 0) {
      k.fill(_C1.starPath(at, size * 1.2, turn: 2 * pi * life), gold);
    } else {
      k.sparkle(at, size * 1.4, pale, turn: life * 3, halo: gold);
    }
  }, speed: 2);

  // The die itself, rocking.
  final outline = _c1QuestDie(
    k,
    _c1QuestD20,
    die,
    r,
    .2 * k.wave(1),
    .26 * k.wave(1, .25),
    .07 * k.wave(2, .1),
    _c1QuestCrystal,
    const Color(0xFFEBDDFF),
    u * .42,
    numbers: _c1QuestD20Numbers,
    ink: const Color(0xFFFFEFB8),
    facets: true,
  );
  // A gleam crossing its faces, and a glint on a corner.
  k.canvas.save();
  k.canvas.clipPath(outline);
  final sweep = k.loop(1, .3) * 3 - 1;
  final gleam = Path()
    ..moveTo(die.dx + r * (sweep * 2 - .25), die.dy - r * 1.2)
    ..lineTo(die.dx + r * (sweep * 2 + .1), die.dy - r * 1.2)
    ..lineTo(die.dx + r * (sweep * 2 - .5), die.dy + r * 1.2)
    ..lineTo(die.dx + r * (sweep * 2 - .85), die.dy + r * 1.2)
    ..close();
  k.fill(gleam, const Color(0x38FFFFFF));
  k.canvas.restore();
  k.sparkle(die + Offset(-r * .52, -r * .62), r * (.2 + .16 * k.pulse(3)), const Color(0xFFFFFFFF), turn: .3 * k.wave(1), halo: const Color(0xFFC8A8FF));
  k.sparkle(die + Offset(r * .7, -r * .2), r * .14 * k.pulse(2, .4), const Color(0xFFFFFFFF), halo: gold);
  // Dust of stars in the dark.
  k.each(12, 3, (i, dice, life) {
    final at = Offset(k.w * dice.nextDouble(), k.h * dice.nextDouble());
    k.fill(_C1.sparklePath(at, (.5 + .9 * dice.nextDouble()) * u * sin(pi * life)), const Color(0x99D8C4FF));
  });
}

void _c1QuestNat20Front(_C1 k) {
  final u = k.u;
  const gold = Color(0xFFFFC94A), pale = Color(0xFFFFF1C2);
  // Gold sparks rising up the edges.
  k.each(13, 44, (i, dice, life) {
    final inset = (2 + 11 * dice.nextDouble() * dice.nextDouble()) * u;
    final x = (i.isEven ? inset : k.w - inset) + 2 * u * sin(2 * pi * (life * 2 + i * .3));
    final at = Offset(x, k.h * (1.04 - 1.1 * life));
    final size = (.7 + 1.1 * dice.nextDouble()) * u * sin(pi * life);
    if (i % 4 == 0) {
      k.sparkle(at, size * 1.8, pale, turn: life * 4, halo: gold);
    } else {
      k.disc(at, size * .55, gold.withValues(alpha: .9 * sin(pi * life)));
    }
  });
  // One amber die tumbling past, close to the eye.
  final life = k.loop(1, .45);
  if (life < .5) {
    final f = life / .5;
    final at = Offset(k.w * (1.12 - 1.24 * f), k.h * .72 - 30 * u * sin(pi * f) + 14 * u * f);
    _c1QuestDie(k, _c1QuestD8, at, 6.5 * u, 2 * pi * f * 2, 2 * pi * f * 3, f * 5, const [Color(0xFF7A3A08), Color(0xFFB8620C), Color(0xFFE89A1C), Color(0xFFFFD25A)], pale, u * .35);
    k.sparkle(at + Offset(-2.5 * u, -3 * u), 1.6 * u * sin(pi * f), const Color(0xFFFFFFFF));
  }
}

// ---- Dungeon crawl ----
// A torchlit wall of stone blocks over the banner with an arched doorway leading off into the dark, where eyes
// blink; a torch each side with cel flames whose light moves over the stones; chains and cobwebs in the corners; and
// in the bottom corner a parchment map on which a dotted path is being drawn. In front: embers and dust from the
// torches, and a moth circling one of them.

/// A wall torch at [at] (where its flame stands), leaning by [lean]: an iron bracket, a wooden shaft, a cup.
void _c1QuestTorch(_C1 k, Offset at, double lean, int n) {
  final u = k.u;
  _c1QuestAt(k, at, lean, () {
    // The bracket on the wall and the shaft.
    k.line(Offset(-lean * 14 * u, 9 * u), Offset(0, 5.5 * u), const Color(0xFF14100E), 1.5 * u);
    k.fill(
      Path()
        ..moveTo(-1.1 * u, 1.2 * u)
        ..lineTo(1.1 * u, 1.2 * u)
        ..lineTo(.55 * u, 10.5 * u)
        ..lineTo(-.55 * u, 10.5 * u)
        ..close(),
      const Color(0xFF4A2C16),
    );
    k.line(Offset(-.4 * u, 2 * u), Offset(-.15 * u, 10 * u), const Color(0xFF7A4C26), .4 * u);
    // The cup: iron with a lit rim.
    k.fill(
      Path()
        ..moveTo(-2.3 * u, -.4 * u)
        ..lineTo(2.3 * u, -.4 * u)
        ..lineTo(1.3 * u, 2.2 * u)
        ..lineTo(-1.3 * u, 2.2 * u)
        ..close(),
      const Color(0xFF1E1916),
    );
    k.line(Offset(-2.3 * u, -.4 * u), Offset(2.3 * u, -.4 * u), const Color(0xFFFFB060), .45 * u);
    k.line(Offset(-1.1 * u, 5.4 * u), Offset(1.1 * u, 5.4 * u), const Color(0xFF14100E), 1.1 * u);
  });
  // The flame: three bands, licking and leaning.
  final lick = .86 + .1 * k.wave(7, n * .37) + .06 * k.wave(11, n * .61), sway = .5 * k.wave(5, n * .23) + .3 * k.wave(9, n * .5);
  final base = at + Offset(0, -.2 * u);
  k.fill(_c1QuestFlame(base, 9.5 * u * lick, 3.5 * u, sway), const Color(0xFFE2451A));
  k.fill(_c1QuestFlame(base, 7 * u * lick, 2.6 * u, sway * .8), const Color(0xFFFF9A1E));
  k.fill(_c1QuestFlame(base, 4.2 * u * lick, 1.6 * u, sway * .6), const Color(0xFFFFE27A));
  k.fill(_c1QuestFlame(base, 2.2 * u * lick, .8 * u, sway * .4), const Color(0xFFFFFBE6));
  // A lick that has come loose.
  final loose = k.loop(3, n * .4);
  k.fill(_c1QuestFlame(base + Offset(sway * 2 * u, -(8 + 6 * loose) * u), 3 * u * (1 - loose), 1.1 * u * (1 - loose), sway), const Color(0xFFFF9A1E));
}

/// A chain hanging from [top], [links] long, swung by [swing]; a ring at its end.
void _c1QuestChain(_C1 k, Offset top, int links, double swing) {
  final u = k.u;
  _c1QuestAt(k, top, swing, () {
    final rings = Path(), bars = Path();
    for (var i = 0; i < links; i++) {
      final y = (i * 2.3 + 1.2) * u;
      if (i.isEven) {
        rings.addOval(Rect.fromCenter(center: Offset(0, y), width: 1.9 * u, height: 3.1 * u));
      } else {
        bars
          ..moveTo(0, y - 1.3 * u)
          ..lineTo(0, y + 1.3 * u);
      }
    }
    final end = Offset(0, (links * 2.3 + 1.6) * u);
    rings.addOval(Rect.fromCircle(center: end, radius: 2.2 * u));
    k.stroke(rings, const Color(0xFF0E0C0B), 1.3 * u);
    k.stroke(bars, const Color(0xFF0E0C0B), 1.5 * u);
    k.stroke(rings, const Color(0xFF6E665E), .7 * u);
    k.stroke(bars, const Color(0xFF8A8076), .8 * u);
  });
}

/// A cobweb in a corner at [corner], spreading [reach] over the quarter turn from [from].
Path _c1QuestWeb(Offset corner, double reach, double from) {
  final path = Path();
  const spokes = 5;
  for (var i = 0; i <= spokes; i++) {
    final to = corner + Offset.fromDirection(from + pi / 2 * i / spokes, reach * (i.isEven ? 1 : .86));
    path
      ..moveTo(corner.dx, corner.dy)
      ..lineTo(to.dx, to.dy);
  }
  for (var ring = 1; ring <= 4; ring++) {
    final r = reach * ring / 4.4;
    for (var i = 0; i < spokes; i++) {
      final a = corner + Offset.fromDirection(from + pi / 2 * i / spokes, r), b = corner + Offset.fromDirection(from + pi / 2 * (i + 1) / spokes, r);
      final sag = corner + Offset.fromDirection(from + pi / 2 * (i + .5) / spokes, r * .8);
      path
        ..moveTo(a.dx, a.dy)
        ..quadraticBezierTo(sag.dx, sag.dy, b.dx, b.dy);
    }
  }
  return path;
}

/// An arch [half] wide each side of [x], round from [spring] up, its sides going down to [foot].
Path _c1QuestArch(double x, double half, double spring, double foot) => Path()
  ..moveTo(x - half, foot)
  ..lineTo(x - half, spring)
  ..arcToPoint(Offset(x + half, spring), radius: Radius.circular(half))
  ..lineTo(x + half, foot)
  ..close();

void _c1QuestDungeon(_C1 k) {
  final u = k.u;
  const mortar = Color(0xFF16120F);
  final wallEnd = min(66 * u, k.h);
  // The wall: courses of stone blocks in three tones, a lighter line along the top of each.
  k.canvas.drawRect(Rect.fromLTRB(0, 0, k.w, wallEnd), k._fill..color = mortar);
  final random = Random(8);
  final stones = [Path(), Path(), Path()], lips = Path(), cracks = Path();
  const course = 6.3;
  for (var row = 0; row * course * u < wallEnd; row++) {
    var x = -(random.nextDouble() * 8 + 2) * u;
    final y = row * course * u;
    while (x < k.w) {
      final wide = (9 + 6 * random.nextDouble()) * u;
      final block = Rect.fromLTRB(x + .35 * u, y + .35 * u, x + wide - .35 * u, y + course * u - .35 * u);
      stones[random.nextInt(3)].addRRect(RRect.fromRectAndRadius(block, Radius.circular(.7 * u)));
      lips
        ..moveTo(block.left + u, block.top + .5 * u)
        ..lineTo(block.right - u, block.top + .5 * u);
      if (random.nextInt(5) == 0) {
        final from = Offset(block.left + wide * (.3 + .4 * random.nextDouble()), block.top);
        cracks
          ..moveTo(from.dx, from.dy)
          ..lineTo(from.dx + u, from.dy + 2 * u)
          ..lineTo(from.dx - .4 * u, from.dy + 3.4 * u)
          ..lineTo(from.dx + .8 * u, from.dy + 5.2 * u);
      }
      x += wide;
    }
  }
  k.fill(stones[0], const Color(0xFF4A3F36));
  k.fill(stones[1], const Color(0xFF3D332C));
  k.fill(stones[2], const Color(0xFF322A25));
  k.stroke(lips, const Color(0x2EFFE2B8), .35 * u);
  k.stroke(cracks, const Color(0xB0120E0C), .35 * u);

  // The torches' light on the stones: it moves as the flames do.
  final left = Offset(41 * u, 15 * u), right = Offset(87 * u, 15 * u);
  for (final (at, n) in [(left, 0), (right, 1)]) {
    final flick = .5 * k.wave(7, n * .37) + .3 * k.wave(11, n * .61) + .2 * k.wave(5, n * .2);
    final from = at + Offset(1.2 * u * k.wave(5, n * .23), -3 * u);
    k.glow(from, (30 + 3 * flick) * u, Color.fromRGBO(255, 138, 48, .34 + .07 * flick), add: true);
    k.glow(from, (13 + 2 * flick) * u, Color.fromRGBO(255, 190, 90, .4 + .08 * flick), add: true);
  }
  // Cobwebs in the top corners.
  k.stroke(_c1QuestWeb(Offset(k.w, 0), 15 * u, pi / 2), const Color(0x5CEDE6D8), .28 * u);
  k.stroke(_c1QuestWeb(Offset.zero, 11 * u, 0), const Color(0x4CEDE6D8), .28 * u);

  // The doorway: the passage beyond it getting smaller and darker.
  final door = 63.5 * u, half = 12.5 * u, spring = 19.5 * u, foot = wallEnd;
  final away = Offset(door + 1.5 * u * k.wave(1), 31 * u);
  k.fill(_c1QuestArch(door, half, spring, foot), const Color(0xFF211A15));
  for (final (scale, color) in const [(.8, Color(0xFF17120F)), (.6, Color(0xFF0F0C0A)), (.42, Color(0xFF080606)), (.27, Color(0xFF030202))]) {
    final x = away.dx + (door - away.dx) * scale, top = away.dy + (spring - away.dy) * scale;
    k.fill(_c1QuestArch(x, half * scale, top, away.dy + (56 * u - away.dy) * scale), color);
    k.stroke(
      Path()
        ..moveTo(x - half * scale, away.dy + (56 * u - away.dy) * scale)
        ..lineTo(x - half * scale, top)
        ..arcToPoint(Offset(x + half * scale, top), radius: Radius.circular(half * scale)),
      Color.fromRGBO(255, 150, 70, .16 * scale),
      .3 * u,
    );
  }
  // The floor of the passage, darker the further in.
  k.fill(
    Path()
      ..moveTo(door - half, foot)
      ..lineTo(door - half, 52 * u)
      ..lineTo(away.dx - half * .27, away.dy + 6.6 * u)
      ..lineTo(away.dx + half * .27, away.dy + 6.6 * u)
      ..lineTo(door + half, 52 * u)
      ..lineTo(door + half, foot)
      ..close(),
    const Color(0xA0060504),
  );
  // Eyes in the dark: they look about and blink.
  for (final (dx, dy, size, phase, color) in const [(-1.6, -.5, 1.5, .0, Color(0xFFFFD24A)), (4.6, 4.8, .85, .37, Color(0xFFFF5A3A)), (-5.6, 7.2, .65, .71, Color(0xFFB8FF6A))]) {
    final life = k.loop(1, phase);
    final open = ((life - .5).abs() / .035).clamp(0.0, 1.0) * ((life - .12).abs() / .03).clamp(0.0, 1.0);
    final c = away + Offset((dx + .5 * k.wave(1, phase)) * u, dy * u);
    for (final side in const [-1.0, 1.0]) {
      final eye = c + Offset(side * 1.35 * size * u, 0);
      k.glow(eye, 2.6 * size * u, color.withValues(alpha: .45 * open));
      final shape = Path()
        ..moveTo(eye.dx - size * u, eye.dy + side * .25 * size * u)
        ..quadraticBezierTo(eye.dx, eye.dy - 1.1 * size * u * open, eye.dx + size * u, eye.dy - side * .25 * size * u)
        ..quadraticBezierTo(eye.dx, eye.dy + .7 * size * u * open, eye.dx - size * u, eye.dy + side * .25 * size * u);
      k.fill(shape, color);
      k.canvas.drawOval(Rect.fromCenter(center: eye, width: .36 * size * u, height: 1.2 * size * u * open), k._fill..color = const Color(0xFF050303));
    }
  }
  // The arch's stones, lit on their inner edge.
  final ring = Path.combine(PathOperation.difference, _c1QuestArch(door, half + 4.6 * u, spring, foot), _c1QuestArch(door, half, spring, foot + u));
  k.fill(ring, const Color(0xFF5C4E42));
  final joints = Path();
  for (var i = 0; i <= 10; i++) {
    final a = pi + pi * i / 10;
    final from = Offset(door, spring) + Offset.fromDirection(a, half), to = Offset(door, spring) + Offset.fromDirection(a, half + 4.6 * u);
    joints
      ..moveTo(from.dx, from.dy)
      ..lineTo(to.dx, to.dy);
  }
  for (var y = spring + 6 * u; y < foot; y += 6.3 * u) {
    joints
      ..moveTo(door - half - 4.6 * u, y)
      ..lineTo(door - half, y)
      ..moveTo(door + half, y)
      ..lineTo(door + half + 4.6 * u, y);
  }
  k.stroke(joints, mortar, .6 * u);
  // The keystone.
  k.fill(
    Path()
      ..moveTo(door - 2.2 * u, spring - half + .6 * u)
      ..lineTo(door + 2.2 * u, spring - half + .6 * u)
      ..lineTo(door + 3 * u, spring - half - 5.6 * u)
      ..lineTo(door - 3 * u, spring - half - 5.6 * u)
      ..close(),
    const Color(0xFF75655A),
  );
  k.stroke(_c1QuestArch(door, half, spring, foot + u), const Color(0x66FFB870), .4 * u);
  k.stroke(_c1QuestArch(door, half + 4.6 * u, spring, foot + u), const Color(0xC0100D0B), .5 * u);

  // The wall sinks into the dark under the banner, where the words are.
  k.shade(const [Color(0x00120F0C), Color(0xD8120F0C), Color(0xFF120F0C), Color(0xFF120F0C)], area: Rect.fromLTRB(0, 33 * u, k.w, wallEnd + .5), stops: const [0, .5, .86, 1]);
  k.shade(const [Color(0xFF120F0C), Color(0x00120F0C)], area: Rect.fromLTRB(0, wallEnd, k.w, wallEnd + 30 * u));
  k.glow(Offset(door, 50 * u), 26 * u, const Color(0x24FF8A30));

  _c1QuestChain(k, Offset(9 * u, -u), 6, .07 * k.wave(1));
  _c1QuestChain(k, Offset(17 * u, -u), 3, .09 * k.wave(1, .15));
  _c1QuestTorch(k, left, -.16, 0);
  _c1QuestTorch(k, right, .16, 1);

  // The flagstones of the floor along the bottom.
  final floor = k.h - 8 * u;
  k.shade(const [Color(0x00241C16), Color(0xFF241C16)], area: Rect.fromLTRB(0, floor - 10 * u, k.w, floor));
  k.canvas.drawRect(Rect.fromLTRB(0, floor, k.w, k.h), k._fill..color = const Color(0xFF2E2620));
  final flags = Path();
  for (var i = -2; i < 9; i++) {
    final x = k.w / 2 + (i - 3) * 17 * u;
    flags
      ..moveTo(k.w / 2 + (x - k.w / 2) * .8, floor)
      ..lineTo(k.w / 2 + (x - k.w / 2) * 1.5, k.h);
  }
  flags
    ..moveTo(0, floor + 3.4 * u)
    ..lineTo(k.w, floor + 3.4 * u)
    ..moveTo(0, floor)
    ..lineTo(k.w, floor);
  k.stroke(flags, const Color(0xFF120E0B), .6 * u);
  k.line(Offset(0, floor + .5 * u), Offset(k.w, floor + .5 * u), const Color(0x30FFC890), .3 * u);

  // The map: a torn sheet of parchment with the way in drawn on it.
  _c1QuestAt(k, Offset(80 * u, k.h - 9.5 * u), -.1, () {
    k.canvas.scale(.84);
    final sheet = Path()
      ..moveTo(-21 * u, -11 * u)
      ..lineTo(-12 * u, -12.2 * u)
      ..lineTo(-3 * u, -11.2 * u)
      ..lineTo(8 * u, -12.4 * u)
      ..lineTo(19 * u, -11.4 * u)
      ..lineTo(24 * u, -12 * u)
      ..lineTo(25 * u, -2 * u)
      ..lineTo(24 * u, 16 * u)
      ..lineTo(-22 * u, 16 * u)
      ..lineTo(-22.6 * u, 3 * u)
      ..close();
    k.fill(sheet.shift(Offset(-.8 * u, .9 * u)), const Color(0xB0060504));
    k.fill(sheet, const Color(0xFF94794E));
    k.stroke(sheet, const Color(0xFF6E5632), .7 * u);
    // A fold, and stains.
    k.line(Offset(2 * u, -11.6 * u), Offset(2.6 * u, 16 * u), const Color(0x50604A2A), .5 * u);
    k.disc(Offset(-13 * u, 6 * u), 3.4 * u, const Color(0x30705022));
    const ink = Color(0xFF3E2812);
    // Hills, a tower and a lake in ink.
    final marks = Path();
    for (final (x, y, s) in const [(-16.0, -4.0, 1.0), (-12.6, -4.6, 1.3), (-9.0, -3.8, .9)]) {
      marks
        ..moveTo((x - 1.8 * s) * u, y * u)
        ..lineTo(x * u, (y - 2.6 * s) * u)
        ..lineTo((x + 1.8 * s) * u, y * u);
    }
    marks
      ..moveTo(15.4 * u, 3 * u)
      ..lineTo(15.4 * u, -1.4 * u)
      ..lineTo(18.6 * u, -1.4 * u)
      ..lineTo(18.6 * u, 3 * u)
      ..moveTo(14.6 * u, -1.4 * u)
      ..lineTo(14.6 * u, -2.8 * u)
      ..lineTo(15.8 * u, -2.8 * u)
      ..lineTo(15.8 * u, -2 * u)
      ..lineTo(16.6 * u, -2 * u)
      ..lineTo(16.6 * u, -2.8 * u)
      ..lineTo(17.4 * u, -2.8 * u)
      ..lineTo(17.4 * u, -2 * u)
      ..lineTo(18.2 * u, -2 * u)
      ..lineTo(18.2 * u, -2.8 * u)
      ..lineTo(19.4 * u, -2.8 * u)
      ..lineTo(19.4 * u, -1.4 * u);
    marks.addOval(Rect.fromCenter(center: Offset(-2 * u, 5.6 * u), width: 7 * u, height: 3 * u));
    k.stroke(marks, ink, .5 * u);
    // The compass mark.
    final rose = Offset(-15.6 * u, 4.6 * u);
    k.ring(rose, 3 * u, ink, .35 * u);
    k.fill(_C1.sparklePath(rose, 3.8 * u, .1 * k.wave(2), .2), ink);
    k.fill(_C1.sparklePath(rose, 2 * u, pi / 4, .3), const Color(0xFF8A2A1A));
    // The way in: drawn dash by dash, then begun again.
    const way = [(-18.0, -7.4), (-10.0, -8.6), (-4.4, -4.2), (-6.0, 1.0), (4.6, 2.4), (9.6, -4.6), (15.0, -6.6), (17.0, 5.6)];
    final life = k.loop(1), drawn = (life / .72).clamp(0.0, 1.0) * (way.length - 1), fade = life < .9 ? 1.0 : (1 - life) / .1;
    final dashes = Path();
    var head = Offset(way[0].$1 * u, way[0].$2 * u);
    for (var i = 0; i < way.length - 1; i++) {
      final a = Offset(way[i].$1 * u, way[i].$2 * u), b = Offset(way[i + 1].$1 * u, way[i + 1].$2 * u);
      const parts = 4;
      for (var d = 0; d < parts; d++) {
        final from = i + d / parts, to = i + (d + .55) / parts;
        if (from >= drawn) break;
        final end = Offset.lerp(a, b, (min(to, drawn) - i).clamp(0.0, 1.0))!;
        final start = Offset.lerp(a, b, d / parts)!;
        dashes
          ..moveTo(start.dx, start.dy)
          ..lineTo(end.dx, end.dy);
        head = end;
      }
    }
    const red = Color(0xFF9A2616);
    k.stroke(dashes, red.withValues(alpha: fade), .75 * u);
    k.disc(head, .9 * u, red.withValues(alpha: fade));
    // Where it leads: a cross, marked once the way is drawn.
    final cross = ((life - .72) / .06).clamp(0.0, 1.0) * fade;
    if (cross > 0) {
      final x = Offset(17 * u, 8.6 * u), arm = 1.7 * u * cross;
      k.line(x + Offset(-arm, -arm), x + Offset(arm, arm), red.withValues(alpha: fade), .9 * u);
      k.line(x + Offset(arm, -arm), x + Offset(-arm, arm), red.withValues(alpha: fade), .9 * u);
    }
  });
  k.vignette(const Color(0xFF050403), .5);
}

void _c1QuestDungeonFront(_C1 k) {
  final u = k.u;
  final left = Offset(41 * u, 15 * u), right = Offset(87 * u, 15 * u);
  // Embers leaving the torches and dust hanging in their light.
  k.each(14, 17, (i, dice, life) {
    final from = i.isEven ? left : right;
    if (i % 3 == 2) {
      final at = Offset(k.w * dice.nextDouble() + 6 * u * sin(2 * pi * (life + dice.nextDouble())), k.h * (.1 + .9 * dice.nextDouble()) - 8 * u * life);
      k.disc(at, (.3 + .4 * dice.nextDouble()) * u, Color.fromRGBO(255, 226, 190, .32 * sin(pi * life)));
      return;
    }
    final drift = (dice.nextDouble() - .5) * 30 * u;
    final at = from + Offset(drift * life + 2 * u * sin(2 * pi * (life * 3 + i * .2)), -4 * u - 26 * u * life + 30 * u * life * life * dice.nextDouble());
    final fade = life < .15 ? life / .15 : pow(1 - life, 1.4).toDouble();
    k.glow(at, 2.2 * u, Color.fromRGBO(255, 110, 40, .5 * fade));
    k.disc(at, (.3 + .4 * dice.nextDouble()) * u, Color.fromRGBO(255, 214, 140, fade));
  }, speed: 2);
  // A moth round the right-hand torch.
  final a = 2 * pi * k.loop(2);
  final at = right + Offset(7.5 * u * cos(a) + 2 * u * k.wave(5), -4 * u + 4.6 * u * sin(2 * a) + 1.4 * u * k.wave(7, .3));
  final flap = k.wave(20).abs();
  _c1QuestAt(k, at, .5 * cos(a), () {
    final wings = Path();
    for (final side in const [-1.0, 1.0]) {
      wings
        ..moveTo(0, 0)
        ..quadraticBezierTo(side * 2.2 * u * (.25 + .75 * flap), -2.6 * u, side * 2.8 * u * (.25 + .75 * flap), -.6 * u)
        ..quadraticBezierTo(side * 2.2 * u * (.25 + .75 * flap), 1.5 * u, 0, .9 * u)
        ..close();
    }
    k.fill(wings, const Color(0xE6D8C4A0));
    k.canvas.drawOval(Rect.fromCenter(center: Offset(0, .2 * u), width: .9 * u, height: 2.4 * u), k._fill..color = const Color(0xFF5A4630));
  });
}

// ---- Spellbook ----
// An open tome floating over the banner, its pages turning by themselves; a magic circle turning above it in the
// light that rises from the pages, runes circling the book, a spiral of glowing signs climbing up to it from the
// candles that burn along the bottom. In front: sparks of signs rising, and a loose page drifting across.

/// The strokes of the made-up signs, by number: pairs of points on a grid three wide and four high.
final _c1QuestRuneStrokes = <int, List<int>>{};

/// Adds a made-up sign (a stem with strokes off it: no real writing) [s] high, centred on [c], to [path].
void _c1QuestRune(Path path, Offset c, double s, int seed, [double lean = 0]) {
  final strokes = _c1QuestRuneStrokes[seed] ??= () {
    final random = Random(seed * 7919 + 13);
    final stem = random.nextInt(3);
    final list = [stem, 0, stem, 3];
    final count = 2 + random.nextInt(2);
    for (var i = 0; i < count; i++) {
      final ax = random.nextInt(3), ay = random.nextInt(4);
      var bx = random.nextInt(3), by = random.nextInt(4);
      if (bx == ax) bx = (ax + 1 + random.nextInt(2)) % 3;
      if (by == ay && random.nextBool()) by = (ay + 1) % 4;
      list.addAll([ax, ay, bx, by]);
    }
    // A dot beside the stem on some: marked by a stroke from a point to itself.
    if (random.nextInt(3) == 0) {
      final y = random.nextInt(4);
      list.addAll([2 - stem, y, 2 - stem, y]);
    }
    return list;
  }();
  double x(int gx, int gy) => c.dx + (gx - 1) * s * .36 - (gy - 1.5) * s * .33 * lean;
  double y(int gy) => c.dy + (gy - 1.5) * s * .33;
  for (var i = 0; i < strokes.length; i += 4) {
    if (strokes[i] == strokes[i + 2] && strokes[i + 1] == strokes[i + 3]) {
      path.addOval(Rect.fromCircle(center: Offset(x(strokes[i], strokes[i + 1]), y(strokes[i + 1])), radius: s * .09));
    } else {
      path
        ..moveTo(x(strokes[i], strokes[i + 1]), y(strokes[i + 1]))
        ..lineTo(x(strokes[i + 2], strokes[i + 3]), y(strokes[i + 3]));
    }
  }
}

/// A candle standing on the card's bottom at [x], [tall] high: wax with drips down it and a flame.
void _c1QuestCandle(_C1 k, double x, double tall, int n) {
  final u = k.u;
  final top = k.h - tall, half = 2.3 * u;
  final flick = .85 + .1 * k.wave(6, n * .31) + .05 * k.wave(11, n * .7), sway = .45 * k.wave(4, n * .43) + .2 * k.wave(9, n * .2);
  k.glow(Offset(x, top - 4 * u), (11 + flick * 2) * u, const Color(0x50FFA63C));
  k.canvas.drawRRect(RRect.fromLTRBAndCorners(x - half, top, x + half, k.h + u, topLeft: Radius.circular(.9 * u), topRight: Radius.circular(.9 * u)), k._fill..color = const Color(0xFFE9DEC4));
  k.canvas.drawRect(Rect.fromLTRB(x + half * .3, top + .6 * u, x + half, k.h + u), k._fill..color = const Color(0xFFBBA98A));
  k.canvas.drawRect(Rect.fromLTRB(x - half, top + .5 * u, x - half * .62, k.h + u), k._fill..color = const Color(0xFFFFF8E6));
  // Wax that has run down it.
  final drips = Path();
  final random = Random(n * 5 + 2);
  for (var i = 0; i < 3; i++) {
    final dx = x - half + (i + .5) * half * 2 / 3 + (random.nextDouble() - .5) * u * .6, length = (1.5 + 3.5 * random.nextDouble()) * u;
    drips.addRRect(RRect.fromLTRBR(dx - .65 * u, top - .5 * u, dx + .65 * u, top + length, Radius.circular(.65 * u)));
  }
  drips.addRRect(RRect.fromLTRBR(x - half - .4 * u, top - .7 * u, x + half + .4 * u, top + .9 * u, Radius.circular(.8 * u)));
  k.fill(drips, const Color(0xFFFFF4DA));
  k.line(Offset(x, top - .6 * u), Offset(x + sway * .3 * u, top - 1.8 * u), const Color(0xFF2A1A12), .4 * u);
  final base = Offset(x, top - 1.1 * u);
  k.fill(_c1QuestFlame(base, 5.6 * u * flick, 1.7 * u, sway), const Color(0xFFFF8A1E));
  k.fill(_c1QuestFlame(base, 4 * u * flick, 1.15 * u, sway * .8), const Color(0xFFFFD45A));
  k.fill(_c1QuestFlame(base, 2.2 * u * flick, .6 * u, sway * .5), const Color(0xFFFFFCEA));
}

void _c1QuestSpellbook(_C1 k) {
  final u = k.u;
  const cyan = Color(0xFF5CE6FF), gold = Color(0xFFFFCF5A), ink = Color(0xFF2B2F72);
  k.shade(const [Color(0xF00C1038), Color(0xCC0C1038), Color(0x000C1038)], area: Rect.fromLTRB(0, 0, k.w, 54 * u), stops: const [0, .6, 1]);
  final book = Offset(70 * u, 22.5 * u + 1.1 * u * k.wave(1)), tilt = -.09 + .025 * k.wave(1, .3);
  k.glow(book, 46 * u, const Color(0x662A6CFF));
  // A great circle faintly behind it all, turning.
  final far = Path()
    ..addOval(Rect.fromCircle(center: book, radius: 27 * u))
    ..addOval(Rect.fromCircle(center: book, radius: 23.5 * u));
  for (var i = 0; i < 16; i++) {
    _c1QuestRune(far, book + Offset.fromDirection(2 * pi * (i / 16 + k.loop(1) / 4), 25.25 * u), 2.4 * u, i % 4 + 60);
  }
  k.stroke(far, const Color(0x385CE6FF), .32 * u);

  // The spiral of signs climbing from the candles to the book: the far side of it dimmer.
  final near = Path(), back = Path();
  const signs = 18;
  for (var i = 0; i < signs; i++) {
    final s = (i / signs + k.loop(1) / signs * 3) % 1;
    final a = 2 * pi * (s * 2.6 + k.loop(1));
    final y = k.h - 10 * u + (34 * u - (k.h - 10 * u)) * s;
    final reach = (19 - 9 * s) * u, depth = sin(a);
    final at = Offset(66 * u + reach * cos(a), y);
    final size = (2.5 + .9 * depth) * u * (s < .08 ? s / .08 : (s > .9 ? (1 - s) / .1 : 1));
    _c1QuestRune(depth > 0 ? near : back, at, size, i % 3 + 3, .3 * cos(a));
  }
  k.stroke(back, const Color(0x383C6CE0), .4 * u);
  k.stroke(near, const Color(0x1A5CE6FF), 1.3 * u);
  k.stroke(near, const Color(0x705CE6FF), .42 * u);

  // The runes circling the book: those behind it now, the rest after it.
  const circling = 8;
  final orbitFront = Path(), orbitBack = Path();
  for (var i = 0; i < circling; i++) {
    final a = 2 * pi * (i / circling + k.loop(1));
    final flat = Offset(25 * u * cos(a), 7.5 * u * sin(a));
    final at = book + Offset(flat.dx * cos(-.22) - flat.dy * sin(-.22), flat.dx * sin(-.22) + flat.dy * cos(-.22));
    _c1QuestRune(sin(a) > 0 ? orbitFront : orbitBack, at, (3.1 + .8 * sin(a)) * u, i + 30);
  }
  k.stroke(orbitBack, const Color(0x24FFCF5A), 1.4 * u);
  k.stroke(orbitBack, const Color(0xA0D9A640), .45 * u);

  // The tome.
  k.canvas.save();
  k.canvas.translate(book.dx, book.dy);
  k.canvas.rotate(tilt);
  const wide = 17.0, top = -8.6, deep = 18.6;
  Path leaf(double side, double out, double lift, double down) => Path()
    ..moveTo(0, (top + down) * u)
    ..quadraticBezierTo(side * out * .5 * u, (top - 3.6 - lift * .9 + down) * u, side * out * u, (top - 1 - lift + down) * u)
    ..lineTo(side * out * u, (top - 1 - lift + deep + down) * u)
    ..quadraticBezierTo(side * out * .5 * u, (top - 3.6 - lift * .9 + deep + down) * u, 0, (top + deep + down + .6) * u)
    ..close();
  // Its cover: leather with gold corners.
  final cover = Path()
    ..addPath(leaf(-1, wide + 1.6, -1.2, 2.2), Offset.zero)
    ..addPath(leaf(1, wide + 1.6, -1.2, 2.2), Offset.zero);
  k.fill(cover.shift(Offset(0, 1.2 * u)), const Color(0xFF080A22));
  k.fill(cover, const Color(0xFF3A1E7A));
  k.stroke(cover, gold, .5 * u);
  // The pages: their edges, then the top leaves, shaded towards the spine.
  for (final side in const [-1.0, 1.0]) {
    k.fill(leaf(side, wide, 0, 1.5), const Color(0xFFB9A57E));
    k.fill(leaf(side, wide, 0, .75), const Color(0xFFE2D4B0));
    _c1QuestShadeFill(k, leaf(side, wide, 0, 0), Offset.zero, Offset(side * wide * u, 0), const [Color(0xFFC7B48C), Color(0xFFF6EDD6), Color(0xFFFFF8E8), Color(0xFFEADDBB)], const [0, .22, .6, 1]);
  }
  // What's written on them: lines of signs, a drawn circle on the left.
  final writing = Path(), lit = Path();
  for (var row = 0; row < 5; row++) {
    for (var i = 0; i < 5; i++) {
      final x = 3.4 + i * 2.6, y = top + 2.6 + row * 3.1 - 3.2 * sin(pi * x / wide * .9) * .55;
      final glowing = (row * 5 + i) == (k.loop(2) * 25).floor() || (row * 5 + i) == ((k.loop(2) * 25).floor() + 12) % 25;
      _c1QuestRune(glowing ? lit : writing, Offset(x * u, y * u), 2 * u, row * 5 + i + 100);
    }
  }
  for (var row = 3; row < 5; row++) {
    for (var i = 0; i < 5; i++) {
      final x = -3.4 - i * 2.6;
      _c1QuestRune(writing, Offset(x * u, (top + 2.6 + row * 3.1 - 3.2 * sin(pi * -x / wide * .9) * .55) * u), 2 * u, row * 5 + i + 200);
    }
  }
  final drawn = Offset(-8.6 * u, (top + 5.2 - 1.2) * u);
  writing
    ..addOval(Rect.fromCenter(center: drawn, width: 8.4 * u, height: 6.6 * u))
    ..addOval(Rect.fromCenter(center: drawn, width: 5.6 * u, height: 4.4 * u))
    ..addPath(_C1.starPath(drawn, 2.7 * u, points: 3, inner: .5), Offset.zero);
  k.stroke(writing, ink, .34 * u);
  k.stroke(lit, const Color(0x505CE6FF), 1.3 * u);
  k.stroke(lit, const Color(0xFF0E9CC8), .42 * u);
  // The spine's shadow and a ribbon.
  k.line(Offset(0, (top + .4) * u), Offset(0, (top + deep) * u), const Color(0x70604A28), .7 * u);
  k.fill(
    Path()
      ..moveTo(-.9 * u, (top + deep) * u)
      ..lineTo(.9 * u, (top + deep) * u)
      ..lineTo(1.3 * u, (top + deep + 5.2 + .5 * k.wave(2)) * u)
      ..lineTo(.2 * u, (top + deep + 4.2) * u)
      ..lineTo(-.9 * u, (top + deep + 5.4 + .5 * k.wave(2, .3)) * u)
      ..close(),
    const Color(0xFFC8324A),
  );
  // A page turning over by itself, right to left.
  final turning = k.loop(2);
  if (turning < .72) {
    final f = turning / .72, eased = f * f * (3 - 2 * f), a = pi * eased;
    final page = leaf(1, wide * cos(a), 7.5 * sin(a), 0);
    // Once it lies flat on the left it fades into the page under it.
    final landed = f < .86 ? 1.0 : (1 - f) / .14;
    k.fill(page, (a < pi / 2 ? const Color(0xFFFFFBEE) : const Color(0xFFE4D6B2)).withValues(alpha: landed));
    k.stroke(page, const Color(0xFF9C8658).withValues(alpha: landed), .3 * u);
    final marks = Path();
    for (var row = 0; row < 5; row++) {
      final y = (top + 2.6 + row * 3.1 - 7.5 * sin(a) * .6 - 1.5) * u;
      marks
        ..moveTo(wide * cos(a) * .22 * u, y)
        ..lineTo(wide * cos(a) * .82 * u, y - 7.5 * sin(a) * .3 * u);
    }
    k.stroke(marks, ink.withValues(alpha: .5 * landed), .5 * u);
  }
  k.canvas.restore();

  // The light rising from the pages, and the circle turning in it.
  final ringAt = book + Offset(-u, -15.5 * u - .8 * u * k.wave(2));
  _c1QuestShadeFill(
    k,
    Path()
      ..moveTo(book.dx - 9 * u, book.dy - 4 * u)
      ..lineTo(book.dx + 9 * u, book.dy - 5 * u)
      ..lineTo(ringAt.dx + 12 * u, ringAt.dy)
      ..lineTo(ringAt.dx - 12 * u, ringAt.dy)
      ..close(),
    Offset(book.dx, book.dy - 4 * u),
    Offset(book.dx, ringAt.dy),
    const [Color(0x665CE6FF), Color(0x005CE6FF)],
    null,
    true,
  );
  k.canvas.save();
  k.canvas.translate(ringAt.dx, ringAt.dy);
  k.canvas.rotate(-.06);
  k.canvas.scale(1, .36);
  final spin = 2 * pi * k.loop(1) / 3;
  final seal = Path()
    ..addOval(Rect.fromCircle(center: Offset.zero, radius: 12.5 * u))
    ..addOval(Rect.fromCircle(center: Offset.zero, radius: 9.6 * u))
    ..addOval(Rect.fromCircle(center: Offset.zero, radius: 4 * u))
    ..addPath(_C1.starPath(Offset.zero, 9.6 * u, points: 3, inner: .5, turn: spin), Offset.zero)
    ..addPath(_C1.starPath(Offset.zero, 9.6 * u, points: 3, inner: .5, turn: spin + pi), Offset.zero);
  for (var i = 0; i < 12; i++) {
    _c1QuestRune(seal, Offset.fromDirection(-spin * 2 + 2 * pi * i / 12, 11.05 * u), 2.1 * u, i % 4 + 40);
  }
  k.stroke(seal, const Color(0x405CE6FF), 1.6 * u);
  k.stroke(seal, cyan, .5 * u);
  k.stroke(Path()..addOval(Rect.fromCircle(center: Offset.zero, radius: 12.5 * u)), const Color(0xFFE6FBFF), .3 * u);
  k.canvas.restore();
  k.sparkle(ringAt, 2.6 * u * (.7 + .3 * k.pulse(3)), const Color(0xFFFFFFFF), halo: cyan);

  k.stroke(orbitFront, const Color(0x30FFCF5A), 1.6 * u);
  k.stroke(orbitFront, gold, .52 * u);

  // Candles along the bottom, in the corners.
  for (final (n, x, tall) in const [(0, 6.5, 15.0), (1, 13.5, 9.5), (2, 20.0, 6.0), (3, 93.5, 12.0), (4, 86.5, 7.0)]) {
    _c1QuestCandle(k, x * u, tall * u, n);
  }
  // Dust of stars.
  k.each(12, 8, (i, dice, life) {
    final at = Offset(k.w * dice.nextDouble(), k.h * dice.nextDouble());
    k.fill(_C1.sparklePath(at, (.5 + .8 * dice.nextDouble()) * u * sin(pi * life)), const Color(0x99BFD8FF));
  });
}

void _c1QuestSpellbookFront(_C1 k) {
  final u = k.u;
  const cyan = Color(0xFF5CE6FF), gold = Color(0xFFFFCF5A);
  // Sparks and small signs rising up the edges.
  final signs = Path();
  k.each(13, 61, (i, dice, life) {
    final inset = (2 + 12 * dice.nextDouble() * dice.nextDouble()) * u;
    final x = (i.isEven ? inset : k.w - inset) + 2.4 * u * sin(2 * pi * (life * 2 + i * .37));
    final at = Offset(x, k.h * (1.03 - 1.1 * life));
    final size = sin(pi * life);
    if (i % 3 == 0) {
      _c1QuestRune(signs, at, 2.6 * u * size, i + 70);
    } else {
      k.sparkle(at, (1 + 1.2 * dice.nextDouble()) * u * size, i % 3 == 1 ? cyan : gold, turn: life * 5);
    }
  });
  k.stroke(signs, const Color(0x385CE6FF), 1.2 * u);
  k.stroke(signs, const Color(0xE6C4F6FF), .4 * u);
  // A loose page drifting across, turning over as it goes.
  final life = k.loop(1, .35);
  if (life < .56) {
    final f = life / .56;
    final at = Offset(k.w * (1.14 - 1.3 * f), k.h * (.3 + .3 * f) + 7 * u * sin(2 * pi * f * 1.5));
    _c1QuestAt(k, at, -.5 + 1.6 * f + .3 * sin(2 * pi * f * 2), () {
      final flip = cos(2 * pi * f * 1.5);
      final page = Path()
        ..moveTo(-5 * u, -6.6 * u * flip)
        ..quadraticBezierTo(0, (-7.6 * flip - 1.2) * u, 5 * u, -6.2 * u * flip)
        ..lineTo(5.4 * u, 6.4 * u * flip)
        ..quadraticBezierTo(0, (5.6 * flip - 1.2) * u, -5.2 * u, 6.6 * u * flip)
        ..close();
      k.fill(page, flip > 0 ? const Color(0xF2F6EDD6) : const Color(0xF2CDBC94));
      k.stroke(page, const Color(0xFF9C8658), .3 * u);
      final marks = Path();
      for (var row = -2; row <= 2; row++) {
        marks
          ..moveTo(-3.4 * u, (row * 2.2 - .8) * u * flip)
          ..lineTo((row.isEven ? 3.4 : 2) * u, (row * 2.2 - .8) * u * flip);
      }
      k.stroke(marks, const Color(0x902B2F72), .45 * u);
    }, sx: 1);
  }
}

// ---- Dragon hoard ----
// A heap of gold along the bottom (coins, a goblet, a crown, cut gems) and, in the dark over the banner, the head
// of a great dragon lit from below: a slitted eye that opens, narrows and blinks, horns, scales, teeth, smoke curling
// from its nostril, and the tip of its tail sliding over the gold. In front: glints, embers and smoke.

/// How high the heap of gold stands at [x] (from the card's bottom).
double _c1QuestHeap(_C1 k, double x, [double back = 0]) {
  final u = k.u, f = x / k.w;
  double mound(double at, double wide) => exp(-pow((f - at) / wide, 2).toDouble());
  final lumps = .8 * sin(f * 31 + back * 2) + .6 * sin(f * 53 + 1 + back);
  return (5.5 + back * 5 + (11.5 + back * 2) * mound(.02 + back * .1, .17) + (15.5 - back * 2) * mound(.93 - back * .1, .17) + (3.5 + back) * mound(.5, .2) + lumps) * u;
}

Path _c1QuestHeapPath(_C1 k, double back) {
  final path = Path()..moveTo(0, k.h + 1);
  for (var i = 0; i <= 50; i++) {
    final x = k.w * i / 50;
    path.lineTo(x, k.h - _c1QuestHeap(k, x, back));
  }
  return path
    ..lineTo(k.w, k.h + 1)
    ..close();
}

/// A cut gem at the origin, [s] wide: a table, a crown of facets and a point, in [dark], [mid] and [light].
void _c1QuestGem(_C1 k, double s, Color dark, Color mid, Color light) {
  final outline = Path()
    ..moveTo(-s * .5, -s * .12)
    ..lineTo(-s * .28, -s * .42)
    ..lineTo(s * .28, -s * .42)
    ..lineTo(s * .5, -s * .12)
    ..lineTo(0, s * .55)
    ..close();
  k.fill(outline, mid);
  k.fill(
    Path()
      ..moveTo(s * .5, -s * .12)
      ..lineTo(0, s * .55)
      ..lineTo(s * .14, -s * .12)
      ..close(),
    dark,
  );
  k.fill(
    Path()
      ..moveTo(-s * .5, -s * .12)
      ..lineTo(-s * .28, -s * .42)
      ..lineTo(-s * .08, -s * .42)
      ..lineTo(-s * .14, -s * .12)
      ..close()
      ..moveTo(-s * .14, -s * .12)
      ..lineTo(s * .14, -s * .12)
      ..lineTo(0, s * .55)
      ..close(),
    light,
  );
  k.stroke(
    Path()
      ..moveTo(-s * .5, -s * .12)
      ..lineTo(s * .5, -s * .12),
    const Color(0xB0FFFFFF),
    s * .035,
  );
}

void _c1QuestHoard(_C1 k) {
  final u = k.u;
  const hide = Color(0xFF2A0D0A), shadow = Color(0xFF0B0403), rim = Color(0xFFFF9838), bone = Color(0xFFE8D4A8);
  k.shade(const [Color(0xF2100605), Color(0xD0140706), Color(0x00140706)], area: Rect.fromLTRB(0, 0, k.w, 60 * u), stops: const [0, .6, 1]);
  // The light of the gold, from below.
  k.shade(const [Color(0x00FF9A20), Color(0x30FF9A20), Color(0x70FFB030)], area: Rect.fromLTRB(0, k.h - 62 * u, k.w, k.h), stops: const [0, .6, 1]);

  // ---- The dragon's head, looking in from the right ----
  final breath = k.wave(1);
  k.canvas.save();
  k.canvas.translate(0, (2.5 + .7 * breath) * u);
  // Its far horn, then the head, then the near horn.
  Path horn(double x, double y, double length, double thick) => Path()
    ..moveTo((x - thick) * u, y * u)
    ..quadraticBezierTo((x + length * .2) * u, (y - length * .52) * u, (x + length) * u, (y - length * .5) * u)
    ..quadraticBezierTo((x + length * .42) * u, (y - length * .24) * u, (x + thick) * u, (y + thick * .4) * u)
    ..close();
  k.fill(horn(86, 6.4, 13, 2.4), const Color(0xFF3A2218));
  final head = Path()
    ..moveTo(102 * u, -6 * u)
    ..lineTo(92 * u, 3 * u)
    ..quadraticBezierTo(84 * u, 2.5 * u, 77 * u, 6.5 * u)
    ..lineTo(72 * u, 6 * u)
    ..quadraticBezierTo(66 * u, 11 * u, 59 * u, 13.6 * u)
    ..quadraticBezierTo(51 * u, 16 * u, 45 * u, 16 * u)
    ..quadraticBezierTo(41 * u, 14.4 * u, 38.4 * u, 17 * u)
    ..quadraticBezierTo(35.6 * u, 20.5 * u, 37 * u, 25 * u)
    ..quadraticBezierTo(38.6 * u, 28.6 * u, 43 * u, 29.6 * u)
    ..quadraticBezierTo(56 * u, 34 * u, 70 * u, 35.4 * u)
    ..quadraticBezierTo(80 * u, 36.6 * u, 86 * u, 42 * u)
    ..quadraticBezierTo(94 * u, 49 * u, 104 * u, 51 * u)
    ..close();
  k.fill(head.shift(Offset(-.7 * u, .9 * u)), shadow);
  k.fill(head, hide);
  k.canvas.save();
  k.canvas.clipPath(head);
  // Lit from below by the gold; dark on top.
  k.shade(const [Color(0x00FF7A28), Color(0x5CE0561C), Color(0xB0FF8A30)], area: Rect.fromLTRB(30 * u, 12 * u, k.w, 52 * u), stops: const [0, .6, 1]);
  k.shade(const [Color(0xA0080303), Color(0x00080303)], area: Rect.fromLTRB(30 * u, -6 * u, k.w, 18 * u));
  // Scales: rows of them over its cheek and neck, each catching the light on its lower edge.
  final scales = Path();
  for (var row = 0; row < 8; row++) {
    for (var i = 0; i < 9; i++) {
      final x = (62 + i * 5.2 + (row.isEven ? 0 : 2.6)) * u, y = (15.5 + row * 4.3 + i * .8) * u;
      if (x < (74 + row * 1.2) * u && y < 27 * u) continue;
      scales
        ..moveTo(x - 2.4 * u, y - 1.3 * u)
        ..quadraticBezierTo(x - 2.2 * u, y + 1.7 * u, x, y + 2.2 * u)
        ..quadraticBezierTo(x + 2.2 * u, y + 1.7 * u, x + 2.4 * u, y - 1.3 * u);
    }
  }
  k.stroke(scales, const Color(0xFF12060A), .9 * u);
  k.canvas.save();
  k.canvas.translate(0, .45 * u);
  k.stroke(scales, const Color(0x52FF9A48), .4 * u);
  k.canvas.restore();
  // The ridges of its snout.
  k.stroke(
    Path()
      ..moveTo(46 * u, 19 * u)
      ..quadraticBezierTo(54 * u, 19.6 * u, 62 * u, 16.6 * u)
      ..moveTo(49 * u, 23.6 * u)
      ..quadraticBezierTo(57 * u, 25.4 * u, 64 * u, 24.2 * u),
    const Color(0x70120608),
    .8 * u,
  );
  k.canvas.restore();
  // The rim of light along its jaw and nose.
  k.stroke(
    Path()
      ..moveTo(37 * u, 25 * u)
      ..quadraticBezierTo(38.6 * u, 28.6 * u, 43 * u, 29.6 * u)
      ..quadraticBezierTo(56 * u, 34 * u, 70 * u, 35.4 * u)
      ..quadraticBezierTo(80 * u, 36.6 * u, 86 * u, 42 * u)
      ..quadraticBezierTo(94 * u, 49 * u, 104 * u, 51 * u),
    rim,
    .7 * u,
  );
  k.stroke(
    Path()
      ..moveTo(38.4 * u, 17 * u)
      ..quadraticBezierTo(41 * u, 14.4 * u, 45 * u, 16 * u)
      ..quadraticBezierTo(51 * u, 16 * u, 59 * u, 13.6 * u)
      ..quadraticBezierTo(66 * u, 11 * u, 72 * u, 6 * u),
    const Color(0x66FF8A38),
    .4 * u,
  );
  // The mouth: a dark line with teeth over it.
  final mouth = Path()
    ..moveTo(38.2 * u, 26.4 * u)
    ..quadraticBezierTo(52 * u, 27 * u, 62 * u, 29.6 * u)
    ..quadraticBezierTo(69 * u, 31.4 * u, 73 * u, 29.4 * u);
  k.stroke(mouth, shadow, 1.3 * u);
  final teeth = Path();
  for (final (x, y, long) in const [(40.4, 26.3, 2.6), (43.6, 26.5, 3.4), (47.2, 26.8, 2.4), (50.6, 27.2, 3.0), (54.4, 27.8, 2.2), (58.2, 28.6, 2.6), (62.0, 29.5, 1.8)]) {
    teeth
      ..moveTo((x - .9) * u, y * u)
      ..lineTo((x + .1) * u, (y + long) * u)
      ..lineTo((x + .9) * u, (y + .2) * u)
      ..close();
  }
  k.fill(teeth, bone);
  // The nostril, with a glow in it.
  final nostril = Offset(40.6 * u, 19.4 * u);
  k.glow(nostril, 3.4 * u, Color.fromRGBO(255, 120, 40, .35 + .3 * k.pulse(2)));
  k.fill(
    Path()
      ..moveTo(nostril.dx - 1.3 * u, nostril.dy + .5 * u)
      ..quadraticBezierTo(nostril.dx, nostril.dy - 1.5 * u, nostril.dx + 1.7 * u, nostril.dy - .5 * u)
      ..quadraticBezierTo(nostril.dx + .4 * u, nostril.dy + .3 * u, nostril.dx - 1.3 * u, nostril.dy + .5 * u),
    shadow,
  );
  // Spines along the top of its head.
  final spines = Path();
  for (final (x, y, tall) in const [(62.0, 12.6, 3.2), (66.6, 10.2, 4.0), (71.2, 6.6, 4.8)]) {
    spines
      ..moveTo((x - 1.8) * u, (y + .8) * u)
      ..lineTo((x + 1.6) * u, (y - tall) * u)
      ..lineTo((x + 2.6) * u, (y - 1.2) * u)
      ..close();
  }
  k.fill(spines, hide);
  // The near horn: bone, banded, lit along its lower edge.
  final near = horn(78.6, 8.6, 19.5, 3.2);
  k.fill(near, const Color(0xFF5E3F2A));
  k.canvas.save();
  k.canvas.clipPath(near);
  final bands = Path();
  for (var i = 1; i < 7; i++) {
    bands
      ..moveTo((78 + i * 2.7) * u, (4 - i * .9) * u)
      ..lineTo((80.4 + i * 2.7) * u, (11 - i * 1.3) * u);
  }
  k.stroke(bands, const Color(0x70261409), .7 * u);
  k.canvas.restore();
  k.stroke(
    Path()
      ..moveTo(82 * u, 9.4 * u)
      ..quadraticBezierTo(87 * u, 4 * u, 98 * u, -1.1 * u),
    const Color(0xC0FFB868),
    .5 * u,
  );

  // The eye: amber, slitted, under a heavy brow. It narrows to a glare and blinks.
  final life = k.loop(1);
  double bump(double at, double wide) => (1 - (life - at).abs() / wide).clamp(0.0, 1.0);
  final open = (1 - .5 * bump(.68, .16) - bump(.2, .04)).clamp(.04, 1.0);
  final eye = Offset(68.6 * u, 19.4 * u);
  k.glow(eye, 13 * u, Color.fromRGBO(255, 150, 30, .3 + .12 * k.pulse(2)));
  _c1QuestAt(k, eye, -.2, () {
    final socket = Path()
      ..moveTo(-7.2 * u, 1.4 * u)
      ..quadraticBezierTo(-1 * u, -6.6 * u, 7 * u, -1.6 * u)
      ..quadraticBezierTo(1 * u, 4.6 * u, -7.2 * u, 1.4 * u);
    k.fill(socket, shadow);
    final lids = Path()
      ..moveTo(-5.8 * u, 1.1 * u)
      ..quadraticBezierTo(-.6 * u, (1.1 - 6.3 * open) * u, 5.8 * u, -1.1 * u)
      ..quadraticBezierTo(.8 * u, (-1.1 + 4.3 * open) * u, -5.8 * u, 1.1 * u);
    k.canvas.save();
    k.canvas.clipPath(lids);
    k.canvas.drawCircle(
      Offset.zero,
      6.4 * u,
      Paint()..shader = const RadialGradient(colors: [Color(0xFFFFF2A0), Color(0xFFFFB81E), Color(0xFFE8640E), Color(0xFF8A1E06)], stops: [0, .32, .68, 1]).createShader(Rect.fromCircle(center: Offset.zero, radius: 6.4 * u)),
    );
    // The slit: thinner as the eye narrows.
    final slit = (.55 + .9 * open * (.6 + .4 * k.pulse(1, .4))) * u;
    k.fill(
      Path()
        ..moveTo(0, -3.6 * u)
        ..quadraticBezierTo(slit * 1.6, 0, 0, 3.6 * u)
        ..quadraticBezierTo(-slit * 1.6, 0, 0, -3.6 * u),
      const Color(0xFF080202),
    );
    // The lid's shadow on it.
    k.canvas.drawRect(Rect.fromLTRB(-7 * u, -5 * u, 7 * u, (-2.1 + (1 - open) * 2) * u), k._fill..color = const Color(0x66200804));
    k.canvas.restore();
    k.stroke(lids, shadow, .7 * u);
    k.sparkle(Offset(-2 * u, -1.1 * u * open), 1.5 * u * open, const Color(0xFFFFFFFF), halo: const Color(0xFFFFD060));
    // The brow.
    k.fill(
      Path()
        ..moveTo(-9 * u, .6 * u)
        ..quadraticBezierTo(-2 * u, -8.6 * u, 9.6 * u, -5.4 * u)
        ..lineTo(8 * u, -2.6 * u)
        ..quadraticBezierTo(-1 * u, (-6.4 + 1.6 * (1 - open)) * u, -9 * u, .6 * u),
      hide,
    );
    k.stroke(
      Path()
        ..moveTo(-8 * u, .1 * u)
        ..quadraticBezierTo(-1 * u, (-6.2 + 1.6 * (1 - open)) * u, 7.6 * u, -2.9 * u),
      const Color(0xA0FF9A40),
      .45 * u,
    );
  });
  k.canvas.restore();

  // Smoke curling up from the nostril.
  k.each(4, 14, (i, dice, life) {
    final at = Offset(41 * u, 21.5 * u) + Offset(-(3 + 6 * dice.nextDouble()) * u * life + 2.4 * u * sin(2 * pi * (life * 1.5 + i * .3)), -(6 + 18 * life) * u * life);
    k.glow(at, (2.4 + 6 * life) * u, Color.fromRGBO(214, 190, 170, .3 * (1 - life) * min(1, life * 8)));
  });

  // ---- The hoard ----
  final farHeap = _c1QuestHeapPath(k, 1);
  k.fill(farHeap, const Color(0xFF6E430A));
  final farCoins = Path(), farTops = Path();
  final scatter = Random(4);
  for (var i = 0; i < 26; i++) {
    final x = k.w * (i + scatter.nextDouble()) / 26;
    final coin = Rect.fromCenter(center: Offset(x, k.h - _c1QuestHeap(k, x, 1) + scatter.nextDouble() * 3 * u), width: (3.6 + scatter.nextDouble()) * u, height: 1.5 * u);
    farCoins.addOval(coin);
    farTops.addArc(coin.deflate(.2 * u), pi * 1.1, pi * .8);
  }
  k.fill(farCoins, const Color(0xFF8E5A0C));
  k.stroke(farTops, const Color(0xFFC88E1E), .35 * u);
  // The tail's tip, sliding to and fro over the far gold.
  final reach = 38 * u + 16 * u * k.wave(1, .1);
  final upper = <Offset>[], lower = <Offset>[];
  const joints = 18;
  for (var i = 0; i <= joints; i++) {
    final s = i / joints, x = k.w + 6 * u - s * (k.w + 6 * u - reach);
    final y = k.h - _c1QuestHeap(k, x, 1) - 1.6 * u + 2 * u * sin(2 * pi * (s * 1.4 - k.loop(1))) * s;
    final thick = (4.8 * (1 - s) + .9) * u;
    upper.add(Offset(x, y - thick / 2));
    lower.add(Offset(x, y + thick / 2));
  }
  final tail = Path()..moveTo(upper.first.dx, upper.first.dy);
  for (final p in upper.skip(1)) {
    tail.lineTo(p.dx, p.dy);
  }
  // Its barbed tip.
  final tip = Offset.lerp(upper.last, lower.last, .5)!;
  tail
    ..lineTo(tip.dx + .6 * u, tip.dy - 2.8 * u)
    ..lineTo(tip.dx - 6.4 * u, tip.dy + .2 * u)
    ..lineTo(tip.dx + .6 * u, tip.dy + 2.8 * u);
  for (final p in lower.reversed) {
    tail.lineTo(p.dx, p.dy);
  }
  tail.close();
  k.fill(tail.shift(Offset(0, .9 * u)), const Color(0x90100504));
  k.fill(tail, const Color(0xFF4A1A12));
  final ridge = Path();
  for (var i = 2; i < joints - 1; i += 2) {
    final at = upper[i], size = (2.3 * (1 - i / joints) + .6) * u;
    ridge
      ..moveTo(at.dx + size * .7, at.dy + .3 * u)
      ..lineTo(at.dx + size * .5, at.dy - size)
      ..lineTo(at.dx - size * .7, at.dy + .3 * u)
      ..close();
  }
  k.fill(ridge, const Color(0xFF4A1A12));
  final belly = Path()..moveTo(lower.first.dx, lower.first.dy);
  for (final p in lower.skip(1)) {
    belly.lineTo(p.dx, p.dy);
  }
  k.stroke(belly, rim, .5 * u);

  // The near gold: a heap of coins, lighter on top.
  final heap = _c1QuestHeapPath(k, 0);
  _c1QuestShadeFill(k, heap, Offset(0, k.h - 24 * u), Offset(0, k.h), const [Color(0xFFC0800C), Color(0xFF8E5408), Color(0xFF522C05)], const [0, .5, 1]);
  final edges = Path(), faces = Path(), shines = Path(), deep = Path();
  final random = Random(19);
  for (var i = 0; i < 58; i++) {
    final x = k.w * random.nextDouble(), top = k.h - _c1QuestHeap(k, x);
    final down = i < 20 ? .02 * random.nextDouble() : random.nextDouble() * random.nextDouble();
    final c = Offset(x, top + down * (k.h - top) + .4 * u);
    final wide = (4.2 + 1.4 * random.nextDouble()) * u, flat = .34 + .3 * random.nextDouble(), turn = (random.nextDouble() - .5) * .9;
    final coin = Path()..addOval(Rect.fromCenter(center: Offset.zero, width: wide, height: wide * flat));
    final spin = Matrix4.rotationZ(turn).storage;
    (down > .45 ? deep : edges).addPath(coin, c + Offset(0, .7 * u), matrix4: spin);
    if (down > .45) continue;
    faces.addPath(coin, c, matrix4: spin);
    shines.addPath(Path()..addArc(Rect.fromCenter(center: Offset.zero, width: wide * .66, height: wide * flat * .62), pi * 1.05, pi * .6), c, matrix4: spin);
  }
  k.fill(deep, const Color(0x50FFC03A));
  k.fill(edges, const Color(0xFF8A5206));
  k.fill(faces, const Color(0xFFFFC62E));
  k.stroke(shines, const Color(0xFFFFF3B0), .4 * u);

  // A goblet lying on the left of it, a crown on the right, and cut gems.
  _c1QuestAt(k, Offset(12 * u, k.h - _c1QuestHeap(k, 12 * u) - 3.4 * u), -.42, () {
    final cup = Path()
      ..moveTo(-4 * u, -5.6 * u)
      ..lineTo(4 * u, -5.6 * u)
      ..quadraticBezierTo(3.8 * u, .2 * u, 0, .8 * u)
      ..quadraticBezierTo(-3.8 * u, .2 * u, -4 * u, -5.6 * u);
    k.fill(
      Path()
        ..addRect(Rect.fromLTRB(-.8 * u, .4 * u, .8 * u, 4.8 * u))
        ..addOval(Rect.fromCenter(center: Offset(0, 5.2 * u), width: 6.6 * u, height: 2 * u)),
      const Color(0xFFB8780C),
    );
    k.fill(cup, const Color(0xFFFFC62E));
    k.fill(
      Path()
        ..moveTo(1.2 * u, -5.6 * u)
        ..lineTo(4 * u, -5.6 * u)
        ..quadraticBezierTo(3.8 * u, .2 * u, 0, .8 * u)
        ..quadraticBezierTo(2 * u, -1.6 * u, 1.2 * u, -5.6 * u),
      const Color(0xFFB8780C),
    );
    k.canvas.drawOval(Rect.fromCenter(center: Offset(0, -5.6 * u), width: 8 * u, height: 2 * u), k._fill..color = const Color(0xFF6A3E06));
    k.canvas.drawOval(Rect.fromCenter(center: Offset(0, -5.6 * u), width: 8 * u, height: 2 * u), k._pen..color = const Color(0xFFFFF0B0)..strokeWidth = .45 * u);
    k.line(Offset(-2.6 * u, -4.2 * u), Offset(-2.2 * u, -1.4 * u), const Color(0xFFFFF6C8), .6 * u);
    k.disc(Offset(.4 * u, -2.6 * u), .9 * u, const Color(0xFFE0284A));
  });
  _c1QuestAt(k, Offset(86 * u, k.h - _c1QuestHeap(k, 86 * u) - 2.6 * u), .2, () {
    final crown = Path()
      ..moveTo(-6 * u, 3 * u)
      ..lineTo(-7 * u, -4 * u)
      ..lineTo(-3.6 * u, -.6 * u)
      ..lineTo(0, -5.8 * u)
      ..lineTo(3.6 * u, -.6 * u)
      ..lineTo(7 * u, -4 * u)
      ..lineTo(6 * u, 3 * u)
      ..close();
    k.fill(crown.shift(Offset(0, .8 * u)), const Color(0xFF6A3E06));
    k.fill(crown, const Color(0xFFFFCE3A));
    k.canvas.drawRect(Rect.fromLTRB(-6.1 * u, 1 * u, 6.1 * u, 3 * u), k._fill..color = const Color(0xFFD08E10));
    k.line(Offset(-6 * u, 1 * u), Offset(6 * u, 1 * u), const Color(0xFFFFF3B0), .4 * u);
    for (final (x, y) in const [(-7.0, -4.0), (0.0, -5.8), (7.0, -4.0)]) {
      k.disc(Offset(x * u, y * u), 1.05 * u, const Color(0xFFFFF0B0));
    }
    k.disc(Offset(0, 2 * u), .85 * u, const Color(0xFFE0284A));
    k.disc(Offset(-3.6 * u, 2 * u), .7 * u, const Color(0xFF28C08A));
    k.disc(Offset(3.6 * u, 2 * u), .7 * u, const Color(0xFF3A8CFF));
  });
  for (final (x, down, size, turn, n) in const [(27.0, 1.0, 5.4, -.3, 0), (58.0, .6, 4.6, .25, 1), (72.0, 2.0, 5.8, -.15, 2), (41.0, 3.4, 4.0, .5, 0), (96.0, 9.0, 4.6, .3, 1)]) {
    _c1QuestAt(k, Offset(x * u, k.h - _c1QuestHeap(k, x * u) + down * u), turn, () {
      final (dark, mid, light) = const [(Color(0xFF8A0E2A), Color(0xFFE0284A), Color(0xFFFF8AA0)), (Color(0xFF0C6A4A), Color(0xFF28C08A), Color(0xFF9AF4CC)), (Color(0xFF1A3C9A), Color(0xFF3A8CFF), Color(0xFFA8D0FF))][n];
      _c1QuestGem(k, size * u, dark, mid, light);
    });
  }
  // The gold glittering.
  k.each(7, 6, (i, dice, life) {
    final x = k.w * dice.nextDouble();
    final at = Offset(x, k.h - _c1QuestHeap(k, x) * (.3 + .7 * dice.nextDouble()));
    k.sparkle(at, (2 + 2 * dice.nextDouble()) * u * pow(sin(pi * life), 2), const Color(0xFFFFFBE0), turn: life, halo: const Color(0xFFFFC03A));
  }, speed: 2);
  k.vignette(const Color(0xFF050202), .45);
}

void _c1QuestHoardFront(_C1 k) {
  final u = k.u;
  // Glints on the near gold.
  k.each(5, 23, (i, dice, life) {
    final x = k.w * dice.nextDouble();
    final at = Offset(x, k.h - _c1QuestHeap(k, x) * dice.nextDouble() * .8);
    k.sparkle(at, (2.4 + 2 * dice.nextDouble()) * u * pow(sin(pi * life), 3), const Color(0xFFFFFFFF), turn: pi / 4 * life, halo: const Color(0xFFFFD25A));
  }, speed: 2);
  // Embers drifting up from it.
  k.each(11, 29, (i, dice, life) {
    final x = k.w * dice.nextDouble() + 5 * u * sin(2 * pi * (life + dice.nextDouble()));
    final at = Offset(x, k.h * (1 - life * (.5 + .5 * dice.nextDouble())) - 6 * u);
    final fade = sin(pi * life), size = (.35 + .5 * dice.nextDouble()) * u;
    if (i % 3 == 0) k.glow(at, size * 5, Color.fromRGBO(255, 120, 30, .45 * fade));
    k.disc(at, size * 1.9, Color.fromRGBO(255, 120, 30, .3 * fade));
    k.disc(at, size, Color.fromRGBO(255, 220, 150, fade));
  });
  // Smoke from its nostril, drifting over the top of the card.
  k.each(4, 37, (i, dice, life) {
    final at = Offset(40 * u - (10 + 26 * dice.nextDouble()) * u * life, 20 * u - 22 * u * life + 3 * u * sin(2 * pi * (life + i * .25)));
    k.glow(at, (4 + 9 * life) * u, Color.fromRGBO(200, 170, 150, .16 * sin(pi * life)));
  });
}

// ---- Legendary loot ----
// A treasure chest at the bottom, its lid thrown open again and again by a pillar of orange-gold light; over the
// banner what came out of it hangs turning in the light: a cut crystal, a potion whose liquid sloshes, a ring, a key.
// Coins fly up the pillar, a circle of signs turns under the chest. In front: sparkles rising and a ray sweeping by.

/// A long cut crystal: a point at each end and six sides.
final _c1QuestShard = _c1QuestSolid([
  const [0, 1.45, 0],
  const [0, -1.75, 0],
  for (var i = 0; i < 6; i++) [.86 * cos(i * pi / 3), .3, .86 * sin(i * pi / 3)],
]);

void _c1QuestLoot(_C1 k) {
  final u = k.u;
  const gold = Color(0xFFFFC53A), pale = Color(0xFFFFF2C0), deep = Color(0xFFB8620C);
  k.shade(const [Color(0xF0120C05), Color(0xCC120C05), Color(0x00120C05)], area: Rect.fromLTRB(0, 0, k.w, 54 * u), stops: const [0, .6, 1]);
  final x = 66 * u, base = k.h - 5.5 * u, mouth = base - 13 * u;
  // How far the lid is thrown open: flung up at the start of the loop, then sinking slowly.
  final life = k.loop(1);
  final open = life < .1 ? .5 + .5 * _c1QuestEase(life / .1) : 1 - .5 * pow((life - .1) / .9, 2).toDouble();
  final power = .7 + .3 * open + .04 * k.wave(7);

  // The pillar of light, widening as it climbs: an outer shaft, an inner one and a white core.
  final lean = 1.6 * u * k.wave(1, .2);
  for (final (foot, head, color) in [
    (15.0, 27.0, Color.fromRGBO(255, 138, 30, .2 * power)),
    (12.0, 18.0, Color.fromRGBO(255, 176, 50, .24 * power)),
    (6.0, 7.5, Color.fromRGBO(255, 236, 170, .3 * power)),
  ]) {
    _c1QuestShadeFill(
      k,
      Path()
        ..moveTo(x - foot * u, mouth)
        ..lineTo(x + foot * u, mouth)
        ..lineTo(x + head * u + lean, -u)
        ..lineTo(x - head * u + lean, -u)
        ..close(),
      Offset(x, mouth),
      Offset(x, 0),
      [color, color.withValues(alpha: color.a * .32), color.withValues(alpha: color.a * .34), color.withValues(alpha: color.a * .85)],
      const [0, .3, .68, 1],
      true,
    );
  }
  k.glow(Offset(x, 16 * u), 40 * u, Color.fromRGBO(255, 150, 40, .34 * power));
  // Streaks of light running up inside it.
  final streaks = Path();
  k.each(8, 33, (i, dice, life) {
    final dx = (dice.nextDouble() - .5) * 22 * u, y = mouth - (mouth + 10 * u) * life, long = (6 + 10 * dice.nextDouble()) * u;
    streaks
      ..moveTo(x + dx * (1 + life * .6), y)
      ..lineTo(x + dx * (1 + life * .6), y - long);
  }, speed: 2);
  k.stroke(streaks, const Color(0x3CFFE9A8), .5 * u);

  // The circle of signs on the ground, turning under the chest.
  k.canvas.save();
  k.canvas.translate(x, base + .5 * u);
  k.canvas.scale(1, .2);
  final circle = Path()
    ..addOval(Rect.fromCircle(center: Offset.zero, radius: 29 * u))
    ..addOval(Rect.fromCircle(center: Offset.zero, radius: 24 * u));
  for (var i = 0; i < 14; i++) {
    final a = 2 * pi * (i / 14 + k.loop(1) / 14);
    final at = Offset.fromDirection(a, 26.5 * u);
    circle
      ..moveTo(at.dx - 1.2 * u, at.dy - 1.8 * u)
      ..lineTo(at.dx + 1.2 * u, at.dy)
      ..lineTo(at.dx - 1.2 * u, at.dy + 1.8 * u);
  }
  k.stroke(circle, const Color(0x40FF8A1E), 2.4 * u);
  k.stroke(circle, Color.fromRGBO(255, 190, 80, .5 + .3 * k.pulse(2)), .7 * u);
  k.canvas.restore();
  k.glow(Offset(x, base), 30 * u, Color.fromRGBO(255, 140, 30, .3 * power));

  // Coins flung up the pillar, turning over.
  k.each(9, 12, (i, dice, life) {
    final dx = (dice.nextDouble() - .5) * 20 * u * (1 + life), rise = mouth - 2 * u - 60 * u * _c1QuestEase(life) * (.6 + .4 * dice.nextDouble());
    final fade = life < .7 ? 1.0 : (1 - life) / .3;
    final flip = cos(2 * pi * (life * 3 + dice.nextDouble()));
    final coin = Rect.fromCenter(center: Offset(x + dx, rise), width: 3 * u, height: 3 * u * (.2 + .8 * flip.abs()));
    k.canvas.drawOval(coin.shift(Offset(0, .4 * u)), k._fill..color = deep.withValues(alpha: fade));
    k.canvas.drawOval(coin, k._fill..color = (flip > 0 ? gold : pale).withValues(alpha: fade));
  }, speed: 2);

  // ---- The chest ----
  final half = 17 * u;
  // The inside of the lid, thrown back.
  final lid = (5 + 12.5 * open) * u;
  final lidPath = Path()
    ..moveTo(x - half, mouth)
    ..lineTo(x - half - .6 * u, mouth - lid * .55)
    ..cubicTo(x - half * .8, mouth - lid * 1.18, x + half * .8, mouth - lid * 1.18, x + half + .6 * u, mouth - lid * .55)
    ..lineTo(x + half, mouth)
    ..close();
  k.fill(lidPath, const Color(0xFF3A160C));
  _c1QuestShadeFill(k, lidPath, Offset(x, mouth), Offset(x, mouth - lid * 1.1), [Color.fromRGBO(255, 170, 60, .85 * power), const Color(0x00FF8A1E)]);
  k.stroke(lidPath, deep, 1.5 * u);
  k.stroke(lidPath, gold, .7 * u);
  final ribs = Path();
  for (final at in const [-.5, 0.0, .5]) {
    ribs
      ..moveTo(x + at * half * 2 * .98, mouth)
      ..lineTo(x + at * half * 2 * 1.02, mouth - lid * (at == 0 ? 1.02 : .86));
  }
  k.stroke(ribs, gold, .9 * u);
  // The light in its mouth.
  k.canvas.drawOval(Rect.fromCenter(center: Offset(x, mouth), width: half * 1.9, height: 5.4 * u), k._fill..color = const Color(0xFFFFB02A));
  k.canvas.drawOval(Rect.fromCenter(center: Offset(x, mouth - .2 * u), width: half * 1.6, height: 3.4 * u), k._fill..color = const Color(0xFFFFF6D0));
  // Treasure heaped in it.
  final heaped = Path();
  for (final (dx, dy, r) in const [(-9.0, .2, 2.6), (-4.4, -1.2, 3.0), (.6, -.4, 2.6), (5.6, -1.4, 3.0), (10.0, .2, 2.4)]) {
    heaped.addOval(Rect.fromCenter(center: Offset(x + dx * u, mouth + dy * u), width: r * 2 * u, height: r * 1.2 * u));
  }
  k.fill(heaped, gold);
  k.stroke(heaped, pale, .35 * u);
  // Its body: planks, gold bands, a lock.
  final body = Rect.fromLTRB(x - half, mouth, x + half, base);
  k.canvas.drawRRect(RRect.fromRectAndCorners(body.shift(Offset(0, u)), bottomLeft: Radius.circular(1.6 * u), bottomRight: Radius.circular(1.6 * u)), k._fill..color = const Color(0xFF140A04));
  k.canvas.drawRRect(RRect.fromRectAndCorners(body, bottomLeft: Radius.circular(1.6 * u), bottomRight: Radius.circular(1.6 * u)), k._fill..color = const Color(0xFF6A3A18));
  k.canvas.drawRect(Rect.fromLTRB(body.left, mouth + 8.6 * u, body.right, base - .6 * u), k._fill..color = const Color(0xFF4E2810));
  final planks = Path();
  for (final dy in const [4.3, 8.6]) {
    planks
      ..moveTo(body.left, mouth + dy * u)
      ..lineTo(body.right, mouth + dy * u);
  }
  k.stroke(planks, const Color(0xFF2E1608), .5 * u);
  final bands = Path()..addRect(Rect.fromLTRB(body.left - .5 * u, mouth - .2 * u, body.right + .5 * u, mouth + 2.4 * u));
  for (final at in const [-1.0, 1.0]) {
    bands.addRect(Rect.fromCenter(center: Offset(x + at * (half - 3.4 * u), (mouth + base) / 2), width: 3.4 * u, height: base - mouth));
  }
  k.fill(bands, const Color(0xFFE2A21C));
  k.line(Offset(body.left - .5 * u, mouth + .4 * u), Offset(body.right + .5 * u, mouth + .4 * u), pale, .5 * u);
  k.line(Offset(body.left - .5 * u, mouth + 2.4 * u), Offset(body.right + .5 * u, mouth + 2.4 * u), const Color(0xFF8A5206), .5 * u);
  final rivets = Path();
  for (final at in const [-1.0, 1.0]) {
    for (final dy in const [5.2, 8.4, 11.4]) {
      rivets.addOval(Rect.fromCircle(center: Offset(x + at * (half - 3.4 * u), mouth + dy * u), radius: .65 * u));
    }
  }
  k.fill(rivets, const Color(0xFFFFF0B0));
  final lock = Path()
    ..moveTo(x - 3 * u, mouth + 1.2 * u)
    ..lineTo(x + 3 * u, mouth + 1.2 * u)
    ..lineTo(x + 3 * u, mouth + 6 * u)
    ..quadraticBezierTo(x, mouth + 9.2 * u, x - 3 * u, mouth + 6 * u)
    ..close();
  k.fill(lock.shift(Offset(0, .6 * u)), const Color(0xFF8A5206));
  k.fill(lock, gold);
  k.disc(Offset(x, mouth + 4 * u), .95 * u, const Color(0xFF2E1608));
  k.line(Offset(x, mouth + 4 * u), Offset(x, mouth + 6.2 * u), const Color(0xFF2E1608), .7 * u);
  // The light spilling over its front.
  _c1QuestShadeFill(k, Path()..addRect(body), Offset(x, mouth), Offset(x, mouth + 7 * u), [Color.fromRGBO(255, 214, 120, .5 * power), const Color(0x00FFD678)], null, true);
  // Coins that fell beside it.
  final spilt = Path();
  for (final (dx, dy) in const [(-21.0, -.6), (-24.6, .6), (-19.4, 1.2), (20.6, .4), (24.0, -.4), (27.0, 1.0)]) {
    spilt.addOval(Rect.fromCenter(center: Offset(x + dx * u, base + dy * u), width: 3.6 * u, height: 1.5 * u));
  }
  k.fill(spilt.shift(Offset(0, .5 * u)), deep);
  k.fill(spilt, gold);

  // ---- What came out of it, hanging in the light ----
  // The crystal, turning.
  final crystal = Offset(50 * u, 15 * u + 1.1 * u * k.wave(1));
  k.glow(crystal, 14 * u, const Color(0x7030E0E0));
  _c1QuestDie(k, _c1QuestShard, crystal, 9.6 * u, .22, 0, .12 * k.wave(1, .3), const [Color(0xFF0A4458), Color(0xFF0E7488), Color(0xFF1FB2C2), Color(0xFF66E6E8), Color(0xFFCCFFFA)], const Color(0xFFEAFFFF), .32 * u, spin: 2 * pi * k.loop(1) / 3);
  k.sparkle(crystal + Offset(-2.8 * u, -5.4 * u), 2.8 * u * k.pulse(2), const Color(0xFFFFFFFF), halo: const Color(0xFF66E6E8));

  // The potion: a round flask, its liquid staying level as it tips.
  final flask = Offset(69.5 * u, 20.5 * u + 1.2 * u * k.wave(1, .3)), tip = .3 * k.wave(1, .1);
  k.glow(flask, 13 * u, const Color(0x60C050FF));
  _c1QuestAt(k, flask, tip, () {
    k.canvas.scale(1.22);
    final r = 5 * u;
    final glass = Path()
      ..addOval(Rect.fromCircle(center: Offset(0, 1.6 * u), radius: r))
      ..addRect(Rect.fromLTRB(-1.5 * u, -6.4 * u, 1.5 * u, -2.6 * u));
    k.fill(glass, const Color(0x40E8D8FF));
    k.canvas.save();
    k.canvas.clipPath(Path()..addOval(Rect.fromCircle(center: Offset(0, 1.6 * u), radius: r - .5 * u)));
    // The liquid, level with the ground and slopping behind the flask's swing.
    final slope = -tip + .22 * k.wave(1, .32);
    final liquid = Path()..moveTo(-r * 1.4, 9 * u);
    for (var i = 0; i <= 8; i++) {
      final lx = -r * 1.4 + r * 2.8 * i / 8;
      liquid.lineTo(lx, .6 * u + tan(slope) * lx + .45 * u * sin(2 * pi * (i / 4 + k.loop(3))));
    }
    liquid
      ..lineTo(r * 1.4, 9 * u)
      ..close();
    k.fill(liquid, const Color(0xFFA83CF0));
    k.stroke(liquid, const Color(0xFFE6B0FF), .6 * u);
    k.fill(liquid.shift(Offset(0, 3.4 * u)), const Color(0xFF7420C0));
    // Bubbles.
    for (var i = 0; i < 3; i++) {
      final rise = k.loop(2, i / 3);
      k.ring(Offset((i - 1) * 1.9 * u, 6 * u - 5 * u * rise), (.4 + .3 * i) * u, Color.fromRGBO(240, 200, 255, .9 * (1 - rise)), .25 * u);
    }
    k.canvas.restore();
    k.stroke(glass, const Color(0xFFF2E8FF), .5 * u);
    k.canvas.drawArc(Rect.fromCircle(center: Offset(0, 1.6 * u), radius: r - 1.3 * u), pi * 1.05, pi * .35, false, k._pen..color = const Color(0xE6FFFFFF)..strokeWidth = .7 * u);
    // The cork and the string round its neck.
    k.canvas.drawRRect(RRect.fromLTRBR(-1.9 * u, -8.4 * u, 1.9 * u, -6 * u, Radius.circular(.6 * u)), k._fill..color = const Color(0xFFB8824A));
    k.line(Offset(-1.7 * u, -3.4 * u), Offset(1.7 * u, -3.4 * u), gold, .7 * u);
  });

  // The ring, turning on itself: a gold band with a stone.
  final band = Offset(87.5 * u, 11 * u + 1.1 * u * k.wave(1, .55)), turn = cos(2 * pi * k.loop(1));
  k.glow(band, 8 * u, const Color(0x60FFB030));
  final hoop = Rect.fromCenter(center: band, width: 9 * u * (.18 + .82 * turn.abs()), height: 9 * u);
  k.canvas.drawOval(hoop.shift(Offset(.4 * u, .5 * u)), k._pen..color = deep..strokeWidth = 2 * u);
  k.canvas.drawOval(hoop, k._pen..color = gold..strokeWidth = 1.8 * u);
  k.canvas.drawArc(hoop, pi * 1.1, pi * .5, false, k._pen..color = pale..strokeWidth = .6 * u);
  _c1QuestAt(k, band + Offset(0, -5.2 * u), 0, () => _c1QuestGem(k, 5 * u, const Color(0xFFB02A0C), const Color(0xFFFF5A2A), const Color(0xFFFFB890)));

  // The key, swinging.
  final key = Offset(88 * u, 27.5 * u + 1.2 * u * k.wave(1, .8));
  k.glow(key, 8 * u, const Color(0x50FFB030));
  _c1QuestAt(k, key, .6 + .28 * k.wave(1, .4), () {
    k.canvas.scale(1.2);
    final shape = Path()
      ..addRect(Rect.fromLTRB(-.7 * u, -2 * u, .7 * u, 7 * u))
      ..addRect(Rect.fromLTRB(.7 * u, 4.4 * u, 3 * u, 5.4 * u))
      ..addRect(Rect.fromLTRB(.7 * u, 6 * u, 2.4 * u, 7 * u));
    final bow = Path()..addOval(Rect.fromCircle(center: Offset(0, -4.2 * u), radius: 2.3 * u));
    k.stroke(bow.shift(Offset(.3 * u, .4 * u)), deep, 1.5 * u);
    k.fill(shape.shift(Offset(.3 * u, .4 * u)), deep);
    k.stroke(bow, gold, 1.3 * u);
    k.fill(shape, gold);
    k.line(Offset(-.2 * u, -1.6 * u), Offset(-.2 * u, 6.4 * u), pale, .35 * u);
    k.disc(Offset(0, -1.8 * u), 1.1 * u, gold);
  });
  // Motes of gold in the dark.
  k.each(12, 5, (i, dice, life) {
    final at = Offset(k.w * dice.nextDouble(), k.h * dice.nextDouble() - 8 * u * life);
    k.fill(_C1.sparklePath(at, (.5 + .9 * dice.nextDouble()) * u * sin(pi * life)), const Color(0xA0FFD98A));
  });
}

void _c1QuestLootFront(_C1 k) {
  final u = k.u;
  const gold = Color(0xFFFFC53A), pale = Color(0xFFFFF2C0);
  // Sparkles rising up the edges.
  k.each(13, 71, (i, dice, life) {
    final inset = (2 + 13 * dice.nextDouble() * dice.nextDouble()) * u;
    final at = Offset((i.isEven ? inset : k.w - inset) + 2 * u * sin(2 * pi * (life * 2 + i * .3)), k.h * (1.03 - 1.1 * life));
    final size = (1 + 1.5 * dice.nextDouble()) * u * sin(pi * life);
    if (i % 3 == 0) {
      k.sparkle(at, size * 1.7, pale, turn: life * 3, halo: const Color(0xFFFF8A1E));
    } else {
      k.fill(_C1.sparklePath(at, size, pi / 4 * life), gold.withValues(alpha: .9));
    }
  });
  // A ray of light sweeping across the card.
  final sweep = k.loop(1, .55);
  if (sweep < .5) {
    final f = sweep / .5, at = k.w * (-.5 + 2 * f), fade = sin(pi * f);
    final ray = Path()
      ..moveTo(at, -u)
      ..lineTo(at + 9 * u, -u)
      ..lineTo(at + 9 * u - k.h * .45, k.h + u)
      ..lineTo(at - k.h * .45, k.h + u)
      ..close();
    k.canvas.drawPath(ray, Paint()..blendMode = BlendMode.plus..color = Color.fromRGBO(255, 214, 130, .1 * fade));
    k.canvas.drawPath(ray.shift(Offset(12 * u, 0)), Paint()..blendMode = BlendMode.plus..color = Color.fromRGBO(255, 214, 130, .05 * fade));
  }
}

// ---- Ronin ----
// An ink painting: a huge red sun on cream paper over the banner, mountains in washes of ink fading into mist, a
// pagoda far off, and on a black hill a lone sword stuck in the ground with a torn cloth tied to it streaming in the
// wind. Bamboo sways down the right side, grass along the bottom. In front: maple leaves falling and a blot of ink.

/// A maple leaf at the origin, [s] long, its stem down.
Path _c1QuestMaple(double s) {
  final path = Path();
  for (final (angle, long) in const [(-pi / 2, 1.0), (-pi / 2 - .95, .82), (-pi / 2 + .95, .82), (-pi / 2 - 1.95, .56), (-pi / 2 + 1.95, .56)]) {
    path.addPath(_C1.petalPath(Offset.zero, angle, s * long, s * long * .46), Offset.zero);
  }
  return path
    ..moveTo(-s * .05, 0)
    ..lineTo(s * .02, s * .62)
    ..lineTo(s * .1, s * .6)
    ..lineTo(s * .05, 0)
    ..close();
}

void _c1QuestRonin(_C1 k) {
  final u = k.u;
  const paper = Color(0xFFEFE2C6), ink = Color(0xFF0D0808), red = Color(0xFFD4232B);
  // The paper sky.
  k.shade(const [Color(0xFFE2D2B4), paper, Color(0xFFEBD0B2)], area: Rect.fromLTRB(0, 0, k.w, 44 * u), stops: const [0, .45, 1]);
  for (final (x, y, phase) in const [(22.0, 8.0, .0), (52.0, 26.0, .5)]) {
    k.glow(Offset((x + 4 * k.wave(1, phase)) * u, y * u), 26 * u, const Color(0x1C8A6A50));
  }
  // The sun, with bands of mist drifting over it.
  final sun = Offset(69 * u, 18 * u), r = 17 * u;
  k.glow(sun, r * 1.7, Color.fromRGBO(212, 35, 43, .2 + .06 * k.pulse(1)));
  k.disc(sun, r, red);
  k.canvas.save();
  k.canvas.clipPath(Path()..addOval(Rect.fromCircle(center: sun, radius: r)));
  k.disc(sun + Offset(r * .5, r * .62), r * 1.05, const Color(0xFFB8161F));
  k.disc(sun + Offset(-r * .3, -r * .34), r * .56, const Color(0x30FF7A5A));
  k.canvas.restore();
  final mist = Path();
  for (final (y, wide, tall, speed, phase) in const [(.38, 30.0, 1.5, 1, .0), (.62, 40.0, 2.0, 1, .45), (.14, 20.0, 1.0, 1, .7)]) {
    final x = -30 * u + (k.w + 60 * u) * k.loop(speed, phase);
    mist.addRRect(RRect.fromRectAndRadius(Rect.fromCenter(center: Offset(x, sun.dy + y * r), width: wide * u, height: tall * u), Radius.circular(tall * u)));
  }
  k.fill(mist, paper);
  // Birds far off.
  final birds = Path();
  for (var i = 0; i < 3; i++) {
    final at = Offset((40 + i * 5.5 + 3 * k.wave(1, i * .08)) * u, (7.5 + i * 2.2 + .6 * k.wave(2, i * .3)) * u), flap = .7 * k.wave(4, i * .27);
    birds
      ..moveTo(at.dx - 1.9 * u, at.dy - flap * u)
      ..quadraticBezierTo(at.dx - .8 * u, at.dy - .9 * u, at.dx, at.dy)
      ..quadraticBezierTo(at.dx + .8 * u, at.dy - .9 * u, at.dx + 1.9 * u, at.dy - flap * u);
  }
  k.stroke(birds, const Color(0xD0201818), .42 * u);

  // The mountains: each a wash of ink, darkest at its crest and thinning into mist.
  final dusk = min(48 * u, k.h);
  k.canvas.save();
  k.canvas.clipRect(Rect.fromLTRB(0, 0, k.w, dusk));
  final far = k.ridgePath(33 * u, 15 * u, 17, sharp: .75, shift: .08);
  _c1QuestShadeFill(k, far, Offset(0, 18 * u), Offset(0, 38 * u), const [Color(0xC0766864), Color(0x30766864)]);
  final middle = k.ridgePath(38 * u, 12 * u, 5, sharp: .6, shift: .37);
  _c1QuestShadeFill(k, middle, Offset(0, 26 * u), Offset(0, 44 * u), const [Color(0xFF3A2E2E), Color(0xB0443838)]);
  // The pagoda on the middle ridge.
  final tower = Path();
  final foot = Offset(45.5 * u, 34.5 * u);
  for (var i = 0; i < 3; i++) {
    final y = foot.dy - i * 3.5 * u, wide = (2.6 - i * .5) * u, eave = (5.2 - i * .9) * u;
    tower
      ..addRect(Rect.fromLTRB(foot.dx - wide, y - 2.4 * u, foot.dx + wide, y + .4 * u))
      ..moveTo(foot.dx - eave, y - 2.9 * u)
      ..quadraticBezierTo(foot.dx - eave * .6, y - 2.4 * u, foot.dx - wide * .7, y - 3.9 * u)
      ..lineTo(foot.dx + wide * .7, y - 3.9 * u)
      ..quadraticBezierTo(foot.dx + eave * .6, y - 2.4 * u, foot.dx + eave, y - 2.9 * u)
      ..quadraticBezierTo(foot.dx, y - 1.5 * u, foot.dx - eave, y - 2.9 * u)
      ..close();
  }
  tower.addRect(Rect.fromLTRB(foot.dx - .25 * u, foot.dy - 14.6 * u, foot.dx + .25 * u, foot.dy - 10.6 * u));
  k.fill(tower, const Color(0xFF241A1A));
  k.canvas.restore();

  // The black hill the sword stands on.
  final hill = Path()
    ..moveTo(30 * u, 50 * u)
    ..cubicTo(48 * u, 43 * u, 56 * u, 33 * u, 72 * u, 31 * u)
    ..cubicTo(84 * u, 29.6 * u, 94 * u, 27 * u, 101 * u, 25 * u)
    ..lineTo(101 * u, 50 * u)
    ..close();
  k.fill(hill, ink);
  final tufts = Path();
  final random = Random(7);
  for (var i = 0; i < 16; i++) {
    final f = .08 + .9 * i / 16, x = (52 + 48 * f) * u, y = (36.5 - 11 * f + 5.4 * (1 - f) * (1 - f) - .4) * u;
    final lean = (random.nextDouble() - .7) * 2 + .5 * k.wave(2, i * .1);
    tufts
      ..moveTo(x - .5 * u, y + u)
      ..lineTo(x + lean * u, y - (1.6 + 1.8 * random.nextDouble()) * u)
      ..lineTo(x + .5 * u, y + u)
      ..close();
  }
  k.fill(tufts, ink);

  // The sword: its point in the ground, a torn cloth tied under the guard, blowing to the left.
  final stuck = Offset(79 * u, 30.4 * u);
  k.canvas.save();
  k.canvas.translate(stuck.dx, stuck.dy);
  k.canvas.rotate(.13 + .008 * k.wave(2));
  final knot = Offset(-.35 * u, -18.4 * u);
  // The cloth: two tails, each a ribbon with a wave running down it and a ragged end.
  for (final (long, wide, phase, rise, color, fold) in const [(9.5, 2.2, .4, 7.5, Color(0xFFDCCDB0), Color(0xFFAE9B7C)), (23.0, 3.4, .0, -2.5, Color(0xFFF6ECD6), Color(0xFFCBB99A))]) {
    final upper = <Offset>[], lower = <Offset>[];
    const parts = 14;
    for (var i = 0; i <= parts; i++) {
      final s = i / parts;
      final lift = (2.2 * s * sin(2 * pi * (s * 1.2 - k.loop(2, phase))) + .9 * s * sin(2 * pi * (s * 2.3 - k.loop(3, phase))) + rise * s + 2 * s * s) * u;
      final at = knot + Offset(-long * s * u, lift), half = wide * (.7 + .3 * s) * u / 2;
      upper.add(at + Offset(0, -half));
      lower.add(at + Offset(0, half));
    }
    final cloth = Path()..moveTo(upper.first.dx, upper.first.dy);
    for (final p in upper.skip(1)) {
      cloth.lineTo(p.dx, p.dy);
    }
    // Torn: a notch cut into its end.
    final end = upper.last, bottom = lower.last;
    cloth
      ..lineTo(end.dx - 1.6 * u, end.dy - .3 * u)
      ..lineTo(end.dx + 1.9 * u, end.dy + (bottom.dy - end.dy) * .55)
      ..lineTo(bottom.dx - .6 * u, bottom.dy + .4 * u);
    for (final p in lower.reversed.skip(1)) {
      cloth.lineTo(p.dx, p.dy);
    }
    cloth.close();
    k.fill(cloth, color);
    // The shadow of its folds along the lower edge.
    final shade = Path()..moveTo(lower.first.dx, lower.first.dy);
    for (var i = 1; i <= parts; i++) {
      shade.lineTo(lower[i].dx, lower[i].dy);
    }
    for (var i = parts; i >= 0; i--) {
      final p = Offset.lerp(lower[i], upper[i], .28 + .12 * sin(i * 1.3))!;
      shade.lineTo(p.dx, p.dy);
    }
    k.fill(shade..close(), fold);
  }
  // The blade (gently curved), its edge catching the light.
  final blade = Path()
    ..moveTo(-.9 * u, 1.5 * u)
    ..quadraticBezierTo(-1.9 * u, -9 * u, -1.05 * u, -18.6 * u)
    ..lineTo(.75 * u, -18.6 * u)
    ..quadraticBezierTo(-.1 * u, -9 * u, .9 * u, 1.5 * u)
    ..close();
  k.fill(blade, const Color(0xFF171213));
  k.stroke(
    Path()
      ..moveTo(-.9 * u, 1 * u)
      ..quadraticBezierTo(-1.9 * u, -9 * u, -1.05 * u, -18.4 * u),
    const Color(0xFFF7EEDC),
    .42 * u,
  );
  // A gleam running down the blade.
  final gleam = k.loop(1, .2);
  if (gleam < .5) {
    final at = -18 * u + 18.4 * u * (gleam / .5);
    k.sparkle(Offset(-1.3 * u - .5 * u * sin(pi * gleam / .5), at), 2.4 * u * sin(pi * gleam / .5), const Color(0xFFFFFFFF), halo: paper);
  }
  // The guard, the wrapped grip and its cap.
  k.canvas.drawOval(Rect.fromCenter(center: Offset(-.15 * u, -18.9 * u), width: 6 * u, height: 1.8 * u), k._fill..color = const Color(0xFF0B0707));
  k.canvas.drawOval(Rect.fromCenter(center: Offset(-.15 * u, -19.1 * u), width: 5.4 * u, height: 1.2 * u), k._pen..color = const Color(0xFFD9C9A4)..strokeWidth = .32 * u);
  final grip = Path()
    ..moveTo(-1.2 * u, -19.4 * u)
    ..quadraticBezierTo(-.9 * u, -23 * u, .2 * u, -26.6 * u)
    ..lineTo(2.2 * u, -26.2 * u)
    ..quadraticBezierTo(1.2 * u, -23 * u, .95 * u, -19.4 * u)
    ..close();
  k.fill(grip, const Color(0xFF120C0C));
  final wrap = Path();
  for (var i = 0; i < 4; i++) {
    final y = -20.6 - i * 1.55, x = -.1 + i * .3;
    wrap
      ..moveTo((x - .5) * u, y * u)
      ..lineTo(x * u, (y - .6) * u)
      ..lineTo((x + .5) * u, y * u)
      ..lineTo(x * u, (y + .6) * u)
      ..close();
  }
  k.fill(wrap, const Color(0xFFD9C9A4));
  k.line(Offset(.1 * u, -26.7 * u), Offset(2.3 * u, -26.3 * u), const Color(0xFFD9C9A4), .7 * u);
  // The knot.
  k.disc(knot + Offset(.2 * u, .3 * u), 1.2 * u, const Color(0xFFF4E9D2));
  k.canvas.restore();

  // Under the banner the ink runs to black, where the words are.
  k.shade(const [Color(0x00100808), Color(0xFF100808)], area: Rect.fromLTRB(0, 36 * u, k.w, dusk + .5), stops: const [0, .8]);
  k.shade(const [Color(0xFF100808), Color(0x00100808)], area: Rect.fromLTRB(0, dusk, k.w, dusk + 34 * u));
  // Mist drifting over the dark, and a red glow low down.
  for (var i = 0; i < 3; i++) {
    final x = k.w * (k.loop(1, i * .37) * 1.5 - .25);
    k.glow(Offset(x, k.h * (.5 + .14 * i)), (24 + 5 * i) * u, const Color(0x0AEFE2C6));
  }
  k.shade(const [Color(0x00A0161E), Color(0x38A0161E)], area: Rect.fromLTRB(0, k.h - 22 * u, k.w, k.h));

  // Bamboo down the right side, swaying.
  for (final (x, top, lean, phase, tone) in const [(97.0, 50.0, -.05, .0, Color(0xFF2A2423)), (91.5, 62.0, -.09, .3, Color(0xFF342C2A)), (101.0, 58.0, -.12, .6, Color(0xFF211C1B))]) {
    final sway = lean + .022 * k.wave(1, phase) + .008 * k.wave(3, phase);
    final tall = k.h - min(top * u, k.h * .45);
    _c1QuestAt(k, Offset(x * u, k.h + 2 * u), sway, () {
      final canes = Path(), lights = Path(), leaves = Path();
      const joint = 9.5;
      for (var y = 0.0; y < tall; y += joint * u) {
        canes.addRRect(RRect.fromLTRBR(-1.15 * u, -y - joint * u + .35 * u, 1.15 * u, -y - .35 * u, Radius.circular(.5 * u)));
        lights
          ..moveTo(-.55 * u, -y - joint * u + 1.2 * u)
          ..lineTo(-.55 * u, -y - 1.2 * u);
      }
      // Leaves in bunches off the joints, fluttering.
      final random = Random(x.round());
      for (var y = joint * 2 * u; y < tall; y += joint * u * (1 + random.nextInt(2))) {
        final from = Offset(-1.2 * u, -y);
        for (var i = 0; i < 3; i++) {
          final a = pi + .25 - i * .42 + .1 * k.wave(2, phase + i * .2 + y);
          leaves.addPath(_C1.petalPath(from, a, (7 + 3 * random.nextDouble()) * u, 1.7 * u), Offset.zero);
        }
      }
      k.fill(leaves, tone);
      k.fill(canes, tone);
      k.stroke(lights, const Color(0x50EFE2C6), .3 * u);
    });
  }
  // Grass along the bottom, bending in the wind.
  final grass = Path();
  final blades = Random(3);
  for (var i = 0; i < 34; i++) {
    final x = k.w * (i + blades.nextDouble()) / 34, tall = (3 + 6 * blades.nextDouble()) * u;
    final bend = (-.5 - .5 * blades.nextDouble() + .35 * k.wave(2, i * .07)) * tall * .5;
    grass
      ..moveTo(x - .7 * u, k.h + u)
      ..quadraticBezierTo(x - .2 * u, k.h - tall * .6, x + bend, k.h - tall)
      ..quadraticBezierTo(x + .5 * u, k.h - tall * .5, x + .7 * u, k.h + u)
      ..close();
  }
  k.fill(grass, const Color(0xFF070404));
  // The painter's seal in the paper's corner: a red block with marks that are no real writing.
  _c1QuestAt(k, Offset(8 * u, 8.5 * u), -.04, () {
    k.canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromCenter(center: Offset.zero, width: 7.4 * u, height: 7.4 * u), Radius.circular(.9 * u)), k._fill..color = const Color(0xF0B8161F));
    final marks = Path();
    _c1QuestRune(marks, Offset(-1.5 * u, 0), 5.4 * u, 3);
    _c1QuestRune(marks, Offset(1.6 * u, 0), 5.4 * u, 11);
    k.stroke(marks, const Color(0xE6EFE2C6), .5 * u);
  });
}

void _c1QuestRoninFront(_C1 k) {
  final u = k.u;
  // Maple leaves falling, turning over as they go.
  k.each(8, 41, (i, dice, life) {
    final x = k.w * (.1 + 1.1 * dice.nextDouble()) - 34 * u * life + 5 * u * sin(2 * pi * (life * 2 + dice.nextDouble()));
    final at = Offset(x, k.h * (life * 1.16 - .08));
    final size = (3 + 2.6 * dice.nextDouble()) * u;
    final color = const [Color(0xFFD4232B), Color(0xFFE8552E), Color(0xFFA8141C)][i % 3];
    _c1QuestAt(k, at, 2 * pi * (life * (i.isEven ? 1.5 : -1) + dice.nextDouble()), () {
      k.fill(_c1QuestMaple(size), color);
      k.line(Offset(0, size * .1), Offset(0, -size * .8), const Color(0x70400808), .25 * u);
    }, sy: .35 + .65 * cos(2 * pi * (life * 2 + i * .2)).abs());
  });
  // A blot of ink drifting across the paper.
  final life = k.loop(1, .1);
  final at = Offset(k.w * (1.1 - 1.25 * life), 7 * u + 5 * u * sin(pi * life) + 1.2 * u * k.wave(3));
  final blot = Path();
  final random = Random(12);
  for (var i = 0; i < 6; i++) {
    final a = 2 * pi * i / 6 + life * 2, far = (1.2 + 1.2 * random.nextDouble()) * u * (1 + .15 * k.wave(2, i / 6));
    blot.addOval(Rect.fromCircle(center: at + Offset.fromDirection(a, far), radius: (1.2 + 1.2 * random.nextDouble()) * u));
  }
  for (var i = 0; i < 6; i++) {
    final a = 2 * pi * random.nextDouble() + life * 2, far = (4.4 + 4 * random.nextDouble()) * u;
    blot.addOval(Rect.fromCircle(center: at + Offset.fromDirection(a, far), radius: (.3 + .6 * random.nextDouble()) * u));
  }
  k.fill(blot, Color.fromRGBO(14, 9, 9, .82 * sin(pi * life)));
}

// ---- Corsair ----
// A stormy sea at night: cel waves rolling in layers from the horizon to the card's bottom, a ship in silhouette
// rocking on the horizon with a lantern at her stern, lightning in the far clouds, and over the banner a brass
// compass rose whose needle swings with the swell. In front: spray, a rope across the corner and a gull flying by.

/// One layer of sea across the card: its crests at [y], [tall] high and [long] apart, rolled along by [roll] (0 to 1).
Path _c1QuestSwell(_C1 k, double y, double tall, double long, double roll, double phase) {
  final path = Path()..moveTo(-1, k.h + 1);
  const steps = 44;
  for (var i = 0; i <= steps; i++) {
    final x = k.w * i / steps, a = 2 * pi * (x / long + phase);
    // Broad troughs and sharper crests, with a smaller chop on top (rolling twice as fast).
    final crest = pow(.5 + .5 * sin(a + 2 * pi * roll), 1.9) + .22 * sin(a * 2.3 + phase * 9 + 4 * pi * roll);
    path.lineTo(x, y - tall * crest);
  }
  return path
    ..lineTo(k.w + 1, k.h + 1)
    ..close();
}

/// A seagull seen from the side at the origin, [span] wide, its wings at [flap] (-1 down to 1 up).
Path _c1QuestGull(double span, double flap) {
  final lift = flap * span * .2;
  return Path()
    ..moveTo(-span / 2, -lift)
    ..quadraticBezierTo(-span * .3, -span * .16 - lift * .7, -span * .06, -span * .02)
    ..quadraticBezierTo(0, -span * .07, span * .06, -span * .02)
    ..quadraticBezierTo(span * .3, -span * .16 - lift * .7, span / 2, -lift)
    ..quadraticBezierTo(span * .28, -span * .05 - lift * .5, span * .07, span * .05)
    ..lineTo(span * .1, span * .09)
    ..lineTo(0, span * .06)
    ..lineTo(-span * .07, span * .05)
    ..quadraticBezierTo(-span * .28, -span * .05 - lift * .5, -span / 2, -lift)
    ..close();
}

void _c1QuestCorsair(_C1 k) {
  final u = k.u;
  const night = Color(0xFF050B14), brass = Color(0xFFE2B354), bright = Color(0xFFFFEBB0), dull = Color(0xFF8C6522), foam = Color(0xFFCDEFF8);
  final horizon = min(34 * u, k.h * .52);
  // The storm sky.
  k.shade(const [Color(0xFF060E1A), Color(0xFF0C2436), Color(0xFF1A4A60)], area: Rect.fromLTRB(0, 0, k.w, horizon + u), stops: const [0, .55, 1]);
  // Lightning in the far clouds: two strikes a loop, each a flash that dies away.
  final life = k.loop(1);
  double strike(double at) {
    final since = (life - at) % 1;
    return since > .16 ? 0 : (since < .02 ? since / .02 : pow(1 - (since - .02) / .14, 2).toDouble()) * (.75 + .25 * sin(since * 190));
  }

  final flashes = [strike(.12), strike(.63)];
  final struck = [Offset(39 * u, 9 * u), Offset(13 * u, 7 * u)];
  for (var i = 0; i < 2; i++) {
    if (flashes[i] <= 0) continue;
    k.glow(struck[i], 40 * u, Color.fromRGBO(170, 220, 255, .5 * flashes[i]));
    final ground = Offset(struck[i].dx + (i == 0 ? 5 : -3) * u, horizon);
    k.fill(_C1.boltPath(struck[i], ground, 31 + i, width: 1.6 * u, jag: .1, forks: 2), Color.fromRGBO(140, 200, 255, .5 * flashes[i]));
    k.fill(_C1.boltPath(struck[i], ground, 31 + i, width: .7 * u, jag: .1, forks: 2), Color.fromRGBO(240, 250, 255, flashes[i]));
  }
  final flash = max(flashes[0], flashes[1]);
  // The clouds, drifting: dark, their undersides lit when it strikes.
  for (final (y, wide, phase, seed) in const [(7.0, 46.0, .0, 3), (12.5, 38.0, .42, 8), (4.5, 30.0, .7, 5), (16.0, 34.0, .2, 11)]) {
    final at = Offset(-30 * u + (k.w + 60 * u) * k.loop(1, phase), y * u);
    k.fill(_C1.cloudPath(at.translate(0, .9 * u), wide * u, seed, lumps: 6), Color.lerp(const Color(0xFF1C465E), const Color(0xFFB8E2F8), flash)!);
    k.fill(_C1.cloudPath(at, wide * u, seed, lumps: 6), Color.lerp(const Color(0xFF081522), const Color(0xFF28506A), flash * .7)!);
  }
  // Rain slanting down, far off.
  final rain = Path();
  k.each(16, 9, (i, dice, life) {
    final x = k.w * (dice.nextDouble() * 1.2 - .1) - 8 * u * life, y = horizon * (life * 1.3 - .2);
    rain
      ..moveTo(x, y)
      ..lineTo(x - 1.4 * u, y + 4.4 * u);
  }, speed: 3);
  k.canvas.save();
  k.canvas.clipRect(Rect.fromLTRB(0, 0, k.w, horizon));
  k.stroke(rain, const Color(0x2CBFE3F2), .28 * u);
  // The chart's lines running out from the compass.
  final rose = Offset(77 * u, 16.5 * u), r = 12.6 * u;
  final rhumbs = Path();
  for (var i = 0; i < 16; i++) {
    final to = rose + Offset.fromDirection(2 * pi * i / 16 + pi / 16, 90 * u);
    rhumbs
      ..moveTo(rose.dx, rose.dy)
      ..lineTo(to.dx, to.dy);
  }
  k.stroke(rhumbs, const Color(0x1CE2B354), .25 * u);
  k.canvas.restore();

  // ---- The sea, the far swells first ----
  final depth = k.h - horizon;
  const layers = 7;
  for (var i = 0; i < layers; i++) {
    final f = i / (layers - 1), near = f * f;
    final y = horizon + depth * (.02 + .98 * pow(f, 1.25)) + (1 + 2 * near) * u * k.wave(1, i * .23);
    final tall = (1.6 + 7.5 * near) * u, long = (24 + 44 * f) * u;
    final roll = (i.isEven ? 1 : -1) * k.loop(1 + (i % 2)) + 0.0;
    if (i == 1) _c1QuestShip(k, Offset(47.5 * u, horizon + .6 * u), flash);
    final swell = _c1QuestSwell(k, y, tall, long, roll, i * .37);
    // Its foam along the crest, then the water under it.
    final lit = Color.lerp(const Color(0xFF3E88A8), foam, near)!;
    k.fill(swell, lit.withValues(alpha: .32 + .68 * near + .3 * flash * (1 - near)));
    k.fill(swell.shift(Offset(0, (.3 + 1.9 * near) * u)), Color.lerp(const Color(0xFF0A2236), const Color(0xFF1C6284), (near * .8 + (i.isEven ? .14 : 0)).clamp(0, 1))!);
    if (i >= layers - 2) {
      k.fill(swell.shift(Offset(0, (3.6 + 2.4 * near) * u)), Color.lerp(const Color(0xFF0C2C44), const Color(0xFF124A68), near)!);
    }
  }
  // The deep under the words, darker.
  k.shade(const [Color(0x00040A12), Color(0x8C040A12), Color(0x8C040A12), Color(0x10040A12)], area: Rect.fromLTRB(0, horizon, k.w, k.h), stops: const [0, .35, .7, 1]);
  k.vignette(night, .55);

  // ---- The compass rose ----
  k.glow(rose, r * 2.3, const Color(0x40E2B354));
  k.disc(rose, r * 1.06, const Color(0xE0081420));
  // Its rings and their marks.
  final marks = Path();
  for (var i = 0; i < 32; i++) {
    final a = 2 * pi * i / 32, from = rose + Offset.fromDirection(a, r * (i % 4 == 0 ? .86 : .93)), to = rose + Offset.fromDirection(a, r);
    marks
      ..moveTo(from.dx, from.dy)
      ..lineTo(to.dx, to.dy);
  }
  k.ring(rose, r * 1.04, dull, .9 * u);
  k.ring(rose, r * 1.04, brass, .5 * u);
  k.ring(rose, r * .8, brass, .3 * u);
  k.stroke(marks, brass, .35 * u);
  // The star: eight points, each half light and half dark.
  final light = Path(), dark = Path();
  for (var i = 0; i < 8; i++) {
    final main = i.isEven, a = -pi / 2 + i * pi / 4 + (main ? 0 : 0);
    final long = r * (main ? (i == 0 ? 1.34 : 1.12) : .68), waist = r * (main ? .17 : .12);
    final tip = rose + Offset.fromDirection(a, long);
    final left = rose + Offset.fromDirection(a - pi / 4, waist * 1.41), right = rose + Offset.fromDirection(a + pi / 4, waist * 1.41);
    (main ? light : dark)
      ..moveTo(rose.dx, rose.dy)
      ..lineTo(left.dx, left.dy)
      ..lineTo(tip.dx, tip.dy)
      ..close();
    (main ? dark : light)
      ..moveTo(rose.dx, rose.dy)
      ..lineTo(right.dx, right.dy)
      ..lineTo(tip.dx, tip.dy)
      ..close();
  }
  // The smaller points under the bigger.
  k.fill(dark, dull);
  k.fill(light, brass);
  final north = rose + Offset(0, -r * 1.34);
  k.stroke(
    Path()
      ..moveTo(rose.dx - r * .17, rose.dy - r * .17)
      ..lineTo(north.dx, north.dy)
      ..lineTo(rose.dx + r * .17, rose.dy - r * .17),
    bright,
    .3 * u,
  );
  // The needle, swinging as she rolls.
  _c1QuestAt(k, rose, -.3 + .46 * k.wave(1, .1) + .14 * k.wave(3, .2) + .04 * k.wave(7), () {
    k.fill(
      Path()
        ..moveTo(0, -r * .78)
        ..lineTo(r * .1, 0)
        ..lineTo(-r * .1, 0)
        ..close(),
      const Color(0xFFE2412E),
    );
    k.fill(
      Path()
        ..moveTo(0, -r * .78)
        ..lineTo(0, 0)
        ..lineTo(-r * .1, 0)
        ..close(),
      const Color(0xFFFF8A6A),
    );
    k.fill(
      Path()
        ..moveTo(0, r * .78)
        ..lineTo(r * .1, 0)
        ..lineTo(-r * .1, 0)
        ..close(),
      const Color(0xFFD8ECF4),
    );
  });
  k.disc(rose, r * .1, dull);
  k.disc(rose, r * .055, bright);
  k.sparkle(rose + Offset(-r * .72, -r * .74), 2.2 * u * k.pulse(2, .3), const Color(0xFFFFFFFF), halo: brass);
}

/// The ship on the horizon at [at] (her waterline), rocking; [flash] lights her sails when lightning strikes.
void _c1QuestShip(_C1 k, Offset at, double flash) {
  final u = k.u;
  const hull = Color(0xFF04080E);
  final lantern = at + Offset(8.4 * u, -5.4 * u + .9 * u * k.wave(1, .05));
  // Her lantern's light on the water.
  final glints = Path();
  for (var i = 0; i < 4; i++) {
    final wide = (3.4 - i * .6 + .8 * k.wave(3, i * .3)) * u;
    glints.addRRect(RRect.fromRectAndRadius(Rect.fromCenter(center: Offset(lantern.dx + .8 * u * k.wave(2, i * .4), at.dy + (2.2 + i * 1.7) * u), width: wide, height: .5 * u), Radius.circular(.3 * u)));
  }
  k.fill(glints, const Color(0xA0FFA640));
  _c1QuestAt(k, at + Offset(0, .7 * u * k.wave(1, .05)), .055 * k.wave(1, .3), () {
    final sails = Path(), lit = Path(), spars = Path();
    // Three masts, two sails each, bellied by the wind.
    for (final (x, tall, wide) in const [(-4.8, 10.5, 5.2), (.2, 13.5, 6.4), (5.0, 9.5, 4.6)]) {
      spars
        ..moveTo(x * u, -1.5 * u)
        ..lineTo(x * u, -tall * u);
      for (final (from, to, part) in [(.2, .58, 1.0), (.62, .93, .74)]) {
        final top = -tall * to * u - 1.2 * u, bottom = -tall * from * u - 1.2 * u, half = wide * part * u / 2, belly = 1.1 * u;
        final sail = Path()
          ..moveTo(x * u - half, top)
          ..lineTo(x * u + half, top)
          ..quadraticBezierTo(x * u + half - belly, (top + bottom) / 2, x * u + half * 1.06, bottom)
          ..quadraticBezierTo(x * u - belly * .6, bottom - belly * .5, x * u - half * 1.06, bottom)
          ..quadraticBezierTo(x * u - half - belly, (top + bottom) / 2, x * u - half, top)
          ..close();
        sails.addPath(sail, Offset.zero);
        lit.addRect(Rect.fromLTRB(x * u - half, top, x * u - half * .3, bottom));
      }
    }
    // The jib to her bowsprit.
    sails
      ..moveTo(-13.6 * u, -4.2 * u)
      ..lineTo(-5.2 * u, -10 * u)
      ..lineTo(-5.6 * u, -3.4 * u)
      ..close();
    k.stroke(spars, hull, .5 * u);
    k.fill(sails, Color.lerp(const Color(0xFF142E42), const Color(0xFFCFEAF6), flash * .85)!);
    k.canvas.save();
    k.canvas.clipPath(sails);
    k.fill(lit, Color.lerp(const Color(0xFF1E425A), const Color(0xFFFFFFFF), flash)!);
    k.canvas.restore();
    // The hull: a raised bow and a stern castle.
    k.fill(
      Path()
        ..moveTo(-14 * u, -4.4 * u)
        ..lineTo(-9.4 * u, -2.6 * u)
        ..lineTo(5.4 * u, -2.2 * u)
        ..lineTo(5.8 * u, -4.4 * u)
        ..lineTo(10.4 * u, -4.8 * u)
        ..lineTo(9.4 * u, .9 * u)
        ..lineTo(-7.6 * u, .9 * u)
        ..quadraticBezierTo(-9.6 * u, -.6 * u, -10.2 * u, -2.4 * u)
        ..close(),
      hull,
    );
    k.line(Offset(-9.2 * u, -2.4 * u), Offset(10 * u, -2 * u), Color.lerp(const Color(0xFF1E4258), const Color(0xFFCFEAF6), flash)!, .3 * u);
    // Her windows and her flag.
    k.canvas.drawRect(Rect.fromLTRB(6.6 * u, -3.5 * u, 7.5 * u, -2.7 * u), k._fill..color = const Color(0xFFFFB04A));
    k.canvas.drawRect(Rect.fromLTRB(8.2 * u, -3.6 * u, 9.1 * u, -2.8 * u), k._fill..color = const Color(0xFFFFB04A));
    final wave = k.wave(4);
    k.fill(
      Path()
        ..moveTo(.2 * u, -13.6 * u)
        ..quadraticBezierTo(2 * u, (-14.6 + .5 * wave) * u, 4.6 * u, (-13.4 - .5 * wave) * u)
        ..lineTo(3.4 * u, (-12.7 - .3 * wave) * u)
        ..lineTo(4.4 * u, (-11.9 - .4 * wave) * u)
        ..quadraticBezierTo(2 * u, (-12.8 + .5 * wave) * u, .2 * u, -11.9 * u)
        ..close(),
      const Color(0xFFB8202A),
    );
  });
  k.glow(lantern, 6.5 * u, Color.fromRGBO(255, 160, 60, .65 + .12 * k.wave(5)));
  k.disc(lantern, .7 * u, const Color(0xFFFFE9B0));
}

void _c1QuestCorsairFront(_C1 k) {
  final u = k.u;
  const foam = Color(0xFFCDEFF8);
  // Spray thrown up from the nearest waves, in the bottom corners.
  k.each(16, 53, (i, dice, life) {
    final left = i.isEven, from = Offset(left ? (2 + 22 * dice.nextDouble()) * u : k.w - (2 + 22 * dice.nextDouble()) * u, k.h + u);
    final throwX = (left ? 1 : -1) * (2 + 8 * dice.nextDouble()) * u, up = (12 + 16 * dice.nextDouble()) * u;
    final at = from + Offset(throwX * life, -up * 4 * life * (1 - life));
    final size = (.35 + .7 * dice.nextDouble()) * u * (1 - life * .5);
    k.disc(at, size, foam.withValues(alpha: .85 * (1 - life)));
    if (i % 4 == 0) k.line(at, at + Offset(-throwX * .12, up * .1 * (1 - 2 * life)), foam.withValues(alpha: .4 * (1 - life)), size);
  }, speed: 2);
  // A rope hanging across the top corner, swinging.
  final a = Offset(-2 * u, 17 * u), b = Offset(30 * u, -2 * u), sag = Offset(8 * u + 2 * u * k.wave(1), 2.5 * u + 1.6 * u * k.wave(1, .2));
  final mid = Offset.lerp(a, b, .5)! + sag;
  final rope = Path()
    ..moveTo(a.dx, a.dy)
    ..quadraticBezierTo(mid.dx, mid.dy, b.dx, b.dy);
  k.stroke(rope, const Color(0xFF3A2A16), 2.3 * u);
  k.stroke(rope, const Color(0xFFB8935A), 1.6 * u);
  // Its twist.
  final twist = Path();
  for (var i = 1; i < 16; i++) {
    final f = i / 16, p = Offset.lerp(Offset.lerp(a, mid, f)!, Offset.lerp(mid, b, f)!, f)!;
    twist
      ..moveTo(p.dx - .6 * u, p.dy - .5 * u)
      ..lineTo(p.dx + .5 * u, p.dy + .6 * u);
  }
  k.stroke(twist, const Color(0xFF6A4E28), .4 * u);
  // A gull flying across, once a loop.
  final life = k.loop(1, .3);
  if (life < .5) {
    final f = life / .5;
    final at = Offset(k.w * (-.12 + 1.24 * f), 44 * u - 22 * u * f + 5 * u * sin(2 * pi * f));
    final flap = sin(2 * pi * f * 4);
    _c1QuestAt(k, at, -.22, () {
      k.fill(_c1QuestGull(13 * u, flap).shift(Offset(.4 * u, .6 * u)), const Color(0xB0061018));
      k.fill(_c1QuestGull(13 * u, flap), const Color(0xFFEAF4F8));
      // Dark tips to its wings, and a beak.
      for (final side in const [-1.0, 1.0]) {
        k.line(Offset(side * 6.5 * u, -flap * 2.6 * u), Offset(side * 5 * u, -flap * 2.2 * u - .5 * u), const Color(0xFF2A3440), .7 * u);
      }
      k.line(Offset(.9 * u, .5 * u), Offset(2 * u, .9 * u), const Color(0xFFFFB040), .5 * u);
    });
  }
}

// ---- Phoenix ----
// A phoenix rising over the banner, its spread wings made of flame feathers in bands (crimson, orange, gold, a white
// heart) and beating slowly; a crested head with a bright eye; and a long tail of fire sweeping down the card's right
// side to curl at its end. Embers glow along the bottom. In front: burning feathers drifting down, embers rising.

/// The feathers of one wing ([side] 1 the right, -1 the left) from the shoulder [from], added to [paths] by band
/// (outer to inner). [beat]: -1 the wing down, 1 up.
void _c1QuestWing(_C1 k, List<Path> paths, Offset from, double side, double beat, double lag) {
  final u = k.u;
  Offset dir(double a) => Offset(side * cos(a), sin(a));
  final upper = -.5 - .36 * beat, fore = upper - .1 - .34 * lag;
  final elbow = from + dir(upper) * (10.5 * u), wrist = elbow + dir(fore) * (11.5 * u);
  double angle(Offset d) => atan2(d.dy, d.dx);
  void feather(int band, Offset base, double a, double long, double wide) => paths[band].addPath(_C1.petalPath(base, angle(dir(a)), long, wide), Offset.zero);
  // The long feathers of the hand, fanned from straight out to down.
  const hand = 7;
  for (var i = 0; i < hand; i++) {
    final f = i / (hand - 1), a = fore - .25 + 1.5 * f + .1 * lag * (1 - f), long = (17 - 5 * f) * u;
    final base = wrist - dir(fore) * (2.2 * u * f);
    feather(0, base, a, long, 4.4 * u);
    feather(1, base, a, long * .74, 3.2 * u);
    feather(2, base, a, long * .46, 2.2 * u);
  }
  // The feathers along the arm, hanging down and out.
  const arm = 8;
  for (var i = 0; i < arm; i++) {
    final f = i / (arm - 1);
    final base = f < .5 ? Offset.lerp(from, elbow, f * 2)! : Offset.lerp(elbow, wrist, f * 2 - 1)!;
    final a = 1.55 - .55 * f + .12 * beat, long = (9 + 5.5 * f) * u;
    feather(0, base, a, long, 4.6 * u);
    feather(1, base, a, long * .72, 3.4 * u);
    feather(2, base, a, long * .44, 2.4 * u);
  }
  // The arm itself: the hot leading edge.
  paths[3]
    ..moveTo(from.dx, from.dy + 1.6 * u)
    ..lineTo(from.dx, from.dy - 1.4 * u)
    ..quadraticBezierTo(elbow.dx, elbow.dy - 2.2 * u, wrist.dx + side * 1.4 * u, wrist.dy - .6 * u)
    ..quadraticBezierTo(elbow.dx, elbow.dy + 1.3 * u, from.dx, from.dy + 1.6 * u)
    ..close();
}

/// A ribbon of fire along the curve from [a] by [b] and [c] to [d]: [wide] at its root, a point at its end, with a
/// wave running down it. [band]: how much of its width to draw (1 the outer colour, less for the hotter ones inside).
Path _c1QuestFireTail(_C1 k, Offset a, Offset b, Offset c, Offset d, double wide, double band, double phase, [double curl = 0]) {
  final u = k.u;
  const steps = 30;
  final left = <Offset>[], right = <Offset>[];
  Offset curve(double s) {
    final m = 1 - s;
    return a * (m * m * m) + b * (3 * m * m * s) + c * (3 * m * s * s) + d * (s * s * s);
  }

  // Where the end of it winds into a curl: round a middle beside the curve, tighter as it goes.
  const from = .74;
  final start = curve(from), heading = curve(from + .01) - curve(from - .01);
  final normal0 = Offset(-heading.dy, heading.dx) / max(heading.distance, 1e-6) * curl, round = 6.5 * u;
  final middle = start + normal0 * round, angle0 = atan2(-normal0.dy, -normal0.dx);
  Offset at(double s) {
    if (curl == 0 || s <= from) return curve(s);
    final e = (s - from) / (1 - from), turn = angle0 + curl * e * 4.6;
    return middle + Offset(cos(turn), sin(turn)) * (round * (1 - .62 * e)) + normal0 * (round * .5 * e);
  }

  for (var i = 0; i <= steps; i++) {
    final s = i / steps;
    final here = at(s), ahead = at(min(1, s + .02)), behind = at(max(0, s - .02));
    final along = ahead - behind, normal = Offset(-along.dy, along.dx) / max(along.distance, 1e-6);
    final swing = normal * (1.7 * u * s * (1 - s * .6) * sin(2 * pi * (s * 2.2 - k.loop(2, phase))));
    // Licks of flame down its sides: the width flutters.
    final flutter = 1 + .32 * sin(2 * pi * (s * 6 - k.loop(3, phase))) * (band > .9 ? 1 : .5);
    final half = wide / 2 * band * pow(1 - s, .5) * (.4 + .6 * sin(pi / 2 * min(1, s * 5 + .1))) * flutter + (band > .9 ? .1 * u : 0);
    left.add(here + swing + normal * half);
    right.add(here + swing - normal * half);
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

void _c1QuestPhoenix(_C1 k) {
  final u = k.u;
  const crimson = Color(0xFFB8161C), scarlet = Color(0xFFE8361C), orange = Color(0xFFFF8A1E), gold = Color(0xFFFFD24A), white = Color(0xFFFFF8DC);
  k.shade(const [Color(0xF0160604), Color(0xCC1A0705), Color(0x001A0705)], area: Rect.fromLTRB(0, 0, k.w, 56 * u), stops: const [0, .6, 1]);
  final beat = k.wave(2), lag = k.wave(2, -.14);
  final body = Offset(71 * u, 21.5 * u - 1.3 * u * beat);
  // The light it throws.
  k.glow(body, 52 * u, Color.fromRGBO(255, 90, 20, .38 + .06 * k.pulse(2)));
  k.glow(body + Offset(0, -2 * u), 24 * u, Color.fromRGBO(255, 170, 50, .5 + .08 * k.pulse(4)));
  k.speedLines(body, 20 * u, 46 * u, 22, 4, const Color(0x1CFFC870), spin: .16 * k.wave(1), thick: 1.5);

  // The tail: three ribbons of fire down the right side, the longest curling at its end.
  final root = body + Offset(.5 * u, 4.5 * u);
  final low = min(k.h - 16 * u, 124 * u), reach = low - root.dy;
  for (final (band, color) in const [(1.0, crimson), (.7, scarlet), (.42, orange), (.18, gold)]) {
    k.fill(_c1QuestFireTail(k, root, root + Offset(9 * u, reach * .22), Offset(101 * u, root.dy + reach * .5), Offset(92 * u, low - reach * .2), 8.5 * u, band, .5), band == 1 ? const Color(0xFF8A1018) : color);
    k.fill(_c1QuestFireTail(k, root, root + Offset(4 * u, reach * .3), Offset(104 * u, root.dy + reach * .62), Offset(88 * u, low), 12.5 * u, band, .0, 1), color);
    k.fill(_c1QuestFireTail(k, root, root + Offset(-2 * u, reach * .2), Offset(86 * u, root.dy + reach * .26), Offset(95 * u, root.dy + reach * .5), 7 * u, band, .25, -1), band == 1 ? scarlet : color);
  }

  // The wings.
  final bands = [Path(), Path(), Path(), Path()];
  for (final side in const [-1.0, 1.0]) {
    _c1QuestWing(k, bands, body + Offset(side * 2.2 * u, -2.6 * u), side, beat, lag);
  }
  k.fill(bands[0].shift(Offset(0, .8 * u)), const Color(0xFF5A0A10));
  k.fill(bands[0], crimson);
  k.fill(bands[1], orange);
  k.fill(bands[2], gold);
  k.fill(bands[3], white);

  // Flames coming off the wings' leading edges.
  k.each(10, 16, (i, dice, life) {
    final side = i.isEven ? -1.0 : 1.0, out = (5 + 20 * dice.nextDouble()) * u;
    final from = body + Offset(side * out, -(5 + out * .42) * u / u - 3 * u * beat * out / (25 * u));
    final size = (2.2 + 2 * dice.nextDouble()) * u * (1 - life);
    k.fill(_c1QuestFlame(from + Offset(side * 2 * u * life, -9 * u * life), size * 2.2, size * .7, side * .6 + sin(2 * pi * life)), i % 3 == 0 ? gold : orange);
  }, speed: 3);

  // The body: a white-hot heart in gold and orange, the neck curving up to the head.
  final chest = Path()
    ..moveTo(body.dx, body.dy - 7 * u)
    ..cubicTo(body.dx + 5.4 * u, body.dy - 4 * u, body.dx + 4.4 * u, body.dy + 4 * u, body.dx + .6 * u, body.dy + 8.6 * u)
    ..cubicTo(body.dx - 4.4 * u, body.dy + 4 * u, body.dx - 5.4 * u, body.dy - 4 * u, body.dx, body.dy - 7 * u);
  k.fill(chest, orange);
  _c1QuestAt(k, body + Offset(0, .6 * u), 0, () => k.fill(chest.shift(-body), gold), sx: .72, sy: .8);
  _c1QuestAt(k, body + Offset(0, .2 * u), 0, () => k.fill(chest.shift(-body), white), sx: .4, sy: .56);
  final head = body + Offset(-2.6 * u, -11.6 * u + .5 * u * lag);
  final neck = Path()
    ..moveTo(body.dx - 2.4 * u, body.dy - 4.6 * u)
    ..quadraticBezierTo(body.dx - 1.2 * u, body.dy - 8.6 * u, head.dx - 1.6 * u, head.dy + .8 * u)
    ..lineTo(head.dx + 2 * u, head.dy + .6 * u)
    ..quadraticBezierTo(body.dx + 3 * u, body.dy - 8 * u, body.dx + 2.6 * u, body.dy - 4.6 * u)
    ..close();
  k.fill(neck, orange);
  // The crest: plumes streaming back from the head.
  final crest = Path(), crestHot = Path();
  for (var i = 0; i < 3; i++) {
    final a = -.5 - i * .42 + .12 * k.wave(2, .2 + i * .1), long = (9.5 - i * 1.6) * u;
    crest.addPath(_C1.petalPath(head + Offset(.6 * u, -.8 * u), a, long, 2.6 * u), Offset.zero);
    crestHot.addPath(_C1.petalPath(head + Offset(.6 * u, -.8 * u), a, long * .6, 1.4 * u), Offset.zero);
    k.disc(head + Offset(.6 * u, -.8 * u) + Offset.fromDirection(a, long), .9 * u, gold);
  }
  k.fill(crest, scarlet);
  k.fill(crestHot, gold);
  // The head, the hooked beak and the eye.
  k.disc(head, 2.7 * u, orange);
  k.disc(head + Offset(-.3 * u, .2 * u), 1.9 * u, gold);
  k.fill(
    Path()
      ..moveTo(head.dx - 2 * u, head.dy - 1.3 * u)
      ..quadraticBezierTo(head.dx - 5.4 * u, head.dy - .6 * u, head.dx - 5.8 * u, head.dy + 2.2 * u)
      ..quadraticBezierTo(head.dx - 4 * u, head.dy + .8 * u, head.dx - 2 * u, head.dy + 1.2 * u)
      ..close(),
    const Color(0xFFFFF0B0),
  );
  k.line(head + Offset(-5.2 * u, .5 * u), head + Offset(-2.2 * u, .1 * u), const Color(0xFFB8620C), .3 * u);
  k.disc(head + Offset(-.5 * u, -.5 * u), .95 * u, const Color(0xFF3A0A06));
  k.fill(_C1.sparklePath(head + Offset(-.5 * u, -.5 * u), 1.7 * u * (.75 + .25 * k.pulse(3))), const Color(0xFFFFFFFF));

  // Embers glowing along the bottom, in the ash.
  k.shade(const [Color(0x00FF4A14), Color(0x50FF4A14)], area: Rect.fromLTRB(0, k.h - 30 * u, k.w, k.h));
  k.fill(k.ridgePath(k.h - 2 * u, 7 * u, 12), const Color(0xFF1A0705));
  final coals = Random(5);
  for (var i = 0; i < 12; i++) {
    final at = Offset(k.w * (i + coals.nextDouble()) / 12, k.h - (1 + 4.5 * coals.nextDouble()) * u), glow = k.pulse(2, coals.nextDouble());
    k.canvas.drawOval(Rect.fromCenter(center: at, width: (2.4 + 2 * coals.nextDouble()) * u, height: 1.1 * u), k._fill..color = Color.lerp(const Color(0xFF8A1A0C), const Color(0xFFFFA030), glow)!);
  }
  k.vignette(const Color(0xFF080201), .4);
}

void _c1QuestPhoenixFront(_C1 k) {
  final u = k.u;
  // Burning feathers drifting down, rocking as they fall.
  k.each(5, 27, (i, dice, life) {
    final x = k.w * (.08 + .84 * dice.nextDouble()) + 9 * u * sin(2 * pi * (life * 2 + dice.nextDouble()));
    final at = Offset(x, k.h * (life * 1.2 - .1));
    final long = (7 + 3 * dice.nextDouble()) * u, rock = .9 * sin(2 * pi * (life * 2 + dice.nextDouble())) + (i.isEven ? .5 : -.5);
    _c1QuestAt(k, at, rock, () {
      k.glow(Offset(0, -long * .5), long * .9, const Color(0x50FF6A1E));
      k.fill(_C1.petalPath(Offset.zero, -pi / 2, long, long * .34), const Color(0xFFE8361C));
      k.fill(_C1.petalPath(Offset(0, -long * .12), -pi / 2, long * .7, long * .2), const Color(0xFFFF9A2A));
      k.line(Offset(0, long * .16), Offset(0, -long * .82), const Color(0xFFFFE9A8), .3 * u);
      // It's still alight at its tip.
      final flick = .8 + .2 * sin(2 * pi * (life * 9 + i));
      k.fill(_c1QuestFlame(Offset(0, -long * .86), long * .42 * flick, long * .13, -rock), const Color(0xFFFFD24A));
    });
  });
  // Embers rising up the edges.
  k.each(13, 35, (i, dice, life) {
    final inset = (2 + 16 * dice.nextDouble() * dice.nextDouble()) * u;
    final at = Offset((i.isEven ? inset : k.w - inset) + 3 * u * sin(2 * pi * (life * 2 + i * .3)), k.h * (1.03 - 1.1 * life));
    final fade = sin(pi * life), size = (.35 + .55 * dice.nextDouble()) * u;
    k.glow(at, size * 5, Color.fromRGBO(255, 110, 30, .5 * fade));
    k.disc(at, size, Color.fromRGBO(255, 226, 150, fade));
  });
}
