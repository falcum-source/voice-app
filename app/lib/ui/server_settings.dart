// A server's settings, for its owner: its name, roles (made, coloured, ordered, given to people, or given to everyone
// who joins), and the messages posted when someone joins or leaves.
import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../main.dart';
import '../state.dart';
import 'dialogs.dart';
import 'settings_screen.dart';
import 'theme.dart';

/// The colours a role can have.
const roleColors = [
  0x99AAB5, 0x1ABC9C, 0x2ECC71, 0x3498DB, 0x9B59B6, 0xE91E63, //
  0xF1C40F, 0xE67E22, 0xE74C3C, 0x95A5A6, 0x607D8B, 0xC9F569,
];

Color roleColor(int rgb) => Color(0xFF000000 | rgb);

void openServerSettings(BuildContext context) =>
    Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const ServerSettingsScreen()));

/// Server settings look like your own Settings: a short list of sections, each opening its own page.
class ServerSettingsScreen extends StatelessWidget {
  const ServerSettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    void open(Widget page) => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => page));
    return _OwnerPage(
      title: 'Server settings',
      sections: (state, group) => [
        SettingsSection(group.name, [
          SettingsNavRow(icon: Icons.dns_outlined, title: 'Overview', onTap: () => open(const _OverviewSettings())),
          SettingsNavRow(icon: Icons.sell_outlined, title: 'Roles', onTap: () => open(const _RoleSettings())),
          SettingsNavRow(icon: Icons.people_alt_outlined, title: 'Members', onTap: () => open(const _MemberSettings())),
          SettingsNavRow(
            icon: Icons.waving_hand_outlined,
            title: 'Welcome & goodbye',
            onTap: () => open(const _NoticeSettings()),
          ),
        ]),
      ],
    );
  }
}

/// A server settings page; only the server's owner sees its settings.
class _OwnerPage extends StatelessWidget {
  const _OwnerPage({required this.title, required this.sections});
  final String title;
  final List<Widget> Function(AppState state, Group group) sections;

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    return SettingsPage(
      title: title,
      builder: () {
        final group = state.group;
        if (group == null || !group.isOwner) {
          return const [
            Padding(
              padding: EdgeInsets.all(32),
              child: Center(
                child: Text('Only the server’s owner can change its settings.', style: TextStyle(color: mutedText)),
              ),
            ),
          ];
        }
        return sections(state, group);
      },
    );
  }
}

/// The server's name.
class _OverviewSettings extends StatelessWidget {
  const _OverviewSettings();

  @override
  Widget build(BuildContext context) => _OwnerPage(
    title: 'Overview',
    sections: (state, group) => [
      SettingsSection('Server', [
        ListTile(
          leading: const Icon(Icons.dns_outlined),
          title: const Text('Server name'),
          subtitle: Text(group.name),
          trailing: const Icon(Icons.edit_outlined, color: mutedText),
          onTap: () => _rename(context, state, group),
        ),
      ]),
    ],
  );

  Future<void> _rename(BuildContext context, AppState state, Group group) async {
    final name = await askText(context, title: 'Rename server', label: 'Server name', initial: group.name, action: 'Save');
    if (name == null) return;
    try {
      await state.api.renameGroup(group.id, name);
      await state.refreshGroups();
      await state.reloadGroup();
    } catch (e) {
      if (context.mounted) showError(context, e);
    }
  }
}

/// Making, colouring, ordering and deleting roles.
class _RoleSettings extends StatelessWidget {
  const _RoleSettings();

  @override
  Widget build(BuildContext context) => _OwnerPage(
    title: 'Roles',
    sections: (state, group) => [
      SettingsSection('Roles — ${group.roles.length}', [
        for (final (i, role) in group.roles.indexed)
          _RoleRow(state, group, role, canMoveUp: i > 0, canMoveDown: i < group.roles.length - 1),
        ListTile(
          leading: const Icon(Icons.add, color: accent),
          title: const Text('Create a role', style: TextStyle(color: accent, fontWeight: FontWeight.w600)),
          subtitle: group.roles.isEmpty
              ? const Text('Give people roles to show who’s who. Names show in their highest role’s colour.')
              : null,
          onTap: () => _createRole(context, state, group),
        ),
      ]),
    ],
  );

  Future<void> _createRole(BuildContext context, AppState state, Group group) async {
    final made = await editRole(context);
    if (made == null) return;
    try {
      state.setGroup(await state.api.createRole(group.id, made.name, made.color, auto: made.auto));
    } catch (e) {
      if (context.mounted) showError(context, e);
    }
  }
}

/// Everyone in the server, and their roles.
class _MemberSettings extends StatelessWidget {
  const _MemberSettings();

  @override
  Widget build(BuildContext context) => _OwnerPage(
    title: 'Members',
    sections: (state, group) => [
      SettingsSection('Members — ${group.members.length} · tap someone to give them roles', [
        for (final m in group.members) _MemberRow(state, group, m),
      ]),
    ],
  );
}

/// The messages posted when someone joins or leaves.
class _NoticeSettings extends StatelessWidget {
  const _NoticeSettings();

  @override
  Widget build(BuildContext context) => _OwnerPage(
    title: 'Welcome & goodbye',
    sections: (state, group) {
      final settings = group.settings ?? ServerSettings();
      return [
        SettingsSection('When someone joins', [
          _NoticeSetting(
            key: ValueKey('join-${group.id}'),
            state: state,
            group: group,
            channelId: settings.welcomeChannelId,
            text: settings.welcomeText,
            channelKey: 'welcomeChannelId',
            textKey: 'welcomeText',
            label: 'Post a welcome message',
          ),
        ]),
        SettingsSection('When someone leaves', [
          _NoticeSetting(
            key: ValueKey('leave-${group.id}'),
            state: state,
            group: group,
            channelId: settings.goodbyeChannelId,
            text: settings.goodbyeText,
            channelKey: 'goodbyeChannelId',
            textKey: 'goodbyeText',
            label: 'Post a goodbye message',
          ),
        ]),
      ];
    },
  );
}

/// A role in the list: its colour, name, whether it's automatic, and a menu to edit, move or delete it.
class _RoleRow extends StatelessWidget {
  const _RoleRow(this.state, this.group, this.role, {required this.canMoveUp, required this.canMoveDown});
  final AppState state;
  final Group group;
  final Role role;
  final bool canMoveUp;
  final bool canMoveDown;

  @override
  Widget build(BuildContext context) {
    final count = group.members.where((m) => m.roleIds.contains(role.id)).length;
    return ListTile(
      leading: CircleAvatar(radius: 10, backgroundColor: roleColor(role.color)),
      title: Text(role.name, style: TextStyle(color: roleColor(role.color), fontWeight: FontWeight.w700)),
      subtitle: Text(
        '${count == 1 ? '1 member' : '$count members'}${role.auto ? ' · given to everyone who joins' : ''}',
        style: const TextStyle(color: mutedText),
      ),
      onTap: () => _edit(context),
      trailing: PopupMenuButton<String>(
        tooltip: 'Role options',
        onSelected: (choice) => switch (choice) {
          'edit' => _edit(context),
          'up' => _move(context, -1),
          'down' => _move(context, 1),
          _ => _delete(context),
        },
        itemBuilder: (_) => [
          const PopupMenuItem(value: 'edit', child: ListTile(leading: Icon(Icons.edit_outlined), title: Text('Edit'))),
          if (canMoveUp)
            const PopupMenuItem(value: 'up', child: ListTile(leading: Icon(Icons.arrow_upward), title: Text('Move up'))),
          if (canMoveDown)
            const PopupMenuItem(value: 'down', child: ListTile(leading: Icon(Icons.arrow_downward), title: Text('Move down'))),
          const PopupMenuItem(
            value: 'delete',
            child: ListTile(
              leading: Icon(Icons.delete_outline, color: danger),
              title: Text('Delete', style: TextStyle(color: danger)),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _edit(BuildContext context) async {
    final changed = await editRole(context, role: role);
    if (changed == null) return;
    try {
      state.setGroup(await state.api.updateRole(role.id, name: changed.name, color: changed.color, auto: changed.auto));
    } catch (e) {
      if (context.mounted) showError(context, e);
    }
  }

  Future<void> _move(BuildContext context, int by) async {
    final ids = [for (final r in group.roles) r.id];
    final from = ids.indexOf(role.id);
    ids
      ..removeAt(from)
      ..insert(from + by, role.id);
    try {
      state.setGroup(await state.api.orderRoles(group.id, ids));
    } catch (e) {
      if (context.mounted) showError(context, e);
    }
  }

  Future<void> _delete(BuildContext context) async {
    final sure = await confirm(
      context,
      title: 'Delete ${role.name}?',
      message: 'Everyone who has it loses it.',
      action: 'Delete',
    );
    if (!sure) return;
    try {
      state.setGroup(await state.api.deleteRole(role.id));
    } catch (e) {
      if (context.mounted) showError(context, e);
    }
  }
}

/// A role's name, colour and whether newcomers get it, as chosen in [editRole].
typedef RoleChoice = ({String name, int color, bool auto});

/// Asks for a role's name, colour and whether everyone who joins gets it. Null when cancelled.
Future<RoleChoice?> editRole(BuildContext context, {Role? role}) {
  final name = TextEditingController(text: role?.name ?? '');
  var color = role?.color ?? roleColors[3];
  var auto = role?.auto ?? false;
  return showDialog<RoleChoice>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) {
        void save() {
          final words = name.text.trim();
          if (words.isEmpty) return;
          Navigator.pop(context, (name: words, color: color, auto: auto));
        }

        return AlertDialog(
          title: Text(role == null ? 'Create a role' : 'Edit role'),
          content: SizedBox(
            width: 360,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: name,
                  autofocus: true,
                  maxLength: 32,
                  textCapitalization: TextCapitalization.words,
                  decoration: const InputDecoration(labelText: 'Role name'),
                  onChanged: (_) => setState(() {}),
                  onSubmitted: (_) => save(),
                ),
                const SizedBox(height: 8),
                const Text('Colour', style: TextStyle(color: mutedText, fontSize: 13)),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    for (final c in roleColors)
                      Semantics(
                        button: true,
                        selected: c == color,
                        label: '#${c.toRadixString(16).padLeft(6, '0')}',
                        child: InkWell(
                          customBorder: const CircleBorder(),
                          onTap: () => setState(() => color = c),
                          child: Container(
                            width: 32,
                            height: 32,
                            decoration: BoxDecoration(
                              color: roleColor(c),
                              shape: BoxShape.circle,
                              border: Border.all(color: c == color ? Colors.white : Colors.transparent, width: 3),
                            ),
                            child: c == color ? const Icon(Icons.check, size: 18, color: Colors.black) : null,
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: auto,
                  onChanged: (on) => setState(() => auto = on),
                  title: const Text('Give to everyone who joins'),
                  subtitle: const Text('New members get this role automatically.'),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
            FilledButton(onPressed: name.text.trim().isEmpty ? null : save, child: Text(role == null ? 'Create' : 'Save')),
          ],
        );
      },
    ),
  );
}

/// A member, their name in their highest role's colour, and their roles. Tapping lets the owner pick their roles.
class _MemberRow extends StatelessWidget {
  const _MemberRow(this.state, this.group, this.member);
  final AppState state;
  final Group group;
  final User member;

  @override
  Widget build(BuildContext context) {
    final roles = group.rolesOf(member);
    final color = group.colorOf(member.id);
    return ListTile(
      leading: Avatar(member.username, size: 36),
      title: Text(
        member.username + (member.id == group.ownerId ? '  (owner)' : ''),
        style: TextStyle(fontWeight: FontWeight.w600, color: color == null ? null : roleColor(color)),
      ),
      subtitle: roles.isEmpty
          ? const Text('No roles', style: TextStyle(color: mutedText))
          : Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Wrap(spacing: 6, runSpacing: 4, children: [for (final r in roles) RoleChip(r)]),
            ),
      trailing: group.roles.isEmpty ? null : const Icon(Icons.chevron_right, color: mutedText),
      onTap: group.roles.isEmpty ? null : () => _pickRoles(context),
    );
  }

  Future<void> _pickRoles(BuildContext context) async {
    final chosen = {...member.roleIds};
    final save = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (context) => StatefulBuilder(
        builder: (context, setState) => SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .8),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
                  child: Text('${member.username}’s roles', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                ),
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    children: [
                      for (final r in group.roles)
                        CheckboxListTile(
                          value: chosen.contains(r.id),
                          onChanged: (on) => setState(() => on == true ? chosen.add(r.id) : chosen.remove(r.id)),
                          secondary: CircleAvatar(radius: 9, backgroundColor: roleColor(r.color)),
                          title: Text(r.name, style: TextStyle(color: roleColor(r.color), fontWeight: FontWeight.w600)),
                        ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Save')),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (save != true) return;
    try {
      // Kept in the server's role order.
      final ids = [for (final r in group.roles) if (chosen.contains(r.id)) r.id];
      state.setGroup(await state.api.setMemberRoles(group.id, member.id, ids));
    } catch (e) {
      if (context.mounted) showError(context, e);
    }
  }
}

/// A role's name in a small pill of its colour.
class RoleChip extends StatelessWidget {
  const RoleChip(this.role, {super.key});
  final Role role;

  @override
  Widget build(BuildContext context) {
    final color = roleColor(role.color);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: .16),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withValues(alpha: .5)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          CircleAvatar(radius: 4, backgroundColor: color),
          const SizedBox(width: 5),
          Text(role.name, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
        ],
      ),
    );
  }
}

/// Turns a join or leave message on or off, and sets its channel and its words.
class _NoticeSetting extends StatefulWidget {
  const _NoticeSetting({
    super.key,
    required this.state,
    required this.group,
    required this.channelId,
    required this.text,
    required this.channelKey,
    required this.textKey,
    required this.label,
  });
  final AppState state;
  final Group group;
  final String? channelId;
  final String text;
  final String channelKey;
  final String textKey;
  final String label;

  @override
  State<_NoticeSetting> createState() => _NoticeSettingState();
}

class _NoticeSettingState extends State<_NoticeSetting> {
  late final words = TextEditingController(text: widget.text);
  bool busy = false;

  Group get group => widget.group;

  @override
  void didUpdateWidget(_NoticeSetting old) {
    super.didUpdateWidget(old);
    // Saved elsewhere (or on another device): show the new words unless you're editing them.
    if (old.text != widget.text && words.text == old.text) words.text = widget.text;
  }

  @override
  void dispose() {
    words.dispose();
    super.dispose();
  }

  Future<void> _save(Map<String, Object?> changes) async {
    setState(() => busy = true);
    try {
      widget.state.setGroup(await widget.state.api.saveServerSettings(group.id, changes));
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final on = widget.channelId != null && group.channels.any((c) => c.id == widget.channelId);
    final edited = words.text.trim() != widget.text;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SwitchListTile(
            value: on,
            title: Text(widget.label),
            onChanged: busy || group.channels.isEmpty
                ? null
                : (value) => _save({widget.channelKey: value ? group.channels.first.id : null}),
          ),
          if (on)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  DropdownButtonFormField<String>(
                    key: ValueKey(widget.channelId),
                    initialValue: widget.channelId,
                    decoration: const InputDecoration(labelText: 'Channel'),
                    items: [
                      for (final c in group.channels) DropdownMenuItem(value: c.id, child: Text('# ${c.name}')),
                    ],
                    onChanged: busy ? null : (id) => _save({widget.channelKey: id}),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: words,
                    maxLength: 300,
                    minLines: 1,
                    maxLines: 3,
                    decoration: const InputDecoration(
                      labelText: 'Message',
                      helperText: '{user} becomes their name, {server} the server’s name.',
                    ),
                    onChanged: (_) => setState(() {}),
                  ),
                  if (edited)
                    Align(
                      alignment: Alignment.centerRight,
                      child: FilledButton(
                        onPressed: busy || words.text.trim().isEmpty ? null : () => _save({widget.textKey: words.text.trim()}),
                        child: const Text('Save message'),
                      ),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
