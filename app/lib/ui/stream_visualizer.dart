import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

const visualizerStyles = ['Bars', 'Wave', 'Ring'];

/// A simulated level history for the editor. The broadcast samples the outgoing mix.
class VisualizerSample extends StatefulWidget {
  const VisualizerSample(this.style, this.color, {super.key});
  final String style;
  final Color color;

  @override
  State<VisualizerSample> createState() => _VisualizerSampleState();
}

class _VisualizerSampleState extends State<VisualizerSample> with SingleTickerProviderStateMixin {
  late final AnimationController phase = AnimationController(vsync: this, duration: const Duration(seconds: 3));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      phase.stop();
    } else {
      phase.repeat();
    }
  }

  @override
  void dispose() {
    phase.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: CustomPaint(painter: _LevelPainter(widget.style, widget.color, phase), size: Size.infinite),
  );
}

class _LevelPainter extends CustomPainter {
  _LevelPainter(this.style, this.color, this.phase) : super(repaint: phase);
  final String style;
  final Color color;
  final Animation<double> phase;

  @override
  void paint(Canvas canvas, Size size) {
    final mid = size.center(Offset.zero);
    final step = size.width / 32;
    final ink = Paint()
      ..style = PaintingStyle.stroke
      ..color = color
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round
      ..strokeWidth = math.max(1, math.min(step * .6, size.height * .055));
    final wave = Path();
    for (var i = 0; i < 32; i++) {
      final t = i * .12 + phase.value * math.pi * 2;
      final level = (.54 + .23 * math.sin(t * 3) + .18 * math.cos(t * 7) + .05 * math.sin(t * 17));
      final x = step * (i + .5);
      final amplitude = size.height * (.02 + level * .43);
      switch (style) {
        case 'Ring':
          Offset point(double radius) => mid + Offset.fromDirection(i * math.pi / 16, size.shortestSide * .5 * radius);
          canvas.drawLine(point(.52), point(.56 + level * .38), ink);
        case 'Wave':
          final y = mid.dy + (i.isEven ? amplitude : -amplitude);
          if (i == 0) {
            wave.moveTo(x, y);
          } else {
            wave.lineTo(x, y);
          }
        default:
          canvas.drawLine(Offset(x, mid.dy - amplitude), Offset(x, mid.dy + amplitude), ink);
      }
    }
    if (style == 'Wave') canvas.drawPath(wave, ink);
  }

  @override
  bool shouldRepaint(_LevelPainter oldDelegate) => oldDelegate.style != style || oldDelegate.color != color;
}
