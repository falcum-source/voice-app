import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../com.dart';
import 'com_emblem.dart';
import 'theme.dart';

/// What happens when on the results of a COM game, in seconds: the title lands with its sound, the Elo counts, and a
/// new rank's badge replaces the old one. The times follow the sounds (assets/sounds/com_win.mp3, com_rankUp.mp3, ...).
class RecapScene {
  RecapScene({
    required this.from,
    required this.to,
    required this.outcome,
    this.cheater = false,
    this.before,
    this.after,
  });

  /// Your Elo before and after the game.
  final int from, to;
  final String outcome;

  /// It closed on a cheater's ban, which lands with the title ([RecapBan], com_cheater.mp3).
  final bool cheater;

  /// The title of your rank before and after it. Null while you have none.
  final String? before, after;

  /// When the sound of a new rank starts, and with it the end of the old badge.
  static const rankAt = 2.35;
  static const counting = 1.55;

  bool get won => outcome == 'win';

  /// The title comes at you instead of dropping in.
  bool get slams => won || cheater;
  bool get changed => before != after;
  bool get first => changed && before == null;

  /// The new badge bursts in. Otherwise the old one breaks.
  bool get rises => comRankOrder(after) > comRankOrder(before);

  /// The title touches down.
  double get land => switch (outcome) {
    'win' => .76,
    'missed' => .36,
    _ when cheater => 1.35,
    _ => .62,
  };
  double get start => first ? 1.9 : rankAt;

  /// The moment the badge changes.
  double get hit => !changed ? double.infinity : start + (first ? .5 : (rises ? .62 : .38));

  /// The Elo is final.
  double get done => !changed ? 2.55 : hit + (first ? 1.3 : .9);
  double get end => done + 1.7;

  /// The Elo between the two ranks, where the count waits for the badge. With none between them (the top 100 can
  /// change within a rank's Elo) the badge waits for the whole count.
  int get _wall {
    final wall = comRankAt(max(from, to)).elo;
    return wall > min(from, to) ? wall : to;
  }

  double rating(double t) {
    double count(num a, num b, double start, double end) =>
        a + (b - a) * Curves.easeInOutCubic.transform(((t - start) / (end - start)).clamp(0, 1));
    if (!changed) return count(from, to, counting, done);
    if (first) return count(from, to, hit + .35, done);
    return t < hit + .3 ? count(from, _wall, counting, start + .05) : count(_wall, to, hit + .3, done);
  }

  String? title(double t) => t >= hit ? after : before;

  /// The filled part of the bar at [t]: up to your Elo in the rank's colour, with what the game changed after it.
  ({int low, int high, double solid, double change}) bar(double t) {
    // Losing your rank ends exactly on its first Elo, which still counts as that rank until the badge breaks.
    final rank = comRankAt(changed && !first ? (t >= hit ? to : from) : (t >= hit || !changed ? to : from));
    final next = comRanks.indexOf(rank) + 1;
    final low = rank.elo, high = next < comRanks.length ? comRanks[next].elo : rank.elo + 200;
    double at(num rating) => ((rating - low) / (high - low)).clamp(0, 1).toDouble();
    final now = rating(t), start = at(rank == comRankAt(from) ? from : _wall);
    return (low: low, high: high, solid: min(start, at(now)), change: max(start, at(now)));
  }
}

double _part(double t, double start, double length) => ((t - start) / length).clamp(0, 1).toDouble();

// The same scatter every time.
double _random(int n) {
  final x = sin(n * 127.1 + 311.7) * 43758.5453;
  return x - x.floorToDouble();
}

/// The badge, and everything that flies off it. Draws outside its own box.
class RecapBadge extends CustomPainter {
  RecapBadge(this.scene, this.time) : super(repaint: time);
  final RecapScene scene;
  final Animation<double> time;

  @override
  bool shouldRepaint(RecapBadge old) => old.scene != scene || old.time != time;

  static const _grey = ColorFilter.matrix([
    .3, .6, .1, 0, 0, //
    .3, .6, .1, 0, 0,
    .3, .6, .1, 0, 0,
    0, 0, 0, 1, 0,
  ]);

  @override
  void paint(Canvas canvas, Size box) {
    final t = time.value, size = box.width * 1.2, h = t - scene.hit;
    final color = ComEmblem.colorOf(scene.title(t));
    final area = Rect.fromCircle(center: Offset.zero, radius: size);
    final paint = Paint();
    canvas.save();
    canvas.translate(box.width / 2, box.height / 2);

    void badge(
      String? title, {
      double scale = 1,
      double opacity = 1,
      Offset at = Offset.zero,
      double turn = 0,
      bool glow = false,
      bool grey = false,
    }) {
      if (opacity <= 0 || scale <= 0) return;
      canvas.save();
      canvas.translate(at.dx, at.dy);
      canvas.rotate(turn);
      canvas.scale(scale);
      final layer = opacity < 1 || glow || grey;
      if (layer) {
        canvas.saveLayer(
          area,
          Paint()
            ..color = Colors.black.withValues(alpha: opacity)
            ..blendMode = glow ? BlendMode.plus : BlendMode.srcOver
            ..colorFilter = grey ? _grey : null,
        );
      }
      ComEmblem.draw(canvas, title, box.width);
      if (layer) canvas.restore();
      canvas.restore();
    }

    if (!scene.changed) {
      // A small nod once the Elo is there.
      final nod = sin(_part(t, scene.done, .3) * pi) * .07;
      badge(scene.after, scale: 1 + (scene.to >= scene.from ? nod : -nod));
    } else if (scene.rises) {
      _rise(canvas, t, h, size, color, paint, badge);
    } else {
      _fall(canvas, t, h, size, area, paint, badge);
    }
    canvas.restore();
  }

  void _rise(
    Canvas canvas,
    double t,
    double h,
    double size,
    Color color,
    Paint paint,
    void Function(String?, {double scale, double opacity, Offset at, double turn, bool glow}) badge,
  ) {
    if (h < 0) {
      // Charging: it shakes, glows and pulls light in.
      final charge = _part(t, scene.start - .1, scene.hit - scene.start + .1), k = charge * charge;
      if (k > 0) {
        final circle = Rect.fromCircle(center: Offset.zero, radius: size * .8);
        canvas.drawRect(
          circle,
          Paint()
            ..shader = RadialGradient(
              colors: [
                color.withValues(alpha: .55 * k),
                color.withValues(alpha: 0),
              ],
            ).createShader(circle),
        );
        for (int i = 0; i < 22; i++) {
          final p = (charge * 2.2 + _random(i)) % 1;
          canvas.drawCircle(
            Offset.fromDirection(_random(i + 20) * 2 * pi, size * (1.05 - p * .75)),
            1.3,
            paint..color = Colors.white.withValues(alpha: k * p),
          );
        }
      }
      final scale = 1 + .1 * k - .22 * _part(charge, .85, .15);
      final at = Offset(sin(t * 95) * 5 * k, cos(t * 81) * 4 * k), turn = sin(t * 70) * .05 * k;
      badge(scene.before, scale: scale, at: at, turn: turn);
      if (k > .02) badge(scene.before, scale: scale, at: at, turn: turn, opacity: .75 * k, glow: true);
      return;
    }
    // A flash of light behind it.
    final flash = 1 - _part(h, 0, .35);
    if (flash > 0) {
      final circle = Rect.fromCircle(center: Offset.zero, radius: size * 2.2);
      canvas.drawRect(
        circle,
        Paint()
          ..shader = RadialGradient(
            colors: [
              Colors.white.withValues(alpha: .42 * flash),
              Colors.white.withValues(alpha: 0),
            ],
          ).createShader(circle),
      );
    }
    final rays = 1 - _part(h, .5, 1.5);
    if (rays > 0) {
      final circle = Rect.fromCircle(center: Offset.zero, radius: size * 1.25);
      final beam = Path();
      for (int i = 0; i < 12; i++) {
        final a = h * .5 + i * pi / 6;
        beam
          ..moveTo(0, 0)
          ..lineTo(cos(a - .1) * size * 1.3, sin(a - .1) * size * 1.3)
          ..lineTo(cos(a + .1) * size * 1.3, sin(a + .1) * size * 1.3)
          ..close();
      }
      canvas.drawPath(
        beam,
        Paint()
          ..shader = RadialGradient(
            stops: const [.1, 1],
            colors: [
              color.withValues(alpha: .5 * rays),
              color.withValues(alpha: 0),
            ],
          ).createShader(circle),
      );
    }
    for (final (delay, reach, tint) in [(0.0, 2.6, color), (.12, 1.7, Colors.white)]) {
      final p = _part(h, delay, .75);
      if (p <= 0 || p >= 1) continue;
      canvas.drawCircle(
        Offset.zero,
        size * (.3 + reach * Curves.easeOutCubic.transform(p) * .55),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 9 * (1 - p) + .5
          ..color = tint.withValues(alpha: 1 - p),
      );
    }
    if (h < .8) {
      // The old badge in nine pieces.
      final p = Curves.easeOutCubic.transform(h / .8);
      final whole = Rect.fromCircle(center: Offset.zero, radius: size * .7);
      for (int i = 0; i < 9; i++) {
        final a = i / 9 * 2 * pi;
        canvas.save();
        final way = Offset.fromDirection(a + pi / 9, size * .95 * p);
        canvas.translate(way.dx, way.dy + size * .5 * h * h);
        canvas.rotate((_random(i) - .5) * 7 * p);
        canvas.clipPath(
          Path()
            ..moveTo(0, 0)
            ..arcTo(whole, a, 2 * pi / 9, false)
            ..close(),
        );
        badge(scene.before, opacity: 1 - h / .8);
        canvas.restore();
      }
    }
    if (h < 1.5) {
      final p = Curves.easeOutCubic.transform(h / 1.5);
      for (int i = 0; i < 54; i++) {
        final way = Offset.fromDirection(_random(i + 100) * 2 * pi, size * (.35 + _random(i + 200) * 1.7) * p);
        canvas.drawCircle(
          way.translate(0, size * .33 * h * h),
          (1.4 + _random(i + 300) * 3.2) * (1 - h / 2),
          paint..color = (i % 3 == 0 ? Colors.white : color).withValues(alpha: 1 - h / 1.5),
        );
      }
    }
    final p = _part(h, 0, .42);
    final scale = p < 1 ? .25 + .75 * (1 + .62 * sin(p * pi)) * Curves.easeOutBack.transform(p) : 1.0;
    badge(scene.after, scale: scale);
    badge(scene.after, scale: scale, opacity: 1 - _part(h, 0, .4), glow: true);
    final shine = _part(h, .75, .55);
    if (shine > 0 && shine < 1) {
      canvas.save();
      canvas.clipPath(Path()..addOval(Rect.fromCircle(center: Offset.zero, radius: size * .42)));
      canvas.translate(-size + shine * size * 2, 0);
      canvas.rotate(.4);
      final streak = Rect.fromCenter(center: Offset.zero, width: size * .22, height: size * 2);
      canvas.drawRect(
        streak,
        Paint()
          ..blendMode = BlendMode.plus
          ..shader = const LinearGradient(colors: [Color(0x00FFFFFF), Color(0x88FFFFFF), Color(0x00FFFFFF)])
              .createShader(streak),
      );
      canvas.restore();
    }
  }

  // The crack from top to bottom, in parts of the badge's size.
  static const _crack = [
    Offset(.08, -.5), Offset(-.06, -.27), Offset(.09, -.05), //
    Offset(-.07, .17), Offset(.05, .34), Offset(-.02, .52),
  ];

  void _fall(
    Canvas canvas,
    double t,
    double h,
    double size,
    Rect area,
    Paint paint,
    void Function(String?, {double scale, double opacity, Offset at, bool grey}) badge,
  ) {
    if (h < 0) {
      // One crack with each falling note.
      final cracks = [0.0, .12, .24].where((after) => t >= scene.start + after).length;
      final jolt = cracks == 0 ? 0.0 : exp(-(t - scene.start - (cracks - 1) * .12) * 16) * 5;
      badge(scene.before, at: Offset(sin(t * 110) * jolt, 0));
      if (cracks == 0) return;
      final line = Path()..moveTo(_crack[0].dx * size, _crack[0].dy * size);
      for (final p in _crack.take(cracks * 2).skip(1)) {
        line.lineTo(p.dx * size, p.dy * size);
      }
      canvas.drawPath(
        line,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = size * .015
          ..strokeJoin = StrokeJoin.round
          ..color = surfaceColor.withValues(alpha: 1),
      );
      return;
    }
    if (h < .9) {
      final p = h / .9;
      for (final side in [-1.0, 1.0]) {
        canvas.save();
        canvas.translate(side * size * .32 * Curves.easeOutCubic.transform(p), size * .9 * p * p);
        canvas.rotate(side * .75 * p);
        final half = Path()..moveTo(side * size, -size);
        for (final c in _crack) {
          half.lineTo(c.dx * size, c.dy * size);
        }
        canvas.clipPath(
          half
            ..lineTo(side * size, size)
            ..close(),
        );
        final opacity = 1 - pow(p, 1.5).toDouble();
        badge(scene.before, opacity: opacity);
        badge(scene.before, opacity: opacity * min(1, p * 2), grey: true);
        canvas.restore();
      }
    }
    if (h < .8) {
      final p = h / .8;
      for (int i = 0; i < 16; i++) {
        canvas.drawRect(
          Rect.fromLTWH(
            (_random(i) - .5) * size * (.3 + p),
            (_random(i + 40) - .5) * size * .8 + size * .8 * p * p,
            2 + _random(i) * 3,
            2 + _random(i) * 3,
          ),
          paint..color = mutedText.withValues(alpha: (1 - p) * .8),
        );
      }
    }
    final p = Curves.easeOutCubic.transform(_part(h, .3, .6));
    badge(scene.after, scale: .8 + .2 * p, opacity: p, at: Offset(0, -14 * (1 - p)));
  }
}

/// A cheater being caught: a scan closes in on them, locks on, and the ban comes down and cuts them in two. The times
/// are those of its sound (`cheater` in tool/make_com_sounds.py). Draws outside its own box, on a 48-unit grid.
class RecapBan extends CustomPainter {
  RecapBan(this.scene, this.time) : super(repaint: time);
  final RecapScene scene;
  final Animation<double> time;

  static const _pings = [0.0, .3, .55, .75, .89];
  static const _glitches = [(.18, .09), (.44, .1), (.68, .08), (.82, .12), (1.16, .17)];

  /// The scan has them.
  static const _lock = 1.0;

  @override
  bool shouldRepaint(RecapBan old) => old.scene != scene || old.time != time;

  @override
  void paint(Canvas canvas, Size box) {
    canvas.save();
    canvas.translate(box.width / 2, box.height / 2);
    canvas.scale(box.width / 48);
    final t = time.value, h = t - scene.land;
    h < 0 ? _hunt(canvas, t) : _banned(canvas, h);
    canvas.restore();
  }

  static Path _mirror(Path Function(double side) half) => half(1)..addPath(half(-1), Offset.zero);

  /// Someone in a hood, with their eyes as bright as [eyes].
  static void _figure(Canvas canvas, double eyes) {
    final paint = Paint()..color = const Color(0xFF17181D);
    final disc = Path()..addOval(Rect.fromCircle(center: Offset.zero, radius: 20));
    canvas.save();
    canvas.clipPath(disc);
    canvas.drawPath(disc, paint);
    canvas.drawPath(
      Path()
        ..moveTo(-21, 22)
        ..quadraticBezierTo(-19, 10, -8, 8)
        ..lineTo(8, 8)
        ..quadraticBezierTo(19, 10, 21, 22)
        ..close(),
      paint..color = const Color(0xFF474D59),
    );
    canvas.drawPath(
      _mirror(
        (x) => Path()
          ..moveTo(0, -17)
          ..cubicTo(13 * x, -15, 13 * x, 1, 10 * x, 10)
          ..quadraticBezierTo(6 * x, 14, 0, 15)
          ..close(),
      ),
      paint..color = const Color(0xFF69707E),
    );
    canvas.drawPath(
      _mirror(
        (x) => Path()
          ..moveTo(0, -11)
          ..cubicTo(9 * x, -9, 9 * x, 3, 0, 10)
          ..close(),
      ),
      paint..color = const Color(0xFF0B0C0F),
    );
    final slits = _mirror(
      (x) => Path()
        ..moveTo(6.2 * x, -3.4)
        ..lineTo(1.5 * x, -.6)
        ..lineTo(2.1 * x, 1.3)
        ..lineTo(5.9 * x, -.3)
        ..close(),
    );
    canvas.drawPath(slits, paint..color = Color.lerp(const Color(0xFF33363E), danger, eyes)!);
    if (eyes > 0) {
      for (final x in [-4.0, 4.0]) {
        final glow = Rect.fromCircle(center: Offset(x, -.8), radius: 6);
        canvas.drawRect(
          glow,
          Paint()
            ..blendMode = BlendMode.plus
            ..shader = RadialGradient(
              colors: [
                danger.withValues(alpha: .5 * eyes),
                danger.withValues(alpha: 0),
              ],
            ).createShader(glow),
        );
      }
    }
    canvas.restore();
  }

  /// The corners of the sight around them.
  static void _sight(Canvas canvas, double radius, double turn, double opacity, Color color, double width) {
    if (opacity <= 0) return;
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..strokeCap = StrokeCap.round
      ..color = color.withValues(alpha: opacity);
    final ring = Rect.fromCircle(center: Offset.zero, radius: radius);
    for (int i = 0; i < 4; i++) {
      final a = turn + i * pi / 2;
      canvas.drawArc(ring, a + pi / 4 - .42, .84, false, paint);
      canvas.drawLine(Offset.fromDirection(a, radius + 2.5), Offset.fromDirection(a, radius - 3.5), paint);
    }
  }

  static void _sign(Canvas canvas, double scale, double opacity) {
    if (opacity <= 0) return;
    canvas.save();
    canvas.scale(scale);
    final end = Offset.fromDirection(pi / 4, 20.5);
    for (final (width, color) in [(6.4, const Color(0xFF4B0F19)), (4.6, danger)]) {
      final paint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = width
        ..color = color.withValues(alpha: opacity);
      canvas.drawLine(-end, end, paint);
      canvas.drawCircle(Offset.zero, 20.5, paint);
    }
    canvas.restore();
  }

  void _hunt(Canvas canvas, double t) {
    final here = _part(t, 0, .2), closing = Curves.easeOutCubic.transform(_part(t, 0, _lock));
    final locked = t >= _lock;
    final glitch = _glitches.where((g) => t >= g.$1 && t < g.$1 + g.$2).firstOrNull;
    canvas.saveLayer(Rect.fromCircle(center: Offset.zero, radius: 30), Paint()..color = Color.fromRGBO(0, 0, 0, here));
    if (glitch == null) {
      _figure(canvas, .75);
    } else {
      // The picture tears into strips that jump about.
      final frame = (t * 40).floor();
      for (int i = 0; i < 8; i++) {
        canvas.save();
        canvas.clipRect(Rect.fromLTWH(-30, -20 + i * 5, 60, 5));
        canvas.translate((_random(frame * 9 + i) - .5) * 11, 0);
        _figure(canvas, 1);
        canvas.restore();
      }
    }
    if (!locked) {
      // Up and down, faster as it closes in.
      final y = -20 * cos(t * t * 9 + t * 4);
      canvas.clipPath(Path()..addOval(Rect.fromCircle(center: Offset.zero, radius: 20)));
      final beam = Rect.fromLTWH(-20, y - 5, 40, 10);
      canvas.drawRect(
        beam,
        Paint()
          ..blendMode = BlendMode.plus
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [danger.withValues(alpha: 0), danger.withValues(alpha: .75), danger.withValues(alpha: 0)],
          ).createShader(beam),
      );
    }
    canvas.restore();
    final ping = _pings.where((at) => t >= at).last;
    final beat = locked ? 0.0 : 1 - _part(t, ping, .16);
    final pulse = locked ? 1 - _part((t - _lock) % .08, 0, .08) : beat;
    _sight(canvas, 46 - 21 * closing, (1 - closing) * 2.2, here, locked ? danger : Colors.white, 1.1 + .9 * pulse);
    final caught = _part(t, _lock, .22);
    if (caught > 0 && caught < 1) {
      canvas.drawCircle(
        Offset.zero,
        25 + 9 * caught,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6 * (1 - caught)
          ..color = danger.withValues(alpha: 1 - caught),
      );
    }
    final fall = _part(t, scene.land - .2, .2);
    _sign(canvas, 1 + 2.8 * (1 - fall * fall * fall), fall);
  }

  void _banned(Canvas canvas, double h) {
    final jolt = 2.2 * exp(-h * 9);
    canvas.translate(sin(h * 92) * jolt, cos(h * 77) * jolt);
    final flash = 1 - _part(h, 0, .4);
    if (flash > 0) {
      final circle = Rect.fromCircle(center: Offset.zero, radius: 62);
      canvas.drawRect(
        circle,
        Paint()
          ..shader = RadialGradient(
            colors: [
              Colors.white.withValues(alpha: .6 * flash),
              danger.withValues(alpha: .35 * flash),
              danger.withValues(alpha: 0),
            ],
          ).createShader(circle),
      );
    }
    for (final (delay, reach, tint) in [(0.0, 52.0, danger), (.1, 34.0, Colors.white)]) {
      final p = _part(h, delay, .7);
      if (p <= 0 || p >= 1) continue;
      canvas.drawCircle(
        Offset.zero,
        20 + reach * Curves.easeOutCubic.transform(p),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3 * (1 - p) + .2
          ..color = tint.withValues(alpha: 1 - p),
      );
    }
    final burst = _part(h, 0, .4);
    _sight(canvas, 25 + 30 * Curves.easeOutCubic.transform(burst), burst * .8, 1 - burst, danger, 1.2);

    // Cut along the sign's bar. The two halves slip past each other, and the eyes go out.
    final slip = 2.1 * Curves.easeOutBack.transform(_part(h, .02, .3));
    final eyes = h < .45 && _random((h * 30).floor()) > .45 ? 1 - h / .45 : 0.0;
    for (final side in [-1.0, 1.0]) {
      canvas.save();
      canvas.translate(side * slip, side * slip);
      canvas.clipPath(
        Path()
          ..moveTo(-60, -60)
          ..lineTo(60, 60)
          ..lineTo(60 * side, -60 * side)
          ..close(),
      );
      _figure(canvas, eyes);
      canvas.restore();
    }
    _sign(canvas, 1 - .1 * sin(_part(h, 0, .22) * pi), 1);
    final shine = _part(h, .5, .5);
    if (shine > 0 && shine < 1) {
      canvas.save();
      canvas.clipPath(Path()..addOval(Rect.fromCircle(center: Offset.zero, radius: 23.5)));
      canvas.rotate(-pi / 5);
      final streak = Rect.fromCenter(center: Offset(-36 + 72 * shine, 0), width: 11, height: 90);
      canvas.drawRect(
        streak,
        Paint()
          ..blendMode = BlendMode.plus
          ..shader = const LinearGradient(colors: [Color(0x00FFFFFF), Color(0x77FFFFFF), Color(0x00FFFFFF)])
              .createShader(streak),
      );
      canvas.restore();
    }
    if (h >= 1.25) return;
    // Splinters.
    final p = Curves.easeOutCubic.transform(h / 1.25), paint = Paint();
    for (int i = 0; i < 40; i++) {
      final way = Offset.fromDirection(_random(i + 400) * 2 * pi, 12 + (14 + _random(i + 450) * 50) * p);
      final d = 1 + _random(i + 500) * 2.4;
      canvas.save();
      canvas.translate(way.dx, way.dy + 26 * h * h);
      canvas.rotate((_random(i + 550) - .5) * 14 * p);
      canvas.drawPath(
        Path()
          ..moveTo(-d, d * .6)
          ..lineTo(d * .9, d * .3)
          ..lineTo(-d * .2, -d)
          ..close(),
        paint
          ..color = switch (i % 4) {
            0 => Colors.white,
            1 => const Color(0xFF69707E),
            _ => danger,
          }.withValues(alpha: 1 - h / 1.25),
      );
      canvas.restore();
    }
  }
}

/// Sparks from a victory's or a cheater's title, or embers rising behind a defeat's.
class RecapSparks extends CustomPainter {
  RecapSparks(this.scene, this.time) : super(repaint: time);
  final RecapScene scene;
  final Animation<double> time;

  @override
  bool shouldRepaint(RecapSparks old) => old.scene != scene || old.time != time;

  @override
  void paint(Canvas canvas, Size size) {
    final t = time.value - scene.land;
    if (scene.cheater && t < 0) return _search(canvas, size);
    if (t <= 0 || time.value >= scene.end) return;
    final paint = Paint();
    if (scene.slams) {
      final tone = scene.cheater ? danger : accent;
      final flash = 1 - _part(t, 0, .35);
      if (flash > 0) {
        final light = scene.cheater ? danger : Colors.white;
        canvas.drawRect(Offset.zero & size, paint..color = light.withValues(alpha: .28 * flash));
      }
      if (t >= 1.1) return;
      final p = Curves.easeOutCubic.transform(t / 1.1);
      for (int i = 0; i < 46; i++) {
        final a = _random(i) * 2 * pi, reach = (90 + _random(i + 50) * size.width * .42) * p;
        final d = 1.5 + _random(i + 9) * 3.5;
        canvas.save();
        canvas.translate(size.width / 2 + cos(a) * reach * 1.3, size.height / 2 + sin(a) * reach * .55 + 60 * t * t);
        canvas.rotate(a + t * 4);
        canvas.drawRect(
          Rect.fromLTWH(-d, -d / 3, d * 2.4, d * .8),
          paint..color = (i % 4 == 0 ? Colors.white : tone).withValues(alpha: (1 - t / 1.1) * .9),
        );
        canvas.restore();
      }
      return;
    }
    final fade = 1 - _part(time.value, scene.end - .5, .5);
    for (int i = 0; i < 30; i++) {
      final p = _part(t, _random(i + 30) * .6, 2.4 + _random(i) * 1.6);
      if (p <= 0 || p >= 1) continue;
      canvas.drawCircle(
        Offset(_random(i + 7) * size.width + sin(t * 2 + i) * 8, size.height * (1.05 - p * .8)),
        .8 + _random(i + 70) * 1.4,
        paint..color = danger.withValues(alpha: .6 * sin(p * pi) * fade),
      );
    }
  }

  /// The lights go down, and a beam passes over everything until the cheater is found.
  void _search(Canvas canvas, Size size) {
    final t = time.value, all = Offset.zero & size;
    canvas.drawRect(all, Paint()..color = Colors.black.withValues(alpha: .4 * _part(t, 0, .3)));
    final x = size.width * (.5 + .62 * sin(t * t * 3.4 + t * 2 - 1.4));
    final beam = Rect.fromCenter(center: Offset(x, size.height / 2), width: size.width * .34, height: size.height);
    canvas.drawRect(
      beam.intersect(all),
      Paint()
        ..shader = LinearGradient(
          colors: [danger.withValues(alpha: 0), danger.withValues(alpha: .22), danger.withValues(alpha: 0)],
        ).createShader(beam),
    );
  }
}
