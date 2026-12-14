// Setting up a tickets channel (whoever can manage channels): the types of ticket people choose from, whether each
// person sees only their own tickets (a support desk), votes, words shown above the tickets, the roles that look after
// them, and whether the app's version and platform go with each ticket. Each server sets up its own.
import 'package:material_ui/material_ui.dart';

import '../api.dart';
import 'server_settings.dart' show roleColor;
import 'theme.dart';

/// A type's icon and colour (one of [TicketSettings.icons]).
(IconData, Color) ticketIcon(String icon) => switch (icon) {
  'bug' => (Icons.bug_report_outlined, const Color(0xFFE5534B)),
  'idea' => (Icons.lightbulb_outline, const Color(0xFFE3B341)),
  'question' => (Icons.help_outline, const Color(0xFF58A6FF)),
  'help' => (Icons.support_agent_rounded, const Color(0xFF3FB950)),
  'report' => (Icons.flag_outlined, const Color(0xFFF0883E)),
  'shop' => (Icons.shopping_bag_outlined, const Color(0xFFDB61A2)),
  'person' => (Icons.person_outline, const Color(0xFF79C0FF)),
  'shield' => (Icons.shield_outlined, const Color(0xFFA371F7)),
  'star' => (Icons.star_outline_rounded, const Color(0xFFE3B341)),
  'chat' => (Icons.chat_bubble_outline_rounded, const Color(0xFF56D4DD)),
  'tool' => (Icons.build_outlined, const Color(0xFF8B949E)),
  _ => (Icons.notes_rounded, const Color(0xFF9DA7B3)),
};

class _TypeDraft {
  _TypeDraft(TicketType type)
    : id = type.id,
      icon = type.icon,
      name = TextEditingController(text: type.name),
      hint = TextEditingController(text: type.hint);
  final String id;
  String icon;
  final TextEditingController name;
  final TextEditingController hint;
  TicketType get type => TicketType(id, name.text.trim(), icon: icon, hint: hint.text.trim());
  void dispose() {
    name.dispose();
    hint.dispose();
  }
}

/// Gives the saved settings, or null when cancelled.
Future<TicketSettings?> showTicketSettings(
  BuildContext context,
  Api api,
  String channelId,
  TicketSettings settings,
  Group? group,
) => showAppDialog<TicketSettings>(
  context: context,
  builder: (_) => _TicketSettingsDialog(api, channelId, settings, group),
);

class _TicketSettingsDialog extends StatefulWidget {
  const _TicketSettingsDialog(this.api, this.channelId, this.settings, this.group);
  final Api api;
  final String channelId;
  final TicketSettings settings;
  final Group? group;

  @override
  State<_TicketSettingsDialog> createState() => _TicketSettingsDialogState();
}

class _TicketSettingsDialogState extends State<_TicketSettingsDialog> {
  static const maxTypes = 10;
  late final types = [for (final t in widget.settings.types) _TypeDraft(t)];
  late final intro = TextEditingController(text: widget.settings.intro);
  late bool private = widget.settings.private;
  late bool votes = widget.settings.votes;
  late bool appInfo = widget.settings.appInfo;
  late Set<String> helpers = {...?widget.settings.helperRoles};
  bool saving = false;

  @override
  void dispose() {
    for (final t in types) {
      t.dispose();
    }
    intro.dispose();
    super.dispose();
  }

  void _useDefaults() => setState(() {
    for (final t in types) {
      t.dispose();
    }
    types
      ..clear()
      ..addAll([for (final t in TicketSettings.defaultTypes) _TypeDraft(t)]);
  });

  Future<void> _save() async {
    if (types.any((t) => t.name.text.trim().isEmpty)) return showMessage(context, 'Give each type a name.');
    setState(() => saving = true);
    try {
      final saved = await widget.api.setTicketSettings(
        widget.channelId,
        types: [for (final t in types) t.type],
        private: private,
        votes: votes,
        appInfo: appInfo,
        intro: intro.text.trim(),
        helperRoles: widget.group == null ? null : helpers.toList(),
      );
      if (mounted) Navigator.pop(context, saved);
    } catch (e) {
      if (mounted) {
        setState(() => saving = false);
        showError(context, e);
      }
    }
  }

  Widget _heading(String text) => Padding(
    padding: const EdgeInsets.only(top: 16, bottom: 6),
    child: Text(text, style: const TextStyle(fontWeight: FontWeight.w700)),
  );

  Widget _type(int i) {
    final t = types[i];
    final (icon, color) = ticketIcon(t.icon);
    return Padding(
      key: ObjectKey(t),
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          PopupMenuButton<String>(
            popUpAnimationStyle: popupMotion(context),
            tooltip: 'Icon',
            onSelected: (v) => setState(() => t.icon = v),
            itemBuilder: (_) => [
              for (final name in TicketSettings.icons)
                PopupMenuItem(
                  value: name,
                  child: Builder(
                    builder: (_) {
                      final (i, c) = ticketIcon(name);
                      return Icon(i, color: c);
                    },
                  ),
                ),
            ],
            child: Padding(padding: const EdgeInsets.all(12), child: Icon(icon, color: color)),
          ),
          Expanded(
            child: Column(
              children: [
                TextField(
                  controller: t.name,
                  maxLength: 30,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: const InputDecoration(labelText: 'Name', counterText: '', isDense: true),
                ),
                const SizedBox(height: 4),
                TextField(
                  controller: t.hint,
                  maxLength: 200,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: const InputDecoration(
                    labelText: 'What to write (optional)',
                    counterText: '',
                    isDense: true,
                  ),
                ),
              ],
            ),
          ),
          Column(
            children: [
              IconButton(
                tooltip: 'Move up',
                visualDensity: VisualDensity.compact,
                onPressed: i == 0 ? null : () => setState(() => types.insert(i - 1, types.removeAt(i))),
                icon: const Icon(Icons.arrow_upward_rounded, size: 18),
              ),
              IconButton(
                tooltip: 'Remove',
                visualDensity: VisualDensity.compact,
                onPressed: types.length <= 1
                    ? null
                    : () => setState(() {
                        types.removeAt(i);
                        // Disposed after this frame: the row still shows it while it goes.
                        WidgetsBinding.instance.addPostFrameCallback((_) => t.dispose());
                      }),
                icon: const Icon(Icons.delete_outline, size: 18),
              ),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final roles = widget.group?.roles ?? const <Role>[];
    return AlertDialog(
      title: const Text('Set up tickets'),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: intro,
                minLines: 2,
                maxLines: 6,
                maxLength: 1000,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(
                  labelText: 'Words above the tickets (optional)',
                  hintText: 'E.g. what to open a ticket for, and when you answer',
                  alignLabelWithHint: true,
                ),
              ),
              AppSwitchTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Private tickets'),
                subtitle: const Text(
                  'Each person sees only their own tickets. Moderators and the helper roles see them all.',
                  style: TextStyle(fontSize: 12),
                ),
                value: private,
                onChanged: (v) => setState(() => private = v),
              ),
              AppSwitchTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Votes'),
                subtitle: const Text('People vote for tickets; the most voted show first.', style: TextStyle(fontSize: 12)),
                value: votes,
                onChanged: (v) => setState(() => votes = v),
              ),
              AppSwitchTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Send app version and platform'),
                subtitle: const Text('Useful for bug reports.', style: TextStyle(fontSize: 12)),
                value: appInfo,
                onChanged: (v) => setState(() => appInfo = v),
              ),
              _heading('Types of ticket'),
              for (var i = 0; i < types.length; i++) _type(i),
              Wrap(
                spacing: 8,
                children: [
                  TextButton.icon(
                    onPressed: types.length >= maxTypes
                        ? null
                        : () => setState(() => types.add(_TypeDraft(const TicketType('', '')))),
                    icon: const Icon(Icons.add, size: 18),
                    label: const Text('Add type'),
                  ),
                  TextButton(onPressed: _useDefaults, child: const Text('Use the defaults')),
                ],
              ),
              if (widget.group != null) ...[
                _heading('Helper roles'),
                const Text(
                  'They set the status of tickets and see private ones, like moderators.',
                  style: TextStyle(fontSize: 12, color: mutedText),
                ),
                const SizedBox(height: 6),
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
                          selected: helpers.contains(role.id),
                          onSelected: (on) => setState(
                            () => helpers = {...helpers.where((id) => id != role.id), if (on) role.id},
                          ),
                        ),
                    ],
                  ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(onPressed: saving ? null : _save, child: const Text('Save')),
      ],
    );
  }
}
