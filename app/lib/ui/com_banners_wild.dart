part of 'card_styles.dart';

/// Banners of the sea, the woods and the sky.
extension _WildBanners on _BannerArt {
  void _undersea(List<int> colors, {int seed = 4}) {
    _wash(colors);
    for (int i = 0; i < 9; i++) {
      final u = end * _strewn(i, seed), w = 14 + 40 * _strewn(i, seed + 1);
      final area = Rect.fromLTRB(u - 90, -4, u + w, 130);
      c.drawPath(
        _points([u, -4, u + w, -4, u - 30 + w * .6, 130, u - 90, 130]),
        pen(0xffffffff)..shader = const LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0x40d8ffff), Color(0x00d8ffff)]).createShader(area),
      );
    }
  }

  void _bubbles(int n, int color) {
    for (int i = 0; i < n; i++) {
      final t = (time + _strewn(i, 2)) % 1, r = 1 + 3 * _strewn(i, 3);
      disc(end * _strewn(i, 4) + 5 * sin(phase * 2 + i), 158 - 168 * t, r, color, .9);
    }
  }

  void _coral(int kind, double x, double y, double s, int color) => place(x, y, s, () {
    switch (kind) {
      case 0:
        for (final (a, l) in [(-.9, 26.0), (-.45, 38.0), (0.0, 44.0), (.45, 36.0), (.9, 26.0)]) {
          final to = Offset.fromDirection(a - pi / 2, l);
          line(0, 0, to.dx, to.dy, color, 6);
          line(to.dx * .6, to.dy * .6, to.dx * .6 + 9 * a.sign - 3, to.dy * .6 - 11, color, 5);
          disc(to.dx, to.dy, 4, _mix(color, 0xffffffff, .4));
        }
      case 1:
        shape(color, 'M-34 4C-38-30 38-30 34 4Z');
        for (int i = 0; i < 5; i++) {
          c.drawPath(_shapeOf('M${-24 + i * 12} 2C${-20 + i * 10}-8 ${-22 + i * 11}-14 ${-14 + i * 7}-20'), pen(_mix(color, 0xffffffff, .35), 1.8));
        }
      case 2:
        for (int i = 0; i < 5; i++) {
          final h = 20 + 22 * _strewn(i, 3), u = -20.0 + i * 10;
          round(u - 5, -h, 10, h + 6, 5, color);
          oval(u, -h + 3, 3.6, 2.4, _mix(color, 0xff000000, .5));
        }
      default:
        for (int i = -4; i <= 4; i++) {
          final to = Offset.fromDirection(-pi / 2 + i * .2, 44 - i.abs() * 2.4);
          line(0, 4, to.dx, to.dy, color, 1.8);
        }
        for (int i = 1; i < 5; i++) {
          arc(0, 4, i * 10.0, -pi / 2 - .82, 1.64, color, 1.4);
        }
    }
  });

  void _mushroom(double x, double y, double s, int cap, int light, {double lean = 0}) => place(x, y, s, () {
    glow(0, -46, 62, _thin(light, .34));
    shape(0xffe8dcf0, 'M-7 4C-3-14-5-30-7-40H7C6-28 5-12 9 4Z');
    shape(0x664a3a7a, 'M1 4C3-14 2-30 1-40H7C6-28 5-12 9 4Z');
    shape(_mix(cap, 0xff14082c, .4), 'M-34-38C-20-30 20-30 34-38L30-42H-30Z');
    for (int i = -4; i <= 4; i++) {
      line(i * 3.0, -40, i * 7.0, -35, _thin(light, .7), 1);
    }
    shape(cap, 'M-37-38C-36-64-14-76 0-76C14-76 36-64 37-38C20-45-20-45-37-38Z');
    shape(_thin(0xffffffff, .24), 'M-30-46C-28-62-12-71-2-72C-14-66-22-58-24-47Z');
    for (final (u, v, r) in [(-18.0, -52.0, 4.6), (2.0, -62.0, 5.6), (19.0, -51.0, 5.0), (-5.0, -48.0, 3.0)]) {
      oval(u, v, r, r * .8, light);
    }
  }, turn: lean);

  bool drawWild(String id) {
    final x = mid, bob = 3 * sin(phase);
    switch (id) {
      case 'sky-whale':
        still(1, () {
          _wash([0xff24265e, 0xff7a5ab0, 0xfff08a9a, 0xffffc89a]);
          disc(x + 150 * fit, 70, 30, 0xfffff0cc);
          _billow(124, 26, 0xffe89ab0, 0xffffdcd0, 3);
        });
        stars((end / 14).round(), 0xbbfff4ff);
        c.save();
        c.translate(x - 10, 72 + bob * 1.6);
        c.rotate(-.06 + .04 * sin(phase + 1));
        c.scale(narrow ? 1.02 : 1.24);
        final wag = .16 * sin(phase * 2);
        c.save();
        c.translate(64, -2);
        c.rotate(wag);
        still(2, () {
          shape(0xff2f3f7a, 'M-14-8C6-14 14-24 20-38C24-34 26-28 24-22C32-26 42-26 48-22C40-12 24-4 8 2L-12 8Z');
        }, at: const Rect.fromLTRB(-16, -42, 52, 12));
        c.restore();
        still(3, () {
          shape(0xff3a4f90, 'M-78 2C-76-24-40-32-8-28C22-24 48-14 68-10L66 4C40 14 6 28-28 26C-56 24-78 18-78 2Z');
          shape(0xfff0dce4, 'M-78 4C-60 10-30 12 0 10C22 8 40 6 60 4C36 16 4 28-28 26C-56 24-77 18-78 4Z');
          for (int i = 0; i < 5; i++) {
            c.drawPath(_shapeOf('M${-68 + i * 6} ${9 + i * 1.6}C${-40 + i * 6} ${16 + i * 2} ${-20 + i * 4} ${16 + i * 2} ${6 - i * 3} ${13 + i * 2.6}'), pen(0xffc8a8c8, 1.1));
          }
          shape(0xff2a3a70, 'M-26 12C-20 26-26 42-40 50C-46 38-44 22-38 12Z');
          disc(-54, -2, 3, 0xff14183a);
          disc(-55, -3, 1, 0xffffffff);
          for (int i = 0; i < 15; i++) {
            disc(-40 + 90 * _strewn(i, 3), -22 + 20 * _strewn(i, 4), .8 + 1.4 * _strewn(i, 5), 0xaaffe8c8);
          }
        }, at: const Rect.fromLTRB(-82, -36, 74, 54));
        c.restore();
        for (int i = 0; i < 7; i++) {
          final t = (time * 2 + i / 7) % 1;
          disc(x - 52 + 30 * (i / 3 - 1) * t, 38 + bob - 34 * t + 30 * t * t, 2.4 * (1 - t * .5), _thin(0xffffffff, .9 * (1 - t)));
        }
        c.save();
        c.translate(5 * sin(phase), 0);
        still(4, () => _billow(140, 18, 0xffc87aa8, 0xffffc8c8, 6), slide: 6);
        c.restore();
      case 'manta-night':
        still(1, () {
          _undersea([0xff12508a, 0xff0c2f6a, 0xff081a44]);
          land_(138, 8, 2, 0xff061230);
          for (int i = 0; i < end / 26; i++) {
            _coral(i % 4, end * _strewn(i, 6), 146, .3 + .3 * _strewn(i, 7), const [0xff123a6a, 0xff1a2f6a, 0xff0f3058][i % 3]);
          }
        });
        for (final (i, (u, v, s)) in const [(0.0, 72.0, 1.24), (-170.0, 40.0, .5), (168.0, 104.0, .6)].indexed) {
          final flap = sin(phase * 2 + i * 1.4);
          c.save();
          c.translate(x + u * fit + 8 * sin(phase + i), v + 4 * cos(phase + i));
          c.rotate(-.12);
          c.scale(s);
          for (final side in [-1.0, 1.0]) {
            c.save();
            c.scale(side, 1 - .22 * flap * (side > 0 ? 1 : .8));
            still(2, () {
              shape(0xff28467c, 'M0-28C22-28 50-14 92 14C60 8 38 14 26 24C16 32 6 34 0 34Z');
              shape(0xff3f6cae, 'M0-24C18-24 34-16 56-4C38 0 24 8 18 18C10 24 4 24 0 24Z');
              for (int j = 0; j < 9; j++) {
                disc(16 + 50 * _strewn(j, 2), -12 + 20 * _strewn(j, 3), 1 + 1.4 * _strewn(j, 4), 0xff7af0ff);
              }
              shape(0xff223c6c, 'M4-26L12-44C16-42 16-34 12-26Z');
            }, at: const Rect.fromLTRB(-1, -46, 94, 36));
            c.restore();
          }
          brushed('M0 30C4 54-4 70 6 96', 4, 0xff28467c, by: const [1, .7, .4, .1]);
          c.restore();
        }
        _bubbles((end / 26).round(), 0x99c8f4ff);
      case 'coral-city':
        still(1, () {
          _undersea([0xff4ad0e0, 0xff2090c8, 0xff145a9a]);
          for (int i = 0; i < end / 34; i++) {
            _coral((i * 3) % 4, end * _strewn(i, 6), 134, .6 + .4 * _strewn(i, 7), const [0xff2a7ab0, 0xff3a6aa8, 0xff2f8aa8][i % 3]);
          }
          land_(140, 5, 3, 0xffe8d0a0);
          for (int i = 0; i < end / 28; i++) {
            final u = end * _strewn(i, 9);
            _coral(i % 4, u, 146, .7 + .5 * _strewn(i, 2), const [0xffff6a7a, 0xffffa04a, 0xffc86ae0, 0xffffd04a, 0xffff8ac0][i % 5]);
          }
        });
        for (int i = 0; i < end / 34; i++) {
          final way = i.isEven ? 1.0 : -1.0, t = (_strewn(i, 3) + way * time) % 1, kind = i % 3;
          c.save();
          c.translate(-24 + (end + 48) * t, 20 + 84 * _strewn(i, 5) + 3 * sin(phase * 2 + i));
          c.scale(way * (.62 + .4 * _strewn(i, 6)), .62 + .4 * _strewn(i, 6));
          still(2 + kind, () {
            final a = const [0xffff7a2a, 0xffffd84a, 0xff4a6af0][kind], b = const [0xffffffff, 0xff2a2a3a, 0xffffe04a][kind];
            shape(a, 'M-18 0L-30-10V10Z');
            shape(a, 'M20 0C12-14-8-14-20 0C-8 14 12 14 20 0Z');
            shape(b, 'M8-9C5-3 5 3 8 9L3 10.4C0 4 0-4 3-10.4ZM-6-9.6C-9-3-9 3-6 9.6L-11 7C-13 3-13-3-11-7Z');
            disc(13, -3, 2, 0xff14142c);
          }, at: const Rect.fromLTRB(-32, -14, 22, 14));
          c.restore();
        }
        final row = .3 * sin(phase * 2);
        c.save();
        c.translate(x, 70 + bob);
        c.rotate(-.12);
        c.scale(1.3);
        for (final (u, v, turn, part) in [(-16.0, 8.0, .5 + row, 6), (18.0, 8.0, -.1 - row, 7)]) {
          c.save();
          c.translate(u, v);
          c.rotate(turn);
          still(part, () => shape(0xff5aa86a, part == 6 ? 'M-6-4C2 4 0 26-14 36C-22 26-18 6-6-4Z' : 'M-4-4C6 0 12 12 8 22C-2 18-8 6-4-4Z'), at: const Rect.fromLTRB(-24, -8, 16, 40));
          c.restore();
        }
        still(8, () {
          shape(0xff6ab87a, 'M-34 4C-46-10-60-10-62 0C-62 10-46 12-34 8Z');
          disc(-54, -2, 2, 0xff14281c);
          shape(0xffe8d8a0, 'M-36 6C-20 18 20 18 38 6L36 2H-36Z');
          shape(0xff3f7a4a, 'M-38 6C-34-24 24-30 40 6C20 12-20 12-38 6Z');
          for (final path in ['M-22-2L-16-14H-4L2-2L-6 7H-18Z', 'M6-3L10-14L20-10L28 0L20 7H10Z', 'M-4-17L-10-20L-2-22L8-20L6-16Z', 'M-34 4L-25-1L-22 6Z']) {
            shape(0xff7ac07a, path);
          }
        }, at: const Rect.fromLTRB(-66, -30, 44, 20));
        c.restore();
        _bubbles((end / 26).round(), 0xccffffff);
      case 'kraken':
        final flash = pow(.5 + .5 * sin(phase * 2), 10).toDouble();
        still(1, () {
          _wash([0xff0c1420, 0xff1c3040, 0xff3a5a62]);
          for (int i = 0; i < end / 34; i++) {
            disc(end * _strewn(i, 3), -8 + 26 * _strewn(i, 4), 30 + 20 * _strewn(i, 5), i.isEven ? 0xff141f2c : 0xff1a2836);
          }
        });
        c.drawPath(_bolt(x - 160 * fit, 14, 90, -26), pen(_thin(0xffe8fff8, flash)));
        c.drawPath(swell(104, phase, 7), pen(0xff24505c));
        stand(2, x + 4, 92 + 3 * sin(phase + 1), 1.1, () {
          line(-18, 12, -18, -48, 0xff1c120e, 3);
          line(16, 12, 16, -58, 0xff1c120e, 3.4);
          shape(0xffd8ccb0, 'M-34-40C-20-34-6-36 0-40C-4-26-4-14 0-4C-14-8-26-8-36-4C-30-16-30-28-34-40Z');
          shape(0xffe8dcc0, 'M0-52C14-46 30-48 36-52C32-34 32-16 36-4C24-9 10-9-2-4C4-18 4-36 0-52Z');
          shape(0xff14100e, 'M16-58L30-54L16-49Z');
          shape(0xff3a2418, 'M-54-2L-46 4H44L58-6C54 14 44 24 34 28H-34C-46 22-52 12-54-2Z');
          shape(0xff5a3824, 'M-50 7L-46 4H44L54 1L52 8H-49Z');
          for (int i = 0; i < 6; i++) {
            box(-34.0 + i * 12, 12, 5, 5, 0xffffc86a);
          }
        }, turn: .09 * sin(phase));
        for (final (i, (u, h, lean)) in const [(-96.0, 96.0, 1.0), (-62.0, 70.0, .7), (82.0, 104.0, -1.0), (112.0, 74.0, -.6), (-190.0, 80.0, .8), (210.0, 88.0, -.9)].indexed) {
          final s1 = 8 * sin(phase + i * 1.1), base = x + u * (narrow ? .8 : 1), top = 128 - h + s1;
          final path = _live('M$base 156C${base - lean * 34} ${150 - h * .4} ${base - lean * 14} ${140 - h * .9} ${base + lean * (14 + s1)} ${top}C${base + lean * 38} ${top - 18} ${base + lean * 54} ${top + 8} ${base + lean * 38} ${top + 18}C${base + lean * 28} ${top + 22} ${base + lean * 24} ${top + 10} ${base + lean * 32} ${top + 8}');
          _strokeAlong(path, 27, 4, 0xff0e1a24);
          _strokeAlong(path, 23, 3, 0xff3a6a6a);
          for (int j = 3; j < 15; j++) {
            final at = path.getTangentForOffset(path.length * j / 17)!, r = 3.8 * (1 - j / 19);
            final p = at.position + Offset(-at.vector.dy, at.vector.dx) * (lean > 0 ? 1 : -1) * r * 1.4;
            disc(p.dx, p.dy, r, 0xffc8e0c8);
            disc(p.dx, p.dy, r * .5, 0xff3a6a6a);
          }
        }
        for (int i = 0; i < 2; i++) {
          final wave = swell(122 + i * 13, phase + 2 + i * 2, 7);
          c.drawPath(wave, pen(i == 0 ? 0xff1a3c4a : 0xff102a36));
          c.drawPath(wave, pen(0x99c8e8e4, 1.4));
        }
        final rain = Path();
        for (int i = 0; i < end / 7; i++) {
          final t = (time * (4 + i % 2) + _strewn(i, 3)) % 1, u = end * _strewn(i, 9) + 30, v = -26 + 200 * t;
          rain
            ..moveTo(u - 40 * t, v)
            ..lineTo(u - 40 * t - 7, v + 18);
        }
        c.drawPath(rain, pen(0x55d8f4f0, 1));
      case 'turtle-isle':
        still(1, () {
          _wash([0xff5a9ae0, 0xffa8d8f0, 0xfffff0d0]);
          for (int i = 0; i < 6; i++) {
            _puff(end * (.06 + .18 * i), 24 + 34 * _strewn(i, 3), .6 + .4 * _strewn(i, 4), 0xffd8ecf8, 0xffffffff);
          }
        });
        c.drawPath(swell(108, phase, 4), pen(0xff4ab8d0));
        c.save();
        c.translate(x + 5 * sin(phase), 102 + bob);
        c.scale(narrow ? .94 : 1.16);
        final row = .2 * sin(phase);
        for (final (u, turn, part) in [(-44.0, .3 + row, 2), (56.0, -.4 - row, 3)]) {
          c.save();
          c.translate(u, 14);
          c.rotate(turn);
          still(part, () => shape(0xff4a8a5a, 'M-10-6C6-2 10 20 0 40C-16 32-22 8-10-6Z'), at: const Rect.fromLTRB(-24, -10, 14, 44));
          c.restore();
        }
        still(4, () {
          shape(0xff5a9a64, 'M-66 6C-84-6-106-16-112-4C-116 8-104 18-88 18C-78 18-70 16-64 14Z');
          disc(-99, -1, 3, 0xff14281c);
          line(-112, 8, -100, 11, 0xff2f6a44, 1.4);
          shape(0xffd8c088, 'M-72 10C-40 30 44 30 78 8L74 2H-70Z');
          shape(0xff3f6a4a, 'M-74 8C-64-28 60-32 80 6C44 20-44 20-74 8Z');
          for (int i = 0; i < 6; i++) {
            shape(0xff5a8a5a, 'M${-58 + i * 21} 6L${-54 + i * 21}-8H${-42 + i * 21}L${-38 + i * 21} 6L${-48 + i * 21} 11Z');
          }
          shape(0xff7ac05a, 'M-58-10C-40-30 44-36 62-12C40-2-40-2-58-10Z');
          poly(0xff8a94a8, [-20, -16, 4, -64, 34, -18]);
          poly(0xffb8c0cc, [4, -64, 34, -18, 12, -18, 8, -40]);
          poly(0xffffffff, [-4, -48, 4, -64, 14, -48, 8, -44, 3, -50]);
          shape(0xffd8f4ff, 'M4-42C8-30 6-20 10-8L18-8C14-22 12-32 8-42Z');
          for (final (u, v, h) in [(-44.0, -12.0, 26.0), (-34.0, -14.0, 34.0), (-24.0, -12.0, 24.0), (38.0, -14.0, 30.0), (48.0, -11.0, 22.0)]) {
            pine(u, v, h, 0xff2f7a4a);
          }
          box(22, -26, 15, 12, 0xfffff0d8);
          poly(0xffe0583a, [19, -25, 29.5, -35, 40, -25]);
          box(27, -21, 5, 7, 0xff7a4a2a);
        }, at: const Rect.fromLTRB(-120, -70, 90, 34));
        c.restore();
        for (int i = 0; i < 3; i++) {
          final wave = swell(116 + i * 12, phase + 2 + i * 1.6, 4);
          c.drawPath(wave, pen(const [0xcc3aa0c4, 0xdd2c84b0, 0xff1f6494][i]));
          c.drawPath(wave, pen(0xaaf0fcff, 1.2));
        }
        for (int i = 0; i < 4; i++) {
          final u = x + (60 + 26 * i) * fit + 10 * sin(phase + i), v = 24.0 + 8 * (i % 2), f = 4 + 3 * sin(phase * 4 + i);
          line(u - 7, v - f, u, v, 0xff2a4a6a, 1.6);
          line(u, v, u + 7, v - f, 0xff2a4a6a, 1.6);
        }
      case 'mushroom-grove':
        still(1, () {
          _wash([0xff0c0a2c, 0xff1c1a58, 0xff2a3a7a]);
          for (int i = 0; i < end / 46; i++) {
            final u = end * _strewn(i, 3);
            _trunk([u, 160, u + 5, 90, u - 4, 40, u + 6, -8], 10 + 10 * _strewn(i, 4), 8, 0xff14144a, 0xff1f1f5e, i);
          }
          land_(134, 6, 2, 0xff14123c);
          for (int i = 0; i < end / 44; i++) {
            final u = end * (i + .5 * _strewn(i, 5)) / (end / 44);
            if ((u - x).abs() < 70) continue;
            _mushroom(u, 140, .26 + .42 * _strewn(i, 6), const [0xff3a7af0, 0xff9a4ae0, 0xff2ab0c8, 0xffe04a9a][i % 4], const [0xffa8e8ff, 0xffe8b0ff, 0xffb0fff0, 0xffffb8dc][i % 4], lean: .3 * (_strewn(i, 7) - .5));
          }
        });
        for (final (i, (u, y, s, a, b)) in const [(-50.0, 138.0, .9, 0xff2ab0c8, 0xffb0fff0), (52.0, 140.0, .8, 0xffe04a9a, 0xffffb8dc), (0.0, 142.0, 1.56, 0xff7a4af0, 0xffd8c0ff)].indexed) {
          c.save();
          c.translate(x + u, y);
          c.skew(.03 * sin(phase + i), 0);
          still(2 + i, () => _mushroom(0, 0, s, a, b), at: Rect.fromLTRB(-64 * s, -110 * s, 64 * s, 8));
          c.restore();
        }
        still(6, () {
          for (int i = 0; i < end / 4; i++) {
            _blade(end * _strewn(i, 8), 154, 10 + 14 * _strewn(i, 9), 14 * (_strewn(i, 2) - .5), 1.8, 0xff0a0824);
          }
        });
        for (int i = 0; i < end / 16; i++) {
          final t = (time + _strewn(i, 2)) % 1, u = end * _strewn(i, 3) + 10 * sin(phase + i);
          glow(u, 140 - 130 * t, 6, _thin(const [0xffa8f0ff, 0xffe8c0ff, 0xffb8ffe0][i % 3], .9 * sin(t * pi)));
        }
      case 'firefly-river':
        still(1, () {
          _wash([0xff0c1c2c, 0xff143a44, 0xff2a5a54]);
          disc(x + 104 * fit, 30, 15, 0xfff4f0cc);
          _firs(92, 26, 62, 15, 0xff0c2a30, 4);
          _firs(98, 14, 36, 11, 0xff081e26, 7);
          box(0, 96, end, 60, 0xff14404a);
          poly(0xff1c5a5e, [x - 20, 96, x + 40, 96, x + 170, 156, x - 230, 156]);
          fade(96, 130, 0x552a7a74);
          bothEnds(() {
            final w = narrow ? end * .24 : end * .36;
            c.drawPath(
              Path()
                ..moveTo(-4, 100)
                ..quadraticBezierTo(w * .7, 100, w * 1.02, 126)
                ..quadraticBezierTo(w * .8, 146, w * .5, 156)
                ..lineTo(-4, 156)
                ..close(),
              pen(0xff06161c),
            );
            for (int i = 0; i < 40; i++) {
              final u = w * _strewn(i, 3);
              _blade(u, 126 + 22 * _strewn(i, 5), 16 + 26 * _strewn(i, 4), 16 * (_strewn(i, 6) - .5), 2, i.isEven ? 0xff0a2228 : 0xff0e2e30);
            }
          });
          for (final (u, v, s) in [(-34.0, 134.0, 1.0), (4.0, 124.0, .7), (44.0, 138.0, 1.1), (-60.0, 116.0, .5)]) {
            oval(x + u, v, 15 * s, 5 * s, 0xff0a2228);
            oval(x + u - 2, v - 1.4, 11 * s, 3 * s, 0xff1c4a4a);
          }
        });
        for (int i = 0; i < 6; i++) {
          final v = 101.0 + i * 9, w = 26 + i * 14.0;
          line(x + 8 - w * .5 + 5 * sin(phase + i), v, x + 8 + w * .5 + 5 * sin(phase + i), v, 0x55c8f4e4, 1.1);
        }
        for (int i = 0; i < end / 15; i++) {
          final u = end * _strewn(i, 2) + 16 * sin(phase + i * 1.7), v = 50 + 86 * _strewn(i, 7) + 9 * sin(phase * 2 + i);
          final lit = .5 + .5 * sin(phase * (1 + i % 3) + i * 2.1);
          glow(u, v, 11, _thin(0xffd8ff6a, .75 * lit));
          disc(u, v, 1.5, _thin(0xfff8ffc8, .3 + .7 * lit));
        }
        stand(2, x + 8, 110, .9, () {
          shape(0xff06161c, 'M-50 0C-30 12 30 12 52-3C44 16-38 17-50 0Z');
          shape(0xff06161c, 'M-20 2C-22-16-14-26-6-26C4-26 8-14 8 3Z');
          disc(-6, -33, 7, 0xff06161c);
          line(20, 2, 24, -30, 0xff06161c, 2);
          glow(24, -30, 32, 0xaaffd87a);
          round(20, -34, 8, 10, 2, 0xffffe8a0);
        });
      case 'hidden-falls':
        still(1, () {
          _wash([0xff8fd8e0, 0xffd8f4e4]);
          land_(60, 22, 1, 0xff7ab8a0);
          bothEnds(() {
            final w = narrow ? end * .4 : end * .45;
            for (final (dx, y, color) in [(1.0, 20.0, 0xff4a7a64), (.8, 34.0, 0xff3a6454), (.56, 56.0, 0xff2c4e46)]) {
              final path = Path()..moveTo(-4, y - 18);
              for (int i = 0; i <= 12; i++) {
                path.lineTo(w * dx * i / 12, y + 14 * (_strewn(i, y.round()) - .5) + 8.0 * i * i / 30);
              }
              c.drawPath(path..lineTo(w * dx - 6, 160)..lineTo(-4, 160)..close(), pen(color));
            }
            for (int i = 0; i < 26; i++) {
              final u = w * .9 * _strewn(i, 3), v = 30 + 90 * _strewn(i, 4);
              _fern(u, v + 14, 20 + 18 * _strewn(i, 5), -1.9 + 1.4 * _strewn(i, 6), const [0xff3f8a5a, 0xff5aa86a, 0xff2f6a4a][i % 3]);
            }
          });
          box(0, 126, end, 30, 0xff2f8a94);
          fade(126, 150, 0x6688e8e0);
        });
        final half = narrow ? 34.0 : 48.0;
        c.save();
        c.clipPath(_points([x - half, 18, x + half, 14, x + half + 8, 132, x - half - 8, 132]));
        still(2, () {
          box(x - 70, 0, 140, 140, 0xffc8f0f0);
          for (int i = 0; i < 26; i++) {
            box(x - 64 + 128 * _strewn(i, 3), 0, 2 + 6 * _strewn(i, 4), 140, i.isEven ? 0xffffffff : 0xff8fd4dc);
          }
        });
        for (int i = 0; i < 22; i++) {
          final t = (time * 4 + _strewn(i, 5)) % 1;
          round(x - 60 + 120 * _strewn(i, 6), -40 + 190 * t, 3, 34, 1.5, 0xccffffff);
        }
        c.restore();
        for (int i = 0; i < 18; i++) {
          final t = (time * 2 + i / 18) % 1, u = x + (_strewn(i, 7) - .5) * half * 2.8;
          disc(u, 130 - 16 * t, 8 + 12 * t, _thin(0xffffffff, .5 * (1 - t)));
        }
        for (int i = 0; i < 3; i++) {
          final t = (time + i / 3) % 1;
          c.drawOval(Rect.fromCenter(center: Offset(x, 138), width: 130 + 240 * t, height: 8 + 20 * t), pen(_thin(0xffffffff, .5 * (1 - t)), 1.2));
        }
        arc(x + 10, 146, 80, pi * 1.1, pi * .7, 0x55ffb0a0, 4);
        arc(x + 10, 146, 76, pi * 1.1, pi * .7, 0x55fff0a0, 4);
        arc(x + 10, 146, 72, pi * 1.1, pi * .7, 0x55a0e8ff, 4);
        for (final (i, u) in [-104.0, 112.0].indexed) {
          final f = .4 + .6 * sin(phase * 6 + i).abs();
          c.save();
          c.translate(x + u * fit + 14 * sin(phase + i), 66 + 12 * cos(phase + i));
          c.scale(f, 1);
          twice(() => shape(i == 0 ? 0xffffa83a : 0xff4a8af0, 'M0-2C6-14 18-14 16-4C15 1 8 3 0 1ZM0 1C8 2 13 7 10 11C6 13 1 7 0 1Z'));
          c.restore();
        }
      case 'bonsai':
        still(1, () {
          _wash([0xff2a1f1c, 0xff4a342a]);
          for (double u = x % 74 - 74; u < end; u += 74) {
            box(u, 0, 70, 132, 0xffe8dcc0);
            for (int i = 1; i < 3; i++) {
              box(u + i * 23.3, 0, 1.4, 132, 0xff8a6a4a);
            }
            for (double v = 28; v < 132; v += 28) {
              box(u, v, 70, 1.4, 0xff8a6a4a);
            }
          }
          fade(0, 60, 0x553a2418);
          disc(x, 66, 67, 0xff4a342a);
          disc(x, 66, 62, 0xfff4b87a);
          c.save();
          c.clipPath(Path()..addOval(Rect.fromCircle(center: Offset(x, 66), radius: 62)));
          final area = Rect.fromLTRB(x - 62, 4, x + 62, 128);
          c.drawRect(area, pen(0xffffffff)..shader = const LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0xfff0785a), Color(0xffffc88a), Color(0xffffe8c0)]).createShader(area));
          disc(x - 16, 60, 24, 0xfffff4dc);
          land_(100, 9, 1, 0xffd88a70);
          land_(112, 7, 4, 0xffb86a64);
          c.restore();
          box(0, 128, end, 24, 0xff5a3a28);
          box(0, 128, end, 3, 0xff8a5a3c);
        });
        stand(2, x, 92, 1.16, () {
          brushed('M2 24C-10 14-14 2-2-10C10-22 6-32-6-40', 15, 0xff5a3a2a, by: const [1.3, .9, .7, .5]);
          brushed('M-2-8C-18-12-30-10-42-18', 8, 0xff5a3a2a, by: const [1, .7, .4]);
          brushed('M4-20C18-22 28-18 42-26', 8, 0xff5a3a2a, by: const [1, .7, .4]);
          for (final (u, v, w) in [(-44.0, -22.0, 25.0), (44.0, -30.0, 27.0), (-10.0, -48.0, 33.0), (16.0, -8.0, 14.0)]) {
            for (int i = 0; i < 7; i++) {
              final a = u - w + w * 2 * i / 6, h = 7 + 6 * sin(i / 6 * pi);
              oval(a, v, w * .34, h, i.isEven ? 0xff2f6a4a : 0xff3f8a5a);
            }
            oval(u - w * .2, v - 6, w * .6, 5, 0xff5aa86a);
          }
          round(-40, 26, 80, 7, 2, 0xff2f5a7a);
          shape(0xff24486a, 'M-36 32H36L30 46H-30Z');
          shape(0xff3f7a9a, 'M-36 32H-10L-12 46H-30Z');
          oval(0, 25, 30, 5, 0xff5a8a4a);
          box(-27, 46, 8, 5, 0xff1c384e);
          box(19, 46, 8, 5, 0xff1c384e);
        }, r: 92);
        falling((end / 48).round(), 0xff5aa86a, size: 2);
        for (int i = 0; i < 4; i++) {
          final t = (time * 1 + i / 4) % 1;
          final u = x + 118 * fit, v = 118 - 60 * t;
          c.drawPath(
            Path()
              ..moveTo(u, v)
              ..cubicTo(u - 8, v - 8, u + 8, v - 14, u, v - 24),
            pen(_thin(0xfffff4e4, .5 * sin(t * pi)), 2),
          );
        }
        still(3, () => place(x + 118 * fit, 128, .8, () {
          shape(0xff2a2430, 'M-16 0C-20-14-14-18 0-18C14-18 20-14 16 0Z');
          line(0, -18, 0, -34, 0xffd8584a, 1.6);
        }));
      case 'hummingbird':
        still(1, () {
          _wash([0xff0f4a4a, 0xff1f7a6a, 0xff8ac88a]);
          for (int i = 0; i < end / 40; i++) {
            disc(end * _strewn(i, 3), 150 * _strewn(i, 4), 12 + 26 * _strewn(i, 5), const [0x22d8ffb0, 0x18ffffff, 0x22ffb0c0][i % 3]);
          }
          bothEnds(() {
            for (int i = 0; i < 8; i++) {
              _fern(-6, 30 + i * 18.0, 70 + 50 * _strewn(i, 4), -.7 + .24 * i, i.isEven ? 0xff0c3a3a : 0xff14504a);
            }
          });
          for (int i = 0; i < end / 90; i++) {
            final u = end * (i + .3 * _strewn(i, 6)) / (end / 90) + 30, v = 60 + 60 * _strewn(i, 7);
            if ((u - x + 30).abs() < 130 && v < 100) continue;
            c.drawPath(_shapeOf('M0 0C-10 30 6 60-4 110').shift(Offset(u, v)), pen(0xff1a5a3a, 3));
            place(u, v, .8, () => _trumpet(0xffff5a7a, 0xffffb0a0), turn: -.4 + .8 * _strewn(i, 8));
          }
          c.drawPath(_shapeOf('M${x - 104} 160C${x - 90} 120 ${x - 118} 100 ${x - 96} 72'), pen(0xff1a5a3a, 4));
          place(x - 94, 70, 1.5, () => _trumpet(0xffff4a6a, 0xffffc8a0), turn: .9);
          place(x - 112, 112, 1, () => _trumpet(0xffff7a5a, 0xffffd8a0), turn: -.7);
        });
        c.save();
        c.translate(x + 4 + 5 * sin(phase * 2), 62 + bob);
        c.scale(1.2);
        final beat = sin(phase * 12);
        for (final (turn, alpha) in [(-.9 + .5 * beat, .85), (-.9 - .5 * beat, .35)]) {
          c.save();
          c.translate(8, -4);
          c.rotate(turn);
          still(2, () {
            for (int i = 0; i < 6; i++) {
              _plume(-.12 - i * .13, 62 - i * 6, 7, 0xffc8f4e8, 0xffa0e0e8, 0xff4a9aa0);
            }
          }, at: const Rect.fromLTRB(-6, -58, 66, 12));
          if (alpha < .5) glow(0, 0, 1, 0x00000000);
          c.restore();
        }
        still(3, () {
          line(-24, -10, -62, -4, 0xff14202a, 2.2);
          shape(0xff1f9a7a, 'M26 16L58 30L54 36L60 42L46 40L20 24Z');
          shape(0xff2ac08a, 'M-28-10C-28-22-12-26-4-16C14-14 30 4 32 22C14 26-6 14-14 0C-20 0-27-4-28-10Z');
          shape(0xffe8f4e0, 'M-14 0C-6 14 14 26 28 23C8 24-6 12-12-4Z');
          shape(0xffe0305a, 'M-27-7C-24-2-18 2-13 2C-10-2-10-8-12-11Z');
          disc(-19, -14, 2.4, 0xff0c141c);
          disc(-19.8, -14.8, .8, 0xffffffff);
          for (int i = 0; i < 4; i++) {
            arc(4.0 + i * 5, -2.0 + i * 5, 5, 3.4, 1.8, 0x66ffffff, 1);
          }
        }, at: const Rect.fromLTRB(-66, -30, 66, 46));
        c.restore();
      default:
        return false;
    }
    return true;
  }

  void _trumpet(int a, int b) {
    shape(0xff2f7a4a, 'M-4 4L0 12L4 4Z');
    shape(a, 'M-3 6C-4-8-8-14-17-20C-10-24-6-22-4-25C-2-28 2-28 4-25C6-22 10-24 17-20C8-14 4-8 3 6Z');
    shape(b, 'M-9-19C-4-15 4-15 9-19C4-12 2-8 0-2C-2-8-4-12-9-19Z');
    line(0, -12, 3, -30, 0xffffe89a, 1.4);
    line(0, -12, -3, -29, 0xffffe89a, 1.4);
  }
}
