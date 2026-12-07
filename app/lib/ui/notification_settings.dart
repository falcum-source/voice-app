// Settings → Notifications: whether this device shows notifications at all, what plays a sound and what shows a
// notification (DMs, group chats, @mentions, replies), the voice chimes, and the servers you muted.
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../alerts.dart';
import '../desktop.dart';
import '../main.dart';
import '../sounds.dart';
import 'settings_screen.dart';
import 'theme.dart';

class NotificationSettings extends StatefulWidget {
  const NotificationSettings({super.key});

  @override
  State<NotificationSettings> createState() => _NotificationSettingsState();
}

class _NotificationSettingsState extends State<NotificationSettings> {
  void _refresh() {
    if (mounted) setState(() {});
  }

  static const _icons = {
    AlertKind.dm: Icons.chat_bubble_outline_rounded,
    AlertKind.groupChat: Icons.forum_outlined,
    AlertKind.mention: Icons.alternate_email_rounded,
    AlertKind.reply: Icons.reply_rounded,
  };

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final alerts = state.alerts;
    final phone = defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS;
    return ListenableBuilder(
      listenable: alerts,
      builder: (context, _) => SettingsPage(
        title: 'Notifications',
        builder: () {
          // Worked out on each rebuild, so a server unmuted here leaves the list at once.
          final mutedServers = state.groups.where((g) => alerts.isMuted(g.id)).toList();
          return [
          SettingsSection('On this device', [
            SwitchListTile(
              value: alerts.notificationsOn,
              secondary: const Icon(Icons.notifications_active_outlined),
              title: Text(kIsWeb ? 'Browser notifications' : (phone ? 'Push notifications' : 'Desktop notifications')),
              subtitle: Text(
                kIsWeb
                    ? 'Pop-ups from your browser while this tab is in the background. Your browser asks first. '
                          'Turn this off to get none at all here.'
                    : 'Pop-ups while $appName isn’t in front. Turn this off to get none at all on this device.',
              ),
              onChanged: (on) async {
                await alerts.setNotifications(on);
                _refresh();
                if (mounted && on && !alerts.notificationsOn) {
                  showError(
                    this.context,
                    'Notifications are blocked. Allow them in your ${kIsWeb ? 'browser' : 'phone'}’s settings.',
                  );
                }
              },
            ),
            if (Desktop.available)
              ListTile(
                leading: const Icon(Icons.circle_notifications_outlined),
                title: const Text('Unread badge'),
                subtitle: Text(
                  'The taskbar button shows how many unread messages and mentions you have (muted servers don’t '
                  'count), and flashes when one comes in. If it doesn’t show, turn on “Show badges on taskbar apps” '
                  'in Windows Settings → Personalization → Taskbar → Taskbar behaviors.'
                  '${Desktop.badgeProblem == null ? '' : '\n\nLast try: ${Desktop.badgeProblem}'}',
                ),
                isThreeLine: true,
              ),
            if (state.user?.status == 'dnd')
              const ListTile(
                leading: Icon(Icons.do_not_disturb_on_outlined, color: danger),
                title: Text('Do not disturb is on'),
                subtitle: Text('No sounds or notifications until you change your status back.'),
              ),
          ]),
          SettingsSection('What tells you', [
            for (final kind in AlertKind.values)
              ListTile(
                leading: Icon(_icons[kind]),
                title: Text(kind.label),
                subtitle: Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(kind.description),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        children: [
                          FilterChip(
                            avatar: const Icon(Icons.volume_up_outlined, size: 18),
                            label: const Text('Sound'),
                            selected: alerts.choice(kind).sound,
                            onSelected: (on) {
                              alerts.setChoice(kind, sound: on);
                              if (!on) return;
                              if (kind == AlertKind.dm || kind == AlertKind.groupChat) {
                                Sounds.instance.message();
                              } else {
                                Sounds.instance.pinged();
                              }
                            },
                          ),
                          FilterChip(
                            avatar: const Icon(Icons.notifications_outlined, size: 18),
                            label: const Text('Notification'),
                            selected: alerts.choice(kind).notify,
                            onSelected: (on) => alerts.setChoice(kind, notify: on),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ListTile(
              leading: const Icon(Icons.volume_down_outlined),
              title: const Text('Sound volume'),
              subtitle: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Make message and mention sounds softer. Plays one when you let go.'),
                  Slider(
                    value: alerts.soundVolume,
                    min: .1,
                    divisions: 9,
                    label: '${(alerts.soundVolume * 100).round()}%',
                    onChanged: (v) {
                      alerts.setSoundVolume(v);
                      _refresh();
                    },
                    onChangeEnd: (_) {
                      alerts.saveSoundVolume();
                      Sounds.instance.message();
                    },
                  ),
                ],
              ),
            ),
            const ListTile(
              leading: Icon(Icons.tag),
              title: Text('Other server messages'),
              subtitle: Text('Never make a sound or a notification: the channel just lights up.'),
            ),
          ]),
          SettingsSection('Voice', [
            SwitchListTile(
              value: Sounds.instance.voiceSounds,
              secondary: const Icon(Icons.headset_mic_outlined),
              title: const Text('People joining and leaving voice'),
              subtitle: const Text('A chime when someone comes into or leaves the voice room you’re in.'),
              onChanged: (on) async {
                await alerts.setVoiceSounds(on);
                _refresh();
              },
            ),
          ]),
          SettingsSection('Muted servers', [
            if (mutedServers.isEmpty)
              const ListTile(
                leading: Icon(Icons.notifications_off_outlined),
                title: Text('None'),
                subtitle: Text('Mute a server from its menu (the arrow next to its name): no sounds or notifications '
                    'from it, even for @mentions.'),
              ),
            for (final g in mutedServers)
              ListTile(
                leading: const Icon(Icons.notifications_off_outlined),
                title: Text(g.name),
                trailing: TextButton(onPressed: () => alerts.setMuted(g.id, false), child: const Text('Unmute')),
              ),
          ]),
          const Padding(
            padding: EdgeInsets.fromLTRB(4, 0, 4, 16),
            child: Text(
              'Your choices and muted servers follow your account to all your devices. Whether this device shows '
              'notifications at all is set on each device.',
              style: TextStyle(color: mutedText, fontSize: 12),
            ),
          ),
          ];
        },
      ),
    );
  }
}
