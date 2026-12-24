// The Windows app: how much the drawing keeps of what it drew before (Skia's cache on the graphics side: pictures,
// text, layers it may draw again). Flutter allows 12 copies of the whole window's size (about 100 MB at 1080p, 400 MB at
// 4K). Keep up to four windowfuls, capped at two 4K surfaces. This limits
// reusable textures only. Screen-share frame size and the visible surface are independent.
// The website keeps Skia's own limit; only a tab nobody sees lets go of it all ([GraphicsCache.siteAway]).
import 'dart:async';
import 'dart:math' as math;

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

  // While something on the screen blurs what's behind it ([LargeBlur]), the window is drawn in textures as big as
  // itself, which don't fit in that beside what the page keeps: they were thrown away and made again in every frame.
  // Room for twice as much meanwhile (Skia rounds their sides up, 1080 to 1536; it only takes what it really uses).
  static const _blurScreens = 8;
  static const _blurLeast = 48 << 20;
  static const _blurMost = 192 << 20;
  static int _blurs = 0;

  static void _blur(int more) {
    _blurs = math.max(0, _blurs + more);
    if (limit != null) _apply(); // (only once it was started: the Windows app)
  }

  /// Called once at start (Windows only).
  static void start() {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.windows) return;
    WidgetsBinding.instance.addObserver(_instance);
    _apply();
  }

  /// The website's tab has been out of view for a while, or is back. Out of view nothing is kept, as nothing is drawn;
  /// that goes with the next frame. In view it's Skia's own 256 MB, the limit it starts with: with the app's lower ones
  /// the search's blur was thrown away and drawn again in every frame as it opened.
  static void siteAway(bool away) => _send(away ? 0 : 256 << 20);

  static void _apply() {
    var bytes = 0;
    if (!_away) {
      final (screens, least, most) = _blurs > 0 ? (_blurScreens, _blurLeast, _blurMost) : (_screens, _least, _most);
      for (final view in WidgetsBinding.instance.platformDispatcher.views) {
        final size = view.physicalSize;
        bytes = (size.width * size.height * 4 * screens).round().clamp(bytes, most);
      }
      if (bytes < least) bytes = least;
      // Only a change of a megabyte or more is sent (the window is resized a pixel at a time).
      final now = limit;
      if (now != null && now != 0 && (bytes - now).abs() < (1 << 20)) return;
    }
    if (bytes == limit) return;
    limit = bytes;
    _send(bytes);
  }

  static void _send(int bytes) => unawaited(SystemChannels.skia
      .invokeMethod<void>('Skia.setResourceCacheMaxBytes', bytes)
      .catchError((Object e) => debugPrint('Graphics cache limit: $e')));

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

/// Around a BackdropFilter over the whole window or a good part of it (behind a dialog or a message's menu, the search,
/// a see-through card): while it's on the screen Skia may keep more ([GraphicsCache]).
class LargeBlur extends StatefulWidget {
  const LargeBlur({super.key, required this.child});
  final Widget child;

  @override
  State<LargeBlur> createState() => _LargeBlurState();
}

class _LargeBlurState extends State<LargeBlur> {
  @override
  void initState() {
    super.initState();
    GraphicsCache._blur(1);
  }

  @override
  void dispose() {
    GraphicsCache._blur(-1);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
