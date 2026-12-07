import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../state.dart';
import 'password_field.dart';
import 'theme.dart';

Future<String?> askText(
  BuildContext context, {
  required String title,
  required String label,
  required String action,
  String initial = '',
  bool capitalize = false,
  bool obscure = false,
}) {
  final field = TextEditingController(text: initial);
  return showDialog<String>(
    context: context,
    builder: (context) {
      void done() {
        final value = field.text.trim();
        if (value.isNotEmpty) Navigator.pop(context, value);
      }

      return AlertDialog(
        title: Text(title),
        content: obscure
            ? PasswordField(controller: field, label: label, autofocus: true, onSubmitted: (_) => done())
            : TextField(
                controller: field,
                autofocus: true,
                textCapitalization: capitalize ? TextCapitalization.characters : TextCapitalization.sentences,
                decoration: InputDecoration(labelText: label),
                onSubmitted: (_) => done(),
              ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(onPressed: done, child: Text(action)),
        ],
      );
    },
  );
}

Future<bool> confirm(BuildContext context, {required String title, required String message, required String action}) async {
  final sure = await showDialog<bool>(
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

/// Someone else's options: block (you stop hearing them), report (sent to the app's moderators), and for the group
/// owner, remove or ban them from the group.
Future<void> personMenu(BuildContext context, AppState state, User person) async {
  final group = state.group;
  final blocked = state.isBlocked(person.id);
  final choice = await showModalBottomSheet<String>(
    context: context,
    builder: (context) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            leading: Avatar(person.username),
            title: Text(person.username, style: const TextStyle(fontWeight: FontWeight.w700)),
          ),
          const Divider(height: 1),
          if (!state.friends.has(person.id) && !blocked)
            ListTile(
              leading: const Icon(Icons.person_add_alt_1_outlined),
              title: Text(state.friends.asked(person.id) ? 'Friend request sent' : 'Add friend'),
              enabled: !state.friends.asked(person.id),
              onTap: () => Navigator.pop(context, 'friend'),
            ),
          ListTile(
            leading: Icon(blocked ? Icons.volume_up_outlined : Icons.block),
            title: Text(blocked ? 'Unblock' : 'Block'),
            subtitle: Text(blocked ? 'Hear them again' : 'You won’t hear them in voice'),
            onTap: () => Navigator.pop(context, 'block'),
          ),
          ListTile(
            leading: const Icon(Icons.flag_outlined),
            title: const Text('Report'),
            onTap: () => Navigator.pop(context, 'report'),
          ),
          if (group != null && group.isOwner) ...[
            ListTile(
              leading: const Icon(Icons.person_remove_outlined, color: danger),
              title: const Text('Remove from group', style: TextStyle(color: danger)),
              onTap: () => Navigator.pop(context, 'remove'),
            ),
            ListTile(
              leading: const Icon(Icons.gavel, color: danger),
              title: const Text('Ban from group', style: TextStyle(color: danger)),
              subtitle: const Text('Removed and can’t rejoin'),
              onTap: () => Navigator.pop(context, 'ban'),
            ),
          ],
        ],
      ),
    ),
  );
  if (!context.mounted || choice == null) return;
  try {
    switch (choice) {
      case 'friend':
        final message = await state.addFriend(person.username);
        if (context.mounted) showMessage(context, message);
      case 'block':
        await state.setBlocked(person.id, !blocked);
        if (context.mounted) showMessage(context, blocked ? '${person.username} unblocked' : '${person.username} blocked');
      case 'report':
        final reason = await askText(context, title: 'Report ${person.username}', label: 'What happened?', action: 'Send report');
        if (reason == null) return;
        await state.api.report(person.id, reason, groupId: group?.id);
        if (context.mounted) {
          final alsoBlock =
              !blocked &&
              await confirm(context, title: 'Report sent', message: 'Thanks. Block ${person.username} too?', action: 'Block');
          if (alsoBlock) await state.setBlocked(person.id, true);
        }
      case 'remove' || 'ban':
        if (group == null) return;
        final ban = choice == 'ban';
        if (!await confirm(
          context,
          title: '${ban ? 'Ban' : 'Remove'} ${person.username}?',
          message: ban ? 'They are removed and can’t rejoin, even with a new code.' : 'They can rejoin with an invite code.',
          action: ban ? 'Ban' : 'Remove',
        )) {
          return;
        }
        await state.api.removeMember(group.id, person.id, ban: ban);
        await state.reloadGroup();
    }
  } catch (e) {
    if (context.mounted) showError(context, e);
  }
}
