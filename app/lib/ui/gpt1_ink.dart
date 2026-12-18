// Vector primitives shared only by the two private collections.
import 'dart:math';

import 'package:material_ui/material_ui.dart';

class GptInk {
  GptInk(this.canvas, this.t, this.a, this.b);
  final Canvas canvas;
  final double t;
  final Color a, b;
  double get phase => 2 * pi * t;
  double get sway => sin(phase);
  Color get ink => const Color(0xff080919);
  Color get white => const Color(0xfffffaf1);
  Color get shade => Color.lerp(ink, a, .32)!;
  Color get gleam => Color.lerp(white, b, .44)!;
  Color dim(Color color, double opacity) => color.withValues(alpha: opacity.clamp(0, 1));
  final _paint = Paint();
  Paint brush(Color color, [double width = 0]) => _paint
    ..shader = null
    ..color = color
    ..style = width == 0 ? PaintingStyle.fill : PaintingStyle.stroke
    ..strokeWidth = width;
  void at(double x, double y, void Function() draw, {double angle = 0, double scale = 1, double? sy}) {
    canvas.save();
    canvas.translate(x, y);
    canvas.rotate(angle);
    canvas.scale(scale, sy ?? scale);
    draw();
    canvas.restore();
  }

  void mirror(void Function() draw) {
    draw();
    at(0, 0, draw, scale: -1, sy: 1);
  }

  void radial(int count, void Function(int) draw, {double angle = 0}) {
    canvas.save();
    canvas.rotate(angle);
    for (var i = 0; i < count; i++) {
      draw(i);
      canvas.rotate(2 * pi / count);
    }
    canvas.restore();
  }

  void oval(double x, double y, double rx, double ry, Color color, [double width = 0]) {
    canvas.drawOval(Rect.fromCenter(center: Offset(x, y), width: rx * 2, height: ry * 2), brush(color, width));
  }

  void disc(double x, double y, double r, Color color, [double width = 0]) =>
      canvas.drawCircle(Offset(x, y), r, brush(color, width));
  void box(double x, double y, double w, double h, Color color, [double r = 0]) {
    final rect = Rect.fromLTWH(x, y, w, h);
    if (r == 0) {
      canvas.drawRect(rect, brush(color));
    } else {
      canvas.drawRRect(RRect.fromRectAndRadius(rect, Radius.circular(r)), brush(color));
    }
  }

  void line(double x, double y, double u, double v, Color color, [double width = 1]) =>
      canvas.drawLine(Offset(x, y), Offset(u, v), brush(color, width));
  void path(Path p, Color color, [double width = 0]) => canvas.drawPath(p, brush(color, width));
  void poly(List<double> points, Color color, [double width = 0]) {
    final p = Path()..moveTo(points[0], points[1]);
    for (int i = 2; i < points.length; i += 2) {
      p.lineTo(points[i], points[i + 1]);
    }
    if (width == 0) p.close();
    path(p, color, width);
  }

  void glow(double x, double y, double r, Color c) {
    final rect = Rect.fromCircle(center: Offset(x, y), radius: r);
    canvas.drawOval(rect, brush(white)..shader = RadialGradient(colors: [c, dim(c, 0)]).createShader(rect));
  }

  void star(double x, double y, double r, Color color) {
    path(
      Path()
        ..moveTo(x, y - r)
        ..quadraticBezierTo(x, y, x + r * .66, y)
        ..quadraticBezierTo(x, y, x, y + r)
        ..quadraticBezierTo(x, y, x - r * .66, y)
        ..quadraticBezierTo(x, y, x, y - r)
        ..close(),
      color,
    );
  }

  void jewel(double x, double y, double w, double h) {
    poly([x, y - h, x + w, y, x, y + h, x - w, y], b);
    poly([x, y - h, x, y + h, x - w, y], a);
    poly([x, y - h, x + w, y, x, y], gleam);
    poly([x - w, y, x, y + h, x, y], shade);
  }

  void heart(double x, double y, double r, Color color) {
    at(x, y, () {
      path(
        Path()
          ..moveTo(0, 1)
          ..cubicTo(-2, -.33, -.65, -1.45, 0, -.55)
          ..cubicTo(.65, -1.45, 2, -.33, 0, 1),
        color,
      );
      oval(-.48, -.41, .2, .11, dim(white, .8));
    }, scale: r);
  }

  void petal(double x, double y, double r, Color c, double angle) {
    at(
      x,
      y,
      () {
        path(
          Path()
            ..moveTo(0, 0)
            ..quadraticBezierTo(-.8, -.52, -.13, -1)
            ..lineTo(0, -.85)
            ..lineTo(.14, -1)
            ..quadraticBezierTo(.76, -.55, 0, 0),
          c,
        );
        line(0, 0, 0, -.62, dim(white, .6), .065);
      },
      scale: r,
      angle: angle,
    );
  }

  void bloom(double x, double y, double r) {
    at(x, y, () {
      radial(5, (i) => petal(0, 0, r, i.isEven ? b : gleam, 0));
      disc(0, 0, r * .26, a);
      disc(0, 0, r * .12, white);
    }, angle: x);
  }

  void wing() {
    for (int i = 0; i < 5; i++) {
      at(
        0,
        0,
        () {
          path(
            Path()
              ..moveTo(0, 0)
              ..quadraticBezierTo(10, -1, 25, -13)
              ..quadraticBezierTo(18, 6, 0, 0),
            i.isEven ? gleam : b,
          );
          path(
            Path()
              ..moveTo(0, 0)
              ..quadraticBezierTo(10, 3, 22, -9)
              ..quadraticBezierTo(16, 6, 0, 0),
            a,
          );
        },
        angle: .24 * i,
        scale: 1 - i * .1,
      );
    }
  }

  void skull() {
    path(
      Path()
        ..moveTo(-13, 6)
        ..cubicTo(-27, -27, 27, -27, 13, 6)
        ..lineTo(8, 9)
        ..lineTo(7, 15)
        ..lineTo(-7, 15)
        ..lineTo(-8, 9)
        ..close(),
      gleam,
    );
    mirror(() {
      poly([1, 1, 13, -4, 11, 4, 5, 6], ink);
      poly([3, 2, 11, -1, 6, 3], a);
      poly([0, 5, 3, 10, 0, 9], ink);
      poly([8, 9, 13, 4, 12, 8, 7, 12], a);
      line(3, 12, 3, 16, ink, 1.5);
    });
    poly([-10, -12, -4, -16, -6, -10, 0, -12, -7, -6, -6, -11], shade);
  }
}
