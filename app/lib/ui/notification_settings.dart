// Settings → Notifications: whether this device shows notifications at all, what plays a sound and what shows a
// notification (DMs, group chats, @mentions, replies), the ringtone, the voice chimes, and the servers you muted.
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:permission_handler/permission_handler.dart' show openAppSettings;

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
    final android = !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
    final phone = android || (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS);
    return ListenableBuilder(
      listenable: alerts,
      builder: (context, _) => SettingsPage(
        title: 'Notifications',
        builder: () {
          // Worked out on each rebuild, so a server unmuted here leaves the list at once.
          final mutedServers = state.groups.where((g) => alerts.isMuted(g.id)).toList();
          final mutedChats = state.dms.where((d) => alerts.isMuted(d.id)).toList();
          return [
          SettingsSection('On this device', [
            AppSwitchTile(
              value: alerts.notificationsOn,
              secondary: const Icon(Icons.notifications_active_outlined),
              title: Text(kIsWeb ? 'Browser notifications' : (android ? 'Device notifications' : phone ? 'Push notifications' : 'Desktop notifications')),
              subtitle: Text(
                kIsWeb
                    ? 'Pop-ups from your browser while this tab is in the background. Your browser asks first. '
                          'Turn this off to get none at all here.'
                    : android
                    ? state.push.active
                        ? 'Receive message alerts even when Android stops the app. Background alerts hide message text.'
                        : 'Show alerts while $appName runs in the background. If Android stops the app, you’ll see new messages when you reopen it.'
                    : 'Pop-ups while $appName isn’t in front. Turn this off to get none at all on this device.',
              ),
              onChanged: (on) async {
                await alerts.setNotifications(on);
                _refresh();
                if (mounted && on && !alerts.notificationsOn) {
                  showError(
                    this.context,
                    kIsWeb
                        ? 'Notifications are blocked. Allow them in your browser settings.'
                        : phone
                        ? 'Notifications are blocked. Allow them in your phone settings.'
                        : 'Notifications are blocked. Allow them in system settings.',
                  );
                }
              },
            ),
            if (phone && alerts.notificationsBlocked)
              ListTile(
                leading: const Icon(Icons.settings_outlined),
                title: const Text('Open phone settings'),
                subtitle: Text('Allow notifications for $appName to receive alerts here.'),
                trailing: const Icon(Icons.open_in_new),
                onTap: () async {
                  final opened = await openAppSettings().catchError((Object _) => false);
                  if (!opened && mounted) showError(this.context, 'Open your phone’s settings and select $appName.');
                },
              ),
            if (Desktop.available && alerts.notificationsOn)
              AppSwitchTile(
                value: alerts.ownBanners,
                secondary: const Icon(Icons.vertical_align_top_rounded),
                title: Text('$appName style'),
                subtitle: const Text(
                  'A card that slides down at the top of the screen, also over games in borderless or windowed mode. '
                  'Click it to open the chat, drag it up to dismiss it. Off: Windows’ own notifications, kept in '
                  'its notification centre.',
                ),
                isThreeLine: true,
                onChanged: (on) async {
                  await alerts.setOwnBanners(on);
                  _refresh();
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
                          _AlertToggle(
                            kind: kind,
                            label: 'Sound',
                            onIcon: Icons.volume_up,
                            offIcon: Icons.volume_off_outlined,
                            on: alerts.choice(kind).sound,
                            onChanged: (on) {
                              alerts.setChoice(kind, sound: on);
                              if (!on) return;
                              if (kind == AlertKind.dm || kind == AlertKind.groupChat) {
                                Sounds.instance.message();
                              } else {
                                Sounds.instance.pinged();
                              }
                            },
                          ),
                          _AlertToggle(
                            kind: kind,
                            label: 'Notification',
                            onIcon: Icons.notifications_active,
                            offIcon: Icons.notifications_off_outlined,
                            on: alerts.choice(kind).notify,
                            onChanged: (on) => alerts.setChoice(kind, notify: on),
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
                  const Text('Make message, mention and call sounds softer. Plays one when you let go.'),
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
          SettingsSection('Replies', [
            AppSwitchTile(
              value: alerts.replyPing,
              secondary: const Icon(Icons.alternate_email),
              title: const Text('Ping when I reply'),
              subtitle: const Text(
                'Your replies in servers ping the person you answer. The @ in the reply bar changes it for one reply.',
              ),
              onChanged: (on) {
                alerts.setReplyPing(on);
                _refresh();
              },
            ),
          ]),
          SettingsSection('Voice', [
            AppSwitchTile(
              value: Sounds.instance.ringSound,
              secondary: const Icon(Icons.ring_volume_outlined),
              title: const Text('Ringtone'),
              subtitle: const Text(
                'Rings while someone calls you in a DM or group chat, until you answer or decline. Once only while '
                'you’re in another call.',
              ),
              onChanged: (on) async {
                await alerts.setRingSound(on);
                if (on) Sounds.instance.ringSample();
                _refresh();
              },
            ),
            AppSwitchTile(
              value: Sounds.instance.voiceSounds,
              secondary: const Icon(Icons.headset_mic_outlined),
              title: const Text('Voice room sounds'),
              subtitle: const Text(
                'A chime when someone comes into or leaves your voice room, a stream starts or ends, or someone '
                'starts or stops watching yours.',
              ),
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
          SettingsSection('Muted DMs and group chats', [
            if (mutedChats.isEmpty)
              const ListTile(
                leading: Icon(Icons.notifications_off_outlined),
                title: Text('None'),
                subtitle: Text('Hold or right-click a DM or group chat in the list to mute it: no sounds or '
                    'notifications from it. Calls still ring.'),
              ),
            for (final d in mutedChats)
              ListTile(
                leading: const Icon(Icons.notifications_off_outlined),
                title: Text(d.title),
                trailing: TextButton(onPressed: () => alerts.setMuted(d.id, false), child: const Text('Unmute')),
              ),
          ]),
          const Padding(
            padding: EdgeInsets.fromLTRB(4, 0, 4, 16),
            child: Text(
              'Your choices and what you muted follow your account to all your devices. Whether this device shows '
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

/// One on/off button under an alert kind. On is filled with the accent colour and ticked; off is an outline with
/// greyed text and a crossed-out icon, so the two can't be mixed up at a glance.
class _AlertToggle extends StatelessWidget {
  const _AlertToggle({
    required this.kind,
    required this.label,
    required this.onIcon,
    required this.offIcon,
    required this.on,
    required this.onChanged,
  });

  final AlertKind kind;
  final String label;
  final IconData onIcon;
  final IconData offIcon;
  final bool on;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final fg = on ? scheme.onPrimary : mutedText.withValues(alpha: .75);
    return Semantics(
      button: true,
      toggled: on,
      label: '${kind.label}, ${label.toLowerCase()}',
      onTap: () => onChanged(!on),
      excludeSemantics: true,
      child: Material(
        color: on ? scheme.primary : Colors.transparent,
        shape: StadiumBorder(side: BorderSide(color: on ? scheme.primary : mutedText.withValues(alpha: .35))),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => onChanged(!on),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 7, 12, 7),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(on ? onIcon : offIcon, size: 18, color: fg),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    '$label ${on ? 'on' : 'off'}',
                    style: TextStyle(color: fg, fontWeight: on ? FontWeight.w600 : FontWeight.w500),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
