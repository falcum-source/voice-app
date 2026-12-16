import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'theme.dart';

/// A travelling pulse until the server reports a size, then a filled waveform.
class LaunchWave extends StatefulWidget {
  const LaunchWave({super.key, required this.progress});

  final double? progress;

  @override
  State<LaunchWave> createState() => _LaunchWaveState();
}

class _LaunchWaveState extends State<LaunchWave> with SingleTickerProviderStateMixin {
  late final _motion = AnimationController(vsync: this, duration: const Duration(milliseconds: 1600));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync(reset: true);
  }

  @override
  void didUpdateWidget(LaunchWave oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.progress != oldWidget.progress) _sync(reset: oldWidget.progress == null);
  }

  void _sync({required bool reset}) {
    final target = widget.progress;
    if (MediaQuery.disableAnimationsOf(context)) {
      _motion.value = target ?? .5;
    } else if (target == null) {
      _motion.repeat();
    } else {
      if (reset) _motion.value = 0;
      _motion.animateTo(target, duration: const Duration(milliseconds: 180), curve: Curves.easeOut);
    }
  }

  @override
  void dispose() {
    _motion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: CustomPaint(
      size: const Size(220, 42),
      painter: _WavePainter(_motion, widget.progress != null, accent),
    ),
  );
}

class _WavePainter extends CustomPainter {
  _WavePainter(this.motion, this.filling, this.color) : super(repaint: motion);

  final Animation<double> motion;
  final bool filling;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final pen = Paint()
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round;
    const count = 37;
    final middle = size.height / 2;
    for (var i = 0; i < count; i++) {
      final t = (i + .5) / count;
      final x = t * size.width;
      final distance = t - (filling ? motion.value : motion.value * 1.4 - .2);
      final pulse = (1 - distance.abs() * 6).clamp(0.0, 1.0);
      final light = filling ? (.5 - distance * count).clamp(0.0, 1.0) : pulse;
      final envelope = math.sin(math.pi * t) * (8 + 5 * math.cos(i * 1.4));
      final height = 1 + envelope * (.55 + .45 * light) + 5 * pulse * pulse;
      pen.color = color.withValues(alpha: .2 + .8 * light);
      canvas.drawLine(Offset(x, middle - height), Offset(x, middle + height), pen);
    }
  }

  @override
  bool shouldRepaint(_WavePainter old) => old.filling != filling || old.color != color || old.motion != motion;
}
