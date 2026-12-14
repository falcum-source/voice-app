// The soundboard bar in a server's voice room: opens the room's soundboard and shows who played which sound (see
// soundboard.dart).
import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../main.dart';
import '../room_sounds.dart';
import 'server_settings.dart' show openSoundboardSettings;
import 'motion.dart';
import 'theme.dart';

class SoundboardBar extends StatelessWidget {
  const SoundboardBar(this.room, {super.key});
  final RoomSoundsController room;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: room.soundboard,
    builder: (context, _) {
      final played = room.soundboard.showing;
      return Container(
        margin: const EdgeInsets.fromLTRB(16, 4, 16, 0),
        padding: const EdgeInsets.fromLTRB(12, 4, 6, 4),
        decoration: BoxDecoration(color: cardColor, borderRadius: BorderRadius.circular(14)),
        child: Row(
          children: [
            const Icon(Icons.campaign_rounded, color: mutedText),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                // Who just played a sound, for a few seconds.
                played != null
                    ? '${shownName(played.by.username)} played ${played.emoji} ${played.name}'
                    : 'Soundboard',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: mutedText),
              ),
            ),
            TextButton(onPressed: () => showSoundboard(context, room), child: const Text('Open')),
          ],
        ),
      );
    },
  );
}

/// The server's soundboard: a grid of its sounds, each played for everyone in the room with a click, and your own
/// soundboard volume.
void showSoundboard(BuildContext context, RoomSoundsController room) {
  final state = AppScope.of(context);
  final board = room.soundboard;
  unawaited(
    showAppDialog<void>(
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
                                  room.playSound(sound).catchError((Object e) {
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
                      MotionIcon(board.volume == 0 ? Icons.volume_off_rounded : Icons.volume_up_rounded, color: mutedText),
                      Expanded(
                        child: Slider(value: board.volume, onChanged: board.setVolume),
                      ),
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
