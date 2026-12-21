// Settings → Notifications: whether this device shows notifications at all, what plays a sound and what shows a
// notification (DMs, group chats, @mentions, replies), the ringtone, the voice chimes, and the servers you muted.
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:permission_handler/permission_handler.dart' show openAppSettings;

import '../alerts.dart';
import '../desktop.dart';
import '../l10n/language.dart';
import '../main.dart';
import '../sounds.dart';
import 'settings_screen.dart';
import 'theme.dart';

extension _AlertText on AlertKind {
  String label(AppLocalizations strings) => switch (this) {
    AlertKind.dm => strings.alertDm,
    AlertKind.groupChat => strings.alertGroup,
    AlertKind.mention => strings.alertMention,
    AlertKind.reply => strings.replies,
  };

  String description(AppLocalizations strings) => switch (this) {
    AlertKind.dm => strings.alertDmHint,
    AlertKind.groupChat => strings.alertGroupHint,
    AlertKind.mention => strings.alertMentionHint,
    AlertKind.reply => strings.alertReplyHint,
  };
}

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
        title: context.l10n.notifications,
        builder: () {
          // Worked out on each rebuild, so a server unmuted here leaves the list at once.
          final mutedServers = state.groups.where((g) => alerts.isMuted(g.id)).toList();
          final mutedChats = state.dms.where((d) => alerts.isMuted(d.id)).toList();
          return [
          SettingsSection(context.l10n.onDevice, [
            AppSwitchTile(
              value: alerts.notificationsOn,
              secondary: const Icon(Icons.notifications_active_outlined),
              title: Text(
                kIsWeb ? context.l10n.browserNotifications
                    : android ? context.l10n.deviceNotifications
                    : phone ? context.l10n.pushNotifications
                    : context.l10n.desktopNotifications,
              ),
              subtitle: Text(
                kIsWeb
                    ? context.l10n.alertWeb
                    : android
                    ? state.push.active
                        ? context.l10n.alertAndroid
                        : context.l10n.alertBackground(appName)
                    : context.l10n.alertPopups(appName),
              ),
              onChanged: (on) async {
                await alerts.setNotifications(on);
                _refresh();
                if (mounted && on && !alerts.notificationsOn) {
                  showError(
                    this.context,
                    kIsWeb
                        ? this.context.l10n.alertBlockedWeb
                        : phone
                        ? this.context.l10n.alertBlockedPhone
                        : this.context.l10n.alertBlockedSystem,
                  );
                }
              },
            ),
            if (phone && alerts.notificationsBlocked)
              ListTile(
                leading: const Icon(Icons.settings_outlined),
                title: Text(context.l10n.openPhone),
                subtitle: Text(context.l10n.allowAlerts(appName)),
                trailing: const Icon(Icons.open_in_new),
                onTap: () async {
                  final opened = await openAppSettings().catchError((Object _) => false);
                  if (!opened && mounted) showError(this.context, this.context.l10n.phoneSettingsHint(appName));
                },
              ),
            if (Desktop.available && alerts.notificationsOn)
              AppSwitchTile(
                value: alerts.ownBanners,
                secondary: const Icon(Icons.vertical_align_top_rounded),
                title: Text(context.l10n.bannerStyle(appName)),
                subtitle: Text(
                  context.l10n.bannerHint,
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
                title: Text(context.l10n.unreadBadge),
                subtitle: Text(
                  Desktop.badgeProblem == null
                      ? context.l10n.badgeHint
                      : '${context.l10n.badgeHint}\n\n${context.l10n.lastTry(Desktop.badgeProblem!)}',
                ),
                isThreeLine: true,
              ),
            if (state.user?.status == 'dnd')
              ListTile(
                leading: const Icon(Icons.do_not_disturb_on_outlined, color: danger),
                title: Text(context.l10n.dndOn),
                subtitle: Text(context.l10n.dndHint),
              ),
          ]),
          SettingsSection(context.l10n.alertKinds, [
            for (final kind in AlertKind.values)
              ListTile(
                leading: Icon(_icons[kind]),
                title: Text(kind.label(context.l10n)),
                subtitle: Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(kind.description(context.l10n)),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        children: [
                          _AlertToggle(
                            kind: kind,
                            sound: true,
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
                            sound: false,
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
              title: Text(context.l10n.soundVolume),
              subtitle: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(context.l10n.volumeHint),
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
            ListTile(
              leading: const Icon(Icons.tag),
              title: Text(context.l10n.otherServerMessages),
              subtitle: Text(context.l10n.otherServerHint),
            ),
          ]),
          SettingsSection(context.l10n.replies, [
            AppSwitchTile(
              value: alerts.replyPing,
              secondary: const Icon(Icons.alternate_email),
              title: Text(context.l10n.pingReply),
              subtitle: Text(
                context.l10n.pingHint,
              ),
              onChanged: (on) {
                alerts.setReplyPing(on);
                _refresh();
              },
            ),
          ]),
          SettingsSection(context.l10n.voice, [
            AppSwitchTile(
              value: Sounds.instance.ringSound,
              secondary: const Icon(Icons.ring_volume_outlined),
              title: Text(context.l10n.ringtone),
              subtitle: Text(
                context.l10n.ringHint,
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
              title: Text(context.l10n.voiceSounds),
              subtitle: Text(
                context.l10n.voiceSoundsHint,
              ),
              onChanged: (on) async {
                await alerts.setVoiceSounds(on);
                _refresh();
              },
            ),
          ]),
          SettingsSection(context.l10n.mutedServers, [
            if (mutedServers.isEmpty)
              ListTile(
                leading: const Icon(Icons.notifications_off_outlined),
                title: Text(context.l10n.none),
                subtitle: Text(context.l10n.mutedServerHint),
              ),
            for (final g in mutedServers)
              ListTile(
                leading: const Icon(Icons.notifications_off_outlined),
                title: Text(g.name),
                trailing: TextButton(onPressed: () => alerts.setMuted(g.id, false), child: Text(context.l10n.unmute)),
              ),
          ]),
          SettingsSection(context.l10n.mutedChats, [
            if (mutedChats.isEmpty)
              ListTile(
                leading: const Icon(Icons.notifications_off_outlined),
                title: Text(context.l10n.none),
                subtitle: Text(context.l10n.mutedChatHint),
              ),
            for (final d in mutedChats)
              ListTile(
                leading: const Icon(Icons.notifications_off_outlined),
                title: Text(d.title),
                trailing: TextButton(onPressed: () => alerts.setMuted(d.id, false), child: Text(context.l10n.unmute)),
              ),
          ]),
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 16),
            child: Text(
              context.l10n.alertSync,
              style: const TextStyle(color: mutedText, fontSize: 12),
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
    required this.sound,
    required this.onIcon,
    required this.offIcon,
    required this.on,
    required this.onChanged,
  });

  final AlertKind kind;
  final bool sound;
  final IconData onIcon;
  final IconData offIcon;
  final bool on;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final strings = context.l10n;
    final label = sound ? strings.alertSound : strings.alertNotification;
    final status = sound
        ? (on ? strings.alertSoundOn : strings.alertSoundOff)
        : (on ? strings.alertNotificationOn : strings.alertNotificationOff);
    final scheme = Theme.of(context).colorScheme;
    final fg = on ? scheme.onPrimary : mutedText.withValues(alpha: .75);
    return Semantics(
      button: true,
      toggled: on,
      label: '${kind.label(context.l10n)}, ${label.toLowerCase()}',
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
                    status,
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
