// Whether a page, a sheet, a dialog or a menu is on its way in or out. An answer from the server that arrives then and
// changes a lot of what's on screen makes that frame a long one, which shows as a jump. Where there's something to see
// already, it can wait the moment until everything stands still.
import 'dart:async';

import 'package:flutter/widgets.dart';

import 'device_heat.dart';
import 'ui/swipe_back.dart' show PhonePageRoute, phonePages;

/// Put on the app's navigator. The phone layout's own pages (chats, members, the call) say it themselves, also while a
/// finger moves them (see [phonePages]).
class Calm extends NavigatorObserver {
  static final _routes = <ModalRoute<dynamic>, AnimationStatusListener>{};
  static final _waiting = <Completer<void>>[];
  static bool _follows = false;

  /// (On a phone that's too hot for it pages are there at once, though what would move them still runs: see main.dart's
  /// `_sized`. Nothing to wait for then.)
  static bool get moving => !DeviceHeat.pauseEffects && (phonePages.moving || _routes.keys.any(_moves));

  // Asked each time rather than remembered: one that's gone, with its navigator or without, can't go on counting. (A
  // page is out of sight for its first frame, and its animation says it's there already for as long as that takes.)
  static bool _moves(ModalRoute<dynamic> route) =>
      route.navigator != null && (route.offstage || (route.animation?.isAnimating ?? false));

  /// Until nothing moves any more: after the frame that shows it in its place. 400 ms at most, whatever happens (a
  /// finger that keeps moving a page, the app going out of sight halfway).
  static Future<void> still() async {
    if (!moving) return;
    if (!_follows) {
      _follows = true;
      phonePages.addListener(_go); // (says so after the frame that shows the page in its place)
    }
    final still = Completer<void>();
    _waiting.add(still);
    final limit = Timer(const Duration(milliseconds: 400), () {
      if (_waiting.remove(still)) still.complete();
    });
    await still.future;
    limit.cancel();
  }

  static void _go() {
    if (moving) return;
    final all = _waiting.toList();
    _waiting.clear();
    for (final still in all) {
      still.complete();
    }
  }

  void _watch(Route<dynamic>? route, {bool still = false}) {
    _routes.removeWhere((route, _) => route.navigator == null);
    if (route is! ModalRoute || route is PhonePageRoute || _routes.containsKey(route)) return;
    if (!still && !_moves(route)) return;
    void changed(AnimationStatus _) {
      if (!_moves(route)) _leave(route);
    }

    _routes[route] = changed;
    route.animation?.addStatusListener(changed);
  }

  void _leave(Route<dynamic>? route) {
    final listener = _routes.remove(route);
    if (listener == null) return;
    (route! as ModalRoute).animation?.removeStatusListener(listener);
    if (_waiting.isEmpty || moving) return;
    WidgetsBinding.instance
      ..addPostFrameCallback((_) => _go())
      ..ensureVisualUpdate();
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) => _watch(route);

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) => _watch(route);

  /// Swiped back from the edge of the screen: it's still until the finger moves.
  @override
  void didStartUserGesture(Route<dynamic> route, Route<dynamic>? previousRoute) => _watch(route, still: true);

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) => _leave(route);

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    _leave(oldRoute);
    _watch(newRoute);
  }
}
