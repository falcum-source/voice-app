// Snow falling gently over the whole app with a seasonal theme (Settings → Appearance). It never takes taps, and it
// stops drawing while the app is hidden or in the background.
import 'dart:math';

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import 'theme.dart';

/// [child], with snow over it while a seasonal theme with snow is on. Always the same widgets around [child], so
/// turning snow on or off doesn't rebuild the app under it.
class SeasonalOverlay extends StatelessWidget {
  const SeasonalOverlay({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final look = Appearance.instance;
    final snowing = look.seasonTheme != null && look.snow && !MediaQuery.disableAnimationsOf(context);
    return Stack(
      children: [
        Positioned.fill(child: child),
        Positioned.fill(
          child: IgnorePointer(child: snowing ? const RepaintBoundary(child: _Snowfall()) : const SizedBox.shrink()),
        ),
      ],
    );
  }
}

class _Snowfall extends StatefulWidget {
  const _Snowfall();

  @override
  State<_Snowfall> createState() => _SnowfallState();
}

class _Flake {
  _Flake(Random random) : x = random.nextDouble(), y = random.nextDouble(), size = 1 + random.nextDouble() * 2.6 {
    speed = 14 + size * 9 + random.nextDouble() * 8; // pixels a second: bigger (nearer) flakes fall faster
    sway = random.nextDouble() * 2 * pi;
    swaySpeed = .4 + random.nextDouble() * .8;
    opacity = .25 + random.nextDouble() * .45;
  }
  double x; // 0..1 across
  double y; // 0..1 down
  final double size;
  late final double speed, sway, swaySpeed, opacity;
}

class _SnowfallState extends State<_Snowfall> with SingleTickerProviderStateMixin {
  late final Ticker _ticker = createTicker(_tick);
  final _random = Random();
  late final List<_Flake> _flakes = List.generate(70, (_) => _Flake(_random));
  final _time = ValueNotifier<double>(0);
  Duration _last = Duration.zero;

  @override
  void initState() {
    super.initState();
    _ticker.start();
  }

  void _tick(Duration elapsed) {
    // About 30 frames a second is plenty for slow snow, and half the work.
    if ((elapsed - _last).inMilliseconds < 33) return;
    _last = elapsed;
    _time.value = elapsed.inMicroseconds / 1e6;
  }

  @override
  void dispose() {
    _ticker.dispose();
    _time.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => CustomPaint(painter: _SnowPainter(_flakes, _time), size: Size.infinite);
}

class _SnowPainter extends CustomPainter {
  _SnowPainter(this.flakes, this.time) : super(repaint: time);
  final List<_Flake> flakes;
  final ValueNotifier<double> time;
  double _lastTime = 0;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final now = time.value;
    final step = (now - _lastTime).clamp(0, .1).toDouble();
    _lastTime = now;
    final paint = Paint();
    for (final flake in flakes) {
      flake.y += flake.speed * step / size.height;
      if (flake.y > 1.02) {
        flake.y = -.02;
      }
      final dx = sin(now * flake.swaySpeed + flake.sway) * 14;
      paint.color = const Color(0xFFFFFFFF).withValues(alpha: flake.opacity);
      canvas.drawCircle(Offset(flake.x * size.width + dx, flake.y * size.height), flake.size, paint);
    }
  }

  @override
  bool shouldRepaint(_SnowPainter old) => false;
}
