// A video sent in a chat: a dark box with a play button until it's tapped, then the video itself with simple controls
// (play and pause, a bar to skip along, sound on or off, full screen). Downloaded only when played.
import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:video_player/video_player.dart';

import '../api.dart';
import '../video_source.dart';
import 'theme.dart';

/// A video's width and height from its own header (MP4 and MOV), turned the way it's shown; null when it can't tell.
(int, int)? videoSizeOf(Uint8List bytes) {
  // Each track has a 'tkhd' box: its matrix (how it's turned) and its width and height (16.16 fixed point).
  final data = ByteData.sublistView(bytes);
  for (var i = 4; i + 4 <= bytes.length; i++) {
    if (bytes[i] != 0x74 || bytes[i + 1] != 0x6b || bytes[i + 2] != 0x68 || bytes[i + 3] != 0x64) continue; // tkhd
    final version = i + 4 < bytes.length ? bytes[i + 4] : 0;
    final matrix = i + 8 + (version == 1 ? 32 : 20) + 16;
    if (matrix + 44 > bytes.length) return null;
    final width = data.getUint32(matrix + 36) >> 16;
    final height = data.getUint32(matrix + 40) >> 16;
    if (width == 0 || height == 0) continue; // the sound's track
    final a = data.getInt32(matrix), b = data.getInt32(matrix + 4);
    return a == 0 && b != 0 ? (height, width) : (width, height);
  }
  return null;
}

class ChatVideo extends StatefulWidget {
  const ChatVideo(this.message, {super.key, required this.api});
  final ChatMessage message;
  final Api api;

  @override
  State<ChatVideo> createState() => _ChatVideoState();
}

class _ChatVideoState extends State<ChatVideo> {
  VideoPlayerController? player;
  bool loading = false;
  String? error;

  @override
  void didUpdateWidget(ChatVideo old) {
    super.didUpdateWidget(old);
    if (old.message.picture?.id != widget.message.picture?.id && player != null) {
      unawaited(player!.dispose());
      player = null;
    }
  }

  @override
  void dispose() {
    unawaited(player?.dispose());
    super.dispose();
  }

  Future<void> _play() async {
    final sent = widget.message.picture;
    if (sent == null || loading) return;
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final made = await videoController(sent.id, () => widget.api.picture(sent));
      if (made == null) throw 'That video is gone.';
      await made.initialize();
      if (!mounted) return unawaited(made.dispose());
      setState(() => player = made);
      await made.play();
    } catch (e) {
      if (mounted) setState(() => error = e is ApiException ? e.message : 'That video couldn’t be played here.');
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.message;
    final width = (m.outgoing?.width ?? m.picture?.width ?? 16).toDouble();
    final height = (m.outgoing?.height ?? m.picture?.height ?? 9).toDouble();
    final player = this.player;
    return LayoutBuilder(
      builder: (context, constraints) {
        final most = math.min(constraints.maxWidth, 360.0);
        final scale = math.min(most / width, 270 / height);
        final size = Size(math.max(width * scale, 160), math.max(height * scale, 90));
        return ClipRRect(
          borderRadius: BorderRadius.circular(9),
          child: SizedBox.fromSize(
            size: size,
            child: player != null
                ? _Playing(player, onFullScreen: () => _fullScreen(context, player))
                : _Cover(
                    sending: m.outgoing != null && m.picture == null,
                    loading: loading,
                    error: error,
                    onTap: m.picture == null ? null : _play,
                  ),
          ),
        );
      },
    );
  }
}

/// Before it plays: a play button (or why it can't).
class _Cover extends StatelessWidget {
  const _Cover({required this.sending, required this.loading, required this.error, required this.onTap});
  final bool sending;
  final bool loading;
  final String? error;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Material(
    color: Colors.black,
    child: InkWell(
      onTap: onTap,
      child: Stack(
        children: [
          Center(
            child: sending || loading
                ? const SizedBox.square(dimension: 30, child: CircularProgressIndicator(strokeWidth: 2.5))
                : Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(color: Colors.white.withValues(alpha: .15), shape: BoxShape.circle),
                    child: const Icon(Icons.play_arrow_rounded, size: 38, color: Colors.white),
                  ),
          ),
          Positioned(
            left: 10,
            right: 10,
            bottom: 8,
            child: Text(
              error ?? (sending ? 'Sending video…' : loading ? 'Loading…' : 'Video'),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: error != null ? danger : Colors.white70, fontSize: 12),
            ),
          ),
        ],
      ),
    ),
  );
}

/// The video playing, with its controls along the bottom.
class _Playing extends StatelessWidget {
  const _Playing(this.player, {this.onFullScreen, this.big = false});
  final VideoPlayerController player;
  final VoidCallback? onFullScreen;
  final bool big;

  static String _time(Duration d) {
    final s = d.inSeconds;
    return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: Colors.black,
    child: ValueListenableBuilder<VideoPlayerValue>(
      valueListenable: player,
      builder: (context, value, _) {
        final ended = value.duration > Duration.zero && value.position >= value.duration && !value.isPlaying;
        void toggle() {
          if (value.isPlaying) {
            unawaited(player.pause());
          } else {
            if (ended) unawaited(player.seekTo(Duration.zero));
            unawaited(player.play());
          }
        }

        return Stack(
          children: [
            Positioned.fill(
              child: GestureDetector(
                onTap: toggle,
                child: Center(
                  child: AspectRatio(
                    aspectRatio: value.aspectRatio > 0 ? value.aspectRatio : 16 / 9,
                    child: VideoPlayer(player),
                  ),
                ),
              ),
            ),
            if (!value.isPlaying)
              IgnorePointer(
                child: Center(
                  child: Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(color: Colors.black.withValues(alpha: .45), shape: BoxShape.circle),
                    child: Icon(ended ? Icons.replay_rounded : Icons.play_arrow_rounded, size: 34, color: Colors.white),
                  ),
                ),
              ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: Container(
                padding: EdgeInsets.fromLTRB(4, 10, 4, big ? 8 : 0),
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Colors.transparent, Colors.black87],
                  ),
                ),
                child: Row(
                  children: [
                    _ControlButton(
                      icon: value.isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
                      tooltip: value.isPlaying ? 'Pause' : 'Play',
                      onPressed: toggle,
                    ),
                    Expanded(
                      child: VideoProgressIndicator(
                        player,
                        allowScrubbing: true,
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        colors: VideoProgressColors(
                          playedColor: accent,
                          bufferedColor: Colors.white30,
                          backgroundColor: Colors.white12,
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.only(left: 6),
                      child: Text(
                        '${_time(value.position)} / ${_time(value.duration)}',
                        style: const TextStyle(color: Colors.white70, fontSize: 11),
                      ),
                    ),
                    _ControlButton(
                      icon: value.volume == 0 ? Icons.volume_off_rounded : Icons.volume_up_rounded,
                      tooltip: value.volume == 0 ? 'Sound on' : 'Sound off',
                      onPressed: () => unawaited(player.setVolume(value.volume == 0 ? 1 : 0)),
                    ),
                    if (onFullScreen != null)
                      _ControlButton(icon: Icons.fullscreen_rounded, tooltip: 'Bigger', onPressed: onFullScreen!),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    ),
  );
}

class _ControlButton extends StatelessWidget {
  const _ControlButton({required this.icon, required this.tooltip, required this.onPressed});
  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: tooltip,
    onPressed: onPressed,
    visualDensity: VisualDensity.compact,
    iconSize: 22,
    color: Colors.white,
    icon: Icon(icon),
  );
}

/// The same video, as big as fits, over everything. ✕ or tapping outside closes it (it keeps its place).
void _fullScreen(BuildContext context, VideoPlayerController player) {
  showAppDialog<void>(
    context: context,
    barrierColor: Colors.black.withValues(alpha: .92),
    builder: (context) => Stack(
      children: [
        Positioned.fill(child: GestureDetector(onTap: () => Navigator.pop(context))),
        Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: AspectRatio(
              aspectRatio: player.value.aspectRatio > 0 ? player.value.aspectRatio : 16 / 9,
              child: ClipRRect(borderRadius: BorderRadius.circular(10), child: _Playing(player, big: true)),
            ),
          ),
        ),
        Positioned(
          top: 12,
          right: 12,
          child: SafeArea(
            child: IconButton.filledTonal(
              tooltip: 'Close',
              onPressed: () => Navigator.pop(context),
              icon: const Icon(Icons.close),
            ),
          ),
        ),
      ],
    ),
  );
}
