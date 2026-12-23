// A video sent in a chat: its own player, not in a message bubble. Its first frame (from the server; a dark card for
// an encrypted one) with a play button until it's tapped,
// then the video with a floating bar of controls (play and pause, a bar to skip along, sound on or off and how loud
// (a slider beside the sound button, shown while the pointer is on it), full screen)
// that fades while it plays. Loaded only when played, and then as it plays (streamed from a link the server signs); an
// encrypted one, or one from a server from before, is downloaded whole first. It keeps playing while new messages come in.
import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/services.dart' show MethodChannel;
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player/video_player.dart';

import '../api.dart';
import '../audio_mode.dart' show isPhone;
import '../desktop.dart';
import '../memory_trim.dart';
import '../pictures.dart';
import '../video_source.dart';
import 'media_download.dart';
import 'chat_preview.dart';
import 'theme.dart';
import 'window_active.dart' show windowShown;

bool get _androidPlayback => isPhone && defaultTargetPlatform == TargetPlatform.android;

/// Where the movie's own details (its 'moov' box) are in an MP4 or MOV.
(int, int) _movieBox(Uint8List bytes, ByteData data) {
  // Skip the encoded media, which may be hundreds of MB before the movie
  // metadata. Retain the original scan for unusual or incomplete containers.
  var start = 4, end = bytes.length;
  for (var at = 0; at + 8 <= bytes.length;) {
    var length = data.getUint32(at);
    final type = data.getUint32(at + 4);
    var header = 8;
    if (length == 1) {
      if (at + 16 > bytes.length || data.getUint32(at + 8) != 0) break;
      length = data.getUint32(at + 12);
      header = 16;
    } else if (length == 0) {
      length = bytes.length - at;
    }
    if (length < header || at + length > bytes.length) break;
    if (type == 0x6d6f6f76) {
      // moov
      start = at + header;
      end = at + length;
      break;
    }
    if (type == 0x6d646174) start = at + length; // mdat
    at += length;
  }
  return (start, end);
}

/// [videoSizeOf] for a video that isn't in memory: [read] gives part of its [length] bytes, and only its header is
/// asked for.
Future<(int, int)?> videoSizeIn(int length, Future<Uint8List> Function(int from, int to) read) async {
  final header = await _headerOf(length, read);
  return header == null ? null : videoSizeOf(header);
}

/// [videoLengthOf] for a video that isn't in memory, as [videoSizeIn].
Future<Duration?> videoLengthIn(int length, Future<Uint8List> Function(int from, int to) read) async {
  final header = await _headerOf(length, read);
  return header == null ? null : videoLengthOf(header);
}

/// The part of an MP4 or MOV that [_movieBox] finds, as a video of its own: its first bytes say what it is.
Future<Uint8List?> _headerOf(int length, Future<Uint8List> Function(int from, int to) read) async {
  const most = 32 << 20;
  if (length < 12) return null;
  final head = await read(0, 12);
  final type = videoTypeOf(head);
  if (type == null || type == 'video/webm') return null;
  Uint8List after(Uint8List rest) => Uint8List(12 + rest.length)
    ..setAll(0, head)
    ..setAll(12, rest)
    ..buffer.asByteData().setUint32(0, 12);
  var start = 0; // of what's left once the encoded media has gone by
  for (var at = 0; at + 8 <= length;) {
    final box = ByteData.sublistView(await read(at, math.min(at + 16, length)));
    final kind = box.getUint32(4);
    var size = box.getUint32(0), header = 8;
    if (size == 1) {
      if (box.lengthInBytes < 16 || box.getUint32(8) != 0) break;
      size = box.getUint32(12);
      header = 16;
    } else if (size == 0) {
      size = length - at;
    }
    if (size < header || at + size > length) break;
    if (kind == 0x6d6f6f76) {
      // moov
      return size > most ? null : after(await read(at, at + size));
    }
    if (kind == 0x6d646174) start = at + size; // mdat
    at += size;
  }
  // An unusual or incomplete one: looked through, as when it's in memory.
  if (length - start > most) return null;
  final rest = await read(start, length);
  return start == 0 ? rest : after(rest);
}

/// How long a video is, from its own header (MP4 and MOV); null when it can't tell.
Duration? videoLengthOf(Uint8List bytes) {
  final type = videoTypeOf(bytes);
  if (type == null || type == 'video/webm') return null;
  final data = ByteData.sublistView(bytes);
  final (start, end) = _movieBox(bytes, data);
  for (var i = start; i + 32 <= end; i++) {
    if (data.getUint32(i) != 0x6d766864) continue; // mvhd: its clock (ticks a second), then its length in ticks
    final long = bytes[i + 4] == 1;
    final clock = data.getUint32(i + (long ? 24 : 16));
    if (long && i + 36 > end) return null;
    final ticks = long ? data.getUint32(i + 28) * 0x100000000 + data.getUint32(i + 32) : data.getUint32(i + 20);
    if (clock == 0 || ticks == 0 || ticks == 0xffffffff) return null;
    return Duration(milliseconds: ticks * 1000 ~/ clock);
  }
  return null;
}

/// A video's width and height from its own header (MP4 and MOV), turned the way it's shown; null when it can't tell.
(int, int)? videoSizeOf(Uint8List bytes) {
  // Each track has a 'tkhd' box: its matrix (how it's turned) and its width and height (16.16 fixed point).
  final data = ByteData.sublistView(bytes);
  if (videoTypeOf(bytes) == 'video/webm') return null;
  final (start, end) = _movieBox(bytes, data);
  for (var i = start; i + 4 <= end; i++) {
    if (bytes[i] != 0x74 || bytes[i + 1] != 0x6b || bytes[i + 2] != 0x68 || bytes[i + 3] != 0x64) continue; // tkhd
    final version = i + 4 < bytes.length ? bytes[i + 4] : 0;
    final matrix = i + 8 + (version == 1 ? 32 : 20) + 16;
    if (matrix + 44 > end) return null;
    final width = data.getUint32(matrix + 36) >> 16;
    final height = data.getUint32(matrix + 40) >> 16;
    if (width == 0 || height == 0) continue; // the sound's track
    final a = data.getInt32(matrix), b = data.getInt32(matrix + 4);
    return a == 0 && b != 0 ? (height, width) : (width, height);
  }
  return null;
}

/// A player for video [id], ready to play: streamed from its [link] or, where that doesn't work (and for a video
/// without one), played from its whole bytes ([load]). Null when it's gone, or no longer [wanted].
Future<VideoPlayerController?> readyVideo(
  String id, {
  required bool Function() wanted,
  required Future<Uint8List?> Function() load,
  SealedVideo? sealed,
  Future<String?> Function()? link,
  VoidCallback? starting,
  void Function(double?)? progress,
}) async {
  VideoPlayerController? made;
  var ready = false;
  try {
    if (link != null && !await hasKeptVideo(id)) {
      if (!wanted()) return null;
      try {
        final url = await link();
        if (!wanted()) return null;
        if (url != null && downloadsBeforePlaying) {
          starting?.call();
          made = await downloadedVideo(
            id,
            url,
            progress: (done) {
              if (wanted()) progress?.call(done);
            },
          );
          if (!wanted()) return null;
          await made?.initialize();
        } else if (url != null) {
          made = VideoPlayerController.networkUrl(Uri.parse(url));
          await made.initialize().timeout(const Duration(seconds: 15));
        }
      } catch (_) {
        // A stream link or decoder can fail while a local copy still works.
        unawaited(made?.dispose());
        made = null;
      }
    }
    if (!wanted()) return null;
    if (made == null) {
      made = await videoController(id, load, sealed: sealed);
      if (made == null || !wanted()) return null;
      await made.initialize();
    }
    ready = wanted();
    return ready ? made : null;
  } finally {
    if (!ready) unawaited(made?.dispose());
  }
}

class ChatVideo extends StatefulWidget {
  const ChatVideo(ChatMessage this.message, {super.key, required this.api, this.tile}) : video = null;

  /// A video sent outside a message (with a ticket or its reply).
  const ChatVideo.sent(ChatPicture this.video, {super.key, required this.api, this.tile}) : message = null;
  final ChatMessage? message;
  final ChatPicture? video;
  final Api api;

  /// The sent video (null while a message's is still being sent).
  ChatPicture? get sent => message?.outgoing == null ? message?.picture ?? video : null;

  /// In an album: the tile it fills, instead of its own shape.
  final Size? tile;

  @override
  State<ChatVideo> createState() => _ChatVideoState();
}

class _ChatVideoState extends State<ChatVideo> with AutomaticKeepAliveClientMixin {
  VideoPlayerController? player;
  bool loading = false;

  /// While a video is downloaded before it plays (Windows): how far it is (0 to 1; null when the size isn't known).
  final _progress = ValueNotifier<double?>(null);
  String? error;

  // Kept while it plays, so scrolling it out of sight doesn't stop it. A paused or finished one scrolled out of
  // sight is let go (its player with it): each player holds a decoder and its frames, tens of MB.
  @override
  bool get wantKeepAlive => _expanded || _wasPlaying || _releaseDelay != null;
  Timer? _releaseDelay;
  bool _wasPlaying = false;
  bool _pausedInForeground = false;
  Duration _resumeAt = Duration.zero;

  // Preserve videos paused automatically by the OS. The plugin may restart
  // them on resume. A manually paused player can return to its poster.
  void _trimPlayer() {
    final value = player?.value;
    if (!mounted || value == null || loading || _expanded || value.isPlaying || value.isBuffering) return;
    if (!_pausedInForeground && !value.isCompleted) return;
    _resumeAt = value.isCompleted ? Duration.zero : value.position;
    setState(_release);
    updateKeepAlive();
  }

  void _playingChanged() {
    final value = player?.value;
    final playing = value != null && (value.isPlaying || value.isBuffering);
    if (playing == _wasPlaying) return;
    _wasPlaying = playing;
    _releaseDelay?.cancel();
    _releaseDelay = null;
    // Android can report paused just before buffering. Keep the decoder through that transition.
    if (!playing && _androidPlayback) {
      _releaseDelay = Timer(const Duration(milliseconds: 600), () {
        _releaseDelay = null;
        if (mounted) updateKeepAlive();
      });
    }
    _pausedInForeground = !playing && WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    updateKeepAlive();
  }

  int _request = 0;
  bool _expanded = false;

  void _release() {
    _releaseDelay?.cancel();
    _releaseDelay = null;
    _request++;
    final old = player;
    player = null;
    if (old != null) MemoryTrim.trimRequests.removeListener(_trimPlayer);
    old?.removeListener(_playingChanged);
    unawaited(old?.dispose());
    _wasPlaying = false;
    _pausedInForeground = false;
  }

  // An encrypted video can't stream: it's downloaded whole before it plays. So one that stays in sight a moment is
  // downloaded ahead (up to [_aheadBytes]; bigger ones wait for a tap), and plays at once when it's tapped.
  // The download, decryption workspace and plaintext can coexist. Keep
  // automatic Windows downloads small. Tapping still plays any size.
  static int get _aheadBytes => (Desktop.available ? 12 : isPhone ? 24 : 60) << 20;
  Timer? _aheadTimer;

  void _downloadAhead() {
    _aheadTimer?.cancel();
    final sent = widget.sent, api = widget.api;
    if (sent == null || sent.enc == null) return;
    final session = api.token;
    _aheadTimer = Timer(const Duration(milliseconds: 800), () async {
      bool wanted() =>
          mounted && widget.sent?.id == sent.id && widget.api == api && api.token == session &&
          !loading && player == null && windowShown.value && !MemoryTrim.constrained;
      if (!wanted() || await hasKeptVideo(sent.id) || !wanted()) return;
      final bytes = await api.videoBytes(sent.id);
      if (bytes == null || bytes <= 0 || bytes > _aheadBytes || !wanted()) return;
      prefetchVideo(sent.id, () => api.picture(sent), sealed: api.sealedVideo(sent), stillWanted: wanted);
    });
  }

  @override
  void initState() {
    super.initState();
    _downloadAhead();
  }

  @override
  void didUpdateWidget(ChatVideo old) {
    super.didUpdateWidget(old);
    if (old.sent?.id != widget.sent?.id || old.api != widget.api) {
      _downloadAhead();
      _release();
      _resumeAt = Duration.zero;
      loading = false;
      error = null;
      updateKeepAlive();
    }
  }

  @override
  void dispose() {
    _aheadTimer?.cancel();
    _release();
    _progress.dispose();
    super.dispose();
  }

  Future<void> _play() async {
    final sent = widget.sent;
    if (sent == null || loading) return;
    final api = widget.api;
    final request = ++_request;
    bool current() => mounted && request == _request;
    setState(() {
      loading = true;
      error = null;
    });
    VideoPlayerController? made;
    final volume = VideoVolume.load();
    try {
      made = await readyVideo(
        sent.id,
        wanted: current,
        link: sent.enc == null ? () => api.videoLink(sent.id) : null,
        load: () => api.picture(sent),
        sealed: api.sealedVideo(sent),
        starting: () => _progress.value = null,
        progress: (done) => _progress.value = done,
      );
      if (!current()) return;
      if (made == null) throw ApiException(404, 'That video is gone.');
      await made.setVolume(await volume);
      if (!current()) return;
      if (_resumeAt > Duration.zero && _resumeAt < made.value.duration) {
        try {
          await made.seekTo(_resumeAt);
        } catch (_) {
          // A non-seekable source still plays from its beginning.
        }
        if (!current()) return;
      }
      _resumeAt = Duration.zero;
      final ready = made;
      made = null; // ownership moves to the mounted player
      setState(() => player = ready);
      ready.addListener(_playingChanged);
      MemoryTrim.trimRequests.addListener(_trimPlayer);
      await ready.play();
      if (current()) _playingChanged();
    } catch (e) {
      if (current()) {
        _release();
        updateKeepAlive();
        setState(() {
          loading = false;
          error = e is ApiException ? e.message : 'Playback failed. Tap to retry.';
        });
      }
    } finally {
      unawaited(made?.dispose());
      if (current()) setState(() => loading = false);
    }
  }

  Future<void> _expand(VideoPlayerController current) async {
    if (_expanded) return;
    setState(() => _expanded = true);
    updateKeepAlive();
    try {
      await _fullScreen(context, current, save: _save);
    } finally {
      if (mounted) {
        setState(() => _expanded = false);
        updateKeepAlive();
      }
    }
  }

  /// Saves this video (from its full view; in the chat, holding it does).
  Future<void> _save(BuildContext context) async {
    final sent = widget.sent;
    if (sent != null) await downloadMedia(context, widget.api, [sent]);
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final outgoing = widget.message?.outgoing, sent = widget.sent;
    final player = this.player;
    // Once it plays, the player's own size (turned the way it's shown) wins: the size from the header can be missing
    // (then it's taken as wide), which put tall videos such as iPhone screen recordings in a wide box.
    final played = player != null && player.value.isInitialized ? player.value.size : Size.zero;
    final width = played.width > 0 && played.height > 0
        ? played.width
        : (outgoing?.width ?? sent?.width ?? 16).toDouble();
    final height = played.width > 0 && played.height > 0
        ? played.height
        : (outgoing?.height ?? sent?.height ?? 9).toDouble();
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
                ? _expanded
                      ? const ColoredBox(color: Colors.black)
                      : ChatVideoPlayer(player, onFullScreen: () => _expand(player))
                : _Cover(
                    api: widget.api,
                    poster: sent?.posterPicture,
                    previewWidth:
                        (math.max(size.width, size.height * width / math.max(1, height)) *
                                MediaQuery.devicePixelRatioOf(context))
                            .ceil()
                            .clamp(1, 640),
                    sending: outgoing != null && sent == null && widget.message?.failed != true,
                    loading: loading,
                    progress: _progress,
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
    required this.api,
    required this.previewWidth,
    required this.poster,
    required this.sending,
    required this.loading,
    required this.progress,
    required this.error,
    required this.onTap,
  });
  final Api api;
  final int previewWidth;
  final ChatPicture? poster;
  final bool sending;
  final bool loading;
  final ValueNotifier<double?> progress;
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
                child: PreviewBytes(
                  key: ValueKey((api, poster!.id)),
                  available: Pictures.instance.has(poster!.id),
                  load: () => Pictures.instance.load(api, poster!),
                  builder: (context, got) {
                    final bytes = got.data;
                    if (bytes == null) return const SizedBox.shrink();
                    return Stack(
                      fit: StackFit.expand,
                      children: [
                        chatPreviewImage(
                          bytes,
                          previewWidth,
                          fit: BoxFit.cover,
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
                  ? SizedBox.square(
                      dimension: 34,
                      child: ValueListenableBuilder<double?>(
                        valueListenable: progress,
                        builder: (context, done, _) => CircularProgressIndicator(
                          value: loading && done != null ? done.clamp(0.02, 1.0) : null,
                          strokeWidth: 2.5,
                          color: accent,
                        ),
                      ),
                    )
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
class ChatVideoPlayer extends StatefulWidget {
  const ChatVideoPlayer(this.player, {super.key, this.onFullScreen, this.big = false});
  final VideoPlayerController player;
  final VoidCallback? onFullScreen;
  final bool big;

  @override
  State<ChatVideoPlayer> createState() => _ChatVideoPlayerState();
}

class _ChatVideoPlayerState extends State<ChatVideoPlayer> {
  // Inline and fullscreen views can share one player, and multiple videos can play at once.
  static const _video = MethodChannel('destinova/video');
  static final _awake = <_ChatVideoPlayerState>{};

  void _keepScreenOn(bool active) {
    if (!_androidPlayback || active == _awake.contains(this)) return;
    if (active) {
      _awake.add(this);
    } else {
      _awake.remove(this);
    }
    if (_awake.length == (active ? 1 : 0)) unawaited(_setScreenOn(active));
  }

  static Future<void> _setScreenOn(bool active) async {
    try {
      await _video.invokeMethod<void>('keepScreenOn', active);
    } catch (e) {
      debugPrint('Video screen timeout: $e');
    }
  }
  bool controls = true;
  bool hovering = false;
  bool volumeOpen = false; // the volume slider is out: on a small video the time makes room for it
  Timer? hide;
  bool scrubbing = false;
  late final _chrome = ValueNotifier(player.value);

  // The scrubber follows fine-grained position updates. The other controls
  // only change when the displayed second or playback state changes.
  void _changed() {
    final old = _chrome.value;
    final next = player.value;
    _keepScreenOn(next.isPlaying);
    if (old.isPlaying != next.isPlaying ||
        old.isBuffering != next.isBuffering ||
        old.hasError != next.hasError ||
        old.volume != next.volume ||
        old.size != next.size ||
        old.duration != next.duration ||
        (controls && old.position.inSeconds != next.position.inSeconds) ||
        old.isCompleted != next.isCompleted) {
      _chrome.value = next;
    }
  }

  VideoPlayerController get player => widget.player;

  static String _time(Duration d) {
    final s = d.inSeconds;
    return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
  }

  @override
  void initState() {
    super.initState();
    player.addListener(_changed);
    _keepScreenOn(player.value.isPlaying);
    _wake();
  }

  @override
  void didUpdateWidget(ChatVideoPlayer old) {
    super.didUpdateWidget(old);
    if (old.player == player) return;
    old.player.removeListener(_changed);
    player.addListener(_changed);
    _keepScreenOn(player.value.isPlaying);
    _chrome.value = player.value;
  }

  @override
  void dispose() {
    hide?.cancel();
    player.removeListener(_changed);
    _keepScreenOn(false);
    _chrome.dispose();
    super.dispose();
  }

  /// Shows the controls, and hides them again after a moment if it's playing and the pointer isn't on it.
  void _wake() {
    hide?.cancel();
    if (!controls) {
      _chrome.value = player.value;
      setState(() => controls = true);
    }
    if (hovering || scrubbing) return;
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
      // video_player rewinds completed videos inside play().
      unawaited(player.play());
    }
    _wake();
  }

  Widget _phoneBar(VideoPlayerValue value, bool shown, double width) {
    final full = widget.onFullScreen;
    final available = width - (full == null ? 0 : 48);
    final volume = available >= 144;
    final slider = available >= 236;
    return Row(children: [
      if (available >= 96)
        _ControlButton(
          icon: value.isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
          tooltip: value.isPlaying ? 'Pause' : 'Play',
          onPressed: _toggle,
        ),
      if (available >= 48)
        Expanded(child: _Scrubber(player, shown: shown, onDrag: (active) {
          scrubbing = active;
          _wake();
        }))
      else
        const Spacer(),
      if (volume)
        _Volume(player, value, slider: slider, onUsed: _wake, onOpen: (_) {}),
      if (full != null && width >= 48)
        _ControlButton(icon: Icons.fullscreen_rounded, tooltip: 'Bigger', onPressed: full),
    ]);
  }

  @override
  Widget build(BuildContext context) => MouseRegion(
    onEnter: (_) {
      hovering = true;
      _wake();
    },
    onHover: (_) {
      if (!controls) _wake();
    },
    onExit: (_) {
      hovering = false;
      _wake();
    },
    child: ColoredBox(
      color: Colors.black,
      child: ValueListenableBuilder<VideoPlayerValue>(
        valueListenable: _chrome,
        child: RepaintBoundary(child: VideoPlayer(player)),
        builder: (context, value, surface) {
          final shown = controls || !value.isPlaying;
          return Stack(
            children: [
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: isPhone && !shown ? _wake : _toggle,
                  child: Center(
                    child: AspectRatio(aspectRatio: value.aspectRatio > 0 ? value.aspectRatio : 16 / 9, child: surface),
                  ),
                ),
              ),
              if (value.isBuffering && value.isPlaying)
                const IgnorePointer(
                  child: Center(
                    child: SizedBox.square(dimension: 32, child: CircularProgressIndicator(strokeWidth: 3)),
                  ),
                )
              else if (!value.isPlaying)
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
                      height: isPhone ? 48 : 38,
                      padding: const EdgeInsets.symmetric(horizontal: 2),
                      decoration: BoxDecoration(
                        color: const Color(0xFF111215).withValues(alpha: .78),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: Colors.white.withValues(alpha: .08)),
                      ),
                      child: LayoutBuilder(
                        builder: (context, bar) => isPhone ? _phoneBar(value, shown, bar.maxWidth) : Row(
                          children: [
                            if (bar.maxWidth >= 120)
                              _ControlButton(
                                icon: value.isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
                                tooltip: value.isPlaying ? 'Pause' : 'Play',
                                onPressed: _toggle,
                              ),
                            if (bar.maxWidth >= 75)
                              Expanded(
                                child: _Scrubber(
                                  player,
                                  shown: shown,
                                  onDrag: (active) {
                                    scrubbing = active;
                                    _wake();
                                  },
                                ),
                              )
                            else
                              const Spacer(),
                            if (bar.maxWidth >= (volumeOpen ? 340 : 260))
                              Padding(
                                padding: const EdgeInsets.only(left: 8, right: 2),
                                child: SizedBox(
                                  width: 85,
                                  child: FittedBox(
                                    fit: BoxFit.scaleDown,
                                    child: Text(
                                      '${_time(value.position)} / ${_time(value.duration)}',
                                      style: const TextStyle(
                                        color: Colors.white70,
                                        fontSize: 11,
                                        fontFeatures: [FontFeature.tabularFigures()],
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            if (bar.maxWidth >= 100 || widget.onFullScreen == null && bar.maxWidth >= 34)
                              _Volume(
                                player,
                                value,
                                slider: bar.maxWidth >= 230,
                                onUsed: _wake,
                                onOpen: (open) => setState(() => volumeOpen = open),
                              ),
                            if (widget.onFullScreen != null && bar.maxWidth >= 34)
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
class VideoVolume {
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
  const _Volume(this.player, this.value, {required this.onUsed, required this.onOpen, required this.slider});
  final bool slider;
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

  void _set(double level, {bool save = true}) {
    unawaited(widget.player.setVolume(level));
    if (save) VideoVolume.save(level);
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
          if (widget.slider)
            AnimatedContainer(
              duration: Motion.time(context, 160),
              curve: Motion.enter,
              width: isPhone || open ? 72 : 0,
              child: isPhone || open
                  ? SliderTheme(
                      data: SliderTheme.of(context).copyWith(
                        trackHeight: 3,
                        thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
                        overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
                        activeTrackColor: accent,
                        thumbColor: accent,
                        inactiveTrackColor: Colors.white.withValues(alpha: .2),
                      ),
                      child: DragsItself(
                        child: Slider(
                          value: volume.clamp(0.0, 1.0),
                          onChanged: (v) => _set(v, save: false),
                          onChangeEnd: VideoVolume.save,
                        ),
                      ),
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
                _set(before ?? VideoVolume._level ?? 1);
              } else {
                before = volume;
                unawaited(widget.player.setVolume(0));
              }
            },
          ),
        ],
      ),
    );
  }
}

/// The bar to skip along: a thin rounded track in the accent with a knob; tap or drag it.
class _Scrubber extends StatefulWidget {
  const _Scrubber(this.player, {required this.shown, required this.onDrag});
  final VideoPlayerController player;
  final bool shown;
  final ValueChanged<bool> onDrag;

  @override
  State<_Scrubber> createState() => _ScrubberState();
}

class _ScrubberState extends State<_Scrubber> {
  double? _preview;
  int _request = 0;

  Future<void> _seek(double fraction) async {
    final duration = widget.player.value.duration;
    if (duration <= Duration.zero) return;
    final request = ++_request;
    setState(() => _preview = fraction);
    try {
      await widget.player.seekTo(duration * fraction);
    } catch (_) {
      // A stream may stop being seekable. Return the thumb to actual playback.
    } finally {
      if (mounted && request == _request) setState(() => _preview = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.shown) return const SizedBox(height: 38);
    return RepaintBoundary(
      child: ValueListenableBuilder<VideoPlayerValue>(
        valueListenable: widget.player,
        builder: (context, value, _) => LayoutBuilder(
          builder: (context, constraints) {
            final total = value.duration.inMilliseconds;
            final played = _preview ?? (total <= 0 ? 0.0 : (value.position.inMilliseconds / total).clamp(0.0, 1.0));
            final buffered = total <= 0 || value.buffered.isEmpty
                ? 0.0
                : (value.buffered.last.end.inMilliseconds / total).clamp(0.0, 1.0);
            double at(double x) => (x / math.max(1.0, constraints.maxWidth)).clamp(0.0, 1.0);
            void preview(double x) {
              _request++;
              setState(() => _preview = at(x));
            }

            // Drag locally, then ask the decoder for just the final frame.
            return DragsItself(
              child: GestureDetector(
                key: const ValueKey('video-position'),
                behavior: HitTestBehavior.opaque,
                onTapUp: (d) {
                  widget.onDrag(false);
                  unawaited(_seek(at(d.localPosition.dx)));
                },
                onHorizontalDragStart: (d) {
                  widget.onDrag(true);
                  preview(d.localPosition.dx);
                },
                onHorizontalDragUpdate: (d) => preview(d.localPosition.dx),
                onHorizontalDragCancel: () {
                  widget.onDrag(false);
                  setState(() => _preview = null);
                },
                onHorizontalDragEnd: (_) {
                  widget.onDrag(false);
                  if (_preview != null) unawaited(_seek(_preview!));
                },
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
        ),
      ),
    );
  }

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
    visualDensity: isPhone ? VisualDensity.standard : VisualDensity.compact,
    padding: EdgeInsets.zero,
    constraints: isPhone ? const BoxConstraints.tightFor(width: 48, height: 48) : const BoxConstraints.tightFor(width: 34, height: 34),
    iconSize: 21,
    color: Colors.white,
    icon: MotionIcon(icon),
  );
}

/// The same video, as big as fits, over everything. ✕ or tapping outside closes it (it keeps its place); the download
/// button (or right-clicking it, or pressing and holding on a phone) saves it.
Future<void> _fullScreen(
  BuildContext context,
  VideoPlayerController player, {
  required Future<void> Function(BuildContext) save,
}) {
  Future<void> menu(BuildContext context, Offset at) async {
    final overlay = Overlay.of(context).context.findRenderObject()! as RenderBox;
    final picked = await showMenu<String>(
      popUpAnimationStyle: popupMotion(context),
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

  return showAppDialog<void>(
    context: context,
    barrierColor: Colors.black.withValues(alpha: .92),
    builder: (context) => Stack(
      children: [
        Positioned.fill(child: GestureDetector(onTap: () => Navigator.pop(context))),
        Center(
          child: Padding(
            padding: EdgeInsets.all(isPhone ? 4 : 24),
            child: AspectRatio(
              aspectRatio: player.value.aspectRatio > 0 ? player.value.aspectRatio : 16 / 9,
              child: GestureDetector(
                onSecondaryTapUp: (d) => menu(context, d.globalPosition),
                onLongPressStart: (d) => menu(context, d.globalPosition),
                child: ClipRRect(borderRadius: BorderRadius.circular(14), child: ChatVideoPlayer(player, big: true)),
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
