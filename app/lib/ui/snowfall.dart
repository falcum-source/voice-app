// Snow falling gently over the whole app with a seasonal theme (Settings → Appearance). It never takes taps, and it
// stops while the app is hidden or in the background.
//
// It's kept cheap: the snow moves on its own ~30 a second timer instead of a ticker (a ticker makes Flutter draw a
// frame on every screen refresh, 60-144 a second, and each one re-blurs any frosted glass), all flakes are drawn in
// three calls (one per layer), and the pile along the bottom is only rebuilt when it changes.
//
// How much it may cost is up to the user (Settings → Appearance → Snow settings → Quality):
// - low: half the flakes, 20 frames a second (10 on a phone), no snow on the bars, and it stops the moment the app
//   isn't the focused window;
// - medium: as described above, stopping once the app is hidden (or, with Settings → Appearance → Effects → "Only move
//   while you're in the app", which is on unless turned off, as soon as it isn't the focused window);
// - high: 60 frames a second (30 on a phone), soft glowing flakes, a fourth layer of a few big flakes up close, and
//   gentle gusts of wind.
// Whatever the quality, it can stop while you share your screen, so it doesn't compete with the encoder.
//
// Optionally the snow piles up along the bottom edge, never more than a few pixels high so it hides nothing, and the
// mouse (or a finger dragged over it) brushes it away. It also settles on top of things wrapped in [SnowLedge] (the
// bar with your name, the message box, the server pictures): some of the flakes that fall onto one stay there.
//
// No snow is drawn over what's wrapped in [SnowShield] (shared screens, so streams aren't covered).
//
// On a phone or tablet (Android, iPhone, iPad) the falling snow isn't drawn by Flutter at all: every frame drawn here
// redraws the whole screen, blurs included, which is what made the snow dear there (about 11 ms a frame on a tablet).
// Instead the device's own system draws it in a see-through layer over the app ([_NativeSnow]: SnowView.kt on Android,
// SnowOverlay in AppDelegate.swift on iOS), with the same flakes, amount, size, speed and quality, and no snow over
// shared screens. The pile and the snow on the bars aren't part of that. Where the app has no such layer (an older
// build), the snow below is drawn as before.
import 'dart:async';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show TargetPlatform, defaultTargetPlatform;
import 'package:flutter/services.dart' show MethodChannel, MissingPluginException;
import 'package:flutter/widgets.dart';

import '../desktop.dart';
import '../visible_timer.dart';
import 'theme.dart';
import '../device_heat.dart';
import 'window_active.dart' show windowActive;

/// [child], with snow over it while snow is on (with a seasonal theme or on its own). Always the same widgets around [child], so
/// turning snow on or off doesn't rebuild the app under it.
class SeasonalOverlay extends StatelessWidget {
  const SeasonalOverlay({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final look = Appearance.instance;
    final snowing = look.snowing && !MediaQuery.disableAnimationsOf(context);
    final sweeping = snowing && look.snowPile && look.snowSweep;
    // The listener only watches the pointer; it never takes it from the app.
    return NotificationListener<ScrollUpdateNotification>(
      onNotification: (_) {
        if (_onPhone) _SnowfallState._active?._scrolled();
        return false;
      },
      child: Listener(
        onPointerDown: snowing && _onPhone
            ? (_) {
                _SnowfallState._active?._woke();
                _NativeSnowState._active?._woke();
              }
            : null,
        onPointerHover: sweeping ? (event) => _sweep(event.localPosition) : null,
        onPointerMove: sweeping ? (event) => _sweep(event.localPosition) : null,
        child: Stack(
          children: [
            Positioned.fill(child: child),
            Positioned.fill(
              child: IgnorePointer(
                child: !snowing
                    ? const SizedBox.shrink()
                    : _onPhone
                    ? ListenableBuilder(
                        listenable: DeviceHeat.call.activity,
                        builder: (context, _) => DeviceHeat.call.pausePictures
                            ? const SizedBox.shrink()
                            : _NativeSnow(pile: look.snowPile),
                      )
                    : RepaintBoundary(child: _Snowfall(pile: look.snowPile)),
              ),
            ),
          ],
        ),
      ),
    );
  }

  static void _sweep(Offset at) => _SnowfallState._active?._sweep(at);

  /// Whether you're sharing your screen now (set by the app), for [Appearance.snowPauseSharing].
  static ValueGetter<bool>? sharingScreen;
}

/// [child], with no snow drawn over it (a shared screen).
class SnowShield extends StatefulWidget {
  const SnowShield({super.key, required this.child});
  final Widget child;

  @override
  State<SnowShield> createState() => _SnowShieldState();
}

class _SnowShieldState extends State<SnowShield> {
  static final all = <_SnowShieldState>{};

  ModalRoute<Object?>? _route;

  @override
  void initState() {
    super.initState();
    all.add(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _route = ModalRoute.of(context);
  }

  @override
  void dispose() {
    all.remove(this);
    super.dispose();
  }

  /// Where it is now, relative to the snow's top left corner [snowOrigin] (on the screen); null if it isn't shown.
  Rect? locate(Offset snowOrigin) {
    if (!mounted || !(_route?.isCurrent ?? true)) return null;
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize || box.size.isEmpty) return null;
    return MatrixUtils.transformRect(box.getTransformTo(null), Offset.zero & box.size).shift(-snowOrigin);
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// [child], with snow settling along its top while snow piles up (Settings → Appearance). [radius] is its corners'
/// radius (half its width for a round picture): snow only lies where the top is fairly flat.
class SnowLedge extends StatefulWidget {
  const SnowLedge({super.key, this.radius = 0, this.inset = 0, required this.child});
  final double radius;

  /// How far in from its box the shape under the snow starts (a picture drawn with a ring of space around it), so
  /// the snow sits right on it rather than floating above.
  final double inset;
  final Widget child;

  @override
  State<SnowLedge> createState() => _SnowLedgeState();
}

class _SnowLedgeState extends State<SnowLedge> {
  static final all = <_SnowLedgeState>{};

  ModalRoute<Object?>? _route;
  ScrollableState? _scroll;

  // Its pile, a height per column from its left edge, and the most each column holds there (less towards round
  // corners); its outline in its own coordinates, rebuilt when it changes.
  Float64List pile = Float64List(0), cap = Float64List(0);
  double width = 0;
  ui.Path? path;
  bool piled = false;
  // Where it is in the snow's coordinates this tick; null while it isn't shown (another page or a dialog on top,
  // scrolled away).
  Rect? rect;

  @override
  void initState() {
    super.initState();
    all.add(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _route = ModalRoute.of(context);
    _scroll = Scrollable.maybeOf(context);
  }

  @override
  void dispose() {
    all.remove(this);
    super.dispose();
  }

  // How far below its top edge its surface is, [dx] from its left (its round corners dip).
  double dip(double dx) {
    final r = min(widget.radius, width / 2);
    if (r <= 0) return 0;
    final d = dx < r ? r - dx : (dx > width - r ? dx - (width - r) : 0.0);
    if (d <= 0) return 0;
    return r - sqrt(max(0.0, r * r - d * d));
  }

  /// Finds where it is now, relative to the snow's top left corner [snowOrigin] (on the screen); sets [rect] to
  /// null if it isn't shown.
  void locate(Offset snowOrigin) {
    rect = null;
    if (!mounted || !(_route?.isCurrent ?? true)) return;
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize || box.size.isEmpty) return;
    final r = MatrixUtils.transformRect(box.getTransformTo(null), Offset.zero & box.size)
        .shift(-snowOrigin)
        .deflate(widget.inset);
    if (r.width < 8) return;
    final view = _scroll?.context.findRenderObject();
    if (view is RenderBox && view.attached && view.hasSize) {
      final v = (view.localToGlobal(Offset.zero) - snowOrigin) & view.size;
      if (r.top < v.top || r.top > v.bottom - 4) return; // its top is scrolled out of sight
    }
    if (r.width != width) _resize(r.width);
    rect = r;
  }

  void _resize(double w) {
    width = w;
    final n = max(1, (w / _ledgeColumn).ceil());
    final old = pile;
    pile = Float64List(n);
    cap = Float64List(n);
    for (var j = 0; j < n; j++) {
      final x = (j + .5) * _ledgeColumn;
      final steep = dip(x);
      // Higher in the middle, thinning out towards the ends and gone where the corners curve away.
      final edge = min(x, w - x) / max(1.0, min(w / 2, 24));
      final drift = .75 + .25 * sin(j * .7 + w);
      cap[j] = steep > 3 ? 0.0 : _ledgeMax * (.35 + .65 * edge.clamp(0.0, 1.0)) * (1 - steep / 3) * drift;
      if (old.isNotEmpty) pile[j] = min(cap[j], old[(j * old.length / n).floor()]);
    }
    path = null;
  }

  // A flake settles at [x] (from its left): a small mound.
  void land(double x, double radius) {
    final n = pile.length;
    final c = (x / _ledgeColumn).floor();
    if (c < 0 || c >= n || cap[c] <= 0) return;
    final amount = radius * .5;
    for (var d = -2; d <= 2; d++) {
      final j = c + d;
      if (j < 0 || j >= n) continue;
      pile[j] = min(cap[j], pile[j] + amount * (d == 0 ? 1 : (d.abs() == 1 ? .6 : .25)));
    }
    piled = true;
    path = null;
  }

  /// The top of its snow at [x] (in the snow's coordinates), or null where no snow can lie there.
  double? surfaceAt(double x) {
    final r = rect;
    if (r == null || x < r.left || x >= r.right) return null;
    final dx = x - r.left;
    final c = (dx / _ledgeColumn).floor();
    if (c < 0 || c >= pile.length || cap[c] <= 0) return null;
    return r.top + dip(dx) - pile[c];
  }

  // The pointer brushes its snow away: a circle cut out of the pile. Smaller than the one for the bottom pile, so
  // only passing over its top edge does it, not using the buttons under it.
  void sweep(Offset p) {
    final r = rect;
    if (r == null || !piled) return;
    const radius = _ledgeSweepRadius;
    if (p.dx < r.left - radius || p.dx > r.right + radius) return;
    if (p.dy < r.top - _ledgeMax - radius || p.dy > r.top + radius) return;
    var changed = false;
    for (var j = 0; j < pile.length; j++) {
      final dx = r.left + (j + .5) * _ledgeColumn - p.dx;
      if (dx.abs() >= radius || pile[j] <= 0) continue;
      final reach = sqrt(radius * radius - dx * dx);
      final surface = r.top + dip((j + .5) * _ledgeColumn);
      if (p.dy + reach < surface - pile[j] || p.dy - reach > surface) continue;
      final keep = max(0.0, surface - (p.dy + reach));
      if (pile[j] > keep) {
        pile[j] = keep;
        changed = true;
      }
    }
    if (changed) path = null;
  }

  void clear() {
    pile.fillRange(0, pile.length, 0);
    piled = false;
    path = null;
  }

  // How far its snow hangs down over the edge at column [j]: like snow on a roof, a soft scalloped lip under the
  // top edge, with now and then a longer drip. Grows with the snow above it, so a bare edge has none.
  double _hang(int j) {
    final depth = pile[j];
    if (depth <= 0) return 0;
    final scallop = .55 + .45 * sin(j * 1.3 + width * .1).abs();
    final drip = (j * 37 + width.round()) % 11 == 0 ? 1.8 : 1.0;
    return min(depth * .9, 3.5) * scallop * drip;
  }

  // Its snow's outline in its own coordinates: along the top of the pile, then back along the lip hanging under the
  // edge.
  ui.Path outline() {
    final p = ui.Path();
    for (var j = 0; j < pile.length; j++) {
      final x = (j + .5) * _ledgeColumn;
      final y = dip(x) - pile[j];
      if (j == 0) p.moveTo(0, dip(0));
      p.lineTo(x, y);
    }
    p.lineTo(width, dip(width));
    for (var j = pile.length - 1; j >= 0; j--) {
      final x = (j + .5) * _ledgeColumn;
      p.lineTo(x, dip(x) + _hang(j));
    }
    p.close();
    return p;
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// The snow on a phone or tablet: drawn by the device's own system over the app (see the top of this file), told
/// what to draw through the "destinova/snow" channel. Nothing is drawn here, so no frame is ever asked of Flutter:
/// twice a second a timer looks whether anything changed (sharing your screen, a shared screen on screen, a phone
/// left alone for [_restAfter] seconds) and only then tells the system.
class _NativeSnow extends StatefulWidget {
  const _NativeSnow({required this.pile});
  final bool pile;

  @override
  State<_NativeSnow> createState() => _NativeSnowState();
}

class _NativeSnowState extends State<_NativeSnow> {
  static const _channel = MethodChannel('destinova/snow');
  static _NativeSnowState? _active;
  static bool _missing = false; // this build has no such layer: Flutter draws the snow

  VisibleTimer? _timer;
  String? _sent;
  DateTime _touched = DateTime.now();
  bool _falling = true;

  @override
  void initState() {
    super.initState();
    _active = this;
    if (_missing) return;
    Appearance.instance.addListener(_send);
    _timer = VisibleTimer(windowActive, const Duration(milliseconds: 500), _send, refreshOnResume: true);
    _send();
  }

  @override
  void dispose() {
    _timer?.dispose();
    Appearance.instance.removeListener(_send);
    if (_active == this) _active = null;
    if (!_missing) unawaited(_channel.invokeMethod<void>('set', {'on': false}).catchError((Object _) {}));
    super.dispose();
  }

  // The screen was touched: snow falls again.
  void _woke() {
    _touched = DateTime.now();
    if (!_falling) _send();
  }

  void _send() {
    // In the background nothing can move on screen; the check every half a second waits until the app is back.
    if (_missing || !mounted || !windowActive.value) return;
    final look = Appearance.instance;
    final paused = look.snowPauseSharing && (SeasonalOverlay.sharingScreen?.call() ?? false);
    _falling = DateTime.now().difference(_touched).inSeconds < _restAfter;
    // Where the shared screens are: no snow there. The layer covers the app's whole window, as Flutter does.
    final shields = <double>[];
    for (final shield in _SnowShieldState.all) {
      final r = shield.locate(Offset.zero);
      if (r != null) {
        shields.addAll([r.left.floorToDouble(), r.top.floorToDouble(), r.right.ceilToDouble(), r.bottom.ceilToDouble()]);
      }
    }
    final args = <String, Object>{
      'on': !paused,
      'amount': look.snowAmount,
      'size': look.snowSize,
      'speed': look.snowSpeed,
      'quality': _quality,
      'falling': _falling,
      'shields': shields,
    };
    final key = args.toString();
    if (key == _sent) return;
    _sent = key;
    unawaited(
      _channel.invokeMethod<void>('set', args).catchError((Object e) {
        if (e is MissingPluginException && mounted) {
          _timer?.dispose();
          setState(() => _missing = true);
        }
      }),
    );
  }

  @override
  Widget build(BuildContext context) =>
      _missing ? RepaintBoundary(child: _Snowfall(pile: widget.pile)) : const SizedBox.shrink();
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

// The fourth, nearest layer: a few big flakes, only at high quality.
const _layers = [_Layer(34, 1.1, .32, 18), _Layer(24, 1.7, .45, 28), _Layer(12, 2.5, .6, 40), _Layer(5, 3.6, .5, 58)];

String get _quality => DeviceHeat.call.active ? 'low' : Appearance.instance.snowQuality;

// Phones draw the snow half as often: each frame redraws the whole screen, which is what heats a phone up.
int get _fps => _onPhone && DeviceHeat.hot ? 10 : switch (_quality) {
  'low' => _onPhone ? 10 : 20,
  'high' => _onPhone ? 30 : 60,
  _ => _onPhone ? 15 : 30,
};
// On a phone, after this long without a touch no new snow falls; once the last flakes are down it stops altogether
// (no redrawing at all) until the next touch.
const _restAfter = 60.0; // seconds
const _column = 4.0; // the pile's width per height step, in pixels
const _pileMax = 12.0; // the pile's highest point, in pixels: low enough not to cover anything
const _sweepRadius = 22.0;
const _ledgeColumn = 3.0; // a ledge's pile width per height step
const _ledgeMax = 6.5; // the most snow on a ledge, in pixels
const _ledgeSweepRadius = 14.0;
const _ledgeCatch = .55; // the share of flakes falling onto a ledge that stay there

// On a phone the snow keeps to what's cheap: it doesn't settle on things (finding where they are, many times a
// second), it holds still while you scroll, so the scrolling gets every frame, it moves half as often, and it stops
// while the phone is left alone (see [_restAfter]).
bool get _onPhone => defaultTargetPlatform == TargetPlatform.iOS || defaultTargetPlatform == TargetPlatform.android;

class _SnowfallState extends State<_Snowfall> with WidgetsBindingObserver {
  static _SnowfallState? _active;

  final _random = Random();
  final _repaint = _Repaint();
  final _clock = Stopwatch();
  Timer? _timer;
  Timer? _resume; // after scrolling (on a phone)
  bool _shown = true; // the app is on screen (at low quality: the focused window)
  bool _paused = false; // stopped while you share your screen: nothing drawn
  int _fpsNow = 0; // the timer's rate, to restart it when the quality changes
  String _qualityNow = _quality;
  bool _inFrontNow = Appearance.instance.effectsOnlyInFront;
  double _time = 0;
  Size _size = Size.zero;
  bool _ready = false; // whether the flakes have places yet (after the first tick that knows the size)
  bool _piled = false; // whether there's any snow on the pile to draw
  double _touched = 0; // when the screen was last touched (on [_clock]), for resting on a phone
  bool _resting = false; // no new flakes fall (a phone left alone); fallen ones wait above the top (y 2)
  bool _asleep = false; // resting with every flake down: stopped until a touch

  // Room for the most flakes the "How much falls" slider asks for; only [_shownIn] of each layer's are used: half at
  // low quality, and the nearest layer only at high.
  static final _room = [for (final l in _layers) (l.count * Appearance.snowRange.max).ceil()];
  static int _shownIn(int layer) {
    final quality = _quality;
    if (layer == _layers.length - 1 && quality != 'high') return 0;
    final share = quality == 'low' ? .5 : 1.0;
    return min(_room[layer], max(1, (_layers[layer].count * Appearance.instance.snowAmount * share).round()));
  }

  // Per flake, for all layers in a row: across (0..1), down (0..1), sway phase and speed, and speed jitter.
  late final int _count = _room.fold(0, (n, c) => n + c);
  late final _x = Float64List(_count), _y = Float64List(_count), _phase = Float64List(_count);
  late final _swaySpeed = Float64List(_count), _jitter = Float64List(_count);
  // Where each layer's flakes are drawn this frame (x, y pairs).
  late final _points = [for (final c in _room) Float32List(c * 2)];

  // Reuse the views until the amount or quality changes. They share the
  // layer's storage, so each tick updates the points the painter sees.
  late final _visiblePoints = [..._points];
  Float32List _pointsFor(int layer, int count) {
    final current = _visiblePoints[layer];
    if (current.length == count * 2) return current;
    return _visiblePoints[layer] = Float32List.sublistView(_points[layer], 0, count * 2);
  }

  // The pile: its height per column, the most each column holds, and its outline (rebuilt when it changes).
  Float64List _pile = Float64List(0), _cap = Float64List(0);
  ui.Path? _pilePath;
  // Where no snow is drawn this frame (see [SnowShield]).
  final _shields = <Rect>[];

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
    Appearance.instance.addListener(_lookChanged);
    DeviceHeat.state.addListener(_heatChanged);
    Desktop.covered.addListener(_applyLifecycle);
    _start();
  }

  void _heatChanged() {
    if (_timer != null && _fpsNow != _fps) {
      _stop();
      _start();
    }
  }

  @override
  void didUpdateWidget(_Snowfall old) {
    super.didUpdateWidget(old);
    if (!widget.pile && _pile.isNotEmpty) {
      _pile.fillRange(0, _pile.length, 0);
      _pilePath = null;
      _piled = false;
    }
    if (!widget.pile) {
      for (final ledge in _SnowLedgeState.all) {
        ledge.clear();
      }
    }
  }

  AppLifecycleState? _lifecycle;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _lifecycle = state;
    _applyLifecycle();
  }

  // Whether snow settles on the bars at this quality: not at low, and on a phone only at high (finding where they
  // are, many times a second, is what costs).
  static bool get _ledgesOn => _quality != 'low' && (!_onPhone || _quality == 'high');

  // The quality changed: a new frame rate, and low quality also stops it while the app isn't focused.
  void _lookChanged() {
    final inFront = Appearance.instance.effectsOnlyInFront;
    if (inFront != _inFrontNow) {
      _inFrontNow = inFront;
      _applyLifecycle();
    }
    if (_quality == _qualityNow) return;
    _qualityNow = _quality;
    if (!_ledgesOn) {
      for (final ledge in _SnowLedgeState.all) {
        ledge
          ..clear()
          ..rect = null;
      }
    }
    _applyLifecycle();
    if (_timer != null && _fpsNow != _fps) {
      _stop();
      _start();
    }
  }

  void _applyLifecycle() {
    final state = _lifecycle;
    if (state == null) return;
    // Still shown while another window has focus (inactive), except at low quality or with "Only move while you're in
    // the app" on (Settings → Appearance → Effects); stopped once hidden, in the background or fully covered.
    final keepGoing = _quality != 'low' && !Appearance.instance.effectsOnlyInFront && !Desktop.covered.value;
    _shown = state == AppLifecycleState.resumed || (state == AppLifecycleState.inactive && keepGoing);
    if (_shown) {
      if (_onPhone) _woke(); // just opened: counts as a touch
      _start();
    } else {
      _resume?.cancel();
      _stop();
    }
  }

  // The screen was touched (on a phone): snow falls again, the waiting flakes spread out above the top so they
  // don't come down all at once.
  void _woke() {
    _touched = _clock.elapsedMicroseconds / 1e6;
    if (_resting) {
      _resting = false;
      for (var i = 0; i < _count; i++) {
        if (_y[i] >= 2) _y[i] = -.02 - _random.nextDouble() * .6;
      }
    }
    if (_asleep) {
      _asleep = false;
      if (_shown) _start();
    }
  }

  // A flake has landed or fallen out of sight: back to the top, or waiting there while the snow rests.
  double _again(int i) {
    _x[i] = _random.nextDouble();
    return _resting ? 2.0 : -.02;
  }

  // Something is being scrolled: the snow holds still until a moment after it stops.
  void _scrolled() {
    _stop();
    _resume?.cancel();
    _resume = Timer(const Duration(milliseconds: 300), () {
      if (mounted && _shown) _start();
    });
  }

  void _start() {
    if (_timer != null) return;
    _clock.start();
    _fpsNow = _fps;
    _timer = Timer.periodic(Duration(microseconds: 1000000 ~/ _fpsNow), (_) => _tick());
  }

  void _stop() {
    _timer?.cancel();
    _timer = null;
    _clock.stop();
  }

  @override
  void dispose() {
    _resume?.cancel();
    _stop();
    WidgetsBinding.instance.removeObserver(this);
    Appearance.instance.removeListener(_lookChanged);
    DeviceHeat.state.removeListener(_heatChanged);
    Desktop.covered.removeListener(_applyLifecycle);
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
    // Sharing your screen: nothing drawn (one last frame clears it) and nothing moves, until you stop.
    final paused = Appearance.instance.snowPauseSharing && (SeasonalOverlay.sharingScreen?.call() ?? false);
    if (paused != _paused) {
      _paused = paused;
      _repaint.ping();
    }
    if (paused) {
      // Checked a few times a second instead of every frame.
      if (_fpsNow != 4) {
        _timer?.cancel();
        _fpsNow = 4;
        _timer = Timer.periodic(const Duration(milliseconds: 250), (_) => _tick());
      }
      return;
    }
    if (_fpsNow != _fps) {
      _stop();
      _start();
    }
    final quality = _quality;
    // At high quality the wind picks up now and then, pushing all the snow a little sideways.
    final gust = quality == 'high' ? 10 * sin(now * .21) + 7 * sin(now * .067 + 1) : 0.0;
    if (_onPhone && !_resting && now - _touched > _restAfter) _resting = true;
    var falling = 0;
    final pile = widget.pile;
    // Where the ledges are now; only those shown take snow.
    final ledges = <_SnowLedgeState>[];
    if (pile && _ledgesOn) {
      final snow = context.findRenderObject();
      if (snow is RenderBox && snow.attached && snow.hasSize) {
        final origin = snow.localToGlobal(Offset.zero);
        for (final ledge in _SnowLedgeState.all) {
          ledge.locate(origin);
          if (ledge.rect != null) ledges.add(ledge);
        }
      }
    }
    // Where the shared screens are now: no snow is drawn over them.
    _shields.clear();
    if (_SnowShieldState.all.isNotEmpty) {
      final snow = context.findRenderObject();
      if (snow is RenderBox && snow.attached && snow.hasSize) {
        final origin = snow.localToGlobal(Offset.zero);
        for (final shield in _SnowShieldState.all) {
          final r = shield.locate(origin);
          if (r != null) _shields.add(r);
        }
      }
    }
    final speed = Appearance.instance.snowSpeed;
    var first = 0; // the layer's first flake
    for (var l = 0; l < _layers.length; l++) {
      final layer = _layers[l];
      final points = _points[l];
      final shown = _shownIn(l);
      var i = first;
      first += _room[l];
      for (var k = 0; k < shown; k++, i++) {
        if (_y[i] >= 2) {
          // Waiting above the top while the snow rests: drawn out of sight.
          points[k * 2] = -100;
          points[k * 2 + 1] = -100;
          continue;
        }
        falling++;
        final was = _y[i] * size.height;
        var y = _y[i] + layer.speed * speed * _jitter[i] * step / size.height;
        if (gust != 0) _x[i] = (_x[i] + gust * (.6 + .4 * l) * step / size.width) % 1.0;
        final sway = quality == 'high' ? 10 + 8 * _jitter[i] : 14.0;
        final px = (_x[i] * size.width + sin(now * _swaySpeed[i] + _phase[i]) * sway) % size.width;
        if (l > 0 && ledges.isNotEmpty && _onLedge(ledges, px, was, y * size.height, layer.radius)) {
          y = _again(i);
        } else if (pile && l > 0 && y * size.height >= size.height - _heightAt(px)) {
          _land(px, layer.radius);
          y = _again(i);
        } else if (y > 1.02) {
          y = _again(i);
        }
        _y[i] = y;
        points[k * 2] = px;
        points[k * 2 + 1] = y * size.height;
      }
    }
    _ready = true;
    _repaint.ping();
    if (_resting && falling == 0) {
      // Every flake is down: nothing moves, so stop drawing until a touch.
      _asleep = true;
      _stop();
    }
  }

  // Whether a flake falling from [from] to [to] at [x] passes the top of a ledge's snow and stays there (some do).
  bool _onLedge(List<_SnowLedgeState> ledges, double x, double from, double to, double radius) {
    for (final ledge in ledges) {
      final top = ledge.surfaceAt(x);
      if (top == null || from >= top || to < top) continue;
      if (_random.nextDouble() >= _ledgeCatch) continue;
      ledge.land(x - ledge.rect!.left, radius);
      return true;
    }
    return false;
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
    for (final ledge in _SnowLedgeState.all) {
      ledge.sweep(p);
    }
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
  // At high quality: a soft glow around each flake, drawn first as a bigger, fainter dot.
  static final _glow = Paint()
    ..style = PaintingStyle.stroke
    ..strokeCap = StrokeCap.round;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    state._resize(size);
    if (state._paused) return;
    if (state._shields.isNotEmpty) {
      canvas.clipRect(Offset.zero & size, doAntiAlias: false);
      for (final r in state._shields) {
        canvas.clipRect(r, clipOp: ui.ClipOp.difference, doAntiAlias: false);
      }
    }
    if (state.widget.pile && state._piled) canvas.drawPath(state._pilePath ??= state._outline(size), _snow);
    if (state.widget.pile && _SnowfallState._ledgesOn) {
      for (final ledge in _SnowLedgeState.all) {
        final at = ledge.rect;
        if (at == null || !ledge.piled) continue;
        canvas
          ..save()
          ..translate(at.left, at.top)
          ..drawPath(ledge.path ??= ledge.outline(), _snow)
          ..restore();
      }
    }
    if (!state._ready) return;
    final scale = Appearance.instance.snowSize;
    final high = _quality == 'high';
    for (var l = 0; l < _layers.length; l++) {
      final shown = _SnowfallState._shownIn(l);
      if (shown == 0) continue;
      final layer = _layers[l];
      final points = state._pointsFor(l, shown);
      if (high) {
        _glow
          ..strokeWidth = layer.radius * 4.4 * scale
          ..color = Color.fromRGBO(235, 244, 255, layer.opacity * .22);
        canvas.drawRawPoints(ui.PointMode.points, points, _glow);
      }
      _flake
        ..strokeWidth = layer.radius * 2 * scale
        ..color = Color.fromRGBO(255, 255, 255, layer.opacity);
      canvas.drawRawPoints(ui.PointMode.points, points, _flake);
    }
  }

  @override
  bool shouldRepaint(_SnowPainter old) => old.state != state;
}
