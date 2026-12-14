import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import 'motion.dart';

/// Wraps [child] with a thin grab area on its right edge ([Axis.horizontal]) or bottom edge ([Axis.vertical]):
/// dragging it resizes, a double-click resets to the default. The resize cursor shows on hover.
/// Not on an iPad (the app or its browser): there the panes keep their standard sizes ([resizingAllowed]).
/// The user doesn't want panes resized on an iPad: the thin edge was hard to hit with a finger.
bool get resizingAllowed => defaultTargetPlatform != TargetPlatform.iOS;

class ResizeEdge extends StatefulWidget {
  const ResizeEdge({
    super.key,
    required this.axis,
    required this.onResize,
    required this.onDone,
    required this.onReset,
    required this.child,
  });

  final Axis axis;

  /// The new size (width or height) as it's dragged, from the size it had when the drag started.
  final void Function(double size) onResize;
  final VoidCallback onDone;
  final VoidCallback onReset;
  final Widget child;

  @override
  State<ResizeEdge> createState() => _ResizeEdgeState();
}

class _ResizeEdgeState extends State<ResizeEdge> {
  double _size = 0;
  bool _hover = false, _dragging = false;

  bool get _horizontal => widget.axis == Axis.horizontal;

  void _start() {
    final size = context.size;
    if (size == null) return;
    _size = _horizontal ? size.width : size.height;
    setState(() => _dragging = true);
  }

  void _update(double delta) {
    _size += delta;
    widget.onResize(_size);
  }

  void _end() {
    setState(() => _dragging = false);
    widget.onDone();
  }

  @override
  Widget build(BuildContext context) {
    if (!resizingAllowed) return widget.child;
    const grab = 10.0;
    final line = AnimatedOpacity(
      duration: Motion.time(context, 120),
      curve: Motion.enter,
      opacity: _hover || _dragging ? 1 : 0,
      child: Center(
        child: Container(
          width: _horizontal ? 2 : null,
          height: _horizontal ? null : 2,
          color: Theme.of(context).colorScheme.primary.withValues(alpha: .7),
        ),
      ),
    );
    final handle = MouseRegion(
      cursor: _horizontal ? SystemMouseCursors.resizeLeftRight : SystemMouseCursors.resizeUpDown,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: RawGestureDetector(
        behavior: HitTestBehavior.opaque,
        gestures: {
          if (_horizontal)
            HorizontalDragGestureRecognizer: GestureRecognizerFactoryWithHandlers<HorizontalDragGestureRecognizer>(
              HorizontalDragGestureRecognizer.new,
              (r) => r
                ..onStart = ((_) => _start())
                ..onUpdate = ((d) => _update(d.delta.dx))
                ..onEnd = ((_) => _end())
                ..onCancel = _end,
            )
          else
            VerticalDragGestureRecognizer: GestureRecognizerFactoryWithHandlers<VerticalDragGestureRecognizer>(
              VerticalDragGestureRecognizer.new,
              (r) => r
                ..onStart = ((_) => _start())
                ..onUpdate = ((d) => _update(d.delta.dy))
                ..onEnd = ((_) => _end())
                ..onCancel = _end,
            ),
          DoubleTapGestureRecognizer: GestureRecognizerFactoryWithHandlers<DoubleTapGestureRecognizer>(
            DoubleTapGestureRecognizer.new,
            (r) => r.onDoubleTap = widget.onReset,
          ),
        },
        child: line,
      ),
    );
    return Stack(
      fit: StackFit.passthrough,
      children: [
        widget.child,
        if (_horizontal)
          Positioned(top: 0, bottom: 0, right: 0, width: grab, child: handle)
        else
          Positioned(left: 0, right: 0, bottom: 0, height: grab, child: handle),
      ],
    );
  }
}
