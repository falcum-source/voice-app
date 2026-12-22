part of 'card_styles.dart';

/// Small vector scenes. Each particle has a stable origin and an integer number
/// of cycles per loop, so changing the refresh rate never changes its path.
extension _CardMotifs on _Frame {
  void _wildlife(Canvas canvas, Size size) {
    final random = Random(21);
    final s = max(.45, _scale(size));
    final paint = Paint();
    final count = switch (decor) {
      CardDecor.koi => 3,
      CardDecor.jellies => 5,
      CardDecor.butterflies => 7,
      _ => 15,
    };
    for (var i = 0; i < count; i++) {
      final t = (time + i / count) % 1;
      final a = 2 * pi * t;
      final x = size.width * ((i * .618 + .15) % 1) + s * 18 * sin(2 * a);
      final y = (size.height + 80 * s) * t - 40 * s;
      final scale = s * (.65 + random.nextDouble() * .5);
      canvas.save();
      if (decor == CardDecor.koi) {
        final w = size.width * .37, h = size.height * .32;
        canvas.translate(size.width / 2 + w * cos(a), size.height * .56 + h * sin(a));
        canvas.rotate(atan2(h * cos(a), -w * sin(a)));
      } else {
        canvas.translate(x, decor == CardDecor.leaves ? y : size.height - y);
      }
      canvas.scale(scale);
      switch (decor) {
        case CardDecor.koi:
          final tail = 5 * sin(a * 7);
          final fins = Path()
            ..moveTo(-9, 0)
            ..lineTo(-25, tail - 6)
            ..lineTo(-21, tail)
            ..lineTo(-25, tail + 6)
            ..close()
            ..moveTo(2, 0)
            ..lineTo(-5, -10)
            ..lineTo(-3, 0)
            ..lineTo(-5, 10)
            ..close();
          canvas.drawPath(fins, paint..color = const Color(0xBFFFF2C9));
          final body = Path()
            ..moveTo(-17, tail * .45)
            ..cubicTo(23, -17, 23, 17, -17, tail * .45);
          canvas.drawPath(body, paint..color = i == 1 ? const Color(0xFFFFB348) : const Color(0xFFFFF3DB));
          canvas.drawCircle(const Offset(5, 0), 4, paint..color = const Color(0xFFF55337));
          canvas.drawCircle(const Offset(-4, -1), 2.6, paint);
          for (final side in [-1.0, 1.0]) {
            canvas.drawCircle(Offset(10, side * 2), 1, paint..color = const Color(0xFF2E193A));
          }
        case CardDecor.jellies:
          final pulse = sin(a * 5);
          final tint = i.isEven ? const Color(0xFF84EEFF) : const Color(0xFFE199FF);
          _Frame._halo(canvas, Offset.zero, 15, tint.withValues(alpha: .28));
          final trails = Path();
          for (var k = -2; k <= 2; k++) {
            final dx = k * 4.0, sway = sin(a * 4 + k) * 5;
            trails
              ..moveTo(dx, 0)
              ..cubicTo(dx + sway, 10, dx - sway, 14, dx + sway, 23 - k.abs() * 3);
          }
          canvas.drawPath(
            trails,
            Paint()
              ..color = tint.withValues(alpha: .72)
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1.3,
          );
          canvas.scale(1 + pulse * .12, 1 - pulse * .12);
          canvas.drawArc(const Rect.fromLTRB(-13, -12, 13, 14), pi, pi, true, paint..color = tint.withValues(alpha: .82));
          canvas.drawOval(const Rect.fromLTRB(-13, -1, 13, 4), paint..color = const Color(0xCCFFF4FF));
        case CardDecor.butterflies:
          canvas.rotate(.45 * sin(2 * a));
          canvas.scale(.22 + .78 * cos(9 * a).abs(), 1);
          for (final side in [-1.0, 1.0]) {
            canvas.save();
            canvas.scale(side, 1);
            final wing = Path()
              ..moveTo(0, 0)
              ..cubicTo(16, -22, 17, -2, 7, 1)
              ..cubicTo(13, 9, 3, 14, 0, 1);
            canvas.drawPath(wing, paint..color = i.isEven ? const Color(0xFF86CFFF) : const Color(0xFFFF98CD));
            canvas.drawCircle(const Offset(8, -5), 2, paint..color = Colors.white70);
            canvas.restore();
          }
          canvas.drawOval(const Rect.fromLTRB(-1, -5, 1, 6), paint..color = const Color(0xFF49275F));
        case CardDecor.leaves:
          canvas.rotate(a * 2 + i);
          canvas.scale(1, .45 + .55 * sin(a * 3).abs());
          final leaf = Path()
            ..moveTo(-12, 0)
            ..quadraticBezierTo(3, -13, 12, 0)
            ..quadraticBezierTo(-3, 13, -12, 0);
          canvas.drawPath(leaf, paint..color = const [Color(0xFFFFBD44), Color(0xFFFF713A), Color(0xFFE6503A)][i % 3]);
          canvas.drawLine(
            const Offset(-15, 0),
            const Offset(8, 0),
            paint
              ..color = const Color(0xAA8B3513)
              ..strokeWidth = 1,
          );
        default:
          break;
      }
      canvas.restore();
    }
  }

  void _celebration(Canvas canvas, Size size) {
    final s = max(.45, _scale(size));
    final paint = Paint()..strokeCap = StrokeCap.round;
    const palette = [Color(0xFFFF749F), Color(0xFFFFD35E), Color(0xFF66F0DD), Color(0xFFB098FF)];
    final random = Random(56);
    final count = switch (decor) {
      CardDecor.confetti => 36,
      CardDecor.fireworks => 4,
      CardDecor.hearts => 16,
      _ => 9,
    };
    final heart = Path()
      ..moveTo(0, 8)
      ..cubicTo(-18, -5, -5, -12, 0, -5)
      ..cubicTo(5, -12, 18, -5, 0, 8);
    for (var i = 0; i < count; i++) {
      final t = (time * (decor == CardDecor.fireworks ? 3 : 1) + i / count) % 1;
      final x = (i * .618 + .2) % 1 * size.width;
      final tint = palette[i % 4];
      final fade = sin(pi * t);
      if (decor == CardDecor.fireworks) {
        final center = Offset(x, size.height * (.2 + .16 * i));
        final radius = size.shortestSide * .25 * (1 - (1 - t) * (1 - t));
        for (var j = 0; j < 20; j++) {
          final delta = Offset.fromDirection(j * pi / 10, radius * (j.isEven ? 1 : .72));
          final end = center + delta + Offset(0, 38 * s * t * t);
          canvas.drawLine(
            end - delta * (.32 * (1 - t)),
            end,
            paint
              ..color = tint.withValues(alpha: fade)
              ..strokeWidth = s * 2.4,
          );
        }
        continue;
      }
      final y = (size.height + 50 * s) * t - 25 * s;
      canvas.save();
      canvas.translate(x + 16 * s * sin(4 * pi * t), decor == CardDecor.confetti ? y : size.height - y);
      final scale = s * (.6 + .5 * random.nextDouble());
      canvas.scale(scale);
      canvas.rotate(.25 * sin(t * 4 * pi));
      switch (decor) {
        case CardDecor.lanterns:
          _Frame._halo(canvas, Offset.zero, 18, const Color(0x99FF9236));
          canvas.drawRRect(
            RRect.fromRectAndRadius(const Rect.fromLTRB(-8, -11, 8, 10), const Radius.circular(4)),
            Paint()
              ..shader = const LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color(0xFFFF5247), Color(0xFFFFD04C)],
              ).createShader(const Rect.fromLTRB(-8, -11, 8, 10)),
          );
          canvas.drawOval(const Rect.fromLTRB(-6, 7, 6, 11), paint..color = const Color(0xFFFFFAAA));
        case CardDecor.hearts:
          canvas.scale(.7 + .24 * sin(t * 6 * pi));
          canvas.drawPath(
            heart,
            paint..color = Color.lerp(const Color(0xFFFF397C), const Color(0xFFFFB6DD), i / count)!.withValues(alpha: fade),
          );
          canvas.drawCircle(const Offset(-4, -4), 1.5, paint..color = Colors.white.withValues(alpha: fade));
        case CardDecor.confetti:
          canvas.rotate(t * 6 * pi + i);
          canvas.drawRect(Rect.fromLTRB(-3, -6, 3, -5 + 11 * cos(t * 8 * pi).abs()), paint..color = tint);
        default:
          break;
      }
      canvas.restore();
    }
  }

  void _nightlife(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final s = max(.5, _scale(size));
    final paint = Paint();
    final random = Random(22);
    switch (decor) {
      case CardDecor.skyline:
        for (var i = 0; i < 18; i++) {
          final x = i * w / 18, top = h * (.77 + .17 * random.nextDouble());
          canvas.drawRect(
            Rect.fromLTRB(x, top, x + w / 18 + .5, h),
            paint..color = i.isEven ? const Color(0xFF172544) : const Color(0xFF090E25),
          );
          for (var j = 0; j < 5; j++) {
            final y = top + 4 * s + j * 8 * s;
            if (y >= h) break;
            final glow = .5 + .4 * cos(4 * pi * time + i * 9 + j * 3);
            canvas.drawRect(
              Rect.fromLTWH(x + 3 * s, y, w / 36, 2.4 * s),
              paint..color = const Color(0xFFFFDA85).withValues(alpha: glow),
            );
          }
        }
        final train = Offset((w + 70 * s) * time - 35 * s, h * .94);
        canvas.drawLine(
          train - Offset(35 * s, 0),
          train + Offset(35 * s, 0),
          paint
            ..color = const Color(0xFF51ECF5)
            ..strokeWidth = 2 * s,
        );
      case CardDecor.equalizer:
        final bars = Paint()
          ..shader = const LinearGradient(colors: [Color(0xFF55ECD6), Color(0xFF9672FF), Color(0xFFFF66B7)])
              .createShader(Offset.zero & size);
        for (var i = 0; i < 32; i++) {
          final level = .52 + .28 * sin(16 * pi * time + i * .65) + .2 * cos(28 * pi * time - i * 1.3);
          canvas.drawRRect(
            RRect.fromRectAndRadius(
              Rect.fromLTWH(i * w / 32, h * (.97 - .2 * level), w / 42, h * (.03 + .2 * level)),
              Radius.circular(3 * s),
            ),
            bars,
          );
        }
      case CardDecor.planets:
        final c = Offset(w * .72, h * .72);
        final unit = size.shortestSide * .075;
        _Frame._halo(canvas, c, unit * 1.7, const Color(0xCCFF8A28));
        canvas.drawCircle(c, unit * .68, paint..color = const Color(0xFFFFE598));
        for (var i = 0; i < 3; i++) {
          final r = unit * (1.55 + i);
          canvas.drawCircle(
            c,
            r,
            Paint()
              ..style = PaintingStyle.stroke
              ..color = Colors.white30,
          );
          final at = c + Offset.fromDirection(time * 2 * pi * (3 - i) + i * 2, r);
          canvas.drawCircle(
            at,
            unit * (.21 + .08 * i),
            paint..color = const [Color(0xFFFF806E), Color(0xFF73EAFF), Color(0xFFBCA9FF)][i],
          );
        }
      case CardDecor.ripples:
        paint
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6 * s;
        for (var i = 0; i < 10; i++) {
          final c = Offset(random.nextDouble() * w, random.nextDouble() * h);
          final t = (time * 2 + i / 10) % 1;
          for (final lag in [0.0, .22]) {
            if (t <= lag) continue;
            final r = (t - lag) * size.shortestSide * .21;
            canvas.drawOval(
              Rect.fromCenter(center: c, width: 2 * r, height: .74 * r),
              paint..color = const Color(0xFF8EEFFF).withValues(alpha: .7 * (1 - t)),
            );
          }
        }
      default:
        break;
    }
  }

  static final _leaf = Path()
      ..moveTo(0, 0)
      ..quadraticBezierTo(7, -1, 9, 7)
      ..quadraticBezierTo(1, 8, 0, 0);
  static final _diamond = Path()
      ..moveTo(-9, 0)
      ..lineTo(0, -5)
      ..lineTo(9, 0)
      ..lineTo(0, 5)
      ..close();
  static final _arrow = Path()
      ..moveTo(-6, -4)
      ..lineTo(1, 0)
      ..lineTo(-6, 4)
      ..lineTo(0, 4)
      ..lineTo(7, 0)
      ..lineTo(0, -4)
      ..close();
  static final _frond = () {
    final path = Path()
      ..moveTo(0, 0)
      ..lineTo(0, 12);
    for (var j = 0; j < 3; j++) {
      for (final side in const [-1.0, 1.0]) {
        path
          ..moveTo(0, j * 3.0)
          ..lineTo(side * (7 - j), j * 3.0 + 4);
      }
    }
    return path;
  }();
  static final _petals = List.generate(5, (j) => Offset.fromDirection(j * 2 * pi / 5, 4.2));

  // Stationary motifs share the sampled rim. Different gaps give at most three sets of placements per rim.
  static final _placements = Expando<Map<int, List<(Offset, double)>>>();

  static (Offset, double) _place(List<(Offset, Offset)> points, double u) {
    final (p, inward) = _Frame._along(points, u * points.length);
    return (p, atan2(-inward.dx, inward.dy));
  }

  /// Every frost leaf from one kept white leaf, coloured and turned, in a single draw. False until it's been made.
  bool _frostRim(Canvas canvas, double s, List<(Offset, double)> positions, Color base, Color light) {
    final ratio = _Layers.pixelRatio * s;
    const leaf = Rect.fromLTRB(-10, -3, 10, 15);
    final image = _Layers.of(('frost leaf', ratio), (leaf.width * ratio).ceil(), (leaf.height * ratio).ceil(), (kept) {
      kept
        ..scale(ratio)
        ..translate(-leaf.left, -leaf.top)
        ..drawPath(
          _frond,
          Paint()
            ..color = Colors.white
            ..style = PaintingStyle.stroke
            ..strokeCap = StrokeCap.round
            ..strokeWidth = 1.7,
        );
    });
    if (image == null) return false;
    final whole = Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble());
    canvas.drawAtlas(
      image,
      [
        for (final (i, (p, angle)) in positions.indexed)
          RSTransform.fromComponents(
            rotation: angle + .22 * sin(i + turn * 4 * pi),
            scale: s / ratio,
            anchorX: -leaf.left * ratio,
            anchorY: -leaf.top * ratio,
            translateX: p.dx,
            translateY: p.dy,
          ),
      ],
      List.filled(positions.length, whole),
      [
        for (var i = 0; i < positions.length; i++)
          Color.lerp(base, light, .5 + .5 * cos((i / positions.length * 5 - turn * 3) * 2 * pi))!,
      ],
      BlendMode.modulate,
      null,
      Paint()..filterQuality = FilterQuality.low,
    );
    return true;
  }

  /// Orient each motif along the rounded rim, with its local Y axis pointing
  /// into the card. Only the pulse travels on the garden and jewellery frames.
  void _motifEdge(Canvas canvas, Size size, List<Color> colors) {
    final s = max(.48, _scale(size));
    final inset = 2 + 4 * s;
    final points = _edgePoints(size, inset, 3);
    final gap = switch (edge) {
      FrameKind.beats || FrameKind.piano || FrameKind.sunburst => 7,
      FrameKind.pearls || FrameKind.braid => 11,
      _ => 20,
    };
    final count = (points.length * 3 / (gap * s)).round().clamp(12, 180);
    final base = colors.first, light = colors.last;
    final pen = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 1.6 * s
      ..color = base;
    final fill = Paint();
    final rect = (Offset.zero & size).deflate(1.5);
    canvas.drawRRect(RRect.fromRectAndRadius(rect, Radius.circular(radius)), pen);
    final moving = edge == FrameKind.chevron || edge == FrameKind.chain;
    final positions = moving ? null : (_placements[points] ??= {}).putIfAbsent(
      count, () => List.generate(count, (i) => _place(points, i / count)),
    );
    final pulsing = edge != FrameKind.rosettes && edge != FrameKind.braid;
    final tinted = pulsing && edge != FrameKind.piano && edge != FrameKind.lotus;
    pen.strokeWidth = 1.7;
    if (edge == FrameKind.frostleaf && _frostRim(canvas, s, positions!, base, light)) return;
    for (var i = 0; i < count; i++) {
      final u = i / count;
      final (p, angle) = positions == null ? _place(points, u + turn) : positions[i];
      final pulse = pulsing ? .5 + .5 * cos((u * 5 - turn * 3) * 2 * pi) : 0.0;
      if (tinted) {
        final tint = Color.lerp(base, light, pulse)!;
        fill.color = tint;
        pen.color = tint;
      }
      canvas.save();
      canvas.translate(p.dx, p.dy);
      canvas.rotate(angle);
      canvas.scale(s);
      switch (edge) {
        case FrameKind.diamonds:
          canvas.drawPath(_diamond, fill);
          canvas.drawPath(_diamond, pen..color = light);
          canvas.drawLine(const Offset(-6, 0), const Offset(5, 0), pen..color = base);
        case FrameKind.pearls:
          canvas.drawCircle(Offset.zero, 4 + .75 * pulse, fill);
          canvas.drawCircle(const Offset(-1, -1.5), 1.6, fill..color = Colors.white);
        case FrameKind.chain:
          canvas.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTRB(-8, -4, 8, 4), const Radius.circular(4)), pen);
          canvas.drawLine(const Offset(5, 0), const Offset(14, 0), pen..color = light);
        case FrameKind.rosettes:
          canvas.rotate(turn * 2 * pi);
          fill.color = base;
          for (final petal in _petals) {
            canvas.drawCircle(petal, 3.3, fill);
          }
          canvas.drawCircle(Offset.zero, 2.7, fill..color = light);
        case FrameKind.beats:
          final h = 3 + 6 * pulse + 3 * sin(i * 1.6 + turn * 12 * pi);
          canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTRB(-2, -3, 2, h), const Radius.circular(2)), fill);
        case FrameKind.chevron:
          canvas.drawPath(_arrow, fill);
        case FrameKind.piano:
          canvas.drawRect(Rect.fromLTRB(-3, -4, 3, 6 + 2 * pulse), fill..color = light);
          if (i % 7 != 2 && i % 7 != 6) canvas.drawRect(const Rect.fromLTRB(1, -4, 5, 2), fill..color = base);
        case FrameKind.braid:
          final a = (u * 12 - turn * 2) * 2 * pi;
          final y = 4 * sin(a), next = 4 * sin(a + 24 * pi / count);
          canvas.drawLine(Offset(0, -y), Offset(11, -next), pen..color = light);
          canvas.drawLine(Offset(0, y), Offset(11, next), pen..color = base);
        case FrameKind.ivy:
          canvas.rotate(.35 * pulse - .2);
          canvas.drawPath(_leaf, fill);
          canvas.scale(-1, 1);
          canvas.drawPath(_leaf, fill..color = base);
        case FrameKind.lotus:
          for (final side in const [-1, 1]) {
            canvas.save();
            canvas.scale(side.toDouble(), 1);
            canvas.rotate(.25 * pulse);
            canvas.drawPath(_leaf, fill..color = base);
            canvas.restore();
          }
          canvas.drawOval(Rect.fromLTWH(-2.5, -1, 5, 8 + 4 * pulse), fill..color = light);
        case FrameKind.frostleaf:
          canvas.rotate(.22 * sin(i + turn * 4 * pi));
          canvas.drawPath(_frond, pen);
        case FrameKind.sunburst:
          canvas.drawLine(const Offset(0, -3), Offset(0, (i.isEven ? 11 : 5) * (.6 + .4 * pulse)), pen);
        default:
          break;
      }
      canvas.restore();
    }
  }
}
