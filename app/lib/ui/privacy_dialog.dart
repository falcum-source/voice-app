// Making a voice room or a category private: only some roles see it (and, for a category, the channels and rooms in
// it). The server keeps private places from everyone else; the owner, admins and people who can manage channels
// always see them. For a voice room, who can join it is set apart: everyone who sees it, or only some roles.
import 'package:material_ui/material_ui.dart';

import '../api.dart';
import 'server_settings.dart' show roleColor;
import 'theme.dart';

/// Gives `(roles: ..., join: ...)`: the role ids it's private to, or null for everyone; and for a voice room, the role
/// ids that can join it, or null for everyone who sees it. Null (nothing) when cancelled.
class PrivacyDialog extends StatefulWidget {
  const PrivacyDialog({
    super.key,
    required this.group,
    required this.title,
    required this.category,
    this.roles,
    this.join,
    this.inside,
  });
  final Group group;
  final String title;

  /// A category (its channels and rooms go with it) rather than a voice room.
  final bool category;

  /// The roles it's private to now (null: everyone).
  final List<String>? roles;

  /// A voice room's roles that can join it now (null: everyone who sees it).
  final List<String>? join;

  /// A voice room in a private category: that category, which limits who sees it as well.
  final ChannelCategory? inside;

  @override
  State<PrivacyDialog> createState() => _PrivacyDialogState();
}

class _PrivacyDialogState extends State<PrivacyDialog> {
  late Set<String>? chosen = widget.roles?.toSet();
  late Set<String>? join = widget.join?.toSet();

  /// Choosing roles for one part: [everyone] or only the roles picked.
  Widget _part(String title, String everyone, Widget? onlyIcon, String only, Set<String>? picked, void Function(Set<String>?) change) {
    final roles = widget.group.roles;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
        const SizedBox(height: 6),
        SegmentedButton<bool>(
          showSelectedIcon: false,
          segments: [
            ButtonSegment(value: false, label: Text(everyone)),
            ButtonSegment(value: true, icon: onlyIcon, label: Text(only)),
          ],
          selected: {picked != null},
          onSelectionChanged: (v) => change(v.first ? (picked ?? <String>{}) : null),
        ),
        if (picked != null) ...[
          const SizedBox(height: 10),
          if (roles.isEmpty)
            const Text('This server has no roles yet. Make them in Server settings → Roles.', style: TextStyle(color: mutedText))
          else
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final role in roles)
                  FilterChip(
                    label: Text(role.name),
                    avatar: CircleAvatar(backgroundColor: roleColor(role.color), radius: 6),
                    selected: picked.contains(role.id),
                    onSelected: (on) => change({...picked.where((id) => id != role.id), if (on) role.id}),
                  ),
              ],
            ),
          if (roles.isNotEmpty && picked.isEmpty)
            const Padding(
              padding: EdgeInsets.only(top: 6),
              child: Text('No role chosen: only the people below can.', style: TextStyle(color: mutedText, fontSize: 12)),
            ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _part(
                widget.category ? 'Who can see this category' : 'Who can see this room',
                'Everyone',
                const Icon(Icons.lock_outline, size: 16),
                'Private',
                chosen,
                (v) => setState(() => chosen = v),
              ),
              if (!widget.category) ...[
                const SizedBox(height: 20),
                _part(
                  'Who can join this room',
                  'Everyone who sees it',
                  null,
                  'Only some roles',
                  join,
                  (v) => setState(() => join = v),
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
        FilledButton(
          onPressed: () => Navigator.pop(context, (roles: chosen?.toList(), join: widget.category ? null : join?.toList())),
          child: const Text('Save'),
        ),
      ],
    );
  }
}

/// The category [categoryId] names in [group], if any.
ChannelCategory? categoryIn(Group group, String? categoryId) =>
    categoryId == null ? null : group.categories.where((c) => c.id == categoryId).firstOrNull;
