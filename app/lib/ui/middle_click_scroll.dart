// Middle-click scrolling, as in Chrome (and so on claude.ai). Click the scroll wheel over a list and a round white
// marker shows where you clicked, with arrows for the ways the list can scroll; the pointer becomes a dot with an
// arrow showing which way it's going. Move the mouse away from the marker and the list scrolls that way, slowly near
// it and quicker the further you go. Any click, the wheel or Esc stops it. Holding the wheel down and dragging works
// too: letting go stops it.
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
  static const _still = 15.0; // pixels around the marker where nothing moves (Chrome's)

  late final Ticker _ticker = createTicker(_tick);
  Offset? _anchor; // where the wheel was clicked (global); null while not scrolling
  Offset _pointer = Offset.zero;
  // The pointer's offset from the marker, for the drawn pointer (the system one is hidden while scrolling).
  final _offset = ValueNotifier(Offset.zero);
  bool _up = true; // which ways the lists under the marker can scroll
  bool _across = false;
  int? _heldBy; // the pointer whose middle button is still down from starting it
  bool _dragged = false;
  Duration? _last;
  int _viewId = 0;

  /// While true, the marker layer lets hit tests through, so the scrolling reaches the list under it.
  static bool _sending = false;

  @override
  void dispose() {
    if (_anchor != null) HardwareKeyboard.instance.removeHandler(_onKey);
    _ticker.dispose();
    _offset.dispose();
    super.dispose();
  }

  void _onDown(PointerDownEvent event) {
    if (_anchor != null) return; // the marker layer takes this click and stops
    if (event.kind != PointerDeviceKind.mouse || event.buttons != kMiddleMouseButton) return;
    final (up, across) = _axesAt(event.position, event.viewId);
    if (!up && !across) return;
    _offset.value = Offset.zero;
    setState(() {
      _anchor = event.position;
      _pointer = event.position;
      _up = up;
      _across = across;
      _heldBy = event.pointer;
      _dragged = false;
      _viewId = event.viewId;
    });
    _last = null;
    _ticker.start();
    HardwareKeyboard.instance.addHandler(_onKey);
  }

  void _onMove(PointerEvent event) {
    final anchor = _anchor;
    if (anchor == null || event.kind != PointerDeviceKind.mouse) return;
    _pointer = event.position;
    _offset.value = _pointer - anchor;
    if (_heldBy == event.pointer && (_pointer - anchor).distance > _still) _dragged = true;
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

  /// Which ways (up and down, across) the lists under [position] can scroll: only those with something to scroll.
  (bool, bool) _axesAt(Offset position, int viewId) {
    final result = HitTestResult();
    WidgetsBinding.instance.hitTestInView(result, position, viewId);
    var up = false, across = false;
    for (final entry in result.path) {
      final target = entry.target;
      if (target is! RenderAbstractViewport) continue;
      if (target is! RenderViewportBase) {
        // A single-child scroll view: its way isn't known from here, so both.
        up = across = true;
        continue;
      }
      final offset = target.offset;
      if (offset is ScrollPosition && offset.hasContentDimensions && offset.maxScrollExtent <= offset.minScrollExtent) {
        continue;
      }
      if (axisDirectionToAxis(target.axisDirection) == Axis.vertical) {
        up = true;
      } else {
        across = true;
      }
    }
    return (up, across);
  }

  // Chrome's speed for [distance] from the marker, in pixels a second: nothing inside the still area, then growing
  // a little faster than the square of the distance (about 200 at 100 pixels, 900 at 200, 2200 at 300).
  static double _speed(double distance) {
    final d = distance.abs();
    if (d <= _still) return 0;
    return 0.008 * math.pow(d, 2.2) * distance.sign;
  }

  void _tick(Duration now) {
    final anchor = _anchor;
    if (anchor == null) return;
    final dt = _last == null ? 1 / 60 : ((now - _last!).inMicroseconds / 1e6).clamp(0.0, 0.1);
    _last = now;
    final off = _pointer - anchor;
    final dx = _across ? _speed(off.dx) * dt : 0.0;
    final dy = _up ? _speed(off.dy) * dt : 0.0;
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
        // Over everything while scrolling: draws the marker and the pointer, and takes the click (or wheel) that
        // stops it.
        _PassWhileSending(
          child: MouseRegion(
            cursor: SystemMouseCursors.none,
            child: Listener(
              behavior: HitTestBehavior.opaque,
              onPointerDown: (_) => _stop(),
              onPointerHover: _onMove,
              onPointerMove: _onMove,
              onPointerUp: _onUp,
              onPointerSignal: (event) {
                if (event is PointerScrollEvent) _stop();
              },
              child: CustomPaint(
                size: Size.infinite,
                painter: _ScrollPainter(at, _offset, up: _up, across: _across),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

const _ink = Color(0xFF000000);
const _paper = Color(0xFFFFFFFF);

/// A filled triangle pointing at [angle] (radians, 0 = right, down is positive as on screen), its tip [tip] from
/// [centre] and its base [base] from it, [width] across.
Path _arrow(Offset centre, double angle, double tip, double base, double width) {
  final dir = Offset(math.cos(angle), math.sin(angle));
  final side = Offset(-dir.dy, dir.dx) * (width / 2);
  final b = centre + dir * base;
  return Path()
    ..moveTo(centre.dx + dir.dx * tip, centre.dy + dir.dy * tip)
    ..lineTo(b.dx + side.dx, b.dy + side.dy)
    ..lineTo(b.dx - side.dx, b.dy - side.dy)
    ..close();
}

/// Chrome's middle-click marker where the wheel was clicked (a white disc with a dot and arrows for the ways it can
/// scroll), and in place of the pointer a dot with an arrow for the way it's scrolling (all arrows while still).
class _ScrollPainter extends CustomPainter {
  _ScrollPainter(this.anchor, this.offset, {required this.up, required this.across}) : super(repaint: offset);
  final Offset anchor;
  final ValueNotifier<Offset> offset;
  final bool up, across;

  List<double> get _ways => [
    if (up) -math.pi / 2,
    if (across) 0,
    if (up) math.pi / 2,
    if (across) math.pi,
  ];

  @override
  void paint(Canvas canvas, Size size) {
    // The marker.
    canvas.drawCircle(anchor + const Offset(0, 1), 14.5,
        Paint()..color = const Color(0x33000000)..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2));
    canvas.drawCircle(anchor, 14, Paint()..color = const Color(0xF2FFFFFF));
    canvas.drawCircle(anchor, 13.5, Paint()
      ..color = const Color(0xFF8E8E8E)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1);
    final grey = Paint()..color = const Color(0xFF3A3A3A);
    canvas.drawCircle(anchor, 2.2, grey);
    for (final a in _ways) {
      canvas.drawPath(_arrow(anchor, a, 11, 6.5, 9), grey);
    }

    // The pointer.
    final off = offset.value;
    final at = anchor + off;
    final shown = Offset(across ? off.dx : 0, up ? off.dy : 0);
    final List<double> arrows;
    if (shown.distance <= _MiddleClickScrollState._still) {
      arrows = _ways;
    } else {
      // To the nearest of the eight ways (or of the ways it can scroll).
      final step = up && across ? math.pi / 4 : math.pi / 2;
      final a = (math.atan2(shown.dy, shown.dx) / step).round() * step;
      arrows = [a];
    }
    final outline = Paint()
      ..color = _paper
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5
      ..strokeJoin = StrokeJoin.round;
    final fill = Paint()..color = _ink;
    final paths = [for (final a in arrows) _arrow(at, a, 11, 5, 9)];
    for (final p in paths) {
      canvas.drawPath(p, outline);
    }
    canvas.drawCircle(at, 3.2, Paint()..color = _paper);
    for (final p in paths) {
      canvas.drawPath(p, fill);
    }
    canvas.drawCircle(at, 2, fill);
  }

  @override
  bool shouldRepaint(_ScrollPainter old) => old.anchor != anchor || old.up != up || old.across != across;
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
