// The music bar in a server's voice room: what's playing for everyone, its controls and the queue (see music.dart).
import 'dart:async';

import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../music.dart';
import 'theme.dart';

const _maxSongBytes = 25 * 1024 * 1024; // the server's limit (music.mjs)

const _audioFiles = XTypeGroup(
  label: 'Audio',
  extensions: ['mp3', 'm4a', 'aac', 'ogg', 'oga', 'opus', 'flac', 'wav', 'webm'],
  mimeTypes: ['audio/*'],
  uniformTypeIdentifiers: ['public.audio'],
);

/// Picks an audio file and adds it to the room's queue.
Future<void> addSong(BuildContext context, MusicController music) async {
  XFile? file;
  try {
    file = await openFile(acceptedTypeGroups: const [_audioFiles]);
  } catch (e) {
    if (context.mounted) showError(context, 'Couldn’t open the file picker: $e');
    return;
  }
  if (file == null) return;
  final size = await file.length();
  if (size > _maxSongBytes) {
    if (context.mounted) showError(context, 'That file is too big. Songs can be up to 25 MB.');
    return;
  }
  await music.add(file.name, await file.readAsBytes());
  if (music.error != null && context.mounted) showError(context, music.error!);
}

String _clock(Duration d) {
  final s = d.inSeconds;
  final h = s ~/ 3600;
  final m = (s % 3600) ~/ 60;
  final sec = (s % 60).toString().padLeft(2, '0');
  return h > 0 ? '$h:${m.toString().padLeft(2, '0')}:$sec' : '$m:$sec';
}

class MusicBar extends StatefulWidget {
  const MusicBar(this.music, {super.key});
  final MusicController music;

  @override
  State<MusicBar> createState() => _MusicBarState();
}

class _MusicBarState extends State<MusicBar> {
  // Moves the progress bar along.
  late final Timer _tick = Timer.periodic(const Duration(milliseconds: 500), (_) {
    if (mounted && widget.music.music?.current != null && widget.music.music?.paused == false) setState(() {});
  });

  @override
  void initState() {
    super.initState();
    _tick; // starts it
  }

  @override
  void dispose() {
    _tick.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.music,
    builder: (context, _) {
      final music = widget.music;
      final now = music.music;
      final song = now?.current;
      final waiting = now?.queue.length ?? 0;
      final narrow = MediaQuery.sizeOf(context).width < 520;
      return Container(
        margin: const EdgeInsets.fromLTRB(16, 4, 16, 0),
        padding: const EdgeInsets.fromLTRB(12, 8, 6, 8),
        decoration: BoxDecoration(color: cardColor, borderRadius: BorderRadius.circular(14)),
        child: song == null
            ? Row(
                children: [
                  const Icon(Icons.music_note_rounded, color: mutedText),
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Text('Play music for everyone in the room', style: TextStyle(color: mutedText)),
                  ),
                  _AddButton(music),
                ],
              )
            : Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Icon(Icons.music_note_rounded, color: accent),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              song.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontWeight: FontWeight.w700),
                            ),
                            Text(
                              'Added by ${shownName(song.by.username)}${waiting > 1 ? ' · ${waiting - 1} up next' : ''}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(color: mutedText, fontSize: 12),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: now!.paused ? 'Play for everyone' : 'Pause for everyone',
                        icon: Icon(now.paused ? Icons.play_arrow_rounded : Icons.pause_rounded),
                        onPressed: now.paused ? music.resume : music.pause,
                      ),
                      IconButton(tooltip: 'Skip', icon: const Icon(Icons.skip_next_rounded), onPressed: music.skip),
                      if (narrow)
                        PopupMenuButton<String>(
                          tooltip: 'More',
                          icon: const Icon(Icons.more_vert_rounded),
                          onSelected: (choice) => switch (choice) {
                            'add' => unawaited(addSong(context, music)),
                            'queue' => _showQueue(context, music),
                            _ => _showVolume(context, music),
                          },
                          itemBuilder: (_) => const [
                            PopupMenuItem(value: 'add', child: Text('Add a song')),
                            PopupMenuItem(value: 'queue', child: Text('Queue')),
                            PopupMenuItem(value: 'volume', child: Text('Music volume')),
                          ],
                        )
                      else ...[
                        _VolumeButton(music),
                        IconButton(
                          tooltip: 'Queue',
                          icon: const Icon(Icons.queue_music_rounded),
                          onPressed: () => _showQueue(context, music),
                        ),
                        _AddButton(music),
                      ],
                    ],
                  ),
                  _Progress(music, song, now),
                ],
              ),
      );
    },
  );
}

class _AddButton extends StatelessWidget {
  const _AddButton(this.music);
  final MusicController music;

  @override
  Widget build(BuildContext context) => music.adding
      ? const Padding(
          padding: EdgeInsets.all(12),
          child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)),
        )
      : IconButton(
          tooltip: 'Add a song',
          icon: const Icon(Icons.library_add_rounded),
          onPressed: () => addSong(context, music),
        );
}

class _Progress extends StatefulWidget {
  const _Progress(this.music, this.song, this.now);
  final MusicController music;
  final Song song;
  final RoomMusic now;

  @override
  State<_Progress> createState() => _ProgressState();
}

class _ProgressState extends State<_Progress> {
  double? _dragging; // where the thumb is being dragged to, in ms

  @override
  Widget build(BuildContext context) {
    final length = widget.song.length;
    var at = widget.now.positionNow;
    if (length != null && at > length) at = length;
    if (_dragging != null) at = Duration(milliseconds: _dragging!.round());
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: Row(
        children: [
          Text(_clock(at), style: const TextStyle(color: mutedText, fontSize: 11)),
          Expanded(
            child: length == null
                ? const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 12),
                    child: LinearProgressIndicator(minHeight: 2),
                  )
                : SliderTheme(
                    data: SliderTheme.of(context).copyWith(
                      trackHeight: 3,
                      thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
                      overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
                    ),
                    child: Slider(
                      value: at.inMilliseconds.toDouble().clamp(0, length.inMilliseconds.toDouble()),
                      max: length.inMilliseconds.toDouble(),
                      onChanged: (v) => setState(() => _dragging = v),
                      // Letting go jumps there for everyone.
                      onChangeEnd: (v) {
                        setState(() => _dragging = null);
                        unawaited(widget.music.seek(Duration(milliseconds: v.round())));
                      },
                    ),
                  ),
          ),
          Text(length == null ? '' : _clock(length), style: const TextStyle(color: mutedText, fontSize: 11)),
        ],
      ),
    );
  }
}

class _VolumeButton extends StatelessWidget {
  const _VolumeButton(this.music);
  final MusicController music;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: 'Music volume (just for you)',
    icon: Icon(music.volume == 0 ? Icons.volume_off_rounded : Icons.volume_up_rounded),
    onPressed: () => _showVolume(context, music),
  );
}

void _showVolume(BuildContext context, MusicController music) => showDialog<void>(
  context: context,
  builder: (context) => AlertDialog(
    title: const Text('Music volume'),
    content: ListenableBuilder(
      listenable: music,
      builder: (context, _) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Only changes how loud it plays for you.', style: TextStyle(color: mutedText)),
          Slider(value: music.volume, onChanged: music.setVolume),
        ],
      ),
    ),
    actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Done'))],
  ),
);

void _showQueue(BuildContext context, MusicController music) => showDialog<void>(
  context: context,
  builder: (context) => AlertDialog(
    title: const Text('Queue'),
    content: SizedBox(
      width: 380,
      child: ListenableBuilder(
        listenable: music,
        builder: (context, _) {
          final queue = music.music?.queue ?? [];
          if (queue.isEmpty) return const Text('Nothing is playing.', style: TextStyle(color: mutedText));
          return ListView(
            shrinkWrap: true,
            children: [
              for (final (i, song) in queue.indexed)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    i == 0 ? Icons.graphic_eq_rounded : Icons.music_note_rounded,
                    color: i == 0 ? accent : mutedText,
                  ),
                  title: Text(song.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: Text(
                    '${i == 0 ? 'Playing · ' : ''}added by ${shownName(song.by.username)}'
                    '${song.length != null ? ' · ${_clock(song.length!)}' : ''}',
                    style: const TextStyle(color: mutedText, fontSize: 12),
                  ),
                  trailing: IconButton(
                    tooltip: 'Remove',
                    icon: const Icon(Icons.close_rounded),
                    onPressed: () => music.remove(song),
                  ),
                ),
            ],
          );
        },
      ),
    ),
    actions: [
      TextButton(onPressed: () => addSong(context, music), child: const Text('Add a song')),
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Done')),
    ],
  ),
);
