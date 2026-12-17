// Files and voice messages in a chat: a file as a card (its icon, name and size, and a button to download it), a
// voice message as a play button beside its waveform, which fills in as it plays. Also what the message box shows of
// them: a file waiting to be sent, the mic button, and the bar shown while you record.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../file_saver.dart';
import '../voice_messages.dart';
import 'media_seek.dart';
import 'snowfall.dart';
import 'theme.dart';

/// A phone or tablet: hold the mic to record there; on a computer it's click to start, click to send.
bool get _touchDevice => defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS;

/// An icon that says what kind of file it is, from its type and name.
IconData fileIcon(String type, String name) {
  final lower = name.toLowerCase();
  if (type.startsWith('image/')) return Icons.image_outlined;
  if (type.startsWith('video/')) return Icons.movie_outlined;
  if (type.startsWith('audio/')) return Icons.audio_file_outlined;
  if (type == 'application/pdf') return Icons.picture_as_pdf_outlined;
  if (RegExp(r'\.(zip|7z|rar|tar|gz)$').hasMatch(lower)) return Icons.folder_zip_outlined;
  if (RegExp(r'\.(xlsx?|csv|ods)$').hasMatch(lower)) return Icons.table_chart_outlined;
  if (RegExp(r'\.(txt|md|docx?|odt|rtf)$').hasMatch(lower)) return Icons.description_outlined;
  return Icons.insert_drive_file_outlined;
}

/// A file in a chat: what it is, and a button to download it (then, on a computer, to open it).
class ChatFileCard extends StatefulWidget {
  const ChatFileCard(this.message, {super.key, required this.api});
  final ChatMessage message;
  final Api api;

  @override
  State<ChatFileCard> createState() => _ChatFileCardState();
}

class _ChatFileCardState extends State<ChatFileCard> {
  bool downloading = false;
  String? savedAt; // where it was saved on this computer, to open it from here

  Future<void> _download() async {
    final file = widget.message.file;
    if (file == null || downloading) return;
    setState(() => downloading = true);
    try {
      final bytes = await widget.api.attachment(file.id, chatId: file.chatId, enc: file.enc);
      if (bytes == null) throw ApiException(404, 'That file is gone.');
      final saved = await saveFile(file.name, file.type, bytes);
      if (!mounted) return;
      if (saved.canOpen && saved.path != null) setState(() => savedAt = saved.path);
      if (saved.message != null) showMessage(context, saved.message!);
    } catch (e) {
      if (mounted) showError(context, e is ApiException ? e : 'That file couldn’t be saved.');
    } finally {
      if (mounted) setState(() => downloading = false);
    }
  }

  Future<void> _open() async {
    try {
      await openSavedFile(savedAt!);
    } catch (_) {
      if (mounted) showError(context, 'That file couldn’t be opened. It’s saved at $savedAt');
    }
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.message;
    final name = m.file?.name ?? m.outgoingFile?.name ?? 'file';
    final type = m.file?.type ?? m.outgoingFile?.type ?? 'application/octet-stream';
    final size = m.file?.size ?? m.outgoingFile?.bytes.length ?? 0;
    final sent = m.file != null && !m.pending && !m.failed;
    return Container(
      width: 280,
      padding: const EdgeInsets.fromLTRB(10, 9, 6, 9),
      decoration: BoxDecoration(color: Colors.black.withValues(alpha: .22), borderRadius: BorderRadius.circular(11)),
      child: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(color: accent.withValues(alpha: .14), borderRadius: BorderRadius.circular(9)),
            child: Icon(fileIcon(type, name), color: accent, size: 22),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
                ),
                const SizedBox(height: 2),
                Text(sizeText(size), style: const TextStyle(color: mutedText, fontSize: 12)),
              ],
            ),
          ),
          const SizedBox(width: 4),
          SizedBox.square(
            dimension: 48,
            child: !sent
                ? null
                : downloading
                ? const Center(
                    child: SizedBox.square(
                      dimension: 36,
                      child: Padding(padding: EdgeInsets.all(9), child: CircularProgressIndicator(strokeWidth: 2)),
                    ),
                  )
                : savedAt != null
                ? IconButton(
                    tooltip: 'Open',
                    icon: const Icon(Icons.open_in_new, size: 20),
                    color: accent,
                    onPressed: _open,
                  )
                : IconButton(
                    tooltip: kIsWeb || !_touchDevice
                        ? 'Download'
                        : defaultTargetPlatform == TargetPlatform.iOS
                        ? 'Save to Files'
                        : 'Open',
                    icon: Icon(kIsWeb || !_touchDevice ? Icons.download : Icons.open_in_new, size: 20),
                    color: accent,
                    onPressed: _download,
                  ),
          ),
        ],
      ),
    );
  }
}

/// A voice message in a chat: play or pause, its waveform filling in as it plays (tap or drag along it to skip), and
/// how long it is (how far it's got, while it plays).
class ChatVoiceBubble extends StatefulWidget {
  const ChatVoiceBubble(this.message, {super.key, required this.api});
  final ChatMessage message;
  final Api api;

  @override
  State<ChatVoiceBubble> createState() => _ChatVoiceBubbleState();
}

class _ChatVoiceBubbleState extends State<ChatVoiceBubble> {
  final player = VoicePlayer.instance;
  (int, int, bool, bool)? _shown;

  @override
  void initState() {
    super.initState();
    player.addListener(_changed);
  }

  @override
  void dispose() {
    player.removeListener(_changed);
    super.dispose();
  }

  // Only the active bubble and the one that just stopped need refreshing.
  (int, int, bool, bool)? _display() {
    final voice = widget.message.voice;
    if (voice == null || player.current != voice.id) return null;
    final whole = player.length ?? voice.duration;
    final time = player.position > Duration.zero ? player.position : whole;
    final bars = voice.wave.isEmpty ? defaultVoiceBars : voice.wave.length;
    return (
      playedVoiceBars(bars, player.position.inMilliseconds, whole.inMilliseconds),
      time.inSeconds,
      player.playing,
      player.loading,
    );
  }

  void _changed() {
    if (_shown != _display()) setState(() {});
  }

  Future<void> _toggle(BuildContext context, ChatVoice voice) async {
    try {
      await player.toggle(widget.api, voice);
    } catch (e) {
      if (context.mounted) showError(context, e is ApiException ? e : 'That voice message couldn’t be played.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final message = widget.message;
    final voice = message.voice;
    final outgoing = message.outgoingFile;
    final wave = voice?.wave ?? outgoing?.wave ?? const <int>[];
    final length = voice?.duration ?? outgoing?.duration ?? Duration.zero;
    _shown = _display();
    final current = _shown != null;
    final whole = current ? player.length ?? length : length;
    final visualise = current && player.playing && wave.isNotEmpty && !MediaQuery.disableAnimationsOf(context);
    final progress = !current || whole.inMilliseconds <= 0
        ? 0.0
        : (player.position.inMilliseconds / whole.inMilliseconds).clamp(0.0, 1.0);

    return SizedBox(
      width: 250,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(4, 4, 10, 4),
        child: Row(
          children: [
            SizedBox.square(
              dimension: 48,
              child: current && player.loading
                  ? const Padding(padding: EdgeInsets.all(10), child: CircularProgressIndicator(strokeWidth: 2))
                  : IconButton.filled(
                      tooltip: current && player.playing ? 'Pause' : 'Play',
                      style: IconButton.styleFrom(backgroundColor: accent, foregroundColor: accentInk),
                      icon: MotionIcon(current && player.playing ? Icons.pause : Icons.play_arrow, size: 22),
                      onPressed: voice == null ? null : () => _toggle(context, voice),
                    ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: MediaSeek(
                    key: ValueKey(voice?.id),
                    position: current ? player.position : Duration.zero,
                    duration: whole,
                    onSeek: voice != null && current && !player.loading && whole.inMilliseconds > 0 ? (at) => unawaited(player.seek(voice, at.inMilliseconds / whole.inMilliseconds)) : null,
                    track: (fraction) => SizedBox(
                      height: 48,
                      child: Center(
                        child: SizedBox(
                          width: double.infinity,
                          height: 30,
                          child: CustomPaint(painter: _WavePainter(wave, ((wave.isEmpty ? defaultVoiceBars : wave.length) * fraction).floor(), accent)),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (visualise)
                      SizedBox(
                        width: 32,
                        height: 16,
                        child: TweenAnimationBuilder<double>(
                          tween: Tween(end: progress),
                          duration: const Duration(milliseconds: 150),
                          builder: (context, at, _) => CustomPaint(painter: _VoiceLevels(wave, at, accent)),
                        ),
                      ),
                    Text(
                      durationText(current && player.position > Duration.zero ? player.position : whole),
                      style: const TextStyle(color: mutedText, fontSize: 12, fontFeatures: [FontFeature.tabularFigures()]),
                    ),
                  ],
                ),
          ],
        ),
      ),
    );
  }
}

/// A moving window of the recording's loudness, centred on the playback position.
/// Interpolate between samples so even short recordings with few bars move smoothly.
class _VoiceLevels extends CustomPainter {
  _VoiceLevels(this.wave, this.progress, this.color);
  final List<int> wave;
  final double progress;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round;
    for (var i = 0; i < 7; i++) {
      final sample = progress * wave.length + i - 3.5;
      final index = sample.floor();
      double level(int j) => j < 0 || j >= wave.length ? 0 : wave[j] / 9;
      final amplitude = level(index) + (level(index + 1) - level(index)) * (sample - index);
      final half = amplitude * (size.height - 4) / 2;
      final x = size.width * (i + .5) / 7;
      paint.color = color.withValues(alpha: 1 - (i - 3).abs() * .18);
      canvas.drawLine(Offset(x, size.height / 2 - half), Offset(x, size.height / 2 + half), paint);
    }
  }

  @override
  bool shouldRepaint(_VoiceLevels old) => old.progress != progress || old.wave != wave || old.color != color;
}

/// A voice message's waveform: a bar per moment (0-9 loud), the played part in the accent colour. Without bars (an
/// app that couldn't measure them), an even line.
class _WavePainter extends CustomPainter {
  _WavePainter(this.wave, this.played, this.color);
  static final _empty = List.filled(defaultVoiceBars, 2);
  final List<int> wave;
  final int? played; // null while recording, when every bar is highlighted
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final levels = wave.isEmpty ? _empty : wave;
    final step = size.width / levels.length;
    final width = (step * .6).clamp(1.5, 4.0);
    final paint = Paint()
      ..strokeWidth = width
      ..strokeCap = StrokeCap.round;
    final remaining = Colors.white.withValues(alpha: .35);
    for (var i = 0; i < levels.length; i++) {
      final height = (size.height * (.15 + .85 * levels[i] / 9)).clamp(3.0, size.height);
      final x = i * step + step / 2;
      paint.color = i < (played ?? levels.length) ? color : remaining;
      canvas.drawLine(
        Offset(x, (size.height - height) / 2 + width / 2),
        Offset(x, (size.height + height) / 2 - width / 2),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_WavePainter old) => old.played != played || old.wave != wave || old.color != color;
}

/// A file waiting in the message box to be sent, with a button to take it out.
class OutgoingFileChip extends StatelessWidget {
  const OutgoingFileChip(this.file, {super.key, required this.onRemove});
  final OutgoingFile file;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) => Container(
    width: 190,
    height: 74,
    padding: const EdgeInsets.fromLTRB(10, 8, 28, 8),
    decoration: BoxDecoration(
      color: surfaceColor,
      borderRadius: BorderRadius.circular(10),
      border: Border.all(color: lineColor),
    ),
    child: Stack(
      clipBehavior: Clip.none,
      children: [
        Row(
          children: [
            Icon(fileIcon(file.type, file.name), color: accent, size: 26),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(file.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13)),
                  Text(sizeText(file.bytes.length), style: const TextStyle(color: mutedText, fontSize: 11)),
                ],
              ),
            ),
          ],
        ),
        Positioned(
          top: -4,
          right: -24,
          child: IconButton(
            tooltip: 'Remove',
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.close, size: 16),
            onPressed: onRemove,
          ),
        ),
      ],
    ),
  );
}

/// The mic button beside the message box. On a phone: hold to record, let go to send, slide left to cancel. On a
/// computer (and the website): click to start; the recording bar then has the buttons to send or cancel it.
class MicButton extends StatefulWidget {
  const MicButton({
    super.key,
    required this.recorder,
    required this.onStart,
    required this.onSend,
    required this.onCancel,
  });
  final VoiceRecorder recorder;
  final Future<void> Function() onStart;
  final VoidCallback onSend;
  final VoidCallback onCancel;

  @override
  State<MicButton> createState() => _MicButtonState();
}

class _MicButtonState extends State<MicButton> {
  double slide = 0; // how far left a held mic has been slid (past 90 it cancels)
  int _gesture = 0;
  bool _held = false;
  bool _ready = false;

  Future<void> _hold() async {
    final gesture = ++_gesture;
    _held = true;
    _ready = false;
    slide = 0;
    await widget.onStart();
    if (mounted && gesture == _gesture) _ready = true;
  }

  void _letGo({bool cancelled = false}) {
    // A tap, or a release while permission is still pending, must not send a clip.
    if (!_held) return;
    _held = false;
    if (cancelled || slide > 90 || !_ready) {
      widget.onCancel();
    } else {
      widget.onSend();
    }
  }

  @override
  Widget build(BuildContext context) {
    final button = SnowLedge(
      radius: 21,
      child: SizedBox(
      height: 42,
      width: 42,
      child: IconButton.filled(
        // A tooltip would compete with the recording gesture for the same long press.
        tooltip: _touchDevice ? null : 'Record a voice message',
        style: IconButton.styleFrom(backgroundColor: accent, foregroundColor: accentInk),
        icon: Icon(Icons.mic, size: 22, semanticLabel: _touchDevice ? 'Hold to record a voice message' : null),
        onPressed: _touchDevice
            ? () => showMessage(context, 'Hold the mic to record, and let go to send.')
            : widget.onStart,
      ),
    ),
    );
    if (!_touchDevice) return button;
    return GestureDetector(
      onLongPressStart: (_) => unawaited(_hold()),
      onLongPressMoveUpdate: (d) => slide = -d.offsetFromOrigin.dx,
      onLongPressEnd: (_) => _letGo(),
      onLongPressCancel: () => _letGo(cancelled: true),
      child: button,
    );
  }
}

/// Shown in place of the message box while you record: a red dot, the time so far (of 15 minutes), the last moments'
/// loudness, and (on a computer) buttons to cancel or send.
class VoiceRecordingBar extends StatelessWidget {
  const VoiceRecordingBar({super.key, required this.recorder, required this.onCancel, required this.onSend});
  final VoiceRecorder recorder;
  final VoidCallback onCancel;
  final VoidCallback onSend;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: recorder,
    builder: (context, _) {
      final levels = recorder.recent;
      return Row(
        children: [
          if (!_touchDevice)
            IconButton(tooltip: 'Cancel', icon: const Icon(Icons.delete_outline), color: danger, onPressed: onCancel),
          const SizedBox(width: 6),
          const Icon(Icons.fiber_manual_record, color: danger, size: 14),
          const SizedBox(width: 6),
          Text(
            durationText(recorder.elapsed),
            style: const TextStyle(fontWeight: FontWeight.w600, fontFeatures: [FontFeature.tabularFigures()]),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: _touchDevice
                ? const Text('Slide left to cancel', style: TextStyle(color: mutedText), textAlign: TextAlign.center)
                : SizedBox(
                    height: 26,
                    child: CustomPaint(
                      painter: _WavePainter([for (final l in levels) (l * 9).round()], null, accent),
                    ),
                  ),
          ),
          const SizedBox(width: 8),
          if (!_touchDevice)
            SizedBox(
              height: 42,
              child: FilledButton.icon(
                onPressed: onSend,
                style: FilledButton.styleFrom(
                  backgroundColor: accent,
                  foregroundColor: accentInk,
                  shape: const StadiumBorder(),
                  textStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
                ),
                icon: const Icon(Icons.send, size: 18),
                label: const Text('Send'),
              ),
            ),
        ],
      );
    },
  );
}
