// Whether the app is the window you're using. Things that move on their own (sliding role names, GIFs in chats)
// stop while it isn't: each moving frame redraws the whole window, which costs CPU while you're in a game.
import 'dart:async';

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
