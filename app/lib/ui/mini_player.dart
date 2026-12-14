// The stream you watch, small and floating, while you look around elsewhere (other channels, chats, settings). Drag
// it anywhere; tap it to go back to the call; × stops watching.
import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:livekit_client/livekit_client.dart' show VideoTrackRenderer, VideoViewFit;
import 'package:material_ui/material_ui.dart';

import '../api.dart' show shownName;
import '../state.dart';
import 'snowfall.dart' show SnowShield;
import 'screen_share.dart' show LiveBadge, screensOnView;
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
  int _shown = 0; // which of the watched screens, when there are several
  // A drag works from where it started (the player and the pointer), not from the last frame's position: several
  // pointer moves can come in before the next frame, and adding each to that stale position made it lag behind.
  Offset _dragFrom = Offset.zero, _pointerFrom = Offset.zero;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([widget.state.voice, screensOnView]),
    builder: (context, _) {
      final voice = widget.state.voice;
      final watched = voice.connected && screensOnView.value == 0
          ? voice.screens.where((s) => !s.isYou && voice.isWatching(s.id)).toList()
          : const <Never>[];
      if (watched.isEmpty) return const SizedBox.shrink();
      final index = isPhone
          ? watched.indexWhere((s) => s.id == voice.preferredScreen)
          : _shown % watched.length;
      final screen = watched[index < 0 ? 0 : index];
      return LayoutBuilder(
        builder: (context, space) {
          final width = (isPhone || space.maxWidth < 600 ? 200.0 : 320.0).clamp(0.0, space.maxWidth - 16);
          final height = width * 9 / 16;
          final margin = MediaQuery.paddingOf(context) + const EdgeInsets.all(8);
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
                                  child: VideoTrackRenderer(screen.track, fit: VideoViewFit.contain),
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
                                        setState(() => _shown = (watched.indexOf(screen) + 1) % watched.length);
                                        voice.preferScreen(watched[_shown].id);
                                      },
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
