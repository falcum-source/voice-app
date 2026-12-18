part of 'avatar_decorations.dart';

// Each picture has a radius of 50 in this coordinate system. The outer
// 32 units are available to the ornament without changing avatar layout.
class _Ornament extends GptInk {
  _Ornament(Canvas c, Rect picture, double t, Color a, Color b) : super(c, t, a, b) {
    c.save();
    c.translate(picture.center.dx, picture.center.dy);
    c.scale(picture.width / 100);
  }
  void finish() => canvas.restore();
  void rim() {
    disc(0, 0, 50, ink, 5);
    disc(0, 0, 50, a, 3);
    disc(0, 0, 52, b, .9);
  }

  static void paintHellfire(Canvas c, Size size, Rect picture, double t) {
    final art = _Ornament(c, picture, t, const Color(0xfffc2245), const Color(0xffffbc52));
    art
      ..rim()
      ..hellfire()
      ..finish();
  }

  static void paintGraveLord(Canvas c, Size size, Rect picture, double t) {
    final art = _Ornament(c, picture, t, const Color(0xff56ffa9), const Color(0xffc5ffdf));
    art
      ..rim()
      ..graveLord()
      ..finish();
  }

  static void paintNightFlight(Canvas c, Size size, Rect picture, double t) {
    final art = _Ornament(c, picture, t, const Color(0xff8b52ff), const Color(0xfff69cff));
    art
      ..rim()
      ..nightFlight()
      ..finish();
  }

  static void paintSunKing(Canvas c, Size size, Rect picture, double t) {
    final art = _Ornament(c, picture, t, const Color(0xfff69921), const Color(0xfffff29b));
    art
      ..rim()
      ..sunKing()
      ..finish();
  }

  static void paintStarFall(Canvas c, Size size, Rect picture, double t) {
    final art = _Ornament(c, picture, t, const Color(0xff518bff), const Color(0xfff6feff));
    art
      ..rim()
      ..starFall()
      ..finish();
  }

  static void paintCupid(Canvas c, Size size, Rect picture, double t) {
    final art = _Ornament(c, picture, t, const Color(0xffff5999), const Color(0xffffd5de));
    art
      ..rim()
      ..cupid()
      ..finish();
  }

  static void paintBloomVeil(Canvas c, Size size, Rect picture, double t) {
    final art = _Ornament(c, picture, t, const Color(0xffff88c8), const Color(0xffffd6e5));
    art
      ..rim()
      ..bloomVeil()
      ..finish();
  }

  static void paintDreamEars(Canvas c, Size size, Rect picture, double t) {
    final art = _Ornament(c, picture, t, const Color(0xffca87ff), const Color(0xffffe3f1));
    art
      ..rim()
      ..dreamEars()
      ..finish();
  }

  static void paintFairyDust(Canvas c, Size size, Rect picture, double t) {
    final art = _Ornament(c, picture, t, const Color(0xff64cafa), const Color(0xffffc0ff));
    art
      ..rim()
      ..fairyDust()
      ..finish();
  }

  static void paintTinyNap(Canvas c, Size size, Rect picture, double t) {
    final art = _Ornament(c, picture, t, const Color(0xffef945e), const Color(0xfffff2ca));
    art
      ..rim()
      ..tinyNap()
      ..finish();
  }

  static void paintTargetLock(Canvas c, Size size, Rect picture, double t) {
    final art = _Ornament(c, picture, t, const Color(0xfff34128), const Color(0xffffd958));
    art
      ..rim()
      ..targetLock()
      ..finish();
  }

  static void paintGoldStack(Canvas c, Size size, Rect picture, double t) {
    final art = _Ornament(c, picture, t, const Color(0xffd52763), const Color(0xffffd275));
    art
      ..rim()
      ..goldStack()
      ..finish();
  }

  static void paintJetBoost(Canvas c, Size size, Rect picture, double t) {
    final art = _Ornament(c, picture, t, const Color(0xff1581ff), const Color(0xff66ffff));
    art
      ..rim()
      ..jetBoost()
      ..finish();
  }

  static void paintHighRank(Canvas c, Size size, Rect picture, double t) {
    final art = _Ornament(c, picture, t, const Color(0xffda821c), const Color(0xfffff19e));
    art
      ..rim()
      ..highRank()
      ..finish();
  }

  static void paintBassDrop(Canvas c, Size size, Rect picture, double t) {
    final art = _Ornament(c, picture, t, const Color(0xff8256ff), const Color(0xff49ffef));
    art
      ..rim()
      ..bassDrop()
      ..finish();
  }

  void hellfire() {
    mirror(() {
      path(
        Path()
          ..moveTo(18, -45)
          ..quadraticBezierTo(46, -43, 49, -73)
          ..quadraticBezierTo(67, -33, 38, -27),
        a,
      );
      path(
        Path()
          ..moveTo(24, -44)
          ..quadraticBezierTo(47, -43, 49, -67)
          ..quadraticBezierTo(55, -44, 39, -30),
        shade,
      );
      for (int i = 0; i < 4; i++) {
        line(32.0 + i * 5, -43 - i * 4, 42.0 + i * 4, -34 - i * 6, b, 1.8);
      }
      for (int i = 0; i < 6; i++) {
        final f = (i / 6 + t * 2) % 1;
        petal(49 + 14 * f + 4 * math.sin(phase + i), 42 - 90 * f, 11 * (1 - f), i.isEven ? b : a, .38);
      }
    });
    jewel(0, 50, 10, 16);
    star(0, 48, 5 + 3 * sway, white);
  }

  void graveLord() {
    mirror(() {
      for (int i = 0; i < 4; i++) {
        at(0, 0, () {
          final tip = -23 + 9 * math.sin(i + phase * 2);
          path(
            Path()
              ..moveTo(47, 4)
              ..quadraticBezierTo(49, -8, 56, -11)
              ..lineTo(54, -5)
              ..quadraticBezierTo(62, -10, 60, tip)
              ..cubicTo(72, -2, 60, 11, 47, 14),
            a,
          );
          petal(51, 9, 16, b, .53);
        }, angle: .33 * i);
      }
    });
    glow(0, 50, 25, a);
    at(0, 52 + 2 * sway, skull, scale: .9);
  }

  void nightFlight() {
    mirror(() {
      at(43, -16, () {
        path(
          Path()
            ..moveTo(1, 8)
            ..quadraticBezierTo(4, -25, 33, -29)
            ..quadraticBezierTo(23, -17, 35, -5)
            ..quadraticBezierTo(23, -4, 25, 11)
            ..quadraticBezierTo(13, 5, 8, 21)
            ..close(),
          a,
        );
        poly([4, 8, 13, -12, 28, -23, 18, -11, 29, -7, 15, -8, 20, 5, 10, -4], shade);
        line(2, 7, 13, -14, b, 1.5);
      }, angle: .12 * sway);
    });
    jewel(0, 50, 10, 19);
    mirror(() => jewel(15, 48, 5, 9));
    star(0, 43, 6 + 3 * sway, white);
  }

  void sunKing() {
    at(0, -49 + 2 * sway, () {
      poly([-25, -19, -12, -9, 0, -25, 12, -9, 25, -19, 20, 4, -20, 4], a);
      mirror(() {
        poly([0, -22, 12, -6, 22, -16, 17, -2, 0, -2], b);
        disc(24, -18, 3, gleam);
        jewel(13, -6, 3, 5);
      });
      box(-21, -1, 42, 6, b, 2);
      jewel(0, -6, 7, 12);
      star(18 * sway, 0, 6, white);
    });
    mirror(() => jewel(35, 38, 5, 9));
  }

  void starFall() {
    radial(3, (i) {
      canvas.drawArc(const Rect.fromLTWH(-58, -58, 116, 116), -1.6, 1.48, false, brush(a, 3));
      canvas.drawArc(const Rect.fromLTWH(-63, -63, 126, 126), -.94, .78, false, brush(b, 1));
      glow(58, 0, 16, a);
      star(58, 0, 15, gleam);
      jewel(52, -24, 4, 7);
    }, angle: phase);
  }

  void cupid() {
    mirror(() => at(45, 12, wing, scale: 1.3, angle: -.44 + .24 * math.sin(phase * 2)));
    heart(0, 50, 18, a);
    heart(0, 49, 12, b);
    heart(0, 49, 8, a);
    star(-7, 42, 5 + 3 * sway, white);
  }

  void bloomVeil() {
    for (int i = 0; i < 10; i++) {
      at(0, 0, () {
        petal(50, 0, 17, const Color(0xff70bea1), .6);
        bloom(51, 0, 9 + i % 3);
      }, angle: 2.33 + i * .26 + .03 * sway);
    }
    for (int i = 0; i < 6; i++) {
      final f = (i / 6 + t) % 1;
      petal(56 + 6 * math.sin(phase + i), -60 + 120 * f, 10 * math.sin(math.pi * f), b, phase + i);
    }
  }

  void dreamEars() {
    mirror(() {
      path(
        Path()
          ..moveTo(9, -49)
          ..quadraticBezierTo(28, -71, 47, -65)
          ..quadraticBezierTo(54, -46, 42, -25)
          ..close(),
        a,
      );
      poly([18, -47, 43, -59, 40, -32], b);
      star(36, -48, 5, white);
      for (int i = 0; i < 3; i++) {
        line(43, 15.0 + i * 4, 68, 9.0 + i * 11, b, 2);
      }
    });
    at(0, 48, () {
      disc(0, 12, 11, b);
      line(-11, 11, 11, 11, a, 2);
      line(0, 15, 0, 23, ink, 2);
      disc(0, 15, 3, ink);
      heart(0, 0, 7, a);
    }, angle: .42 * sway);
  }

  void fairyDust() {
    for (int i = 0; i < 3; i++) {
      at(0, 0, () {
        at(
          53,
          0,
          () {
            mirror(() {
              petal(0, 0, 24, a, .91);
              petal(0, 0, 16, b, 2.1);
              star(11, -8, 6, gleam);
            });
            oval(0, 0, 2, 9, white);
          },
          angle: .44,
          scale: .72 + .25 * math.sin(phase * 4 + i),
          sy: 1,
        );
      }, angle: 2.1 * i + .22 * sway);
    }
    radial(9, (i) => star(0, -57, 4 + 3 * math.sin(phase * 3 + i), b), angle: phase);
  }

  void tinyNap() {
    at(0, -49, () {
      path(
        Path()
          ..moveTo(13, 0)
          ..cubicTo(49, -14, 48, 24, 61, 17 + 12 * sway),
        a,
        8,
      );
      oval(8, -6, 21, 11 + sway, a);
      at(-11, -5 + sway, () {
        mirror(() => poly([3, -7, 14, -20, 16, -3], b));
        oval(0, 0, 17, 12, b);
        mirror(() {
          path(
            Path()
              ..moveTo(3, -1)
              ..quadraticBezierTo(7, 3, 10, -1),
            ink,
            1.7,
          );
          oval(10, 11, 5, 4, gleam);
        });
        heart(0, 3, 2, ink);
      });
    });
    star(34, -66, 6 + sway * 3, b);
  }

  void targetLock() {
    radial(4, (i) {
      canvas.drawArc(const Rect.fromLTWH(-59, -59, 118, 118), -.48, .96, false, brush(a, 4));
      line(43, 0, 69, 0, b, 3);
      for (int j = 0; j < 5; j++) {
        line(53, -12 + j * 6, 56, -12 + j * 6, ink, 1.7);
      }
    }, angle: .17 * sway);
    at(0, 0, () {
      disc(0, 62, 4, white);
      glow(0, 62, 14, a);
    }, angle: phase);
  }

  void goldStack() {
    mirror(() {
      at(28, 42, () {
        disc(0, 0, 16, a);
        disc(0, 0, 10, ink);
        radial(8, (i) => box(-2, -16, 4, 5, b), angle: phase);
        star(0, 0, 8, b);
      });
    });
    jewel(0, 53, 13, 16);
    star(0, 51, 7 + 4 * sway, white);
  }

  void jetBoost() {
    mirror(() {
      at(47, 11, () {
        poly([-9, 7, 0, 42 + 6 * math.sin(phase * 5), 9, 7], a);
        poly([-6, 7, 0, 30 + 4 * math.cos(phase * 6), 6, 7], gleam);
        poly([-8, 12, -10, -11, 0, -29, 10, -11, 8, 12], shade);
        poly([-8, 12, -7, -10, 0, -23, 0, 10], a);
        jewel(0, -6, 5, 11);
        box(-10, 7, 20, 6, b, 2);
      }, angle: -.28);
    });
  }

  void highRank() {
    mirror(() {
      for (int i = 0; i < 8; i++) {
        at(0, 0, () {
          petal(52, 0, 18, i.isEven ? a : b, 1.03);
          petal(52, 0, 14, b, -.32);
        }, angle: 1.22 - i * .22);
      }
      poly([0, 47, 18, 42, 22, 69, 12, 64, 6, 72], a);
    });
    disc(0, 52, 15, b);
    disc(0, 52, 12, shade);
    star(0, 52, 11 + 2 * sway, gleam);
  }

  void bassDrop() {
    canvas.drawArc(const Rect.fromLTWH(-56, -58, 112, 116), math.pi, math.pi, false, brush(a, 6));
    mirror(() {
      box(42, -15, 22, 39, ink, 8);
      box(48, -14, 14, 37, a, 6);
      for (int j = 0; j < 5; j++) {
        box(50, 13 - j * 5, 10, 3, j < 3 + 2 * sway ? b : shade);
      }
    });
    for (int j = -4; j <= 4; j++) {
      box(j * 5 - 1, 48, 3, 11 + 8 * math.sin(j + phase * 4), j.isEven ? a : b, 1);
    }
  }
}
