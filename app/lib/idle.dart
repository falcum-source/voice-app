// Notices when you've stepped away, so others see you as idle (a yellow moon) instead of online, and back to online
// when you return. It only tells the server you're away: your chosen status stays as it is, and do not disturb and
// offline are never changed (the server shows idle only while your chosen status is online).
import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'audio_mode.dart' show onPhone;
import 'state.dart';

/// How long without a touch of the mouse or keyboard (on a PC) before you show as idle.
const idleAfter = Duration(minutes: 10);

/// Starts watching for you stepping away. Called once when the app starts.
void watchIdle(AppState state) => _IdleWatcher(state);

class _IdleWatcher {
  _IdleWatcher(this.state) {
    // Every mouse move, click, scroll or touch anywhere in the app, and every key, counts as being here.
    GestureBinding.instance.pointerRouter.addGlobalRoute((_) => _here());
    HardwareKeyboard.instance.addHandler((_) {
      _here();
      return false; // only watching: the key still does what it does
    });
    AppLifecycleListener(onStateChange: _lifecycle);
    Timer.periodic(const Duration(seconds: 30), (_) => _check());
  }
  final AppState state;
  DateTime _lastInput = DateTime.now();
  bool _background = false;
  DateTime _saidHere = DateTime(0);

  void _here() {
    _lastInput = DateTime.now();
    // Not at every key press when the server didn't hear it: once every ten seconds is enough.
    if (!state.away || DateTime.now().difference(_saidHere) < const Duration(seconds: 10)) return;
    _saidHere = DateTime.now();
    unawaited(state.setAway(false));
  }

  // On a phone, the app going to the background is stepping away (it may not get to run for long once it's there);
  // coming back to it is being here. On a PC a window behind others gets no keys, so the time without input covers it.
  void _lifecycle(AppLifecycleState lifecycle) {
    _background = lifecycle != AppLifecycleState.resumed;
    if (!onPhone) return;
    if (_background) {
      _check();
    } else {
      _here();
    }
  }

  void _check() {
    if (!state.signedIn) return;
    // Only someone showing online goes idle. In a voice room you may well be talking with the app behind a game, so
    // you stay online there.
    final quiet = onPhone ? _background : DateTime.now().difference(_lastInput) >= idleAfter;
    final away = quiet && (state.user?.status ?? 'online') == 'online' && !state.voice.connected;
    if (away || state.away) unawaited(state.setAway(away));
  }
}
