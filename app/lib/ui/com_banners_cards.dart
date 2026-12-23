part of 'card_styles.dart';

// A banner for each COM card: the card's own scene, opened up to the full width of a profile. The [_ComArt.still]
// parts here count from 200, as the pieces shared with the cards use the lower numbers.
extension _CardBanners on _BannerArt {
  void drawForCard() {
    switch (decor) {
      case CardDecor.comTide:
        _moonwake();
      case CardDecor.comAscent:
        _crimsonSteps();
      case CardDecor.comNeon:
        _neonRonin();
      case CardDecor.comFrost:
        _whiteout();
      case CardDecor.comEclipse:
        _goldenEclipse();
      case CardDecor.comDune:
        _longCaravan();
      case CardDecor.comTemple:
        _lostTemple();
      case CardDecor.comStorm:
        _stormwatch();
      case CardDecor.comOrbit:
        _orbitalDrop();
      case CardDecor.comGlass:
        _glassCathedral();
      case CardDecor.comStriker:
        _crossedSteel();
      case CardDecor.comVanguard:
        _shieldWall();
      case CardDecor.comAce:
        _wingedAce();
      case CardDecor.comElite:
        _amethystCrown();
      case CardDecor.comLegend:
        _goldenOath();
      default:
        break;
    }
  }

  // ---- Missions ----

  void _moonwake() {
    still(200, () {
      sky(const [Color(0xff061333), Color(0xff0a5479), Color(0xff50ede8)]);
      glow(mid + 54, 60, 170, 0x8844ecff);
      glow(mid + 54, 60, 104, 0xb644ecff);
      disc(mid + 54, 60, 47, 0x80a2fcff, .6);
      disc(mid + 54, 60, 41, 0xffcdffff);
      disc(mid + 42, 48, 28, 0x66ffffff);
    });
    stars((end / 7).round(), 0xccaeffff);
    for (int i = 0; i < 9; i++) {
      final x = end * any(i, 3) + 12 * sin(phase + i * .3), y = 52.0 + i * 11 % 47;
      line(x, y, x + 58, y, 0x552a99b6, 2);
      line(x + 24, y + 5, x + 96, y + 5, 0x442a99b6, 2);
    }
    still(201, () {
      peaks(117, 42, 92, 2, 0xff0e4568, 0xff14567b);
      peaks(117, 26, 61, 5, 0xff0c2e52, 0xff103a62);
      box(0, 116, end, 60, 0xff0a7290);
      fade(116, 134, 0xaa3fd0dc);
    }, top: 60);
    for (int i = 0; i < 14; i++) {
      final x = mid + 54 + 16 * sin(i * 4 + phase), width = 26 + 20 * cos(i + phase);
      line(x - width, 117 + i * 2, x + width, 117 + i * 2, 0xa9aafff8, 1.4);
    }
    // The rest of the fleet, far off, then the boat of the card.
    for (final (x, s) in [(.3, .34), (.38, .26), (.87, .42)]) {
      place(end * x + 3 * sin(phase + x * 9), 119, s, boat, fromX: 136, fromY: 128);
    }
    place(mid - 6, 124, 1.12, boat, fromX: 136, fromY: 122);
    for (int i = 0; i < 4; i++) {
      final path = swell(132 + i * 8, phase + i * 1.35, 5 + i * 1.3);
      c.drawPath(path, pen(const [0xff0c7596, 0xff104a71, 0xff0c4163, 0xff06223f][i]));
      c.drawPath(path, pen(0xbb6efafa, 1.3));
    }
    // Two breakers curling in from the ends.
    for (int side = 0; side < 2; side++) {
      c.save();
      if (side == 1) {
        c.translate(end, 6);
        c.scale(-1, 1);
      }
      c.translate(5 * sin(phase + side), 4 * cos(phase + side));
      still(202, () {
        final curl = Path()
          ..moveTo(-20, 116)
          ..cubicTo(38, 112, 46, 34, 128, 66)
          ..cubicTo(92, 60, 66, 112, 176, 158)
          ..lineTo(-20, 200)
          ..close();
        c.drawPath(curl, pen(0xff093962));
        for (int j = 0; j < 7; j++) {
          c.drawPath(
            Path()
              ..moveTo(-16, 122 + j * 7)
              ..quadraticBezierTo(34 + j * 6, 116 + j * 6, 72 + j * 2, 66 + j * 8),
            pen(0xff1998b4, 1.5),
          );
        }
        c.drawPath(curl, pen(0xff67f5f0, 2.4));
      }, at: const Rect.fromLTRB(-22, 40, 180, 160));
      for (int j = 0; j < 7; j++) {
        disc(106.0 + 7 * j, 60 - 9 * sin(j + .5 + phase), 2.8 - j * .3, 0xffc7fffc);
      }
      c.restore();
    }
  }

  void _torii(double x, double y, double s) => place(
    x,
    y,
    s,
    () {
      _mirrored(160, 0, () => poly(0xff270e17, [-61, 55, -49, 55, -54, 148, -69, 148]));
      _mirrored(160, 0, () => line(-50, 65, -55, 141, 0xfffa6238, 2));
      _mirrored(160, 0, () => box(-69, 124, 18, 26, 0xff140e18));
      gate();
    },
    fromX: 160,
    fromY: 148,
  );

  void _crimsonSteps() {
    still(200, () {
      sky(const [Color(0xff85192e), Color(0xfff64432), Color(0xffffcb7c)]);
      glow(mid, 80, 190, 0xffff9a43);
      disc(mid, 80, 60, 0xaaffffd0, .8);
      disc(mid, 80, 53, 0xffffe2a2);
    });
    for (int i = 0; i < 12; i++) {
      final x = end * any(i, 1) + 17 * cos(phase + i * .25), y = 34.0 + i * 17 % 58;
      line(x, y, x + 84, y, i.isEven ? 0x99ff9764 : 0x88ff784e, 2.4);
    }
    // Birds crossing the sun.
    for (int i = 0; i < 7; i++) {
      final x = mid - 92 + i * 13 + 5 * sin(phase + i * .4), y = 38 + (i - 3).abs() * 4 + 2 * cos(phase + i);
      final flap = 2.6 * sin(phase * 3 + i);
      c.drawPath(
        Path()
          ..moveTo(x - 5, y - flap)
          ..quadraticBezierTo(x - 2, y - 2, x, y)
          ..quadraticBezierTo(x + 2, y - 2, x + 5, y - flap),
        pen(0xff3a101c, 1.2),
      );
    }
    still(201, () {
      peaks(134, 66, 118, 3, 0xffd95339, 0xffe8694a);
      land(112, 13, 1.2, 0xffb03f38);
      land(124, 12, 3.8, 0xff7a2835);
      for (int i = 0; i * 9 < end; i++) {
        final away = ((i * 9 - mid) / end * 2).abs().clamp(0.0, 1.0);
        pine(i * 9.0, 146, 12 + 34 * pow(away, 1.4) + 9 * any(i, 2), 0xff4a1a2a);
      }
      land(140, 5, .4, 0xff291126);
      // The path goes on through smaller gates.
      _torii(mid - 176, 142, .5);
      _torii(mid + 172, 143, .55);
      _torii(mid - 262, 143, .3);
      _torii(mid + 248, 144, .32);
      box(0, 144, end, 20, 0xff160d19);
      _torii(mid, 148, 1.02);
      for (int i = 0; i < 4; i++) {
        final y = 137 + i * 3.6, wide = 38.0 + i * 6;
        line(mid - wide, y, mid + wide, y, 0xffb63630, 2);
        line(mid - wide, y, mid - wide * .25, y, 0xffff8050, 1);
      }
      bothEnds(() {
        branch(-4, 2, 1.5);
        branch(60, -12, 1.1);
        branch(-20, 38, 1);
      });
    }, top: -1);
    // Lanterns on a line between the trees.
    for (int side = 0; side < 2; side++) {
      c.save();
      if (side == 1) {
        c.translate(end, 0);
        c.scale(-1, 1);
      }
      final reach = (side == 0 ? mid : end - mid) - 92;
      final cord = Path()..moveTo(0, 26);
      double sag(double t) => 26 + 22 * t + 46 * t * (1 - t);
      for (int i = 1; i <= 20; i++) {
        cord.lineTo(reach * i / 20, sag(i / 20));
      }
      c.drawPath(cord, pen(0xff290d17, .9));
      final count = (reach / 62).floor().clamp(1, 8);
      for (int i = 1; i <= count; i++) {
        final t = i / (count + 1), x = reach * t;
        sprite(202, x, sag(t) + 9, const Rect.fromLTRB(-20, -20, 20, 20), () {
          glow(0, 0, 20, 0xccff5d2a);
          c.drawRRect(
            RRect.fromRectAndRadius(const Rect.fromLTWH(-5, -7, 10, 14), const Radius.circular(4)),
            pen(0xfffa4020),
          );
          line(0, -5, 0, 5, 0xffffe195, 3);
          line(0, 8, 0, 13, 0xffad2224, 1.6);
        }, .09 * sin(phase + i));
      }
      c.restore();
    }
  }

  void _neonRonin() {
    final sun = mid + 12;
    still(200, () {
      sky(const [Color(0xff18093d), Color(0xff782ac0), Color(0xffff5522)]);
      glow(sun, 80, 190, 0xaaff2cba);
      disc(sun, 80, 60, 0xfffc74cf);
      disc(sun, 80, 67, 0xfffc74cf, .7);
    });
    stars((end / 11).round(), 0xc0ffbaff);
    for (int i = 0; i < 8; i++) {
      final y = 70 + i * 9 + 2 * cos(phase);
      if ((y - 80).abs() >= 60) continue;
      final x = sqrt(60 * 60 - pow(y - 80, 2));
      line(sun - x, y, sun + x, y, 0xffaa349e, 1 + i * .7);
    }
    const rows = [(140.0, .72), (158.0, .92), (178.0, 1.12)];
    still(201, () {
      buildings(rows[0].$1, 0xff6a2f92, rows[0].$2);
      buildings(rows[1].$1, 0xff3c1c60, rows[1].$2);
      buildings(rows[2].$1, 0xff1a1038, rows[2].$2);
    }, top: 20);
    windows([rows[1], rows[2]]);
    still(202, () {
      // Towers with signs up close, away from the swordsman.
      for (int i = 0; i * 118 < end; i++) {
        final x = 14 + i * 118.0 + 40 * any(i, 4), y = 30 + 40 * any(i, 7);
        if ((x + 15 - mid).abs() < 116) continue;
        final color = i.isEven ? 0xffff94da : 0xff8ff2ff;
        box(x, y, 30, 130, 0xff120d2a);
        line(x + 6, y, x + 6, y - 40, 0xff100c27, 2);
        box(x + 5, y + 9, 20, 62, i.isEven ? 0xff8a197d : 0xff16508a);
        for (int j = 0; j < 4; j++) {
          final top = y + 13 + j * 14;
          line(x + 8, top, x + 21, top, color, 2);
          line(x + 14, top - 3, x + 14, top + 9, color, 1.5);
          line(x + 8, top + 8, x + 21, top + (j.isEven ? 4 : 8), color, 1.5);
        }
        line(i.isEven ? x : x + 30, y, i.isEven ? x : x + 30, y + 130, i.isEven ? 0xff5fe1ff : 0xffff5fc0, 2);
      }
      for (int i = 0; i < 4; i++) {
        final from = end * i / 4, to = from + end / 4;
        for (int j = 0; j < 2; j++) {
          c.drawPath(
            Path()
              ..moveTo(from, 8 + j * 6)
              ..quadraticBezierTo((from + to) / 2, 44 + 14 * any(i, 3) + j * 9, to, 8 + j * 6),
            pen(_ComArt.dark, 1.3),
          );
        }
      }
      poly(_ComArt.dark, [mid - 190, 152, mid - 52, 140, mid + 62, 141, mid + 196, 152]);
      line(mid - 190, 152, mid - 52, 140, 0xff5bfaff, 1.7);
      line(mid + 62, 141, mid + 196, 152, 0xffff457b, 2);
      place(mid, 146, 1.06, ronin, fromX: 160, fromY: 149);
    });
    place(mid, 146, 1.06, scarf, fromX: 160, fromY: 149);
  }

  void _whiteout() {
    still(200, () {
      sky(const [Color(0xff050d33), Color(0xff234786), Color(0xff9bfefb)]);
      glow(mid + 60, 90, 190, 0x9900ffd8);
    });
    for (int j = 0; j < 3; j++) {
      final shift = phase + j * 1.1;
      double curtain(double x) => 36 + j * 13 + 20 * sin(x * .0135 + shift) + 9 * sin(x * .029 - shift);
      final ribbon = Path()..moveTo(0, -120);
      final strands = <double>[];
      for (double x = 0; x <= end + 6; x += 6) {
        final y = curtain(x);
        ribbon.lineTo(x, y);
        strands.addAll([x, y, x + 3, y - 20 - 12 * sin(x * 3 + phase)]);
      }
      final tint = const [0xffab7aff, 0xff49fff4, 0xff6dffbb][j];
      c.drawPath(
        ribbon
          ..lineTo(end + 6, -120)
          ..close(),
        pen(0xffffffff)
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(tint & 0x00ffffff), Color(tint).withValues(alpha: .6)],
          ).createShader(Rect.fromLTRB(0, -12, end, 72)),
      );
      lines(strands, tint & 0x24ffffff, 1.6);
    }
    stars((end / 7).round(), 0xffe0faff);
    still(201, () {
      final moon = mid + 128;
      glow(moon, 40, 46, 0x99a3fdff);
      disc(moon, 40, 15, 0xffd0ffff);
      peaks(150, 78, 96, 6, 0xff4a62a0, 0xff7f98cc);
      for (final (x, y, w) in [
        (mid - end * .48, 74.0, 118.0),
        (mid + end * .37, 70.0, 124.0),
        (mid - end * .27, 88.0, 104.0),
        (mid + end * .19, 90.0, 96.0),
        (mid, 42.0, 142.0),
      ]) {
        summit(x, y, w);
      }
      land(138, 7, 1, 0xff144165);
      land(146, 4, 4, 0xff0c2343);
      for (int i = 0; i * 10 < end; i++) {
        final away = ((i * 10 - mid) / end * 2).abs().clamp(0.0, 1.0);
        pine(
          i * 10.0 + 4 * any(i, 3),
          156,
          16 + 46 * pow(away, 2) + 14 * any(i, 1),
          i.isEven ? 0xff061632 : 0xff0a1d3d,
        );
      }
    }, top: -8);
  }

  void _goldenEclipse() {
    still(200, () {
      sky(const [Color(0xff0d0815), Color(0xff472317), Color(0xffbf5d17)]);
      glow(mid, 72, 230, 0x88ffa12c);
      // Orbits reaching out to both ends.
      for (int i = 0; i < 9; i++) {
        final r = 150.0 + i * i * 7 + i * 28;
        disc(mid, 72, r, i % 3 == 0 ? 0x99ffd979 : 0x55ffd979, i % 3 == 0 ? 1.1 : .6);
      }
    });
    stars((end / 9).round(), 0xffffdf91);
    for (int i = 0; i < 9; i++) {
      final r = 150.0 + i * i * 7 + i * 28;
      // Each swings back and forth, never through the ground.
      for (final side in [0.0, pi]) {
        final at = Offset(mid, 72) + Offset.fromDirection(side + .16 * sin(phase + i * 1.9 + side), r);
        disc(at.dx, at.dy, 2.2 + i % 3, i.isEven ? 0xffffd477 : 0xffff9a3c);
        disc(at.dx, at.dy, 4.6 + i % 3, 0x88ffd477, .6);
      }
    }
    place(mid, 72, 1, eclipse, fromX: 160, fromY: 84);
    still(201, () {
      bothEnds(() {
        final reach = min(mid, end - mid) - 58;
        for (int i = 0; i * 43 < reach; i++) {
          final x = i * 43.0 + 22 * any(i, 6), y = 40 + 78 * pow(x / reach, 1.2) + 44 * any(i, 2);
          final wide = 34 + 34 * any(i, 9);
          poly(0xff130f13, [x - wide, 160, x, y, x + wide * 1.2, 160]);
          poly(0xff532813, [x, y, x + wide * 1.2, 160, x + wide * .42, 160]);
          line(x, y, x + wide * 1.2, 160, 0xffffbf58, 1.3);
          for (int n = 0; n < 3; n++) {
            line(x, y + 11 + n * 6, x + wide * .4, 160, 0x99ffcb62, .7);
          }
        }
      });
    }, top: 40);
  }

  void _longCaravan() {
    still(200, () {
      sky(const [Color(0xff221446), Color(0xffa63c61), Color(0xffffbd66)]);
      glow(mid + 76, 84, 190, 0xddff8a4a);
      disc(mid + 76, 82, 46, 0xffffd98c);
      disc(mid + 76, 82, 53, 0x88ffe9b8, .8);
      crescent(end * .3, 34, 13, -.5, 0xffffc9b0);
    });
    stars((end / 11).round(), 0xbbffe6c4);
    for (int i = 0; i < 9; i++) {
      final x = end * any(i, 5) + 10 * sin(phase + i), y = 56.0 + i * 13 % 42;
      line(x, y, x + 74, y, 0x77ff9c6b, 2);
    }
    still(201, () {
      for (int i = 0; i * 190 < end; i++) {
        final x = i * 190.0 - 40 + 70 * any(i, 2), h = 18 + 20 * any(i, 6), w = 60 + 50 * any(i, 3);
        if ((x + w / 2 - mid - 76).abs() < 80) continue;
        poly(0xff8c3a58, [x - 14, 112, x + 6, 104 - h, x + w, 103 - h, x + w + 9, 106 - h * .5, x + w + 30, 112]);
        poly(0xff9d4660, [
          x + w * .55,
          103 - h,
          x + w,
          103 - h,
          x + w + 9,
          106 - h * .5,
          x + w + 30,
          112,
          x + w * .7,
          112,
        ]);
      }
      _ridge(118, 13, 2.2, 0xffe27a4d, 0xffa9484f);
    }, top: 50);
    _ripples(118, 13, 2.2, 0xffa9484f);
    still(202, () => _ridge(133, 13, .2, 0xffc45a48, 0xff7c2f48), top: 114);
    _ripples(133, 13, .2, 0xff7c2f48);
    final from = end * .28, count = ((end * .62) / 42).floor();
    for (int i = 0; i < count; i++) {
      final x = from + i * 42, y = _crest(x, 133, 13, .2) + 1;
      if (i < count - 1) line(x + 21, y - 13, x + 31, _crest(x + 42, 133, 13, .2) - 13, 0xff1c0c1c, .7);
      _camel(x, y, .98, phase * 3 + i * 1.7, i % 4 == 1);
    }
    still(203, () => _ridge(156, 15, 3.6, 0xff8a3547, 0xff4b1a37), top: 134);
    _ripples(156, 15, 3.6, 0xff4b1a37);
    for (int i = 0; i < 12; i++) {
      final x = end * any(i, 8) + 20 * sin(phase + i * 2);
      line(x, 122 + i * 7 % 26, x + 30, 120 + i * 7 % 26, 0x55ffdca8, .9);
    }
  }

  /// A waterfall between two rocks, [h] high from its lip at ([x], [y]).
  void _falls(double x, double y, double h, double w, int seed) {
    still(210 + seed, () {
      poly(0xff14463b, [
        x - 26,
        y + h,
        x - 21,
        y + 12,
        x - 6,
        y + 3,
        x,
        y + 5,
        x + w,
        y + 3,
        x + w + 8,
        y - 4,
        x + w + 30,
        y + 8,
        x + w + 36,
        y + h,
      ]);
      poly(0xff0d342e, [x + w, y + 3, x + w + 8, y - 4, x + w + 30, y + 8, x + w + 36, y + h, x + w, y + h]);
      poly(0xffa9ffe6, [x, y + 5, x + w, y + 3, x + w + 1, y + h, x - 1, y + h]);
      for (double i = 2.5; i < w; i += 3) {
        line(x + i, y + 6, x + i, y + h, 0x552b9a8c, .8);
      }
    }, at: Rect.fromLTRB(x - 28, y - 6, x + w + 38, y + h));
    for (int i = 0; i * 4 < w; i++) {
      final t = (time * 3 + i * .37 + seed * .2) % 1;
      line(x + 2 + i * 4, y + 6 + t * (h - 30), x + 2 + i * 4, y + 20 + t * (h - 24), 0xffffffff, 1.2);
    }
    glow(x + w / 2, y + h - 4, w * 1.4, 0x88d8fff2);
  }

  void _lostTemple() {
    still(200, () {
      sky(const [Color(0xff06302f), Color(0xff1c8566), Color(0xffe3ff9c)]);
      glow(mid, 50, 210, 0xddd9ff8f);
    });
    _rays(mid, 34, end * .6, 26, 0x55f4ffcf, .05 * sin(phase), .42);
    still(201, () {
      peaks(140, 70, 104, 4, 0xff2f9070, 0xff3fa27d);
      land(100, 14, 1, 0xff237a60);
      land(114, 10, 3.4, 0xff1b6653);
      place(mid, 152, 1.02, _steps, fromX: 160, fromY: 158);
    });
    place(mid, 152, 1.02, () => _doorway(), fromX: 160, fromY: 158);
    _falls(end * .24, 44, 100, 22, 0);
    _falls(mid + (end - mid) * .52, 52, 92, 16, 1);
    if (end > 700) _falls(end * .37, 70, 74, 10, 2);
    still(202, () {
      // What's left of the outer walls.
      for (final (x, h, broken) in [
        (.31, 60.0, false),
        (.345, 40.0, true),
        (.72, 66.0, false),
        (.9, 34.0, true),
        (.45, 30.0, true),
      ]) {
        if (end < 700 && x > .3 && x < .5) continue;
        final at = end * x;
        box(at - 7, 146 - h, 14, h, 0xff1f4c3f);
        box(at + 1, 146 - h, 6, h, 0xff14382f);
        for (double y = 150 - h; y < 146; y += 9) {
          line(at - 7, y, at + 7, y, 0x8807221d, 1);
        }
        broken
            ? poly(0xff2d5b4a, [
                at - 7,
                147 - h,
                at - 2,
                140 - h,
                at + 2,
                146 - h,
                at + 7,
                143 - h,
                at + 7,
                150 - h,
                at - 7,
                150 - h,
              ])
            : poly(0xff3f7c61, [at - 11, 146 - h, at - 8, 138 - h, at + 8, 138 - h, at + 11, 146 - h]);
      }
      box(0, 142, end, 20, 0xff0b2f2a);
    }, top: 60);
    for (int i = 0; i * 34 < end; i++) {
      final x = i * 34.0 + 14 * sin(i * 7 + phase);
      line(x - 14, 144 + i % 3 * 2, x + 14, 144 + i % 3 * 2, 0x7787e8c0, 1);
    }
    for (int side = 0; side < 2; side++) {
      c.save();
      if (side == 1) {
        c.translate(end, 0);
        c.scale(-1, 1);
      }
      final sway = .035 * sin(phase + side * 2);
      _frond(-4, 160, 120, .5 + sway, 0xff052420);
      _frond(10, 166, 104, .92 + sway, 0xff07302a);
      _frond(-10, 158, 128, .14 + sway, 0xff041c1a);
      _frond(-10, -16, 100, 2.1 - sway, 0xff041c1a);
      _frond(30, -22, 78, 2.6 - sway, 0xff07302a);
      _frond(74, -26, 60, 2.95 - sway, 0xff052420);
      c.restore();
    }
  }

  void _stormwatch() {
    final light = Offset(end * .8, 47);
    still(200, () => sky(const [Color(0xff070a24), Color(0xff26346f), Color(0xff7c8fd0)]));
    stars((end / 16).round(), 0x88cdd8ff);
    final beat = (phase / pi) % 1;
    final flash = beat < .12 ? (1 - beat / .12) * (.6 + .4 * cos(beat * 260)) : 0.0;
    if (flash > 0) glow(end * .36, 36, 190, ((flash * 190).round() << 24) | 0x00c8d6ff);
    for (int i = 0; i * 74 < end + 60; i++) {
      final low = i.isOdd;
      _cloud(
        220 + i % 6,
        i * 74.0 + 6 * sin(phase + i),
        low ? 34 : 14,
        const [1.7, 1.25, 1.5][i % 3],
        low ? 0xff35457f : 0xff27336a,
      );
    }
    final lit = (70 + flash * 185).round() << 24;
    for (final (x, s) in [(end * .36, 1.0), (end * .47, .7)]) {
      const bolt = [8.0, 0.0, -4.0, 22.0, 8.0, 25.0, -10.0, 54.0, 4.0, 51.0, -12.0, 84.0];
      final path = Path()..moveTo(x + bolt[0] * s, 42);
      for (int i = 2; i < bolt.length; i += 2) {
        path.lineTo(x + bolt[i] * s, 42 + bolt[i + 1] * s);
      }
      c.drawPath(path, pen(lit | 0x008fa8ff, 4.5 * s));
      c.drawPath(path, pen(lit | 0x00f4f7ff, 1.6 * s));
      line(x - 4 * s, 42 + 26 * s, x - 22 * s, 42 + 44 * s, lit | 0x00c4d2ff, 1.1 * s);
      line(x + 4 * s, 42 + 51 * s, x + 20 * s, 42 + 66 * s, lit | 0x00c4d2ff, 1.1 * s);
    }
    c.save();
    c.translate(light.dx, light.dy);
    c.rotate(.12 * sin(phase) - .05);
    final reach = end * .85;
    for (final (spread, alpha) in [(54.0, 0x4c), (26.0, 0x80)]) {
      c.drawPath(
        Path()
          ..moveTo(0, -3)
          ..lineTo(-reach, -spread)
          ..lineTo(-reach, spread)
          ..lineTo(0, 3)
          ..close(),
        pen(0xffffffff)
          ..shader = LinearGradient(colors: [const Color(0x00fff0b0), Color((alpha << 24) | 0x00fff0b0)])
              .createShader(Rect.fromLTRB(-reach, -spread, 0, spread)),
      );
    }
    c.restore();
    box(0, 116, end, 60, 0xff16224d);
    for (int i = 0; i < 2; i++) {
      final wave = swell(118 + i * 8, phase + i * 2, 4);
      c.drawPath(wave, pen(i == 0 ? 0xff1b2b5e : 0xff142250));
      c.drawPath(wave, pen(0x887f9aff, 1));
    }
    place(mid - end * .14, 126 + 2 * sin(phase), .8, boat, fromX: 136, fromY: 126, turn: .1 * sin(phase * 2));
    still(201, () {
      final x = light.dx - 232;
      poly(0xff0d1330, [
        x + 152,
        170,
        x + 168,
        144,
        x + 180,
        140,
        x + 192,
        126,
        x + 208,
        116,
        x + 250,
        112,
        x + 290,
        118,
        end + 4,
        104,
        end + 4,
        170,
      ]);
      poly(0xff1e2a58, [
        x + 192,
        126,
        x + 208,
        116,
        x + 250,
        112,
        x + 290,
        118,
        end + 4,
        104,
        end + 4,
        111,
        x + 288,
        126,
        x + 246,
        119,
        x + 208,
        124,
      ]);
      place(light.dx, light.dy, 1, _tower, fromX: 232, fromY: 51);
      for (int i = 0; i < 5; i++) {
        final at = light.dx + 74 + i * 15.0;
        if (at < end) pine(at, 114 - i * .8, 20 + 12 * any(i, 4), 0xff0a1030);
      }
    }, top: 18);
    glow(light.dx, light.dy, 40 + 5 * sin(phase * 2), 0xccfff0a8);
    for (int i = 0; i < 3; i++) {
      final wave = swell(134 + i * 8, phase + i * 1.4, 5 + i * 1.5);
      c.drawPath(wave, pen(const [0xff1d2f69, 0xff16245a, 0xff0a1231][i]));
      c.drawPath(wave, pen(0xaa9db4ff, 1.3));
    }
    for (int i = 0; i < 6; i++) {
      final burst = .5 + .5 * sin(phase * 2 + i);
      disc(light.dx - 76 + i * 6, 137 - burst * (12 - i), 1.6 + burst, 0xccdfe8ff);
    }
    final rain = <double>[];
    for (int i = 0; i < end / 9; i++) {
      final t = (time * 4 + i * .618) % 1, y = -10 + t * 170;
      final x = i * 41.0 % (end + 30);
      rain.addAll([x - y * .16, y, x - y * .16 - 2.4, y + 14]);
    }
    lines(rain, 0x449fb8ff, .8);
  }

  void _orbitalDrop() {
    // So wide a circle that its edge only drops a little towards the ends.
    final far = end * end / 190, world = Offset(end * .46, 118 + far);
    still(200, () {
      sky(const [Color(0xff0a0620), Color(0xff391a66), Color(0xffa13d8f)]);
      glow(end * .2, 30, 190, 0x887a3dff);
      glow(end * .86, 120, 170, 0x66ff7ac6);
    });
    stars((end / 5).round(), 0xffffe2fb);
    still(201, () {
      place(
        mid + 40,
        62,
        1.12,
        () {
          _rings(false);
          _globe();
          _night();
          _rings(true);
        },
        fromX: _ComRankArt._planet.dx,
        fromY: _ComRankArt._planet.dy,
      );
      if (end > 560) crescent(end * .885, 34, 11, .45, 0xff9ce9ff);
      disc(world.dx, world.dy, far + 5, 0x44ff8fd2);
      disc(world.dx, world.dy, far + 2, 0xffffb7e6);
      disc(world.dx, world.dy, far, 0xff2b1657);
      c.save();
      c.clipPath(Path()..addOval(Rect.fromCircle(center: world, radius: far)));
      for (int i = 0; i * 41 < end; i++) {
        final x = i * 41.0 + 20 * any(i, 3);
        line(x, 126 + 24 * any(i, 6), x + 30, 125 + 24 * any(i, 6), 0x886c3bb0, 3);
      }
      c.restore();
    });
    for (int i = 0; i * 5 < end; i++) {
      final at = Offset(i * 5.0 + 3 * any(i, 1), 122 + 27 * any(i, 9));
      if (any(i ~/ 6, 4) < .4 || (at - world).distance > far - 3) continue;
      disc(at.dx, at.dy, .9, sin(phase + i) > -.4 ? 0xffffd98a : 0x66ffd98a);
    }
    for (final (x, y, s) in [(end * .33, 38.0, 1.25), (end * .19, 22.0, .62), (end * .47, 20.0, .5)]) {
      if (end < 560 && s < .6) continue;
      place(x + 3 * sin(phase + s), y, s, () {
        still(202, _carrier, at: const Rect.fromLTRB(-64, -19, 60, 19));
        for (int i = 0; i < 6; i++) {
          disc(-24 + i * 11, 2, 1, sin(phase * 2 + i) > 0 ? 0xffffe08a : 0xff8fe9ff);
        }
      });
    }
    for (int i = 0; i < 9; i++) {
      final t = (time * 2 + i * .39) % 1;
      final fade = (sin(t * pi) * 255).round().clamp(0, 255) << 24;
      place(end * .2 + i * end * .042 + t * 46, 44 + t * 90, .66 + i % 3 * .24, () => _pod(fade), turn: -.42);
    }
  }

  void _lancet(double x, double y, double w, double h, int seed) {
    _arch(x - 3, y - 4, w + 6, h + 8, 0xff130818);
    _arch(x, y, w, h, _lit(_ComRankArt._glass[(seed + 2) % 6], seed));
    c.save();
    c.clipRect(Rect.fromLTWH(x, y + w * .4, w, h - w * .4));
    for (int j = 0; j * 16 < h; j++) {
      final v = y + w * .6 + 8 + j * 16;
      poly(_lit(_ComRankArt._glass[(j + seed) % 6], j + seed), [
        x + w / 2,
        v - 9,
        x + w - 2,
        v,
        x + w / 2,
        v + 9,
        x + 2,
        v,
      ]);
    }
    c.restore();
    line(x + w / 2, y - 3, x + w / 2, y + h, 0xff130818, 1.4);
    for (double v = y + w * .5; v < y + h; v += 16) {
      line(x, v, x + w, v, 0xff130818, 1.1);
    }
  }

  void _glassCathedral() {
    const step = 82.0;
    final bays = (end / step / 2).ceil() + 1;
    still(200, () {
      sky(const [Color(0xff0c0716), Color(0xff2a1130), Color(0xff57203c)]);
      // The nave: a pillar and a vault to every bay.
      for (int i = -bays; i <= bays; i++) {
        if (i == 0) continue;
        final x = mid + i * step + (i > 0 ? 8 : -8) - i.sign * 12;
        c.drawPath(
          Path()
            ..moveTo(x - step / 2, 60)
            ..quadraticBezierTo(x - step * .4, 8, x, -10)
            ..quadraticBezierTo(x + step * .4, 8, x + step / 2, 60),
          pen(0xff3a1a38, 5),
        );
        c.drawPath(
          Path()
            ..moveTo(x - step / 2, 60)
            ..quadraticBezierTo(x, 14, x + step / 2, 60),
          pen(0xff1a0b1f, 2),
        );
      }
    });
    for (int i = -bays; i <= bays; i++) {
      if (i == 0) continue;
      final x = mid + i * step + (i > 0 ? 8 : -8) - i.sign * 12;
      if (x < -step || x > end + step) continue;
      _lancet(x - 29, 42, 24, 92, i.abs() * 2);
      _lancet(x + 5, 42, 24, 92, i.abs() * 2 + 1);
      disc(x, 30, 9, 0xff130818);
      disc(x, 30, 7.4, _lit(_ComRankArt._glass[i.abs() % 6], i));
      disc(x, 30, 2.6, 0xfffff3c4);
    }
    still(201, () {
      for (int i = -bays; i <= bays; i++) {
        final x = mid + i * step + (i >= 0 ? 8 : -8) - i.sign * 12 + (i >= 0 ? step / 2 : -step / 2);
        box(x - 5, 52, 10, 110, 0xff1f0e22);
        box(x - 5, 52, 3, 110, 0xff4a2444);
        box(x - 8, 48, 16, 6, 0xff4a2444);
      }
    }, top: 40);
    place(mid, 68, 1, _rose, fromX: 160, fromY: 78);
    box(0, 134, end, 30, 0xff150a1b);
    for (int i = -bays * 2; i <= bays * 2; i++) {
      final x = mid + i * step / 2, lean = i * 5 + 5 * sin(phase);
      final tint = _lit(_ComRankArt._glass[(i + 60) % 6], i) & 0x00ffffff;
      poly(tint | 0x2c000000, [x - 5, 70, x + 5, 70, x + 16 + lean, 150, x - 16 + lean, 150]);
      c.drawOval(Rect.fromCenter(center: Offset(x + lean * .8, 142), width: 32, height: 7), pen(tint | 0x88000000));
    }
    for (int i = 0; i * 26 < end; i++) {
      final x = i * 26.0 + 9 * any(i, 2), h = 9 + 12 * any(i, 5);
      if ((x - mid).abs() < 40) continue;
      box(x, 146 - h, 3.6, h + 6, 0xffe9d3b4);
      final flick = 1.2 * sin(phase * 3 + i * 2);
      poly(0xffffe9a0, [x, 145.0 - h, x + 1.8 + flick * .5, 136.0 - h, x + 3.6, 145.0 - h]);
      glow(x + 1.8, 141.0 - h, 12, 0x99ffb04a);
    }
  }

  // ---- Ranks ----

  /// The rank's name in big faint letters behind its emblem, reaching out to both sides of it.
  void _title(String text, int color, int to) => still(230, () {
    // In what's free left of the emblem.
    final room = mid - 84 - end * .03;
    words(
      text,
      end * .03 + room / 2,
      end < 560 ? 44 : 60,
      min(end < 560 ? 54 : 112, room / (text.length * .8)),
      color,
      to: to,
      spacing: 2,
    );
  });

  void _crossedSteel() {
    still(200, () {
      sky(const [Color(0xff14171d), Color(0xff363d48), Color(0xffa3512a)]);
      glow(mid, 140, 230, 0xccff7a33);
    });
    _rays(mid, 76, end * .62, 28, 0x33cbd6e4, phase / 28, .5);
    _title('STRIKER', 0x80e8eef5, 0x30ffb07a);
    still(201, () {
      land(128, 6, 2, 0xff3a2a26);
      // A field of blades left standing in the ground.
      for (int i = 0; i * 25 < end; i++) {
        final x = i * 25.0 + 14 * any(i, 3);
        if ((x - mid).abs() < 84) continue;
        final near = any(i, 7);
        place(
          x,
          142 + near * 14,
          .5 + near * .3,
          () {
            _sword(
              104,
              near > .5 ? 0xff5b6674 : 0xff3a424d,
              near > .5 ? 0xffaeb9c6 : 0xff5a6573,
              near > .5 ? 0xff9a6034 : 0xff5a3a26,
              0xffff6b35,
            );
          },
          turn: pi + (any(i, 1) - .5) * .55,
          fromY: -98,
        );
      }
      land(143, 4, 5, 0xff0f1115);
    });
    place(
      mid,
      74,
      1.12,
      () {
        still(0, _steel, at: const Rect.fromLTRB(60, -10, 260, 190));
        _sparks();
      },
      fromX: 160,
      fromY: 88,
    );
  }

  void _shieldWall() {
    still(200, () {
      sky(const [Color(0xff0b2a35), Color(0xff2f7c84), Color(0xffffcb8a)]);
      glow(mid, 100, 230, 0xddffc27a);
    });
    _rays(mid, 104, end * .62, 32, 0x66fff0cf, phase / 32, .46);
    (double, double) spear(int row, int i) {
      final x = 6 + i * 25.6 + row * 12;
      return (x, 26 + row * 14 + 10 * any(i, row));
    }

    final count = (end / 25.6).ceil();
    for (int row = 0; row < 2; row++) {
      still(201 + row, () {
        if (row == 0) {
          land(112, 9, 2, 0xff2b6a70);
          land(124, 7, 5, 0xff1c4a52);
        }
        for (int i = 0; i < count; i++) {
          final (x, top) = spear(row, i);
          line(x, top, x, 170, row == 0 ? 0xff16383f : 0xff0c2329, row == 0 ? 1.6 : 2.2);
          poly(row == 0 ? 0xff7fb3b0 : 0xffe9c79a, [x, top - 11, x + 3.4, top, x, top + 4, x - 3.4, top]);
        }
      }, top: 10);
      for (int i = (3 - row) % 3; i < count; i += 3) {
        final (x, top) = spear(row, i);
        final wave = 3 * sin(phase * 2 + i);
        c.drawPath(
          Path()
            ..moveTo(x, top + 7)
            ..quadraticBezierTo(x + 9, top + 3 + wave, x + 21, top + 9 - wave)
            ..lineTo(x + 14, top + 13)
            ..lineTo(x + 21, top + 18 - wave)
            ..quadraticBezierTo(x + 9, top + 15 + wave, x, top + 20)
            ..close(),
          pen(row == 0 ? 0xffb8663a : 0xffd98246),
        );
      }
    }
    _title('VANGUARD', 0xc4ffffff, 0x70ffe0b5);
    still(203, () {
      for (int i = -(end / 40).ceil(); i * 40 < end; i++) {
        final x = mid + i * 40.0;
        if (i == 0 || x < -30 || x > end + 30) continue;
        _shield(x, 122 + (i.isEven ? 0 : 2), .62, 0xff1b4a52, 0xff27636a, 0xffb8794a);
        disc(x, 120, 4, 0xffe0a064);
      }
      place(mid, 74, 1.12, _greatShield, fromX: 160, fromY: 90);
    });
    place(mid, 74, 1.12, _glint, fromX: 160, fromY: 90);
  }

  void _playingCard(double x, double y, double s, double turn) => place(x, y, s, () {
    final face = RRect.fromRectAndRadius(const Rect.fromLTRB(-13, -18, 13, 18), const Radius.circular(3));
    c.drawRRect(face, pen(0xfffff4f1));
    c.drawRRect(face, pen(0xffb01230, 1.2));
    final spade = Path()
      ..moveTo(0, -9)
      ..cubicTo(2, -5, 8, -2.4, 7, 2.6)
      ..cubicTo(6.4, 6, 2.4, 5.6, 1.2, 3.2)
      ..lineTo(3, 8)
      ..lineTo(-3, 8)
      ..lineTo(-1.2, 3.2)
      ..cubicTo(-2.4, 5.6, -6.4, 6, -7, 2.6)
      ..cubicTo(-8, -2.4, -2, -5, 0, -9)
      ..close();
    c.drawPath(spade, pen(0xff14060c));
    for (final sign in [-1.0, 1.0]) {
      poly(0xff14060c, [sign * 9.6, sign * 14.6, sign * 8.2, sign * 11, sign * 9.6, sign * 11.8, sign * 11, sign * 11]);
    }
  }, turn: turn);

  void _wingedAce() {
    still(200, () {
      sky(const [Color(0xff16050c), Color(0xff6b0f24), Color(0xffff5a4e)]);
      glow(mid, 78, 230, 0xddff3d4f);
    });
    _rays(mid, 76, end * .62, 34, 0x55ffb0a8, phase / 34, .5);
    _title('ACE', 0x88ffd9d4, 0x30ffb0a8);
    for (int i = 0; i * 86 < end + 60; i++) {
      final x = i * 86.0 + 30 * any(i, 2);
      if ((x - mid).abs() < 96) continue;
      final y = 22 + 54 * any(i, 5) + 5 * sin(phase + i);
      poly(0x66ffffff, [x - 90, y + 69, x, y, x - 86, y + 73]);
      poly(0xffffffff, [x + 6, y - 5, x - 6, y - 2, x - 2, y + 2, x - 1, y + 8]);
    }
    for (int i = 0; i * 118 < end; i++) {
      final x = 60 + i * 118.0 + 40 * any(i, 8);
      if ((x - mid).abs() < 128) continue;
      final y = 44 + 58 * any(i, 3) + 5 * sin(phase + i * 2);
      _playingCard(x, y, .62 + .34 * any(i, 1), (any(i, 6) - .5) * 1.8 + .12 * sin(phase + i));
    }
    place(mid, 74, 1.12, _wingedSpade, fromX: 160, fromY: 90);
    for (int i = 0; i * 62 < end + 60; i++) {
      _cloud(
        220 + i % 2,
        i * 62.0 + 8 * sin(phase + i),
        146 + i % 2 * 7,
        i.isEven ? 1.1 : .92,
        i.isEven ? 0xff4b0c1c : 0xff2d0813,
      );
    }
  }

  void _amethystCrown() {
    still(200, () {
      sky(const [Color(0xff0d0628), Color(0xff40209a), Color(0xffc886ff)]);
      glow(mid, 74, 220, 0xdda566ff);
    });
    stars((end / 9).round(), 0xccefe0ff);
    _title('ELITE', 0x80f1e0ff, 0x30c886ff);
    still(201, () {
      for (int i = 0; i * 12 < end; i++) {
        final x = i * 12.0 + 9 * any(i, 8), away = ((x - mid) / (x < mid ? mid : end - mid)).abs();
        final h = 100 * pow(away, 1.5) * pow(any(i, 2), .8) + 22 * any(i, 4);
        final lean = (x < mid ? -1 : 1) * (3 + 14 * away) + 26 * (any(i, 6) - .5);
        poly(i.isEven ? 0xff4a2796 : 0xff37197a, [
          x - 10,
          160,
          x - 8 + lean,
          152 - h,
          x + lean,
          142 - h,
          x + 9 + lean,
          154 - h,
          x + 12,
          160,
        ]);
        poly(i.isEven ? 0xff8e5fe6 : 0xff7143cf, [x - 10, 160, x - 8 + lean, 152 - h, x + lean, 142 - h, x + 1, 160]);
        line(x + lean, 142 - h, x + 1, 160, 0x99e9d6ff, .7);
      }
      for (int i = 0; i < 3; i++) {
        c.save();
        c.translate(mid, 80);
        c.rotate((i - 1) * .4);
        c.drawOval(Rect.fromCenter(center: Offset.zero, width: 250 - i * 14, height: 50 + i * 9), pen(0x88dcbcff, .9));
        c.restore();
      }
    });
    place(mid, 78, 1.16, _crown, fromX: 160, fromY: 92);
    for (int i = 0; i * 70 < end; i++) {
      final x = i * 70.0 + 40 * any(i, 5);
      if ((x - mid).abs() < 130) continue;
      final s = .7 + .8 * any(i, 3);
      place(x, 26 + 50 * any(i, 9) + 3 * sin(phase + i), s, () {
        glow(0, 0, 20, 0x66d9b4ff);
        still(
          2,
          () => _gem(0, 0, 6.6, 12, 0xff5b1fb8, 0xffa566ff, 0xfff5e8ff),
          at: const Rect.fromLTRB(-8, -13, 8, 13),
        );
      });
    }
  }

  void _goldenOath() {
    still(200, () {
      sky(const [Color(0xff060b22), Color(0xff1d3a86), Color(0xffd89a3c)]);
      glow(mid, 74, 240, 0xddffb938);
    });
    stars((end / 9).round(), 0xffffeebc);
    _rays(mid, 74, end * .62, 36, 0x66ffe39a, phase / 36, .44);
    _title('LEGEND', 0xaafff3bf, 0x44e0a02e);
    still(201, () {
      // A colonnade above the clouds, open around the sword.
      for (int i = 0; i * 58 < end + 40; i++) {
        final x = i * 58.0 + 12;
        if ((x - mid).abs() < 330) continue;
        box(x - 8, 44, 16, 116, 0xff22397c);
        for (int j = 0; j < 4; j++) {
          line(x - 6 + j * 4, 50, x - 6 + j * 4, 160, j < 2 ? 0xff5f7cc4 : 0xff182a60, 1.3);
        }
        poly(0xffe0a02e, [x - 14, 36, x + 14, 36, x + 9, 45, x - 9, 45]);
        line(x - 14, 36, x + 14, 36, 0xfffff3bf, 1.6);
        disc(x - 12, 40, 3, 0xffe0a02e);
        disc(x + 12, 40, 3, 0xffe0a02e);
      }
      for (final (from, to) in [(0.0, mid - 316), (mid + 316, end)]) {
        if (to <= from) continue;
        box(from, 24, to - from, 12, 0xff22397c);
        line(from, 24, to, 24, 0xfffff3bf, 1.8);
        line(from, 34, to, 34, 0xffe0a02e, 1.2);
        for (double x = from + 6; x < to; x += 12) {
          box(x, 27, 4, 5, 0xffe0a02e);
        }
      }
    });
    still(202, () {
      for (final (r, w) in [(74.0, 1.4), (80.0, .7)]) {
        disc(mid, 74, r, 0xccffdf8a, w);
      }
    });
    place(mid, 78, 1.08, _oath, fromX: 160, fromY: 90);
    for (int i = 0; i * 64 < end + 60; i++) {
      _cloud(
        220 + i % 2,
        i * 64.0 + 7 * sin(phase + i),
        144 + i % 2 * 8,
        i.isEven ? 1.15 : .95,
        i.isEven ? 0xff1a2c66 : 0xff13214f,
      );
    }
  }
}
