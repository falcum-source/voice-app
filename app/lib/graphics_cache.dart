// The Windows app: how much the drawing keeps of what it drew before (Skia's cache on the graphics side: pictures,
// text, layers it may draw again). Flutter allows 12 copies of the whole window's size (about 100 MB at 1080p, 400 MB at
// 4K). Keep up to four windowfuls, capped at two 4K surfaces. This limits
// reusable textures only. Screen-share frame size and the visible surface are independent.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

class GraphicsCache with WidgetsBindingObserver {
  GraphicsCache._();
  static final _instance = GraphicsCache._();

  /// The limit set now, in bytes (shown in the performance report); null before it's set.
  static int? limit;

  static const _screens = 4;
  static const _least = 24 << 20;
  static const _most = 64 << 20;
  static bool _away = false;

  /// Called once at start (Windows only).
  static void start() {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.windows) return;
    WidgetsBinding.instance.addObserver(_instance);
    _apply();
  }

  static void _apply() {
    var bytes = 0;
    if (!_away) {
      for (final view in WidgetsBinding.instance.platformDispatcher.views) {
        final size = view.physicalSize;
        bytes = (size.width * size.height * 4 * _screens).round().clamp(bytes, _most);
      }
      if (bytes < _least) bytes = _least;
      // Only a change of a megabyte or more is sent (the window is resized a pixel at a time).
      final now = limit;
      if (now != null && now != 0 && (bytes - now).abs() < (1 << 20)) return;
    }
    if (bytes == limit) return;
    limit = bytes;
    unawaited(SystemChannels.skia
        .invokeMethod<void>('Skia.setResourceCacheMaxBytes', bytes)
        .catchError((Object e) => debugPrint('Graphics cache limit: $e')));
  }

  @override
  void didChangeMetrics() => _apply();

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Minimised or in the tray: nothing is drawn, so what was kept is let go of (setting the limit to 0 empties it),
    // and the window fills it again as it draws once it's back.
    final away = state == AppLifecycleState.hidden || state == AppLifecycleState.paused;
    if (away == _away) return;
    _away = away;
    _apply();
  }
}
