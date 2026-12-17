import 'package:material_ui/material_ui.dart';

import 'theme.dart';

/// Preview locally while dragging. Only a completed gesture should move the decoder.
class MediaSeek extends StatefulWidget {
  const MediaSeek({
    super.key,
    required this.position,
    required this.duration,
    required this.onSeek,
    required this.track,
    this.onDragging,
  });

  final Duration position, duration;
  final ValueChanged<Duration>? onSeek;
  final Widget Function(double fraction) track;
  final ValueChanged<bool>? onDragging;

  @override
  State<MediaSeek> createState() => _MediaSeekState();
}

class _MediaSeekState extends State<MediaSeek> {
  double? preview;
  Offset down = Offset.zero;

  void _finish({required bool commit}) {
    final at = preview;
    if (at == null) return;
    setState(() => preview = null);
    widget.onDragging?.call(false);
    if (commit) widget.onSeek?.call(widget.duration * at);
  }

  @override
  Widget build(BuildContext context) {
    final total = widget.duration.inMilliseconds;
    final played = total <= 0 ? 0.0 : (widget.position.inMilliseconds / total).clamp(0.0, 1.0);
    if (widget.onSeek == null || total <= 0) return widget.track(played);
    final fraction = preview ?? played;
    final forward = (widget.position.inMilliseconds + 5000).clamp(0, total).toInt();
    final back = (widget.position.inMilliseconds - 5000).clamp(0, total).toInt();
    String percent(double part) => '${(part * 100).round()}%';

    return Semantics(
      slider: true,
      label: 'Playback position',
      value: percent(fraction),
      increasedValue: percent(forward / total),
      decreasedValue: percent(back / total),
      onIncrease: () => widget.onSeek!(Duration(milliseconds: forward)),
      onDecrease: () => widget.onSeek!(Duration(milliseconds: back)),
      child: LayoutBuilder(
        builder: (context, box) {
          double part(double x) => box.maxWidth > 0 ? (x / box.maxWidth).clamp(0.0, 1.0) : 0;
          return DragsItself(
            child: GestureDetector(
              excludeFromSemantics: true,
              behavior: HitTestBehavior.opaque,
              onTapUp: (d) => widget.onSeek!(widget.duration * part(d.localPosition.dx)),
              onHorizontalDragDown: (d) => down = d.localPosition,
              onHorizontalDragStart: (d) {
                // In fullscreen there may be no surrounding scroll view to win a vertical drag.
                final delta = d.localPosition - down;
                if (delta.dy.abs() > delta.dx.abs()) return;
                widget.onDragging?.call(true);
                setState(() => preview = part(d.localPosition.dx));
              },
              onHorizontalDragUpdate: (d) {
                if (preview != null) setState(() => preview = part(d.localPosition.dx));
              },
              onHorizontalDragEnd: (_) => _finish(commit: true),
              onHorizontalDragCancel: () => _finish(commit: false),
              child: widget.track(fraction),
            ),
          );
        },
      ),
    );
  }
}
