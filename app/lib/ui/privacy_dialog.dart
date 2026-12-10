// Making a voice room or a category private: only some roles see it (and, for a category, the channels and rooms in
// it). The server keeps private places from everyone else; the owner, admins and people who can manage channels
// always see them.
import 'package:material_ui/material_ui.dart';

import '../api.dart';
import 'server_settings.dart' show roleColor;
import 'theme.dart';

/// Gives `(roles: ...)`: the role ids it's private to, or null for everyone. Null (nothing) when cancelled.
class PrivacyDialog extends StatefulWidget {
  const PrivacyDialog({super.key, required this.group, required this.title, required this.category, this.roles, this.inside});
  final Group group;
  final String title;

  /// A category (its channels and rooms go with it) rather than a voice room.
  final bool category;

  /// The roles it's private to now (null: everyone).
  final List<String>? roles;

  /// A voice room in a private category: that category, which limits who sees it as well.
  final ChannelCategory? inside;

  @override
  State<PrivacyDialog> createState() => _PrivacyDialogState();
}

class _PrivacyDialogState extends State<PrivacyDialog> {
  late Set<String>? chosen = widget.roles?.toSet();

  @override
  Widget build(BuildContext context) {
    final roles = widget.group.roles;
    final chosen = this.chosen;
    return AlertDialog(
      title: Text(widget.title),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                widget.category ? 'Who can see this category' : 'Who can see and join this room',
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 6),
              SegmentedButton<bool>(
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(value: false, label: Text('Everyone')),
                  ButtonSegment(value: true, icon: Icon(Icons.lock_outline, size: 16), label: Text('Private')),
                ],
                selected: {chosen != null},
                onSelectionChanged: (v) => setState(() => this.chosen = v.first ? (chosen ?? <String>{}) : null),
              ),
              if (chosen != null) ...[
                const SizedBox(height: 10),
                if (roles.isEmpty)
                  const Text(
                    'This server has no roles yet. Make them in Server settings → Roles.',
                    style: TextStyle(color: mutedText),
                  )
                else
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final role in roles)
                        FilterChip(
                          label: Text(role.name),
                          avatar: CircleAvatar(backgroundColor: roleColor(role.color), radius: 6),
                          selected: chosen.contains(role.id),
                          onSelected: (on) => setState(
                            () => this.chosen = {...chosen.where((id) => id != role.id), if (on) role.id},
                          ),
                        ),
                    ],
                  ),
                if (roles.isNotEmpty && chosen.isEmpty)
                  const Padding(
                    padding: EdgeInsets.only(top: 6),
                    child: Text('No role chosen: only the people below can.', style: TextStyle(color: mutedText, fontSize: 12)),
                  ),
              ],
              const SizedBox(height: 16),
              if (widget.category)
                const Text(
                  'The channels and voice rooms in a private category are private too: only these roles see them.',
                  style: TextStyle(color: mutedText, fontSize: 12),
                ),
              if (widget.inside case final inside? when inside.viewRoles != null)
                Text(
                  'It’s in ${inside.name}, which is private: only people who can see that category see it.',
                  style: const TextStyle(color: mutedText, fontSize: 12),
                ),
              const SizedBox(height: 6),
              const Text(
                'The server’s owner, admins and people who can manage channels can always see and join.',
                style: TextStyle(color: mutedText, fontSize: 12),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(context, (roles: chosen?.toList())), child: const Text('Save')),
      ],
    );
  }
}

/// The category [categoryId] names in [group], if any.
ChannelCategory? categoryIn(Group group, String? categoryId) =>
    categoryId == null ? null : group.categories.where((c) => c.id == categoryId).firstOrNull;
