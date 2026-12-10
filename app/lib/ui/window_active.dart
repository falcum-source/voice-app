// Whether the app is the window you're using. Things that move on their own (sliding role names, GIFs in chats)
// stop while it isn't: each moving frame redraws the whole window, which costs CPU while you're in a game.
import 'dart:async';

import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'theme.dart' show Appearance;

/// True while the app is in front with the keyboard (on a phone: open); false behind another window or minimized.
final windowActive = ValueNotifier<bool>(true);

AppLifecycleListener? _listener;

/// Keeps [windowActive] up to date. Called once when the app starts.
void watchWindowActive() {
  _listener ??= AppLifecycleListener(onStateChange: (state) => windowActive.value = state == AppLifecycleState.resumed);
  final now = WidgetsBinding.instance.lifecycleState;
  if (now != null) windowActive.value = now == AppLifecycleState.resumed;
}

/// Animations and GIFs inside [child] only move while the app is the window you're using.
class WhileActive extends StatelessWidget {
  const WhileActive({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: windowActive,
    builder: (context, active, child) => TickerMode(enabled: active, child: child!),
    child: child,
  );
}

/// A shared clock for slow, endless animations (sliding role names), from 0 to 1 every [period]. It ticks a set
/// number of times a second rather than on every screen refresh (144 a second on gaming monitors), only while
/// something shows it and the app is the window you're using, so all of them move together for little CPU.
///
/// An [effect] (sliding role names, moving profile cards) only stops behind other windows while "Only move while
/// you're in the app" is on (Settings → Appearance → Effects); turned off, it keeps moving until the app is hidden.
class SlowClock extends ChangeNotifier {
  SlowClock(this.period, {this.fps = 30, this.effect = false});
  final Duration period;
  final int fps;
  final bool effect;

  Timer? _timer;
  final _watch = Stopwatch();
  int _users = 0;

  double get value => (_watch.elapsedMicroseconds % period.inMicroseconds) / period.inMicroseconds;

  @override
  void addListener(VoidCallback listener) {
    super.addListener(listener);
    if (_users++ == 0) {
      windowActive.addListener(_sync);
      if (effect) {
        _lifecycle ??= AppLifecycleListener(onStateChange: (_) => _sync());
        Appearance.instance.addListener(_sync);
      }
      _sync();
    }
  }

  @override
  void removeListener(VoidCallback listener) {
    super.removeListener(listener);
    if (--_users == 0) {
      windowActive.removeListener(_sync);
      if (effect) {
        _lifecycle?.dispose();
        _lifecycle = null;
        Appearance.instance.removeListener(_sync);
      }
      _sync();
    }
  }

  AppLifecycleListener? _lifecycle;

  /// On screen, even if another window has focus (an effect with "Only move while you're in the app" off).
  static bool get _shown {
    final state = WidgetsBinding.instance.lifecycleState;
    return state == null || state == AppLifecycleState.resumed || state == AppLifecycleState.inactive;
  }

  void _sync() {
    final moving = windowActive.value || (effect && !Appearance.instance.effectsOnlyInFront && _shown);
    final run = _users > 0 && moving;
    if (run && _timer == null) {
      _watch.start();
      _timer = Timer.periodic(Duration(microseconds: 1000000 ~/ fps), (_) => notifyListeners());
    } else if (!run && _timer != null) {
      _watch.stop();
      _timer!.cancel();
      _timer = null;
    }
  }
}

/// The Windows app's frames. Flutter draws a new frame whenever something moves, as often as the screen refreshes:
/// 144 or 240 times a second on gaming monitors, and each frame redraws the whole window. While you move the mouse,
/// scroll or type, frames still come at the screen's full rate, so the app feels as quick as it is. Otherwise frames
/// the app asks for by itself (a loading spinner, a GIF, a toast sliding in, someone typing) come at most
/// [calmFps] times a second, which looks just as smooth for those and uses a fraction of the processor.
class PacedBinding extends WidgetsFlutterBinding {
  /// Frames a second when nothing is being touched.
  static const calmFps = 60;

  /// How long after the last mouse move, scroll or key frames keep coming at full rate.
  static const _inputGrace = Duration(milliseconds: 600);

  /// After a scroll, longer: a list flung with the touchpad glides on for a while, and should glide at full rate.
  static const _scrollGrace = Duration(milliseconds: 2500);
  static const _calmGap = Duration(microseconds: 1000000 ~/ calmFps);

  /// Uses it instead of Flutter's own binding (on Windows only). Called first thing in main.
  static void ensureInitialized() {
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.windows) {
      PacedBinding._();
    }
    WidgetsFlutterBinding.ensureInitialized();
  }

  PacedBinding._();

  final _clock = Stopwatch()..start();
  Duration _lastFrame = Duration.zero;
  Duration _fullUntil = Duration.zero;
  Timer? _held;

  @override
  void initInstances() {
    super.initInstances();
    HardwareKeyboard.instance.addHandler(_onKey);
  }

  bool _onKey(KeyEvent _) {
    _touched();
    return false;
  }

  @override
  void handlePointerEvent(PointerEvent event) {
    final scrolling = event is PointerSignalEvent || event is PointerPanZoomUpdateEvent || event is PointerPanZoomEndEvent;
    _touched(scrolling ? _scrollGrace : _inputGrace);
    if (event is PointerScrollEvent && _smoothWheel(event)) return;
    super.handlePointerEvent(event);
  }

  // Smooth mouse wheel. Flutter moves a list a whole notch (about 60 pixels) in one frame, which looks jumpy. Here a
  // notch glides instead: each frame passes on part of what's left (quickly at first, then easing out, about a fifth
  // of a second in all), and notches that come while it glides add to it, so spinning the wheel fast goes further.
  // Touchpads already glide (Windows sends them as pan/zoom, not wheel notches). With Ctrl held the wheel zooms, so
  // it's left as it is.
  //
  // Spinning the wheel fast comes as flicks: a few notches at once, then a pause while the finger goes back up. With
  // a short glide the list stopped in each pause and shot off again at the next flick (stop-start stutter). So while
  // notches keep coming the glide grows longer, up to [_wheelEaseFast], carrying the list on through the pauses at
  // an even speed; a single notch still glides quickly, and stopping the wheel stops the list soon after.
  static const _wheelEase = 0.055; // seconds: how quickly a notch is used up (the time to go ~63% of the way)
  static const _wheelEaseFast = 0.16; // the longest, while spinning fast
  static const _wheelEaseStep = 0.025; // added for each notch that comes soon after the one before
  static const _wheelStreak = Duration(milliseconds: 280); // notches this close together are one spin

  final _wheels = <int, _Wheel>{};
  bool _wheelFrame = false;

  /// Drops what's left of any wheel glide, so it can't move a list on after this (e.g. sending a message brings the
  /// chat to the bottom, and the rest of a glide would stop it on the way).
  static void stopWheels() {
    final binding = WidgetsBinding.instance;
    if (binding is! PacedBinding) return;
    for (final wheel in binding._wheels.values) {
      wheel.left = Offset.zero;
    }
  }

  /// Takes a mouse wheel notch to glide; false to pass the event on as it is.
  bool _smoothWheel(PointerScrollEvent event) {
    if (event.kind != PointerDeviceKind.mouse || HardwareKeyboard.instance.isControlPressed) return false;
    final wheel = _wheels.putIfAbsent(event.device, _Wheel.new);
    final left = wheel.left;
    // The other way, or over somewhere else: start again from this notch.
    final turned = left.dx * event.scrollDelta.dx < 0 || left.dy * event.scrollDelta.dy < 0;
    final moved = wheel.event != null && (wheel.event!.position - event.position).distance > 40;
    final now = _clock.elapsed;
    final before = wheel.event?.scrollDelta ?? Offset.zero; // the last notch, even once its glide is over
    final back = before.dx * event.scrollDelta.dx < 0 || before.dy * event.scrollDelta.dy < 0;
    final spinning = !turned && !back && !moved && wheel.last != null && now - wheel.last! < _wheelStreak;
    wheel.ease = spinning ? math.min(_wheelEaseFast, wheel.ease + _wheelEaseStep) : _wheelEase;
    wheel.last = now;
    wheel.left = turned || moved ? event.scrollDelta : left + event.scrollDelta;
    wheel.event = event;
    if (!_wheelFrame) {
      _wheelFrame = true;
      _lastWheelFrame = null;
      SchedulerBinding.instance.scheduleFrameCallback(_glide);
    }
    return true;
  }

  Duration? _lastWheelFrame;

  void _glide(Duration now) {
    // The first frame after a notch moves by one 144th of a second's share, so it starts at once.
    final dt = _lastWheelFrame == null ? 1 / 144 : (now - _lastWheelFrame!).inMicroseconds / 1e6;
    _lastWheelFrame = now;
    var gliding = false;
    for (final wheel in _wheels.values.toList()) {
      if (wheel.left == Offset.zero) continue;
      final share = 1 - math.exp(-dt.clamp(0, 0.1) / wheel.ease);
      var step = wheel.left * share;
      if ((wheel.left - step).distance < 0.5) step = wheel.left; // the last bit
      wheel.left -= step;
      final from = wheel.event!;
      if (wheel.left != Offset.zero) gliding = true;
      if (step == Offset.zero) continue;
      _touched(_scrollGrace);
      super.handlePointerEvent(PointerScrollEvent(
        viewId: from.viewId,
        timeStamp: from.timeStamp,
        kind: from.kind,
        device: from.device,
        position: from.position,
        scrollDelta: step,
        embedderId: from.embedderId,
      ));
    }
    if (!gliding) {
      _wheelFrame = false;
    } else {
      SchedulerBinding.instance.scheduleFrameCallback(_glide);
    }
  }

  /// Something you did: a frame held back comes at once, and frames come at full rate for a moment.
  void _touched([Duration grace = _inputGrace]) {
    // A short grace doesn't cut a longer one still running (moving the mouse while a list glides).
    final until = _clock.elapsed + grace;
    if (until > _fullUntil) _fullUntil = until;
    if (_held != null) {
      _held!.cancel();
      _held = null;
      super.scheduleFrame();
    }
  }

  @override
  void handleBeginFrame(Duration? rawTimeStamp) {
    _lastFrame = _clock.elapsed;
    super.handleBeginFrame(rawTimeStamp);
  }

  @override
  void scheduleFrame() {
    if (hasScheduledFrame || !framesEnabled || _held != null) return;
    final now = _clock.elapsed;
    final wait = _calmGap - (now - _lastFrame);
    if (wait <= Duration.zero || now < _fullUntil) {
      super.scheduleFrame();
      return;
    }
    _held = Timer(wait, () {
      _held = null;
      super.scheduleFrame();
    });
  }
}

/// A mouse wheel's notches still to glide through: what's left to scroll, the last notch (where it was, and when),
/// and how long the glide is now (longer while the wheel spins fast).
class _Wheel {
  Offset left = Offset.zero;
  PointerScrollEvent? event;
  Duration? last;
  double ease = PacedBinding._wheelEase;
}
