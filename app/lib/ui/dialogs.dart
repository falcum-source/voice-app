import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../state.dart';
import 'password_field.dart';
import 'profile_card.dart';
import 'theme.dart';

Future<String?> askText(
  BuildContext context, {
  required String title,
  required String label,
  required String action,
  String initial = '',
  bool capitalize = false,
  bool obscure = false,
  bool allowEmpty = false,
}) {
  final field = TextEditingController(text: initial);
  return showAppDialog<String>(
    context: context,
    builder: (context) {
      void done() {
        final value = field.text.trim();
        if (value.isNotEmpty || allowEmpty) Navigator.pop(context, value);
      }

      return DisposeWith([field], child: AlertDialog(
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

/// Someone's profile card (see profile_card.dart). [server]: the server they were clicked in, whose owner can remove or
/// ban them from it; [groupChat]: the group chat they were clicked in, whose owner can remove them.
Future<void> personMenu(BuildContext context, AppState state, User person, {Group? server, DmChat? groupChat}) =>
    showProfile(context, state, person, server: server, groupChat: groupChat);
