// The live performance graph: the app's processor and graphics card use over the last 5 minutes (see performance.dart).
// Shown on the Performance page; the Windows app also draws the same graph in a window of its own
// (windows/runner/perf_graph.cpp, opened from perf_graph_window.dart).
import 'package:material_ui/material_ui.dart';

import '../app_usage.dart';
import '../performance.dart';
import 'theme.dart';

/// One line of a chart: its name, colour, and the value of a reading (0–100, null when unknown).
class PerfLine {
  const PerfLine(this.name, this.color, this.value);
  final String name;
  final Color color;
  final double? Function(AppUsage u) value;
}

// The same three colours, in the same order, in every chart (and in the window's, perf_graph.cpp).
const perfBlue = Color(0xFF338CED);
const perfOrange = Color(0xFFE76624);
const perfAqua = Color(0xFF00A888);

const processorLines = [PerfLine('Destinova', perfBlue, _appCpu), PerfLine('Whole computer', perfOrange, _pcCpu)];
const graphicsLines = [
  PerfLine('Drawing (3D)', perfBlue, _gpu3d),
  PerfLine('Encoding', perfOrange, _gpuEncode),
  PerfLine('Decoding', perfAqua, _gpuDecode),
];

double? _appCpu(AppUsage u) => u.cpu;
double? _pcCpu(AppUsage u) => u.systemCpu;
double? _gpu3d(AppUsage u) => u.gpuEngine('3D');
double? _gpuEncode(AppUsage u) => u.gpuEngine('VideoEncode');
double? _gpuDecode(AppUsage u) => u.gpuEngine('VideoDecode');

/// Both charts, one above the other.
class PerfCharts extends StatelessWidget {
  const PerfCharts({super.key, required this.samples});
  final List<PerfSample> samples;

  @override
  Widget build(BuildContext context) {
    final hasGpu = samples.any((s) => s.usage?.gpu.isNotEmpty ?? false);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PerfChart(title: 'Processor', note: 'of the whole processor', lines: processorLines, samples: samples),
        if (hasGpu) ...[
          const SizedBox(height: 16),
          PerfChart(
            title: 'Graphics card',
            note: 'busiest engine of each kind',
            lines: graphicsLines,
            samples: samples,
          ),
        ],
      ],
    );
  }
}

/// One chart: 0–100% over the last [PerformanceRecorder.graphSpan] readings, with a legend showing the newest
/// values, and the values at any moment on hover (or touch).
class PerfChart extends StatefulWidget {
  const PerfChart({super.key, required this.title, required this.note, required this.lines, required this.samples});
  final String title;
  final String note;
  final List<PerfLine> lines;
  final List<PerfSample> samples;

  @override
  State<PerfChart> createState() => _PerfChartState();
}

class _PerfChartState extends State<PerfChart> {
  /// Where the pointer is over the plot, as a fraction of its width; null when it isn't.
  double? _at;

  @override
  Widget build(BuildContext context) {
    final samples = widget.samples;
    final newest = samples.isEmpty ? null : samples.last.usage;
    const span = PerformanceRecorder.graphSpan;
    final index = _at == null || samples.isEmpty ? null : (_at! * (span - 1)).round() - (span - samples.length);
    final hovered = index != null && index >= 0 && index < samples.length ? samples[index] : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text.rich(
          TextSpan(
            children: [
              TextSpan(
                text: widget.title,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              TextSpan(
                text: '  ${widget.note}',
                style: const TextStyle(color: mutedText, fontSize: 12),
              ),
            ],
          ),
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 14,
          runSpacing: 4,
          children: [
            for (final line in widget.lines)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 10,
                    height: 10,
                    decoration: BoxDecoration(color: line.color, shape: BoxShape.circle),
                  ),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      '${line.name} ${_pct(newest == null ? null : line.value(newest))}',
                      style: const TextStyle(fontSize: 13),
                    ),
                  ),
                ],
              ),
          ],
        ),
        const SizedBox(height: 8),
        SizedBox(
          height: 120,
          child: LayoutBuilder(
            builder: (context, box) => MouseRegion(
              onHover: (e) => setState(() => _at = (e.localPosition.dx / box.maxWidth).clamp(0, 1)),
              onExit: (_) => setState(() => _at = null),
              child: GestureDetector(
                onPanDown: (e) => setState(() => _at = (e.localPosition.dx / box.maxWidth).clamp(0, 1)),
                onPanUpdate: (e) => setState(() => _at = (e.localPosition.dx / box.maxWidth).clamp(0, 1)),
                onPanEnd: (_) => setState(() => _at = null),
                onPanCancel: () => setState(() => _at = null),
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Positioned.fill(
                      child: CustomPaint(painter: _ChartPainter(widget.lines, samples, hovered == null ? null : index)),
                    ),
                    if (hovered != null) _tooltip(hovered, index!, samples.length, box.maxWidth),
                  ],
                ),
              ),
            ),
          ),
        ),
        const Padding(
          padding: EdgeInsets.only(top: 4),
          child: Row(
            children: [
              Text('5 min ago', style: TextStyle(color: mutedText, fontSize: 11)),
              Spacer(),
              Text('now', style: TextStyle(color: mutedText, fontSize: 11)),
            ],
          ),
        ),
      ],
    );
  }

  Widget _tooltip(PerfSample s, int index, int count, double width) {
    final x = _xOf(index, count, width);
    final left = x > width / 2;
    final narrow = width < 30 * MediaQuery.textScalerOf(context).scale(12);
    final t = s.time;
    String two(int n) => n.toString().padLeft(2, '0');
    final u = s.usage;
    return Positioned(
      top: 4,
      left: narrow ? 0 : (left ? null : x + 10),
      right: narrow ? 0 : (left ? width - x + 10 : null),
      child: IgnorePointer(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: dialogColor,
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: lineColor),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '${two(t.hour)}:${two(t.minute)}:${two(t.second)}',
                style: const TextStyle(color: mutedText, fontSize: 11),
              ),
              for (final line in widget.lines)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(color: line.color, shape: BoxShape.circle),
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        '${line.name} ${_pct(u == null ? null : line.value(u))}',
                        style: const TextStyle(fontSize: 12),
                      ),
                    ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }

  static String _pct(double? v) => v == null ? '–' : '${v.round()}%';
}

/// The x of reading [index] of [count]: the newest at the right edge, one step per reading.
double _xOf(int index, int count, double width) {
  const span = PerformanceRecorder.graphSpan;
  final slot = span - count + index;
  return width * slot / (span - 1);
}

class _ChartPainter extends CustomPainter {
  _ChartPainter(this.lines, this.samples, this.hovered);
  final List<PerfLine> lines;
  final List<PerfSample> samples;
  final int? hovered;

  static const _grid = Color(0xFF303030);

  @override
  void paint(Canvas canvas, Size size) {
    final grid = Paint()
      ..color = _grid
      ..strokeWidth = 1;
    final label = TextPainter(textDirection: TextDirection.ltr);
    for (final pct in [0, 50, 100]) {
      final y = size.height - size.height * pct / 100;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), grid);
      label
        ..text = TextSpan(
          text: '$pct%',
          style: const TextStyle(color: mutedText, fontSize: 10),
        )
        ..layout();
      label.paint(canvas, Offset(2, pct == 0 ? y - label.height - 1 : y + 1));
    }
    if (hovered != null) {
      final x = _xOf(hovered!, samples.length, size.width);
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), Paint()..color = mutedText.withValues(alpha: .5));
    }
    for (final line in lines) {
      final paint = Paint()
        ..color = line.color
        ..strokeWidth = 2
        ..style = PaintingStyle.stroke
        ..strokeJoin = StrokeJoin.round
        ..strokeCap = StrokeCap.round;
      final path = Path();
      var drawing = false;
      for (var i = 0; i < samples.length; i++) {
        final u = samples[i].usage;
        final v = u == null ? null : line.value(u);
        if (v == null) {
          drawing = false;
          continue;
        }
        final p = Offset(_xOf(i, samples.length, size.width), size.height - size.height * v.clamp(0, 100) / 100);
        drawing ? path.lineTo(p.dx, p.dy) : path.moveTo(p.dx, p.dy);
        drawing = true;
      }
      canvas.drawPath(path, paint);
      if (hovered != null && hovered! < samples.length) {
        final u = samples[hovered!].usage;
        final v = u == null ? null : line.value(u);
        if (v != null) {
          final p = Offset(
            _xOf(hovered!, samples.length, size.width),
            size.height - size.height * v.clamp(0, 100) / 100,
          );
          canvas.drawCircle(p, 5, Paint()..color = const Color(0xFF191919));
          canvas.drawCircle(p, 4, Paint()..color = line.color);
        }
      }
    }
  }

  @override
  bool shouldRepaint(_ChartPainter old) => true;
}
