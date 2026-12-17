// The stream you watch, small and floating, while you look around elsewhere (other channels, chats, settings). Drag
// it anywhere; tap it to go back to the call; × stops watching. On a computer its top left corner resizes it (keeping
// the stream's shape; double-click the corner for the usual size), and the size is remembered.
import 'dart:async';

import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:livekit_client/livekit_client.dart' show AdaptiveStreamPixelDensity, VideoTrackRenderer, VideoViewFit;
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../api.dart' show shownName;
import '../state.dart';
import 'pc_pip.dart';
import 'snowfall.dart' show SnowShield;
import 'screen_share.dart' show LiveBadge, screensOnView, watchedVideo;
import '../audio_mode.dart' show isPhone;

class MiniPlayer extends StatefulWidget {
  const MiniPlayer(this.state, {super.key, required this.onOpen});
  final AppState state;

  /// Goes back to the call (the mini player sits above the pages, so it can't open one itself).
  final VoidCallback onOpen;

  @override
  State<MiniPlayer> createState() => _MiniPlayerState();
}

class _MiniPlayerState extends State<MiniPlayer> {
  // Where it is, from the bottom right corner (so it stays there when the window is resized). Kept while the app runs.
  static Offset _fromCorner = const Offset(16, 96);
  String? _shown; // Keep the selection when a replacement track changes the order.
  // A drag works from where it started (the player and the pointer), not from the last frame's position: several
  // pointer moves can come in before the next frame, and adding each to that stale position made it lag behind.
  Offset _dragFrom = Offset.zero, _pointerFrom = Offset.zero;
  // Its width when resized on a computer (null: the usual size). Saved on the device.
  static double? _width;
  static bool _loaded = false;
  static const _widthKey = 'miniPlayer.width';
  double _resizeFrom = 0;

  @override
  void initState() {
    super.initState();
    if (!_loaded && !isPhone) {
      _loaded = true;
      SharedPreferences.getInstance().then((prefs) {
        final saved = prefs.getDouble(_widthKey);
        if (saved != null && _width == null && mounted) setState(() => _width = saved);
      });
    }
  }

  static void _saveWidth() => SharedPreferences.getInstance().then(
    (prefs) => _width == null ? prefs.remove(_widthKey) : prefs.setDouble(_widthKey, _width!),
  );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([widget.state.voice, screensOnView, PcPip.on]),
    builder: (context, _) {
      final voice = widget.state.voice;
      final watched = voice.connected && screensOnView.value == 0
          ? voice.screens.where((s) => !s.isYou && voice.isWatching(s.id)).toList()
          : const <Never>[];
      if (watched.isEmpty || PcPip.on.value) return const SizedBox.shrink();
      final selected = isPhone ? voice.preferredScreen : _shown;
      final screen = watched.where((s) => s.id == selected).firstOrNull ?? watched.first;
      if (!isPhone && (selected == null || !voice.isWatching(selected))) _shown = screen.id;
      return LayoutBuilder(
        builder: (context, space) {
          final margin = MediaQuery.paddingOf(context) + const EdgeInsets.all(8);
          final usual = isPhone || space.maxWidth < 600 ? 200.0 : 320.0;
          // As big as the window allows (both ways), never smaller than the small size.
          final biggest = [
            space.maxWidth - margin.horizontal,
            (space.maxHeight - margin.vertical) * 16 / 9,
          ].reduce((a, b) => a < b ? a : b);
          const smallest = 200.0;
          final width = isPhone || _width == null
              ? usual.clamp(0.0, space.maxWidth - 16)
              : _width!.clamp(smallest, biggest < smallest ? smallest : biggest).toDouble();
          final height = width * 9 / 16;
          final maxRight = (space.maxWidth - width - margin.left).clamp(margin.right, double.infinity);
          final maxBottom = (space.maxHeight - height - margin.top).clamp(margin.bottom, double.infinity);
          final at = Offset(
            _fromCorner.dx.clamp(margin.right, maxRight),
            _fromCorner.dy.clamp(margin.bottom, maxBottom),
          );
          return Stack(
            children: [
              Positioned(
                right: at.dx,
                bottom: at.dy,
                width: width,
                height: height,
                // Its own layer: a chat scrolling under it (every frame) doesn't repaint it, and its video coming in
                // doesn't repaint the page under it.
                child: RepaintBoundary(
                  child: GestureDetector(
                    dragStartBehavior: DragStartBehavior.down, // from where the button went down, so it stays under it
                    onPanStart: (d) {
                      _dragFrom = at;
                      _pointerFrom = d.globalPosition;
                    },
                    onPanUpdate: (d) {
                      final moved = d.globalPosition - _pointerFrom;
                      setState(
                        () => _fromCorner = Offset(
                          (_dragFrom.dx - moved.dx).clamp(margin.right, maxRight),
                          (_dragFrom.dy - moved.dy).clamp(margin.bottom, maxBottom),
                        ),
                      );
                    },
                    onTap: widget.onOpen,
                    child: MouseRegion(
                      cursor: SystemMouseCursors.move,
                      child: Material(
                        color: Colors.black,
                        elevation: 12,
                        borderRadius: BorderRadius.circular(12),
                        clipBehavior: Clip.antiAlias,
                        child: Stack(
                          children: [
                            Positioned.fill(
                              child: SnowShield(
                                child: IgnorePointer(
                                  child: watchedVideo(VideoTrackRenderer(
                                    screen.track,
                                    key: ObjectKey(screen.track),
                                    fit: VideoViewFit.contain,
                                    // The phone preview is just 200 logical pixels wide.
                                    adaptiveStreamPixelDensity: isPhone
                                        ? AdaptiveStreamPixelDensity.fixed(MediaQuery.devicePixelRatioOf(context).clamp(1.0, 1.5))
                                        : AdaptiveStreamPixelDensity.auto,
                                  )),
                                ),
                              ),
                            ),
                            Positioned(
                              left: 8,
                              bottom: 8,
                              right: 8,
                              child: Row(
                                children: [
                                  const LiveBadge(small: true),
                                  const SizedBox(width: 6),
                                  Flexible(
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                      decoration: BoxDecoration(
                                        color: Colors.black54,
                                        borderRadius: BorderRadius.circular(4),
                                      ),
                                      child: Text(
                                        '${shownName(screen.name)}’s screen',
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w600,
                                          color: Colors.white,
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            if (!isPhone)
                              Positioned(
                                left: 0,
                                top: 0,
                                width: 28,
                                height: 28,
                                child: Tooltip(
                                  message: 'Drag to resize',
                                  waitDuration: const Duration(milliseconds: 600),
                                  child: MouseRegion(
                                    cursor: SystemMouseCursors.resizeUpLeftDownRight,
                                    child: GestureDetector(
                                      behavior: HitTestBehavior.opaque,
                                      dragStartBehavior: DragStartBehavior.down,
                                      onPanStart: (d) {
                                        _resizeFrom = width;
                                        _pointerFrom = d.globalPosition;
                                      },
                                      // It stays put at its bottom right, so pulling the top left corner up or left
                                      // makes it bigger. Whichever way moved more sets the size; the shape stays 16:9.
                                      onPanUpdate: (d) {
                                        final moved = d.globalPosition - _pointerFrom;
                                        final byX = _resizeFrom - moved.dx;
                                        final byY = _resizeFrom - moved.dy * 16 / 9;
                                        final next = (byX - _resizeFrom).abs() > (byY - _resizeFrom).abs() ? byX : byY;
                                        setState(
                                          () => _width = next
                                              .clamp(smallest, biggest < smallest ? smallest : biggest)
                                              .toDouble(),
                                        );
                                      },
                                      onPanEnd: (_) => _saveWidth(),
                                      onTap: () {}, // a click on the corner doesn't open the call
                                      onDoubleTap: () {
                                        setState(() => _width = null);
                                        _saveWidth();
                                      },
                                      child: Align(
                                        alignment: Alignment.topLeft,
                                        child: Container(
                                          margin: const EdgeInsets.all(4),
                                          padding: const EdgeInsets.all(2),
                                          decoration: BoxDecoration(
                                            color: Colors.black54,
                                            borderRadius: BorderRadius.circular(4),
                                          ),
                                          child: const RotatedBox(
                                            quarterTurns: 1,
                                            child: Icon(Icons.open_in_full_rounded, size: 12, color: Colors.white70),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            Positioned(
                              right: 4,
                              top: 4,
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (watched.length > 1)
                                    _Button(
                                      Icons.swap_horiz_rounded,
                                      'Next stream (${watched.length})',
                                      () {
                                        final next = watched[(watched.indexOf(screen) + 1) % watched.length].id;
                                        setState(() => _shown = next);
                                        voice.preferScreen(next);
                                      },
                                    ),
                                  if (PcPip.available)
                                    _Button(
                                      Icons.picture_in_picture_alt_rounded,
                                      'Picture in picture (stays above other windows)',
                                      () => unawaited(PcPip.enter(screenId: screen.id)),
                                    ),
                                  _Button(Icons.open_in_full_rounded, 'Back to the call', widget.onOpen),
                                  _Button(Icons.close_rounded, 'Stop watching', () => voice.stopWatching(screen.id)),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      );
    },
  );
}

class _Button extends StatelessWidget {
  const _Button(this.icon, this.tooltip, this.onPressed);
  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(left: 4),
    child: IconButton(
      tooltip: tooltip,
      visualDensity: VisualDensity.compact,
      iconSize: 16,
      style: IconButton.styleFrom(backgroundColor: Colors.black54, minimumSize: const Size(28, 28)),
      icon: Icon(icon, color: Colors.white),
      onPressed: onPressed,
    ),
  );
}
