// Middle-click scrolling, as in browsers and most PC apps. Click the scroll wheel over a list and a small marker
// shows where you clicked: move the mouse away from it and the list scrolls that way, faster the further you go.
// Any click, the wheel or Esc stops it. Holding the wheel down and dragging works too: letting go stops it.
//
// The scrolling is sent as mouse-wheel events at the marker, so the list under it (the innermost one that can move
// that way) scrolls, exactly as the wheel would scroll it.
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

class MiddleClickScroll extends StatefulWidget {
  const MiddleClickScroll({super.key, required this.child});
  final Widget child;

  @override
  State<MiddleClickScroll> createState() => _MiddleClickScrollState();
}

class _MiddleClickScrollState extends State<MiddleClickScroll> with SingleTickerProviderStateMixin {
  // Not a real mouse, so the app's smooth wheel (PacedBinding) passes these on at once.
  static const _device = 0x4d43534c;
  static const _still = 12.0; // pixels around the marker where nothing moves

  late final Ticker _ticker = createTicker(_tick);
  Offset? _anchor; // where the wheel was clicked (global); null while not scrolling
  Offset _pointer = Offset.zero;
  int? _heldBy; // the pointer whose middle button is still down from starting it
  bool _dragged = false;
  Duration? _last;
  int _viewId = 0;

  /// While true, the marker layer lets hit tests through, so the scrolling reaches the list under it.
  static bool _sending = false;

  @override
  void dispose() {
    _stop();
    _ticker.dispose();
    super.dispose();
  }

  void _onDown(PointerDownEvent event) {
    if (_anchor != null) return; // the marker layer takes this click and stops
    if (event.kind != PointerDeviceKind.mouse || event.buttons != kMiddleMouseButton) return;
    if (!_overList(event.position, event.viewId)) return;
    setState(() {
      _anchor = event.position;
      _pointer = event.position;
      _heldBy = event.pointer;
      _dragged = false;
      _viewId = event.viewId;
    });
    _last = null;
    _ticker.start();
    HardwareKeyboard.instance.addHandler(_onKey);
  }

  void _onMove(PointerEvent event) {
    if (_anchor == null || event.kind != PointerDeviceKind.mouse) return;
    _pointer = event.position;
    if (_heldBy == event.pointer && (_pointer - _anchor!).distance > _still) _dragged = true;
  }

  void _onUp(PointerEvent event) {
    if (_anchor == null || event.pointer != _heldBy) return;
    _heldBy = null;
    // Held down and dragged: letting go stops. A plain click keeps it scrolling until the next click.
    if (_dragged) _stop();
  }

  bool _onKey(KeyEvent event) {
    if (event is KeyDownEvent && event.logicalKey == LogicalKeyboardKey.escape) {
      _stop();
      return true;
    }
    return false;
  }

  void _stop() {
    if (_anchor == null) return;
    HardwareKeyboard.instance.removeHandler(_onKey);
    if (_ticker.isActive) _ticker.stop();
    _heldBy = null;
    if (mounted) setState(() => _anchor = null);
  }

  /// Whether a scrolling list is under [position].
  bool _overList(Offset position, int viewId) {
    final result = HitTestResult();
    WidgetsBinding.instance.hitTestInView(result, position, viewId);
    return result.path.any((entry) => entry.target is RenderAbstractViewport);
  }

  // Speed in pixels a second for [distance] beyond the still area: slow near the marker, quick far from it.
  static double _speed(double distance) {
    final d = math.max(0.0, distance.abs() - _still);
    return (d * 5 + d * d * 0.03) * distance.sign;
  }

  void _tick(Duration now) {
    final anchor = _anchor;
    if (anchor == null) return;
    final dt = _last == null ? 1 / 60 : ((now - _last!).inMicroseconds / 1e6).clamp(0.0, 0.1);
    _last = now;
    final off = _pointer - anchor;
    final dx = _speed(off.dx) * dt;
    final dy = _speed(off.dy) * dt;
    // One event per direction: a list that scrolls up and down takes the up and down, a row inside it that
    // scrolls sideways the sideways part.
    if (dy != 0) _send(anchor, Offset(0, dy));
    if (dx != 0) _send(anchor, Offset(dx, 0));
  }

  void _send(Offset position, Offset delta) {
    _sending = true;
    try {
      GestureBinding.instance.handlePointerEvent(PointerScrollEvent(
        viewId: _viewId,
        kind: PointerDeviceKind.unknown,
        device: _device,
        position: position,
        scrollDelta: delta,
      ));
    } finally {
      _sending = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final anchor = _anchor;
    final child = Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: _onDown,
      onPointerMove: _onMove,
      onPointerHover: _onMove,
      onPointerUp: _onUp,
      onPointerCancel: _onUp,
      child: widget.child,
    );
    final box = context.findRenderObject() as RenderBox?;
    final at = anchor == null ? Offset.zero : box != null && box.hasSize ? box.globalToLocal(anchor) : anchor;
    // Always a Stack (the layer is only added), so starting and stopping doesn't build the whole app again.
    return Stack(
      fit: StackFit.expand,
      children: [
        child,
        if (anchor != null)
        // Over everything while scrolling: shows the scroll cursor and takes the click (or wheel) that stops it.
        _PassWhileSending(
          child: MouseRegion(
            cursor: SystemMouseCursors.allScroll,
            child: Listener(
              behavior: HitTestBehavior.opaque,
              onPointerDown: (_) => _stop(),
              onPointerHover: _onMove,
              onPointerMove: _onMove,
              onPointerUp: _onUp,
              onPointerSignal: (event) {
                if (event is PointerScrollEvent) _stop();
              },
              child: Stack(children: [
                Positioned(left: at.dx - 14, top: at.dy - 14, child: const _Marker()),
              ]),
            ),
          ),
        ),
      ],
    );
  }
}

/// The marker where the wheel was clicked: a small round badge with arrows up and down.
class _Marker extends StatelessWidget {
  const _Marker();

  @override
  Widget build(BuildContext context) => Container(
    width: 28,
    height: 28,
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      color: const Color(0xEE202024),
      border: Border.all(color: const Color(0x99FFFFFF)),
      boxShadow: const [BoxShadow(color: Color(0x55000000), blurRadius: 6)],
    ),
    child: const Icon(Icons.unfold_more, size: 18, color: Color(0xFFFFFFFF)),
  );
}

class _PassWhileSending extends SingleChildRenderObjectWidget {
  const _PassWhileSending({required super.child});

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderPassWhileSending();
}

class _RenderPassWhileSending extends RenderProxyBox {
  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) =>
      !_MiddleClickScrollState._sending && super.hitTest(result, position: position);
}
