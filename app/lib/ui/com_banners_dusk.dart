part of 'card_styles.dart';

/// Banners of quiet places as the light goes: flat shapes against the sky.
extension _DuskBanners on _BannerArt {
  /// The lit side of the water below [y]: [art] once more, upside down and faint.
  void _mirror(double y, void Function() art, {double strength = .3}) {
    c.save();
    c.clipRect(Rect.fromLTRB(0, y, end, 152));
    c.saveLayer(Rect.fromLTRB(0, y, end, 152), Paint()..color = Color.fromRGBO(255, 255, 255, strength));
    c.translate(0, y * 2);
    c.scale(1, -1);
    art();
    c.restore();
    c.restore();
  }

  void _carSide(int body, int dark, int glass) {
    shape(body, 'M-46 8C-48-2-42-6-30-8L-16-22C-10-25 14-25 20-22L32-8C44-6 48-2 47 8Z');
    shape(glass, 'M-24-8L-13-19C-10-21-4-21-1-21V-8ZM3-8V-21C8-21 14-21 17-19L27-8Z');
    shape(dark, 'M-47 3H47V8H-47Z');
    for (final u in [-27.0, 27.0]) {
      disc(u, 9, 8.6, 0xff101018);
      disc(u, 9, 4, 0xffc8ccd8);
    }
  }

  void _cat(int color, int eye, {bool sits = true}) {
    if (sits) {
      shape(color, 'M-12 0C-16-14-10-24-8-28C-12-34-12-40-10-48L-3-42H4L11-48C13-40 13-34 9-28C12-22 16-12 13 0Z');
      c.drawPath(_shapeOf('M11-2C26-2 26-16 20-22'), pen(color, 4.4));
      disc(-4, -36, 1.7, eye);
      disc(5, -36, 1.7, eye);
    } else {
      shape(color, 'M-26-10C-22-20 10-20 18-18L22-28L28-23H33L38-29C41-22 40-14 34-10L30-8L28 0H22L20-7H-14L-16 0H-22L-23-7Z');
      c.drawPath(_shapeOf('M-24-12C-38-14-36-30-44-30'), pen(color, 4.4));
      disc(28, -17, 1.5, eye);
      disc(35, -17, 1.5, eye);
    }
  }

  bool drawDusk(String id) {
    final x = mid, bob = 3 * sin(phase);
    switch (id) {
      case 'gas-station':
        still(1, () {
          _wash([0xff1c1c4a, 0xff6a3a7a, 0xffe0705a, 0xffffb86a]);
          for (int i = 0; i < 3; i++) {
            land_(104.0 + i * 6, 14.0 - i * 4, i * 2.0, const [0xff7a3f6a, 0xff54305c, 0xff3a2450][i]);
          }
          box(0, 122, end, 30, 0xff1e1838);
          line(0, 137, end, 137, 0x55ffd8a0, 1.4);
          for (double u = 14; u < end; u += 128) {
            if ((u - x).abs() < 120) continue;
            line(u, 122, u, 36, 0xff1e1838, 2.6);
            line(u - 11, 44, u + 11, 44, 0xff1e1838, 2.2);
          }
          for (final v in [44.0, 47.0]) {
            for (double u = 14; u < end; u += 128) {
              c.drawPath(_shapeOf('M0 0C40 10 88 10 128 0').shift(Offset(u - 9 + (v - 44) * 6, v)), pen(0xaa1e1838, .8));
            }
          }
          glow(x, 84, 150, 0x88ffe0a8);
          place(x, 122, narrow ? .86 : 1, () {
            poly(0x55ffe8b8, [-84, -54, 84, -54, 104, 0, -104, 0]);
            box(-22, -44, 82, 44, 0xffe8dcc8);
            box(-22, -44, 82, 7, 0xffd8483a);
            box(-12, -32, 28, 24, 0xffffe6a0);
            box(22, -32, 30, 24, 0xffffe6a0);
            box(36, -30, 2, 30, 0xff8a6a50);
            for (int i = 0; i < 5; i++) {
              box(-10.0 + i * 5.2, -14, 3.6, 6, const [0xffd8483a, 0xff3f8a7a, 0xffe8a83a][i % 3]);
            }
            box(-88, -62, 176, 11, 0xfff4ece0);
            box(-88, -57, 176, 3, 0xffd8483a);
            for (final u in [-70.0, 70.0]) {
              box(u - 2.5, -52, 5, 52, 0xffc8bca8);
            }
            for (final u in [-56.0, -38.0]) {
              round(u - 6, -28, 12, 28, 2, 0xffd8483a);
              box(u - 4, -24, 8, 7, 0xfffff4d8);
              c.drawPath(_shapeOf('M0 0C7 2 7 14 2 16').shift(Offset(u + 6, -18)), pen(0xff1e1838, 1.6));
            }
          });
        });
        final on = (time * 24).floor() % 17 != 5;
        c.save();
        c.translate(x + (narrow ? 84 : 142), 122);
        still(on ? 2 : 3, () {
          box(-2, -60, 4, 60, 0xff1e1838);
          if (on) glow(0, -80, 60, 0x88ff5f7a);
          round(-25, -98, 50, 36, 6, 0xff2a1c40);
          round(-23, -96, 46, 32, 5, on ? 0xffff6f8a : 0xff7a3a54, 2);
          words('GAS', 0, -80, 18, on ? 0xffffe8c0 : 0xff8a6a6a, spacing: 1);
        }, at: const Rect.fromLTRB(-62, -142, 62, 2));
        c.restore();
        stand(4, x - 10, 126, .86, () => _carSide(0xff3f9a9a, 0xff1f5a64, 0xffb8e8e8));
        stars((end / 26).round(), 0x99fff0e0);
      case 'ferris-wheel':
        still(1, () {
          _wash([0xff161646, 0xff4a2a7a, 0xffc8507a, 0xffff9f6a]);
          _blocksRow(134, 8, 26, 0xff3a1f58, 5, lamp: 0x88ffd8a0);
          for (int i = 0; i < end / 86; i++) {
            final u = i * 86.0 + 24 * _strewn(i, 3);
            if ((u - x).abs() < 66) continue;
            place(u, 138, .8 + .4 * _strewn(i, 4), () {
              final a = const [0xffe8485a, 0xff3f8ad8, 0xffe8a83a][i % 3];
              shape(a, 'M-30-22L0-46L30-22Z');
              for (final v in [-18.0, 2.0]) {
                poly(0xfffff0dc, [0, -46, v, -22, v + 11, -22]);
              }
              for (int j = 0; j < 6; j++) {
                box(-28.0 + j * 9.4, -22, 9.4, 24, j.isEven ? a : 0xfffff0dc);
              }
              shape(0xff2a1440, 'M-8 2L0-20L8 2Z');
              line(0, -46, 0, -56, 0xfffff0dc, 1.4);
              poly(0xffffd84a, [0, -56, 11, -53, 0, -50]);
            });
          }
          box(0, 138, end, 14, 0xff1c1034);
          poly(0xff241440, [x - 6, 66, x + 6, 66, x + 38, 142, x + 27, 142]);
          poly(0xff241440, [x - 6, 66, x + 6, 66, x - 27, 142, x - 38, 142]);
          glow(x, 68, 100, 0x66ffc87a);
        });
        c.save();
        c.translate(x, 68);
        // By as many cabins as there are colours.
        c.rotate(phase / 4);
        still(2, () {
          disc(0, 0, 60, 0xffffd8a0, 2);
          disc(0, 0, 52, 0xaaff8fae, 1.2);
          disc(0, 0, 26, 0xaaff8fae, 1.2);
          ring(12, (i) {
            line(0, 0, 0, -60, 0xccffd8a0, 1);
            line(0, -60, 26, -45, 0x66ffd8a0, .8);
          });
          disc(0, 0, 8, 0xffff5f7a);
        }, at: const Rect.fromLTRB(-64, -64, 64, 64));
        for (int i = 0; i < 24; i++) {
          final p = Offset.fromDirection(i * pi / 12, 60);
          disc(p.dx, p.dy, 2.1, _thin(i.isEven ? 0xffffffd8 : 0xffff9fc0, .5 + .5 * sin(phase * 4 + i * pi / 3)));
        }
        c.restore();
        for (int i = 0; i < 12; i++) {
          final p = Offset(x, 68) + Offset.fromDirection(phase / 4 + i * pi / 6, 60);
          place(p.dx, p.dy, 1, () => still(4 + i % 3, () {
            shape(const [0xffff5f7a, 0xff5ac8e8, 0xffffc84a][i % 3], 'M-8 4H8L6 13H-6Z');
            shape(const [0xffff5f7a, 0xff5ac8e8, 0xffffc84a][i % 3], 'M-9-2C-6-8 6-8 9-2Z');
            line(-6, -2, -6, 5, 0xfffff0dc, 1);
            line(6, -2, 6, 5, 0xfffff0dc, 1);
          }, at: const Rect.fromLTRB(-10, -9, 10, 14)));
        }
        stars((end / 20).round(), 0xaafff0ff);
      case 'drive-in':
        still(1, () {
          _wash([0xff0c1236, 0xff2a2a6a, 0xff8a4a8a, 0xffe8806a]);
          _firs(118, 16, 40, 13, 0xff141a3c, 5);
          box(0, 116, end, 40, 0xff101430);
          glow(x, 62, 170, 0x77d8e8ff);
          poly(0xff101430, [x - 60, 104, x - 50, 104, x - 56, 128, x - 68, 128]);
          poly(0xff101430, [x + 50, 104, x + 60, 104, x + 68, 128, x + 56, 128]);
          round(x - 88, 12, 176, 96, 3, 0xff101430);
          box(x - 83, 17, 166, 86, 0xfff4ecd8);
        });
        c.save();
        c.clipRect(Rect.fromLTWH(x - 83, 17, 166, 86));
        c.translate(x, 60);
        still(2, () {
          _wash([0, 0]);
          box(-90, -50, 180, 100, 0xff2c6a8a);
          disc(48, -14, 22, 0xfff8d88a);
          disc(42, -18, 4, 0xffe0b860);
          disc(55, -8, 5, 0xffe0b860);
          for (int i = 0; i < 18; i++) {
            disc(-84 + 168 * _strewn(i, 2), -44 + 80 * _strewn(i, 3), 1, 0xffffffff);
          }
          oval(0, 62, 110, 26, 0xffb8583a);
          oval(-40, 44, 10, 3, 0xff8a3a28);
          oval(20, 47, 14, 3, 0xff8a3a28);
        }, at: const Rect.fromLTRB(-86, -46, 86, 46));
        place(-20 + 8 * sin(phase), -2 + 6 * cos(phase), .8, () => still(3, () {
          shape(0xffff7a2a, 'M-6 24L0 44L6 24Z');
          shape(0xfff8f0e0, 'M0-40C16-24 14 6 9 24H-9C-14 6-16-24 0-40Z');
          shape(0xffd8483a, 'M0-40C7-33 10-26 11-19H-11C-10-26-7-33 0-40ZM-10 4L-22 26L-9 21ZM10 4L22 26L9 21Z');
          disc(0, -6, 6, 0xff2c6a8a);
          disc(0, -6, 6, 0xffd8483a, 2);
        }, at: const Rect.fromLTRB(-26, -44, 26, 48)), turn: .5);
        c.restore();
        still(4, () {
          final n = (end / 96).ceil();
          for (int i = 0; i < n; i++) {
            final u = 30 + i * 96.0;
            place(u, 140, 1.05, () {
              shape(0xff070a1e, 'M-38 14V-4C-38-10-32-12-28-12L-20-28C-18-31 18-31 20-28L28-12C32-12 38-10 38-4V14Z');
              shape(0xff2a3a6a, 'M-23-13L-16-26H16L23-13Z');
              shape(0x66f4ecd8, 'M-23-13L-16-26H-4L-10-13Z');
              disc(-7, -15, 5, 0xff070a1e);
              disc(8, -15, 5, 0xff070a1e);
              box(-35, -4, 10, 5, 0xffe8405a);
              box(25, -4, 10, 5, 0xffe8405a);
            });
          }
        });
        stars((end / 16).round(), 0xbbf0f0ff);
      case 'harbor-lights':
        void docks() {
          _blocksRow(96, 14, 44, 0xff1c2a56, 9, lamp: 0xffffd88a, wide: 30);
          for (final (u, s, flip) in [(.1, 1.0, 1.0), (.27, .8, 1.0), (.92, 1.0, -1.0)]) {
            place(end * u, 96, s, () {
              c.scale(flip, 1);
              for (final (a, b, d, e) in [(-14.0, 0.0, -10.0, -56.0), (12.0, 0.0, 8.0, -56.0), (-10.0, -56.0, 66.0, -64.0), (-10.0, -56.0, -34.0, -52.0), (0.0, -74.0, 62.0, -64.0), (0.0, -74.0, -32.0, -53.0), (0.0, -74.0, 0.0, -56.0), (-13.0, -20.0, 9.0, -44.0), (11.0, -20.0, -11.0, -44.0)]) {
                line(a, b, d, e, 0xffe86a4a, 2.6);
              }
              line(50, -62, 50, -36, 0xffe8d8c8, 1);
              box(43, -36, 14, 8, 0xff3f8ab0);
            });
          }
        }
        still(1, () {
          _wash([0xff0e1638, 0xff28407a, 0xffb0688a, 0xffffa86a], to: 100);
          docks();
          box(0, 96, end, 56, 0xff16254a);
          _mirror(96, docks);
          for (int i = 0; i < end / 8; i++) {
            box(end * _strewn(i, 3), 100 + 48 * _strewn(i, 4), 6 + 20 * _strewn(i, 5), 1.4, _thin(const [0xffffd88a, 0xffff9f7a, 0xff8fb8e8][i % 3], .5));
          }
        });
        c.save();
        c.translate(x + 4 * sin(phase), 1.6 * sin(phase * 2));
        still(2, () {
          glow(0, 96, 110, 0x55ffd88a);
          for (int i = 0; i < 12; i++) {
            box(-64.0 + (i % 6) * 17, 72.0 - (i ~/ 6) * 11, 16, 10, const [0xffd8583a, 0xff3f8ab0, 0xffe8a83a, 0xff5aa87a][(i * 5) % 4]);
          }
          box(44, 44, 26, 40, 0xfff0e8dc);
          box(40, 40, 34, 6, 0xffd8583a);
          for (int i = 0; i < 6; i++) {
            box(47.0 + (i % 3) * 8, 51.0 + (i ~/ 3) * 12, 5, 6, 0xffffd86a);
          }
          box(53, 24, 9, 16, 0xffd8583a);
          shape(0xff10183a, 'M-92 82H92L78 112H-74Z');
          shape(0xffd8583a, 'M-79 103H82L78 112H-74Z');
          for (int i = 0; i < 7; i++) {
            disc(-70.0 + i * 18, 91, 1.7, 0xffffe0a0);
          }
        }, at: const Rect.fromLTRB(-114, -16, 114, 152));
        c.restore();
        for (int i = 0; i < 5; i++) {
          final t = (time + i / 5) % 1;
          disc(x + 58 - 60 * t, 22 - 16 * t, 4 + 9 * t, _thin(0xffd8c8d8, .4 * (1 - t)));
        }
      case 'desert-road':
        still(1, () {
          _wash([0xff2a1a5a, 0xffa83a6a, 0xffff7a4a, 0xffffd07a]);
          disc(x - 10, 92, 46, 0xfffff0b0);
          for (final (u, w, h) in [(.08, 120.0, 46.0), (.3, 80.0, 30.0), (.84, 150.0, 58.0), (.98, 90.0, 40.0)]) {
            final v = end * u;
            poly(0xff8a3450, [v - w / 2 - 22, 112, v - w / 2, 112 - h, v + w / 2 - 14, 112 - h, v + w / 2 + 20, 112]);
            poly(0xffa84458, [v - w / 2 - 22, 112, v - w / 2, 112 - h, v - w / 6, 112 - h, v - w / 5, 112]);
          }
          box(0, 110, end, 44, 0xff4a1f3f);
          land_(114, 3, 1, 0xff3a1836);
          for (int i = 0; i < end / 100; i++) {
            final u = i * 100.0 + 50 * _strewn(i, 4), s = .5 + .5 * _strewn(i, 5);
            if ((u - x).abs() < 70) continue;
            place(u, 118, s, () {
              for (final path in ['M0 4V-52', 'M0-18H-16V-38', 'M0-28H15V-46']) {
                c.drawPath(_shapeOf(path), pen(0xff24102c, 9)..strokeJoin = StrokeJoin.round);
              }
            });
          }
          box(0, 126, end, 30, 0xff1c0e26);
        });
        for (int i = 0; i * 60 < end + 60; i++) {
          box((i - time * 8 % 1) * 60, 138, 34, 2.6, 0xffffd07a);
        }
        for (int i = 0; i < 10; i++) {
          final t = (time * 5 + i / 10) % 1;
          line(x - 60 - 150 * t, 60.0 + 7 * i, x - 60 - 150 * t - 30, 60.0 + 7 * i, _thin(0xfffff0c8, .5 * (1 - t)), 1.2);
        }
        stand(2, x, 100 + 1.2 * sin(phase * 8), 1.14, () {
          for (final u in [-30.0, 32.0]) {
            disc(u, 16, 14, 0xff14081c);
            disc(u, 16, 9, 0xff8a5a6a, 2);
            disc(u, 16, 2.4, 0xffd8c8c8);
          }
          c.drawPath(_shapeOf('M32 16L20-14L12-18M-30 16L-6 10L10-4'), pen(0xff14081c, 4));
          shape(0xffd8302f, 'M-34-2C-20-8-8-6-2-4C4-14 18-14 22-8L14 6C6 12-4 12-8 8C-16 2-26 4-34-2Z');
          shape(0xff2a1a2c, 'M-8 8H12L6 18H-10Z');
          line(-42, 14, -12, 14, 0xffb8a0a8, 3);
          shape(0xff14081c, 'M-14-6C-16-22-10-36 0-38C8-36 12-28 22-18L17-13C10-18 4-20 2-18L10-4L6 14L0 13V0L-8-4Z');
          disc(5, -45, 9, 0xffd8302f);
          shape(0xffffe0a8, 'M7-49L14-46L13-41L6-42Z');
          glow(40, -8, 16, 0xffffe8b0);
        });
      case 'phone-booth':
        still(1, () {
          _wash([0xff0c1a2e, 0xff1c3a54, 0xff3f6a7a]);
          _blocksRow(122, 50, 104, 0xff14293f, 6, lamp: 0x66ffdf9a, wide: 44);
          for (double u = 40; u < end; u += 210) {
            if ((u - x).abs() < 70) continue;
            glow(u + 14, 40, 60, 0x66ffdf9a);
            line(u, 126, u, 34, 0xff0a1422, 3);
            c.drawPath(_shapeOf('M0 0C0-8 8-10 14-8').shift(Offset(u, 36)), pen(0xff0a1422, 3));
            shape(0xffffe8a8, 'M${u + 8} 30H${u + 20}L${u + 17} 38H${u + 11}Z');
          }
          box(0, 122, end, 30, 0xff0f2032);
          for (int i = 0; i < end / 12; i++) {
            box(end * _strewn(i, 3), 125 + 24 * _strewn(i, 4), 8 + 24 * _strewn(i, 5), 1.4, _thin(i % 3 == 0 ? 0xffff6a5a : 0xffffdf9a, .35));
          }
          poly(0x33ff6a5a, [x - 26, 126, x + 26, 126, x + 38, 152, x - 38, 152]);
          glow(x, 72, 110, 0x88ffd890);
          place(x, 126, 1, () {
            box(-30, -6, 60, 8, 0xff7a1420);
            box(-27, -108, 54, 104, 0xffc8202f);
            box(-31, -112, 62, 8, 0xffd8303f);
            shape(0xffc8202f, 'M-26-112C-20-122 20-122 26-112Z');
            box(-22, -104, 44, 9, 0xfffff0c8);
            box(-21, -92, 42, 80, 0xffffe29a);
            box(0, -92, 21, 80, 0x22a84a10);
            for (int i = 1; i < 3; i++) {
              box(-21 + i * 14.0 - 1, -92, 2, 80, 0xffc8202f);
            }
            for (int i = 1; i < 6; i++) {
              box(-21, -92 + i * 13.4, 42, 2, 0xffc8202f);
            }
            shape(0xff14202e, 'M-12-14V-44C-13-54-6-58-2-58C4-58 8-52 8-44V-14Z');
            disc(-2, -66, 7, 0xff14202e);
            line(6, -52, 7, -66, 0xff14202e, 4);
          });
          words('CALL BOX', x, 26.6, 6.4, 0xff2a1a1a, spacing: .8);
        });
        final rain = Path();
        for (int i = 0; i < end / 6; i++) {
          final t = (time * (4 + i % 2) + _strewn(i, 3)) % 1, u = end * _strewn(i, 9), v = -26 + 200 * t;
          rain
            ..moveTo(u, v)
            ..lineTo(u - 6, v + 20);
        }
        c.drawPath(rain, pen(0x55cfe8f8, 1));
        for (int i = 0; i < end / 40; i++) {
          final t = (time * 3 + _strewn(i, 5)) % 1;
          c.drawOval(Rect.fromCenter(center: Offset(end * _strewn(i, 6), 128 + 20 * _strewn(i, 7)), width: 22 * t, height: 6 * t), pen(_thin(0xffcfe8f8, .5 * (1 - t)), 1));
        }
      case 'rooftop-cats':
        still(1, () {
          _wash([0xff1a1650, 0xff4a3a90, 0xffb86aa8, 0xffffb08a]);
          disc(x + 26, 62, 50, 0xfffff0cc);
          disc(x + 44, 46, 8, 0xfff0dcb0);
          disc(x + 8, 76, 6, 0xfff0dcb0);
          disc(x + 50, 78, 9, 0xfff0dcb0);
          for (int layer = 0; layer < 2; layer++) {
            final color = layer == 0 ? 0xff4a2f78 : 0xff1c1440, y = layer == 0 ? 118.0 : 132.0;
            for (int i = 0; i * 92 < end + 60; i++) {
              final u = i * 92.0 - 40 + 44 * layer, h = 16 + 14 * _strewn(i, layer + 3);
              poly(color, [u - 8, y, u + 40, y - h, u + 96, y, u + 96, 160, u - 8, 160]);
              if (_strewn(i, layer + 6) > .4) box(u + 60, y - h - 4, 12, h + 6, color);
              if (_strewn(i, layer + 7) > .55) {
                line(u + 14, y - 6, u + 14, y - 44, color, 1.6);
                line(u + 4, y - 40, u + 24, y - 40, color, 1.6);
                line(u + 7, y - 34, u + 21, y - 34, color, 1.6);
              }
              if (layer == 1) box(u + 32, y + 4, 11, 12, _strewn(i, 9) > .4 ? 0xffffd07a : 0xff2c2258);
            }
          }
          box(x - 78, 116, 190, 40, 0xff1c1440);
          box(x - 84, 111, 202, 7, 0xff2c2258);
        });
        stand(2, x - 18, 111, 1.1, () => _cat(0xff100a28, 0xffffd84a), r: 60);
        stand(3, x + 34, 111, 1, () => _cat(0xff241a48, 0xff8affd8), r: 60);
        final walk = 14 * sin(phase);
        c.save();
        c.translate(x + (narrow ? -76 : 92) + walk, 111);
        c.scale(cos(phase) >= 0 ? .8 : -.8, .8);
        still(4, () => _cat(0xff100a28, 0xffffd84a, sits: false), at: const Rect.fromLTRB(-50, -36, 46, 4));
        c.restore();
        stars((end / 13).round(), 0xccfff4ff);
      case 'night-market':
        still(1, () {
          _wash([0xff1c0f2c, 0xff4a1f3c, 0xff8a3a3a]);
          _blocksRow(110, 40, 90, 0xff2a1430, 4, lamp: 0x77ffb86a, wide: 38);
          box(0, 126, end, 30, 0xff160a20);
          for (int i = 0; i * 104 < end + 60; i++) {
            final u = i * 104.0 + 8, a = const [0xffd83a3a, 0xff2f8a8a, 0xffe09a2a, 0xff8a4ab0][i % 4];
            glow(u + 42, 98, 60, 0x88ffc06a);
            box(u, 74, 84, 54, 0xff3a1a2c);
            box(u + 4, 80, 76, 26, 0xffffc87a);
            for (int j = 0; j < 7; j++) {
              final h = 8 + 8 * _strewn(j, i);
              round(u + 8 + j * 10.0, 106 - h, 7, h, 2, const [0xffd8583a, 0xfff4e4c8, 0xff5a8a4a, 0xffa84a6a][(i + j) % 4]);
            }
            box(u - 2, 106, 88, 22, a);
            for (int j = 0; j < 4; j++) {
              box(u + 8 + j * 20.0, 111, 12, 12, 0x33ffffff);
            }
            for (int j = 0; j < 7; j++) {
              shape(j.isEven ? a : 0xfffff0dc, 'M${u - 6 + j * 13.7} 62H${u + 7.7 + j * 13.7}V78C${u + 7.7 + j * 13.7} 84 ${u - 6 + j * 13.7} 84 ${u - 6 + j * 13.7} 78Z');
            }
            box(u - 6, 58, 96, 5, _mix(a, 0xff000000, .4));
          }
        });
        for (int i = 0; i < end / 52; i++) {
          c.save();
          c.translate(26 + i * 52.0, -6);
          c.rotate(.06 * sin(phase + i));
          final l = 18 + 14 * _strewn(i, 3);
          line(0, 0, 0, l, 0xff160a20, 1);
          place(0, l + 14, .5, () => still(2 + i % 2, () {
            glow(0, 0, 56, 0x77ff9a4a);
            _paperLantern(const [0xffe8402f, 0xffffb03a][i % 2], 0xffffe8b0, 0xff2a0f1c);
          }, at: const Rect.fromLTRB(-56, -56, 56, 56)));
          c.restore();
        }
        for (int i = 0; i < end / 58; i++) {
          final way = i.isEven ? 1.0 : -1.0, t = (_strewn(i, 6) + way * time) % 1;
          final u = -20 + (end + 40) * t, hop = 1.4 * sin(phase * 5 + i).abs();
          place(u, 150 - hop, .9 + .2 * _strewn(i, 7), () => still(5 + i % 3, () {
            shape(0xff0c0614, 'M-11 4V-24C-11-34 11-34 11-24V4Z');
            disc(0, -39, 7.4, 0xff0c0614);
            if (i % 3 == 1) {
              line(9, -20, 18, -34, 0xff0c0614, 4);
              shape(0xffd8483a, 'M4-36C10-50 28-50 34-36Z');
            }
            if (i % 3 == 2) shape(0xff0c0614, 'M-8-42C-14-50-4-52 0-46C6-52 14-48 8-42Z');
          }, at: const Rect.fromLTRB(-16, -52, 36, 6)));
        }
      case 'night-diner':
        still(1, () {
          _wash([0xff0a1030, 0xff1f2a5a, 0xff5a3a7a]);
          _blocksRow(116, 20, 60, 0xff141a40, 8, lamp: 0x66ffd8a0, wide: 34);
          box(0, 116, end, 40, 0xff0c1026);
          for (int i = 0; i < end / 14; i++) {
            box(end * _strewn(i, 3), 126 + 24 * _strewn(i, 4), 10 + 26 * _strewn(i, 5), 1.4, _thin(const [0xffff4f8a, 0xff4ff0ff, 0xffffe0a0][i % 3], .4));
          }
          glow(x, 90, 170, 0x55ff8fb0);
          place(x, 120, narrow ? .9 : 1.1, () {
            round(-104, -58, 208, 60, 10, 0xffc8d0e0);
            box(-104, -52, 208, 5, 0xffe8405a);
            for (int i = 0; i < 6; i++) {
              round(-98 + i * 33.6, -44, 28, 26, 3, 0xffffe8a8);
              box(-98 + i * 33.6, -24, 28, 6, 0xffd8485a);
              if (i != 2) disc(-84 + i * 33.6, -28, 5, 0xff4a3a5a);
              if (i != 2) shape(0xff4a3a5a, 'M${-91 + i * 33.6}-18C${-91 + i * 33.6}-25 ${-77 + i * 33.6}-25 ${-77 + i * 33.6}-18Z');
            }
            for (int i = 0; i < 17; i++) {
              box(-100 + i * 12.0, -14, 6, 12, i.isEven ? 0xffe8405a : 0xffffffff);
            }
            round(-31, -44, 28, 46, 3, 0xff8a98b8);
            box(-27, -40, 20, 26, 0xffffe8a8);
          });
        });
        final flick = (time * 30).floor() % 23 != 3;
        c.save();
        c.translate(x + 26, 36);
        still(flick ? 2 : 3, () {
          if (flick) glow(0, 0, 90, 0x77ff4f8a);
          for (final u in [-40.0, 40.0]) {
            box(u, 12, 3, 16, 0xff141a40);
          }
          round(-56, -18, 112, 32, 8, 0xff141a40);
          round(-54, -16, 108, 28, 7, flick ? 0xff4ff0ff : 0xff2a6a7a, 1.8);
          words('DINER', 0, -2, 21, flick ? 0xffff6fa0 : 0xff7a3a54, spacing: 3, lean: -.14);
        }, at: const Rect.fromLTRB(-92, -37, 92, 92));
        c.restore();
        stand(4, x + (narrow ? 40 : 104), 124, .86, () => _carSide(0xffe8b84a, 0xff8a6a2a, 0xffc8e8f0));
        stars((end / 15).round(), 0xbbf0f0ff);
      case 'windmill-field':
        still(1, () {
          _wash([0xff3a4a9a, 0xffb87ab8, 0xffffb08a, 0xffffe0a0]);
          disc(x - 110 * fit, 84, 24, 0xfffff4d0);
          for (int i = 0; i < 5; i++) {
            _puff(end * (.1 + .2 * i), 24 + 24 * _strewn(i, 3), .6 + .4 * _strewn(i, 4), 0x88d890b0, 0x99ffc8b8);
          }
          land_(104, 5, 1, 0xff4a5a7a);
          // Rows of tulips running to the horizon.
          const rows = [0xffe83a4a, 0xffffc83a, 0xffff7aa8, 0xff8a4ac8, 0xffff8a3a];
          for (int i = -14; i < 14; i++) {
            final far = x + i * 20.0, near = x + i * 92.0;
            poly(rows[(i + 20) % 5], [far, 106, far + 14, 106, near + 64, 156, near, 156]);
            poly(0xff2f6a4a, [far + 14, 106, far + 20, 106, near + 92, 156, near + 64, 156]);
          }
          for (int i = 0; i < end / 4; i++) {
            final v = 122 + 30 * _strewn(i, 6);
            disc(end * _strewn(i, 7), v, 1.4 + (v - 120) * .05, 0x33ffffff);
          }
          for (final (u, y, s) in [(0.0, 116.0, 1.1), (-210.0, 106.0, .6), (190.0, 107.0, .66)]) {
            place(x + u * fit, y, s, () {
              shape(0xffe8d4c0, 'M-17 0L-11-54H11L17 0Z');
              shape(0xffc8a894, 'M2 0V-54H11L17 0Z');
              shape(0xff7a3a34, 'M-14-52C-10-68 10-68 14-52Z');
              box(-22, -22, 44, 3, 0xff7a3a34);
              box(-4, -13, 8, 13, 0xff5a2c30);
              box(-3, -42, 6, 8, 0xffffd87a);
            });
          }
        });
        for (final (i, (u, y, s)) in [(0.0, 116.0, 1.1), (-210.0, 106.0, .6), (190.0, 107.0, .66)].indexed) {
          c.save();
          c.translate(x + u * fit, y - 56 * s);
          c.scale(s);
          c.rotate(phase / 4 + i * .5);
          still(2, () {
            ring(4, (_) {
              line(0, 0, 0, -54, 0xff4a2c34, 2.4);
              for (int j = 0; j < 7; j++) {
                line(1, -12.0 - j * 6.6, 12, -12.0 - j * 6.6, 0xff4a2c34, 1);
              }
              poly(0xccfff4e4, [1, -12, 12, -12, 12, -52, 1, -52]);
              line(12, -12, 12, -52, 0xff4a2c34, 1);
            });
            disc(0, 0, 4, 0xff4a2c34);
          }, at: const Rect.fromLTRB(-58, -58, 58, 58));
          c.restore();
        }
      case 'camp-van':
        still(1, () {
          _wash([0xff14204a, 0xff3a4a8a, 0xffc87a8a, 0xffffc08a], to: 112);
          peaks(112, 56, 100, 4, 0xff2c3a6a, 0xff4a5a8a);
          _firs(114, 16, 38, 12, 0xff16264a, 3);
          box(0, 112, end, 16, 0xff5a6a9a);
          land_(122, 3, 2, 0xff1a2a3a);
          glow(x + 74 * fit, 112, 80, 0x66ff9a4a);
                    line(x + 128 * fit + 14, 44, x + 128 * fit + 14, 126, 0xff0c1420, 2.4);
        });
        stand(2, x - 16, 100, 1.22, () {
          shape(0xffe8604a, 'M-60 16V-2H52C54 4 54 10 53 16Z');
          shape(0xfffff0dc, 'M-60-2V-24C-60-32-54-34-48-34H26C36-34 46-14 52-2Z');
          box(-62, -5, 114, 4, 0xffffffff);
          for (int i = 0; i < 3; i++) {
            round(-54 + i * 24.0, -27, 19, 17, 3, 0xffffd87a);
          }
          shape(0xffa8d8e8, 'M20-27H26C32-27 38-16 41-10H20Z');
          shape(0xfffff8ec, 'M-30-34L-24-46H18L22-34Z');
          for (int i = 0; i < 4; i++) {
            box(-22.0 + i * 11, -46, 5, 12, 0xffe8604a);
          }
          disc(46, 5, 4.4, 0xfffff4b8);
          for (final u in [-36.0, 30.0]) {
            disc(u, 17, 10, 0xff14141c);
            disc(u, 17, 5, 0xffd8dce4);
          }
          round(-54, -41, 22, 8, 3, 0xff3f8a8a);
        });
        c.drawPath(
          Path()
            ..moveTo(x + 26, 64)
            ..quadraticBezierTo(x + 26 + (128 * fit - 12) * .5, 64 - 9 + 36, x + 128 * fit + 14, 46),
          pen(0xff0c1420, 1),
        );
        for (int i = 0; i < 7; i++) {
          final t = (i + 1) / 8, u = x + 26 + (128 * fit - 12) * t, v = 64 - 18 * t + 18 * sin(t * pi);
          glow(u, v, 9 + 2 * sin(phase * 2 + i), 0xaaffe08a);
          disc(u, v, 2, 0xfffff4c8);
        }
        place(x + 86 * fit + 6, 122, .66, () => _campfire(0xffff5a1a, 0xffffb02a));
        for (int i = 0; i < 8; i++) {
          final t = (time * 2 + i / 8) % 1;
          disc(x + 86 * fit + 6 + 10 * sin(t * 6 + i), 108 - 60 * t, 1.4, _thin(0xffffb84a, 1 - t));
        }
        stars((end / 15).round(), 0xccf4f4ff);
      case 'canal-lanterns':
        void houses() {
          for (int i = 0; i * 34 < end + 34; i++) {
            final u = i * 34.0 - 8, h = 56 + 26 * _strewn(i, 3);
            final a = const [0xff7a3a40, 0xff3f4a6a, 0xff8a5a3a, 0xff5a3a5a, 0xff3f5a5a][(i * 3 + i ~/ 4) % 5];
            box(u, 92 - h, 33, h, a);
            switch (i % 3) {
              case 0:
                poly(a, [u, 92 - h, u + 16.5, 92 - h - 18, u + 33, 92 - h]);
              case 1:
                for (int j = 0; j < 3; j++) {
                  box(u + j * 5.5, 92 - h - 5 - j * 5, 33 - j * 11, 6, a);
                }
              default:
                shape(a, 'M$u ${92 - h}C${u + 2} ${84 - h} ${u + 10} ${88 - h} ${u + 10} ${76 - h}H${u + 23}C${u + 23} ${88 - h} ${u + 31} ${84 - h} ${u + 33} ${92 - h}Z');
            }
            for (double v = 92 - h + 6; v < 72; v += 16) {
              for (int j = 0; j < 3; j++) {
                box(u + 5 + j * 9, v, 5.4, 10, _strewn(i * 9 + j, v.round()) > .42 ? 0xffffd88a : 0xff1c1a30);
              }
            }
            box(u + 13, 78, 8, 14, 0xff1c1a30);
          }
        }
        still(1, () {
          _wash([0xff14163c, 0xff2f2f66, 0xff7a4a78]);
          houses();
          box(0, 92, end, 60, 0xff121a38);
          _mirror(94, houses, strength: .34);
          box(0, 91, end, 4, 0xff3a3448);
        });
        for (int i = 0; i < 5; i++) {
          final v = 101.0 + i * 11;
          final path = Path()..moveTo(-4, v);
          for (double u = 0; u <= end + 6; u += 8) {
            path.lineTo(u, v + 1.6 * sin(u * .06 + phase + i * 2));
          }
          c.drawPath(path, pen(0x30c8d0f8, 1));
        }
        for (int i = 0; i < end / 46; i++) {
          final s = .3 + .3 * _strewn(i, 4), v = 102 + 40 * _strewn(i, 4) + 1.5 * sin(phase * 2 + i);
          final u = end * (i + .3 + .5 * _strewn(i, 5)) / (end / 46) + 7 * sin(phase + i);
          _lamp(u, v, s);
        }
        _lamp(x - 26 + 5 * sin(phase), 118 + bob * .5, 1);
        _lamp(x + 34 + 5 * sin(phase + 1), 128 - bob * .5, .84);
      default:
        return false;
    }
    return true;
  }

  /// A paper lantern afloat.
  void _lamp(double x, double y, double s) => place(x, y, s, () => still(40, () {
    glow(0, -10, 44, 0x99ffb04a);
    poly(0x55ffb04a, [-14, 4, 14, 4, 20, 26, -20, 26]);
    shape(0xffffb84a, 'M-15-32L-12 2H12L15-32Z');
    shape(0xffffe8a8, 'M-8-26L-7-2H7L8-26Z');
    line(-15, -32, 15, -32, 0xffd87a2a, 2);
    shape(0xff8a4a24, 'M-20 2H20L15 8H-15Z');
  }, at: const Rect.fromLTRB(-46, -56, 46, 36)));
}
