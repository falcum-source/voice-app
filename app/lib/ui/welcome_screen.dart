import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../state.dart';
import 'custom_emoji.dart' show ServerAvatar;
import 'home_screen.dart' show openChannel;
import 'privacy_dialog.dart' show categoryIn;
import 'theme.dart';

Future<void> showWelcomeScreen(
  BuildContext context,
  AppState state,
  WelcomeScreen? screen, {
  bool preview = false,
}) async {
  final group = state.group;
  if (group == null || screen == null) return;
  final picked = await showAppDialog<String>(
    context: context,
    builder: (dialog) => AlertDialog(
      scrollable: true,
      icon: Center(
        child: ServerAvatar(group.id, group.name, icon: group.icon, size: 64),
      ),
      title: Text('Welcome to ${group.name}'),
      content: SizedBox(
        width: 380,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(screen.greeting),
            if (screen.rules.isNotEmpty) ...[
              const SizedBox(height: 20),
              Text(
                'Server rules',
                style: Theme.of(dialog).textTheme.titleMedium,
              ),
              Text(screen.rules),
            ],
            if (screen.channels.isNotEmpty) ...[
              const SizedBox(height: 20),
              Text('Start here', style: Theme.of(dialog).textTheme.titleMedium),
              for (final id in screen.channels)
                for (final channel in group.channels.where((c) => c.id == id))
                  TextButton.icon(
                    icon: const Icon(Icons.tag),
                    label: Text(channel.name),
                    onPressed: () => Navigator.pop(dialog, id),
                  ),
            ],
          ],
        ),
      ),
      actions: [
        FilledButton(
          onPressed: () => Navigator.pop(dialog),
          child: Text(preview ? 'Close preview' : 'Continue'),
        ),
      ],
    ),
  );
  if (preview ||
      picked == null ||
      !context.mounted ||
      state.group?.id != group.id) {
    return;
  }
  final channel = state.group!.channels
      .where((c) => c.id == picked)
      .firstOrNull;
  if (channel != null) openChannel(context, state, channel);
}

class WelcomeEditor extends StatefulWidget {
  const WelcomeEditor(this.state, this.group, {super.key});
  final AppState state;
  final Group group;

  @override
  State<WelcomeEditor> createState() => _WelcomeEditorState();
}

class _WelcomeEditorState extends State<WelcomeEditor> {
  late final original = widget.group.settings?.welcomeScreen;
  late bool enabled = original != null;
  late String greeting = original?.greeting ?? '';
  late String rules = original?.rules ?? '';
  late final channels = <String>{...?original?.channels};
  bool saving = false;

  WelcomeScreen get screen =>
      WelcomeScreen(greeting.trim(), rules.trim(), channels.toList());

  Future<void> save() async {
    setState(() => saving = true);
    try {
      final state = widget.state;
      final updated = await state.api.saveServerSettings(widget.group.id, {
        'welcomeScreen': enabled ? screen.toJson() : null,
      });
      if (state.group?.id == updated.id) state.setGroup(updated);
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (!mounted) return;
      setState(() => saving = false);
      showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final group = widget.group;
    final valid = greeting.trim().isNotEmpty;
    return Scaffold(
      appBar: AppBar(title: const Text('Welcome screen')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 620),
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Welcome new members'),
                subtitle: const Text(
                  'Show a private greeting when someone joins by invite link or code.',
                ),
                value: enabled,
                onChanged: saving ? null : (on) => setState(() => enabled = on),
              ),
              if (enabled) ...[
                const SizedBox(height: 18),
                TextFormField(
                  initialValue: greeting,
                  enabled: !saving,
                  maxLength: 300,
                  maxLines: 3,
                  decoration: const InputDecoration(
                    labelText: 'Greeting',
                    hintText: 'Glad you’re here!',
                  ),
                  onChanged: (v) => setState(() => greeting = v),
                ),
                TextFormField(
                  initialValue: rules,
                  enabled: !saving,
                  maxLength: 1500,
                  maxLines: 5,
                  decoration: const InputDecoration(
                    labelText: 'Server rules (optional)',
                  ),
                  onChanged: (v) => rules = v,
                ),
                Text(
                  'Recommend up to 3 public channels',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                for (final c in group.channels)
                  if (c.viewRoles == null &&
                      c.kind != 'audit' &&
                      categoryIn(group, c.categoryId)?.viewRoles == null)
                    CheckboxListTile(
                      title: Text('#${c.name}'),
                      value: channels.contains(c.id),
                      onChanged:
                          saving ||
                              channels.length >= 3 && !channels.contains(c.id)
                          ? null
                          : (yes) => setState(() {
                              if (yes == true) {
                                channels.add(c.id);
                              } else {
                                channels.remove(c.id);
                              }
                            }),
                    ),
                OutlinedButton(
                  onPressed: valid && !saving
                      ? () => showWelcomeScreen(
                          context,
                          widget.state,
                          screen,
                          preview: true,
                        )
                      : null,
                  child: const Text('Preview'),
                ),
              ],
              const SizedBox(height: 12),
              FilledButton(
                onPressed: saving || enabled && !valid ? null : save,
                child: Text(saving ? 'Saving…' : 'Save'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
