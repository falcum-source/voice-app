// Whether the app is the window you're using. Things that move on their own (sliding role names, GIFs in chats)
// stop while it isn't: each moving frame redraws the whole window, which costs CPU while you're in a game.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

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
class SlowClock extends ChangeNotifier {
  SlowClock(this.period, {this.fps = 30});
  final Duration period;
  final int fps;

  Timer? _timer;
  final _watch = Stopwatch();
  int _users = 0;

  double get value => (_watch.elapsedMicroseconds % period.inMicroseconds) / period.inMicroseconds;

  @override
  void addListener(VoidCallback listener) {
    super.addListener(listener);
    if (_users++ == 0) {
      windowActive.addListener(_sync);
      _sync();
    }
  }

  @override
  void removeListener(VoidCallback listener) {
    super.removeListener(listener);
    if (--_users == 0) {
      windowActive.removeListener(_sync);
      _sync();
    }
  }

  void _sync() {
    final run = _users > 0 && windowActive.value;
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
  Duration _lastInput = Duration.zero;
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
    _touched();
    super.handlePointerEvent(event);
  }

  /// Something you did: a frame held back comes at once, and frames come at full rate for a moment.
  void _touched() {
    _lastInput = _clock.elapsed;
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
    if (wait <= Duration.zero || now - _lastInput < _inputGrace) {
      super.scheduleFrame();
      return;
    }
    _held = Timer(wait, () {
      _held = null;
      super.scheduleFrame();
    });
  }
}
