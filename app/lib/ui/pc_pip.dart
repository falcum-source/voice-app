// Picture in picture on a computer (the Windows app): the stream you watch in a small window that stays above every
// other window, a game included, as the phones' picture in picture does. The app's own window becomes that small
// window (only moved, sized and kept on top: nothing that touches the see-through glass) and shows just the stream;
// leaving it puts the window back where and how it was. Drag it anywhere, resize it by its edges, double-click it or
// press the button to go back to the app. It ends by itself when the stream does.
import 'dart:async';

import 'package:livekit_client/livekit_client.dart' show AdaptiveStreamPixelDensity, VideoTrackRenderer, VideoViewFit;
import 'package:material_ui/material_ui.dart';
import 'package:window_manager/window_manager.dart';

import '../api.dart' show shownName;
import '../state.dart';
import '../voice.dart' show VoiceController;
import 'glass_window.dart';
import 'small_video.dart';
import 'snowfall.dart' show SnowShield;
import 'window_frame.dart' show hasCustomTitleBar;

class PcPip {
  PcPip._();

  static bool get available => hasCustomTitleBar;

  /// Whether the window is the small one now.
  static final on = ValueNotifier<bool>(false);

  static Rect? _before;
  static bool _maximized = false;
  static bool _busy = false;
  static bool _leaveAfterEnter = false;
  static String? _initialScreen;
  // Where and how big the small window last was, while the app runs.
  static Rect? _last;

  static const _usual = Size(480, 270);
  static const _smallest = Size(240, 135);
  static const _appSmallest = Size(380, 520); // as window_frame.dart sets it

  // The full-screen route restores the native window on disposal. Let it
  // finish before reading the normal bounds or resizing for picture in picture.
  static Future<void> fromFullScreen(BuildContext context, VoiceController voice, String? screenId) async {
    final route = ModalRoute.of(context);
    if (route == null || !route.isCurrent || !available || _busy) return;
    if (!await Navigator.maybePop(context) || route.isActive) return;
    await route.completed;
    if (!voice.connected || (screenId != null && !voice.isWatching(screenId))) return;
    await enter(screenId: screenId);
  }

  static Future<void> enter({String? screenId}) async {
    if (!available || on.value || _busy) return;
    _busy = true;
    _leaveAfterEnter = false;
    try {
      final shown = await windowManager.getBounds(); // the screen's corner when maximised
      _maximized = await windowManager.isMaximized();
      if (_maximized) {
        await windowManager.unmaximize();
        await Future<void>.delayed(const Duration(milliseconds: 200));
      }
      _before = await windowManager.getBounds();
      _initialScreen = screenId;
      on.value = true; // the stream alone first, so the app's pages are never laid out in the small window
      await windowManager.setMinimumSize(_smallest);
      final to = _last ??
          Rect.fromLTWH(shown.right - _usual.width - 24, shown.bottom - _usual.height - 72, _usual.width, _usual.height);
      await windowManager.setBounds(to);
      await windowManager.setAspectRatio(to.width / to.height);
      await windowManager.setAlwaysOnTop(true);
    } catch (e) {
      debugPrint('Picture in picture: $e');
      _leaveAfterEnter = true;
    } finally {
      _busy = false;
      if (_leaveAfterEnter) await leave();
    }
  }

  static Future<void> leave() async {
    if (!on.value) return;
    if (_busy) {
      // The stream may have ended while Windows was resizing the window.
      _leaveAfterEnter = true;
      return;
    }
    _busy = true;
    try {
      try {
        _last = await windowManager.getBounds();
      } catch (_) {}
      await windowManager.setAlwaysOnTop(false);
      await windowManager.setAspectRatio(0);
      await windowManager.setMinimumSize(_appSmallest);
      final before = _before;
      if (before != null) await windowManager.setBounds(before);
      if (_maximized) await windowManager.maximize();
    } catch (e) {
      debugPrint('Picture in picture: $e');
    } finally {
      on.value = false;
      _initialScreen = null;
      _busy = false;
      unawaited(reapplySeeThrough());
    }
  }
}

/// Around the whole app: while [PcPip.on], only the watched stream shows; the app's pages stay as they are under it.
class PcPipHost extends StatelessWidget {
  const PcPipHost(this.state, {super.key, required this.child});
  final AppState state;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!PcPip.available) return child;
    return ValueListenableBuilder<bool>(
      valueListenable: PcPip.on,
      child: child,
      builder: (context, on, child) => Stack(
        fit: StackFit.expand,
        children: [
          Offstage(offstage: on, child: TickerMode(enabled: !on, child: child!)),
          if (on) _PipView(state),
        ],
      ),
    );
  }
}

class _PipView extends StatefulWidget {
  const _PipView(this.state);
  final AppState state;

  @override
  State<_PipView> createState() => _PipViewState();
}

class _PipViewState extends State<_PipView> {
  String? _shown = PcPip._initialScreen;
  bool _over = false;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.state.voice,
    builder: (context, _) {
      final voice = widget.state.voice;
      final watched = voice.connected
          ? voice.screens.where((s) => !s.isYou && voice.isWatching(s.id)).toList()
          : const <Never>[];
      final selected = _shown;
      final waiting = selected != null && voice.connected && voice.isWatching(selected);
      if (watched.isEmpty && !waiting) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || (voice.connected && voice.screens.any((s) => !s.isYou && voice.isWatching(s.id)))) return;
          unawaited(PcPip.leave());
        });
        return const ColoredBox(color: Colors.black);
      }
      // Publication order can change when a participant changes codecs.
      // Keep that participant selected even while their new track is pending.
      final id = waiting ? selected : watched.first.id;
      _shown = id;
      final index = watched.indexWhere((s) => s.id == id);
      final screen = index < 0 ? null : watched[index];
      return MouseRegion(
        onEnter: (_) => setState(() => _over = true),
        onExit: (_) => setState(() => _over = false),
        child: ColoredBox(
          color: Colors.black,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (screen == null)
                const Center(child: CircularProgressIndicator(semanticsLabel: 'Waiting for screen share'))
              else SnowShield(
                child: IgnorePointer(
                  child: SmallVideo(
                    child: VideoTrackRenderer(
                      screen.track,
                      key: ObjectKey(screen.track),
                      fit: VideoViewFit.contain,
                      adaptiveStreamPixelDensity: AdaptiveStreamPixelDensity.auto,
                    ),
                  ),
                ),
              ),
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onPanStart: (_) => unawaited(windowManager.startDragging()),
                onDoubleTap: () => unawaited(PcPip.leave()),
              ),
              if (_over) ...[
                Positioned(
                  left: 8,
                  bottom: 8,
                  right: 8,
                  child: IgnorePointer(
                    child: Align(
                      alignment: Alignment.bottomLeft,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(4)),
                        child: Text(
                          screen == null ? 'Reconnecting…' : '${shownName(screen.name)}’s screen',
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: Colors.white,
                            decoration: TextDecoration.none,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                Positioned(
                  right: 6,
                  top: 6,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (watched.length > 1 || (screen == null && watched.isNotEmpty))
                        _PipButton(Icons.swap_horiz_rounded, 'Next stream',
                            () => setState(() => _shown = watched[(index + 1) % watched.length].id)),
                      _PipButton(Icons.open_in_full_rounded, 'Back to Destinova', () => unawaited(PcPip.leave())),
                      _PipButton(Icons.close_rounded, 'Stop watching', () => voice.stopWatching(id)),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      );
    },
  );
}

// No tooltips here: this sits above the app's pages, where there is nothing to show one in.
class _PipButton extends StatelessWidget {
  const _PipButton(this.icon, this.label, this.onTap);
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(left: 4),
    child: Semantics(
      button: true,
      label: label,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Container(
            width: 28,
            height: 28,
            decoration: const BoxDecoration(color: Colors.black54, shape: BoxShape.circle),
            child: Icon(icon, size: 16, color: Colors.white),
          ),
        ),
      ),
    ),
  );
}
