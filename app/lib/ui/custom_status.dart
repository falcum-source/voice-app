// Custom statuses: the short line (an emoji and a few words, "🎮 Playing Valorant") people set to show under their name
// on their profile card, in member, friend and DM lists, and in their own bar at the bottom left.
import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../state.dart';
import 'emoji_picker.dart';
import 'theme.dart';

/// A custom status as one small, muted line (nothing when there's none or its time is up).
class CustomStatusLine extends StatelessWidget {
  const CustomStatusLine(this.status, {super.key, this.fontSize = 12});
  final CustomStatus? status;
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    final label = status == null || status!.expired ? '' : status!.label;
    if (label.isEmpty) return const SizedBox.shrink();
    return Text(
      label,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(color: mutedText, fontSize: fontSize, height: 1.2),
    );
  }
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
                              child: Text(emoji!, style: const TextStyle(fontSize: 20)),
                            ),
                      onPressed: () async {
                        final picked = await pickEmoji(context);
                        // A server's own emoji (:name:) can't show everywhere a status does: only ordinary ones.
                        if (picked != null && !picked.startsWith(':')) setState(() => emoji = picked);
                      },
                    ),
                  ),
                  onSubmitted: (_) => Navigator.pop(context, (emoji, text.text.trim())),
                ),
                const SizedBox(height: 4),
                const Text('CLEAR AFTER', style: TextStyle(color: mutedText, fontWeight: FontWeight.w700, fontSize: 12)),
                const SizedBox(height: 4),
                DropdownButton<int>(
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
