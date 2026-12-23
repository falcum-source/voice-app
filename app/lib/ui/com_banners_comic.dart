part of 'card_styles.dart';

/// Banners like torn comic covers and pages of a manga.
extension _ComicBanners on _BannerArt {
  /// A page in [paper], torn open to show [behind] printed with [dots]; [inside] is drawn in the hole. [kind] 0: a
  /// strip right across, 1: everything on the right, 2: a hole in the middle.
  void _ripped(int kind, int paper, int behind, int dots, int seed, void Function() inside) {
    box(0, 0, end, 150, paper);
    final soft = _mix(paper, 0xffffffff, .1);
    _dots(Rect.fromLTRB(0, 0, end, 150), soft, 7, (x, y) => .85 * (y / 150) * (1 - .6 * (x / end)));
    List<double> hole(double grow, int s) => switch (kind) {
      0 => [
        ..._torn(-8, 34 - grow, end + 8, 14 - grow, 5, s),
        ..._torn(end + 8, 118 + grow, -8, 136 + grow, 5, s + 3),
      ],
      1 => [
        ..._torn(end * .3 - grow * 2, 156, end * .42 - grow, -6, 5, s),
        ..._torn(end + 8, -6 - grow, end + 8, 156, 1, s + 3),
      ],
      _ => [
        for (int i = 0; i < 22; i++)
          ...() {
            final a = i * pi / 11, r = 1 + .16 * (any(i, s) - .5) * 2;
            return [mid + cos(a) * (168 * fit.clamp(.62, 1) * r + grow), 75 + sin(a) * (66 * r + grow)];
          }(),
      ],
    };
    poly(0x55000000, [for (final (i, v) in hole(9, seed).indexed) v + (i.isEven ? 3 : 5)]);
    poly(0xffffffff, hole(6, seed));
    final opening = _points(hole(0, seed + 5));
    c.drawPath(opening, pen(behind));
    c.save();
    c.clipPath(opening);
    _dots(Rect.fromLTRB(0, 0, end, 150), dots, 8, (x, y) => (x - mid).abs() / (end * .5) * 1.1 - .12);
    inside();
    c.restore();
  }

  /// Letters with a hard shadow, tilted like on a cover.
  void _title(String text, double x, double y, double size, int color, int shadow, {double lean = -.18, double turn = -.05}) {
    c.save();
    c.translate(x, y);
    c.rotate(turn);
    words(text, 4, 4, size, shadow, lean: lean, spacing: size * .02);
    words(text, 0, 0, size, shadow, lean: lean, spacing: size * .02, width: size * .16);
    words(text, 0, 0, size, color, lean: lean, spacing: size * .02);
    c.restore();
  }

  /// Slanted panels between [cuts] (from 0 to 1), each drawn by [art].
  void _frames(List<double> cuts, int ink, void Function(int i, Rect area) art, {int paper = 0xffffffff}) {
    box(0, 0, end, 150, paper);
    for (int i = 0; i < cuts.length - 1; i++) {
      final lean = i.isEven ? 14.0 : -14.0;
      final l = i == 0 ? -40.0 : end * cuts[i] + 3, r = i == cuts.length - 2 ? end + 40 : end * cuts[i + 1] - 3;
      final edge = _points([l + lean, 6, r - lean, 6, r + lean, 144, l - lean, 144]);
      c.save();
      c.clipPath(edge);
      art(i, Rect.fromLTRB(max(l, 0), 6, min(r, end), 144));
      c.restore();
      c.drawPath(edge, pen(ink, 2.6));
    }
  }

  void _skull(int bone, int dark) {
    shape(bone, 'M0-44C30-44 42-24 38-4C36 8 28 12 26 20L22 34H-22L-26 20C-28 12-36 8-38-4C-42-24-30-44 0-44Z');
    shape(_mix(bone, dark, .22), 'M10-43C32-40 42-22 38-4C36 8 28 12 26 20L22 34H12C20 14 28 0 26-14C24-30 18-38 10-43Z');
    twice(() {
      shape(dark, 'M6-2C10-12 26-14 30-6C30 8 20 12 12 10C6 8 4 4 6-2Z');
      line(7, 24, 7, 34, dark, 2);
      line(15, 23, 15, 34, dark, 2);
    });
    shape(dark, 'M0 8L6 18H-6Z');
    line(0, 24, 0, 34, dark, 2);
  }

  /// A bullet as big as [s], flying to the right.
  void _round(int brass, int tip, int dark) {
    round(-40, -11, 46, 22, 3, brass);
    round(-40, -11, 46, 7, 3, _mix(brass, 0xffffffff, .5));
    box(-46, -12, 7, 24, _mix(brass, 0xff000000, .3));
    box(-37, -11, 3, 22, dark);
    shape(tip, 'M6-11C24-11 38-6 46 0C38 6 24 11 6 11Z');
    shape(_mix(tip, 0xffffffff, .4), 'M6-11C24-11 38-6 46 0C34-5 22-6 6-6Z');
  }

  bool drawComic(String id) {
    final x = mid, bob = 3 * sin(phase), side = narrow ? .8 : 1.0;
    switch (id) {
      case 'one-tap':
        still(1, () => _ripped(0, 0xff131318, 0xffffc21a, 0xffe08a00, 3, () {
          _burst(Offset(x, 74), 74, 700, 44, 0xff131318, 5);
        }));
        // Out of the edge, and out of sight again behind the skull.
        final from = -60.0, bullet = from + (x + 8 - from) * time, tail = min(1, (1 - time) * 7);
        for (final (y, l, w) in [(35.0, 90.0, 2.4), (46.0, 140.0, 3.4), (57.0, 70.0, 2.0)]) {
          line(bullet - 30 - l * tail, y, bullet - 30, y, 0xccffffff, w);
        }
        place(bullet, 46, .8, () => _round(0xffe8a83a, 0xffb8c0d0, 0xff17141c));
        stand(2, x, 72, 1.04, () => _skull(0xfffff8ea, 0xff17141c));
        _sight(x - 1, 44 + bob * .4, 13, 0xffe8202c, 3.4);
        _title('ONE TAP', x + (narrow ? 0 : 190), narrow ? 124 : 98, narrow ? 32 : 46, 0xffffffff, 0xff131318);
      case 'no-mercy':
        still(1, () => _ripped(1, 0xff0c0c10, 0xffe3182d, 0xff7a0614, 7, () {
          _burst(Offset(x, 76), 90, 800, 36, 0xff0c0c10, 2);
          for (final turn in [-.62, .62]) {
            place(x, 78, 1.35, () {
              shape(0xfff4f4f8, 'M-5 30L-5-54L0-68L5-54L5 30Z');
              shape(0xffaab0c4, 'M0 30V-68L5-54V30Z');
              box(-15, 30, 30, 5, 0xff16141c);
              box(-4, 35, 8, 22, 0xff3a2a24);
            }, turn: turn);
          }
        }));
        stand(2, x, 78 + bob * .5, 1.24, () {
          _skull(0xffffffff, 0xff0c0c10);
          shape(0xffe3182d, 'M-39-22C-20-32 20-32 39-22L38-10C20-19-20-19-38-10Z');
          shape(0xffe3182d, 'M36-20L62-30L56-18L66-10L38-11Z');
        });
      case 'ace-up':
        still(1, () => _ripped(2, 0xff0f2a20, 0xffffe9c2, 0xffe0b070, 4, () {
          _burst(Offset(x, 74), 60, 400, 40, 0xff1f7a52, 8);
        }));
        for (int i = 0; i < 3; i++) {
          stand(2 + i, x - 6 + i * 21, 56 - i * 7 + bob * (.4 + i * .3), .98, () => _pokerCard(const [3, 1, 2][i], 'A'), turn: -.22 + i * .24, r: 32);
        }
        stand(6, x - 30, 116, 1.16, () {
          shape(0xff12141c, 'M-70 46L-34-22C-20-34 26-34 40-18L56 46Z');
          shape(0xff2a2e3e, 'M-34-22C-20-34 26-34 40-18L42-8C26-22-20-22-38-12Z');
          shape(0xffffffff, 'M-30-24C-16-34 22-34 36-22L38-14C22-26-16-26-33-16Z');
          disc(26, -4, 4, 0xffffd25a);
          disc(31, 10, 4, 0xffffd25a);
        });
      case 'last-round':
        still(1, () => _ripped(0, 0xff20130c, 0xffff7a1f, 0xffb53a00, 9, () {
          for (double u = -100; u < end; u += 60) {
            poly(0x33200a00, [u, 150, u + 26, 150, u + 100, 0, u + 74, 0]);
          }
        }));
        stand(2, x, 82, 1.1, () {
          shape(0xff14161e, 'M-24-26H24L34 58H-10Z');
          shape(0xff2c3040, 'M-24-26H-8L6 58H-10Z');
          for (int i = 0; i < 3; i++) {
            box(-4.0 + i * 3, -6.0 + i * 18, 18, 8, 0xff4a5068);
          }
          box(-28, -32, 56, 8, 0xff3a4058);
        });
        place(x, 38 - 4 * (.5 + .5 * sin(phase)), .92, () => _round(0xffffc94a, 0xffc8642a, 0xff20130c), turn: 0);
        _title('LAST ROUND', x + (narrow ? 0 : 196), narrow ? 122 : 76, narrow ? 26 : 34, 0xffffffff, 0xff20130c);
      case 'boom':
        still(1, () => _ripped(2, 0xff2a0f52, 0xffffe03a, 0xffff9a1f, 2, () {
          c.drawPath(spark(x, 74, 150, points: 14, waist: .62), pen(0xffff6a2a));
          c.drawPath(spark(x, 74, 118, points: 14, waist: .62, turn: .2), pen(0xfffff6c8));
        }));
        final shake = .03 * sin(phase * 6);
        stand(2, x - 40 * side, 82, 1.02, () {
          disc(0, 4, 36, 0xff17121f);
          shape(0xff3a3350, 'M-30-8C-26-24-12-32 0-32C-12-26-20-16-22-2C-26-2-30-4-30-8Z');
          disc(12, 16, 24, 0x22000000);
          round(-10, -42, 20, 12, 3, 0xff3a3350);
          c.drawPath(_shapeOf('M0-42C2-56 18-54 22-62'), pen(0xffc8a878, 3.4));
        }, turn: shake);
        for (int i = 0; i < 3; i++) {
          c.drawPath(spark(x - 18 * side, 19, 16 - i * 4 + 4 * sin(phase * 6 + i), points: 8, waist: .4, turn: i * .3), pen(const [0xffff4a2a, 0xffffc02a, 0xffffffff][i]));
        }
        _title('BOOM!', x + 46 * side, 88, narrow ? 34 : 44, 0xffff2f4a, 0xff17121f, turn: -.1);
      case 'hard-carry':
        still(1, () => _ripped(1, 0xff0d1b3e, 0xff3f8cff, 0xff1a4ab0, 6, () {
          _burst(Offset(x + 20, 70), 110, 800, 40, 0xff9fd0ff, 3);
          box(0, 128, end, 30, 0xff0d1b3e);
        }));
        final lift = 4 * sin(phase * 2);
        stand(2, x - 34, 98, 1.1, () {
          shape(0xffffc22a, 'M-46 18V-10H-18L-14-44H14L20 18Z');
          shape(0xffd8901a, 'M8 18L2-44H14L20 18Z');
          shape(0xff0d1b3e, 'M-10-38H8L12-12H-13Z');
          shape(0xff9fd0ff, 'M-8-35H0L-8-15H-11Z');
          box(24, -52, 6, 78, 0xff2a3a66);
          box(-50, 12, 78, 10, 0xff2a3a66);
          for (final u in [-32.0, 12.0]) {
            disc(u, 24, 11, 0xff0a1024);
            disc(u, 24, 5, 0xffc8d4ee);
          }
        });
        place(x + 46, 104 + lift, 1, () {
          still(3, () {
            box(-46, 6, 66, 5, 0xffc8d4ee);
            for (final (u, v, color) in [(-18.0, -18.0, 0xffe8425a), (8.0, -18.0, 0xff3fc88a), (-18.0, -42.0, 0xffa86aff), (8.0, -42.0, 0xffff9a3a)]) {
              round(u - 12, v, 24, 23, 3, color);
              round(u - 12, v, 24, 23, 3, 0x33000000, 2);
              shape(0xddffffff, 'M${u - 6} ${v + 14}C${u - 6} ${v + 3} ${u + 6} ${v + 3} ${u + 6} ${v + 14}Z');
              box(u - 7, v + 13, 14, 3, 0xddffffff);
            }
            place(-5, -58, .5, () => _goldCrown(0xffffe39a, 0xffd89a2a, 0xffe8425a));
          }, at: const Rect.fromLTRB(-50, -80, 40, 20));
        });
      case 'glitch':
        final jump = (time * 20).floor();
        still(1, () {
          box(0, 0, end, 150, 0xff0c0a16);
          for (int i = 0; i < end / 8; i++) {
            final u = end * _strewn(i, 3), v = 150 * _strewn(i, 4), w = 10 + 70 * _strewn(i, 5);
            box(u, v, w, 2 + 5 * _strewn(i, 6), _thin(const [0xffff2f6a, 0xff2ff0ff, 0xfff4f04a][i % 3], .5));
          }
          for (double y = 0; y < 150; y += 3) {
            box(0, y, end, 1, 0x33000000);
          }
        });
        void face(int color) {
          disc(0, 0, 44, color);
          oval(-14, -10, 5, 10, 0xff0c0a16);
          oval(14, -10, 5, 10, 0xff0c0a16);
          c.drawPath(_shapeOf('M-24 12C-14 32 14 32 24 12'), pen(0xff0c0a16, 5));
        }
        for (final (part, dx, color) in [(2, -6.0, 0xffff2f6a), (3, 6.0, 0xff2ff0ff), (4, 0.0, 0xfffff24a)]) {
          stand(part, x + dx * (1 + _strewn(jump, part)), 75, 1.2, () => face(color));
        }
        for (int i = 0; i < 4; i++) {
          final v = 26 + 96 * _strewn(jump + i, 7), h = 4 + 12 * _strewn(jump, i), shift = 36 * (_strewn(jump * 3 + i, 9) - .5);
          c.save();
          c.clipRect(Rect.fromLTRB(x - 100, v, x + 100, v + h));
          box(x - 100, v, 200, h, 0xff0c0a16);
          stand(4, x + shift, 75, 1.2, () => face(0xfffff24a));
          c.restore();
        }
      case 'zero-fear':
        still(1, () => _ripped(0, 0xff0a0a0c, 0xff16161c, 0xff2c2c36, 5, () {}));
        final open = 7 + 3 * sin(phase);
        c.save();
        c.translate(x, 76);
        c.scale(narrow ? .74 : 1.2);
        shape(0xffa8142a, 'M-128-26C-60 4 60 4 128-26C104 34 50 56 0 56C-50 56-104 34-128-26Z');
        for (int i = -6; i <= 6; i++) {
          final u = i * 18.0, top = -24 + (1 - (u / 128) * (u / 128)) * 24, low = 50 - (u / 118) * (u / 118) * 58;
          final long = 24 - i.abs() * 1.4;
          poly(0xfffffaf0, [u - 9.4, top - 2, u + 9.4, top - 2, u + 1, top + long - open * .4]);
          poly(0xffe0d8cc, [u + 2, top - 2, u + 9.4, top - 2, u + 1, top + long - open * .4]);
          if (i.abs() < 6) poly(0xfffffaf0, [u - 1, low + 3 + open * .3, u + 17, low + 1 + open * .3, u + 9, low - long * .8 + open * .5]);
        }
        c.drawPath(_shapeOf('M-128-26C-60 4 60 4 128-26C104 34 50 56 0 56C-50 56-104 34-128-26Z'), pen(0xffffffff, 3));
        twice(() => c.drawPath(_shapeOf('M118-34C128-32 134-26 136-18'), pen(0xffffffff, 3)));
        c.restore();
      case 'fast-hands':
        still(1, () => _ripped(1, 0xff10202a, 0xff2fe0c0, 0xff0a8a80, 8, () {
          for (int i = 0; i < 26; i++) {
            final v = 150 * _strewn(i, 2);
            poly(0x88ffffff, [end * .3, v, end, v - 20, end, v - 17]);
          }
        }));
        for (int i = 0; i < 4; i++) {
          final slip = 7 * sin(phase * 2 + i * 1.3);
          stand(2, x - 66 + i * 44 + slip, 104 - i * 20 - slip * .3, .98 - i * .06, () {
            shape(0xff10202a, 'M-46 0L-10-13L46 0L-10 13Z');
            shape(0xffe8f4f8, 'M-6-10L44 0L-10 0Z');
            shape(0xff9fb8c4, 'M-6 10L44 0L-10 0Z');
            box(-40, -4, 34, 8, 0xff10202a);
            disc(-46, 0, 8, 0xff10202a, 4);
            for (int j = 0; j < 4; j++) {
              line(-36.0 + j * 7, -4, -33.0 + j * 7, 4, 0xffff5a5a, 2);
            }
          }, turn: -.3);
        }
      case 'mvp':
        still(1, () => _ripped(2, 0xff1a1040, 0xffff5fa8, 0xffffb0d4, 3, () {
          _beams(x, 74, 18, 0x44ffffff);
        }));
        stand(2, x - 62 * side, 74, 1.02, () {
          shape(0xff3f7cff, 'M-26-64H-6L8-8L-10-4Z');
          shape(0xff1f4ac8, 'M26-64H6L-8-8L10-4Z');
          disc(0, 16, 34, 0xffd8901a);
          disc(0, 16, 29, 0xffffd24a);
          disc(0, 16, 23, 0xffe8a82a, 2);
          c.drawPath(spark(0, 17, 21, points: 5, waist: .46), pen(0xfffff6d0));
        }, turn: .05 * sin(phase));
        _title('MVP', x + 42 * side, 76, narrow ? 52 : 70, 0xffffffff, 0xff1a1040);
        for (int i = 0; i < 4; i++) {
          gleam(x - 90 + i * 60, 30 + 80 * _strewn(i, 3), 13, 0xffffffff, shift: i * 1.7);
        }
      case 'street-king':
        still(1, () {
          back(_Land.bricks, const _Hue(0xff1b1826, 0xff4a4360, 0xff8f86b8, 0xff100e18), 3);
          for (final (color, y, w) in [(0xffff2f7a, 84.0, 17.0), (0xffffd22a, 92.0, 7.0)]) {
            c.drawPath(
              Path()
                ..moveTo(x - 170 * fit, y + 16)
                ..cubicTo(x - 90 * fit, y - 34, x + 60 * fit, y + 46, x + 178 * fit, y - 20),
              pen(color, w),
            );
          }
          for (int i = 0; i < 8; i++) {
            final u = x - 140 * fit + i * 40 * fit;
            line(u, 88, u, 104 + 34 * _strewn(i, 5), i.isEven ? 0xffff2f7a : 0xffffd22a, 3);
          }
          c.save();
          c.translate(x, 60);
          c.scale(1.5);
          c.drawPath(_shapeOf('M-32 22L-38-14L-18 4L0-26L18 4L38-14L32 22Z'), pen(0xff14101c, 13));
          c.drawPath(_shapeOf('M-32 22L-38-14L-18 4L0-26L18 4L38-14L32 22Z'), pen(0xffffffff, 7));
          c.drawPath(_shapeOf('M-32 22L-38-14L-18 4L0-26L18 4L38-14L32 22Z'), pen(0xffffd22a));
          c.restore();
        });
        stand(2, x + 112 * fit, 96 + bob, .84, () {
          round(-14, -24, 28, 62, 5, 0xff2fd0ff);
          round(4, -24, 10, 62, 5, 0xff1a90c0);
          box(-14, -6, 28, 20, 0xffffffff);
          c.drawPath(spark(0, 4, 9, points: 5, waist: .46), pen(0xffff2f7a));
          shape(0xffd8dcea, 'M-12-24C-12-34 12-34 12-24Z');
          box(-5, -40, 10, 8, 0xffffffff);
        }, turn: .22);
        for (int i = 0; i < 12; i++) {
          final t = (time * 3 + i / 12) % 1;
          disc(x + 112 * fit - 8 - 60 * t, 52 + bob + (i % 5 - 2) * 9 * t, 1.6 + 2 * t, _thin(0xff2fd0ff, .8 * (1 - t)));
        }
      case 'sticker-bomb':
        still(1, () {
          box(0, 0, end, 150, 0xff1e2230);
          final arts = <void Function()>[
            () => _heart(0, 4, 2.6, 0, 0xffff5f8f, 0xffff5f8f),
            () => c.drawPath(_bolt(0, -36, 72, 6), pen(0xffffd22a)),
            () {
              disc(0, 0, 32, 0xffffe04a);
              oval(-10, -7, 4, 7, 0xff1e2230);
              oval(10, -7, 4, 7, 0xff1e2230);
              c.drawPath(_shapeOf('M-16 8C-9 20 9 20 16 8'), pen(0xff1e2230, 4));
            },
            () => place(0, 0, .8, () => _skull(0xffffffff, 0xff1e2230)),
            () => _starShape(0xffffb03a, 0xffff7a2a, 38),
            () => words('GG', 0, 0, 46, 0xff2fe0c0, lean: -.2),
            () => place(0, 0, .74, () => _goldCrown(0xffffe39a, 0xffd89a2a, 0xffe8425a)),
            () => place(0, -8, .8, () => _campfire(0xffff4a2a, 0xffffb02a)),
            () => place(0, 0, .8, () => _allSeeing(0xff3fb8ff, 0xff14182a, 0xffffffff)),
            () => _blossom(0, 0, 34, 8, 2, 0xffff9fd0, 0xffffd6ea, 0xffffd24a),
          ];
          int n = 0;
          for (int j = 0; j < 3; j++) {
            for (double u = -10 + j * 26; u < end + 30; u += 62) {
              final i = (n * 7 + j * 3) % arts.length, s = .66 + .3 * _strewn(n, 4);
              place(u + 14 * _strewn(n, 5), 26 + j * 50 + 12 * _strewn(n, 6), s, () {
                final color = const [0xffffffff, 0xffeef2ff, 0xfffff4dc][n % 3];
                _strewn(n, 8) > .5 ? disc(0, 0, 45, 0x44000000) : round(-43, -43, 90, 90, 14, 0x44000000);
                _strewn(n, 8) > .5 ? disc(0, -2, 44, color) : round(-44, -46, 88, 88, 14, color);
                arts[i]();
              }, turn: .7 * (_strewn(n, 7) - .5));
              n++;
            }
          }
        });
        final shine = -80 + (end + 160) * (time * 1.0);
        poly(0x33ffffff, [shine, 0, shine + 44, 0, shine - 16, 150, shine - 60, 150]);
      case 'rival':
        const ink = 0xff101018;
        still(1, () => _frames(narrow ? const [0, .5, 1] : const [0, .36, .64, 1], ink, (i, at) {
          final left = i == 0, last = i == (narrow ? 1 : 2);
          if (!left && !last) {
            box(at.left - 20, 0, at.width + 40, 150, 0xffffffff);
            _burst(at.center, 26, 300, 46, ink, 4);
            return;
          }
          final color = left ? 0xff2f7cff : 0xffff6a1f;
          box(at.left - 20, 0, at.width + 40, 150, color);
          _dots(at, _mix(color, 0xffffffff, .5), 7, (x, y) => 1 - y / 100);
          final cx = left ? at.right - 74 * (narrow ? .9 : 1.3) : at.left + 74 * (narrow ? .9 : 1.3);
          _eye(cx, 82, narrow ? 44 : 60, iris: color, glow: 0xffffffff, fierce: true, flip: left);
          final way = left ? 1.0 : -1.0;
          poly(ink, [cx + way * 66, 66, cx - way * 40, 30, cx - way * 72, 26, cx - way * 30, 44]);
          for (int j = 0; j < 7; j++) {
            final u = cx - way * (90 - j * 26);
            poly(ink, [u - 14, -4, u + 14, -4, u + way * 16, 34 + 16 * _strewn(j, 3)]);
          }
        }));
        final at = narrow ? end * .5 : end * .5;
        c.drawPath(_bolt(at + 6, 4, 142, 0), pen(ink, 9)..strokeJoin = StrokeJoin.round);
        c.drawPath(_bolt(at + 6, 4, 142, 0), pen(_mix(0xffffe04a, 0xffffffff, .5 + .5 * sin(phase * 3))));
      case 'rooftop':
        const ink = 0xff16182a;
        still(1, () => _frames(narrow ? const [0, 1] : const [0, .26, .8, 1], ink, (i, at) {
          _wash([0xff8fc4ff, 0xffd8ecff, 0xffffffff]);
          for (int j = 0; j < 5; j++) {
            _puff(end * (.1 + .22 * j), 46.0 + 26 * _strewn(j, 2), .6 + .4 * _strewn(j, 3), 0xffd4e6fa, 0xffffffff);
          }
          if (!narrow && i != 1) {
            for (int j = 0; j < 5; j++) {
              c.drawPath(_shapeOf('M0 0C-6-8-14-8-20-3C-13-4-6-2 0 5C6-2 13-4 20-3C14-8 6-8 0 0Z').shift(Offset(at.left + 30 + 32.0 * j, 40.0 + 22 * (j % 3))), pen(ink));
            }
          }
          box(0, 118, end, 40, 0xff9aa4c0);
          box(0, 114, end, 6, ink);
          for (double u = -90; u < end; u += 13) {
            line(u, 114, u + 52, 62, _thin(ink, .8), 1);
            line(u + 52, 114, u, 62, _thin(ink, .8), 1);
          }
          for (double u = 10; u < end; u += 88) {
            box(u, 52, 5, 66, ink);
          }
          box(0, 58, end, 5, ink);
        }));
        stand(2, x, 96, 1.05, () {
          // Someone sitting on the edge, looking out.
          shape(ink, 'M-16 26C-22 8-20-8-10-14C0-18 14-14 18-2L26 18L46 20L48 28H18L12 14V34H-14Z');
          shape(0xffffffff, 'M-6-14L4-14L0 0Z');
          disc(3, -26, 12, 0xfff6d2b8);
          shape(ink, 'M-11-22C-16-40 4-46 14-36C20-34 18-26 14-24C12-32 2-34-2-28C-2-22-4-16-8-14Z');
          round(-34, 6, 18, 26, 4, 0xffe8425a);
        });
        final wind = phase;
        for (int i = 0; i < 3; i++) {
          final u = (end + 200) * ((time + i / 3) % 1) - 100;
          c.drawPath(
            Path()
              ..moveTo(u - 70, 30.0 + i * 16)
              ..quadraticBezierTo(u, 22 + i * 16 + 6 * sin(wind), u + 30, 32.0 + i * 16),
            pen(0xccffffff, 2),
          );
        }
      case 'after-school':
        const ink = 0xff3a1c24;
        still(1, () {
          back(_Land.plain, const _Hue(0xffc86a4a, 0xffffb27a, 0xfffff0c8, ink), 2);
          box(0, 0, end, 150, 0xfff7b98a);
          for (int i = 0; i * 150 < end + 150; i++) {
            final u = i * 150.0 - 20;
            box(u, 14, 126, 82, 0xffffe9b8);
            glow(u + 63, 70, 70, 0xccffffff);
            _puff(u + 40.0 + 30 * (i % 2), 60, .34, 0xffffd09a, 0xfffff8e4);
            box(u, 14, 126, 82, 0x00000000);
            round(u, 14, 126, 82, 2, ink, 4);
            line(u + 63, 14, u + 63, 96, ink, 3);
            poly(0x55fff4c8, [u, 96, u + 126, 96, u + 66, 150, u - 60, 150]);
          }
          box(0, 96, end, 4, ink);
          for (int i = 0; i * 96 < end + 60; i++) {
            final u = i * 96.0 + 10;
            box(u, 116, 58, 7, 0xffb06a3a);
            box(u, 116, 58, 2, 0xffffd8a0);
            line(u + 6, 123, u + 2, 152, ink, 3);
            line(u + 52, 123, u + 56, 152, ink, 3);
            box(u + 66, 104, 4, 30, 0xffb06a3a);
            box(u + 62, 128, 20, 4, 0xffb06a3a);
            line(u + 66, 132, u + 64, 152, ink, 2.4);
            line(u + 80, 132, u + 82, 152, ink, 2.4);
          }
          round(x - 18, 96, 30, 20, 4, 0xff5a7ac8);
          box(x + 20, 111, 24, 5, 0xffe8425a);
          box(x + 22, 106, 20, 5, 0xfff4f0e4);
        });
        for (final u in [-1.0, 1.0]) {
          final sway = 10 * sin(phase + u);
          c.drawPath(
            Path()
              ..moveTo(x + u * 104 - 24, 8)
              ..cubicTo(x + u * 104 - 24, 50, x + u * 104 - 30 + sway, 80, x + u * 104 - 24 + sway, 104)
              ..lineTo(x + u * 104 + 26 + sway, 104)
              ..cubicTo(x + u * 104 + 18 + sway, 80, x + u * 104 + 26, 50, x + u * 104 + 24, 8)
              ..close(),
            pen(0xe6fff6e6),
          );
          for (int i = 0; i < 4; i++) {
            c.drawLine(Offset(x + u * 104 - 14 + i * 10, 10), Offset(x + u * 104 - 16 + i * 11 + sway, 102), pen(0x66d89a6a, 1.6));
          }
        }
        falling((end / 30).round(), 0xaafffbe0, size: 1.4, up: true);
      case 'final-boss':
        const ink = 0xff0c0a12;
        still(1, () {
          box(0, 0, end, 150, 0xfff4f2f6);
          _burst(Offset(x, 60), 120, 900, 70, ink, 3);
          _dots(Rect.fromLTRB(0, 60, end, 150), 0xff9a94a8, 7, (x, y) => (y - 60) / 100);
          c.save();
          c.translate(x, 0);
          shape(ink, 'M-150 150C-140 90-112 60-70 52C-66 30-60 12-78-10H-30L-22 14L0 0L22 14L30-10H78C60 12 66 30 70 52C112 60 140 90 150 150Z');
          for (int i = 0; i < 12; i++) {
            final a = -pi + i * pi / 11;
            shape(ink, 'M${cos(a) * 120 - 10} 110L${cos(a) * 170} ${92 + sin(a) * 58}L${cos(a) * 120 + 10} 112Z');
          }
          c.restore();
          poly(ink, [0, 150, 0, 136, end * .3, 142, end, 132, end, 150]);
        });
        final hot = .7 + .3 * sin(phase * 2);
        for (final s in [-1.0, 1.0]) {
          c.save();
          c.translate(x + s * 24, 52);
          c.scale(s, 1);
          glow(4, 0, 34, _thin(0xffff2f4a, .7 * hot));
          shape(0xffff2f4a, 'M-14 6C-4-6 12-10 24-12C18 4 4 12-14 6Z');
          shape(0xffffffff, 'M-2 3C4-3 10-5 15-6C12 2 6 5-2 3Z');
          c.restore();
        }
        place(x, 86, 1, () => c.drawPath(_shapeOf('M-40-4L-28 8L-18-2L-8 9L2-2L12 9L22-2L32 8L42-5L30 18L-28 19Z'), pen(0xffffffff)));
        stand(2, x - 116 * fit, 124, .62, () {
          shape(0xffffffff, 'M-10 34L-6 4L-14 10L-18 4L-4-10C-4-14 6-14 8-10L20-22L24-17L10 2L14 34H4L2 16L-2 34Z');
          disc(2, -21, 8, 0xffffffff);
          shape(0xffff2f4a, 'M-6-10C-22-8-30-2-40 4C-28 6-18 2-8-2Z');
          line(21, -20, 48, -52, 0xffffffff, 4);
        });
      case 'ramen-break':
        const ink = 0xff2a1418;
        still(1, () => _frames(narrow ? const [0, 1] : const [0, .3, .82, 1], ink, (i, at) {
          box(at.left - 30, 0, at.width + 60, 150, const [0xffffc83a, 0xffff7a4a, 0xffffe6b0][narrow ? 1 : i]);
          _dots(at, narrow || i == 1 ? 0xffffa070 : 0xffffffff, 8, (x, y) => .9 - y / 170);
          if (!narrow && i == 0) {
            for (int j = 0; j < 6; j++) {
              c.drawPath(
                Path()
                  ..moveTo(at.left - 10, 20.0 + j * 21)
                  ..cubicTo(at.left + 70, -10.0 + j * 21, at.left + 130, 60.0 + j * 21, at.right + 40, 24.0 + j * 21),
                pen(0xfffff0b8, 9),
              );
              c.drawPath(
                Path()
                  ..moveTo(at.left - 10, 24.0 + j * 21)
                  ..cubicTo(at.left + 70, -6.0 + j * 21, at.left + 130, 64.0 + j * 21, at.right + 40, 28.0 + j * 21),
                pen(ink, 1.4),
              );
            }
          } else if (!narrow && i == 2) {
            place(at.center.dx, 76, 1.1, () {
              disc(0, 0, 34, 0xffffffff);
              ring(12, (_) => disc(0, -32, 6, 0xffffffff));
              final swirl = Path();
              for (int j = 0; j <= 60; j++) {
                final a = j / 60 * pi * 5, r = 26 * j / 60;
                j == 0 ? swirl.moveTo(0, 0) : swirl.lineTo(cos(a) * r, sin(a) * r);
              }
              c.drawPath(swirl, pen(0xffff5f8f, 6));
            });
          }
        }));
        for (int i = 0; i < 5; i++) {
          final t = (time + i / 5) % 1, u = x + (i - 2) * 20;
          c.drawPath(
            Path()
              ..moveTo(u, 62 - 40 * t)
              ..cubicTo(u - 11, 50 - 40 * t, u + 11, 42 - 40 * t, u, 28 - 40 * t),
            pen(_thin(0xffffffff, .9 * sin(t * pi)), 4),
          );
        }
        stand(2, x, 94, 1.16, () {
          line(8, -14, 66, -50, 0xffc8323a, 5);
          line(2, -18, 58, -58, 0xffc8323a, 5);
          oval(0, -12, 54, 16, 0xfffff4dc);
          oval(0, -11, 48, 12, 0xffe89a3a);
          for (int i = 0; i < 6; i++) {
            c.drawPath(_shapeOf('M-34 0C-22-10-12 8 0-2C12-10 22 6 34-2').shift(Offset(i * 1.0 - 4, -16.0 + i * 2)), pen(0xffffe9a0, 2.4));
          }
          oval(-20, -14, 13, 8, 0xffffffff);
          oval(-20, -14, 7, 5, 0xffffa62a);
          oval(20, -10, 14, 7, 0xffb0584a);
          oval(20, -10, 10, 4, 0xffe89a8a);
          shape(0xff2f7a4a, 'M-2-34L12-30L6-10L-6-14Z');
          shape(0xffd8303a, 'M-54-12C-52 22-30 38-20 40H20C30 38 52 22 54-12C40 6-40 6-54-12Z');
          shape(0xff9a1a2a, 'M20 40C30 38 52 22 54-12C48-4 38 0 28 2C30 16 26 32 14 40Z');
          for (int i = 0; i < 6; i++) {
            arc(-33.0 + i * 13, 17, 6, pi, pi, 0xffffe9c8, 2.2);
            arc(-33.0 + i * 13, 17, 2.4, pi, pi, 0xffffe9c8, 1.6);
          }
        });
      case 'speed-run':
        const ink = 0xff101420;
        still(1, () => _frames(narrow ? const [0, 1] : const [0, .74, 1], ink, (i, at) {
          box(at.left - 30, 0, at.width + 60, 150, i == 0 ? 0xffffffff : 0xffffe04a);
          if (i == 0) {
            for (int j = 0; j < 70; j++) {
              final v = 150 * _strewn(j, 2), l = 40 + 260 * _strewn(j, 3), u = end * _strewn(j, 4);
              poly(j % 5 == 0 ? 0xff2f8cff : ink, [u, v, u + l, v - .4, u + l, v + .8 + 1.8 * _strewn(j, 5)]);
            }
          }
        }));
        if (!narrow) {
          place(end * .875, 78, 1.06, () {
            disc(0, 0, 46, ink);
            disc(0, 0, 39, 0xffffffff);
            box(-6, -58, 12, 12, ink);
            ring(12, (_) => line(0, -36, 0, -30, ink, 2.4));
            c.save();
            c.rotate(phase * 2);
            line(0, 6, 0, -30, 0xffff2f4a, 3.4);
            c.restore();
            disc(0, 0, 4, ink);
          });
        }
        final run = 3 * sin(phase * 8);
        stand(2, narrow ? x : end * .5, 80 + run * .5, 1.36, () {
          shape(ink, 'M-52 22C-56 6-46-10-44-28L-16-34C-10-20 4-8 26-4C44-2 56 6 56 22Z');
          shape(0xff2f8cff, 'M-48 14C-50 4-42-10-40-24L-18-29C-12-16 4-4 26 0C40 2 50 6 51 14Z');
          shape(0xffffffff, 'M-52 14H56C58 22 56 28 50 28H-46C-52 28-54 22-52 14Z');
          shape(0xffff2f4a, 'M-40 2C-22 10 0 10 18 0C2 18-24 18-42 10Z');
          for (int i = 0; i < 4; i++) {
            line(-14.0 + i * 8, -20.0 + i * 5.6, -4.0 + i * 8, -24.0 + i * 5.6, 0xffffffff, 3);
          }
          line(-50, 21, 54, 21, 0xffb8c4dc, 2);
        }, turn: -.16 + .02 * run);
      case 'cat-paws':
        still(1, () {
          _wash([0xffffb6cf, 0xffffd9e6]);
          _dots(Rect.fromLTRB(0, 0, end, 150), 0xffffffff, 11, (x, y) => .95 - y / 150);
          for (int i = 0; i < end / 60; i++) {
            place(end * _strewn(i, 2), 14 + 60 * _strewn(i, 3), .34 + .2 * _strewn(i, 4), () {
              oval(0, 12, 17, 14, 0xffff86ad);
              for (final (u, v) in [(-20.0, -4.0), (-8.0, -16.0), (8.0, -16.0), (20.0, -4.0)]) {
                oval(u, v, 6.4, 8.6, 0xffff86ad);
              }
            }, turn: _strewn(i, 5) - .5);
          }
        });
        final n = (end / 118).ceil();
        for (int i = 0; i < n; i++) {
          final up = 12 * sin(phase + i * 2.1), color = const [0xfffffaf4, 0xff3a3440, 0xffffb46a, 0xffc9c4cc][i % 4];
          final u = end * (i + .62) / n;
          place(u, 104 - up, 1.02, () {
            shape(color, 'M-30 70V4C-32-26 32-26 30 4V70Z');
            shape(_mix(color, 0xff3a1c2c, .16), 'M14 70C20 40 20 4 12-16C24-14 30-8 30 4V70Z');
            oval(0, 10, 13, 11, 0xffff9fbd);
            for (final (a, b) in [(-18.0, -4.0), (-7.0, -12.0), (7.0, -12.0), (18.0, -4.0)]) {
              oval(a, b, 5, 6.4, 0xffff9fbd);
            }
          }, turn: .1 * sin(phase + i));
        }
      case 'cold-stare':
        const ink = 0xff0a1020;
        still(1, () => _frames(narrow ? const [0, 1] : const [0, .22, .86, 1], ink, (i, at) {
          box(at.left - 30, 0, at.width + 60, 150, i == 1 || narrow ? 0xffe4ecf8 : 0xff1c3c78);
          if (i == 1 || narrow) {
            _dots(at, 0xff9fb8dc, 6, (x, y) => (at.top + 90 - y).abs() / 90 - .1);
            final u = narrow ? x : at.center.dx + 20;
            _eye(u, 78, 78, iris: 0xff3f8cff, glow: 0xffc8f0ff, fierce: true);
            poly(ink, [u - 90, 62, u + 30, 30, u + 118, 20, u + 40, 42]);
            for (int j = 0; j < 12; j++) {
              final v = u - 190 + j * 36.0;
              poly(ink, [v - 18, -4, v + 18, -4, v - 6 + 22 * _strewn(j, 4), 22 + 34 * _strewn(j, 5)]);
            }
          } else {
            _snowflakesIn(at);
          }
        }));
        final rain = Path();
        for (int i = 0; i < end / 12; i++) {
          final t = (time * 3 + _strewn(i, 3)) % 1, u = end * _strewn(i, 4), v = -20 + 190 * t;
          rain
            ..moveTo(u, v)
            ..lineTo(u - 4, v + 22);
        }
        c.drawPath(rain, pen(0x885a86c8, 1.2));
      default:
        return false;
    }
    return true;
  }

  void _snowflakesIn(Rect at) {
    for (int i = 0; i < 7; i++) {
      place(at.left + at.width * _strewn(i, 2), at.top + at.height * _strewn(i, 3), .2 + .3 * _strewn(i, 4), () => _snowflake(0xffc8e0ff, 50), turn: i * 1.0);
    }
  }
}
