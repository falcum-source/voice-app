part of 'card_styles.dart';

/// Where a banner takes place. Each is drawn as wide as the banner, in the colours it's given.
enum _Land {
  peaks, pines, sea, city, clouds, space, hall, grid, rays, boughs, deep, dunes, flames, ice, tech, felt, streaks,
  graves, lights, runes, storm, bricks, hills, print, drapes, fronds, stage, road, plain, //
}

/// The colours of a [_Land]: the sky at the top and at the horizon, its light, and what stands nearest.
class _Hue {
  const _Hue(this.top, this.low, this.light, this.near);
  final int top, low, light, near;
}

int _mix(int a, int b, double t) => Color.lerp(Color(a), Color(b), t)!.toARGB32();

/// [color], see-through: [alpha] from 0 to 1.
int _thin(int color, double alpha) => (color & 0x00ffffff) | ((alpha.clamp(0, 1) * 255).round() << 24);

extension _Scenery on _BannerArt {
  bool get narrow => end < 560;

  /// A number from 0 to 1, always the same for [i] and [kind]; unlike [any], two kinds have nothing to do with each
  /// other, for things strewn over an area.
  double _strewn(int i, int kind) {
    final v = sin(i * 127.1 + kind * 311.7) * 43758.5453;
    return v - v.floorToDouble();
  }

  void _wash(List<int> colors, {List<double>? stops, double from = 0, double to = 150, bool across = false}) {
    final rect = Rect.fromLTRB(0, from, end, to);
    c.drawRect(
      // On under what comes below it, or the page shows through between them.
      Rect.fromLTRB(0, from, end, to + 1),
      pen(0xffffffff)
        ..shader = LinearGradient(
          begin: across ? Alignment.centerLeft : Alignment.topCenter,
          end: across ? Alignment.centerRight : Alignment.bottomCenter,
          colors: [for (final color in colors) Color(color)],
          stops: stops,
        ).createShader(rect),
    );
  }

  /// A row of buildings standing on [y], [low] to [high] units tall, their windows lit in [lamp].
  void _blocksRow(double y, double low, double high, int color, int seed, {int? lamp, double wide = 26}) {
    double x = -8;
    final lit = <double>[];
    for (int i = 0; x < end; i++) {
      final w = wide * (.6 + .9 * any(i, seed)), h = low + (high - low) * any(i, seed + 3);
      box(x, y - h, w + .6, h + 4, color);
      final roof = any(i, seed + 5);
      if (roof > .72) {
        box(x + w * .3, y - h - 6, w * .4, 6, color);
      } else if (roof > .5) {
        line(x + w * .5, y - h, x + w * .5, y - h - 13, color, 1.2);
      } else if (roof < .16) {
        poly(color, [x, y - h, x + w * .5, y - h - 9, x + w, y - h]);
      }
      if (lamp != null) {
        for (double v = y - h + 5; v < y - 4; v += 7) {
          for (double u = x + 3.5; u < x + w - 4; u += 6) {
            if (any((u * 3 + v * 7).round() + i, seed) > .56) lit.addAll([u, v, u + 2.6, v]);
          }
        }
      }
      x += w;
    }
    if (lamp != null) lines(lit, lamp, 2.4);
  }

  /// Wedges of light out of ([x], [y]), every other one in [color].
  void _beams(double x, double y, int count, int color, {double turn = 0, double reach = 1200}) {
    final path = Path();
    for (int i = 0; i < count; i++) {
      final a = turn + i * 2 * pi / count, b = a + pi / count;
      path
        ..moveTo(x, y)
        ..lineTo(x + reach * cos(a), y + reach * sin(a))
        ..lineTo(x + reach * cos(b), y + reach * sin(b))
        ..close();
    }
    c.drawPath(path, pen(color));
  }

  /// Fir trees along the ground at [y].
  void _firs(double y, double low, double high, double step, int color, int seed) {
    for (int i = -1; i * step < end + step; i++) {
      final x = i * step + step * .8 * any(i + 9, seed), h = low + (high - low) * any(i + 9, seed + 4);
      pine(x, y + 2, h, color);
    }
  }

  /// Clouds heaped along [y], hanging from it when [down].
  void _bank(double y, double r, int color, int seed, {bool down = false}) {
    final step = r * .9;
    for (int i = -1; i * step < end + step; i++) {
      final size = r * (.62 + .6 * any(i + 5, seed));
      disc(i * step + step * .6 * any(i + 5, seed + 2), y, size, color);
    }
    down ? box(0, -2, end, y + 2, color) : box(0, y, end, 160 - y, color);
  }

  /// A spike of crystal, lit from the left.
  void _crystal(double x, double y, double w, double h, double lean, int dark, int mid, int light) {
    final top = Offset(x + lean, y - h), l = x - w, r = x + w, k = h * .24;
    poly(dark, [l, y, l + lean * .7, y - h + k, top.dx, top.dy, r + lean * .7, y - h + k * 1.3, r, y]);
    poly(mid, [l, y, l + lean * .7, y - h + k, top.dx, top.dy, x + lean * .74 + w * .16, y - h + k * 1.5, x + w * .1, y]);
    poly(light, [l + lean * .7, y - h + k, top.dx, top.dy, x + lean * .74 + w * .16, y - h + k * 1.5]);
  }

  /// A lightning bolt from ([x], [y]) down [h].
  Path _bolt(double x, double y, double h, double lean) {
    double u(double t, double off) => x + lean * t + off * h * .16;
    return _points([
      u(0, -.5), y, u(.36, -1.5), y + h * .46, u(.42, -.3), y + h * .43, u(.6, -1.3), y + h * .78, //
      u(1, -1), y + h, u(.55, 1.1), y + h * .3, u(.46, 0), y + h * .34, u(0, 1), y,
    ]);
  }

  /// Tongues of fire standing on [y], moving with the clock.
  void _tongues(double y, double height, double step, int color, int seed) {
    final path = Path()..moveTo(-10, 170);
    path.lineTo(-10, y);
    for (int i = 0; i * step < end + step; i++) {
      final x = i * step, n = 1 + (any(i, seed) * 2.4).floor();
      final h = height * (.45 + .55 * any(i, seed + 1)) * (.86 + .14 * sin(phase * n + i * 2.4));
      final lean = step * (.35 * sin(phase + i * 1.7) + .25);
      path
        ..quadraticBezierTo(x + step * .1, y - h * .3, x + step * .42 + lean, y - h)
        ..quadraticBezierTo(x + step * .62, y - h * .42, x + step * .96, y);
    }
    c.drawPath(
      path
        ..lineTo(end + 20, 170)
        ..close(),
      pen(color),
    );
  }

  /// A blossoming (or leafy) bough reaching in from the top corner.
  void _bough(double reach, int wood, int petal, int heart, int seed) {
    final path = Path()
      ..moveTo(-6, 4)
      ..cubicTo(reach * .3, 2, reach * .5, 30, reach, 22);
    c.drawPath(path, pen(wood, 5));
    final metric = path.computeMetrics().first;
    for (int i = 0; i < 9; i++) {
      final at = metric.getTangentForOffset(metric.length * (.1 + .1 * i))!.position;
      final a = (i.isEven ? .7 : -.5) + .5 * any(i, seed), l = 16 + 18 * any(i, seed + 2);
      final to = at + Offset.fromDirection(a, l);
      line(at.dx, at.dy, to.dx, to.dy, wood, 2);
      for (int j = 0; j < 4; j++) {
        final p = Offset.lerp(at, to, .3 + j * .26)!.translate(9 * (any(i * 4 + j, seed + 5) - .5), 9 * (any(i * 4 + j, seed + 7) - .5));
        _bloom(p.dx, p.dy, 4.4 + 3.4 * any(i * 4 + j, seed + 9), petal, heart, i + j * 1.0);
      }
    }
  }

  /// A small flower with five round petals.
  void _bloom(double x, double y, double r, int petal, int heart, double turn) {
    final path = Path();
    for (int i = 0; i < 5; i++) {
      final p = Offset(x, y) + Offset.fromDirection(turn + i * 2 * pi / 5, r * .62);
      path.addOval(Rect.fromCircle(center: p, radius: r * .52));
    }
    c.drawPath(path, pen(petal));
    disc(x, y, r * .26, heart);
  }

  /// Weed or grass swaying from ([x], [y]).
  void _weed(double x, double y, double h, double w, int color, int i) {
    final sway = 7 * sin(phase + i * 1.3);
    c.drawPath(
      Path()
        ..moveTo(x - w, y)
        ..cubicTo(x - w - sway, y - h * .4, x + w + sway, y - h * .6, x + sway * 1.4, y - h)
        ..cubicTo(x + w * 2 + sway, y - h * .5, x + w - sway, y - h * .3, x + w, y)
        ..close(),
      pen(color),
    );
  }

  /// A string of lamps from ([x1], [y1]) to ([x2], [y2]), sagging by [sag].
  void _garland(double x1, double y1, double x2, double y2, double sag, List<int> lamps, int cord, {double r = 3}) {
    final path = Path()
      ..moveTo(x1, y1)
      ..quadraticBezierTo((x1 + x2) / 2, (y1 + y2) / 2 + sag * 2, x2, y2);
    c.drawPath(path, pen(cord, 1.1));
    final metric = path.computeMetrics().first;
    final n = (metric.length / 24).round();
    for (int i = 1; i < n; i++) {
      final p = metric.getTangentForOffset(metric.length * i / n)!.position, color = lamps[i % lamps.length];
      final on = .55 + .45 * sin(phase * 2 + i * 2.1);
      disc(p.dx, p.dy + r + 1, r * 2.6, _thin(color, .22 * on));
      disc(p.dx, p.dy + r + 1, r, _thin(color, .55 + .45 * on));
    }
  }

  /// The banner's background: [land] in the colours of [q]. [seed] moves its pieces about.
  void back(_Land land, _Hue q, [int seed = 0]) {
    final top = q.top, low = q.low, light = q.light, near = q.near;
    final far = _mix(low, near, .3), mid1 = _mix(low, near, .62);
    final sun = end * (.2 + .6 * any(seed + 1, 2));
    still(300, () {
      switch (land) {
        case _Land.peaks:
          _wash([top, _mix(top, low, .7), _mix(low, light, .3)]);
          glow(sun, 112, 210, _thin(light, .34));
          peaks(124, 74, 96, seed, far, _mix(far, light, .22));
          _mist(112, 30, _thin(light, .2));
          peaks(142, 56, 74, seed + 9, mid1, _mix(mid1, light, .14));
          land_(136, 10, seed + 2, near);
        case _Land.pines:
          _wash([top, low, _mix(low, light, .28)]);
          glow(sun, 96, 190, _thin(light, .36));
          land_(116, 16, seed + 1, far);
          _firs(122, 20, 44, 17, far, seed + 2);
          _mist(118, 26, _thin(light, .16));
          _firs(140, 32, 66, 25, mid1, seed + 6);
          _firs(158, 36, 78, 40, near, seed + 11);
        case _Land.sea:
          _wash([top, _mix(top, low, .75), _mix(low, light, .42)], to: 104);
          glow(sun, 100, 200, _thin(light, .45));
          peaks(104, 22, 120, seed + 3, _mix(far, light, .1), _mix(far, light, .2));
          _wash([_mix(low, light, .3), mid1, near], from: 104);
        case _Land.city:
          _wash([top, low, _mix(low, light, .36)]);
          glow(sun, 128, 240, _thin(light, .4));
          _blocksRow(150, 44, 104, _mix(low, near, .22), seed + 1, wide: 22);
          _blocksRow(150, 30, 82, mid1, seed + 2, lamp: _thin(light, .6), wide: 26);
          _blocksRow(152, 12, 50, near, seed + 3, lamp: _thin(light, .9), wide: 34);
        case _Land.clouds:
          _wash([top, low, _mix(low, light, .45)]);
          glow(sun, 80, 220, _thin(light, .5));
          _bank(118, 25, _mix(low, light, .32), seed + 1);
          _bank(134, 23, _mix(low, light, .55), seed + 4);
          _bank(150, 20, _mix(low, light, .78), seed + 7);
        case _Land.space:
          _wash([top, low, top], across: true);
          for (int i = 0; i < 5; i++) {
            glow(end * any(i + 1, seed), 20 + 110 * any(i, seed + 2), 130 + 60 * any(i, 4), _thin(i.isEven ? light : low, .26));
          }
          disc(end * (.1 + .16 * any(seed, 3)), 40, 11, _mix(low, light, .5));
          disc(end * (.1 + .16 * any(seed, 3)) + 4, 37, 10, _mix(top, low, .6));
        case _Land.hall:
          _wash([top, low, top], across: true);
          for (int i = 0; i * 92 < end + 92; i++) {
            final x = i * 92.0 - 30 * any(seed, 1);
            c.drawPath(_window(x, 132, 27, 96), pen(_mix(low, light, .2)));
            glow(x, 84, 62, _thin(light, .3));
            c.drawPath(_window(x, 132, 27, 96), pen(_mix(low, near, .5), 2.4));
            line(x, 40, x, 132, _mix(low, near, .5), 1.6);
            line(x - 27, 82, x + 27, 82, _mix(low, near, .5), 1.6);
            c.drawPath(_points([x - 27, 132, x + 27, 132, x + 2, 156, x - 80, 156]), pen(_thin(light, .1)));
            box(x + 38, 0, 16, 150, mid1);
            box(x + 38, 0, 5, 150, _mix(mid1, light, .14));
            box(x + 33, 14, 26, 6, mid1);
            box(x + 33, 126, 26, 8, mid1);
          }
          box(0, 133, end, 20, near);
          box(0, 133, end, 1.6, _mix(near, light, .3));
        case _Land.grid:
          _wash([top, low, _mix(low, light, .5)], to: 98);
          glow(mid, 98, 260, _thin(light, .5));
          peaks(98, 30, 62, seed + 2, mid1, _mix(mid1, light, .24));
          _wash([_mix(near, low, .5), near], from: 98);
          final vanish = mid;
          for (int i = -40; i <= 40; i++) {
            line(vanish + i * 9, 98, vanish + i * 58, 152, _thin(light, .6), .8);
          }
          line(0, 98, end, 98, light, 1.4);
        case _Land.rays:
          _wash([low, _mix(low, near, .4)]);
          _beams(mid, 78, 22, _thin(light, .2), turn: .07 + seed * .1);
          glow(mid, 78, 230, _thin(light, .5));
          _dots(Rect.fromLTRB(0, 82, end, 150), _thin(near, .55), 7, (x, y) => (y - 82) / 78);
        case _Land.boughs:
          _wash([top, low, _mix(low, light, .3)]);
          glow(sun, 70, 200, _thin(light, .3));
          land_(132, 15, seed + 1, far);
          land_(143, 9, seed + 5, near);
          bothEnds(() => _bough((end * .3).clamp(110, 300), near, _mix(light, 0xffffffff, .3), _mix(low, light, .4), seed));
        case _Land.deep:
          _wash([_mix(low, light, .3), low, top]);
          for (int i = 0; i < end / 90; i++) {
            final x = end * _strewn(i, seed), w = 10 + 26 * any(i, seed + 1);
            c.drawPath(
              _points([x, -4, x + w, -4, x + w * 1.8 - 70, 154, x - w * .8 - 70, 154]),
              pen(0xffffffff)
                ..shader = LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Color(_thin(light, .28)), Color(_thin(light, 0))],
                ).createShader(Rect.fromLTRB(0, 0, end, 140)),
            );
          }
          land_(134, 13, seed + 2, mid1);
          for (int i = 0; i < end / 26; i++) {
            final x = end * _strewn(i, seed + 4), h = 10 + 20 * any(i, seed + 5);
            for (int j = -1; j <= 1; j++) {
              line(x, 146, x + j * 7, 146 - h * (j == 0 ? 1.2 : 1), _mix(mid1, light, .16), 3);
            }
          }
          land_(145, 8, seed + 3, near);
        case _Land.dunes:
          _wash([top, low, _mix(low, light, .55)]);
          glow(sun, 88, 200, _thin(light, .55));
          for (int i = 0; i < 4; i++) {
            _duneRow(96 + i * 14, 17 - i * 2, seed + i * 1.7, _mix(low, near, .14 + i * .24), _mix(light, near, .2 + i * .24));
          }
        case _Land.flames:
          _wash([top, low, _mix(low, light, .3)]);
          glow(mid, 150, 330, _thin(light, .5));
        case _Land.ice:
          _wash([top, low, _mix(low, light, .4)]);
          glow(sun, 70, 210, _thin(light, .4));
          peaks(136, 70, 84, seed + 3, _mix(low, light, .16), _mix(low, light, .42));
          for (int i = 0; i < end / 46; i++) {
            final x = end * _strewn(i, seed + 1);
            _crystal(x, 154, 7 + 9 * any(i, 3), 22 + 44 * any(i, seed + 4), 26 * (any(i, 5) - .5), mid1, _mix(mid1, light, .3), _mix(low, light, .8));
          }
          final drip = Path()..moveTo(-4, -4);
          for (int i = 0; i * 15 < end + 15; i++) {
            drip
              ..lineTo(i * 15.0, 2)
              ..lineTo(i * 15.0 + 7, 7 + 23 * any(i, seed + 6) * any(i, seed + 6));
          }
          c.drawPath(
            drip
              ..lineTo(end + 20, -4)
              ..close(),
            pen(_mix(low, light, .7)),
          );
        case _Land.tech:
          _wash([top, low, top], across: true);
          for (double x = 0; x < end; x += 15) {
            line(x, 0, x, 150, _thin(light, .07), .7);
          }
          for (double y = 0; y < 150; y += 15) {
            line(0, y, end, y, _thin(light, .07), .7);
          }
          for (int i = 0; i < end / 34; i++) {
            final path = _trace(i, seed), at = path.computeMetrics().first;
            c.drawPath(path, pen(_thin(light, .34), 1.5));
            for (final d in [0.0, at.length]) {
              final p = at.getTangentForOffset(d)!.position;
              disc(p.dx, p.dy, 2.6, _mix(low, light, .7));
            }
          }
        case _Land.felt:
          _wash([low, _mix(low, near, .55)]);
          glow(mid, 60, 300, _thin(light, .24));
          for (int i = 0; i * 34 < end + 34; i++) {
            for (int j = 0; j < 5; j++) {
              _suit((i + j) % 4, i * 34.0 + (j.isOdd ? 17 : 0), 10 + j * 32.0, 5.4, _thin(light, .13));
            }
          }
          for (final r in [330.0, 338.0]) {
            disc(mid, -196, r, _thin(light, .5), r > 335 ? 2.4 : .8);
          }
        case _Land.streaks:
          _wash([top, low, _mix(low, light, .35)], across: true);
          glow(mid, 75, 240, _thin(light, .4));
          for (int i = 0; i < end / 13; i++) {
            final x = end * _strewn(i, seed) - 60, y = 150 * _strewn(i, seed + 2), w = 50 + 150 * any(i, seed + 3);
            poly(_thin(i % 3 == 0 ? light : near, i % 3 == 0 ? .3 : .34), [x, y, x + w, y - .8, x + w, y + 1.6 + 2 * any(i, 5)]);
          }
        case _Land.graves:
          _wash([top, low, _mix(low, light, .34)]);
          glow(sun, 92, 200, _thin(light, .4));
          land_(122, 15, seed + 1, far);
          for (int i = 0; i < end / 70; i++) {
            final x = end * _strewn(i, seed + 3), s = .6 + .5 * any(i, seed + 5);
            _grave(i % 3, x, 126, s, mid1);
          }
          _mist(120, 24, _thin(light, .2));
          land_(140, 9, seed + 4, near);
          for (int i = 0; i < 2 + end / 260; i++) {
            _twig(end * (i + .3 * any(i, seed)) / (1 + end / 260), 150, -pi / 2 + .3 * (any(i, 7) - .5), 26 + 9 * any(i, 8), 6, near, seed + i + 2);
          }
        case _Land.lights:
          _wash([top, low, top], across: true);
          for (int i = 0; i < end / 24; i++) {
            final r = 7 + 20 * any(i, seed + 1), x = end * _strewn(i, seed), y = 160 * _strewn(i, seed + 2);
            disc(x, y, r, _thin(i % 3 == 0 ? _mix(light, 0xffffffff, .4) : light, .1 + .12 * any(i, 6)));
            disc(x, y, r, _thin(light, .2), .8);
          }
        case _Land.runes:
          _wash([top, low, top], across: true);
          glow(mid, 75, 250, _thin(light, .42));
          for (int i = 0; i < end / 30; i++) {
            _rune(end * _strewn(i, seed), 150 * _strewn(i, seed + 2), 5 + 4 * any(i, 3), i + seed, _thin(light, .24));
          }
        case _Land.storm:
          _wash([top, low, _mix(low, light, .25)]);
          land_(126, 18, seed + 2, far);
          land_(141, 10, seed + 6, near);
          _bank(24, 24, _mix(top, low, .5), seed + 1, down: true);
          _bank(10, 22, _mix(top, near, .4), seed + 5, down: true);
        case _Land.bricks:
          _wash([low, _mix(low, near, .5)]);
          for (int j = 0; j < 13; j++) {
            for (int i = -1; i * 30 < end + 30; i++) {
              final x = i * 30.0 + (j.isOdd ? 15 : 0), shade = any(i * 13 + j + 50, seed);
              box(x + .8, j * 12.0 + .8, 28.4, 10.4, _mix(_mix(low, near, .55), light, .03 + .1 * shade));
            }
          }
          glow(mid, 60, 260, _thin(light, .4));
          fade(150, 90, _thin(near, .8));
        case _Land.hills:
          _wash([top, low, _mix(low, light, .5)]);
          glow(sun, 84, 210, _thin(light, .5));
          land_(108, 17, seed + 1, _mix(low, light, .16));
          land_(122, 15, seed + 3, far);
          land_(136, 12, seed + 5, mid1);
          land_(148, 8, seed + 7, near);
        case _Land.print:
          _wash([low, _mix(low, near, .35)], across: true);
          for (double x = -160; x < end; x += 46) {
            poly(_thin(light, .11), [x, 154, x + 23, 154, x + 23 + 90, -4, x + 90, -4]);
          }
          _dots(Rect.fromLTRB(0, 0, end, 150), _thin(light, .34), 8, (x, y) => .95 - (x / end) * 1.5);
          _dots(Rect.fromLTRB(0, 0, end, 150), _thin(near, .5), 8, (x, y) => (x / end) * 1.6 - .75);
        case _Land.drapes:
          _wash([_mix(low, near, .4), _mix(low, near, .75)]);
          glow(mid, 96, 250, _thin(light, .5));
          box(0, 128, end, 30, near);
          box(0, 128, end, 2, _mix(near, light, .5));
          bothEnds(() {
            for (int i = 0; i < 6; i++) {
              final w = (end * .17).clamp(60, 150), x = w * i / 6;
              c.drawPath(
                Path()
                  ..moveTo(x, -2)
                  ..quadraticBezierTo(x + w * .16, 60, x * .72, 140)
                  ..lineTo(x * .72 + w / 6, 140)
                  ..quadraticBezierTo(x + w * .36, 60, x + w * .22, -2)
                  ..close(),
                pen(i.isEven ? low : _mix(low, light, .26)),
              );
            }
          });
          for (int i = 0; i * 44 < end + 44; i++) {
            c.drawOval(Rect.fromCenter(center: Offset(i * 44.0, -2), width: 50, height: 46), pen(i.isEven ? low : _mix(low, near, .25)));
            c.drawOval(Rect.fromCenter(center: Offset(i * 44.0, -2), width: 50, height: 46), pen(_mix(low, light, .6), 1.4));
          }
        case _Land.fronds:
          _wash([top, low, _mix(low, light, .25)]);
          glow(mid, 80, 250, _thin(light, .4));
          bothEnds(() {
            for (int i = 0; i < 7; i++) {
              _fern(-6 + 14.0 * (i % 3), 156 - 16.0 * (i ~/ 3), 74 + 40 * any(i, seed), -1.35 + .24 * i, _mix(mid1, i.isEven ? light : near, i.isEven ? .22 : .5));
            }
          });
          land_(147, 7, seed + 1, near);
        case _Land.stage:
          _wash([top, low, _mix(low, near, .6)]);
          for (int i = 0; i < 5 + end / 120; i++) {
            final x = end * (i + .5) / (5 + end / 120), lean = 90 * (any(i, seed) - .5);
            c.drawPath(
              _points([x - 3, -2, x + 3, -2, x + 24 + lean, 150, x - 24 + lean, 150]),
              pen(0xffffffff)
                ..shader = LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Color(_thin(light, .55)), Color(_thin(light, 0))],
                ).createShader(Rect.fromLTRB(0, 0, end, 140)),
            );
            box(x - 5, 0, 10, 5, near);
          }
          _crowd(147, near, seed);
        case _Land.road:
          _wash([top, low, _mix(low, light, .5)], to: 92);
          glow(mid, 92, 220, _thin(light, .5));
          peaks(92, 34, 88, seed + 1, mid1, _mix(mid1, light, .2));
          _wash([_mix(near, low, .3), near], from: 92);
          poly(_mix(near, 0xff000000, .3), [mid - 5, 92, mid + 5, 92, mid + 300, 154, mid - 300, 154]);
          line(mid - 5, 92, mid - 300, 154, _thin(light, .8), 1.6);
          line(mid + 5, 92, mid + 300, 154, _thin(light, .8), 1.6);
        case _Land.plain:
          _wash([low, top], across: true);
          for (int i = 0; i < 9; i++) {
            final path = Path();
            for (double x = -10; x <= end + 10; x += 8) {
              final y = 6 + i * 17 + 16 * sin(x * .012 + i * .5 + seed) + 7 * sin(x * .031 - i * .8);
              x < 0 ? path.moveTo(x, y) : path.lineTo(x, y);
            }
            c.drawPath(path, pen(_thin(light, .16 + .03 * i), 1.1));
          }
      }
    });
    // What moves in it.
    switch (land) {
      case _Land.peaks || _Land.boughs || _Land.graves || _Land.pines when _mix(top, 0xff000000, 0) & 0xff < 0x90:
        stars((end / 13).round(), _thin(_mix(light, 0xffffffff, .6), .7));
      case _Land.space || _Land.city:
        stars((end / 9).round(), _thin(_mix(light, 0xffffffff, .7), .85));
      case _Land.sea:
        for (int i = 0; i < 9; i++) {
          final y = 107 + i * 3.4, w = (24 + 34 * any(i, 3)) * (.7 + .3 * sin(phase + i * 1.9));
          line(sun - w, y, sun + w, y, _thin(_mix(light, 0xffffffff, .5), .7 - i * .06), 1.3);
        }
        for (int i = 0; i < 3; i++) {
          c.drawPath(swell(124 + i * 10, phase + i * 1.6 + seed, 4.4), pen(_mix(mid1, near, i / 2)));
          c.drawPath(swell(124 + i * 10, phase + i * 1.6 + seed, 4.4), pen(_thin(light, .5 - i * .12), 1));
        }
      case _Land.grid:
        for (int i = 0; i < 8; i++) {
          final t = (i + time * 4 % 1) / 8, y = 98 + 54 * t * t;
          line(0, y, end, y, _thin(light, .2 + .6 * t), .7 + t);
        }
      case _Land.flames:
        _tongues(152, 92, 42, _thin(_mix(low, light, .45), .8), seed);
        _tongues(154, 68, 33, light, seed + 4);
        _tongues(158, 44, 26, _mix(light, 0xffffffff, .6), seed + 8);
      case _Land.deep:
        for (int i = 0; i < end / 38; i++) {
          _weed(end * _strewn(i, seed + 8), 154, 26 + 38 * any(i, seed + 9), 2.6, _mix(near, light, .1 + .2 * any(i, 3)), i);
        }
      case _Land.tech:
        for (int i = 0; i < end / 34; i += 2) {
          final at = _trace(i, seed).computeMetrics().first;
          final p = at.getTangentForOffset(at.length * ((time * (1 + i % 3) + any(i, 9)) % 1))!.position;
          disc(p.dx, p.dy, 5, _thin(light, .3));
          disc(p.dx, p.dy, 1.9, _mix(light, 0xffffffff, .7));
        }
      case _Land.runes:
        stars((end / 12).round(), _thin(_mix(light, 0xffffffff, .7), .85));
        for (final (r, n, way) in [(66.0, 12, 1), (88.0, 24, -1)]) {
          disc(mid, 75, r, _thin(light, .5), 1);
          for (int i = 0; i < n; i++) {
            final p = Offset(mid, 75) + Offset.fromDirection(i * 2 * pi / n + way * phase / n, r);
            disc(p.dx, p.dy, i % 3 == 0 ? 2.4 : 1.2, _thin(light, .9));
          }
        }
      case _Land.storm:
        final fall = Path();
        for (int i = 0; i < end / 9; i++) {
          final t = (time * 4 + _strewn(i, 2)) % 1, x = (end + 30) * _strewn(i, 5) - 26 * t, y = -10 + 170 * t;
          fall
            ..moveTo(x, y)
            ..lineTo(x - 3, y + 15);
        }
        c.drawPath(fall, pen(_thin(light, .4), .9));
      case _Land.lights:
        final hang = end / (narrow ? 2 : 4);
        for (int i = 0; i * hang < end; i++) {
          _garland(i * hang, 0, (i + 1) * hang, 0, 24 + 9 * any(i, seed), [light, _mix(light, 0xffffffff, .7), _mix(light, low, .3)], near);
        }
      case _Land.road:
        for (int i = 0; i < 6; i++) {
          final t = (i + time * 6 % 1) / 6, y = 93 + 60 * t * t, h = 1.5 + 11 * t;
          poly(_thin(light, .9), [mid - 1 - 5 * t, y + h, mid + 1 + 5 * t, y + h, mid + 1 + 3 * t, y, mid - 1 - 3 * t, y]);
        }
      case _Land.streaks:
        for (int i = 0; i < end / 40; i++) {
          final t = (time * (1 + i % 3) + any(i, 4)) % 1, w = 46 + 70 * any(i, 6), x = end + 40 - (end + w + 80) * t;
          final y = 150 * any(i, seed + 7);
          poly(_thin(_mix(light, 0xffffffff, .5), .5), [x, y, x + w, y - .6, x + w, y + 1.2]);
        }
      default:
        break;
    }
  }

  /// [_Scenery] writes its rolling land under a name of its own: `land` is a [_Land] there.
  void land_(double y, double height, num shift, int color) => land(y, height, shift.toDouble(), color);

  void _mist(double y, double h, int color) {
    fade(y, y - h, color);
    fade(y, y + h, color);
  }

  Path _window(double x, double y, double half, double h) => Path()
    ..moveTo(x - half, y)
    ..lineTo(x - half, y - h * .56)
    ..quadraticBezierTo(x - half, y - h * .86, x, y - h)
    ..quadraticBezierTo(x + half, y - h * .86, x + half, y - h * .56)
    ..lineTo(x + half, y)
    ..close();

  Path _trace(int i, int seed) {
    var x = end * any(i, seed + 1), y = 15 * (any(i, seed + 2) * 10).roundToDouble();
    final path = Path()..moveTo(x, y);
    for (int j = 0; j < 4; j++) {
      final run = 15.0 * (1 + (any(i * 5 + j, seed + 3) * 4).floor());
      final up = any(i * 5 + j, seed + 4) > .5 ? 1 : -1;
      if (j.isEven) {
        x += run;
      } else {
        x += 15;
        y += 15 * up;
      }
      path.lineTo(x, y);
    }
    return path;
  }

  void _duneRow(double y, double height, double shift, int dark, int lit) {
    land(y, height, shift, dark);
    final path = Path();
    var on = false;
    for (double x = -4; x <= end + 4; x += 4) {
      final top = y + _land(x, height, shift), next = y + _land(x + 4, height, shift);
      if (next < top) {
        if (!on) path.moveTo(x, top);
        path.lineTo(x + 4, next);
        path.lineTo(x + 4 + 9, next + 11);
        path.lineTo(x, top + 3);
        path.close();
        path.moveTo(x + 4, next);
        on = true;
      } else {
        on = false;
      }
    }
    c.drawPath(path, pen(_thin(lit, .6)));
  }

  void _suit(int kind, double x, double y, double s, int color) {
    final path = Path();
    switch (kind) {
      case 0:
        path
          ..moveTo(x, y + s)
          ..cubicTo(x - s * 1.8, y - s * .3, x - s * .8, y - s * 1.5, x, y - s * .5)
          ..cubicTo(x + s * .8, y - s * 1.5, x + s * 1.8, y - s * .3, x, y + s);
      case 1:
        path
          ..moveTo(x, y - s * 1.2)
          ..lineTo(x + s * .85, y)
          ..lineTo(x, y + s * 1.2)
          ..lineTo(x - s * .85, y)
          ..close();
      case 2:
        path
          ..moveTo(x, y - s * 1.2)
          ..cubicTo(x + s * 1.9, y + s * .1, x + s * .9, y + s * 1.1, x + s * .12, y + s * .42)
          ..lineTo(x + s * .45, y + s * 1.2)
          ..lineTo(x - s * .45, y + s * 1.2)
          ..lineTo(x - s * .12, y + s * .42)
          ..cubicTo(x - s * .9, y + s * 1.1, x - s * 1.9, y + s * .1, x, y - s * 1.2);
      default:
        for (final (dx, dy) in [(0.0, -.62), (-.58, .22), (.58, .22)]) {
          path.addOval(Rect.fromCircle(center: Offset(x + dx * s, y + dy * s), radius: s * .52));
        }
        path.addPolygon([Offset(x, y - s * .1), Offset(x + s * .45, y + s * 1.2), Offset(x - s * .45, y + s * 1.2)], true);
    }
    c.drawPath(path, pen(color));
  }

  void _grave(int kind, double x, double y, double s, int color) {
    switch (kind) {
      case 0:
        box(x - 2.5 * s, y - 34 * s, 5 * s, 38 * s, color);
        box(x - 10 * s, y - 26 * s, 20 * s, 5 * s, color);
      case 1:
        c.drawRRect(
          RRect.fromLTRBAndCorners(x - 10 * s, y - 26 * s, x + 10 * s, y + 6, topLeft: Radius.circular(10 * s), topRight: Radius.circular(10 * s)),
          pen(color),
        );
      default:
        poly(color, [x - 5 * s, y + 5, x - 3 * s, y - 32 * s, x, y - 38 * s, x + 3 * s, y - 32 * s, x + 5 * s, y + 5]);
    }
  }

  /// A made-up letter: a few straight strokes.
  void _rune(double x, double y, double s, int i, int color) {
    final path = Path()
      ..moveTo(x, y - s)
      ..lineTo(x, y + s);
    for (int j = 0; j < 2; j++) {
      final v = y - s + 2 * s * any(i, j + 2), w = any(i, j + 5) > .5 ? 1 : -1;
      path
        ..moveTo(x, v)
        ..lineTo(x + w * s * .8, v + s * (any(i, j + 7) - .5) * 1.8);
    }
    c.drawPath(path, pen(color, 1.3));
  }

  /// One frond of a fern from ([x], [y]), [a] the way it grows.
  void _fern(double x, double y, double length, double a, int color) {
    c.save();
    c.translate(x, y);
    c.rotate(a);
    final path = Path();
    for (int i = 0; i < 15; i++) {
      final at = length * (.08 + .92 * i / 15), l = length * .24 * sin(pi * (.16 + .84 * i / 15)) + 2, bend = -at * at / length * .3;
      for (final side in [-1, 1]) {
        path
          ..moveTo(at - 2, bend)
          ..quadraticBezierTo(at + l * .3, bend + side * l * .8, at + l * .62, bend + side * l)
          ..quadraticBezierTo(at + l * .5, bend + side * l * .4, at + 3.4, bend)
          ..close();
      }
    }
    c.drawPath(path, pen(color));
    c.drawPath(
      Path()
        ..moveTo(0, 0)
        ..quadraticBezierTo(length * .5, 0, length, -length * .3),
      pen(color, 1.6),
    );
    c.restore();
  }

  /// People seen from behind, some with an arm up.
  void _crowd(double y, int color, int seed) {
    for (int i = 0; i * 15 < end + 15; i++) {
      final x = i * 15 + 8 * any(i, seed), r = 5.4 + 2 * any(i, seed + 1), v = y - 9 * any(i, seed + 2);
      disc(x, v - r, r, color);
      c.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(x - r * 1.7, v, r * 3.4, 30), Radius.circular(r)), pen(color));
      if (any(i, seed + 4) > .7) {
        final side = i.isEven ? 1 : -1;
        line(x + side * r * 1.3, v + 5, x + side * r * 1.9, v - r * 3.2, color, 3.4);
      }
    }
  }
}
