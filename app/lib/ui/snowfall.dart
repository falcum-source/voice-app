// Snow falling gently over the whole app with a seasonal theme (Settings → Appearance). It never takes taps, and it
// stops while the app is hidden or in the background.
//
// It's kept cheap: the snow moves on its own ~30 a second timer instead of a ticker (a ticker makes Flutter draw a
// frame on every screen refresh, 60-144 a second, and each one re-blurs any frosted glass), all flakes are drawn in
// three calls (one per layer), and the pile along the bottom is only rebuilt when it changes.
//
// Optionally the snow piles up along the bottom edge, never more than a few pixels high so it hides nothing, and the
// mouse (or a finger dragged over it) brushes it away.
import 'dart:async';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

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
    final sweeping = snowing && look.snowPile && look.snowSweep;
    // The listener only watches the pointer; it never takes it from the app.
    return Listener(
      onPointerHover: sweeping ? (event) => _sweep(event.localPosition) : null,
      onPointerMove: sweeping ? (event) => _sweep(event.localPosition) : null,
      child: Stack(
        children: [
          Positioned.fill(child: child),
          Positioned.fill(
            child: IgnorePointer(
              child: snowing ? RepaintBoundary(child: _Snowfall(pile: look.snowPile)) : const SizedBox.shrink(),
            ),
          ),
        ],
      ),
    );
  }

  static void _sweep(Offset at) => _SnowfallState._active?._sweep(at);
}

class _Snowfall extends StatefulWidget {
  const _Snowfall({required this.pile});
  final bool pile;

  @override
  State<_Snowfall> createState() => _SnowfallState();
}

/// Flakes are in three layers, far to near: each smaller, fainter and slower than the next, drawn in one call.
class _Layer {
  const _Layer(this.count, this.radius, this.opacity, this.speed);
  final int count;
  final double radius, opacity, speed; // speed: pixels a second
}

const _layers = [_Layer(34, 1.1, .32, 18), _Layer(24, 1.7, .45, 28), _Layer(12, 2.5, .6, 40)];

const _fps = 30;
const _column = 4.0; // the pile's width per height step, in pixels
const _pileMax = 12.0; // the pile's highest point, in pixels: low enough not to cover anything
const _sweepRadius = 22.0;

class _SnowfallState extends State<_Snowfall> with WidgetsBindingObserver {
  static _SnowfallState? _active;

  final _random = Random();
  final _repaint = _Repaint();
  final _clock = Stopwatch();
  Timer? _timer;
  double _time = 0;
  Size _size = Size.zero;
  bool _ready = false; // whether the flakes have places yet (after the first tick that knows the size)
  bool _piled = false; // whether there's any snow on the pile to draw

  // Per flake, for all layers in a row: across (0..1), down (0..1), sway phase and speed, and speed jitter.
  late final int _count = _layers.fold(0, (n, l) => n + l.count);
  late final _x = Float64List(_count), _y = Float64List(_count), _phase = Float64List(_count);
  late final _swaySpeed = Float64List(_count), _jitter = Float64List(_count);
  // Where each layer's flakes are drawn this frame (x, y pairs).
  late final _points = [for (final l in _layers) Float32List(l.count * 2)];

  // The pile: its height per column, the most each column holds, and its outline (rebuilt when it changes).
  Float64List _pile = Float64List(0), _cap = Float64List(0);
  ui.Path? _pilePath;

  @override
  void initState() {
    super.initState();
    for (var i = 0; i < _count; i++) {
      _x[i] = _random.nextDouble();
      _y[i] = _random.nextDouble();
      _phase[i] = _random.nextDouble() * 2 * pi;
      _swaySpeed[i] = .4 + _random.nextDouble() * .8;
      _jitter[i] = .8 + _random.nextDouble() * .45;
    }
    _active = this;
    WidgetsBinding.instance.addObserver(this);
    _start();
  }

  @override
  void didUpdateWidget(_Snowfall old) {
    super.didUpdateWidget(old);
    if (!widget.pile && _pile.isNotEmpty) {
      _pile.fillRange(0, _pile.length, 0);
      _pilePath = null;
      _piled = false;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Still shown while another window has focus; stopped once hidden or in the background.
    if (state == AppLifecycleState.resumed || state == AppLifecycleState.inactive) {
      _start();
    } else {
      _stop();
    }
  }

  void _start() {
    if (_timer != null) return;
    _clock.start();
    _timer = Timer.periodic(const Duration(microseconds: 1000000 ~/ _fps), (_) => _tick());
  }

  void _stop() {
    _timer?.cancel();
    _timer = null;
    _clock.stop();
  }

  @override
  void dispose() {
    _stop();
    WidgetsBinding.instance.removeObserver(this);
    if (_active == this) _active = null;
    super.dispose();
  }

  void _tick() {
    final now = _clock.elapsedMicroseconds / 1e6;
    final step = (now - _time).clamp(0, .1).toDouble();
    _time = now;
    final size = _size;
    if (size.isEmpty) {
      _repaint.ping(); // to learn the size
      return;
    }
    final pile = widget.pile;
    var i = 0;
    for (var l = 0; l < _layers.length; l++) {
      final layer = _layers[l];
      final points = _points[l];
      for (var k = 0; k < layer.count; k++, i++) {
        var y = _y[i] + layer.speed * _jitter[i] * step / size.height;
        final px = (_x[i] * size.width + sin(now * _swaySpeed[i] + _phase[i]) * 14) % size.width;
        if (pile && l > 0 && y * size.height >= size.height - _heightAt(px)) {
          _land(px, layer.radius);
          y = -.02;
          _x[i] = _random.nextDouble();
        } else if (y > 1.02) {
          y = -.02;
          _x[i] = _random.nextDouble();
        }
        _y[i] = y;
        points[k * 2] = px;
        points[k * 2 + 1] = y * size.height;
      }
    }
    _ready = true;
    _repaint.ping();
  }

  double _heightAt(double x) {
    if (_pile.isEmpty) return 0;
    return _pile[(x / _column).floor().clamp(0, _pile.length - 1)];
  }

  // A flake settles on the pile: a small mound where it lands, spilling sideways where the pile is steep.
  void _land(double x, double radius) {
    final n = _pile.length;
    if (n == 0) return;
    final c = (x / _column).floor().clamp(0, n - 1);
    final amount = radius * .45;
    for (var d = -2; d <= 2; d++) {
      final j = c + d;
      if (j < 0 || j >= n) continue;
      final add = amount * (d == 0 ? 1 : (d.abs() == 1 ? .6 : .25));
      _pile[j] = min(_cap[j], _pile[j] + add);
    }
    _piled = true;
    for (var j = max(1, c - 3); j < min(n - 1, c + 4); j++) {
      for (final o in [j - 1, j + 1]) {
        final diff = _pile[j] - _pile[o];
        if (diff > 2.5) {
          final move = (diff - 2.5) / 2;
          _pile[j] -= move;
          _pile[o] = min(_cap[o], _pile[o] + move);
        }
      }
    }
    _pilePath = null;
  }

  // The pointer brushes away the snow it passes through: a circle cut out of the pile.
  void _sweep(Offset p) {
    final size = _size;
    if (_pile.isEmpty || p.dy < size.height - _pileMax - _sweepRadius) return;
    final from = ((p.dx - _sweepRadius) / _column).floor().clamp(0, _pile.length - 1);
    final to = ((p.dx + _sweepRadius) / _column).ceil().clamp(0, _pile.length - 1);
    var changed = false;
    for (var j = from; j <= to; j++) {
      final dx = (j + .5) * _column - p.dx;
      if (dx.abs() >= _sweepRadius) continue;
      final reach = sqrt(_sweepRadius * _sweepRadius - dx * dx);
      final left = max(0.0, size.height - p.dy - reach);
      if (_pile[j] > left) {
        _pile[j] = left;
        changed = true;
      }
    }
    if (changed) _pilePath = null; // drawn on the next tick
  }

  // Called while painting: keeps the pile's columns in step with the width (keeping what has piled up).
  void _resize(Size size) {
    if (size == _size) return;
    _size = size;
    final n = max(1, (size.width / _column).ceil());
    if (n == _pile.length) return;
    final old = _pile;
    _pile = Float64List(n);
    _cap = Float64List(n);
    for (var j = 0; j < n; j++) {
      // Drifts of different heights, the same each time for a place.
      final wave = .5 + .3 * sin(j * .09) + .2 * sin(j * .023 + 1.3);
      _cap[j] = _pileMax * (.55 + .45 * wave.clamp(0, 1));
      if (old.isNotEmpty) _pile[j] = min(_cap[j], old[(j * old.length / n).floor()]);
    }
    _pilePath = null;
  }

  ui.Path _outline(Size size) {
    final path = ui.Path()..moveTo(0, size.height);
    for (var j = 0; j < _pile.length; j++) {
      path.lineTo(j * _column + _column / 2, size.height - _pile[j]);
    }
    path
      ..lineTo(size.width, size.height)
      ..close();
    return path;
  }

  @override
  Widget build(BuildContext context) => CustomPaint(painter: _SnowPainter(this), size: Size.infinite);
}

class _Repaint extends ChangeNotifier {
  void ping() => notifyListeners();
}

class _SnowPainter extends CustomPainter {
  _SnowPainter(this.state) : super(repaint: state._repaint);
  final _SnowfallState state;

  static final _flake = Paint()
    ..style = PaintingStyle.stroke
    ..strokeCap = StrokeCap.round;
  static final _snow = Paint()..color = const Color(0xD9F4F8FF);

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    state._resize(size);
    if (state.widget.pile && state._piled) canvas.drawPath(state._pilePath ??= state._outline(size), _snow);
    if (!state._ready) return;
    for (var l = 0; l < _layers.length; l++) {
      final layer = _layers[l];
      _flake
        ..strokeWidth = layer.radius * 2
        ..color = Color.fromRGBO(255, 255, 255, layer.opacity);
      canvas.drawRawPoints(ui.PointMode.points, state._points[l], _flake);
    }
  }

  @override
  bool shouldRepaint(_SnowPainter old) => old.state != state;
}
