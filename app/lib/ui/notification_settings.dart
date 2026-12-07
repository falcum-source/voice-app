// Settings → Notifications: notifications from the system, and which sounds play.
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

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

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final alerts = state.alerts;
    final phone = defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS;
    return SettingsPage(
      title: 'Notifications',
      builder: () => [
        SettingsSection('Notifications', [
          SwitchListTile(
            value: alerts.notificationsOn,
            secondary: const Icon(Icons.notifications_active_outlined),
            title: Text(kIsWeb ? 'Browser notifications' : (phone ? 'Notifications' : 'Desktop notifications')),
            subtitle: Text(
              kIsWeb
                  ? 'Get told about new direct messages and mentions while this tab is in the background. Your '
                        'browser asks first.'
                  : 'Get told about new direct messages and mentions while $appName isn’t in front.',
            ),
            onChanged: (on) async {
              await alerts.setNotifications(on);
              _refresh();
              if (mounted && on && !alerts.notificationsOn) {
                showError(this.context, 'Notifications are blocked. Allow them in your ${kIsWeb ? 'browser' : 'phone'}’s settings.');
              }
            },
          ),
          if (Desktop.available)
            const ListTile(
              leading: Icon(Icons.circle_notifications_outlined),
              title: Text('Unread badge'),
              subtitle: Text(
                'The taskbar button shows how many unread messages and mentions you have, and flashes when one comes in.',
              ),
            ),
          if (state.user?.status == 'dnd')
            const ListTile(
              leading: Icon(Icons.do_not_disturb_on_outlined, color: danger),
              title: Text('Do not disturb is on'),
              subtitle: Text('No sounds or notifications until you change your status back.'),
            ),
        ]),
        SettingsSection('Sounds', [
          SwitchListTile(
            value: Sounds.instance.messageSounds,
            secondary: const Icon(Icons.alternate_email_rounded),
            title: const Text('Messages and pings'),
            subtitle: const Text('A sound when someone mentions you, replies to you, or sends you a direct message.'),
            onChanged: (on) async {
              await alerts.setMessageSounds(on);
              _refresh();
              if (on) Sounds.instance.pinged();
            },
          ),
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
      ],
    );
  }
}
