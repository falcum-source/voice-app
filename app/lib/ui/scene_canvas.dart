import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

import '../stream_overlay.dart';

// Claim touches on a layer immediately, leaving empty space for the settings scroll view.
class _LayerGesture extends EagerGestureRecognizer {
  late bool Function(Offset) hitsLayer;

  @override
  bool isPointerAllowed(PointerDownEvent event) => super.isPointerAllowed(event) && hitsLayer(event.position);
}

/// Coordinates are measured against the stationary preview, even while the layer moves.
class SceneCanvas extends StatefulWidget {
  const SceneCanvas({
    super.key,
    required this.items,
    required this.selected,
    required this.onSelect,
    required this.onSave,
    required this.background,
    required this.buildLayer,
  });

  final List<OverlayItem> items;
  final OverlayItem? selected;
  final ValueChanged<OverlayItem?> onSelect;
  final VoidCallback onSave;
  final Widget background;
  final Widget Function(OverlayItem, double) buildLayer;

  @override
  State<SceneCanvas> createState() => _SceneCanvasState();
}

class _SceneCanvasState extends State<SceneCanvas> {
  final _keys = <OverlayItem, GlobalKey>{};
  final _points = <int, Offset>{};
  OverlayItem? _active;
  bool _changed = false;

  Rect _bounds(OverlayItem item) {
    final box = _keys[item]!.currentContext!.findRenderObject()! as RenderBox;
    return box.localToGlobal(Offset.zero) & box.size;
  }

  // A layer over the whole preview (the screen at first) is picked from the sources list, so touches on the preview
  // still scroll the page and reach the background.
  bool _covers(OverlayItem item) {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return false;
    final canvas = box.localToGlobal(Offset.zero) & box.size;
    final r = _bounds(item);
    return r.left <= canvas.left + 1 &&
        r.top <= canvas.top + 1 &&
        r.right >= canvas.right - 1 &&
        r.bottom >= canvas.bottom - 1;
  }

  OverlayItem? _hit(Offset point) {
    if (_active != null) return _active;
    final order = <OverlayItem>[
      if (widget.items.contains(widget.selected)) widget.selected!,
      ...widget.items.reversed.where((item) => item != widget.selected),
    ]..removeWhere((item) => _keys[item]?.currentContext == null || (item != widget.selected && _covers(item)));
    // A small item's extra touch margin must never steal a direct hit on another layer.
    for (final item in order) {
      if (_bounds(item).contains(point)) return item;
    }
    for (final item in order) {
      final r = _bounds(item);
      if (Rect.fromCenter(center: r.center, width: math.max(48.0, r.width), height: math.max(48.0, r.height))
          .contains(point)) {
        return item;
      }
    }
    return null;
  }

  void _down(PointerDownEvent event) {
    if (_points.length >= 2) return;
    final item = _hit(event.position);
    if (item == null) return;
    _points[event.pointer] = event.localPosition;
    _active = item;
    widget.onSelect(item);
  }

  void _move(PointerMoveEvent event, Size canvas) {
    final item = _active;
    if (item == null || !_points.containsKey(event.pointer) || !widget.items.contains(item)) return;
    final before = _points[event.pointer]!;
    final after = event.localPosition;
    _points[event.pointer] = after;
    var origin = Offset(item.x * canvas.width, item.y * canvas.height);
    var factor = 1.0;
    if (_points.length == 2) {
      final other = _points.entries.firstWhere((e) => e.key != event.pointer).value;
      final span = (before - other).distance;
      if (span > 1 && item.size > 0) {
        final size = (item.size * (after - other).distance / span).clamp(0.02, item.isBox ? 1.0 : 0.3);
        factor = size / item.size;
        item.size = size;
      }
      origin = (after + other) / 2 + (origin - (before + other) / 2) * factor;
    } else {
      origin += after - before;
    }
    // Preserve intentional cropping, but always leave a reachable part on the canvas.
    final extent = _bounds(item).size * factor;
    double limit(double p, double length, double total) {
      final visible = math.min(32.0, math.min(length, total));
      return p.clamp(visible - length, total - visible) / total;
    }
    item.x = limit(origin.dx, extent.width, canvas.width);
    item.y = limit(origin.dy, extent.height, canvas.height);
    _changed = true;
    setState(() {});
  }

  void _end(PointerEvent event) {
    if (_points.remove(event.pointer) == null || _points.isNotEmpty) return;
    _active = null;
    if (_changed) widget.onSave();
    _changed = false;
  }

  @override
  Widget build(BuildContext context) {
    _keys.removeWhere((item, _) => !widget.items.contains(item));
    return LayoutBuilder(builder: (context, box) {
      final size = box.biggest;
      final selected = widget.selected;
      return Listener(
        onPointerDown: _down,
        onPointerMove: (event) => _move(event, size),
        onPointerUp: _end,
        onPointerCancel: _end,
        child: RawGestureDetector(
          behavior: HitTestBehavior.opaque,
          gestures: {
            _LayerGesture: GestureRecognizerFactoryWithHandlers<_LayerGesture>(
              _LayerGesture.new,
              (gesture) => gesture.hitsLayer = (point) => _hit(point) != null,
            ),
          },
          child: Stack(children: [
            Positioned.fill(child: GestureDetector(onTap: () => widget.onSelect(null), child: widget.background)),
            for (final item in widget.items)
              Positioned(
                key: ObjectKey(item),
                left: item.x * size.width,
                top: item.y * size.height,
                child: IgnorePointer(
                  child: DecoratedBox(
                    key: _keys.putIfAbsent(item, () => GlobalKey()),
                    position: DecorationPosition.foreground,
                    decoration: BoxDecoration(
                      border: Border.all(
                        color: item == selected && !item.isBox ? const Color(0xFF40C4FF) : const Color(0x00000000),
                        width: 2,
                      ),
                    ),
                    child: widget.buildLayer(item, size.height),
                  ),
                ),
              ),
            // Keep the selection outline above artwork without changing the stream's layer order.
            if (selected != null && selected.isBox)
              Positioned(
                left: selected.x * size.width,
                top: selected.y * size.height,
                width: selected.size * size.height * selected.aspect,
                height: selected.size * size.height,
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(border: Border.all(color: const Color(0xFF40C4FF), width: 2)),
                  ),
                ),
              ),
          ]),
        ),
      );
    });
  }
}
