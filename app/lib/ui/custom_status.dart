// Custom statuses: the short line (an emoji and a few words, "🎮 Playing Valorant") people set to show under their name
// on their profile card, in member, friend and DM lists, and in their own bar at the bottom left.
import 'package:flutter/foundation.dart' show Uint8List;
import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../state.dart';
import 'custom_emoji.dart';
import 'emoji_picker.dart';
import 'theme.dart';

/// A custom status as one small, muted line (nothing when there's none or its time is up), a custom emoji as its
/// picture. [style] and [maxLines] change how it looks.
class CustomStatusLine extends StatelessWidget {
  const CustomStatusLine(this.status, {super.key, this.fontSize = 12, this.style, this.maxLines = 1});
  final CustomStatus? status;
  final double fontSize;
  final TextStyle? style;
  final int maxLines;

  @override
  Widget build(BuildContext context) {
    final label = status == null || status!.expired ? '' : status!.label;
    if (label.isEmpty) return const SizedBox.shrink();
    final look = style ?? TextStyle(color: mutedText, fontSize: fontSize, height: 1.2);
    return Text.rich(
      TextSpan(children: withCustomEmojis(label, null, (look.fontSize ?? fontSize) * 1.3)),
      maxLines: maxLines,
      overflow: TextOverflow.ellipsis,
      style: look,
    );
  }
}

/// What someone is doing right now as one small, muted line with its icon, as under their name in a DM and in a
/// server's member list: "Streaming Hollow Knight" ([streaming]: sharing their screen in a call you can get into; with
/// the game they're in, else "Streaming now"), "Live on Twitch" ([live]: a channel they linked is live), "Playing
/// Hollow Knight" ([activity]: a game), an app they added by its own text, or "Listening to Song" ([listening]: their
/// linked Spotify). Nothing when they're doing none of it.
class ActivityLine extends StatelessWidget {
  const ActivityLine({super.key, this.activity, this.streaming = false, this.live, this.listening, this.userId, this.api});
  final Activity? activity;
  final bool streaming;
  final LiveStream? live;
  final Listening? listening;

  /// Whose activity it is and the server to ask, for the program's own icon (as on their profile card). Without
  /// them, or while it loads, a plain one shows.
  final String? userId;
  final Api? api;

  /// Whether there's anything to show for these.
  static bool has(Activity? activity, bool streaming, LiveStream? live, [Listening? listening]) =>
      activity != null || streaming || live != null || listening != null;

  @override
  Widget build(BuildContext context) {
    final activity = this.activity;
    if (!has(activity, streaming, live, listening)) return const SizedBox.shrink();
    // Only music: what they're listening to, with a note in Spotify's green.
    if (activity == null && !streaming && live == null) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.music_note_rounded, size: 14, color: spotifyGreen),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              listening!.line,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: mutedText, fontSize: 12, height: 1.2),
            ),
          ),
        ],
      );
    }
    final onAir = streaming || live != null;
    final plain = Icon(
      onAir
          ? Icons.live_tv_rounded
          : activity!.kind == 'using'
          ? Icons.apps_rounded
          : Icons.sports_esports_rounded,
      size: 14,
      color: onAir ? danger : mutedText,
    );
    Widget picture(Uint8List png) => ClipRRect(
      borderRadius: BorderRadius.circular(3),
      child: Image.memory(png, width: 14, height: 14, filterQuality: FilterQuality.medium,
          gaplessPlayback: true, errorBuilder: (_, _, _) => plain),
    );
    final loading = onAir || api == null || userId == null ? null : activityIconOf(api!, userId!, activity!);
    final Widget icon;
    if (onAir) {
      icon = plain;
    } else if (activity!.icon case final mine?) {
      icon = picture(mine);
    } else if (loading != null) {
      icon = FutureBuilder<Uint8List?>(
        key: ValueKey(activity.iconId),
        future: loading,
        builder: (context, got) => got.data == null ? plain : picture(got.data!),
      );
    } else {
      icon = plain;
    }
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        icon,
        const SizedBox(width: 4),
        Flexible(
          child: Text(
            streaming
                ? activity != null && activity.kind != 'using'
                      ? 'Streaming ${activity.name}'
                      : 'Streaming now'
                : live != null
                ? 'Live on ${live!.site}'
                : activity!.kind == 'using'
                ? activity.name
                : 'Playing ${activity.name}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: mutedText, fontSize: 12, height: 1.2),
          ),
        ),
      ],
    );
  }
}

/// Spotify's own green, for "Listening on Spotify".
const spotifyGreen = Color(0xFF1DB954);

// Others' program icons, by their id (they don't change for an id), shared by the profile card and the small lines.
final _activityIcons = <String, Future<Uint8List?>>{};

/// The program icon of someone else's [activity] from the server (null when it has none; the future gives null when
/// it can't be had). Kept, so each icon is only fetched once.
Future<Uint8List?>? activityIconOf(Api api, String userId, Activity activity) {
  final id = activity.iconId;
  if (id == null) return null;
  if (_activityIcons.length > 100 && !_activityIcons.containsKey(id)) _activityIcons.clear();
  return _activityIcons[id] ??= api.activityIcon(userId, id).catchError((Object _) => null).then((png) {
    if (png == null) _activityIcons.remove(id); // a transient failure or a program that changed while loading
    return png;
  });
}

/// When a custom status clears itself: the choices, and how long each is from now (null: never).
List<(String, Duration?)> _clearChoices() {
  final now = DateTime.now();
  final midnight = DateTime(now.year, now.month, now.day + 1);
  return [
    ('Don’t clear', null),
    ('1 hour', const Duration(hours: 1)),
    ('4 hours', const Duration(hours: 4)),
    ('Today', midnight.difference(now)),
  ];
}

/// Asks for your custom status (an emoji, up to 60 characters of text, and when to clear it) and sets it.
Future<void> editCustomStatus(BuildContext context, AppState state) async {
  final had = state.user == null ? null : state.customStatusOf(state.user!);
  final text = TextEditingController(text: had?.text ?? '');
  var emoji = had?.emoji;
  var clear = 0; // which of _clearChoices
  // What was chosen (the emoji and the text; both empty clears it), or null if cancelled.
  final chosen = await showAppDialog<(String?, String)>(
    context: context,
    builder: (context) => DisposeWith([text], child: StatefulBuilder(
      builder: (context, setState) {
        final choices = _clearChoices();
        return AlertDialog(
          title: const Text('Set a custom status'),
          content: SizedBox(
            width: 360,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: text,
                  autofocus: true,
                  maxLength: 60,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: InputDecoration(
                    labelText: 'What’s happening?',
                    hintText: 'Playing a game, at work, back soon…',
                    prefixIcon: IconButton(
                      tooltip: emoji == null ? 'Add an emoji' : 'Change the emoji (right-click to remove)',
                      icon: emoji == null
                          ? const Icon(Icons.emoji_emotions_outlined)
                          : GestureDetector(
                              onSecondaryTap: () => setState(() => emoji = null),
                              onLongPress: () => setState(() => emoji = null),
                              child: EmojiGlyph(emoji!, size: 20),
                            ),
                      onPressed: () async {
                        // Your own emojis and those of your servers too (as <:name:id>, which show anywhere).
                        final picked = await pickEmoji(context, custom: true);
                        // A server's own as :name: can't show everywhere a status does.
                        if (picked != null && !picked.startsWith(':')) setState(() => emoji = picked);
                      },
                    ),
                  ),
                  onSubmitted: (_) => Navigator.pop(context, (emoji, text.text.trim())),
                ),
                const SizedBox(height: 4),
                const Text('CLEAR AFTER', style: TextStyle(color: mutedText, fontWeight: FontWeight.w700, fontSize: 12)),
                const SizedBox(height: 4),
                DropdownBox<int>(
                  value: clear,
                  isExpanded: true,
                  items: [
                    for (final (i, (label, _)) in choices.indexed) DropdownMenuItem(value: i, child: Text(label)),
                  ],
                  onChanged: (i) => setState(() => clear = i ?? 0),
                ),
              ],
            ),
          ),
          actions: [
            if (had != null)
              TextButton(
                onPressed: () => Navigator.pop(context, (null, '')),
                child: const Text('Clear status'),
              ),
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(context, (emoji, text.text.trim())), child: const Text('Save')),
          ],
        );
      },
    )),
  );
  if (chosen == null || !context.mounted) return;
  try {
    await state.setCustomStatus(emoji: chosen.$1, text: chosen.$2, clearAfter: _clearChoices()[clear].$2);
  } catch (e) {
    if (context.mounted) showError(context, e);
  }
}
