part of 'card_styles.dart';

/// Banners in pixels, like a game from long ago.
extension _PixelBanners on _BannerArt {
  /// One pixel, in units.
  static const _px = 2.0;

  double snap(double v) => (v / _px).round() * _px;

  /// [art] as pixels. Unlike [still] it always goes through a (tiny) picture, or it would be a smooth drawing at first.
  void pixels(int part, void Function() art, {Rect? at}) {
    final box = at ?? Rect.fromLTRB(0, 0, (end / _px).ceil() * _px, 150);
    final w = (box.width / _px).round(), h = (box.height / _px).round();
    void paint(Canvas canvas) {
      final card = c;
      c = canvas
        ..scale(1 / _px)
        ..translate(-box.left, -box.top);
      ink.isAntiAlias = false;
      art();
      ink.isAntiAlias = true;
      c = card;
    }

    final kept = _Layers.of((scene, part, box, w, h), w, h, paint);
    Image? once;
    if (kept == null) {
      final recorder = PictureRecorder();
      paint(Canvas(recorder));
      final picture = recorder.endRecording();
      once = picture.toImageSync(w, h);
      picture.dispose();
    }
    c.drawImageRect(kept ?? once!, Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()), box, Paint()..filterQuality = FilterQuality.none);
    once?.dispose();
  }

  /// [pixels] at a place on their grid.
  void bit(int part, double x, double y, Rect at, void Function() art) {
    c.save();
    c.translate(snap(x), snap(y));
    pixels(part, art, at: at);
    c.restore();
  }

  /// Bands of colour from top to bottom, dithered where they meet.
  void _ramp(List<int> colors, {double to = 150}) {
    final h = to / colors.length;
    for (int i = 0; i < colors.length; i++) {
      final y = snap(i * h);
      box(0, y, end + 4, 160, colors[i]);
      if (i == 0) continue;
      final checks = Path();
      for (double u = 0; u < end; u += _px * 2) {
        checks.addRect(Rect.fromLTWH(u + (i.isOdd ? _px : 0), y - _px, _px, _px));
        checks.addRect(Rect.fromLTWH(u * 2, y - _px * 3, _px, _px));
      }
      c.drawPath(checks, pen(colors[i]));
    }
  }

  void _specks(int n, int color, {double to = 90, int seed = 3}) {
    for (int i = 0; i < n; i++) {
      final s = i % 7 == 0 ? _px * 2 : _px;
      box(snap(end * _strewn(i, seed)), snap(to * _strewn(i, seed + 1)), s, s, _thin(color, .5 + .5 * _strewn(i, 8)));
    }
  }

  void _knight(int steel, int cape) {
    shape(cape, 'M-4-14L-20 22H-2Z');
    round(-10, -16, 22, 26, 3, _mix(steel, 0xff000000, .3));
    round(-10, -16, 14, 26, 3, steel);
    box(-9, 10, 7, 13, _mix(steel, 0xff000000, .45));
    box(3, 10, 7, 13, _mix(steel, 0xff000000, .3));
    round(-10, -36, 22, 20, 6, steel);
    box(0, -29, 12, 4, 0xff10121c);
    box(5, -29, 2, 10, 0xff10121c);
    shape(cape, 'M-2-36C-6-48-18-46-22-36C-14-40-8-38-2-34Z');
    disc(-10, 0, 11, 0xff7a4a2a);
    disc(-10, 0, 8, 0xffe8b84a);
    box(-12, -6, 4, 12, 0xff7a4a2a);
    box(17, -34, 5, 34, 0xffe4ecf8);
    box(20, -34, 2, 34, 0xff9fb0c8);
    box(12, 0, 15, 4, 0xffe8b84a);
    box(17, 4, 5, 8, 0xff7a4a2a);
  }

  void _flame(double x, double y, double s, int frame) => place(x, y, s, () {
    shape(0xffff5a1a, frame == 0 ? 'M-9 8C-14-6-4-10-2-24C6-14 12-6 8 8Z' : 'M-8 8C-12-8-6-8 2-26C4-14 14-8 9 8Z');
    shape(0xffffc83a, frame == 0 ? 'M-5 8C-8-2-2-4 0-12C4-6 7 0 5 8Z' : 'M-4 8C-7-2 0-6 1-14C4-6 8-2 5 8Z');
  });

  bool drawPixel(String id) {
    final x = snap(mid), step = (time * 12).floor(), two = step % 2;
    switch (id) {
      case 'pixel-dungeon':
        pixels(1, () {
          box(0, 0, end + 4, 150, 0xff1c1830);
          for (int j = 0; j < 9; j++) {
            for (double u = j.isOdd ? -16 : 0; u < end; u += 32) {
              final k = _strewn((u / 16).round(), j);
              box(u + 2, j * 14.0 + 2, 28, 10, k > .8 ? 0xff3a3458 : k > .4 ? 0xff2c2746 : 0xff262140);
              box(u + 2, j * 14.0 + 2, 28, 2, 0xff443d66);
            }
          }
          for (double u = 60; u < end + 60; u += 170) {
            c.drawPath(_window(u, 124, 26, 86), pen(0xff0c0a18));
            box(u - 32, 122, 64, 4, 0xff5a5280);
            for (int i = -2; i <= 2; i++) {
              box(u + i * 9 - 1, 46, 3, 78, 0xff4a4468);
            }
          }
          box(0, 124, end + 4, 30, 0xff4a4468);
          box(0, 124, end + 4, 3, 0xff7a72a4);
          for (double u = 0; u < end; u += 26) {
            box(u, 127, 2, 24, 0xff322c4e);
          }
          place(x + 98 * fit, 122, 1, () {
            round(-22, -18, 44, 20, 3, 0xff8a4a24);
            shape(0xffb86a34, 'M-22-18C-22-34 22-34 22-18Z');
            box(-22, -20, 44, 4, 0xffffc83a);
            box(-4, -22, 8, 10, 0xffffe28a);
          });
        });
        for (double u = 145; u < end; u += 170) {
          final v = snap(u);
          glow(v, 50, 56 + 4.0 * two, 0x66ff9a3a);
          bit(2 + two, v, 54, const Rect.fromLTRB(-16, -28, 16, 30), () {
            box(-3, 6, 6, 20, 0xff8a5a34);
            box(-7, 6, 14, 4, 0xffc8a05a);
            _flame(0, 0, 1, two);
          });
        }
        bit(5, x - 6, 100 - 2.0 * two, const Rect.fromLTRB(-28, -52, 32, 28), () => _knight(0xffc8d4e8, 0xffe0304a));
        for (final (i, u) in [-86.0, 52.0].indexed) {
          final squash = (step + i) % 4 < 2;
          bit(6 + (squash ? 1 : 0), x + u * fit, 124, const Rect.fromLTRB(-20, -28, 20, 2), () {
            final h = squash ? 18.0 : 24.0;
            shape(0xff3fc86a, 'M-${squash ? 18 : 15} 0C-18-$h 18-$h ${squash ? 18 : 15} 0Z');
            shape(0xffa0ffb0, 'M-8-${h * .6}C-6-${h * .72} 0-${h * .74} 2-${h * .7}L0-${h * .58}Z');
            box(-7, -9, 4, 5, 0xff10301c);
            box(3, -9, 4, 5, 0xff10301c);
          });
        }
      case 'pixel-racer':
        pixels(1, () {
          _ramp([0xff1c1048, 0xff3a1a6a, 0xff7a2a84, 0xffd0487a, 0xffff8a5a, 0xffffc85a], to: 84);
          disc(x, 74, 30, 0xfffff0a0);
          for (int i = 0; i < 4; i++) {
            box(x - 34, 60.0 + i * 7, 68, 2, 0xffff8a5a);
          }
          _blocksRow(84, 10, 34, 0xff3a1a5a, 4, lamp: 0xffffd87a);
          box(0, 84, end + 4, 70, 0xff2a5a3a);
          for (int i = 0; i < 6; i++) {
            if (i.isEven) box(0, 84.0 + i * i * 2.4, end + 4, 2.4 * (2 * i + 1), 0xff347046);
          }
          poly(0xff34303e, [x - 10, 84, x + 10, 84, x + 230, 152, x - 230, 152]);
          poly(0xfff4f0f8, [x - 12, 84, x - 10, 84, x - 218, 152, x - 236, 152]);
          poly(0xfff4f0f8, [x + 12, 84, x + 10, 84, x + 218, 152, x + 236, 152]);
        });
        for (int i = 0; i < 6; i++) {
          final t = (i + time * 8 % 1) / 6, v = 84 + 68 * t * t, w = 2 + 12 * t * t;
          box(snap(x - w / 2), snap(v), snap(w), snap(3 + 12 * t * t), 0xfff4f0f8);
        }
        for (int i = 0; i < 8; i++) {
          final t = ((i ~/ 2) + (i.isOdd ? .5 : 0) + time * 4 % 1) / 4 % 1, side = i.isEven ? -1.0 : 1.0;
          final s = .16 + 1.1 * t * t;
          c.save();
          c.translate(snap(x + side * (24 + 330 * t * t)), snap(84 + 60 * t * t));
          c.scale(s);
          pixels(2, () => _palm(12, 0xff2a1a2e, 0xff1f8a5a), at: const Rect.fromLTRB(-60, -80, 60, 60));
          c.restore();
        }
        bit(3, x, 116 + 2.0 * (step % 3 == 0 ? 1 : 0), const Rect.fromLTRB(-44, -34, 44, 22), () {
          oval(0, 15, 42, 5, 0x66000000);
          box(-36, 2, 14, 16, 0xff14121c);
          box(22, 2, 14, 16, 0xff14121c);
          shape(0xffe0284a, 'M-38 10L-36-8L-24-12L-18-28H18L24-12L36-8L38 10Z');
          shape(0xffff6a7a, 'M-36-8L-24-12H24L36-8Z');
          shape(0xff2a3a68, 'M-20-13L-15-25H15L20-13Z');
          shape(0xff6a8ad0, 'M-20-13L-15-25H-6L-12-13Z');
          box(-35, -4, 14, 6, 0xffffc0a8);
          box(21, -4, 14, 6, 0xffffc0a8);
          box(-33, -2, 10, 2, 0xffffffff);
          box(23, -2, 10, 2, 0xffffffff);
          box(-12, 0, 24, 7, 0xfff4f0f8);
          box(-44, -18, 88, 4, 0xffa81a34);
        });
      case 'pixel-ocean':
        pixels(1, () {
          _ramp([0xff3fb8d8, 0xff2a94c4, 0xff1f70ac, 0xff18508e, 0xff123670, 0xff0c2254]);
          for (int i = 0; i < 8; i++) {
            final u = end * _strewn(i, 3);
            poly(0x22ffffff, [u, 0, u + 24, 0, u - 40, 150, u - 90, 150]);
          }
          for (int i = 0; i < end / 40; i++) {
            final u = end * _strewn(i, 5), color = const [0xffff6a7a, 0xffffa04a, 0xffc86ae8, 0xff3fc8a0][i % 4];
            for (int j = -2; j <= 2; j++) {
              line(u, 142, u + j * 7, 118 - 6.0 * (2 - j.abs()), color, 4);
            }
          }
          for (int i = 0; i < end / 30; i++) {
            disc(end * _strewn(i, 6), 152, 10 + 12 * _strewn(i, 7), 0xffe8c88a);
          }
          box(0, 142, end + 4, 12, 0xffe8c88a);
        });
        for (int i = 0; i < end / 60; i++) {
          final way = i.isEven ? 1.0 : -1.0, t = (_strewn(i, 2) + way * time) % 1;
          final color = i % 3;
          c.save();
          c.translate(snap(-30 + (end + 60) * t), snap(22 + 96 * _strewn(i, 4)));
          c.scale(way, 1);
          pixels(2 + color, () {
            shape(const [0xffffc83a, 0xffff7a5a, 0xff7ae8ff][color], 'M14 0C6-10-8-8-12-1L-20-8V8L-12 1C-8 8 6 10 14 0Z');
            box(2, -6, 3, 12, 0xffffffff);
            box(8, -2, 2, 2, 0xff10142c);
          }, at: const Rect.fromLTRB(-22, -10, 16, 10));
          c.restore();
        }
        bit(6 + two, x, 72 + 4 * sin(phase), const Rect.fromLTRB(-62, -42, 58, 32), () {
          round(-40, -20, 88, 42, 20, 0xffffc83a);
          round(-40, 0, 88, 22, 11, 0xffe09a1a);
          round(-14, -38, 34, 20, 5, 0xffffc83a);
          line(6, -38, 6, -42, 0xffe09a1a, 4);
          for (final u in [-20.0, 4.0, 28.0]) {
            disc(u, -1, 9, 0xff8a5a1a);
            disc(u, -1, 6, 0xffa8f0ff);
            box(u - 4, -5, 4, 4, 0xffffffff);
          }
          box(-48, -4, 10, 8, 0xff8a5a1a);
          two == 0 ? box(-56, -18, 6, 36, 0xffd8dcea) : box(-56, -8, 6, 16, 0xffd8dcea);
          shape(0xffe0483a, 'M-38-10L-50-26H-36L-22-18Z');
        });
        for (int i = 0; i < 9; i++) {
          final t = (time * 2 + i / 9) % 1;
          final s = i % 3 == 0 ? 6.0 : 4.0;
          box(snap(x - 62 - 30 * t - 8 * (i % 3)), snap(72 - 70 * t), s, s, 0xaaffffff);
        }
      case 'pixel-cafe':
        pixels(1, () {
          box(0, 0, end + 4, 150, 0xff4a2a34);
          for (double u = 0; u < end; u += 12) {
            box(u, 0, 2, 104, 0xff56323c);
          }
          for (double u = 20; u < end; u += 190) {
            box(u, 18, 86, 62, 0xff2a1820);
            box(u + 4, 22, 78, 54, 0xff1c2a5a);
            for (int i = 0; i < 8; i++) {
              final v = u + 6 + i * 10.0, h = 12 + 30 * _strewn(i, 4);
              box(v, 76 - h, 8, h, 0xff2c3f7a);
              box(v + 2, 80 - h, 2, 2, 0xffffd87a);
              box(v + 4, 86 - h, 2, 2, 0xffffd87a);
            }
            box(u + 60, 28, 10, 10, 0xfffff0c0);
            box(u + 41, 22, 4, 54, 0xff2a1820);
            for (int j = 0; j < 2; j++) {
              box(u + 100, 36.0 + j * 30, 78, 4, 0xff8a5434);
              for (int i = 0; i < 6; i++) {
                final color = const [0xffff8a6a, 0xfff4e4c8, 0xff6ac8b8, 0xffffc84a][(i + j) % 4];
                box(u + 104 + i * 12.0, 24.0 + j * 30, 8, 12, color);
                box(u + 112 + i * 12.0, 27.0 + j * 30, 2, 5, color);
              }
            }
          }
          box(0, 104, end + 4, 50, 0xff7a4428);
          box(0, 104, end + 4, 5, 0xffd8935a);
          for (double u = 0; u < end; u += 40) {
            box(u + 4, 116, 32, 28, 0xff8f5434);
            box(u + 4, 116, 32, 2, 0xffa86a44);
          }
          place(x + 66 * fit, 104, 1, () {
            round(-24, -44, 48, 44, 4, 0xffb8c4d4);
            box(-24, -44, 48, 9, 0xffe0484a);
            box(-16, -28, 32, 28, 0xff2a2c3c);
            box(-10, -28, 6, 8, 0xffd8dcea);
            box(4, -28, 6, 8, 0xffd8dcea);
            box(-12, -10, 10, 10, 0xfff8f4ec);
            box(3, -10, 10, 10, 0xfff8f4ec);
          });
          place(x - max(56 * fit, 54), 104, 1, () {
            box(-20, -4, 40, 4, 0xfff8f4ec);
            shape(0xffffc88a, 'M-16-4C-16-20 16-20 16-4Z');
            shape(0xffff7a9a, 'M-16-8C-14-22 14-22 16-8L10-11L4-7L-3-11L-9-7Z');
            disc(0, -19, 4, 0xffe0284a);
          });
        });
        for (double u = 115; u < end; u += 190) {
          glow(snap(u), 26, 60, 0x55ffc86a);
          bit(2, u, 0, const Rect.fromLTRB(-16, 0, 16, 32), () {
            box(-1, 0, 2, 14, 0xff1c1016);
            shape(0xffe8a03a, 'M-14 26L-6 14H6L14 26Z');
            box(-6, 26, 12, 4, 0xfffff4c0);
          });
        }
        final breathe = (time * 4).floor() % 2;
        bit(3 + breathe, x + 4, 104, const Rect.fromLTRB(-34, -28, 36, 2), () {
          shape(0xffffa04a, 'M-28 0C-32-${14 + breathe * 2} -14-${20 + breathe * 2} 4-${19 + breathe * 2}C20-${18 + breathe * 2} 28-8 26 0Z');
          shape(0xffffa04a, 'M-30 0C-34-10-30-16-28-22L-22-16H-16L-10-22C-8-14-8-6-12 0Z');
          for (int i = 0; i < 3; i++) {
            box(0.0 + i * 7, -18, 3, 9, 0xffd87024);
          }
          box(-26, -9, 5, 2, 0xff3a1c14);
          box(-17, -9, 5, 2, 0xff3a1c14);
          box(-21, -6, 3, 2, 0xffff7a9a);
          line(26, -2, 32, -10, 0xffffa04a, 5);
        });
        for (int i = 0; i < 6; i++) {
          final t = (time * 2 + i / 6) % 1;
          box(snap(x + 58 * fit + (i.isEven ? 0 : 14) + 4 * sin(t * 8)), snap(92 - 40 * t), 4, 4, _thin(0xffffffff, .7 * (1 - t)));
        }
      case 'pixel-space':
        pixels(1, () {
          _ramp([0xff06061a, 0xff0c0a2c, 0xff160f42, 0xff221458]);
          _specks((end / 5).round(), 0xffffffff, to: 150);
          for (int i = 0; i < 16; i++) {
            disc(end * .3 + 14.0 * i + 18 * _strewn(i, 3), 34 + 5.0 * i * _strewn(i, 4), 10 + 14 * _strewn(i, 5), 0x18c84aff);
          }
          disc(end * .9, 28, 36, 0xff3a7ae0);
          disc(end * .9 - 8, 20, 26, 0xff5a9cff);
          for (int i = 0; i < 4; i++) {
            round(end * .9 - 30 + 12 * _strewn(i, 6), 10.0 + i * 12, 34, 5, 2, 0xffa8dcff);
          }
          disc(end * .06, 36, 13, 0xffff9a4a);
          disc(end * .06 - 3, 33, 8, 0xffffc87a);
        });
        for (int i = 0; i < 5; i++) {
          final t = (time * 4 + i / 5) % 1;
          box(snap(x + 50 + (end - x) * t), 74, 18, 4, 0xff5affd0);
          box(snap(x + 52 + (end - x) * t), 75, 12, 2, 0xffffffff);
        }
        bit(2 + two, x, 76 + 4 * sin(phase), const Rect.fromLTRB(-76, -30, 58, 30), () {
          shape(0xffff5a2a, two == 0 ? 'M-44-9L-74 0L-44 9Z' : 'M-44-9L-60 0L-44 9Z');
          shape(0xffffd84a, two == 0 ? 'M-44-5L-62 0L-44 5Z' : 'M-44-5L-54 0L-44 5Z');
          shape(0xffa82a4a, 'M-34-8L-44-28H-28L-2-8ZM-34 8L-44 28H-28L-2 8Z');
          shape(0xffe8ecf8, 'M56 0C40-12 10-14-30-12L-44-8V8L-30 12C10 14 40 12 56 0Z');
          shape(0xffa8b4d0, 'M56 0C40 12 10 14-30 12L-44 8V2Z');
          shape(0xff2ab0ff, 'M34-5C24-12 8-13 2-11V-3H30Z');
          box(6, -9, 8, 3, 0xffc8f4ff);
          box(-30, -3, 20, 5, 0xffff4a6a);
        });
        for (int i = 0; i < (narrow ? 2 : 7); i++) {
          final u = narrow ? end * (.08 + .13 * i) : i < 4 ? end * (.14 + .09 * i) : end * (.76 + .07 * (i - 4));
          bit(5 + (step + i) % 4 ~/ 2, u + 6 * sin(phase + i), 58 + 34.0 * (i % 2) + 8 * sin(phase + i * 2), const Rect.fromLTRB(-16, -14, 16, 16), () {
            final up = (step + i) % 4 < 2;
            shape(0xff9a6aff, 'M-12 4C-14-14 14-14 12 4Z');
            box(-7, -5, 4, 5, 0xfff8f4ff);
            box(3, -5, 4, 5, 0xfff8f4ff);
            for (final (n, v) in [-10.0, -4.0, 2.0, 8.0].indexed) {
              box(v, 4, 3, n.isEven == up ? 9 : 5, 0xffc89aff);
            }
          });
        }
      case 'pixel-farm':
        pixels(1, () {
          _ramp([0xff5ab8f0, 0xff7accf4, 0xffa4e0f8, 0xffd4f2f8], to: 90);
          disc(x + 140 * fit, 26, 15, 0xfffff0a0);
          for (int i = 0; i < 6; i++) {
            _puff(end * (.08 + .17 * i), 22 + 22 * _strewn(i, 3), .5 + .3 * _strewn(i, 4), 0xffe4f4fc, 0xffffffff);
          }
          land_(88, 12, 2, 0xff8ac85a);
          land_(100, 8, 5, 0xff6ab048);
          for (int i = 0; i < end / 12; i++) {
            for (int j = 0; j < 3; j++) {
              final u = i * 12.0 + j * 5, v = 122.0 + j * 11;
              if ((u - x).abs() < 92 && j == 0) continue;
              box(u, v, 8, 3, 0xff7a4a2a);
              box(u + 2, v - 6, 3, 6, 0xff3f8a34);
              if ((i + j) % 3 == 0) box(u + 1, v - 9, 5, 5, 0xffff8a2a);
            }
          }
          for (double u = 0; u < end; u += 16) {
            if ((u - x).abs() < 74) continue;
            box(u, 98, 4, 16, 0xfff8f0e0);
          }
          box(0, 101, x - 74, 3, 0xfff8f0e0);
          box(x + 78, 101, end, 3, 0xfff8f0e0);
          place(x, 116, 1.05, () {
            box(-36, -40, 72, 40, 0xffc8342a);
            shape(0xffa8241e, 'M-42-38L-28-62L0-76L28-62L42-38Z');
            shape(0xffd8443a, 'M-36-40L-24-59L0-71L24-59L36-40Z');
            box(-13, -28, 26, 28, 0xff7a1a18);
            line(-12, -27, 12, -1, 0xfff8f0e0, 2.4);
            line(12, -27, -12, -1, 0xfff8f0e0, 2.4);
            box(-14, -29, 28, 2.4, 0xfff8f0e0);
            box(-7, -54, 14, 10, 0xfff8f0e0);
            round(42, -62, 20, 62, 9, 0xffb8c4d0);
            box(42, -42, 20, 3, 0xff8a98a8);
            box(42, -22, 20, 3, 0xff8a98a8);
          });
          place(x - 96 * fit, 112, 1, () {
            poly(0xfff0e4d0, [-7, 0, -3, -48, 3, -48, 7, 0]);
            box(-3, -14, 6, 14, 0xff8a5a34);
          });
        });
        c.save();
        c.translate(snap(x - 96 * fit), 64);
        final turn = step % 3;
        pixels(2 + turn, () {
          c.save();
          c.rotate(turn * pi / 6);
          ring(4, (_) {
            line(0, 0, 0, -28, 0xff8a5a34, 2);
            box(0, -28, 9, 20, 0xfffff8ea);
          });
          c.restore();
          disc(0, 0, 3, 0xff8a5a34);
        }, at: const Rect.fromLTRB(-32, -32, 32, 32));
        c.restore();
        for (final (i, u) in [92.0, -148.0].indexed) {
          final eat = (time * 4 + i).floor() % 2;
          bit(6 + eat, x + u * fit, 122, const Rect.fromLTRB(-26, -30, 26, 8), () {
            round(-18, -20, 34, 18, 5, 0xffffffff);
            shape(0xff2a2430, 'M-10-20H2L0-12L-8-10ZM8-14H16V-6L10-4Z');
            for (final v in [-15.0, -8.0, 6.0, 12.0]) {
              box(v, -4, 4, 9, 0xffffffff);
            }
            final h = eat * 8.0;
            round(-26, -24 + h, 13, 12, 3, 0xffffffff);
            box(-26, -16 + h, 7, 5, 0xffffa8b8);
            box(-20, -21 + h, 2, 3, 0xff2a2430);
            line(16, -16, 21, -6, 0xffffffff, 2);
          });
        }
      case 'pixel-dragon':
        pixels(1, () {
          _ramp([0xff1a0a1c, 0xff34101e, 0xff5a1a1c, 0xff8a2c1a, 0xffc84a1a]);
          for (int i = 0; i < end / 46; i++) {
            final u = i * 46.0 + 20 * _strewn(i, 2), h = 24 + 46 * _strewn(i, 3);
            poly(0xff22101a, [u - 18, 0, u, h, u + 18, 0]);
            poly(0xff22101a, [u - 24, 150, u + 6, 130 - h * .7, u + 30, 150]);
          }
          box(0, 130, end + 4, 24, 0xffff6a1a);
          for (int i = 0; i < end / 14; i++) {
            box(end * _strewn(i, 6), 131 + 16 * _strewn(i, 7), 12, 2, i.isEven ? 0xffffd84a : 0xffd83a10);
          }
          poly(0xff3a2430, [x - 80, 132, x - 66, 120, x + 104, 118, x + 118, 134]);
          round(end * .24 - 40, 122, 104, 12, 3, 0xff3a2430);
        });
        bit(2 + (time * 4).floor() % 2, x + 16, 78, const Rect.fromLTRB(-86, -72, 100, 44), () {
          final up = (time * 4).floor() % 2;
          shape(0xff2a7a4a, up == 0 ? 'M20-12L44-70L56-44L74-58L78-32L96-34L72 4Z' : 'M20-12L56-44L66-22L84-28L82-8L98-2L70 12Z');
          shape(0xff1c5a38, up == 0 ? 'M20-12L44-70L48-20Z' : 'M20-12L56-44L54-6Z');
          shape(0xff3fae5a, 'M-26-30C-10-34 6-24 14-8C34-10 62 2 70 26C84 30 92 24 98 16C98 36 78 44 60 42H-6C-14 30-8 16-6 4C-10-4-18-8-26-8Z');
          shape(0xfff4d88a, 'M-6 4C-8 16-14 30-6 42H14C6 28 6 14 4-2Z');
          shape(0xff3fae5a, 'M-70-22C-64-40-40-46-24-38L-10-52L-12-32C-14-18-28-8-42-10L-62-12Z');
          shape(0xff2a7a4a, 'M-66-12L-42-10L-46-3H-60Z');
          for (int i = 0; i < 4; i++) {
            poly(0xfff8f4e0, [-64.0 + i * 6, -13, -58.0 + i * 6, -13, -61.0 + i * 6, -8]);
          }
          box(-42, -33, 6, 6, 0xffffe04a);
          box(-40, -33, 2, 6, 0xff1a0a1c);
          for (int i = 0; i < 6; i++) {
            poly(0xffffa03a, [4.0 + i * 11, -14.0 + i * 5, 11.0 + i * 11, -23.0 + i * 5, 14.0 + i * 11, -10.0 + i * 5]);
          }
        });
        for (int i = 0; i < 14; i++) {
          final t = (time * 4 + i / 14) % 1, s = snap(4 + 14 * t);
          box(snap(x - 56 - 100 * t * max(.7, fit)), snap(62 + 34 * t + 18 * (_strewn(i, 3) - .5) * t * 2), s, s, t < .4 ? 0xfffff0a0 : t < .7 ? 0xffffa03a : 0xffe0481a);
        }
        bit(5, end * (narrow ? .22 : .3), 98 - 2.0 * two, const Rect.fromLTRB(-28, -52, 32, 28), () => _knight(0xffc8d4e8, 0xff3f7ae0));
      case 'pixel-snow':
        pixels(1, () {
          _ramp([0xff0c1236, 0xff14204e, 0xff1f3468, 0xff34507f]);
          _specks((end / 9).round(), 0xffe8f0ff);
          for (int i = 0; i < 3; i++) {
            for (double u = 0; u < end; u += 4) {
              final v = 24.0 + i * 13 + 9 * sin(u * .021 + i * 1.7);
              box(u, v, 4, 22 + 6 * sin(u * .11), _thin(const [0xff4affb8, 0xff5ac8ff, 0xffb07aff][i], .28));
            }
          }
          for (int i = 0; i < end / 20; i++) {
            final u = end * _strewn(i, 4), h = 34 + 34 * _strewn(i, 5);
            if ((u - x).abs() < 70) continue;
            pine(u, 126, h, i.isEven ? 0xff1a4a4e : 0xff143a42);
            pine(u, 126 - h * .56, h * .44, 0xffe4f0ff);
          }
          land_(124, 5, 2, 0xffd8e6f8);
          land_(136, 4, 5, 0xfff4f9ff);
          place(x, 106, 1.14, () {
            _cabin(0xff8a4a2a, 0xff5a2c1c, 0xffffcf6a);
            shape(0xfff4f9ff, 'M-44-10L-24-35H22L44-10L36-13H-36Z');
          });
          place(x - 84 * fit, 116, .62, _snowman);
        });
        glow(x, 108, 60, 0x44ffcf6a);
        for (int i = 0; i < 6; i++) {
          final t = (time + i / 6) % 1, s = snap(4 + 8 * t);
          box(snap(x - 14 + 10 * sin(t * 6)), snap(62 - 46 * t), s, s, _thin(0xffd8e4f4, .7 * (1 - t)));
        }
        for (int i = 0; i < end / 11; i++) {
          final t = (time + _strewn(i, 6)) % 1;
          box(snap(end * _strewn(i, 7) + 8 * sin(phase + i)), snap(-4 + 158 * t), i % 4 == 0 ? 4 : 2, i % 4 == 0 ? 4 : 2, 0xffffffff);
        }
      case 'pixel-city':
        pixels(1, () {
          _ramp([0xff0a0a24, 0xff14143a, 0xff241a54, 0xff3a2068], to: 120);
          _blocksRow(118, 40, 86, 0xff1e1a4a, 3, lamp: 0xff5a5ac8, wide: 34);
          _blocksRow(118, 24, 62, 0xff141030, 7, lamp: 0xffffc86a, wide: 40);
          for (int i = 0; i < end / 80; i++) {
            final u = end * _strewn(i, 4), v = 62 + 30 * _strewn(i, 5), color = const [0xffff3f9a, 0xff2ff0ff, 0xffffd84a, 0xff7aff8a][i % 4];
            if ((u - x).abs() < 40) continue;
            glow(u + 7, v + 14, 30, _thin(color, .4));
            round(u, v, 14, 30, 3, 0xff0c0a1e);
            round(u + 1, v + 1, 12, 28, 3, color, 2);
            i.isEven ? disc(u + 7, v + 9, 3, color) : box(u + 4, v + 6, 6, 5, color);
            box(u + 4, v + 16, 6, 2, color);
            box(u + 4, v + 21, 6, 2, color);
          }
          box(0, 118, end + 4, 36, 0xff1a1636);
          box(0, 118, end + 4, 2, 0xff4a4488);
          for (int i = 0; i < end / 9; i++) {
            box(end * _strewn(i, 8), 122 + 26 * _strewn(i, 9), 6 + 22 * _strewn(i, 2), 2, _thin(const [0xffff3f9a, 0xff2ff0ff, 0xffffd84a][i % 3], .5));
          }
        });
        bit(2 + two, x, 100, const Rect.fromLTRB(-34, -46, 34, 30), () {
          line(0, -30, 0, 0, 0xffd8dcea, 2);
          shape(0xffff4a6a, 'M-32-22C-28-46 28-46 32-22L24-26L16-22L8-26L0-22L-8-26L-16-22L-24-26Z');
          shape(0xffff8a9a, 'M-24-26C-22-38-8-43 0-42C-10-38-14-32-16-24Z');
          box(-6, -14, 12, 9, 0xffffd0b0);
          box(-7, -17, 14, 5, 0xff2a1a34);
          round(-9, -5, 18, 19, 3, 0xffffc83a);
          box(-6, 14, 5, two == 0 ? 10 : 7, 0xff2a3a6a);
          box(2, 14, 5, two == 0 ? 7 : 10, 0xff2a3a6a);
        });
        for (int i = 0; i < end / 7; i++) {
          final t = (time * 5 + _strewn(i, 6)) % 1;
          box(snap(end * _strewn(i, 7) - 8 * t), snap(-12 + 150 * t), 2, 10, 0x77a8c8ff);
        }
      case 'pixel-castle':
        pixels(1, () {
          _ramp([0xff1c1444, 0xff3a2468, 0xff6a3a84, 0xffa85a8a, 0xffe88a7a], to: 126);
          _specks((end / 14).round(), 0xfffff0e0, to: 60);
          disc(x + 92 * fit, 46, 26, 0xfffff0c8);
          disc(x + 86 * fit, 40, 5, 0xffecd8a8);
          disc(x + 100 * fit, 54, 7, 0xffecd8a8);
          peaks(130, 60, 110, 3, 0xff4a2a68, 0xff5e3878);
          land_(126, 10, 1, 0xff2a1a44);
          poly(0xff1c1034, [x - 130, 152, x - 70, 118, x - 40, 108, x + 46, 108, x + 80, 122, x + 140, 152]);
          place(x, 112, narrow ? 1 : 1.12, () {
            const wall = 0xff5a4a7a, dark = 0xff43365f, lamp = 0xffffc84a;
            void keep(double u, double w, double h, bool roof) {
              box(u - w / 2, -h, w, h, wall);
              box(u, -h, w / 2, h, dark);
              for (double v = u - w / 2 - 2; v < u + w / 2 + 1; v += 7) {
                box(v, -h - 5, 4, 6, wall);
              }
              if (roof) poly(0xffa83a5a, [u - w * .7, -h - 3, u, -h - w * 1.5, u + w * .7, -h - 3]);
              box(u - 2, -h + 9, 4, 8, lamp);
              if (h > 50) box(u - 2, -h + 25, 4, 8, lamp);
            }

            keep(-48, 18, 40, true);
            keep(48, 18, 40, true);
            box(-48, -26, 96, 26, wall);
            for (double v = -40; v < 40; v += 8) {
              box(v, -30, 4, 5, wall);
            }
            keep(-20, 20, 58, true);
            keep(22, 18, 52, true);
            keep(0, 24, 70, false);
            c.drawPath(_window(0, 0, 9, 24), pen(0xff1c1034));
            for (int i = -1; i <= 1; i++) {
              box(i * 5.0 - 1, -18, 2, 18, 0xff8a7ab0);
            }
          });
        });
        final top = 112 - 74 * (narrow ? 1.0 : 1.12);
        bit(2 + (time * 6).floor() % 2, x, top, const Rect.fromLTRB(-4, -26, 30, 2), () {
          box(-1, -24, 2, 26, 0xffd8d0e8);
          shape(0xffffb83a, (time * 6).floor().isEven ? 'M1-24L14-21L26-24V-12L14-9L1-12Z' : 'M1-24L14-26L26-22V-10L14-14L1-12Z');
        });
        for (int i = 0; i < 6; i++) {
          final t = (time + i / 6) % 1, flap = ((time * 24).floor() + i) % 2;
          bit(4 + flap, end * t, 26 + 34 * _strewn(i, 5) + 8 * sin(phase * 2 + i), const Rect.fromLTRB(-10, -6, 10, 6), () {
            shape(0xff1c1034, flap == 0 ? 'M0 2L-9-5L-6 1L0 4L6 1L9-5Z' : 'M0-1L-9 4L-4-1L0-3L4-1L9 4Z');
          });
        }
      default:
        return false;
    }
    return true;
  }
}
