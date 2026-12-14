// A video sent in a chat: its own player, not in a message bubble. Its first frame (from the server; a dark card for
// an encrypted one) with a play button until it's tapped,
// then the video with a floating bar of controls (play and pause, a bar to skip along, sound on or off and how loud
// (a slider beside the sound button, shown while the pointer is on it), full screen)
// that fades while it plays. Loaded only when played, and then as it plays (streamed from a link the server signs); an
// encrypted one, or one from a server from before, is downloaded whole first. It keeps playing while new messages come in.
import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player/video_player.dart';

import '../api.dart';
import '../pictures.dart';
import '../video_source.dart';
import 'media_download.dart';
import 'motion.dart';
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
  const ChatVideo(ChatMessage this.message, {super.key, required this.api, this.tile}) : video = null;

  /// A video sent outside a message (with a ticket or its reply).
  const ChatVideo.sent(ChatPicture this.video, {super.key, required this.api, this.tile}) : message = null;
  final ChatMessage? message;
  final ChatPicture? video;
  final Api api;

  /// The sent video (null while a message's is still being sent).
  ChatPicture? get sent => message?.picture ?? video;

  /// In an album: the tile it fills, instead of its own shape.
  final Size? tile;

  @override
  State<ChatVideo> createState() => _ChatVideoState();
}

class _ChatVideoState extends State<ChatVideo> with AutomaticKeepAliveClientMixin {
  VideoPlayerController? player;
  bool loading = false;
  String? error;

  // Kept while it plays, so scrolling it out of sight doesn't stop it. A paused or finished one scrolled out of
  // sight is let go (its player with it): each player holds a decoder and its frames, tens of MB.
  @override
  bool get wantKeepAlive => player?.value.isPlaying ?? false;
  bool _wasPlaying = false;

  void _playingChanged() {
    final playing = player?.value.isPlaying ?? false;
    if (playing == _wasPlaying) return;
    _wasPlaying = playing;
    updateKeepAlive();
  }

  @override
  void didUpdateWidget(ChatVideo old) {
    super.didUpdateWidget(old);
    // Only a different video drops the player: the same one sent (its stand-in swapped for the sent copy) goes on.
    final was = old.sent?.id, now = widget.sent?.id;
    if (was != null && now != null && was != now && player != null) {
      player!.removeListener(_playingChanged);
      unawaited(player!.dispose());
      player = null;
      updateKeepAlive();
    }
  }

  @override
  void dispose() {
    unawaited(player?.dispose());
    super.dispose();
  }

  Future<void> _play() async {
    final sent = widget.sent;
    if (sent == null || loading) return;
    setState(() {
      loading = true;
      error = null;
    });
    try {
      VideoPlayerController? made;
      if (sent.enc == null && !await hasKeptVideo(sent.id)) {
        final link = await widget.api.videoLink(sent.id);
        if (link != null) {
          final streaming = VideoPlayerController.networkUrl(Uri.parse(link));
          try {
            await streaming.initialize();
            made = streaming;
          } catch (_) {
            unawaited(streaming.dispose()); // this player can't stream it: downloaded whole instead
          }
        }
      }
      if (made == null) {
        made = await videoController(sent.id, () => widget.api.picture(sent));
        if (made == null) throw 'That video is gone.';
        await made.initialize();
      }
      if (!mounted) return unawaited(made.dispose());
      await made.setVolume(await _VideoVolume.load());
      // Gone while the volume was set: its player isn't kept anywhere, so it's let go here.
      if (!mounted) return unawaited(made.dispose());
      setState(() => player = made);
      made.addListener(_playingChanged);
      await made.play();
      _playingChanged();
    } catch (e) {
      if (mounted) setState(() => error = e is ApiException ? e.message : 'That video couldn’t be played here.');
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  /// Saves this video (from its full view; in the chat, holding it does).
  Future<void> _save(BuildContext context) async {
    final sent = widget.sent;
    if (sent != null) await downloadMedia(context, widget.api, [sent]);
  }

  /// The video's first frame, loading (kept with the other pictures, so scrolling back doesn't load it again).
  Future<Uint8List?>? _posterOf(ChatPicture? sent) {
    final poster = sent?.posterPicture;
    return poster == null ? null : Pictures.instance.load(widget.api, poster);
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final outgoing = widget.message?.outgoing, sent = widget.sent;
    final width = (outgoing?.width ?? sent?.width ?? 16).toDouble();
    final height = (outgoing?.height ?? sent?.height ?? 9).toDouble();
    final player = this.player;
    return LayoutBuilder(
      builder: (context, constraints) {
        final most = math.min(constraints.maxWidth, 400.0);
        final scale = math.min(most / width, 300 / height);
        final size = widget.tile ?? Size(math.max(width * scale, 200), math.max(height * scale, 120));
        return Container(
          width: size.width,
          height: size.height,
          foregroundDecoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: Colors.white.withValues(alpha: .1)),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(14),
            child: player != null
                ? _Playing(player, onFullScreen: () => _fullScreen(context, player, save: _save))
                : _Cover(
                    poster: _posterOf(sent),
                    sending: outgoing != null && sent == null,
                    loading: loading,
                    error: error,
                    onTap: sent == null ? null : _play,
                  ),
          ),
        );
      },
    );
  }
}

/// Before it plays: its first frame with a play button (or why it can't).
class _Cover extends StatelessWidget {
  const _Cover({
    required this.poster,
    required this.sending,
    required this.loading,
    required this.error,
    required this.onTap,
  });
  final Future<Uint8List?>? poster;
  final bool sending;
  final bool loading;
  final String? error;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Material(
    color: Colors.transparent,
    child: Ink(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color.alphaBlend(accent.withValues(alpha: .14), const Color(0xFF15171B)), const Color(0xFF0B0C0E)],
        ),
      ),
      child: InkWell(
        onTap: onTap,
        child: Stack(
          children: [
            if (poster != null)
              Positioned.fill(
                child: FutureBuilder<Uint8List?>(
                  future: poster,
                  builder: (context, got) {
                    final bytes = got.data;
                    if (bytes == null) return const SizedBox.shrink();
                    // At most 640 pixels across: small enough to decode as it is.
                    return Stack(
                      fit: StackFit.expand,
                      children: [
                        Image.memory(
                          bytes,
                          fit: BoxFit.cover,
                          gaplessPlayback: true,
                          errorBuilder: (_, _, _) => const SizedBox.shrink(),
                        ),
                        // A little darker, so the play button and label stand out on a bright frame.
                        ColoredBox(color: Colors.black.withValues(alpha: .18)),
                      ],
                    );
                  },
                ),
              ),
            Center(
              child: sending || loading
                  ? SizedBox.square(dimension: 34, child: CircularProgressIndicator(strokeWidth: 2.5, color: accent))
                  : Container(
                      width: 58,
                      height: 58,
                      decoration: BoxDecoration(
                        color: accent,
                        shape: BoxShape.circle,
                        boxShadow: [BoxShadow(color: accent.withValues(alpha: .35), blurRadius: 18)],
                      ),
                      child: Icon(Icons.play_arrow_rounded, size: 36, color: accentInk),
                    ),
            ),
            Positioned(
              left: 10,
              bottom: 9,
              right: 10,
              child: Row(
                children: [
                  _Chip(
                    icon: error != null ? Icons.error_outline_rounded : Icons.movie_outlined,
                    color: error != null ? danger : Colors.white,
                    text:
                        error ??
                        (sending
                            ? 'Sending video…'
                            : loading
                            ? 'Loading…'
                            : 'Video'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

/// A small dark label on the video.
class _Chip extends StatelessWidget {
  const _Chip({required this.icon, required this.text, this.color = Colors.white});
  final IconData icon;
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) => Flexible(
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(color: Colors.black.withValues(alpha: .5), borderRadius: BorderRadius.circular(20)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: color),
          const SizedBox(width: 5),
          Flexible(
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: color.withValues(alpha: .9), fontSize: 12, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    ),
  );
}

/// The video playing, with a floating bar of controls along the bottom that fades out a moment after it starts.
class _Playing extends StatefulWidget {
  const _Playing(this.player, {this.onFullScreen, this.big = false});
  final VideoPlayerController player;
  final VoidCallback? onFullScreen;
  final bool big;

  @override
  State<_Playing> createState() => _PlayingState();
}

class _PlayingState extends State<_Playing> {
  bool controls = true;
  bool hovering = false;
  bool volumeOpen = false; // the volume slider is out: on a small video the time makes room for it
  Timer? hide;

  VideoPlayerController get player => widget.player;

  static String _time(Duration d) {
    final s = d.inSeconds;
    return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
  }

  @override
  void initState() {
    super.initState();
    _wake();
  }

  @override
  void dispose() {
    hide?.cancel();
    super.dispose();
  }

  /// Shows the controls, and hides them again after a moment if it's playing and the pointer isn't on it.
  void _wake() {
    hide?.cancel();
    if (!controls) setState(() => controls = true);
    hide = Timer(const Duration(milliseconds: 2500), () {
      if (mounted && player.value.isPlaying && !hovering) setState(() => controls = false);
    });
  }

  bool get _ended {
    final v = player.value;
    return v.duration > Duration.zero && v.position >= v.duration && !v.isPlaying;
  }

  void _toggle() {
    if (player.value.isPlaying) {
      unawaited(player.pause());
    } else {
      if (_ended) unawaited(player.seekTo(Duration.zero));
      unawaited(player.play());
    }
    _wake();
  }

  @override
  Widget build(BuildContext context) => MouseRegion(
    onEnter: (_) {
      hovering = true;
      _wake();
    },
    onHover: (_) => _wake(),
    onExit: (_) {
      hovering = false;
      _wake();
    },
    child: ColoredBox(
      color: Colors.black,
      child: ValueListenableBuilder<VideoPlayerValue>(
        valueListenable: player,
        builder: (context, value, _) {
          final shown = controls || !value.isPlaying;
          return Stack(
            children: [
              Positioned.fill(
                child: GestureDetector(
                  onTap: _toggle,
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
                      width: 54,
                      height: 54,
                      decoration: BoxDecoration(
                        color: accent,
                        shape: BoxShape.circle,
                        boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: .4), blurRadius: 14)],
                      ),
                      child: Icon(_ended ? Icons.replay_rounded : Icons.play_arrow_rounded, size: 32, color: accentInk),
                    ),
                  ),
                ),
              Positioned(
                left: 6,
                right: 6,
                bottom: widget.big ? 10 : 6,
                child: IgnorePointer(
                  ignoring: !shown,
                  child: AnimatedOpacity(
                    opacity: shown ? 1 : 0,
                    duration: Motion.time(context, 220),
                    curve: Motion.enter,
                    child: Container(
                      height: 38,
                      padding: const EdgeInsets.symmetric(horizontal: 2),
                      decoration: BoxDecoration(
                        color: const Color(0xFF111215).withValues(alpha: .78),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: Colors.white.withValues(alpha: .08)),
                      ),
                      child: LayoutBuilder(
                        builder: (context, bar) => Row(
                          children: [
                            _ControlButton(
                              icon: value.isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
                              tooltip: value.isPlaying ? 'Pause' : 'Play',
                              onPressed: _toggle,
                            ),
                            Expanded(child: _Scrubber(player, value, onUsed: _wake)),
                            if (!volumeOpen || bar.maxWidth >= 300)
                              Padding(
                                padding: const EdgeInsets.only(left: 8, right: 2),
                                child: Text(
                                  '${_time(value.position)} / ${_time(value.duration)}',
                                  style: const TextStyle(color: Colors.white70, fontSize: 11),
                                ),
                              ),
                            _Volume(
                              player,
                              value,
                              onUsed: _wake,
                              onOpen: (open) => setState(() => volumeOpen = open),
                            ),
                            if (widget.onFullScreen != null)
                              _ControlButton(
                                icon: Icons.fullscreen_rounded,
                                tooltip: 'Bigger',
                                onPressed: widget.onFullScreen!,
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
      ),
    ),
  );
}

/// How loud videos play, kept on the device so the next video starts the same (1 is full).
class _VideoVolume {
  static const _key = 'videoVolume';
  static double? _level;

  /// The level last set (never 0: a muted video's next one still has sound).
  static Future<double> load() async {
    if (_level != null) return _level!;
    try {
      _level = ((await SharedPreferences.getInstance()).getDouble(_key) ?? 1).clamp(.05, 1.0);
    } catch (_) {
      _level = 1;
    }
    return _level!;
  }

  static void save(double level) {
    if (level <= 0) return;
    _level = level;
    unawaited(SharedPreferences.getInstance().then((p) => p.setDouble(_key, level)).catchError((_) => false));
  }
}

/// The sound button (sound off or back on) and, while the pointer is on it, a slider for how loud.
class _Volume extends StatefulWidget {
  const _Volume(this.player, this.value, {required this.onUsed, required this.onOpen});
  final VideoPlayerController player;
  final VideoPlayerValue value;
  final VoidCallback onUsed;
  final ValueChanged<bool> onOpen;

  @override
  State<_Volume> createState() => _VolumeState();
}

class _VolumeState extends State<_Volume> {
  bool open = false;
  double? before; // the level to go back to when the sound is turned back on

  void _show(bool show) {
    setState(() => open = show);
    widget.onOpen(show);
  }

  void _set(double level) {
    unawaited(widget.player.setVolume(level));
    _VideoVolume.save(level);
    widget.onUsed();
  }

  @override
  Widget build(BuildContext context) {
    final volume = widget.value.volume;
    return MouseRegion(
      onEnter: (_) => _show(true),
      onExit: (_) => _show(false),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          AnimatedContainer(
            duration: Motion.time(context, 160),
            curve: Motion.enter,
            width: open ? 72 : 0,
            child: open
                ? SliderTheme(
                    data: SliderTheme.of(context).copyWith(
                      trackHeight: 3,
                      thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
                      overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
                      activeTrackColor: accent,
                      thumbColor: accent,
                      inactiveTrackColor: Colors.white.withValues(alpha: .2),
                    ),
                    child: DragsItself(child: Slider(value: volume.clamp(0.0, 1.0), onChanged: _set)),
                  )
                : null,
          ),
          _ControlButton(
            icon: volume == 0
                ? Icons.volume_off_rounded
                : volume < .5
                ? Icons.volume_down_rounded
                : Icons.volume_up_rounded,
            tooltip: volume == 0 ? 'Sound on' : 'Sound off',
            onPressed: () {
              if (volume == 0) {
                _set(before ?? _VideoVolume._level ?? 1);
              } else {
                before = volume;
                unawaited(widget.player.setVolume(0));
                widget.onUsed();
              }
            },
          ),
        ],
      ),
    );
  }
}

/// The bar to skip along: a thin rounded track in the accent with a knob; tap or drag it.
class _Scrubber extends StatelessWidget {
  const _Scrubber(this.player, this.value, {required this.onUsed});
  final VideoPlayerController player;
  final VideoPlayerValue value;
  final VoidCallback onUsed;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final total = value.duration.inMilliseconds;
      final played = total == 0 ? 0.0 : (value.position.inMilliseconds / total).clamp(0.0, 1.0);
      final buffered = total == 0 || value.buffered.isEmpty
          ? 0.0
          : (value.buffered.last.end.inMilliseconds / total).clamp(0.0, 1.0);
      void seek(double x) {
        if (total == 0) return;
        final at = (x / constraints.maxWidth).clamp(0.0, 1.0);
        unawaited(player.seekTo(Duration(milliseconds: (total * at).round())));
        onUsed();
      }

      return DragsItself(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (d) => seek(d.localPosition.dx),
          onHorizontalDragUpdate: (d) => seek(d.localPosition.dx),
          child: SizedBox(
            height: 38,
            child: Stack(
              alignment: Alignment.centerLeft,
              children: [
                _track(1, Colors.white.withValues(alpha: .14)),
                _track(buffered, Colors.white.withValues(alpha: .28)),
                _track(played, accent),
                Positioned(
                  left: (constraints.maxWidth * played - 6).clamp(0.0, math.max(0.0, constraints.maxWidth - 12)),
                  child: Container(
                    width: 12,
                    height: 12,
                    decoration: BoxDecoration(
                      color: accent,
                      shape: BoxShape.circle,
                      border: Border.all(color: Colors.black26),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );

  static Widget _track(double part, Color color) => FractionallySizedBox(
    widthFactor: part,
    child: Container(
      height: 4,
      decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(2)),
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
    padding: EdgeInsets.zero,
    constraints: const BoxConstraints.tightFor(width: 34, height: 34),
    iconSize: 21,
    color: Colors.white,
    icon: MotionIcon(icon),
  );
}

/// The same video, as big as fits, over everything. ✕ or tapping outside closes it (it keeps its place); the download
/// button (or right-clicking it, or pressing and holding on a phone) saves it.
void _fullScreen(
  BuildContext context,
  VideoPlayerController player, {
  required Future<void> Function(BuildContext) save,
}) {
  Future<void> menu(BuildContext context, Offset at) async {
    final overlay = Overlay.of(context).context.findRenderObject()! as RenderBox;
    final picked = await showMenu<String>(
      context: context,
      position: RelativeRect.fromRect(at & const Size(1, 1), Offset.zero & overlay.size),
      items: [
        PopupMenuItem<String>(
          value: 'save',
          child: Row(
            children: [
              const Icon(Icons.download_rounded, size: 20),
              const SizedBox(width: 12),
              Text('$saveMediaLabel video'),
            ],
          ),
        ),
      ],
    );
    if (picked == 'save' && context.mounted) await save(context);
  }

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
              child: GestureDetector(
                onSecondaryTapUp: (d) => menu(context, d.globalPosition),
                onLongPressStart: (d) => menu(context, d.globalPosition),
                child: ClipRRect(borderRadius: BorderRadius.circular(14), child: _Playing(player, big: true)),
              ),
            ),
          ),
        ),
        Positioned(
          top: 12,
          right: 12,
          child: SafeArea(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 8,
              children: [
                IconButton.filledTonal(
                  tooltip: saveMediaLabel,
                  onPressed: () => save(context),
                  icon: const Icon(Icons.download_rounded),
                ),
                IconButton.filledTonal(
                  tooltip: 'Close',
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
          ),
        ),
      ],
    ),
  );
}
