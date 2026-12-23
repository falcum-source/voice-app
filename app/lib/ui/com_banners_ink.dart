part of 'card_styles.dart';

/// Banners drawn with a brush, in ink on paper.
extension _InkBanners on _BannerArt {
  static const _ink = 0xff17161c;

  /// A brush stroke along [text], [w] at its widest; [by] is how much of that it has from start to end.
  void brushed(String text, double w, int color, {List<double> by = const [.3, 1, .85, .5, 0], int seed = 1}) {
    for (final metric in _shapeOf(text).computeMetrics()) {
      final n = max(8, (metric.length / 3.4).round()), left = <Offset>[], right = <Offset>[];
      for (int i = 0; i <= n; i++) {
        final t = i / n, at = metric.getTangentForOffset(t * metric.length)!;
        final k = t * (by.length - 1), j = min(k.floor(), by.length - 2);
        final half = w * .5 * (by[j] + (by[j + 1] - by[j]) * (k - j)) * (.92 + .16 * _strewn(i, seed));
        final across = Offset(-at.vector.dy, at.vector.dx) * half;
        left.add(at.position + across);
        right.add(at.position - across);
      }
      c.drawPath(Path()..addPolygon([...left, ...right.reversed], true), pen(color));
    }
  }

  /// Paper with its fibres.
  void _paper(int light, int dark, int seed) {
    _wash([light, dark]);
    final speck = Path();
    for (int i = 0; i < end * .8; i++) {
      speck.addRect(Rect.fromLTWH(end * _strewn(i, seed), 150 * _strewn(i, seed + 1), 1 + 3 * _strewn(i, 2), .6));
    }
    c.drawPath(speck, pen(_thin(_mix(dark, 0xff000000, .5), .2)));
  }

  void _blots(double x, double y, int n, double spread, int color, int seed) {
    for (int i = 0; i < n; i++) {
      final a = _strewn(i, seed) * 2 * pi, far = spread * (.3 + .7 * _strewn(i, seed + 1));
      disc(x + cos(a) * far, y + sin(a) * far * .7, .6 + 3.4 * pow(_strewn(i, seed + 2), 3), color);
    }
  }

  /// A tall rock that goes over into mist at its foot.
  void _peakWash(double x, double y, double w, double h, int color, int seed) {
    final path = Path()..moveTo(x - w, y);
    for (int i = 1; i < 18; i++) {
      final t = i / 18;
      path.lineTo(x - w + 2 * w * t, y - h * pow(sin(t * pi), .72) * (.86 + .22 * _strewn(i, seed)));
    }
    path
      ..lineTo(x + w, y)
      ..close();
    final area = Rect.fromLTRB(x - w, y - h * 1.08, x + w, y);
    shaded(path, area, [color, _thin(color, .55), _thin(color, 0)], begin: Alignment.topCenter, end: Alignment.bottomCenter);
    c.save();
    c.clipPath(path);
    for (int i = 0; i < 7; i++) {
      final u = x + w * (_strewn(i, seed + 3) * 1.4 - .7), v = y - h * (.5 + .4 * _strewn(i, seed + 4));
      line(u, v, u + 5 * (_strewn(i, 5) - .5), v + h * (.12 + .16 * _strewn(i, 6)), _thin(0xff000000, .2), 1.6);
    }
    c.restore();
  }

  /// A long feather from the origin.
  void _plume(double a, double l, double w, int fill, int tip, int edge) {
    c.save();
    c.rotate(a);
    final path = Path()
      ..moveTo(0, -w * .2)
      ..quadraticBezierTo(l * .6, -w, l, 0)
      ..quadraticBezierTo(l * .6, w, 0, w * .4)
      ..close();
    c.drawPath(path, pen(fill));
    if (tip != fill) {
      c.save();
      c.clipPath(path);
      box(l * .62, -w, l, w * 2, tip);
      c.restore();
    }
    c.drawPath(path, pen(edge, .9));
    line(l * .1, 0, l * .82, 0, _thin(edge, .5), .7);
    c.restore();
  }

  void _wing(double from, double sweep, int n, double long, double w, int fill, int tip, int edge) {
    for (int i = 0; i < n; i++) {
      final t = i / (n - 1);
      _plume(from + sweep * t, long * (.52 + .48 * sin(pi * (.62 - .52 * t))), w, fill, tip, edge);
    }
    for (int i = 0; i < n - 2; i++) {
      final t = i / (n - 3);
      _plume(from + sweep * (.06 + .8 * t), long * .46 * (.7 + .3 * sin(pi * (.62 - .5 * t))), w * .8, fill, fill, edge);
    }
  }

  void _bamboo(double x, double w, double lean, int color, int light, int seed) {
    var y = 158.0, u = x;
    for (int i = 0; y > -12; i++) {
      final h = 26 + 16 * _strewn(i, seed), v = u + lean * h / 150;
      poly(color, [u - w * .5, y, u + w * .5, y, v + w * .46, y - h + 2.4, v - w * .46, y - h + 2.4]);
      line(u - w * .24, y - 3, v - w * .22, y - h + 6, light, w * .16);
      line(v - w * .6, y - h + .8, v + w * .6, y - h + .8, _mix(color, 0xff000000, .3), 1.6);
      if (_strewn(i, seed + 1) > .35 && y < 130) {
        final way = i.isEven ? 1 : -1;
        for (int j = 0; j < 4; j++) {
          place(v, y - h, .7 + .5 * _strewn(j, i), () => brushed('M0 0C12-4 26-2 40 8', 8, color, by: const [.1, .9, 1, .5, 0], seed: j), turn: (way > 0 ? 0 : pi) + (j - 1.2) * .42 * way + .3 * way);
        }
      }
      y -= h;
      u = v;
    }
  }

  void _spiderLily(double x, double y, double s, int petal, int light, double turn) => place(x, y, s, () {
    for (int i = 0; i < 8; i++) {
      c.save();
      c.rotate(-1.75 + i * .5);
      c.drawPath(_shapeOf('M0 0C4-20 16-34 32-30'), pen(light, .9));
      disc(32, -30, 1.7, light);
      brushed('M0 0C2-16 10-28 20-22C25-18 22-12 18-13', 5, petal, by: const [.4, 1, .8, .4, 0], seed: i);
      c.restore();
    }
  }, turn: turn);

  bool drawInk(String id) {
    final x = mid, bob = 3 * sin(phase);
    switch (id) {
      case 'ink-crane':
        still(1, () {
          _paper(0xfff4ecd9, 0xffe2d3b8, 3);
          disc(x + 96 * fit, 58, 40, 0xffd2402f);
          for (int i = 0; i < end / 130; i++) {
            _peakWash(end * _strewn(i, 4), 150, 60 + 40 * _strewn(i, 5), 40 + 46 * _strewn(i, 6), 0xff8c8a90, i);
          }
          for (int i = 0; i < end / 9; i++) {
            place(end * _strewn(i, 7), 152, 1, () => brushed('M0 0C1-14 6-24 ${26 * (_strewn(i, 2) - .5)}-${20 + 20 * _strewn(i, 3)}', 3, _thin(_ink, .4 + .5 * _strewn(i, 8)), seed: i));
          }
        });
        stand(2, x - 6, 78 + bob, 1.1, () {
          c.save();
          c.translate(4, -2);
          _wing(-2.0, 1.75, 11, 74, 8, 0xfffffdf6, _ink, 0xff5a5660);
          c.restore();
          brushed('M20 8C40 12 58 22 78 20M20 11C40 17 56 28 74 28', 2.6, _ink, by: const [.8, 1, .8, .8]);
          brushed('M34 6C16-6-10-8-24 2C-10 18 16 20 34 6Z', 1, _ink);
          shape(0xfffffdf6, 'M38 7C18-8-12-10-26 2C-10 18 18 20 38 7Z');
          c.drawPath(_shapeOf('M38 7C18-8-12-10-26 2C-10 18 18 20 38 7Z'), pen(0xff5a5660, 1));
          for (int i = 0; i < 5; i++) {
            place(26, 5, 1, () => _plume(-.1 + i * .16, 24, 4, _ink, _ink, _ink));
          }
          brushed('M-22 2C-40-2-42-22-60-26', 7, 0xfffffdf6, by: const [1, .9, .8, .9]);
          brushed('M-26 5C-44 2-44-18-60-23', 4, _ink, by: const [.4, 1, 1, .6]);
          disc(-60, -26, 5, 0xfffffdf6);
          shape(0xffd2402f, 'M-65-28C-64-33-56-33-55-28Z');
          shape(0xff8a7a4a, 'M-64-27L-82-22L-63-23Z');
          disc(-61.4, -26, 1, _ink);
        }, r: 90, turn: .05 * sin(phase));
      case 'ink-bamboo':
        still(1, () {
          _paper(0xffdfe6da, 0xffb8c6b4, 5);
          for (int i = 0; i < end / 34; i++) {
            _bamboo(end * _strewn(i, 3), 5 + 4 * _strewn(i, 4), 20 * (_strewn(i, 5) - .5), 0x44526a58, 0x33ffffff, i);
          }
          for (int i = 0; i < end / 105; i++) {
            final u = end * (i + .3 + .5 * _strewn(i, 6)) / (end / 105);
            if ((u - x).abs() > 60) _bamboo(u, 11 + 5 * _strewn(i, 7), 24 * (_strewn(i, 8) - .5), 0xff1c2a22, 0x55c8dcc8, i + 20);
          }
          _bamboo(x + 34, 15, -8, 0xff14201a, 0x66c8dcc8, 44);
          brushed('M${x + 32} 96C${x - 10} 90 ${x - 40} 88 ${x - 84} 96', 6, 0xff14201a, by: const [1, .8, .6, .2]);
        });
        stand(2, x - 24, 74 + bob * .3, .92, () {
          shape(0xff6a4430, 'M-30-12C-28-28-10-32 0-22C14-14 26 0 40 12L34 16C24 20 12 24 0 22C-16 20-24 6-24-6L-38-8Z');
          shape(0xfff0e8d8, 'M-22-4C-14 4-2 14 14 21C4 24-8 22-14 16C-20 10-23 4-24-6Z');
          shape(_ink, 'M-4-8C10-4 22 6 38 13C24 15 6 12-4-8Z');
          shape(0xffc8543a, 'M-28-16C-26-28-10-32 0-22C-10-22-20-20-28-16Z');
          disc(-19, -15, 2.4, _ink);
          disc(-19.6, -15.8, .8, 0xffffffff);
          line(-4, 22, -6, 31, _ink, 2);
          line(4, 22, 3, 31, _ink, 2);
        }, turn: .05 * sin(phase * 2));
        final rain = Path();
        for (int i = 0; i < end / 9; i++) {
          final t = (time * (3 + i % 2) + _strewn(i, 3)) % 1, u = end * _strewn(i, 9), v = -26 + 200 * t;
          rain
            ..moveTo(u, v)
            ..lineTo(u - 5, v + 18 + 8 * (i % 3));
        }
        c.drawPath(rain, pen(0x88f4fbf4, 1.1));
      case 'ink-carp':
        still(1, () {
          _paper(0xffeef0ea, 0xffcfd8d6, 7);
          for (int i = 0; i < end / 70; i++) {
            final u = end * _strewn(i, 2), v = 150 * _strewn(i, 3), r = 14 + 30 * _strewn(i, 4);
            for (int j = 0; j < 3; j++) {
              c.drawOval(Rect.fromCenter(center: Offset(u, v), width: r * (1 + j * .5) * 2, height: r * (1 + j * .5)), pen(_thin(0xff4a6a78, .34 - j * .09), 1.4));
            }
          }
          for (final (u, v, s) in [(-150.0, 128.0, .9), (150.0, 26.0, 1.0), (196.0, 124.0, .7)]) {
            place(x + u * fit, v, s, () {
              shape(0xff4a6a5a, 'M0 0L30-8C28 16-6 28-26 12C-36-4-20-24 6-22L0 0Z');
              for (int i = 0; i < 6; i++) {
                line(0, 0, cos(.3 + i * .8) * 24, sin(.3 + i * .8) * 18, 0x66dfe8dc, 1);
              }
            });
          }
        });
        c.save();
        c.translate(x, 75);
        c.rotate(.16 * sin(phase));
        void carp(int part, int body, int mark, int fin) => still(part, () {
          for (final way in [-1.0, 1.0]) {
            brushed('M-30 ${way * 8}C-34 ${way * 22}-22 ${way * 30}-10 ${way * 32}', 15, fin, by: const [.5, .8, 1, .4]);
            brushed('M10 ${way * 6}C10 ${way * 14} 18 ${way * 18} 26 ${way * 20}', 9, fin, by: const [.5, .8, 1, .3]);
          }
          brushed('M46 0C60-6 70-20 86-22M46 0C62 4 72 10 88 6', 13, fin, by: const [.3, .7, 1, .4, 0]);
          brushed('M-62 0C-30-8 10 8 52-1', 31, body, by: const [.42, .86, 1, .86, .56, .22]);
          for (final (u, v, r) in [(-42.0, -3.0, 9.0), (-14.0, 4.0, 10.0), (14.0, -3.0, 8.0), (34.0, 1.0, 4.6)]) {
            shape(mark, 'M${u - r} ${v}C${u - r} ${v - r * .8} ${u + r * .8} ${v - r} ${u + r} ${v}C${u + r * .6} ${v + r * .8} ${u - r * .5} ${v + r * .7} ${u - r} ${v}Z');
          }
          line(-30, -1, 40, -.5, _thin(0xffffffff, .35), 1.6);
          disc(-55, -5.4, 1.7, 0xffffffff);
          disc(-55, 4.6, 1.7, 0xffffffff);
          c.drawPath(_shapeOf('M-61-4C-68-10-74-8-76-4M-61 4C-68 9-74 8-76 4'), pen(body, 1.4));
        }, at: const Rect.fromLTRB(-80, -44, 94, 44));
        c.save();
        c.translate(-8, -28);
        c.rotate(-.12 + .05 * sin(phase + 1));
        carp(2, _ink, 0xff3a3a46, 0x99302f3a);
        c.restore();
        c.save();
        c.translate(8, 30);
        c.rotate(pi - .12 + .05 * sin(phase));
        carp(3, 0xfffdf8f0, 0xffd8402a, 0xaae8c8b8);
        c.restore();
        c.restore();
      case 'ink-raven':
        still(1, () {
          _paper(0xff3a3d4c, 0xff777a88, 9);
          disc(x + 22, 72, 62, 0xfff0ead8);
          _blots(x + 22, 72, 16, 54, 0x22807868, 5);
          for (int i = 0; i < end / 150; i++) {
            _peakWash(end * _strewn(i, 4), 150, 90, 30 + 30 * _strewn(i, 6), 0xff23252f, i);
          }
          brushed('M${x - 180} 138C${x - 90} 118 ${x - 40} 122 ${x + 60} 108C${x + 120} 98 ${x + 170} 104 ${x + 230} 78', 13, 0xff0e0e14, by: const [1, .9, .8, .6, .2]);
          for (final (u, v, a, l) in [(-120.0, 126.0, -1.1, 26.0), (70.0, 106.0, -.7, 28.0), (130.0, 100.0, -1.5, 24.0), (180.0, 94.0, .5, 18.0), (-70.0, 122.0, .9, 16.0)]) {
            _twig(x + u, v, a, l, 3.4, 0xff0e0e14, l.round());
          }
        });
        stand(2, x + 4, 76, 1.12, () {
          shape(0xff0b0b11, 'M-52-24L-30-38C-24-50-6-50 2-38C16-28 32-8 44 16L66 46L50 42L48 52L36 38C14 40-8 30-16 8C-20-4-24-14-28-24Z');
          shape(0xff2a2c3c, 'M0-20C16-12 32 8 44 34C22 32 2 12 0-20Z');
          for (int i = 0; i < 4; i++) {
            line(4.0 + i * 6, -8.0 + i * 8, 26.0 + i * 5, 20.0 + i * 5, 0xff474a60, 1.2);
          }
          shape(0xff3a3c4c, 'M-52-24L-30-35L-30-28Z');
          disc(-17, -37, 3.4, 0xffd83a2f);
          disc(-17.6, -37.4, 1.3, 0xff0b0b11);
          line(6, 36, 2, 46, 0xff0b0b11, 2.6);
          line(16, 38, 14, 46, 0xff0b0b11, 2.6);
        }, turn: .025 * sin(phase));
        for (int i = 0; i < 5; i++) {
          final t = (time + i / 5) % 1;
          place(x + 20 + 260 * t * fit - i * 30, 20 + 120 * t, .5 + .1 * i, () => _plume(.6 + sin(phase * 2 + i), 28, 5, 0xff0b0b11, 0xff0b0b11, 0xff3a3c4c));
        }
      case 'cloud-peaks':
        still(1, () {
          _paper(0xfff2efe6, 0xffd6dcdc, 11);
          disc(x + 118 * fit, 36, 17, 0xffd8482f);
          for (int layer = 0; layer < 3; layer++) {
            final n = (end / (110 - layer * 14)).ceil();
            for (int i = 0; i < n; i++) {
              final h = (118 - layer * 26) * (.55 + .5 * _strewn(i, layer + 2));
              _peakWash(end * (i + .5 * _strewn(i, layer + 5)) / n + 20, 120.0 + layer * 18, 30 + 24 * _strewn(i, layer + 8), h, _mix(0xffa8b4bc, 0xff20262e, layer * .46), i * 3 + layer);
            }
            _mist(118.0 + layer * 14, 16, _thin(0xfff2f3ee, .8));
          }
        });
        for (int i = 0; i < 3; i++) {
          c.save();
          c.translate(14 * sin(phase + i * 2), 0);
          still(3 + i, () {
            for (int j = -1; j < end / 260; j++) {
              final u = j * 260 + i * 90, v = 64 + i * 26;
              brushed('M$u ${v}C${u + 60} ${v - 6} ${u + 90} ${v + 6} ${u + 170} ${v - 1}', 9, 0x99ffffff, by: const [0, .8, 1, .6, 0]);
            }
          }, slide: 16);
          c.restore();
        }
        stand(2, x - 20 + 6 * sin(phase), 128 + 1.4 * sin(phase * 2), 1, () {
          shape(_ink, 'M-40-4C-20 6 20 6 44-8C34 10-26 12-40-4Z');
          shape(_ink, 'M-14-4C-14-18 12-18 14-5Z');
          line(24, -4, 24, -22, _ink, 4);
          shape(_ink, 'M14-20L24-30L34-20Z');
          line(28, -14, 46, 12, _ink, 1.6);
        });
      case 'white-serpent':
        still(1, () {
          _paper(0xff18171d, 0xff2b2a33, 13);
          for (int i = 0; i < 7; i++) {
            brushed('M${end * i / 7 - 40} ${30 + 90 * _strewn(i, 2)}C${end * i / 7 + 30} ${150 * _strewn(i, 3)} ${end * i / 7 + 90} ${150 * _strewn(i, 4)} ${end * i / 7 + 190} ${20 + 110 * _strewn(i, 5)}', 26, 0x14ffffff, seed: i);
          }
          _blots(x, 75, 40, 260 * fit, 0x44ffffff, 6);
        });
        c.save();
        c.translate(x, 75 + bob);
        still(2, () {
          final far = end - x + 40;
          final way = 'M-60-4C-40-18-34-50 0-50C20-50 28-36 34-20C52 16-2 52 -44 34C-96 8-70 60 0 56C70 52 74-10 112-30C150-48 172 30 $far 6';
          final path = _shapeOf(way);
          c.drawPath(path, pen(0xff000000, 27));
          c.drawPath(path, pen(0xfff4f3ee, 21));
          final metric = path.computeMetrics().first;
          for (double d = 12; d < metric.length; d += 7) {
            final at = metric.getTangentForOffset(d)!;
            c.save();
            c.translate(at.position.dx, at.position.dy);
            c.rotate(-at.angle);
            for (final v in [-6.0, 0.0, 6.0]) {
              c.drawPath(_shapeOf('M0 ${v - 3}C5 ${v - 2} 5 ${v + 2} 0 ${v + 3}'), pen(0xffb4b2b8, 1));
            }
            c.restore();
          }
          place(-70, -4, 1.05, () {
            shape(0xff000000, 'M28-10C8-24-22-17-36 2C-28 14 4 21 26 6Z');
            shape(0xfffcfbf6, 'M29-9C10-20-20-13-32 2C-24 11 4 17 27 4Z');
            shape(0xffe02a34, 'M-14-6C-8-12 0-10 0-5C-5-2-10-2-14-6Z');
            line(-6, -9, -6, -3, _ink, 1.6);
            disc(-26, 0, 1.2, _ink);
            c.drawPath(_shapeOf('M-32 3C-24 8-12 8-2 6'), pen(0xff8a888f, 1.2));
            brushed('M-33 4C-42 8-46 2-54 6L-62 2M-54 6L-61 11', 2.4, 0xffe02a34, by: const [1, 1, .8, .6]);
          });
        }, at: Rect.fromLTRB(-140, -76, end - x + 20, 80));
        c.restore();
      case 'lone-wolf':
        still(1, () {
          _paper(0xfff0eee9, 0xffcdcbd0, 15);
          for (int i = 0; i < end / 90; i++) {
            _peakWash(end * _strewn(i, 4), 132, 70 + 40 * _strewn(i, 5), 40 + 60 * _strewn(i, 6), 0xff7c8494, i);
          }
          _mist(124, 20, 0xddf4f2ee);
          brushed('M-10 138C${end * .3} 128 ${end * .6} 146 ${end + 10} 134', 9, _thin(_ink, .8), by: const [.6, 1, .5, 1, .4]);
        });
        final run = sin(phase * 3);
        for (int i = 0; i < 9; i++) {
          final t = (time * 3 + i / 9) % 1;
          disc(x - 60 - 90 * t, 122 - 26 * t * (1 + _strewn(i, 2)), 1 + 5 * t, _thin(_ink, .4 * (1 - t)));
        }
        stand(2, x, 82 + 4 * run, 1.14, () {
          const body =
              'M84-16L66-27L55-33L50-52L40-37C30-35 20-32 10-29C-8-22-24-26-38-24C-56-34-78-36-104-22C-90-20-84-10-62-5L-50-8C-52 4-66 14-82 26L-92 38L-80 37L-60 26C-48 20-36 12-30 6C-34 16-30 26-24 40L-14 42L-17 30C-18 20-10 10-2 6C8 10 18 10 24 8C36 18 50 22 66 22L80 28L78 19L62 12C52 8 46 2 44-4C54-6 64-7 72-7L84-11Z';
          for (final (dx, dy, way) in [(-4.0, 3.0, 0x55000000)]) {
            place(dx, dy, 1, () => shape(way, body));
          }
          shape(_ink, body);
          for (int i = 0; i < 9; i++) {
            place(36.0 - i * 9, -30 + (i % 3) * 5, 1, () => brushed('M0 0C-8-6-18-8-28-4', 5, i.isEven ? _ink : 0xff4a4a58, seed: i));
          }
          for (int i = 0; i < 5; i++) {
            place(-60.0 - i * 5, -24, 1, () => brushed('M0 0C-14-10-24-14-40-${12 + i * 3}', 5, _ink, seed: i));
          }
          shape(0xffe8323a, 'M52-27L63-24L56-21Z');
          line(62, -13, 80, -14, 0xffcdcbd0, 1.4);
        }, turn: -.06 + .07 * run, r: 122);
        still(3, () => _blots(x - 90 * fit, 100, 26, 90, _thin(_ink, .8), 8));
      case 'bone-garden':
        still(1, () {
          _paper(0xff141217, 0xff2a1a20, 17);
          glow(x, 80, 150, 0x66a01828);
          for (int i = 0; i < end / 24; i++) {
            final u = end * _strewn(i, 3), h = 34 + 50 * _strewn(i, 4);
            if ((u - x).abs() < 44) continue;
            brushed('M$u 156C${u + 6} ${140 - h * .4} $u ${150 - h * .7} ${u + 8 * (_strewn(i, 5) - .5)} ${150 - h}', 2.4, 0xff2f4a3a, by: const [1, 1, .8]);
            _spiderLily(u, 150 - h, .5 + .3 * _strewn(i, 6), _mix(0xff7a1020, 0xffe02a3a, _strewn(i, 7)), 0xffff8a8a, _strewn(i, 8) - .5);
          }
        });
        stand(2, x, 78, 1.34, () {
          brushed('M-54 40C-20 30 20 30 54 40', 6, 0xff1c1418);
          _skull(0xfff2ead8, 0xff141014);
          brushed('M8-44C4-34 12-28 6-18', 1.6, 0xff6a5a50, by: const [1, .6, 1, .4]);
          disc(16, 1, 3, 0xffe02a3a);
          disc(-16, 1, 3, 0xffe02a3a);
        });
        for (final (i, (u, v, s)) in const [(-70.0, 96.0, 1.1), (66.0, 104.0, 1.0), (-34.0, 122.0, .9), (34.0, 126.0, .86)].indexed) {
          c.save();
          c.translate(x + u, v);
          c.rotate(.07 * sin(phase + i * 1.4));
          still(3 + i, () {
            line(0, 0, 0, 60, 0xff2f4a3a, 2.4);
            _spiderLily(0, 0, s, 0xffe8303f, 0xffffa4a0, 0);
          }, at: const Rect.fromLTRB(-52, -52, 52, 62));
          c.restore();
        }
      case 'wanderer':
        still(1, () {
          _paper(0xffeceae6, 0xffb9bfca, 19);
          disc(x + 60 * fit, 50, 32, 0x99ffffff);
          for (int i = 0; i < end / 110; i++) {
            _peakWash(end * _strewn(i, 4), 134, 80, 34 + 54 * _strewn(i, 6), 0xff66708a, i);
          }
          _mist(126, 22, 0xccf4f4f6);
          land_(134, 6, 2, 0xfff6f6f8);
          for (int i = 0; i < 9; i++) {
            oval(x - 40 - i * 26, 142 + (i.isEven ? 1.5 : -1.5), 4.6, 1.8, 0xff9aa4b8);
          }
          for (final u in [.06, .94]) {
            _trunk([end * u, 160, end * u + 6, 96, end * u - 8, 50, end * u + 4, -8], 15, 8, _ink, 0xff4a4a56, 4);
            _twig(end * u, 70, -.8, 30, 4, _ink, 7);
            _twig(end * u - 4, 44, -2.4, 28, 4, _ink, 9);
          }
        });
        final wind = Path()..moveTo(x + 2, 70);
        final edge = <Offset>[];
        for (int i = 0; i <= 16; i++) {
          final t = i / 16, u = x + 2 - 96 * t, v = 70 + 10 * t + 9 * t * sin(phase * 2 - t * 6);
          wind.lineTo(u, v);
          edge.add(Offset(u, v + 9 + 4 * t));
        }
        for (final p in edge.reversed) {
          wind.lineTo(p.dx, p.dy);
        }
        c.drawPath(wind..close(), pen(0xffd8302f));
        stand(2, x + 8, 94, 1.02, () {
          line(-40, 6, 38, -26, 0xff0c0c12, 5);
          line(28, -22, 46, -29, 0xffa8242a, 5);
          shape(0xff24242e, 'M-14-26C-26-4-28 20-30 44H-14L-10 30L2 44H22C24 20 22-6 14-26Z');
          shape(0xff3a3a48, 'M-2-24C-8 0-8 22-4 38L2 44H22C24 20 22-6 14-26Z');
          shape(0xffd8302f, 'M-14-26C-4-18 8-18 16-26L14-32H-12Z');
          shape(0xffb89a62, 'M-36-28C-20-36-6-46 0-52C8-46 22-36 38-28C16-20-14-20-36-28Z');
          shape(0xff8a6e3e, 'M0-52C8-46 22-36 38-28C26-24 14-22 4-22Z');
          for (int i = 0; i < 5; i++) {
            line(0, -52, -24.0 + i * 12, -25, 0x55402c10, .9);
          }
        });
        falling((end / 16).round(), 0xffffffff, size: 1.8);
      case 'ink-octopus':
        still(1, () {
          _paper(0xffe9eef0, 0xffb4c8d2, 21);
          for (int i = 0; i < 9; i++) {
            final a = i * .7;
            disc(x + cos(a) * 90 * fit, 74 + sin(a) * 30, 30 + 18 * _strewn(i, 2), 0x1417161c);
          }
          _blots(x, 70, 60, 220 * fit, 0x8817161c, 3);
        });
        for (int i = 0; i < 8; i++) {
          final side = i < 4 ? -1.0 : 1.0, k = (i % 4).toDouble();
          final s1 = 7 * sin(phase + i * .8), s2 = 9 * sin(phase + i * .8 + 1);
          final ax = x + side * (8 + k * 5), tx = x + side * (52 + k * 40) + s2, ty = 132 - k * 25 + s1;
          final path = 'M$ax 78C${ax + side * (6 + k * 10)} ${120 - k * 6} ${tx - side * 34} ${ty + 24} $tx ${ty}C${tx + side * 14} ${ty - 16} ${tx - side * 4} ${ty - 28} ${tx - side * 12} ${ty - 16}C${tx - side * 16} ${ty - 8} ${tx - side * 6} ${ty - 6} ${tx - side * 5} ${ty - 11}';
          final metric = _live(path);
          _strokeAlong(metric, 16, 2.4, i.isEven ? _ink : 0xff34323f);
          for (int j = 2; j < 11; j++) {
            final at = metric.getTangentForOffset(metric.length * j / 13)!;
            final r = 2.5 * (1 - j / 14);
            final p = at.position + Offset(-at.vector.dy, at.vector.dx) * (side < 0 ? 1 : -1) * r * 1.3;
            disc(p.dx, p.dy, r, 0xffdf8a86);
          }
        }
        stand(2, x, 58 + bob * .5, 1.1, () {
          shape(_ink, 'M0-50C34-50 46-22 32 0C28 10 24 18 22 28H-22C-24 18-28 10-32 0C-46-22-34-50 0-50Z');
          shape(0x333f8ab0, 'M-6-44C-28-42-36-20-26-2C-30-22-20-38-6-44Z');
          twice(() {
            oval(14, 10, 8, 7, 0xfff4e8c8);
            box(8, 8.6, 12, 3, _ink);
          });
          for (final (u, v, r) in [(-10.0, -30.0, 3.0), (6.0, -36.0, 2.2), (14.0, -20.0, 3.4), (-4.0, -14.0, 2.0)]) {
            disc(u, v, r, 0xff4a4858);
          }
        });
      default:
        return false;
    }
    return true;
  }

  /// [_shapeOf] for a line that changes every frame, which isn't worth keeping.
  PathMetric _live(String text) {
    final n = RegExp(r'-?\d+(?:\.\d+)?(?:e-?\d+)?').allMatches(text).map((m) => double.parse(m[0]!)).toList();
    final path = Path()..moveTo(n[0], n[1]);
    for (int i = 2; i + 5 < n.length; i += 6) {
      path.cubicTo(n[i], n[i + 1], n[i + 2], n[i + 3], n[i + 4], n[i + 5]);
    }
    return path.computeMetrics().first;
  }

  /// A band along [metric], from [w1] to [w2] wide.
  void _strokeAlong(PathMetric metric, double w1, double w2, int color) {
    final left = <Offset>[], right = <Offset>[];
    for (int i = 0; i <= 26; i++) {
      final at = metric.getTangentForOffset(metric.length * i / 26)!;
      final across = Offset(-at.vector.dy, at.vector.dx) * (w1 + (w2 - w1) * i / 26) * .5;
      left.add(at.position + across);
      right.add(at.position - across);
    }
    c.drawPath(Path()..addPolygon([...left, ...right.reversed], true), pen(color));
  }
}
