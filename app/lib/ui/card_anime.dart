part of 'card_styles.dart';

/// Draw in a 200-unit coordinate system centred on the card. Only the
/// background and banner receive these layers. The avatar and text stay clear.
extension _AnimeArt on _Frame {
  void _anime(Canvas canvas, Size size) {
    final unit = size.shortestSide / 200;
    if (unit <= 0) return;
    canvas.save();
    canvas.translate(size.width / 2, size.height / 2);
    canvas.scale(unit);
    final w = size.width / unit, h = size.height / unit;
    final a = 2 * pi * time;
    final c = _accent;
    final light = Color.lerp(c, Colors.white, .72)!;
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final fill = Paint();
    final beat = .5 + .5 * sin(a * 3);
    void spark(Offset at, double r) {
      final star = Path();
      for (var i = 0; i < 8; i++) {
        final p =
            at +
            Offset.fromDirection(
              pi * i / 4,
              i.isOdd
                  ? r * .18
                  : i % 4 == 0
                  ? r * .65
                  : r,
            );
        i == 0 ? star.moveTo(p.dx, p.dy) : star.lineTo(p.dx, p.dy);
      }
      canvas.drawPath(star, fill..color = light);
    }

    void ring(double r, double width, Color color) {
      canvas.drawCircle(
        Offset.zero,
        r,
        line
          ..color = color
          ..strokeWidth = width,
      );
    }

    void aura(Offset p, double r, double alpha) {
      _Frame._halo(canvas, p, r, c.withValues(alpha: alpha));
    }

    switch (decor) {
      case CardDecor.seal:
        canvas.translate(w * .18, h * .16);
        canvas.rotate(a);
        aura(Offset.zero, 46, .24);
        ring(50, 3, c.withValues(alpha: .28));
        ring(50, 1, light);
        ring(44, 1, c);
        ring(19, 1, c);
        for (var i = 0; i < 48; i++) {
          final theta = i * pi / 24;
          canvas.drawLine(
            Offset.fromDirection(theta, 46),
            Offset.fromDirection(theta, i % 4 == 0 ? 50 : 47.5),
            line
              ..strokeWidth = i % 4 == 0 ? 1.5 : .7
              ..color = light,
          );
        }
        canvas.rotate(-a * 2);
        for (var i = 0; i < 6; i++) {
          final p = Offset.fromDirection(i * pi / 3, 41);
          canvas.drawLine(
            p,
            Offset.fromDirection((i + 2) * pi / 3, 41),
            line
              ..strokeWidth = 1.2
              ..color = c,
          );
          spark(p, 4 + beat * 2);
        }
        spark(Offset.zero, 10 + beat * 6);
      case CardDecor.eclipse:
        canvas.translate(w * .18, h * .09);
        final radius = 36 + 2 * beat;
        aura(Offset.zero, 56, .68);
        canvas.rotate(a);
        for (var i = 0; i < 72; i++) {
          final theta = i * pi / 36;
          final r = radius + 3 + pow(sin(i * 47 + a * 3), 8) * 13;
          canvas.drawLine(
            Offset.fromDirection(theta, radius),
            Offset.fromDirection(theta, r.toDouble()),
            line
              ..strokeWidth = .9
              ..color = c.withValues(alpha: .5),
          );
        }
        canvas.drawCircle(Offset.zero, radius, fill..color = const Color(0xFF090A1B));
        ring(radius, 3, c);
        ring(radius + .7, 1.3, light);
        final flare = Offset(radius, 0);
        aura(flare, 12, .98);
        spark(flare, 17 + beat * 6);
        ring(radius - 6, .5, c.withValues(alpha: .45));
      case CardDecor.vortex:
      case CardDecor.crescent:
        final spiral = decor == CardDecor.vortex;
        canvas.translate(0, h * .1);
        canvas.rotate(a * (spiral ? 1 : 2));
        if (!spiral) canvas.scale(1.0, .62);
        aura(Offset.zero, 33, .3);
        final count = spiral ? 7 : 3;
        for (var i = 0; i < count; i++) {
          canvas.rotate(2 * pi / count);
          final ribbon = Path();
          final r = spiral ? 64 + 7 * sin(a * 3 + i) : 91 + 6 * cos(a * 3 + i);
          Offset at(double t, double width) =>
              Offset.fromDirection(t * (spiral ? 3.9 : 1.9), (spiral ? r * (1 - t) + 7 : r) - width * sin(t * pi));
          ribbon.moveTo(r + (spiral ? 7 : 0), 0);
          for (var j = 1; j <= 32; j++) {
            final p = at(j / 32, 0);
            ribbon.lineTo(p.dx, p.dy);
          }
          for (var j = 31; j >= 0; j--) {
            final p = at(j / 32, spiral ? 6 : 11);
            ribbon.lineTo(p.dx, p.dy);
          }
          canvas.drawPath(ribbon, fill..color = c.withValues(alpha: .82));
          canvas.drawPath(
            ribbon,
            line
              ..color = light
              ..strokeWidth = .75,
          );
          spark(at(.65, 0), 4 + beat * 3);
        }
      case CardDecor.wings:
        canvas.translate(0, h * .23);
        for (final side in [-1.0, 1.0]) {
          canvas.save();
          canvas.scale(side, 1);
          canvas.rotate(-.08 * sin(a * 2));
          for (var j = 0; j < 10; j++) {
            final x = 94 - j * 5.1, y = -94 + j * 13.0 + 4 * sin(a * 2 + j * .4);
            final feather = Path()
              ..moveTo(3, 0)
              ..cubicTo(32, y * .27 - 14, x - 22, y + 26, x, y)
              ..quadraticBezierTo(x - 3, y + 37, 3, 3)
              ..close();
            canvas.drawPath(feather, fill..color = Color.lerp(c, light, j / 12)!.withValues(alpha: .78));
            canvas.drawPath(
              feather,
              line
                ..color = light
                ..strokeWidth = .8,
            );
          }
          canvas.restore();
        }
        aura(Offset.zero, 17, .85);
        spark(Offset.zero, 12 + beat * 7);
      case CardDecor.lotusbloom:
        canvas.translate(0, h * .34);
        aura(const Offset(0, -20), 43, .35);
        for (var row = 0; row < 3; row++) {
          for (var i = -3; i <= 3; i++) {
            canvas.save();
            canvas.rotate(i * (.41 + .09 * beat) + sin(a + i) * .04);
            final len = 78 - row * 17.0;
            final petal = Path()
              ..moveTo(0, 0)
              ..quadraticBezierTo(-28, -len * .44, 0, -len)
              ..quadraticBezierTo(28, -len * .44, 0, 0);
            canvas.drawPath(petal, fill..color = Color.lerp(c, light, row * .23)!.withValues(alpha: .53));
            canvas.drawPath(
              petal,
              line
                ..color = light
                ..strokeWidth = .9,
            );
            canvas.restore();
          }
        }
        spark(Offset.zero, 15 + beat * 5);
      case CardDecor.fox:
        canvas.translate(w * .16, h * .14 + 4 * sin(a * 2));
        canvas.rotate(-.14 + .06 * sin(a));
        aura(Offset.zero, 54, .36);
        for (final side in [-1.0, 1.0]) {
          canvas.save();
          canvas.scale(side, 1);
          final mask = Path()
            ..moveTo(-.5, -30)
            ..lineTo(17, -26)
            ..lineTo(39, -52)
            ..quadraticBezierTo(46, -33, 36, -7)
            ..quadraticBezierTo(42, 19, 0, 43)
            ..close();
          canvas.drawPath(mask, fill..color = const Color(0xFFFFF3DF));
          final markings = Path()
            ..moveTo(23, -24)
            ..lineTo(37, -41)
            ..lineTo(32, -12)
            ..close()
            ..moveTo(7, 1)
            ..quadraticBezierTo(24, 3, 33, -11)
            ..quadraticBezierTo(26, 13, 7, 9)
            ..close()
            ..moveTo(9, 17)
            ..lineTo(32, 9)
            ..lineTo(25, 16)
            ..close()
            ..moveTo(11, 24)
            ..lineTo(26, 19)
            ..lineTo(21, 24)
            ..close();
          canvas.drawPath(markings, fill..color = c);
          final eye = Path()
            ..moveTo(7, 6)
            ..quadraticBezierTo(19, 7, 28, 0)
            ..quadraticBezierTo(17, 17, 7, 6);
          canvas.drawPath(eye, fill..color = const Color(0xFF161127));
          canvas.drawCircle(const Offset(17, 7), 1.2 + beat, fill..color = light);
          canvas.restore();
        }
        canvas.drawPath(
          Path()
            ..moveTo(0, -27)
            ..lineTo(6, -16)
            ..lineTo(0, -6)
            ..lineTo(-6, -16)
            ..close(),
          fill..color = c,
        );
        canvas.drawOval(const Rect.fromLTRB(-4, 24, 4, 29), fill..color = const Color(0xFF21152E));
        for (var i = 0; i < 8; i++) {
          spark(Offset.fromDirection(a + i * pi / 4, 57 + 6 * sin(i + a * 2)), 3 + 2 * cos(i + a * 3));
        }
      case CardDecor.speedlines:
        final random = Random(72);
        for (var i = 0; i < 58; i++) {
          final theta = random.nextDouble() * pi * 2;
          final life = (time * 6 + random.nextDouble()) % 1;
          final start = Offset.fromDirection(theta, 32 + life * life * size.longestSide / unit * .6);
          final tip = start + Offset.fromDirection(theta, life * 55);
          final delta = Offset.fromDirection(theta + pi / 2, .3 + life * 1.6);
          final streak = Path()
            ..moveTo(start.dx, start.dy)
            ..lineTo(tip.dx + delta.dx, tip.dy + delta.dy)
            ..lineTo(tip.dx - delta.dx, tip.dy - delta.dy);
          canvas.drawPath(streak, fill..color = (i % 5 == 0 ? light : c).withValues(alpha: .84 * sin(pi * life)));
        }
      case CardDecor.aura:
        for (final side in [-1.0, 1.0]) {
          canvas.save();
          canvas.scale(side, 1);
          for (var layer = 0; layer < 3; layer++) {
            final path = Path()..moveTo(w * .5, h * .5);
            for (var i = 0; i <= 38; i++) {
              final u = i / 38;
              final wave = .48 + .22 * sin(u * 22 + a * 3) + .19 * cos(u * 34 + a * 5 + layer) + .11 * sin(u * 81 + a * 6);
              final depth = wave * (61 - layer * 17) * (.5 + .5 * cos(u * pi));
              path.lineTo(w * .5 - depth, h * (.5 - u));
            }
            path.lineTo(w * .5, -h * .5);
            canvas.drawPath(path, fill..color = Color.lerp(c, light, layer * .44)!.withValues(alpha: .4 + .2 * layer));
          }
          canvas.restore();
        }
      case CardDecor.feathers:
      case CardDecor.wisps:
      case CardDecor.shards:
        final random = Random(143);
        for (var i = 0; i < 15; i++) {
          final t = (random.nextDouble() + time * (i.isEven ? 1 : 2)) % 1;
          final p = Offset(
            (random.nextDouble() - .5) * w + 12 * sin(i + t * 4 * pi),
            (h + 60) * (t - .5) * (decor == CardDecor.feathers ? 1 : -1),
          );
          canvas.save();
          canvas.translate(p.dx, p.dy);
          canvas.scale(.4 + .7 * random.nextDouble());
          if (decor == CardDecor.wisps) {
            aura(Offset.zero, 11, .6);
            final sway = 7 * sin(i + a * 5);
            final flame = Path()
              ..moveTo(0, 5)
              ..cubicTo(-18, 1, 5, -12, sway, -24)
              ..cubicTo(sway + 8, -10, 11, 5, 0, 5);
            canvas.drawPath(flame, fill..color = c);
            canvas.drawCircle(Offset.zero, 3.8, fill..color = light);
          } else if (decor == CardDecor.feathers) {
            canvas.rotate(.8 * cos(t * 4 * pi + i) + .5);
            final plume = Path()
              ..moveTo(0, 14)
              ..quadraticBezierTo(-13, -3, 6, -18)
              ..lineTo(4, -4)
              ..lineTo(0, 0)
              ..lineTo(5, -2)
              ..quadraticBezierTo(5, 9, 0, 14);
            canvas.drawPath(plume, fill..color = light.withValues(alpha: .86));
            canvas.drawPath(
              Path()
                ..moveTo(0, 19)
                ..quadraticBezierTo(-4, 5, 4, -13),
              line
                ..strokeWidth = 1
                ..color = c,
            );
          } else {
            canvas.rotate(i + .7 * sin(a * 2 + i));
            canvas.scale(.3 + .7 * cos(a * 3 + i).abs(), 1);
            final crystal = Path()
              ..moveTo(0, -18)
              ..lineTo(6, 1)
              ..lineTo(-1, 13)
              ..lineTo(-6, -2)
              ..close();
            canvas.drawPath(crystal, fill..color = c.withValues(alpha: .8));
            canvas.drawPath(
              Path()
                ..moveTo(0, -18)
                ..lineTo(-1, 13)
                ..lineTo(-6, -2),
              fill..color = light,
            );
            spark(const Offset(0, -18), 2 + beat * 3);
          }
          canvas.restore();
        }
      default:
        break;
    }
    canvas.restore();
  }
}
