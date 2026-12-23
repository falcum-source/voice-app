part of 'card_styles.dart';

/// Banners of legends, and of matches won and nearly lost.
extension _LegendBanners on _BannerArt {
  void _pillar(double x, double y, double h, double w, int a, int b) {
    box(x - w / 2, y - h, w, h, a);
    box(x, y - h, w / 2, h, b);
    for (int i = -1; i <= 1; i++) {
      line(x + i * w * .26, y - h + 6, x + i * w * .26, y - 6, _mix(b, 0xff000000, .16), 1.2);
    }
    box(x - w * .7, y - h - 5, w * 1.4, 7, a);
    box(x - w * .7, y - 6, w * 1.4, 7, b);
  }

  void _cup(int gold, int dark, int light) {
    twice(() => c.drawPath(_shapeOf('M20-34C40-36 40-8 16-8'), pen(dark, 5)));
    shape(gold, 'M-24-42H24C24-14 16 0 5 4V16H12L15 24H-15L-12 16H-5V4C-16 0-24-14-24-42Z');
    shape(dark, 'M8-42H24C24-14 16 0 5 4V16H12L15 24H2V4C8-6 10-22 8-42Z');
    shape(light, 'M-18-38H-12C-12-20-9-10-5-4C-13-8-18-22-18-38Z');
    box(-26, -46, 52, 5, light);
    round(-20, 24, 40, 12, 2, 0xff2a1c34);
    box(-10, 27, 20, 5, gold);
    c.drawPath(spark(0, -22, 9, points: 5, waist: .46), pen(light));
  }

  void _isle(double x, double y, double s, int grass, int rock, int seed) => place(x, y, s, () {
    final path = Path()..moveTo(-46, 0);
    for (int i = 0; i <= 8; i++) {
      final t = i / 8;
      path.lineTo(-46 + 92 * t, 8 + (18 + 34 * sin(t * pi)) * (.7 + .5 * _strewn(i, seed)));
    }
    path
      ..lineTo(46, 0)
      ..close();
    c.drawPath(path, pen(rock));
    c.save();
    c.clipPath(path);
    for (int i = 0; i < 6; i++) {
      poly(0x22000000, [-40.0 + i * 15, 0, -30.0 + i * 15, 0, -26.0 + i * 13, 60]);
    }
    c.restore();
    shape(grass, 'M-50 0C-40-12 40-12 50 0C44 8 34 4 26 10C16 4 6 12-4 6C-14 12-26 4-34 9C-42 6-48 6-50 0Z');
    shape(_mix(grass, 0xffffffff, .3), 'M-44-2C-30-10 30-10 44-2C20-6-20-6-44-2Z');
  });

  void _chessman(int kind, int a, int b) {
    shape(a, 'M-22 40H22L18 30C10 26 8 14 8 6H-8C-8 14-10 26-18 30Z');
    shape(b, 'M3 40H22L18 30C10 26 8 14 8 6H3Z');
    round(-24, 38, 48, 8, 3, a);
    switch (kind) {
      case 0:
        shape(a, 'M-14 8C-20-8-14-26 2-38L4-48L12-38C22-30 28-16 26-2L18 4L8-6C4-4 2-2 2 2C6 6 10 6 14 8Z');
        shape(b, 'M4-48L12-38C22-30 28-16 26-2L18 4L16 2C20-14 14-28 2-38Z');
        disc(10, -22, 2.2, 0xff14101c);
        for (int i = 0; i < 4; i++) {
          line(-3.0 - i * 3, -32.0 + i * 8, -10.0 - i * 1.5, -28.0 + i * 8, b, 2);
        }
      case 1:
        box(-7, -14, 14, 22, a);
        box(1, -14, 6, 22, b);
        shape(a, 'M-16-14L-12-26H12L16-14Z');
        disc(0, -32, 7, a);
        box(-2, -52, 4, 16, a);
        box(-7, -47, 14, 4, a);
      case 2:
        box(-9, -14, 18, 22, a);
        box(1, -14, 8, 22, b);
        shape(a, 'M-17-12V-32H-10V-26H-4V-32H4V-26H10V-32H17V-12Z');
        shape(b, 'M4-12V-32V-26H10V-32H17V-12Z');
      default:
        disc(0, -10, 13, a);
        arc(0, -10, 9, -.9, 1.8, b, 5);
        box(-11, 0, 22, 6, a);
    }
  }

  void _trooper(int color, {bool kneels = false}) {
    disc(0, -44, 8, color);
    shape(color, 'M-9-46C-9-56 9-56 9-46L10-43H-9Z');
    shape(color, 'M-11-36H9L11-8H-10Z');
    shape(color, kneels ? 'M-10-10H11L16 8L10 24H2L6 8L-4 4L-12 22H-22L-12 12Z' : 'M-10-10H11L16 24H7L1 0L-7 24H-16Z');
    line(-2, -28, 24, -30, color, 6);
    line(14, -34, 46, -35, color, 4);
    line(20, -33, 18, -22, color, 4);
  }

  bool drawLegend(String id) {
    final x = mid, bob = 3 * sin(phase);
    switch (id) {
      case 'sleeping-giant':
        still(1, () {
          _wash([0xff24345c, 0xff6a7aa8, 0xfff0c8a8]);
          disc(x - 150 * fit, 70, 22, 0xfffff0d0);
          peaks(130, 70, 120, 5, 0xff5a6a94, 0xff7a8ab0);
          _mist(120, 24, 0x99f0d8c8);
          _firs(140, 14, 34, 12, 0xff24404a, 4);
        });
        final breath = 1 + .012 * sin(phase);
        c.save();
        c.translate(x, 150);
        c.scale(1 / breath, breath);
        still(2, () => place(0, 0, narrow ? .9 : 1.16, () {
          shape(0xff4a5460, 'M-128 6C-126-40-104-56-80-58C-72-96-46-122-4-124C40-122 62-96 70-60C98-58 122-40 128 6Z');
          shape(0xff5f6b78, 'M-80-58C-72-96-46-122-4-124C12-123 26-118 36-111C4-108-24-92-34-60C-50-66-68-66-80-58Z');
          shape(0xff39424e, 'M70-60C98-58 122-40 128 6H40C64-10 74-34 70-60Z');
          shape(0xff5a9a54, 'M-62-98C-46-118-24-124-4-124C24-124 46-112 58-92C46-96 38-86 26-92C14-86 0-94-14-88C-28-94-44-84-62-98Z');
          shape(0xff5a9a54, 'M-120-34C-110-52-94-58-80-58C-86-46-98-46-104-36C-110-40-116-38-120-34ZM74-59C98-58 114-48 120-34C110-42 104-34 96-42C88-40 80-46 74-59Z');
          for (final side in [-1.0, 1.0]) {
            shape(0xff39424e, 'M${side * 14}-70C${side * 24}-76 ${side * 40}-76 ${side * 48}-68L${side * 46}-60C${side * 36}-66 ${side * 24}-66 ${side * 14}-62Z');
            c.drawPath(_shapeOf('M${side * 16}-54C${side * 24}-46 ${side * 36}-46 ${side * 44}-54'), pen(0xff262d38, 3.4));
          }
          shape(0xff39424e, 'M-8-62H8L13-34C6-28-6-28-13-34Z');
          shape(0xff5f6b78, 'M-8-62H0L-2-32C-6-30-10-31-13-34Z');
          c.drawPath(_shapeOf('M-24-18C-10-12 10-12 24-19'), pen(0xff262d38, 4));
          for (final (u, v, h) in [(-30.0, -112.0, 20.0), (-18.0, -118.0, 26.0), (20.0, -116.0, 22.0), (34.0, -108.0, 18.0)]) {
            pine(u, v, h, 0xff2a5a44);
          }
          c.drawPath(_shapeOf('M-56-40L-50-28L-54-18M52-44L46-34'), pen(0xff262d38, 1.8));
        }), at: const Rect.fromLTRB(-152, -172, 152, 12));
        c.restore();
        still(3, () => _firs(154, 10, 30, 10, 0xff12282c, 8));
        for (int i = 0; i < 3; i++) {
          final t = (time + i / 3) % 1;
          words('z', x + 60 + 50 * t, 60 - 50 * t, 12 + 12 * t, _thin(0xffffffff, .9 * sin(t * pi)), lean: -.2);
        }
        for (int i = 0; i < 4; i++) {
          final u = x - 80 + 22 * i + 10 * sin(phase + i), v = 24.0 + 8 * (i % 2), f = 3 + 3 * sin(phase * 4 + i);
          line(u - 6, v - f, u, v, 0xff24304a, 1.4);
          line(u, v, u + 6, v - f, 0xff24304a, 1.4);
        }
      case 'floating-isles':
        still(1, () {
          _wash([0xff2f6ac0, 0xff7ac0f0, 0xffe8f4e0]);
          _billow(136, 20, 0xffd8ecfa, 0xffffffff, 3);
        });
        final spots = [
          for (int i = 0; i < end / 130; i++) (end * (i + .5 * _strewn(i, 3)) / (end / 130) + 20, 36 + 62 * _strewn(i, 4), .3 + .34 * _strewn(i, 5), i),
        ];
        for (final (u, v, s, i) in spots) {
          if ((u - x).abs() < 88) continue;
          c.save();
          c.translate(u, v + 3 * sin(phase + i));
          still(10 + i, () {
            _isle(0, 0, s, 0xff6ac05a, 0xff8a6a5a, i);
            for (int j = 0; j < 3; j++) {
              pine((-22.0 + j * 18) * s, -5 * s, (22 + 12 * _strewn(j, i)) * s, 0xff2f7a4a);
            }
          }, at: Rect.fromLTRB(-54 * s, -46 * s, 54 * s, 70 * s));
          c.restore();
        }
        c.save();
        c.translate(x, 78 + bob);
        final k = narrow ? 1.2 : 1.5;
        for (int i = 0; i < 9; i++) {
          final t = (time * 3 + i / 9) % 1;
          round(26 * k - 3 + 4 * (i % 3 - 1), 4 + 70 * t, 3, 14, 1.5, _thin(0xffffffff, .9 * (1 - t)));
        }
        still(2, () => place(0, 0, k, () {
          _isle(0, 0, 1, 0xff6ac85a, 0xff7a5a50, 40);
          box(23, 0, 8, 12, 0xffa8e4f8);
          shape(0xffa8e4f8, 'M10-4C18-8 28-6 31 0H20Z');
          box(-26, -32, 20, 30, 0xfff4ecdc);
          box(-14, -32, 8, 30, 0xffd8ccb8);
          poly(0xffe0584a, [-31, -31, -16, -50, -1, -31]);
          box(-20, -14, 7, 12, 0xff6a4434);
          disc(-16, -24, 3, 0xffffd86a);
          brushed('M12-4C10-16 14-22 12-30', 5, 0xff7a5034, by: const [1, .8, .6]);
          for (final (u, v, r) in [(6.0, -34.0, 9.0), (18.0, -34.0, 9.0), (12.0, -42.0, 10.0)]) {
            disc(u, v, r, 0xffff9fc4);
          }
          disc(10, -44, 5, 0xffffc8e0);
        }), at: Rect.fromLTRB(-54 * k, -58 * k, 54 * k, 66 * k));
        c.restore();
        for (int i = 0; i < 3; i++) {
          final t = (time + i / 3) % 1, u = -60 + (end + 120) * t, v = 28.0 + 26 * i + 5 * sin(phase * 2 + i);
          _puff(u, v, .4 + .14 * i, 0xaaffffff, 0xddffffff);
        }
      case 'gryphon':
        still(1, () {
          _wash([0xff2a2a5c, 0xffb0607a, 0xffffb070, 0xffffe0a0]);
          glow(x + 20, 70, 150, 0x99fff0c0);
          peaks(150, 70, 110, 6, 0xff4a3060, 0xff6a4478);
          _mist(134, 20, 0x88ffd0a0);
        });
        c.save();
        c.translate(x + 6, 82 + bob * 1.4);
        c.rotate(-.1 + .03 * sin(phase));
        c.translate(0, 14);
        c.scale(narrow ? .94 : 1);
        final beat = .16 * sin(phase * 2);
        void wing(int part, double turn, int a, int b) {
          c.save();
          c.translate(-6, -8);
          c.rotate(turn);
          still(part, () {
            // Raised, with the long feathers streaming back from the tip.
            for (final (n, long, w, y) in const [(12, 1.0, 8.0, 0.0), (10, .62, 7.0, 3.0), (8, .34, 6.0, 6.0)]) {
              for (int i = 0; i < n; i++) {
                final t = i / (n - 1), u = 1 - t;
                final px = 2 * t * u * -26 + t * t * 14, py = 2 * t * u * -44 + t * t * -66;
                place(px + y * .5, py + y, 1, () => _plume(.42 - 1.15 * t, (44 + 36 * t) * long, w, a, long == 1 ? b : a, 0xff3a2030));
              }
            }
            brushed('M4 2C-22-22-22-48 16-68', 13, a, by: const [1, .9, .8, .6, .3]);
          }, at: const Rect.fromLTRB(-34, -124, 110, 48));
          c.restore();
        }

        wing(2, .34 + beat, 0xffa86a3a, 0xff6a3a2a);
        still(3, () {
          brushed('M52 6C76 4 84-12 98-10', 5, 0xffc88a4a, by: const [1, .8, .8]);
          shape(0xff7a4a2a, 'M94-16L110-14L104-4L94-4Z');
          shape(0xffc88a4a, 'M-22-10C0-18 34-14 54-2C62 8 58 18 50 20L72 38L68 42L42 26L30 16C14 20-8 18-18 10Z');
          shape(0xffe0aa64, 'M-22-10C0-18 34-14 54-2C40-4 10-4-10 4Z');
          shape(0xfff0dcb4, 'M-16-16C-26-34-44-40-56-32L-74-22L-58-20C-54-10-40 6-18 12C-10 4-10-6-16-16Z');
          shape(0xffffffff, 'M-24-24C-34-36-48-38-56-32L-60-27L-40-22Z');
          shape(0xffe8a02a, 'M-57-31L-74-22L-70-15L-60-19L-56-22Z');
          disc(-49, -28, 2.4, 0xff24141c);
          line(-54, -33, -44, -31, 0xff6a3a2a, 2);
          shape(0xffe8a02a, 'M-16 8L-34 26L-44 24L-36 30L-42 36L-30 32L-8 16Z');
          shape(0xffe8a02a, 'M0 14L-12 34L-22 36L-13 40L-14 47L-4 38L10 18Z');
        }, at: const Rect.fromLTRB(-80, -44, 114, 52));
        wing(4, beat, 0xffe8b070, 0xff8a5030);
        c.restore();
        for (int i = 0; i < end / 90; i++) {
          final t = (time + _strewn(i, 3)) % 1;
          place(end * _strewn(i, 4) + 14 * sin(phase + i * 2), -14 + 176 * t, .5, () => _plume(sin(phase + i) + .6, 26, 5, 0xfff0dcb4, 0xffa86a3a, 0xff6a3a2a));
        }
      case 'potion-shelf':
        still(1, () {
          _wash([0xff24162c, 0xff3a2440, 0xff2a1a30]);
          back(_Land.bricks, const _Hue(0xff241830, 0xff4a3454, 0xffffc88a, 0xff160e1e), 7);
          for (final v in [66.0, 134.0]) {
            box(0, v, end, 9, 0xff6a4030);
            box(0, v, end, 2.4, 0xffa86a48);
            box(0, v + 9, end, 5, 0x55000000);
          }
          for (double u = x % 220; u < end + 60; u += 220) {
            box(u + 84, 0, 9, 150, 0xff54301f);
          }
          final n = (end / 36).round();
          for (int i = 0; i < n * 2; i++) {
            final low = i >= n, u = (i % n + .5) * end / n + 8 * (_strewn(i, 2) - .5), y = low ? 134.0 : 66.0;
            if (low && (u - x).abs() < 62) continue;
            final color = const [0xffff5a7a, 0xff5ae8a8, 0xff6aa8ff, 0xffffc84a, 0xffc87aff, 0xff4af0f0][(i * 5 + i ~/ 7) % 6];
            place(u, y, .74 + .3 * _strewn(i, 3), () {
              switch (i % 5) {
                case 0:
                  shape(0x44ffffff, 'M-5-44H5V-30L15-6C16 0 12 0 8 0H-8C-12 0-16 0-15-6L-5-30Z');
                  shape(color, 'M-9-20H9L15-6C16 0 12 0 8 0H-8C-12 0-16 0-15-6Z');
                  box(-6, -48, 12, 7, 0xffb8845a);
                case 1:
                  disc(0, -14, 14, 0x44ffffff);
                  c.drawArc(const Rect.fromLTRB(-13, -27, 13, -1), -.1, pi + .2, true, pen(color));
                  box(-4, -38, 8, 12, 0x55ffffff);
                  box(-5, -42, 10, 6, 0xffb8845a);
                case 2:
                  round(-9, -34, 18, 34, 4, 0x44ffffff);
                  round(-9, -20, 18, 20, 4, color);
                  box(-7, -40, 14, 7, 0xffb8845a);
                  box(-7, -16, 14, 8, 0xfff0e4c8);
                case 3:
                  for (int j = 0; j < 4; j++) {
                    box(-14.0 + j * 7.4, -30 - 5.0 * (j % 2), 6.6, 30 + 5.0 * (j % 2), const [0xff8a3a4a, 0xff3a5a7a, 0xff5a7a4a, 0xffa87a3a][(j + i) % 4]);
                    box(-13.0 + j * 7.4, -24, 4.6, 2, 0xffffe0a0);
                  }
                default:
                  _skullSmall();
              }
              if (i % 5 < 3) box(-6, -14, 2.4, 9, 0x88ffffff);
            });
          }
          glow(x, 96, 90, 0x665affb0);
        });
        for (int i = 0; i < 10; i++) {
          final t = (time * 2 + i / 10) % 1;
          disc(x + 16 * sin(i * 2.3) * (1 - .3 * t) + 4 * sin(phase * 2 + i), 62 - 60 * t, 2 + 6 * t, _thin(0xff8affc8, .5 * (1 - t)));
        }
        still(2, () => place(x, 134, 1.3, () {
          shape(0x55d8ffe8, 'M-9-62H9V-44C26-40 40-28 40-14C40-4 34 0 26 0H-26C-34 0-40-4-40-14C-40-28-26-40-9-44Z');
          c.drawPath(_shapeOf('M-9-62H9V-44C26-40 40-28 40-14C40-4 34 0 26 0H-26C-34 0-40-4-40-14C-40-28-26-40-9-44Z'), pen(0xccf0fff8, 2));
          box(-12, -66, 24, 6, 0xccf0fff8);
        }));
        c.save();
        c.clipPath(_shapeOf('M-9-44C26-40 38-28 38-14C38-4 34-2 26-2H-26C-34-2-38-4-38-14C-38-28-26-40-9-44Z').transform((Matrix4.translationValues(x, 134, 0)..multiply(Matrix4.diagonal3Values(1.3, 1.3, 1))).storage));
        c.drawPath(swell(102, phase, 2.4), pen(0xff3ae89a));
        c.drawPath(swell(112, phase + 2, 2.4), pen(0xff1fc07a));
        for (int i = 0; i < 8; i++) {
          final t = (time * 3 + i / 8) % 1;
          disc(x - 40 + 80 * _strewn(i, 4), 134 - 34 * t, 1.5 + 2 * _strewn(i, 5), 0xaae8fff4);
        }
        c.restore();
        for (final u in [-86.0, 88.0]) {
          final f = 1 + .1 * sin(phase * 5 + u);
          glow(x + u * fit, 108, 40, 0x77ffb84a);
          box(x + u * fit - 5, 116, 10, 18, 0xfff4e8d0);
          shape(0xffffd86a, 'M0 0Z');
          place(x + u * fit, 114, f, () => shape(0xffffc84a, 'M0 2C-6-2-4-8 0-15C4-8 6-2 0 2Z'));
        }
      case 'sword-stone':
        still(1, () {
          _wash([0xff10262e, 0xff1f4a4a, 0xff4a7a5a]);
          _firs(128, 60, 120, 26, 0xff16383c, 4);
          _firs(134, 40, 90, 20, 0xff0f2a30, 9);
          for (final (u, w, lean) in [(-60.0, 40.0, 130.0), (0.0, 30.0, 110.0), (46.0, 22.0, 100.0), (-120.0, 18.0, 130.0)]) {
            final area = Rect.fromLTRB(x + u - 40, 0, x + u + w + 140, 140);
            c.drawPath(
              _points([x + u + lean, -4, x + u + lean + w, -4, x + u + w * .8, 142, x + u - w * .3, 142]),
              pen(0xffffffff)..shader = const LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0x88fff4c0), Color(0x0cfff4c0)]).createShader(area),
            );
          }
          land_(132, 6, 2, 0xff1f4a34);
          glow(x, 80, 100, 0x66fff4c0);
          place(x, 130, 1.1, () {
            shape(0xff5a6670, 'M-52 12L-46-14L-28-34L-6-40L20-37L40-20L54 12Z');
            shape(0xff7a8894, 'M-46-14L-28-34L-6-40L-2-22L-22-10Z');
            shape(0xff434d58, 'M20-37L40-20L54 12H18L10-14Z');
            shape(0xff6aa84a, 'M-54 14C-50 0-38-2-30 4C-20-2-8 2 0 8C14 0 26 2 34 6C44 0 54 6 58 14Z');
            shape(0xff5a9a44, 'M-30-34L-6-40L20-37C14-30 8-34 2-30C-6-34-18-28-30-34Z');
          });
          for (int i = 0; i < end / 8; i++) {
            _blade(end * _strewn(i, 5), 154, 10 + 16 * _strewn(i, 6), 12 * (_strewn(i, 7) - .5), 1.8, i.isEven ? 0xff2f6a44 : 0xff143a2c);
          }
        });
        still(2, () => place(x, 90, 1.04, () {
          shape(0xffe8f0f8, 'M-6-46H6V4H-6Z');
          shape(0xffa8b8cc, 'M0-46H6V4H0Z');
          line(0, -44, 0, 2, 0xff7a8aa0, 1);
          shape(0xffe8b84a, 'M-26-52C-20-46 20-46 26-52L27-45C18-40-18-40-27-45Z');
          box(-3.6, -72, 7.2, 24, 0xff7a3a2a);
          for (int i = 0; i < 4; i++) {
            line(-3.6, -70.0 + i * 6, 3.6, -67.0 + i * 6, 0xffe8b84a, 1.4);
          }
          disc(0, -76, 6, 0xffe8b84a);
          disc(0, -76, 3, 0xff4ac8e8);
          disc(0, -48, 3.4, 0xff4ac8e8);
        }));
        gleam(x + 2, 58, 22, 0xffffffff);
        gleam(x, 12, 14, 0xffd8fff8, shift: 2);
        for (int i = 0; i < end / 28; i++) {
          final t = (time + _strewn(i, 2)) % 1;
          disc(end * _strewn(i, 3) + 8 * sin(phase + i), 146 - 130 * t, 1.5, _thin(0xfffff4a8, .9 * sin(t * pi)));
        }
      case 'checkmate':
        still(1, () {
          _wash([0xff1a1420, 0xff34263a, 0xff4a3440]);
          glow(x, 70, 170, 0x66ffc88a);
          // The board, running off to the back.
          const back = 98.0;
          for (int j = 0; j < 5; j++) {
            final a = back + 54 * pow(j / 5, 1.5), b = back + 54 * pow((j + 1) / 5, 1.5);
            for (int i = -22; i < 22; i++) {
              double at(double y, int k) => x + k * (34 + (y - back) * .9);
              poly((i + j).isEven ? 0xffe8d4b0 : 0xff5a3428, [at(a, i), a, at(a, i + 1), a, at(b, i + 1), b, at(b, i), b]);
            }
          }
          fade(98, 116, 0xaa34263a);
          for (int i = 0; i < end / 58; i++) {
            final u = end * (i + .5) / (end / 58);
            if ((u - x).abs() < 76) continue;
            oval(u + 4, 122, 18, 4, 0x55000000);
            place(u, 94, .62, () => _chessman(1 + (i * 7) % 3, u < x ? 0xfff0e4cc : 0xff2c2430, u < x ? 0xffc8b494 : 0xff14101a));
          }
        });
        still(2, () {
          oval(x - 10, 136, 42, 8, 0x66000000);
          place(x - 16, 82, 1.28, () => _chessman(0, 0xfffff4dc, 0xffd0b890));
        });
        final fall = .5 + .5 * sin(phase);
        still(3, () => oval(x + 66, 134, 40, 6, 0x55000000));
        stand(4, x + 58, 100, .96, () => _chessman(1, 0xff3a2c3c, 0xff1a1420), turn: .9 + .1 * fall);
        gleam(x + 2, 40, 14, 0xffffffff);
      case 'ice-throne':
        still(1, () {
          _wash([0xff10244a, 0xff2f6a9a, 0xffa8dcf0]);
          back(_Land.ice, const _Hue(0xff10244a, 0xff3f7aa8, 0xffc8f4ff, 0xff16305a), 5);
          glow(x, 70, 130, 0x88d8f8ff);
          for (int i = -7; i <= 7; i++) {
            if (i == 0) continue;
            final h = 128 - i.abs() * 13.0;
            _crystal(x + i * 11.0, 138, 13, h, i * 5.0, 0xff3a7ab0, 0xff7ac0e8, 0xffe8fcff);
          }
          for (int i = 0; i < 4; i++) {
            box(x - 74 - i * 16, 124.0 + i * 7, 148 + i * 32, 8, i.isEven ? 0xff8ac8e8 : 0xff5a9ac8);
            box(x - 74 - i * 16, 124.0 + i * 7, 148 + i * 32, 1.6, 0xfff0fcff);
          }
          place(x, 126, 1.1, () {
            shape(0xff4a8ac0, 'M-30 0V-62L-22-92L0-106L22-92L30-62V0Z');
            shape(0xff7ac0e8, 'M-24 0V-60L-17-86L0-98V0Z');
            shape(0xffa8e0f8, 'M-14-46L0-84L14-46L0-32Z');
            shape(0xffe8fcff, 'M-14-46L0-84V-32Z');
            shape(0xffc8f0ff, 'M-34 0V-28H-22V-18H22V-28H34V0Z');
            shape(0xff7ab8e0, 'M8 0V-18H22V-28H34V0Z');
            box(-22, -20, 44, 6, 0xff3a5aa8);
            twice(() => shape(0xffe8fcff, 'M22-28L28-40L34-28Z'));
          });
        });
        falling((end / 14).round(), 0xffffffff, size: 1.8);
        for (int i = 0; i < 7; i++) {
          gleam(x - 84 + 28.0 * i, 40 + 44 * _strewn(i, 3), 13, 0xffffffff, shift: i * 1.3);
        }
        stand(2, x, 14 + bob * .5, .4, () => _goldCrown(0xffe8fcff, 0xff7ac0e8, 0xff3a6ad8));
      case 'sun-gate':
        still(1, () {
          _wash([0xff3a1c1c, 0xff9a4a2a, 0xfff0a04a]);
          land_(116, 16, 1, 0xff8a4a2c);
          _duneRow(128, 12, 3, 0xff6a3624, 0xffc87a44);
          for (int i = 0; i < end / 84; i++) {
            final u = i * 84.0 + 20 * _strewn(i, 3), h = 34 + 46 * _strewn(i, 4);
            if ((u - x).abs() < 86) continue;
            _pillar(u, 138, h, 15, 0xffd89a5a, 0xffa8683c);
            if (_strewn(i, 5) > .6) box(u - 12, 138 - h - 11, 50, 7, 0xffd89a5a);
          }
          glow(x, 76, 150, 0xaaffe08a);
          for (int i = 0; i < 4; i++) {
            box(x - 62 - i * 12, 126.0 + i * 7, 124 + i * 24, 8, i.isEven ? 0xffe8b06a : 0xffb87844);
          }
          for (final side in [-1.0, 1.0]) {
            box(x + side * 50 - 13, 22, 26, 106, side < 0 ? 0xffe8b06a : 0xffc08048);
            for (int i = 0; i < 5; i++) {
              _rune(x + side * 50, 36.0 + i * 19, 9, i + (side > 0 ? 5 : 0), 0xff5affe0);
            }
          }
          poly(0xfff0c07a, [x - 74, 24, x - 64, 8, x + 64, 8, x + 74, 24]);
          disc(x, 14, 8, 0xffffe89a);
          disc(x, 14, 8, 0xffa8683c, 1.6);
        });
        c.save();
        c.clipRect(Rect.fromLTRB(x - 37, 24, x + 37, 127));
        box(x - 40, 20, 80, 110, 0xfffff0b0);
        c.save();
        c.translate(x, 76);
        for (int i = 0; i < 4; i++) {
          c.save();
          c.rotate(phase / 9 * (i.isEven ? 2 : -2) + i);
          still(2 + i, () {
            c.drawPath(spark(0, 0, 74.0 - i * 13, points: 9, waist: .72), pen(const [0xffffc84a, 0xffff9a3a, 0xffffd86a, 0xfffff8d8][i]));
          }, at: const Rect.fromLTRB(-76, -76, 76, 76));
          c.restore();
        }
        c.restore();
        c.restore();
        for (int i = 0; i < 16; i++) {
          final t = (time * 2 + i / 16) % 1, a = -.9 + 1.8 * _strewn(i, 3);
          disc(x + sin(a) * (30 + 120 * t), 100 - 80 * t * cos(a), 2.2 * (1 - t) + .6, _thin(0xfffff0a8, sin(t * pi)));
        }
      case 'grand-final':
        still(1, () {
          _wash([0xff0c0a24, 0xff1f1450, 0xff4a1f7a]);
          for (int i = 0; i < 5; i++) {
            final y = 60.0 + i * 11;
            for (double u = 0; u < end; u += 5) {
              disc(u + 2.5 * (i % 2), y + 2 * _strewn(u.round(), i), 2, _thin(const [0xffff6ab0, 0xff6ac8ff, 0xffffe08a, 0xffc8a8ff][(u / 5 + i).round() % 4], .22 + .3 * _strewn(u.round(), i + 6)));
            }
          }
          box(0, 116, end, 40, 0xff0a081c);
          for (final side in [-1.0, 1.0]) {
            final u = x + side * (narrow ? 112 : 170);
            round(u - 58, 26, 116, 62, 4, 0xff0a081c);
            round(u - 54, 30, 108, 54, 3, side < 0 ? 0xff2a5af0 : 0xfff03a5a);
            for (int i = 0; i < 6; i++) {
              poly(0x22ffffff, [u - 54 + i * 20, 84, u - 40 + i * 20, 84, u - 20 + i * 20, 30, u - 34 + i * 20, 30]);
            }
            c.save();
            c.clipRect(Rect.fromLTRB(u - 54, 30, u + 54, 84));
            shape(0xff0a081c, 'M${u - 24} 86C${u - 24} 66 ${u + 24} 66 ${u + 24} 86Z');
            disc(u, 54, 12, 0xff0a081c);
            arc(u, 53, 15, pi, pi, 0xffffffff, 2.4);
            round(u - 17, 50, 5, 10, 2, 0xffffffff);
            round(u + 12, 50, 5, 10, 2, 0xffffffff);
            c.restore();
          }
          poly(0xff2a1c54, [x - 70, 128, x - 52, 110, x + 52, 110, x + 70, 128]);
          box(x - 70, 128, 140, 26, 0xff1a1038);
          box(x - 70, 128, 140, 2.4, 0xffffd86a);
          glow(x, 74, 80, 0x99ffe08a);
        });
        for (int i = 0; i < 6; i++) {
          final from = x + (i - 2.5) * 76 * max(.6, fit), a = (i - 2.5) * -.2 + .3 * sin(phase + i * 1.7);
          c.save();
          c.translate(from, -4);
          c.rotate(a);
          still(20 + i % 3, () {
            const area = Rect.fromLTRB(-26, 0, 26, 170);
            c.drawPath(
              _points([-3, 0, 3, 0, 26, 170, -26, 170]),
              pen(0xffffffff)..shader = LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(const [0xaaff8ad0, 0xaa8ad8ff, 0xaaffe8a0][i % 3]), Color(const [0x00ff8ad0, 0x008ad8ff, 0x00ffe8a0][i % 3])]).createShader(area),
            );
          }, at: const Rect.fromLTRB(-28, 0, 28, 170));
          c.restore();
        }
        stand(2, x, 78 + bob * .5, 1.02, () => _cup(0xffffd05a, 0xffd8942a, 0xfffff0b0));
        still(3, () => _crowd(150, 0xff05040f, 6));
        for (int i = 0; i < end / 14; i++) {
          final t = (time * 1 + _strewn(i, 2)) % 1;
          c.save();
          c.translate(end * _strewn(i, 3) + 10 * sin(phase * 2 + i), -6 + 160 * t);
          c.rotate(phase * (1 + i % 3) + i);
          c.scale(1, cos(phase * 3 + i));
          box(-2.4, -1.4, 4.8, 2.8, const [0xffffd05a, 0xffff6ab0, 0xff6ac8ff, 0xffffffff][i % 4]);
          c.restore();
        }
      case 'trophy-room':
        still(1, () {
          _wash([0xff24141c, 0xff4a2a2a, 0xff2c1820]);
          for (double u = x % 118 - 118; u < end; u += 118) {
            box(u + 4, 10, 110, 118, 0xff1a0e14);
            box(u + 8, 14, 102, 110, 0xff5a3430);
            glow(u + 59, 30, 60, 0x66ffd08a);
            box(u + 8, 68, 102, 4, 0xffa86a48);
            box(u + 8, 120, 102, 4, 0xffa86a48);
            box(u + 57, 14, 1.6, 110, 0x33ffffff);
          }
          box(0, 132, end, 20, 0xff3a2020);
          box(0, 132, end, 2, 0xff8a5440);
          var n = 0;
          for (double u = x % 118 - 118; u < end; u += 118) {
            for (final v in [67.0, 119.0]) {
              for (int i = 0; i < 3; i++) {
                n++;
                final at = u + 28 + i * 31;
                if ((at - x).abs() < 40 && v > 100 || (at - x).abs() < 26) continue;
                place(at, v, .5, () {
                  const golds = [(0xffffd05a, 0xffd8942a, 0xfffff0b0), (0xffd8e0ec, 0xff98a4b8, 0xffffffff), (0xffe0985a, 0xffa8623a, 0xffffd8b0)];
                  final (a, b, d) = golds[(n * 5) % 3];
                  switch (n % 4) {
                    case 0:
                      place(0, -36, 1, () => _cup(a, b, d));
                    case 1:
                      round(-22, -8, 44, 8, 2, 0xff2a1c24);
                      c.drawPath(spark(0, -34, 28, points: 5, waist: .48), pen(b));
                      c.drawPath(spark(-1, -35, 22, points: 5, waist: .48), pen(a));
                    case 2:
                      shape(0xff3f6ad8, 'M-14-70H-3L8-34H-4Z');
                      shape(0xffe04a5a, 'M14-70H3L-8-34H4Z');
                      disc(0, -20, 19, b);
                      disc(0, -20, 15, a);
                      c.drawPath(spark(0, -20, 11, points: 5, waist: .46), pen(d));
                    default:
                      round(-20, -10, 40, 10, 2, 0xff2a1c24);
                      shape(a, 'M-16-10V-46L0-60L16-46V-10Z');
                      shape(b, 'M2-10V-58L16-46V-10Z');
                      words('1', -1, -30, 24, d);
                  }
                });
              }
            }
          }
        });
        glow(x, 74, 90, _thin(0xffffe09a, .5 + .14 * sin(phase)));
        stand(2, x, 84, 1.34, () => _cup(0xffffd05a, 0xffd8942a, 0xfffff0b0));
        gleam(x - 24, 34, 20, 0xffffffff);
        gleam(x + 28, 66, 14, 0xffffffff, shift: 2);
      case 'breach':
        still(1, () {
          _wash([0xff14181e, 0xff2a323a, 0xff14181e], across: true);
          for (double u = x % 90; u < end; u += 90) {
            box(u + 40, 0, 3, 132, 0xff0c0f14);
            box(u + 43, 0, 1.4, 132, 0xff3a444e);
            box(u + 56, 88, 60, 8, 0xffc89a2a);
            for (int i = 0; i < 5; i++) {
              poly(0xff14181e, [u + 58 + i * 12, 96, u + 64 + i * 12, 96, u + 70 + i * 12, 88, u + 64 + i * 12, 88]);
            }
          }
          box(0, 132, end, 24, 0xff0c0f14);
          glow(x, 76, 150, 0xccffd8a0);
          poly(0xffffe8c0, [x - 44, 132, x - 44, 8, x + 44, 8, x + 44, 132]);
          poly(0x66ffe0b0, [x - 44, 132, x + 44, 132, x + 120, 156, x - 120, 156]);
          for (final side in [-1.0, 1.0]) {
            box(x + side * 47 - 4, 4, 8, 130, 0xff3a444e);
          }
          box(x - 51, 2, 102, 7, 0xff3a444e);
        });
        for (int i = 0; i < 16; i++) {
          final t = (time * 2 + i / 16) % 1, a = i * 2.4;
          disc(x + cos(a) * (30 + 90 * t), 118 - 60 * t * _strewn(i, 3) + 10 * sin(a), 14 + 22 * t, _thin(i.isEven ? 0xffd8d0c8 : 0xffa8a8b0, .34 * (1 - t)));
        }
        final step = 1.6 * sin(phase * 2);
        for (final (part, u, s, kneels) in [(2, -26.0, 1.1, false), (3, 22.0, 1.24, false), (4, -6.0, 1.34, true)]) {
          c.save();
          c.translate(x + u, 132 - 24 * s + (part == 4 ? 0 : step * (part == 2 ? 1 : -1)));
          c.scale(s * (part == 2 ? -1 : 1), s);
          still(part, () => _trooper(part == 4 ? 0xff06080c : 0xff12161c, kneels: kneels), at: const Rect.fromLTRB(-26, -58, 50, 28));
          c.restore();
        }
        for (final (u, v, way) in [(-26.0 - 50, 67.0, -1.0), (22.0 + 57, 59.0, 1.0)]) {
          final to = x + u + way * end * .5, sway = 12 * sin(phase + way);
          final area = Rect.fromLTRB(min(x + u, to), 0, max(x + u, to), 150);
          c.drawPath(
            _points([x + u, v - 2, to, v - 44 + sway, to, v + 44 + sway, x + u, v + 2]),
            pen(0xffffffff)
              ..shader = LinearGradient(begin: way < 0 ? Alignment.centerRight : Alignment.centerLeft, end: way < 0 ? Alignment.centerLeft : Alignment.centerRight, colors: const [Color(0xbbf0f8ff), Color(0x00f0f8ff)]).createShader(area),
          );
          glow(x + u, v, 14, 0xffffffff);
        }
        for (int i = 0; i < 12; i++) {
          final t = (time * 2 + _strewn(i, 5)) % 1, a = _strewn(i, 6) * 2 * pi;
          place(x + cos(a) * (40 + 120 * t), 70 + sin(a) * 60 * t + 50 * t * t, 1, () => poly(_thin(0xff5a4a3c, 1 - t), [-4, -2, 3, -4, 5, 3, -2, 4]), turn: phase * 2 + i);
        }
      case 'ten-seconds':
        still(1, () {
          _wash([0xff1c0c10, 0xff34161a, 0xff1c0c10], across: true);
          for (int i = -30; i < 30; i++) {
            final u = x + i * 26.0;
            poly(i.isEven ? 0xffd8a02a : 0xff14100c, [u, 0, u + 26, 0, u + 14, 12, u - 12, 12]);
            poly(i.isEven ? 0xffd8a02a : 0xff14100c, [u, 138, u + 26, 138, u + 14, 150, u - 12, 150]);
          }
          for (int i = 0; i < 6; i++) {
            final v = 38.0 + i * 15, color = const [0xffe8404a, 0xff3f8af0, 0xffffc83a, 0xff4ac87a, 0xfff0f0f4, 0xffb06af0][i];
            for (final side in [-1.0, 1.0]) {
              c.drawPath(
                Path()
                  ..moveTo(x + side * 78, v)
                  ..cubicTo(x + side * 130, v + 26 * (_strewn(i, 3) - .5), x + side * 170, v + 70 * (_strewn(i, 4) - .5), x + side * end, 75 + 110 * (_strewn(i, 5) - .5)),
                pen(0xff0c0608, 6.4),
              );
              c.drawPath(
                Path()
                  ..moveTo(x + side * 78, v)
                  ..cubicTo(x + side * 130, v + 26 * (_strewn(i, 3) - .5), x + side * 170, v + 70 * (_strewn(i, 4) - .5), x + side * end, 75 + 110 * (_strewn(i, 5) - .5)),
                pen(color, 3.8),
              );
            }
          }
          round(x - 84, 22, 168, 106, 8, 0xff0c0a0e);
          round(x - 81, 25, 162, 100, 6, 0xff3a4048);
          round(x - 81, 25, 162, 48, 6, 0xff4a525c);
          round(x - 62, 36, 124, 48, 4, 0xff0c0608);
          for (final (u, v) in [(-74.0, 32.0), (74.0, 32.0), (-74.0, 118.0), (74.0, 118.0)]) {
            disc(x + u, v, 3.4, 0xff1c2026);
            line(x + u - 2, v - 2, x + u + 2, v + 2, 0xff7a848e, 1.2);
          }
          for (int i = 0; i < 6; i++) {
            round(x - 60 + i * 15.0, 94, 12, 10, 2, 0xff14181c);
            round(x - 60 + i * 15.0, 108, 12, 10, 2, 0xff14181c);
            box(x - 56 + i * 15.0, 98, 4, 1.6, 0xffb8c0c8);
            box(x - 56 + i * 15.0, 112, 4, 1.6, 0xffb8c0c8);
          }
        });
        // Six seconds to a loop: from ten down to four.
        final left = 10 - time * 6, whole = left.floor(), parts = ((left - whole) * 100).floor();
        final beep = (left - whole) > .8;
        glow(x, 60, 80, _thin(0xffff2a2a, beep ? .5 : .22));
        words('0:${'$whole'.padLeft(2, '0')}:${'$parts'.padLeft(2, '0')}', x, 60, 30, 0xffff3f3a, spacing: 1);
        disc(x + 46, 106, 8, 0xff14181c);
        disc(x + 46, 106, 5.6, beep ? 0xffff4a3a : 0xff5a1a1a);
        if (beep) glow(x + 46, 106, 22, 0xccff5a4a);
      case 'night-vision':
        still(1, () {
          _wash([0xff021008, 0xff06301a, 0xff021008], across: true);
        });
        final r = narrow ? 70.0 : 92.0;
        for (final u in narrow ? const [-52.0, 46.0] : const [-78.0, 78.0]) {
          c.save();
          c.clipPath(Path()..addOval(Rect.fromCircle(center: Offset(x + u, 75), radius: r)));
          still(2, () {
            _wash([0xff1f8a4a, 0xff4ae07a, 0xff1a6a3a]);
            _firs(104, 18, 46, 16, 0xff1c7a40, 4);
            peaks(104, 22, 70, 3, 0xff2f9a54, 0xff3fb868);
            box(0, 104, end, 50, 0xff1c7a40);
            place(x + 6, 104, 1.1, () {
              box(-52, -30, 66, 32, 0xff0f5a2c);
              poly(0xff0c4a24, [-60, -29, -19, -50, 22, -29]);
              box(-42, -20, 14, 12, 0xffd8ffe0);
              box(-10, -22, 13, 24, 0xff0a3a1c);
              box(42, -58, 4, 60, 0xff0c4a24);
              box(66, -58, 4, 60, 0xff0c4a24);
              box(38, -72, 36, 18, 0xff0c4a24);
              poly(0xff0a3a1c, [34, -71, 56, -84, 78, -71]);
              line(44, -40, 68, -10, 0xff0c4a24, 2);
              line(68, -40, 44, -10, 0xff0c4a24, 2);
            });
          });
          // Each takes the place of the one ahead by the end of the loop.
          final reach = r + (narrow ? 90 : 116);
          for (int i = 0; i < 3; i++) {
            final u2 = x - reach + 2 * reach * (i + time) / 3;
            place(u2, 126, .58, () => still(3, () => _trooper(0xffd8ffe0), at: const Rect.fromLTRB(-26, -58, 50, 28)));
            glow(u2, 108, 30, 0x44e8ffe8);
          }
          c.restore();
        }
        still(4, () {
          final eyes = narrow ? const [-52.0, 46.0] : const [-78.0, 78.0];
          for (final u in eyes) {
            disc(x + u, 75, r, 0x55000000, 9);
          }
          final mask = Path()
            ..fillType = PathFillType.evenOdd
            ..addRect(Rect.fromLTRB(-4, -4, end + 4, 154));
          var hole = Path();
          for (final u in eyes) {
            hole = Path.combine(PathOperation.union, hole, Path()..addOval(Rect.fromCircle(center: Offset(x + u, 75), radius: r)));
          }
          c.drawPath(Path.combine(PathOperation.difference, mask, hole), pen(0xff020a06));
          for (double u = 14; u < end; u += 26) {
            for (double v = 14; v < 150; v += 26) {
              if (hole.contains(Offset(u, v)) || eyes.any((e) => (Offset(u, v) - Offset(x + e, 75)).distance < r + 7)) continue;
              c.drawPath(_shapeOf('M-5 0L-2.5-4.4H2.5L5 0L2.5 4.4H-2.5Z').shift(Offset(u, v)), pen(0xff0c3a1e, 1));
            }
          }
          for (double v = 0; v < 150; v += 3) {
            box(x - 175, v, 350, 1, 0x18001808);
          }
          line(x - 16, 75, x - 5, 75, 0xffeaffee, 1.4);
          line(x + 5, 75, x + 16, 75, 0xffeaffee, 1.4);
          line(x, 59, x, 70, 0xffeaffee, 1.4);
          line(x, 80, x, 91, 0xffeaffee, 1.4);
        });
        for (int i = 0; i < 60; i++) {
          final k = (time * 36).floor() * 7 + i, u = x + 170 * (_strewn(k, 3) - .5) * 1.7;
          box(u, 150 * _strewn(k, 4), 1.4, 1.4, 0x55e0ffe8);
        }
      case 'paper-planes':
        still(1, () {
          _wash([0xff3a8ad8, 0xff8ac8f0, 0xffffecd0]);
          disc(end * .9, 34, 20, 0xfffff4c8);
          for (int i = 0; i < 9; i++) {
            _puff(end * (i + .4 * _strewn(i, 2)) / 9 + 20, 30 + 100 * _strewn(i, 3), .5 + .7 * _strewn(i, 4), 0xffd4e8f8, 0xffffffff);
          }
        });
        void plane(int a, int b, int d) {
          shape(d, 'M46-14L-18 6L-10 24L0 8Z');
          shape(a, 'M46-14L-44-6L-18 6Z');
          shape(b, 'M46-14L-6 8L16 22Z');
          shape(a, 'M46-14L-44-6L-20 5Z');
        }

        final flock = [
          for (int i = 0; i < end / 105; i++) (end * (i + .2 + .5 * _strewn(i, 6)) / (end / 105), 22 + 100 * _strewn(i, 7), .3 + .3 * _strewn(i, 8), i),
        ];
        for (final (u, v, s, i) in flock) {
          if ((u - x).abs() < 86) continue;
          c.save();
          c.translate(u + 12 * sin(phase + i), v + 6 * cos(phase + i));
          c.rotate(.1 * sin(phase + i + 1));
          c.scale(s);
          still(3 + i % 3, () => plane(0xffffffff, const [0xffffd8c8, 0xffd0e4ff, 0xfffff0b8][i % 3], const [0xffe8a890, 0xff9fc0e8, 0xffe0c878][i % 3]), at: const Rect.fromLTRB(-46, -18, 50, 28));
          c.restore();
        }
        final dash = Path();
        for (int i = 0; i < 26; i++) {
          final t = i / 26, k = t * 2 * pi;
          final u = x - 40 - 210 * t * max(.55, fit), v = 84 + 26 * sin(k) * t + bob;
          final u2 = u - 5, v2 = 84 + 26 * sin((t + .018) * 2 * pi) * t + bob;
          dash
            ..moveTo(u, v)
            ..lineTo(u2, v2);
        }
        c.drawPath(dash, pen(0xccffffff, 2));
        stand(2, x + 10, 74 + bob * 1.4, 1.6, () => plane(0xffffffff, 0xffff8a7a, 0xffd85a5a), turn: -.06 + .06 * sin(phase + 1), r: 52);
      default:
        return false;
    }
    return true;
  }

  void _skullSmall() => place(0, -15, .42, () => _skull(0xfff0e8d8, 0xff2a1c24));
}
