// The music bar in a server's voice room: what's playing for everyone, its controls and the queue (see music.dart).
// It also opens the room's soundboard and shows who played which sound (see soundboard.dart).
import 'dart:async';

import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../main.dart';
import '../music.dart';
import 'server_settings.dart' show openSoundboardSettings;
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
    listenable: Listenable.merge([widget.music, widget.music.soundboard]),
    builder: (context, _) {
      final music = widget.music;
      final played = music.soundboard.showing;
      final now = music.music;
      final song = now?.current;
      final waiting = now?.queue.length ?? 0;
      final narrow = MediaQuery.sizeOf(context).width < 520;
      return Container(
        margin: const EdgeInsets.fromLTRB(16, 4, 16, 0),
        padding: const EdgeInsets.fromLTRB(12, 8, 6, 8),
        decoration: BoxDecoration(color: cardColor, borderRadius: BorderRadius.circular(14)),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _main(context, music, now, song, waiting, narrow),
            // Who just played a sound, for a few seconds.
            if (played != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(2, 4, 6, 0),
                child: Text(
                  '${shownName(played.by.username)} played ${played.emoji} ${played.name}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: mutedText, fontSize: 12),
                ),
              ),
          ],
        ),
      );
    },
  );

  Widget _main(BuildContext context, MusicController music, RoomMusic? now, Song? song, int waiting, bool narrow) =>
      song == null
          ? Row(
              children: [
                const Icon(Icons.music_note_rounded, color: mutedText),
                const SizedBox(width: 10),
                const Expanded(
                  child: Text('Play music for everyone in the room', style: TextStyle(color: mutedText)),
                ),
                _SoundboardButton(music),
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
                          'soundboard' => showSoundboard(context, music),
                          _ => _showVolume(context, music),
                        },
                        itemBuilder: (_) => const [
                          PopupMenuItem(value: 'add', child: Text('Add a song')),
                          PopupMenuItem(value: 'queue', child: Text('Queue')),
                          PopupMenuItem(value: 'soundboard', child: Text('Soundboard')),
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
                      _SoundboardButton(music),
                      _AddButton(music),
                    ],
                  ],
                ),
                _Progress(music, song, now),
              ],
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

class _SoundboardButton extends StatelessWidget {
  const _SoundboardButton(this.music);
  final MusicController music;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: 'Soundboard',
    icon: const Icon(Icons.campaign_rounded),
    onPressed: () => showSoundboard(context, music),
  );
}

/// The server's soundboard: a grid of its sounds, each played for everyone in the room with a click, and your own
/// soundboard volume.
void showSoundboard(BuildContext context, MusicController music) {
  final state = AppScope.of(context);
  final board = music.soundboard;
  unawaited(
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Soundboard'),
        content: SizedBox(
          width: 440,
          child: ListenableBuilder(
            listenable: Listenable.merge([state, board]),
            builder: (context, _) {
              final sounds = state.group?.sounds ?? const <SoundboardSound>[];
              return Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (sounds.isEmpty)
                    const Text(
                      'This server has no sounds yet. People who can change its settings add them in '
                      'Server settings → Soundboard.',
                      style: TextStyle(color: mutedText),
                    )
                  else
                    Flexible(
                      child: SingleChildScrollView(
                        child: Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final sound in sounds)
                              _SoundTile(
                                sound,
                                enabled: !board.waiting,
                                onPlay: () => unawaited(
                                  music.playSound(sound).catchError((Object e) {
                                    if (context.mounted) showError(context, e);
                                  }),
                                ),
                                onPreview: () => board.preview(sound),
                              ),
                          ],
                        ),
                      ),
                    ),
                  const SizedBox(height: 12),
                  Text(
                    sounds.isEmpty
                        ? 'Sound volume (just for you)'
                        : 'Click a sound to play it for everyone in the room; long-press to hear it just yourself. '
                              'Sound volume (just for you):',
                    style: const TextStyle(color: mutedText, fontSize: 12),
                  ),
                  Row(
                    children: [
                      Icon(board.volume == 0 ? Icons.volume_off_rounded : Icons.volume_up_rounded, color: mutedText),
                      Expanded(child: Slider(value: board.volume, onChanged: board.setVolume)),
                    ],
                  ),
                ],
              );
            },
          ),
        ),
        actions: [
          if (state.group?.can(ServerPermission.manageServer) ?? false)
            TextButton(onPressed: () => openSoundboardSettings(context), child: const Text('Manage sounds')),
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Done')),
        ],
      ),
    ),
  );
}

/// One sound in the soundboard: its emoji and name; greyed for the few seconds you have to wait between sounds.
class _SoundTile extends StatelessWidget {
  const _SoundTile(this.sound, {required this.enabled, required this.onPlay, required this.onPreview});
  final SoundboardSound sound;
  final bool enabled;
  final VoidCallback onPlay;
  final VoidCallback onPreview;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 100,
    height: 76,
    child: Material(
      color: lineColor, // a faint tile on the dialog's own colour
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: enabled ? onPlay : null,
        onLongPress: onPreview,
        child: Padding(
          padding: const EdgeInsets.all(6),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(sound.emoji, style: TextStyle(fontSize: 26, color: enabled ? null : mutedText)),
              const SizedBox(height: 4),
              Text(
                sound.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12, color: enabled ? null : mutedText),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
