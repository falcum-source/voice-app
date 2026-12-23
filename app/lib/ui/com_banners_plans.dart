part of 'card_styles.dart';

/// Banners like technical drawings, charts and what a screen shows.
extension _PlanBanners on _BannerArt {
  void _gridPaper(int paper, int low, int lines, {double step = 15}) {
    _wash([paper, low]);
    final fine = <double>[], bold = <double>[];
    for (double u = 0; u < end; u += step) {
      ((u / step).round() % 4 == 0 ? bold : fine).addAll([u, 0, u, 150]);
    }
    for (double v = 0; v < 150; v += step) {
      ((v / step).round() % 4 == 0 ? bold : fine).addAll([0, v, end, v]);
    }
    this.lines(fine, _thin(lines, .14), .7);
    this.lines(bold, _thin(lines, .3), .9);
  }

  /// A measure from [a] to [b] with a tick at both ends.
  void _measure(double a, double b, double y, int color, String text) {
    line(a, y, b, y, color, .9);
    line(a, y - 4, a, y + 4, color, .9);
    line(b, y - 4, b, y + 4, color, .9);
    words(text, (a + b) / 2, y - 6, 7, color, spacing: 1);
  }

  void _drawn(int color, List<String> paths, [double w = 1.8]) {
    for (final path in paths) {
      c.drawPath(_shapeOf(path), pen(color, w)..strokeJoin = StrokeJoin.round);
    }
  }

  bool drawPlan(String id) {
    final x = mid, bob = 3 * sin(phase);
    switch (id) {
      case 'field-strip':
        const l = 0xffe4f2ff;
        still(1, () {
          _gridPaper(0xff123f78, 0xff0c2c58, l);
          for (double u = 0; u < end; u += 14) {
            line(u, 75, u + 7, 75, 0x66e4f2ff, .8);
          }
          words('FIELD STRIP', x + (narrow ? 34 : 120), 136, 8, 0xaae4f2ff, spacing: 5);
        });
        // Pulled apart along its axis, and together again.
        final open = 1 + .5 * sin(phase), k = narrow ? .8 : 1.3;
        final parts = <(double, double, double, List<String>)>[
          (-118, 1, 0, ['M-30-9H18L24-4V16C10 14-8 20-26 26L-34 24V-4ZM-26-4H14M-28 4V20']),
          (-46, .6, 0, ['M-34-14H34V12H-34ZM-34-8H34M-22-14V-20H26V-14M-14 0H10V7H-14ZM18-4H28']),
          (-46, .6, 34, ['M-4 0H12L6 30H-10ZM-20-2C-20 12-8 14-4 8']),
          (8, .1, 40, ['M-9-14H9L14 18L-2 22ZM-6-6H9M-4 2H11M-3 10H12']),
          (22, .25, -30, ['M-24 0C-24-9 24-9 24 0C24 9-24 9-24 0ZM-24 0H24M-17-7V7M17-7V7M-6 8V13H6V8']),
          (52, 0, 0, ['M-26-11H26V11H-26ZM-18-11V11M-8-11V11M2-11V11M12-11V11M20-11V11']),
          (118, -.6, 0, ['M-34-4H34V4H-34ZM24-7H34V7H24ZM-34-2H34']),
          (168, -1, 0, ['M-9-7H9V7H-9ZM-3-7V7M4-7V7']),
          (-84, 1, -36, ['M-14 0L-10-5L-6 5L-2-5L2 5L6-5L10 5L14 0']),
        ];
        for (final (i, (u, way, v, paths)) in parts.indexed) {
          place(x + (u - way * 16 * open) * k * .92, 66 + v * (narrow ? .8 : 1.02) * (.86 + .2 * open), k * 1.04, () => still(2 + i, () {
            _drawn(0x33000818, paths, 5);
            _drawn(l, paths, 1.7);
          }, at: const Rect.fromLTRB(-40, -26, 40, 36)));
        }
        for (final (i, (u, v)) in const [(-122.0, 24.0), (62.0, 24.0), (118.0, 98.0), (-10.0, 118.0)].indexed) {
          if (narrow && i == 0) continue;
          disc(x + u * k * .92, v, 6.4, 0xffffd86a, 1.3);
          words('${i + 1}', x + u * k * .92, v, 7, 0xffffd86a);
        }
      case 'sub-plan':
        const l = 0xffd8fff4;
        still(1, () {
          _gridPaper(0xff0f4a4a, 0xff0a3038, l);
          place(x, 70, narrow ? .78 : 1.2, () {
            const hull = 'M-128 2C-124-20-96-26-60-26H70C104-26 128-14 134 0C128 16 104 28 70 28H-60C-96 28-124 24-128 2Z';
            shape(0x22d8fff4, hull);
            _drawn(l, [hull, 'M-20-26L-14-48H24L30-26M-4-48V-62H6V-56H14M-128 2L-148-16V22L-128 6M-150-3H-128'], 1.8);
            _drawn(_thin(l, .8), ['M-86-24V26M-46-26V28M-2-26V28M44-26V28M88-24V26M-86 4H88M-128 4H-86M88 2H132'], 1.1);
            for (int i = 0; i < 3; i++) {
              _drawn(l, ['M94 ${8 + i * 5}H122', 'M-40 ${-16 + i * 7}H-10'], 1);
            }
            ring(6, (_) => disc(0, 0, 0, 0));
            disc(-66, 16, 8, l, 1.3);
            disc(-66, 16, 3, l, 1);
            disc(20, 16, 7, l, 1.3);
            for (int i = 0; i < 4; i++) {
              round(50.0 + (i % 2) * 18, -20.0 + (i ~/ 2) * 12, 14, 8, 2, l, 1);
            }
            for (int i = 0; i < 3; i++) {
              disc(8.0 + i * 13, -10, 4, 0xffffd07a, 1.4);
            }
          });
          if (!narrow) _measure(x - 156, x + 162, 136, _thin(l, .8), 'LENGTH 74 M');
          if (narrow) _measure(x - 100, x + 104, 132, _thin(l, .8), 'LENGTH 74 M');
        });
        final k = narrow ? .78 : 1.2;
        c.save();
        c.translate(x - 152 * k, 70 + 3 * k);
        c.scale(1, cos(phase * 3));
        line(0, -20 * k, 0, 20 * k, 0xffffd07a, 3);
        c.restore();
        for (int i = 0; i < 3; i++) {
          final t = (time * 2 + i / 3) % 1;
          arc(x + 134 * k, 70, 20 + 90 * t, -.5, 1, _thin(l, .8 * (1 - t)), 1.4);
        }
      case 'star-map':
        const gold = 0xfff0d08a;
        still(1, () {
          _wash([0xff101838, 0xff1c2a5a, 0xff101838], across: true);
          for (int i = 0; i < end / 3; i++) {
            disc(end * _strewn(i, 2), 150 * _strewn(i, 3), .4 + .8 * _strewn(i, 4), 0xaaf4f0ff);
          }
          box(6, 6, end - 12, .9, 0x88f0d08a);
          box(6, 143, end - 12, .9, 0x88f0d08a);
          // Figures between the stars.
          for (int i = 0; i < end / 130; i++) {
            final u = 40 + i * 130.0, dots = [for (int j = 0; j < 6; j++) Offset(u + 88 * _strewn(j, i + 9), 24 + 100 * _strewn(j, i + 30))]..sort((a, b) => a.dx.compareTo(b.dx));
            if ((u + 44 - x).abs() < 100) continue;
            for (int j = 0; j < 5; j++) {
              line(dots[j].dx, dots[j].dy, dots[j + 1].dx, dots[j + 1].dy, 0x88f0d08a, .9);
            }
            for (final p in dots) {
              c.drawPath(spark(p.dx, p.dy, 5, waist: .3), pen(0xfffff4d8));
            }
          }
        });
        c.save();
        c.translate(x, 75);
        for (final (part, turn) in [(2, phase / 6), (3, .14 * sin(phase))]) {
          c.save();
          c.rotate(turn);
          still(part, () {
            if (part == 2) {
              disc(0, 0, 67, gold, 1.4);
              disc(0, 0, 58, gold, .9);
              ring(72, (i) => line(0, -58, 0, i % 6 == 0 ? -67 : -62, gold, i % 6 == 0 ? 1.3 : .7));
              ring(12, (i) => i.isEven ? disc(0, -72, 1.8, gold) : c.drawPath(spark(0, -72, 4, waist: .3), pen(gold)));
            } else {
              disc(0, 0, 50, 0x551c2a6a);
              disc(0, 0, 50, gold, .9);
              for (final (a, b) in [(24.0, 50.0), (38.0, 50.0), (10.0, 50.0)]) {
                c.drawOval(Rect.fromCenter(center: Offset.zero, width: a * 2, height: b * 2), pen(0x88f0d08a, .8));
              }
              line(-50, 0, 50, 0, 0x88f0d08a, .8);
              line(0, -50, 0, 50, 0x88f0d08a, .8);
              final way = [for (final (a, r) in [(3.4, 40.0), (3.9, 26.0), (4.6, 30.0), (5.3, 18.0), (.2, 24.0), (.7, 40.0), (1.4, 32.0)]) Offset.fromDirection(a, r)];
              for (int i = 0; i < way.length - 1; i++) {
                line(way[i].dx, way[i].dy, way[i + 1].dx, way[i + 1].dy, 0xffffffff, 1.1);
              }
              for (final p in way) {
                c.drawPath(spark(p.dx, p.dy, 7, waist: .3), pen(0xffffffff));
              }
            }
          }, at: const Rect.fromLTRB(-80, -80, 80, 80));
          c.restore();
        }
        _pearlStar(0, 0, 12 + sin(phase * 2), 0);
        c.restore();
      case 'radar-sweep':
        const g = 0xff5aff9a;
        still(1, () {
          _wash([0xff04180e, 0xff0a2c1a, 0xff04180e], across: true);
          final path = <double>[];
          for (double u = x % 30; u < end; u += 30) {
            path.addAll([u, 0, u, 150]);
          }
          for (double v = 15; v < 150; v += 30) {
            path.addAll([0, v, end, v]);
          }
          lines(path, 0x225aff9a, .8);
          for (int i = 1; i < 14; i++) {
            disc(x, 75, i * 34.0, _thin(g, i.isEven ? .22 : .4), 1);
          }
          for (int i = 0; i < 36; i++) {
            final way = Offset.fromDirection(i * pi / 18);
            line(x + way.dx * 62, 75 + way.dy * 62, x + way.dx * (i % 3 == 0 ? 72 : 67), 75 + way.dy * (i % 3 == 0 ? 72 : 67), g, 1);
          }
          line(0, 75, end, 75, 0x885aff9a, 1);
          line(x, 0, x, 150, 0x885aff9a, 1);
        });
        final area = Rect.fromCircle(center: Offset(x, 75), radius: end);
        c.drawCircle(
          area.center,
          end,
          pen(0xffffffff)..shader = SweepGradient(transform: GradientRotation(phase), colors: const [Color(0x005aff9a), Color(0x005aff9a), Color(0x885aff9a)], stops: const [0, .72, 1]).createShader(area),
        );
        final hand = Offset.fromDirection(phase, end);
        line(x, 75, x + hand.dx, 75 + hand.dy, g, 1.8);
        for (int i = 0; i < 9; i++) {
          final a = i * 2.4, r = narrow ? 28 + 8.0 * i : 30 + 36.0 * i;
          final p = Offset(x, 75) + Offset(cos(a) * r, sin(a) * min(r, 62.0));
          final past = ((phase - atan2(p.dy - 75, p.dx - x)) / (2 * pi)) % 1;
          final lit = 1 - past;
          glow(p.dx, p.dy, 12, _thin(g, .8 * lit));
          disc(p.dx, p.dy, 3, _thin(i == 3 ? 0xffff5a4a : 0xffd8ffe4, .15 + .85 * lit));
          if (i == 3) disc(p.dx, p.dy, 8, _thin(0xffff5a4a, lit), 1.4);
        }
      case 'thermal':
        still(1, () {
          _wash([0xff14063c, 0xff2a0a6a, 0xff3a1080]);
          const heat = [0xff4a1a9a, 0xff8a1f9a, 0xffd8306a, 0xffff6a2a, 0xffffb83a, 0xfffff4b0];
          void warm(double s, int color, double grow) {
            c.save();
            c.translate(x, 80);
            // Someone aiming, seen by their warmth.
            for (final (path, w) in [('M-4-30V24', 30.0), ('M-8 26L-24 74M4 26L22 74', 17.0), ('M4-20L36-8L62-20', 12.0), ('M-6-18L18-2L48-18', 11.0)]) {
              final p = _shapeOf(path);
              c.drawPath(p, pen(color, max(1, w * s + grow))..strokeJoin = StrokeJoin.round);
            }
            disc(2, -48, 13 * s + grow / 2, color);
            if (s > .8) line(34, -21, 98, -24, _mix(color, 0xff2a0a6a, .5), 5 + grow * .4);
            c.restore();
          }

          for (final (i, color) in heat.indexed) {
            warm(1.1 - i * .19, color, 14.0 - i * 5.4 > 0 ? 14 - i * 5.4 : 0);
          }
          for (int i = 0; i < end / 80; i++) {
            final u = end * _strewn(i, 3);
            if ((u - x).abs() < 130) continue;
            final v = 90 + 40 * _strewn(i, 4), r = 10 + 14 * _strewn(i, 5);
            for (int j = 0; j < 4; j++) {
              oval(u, v, r * 1.5 * (1 - j * .24), r * (1 - j * .24), _thin(heat[j], .7));
            }
          }
          for (double v = 0; v < 150; v += 3) {
            box(0, v, end, 1, 0x1a000000);
          }
          for (int i = 0; i < heat.length; i++) {
            box(end - 22, 120 - i * 16.0, 8, 16, heat[i]);
          }
          _drawn(0xffffffff, ['M${x - 92} 26V14H${x - 80}M${x + 116} 14H${x + 128}V26M${x + 128} 124V136H${x + 116}M${x - 80} 136H${x - 92}V124'], 1.8);
        });
        final blink = (time * 6).floor().isEven;
        if (blink) disc(x - 84, 24, 3, 0xffff4a4a);
        words('36.7°', x + 104, 26, 9, 0xffffffff);
        _drawn(0xccffffff, const [], 1);
        place(x + 2, 32, 1 + .06 * sin(phase * 2), () => _drawn(0xffffffff, ['M-14 0H-6M6 0H14M0-14V-6M0 6V14'], 1.4));
      case 'drone-view':
        still(1, () {
          box(0, 0, end, 150, 0xff1c2a2c);
          // Streets and roofs from above.
          for (int i = 0; i * 58 < end + 58; i++) {
            for (int j = 0; j < 3; j++) {
              final u = i * 58.0 - 14, v = j * 52.0 - 4;
              if (_strewn(i, j) > .8) {
                box(u, v, 46, 40, 0xff2f4a3a);
                for (int k = 0; k < 6; k++) {
                  disc(u + 6 + 34 * _strewn(k, i), v + 6 + 28 * _strewn(k, j + 4), 5, 0xff3f6a4a);
                }
              } else {
                final w = 20 + 24 * _strewn(i, j + 5);
                box(u + 3, v + 4, 46, 40, 0x55000000);
                box(u, v, w, 40, 0xff4a5a5c);
                box(u + w + 2, v, 44 - w, 18 + 20 * _strewn(i, j + 8), 0xff5c6c6c);
                box(u + 4, v + 5, 6, 6, 0xff6f8080);
                box(u + w - 9, v + 26, 6, 9, 0xff3a4848);
              }
            }
          }
          for (double u = 0; u < end; u += 16) {
            box(u, 42, 8, 1, 0x88e8f0d8);
            box(u, 94, 8, 1, 0x88e8f0d8);
          }
          _wash([0x55001014, 0x00001014, 0x55001014]);
        });
        for (int i = 0; i < end / 70; i++) {
          final way = i.isEven ? 1.0 : -1.0, t = (_strewn(i, 3) + way * time * 1) % 1;
          round(-12 + (end + 24) * t, (i % 4 < 2 ? 41 : 93) + way * 2.6 - 2.4, 11, 5, 1.6, const [0xfff0e8d8, 0xffd8584a, 0xff8ab8d8][i % 3]);
          box(-12 + (end + 24) * t + (way > 0 ? 10 : -4), (i % 4 < 2 ? 41 : 93) + way * 2.6 - 1.4, 5, 3, 0x88fff4c0);
        }
        final ease = sin(phase), px = x + 26 * ease, py = 68 + 9 * cos(phase);
        c.save();
        c.translate(px, py);
        c.rotate(.12 * sin(phase * 2));
        _drawn(0xffff5a4a, ['M-34-20V-32H-22M22-32H34V-20M34 20V32H22M-22 32H-34V20'], 2.4);
        c.restore();
        disc(px, py, 3, 0xffff5a4a);
        disc(px, py, 11, 0xccff5a4a, 1.3);
        final way = narrow ? -1 : 1;
        line(px + way * 34, py - 32, px + way * 52, py - 46, 0xffff5a4a, 1.2);
        words('TARGET', px + way * 74, py - 47, 8, 0xffff5a4a, spacing: 1);
        still(2, () {
          _drawn(0xffeaf6f0, ['M16 34V14H36M${end - 36} 14H${end - 16}V34M${end - 16} 116V136H${end - 36}M36 136H16V116'], 2);
          for (int i = 0; i < 13; i++) {
            line(end - 30, 39.0 + i * 6, end - (i % 3 == 0 ? 42 : 36), 39.0 + i * 6, 0xccf0f8f4, 1);
          }
        });
        if ((time * 6).floor().isEven) disc(end - 74, 21, 3.4, 0xffff4a4a);
        words('REC', end - 56, 21, 9, 0xffffffff, spacing: 1);
      case 'circuit-heart':
        still(1, () {
          _wash([0xff0c0a24, 0xff1c1244, 0xff0c0a24], across: true);
          for (int i = 0; i < end / 13; i++) {
            c.drawPath(_trace(i, 7), pen(const [0xff3a2a7a, 0xff2a3a8a, 0xff5a2a7a][i % 3], 1.6));
          }
          for (int side = -1; side <= 1; side += 2) {
            for (int j = 0; j < 9; j++) {
              final v = 27.0 + j * 12, out = 150 + 40.0 * _strewn(j, side + 3), bend = 20 + 9.0 * (j - 4).abs();
              final to = 75 + (v - 75) * 1.35;
              _drawn(0xffff5f9f, ['M${x + side * 40} ${v}H${x + side * (56 + bend)}L${x + side * (56 + bend + (to - v).abs())} ${to}H${x + side * out}'], 1.5);
              disc(x + side * out, to, 3, 0xff0c0a24);
              disc(x + side * out, to, 3, 0xffffa0c8, 1.5);
            }
          }
          glow(x, 75, 110, 0x88ff3f8a);
        });
        final beat = 1 + .05 * pow(.5 + .5 * sin(phase * 4), 3);
        // Not [still], or a picture would be kept of every size it beats through.
        place(x, 74, 1.2 * beat, () {
          const heart = 'M0 46C-60 6-56-40-26-40C-10-40-2-30 0-20C2-30 10-40 26-40C56-40 60 6 0 46Z';
          shape(0xff1a0c2c, heart);
          c.save();
          c.clipPath(_shapeOf(heart));
          for (int i = 0; i < 7; i++) {
            _drawn(_thin(0xffff5f9f, .75), ['M-60 ${-34 + i * 12}H${-26 + i * 4}L${-16 + i * 4} ${-24 + i * 12}H60'], 1.3);
          }
          c.restore();
          round(-15, -17, 30, 30, 4, 0xff0c0a24);
          round(-15, -17, 30, 30, 4, 0xffffc8e0, 1.8);
          round(-8, -10, 16, 16, 2, 0xffff5f9f);
          for (int i = 0; i < 4; i++) {
            for (final (a, b, d, e) in [(-15.0, -13.0 + i * 7, -20.0, -13.0 + i * 7), (15.0, -13.0 + i * 7, 20.0, -13.0 + i * 7), (-11.0 + i * 7, -17.0, -11.0 + i * 7, -22.0), (-11.0 + i * 7, 13.0, -11.0 + i * 7, 18.0)]) {
              line(a, b, d, e, 0xffffc8e0, 1.4);
            }
          }
          c.drawPath(_shapeOf(heart), pen(0x66ff5f9f, 6));
          c.drawPath(_shapeOf(heart), pen(0xffffb0d0, 2));
        });
        for (int side = -1; side <= 1; side += 2) {
          for (int j = 0; j < 9; j += 2) {
            final v = 27.0 + j * 12, t = (time * 2 + j / 9) % 1, bend = 20 + 9.0 * (j - 4).abs();
            final u = 40 + (16 + bend) * t;
            glow(x + side * u, v, 8, _thin(0xffffffff, .9 * sin(t * pi)));
          }
        }
      case 'safe-cracker':
        const b = 0xffe8c88a;
        still(1, () {
          _gridPaper(0xff1c3028, 0xff12211c, b, step: 12);
          for (double u = x % 96; u < end; u += 96) {
            if ((u - x).abs() < 90) continue;
            for (int j = 0; j < 3; j++) {
              round(u - 40, 8.0 + j * 46, 80, 40, 3, 0x33000000);
              round(u - 40, 8.0 + j * 46, 80, 40, 3, _thin(b, .5), 1.1);
              disc(u, 28.0 + j * 46, 5, _thin(b, .6), 1.1);
              line(u - 24, 28.0 + j * 46, u - 12, 28.0 + j * 46, _thin(b, .5), 1.4);
            }
          }
          disc(x, 75, 73, 0xff16261f);
          disc(x, 75, 73, b, 2);
          disc(x, 75, 66, _thin(b, .6), 1);
          for (int i = 0; i < 24; i++) {
            final p = Offset(x, 75) + Offset.fromDirection(i * pi / 12, 69.4);
            disc(p.dx, p.dy, 1.7, b);
          }
        });
        c.save();
        c.translate(x, 75);
        for (int i = 0; i < 8; i++) {
          c.save();
          c.rotate(i * pi / 4);
          final out = 4 * (.5 + .5 * sin(phase));
          round(-5, -63 - out, 10, 22, 2, 0xff16261f);
          round(-5, -63 - out, 10, 22, 2, b, 1.4);
          c.restore();
        }
        for (final (part, r, turn) in [(2, 42.0, sin(phase) * 1.2), (3, 20.0, -sin(phase) * 1.2)]) {
          c.save();
          c.rotate(turn);
          still(part, () {
            if (part == 2) {
              disc(0, 0, r, 0xff20382e);
              disc(0, 0, r, b, 2);
              ring(50, (i) => line(0, -r + 2, 0, -r + (i % 5 == 0 ? 10 : 6), b, i % 5 == 0 ? 1.5 : .8));
              ring(10, (i) {
                c.save();
                c.translate(0, -26);
                words('${i * 10}', 0, 0, 6, b);
                c.restore();
              });
            } else {
              ring(5, (_) {
                line(0, 0, 0, -30, b, 5);
                disc(0, -31, 5, b);
              });
              disc(0, 0, 12, 0xff20382e);
              disc(0, 0, 12, b, 2.4);
              c.drawPath(spark(0, 0, 8), pen(0xfffff0c8));
            }
          }, at: Rect.fromLTRB(-r - 20, -r - 20, r + 20, r + 20));
          c.restore();
        }
        c.restore();
        poly(0xffff6a4a, [x - 5, 4, x + 5, 4, x, 14]);
        gleam(x + 46, 26 + bob * .3, 13, 0xffffffff);
      default:
        return false;
    }
    return true;
  }
}
