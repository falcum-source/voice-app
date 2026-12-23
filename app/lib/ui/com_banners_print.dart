part of 'card_styles.dart';

/// Banners like old woodblock prints: flat colours with a dark line round them.
extension _PrintBanners on _BannerArt {
  static const _key = 0xff13222e;

  void cut(int fill, String text, [double w = 1.3, int edge = _key]) {
    shape(fill, text);
    c.drawPath(_shapeOf(text), pen(edge, w));
  }

  void _printSky(List<int> colors, int seed, {int? cloud}) {
    _wash(colors);
    final speck = Path();
    for (int i = 0; i < end; i++) {
      speck.addRect(Rect.fromLTWH(end * _strewn(i, 1), 150 * _strewn(i, 4), .8 + 1.6 * _strewn(i, 2), .7));
    }
    c.drawPath(speck, pen(0x22603818));
    if (cloud == null) return;
    for (int i = 0; i < end / 90; i++) {
      final u = end * _strewn(i, seed), v = 10 + 90 * _strewn(i, seed + 1), w = 60 + 90 * _strewn(i, seed + 2);
      for (final (dx, dy, k) in [(0.0, 0.0, 1.0), (w * .22, 7.0, .76), (-w * .14, 14.0, .6)]) {
        round(u + dx, v + dy, w * k, 7, 3.5, cloud);
      }
    }
  }

  /// Water in rows of flat waves.
  void _printSea(double y, int a, int b, int line) {
    for (int i = 0; i * 12 < 150 - y; i++) {
      final wave = swell(y + i * 12, phase + i * 1.9, 3.6);
      c.drawPath(wave, pen(i.isEven ? a : b));
      c.drawPath(wave, pen(line, 1.1));
    }
  }

  void _maple(int color, int vein) {
    for (int i = 0; i < 7; i++) {
      final a = -2.1 + i * .7, l = const [16.0, 26.0, 32.0, 36.0, 32.0, 26.0, 16.0][i];
      c.save();
      c.rotate(a);
      shape(color, 'M-6 2L-7-${l * .5}L-4-${l * .56}L0-${l}L4-${l * .56}L7-${l * .5}L6 2Z');
      line(0, 0, 0, -l * .8, vein, .8);
      c.restore();
    }
    line(0, 0, 0, 18, color, 1.8);
  }

  void _farCrane(int body, int dark) {
    c.save();
    c.translate(2, -2);
    _wing(-2.3, 1.2, 7, 40, 6, body, dark, _key);
    c.restore();
    cut(body, 'M18 3C8-6-10-6-18 1C-8 9 8 10 18 3Z', 1);
    line(16, 4, 42, 10, _key, 1.4);
    line(-16, 1, -40, -7, _key, 3.4);
    line(-16, 1, -40, -7, body, 1.6);
    disc(-41, -7.4, 2.8, body);
    disc(-41, -9, 1.7, 0xffd23a2c);
    line(-43, -7, -52, -4.6, 0xff8a7a4a, 1.6);
  }

  void _parasol(int a, int b) {
    line(0, -30, 0, 14, _key, 2);
    cut(a, 'M-34-24C-26-42-10-50 0-51C10-50 26-42 34-24C22-20-22-20-34-24Z');
    shape(b, 'M-20-22C-16-38-6-48 0-51C6-48 16-38 20-22C10-20-10-20-20-22Z');
    for (final u in [-20.0, -7.0, 7.0, 20.0]) {
      c.drawPath(_shapeOf('M0-51C${u * .6}-46 ${u * .9}-36 $u-22'), pen(_key, .9));
    }
  }

  bool drawPrint(String id) {
    final x = mid, bob = 3 * sin(phase);
    switch (id) {
      case 'red-fan':
        still(1, () {
          _printSky([0xff1f4a4a, 0xff2f6a62], 3);
          // Scales of the sea, all over.
          for (int j = 0; j < 8; j++) {
            for (double u = (j.isEven ? 0 : 20); u < end + 40; u += 40) {
              for (int k = 0; k < 3; k++) {
                disc(u, 16.0 + j * 20, 20 - k * 6, k.isEven ? 0xff2b6058 : 0xffe4cf9c);
                disc(u, 16.0 + j * 20, 18.6 - k * 6, 0xff2b6058);
              }
            }
          }
          for (int i = 0; i < end / 180; i++) {
            _curlCloud(end * _strewn(i, 3), 24 + 104 * _strewn(i, 4), .9 + .4 * _strewn(i, 5), 0xfff0dcae, 0xffb8863a);
          }
        });
        for (final (i, (u, v, s, a, turn)) in const [(-96.0, 128.0, .86, 0xffe8b84a, -.3), (100.0, 124.0, .8, 0xff3f6aa8, .34), (0.0, 128.0, 1.24, 0xffd23a2c, 0.0)].indexed) {
          stand(2 + i, x + u * fit * 1.1, v + bob * (i == 2 ? 1 : -.6), s, () {
            final leaf = Path()
              ..addArc(const Rect.fromLTRB(-84, -84, 84, 84), -pi * .92, pi * .84)
              ..arcTo(const Rect.fromLTRB(-30, -30, 30, 30), -pi * .08, -pi * .84, false)
              ..close();
            c.drawPath(leaf, pen(a));
            c.save();
            c.clipPath(leaf);
            if (i == 2) {
              disc(8, -58, 16, 0xfff6e2b0);
              for (final (u, v) in [(-40.0, -44.0), (44.0, -36.0), (-8.0, -34.0)]) {
                _curlCloud(u, v, .56, 0xfff6e2b0, 0xffa82a20);
              }
            } else {
              for (int j = 0; j < 7; j++) {
                _bloom(-60.0 + 20 * j, -50 + 16.0 * (j % 3) - 8, 9, 0xfffbf0dc, 0xffd23a2c, j * .4);
              }
            }
            c.restore();
            for (int j = 0; j <= 14; j++) {
              final way = Offset.fromDirection(-pi * .92 + pi * .84 * j / 14);
              line(way.dx * 30, way.dy * 30, way.dx * 84, way.dy * 84, 0x55000000, 1);
              line(way.dx * 4, way.dy * 4, way.dx * 31, way.dy * 31, 0xff2a1a14, 2);
            }
            c.drawPath(leaf, pen(_key, 1.6));
            disc(0, 0, 3.4, 0xffe8b84a);
          }, turn: turn + .03 * sin(phase + i), r: 90);
        }
      case 'thousand-cranes':
        still(1, () {
          _printSky([0xffe8bc6a, 0xfff4dca6, 0xfff9ecca], 5);
          disc(x + 10, 80, 58, 0xffd23a2c);
          for (int i = 0; i < end / 100; i++) {
            _curlCloud(end * (i + .5 * _strewn(i, 2)) / (end / 100), 136 + 10 * _strewn(i, 3), 1.2, 0xfffdf4de, 0xffc08a3a);
          }
          _printSea(200, 0, 0, 0);
        });
        for (int i = 0; i < 9 * fit + 3; i++) {
          final t = ((i * .618) % 1), s = .5 + .5 * _strewn(i, 3);
          final u = narrow ? end * (.3 + .66 * t) : end * (.04 + .93 * t), v = 24 + 92 * _strewn(i, 4);
          place(u + 12 * sin(phase + i), v + 5 * cos(phase + i), s, () => still(2, () => _farCrane(0xfffefaf0, _key), at: const Rect.fromLTRB(-56, -46, 46, 16)), turn: .1 * sin(phase + i * 2));
        }
      case 'snow-bridge':
        still(1, () {
          _printSky([0xff24405e, 0xff5a7c98, 0xffa8bccb], 7);
          for (int i = 0; i < 3; i++) {
            land_(92.0 + i * 12, 14, i * 2.2, const [0xff8fa6b8, 0xffb8cad6, 0xffdfe8ee][i]);
          }
          _printSea(200, 0, 0, 0);
          box(0, 122, end, 30, 0xff2f5478);
          for (int i = 0; i < end / 14; i++) {
            final u = end * _strewn(i, 3), v = 126 + 22 * _strewn(i, 4);
            line(u, v, u + 16, v, 0x88a8c4d8, 1.2);
          }
          bothEnds(() {
            _trunk([30, 160, 36, 100, 22, 60, 34, 6], 16, 8, 0xff2a2028, 0xff4a3a40, 3);
            for (final (u, v, w) in [(34.0, 24.0, 58.0), (24.0, 56.0, 74.0), (40.0, 88.0, 60.0)]) {
              cut(0xff1f4440, 'M${u - w} ${v + 8}C${u - w * .6} ${v - 12} ${u + w * .6} ${v - 12} ${u + w} ${v + 8}C${u + w * .4} ${v + 14} ${u - w * .4} ${v + 14} ${u - w} ${v + 8}Z');
              shape(0xfff6f9fb, 'M${u - w} ${v + 5}C${u - w * .6} ${v - 13} ${u + w * .6} ${v - 13} ${u + w} ${v + 5}C${u + w * .5} ${v - 1} ${u - w * .5} ${v + 4} ${u - w} ${v + 5}Z');
            }
          });
          place(x, 98, narrow ? .92 : 1.2, () {
            const deck = 'M-104 34C-60-24 60-24 104 34L92 38C54-8-54-8-92 38Z';
            for (final u in [-58.0, -22.0, 22.0, 58.0]) {
              box(u - 3, 0, 6, 46, 0xff8a1f1c);
            }
            cut(0xffc8322a, deck);
            for (int i = -4; i <= 4; i++) {
              final u = i * 22.0, v = -10 + u * u * .0036;
              box(u - 2, v - 22, 4, 22, 0xffc8322a);
              disc(u, v - 23, 3.2, 0xfff6f9fb);
            }
            c.drawPath(_shapeOf('M-96 8C-54-42 54-42 96 8'), pen(_key, 5));
            c.drawPath(_shapeOf('M-96 8C-54-42 54-42 96 8'), pen(0xffc8322a, 3.4));
            c.drawPath(_shapeOf('M-96 5C-54-45 54-45 96 5'), pen(0xfff6f9fb, 2.6));
            shape(0xfff6f9fb, 'M-104 33C-60-26 60-26 104 33C58-16-58-16-104 33Z');
          });
        });
        stand(2, x + 12 + 5 * sin(phase), 68 + (narrow ? 10 : 0), .94, () {
          cut(0xff3a4a8a, 'M-8-18C-14 0-16 14-16 26H14C14 12 12-4 8-18Z');
          shape(0xffe8b84a, 'M-13-2H11L12 6H-15Z');
          disc(0, -22, 6, 0xffefd4b0);
          shape(_key, 'M-7-22C-8-32 8-32 7-22C2-27-4-26-7-22Z');
          place(4, -10, .84, () => _parasol(0xffd23a2c, 0xffe86a4a), turn: .1);
          c.drawPath(_shapeOf('M-24-34C-10-52 16-54 30-34C14-42-8-42-24-34Z'), pen(0xfff6f9fb));
        });
        falling((end / 11).round(), 0xffffffff, size: 2);
      case 'koi-leap':
        still(1, () {
          _printSky([0xff153a4c, 0xff2a6a7a], 9);
          for (int i = 0; i < end / 7; i++) {
            final u = end * _strewn(i, 2), h = 40 + 110 * _strewn(i, 3), v = 150 * _strewn(i, 5) - 30;
            round(u, v, 2 + 4 * _strewn(i, 4), h, 2, i % 3 == 0 ? 0xffd6e8e4 : i % 3 == 1 ? 0xff5fa2ac : 0xff1f5060);
          }
          bothEnds(() {
            cut(0xff27333a, 'M-4-6H${end * .13}L${end * .1} 26L${end * .15} 60L${end * .1} 100L${end * .14} 156H-4Z');
            shape(0xff3f525a, 'M-4-6H${end * .06}L${end * .04} 40L${end * .08} 80L${end * .05} 156H-4Z');
          });
        });
        for (int i = 0; i < end / 40; i++) {
          final t = (time * 3 + _strewn(i, 7)) % 1;
          round(end * _strewn(i, 8), -40 + 200 * t, 3, 30, 1.5, 0x99f2fbf8);
        }
        stand(2, x, 74 + bob * 1.4, 1.16, () {
          const way = 'M-20 58C-46 24-40-22 6-34C22-38 36-34 46-26';
          for (final (w, color) in [(40.0, _key), (36.0, 0xfff4502a)]) {
            brushed('M-20 54C-30 62-44 62-54 70M-18 54C-12 64-14 70-20 80', w * .5, color, by: const [.3, .7, 1, .3]);
            brushed('M-32 8C-52 8-62 18-64 32M-12-24C-14-44-2-56 12-60', w * .5, color, by: const [.4, 1, .7, .2]);
            brushed(way, w, color, by: const [.2, .6, .9, 1, .9, .5], seed: 3);
          }
          c.save();
          c.clipPath(_shapeOf('M-100-100H100V100H-100Z'));
          brushed('M-16 50C-36 22-30-14 8-25', 12, 0xfffdf0d8, by: const [.2, .8, 1, .7]);
          c.restore();
          for (int i = 0; i < 7; i++) {
            final a = i / 7;
            arc(-36 + 26 * a * a, 26 - 54 * a, 7, pi * .9, pi * .9, _thin(_key, .8), 1.1);
            arc(-26 + 26 * a * a, 24 - 48 * a, 7, pi * .9, pi * .9, _thin(_key, .8), 1.1);
          }
          disc(34, -33, 4.4, 0xfffdf0d8);
          disc(35, -33, 2.4, _key);
          c.drawPath(_shapeOf('M46-24C56-24 58-34 66-32M42-19C50-14 56-18 62-12'), pen(0xfffdf0d8, 1.8));
        }, turn: .05 * sin(phase), r: 90);
        c.save();
        c.translate(0, 1.5 * sin(phase * 2));
        still(3, () {
          for (int i = 0; i < end / 50 + 1; i++) {
            _curlCloud(i * 50.0 + 10, 142 - 10 * _strewn(i, 3), 1.05 + .3 * _strewn(i, 4), 0xffeaf6f2, 0xff2a6a7a);
          }
        });
        c.restore();
      case 'fox-wedding':
        still(1, () {
          _printSky([0xff2a2350, 0xff8a4a6a, 0xfff0a060], 11);
          disc(x + 130 * fit, 78, 26, 0xfffce0a0);
          land_(104, 14, 1, 0xff5a3458);
          land_(120, 10, 3, 0xff3a2240);
        });
        final n = narrow ? 4 : 9;
        for (int i = 0; i < n; i++) {
          final u = end * (narrow ? .3 : .1) + i * (narrow ? 58 : end * .1), hop = 2.4 * sin(phase * 2 + i * 1.3);
          final y = 114 + _land(u, 9, 3) + hop.abs(), bride = i == (narrow ? 2 : 5);
          glow(u + 24, y - 34, 26, 0x88ffc86a);
          place(u, y, bride ? 1.16 : 1, () => still(bride ? 3 : 4 + i % 2, () {
            cut(0xfff8e8d0, 'M-12 6C-30 6-38-10-32-24C-26-14-18-8-8-10Z', 1);
            cut(bride ? 0xfffbf6ee : const [0xff3f5a9a, 0xff8a3248][i % 2], 'M-9-26C-14-6-16 8-18 24H16C15 8 12-8 7-26Z', 1.1);
            shape(0xffe8b84a, 'M-13-6H11L12 0H-14Z');
            cut(0xfff0913a, 'M-9-28L-10-46L-3-39C1-40 5-39 7-37L14-45L13-33L24-24C18-19 4-18-4-22Z', 1.1);
            shape(0xfffff4e2, 'M4-23L24-24C18-19 6-18 0-21Z');
            line(8, -30, 13, -29, _key, 1.6);
            if (bride) cut(0xfffbf6ee, 'M-14-30C-14-52 10-56 18-40C8-42 0-38-2-30Z', 1.1);
            line(10, -12, 24, -44, 0xff4a2c20, 1.8);
            cut(0xffffd87a, 'M17-42C17-48 31-48 31-42V-30C31-24 17-24 17-30Z', 1);
            line(17, -38, 31, -38, 0x88c8402a, 1);
            line(17, -33, 31, -33, 0x88c8402a, 1);
          }, at: const Rect.fromLTRB(-40, -60, 36, 28)));
        }
        still(2, () => land_(138, 7, 5, 0xff20142c));
        final rain = Path();
        for (int i = 0; i < end / 12; i++) {
          final t = (time * 3 + _strewn(i, 3)) % 1, u = end * _strewn(i, 4), v = -20 + 190 * t;
          rain
            ..moveTo(u, v)
            ..lineTo(u - 4, v + 18);
        }
        c.drawPath(rain, pen(0x77ffe8c0, 1));
      case 'thunder-drum':
        final flash = pow(.5 + .5 * sin(phase * 2), 8).toDouble();
        still(1, () {
          _printSky([0xff1c2030, 0xff3a4058, 0xff6a6a7c], 13);
          for (int i = 0; i < end / 60; i++) {
            _curlCloud(end * _strewn(i, 2), 14 + 40 * _strewn(i, 3), 1.2 + .5 * _strewn(i, 4), 0xff4a5068, 0xffc8a050);
          }
        });
        for (final (u, v, h, l) in [(-190.0, 30.0, 104.0, -30.0), (178.0, 20.0, 116.0, 26.0)]) {
          c.drawPath(_bolt(x + u * fit, v, h, l), pen(_mix(0xffe8b84a, 0xfffffbe0, flash)));
          c.drawPath(_bolt(x + u * fit, v, h, l), pen(_key, 1.4));
        }
        for (int i = 0; i < 7; i++) {
          final a = -pi * .96 + pi * .92 * i / 6, r = narrow ? 78.0 : 104.0;
          c.save();
          c.translate(x + cos(a) * r, 112 + sin(a) * 92);
          c.rotate(a + pi / 2);
          still(2, () {
            cut(0xffb82a22, 'M-22-7C-26-16 26-16 22-7V9C26 18-26 18-22 9Z');
            c.drawOval(const Rect.fromLTRB(-20, -10, 20, 14), pen(0xfff8ecd0));
            c.drawOval(const Rect.fromLTRB(-20, -10, 20, 14), pen(_key, 1.3));
            ring(3, (_) => shape(0xffb82a22, 'M0-1C6-2 8-8 3-9C-4-9-6-3-2 0Z'));
          }, at: const Rect.fromLTRB(-28, -20, 28, 22));
          c.restore();
        }
        stand(3, x, 90 + bob, 1.06, () {
          shape(0xffe8b84a, 'M-52 20C-60-4-44-10-46-28C-34-22-32-10-30-2C-28-24-10-30-12-52C6-40 6-26 6-16C12-26 22-30 20-44C36-30 34-14 32-4C38-8 40-16 38-24C54-10 56 6 50 20Z');
          c.drawPath(_shapeOf('M-52 20C-60-4-44-10-46-28C-34-22-32-10-30-2C-28-24-10-30-12-52C6-40 6-26 6-16C12-26 22-30 20-44C36-30 34-14 32-4C38-8 40-16 38-24C54-10 56 6 50 20Z'), pen(_key, 1.4));
          disc(0, 6, 34, _key);
          disc(0, 6, 31, 0xffb82a22);
          disc(0, 6, 25, 0xfff8ecd0);
          disc(0, 6, 25, _key, 1.4);
          place(0, 6, 2.1, () => ring(3, (_) => shape(0xff1c2030, 'M0-1C6-2 8-8 3-9C-4-9-6-3-2 0Z')));
          ring(16, (_) => disc(0, -28, 1.6, 0xffe8b84a));
        }, r: 74);
        still(4, () {
          for (int i = 0; i < end / 66 + 1; i++) {
            _curlCloud(i * 66.0, 146, 1.2, 0xfff0e4c8, 0xffb8863a);
          }
        });
      case 'maple-boat':
        still(1, () {
          _printSky([0xfff0d8a4, 0xfff6e6c4], 15, cloud: 0x88e0b878);
          land_(66, 20, 1, 0xffd8a45a);
          land_(78, 14, 4, 0xffb8623a);
          for (int i = 0; i < end / 13; i++) {
            final u = end * _strewn(i, 2), v = 76 + _land(u, 14, 4);
            disc(u, v - 4, 7 + 6 * _strewn(i, 3), const [0xffd23a2c, 0xffe8703a, 0xffc04028, 0xfff0a040][i % 4]);
          }
        });
        _printSea(98, 0xff3f7a94, 0xff2f6480, 0xffcfe4e2);
        stand(2, x + 8 * sin(phase), 108 + 2 * sin(phase + 1), 1.24, () {
          cut(0xffb07a44, 'M-72-10C-40 8 30 10 78-16C66 14-50 18-72-10Z');
          line(-60, -3, 66, -5, 0xff6a4424, 1.4);
          cut(0xff7a2a3a, 'M-10-34C-18-20-22-8-24 0H22C20-12 14-24 8-34Z');
          shape(0xfff0dcae, 'M-6-34L0-22L6-34Z');
          disc(0, -40, 7, 0xffefd4b0);
          shape(_key, 'M-8-40C-10-52 10-52 8-40C4-45-4-46-8-40Z');
          place(12, -22, 1, () => _parasol(0xffe8b84a, 0xfff6d88a), turn: .14);
          line(-50, -46, -34, 20, 0xff6a4424, 2);
          cut(0xff2f4a6a, 'M-52-26C-58-12-58-6-58-2H-40C-40-12-42-20-44-26Z');
          disc(-48, -32, 6, 0xffefd4b0);
          shape(0xffd8b878, 'M-62-32L-48-42L-34-32Z');
        }, turn: .03 * sin(phase), r: 86);
        for (int i = 0; i < end / 34; i++) {
          final t = (time + _strewn(i, 3)) % 1;
          place(end * _strewn(i, 4) + 16 * sin(phase + i * 2), -14 + 176 * t, .2 + .22 * _strewn(i, 5), () => still(3 + i % 2, () => _maple(const [0xffd23a2c, 0xfff0883a][i % 2], 0x55401008), at: const Rect.fromLTRB(-38, -40, 38, 22)), turn: phase * (i.isEven ? 1 : -1) + i);
        }
      case 'iris-marsh':
        still(1, () {
          _wash([0xffd8a93f, 0xffeccb6c, 0xffd8a93f], across: true);
          for (int i = 0; i * 34 < end; i++) {
            for (int j = 0; j < 5; j++) {
              box(i * 34.0, j * 34.0, 33.2, 33.2, _thin(_strewn(i, j) > .5 ? 0xffffffff : 0xff7a4a10, .05 + .07 * _strewn(i, j + 9)));
            }
          }
          line(0, 0, end, 0, 0xff8a5a1a, 2);
        });
        final n = (end / 30).round();
        for (int i = 0; i < n; i++) {
          final u = end * (i + .5 * _strewn(i, 2)) / n, h = 52 + 50 * _strewn(i, 3) - 16 * cos(u / end * 9);
          c.save();
          c.translate(u, 156);
          c.skew(.05 * sin(phase + i * .7), 0);
          still(2 + i % 6, () {
            final k = i % 6;
            for (int j = 0; j < 5; j++) {
              place(-14.0 + j * 7, 0, 1, () => _blade(0, 0, 66 + 34 * _strewn(j, k), 22 * (_strewn(j, k + 7) - .5), 4, _mix(0xff2f6a4a, 0xff5a9a5a, _strewn(j, k + 3))));
            }
          }, at: const Rect.fromLTRB(-46, -104, 46, 0));
          line(0, 0, 0, -h, 0xff2f6a4a, 3);
          c.translate(0, -h);
          still(10 + i % 2, () {
            final a = i.isEven ? 0xff2c3f9a : 0xff4a3aa4, b = i.isEven ? 0xff4a66c8 : 0xff7a62d0;
            cut(b, 'M0-2C-14-12-12-34 0-36C12-34 14-12 0-2Z', .9);
            cut(b, 'M-2-4C-22-4-30-20-24-30C-12-28-6-16-2-4Z', .9);
            cut(b, 'M2-4C22-4 30-20 24-30C12-28 6-16 2-4Z', .9);
            cut(a, 'M0-4C-14 0-32 0-34 14C-24 24-8 14 0-4Z', .9);
            cut(a, 'M0-4C14 0 32 0 34 14C24 24 8 14 0-4Z', .9);
            cut(a, 'M0-4C-10 6-10 24 0 28C10 24 10 6 0-4Z', .9);
            shape(0xffffe08a, 'M-2 0L0 18L2 0ZM-6 0L-22 10L-4 3ZM6 0L22 10L4 3Z');
          }, at: const Rect.fromLTRB(-36, -40, 36, 30));
          c.restore();
        }
      case 'owl-moon':
        still(1, () {
          _printSky([0xff10263e, 0xff24506a, 0xff4a7c8a], 17, cloud: 0x33a8d0d0);
          disc(x + 34, 68, 56, 0xfff8e8b8);
          disc(x + 34, 68, 56, _key, 1.4);
          brushed('M${x - 210} 138C${x - 110} 118 ${x - 30} 132 ${x + 60} 118C${x + 130} 108 ${x + 190} 118 ${x + 260} 92', 20, 0xff3a2820, by: const [1, .9, .7, .6, .3]);
          for (final (u, v) in [(-170.0, 118.0), (-120.0, 104.0), (92.0, 98.0), (150.0, 100.0), (206.0, 88.0), (-70.0, 138.0), (40.0, 140.0)]) {
            place(x + u, v, 1, () {
              for (int i = 0; i < 17; i++) {
                final a = -pi + pi * i / 16;
                line(0, 8, cos(a) * 28, 8 + sin(a) * 26, i.isEven ? 0xff1c5a4a : 0xff2f7a5e, 2.2);
              }
              disc(0, 8, 3, 0xff3a2820);
            });
          }
        });
        stand(2, x - 4, 70 + bob * .3, 1.12, () {
          cut(0xff8a5a34, 'M0-56C34-56 40-24 36 8C32 36 18 50 0 52C-18 50-32 36-36 8C-40-24-34-56 0-56Z');
          shape(0xfff2dcb0, 'M0-14C20-14 24 8 20 26C14 42 6 48 0 48C-6 48-14 42-20 26C-24 8-20-14 0-14Z');
          for (int j = 0; j < 5; j++) {
            for (int i = -2; i <= 2; i++) {
              if ((i * 9).abs() > 20 - j * 2) continue;
              c.drawPath(_shapeOf('M${i * 9 - 4.5 + (j.isOdd ? 4 : 0)} ${-2 + j * 9}C${i * 9 - 2 + (j.isOdd ? 4 : 0)} ${4 + j * 9} ${i * 9 + 2 + (j.isOdd ? 4 : 0)} ${4 + j * 9} ${i * 9 + 4.5 + (j.isOdd ? 4 : 0)} ${-2 + j * 9}'), pen(0xff8a5a34, 1.4));
            }
          }
          twice(() {
            cut(0xff6a4024, 'M34-14C44 6 38 34 22 46C24 24 24 6 34-14Z');
            shape(0xff6a4024, 'M6-50C16-54 28-62 34-72C38-54 30-44 18-42Z');
            disc(14, -28, 15, 0xfff2dcb0);
            disc(14, -28, 15, _key, 1.2);
            disc(13, -28, 9.6, 0xfff0a82a);
            disc(12.4, -28, 5.4, _key);
            disc(10, -30.6, 1.8, 0xffffffff);
            line(7, 50, 7, 58, 0xfff0a82a, 4);
            line(14, 48, 14, 57, 0xfff0a82a, 4);
          });
          cut(0xffe8a03a, 'M-5-22L0-10L5-22Z', 1);
        }, r: 80);
        stars((end / 22).round(), 0xccfdf2cc);
      case 'tiger-grass':
        still(1, () {
          _printSky([0xff28402f, 0xff6a8a4a, 0xffd8c878], 19);
          for (int i = 0; i < end / 6; i++) {
            _blade(end * _strewn(i, 2), 156, 70 + 80 * _strewn(i, 3), 40 * (_strewn(i, 4) - .5), 3.4, _mix(0xff3f6a3a, 0xff8aa04a, _strewn(i, 5)));
          }
        });
        stand(2, x, 82 + bob * .5, 1.32, () {
          twice(() {
            cut(0xfff0903a, 'M14-34C20-52 42-50 40-30C38-22 32-20 28-18Z');
            shape(_key, 'M22-34C26-44 36-42 35-32C33-26 29-26 27-25Z');
          });
          cut(0xfff0903a, 'M0-44C34-44 48-20 46 4C46 28 26 44 0 46C-26 44-46 28-46 4C-48-20-34-44 0-44Z');
          twice(() {
            shape(0xfffdf0d8, 'M46 0C48 24 28 42 6 45C16 32 30 26 46 0Z');
            shape(0xfffdf0d8, 'M8-24C20-32 32-26 32-18C24-14 14-16 8-24Z');
            for (final stripe in ['M4-43C10-40 12-32 8-28C6-34 4-38 0-40Z', 'M20-41C22-34 22-30 18-26C18-32 16-38 12-42Z', 'M46-6C38-10 32-10 28-6C34-4 40-2 46 2Z', 'M45 12C36 8 30 8 26 12C32 14 38 16 43 20Z', 'M36 30C30 24 26 22 20 24C24 28 28 32 30 36Z']) {
              shape(_key, stripe);
            }
            shape(0xffffd23a, 'M9-10C14-20 28-20 32-10C26-4 14-3 9-10Z');
            c.drawPath(_shapeOf('M9-10C14-20 28-20 32-10C26-4 14-3 9-10Z'), pen(_key, 2));
            disc(19, -11, 3.4, _key);
            cut(0xfffdf0d8, 'M0 12C10 6 24 14 20 24C14 32 4 30 0 24Z', 1.1);
            shape(0xfffdf0d8, 'M6 26L10 38L13 27Z');
            for (int i = 0; i < 3; i++) {
              line(16, 18.0 + i * 3, 56, 10.0 + i * 9, 0xfffdf0d8, 1);
            }
          });
          shape(0xffa8202a, 'M-8 27C-4 32 4 32 8 27L6 40C2 44-2 44-6 40Z');
          cut(0xffd2584a, 'M-9 4H9C8 12 3 14 0 15C-3 14-8 12-9 4Z', 1.1);
        });
        for (int i = 0; i < end / 13; i++) {
          final u = end * _strewn(i, 6);
          final near = (u - x).abs() < 66;
          _blade(u, 158, (near ? 34 : 50) + 46 * _strewn(i, 7), 30 * (_strewn(i, 8) - .5) + 7 * sin(phase + i), 4.6, _mix(0xff1c3a26, 0xff4a7a3a, _strewn(i, 9)));
        }
      default:
        return false;
    }
    return true;
  }
}
