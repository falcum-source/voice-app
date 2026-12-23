part of 'card_styles.dart';

/// Soft, dreamy banners: pearl light, clouds and glass.
extension _DreamBanners on _BannerArt {
  /// The sky across the banner in [colors], with shafts of light and out-of-focus dots.
  void _dreamSky(List<int> colors, int seed, {int light = 0xffffffff, bool shafts = true}) {
    _wash(colors, across: true);
    fade(0, 70, _thin(_mix(colors.first, 0xff000000, .35), .5));
    if (shafts) {
      for (int i = 0; i < 6; i++) {
        final u = end * _strewn(i, seed), w = 8 + 34 * _strewn(i, seed + 1), lean = i.isEven ? 90.0 : 70.0;
        c.drawPath(
          _points([u, 160, u + w, 160, u + w + lean, -10, u + lean, -10]),
          pen(0xffffffff)
            ..shader = LinearGradient(
              begin: Alignment.bottomCenter,
              end: Alignment.topCenter,
              colors: [Color(light & 0x00ffffff), Color(_thin(light, .34)), Color(light & 0x00ffffff)],
            ).createShader(Rect.fromLTRB(0, 0, end, 150)),
        );
      }
    }
    for (int i = 0; i < end / 40; i++) {
      final u = end * _strewn(i, seed + 2), v = 150 * _strewn(i, seed + 3), r = 5 + 18 * _strewn(i, seed + 4);
      disc(u, v, r, _thin(light, .1));
      disc(u, v, r, _thin(light, .14), .8);
    }
  }

  /// A bank of soft cloud, lit from above.
  void _billow(double y, double r, int color, int light, int seed) {
    final n = (end / (r * .82)).ceil() + 1;
    for (int i = 0; i < n; i++) {
      final u = i * r * .82 - 4, v = y + r * .5 * _strewn(i, seed), size = r * (.72 + .5 * _strewn(i, seed + 1));
      disc(u, v, size, color);
      glow(u - size * .2, v - size * .42, size * .8, _thin(light, .9));
    }
    c.drawRect(Rect.fromLTRB(-10, y + r * .7, end + 10, 200), pen(color));
  }

  void _pearlBall(double x, double y, double r) {
    final area = Rect.fromCircle(center: Offset(x, y), radius: r);
    c.drawOval(
      area,
      pen(0xffffffff)
        ..shader = const RadialGradient(
          center: Alignment(-.35, -.4),
          radius: 1,
          colors: [Color(0xffffffff), Color(0xfffdeefc), Color(0xffe4d2ff), Color(0xffb8c8ff), Color(0xffd8fff0)],
          stops: [0, .28, .56, .82, 1],
        ).createShader(area),
    );
    disc(x - r * .34, y - r * .4, r * .18, 0xddffffff);
  }

  void _bubble(double x, double y, double r, double turn) {
    final area = Rect.fromCircle(center: Offset(x, y), radius: r);
    c.drawOval(
      area,
      pen(0xffffffff)
        ..shader = const RadialGradient(colors: [Color(0x08ffffff), Color(0x14ffffff), Color(0x66ffffff)], stops: [0, .74, 1]).createShader(area),
    );
    c.drawOval(
      area.deflate(r * .05),
      pen(0xffffffff, r * .09)
        ..shader = SweepGradient(
          transform: GradientRotation(turn),
          colors: const [Color(0xccff9fe0), Color(0xccffe9a0), Color(0xcc9fffe0), Color(0xcc9fc4ff), Color(0xccd0a0ff), Color(0xccff9fe0)],
        ).createShader(area),
    );
    arc(x, y, r * .74, -2.7, .9, 0xeeffffff, r * .09);
    arc(x, y, r * .74, .5, .35, 0x99ffffff, r * .06);
  }

  void _turret(double x, double y, double w, double h, int wall, int roof, int lamp) {
    box(x - w / 2, y - h, w, h, wall);
    box(x, y - h, w / 2, h, _thin(0xff4a2a8a, .16));
    poly(roof, [x - w * .68, y - h, x, y - h - w * 1.6, x + w * .68, y - h]);
    poly(_thin(0xff2a1a5a, .22), [x, y - h, x, y - h - w * 1.6, x + w * .68, y - h]);
    line(x, y - h - w * 1.6, x, y - h - w * 1.6 - 9, wall, 1.2);
    poly(0xffff9fc4, [x, y - h - w * 1.6 - 9, x + 9, y - h - w * 1.6 - 6, x, y - h - w * 1.6 - 3]);
    for (double v = y - h + w * .7; v < y - 6; v += w * 1.1) {
      c.drawPath(_window(x, v + w * .3, w * .13, w * .5), pen(lamp));
    }
  }

  bool drawDream(String id) {
    final x = mid, bob = 3 * sin(phase);
    switch (id) {
      case 'moon-swing':
        still(1, () {
          _dreamSky([0xff2a2f86, 0xff6a5cc8, 0xffe8a0d8, 0xff8a78d8], 3, light: 0xffffe4f8);
          glow(x + 6, 60, 120, 0x99fff0d8);
          crescent(x + 6, 62, 58, -.42, 0xfffff2d2);
          _billow(136, 24, 0xffb09ae8, 0xffffe0f6, 4);
        });
        for (int i = 0; i < end / 70; i++) {
          final u = end * _strewn(i, 5), l = 20 + 62 * _strewn(i, 6);
          if ((u - x).abs() < 74) continue;
          c.save();
          c.translate(u, -4);
          c.rotate(.05 * sin(phase + i));
          line(0, 0, 0, l, 0x88fff4e0, .8);
          _pearlStar(0, l + 6, 5 + 6 * _strewn(i, 7), 0);
          c.restore();
        }
        c.save();
        c.translate(x - 4, -14);
        c.rotate(.13 * sin(phase));
        line(-17, 0, -17, 116, 0xfffff4e0, 1.3);
        line(17, 0, 17, 116, 0xfffff4e0, 1.3);
        place(0, 116, 1, () => still(2, () {
          shape(0xfff8d8c8, 'M4-2C18-3 28 2 32 14L27 16C22 9 14 7 2 6Z');
          shape(0xff5a4ab0, 'M27 13L34 12L35 18L27 18Z');
          round(-22, 0, 44, 4.4, 2, 0xffffe0a0);
          shape(0xffffffff, 'M-7-30C-13-14-20-6-22 1H14C18-2 14-16 7-30Z');
          shape(0xffd8c8ff, 'M1-30C4-14 8-6 6 1H14C18-2 14-16 7-30Z');
          line(5, -25, 17, -31, 0xfff8d8c8, 3.2);
          disc(0, -38, 8, 0xfff8d8c8);
          shape(0xff3a2f8a, 'M-8-38C-10-54 12-52 9-38C6-45 0-45-3-39C-4-26-14-16-32-15C-18-22-12-28-8-38Z');
          shape(0xffff8fc0, 'M-6-46L-16-52L-14-43ZM-6-46L-12-36L-4-40Z');
        }, at: const Rect.fromLTRB(-36, -58, 40, 22)));
        c.restore();
      case 'glass-heart':
        still(1, () {
          _dreamSky([0xff4a1a5a, 0xffa83a8a, 0xffff9fc0, 0xff8a4ac0], 5, light: 0xffffe0f0);
          glow(x, 74, 150, 0x99ffd8ec);
        });
        for (int i = 0; i < 16; i++) {
          final a = i * 2.4, r = 80 + 90 * _strewn(i, 3), sway = sin(phase + i);
          place(x + cos(a) * r * fit * 1.3, 75 + sin(a) * 52 + 4 * sway, .5 + _strewn(i, 4), () {
            poly(i.isEven ? 0xaaffd8f0 : 0xaac8d8ff, [-5, 4, 1, -8, 7, 3]);
            poly(0xccffffff, [-5, 4, 1, -8, 2, 3.4]);
          }, turn: a + .4 * sway);
        }
        stand(2, x, 74 + bob, 1.3, () {
          const heart = 'M0 46C-60 6-56-40-26-40C-10-40-2-30 0-20C2-30 10-40 26-40C56-40 60 6 0 46Z';
          shape(0xccff7fb8, heart);
          c.save();
          c.clipPath(_shapeOf(heart));
          const at = [-52.0, -20.0, -30.0, -44.0, 0.0, -20.0, 30.0, -44.0, 52.0, -20.0, 40.0, 10.0, 0.0, 48.0, -40.0, 10.0];
          const mid1 = [-24.0, -20.0, 0.0, 4.0, 24.0, -20.0, 0.0, 22.0];
          void piece(int color, List<double> p) {
            poly(color, p);
            poly(0x88ffffff, [...p, p[0], p[1]], .9);
          }

          piece(0x99ffffff, [at[0], at[1], at[2], at[3], mid1[0], mid1[1]]);
          piece(0x55ffe0f8, [at[2], at[3], at[4], at[5], mid1[0], mid1[1]]);
          piece(0x669fc4ff, [at[0], at[1], mid1[0], mid1[1], at[14], at[15]]);
          piece(0x88ffd0ec, [mid1[0], mid1[1], at[4], at[5], mid1[2], mid1[3]]);
          piece(0x44c080ff, [mid1[0], mid1[1], mid1[2], mid1[3], mid1[6], mid1[7], at[14], at[15]]);
          piece(0x66ffffff, [mid1[4], mid1[5], at[4], at[5], mid1[2], mid1[3]]);
          piece(0x44ff4f9f, [at[4], at[5], at[6], at[7], mid1[4], mid1[5]]);
          piece(0x889fe8ff, [at[6], at[7], at[8], at[9], mid1[4], mid1[5]]);
          piece(0x33a040c0, [mid1[4], mid1[5], at[8], at[9], at[10], at[11]]);
          piece(0x66ffb0dc, [mid1[2], mid1[3], mid1[4], mid1[5], at[10], at[11], mid1[6], mid1[7]]);
          piece(0x99ffffff, [at[14], at[15], mid1[6], mid1[7], at[12], at[13]]);
          piece(0x44c060d0, [mid1[6], mid1[7], at[10], at[11], at[12], at[13]]);
          c.restore();
          c.drawPath(_shapeOf(heart), pen(0xffffffff, 2.2));
          brushed('M-40-16C-40-28-32-33-24-33', 4, 0xffffffff, by: const [0, 1, 0]);
        }, turn: .05 * sin(phase));
        gleam(x + 34, 40, 20, 0xffffffff);
        gleam(x - 46, 100, 14, 0xffffffff, shift: 2);
      case 'pearl-tide':
        still(1, () {
          _dreamSky([0xff3a4aa8, 0xff8a9cf0, 0xfff0c8f4, 0xffa0a8f0], 7);
          glow(x, 62, 130, 0xaaffffff);
          _pearlBall(x, 60, 48);
          _billow(98, 11, 0xffb8b0ec, 0xffffffff, 3);
        });
        for (int i = 0; i < 4; i++) {
          final wave = swell(100 + i * 13, phase + i * 1.8, 4);
          c.drawPath(wave, pen(const [0xffa8b4f4, 0xff8a9aec, 0xff6f80dc, 0xff5a68c8][i]));
          c.drawPath(wave, pen(0x99ffffff, 1.1));
        }
        for (int i = 0; i < 7; i++) {
          final w = (52 - i * 5) * (1 + .16 * sin(phase * 2 + i));
          round(x - w / 2, 103.0 + i * 6.4, w, 2.4, 1.2, 0xaaffffff);
        }
        for (final (i, (u, r)) in const [(-.3, 11.0), (-.16, 7.0), (.17, 9.0), (.29, 13.0), (.37, 6.0), (-.44, 8.0)].indexed) {
          final v = 122 + 12.0 * (i % 3) + 3 * sin(phase + i * 1.7);
          place(x + end * u, v, 1, () => still(10 + i, () => _pearlBall(0, 0, r), at: Rect.fromLTRB(-r - 1, -r - 1, r + 1, r + 1)));
          c.drawOval(Rect.fromCenter(center: Offset(x + end * u, v + r * .8), width: r * 3, height: 4), pen(0x66ffffff, 1));
        }
      case 'cloud-castle':
        still(1, () {
          _dreamSky([0xff6a4ab8, 0xffd87ac8, 0xffffc8a8, 0xffc878d0], 9, light: 0xffffeed8);
          glow(x + 10, 60, 140, 0xaafff0d0);
          for (int i = 0; i < 5; i++) {
            arc(x - 150 * fit, 150, 118.0 - i * 5, pi, pi, const [0x88ff8f9f, 0x88ffc88f, 0x88fff49f, 0x889fffc0, 0x889fc0ff][i], 5);
          }
          _billow(112, 22, 0xffe09ad8, 0xffffe8f0, 2);
        });
        c.save();
        c.translate(0, bob * .7);
        still(2, () => place(x, 118, narrow ? .92 : 1.1, () {
          const wall = 0xfffff4fb, lamp = 0xffffb84a;
          _turret(-46, 4, 14, 46, wall, 0xff8f7af0, lamp);
          _turret(46, 4, 14, 52, wall, 0xff8f7af0, lamp);
          box(-50, -26, 100, 34, wall);
          for (int i = 0; i < 9; i++) {
            box(-50 + i * 12.2, -31, 7, 6, wall);
          }
          _turret(-22, 0, 17, 66, wall, 0xff7a68e8, lamp);
          _turret(24, 0, 16, 58, wall, 0xff7a68e8, lamp);
          _turret(1, 0, 23, 78, wall, 0xff6a56dc, lamp);
          c.drawPath(_window(1, 8, 8, 24), pen(0xff8a5ac0));
          c.drawPath(_window(1, 8, 5, 18), pen(lamp));
        }));
        c.restore();
        c.save();
        c.translate(4 * sin(phase), 0);
        still(3, () => _billow(134, 20, 0xffc884dc, 0xffffdcf0, 5), slide: 5);
        c.restore();
        for (int i = 0; i < 4; i++) {
          final flap = 3 + 3 * sin(phase * 4 + i), u = x + (-120 + 30 * i) * fit + 8 * sin(phase + i), v = 34.0 + 9 * (i % 2);
          line(u - 7, v - flap, u, v, 0xffffffff, 1.5);
          line(u, v, u + 7, v - flap, 0xffffffff, 1.5);
        }
      case 'sky-tram':
        still(1, () {
          _dreamSky([0xff36307a, 0xffa85aa0, 0xffff9f80, 0xffffc890], 11, light: 0xffffe8c8);
          disc(x + 120 * fit, 88, 34, 0xfffff0c0);
          _billow(118, 26, 0xffd8789a, 0xffffd0b8, 3);
        });
        double cable(double u, int k) => (k == 0 ? 20.0 : 46.0) + 16 * u / end + 8 * sin(u / end * pi);
        final n = max(2, (end / 250).round()), gap = end / n;
        for (int k = 0; k < 2; k++) {
          final path = Path()..moveTo(-10, cable(-10, k));
          for (double u = 0; u <= end + 20; u += 20) {
            path.lineTo(u, cable(u, k));
          }
          c.drawPath(path, pen(k == 0 ? 0xaa2a1c50 : 0xff2a1c50, k == 0 ? 1.2 : 1.8));
          for (int i = -1; i <= n; i++) {
            final u = (i + (k == 0 ? 1 - time : time) + .36 * k) * gap;
            c.save();
            c.translate(u, cable(u, k));
            c.rotate(.03 * sin(phase * 2 + k));
            c.scale(k == 0 ? .62 : 1);
            still(2 + k, () {
              line(0, 0, 0, 18, 0xff2a1c50, 2.4);
              round(-7, -4, 14, 6, 3, 0xff2a1c50);
              round(-29, 17, 58, 42, 10, k == 0 ? 0xffb8608a : 0xffff6f7f);
              box(-29, 40, 58, 4, 0xfffff0d8);
              for (int j = 0; j < 3; j++) {
                round(-24 + j * 17.0, 23, 14, 14, 3, 0xffffe6a0);
                shape(0x55ffffff, 'M${-24 + j * 17} 34L${-15 + j * 17} 23H${-10 + j * 17}L${-22 + j * 17} 37Z');
              }
              disc(-14, 33, 3.4, 0xff4a2a5a);
              round(-18, 34, 8, 4, 2, 0xff4a2a5a);
              round(-24, 57, 48, 4, 2, 0xff2a1c50);
            }, at: const Rect.fromLTRB(-32, -6, 32, 64));
            c.restore();
          }
        }
        c.save();
        c.translate(5 * sin(phase), 0);
        still(4, () => _billow(140, 18, 0xffb05a90, 0xffffb8b0, 6), slide: 6);
        c.restore();
      case 'wish-jar':
        still(1, () {
          _dreamSky([0xff141a52, 0xff34348a, 0xff6a4ab0, 0xff1c1f60], 13, light: 0xffc8d8ff);
          glow(x, 86, 130, 0xaaffe08a);
        });
        for (int i = 0; i < 12; i++) {
          final t = (time + i / 12) % 1, a = i * 2.4;
          final u = x + sin(a) * 60 * t + 12 * sin(phase + i), v = 44 - 54 * t;
          c.drawPath(spark(u, v, 7 * sin(t * pi), points: 5, waist: .46, turn: phase * (i.isEven ? 1 : -1) + i), pen(_thin(0xffffe9a0, sin(t * pi))));
        }
        still(2, () => place(x, 88, 1.16, () {
          const glass = 'M-22-40H22C22-32 38-30 38-14V34C38 44 32 48 24 48H-24C-32 48-38 44-38 34V-14C-38-30-22-32-22-40Z';
          shape(0x33d8e8ff, glass);
          c.save();
          c.clipPath(_shapeOf(glass));
          for (int i = 0; i < 40; i++) {
            final u = -34 + 68 * _strewn(i, 2), v = 46 - 50 * _strewn(i, 3) * (1 - (u / 60).abs());
            c.drawPath(spark(u, v, 6 + 3 * _strewn(i, 4), points: 5, waist: .5, turn: i * 1.0), pen(const [0xffffe07a, 0xfffff4c0, 0xffffb86a, 0xffff9fd0, 0xff9fd8ff][i % 5]));
          }
          c.restore();
          c.drawPath(_shapeOf(glass), pen(0xccf0f6ff, 2.2));
          brushed('M-31-10C-32 6-31 22-29 34', 5, 0xaaffffff, by: const [0, 1, .8, 0]);
          round(-24, -46, 48, 8, 3, 0xffe8f0ff);
          shape(0xffc89a6a, 'M-18-46L-20-60H20L18-46Z');
          shape(0xff9a6a44, 'M4-46V-60H20L18-46Z');
          line(-24, -34, 24, -34, 0xffff8fb0, 3);
          shape(0xffff8fb0, 'M20-34C26-44 38-40 34-34C38-28 26-26 20-34Z');
        }));
        for (int i = 0; i < 5; i++) {
          gleam(x - 26 + i * 13, 112 - 8.0 * (i % 3), 11, 0xffffffff, shift: i * 1.3);
        }
      case 'aurora-fox':
        still(1, () {
          _wash([0xff08122e, 0xff12305a, 0xff1f5a78]);
          for (int i = 0; i < 3; i++) {
            peaks(142, 50.0 - i * 14, 90 - i * 16, i + 3, const [0xff16365a, 0xff102848, 0xff0a1a34][i], const [0xff2a5a7a, 0xff1c4060, 0xff14304e][i]);
          }
        });
        stars((end / 10).round(), 0xccdff6ff);
        for (int i = 0; i < 4; i++) {
          final path = Path()..moveTo(x + 20, 62.0 + i * 4);
          final low = <Offset>[];
          for (int j = 1; j <= 20; j++) {
            final t = j / 20, u = x + 20 + (end - x) * t * 1.05;
            final v = 62 + i * 4 - 34 * sin(t * 3 + i * .5) + 12 * t * sin(phase + t * 5 + i);
            path.lineTo(u, v);
            low.add(Offset(u, v + (6 + 26 * t) * (1 - .1 * i)));
          }
          for (final p in low.reversed) {
            path.lineTo(p.dx, p.dy);
          }
          final color = const [0xff5affc8, 0xff5ac8ff, 0xffb08aff, 0xffff9fe8][i];
          c.drawPath(
            path..close(),
            pen(0xffffffff)..shader = LinearGradient(colors: [Color(_thin(color, .75)), Color(_thin(color, 0))]).createShader(Rect.fromLTRB(x, 0, end, 150)),
          );
        }
        stand(2, x - 14, 74 + bob * 1.4, 1.22, () {
          const body = 'M-70-4L-54-18L-50-40L-39-25C-22-26 0-28 18-20C32-14 42-4 54 10L74 22L70 28L50 21C38 15 28 11 18 8C2 12-10 10-20 5L-46 22L-66 24L-66 18L-48 14L-36 0C-46 0-56-1-70-4Z';
          const tail = 'M14-18C32-48 66-54 104-36C86-36 74-28 64-15C52-1 36-3 22-8Z';
          for (final path in [tail, body]) {
            final p = _shapeOf(path);
            c.drawPath(p, pen(0x55bfffff, 7));
            shaded(p, const Rect.fromLTRB(-70, -50, 104, 28), const [0xffffffff, 0xffd8fff6, 0xff8fe8ff, 0xffb8a0ff], begin: Alignment.centerLeft, end: Alignment.centerRight);
          }
          shape(0xff9fd8f0, 'M-39-25L-36-41L-29-26Z');
          shape(0xff12305a, 'M-56-15L-48-17L-51-13Z');
          disc(-69, -5, 1.8, 0xff12305a);
        }, r: 108, turn: .05 * sin(phase));
        for (int i = 0; i < 14; i++) {
          final t = (time + i / 14) % 1;
          c.drawPath(spark(x + 30 + 200 * t * fit, 70 - 20 * sin(t * 3) + 40 * (_strewn(i, 3) - .5), 6 * sin(t * pi), waist: .2), pen(_thin(0xffffffff, sin(t * pi))));
        }
      case 'angel-wing':
        still(1, () {
          _dreamSky([0xff5a78c8, 0xffa8c4f4, 0xfffff0e0, 0xffa0b8f0], 15);
          glow(x, 70, 160, 0xddffffff);
          _beams(x, 70, 14, 0x2effffff, turn: .11);
        });
        final beat = .06 * sin(phase);
        for (final side in [-1.0, 1.0]) {
          c.save();
          c.translate(x + side * 9, 92 + bob * .5);
          c.scale(side * (narrow ? .84 : 1), narrow ? .84 : 1);
          c.rotate(-beat);
          still(2, () {
            // Feathers hang from the arm: long at its tip, short at the body.
            for (final (n, long, w, y) in const [(13, 1.0, 8.0, 0.0), (11, .62, 7.0, -3.0), (9, .34, 6.0, -6.0)]) {
              for (int i = 0; i < n; i++) {
                final t = i / (n - 1), u = 1 - t;
                final px = 2 * t * u * 22 + t * t * 86, py = 2 * t * u * -78 + t * t * -52;
                place(px, py + y, 1, () => _plume(1.62 - 1.5 * t * t, (30 + 52 * t) * long, w, 0xffffffff, long == 1 ? 0xffdfe8ff : 0xffffffff, 0xff9fb4dc));
              }
            }
            brushed('M-4 6C6-46 30-76 90-54', 15, 0xffffffff, by: const [.8, 1, .9, .7, .4]);
            c.drawPath(_shapeOf('M-4 0C6-50 32-82 92-57'), pen(0xff9fb4dc, 1));
          }, at: const Rect.fromLTRB(-20, -90, 180, 60));
          c.restore();
        }
        final halo = Rect.fromCenter(center: Offset(x, 32 + bob), width: 58, height: 17);
        c.drawOval(halo, pen(0x66ffe08a, 9));
        c.drawOval(halo, pen(0xffffe9a8, 3.6));
        for (int i = 0; i < end / 80; i++) {
          final t = (time + _strewn(i, 3)) % 1;
          place(end * _strewn(i, 4) + 20 * sin(phase + i * 2), -20 + 190 * t, .7, () => _plume(.9 * sin(phase + i) + .6, 26, 5, 0xf2ffffff, 0xffe6eeff, 0xffb8c8e8));
        }
      case 'soap-bubbles':
        still(1, () => _dreamSky([0xff6fc8d8, 0xffa8dcf0, 0xfff8d0ec, 0xffc0b0f4], 17));
        for (int i = 0; i < end / 34; i++) {
          final t = (time + _strewn(i, 2)) % 1, r = 5 + 15 * _strewn(i, 3);
          _bubble(end * _strewn(i, 4) + 12 * sin(phase + i * 2), 172 - 196 * t, r, phase + i);
        }
        _bubble(x, 74 + bob, 54, phase);
        _bubble(x + 82 * fit, 38 - bob, 21, -phase);
        _bubble(x - 86 * fit, 108 - bob, 27, phase + 2);
        gleam(x - 26, 44 + bob, 16, 0xffffffff);
      case 'snow-globe':
        still(1, () {
          _dreamSky([0xff1a2a5e, 0xff3f5aa8, 0xff8a9ae0, 0xff24346e], 19, light: 0xffdce8ff);
          glow(x, 70, 130, 0x88ffe8c0);
          box(0, 132, end, 20, 0xff14204a);
          for (int i = 0; i < 30; i++) {
            disc(end * _strewn(i, 5), 130 + 4 * _strewn(i, 6), 6 + 8 * _strewn(i, 7), 0xffe4ecff);
          }
          box(0, 134, end, 20, 0xffe4ecff);
        });
        still(2, () {
          disc(x, 66, 58, 0xff2a4a90);
          c.save();
          c.clipPath(Path()..addOval(Rect.fromCircle(center: Offset(x, 66), radius: 57)));
          disc(x + 24, 38, 11, 0xfffff2c8);
          oval(x, 124, 74, 32, 0xfff4f8ff);
          for (final (u, v, h) in [(-38.0, 98.0, 40.0), (-26.0, 102.0, 28.0), (36.0, 100.0, 44.0), (46.0, 104.0, 26.0)]) {
            pine(x + u, v, h, 0xff1f6a5a);
            pine(x + u, v - h * .52, h * .48, 0xffeaf4ff);
          }
          place(x - 2, 92, .74, () {
            _cabin(0xffa85a3a, 0xff7a3a28, 0xffffd87a);
            shape(0xfff8fbff, 'M-42-12L-24-34H22L42-12C30-18-30-18-42-12Z');
          });
          c.restore();
        });
        c.save();
        c.clipPath(Path()..addOval(Rect.fromCircle(center: Offset(x, 66), radius: 56)));
        for (int i = 0; i < 26; i++) {
          final t = (time + _strewn(i, 2)) % 1;
          disc(x - 56 + 112 * _strewn(i, 3) + 5 * sin(phase + i), 8 + 100 * t, 1 + 1.2 * _strewn(i, 4), 0xffffffff);
        }
        c.restore();
        still(3, () {
          disc(x, 66, 57, 0xffd8e8ff, 2.6);
          arc(x, 66, 49, -2.7, .9, 0xccffffff, 5);
          arc(x, 66, 49, -1.6, .16, 0xccffffff, 5);
          poly(0xff8a4a34, [x - 46, 112, x + 46, 112, x + 56, 138, x - 56, 138]);
          poly(0xff6a3424, [x + 8, 112, x + 46, 112, x + 56, 138, x + 14, 138]);
          round(x - 50, 108, 100, 7, 3, 0xffe8b86a);
          round(x - 60, 135, 120, 7, 3, 0xffe8b86a);
          c.drawPath(spark(x, 126, 8, points: 5, waist: .46), pen(0xffffe0a0));
        });
      case 'moon-rabbit':
        still(1, () {
          _dreamSky([0xff2c1a5e, 0xff7a3f98, 0xfff08ab8, 0xff5a3090], 21, light: 0xffffd8f0);
          glow(x + 20, 190, 220, 0x88fff0d8);
          disc(x + 20, 236, 136, 0xfffff0d2);
          for (final (u, v, r) in [(-56.0, 130.0, 10.0), (60.0, 124.0, 12.0), (92.0, 142.0, 7.0), (10.0, 140.0, 8.0), (-20.0, 118.0, 5.0)]) {
            oval(x + 20 + u, v, r * 1.4, r * .6, 0xffecd2b0);
          }
          _ringedAt(x - 128 * fit, 42, .5);
        });
        stars((end / 11).round(), 0xddffeefa);
        stand(2, x + 8, 76, 1.02, () {
          shape(0xffffffff, 'M-24 34C-34 12-22-4-8-8C-18-18-16-34-2-36C-14-56-16-74-8-78C2-78 6-58 5-40C8-60 18-74 25-70C30-62 20-44 12-34C22-28 22-14 14-8C28 0 32 18 26 34Z');
          shape(0xffffb0cf, 'M-1-42C-9-56-11-68-8-72C-3-70 0-58-1-42Z');
          shape(0xffffb0cf, 'M9-40C14-54 20-64 23-65C24-60 18-48 9-40Z');
          shape(0xffe8d8f4, 'M10-8C24 0 30 18 26 34H8C18 20 18 4 10-8Z');
          disc(28, 26, 8, 0xffffffff);
          disc(-6, -24, 2.6, 0xff4a2a5a);
          disc(-6.8, -25, .9, 0xffffffff);
          disc(-15, -19, 1.6, 0xffff8fb0);
          oval(-8, -16, 4, 2.4, 0x66ff8fb0);
          oval(-18, 33, 14, 5, 0xffffffff);
          oval(14, 33, 13, 5, 0xffffffff);
        }, r: 82, turn: .025 * sin(phase));
        for (int i = 0; i < 3; i++) {
          final t = (time + i / 3) % 1;
          _heart(x - 30 - 34 * t + 6 * sin(phase * 2 + i), 48 - 40 * t, .5 + .4 * t, 0, _thin(0xffff8fc0, 1 - t), _thin(0xffff8fc0, 1 - t));
        }
      case 'paper-sea':
        still(1, () {
          _wash([0xff3a78b8, 0xff8fc8e8]);
          for (int i = 0; i < 4; i++) {
            disc(x + 110 * fit, 60, 118.0 - i * 24, _thin(0xffffffff, .09));
          }
        });
        c.save();
        c.translate(x + 110 * fit, -6);
        c.rotate(.05 * sin(phase));
        still(2, () {
          line(0, 0, 0, 34, 0xccffffff, 1);
          disc(3, 63, 27, 0x33000000);
          disc(0, 60, 27, 0xfffff2cc);
          disc(-8, 54, 5, 0xfff0dcac);
          disc(9, 66, 7, 0xfff0dcac);
          disc(6, 47, 3, 0xfff0dcac);
        }, at: const Rect.fromLTRB(-34, 0, 38, 96));
        c.restore();
        for (int i = 0; i < end / 105; i++) {
          final u = end * (i + .5) / (end / 105);
          if ((u - x - 110 * fit).abs() < 44) continue;
          c.save();
          c.translate(u, -4);
          c.rotate(.07 * sin(phase + i));
          final l = 18 + 30 * _strewn(i, 4);
          line(0, 0, 0, l, 0xaaffffff, .9);
          if (i.isEven) {
            c.drawPath(spark(2, l + 10, 11, points: 5, waist: .5), pen(0x33000000));
            c.drawPath(spark(0, l + 8, 11, points: 5, waist: .5), pen(0xffffd87a));
          } else {
            _puff(2, l + 14, .42, 0x22000000, 0x00000000);
            _puff(0, l + 11, .42, 0xffffffff, 0xffffffff);
          }
          c.restore();
        }
        for (int i = 0; i < 4; i++) {
          if (i == 2) {
            stand(3, x - 14, 88 + 4 * sin(phase + 1), 1.24, () {
              shape(0x33000000, 'M-42 3L-28 27H28L46 3L3-1L0-36L-4 1Z');
              shape(0xffffffff, 'M0-40L34 4H-32Z');
              shape(0xffd8e0ee, 'M0-40L34 4H2Z');
              shape(0xfff4f7fc, 'M-46-2L-28 24H28L46-2L0 8Z');
              shape(0xffc8d4e8, 'M0 8L46-2L28 24H4Z');
              shape(0xffff6f6f, 'M0-40V-52L14-46Z');
            }, turn: .1 * sin(phase));
          }
          final shift = 12 * sin(phase + i * 1.4), y = 92.0 + i * 15;
          c.save();
          c.translate(shift, 0);
          still(4 + i, () {
            for (final (dy, color) in [(-4.0, 0x2a001838), (0.0, const [0xff5aa8d8, 0xff3f8cc8, 0xff2c70b0, 0xff1f5894][i])]) {
              final path = Path()..moveTo(-40, 200);
              path.lineTo(-40, y + dy);
              final step = 46.0 - i * 3;
              for (double u = -40; u < end + 40; u += step) {
                path.quadraticBezierTo(u + step * .5, y + dy - 19, u + step, y + dy);
              }
              path
                ..lineTo(end + 60, 200)
                ..close();
              c.drawPath(path, pen(color));
            }
          }, at: Rect.fromLTRB(-20, y - 20, end + 20, 152));
          c.restore();
        }
      default:
        return false;
    }
    return true;
  }

  void _ringedAt(double x, double y, double s) => place(x, y, s, () => _ringed(0xffb08af0, 0xffffc8e8, 0xffffe8f8));
}
