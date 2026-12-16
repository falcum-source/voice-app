import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../state.dart';
import '../voice_library.dart';
import 'password_field.dart';
import 'profile_card.dart';
import 'theme.dart';

/// Appeals against the picture check removing a picture or video ([id]), with the person's words if they add any.
/// true once it's sent.
Future<bool> appealRemoval(BuildContext context, Api api, String id) async {
  final reason = await askText(
    context,
    title: 'Appeal',
    label: 'Why is it fine? (optional)',
    action: 'Send appeal',
    allowEmpty: true,
  );
  if (reason == null || !context.mounted) return false;
  try {
    await api.appeal(id, reason);
    if (context.mounted) showMessage(context, 'Appeal sent. We’ll email you what we decide.');
    return true;
  } catch (e) {
    if (context.mounted) showError(context, e);
    return false;
  }
}

Future<String?> askText(
  BuildContext context, {
  required String title,
  required String label,
  required String action,
  String initial = '',
  bool capitalize = false,
  bool obscure = false,
  Iterable<String>? autofillHints,
  bool allowEmpty = false,
}) {
  final field = TextEditingController(text: initial);
  // Whitespace can be part of a password, just as on the sign-in screen.
  String value() => obscure ? field.text : field.text.trim();
  return showAppDialog<String>(
    context: context,
    builder: (context) {
      void done() {
        final answer = value();
        if (answer.isNotEmpty || allowEmpty) Navigator.pop(context, answer);
      }

      return DisposeWith([field], child: AlertDialog(
        scrollable: true,
        insetPadding: const EdgeInsets.all(16),
        title: Text(title),
        content: obscure
            ? PasswordField(
                controller: field,
                label: label,
                autofocus: true,
                autofillHints: autofillHints,
                onSubmitted: (_) => done(),
              )
            : TextField(
                controller: field,
                autofocus: true,
                autofillHints: autofillHints,
                textCapitalization: capitalize ? TextCapitalization.characters : TextCapitalization.sentences,
                decoration: InputDecoration(labelText: label),
                onSubmitted: (_) => done(),
              ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          ValueListenableBuilder(
            valueListenable: field,
            builder: (_, _, _) => FilledButton(
              onPressed: allowEmpty || value().isNotEmpty ? done : null,
              child: Text(action),
            ),
          ),
        ],
      ));
    },
  );
}

Future<bool> confirm(BuildContext context, {required String title, required String message, required String action}) async {
  final sure = await showAppDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: Text(message),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: danger),
          onPressed: () => Navigator.pop(context, true),
          child: Text(action),
        ),
      ],
    ),
  );
  return sure ?? false;
}

/// "Join [roomName]?" before joining a voice room, with "Don't ask again" (which turns
/// [AppState.askBeforeJoining] off; Voice & audio settings turns it back on).
Future<bool> confirmJoinVoice(BuildContext context, AppState state, String roomName) async {
  // Once the confirmation is visible, use the decision time to load
  // Windows plugins. No room is joined and no microphone is opened.
  if (!VoiceLibrary.loaded) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (context.mounted) unawaited(VoiceLibrary.load());
    });
  }
  var dontAsk = false;
  final sure = await showAppDialog<bool>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setLocal) => AlertDialog(
        title: Text('Join $roomName?'),
        content: SizedBox(
          width: 320,
          child: CheckboxListTile(
            value: dontAsk,
            onChanged: (on) => setLocal(() => dontAsk = on ?? false),
            title: const Text('Don’t ask again'),
            subtitle: const Text('You can turn this back on in Voice & audio settings.'),
            controlAffinity: ListTileControlAffinity.leading,
            contentPadding: EdgeInsets.zero,
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Join')),
        ],
      ),
    ),
  );
  if (sure == true && dontAsk) await state.setAskBeforeJoining(false);
  return sure ?? false;
}

/// Someone's profile card (see profile_card.dart). [server]: the server they were clicked in, whose owner can remove or
/// ban them from it; [groupChat]: the group chat they were clicked in, whose owner can remove them.
/// [above]: the box it was opened from, for the card to open up out of (your bar at the bottom).
Future<void> personMenu(
  BuildContext context,
  AppState state,
  User person, {
  Group? server,
  DmChat? groupChat,
  Rect? above,
}) => showProfile(context, state, person, server: server, groupChat: groupChat, above: above);

/// Asks before restricting [name] (profile cards and the friends list).
Future<bool> confirmRestrict(BuildContext context, String name) => confirm(
  context,
  title: 'Restrict $name?',
  message: 'Their messages go to Restricted in Privacy & Security, without a notification. They can’t see when you’re '
      'online, what you’re doing, or when you’ve read their messages. They won’t know.',
  action: 'Restrict',
);
