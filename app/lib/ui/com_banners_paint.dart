part of 'card_styles.dart';

/// Rolls the same numbers every time, for things strewn about a painting.
class _Dice {
  _Dice(int seed) : _at = (seed * 7919 + 101) % 2147483646 + 1;
  int _at;

  /// From 0 to 1.
  double get roll => (_at = _at * 48271 % 2147483647) / 2147483647;
  double between(double low, double high) => low + (high - low) * roll;
  bool chance(double of) => roll < of;
}

/// What a landscape in thick paint is made of (com_banners_painted.dart): flat patches of a few tones each, with the
/// uneven edges a brush leaves. All of it is meant for the pieces that are kept as pictures (see [_ComArt.still]).
extension _Paint on _BannerArt {
  void _lay(Path path, int color) => c.drawPath(path, pen(color));

  /// The outline through [points] with a brush's uneven edge, [rough] units off at most.
  Path _ragged(List<double> points, double rough, int seed, {double step = 2.4, Path? into}) {
    final d = _Dice(seed), path = into ?? Path(), n = points.length ~/ 2;
    for (int i = 0; i < n; i++) {
      final from = Offset(points[i * 2], points[i * 2 + 1]);
      final to = Offset(points[(i + 1) % n * 2], points[(i + 1) % n * 2 + 1]);
      final way = to - from, long = way.distance, cuts = max(1, (long / step).round());
      final side = long == 0 ? Offset.zero : Offset(-way.dy, way.dx) / long;
      for (int j = 0; j < cuts; j++) {
        final p = from + way * (j / cuts) + side * (rough * (d.roll * 2 - 1));
        i == 0 && j == 0 ? path.moveTo(p.dx, p.dy) : path.lineTo(p.dx, p.dy);
      }
    }
    return path..close();
  }

  /// One stroke of the brush round ([x], [y]), [l] long and [t] thick, thin and frayed at its ends.
  void _stroke(Path path, double x, double y, double l, double t, double turn, _Dice d) {
    final n = (l / 2.6).clamp(5, 60).round(), along = Offset.fromDirection(turn), side = Offset(-along.dy, along.dx);
    Offset at(double s, double way) {
      final half = t / 2 * pow(sin(pi * (.06 + .88 * s)), .6) * d.between(.6, 1.12);
      final fray = (s < .2 || s > .8) ? d.between(-.05, .05) : 0.0;
      return Offset(x, y) + along * (l * (s - .5 + fray)) + side * (half * way);
    }

    for (int i = 0; i <= n; i++) {
      final p = at(i / n, -1);
      i == 0 ? path.moveTo(p.dx, p.dy) : path.lineTo(p.dx, p.dy);
    }
    for (int i = n; i >= 0; i--) {
      final p = at(i / n, 1);
      path.lineTo(p.dx, p.dy);
    }
    path.close();
  }

  /// Spray or foam along [y], [w] wide.
  void _heapRow(double x, double y, double w, int color, int seed) {
    final d = _Dice(seed), path = Path();
    for (int i = 0; i < w / 4; i++) {
      _heap(path, x + w * d.between(-.5, .5), y + d.between(-3, 2), d.between(2, 5), d);
    }
    _lay(path, color);
  }

  /// The sky down to [to], its last colour carried on below it, so no ragged edge drawn over it leaves a gap.
  void _heaven(List<int> colors, {required double to, List<double>? stops}) {
    box(-4, to - 1, end + 8, 160 - to, colors.last);
    _wash(colors, to: to, stops: stops);
  }

  /// [n] strokes strewn between [top] and [bottom], lying with the ground and growing towards the front.
  void _brushed(
    double Function(double x) top,
    double bottom,
    int n,
    int color,
    int seed, {
    double long = 44,
    double thick = 5,
    double lean = 0,
    double from = 0,
    double? to,
    double near = 1,
  }) {
    final d = _Dice(seed), path = Path(), right = to ?? end;
    for (int i = 0; i < n; i++) {
      final x = d.between(from, right), deep = pow(d.roll, near).toDouble(), y0 = top(x);
      final slope = atan((top(x + 6) - top(x - 6)) / 12), size = .35 + .75 * deep;
      _stroke(path, x, y0 + 1 + (bottom - y0) * deep, long * size * d.between(.5, 1.3), thick * size * d.between(.5, 1.3),
          slope * (1 - deep * .5) + lean + d.between(-.05, .05), d);
    }
    _lay(path, color);
  }

  /// Everything under [top], down to the foot of the banner.
  Path _under(double Function(double x) top, {double rough = .5, int seed = 1, double step = 3, double foot = 156}) {
    final d = _Dice(seed), path = Path()..moveTo(-6, foot);
    for (double x = -6; x <= end + 6; x += step) {
      path.lineTo(x, top(x) + rough * (d.roll * 2 - 1));
    }
    return path
      ..lineTo(end + 6, foot)
      ..close();
  }

  void _shadeDown(Path path, List<int> colors, double from, double to) => c.drawPath(
    path,
    pen(0xffffffff)
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [for (final color in colors) Color(color)],
      ).createShader(Rect.fromLTRB(0, from, end, to)),
  );

  /// Snow or sand in [rows] of drifts, one before the other, from [top] down. [tones]: the light on their crests, their
  /// body, and the shade at their foot.
  void _drifts(double Function(double x) top, int rows, double gap, List<int> tones, int seed, {double swell = 6}) {
    for (int r = 0; r < rows; r++) {
      double crest(double u) => top(u) + gap * r * (1 + .16 * r) + (r == 0 ? 0 : _land(u, swell * (.7 + .2 * r), seed + r * 2.7));
      final from = top(mid) + gap * r * (1 + .16 * r), shape = _under(crest, rough: .7, seed: seed + r);
      _shadeDown(shape, [tones[1], tones[2]], from - 2, from + gap * 1.9);
      c.save();
      c.clipPath(shape);
      double foot(double u) => crest(u) + gap * .8;
      _brushed(foot, 156, (end / 60).round(), _mix(tones[2], tones[1], .4), seed + 10 + r, long: 130, thick: 12);
      _brushed(crest, from + gap * .5, (end / 24).round(), _mix(tones[0], tones[1], .5), seed + 20 + r, long: 120, thick: 9);
      _brushed(crest, from + gap * .3, (end / 20).round(), tones[0], seed + 30 + r, long: 100, thick: 5);
      c.restore();
    }
  }

  /// A band of haze, thickest at [y].
  void _haze(double y, double high, int color) {
    final rect = Rect.fromLTRB(0, y - high, end, y + high * .8);
    c.drawRect(
      rect,
      pen(0xffffffff)
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          stops: const [0, .56, 1],
          colors: [Color(color & 0xffffff), Color(color), Color(color & 0xffffff)],
        ).createShader(rect),
    );
  }

  /// One billow with smaller ones round its upper edge.
  void _heap(Path path, double x, double y, double r, _Dice d, {double flat = .86}) {
    path.addOval(Rect.fromCenter(center: Offset(x, y), width: r * 2, height: r * 2 * flat));
    final n = (6 + r / 3.2).clamp(6, 13).round();
    for (int i = 0; i < n; i++) {
      final a = -pi * 1.2 + (i + d.roll * .8) / n * pi * 1.4, s = r * d.between(.17, .4), out = r - s * d.between(.1, .5);
      path.addOval(Rect.fromCircle(center: Offset(x + cos(a) * out, y + sin(a) * out * flat), radius: s));
    }
  }

  /// A towering cloud standing on [y], [w] wide and [h] high. [tones] go from its shadow to its light, which comes from
  /// the left (-1) or the right (1). It's painted in three heaps, one before the other, each a few patches of light.
  void _cumulus(double x, double y, double w, double h, List<int> tones, int seed, {double sun = -1, double lean = 0}) {
    final d = _Dice(seed), towers = [for (int i = 0; i < 3; i++) (d.between(-.75, .75), d.between(.25, .5), d.between(.6, 1))];
    double crown(double u) {
      var high = .16 * (1 - u * u);
      for (final (at, wide, tall) in towers) {
        high = max(high, tall * exp(-pow((u - at) / wide, 2)) * (1 - pow(u.abs(), 3)));
      }
      return high;
    }

    for (int heap = 0; heap < 3; heap++) {
      final puffs = <(double, double, double)>[], reach = 1 - heap * .3, n = (5 + 5 * w / h * reach).clamp(6, 22).round();
      for (int i = 0; i < n; i++) {
        final u = -1 + 2 * (i + d.roll) / n, high = crown(u) * reach;
        for (double v = high; v > -.12; v -= .24) {
          final r = h * (v == high ? d.between(.08, .17) : d.between(.17, .27)) * (1 - heap * .14);
          puffs.add((x + u * w / 2 + lean * v * h, y - v * h * .86, r));
        }
      }
      for (final (i, tone) in tones.indexed) {
        final s = i / (tones.length - 1), path = Path();
        for (final (px, py, r) in puffs) {
          if (i > 1 && !d.chance(1 - .4 * s)) continue;
          _heap(path, px + sun * r * .8 * s, py - r * .5 * s, r * (1 - .44 * s), d);
        }
        _lay(path, heap == 0 || i > 0 ? tone : _mix(tone, tones[1], .4));
      }
    }
  }

  /// Broad, faint strokes that keep a sky or a sea from being one smooth fade.
  void _wisps(int n, List<int> colors, int seed, {double y = 0, double y2 = 100, double turn = -.12, double long = 150, double thick = 14}) {
    final d = _Dice(seed);
    for (final color in colors) {
      final path = Path();
      for (int i = 0; i < n; i++) {
        final x = d.between(0, end), v = d.between(y, y2), l = long * d.between(.5, 1.2);
        for (int j = 0; j < 3; j++) {
          _stroke(path, x + l * d.between(-.3, .3), v + thick * d.between(-.5, .5), l * d.between(.4, 1), thick * d.between(.3, .9), turn + d.between(-.05, .05), d);
        }
      }
      _lay(path, color);
    }
  }

  /// Slashes of wind and falling light across the sky.
  void _slashes(int n, int color, int seed, {double turn = -.42, double low = 90, double from = 0, double? to}) {
    final d = _Dice(seed), path = Path();
    for (int i = 0; i < n; i++) {
      final x = d.between(from, to ?? end), y = d.between(4, low), l = d.between(12, 46);
      final way = Offset.fromDirection(turn + d.between(-.05, .05), l), side = Offset(-way.dy, way.dx) / l * d.between(.4, 1.1);
      path
        ..moveTo(x, y)
        ..lineTo(x + way.dx * .7 + side.dx, y + way.dy * .7 + side.dy)
        ..lineTo(x + way.dx, y + way.dy)
        ..lineTo(x + way.dx * .6 - side.dx, y + way.dy * .6 - side.dy)
        ..close();
    }
    _lay(path, color);
  }

  void _gulls(double x, double y, int n, int color, int seed) {
    final d = _Dice(seed);
    for (int i = 0; i < n; i++) {
      final u = x + d.between(-34, 34), v = y + d.between(-12, 12), s = d.between(1.6, 3.4);
      c.drawPath(
        Path()
          ..moveTo(u - s, v - s * .3)
          ..quadraticBezierTo(u - s * .4, v - s * .5, u, v)
          ..quadraticBezierTo(u + s * .4, v - s * .6, u + s, v - s * .5),
        pen(color, .7),
      );
    }
  }

  // --- Mountains ------------------------------------------------------------------------------------------------------

  /// From [from] to [to], uneven like rock.
  List<Offset> _craggy(Offset from, Offset to, double rough, _Dice d, {int splits = 4}) {
    var line = [from, to];
    for (int i = 0; i < splits; i++) {
      final next = <Offset>[line.first];
      for (int j = 1; j < line.length; j++) {
        final way = line[j] - line[j - 1];
        next
          ..add(line[j - 1] + way * d.between(.4, .6) + Offset(-way.dy, way.dx) * (rough * (d.roll * 2 - 1)))
          ..add(line[j]);
      }
      line = next;
    }
    return line;
  }

  /// A mountain with its foot at [y]. [tones]: its shaded side, its lit side, the snow in the shade and in the light.
  /// [snow] is how far down that goes, from 0 to 1.
  void _mountain(double x, double y, double w, double h, List<int> tones, int seed, {double sun = -1, double snow = .5, double aside = 0}) {
    final d = _Dice(seed), top = Offset(x + aside * w, y - h);
    final lit = _craggy(top, Offset(x + sun * w * d.between(.5, .62), y), .13, d);
    final dim = _craggy(top, Offset(x - sun * w * d.between(.5, .62), y), .13, d);
    final crest = _craggy(top, Offset(x - sun * w * d.between(.02, .2), y), .24, d);
    _lay(Path()..addPolygon([...lit, ...dim.reversed], true), tones[0]);
    _lay(Path()..addPolygon([...lit, ...crest.reversed], true), tones[1]);
    // Down a face: [s] from the summit to the foot, [u] from its outer edge to the crest.
    Offset on(List<Offset> edge, double s, double u) {
      Offset along(List<Offset> line) {
        final at = s.clamp(0.0, 1.0).toDouble() * (line.length - 1), i = min(at.floor(), line.length - 2);
        return Offset.lerp(line[i], line[i + 1], at - i)!;
      }

      return Offset.lerp(along(edge), along(crest), u)!;
    }

    for (final (edge, color, other, deep) in [(dim, tones[2], tones[0], snow * .86), (lit, tones[3], tones[1], snow)]) {
      if (snow > 0) {
        final cap = <Offset>[for (double s = 0; s < deep; s += .06) on(edge, s, 0)];
        const teeth = 11;
        for (int i = 0; i <= teeth; i++) {
          cap.add(on(edge, deep * (i.isEven ? d.between(.95, 1.3) : d.between(.5, .8)), i / teeth));
        }
        for (double s = deep * .9; s > 0; s -= .06) {
          cap.add(on(edge, s, 1));
        }
        _lay(Path()..addPolygon(cap, true), color);
      }
      // Gullies down the face, and snow left lying in them further down.
      final gully = Path(), left = Path();
      for (int i = 0; i < 9; i++) {
        final u = d.between(.08, .94), s = d.between(.1, .7), l = d.between(.14, .34), wide = d.between(.02, .07);
        (snow > 0 && s > deep * .8 ? left : gully).addPolygon([
          on(edge, s, u),
          on(edge, s + l * .5, u + wide),
          on(edge, s + l, u + wide * .4),
          on(edge, s + l * .6, u - wide * .5),
        ], true);
      }
      _lay(gully, _mix(other, color, .35));
      if (snow > 0) _lay(left, color);
    }
  }

  // --- Trees ----------------------------------------------------------------------------------------------------------

  /// A bough from ([x], [y]), [w] out (to the left when negative), its needles hanging in uneven tufts.
  void _needles(Path path, double x, double y, double w, double droop, double thick, _Dice d) {
    final n = (w.abs() / 3.1).clamp(2, 14).round();
    double sag(double s) => y + droop * s * s;
    path.moveTo(x, y);
    for (int i = 1; i <= n; i++) {
      final s = i / n;
      path.lineTo(x + w * s, sag(s) - thick * (.34 * sin(pi * s) - .26 * (d.roll - .5)));
    }
    path.lineTo(x + w * 1.06, sag(1) + thick * d.between(.1, .34));
    for (int i = n; i > 0; i--) {
      final s = (i - d.between(.3, .7)) / n, drop = thick * (.3 + .7 * sin(pi * (.16 + .74 * s)));
      path
        ..lineTo(x + w * (s + d.between(.1, .3) / n), sag(s) + drop * d.between(.8, 1.16))
        ..lineTo(x + w * (s - d.between(.1, .3) / n), sag(s) + drop * d.between(.56, .84));
    }
    path.close();
  }

  /// A tall conifer on ([x], [y]). [tones]: the needles in the shade, by day, in the light, and the snow on them (0 for
  /// none). The lowest [bare] of it is trunk.
  void _pine(
    double x,
    double y,
    double h,
    List<int> tones,
    int seed, {
    double sun = -1,
    double bare = .2,
    double wide = .19,
    int bark = 0xff1c1a2a,
    int barkLit = 0xff8a4a34,
    double lit = .5,
    double white = .35,
  }) {
    final d = _Dice(seed), w = h * .022 + .5, lean = h * d.between(-.02, .02);
    _lay(Path()..addPolygon([Offset(x - w, y + 2), Offset(x + w, y + 2), Offset(x + lean + .3, y - h * .9), Offset(x + lean - .3, y - h * .9)], true), bark);
    _lay(
      Path()..addPolygon([
        Offset(x + sun * w, y + 2), Offset(x + sun * w * .3, y + 2), Offset(x + sun * w * .3 + lean * .4, y - h * .45), Offset(x + sun * w * .7 + lean * .4, y - h * .45), //
      ], true),
      barkLit,
    );
    final n = (h / 6.4).clamp(7, 17).round(), gap = h * (1 - bare) / n;
    for (int i = n; i >= 0; i--) {
      final t = i / n, at = y - h + h * (1 - bare) * t, mid = x + lean * (1 - t);
      final shade = Path(), body = Path(), light = Path(), snow = Path();
      for (final side in d.chance(.5) ? const [-1.0, 1.0] : const [1.0, -1.0]) {
        final out = side * h * wide * (.08 + .92 * pow(t, .85)) * d.between(.62, 1.2);
        final droop = gap * d.between(.6, 1.5), thick = gap * d.between(1.3, 1.9);
        _needles(shade, mid - side, at, out, droop, thick, d);
        _needles(body, mid - side * .5, at - gap * .14, out * d.between(.74, .94), droop * .9, thick * .6, d);
        if (d.chance(side == sun ? lit * 1.5 : lit * .24)) {
          final f = d.between(.08, .36), g = d.between(.46, .72);
          _needles(light, mid + out * f, at + droop * f * f - gap * .2, out * g, droop * .8, thick * .62, d);
        }
        if (tones[3] != 0 && d.chance(white * 1.4)) {
          final f = d.between(.05, .5), g = d.between(.32, .56);
          _needles(snow, mid + out * f, at + droop * f * f - gap * .36, out * g, droop * .8, thick * .42, d);
        }
      }
      _lay(shade, tones[0]);
      _lay(body, tones[1]);
      _lay(light, tones[2]);
      if (tones[3] != 0) _lay(snow, tones[3]);
    }
    _lay(Path()..addPolygon([Offset(x + lean - h * .012, y - h + gap), Offset(x + lean, y - h - gap * .7), Offset(x + lean + h * .012, y - h + gap)], true), tones[0]);
  }

  /// A small spruce in one go, for the ones further off, into [path] and its lit side into [light].
  void _spire(Path path, Path? light, double x, double y, double h, _Dice d, {double sun = -1, double wide = .2}) {
    final n = (h / 3).clamp(4, 9).round();
    for (final (p, side) in [(path, -1.0), (path, 1.0), if (light != null) (light, sun)]) {
      p.moveTo(x, y - h);
      for (int i = 1; i <= n; i++) {
        final t = i / n, w = h * wide * (.1 + .9 * t) * d.between(.75, 1.15) * (p == light ? .8 : 1);
        p
          ..lineTo(x + side * w, y - h + h * t + d.between(-.4, .8))
          ..lineTo(x + side * w * .5, y - h + h * t - h / n * .15);
      }
      p
        ..lineTo(x + (p == light ? side * h * wide * .3 : 0), y)
        ..close();
    }
  }

  /// A forest standing on [ground], [low] to [high] units tall.
  void _forest(double Function(double x) ground, double low, double high, double step, int color, int seed, {int? lit, double from = -6, double? to}) {
    final d = _Dice(seed), body = Path(), light = Path();
    for (double x = from; x < (to ?? end + 6); x += step * d.between(.5, 1.4)) {
      // In clumps, not in rows.
      final tall = (.72 + .4 * sin(x * .05 + seed) * sin(x * .021 + seed * 2)) * d.between(low, high);
      _spire(body, lit != null && d.chance(.6) ? light : null, x, ground(x) + d.between(-1, 6), tall, d, wide: d.between(.15, .26));
    }
    _lay(body, color);
    if (lit != null) _lay(light, lit);
  }

  /// A patch of leaves round ([x], [y]), with loose ones at its edge.
  void _leaves(Path path, double x, double y, double r, _Dice d, {double flat = .8}) {
    final n = (r * 1.5).clamp(9, 30).round();
    for (int i = 0; i <= n; i++) {
      final a = i / n * 2 * pi, k = r * (i.isEven ? d.between(.92, 1.14) : d.between(.7, .92));
      final p = Offset(x + cos(a) * k, y + sin(a) * k * flat);
      i == 0 ? path.moveTo(p.dx, p.dy) : path.lineTo(p.dx, p.dy);
    }
    path.close();
    for (int i = 0; i < r * .8; i++) {
      final a = d.roll * 2 * pi, k = r * d.between(.98, 1.2), s = d.between(.5, 1.2);
      path.addOval(Rect.fromCenter(center: Offset(x + cos(a) * k, y + sin(a) * k * flat), width: s * 2, height: s * 1.3));
    }
  }

  /// A leafy tree on ([x], [y]), [h] high with a crown [w] wide, in [tones] from the shade to the light.
  void _broadleaf(double x, double y, double h, double w, List<int> tones, int bark, int seed, {double sun = -1, double lean = 0}) {
    final d = _Dice(seed), fork = Offset(x + lean * h * .4, y - h * .42), top = Offset(x + lean * h, y - h * .66);
    void limb(Offset from, Offset to, double thick) {
      final way = to - from, side = Offset(-way.dy, way.dx) / way.distance, bend = from + way * .5 + side * (way.distance * d.between(-.16, .16));
      c.drawPath(
        Path()
          ..moveTo(from.dx - side.dx * thick, from.dy - side.dy * thick)
          ..quadraticBezierTo(bend.dx - side.dx * thick * .6, bend.dy - side.dy * thick * .6, to.dx, to.dy)
          ..quadraticBezierTo(bend.dx + side.dx * thick * .6, bend.dy + side.dy * thick * .6, from.dx + side.dx * thick, from.dy + side.dy * thick)
          ..close(),
        pen(bark),
      );
    }

    final puffs = <(double, double, double)>[];
    final n = (w / h * 9).clamp(6, 16).round();
    for (int i = 0; i < n; i++) {
      final u = -1 + 2 * (i + d.roll) / n;
      for (double v = sqrt(max(0, 1 - u * u)) * d.between(.7, 1); v > -.25; v -= .52) {
        puffs.add((top.dx + u * w * .42, top.dy - v * h * .3 + h * .04, h * .13 * d.between(.8, 1.3)));
      }
    }
    limb(Offset(x, y + 2), fork + Offset(0, -h * .1), h * .036);
    for (int i = 0; i < 5; i++) {
      final (px, py, _) = puffs[(puffs.length * (i + .5) / 5).floor()];
      limb(fork + Offset(0, h * .06 * i - h * .1), Offset(px, py), h * .018);
    }
    puffs.sort((a, b) => a.$2.compareTo(b.$2));
    for (final (i, tone) in tones.indexed) {
      final s = i / tones.length, path = Path();
      for (final (px, py, r) in puffs) {
        if (i > 1 && !d.chance(.78)) continue;
        _leaves(path, px + sun * r * .5 * s, py - r * .55 * s, r * (1.12 - .78 * s), d);
      }
      _lay(path, tone);
    }
  }

  // --- Things on the ground -------------------------------------------------------------------------------------------

  /// A boulder on ([x], [y]). [tones]: its shade, its body, its lit edge, and the snow or moss on top (0 for none).
  void _boulder(double x, double y, double w, double h, List<int> tones, int seed, {double sun = -1}) {
    final d = _Dice(seed), skew = d.between(-.34, .34);
    List<double> outline(double k, double dx, double dy) => [
      for (int i = 0; i <= 8; i++) ...[
        x + dx - (cos(i / 8 * pi) - skew * sin(i / 8 * pi)) * w / 2 * k * (i.isEven ? 1 : .95),
        y + dy - pow(sin(i / 8 * pi), .7) * h * k * (.93 + .07 * sin(i * 1.7 + seed)),
      ],
    ];
    final whole = _ragged(outline(1, 0, 0), .8, seed);
    _lay(whole, tones[0]);
    c.save();
    c.clipPath(whole);
    _lay(_ragged(outline(.8, sun * w * .06, -h * .08), 1, seed + 1), tones[1]);
    final edge = Path();
    for (int i = 0; i < 4; i++) {
      _stroke(edge, x + sun * w * d.between(.02, .34), y - h * d.between(.16, .64), w * d.between(.14, .34), h * .1, -sun * d.between(.3, .8), d);
    }
    _lay(edge, tones[2]);
    c.restore();
    if (tones[3] == 0) return;
    final cap = <double>[
      for (int i = 1; i <= 7; i++) ...[
        x - (cos(i / 8 * pi) - skew * sin(i / 8 * pi)) * w / 2 * (i.isEven ? 1.02 : .97),
        y - pow(sin(i / 8 * pi), .7) * h * 1.04 * (.93 + .07 * sin(i * 1.7 + seed)) - 1,
      ],
      for (int i = 6; i > 1; i--) ...[
        x - (cos(i / 8 * pi) - skew * sin(i / 8 * pi)) * w / 2,
        y - h * (i.isEven ? d.between(.66, .8) : d.between(.46, .62)),
      ],
    ];
    _lay(_ragged(cap, .9, seed + 2, step: 1.8), tones[3]);
  }

  /// A flame in a cage of wire, standing on ([x], [y]); its light goes on in [_cageLight].
  void _cage(double x, double y, double s, {int wire = 0xff17141f, double lean = 0}) => place(x, y, s, () {
    c.drawOval(const Rect.fromLTRB(-6, -2.2, 6, 1.6), pen(wire));
    for (int i = 0; i < 5; i++) {
      final u = -5.4 + i * 2.7;
      line(u, 0, u * .94, -20, wire, i == 0 || i == 4 ? 1.1 : .7);
    }
    c.drawOval(const Rect.fromLTRB(-5.2, -21.6, 5.2, -18.6), pen(wire, 1.2));
    c.drawPath(
      Path()
        ..moveTo(-3, -21)
        ..quadraticBezierTo(0, -29, 3, -21),
      pen(wire, .9),
    );
  }, turn: lean);

  /// The fire in a cage and what it throws on the snow, never quite steady.
  void _cageLight(double x, double y, double s, int i, {int light = 0xffffa23a}) {
    final flicker = .86 + .09 * sin(phase * 3 + i * 2.1) + .05 * sin(phase * 7 + i * 1.3);
    glow(x, y - 7 * s, 30 * s * flicker, _thin(light, .62));
    c.save();
    c.translate(x, y - 1.5 * s);
    c.scale(s, s * flicker);
    shape(0xffffb52a, 'M-3.6-1C-5-6-3-9-1.6-13C0-10 3.4-9 3.8-4C4-1 2 .6 0 .6C-2 .6-3.4 0-3.6-1Z');
    shape(0xfffff07a, 'M-2-1C-2.8-4-1-6-.4-8.4C.8-6.4 2.4-5 2.2-2.4C2-.6 1 .2 0 .2C-1 .2-1.8-.2-2-1Z');
    c.restore();
  }

  /// Glints on water between [y] and [y2], coming and going.
  void _glints(int n, double y, double y2, int color, int seed, {double from = 0, double? to, double long = 16}) {
    final d = _Dice(seed);
    for (int i = 0; i < n; i++) {
      final x = d.between(from, to ?? end), v = d.between(y, y2), l = long * d.between(.4, 1.2) * (.4 + .6 * (v - y) / max(1, y2 - y));
      final on = .5 + .5 * sin(phase * (1 + i % 2) + d.roll * 2 * pi);
      if (on > .1) line(x - l * on, v, x + l * on, v, _thin(color, .85 * on), .5 + (v - y) / max(1, y2 - y));
    }
  }

  /// [art] once more, upside down below [y]: how water shows it.
  void _mirrored(double y, double squash, void Function() art) {
    c.save();
    c.translate(0, y);
    c.scale(1, -squash);
    c.translate(0, -y);
    art();
    c.restore();
  }

  /// Water from [y] down over what's mirrored in it: a thin wash, then strokes lying flat in each of [strokes].
  void _water(double y, List<int> wash, List<int> strokes, int seed, {double foot = 152, double long = 60, double thick = 3.4, int each = 24}) {
    _shadeDown(Path()..addRect(Rect.fromLTRB(-4, y, end + 4, foot + 4)), wash, y, foot);
    for (final (i, color) in strokes.indexed) {
      _brushed((_) => y, foot, (end / each).round(), color, seed + i, long: long, thick: thick, near: .8);
    }
  }

  /// A rock wall with a flat top, standing on [y]. [tones]: shade, body, lit, and the bands in it.
  void _mesa(double x, double y, double w, double h, List<int> tones, int seed, {double sun = -1}) {
    final d = _Dice(seed), l = x - w / 2, r = x + w / 2, top = y - h, foot = w * .16;
    final outline = [l - foot, y + 2, l - foot * .3, y - h * .34, l, y - h * .4, l + 2, top + h * .12, l + w * .06, top, r - w * .1, top + h * .02, r - 1, top + h * .16, r, y - h * .42, r + foot * .3, y - h * .34, r + foot, y + 2];
    final whole = _ragged(outline, .9, seed);
    _lay(whole, tones[1]);
    c.save();
    c.clipPath(whole);
    final split = x - sun * w * d.between(.12, .26);
    _lay(_ragged([split, top - 4, split - sun * w * .05, y - h * .4, split + sun * w * .06, y + 4, x - sun * w, y + 4, x - sun * w, top - 4], 2.4, seed + 1), tones[0]);
    final bands = Path(), cracks = Path(), light = Path();
    for (final v in [.1, .2, .27, .44, .52, .7]) {
      _stroke(bands, x, top + h * v, w * 1.3, h * d.between(.02, .05), d.between(-.01, .01), d);
    }
    _lay(bands, _thin(tones[3], .6));
    for (int i = 0; i < w / 7; i++) {
      final u = d.between(l, r), v = d.between(.04, .3);
      cracks.addPolygon([Offset(u, top + h * v), Offset(u + d.between(.6, 1.8), top + h * v), Offset(u + d.between(-.6, .6), top + h * (v + d.between(.14, .4)))], true);
    }
    _lay(cracks, tones[0]);
    for (int i = 0; i < w / 14; i++) {
      final u = split + sun * w * d.between(.02, .6), l = h * d.between(.2, .42), wide = d.between(2, 6);
      light.addPath(_ragged([u, top, u + wide, top, u + wide * .8, top + l, u + wide * .3, top + l * d.between(.7, .95)], .5, seed + 30 + i), Offset.zero);
    }
    _lay(light, _mix(tones[1], tones[2], .55));
    _lay(_ragged([l, top + 3, l, top - 1, r, top - 1, r, top + 3], .7, seed + 60), tones[2]);
    c.restore();
  }

  /// Grass, wheat or flowers: [n] short upright dabs in rows between [top] and [bottom], larger towards the front.
  void _tufts(double Function(double x) top, double bottom, int n, int color, int seed, {double tall = 6, double thin = 1.1, double near = 1, double from = 0, double? to, double lean = .2}) {
    final d = _Dice(seed), path = Path();
    for (int i = 0; i < n; i++) {
      final x = d.between(from, to ?? end), y0 = top(x), deep = pow(d.roll, near).toDouble(), y = y0 + (bottom - y0) * deep;
      final h = tall * (.4 + .8 * deep) * d.between(.6, 1.2), w = thin * (.5 + .7 * deep), u = x + h * lean * d.between(.2, 1.4);
      path
        ..moveTo(x - w, y + 1)
        ..lineTo(u, y - h)
        ..lineTo(x + w, y + 1)
        ..close();
    }
    _lay(path, color);
  }

  /// Small round dabs strewn over an area: petals, fallen leaves, flowers.
  void _dabs(double Function(double x) top, double bottom, int n, int color, int seed, {double size = 1.4, double from = 0, double? to, double near = 1}) {
    final d = _Dice(seed), path = Path();
    for (int i = 0; i < n; i++) {
      final x = d.between(from, to ?? end), y0 = top(x), deep = pow(d.roll, near).toDouble(), s = size * (.5 + .8 * deep) * d.between(.6, 1.3);
      path.addOval(Rect.fromCenter(center: Offset(x, y0 + (bottom - y0) * deep), width: s * 2.4, height: s * 1.5));
    }
    _lay(path, color);
  }

  /// Stars above [low] only, a few of them twinkling with rays.
  void _nightStars(int n, double low, int color, int seed) {
    final d = _Dice(seed);
    for (int i = 0; i < n; i++) {
      final x = d.between(0, end), y = low * pow(d.roll, 1.3), r = d.between(.3, .95), on = .55 + .45 * sin(phase * (1 + i % 2) + i * 2.4);
      disc(x, y, r, _thin(color, on));
      if (i % 13 == 0) c.drawPath(spark(x, y, 3.4 * on + 1, waist: .14), pen(_thin(color, on)));
    }
  }

  /// A column of steam, smoke or spray from ([x], [y]), rising [high] and going round once a loop.
  void _vapour(double x, double y, double high, int puffs, double size, int color, {double drift = 14, double thick = .4}) {
    for (int i = 0; i < puffs; i++) {
      final t = (time + i / puffs) % 1;
      glow(x + drift * t * t + 4 * sin(phase + i * 2), y - high * t, size * (.6 + 1.5 * t), _thin(color, thick * sin(pi * t)));
    }
  }

  /// A falling sheet of water, [w] wide, from [y] to [y2]; its streaks run down it for ever in [_fallRuns].
  void _fall(double x, double y, double y2, double w, List<int> tones, int seed) {
    final d = _Dice(seed);
    _lay(_ragged([x - w * .42, y, x + w * .42, y, x + w * .56, y2, x - w * .56, y2], .9, seed), tones[1]);
    for (final (i, tone) in [(0, tones[0]), (1, tones[2])]) {
      final path = Path();
      for (int j = 0; j < w / 2.6 + 2; j++) {
        final u = d.between(-.4, .4), l = (y2 - y) * d.between(.2, .6);
        _stroke(path, x + u * w, d.between(y + l * .5, y2 - l * .4), l, d.between(.8, 2.2 - i * .4), pi / 2, d);
      }
      _lay(path, tone);
    }
  }

  void _fallRuns(double x, double y, double y2, double w, int color, int seed) {
    final d = _Dice(seed);
    for (int i = 0; i < w / 2 + 3; i++) {
      final u = x + w * d.between(-.4, .4), t = (time * 2 + d.roll) % 1, v = y + (y2 - y) * t, l = (y2 - y) * .16;
      line(u, max(y, v - l), u, min(y2, v), _thin(color, .8 * sin(pi * t)), 1.1);
    }
  }

  /// A small house on ([x], [y]) with lit windows, [w] wide.
  void _cottage(double x, double y, double w, double h, int wall, int roof, int seed, {int lamp = 0xffffc860}) {
    final d = _Dice(seed), l = x - w / 2, r = x + w / 2, top = y - h, rise = w * d.between(.36, .5);
    _lay(_ragged([l, y + 2, r, y + 2, r, top, x, top - rise * .8, l, top], .25, seed), wall);
    _lay(_ragged([x + w * .1, y + 2, r, y + 2, r, top, x + w * .1, top - rise * .7], .25, seed + 1), _mix(wall, 0xff14143a, .3));
    _lay(_ragged([l - w * .1, top + 1.4, x, top - rise, r + w * .1, top + 1.4, r + w * .04, top + 3, x, top - rise + 3.4, l - w * .04, top + 3], .3, seed + 2), roof);
    if (d.chance(.6)) {
      box(x + w * .16, top - rise * 1.05, w * .12, rise * .7, _mix(wall, 0xff201428, .4));
    }
    for (double v = top + 2.6; v < y - 5; v += 7) {
      for (double u = l + w * .16; u < r - w * .2; u += w * .3) {
        if (!d.chance(.74)) continue;
        box(u - .6, v - .6, w * .17 + 1.2, 5.2, _mix(wall, 0xff140c20, .6));
        box(u, v, w * .17, 4, lamp);
      }
    }
  }
}
