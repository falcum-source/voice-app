// A server's settings: its dashboard (see server_dashboard.dart), its name, icon and emojis, roles (made, coloured, ordered, given permissions, given to people, or given to everyone
// who joins), bans, the messages posted when someone joins or leaves, and levels. The owner sees all of it; others see the
// parts their roles' permissions let them manage.
import 'package:file_selector/file_selector.dart' as files;
import 'package:flutter/foundation.dart' show Uint8List, TargetPlatform, defaultTargetPlatform;
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../avatars.dart' show isGif, mostForSquareGif, squareGif, squarePicture;
import '../banners.dart';
import '../main.dart';
import '../pictures.dart' show readPicture;
import '../state.dart';
import 'app_links.dart' show InviteActionButton;
import 'custom_emoji.dart';
import 'dialogs.dart';
import 'emoji_picker.dart' show pickEmoji;
import 'levels_view.dart';
import 'onboarding.dart' show OnboardingSettings;
import 'picture_framer.dart';
import 'my_emojis.dart' show pickEmojiPicture;
import 'profile_card.dart' show actOnMember, memberActions;
import 'role_name.dart';
import 'server_banner.dart';
import 'server_dashboard.dart' show ServerDashboard, canSeeDashboard;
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
    return _ManagePage(
      title: 'Server settings',
      sections: (state, group) => [
        SettingsSection(group.name, [
          if (canSeeDashboard(group))
            SettingsNavRow(icon: Icons.insights_outlined, title: 'Dashboard', onTap: () => open(const ServerDashboard())),
          if (group.can(ServerPermission.manageServer))
            SettingsNavRow(icon: Icons.dns_outlined, title: 'Overview', onTap: () => open(const _OverviewSettings())),
          if (group.can(ServerPermission.manageServer))
            SettingsNavRow(icon: Icons.emoji_emotions_outlined, title: 'Emojis', onTap: () => open(const _EmojiSettings())),
          if (group.can(ServerPermission.manageServer))
            SettingsNavRow(
              icon: Icons.campaign_outlined,
              title: 'Soundboard',
              onTap: () => open(const _SoundboardSettings()),
            ),
          if (group.can(ServerPermission.manageRoles))
            SettingsNavRow(icon: Icons.sell_outlined, title: 'Roles', onTap: () => open(const _RoleSettings())),
          if (_MemberSettings.permissions.any(group.can))
            SettingsNavRow(icon: Icons.people_alt_outlined, title: 'Members', onTap: () => open(const _MemberSettings())),
          if (group.can(ServerPermission.ban))
            SettingsNavRow(icon: Icons.gavel, title: 'Bans', onTap: () => open(const _BanSettings())),
          if (group.can(ServerPermission.mute))
            SettingsNavRow(icon: Icons.volume_off_outlined, title: 'Muted', onTap: () => open(const _MuteSettings())),
          if (group.can(ServerPermission.manageServer))
            SettingsNavRow(
              icon: Icons.waving_hand_outlined,
              title: 'Welcome & goodbye',
              onTap: () => open(const _NoticeSettings()),
            ),
          if (group.can(ServerPermission.manageServer))
            SettingsNavRow(icon: Icons.how_to_reg_outlined, title: 'Onboarding', onTap: () => open(const OnboardingSettings())),
          if (group.can(ServerPermission.manageServer))
            SettingsNavRow(icon: Icons.military_tech_outlined, title: 'Levels', onTap: () => open(const _LevelSettings())),
          if (group.can(ServerPermission.manageServer))
            SettingsNavRow(icon: Icons.block, title: 'Word filter', onTap: () => open(const _WordFilterSettings())),
        ]),
        if (!group.isOwner)
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 4),
            child: Text('You see what your roles let you manage.', style: TextStyle(color: mutedText, fontSize: 12.5)),
          ),
      ],
    );
  }
}

/// A server settings page: shown to the owner, and to people whose roles let them manage [permission] (with none given,
/// any part of the server).
class _ManagePage extends StatelessWidget {
  const _ManagePage({required this.title, required this.sections, this.list, this.permission, this.anyOf});
  final String title;
  final List<Widget> Function(AppState state, Group group) sections;

  /// See [SettingsPage.list].
  final SettingsListSection Function(AppState state, Group group)? list;
  final String? permission;

  /// Instead of [permission]: any one of these is enough.
  final List<String>? anyOf;

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    // The server, if you may change this in it.
    Group? allowed() {
      final group = state.group;
      final permission = this.permission;
      final anyOf = this.anyOf;
      if (group == null) return null;
      final can = anyOf != null
          ? anyOf.any(group.can)
          : permission == null
          ? group.canManage
          : group.can(permission);
      return can ? group : null;
    }

    final list = this.list;
    return SettingsPage(
      title: title,
      list: list == null
          ? null
          : () {
              final group = allowed();
              return group == null ? null : list(state, group);
            },
      builder: () {
        final group = allowed();
        if (group == null) {
          return const [
            Padding(
              padding: EdgeInsets.all(32),
              child: Center(
                child: Text('You aren’t allowed to change this.', style: TextStyle(color: mutedText)),
              ),
            ),
          ];
        }
        return sections(state, group);
      },
    );
  }
}

/// Picks a picture for the server or a folder (its icon): a GIF stays animated (see [squareGif]), anything else is made a
/// [size] square PNG, up to [maxMb] MB. Null if none was picked, or it can't be used (said why). [picked]: called once
/// there's one, which takes a moment to make ready when it's a big GIF.
Future<(Uint8List, String, String)?> pickServerPicture(
  BuildContext context, {
  required int size,
  int maxMb = 1,
  VoidCallback? picked,
}) async {
  XFile? file;
  try {
    file = await ImagePicker().pickImage(source: ImageSource.gallery);
  } catch (_) {
    if (context.mounted) showError(context, 'Couldn’t open your pictures. Check that the app is allowed to see them.');
    return null;
  }
  if (file == null) return null;
  picked?.call();
  final tooBig = 'That GIF is too big. It can be up to $maxMb MB.';
  final bytes = await readPicture(file, most: mostForSquareGif(maxMb));
  try {
    if (bytes == null) throw tooBig;
    if (isGif(bytes)) {
      return (await squareGif(bytes, size: size, maxMb: maxMb, tooBig: tooBig), 'image/gif', file.name);
    }
    return (await squarePicture(bytes, size: size), 'image/png', file.name);
  } catch (e) {
    if (context.mounted) showError(context, e is String ? e : 'That file isn’t a picture the app can read. Try a PNG, JPEG or GIF.');
    return null;
  }
}

/// The server's name, icon and banner.
class _OverviewSettings extends StatelessWidget {
  const _OverviewSettings();

  @override
  Widget build(BuildContext context) => _ManagePage(
    title: 'Overview',
    permission: ServerPermission.manageServer,
    sections: (state, group) => [
      SettingsSection('Server', [
        ListTile(
          leading: const Icon(Icons.dns_outlined),
          title: const Text('Server name'),
          subtitle: Text(group.name),
          trailing: const Icon(Icons.edit_outlined, color: mutedText),
          onTap: () => _rename(context, state, group),
        ),
        _IconSetting(state, group),
        _BannerSetting(state, group),
      ]),
      if (group.settings case final settings?)
        SettingsSection('Invite button · on this server’s invite links in chats', [
          _InviteButtonSetting(state, group, settings.inviteButton),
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

/// The server's icon: a small square or round picture in the server list and on its invites.
class _IconSetting extends StatefulWidget {
  const _IconSetting(this.state, this.group);
  final AppState state;
  final Group group;

  @override
  State<_IconSetting> createState() => _IconSettingState();
}

class _IconSettingState extends State<_IconSetting> {
  bool busy = false;

  Future<void> _change(Future<Group?> Function() change) async {
    try {
      if (await change() case final group?) widget.state.setGroup(group);
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  void _working() {
    if (mounted) setState(() => busy = true);
  }

  Future<void> _upload() => _change(() async {
    final server = widget.group.id; // (another one may be open by the time it's ready)
    final picked = await pickServerPicture(context, size: 256, maxMb: 5, picked: _working);
    return picked == null ? null : widget.state.api.setGroupIcon(server, picked.$1, picked.$2);
  });

  Future<void> _remove() => _change(() {
    _working();
    return widget.state.api.removeGroupIcon(widget.group.id);
  });

  @override
  Widget build(BuildContext context) {
    final group = widget.group;
    return ListTile(
      leading: ServerAvatar(group.id, group.name, icon: group.icon, size: 40),
      title: const Text('Server icon'),
      subtitle: Text(
        group.icon == null ? 'Shows in the server list instead of its initials' : 'Shows in the server list',
        style: const TextStyle(color: mutedText),
      ),
      trailing: busy
          ? const SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2.4))
          : group.icon == null
          ? const Icon(Icons.upload_outlined, color: mutedText)
          : IconButton(tooltip: 'Remove icon', icon: const Icon(Icons.delete_outline), onPressed: _remove),
      onTap: busy ? null : _upload,
    );
  }
}

/// The server's banner: a wide picture across the top of its channel list and on its invites, framed 16:9 like a
/// profile banner (GIFs keep moving).
class _BannerSetting extends StatefulWidget {
  const _BannerSetting(this.state, this.group);
  final AppState state;
  final Group group;

  @override
  State<_BannerSetting> createState() => _BannerSettingState();
}

class _BannerSettingState extends State<_BannerSetting> {
  bool busy = false;

  Future<void> _choose() async {
    final XFile? file;
    try {
      file = await ImagePicker().pickImage(source: ImageSource.gallery);
    } catch (_) {
      if (mounted) showError(context, 'Couldn’t open your pictures. Check that the app is allowed to see them.');
      return;
    }
    if (file == null || !mounted) return;
    final chosen = await file.readAsBytes();
    if (!mounted) return;
    final Rect? area;
    try {
      area = await framePicture(context, chosen, aspect: bannerAspect);
    } catch (_) {
      if (mounted) showError(context, 'That file isn’t a picture the app can read. Try a JPEG, PNG or GIF.');
      return;
    }
    if (area == null || !mounted) return;
    setState(() => busy = true);
    try {
      final (bytes, type) = await prepareBanner(chosen, area: area);
      final group = await widget.state.api.setGroupBanner(widget.group.id, bytes, type);
      if (group.banner case final version?) Banners.instance.putServer(group.id, version, bytes);
      widget.state.setGroup(group);
      if (mounted) showMessage(context, 'Server banner updated.');
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _remove() async {
    setState(() => busy = true);
    try {
      widget.state.setGroup(await widget.state.api.removeGroupBanner(widget.group.id));
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final version = widget.group.banner;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ListTile(
          leading: const Icon(Icons.panorama_outlined),
          title: const Text('Server banner'),
          subtitle: const Text(
            'A wide picture at the top of the channel list and on invites (GIFs move)',
            style: TextStyle(color: mutedText),
          ),
          trailing: busy
              ? const SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2.4))
              : version == null
              ? const Icon(Icons.upload_outlined, color: mutedText)
              : IconButton(tooltip: 'Remove banner', icon: const Icon(Icons.delete_outline), onPressed: _remove),
          onTap: busy ? null : _choose,
        ),
        if (version != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: Align(
              alignment: Alignment.centerLeft,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 360),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: InkWell(
                    onTap: busy ? null : _choose,
                    child: ServerBanner(groupId: widget.group.id, version: version),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// The server's own emojis: put up, renamed and deleted here; used in messages and reactions as :name:.
class _EmojiSettings extends StatelessWidget {
  const _EmojiSettings();
  static const _max = 50;

  @override
  Widget build(BuildContext context) => _ManagePage(
    title: 'Emojis',
    permission: ServerPermission.manageServer,
    sections: (state, group) => [
      SettingsSection('Emojis — ${group.emojis.length} of $_max · use them as :name: in messages and reactions', [
        ListTile(
          leading: const Icon(Icons.add_photo_alternate_outlined),
          title: const Text('Upload an emoji'),
          subtitle: const Text('PNG, JPEG or WebP up to 1 MB, GIF (animated is fine) up to 3 MB', style: TextStyle(color: mutedText)),
          enabled: group.emojis.length < _max,
          onTap: () => _upload(context, state, group),
        ),
        for (final e in group.emojis)
          ListTile(
            leading: SizedBox.square(dimension: 36, child: Center(child: CustomEmojiImage(e, size: 32))),
            title: Text(e.code),
            trailing: PopupMenuButton<String>(
              popUpAnimationStyle: popupMotion(context),
              tooltip: 'More',
              icon: const Icon(Icons.more_vert),
              onSelected: (action) => action == 'rename' ? _rename(context, state, e) : _delete(context, state, e),
              itemBuilder: (_) => const [
                PopupMenuItem(
                  value: 'rename',
                  child: ListTile(leading: Icon(Icons.edit_outlined), title: Text('Rename')),
                ),
                PopupMenuItem(
                  value: 'delete',
                  child: ListTile(
                    leading: Icon(Icons.delete_outline, color: danger),
                    title: Text('Delete', style: TextStyle(color: danger)),
                  ),
                ),
              ],
            ),
            onTap: () => _rename(context, state, e),
          ),
      ]),
    ],
  );

  /// A name made from a file's: letters, digits and _ only.
  static String _nameFrom(String file) {
    final base = file.replaceAll(RegExp(r'\.[^.]*$'), '').replaceAll(RegExp(r'[^A-Za-z0-9_]+'), '_');
    final name = base.replaceAll(RegExp(r'^_+|_+$'), '');
    return name.length > 32 ? name.substring(0, 32) : name;
  }

  Future<void> _upload(BuildContext context, AppState state, Group group) async {
    final picked = await pickEmojiPicture(context);
    if (picked == null || !context.mounted) return;
    final name = await askText(
      context,
      title: 'Name the emoji',
      label: 'Name (letters, digits and _)',
      initial: _nameFrom(picked.$3),
      action: 'Upload',
    );
    if (name == null) return;
    try {
      state.setGroup(await state.api.addEmoji(group.id, name, picked.$1, picked.$2));
    } catch (e) {
      if (context.mounted) showError(context, e);
    }
  }

  Future<void> _rename(BuildContext context, AppState state, CustomEmoji emoji) async {
    final name = await askText(context, title: 'Rename emoji', label: 'Name (letters, digits and _)', initial: emoji.name, action: 'Save');
    if (name == null || name == emoji.name) return;
    try {
      state.setGroup(await state.api.renameEmoji(emoji.id, name));
    } catch (e) {
      if (context.mounted) showError(context, e);
    }
  }

  Future<void> _delete(BuildContext context, AppState state, CustomEmoji emoji) async {
    final sure = await confirm(
      context,
      title: 'Delete ${emoji.code}?',
      message: 'Messages that used it will show its name instead.',
      action: 'Delete',
    );
    if (!sure) return;
    try {
      state.setGroup(await state.api.deleteEmoji(emoji.id));
    } catch (e) {
      if (context.mounted) showError(context, e);
    }
  }
}

/// Opens the server's soundboard settings (from the soundboard in a voice room).
void openSoundboardSettings(BuildContext context) =>
    Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const _SoundboardSettings()));

const _soundFiles = files.XTypeGroup(
  label: 'Sounds',
  extensions: ['mp3', 'ogg', 'oga', 'opus', 'wav', 'm4a'],
  mimeTypes: ['audio/mpeg', 'audio/ogg', 'audio/wav', 'audio/x-wav', 'audio/mp4', 'audio/x-m4a'],
  uniformTypeIdentifiers: ['public.audio'],
);

/// The server's soundboard: short sounds anyone in its voice rooms can play for the room (see soundboard.dart).
/// Put up, renamed, given another emoji and deleted here, by the people who can change the server's settings.
class _SoundboardSettings extends StatelessWidget {
  const _SoundboardSettings();
  static const _max = 24; // the server's limits (soundboard.mjs)
  static const _maxBytes = 1024 * 1024;

  @override
  Widget build(BuildContext context) => _ManagePage(
    title: 'Soundboard',
    permission: ServerPermission.manageServer,
    sections: (state, group) => [
      SettingsSection('Sounds — ${group.sounds.length} of $_max · anyone in a voice room can play them there', [
        ListTile(
          leading: const Icon(Icons.upload_file_outlined),
          title: const Text('Upload a sound'),
          subtitle: const Text('MP3, OGG, WAV or M4A, up to 5 seconds and 1 MB', style: TextStyle(color: mutedText)),
          enabled: group.sounds.length < _max,
          onTap: () => _upload(context, state, group),
        ),
        for (final sound in group.sounds)
          ListTile(
            leading: SizedBox.square(
              dimension: 36,
              child: Center(child: Text(sound.emoji, style: const TextStyle(fontSize: 24))),
            ),
            title: Text(sound.name),
            subtitle: sound.length == null
                ? null
                : Text(
                    '${(sound.length!.inMilliseconds / 1000).toStringAsFixed(1)} s',
                    style: const TextStyle(color: mutedText),
                  ),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  tooltip: 'Hear it (just you)',
                  icon: const Icon(Icons.play_arrow_rounded),
                  onPressed: () => state.roomSounds.soundboard.preview(sound),
                ),
                PopupMenuButton<String>(
                  popUpAnimationStyle: popupMotion(context),
                  tooltip: 'More',
                  icon: const Icon(Icons.more_vert),
                  onSelected: (action) => switch (action) {
                    'rename' => _rename(context, state, sound),
                    'emoji' => _changeEmoji(context, state, sound),
                    _ => _delete(context, state, sound),
                  },
                  itemBuilder: (_) => const [
                    PopupMenuItem(
                      value: 'rename',
                      child: ListTile(leading: Icon(Icons.edit_outlined), title: Text('Rename')),
                    ),
                    PopupMenuItem(
                      value: 'emoji',
                      child: ListTile(leading: Icon(Icons.emoji_emotions_outlined), title: Text('Change emoji')),
                    ),
                    PopupMenuItem(
                      value: 'delete',
                      child: ListTile(
                        leading: Icon(Icons.delete_outline, color: danger),
                        title: Text('Delete', style: TextStyle(color: danger)),
                      ),
                    ),
                  ],
                ),
              ],
            ),
            onTap: () => _rename(context, state, sound),
          ),
      ]),
    ],
  );

  /// A name made from a file's: no extension, spaces for _ and -.
  static String _nameFrom(String file) {
    final name = file.replaceAll(RegExp(r'\.[^.]*$'), '').replaceAll(RegExp(r'[_\-\s]+'), ' ').trim();
    return name.length > 32 ? name.substring(0, 32) : name;
  }

  Future<void> _upload(BuildContext context, AppState state, Group group) async {
    files.XFile? file;
    try {
      file = await files.openFile(acceptedTypeGroups: const [_soundFiles]);
    } catch (e) {
      if (context.mounted) showError(context, 'Couldn’t open the file picker: $e');
      return;
    }
    if (file == null || !context.mounted) return;
    if (await file.length() > _maxBytes) {
      if (context.mounted) showError(context, 'That file is too big. Sounds can be up to 1 MB.');
      return;
    }
    final bytes = await file.readAsBytes();
    if (!context.mounted) return;
    final name = await askText(
      context,
      title: 'Name the sound',
      label: 'Name',
      initial: _nameFrom(file.name),
      action: 'Next',
    );
    if (name == null || !context.mounted) return;
    // Its emoji shows on its button in the soundboard; none picked gives it a speaker.
    final emoji = await pickEmoji(context) ?? '🔊';
    try {
      state.setGroup(await state.api.addSound(group.id, name, emoji, bytes));
    } catch (e) {
      if (context.mounted) showError(context, e);
    }
  }

  Future<void> _rename(BuildContext context, AppState state, SoundboardSound sound) async {
    final name = await askText(context, title: 'Rename sound', label: 'Name', initial: sound.name, action: 'Save');
    if (name == null || name == sound.name) return;
    try {
      state.setGroup(await state.api.updateSound(sound.id, name: name));
    } catch (e) {
      if (context.mounted) showError(context, e);
    }
  }

  Future<void> _changeEmoji(BuildContext context, AppState state, SoundboardSound sound) async {
    final emoji = await pickEmoji(context);
    if (emoji == null || emoji == sound.emoji) return;
    try {
      state.setGroup(await state.api.updateSound(sound.id, emoji: emoji));
    } catch (e) {
      if (context.mounted) showError(context, e);
    }
  }

  Future<void> _delete(BuildContext context, AppState state, SoundboardSound sound) async {
    final sure = await confirm(
      context,
      title: 'Delete “${sound.name}”?',
      message: 'It goes from the soundboard for everyone.',
      action: 'Delete',
    );
    if (!sure) return;
    try {
      state.setGroup(await state.api.deleteSound(sound.id));
    } catch (e) {
      if (context.mounted) showError(context, e);
    }
  }
}

/// Making, colouring, ordering and deleting roles.
class _RoleSettings extends StatelessWidget {
  const _RoleSettings();

  @override
  Widget build(BuildContext context) => _ManagePage(
    title: 'Roles',
    permission: ServerPermission.manageRoles,
    sections: (state, group) {
      final me = state.user?.id ?? '';
      bool mine(int i) => i >= 0 && i < group.roles.length && group.canManageRole(me, group.roles[i]);
      return [
        SettingsSection('Roles — ${group.roles.length} · highest first · drag to reorder', [
          if (group.roles.isNotEmpty) _RoleList(state, group, mine),
          ListTile(
            leading: Icon(Icons.add, color: accent),
            title: Text(
              'Create a role',
              style: TextStyle(color: accent, fontWeight: FontWeight.w600),
            ),
            subtitle: group.roles.isEmpty
                ? const Text('Give people roles to show who’s who. Names show in their highest role’s colour.')
                : null,
            onTap: () => _createRole(context, state, group),
          ),
        ]),
        // What everyone in the server can do without a role (those who can change the server's settings): off, only
        // roles with "Mention @everyone, @here and all roles" can.
        if (group.settings case final settings?)
          SettingsSection('Everyone · all members, whatever their roles', [
            AppSwitchTile(
              secondary: const Icon(Icons.campaign_outlined),
              title: const Text('Mention @everyone, @here and all roles'),
              subtitle: const Text(
                'Off: nobody can, except people with a role that has this permission (and the owner).',
              ),
              value: settings.everyoneMentions,
              onChanged: (on) async {
                try {
                  state.setGroup(await state.api.saveServerSettings(group.id, {'everyoneMentions': on}));
                } catch (e) {
                  if (context.mounted) showError(context, e);
                }
              },
            ),
          ]),
        // Site admins only: Windows, Android, iPhone and Browser roles, given to whoever uses that app, which only a site
        // admin's @Android (etc.) pings.
        if (state.admin)
          SettingsSection('Site admin', [
            AppSwitchTile(
              secondary: const Icon(Icons.devices_outlined),
              title: const Text('Platform roles'),
              subtitle: const Text(
                'Windows, Android, iOS and Browser roles, given automatically to everyone here who uses that app. '
                'Only site admins can @mention them.',
              ),
              value: group.roles.any((r) => r.platform != null),
              onChanged: (on) async {
                try {
                  state.setGroup(await state.api.setPlatformRoles(group.id, on));
                } catch (e) {
                  if (context.mounted) showError(context, e);
                }
              },
            ),
          ]),
        if (!group.isOwner)
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 4),
            child: Text(
              'You can manage the roles below your own highest role.',
              style: TextStyle(color: mutedText, fontSize: 12.5),
            ),
          ),
      ];
    },
  );

  Future<void> _createRole(BuildContext context, AppState state, Group group) async {
    RoleChoice? made;
    while (true) {
      if (!context.mounted) return;
      made = await editRole(context, group: group, draft: made);
      if (made == null) return;
      try {
        final before = {for (final r in state.group?.id == group.id ? state.group!.roles : group.roles) r.id};
        var after = await state.api.createRole(
          group.id,
          made.name,
          made.color,
          auto: made.auto,
          permissions: made.permissions,
          color2: made.color2,
          animated: made.animated,
          hidden: made.hidden,
          plain: made.plain,
          mentionable: made.mentionable,
          noLinks: made.noLinks,
          noEmbeds: made.noEmbeds,
        );
        state.setGroup(after);
        if (made.icon == null) return;
        // Someone else can have made one at the same moment.
        final name = made.name;
        final newRole = after.roles.where((r) => !before.contains(r.id) && r.name == name).lastOrNull;
        if (newRole == null) return;
        try {
          after = await _saveIcon(state, after, newRole.id, made.icon);
          state.setGroup(after);
        } catch (e) {
          if (context.mounted) showError(context, e); // the role itself is there
        }
        return;
      } catch (e) {
        // It didn't work: the page opens again as it was left.
        if (context.mounted) showError(context, e);
      }
    }
  }
}

/// Everyone in the server, with a search: tap someone to give them roles, change their nickname, mute, move,
/// disconnect, kick or ban them (what your roles allow, and only people below you).
class _MemberSettings extends StatefulWidget {
  const _MemberSettings();

  /// Any of these opens the page.
  static const permissions = [
    ServerPermission.manageRoles,
    ServerPermission.kick,
    ServerPermission.ban,
    ServerPermission.mute,
    ServerPermission.disconnect,
    ServerPermission.move,
    ServerPermission.manageNicknames,
  ];

  @override
  State<_MemberSettings> createState() => _MemberSettingsState();
}

class _MemberSettingsState extends State<_MemberSettings> {
  final search = TextEditingController();

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _ManagePage(
    title: 'Members',
    anyOf: _MemberSettings.permissions,
    sections: (state, group) => [
      Padding(
        padding: const EdgeInsets.only(bottom: 16),
        child: TextField(
          controller: search,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(
            prefixIcon: const Icon(Icons.search),
            hintText: 'Search members',
            suffixIcon: search.text.isEmpty
                ? null
                : IconButton(
                    tooltip: 'Clear',
                    icon: const Icon(Icons.close),
                    onPressed: () => setState(search.clear),
                  ),
          ),
        ),
      ),
    ],
    list: (state, group) {
      final words = search.text.trim().toLowerCase();
      final shown = words.isEmpty
          ? group.members
          : group.members
                .where(
                  (m) =>
                      m.username.toLowerCase().contains(words) ||
                      m.name.toLowerCase().contains(words) ||
                      (group.nicknameOf(m.username)?.toLowerCase().contains(words) ?? false),
                )
                .toList();
      return SettingsListSection(
        words.isEmpty
            ? 'Members — ${group.members.length} · tap someone to manage them'
            : 'Found ${shown.length} of ${group.members.length}',
        ids: [for (final m in shown) m.id],
        row: (i) => _MemberRow(state, group, shown[i], page: context),
        empty: const ListTile(
          title: Text('Nobody matches', style: TextStyle(color: mutedText)),
        ),
      );
    },
  );
}

/// Who's muted (/mute), until when, with a button to let each write and talk again.
class _MuteSettings extends StatelessWidget {
  const _MuteSettings();

  static String _two(int n) => n.toString().padLeft(2, '0');
  static String _until(DateTime t) =>
      '${DateUtils.isSameDay(t, DateTime.now()) ? '' : '${t.day}/${t.month} '}${_two(t.hour)}:${_two(t.minute)}';

  Future<void> _unmute(BuildContext context, AppState state, Group group, User user) async {
    try {
      await state.api.unmuteMember(group.id, user.id);
      await state.reloadGroup();
      if (context.mounted) showMessage(context, '${user.name} can write and talk again');
    } catch (e) {
      if (context.mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) => _ManagePage(
    title: 'Muted',
    permission: ServerPermission.mute,
    sections: (state, group) {
      final me = state.user?.id ?? '';
      final muted = group.members.where((m) => m.muted).toList()..sort((a, b) => a.mutedUntil!.compareTo(b.mutedUntil!));
      return [
        SettingsSection('Muted — ${muted.length}', [
          if (muted.isEmpty)
            const ListTile(
              leading: Icon(Icons.check_circle_outline),
              title: Text('Nobody is muted'),
              subtitle: Text('Mute someone from their profile card, or with /mute @name 10m in a channel.'),
            )
          else
            for (final u in muted)
              ListTile(
                leading: Avatar(u.username, size: 36),
                title: Text(u.name, style: const TextStyle(fontWeight: FontWeight.w600)),
                subtitle: Text('Until ${_until(u.mutedUntil!)}'),
                trailing: TextButton(
                  // Only people below you in the roles, as the server allows.
                  onPressed: group.outranks(me, u.id) ? () => _unmute(context, state, group, u) : null,
                  child: const Text('Unmute'),
                ),
              ),
        ]),
      ];
    },
  );
}

/// Who's banned, with a button to let each back in.
class _BanSettings extends StatefulWidget {
  const _BanSettings();

  @override
  State<_BanSettings> createState() => _BanSettingsState();
}

class _BanSettingsState extends State<_BanSettings> {
  List<User>? bans;
  String? error;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (bans == null && error == null) _load();
  }

  Future<void> _load() async {
    final state = AppScope.of(context);
    final id = state.group?.id;
    if (id == null) return;
    try {
      final list = await state.api.bans(id);
      if (mounted) setState(() => bans = list);
    } catch (e) {
      if (mounted) setState(() => error = e.toString());
    }
  }

  Future<void> _unban(AppState state, Group group, User user) async {
    if (!await confirm(
      context,
      title: 'Unban ${user.name}?',
      message: 'They can join ${group.name} again with an invite code.',
      action: 'Unban',
    )) {
      return;
    }
    try {
      final list = await state.api.unban(group.id, user.id);
      if (mounted) setState(() => bans = list);
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) => _ManagePage(
    title: 'Bans',
    permission: ServerPermission.ban,
    sections: (state, group) => const [],
    list: (state, group) {
      final banned = bans ?? const <User>[];
      return SettingsListSection(
        'Banned — ${bans?.length ?? '…'}',
        ids: [for (final u in banned) u.id],
        row: (i) => ListTile(
          leading: Avatar(banned[i].username, size: 36),
          title: Text(banned[i].name, style: const TextStyle(fontWeight: FontWeight.w600)),
          trailing: TextButton(onPressed: () => _unban(state, group, banned[i]), child: const Text('Unban')),
        ),
        empty: error != null
            ? ListTile(
                title: Text(error!, style: const TextStyle(color: danger)),
              )
            : bans == null
            ? const Padding(
                padding: EdgeInsets.all(20),
                child: Center(child: CircularProgressIndicator()),
              )
            : const ListTile(
                leading: Icon(Icons.check_circle_outline),
                title: Text('Nobody is banned'),
                subtitle: Text('Ban someone from their profile card, or with /ban @name in a channel. Unban them here or with /unban @name.'),
              ),
      );
    },
  );
}

/// The messages posted when someone joins or leaves.
class _NoticeSettings extends StatelessWidget {
  const _NoticeSettings();

  @override
  Widget build(BuildContext context) => _ManagePage(
    title: 'Welcome & goodbye',
    permission: ServerPermission.manageServer,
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

/// Levels: members earn XP by writing and go up levels; level-ups can be announced and give roles.
class _LevelSettings extends StatelessWidget {
  const _LevelSettings();

  @override
  Widget build(BuildContext context) => _ManagePage(
    title: 'Levels',
    permission: ServerPermission.manageServer,
    sections: (state, group) => [_LevelSettingsBody(key: ValueKey('levels-${group.id}'), state: state, group: group)],
  );
}

class _LevelSettingsBody extends StatefulWidget {
  const _LevelSettingsBody({super.key, required this.state, required this.group});
  final AppState state;
  final Group group;

  @override
  State<_LevelSettingsBody> createState() => _LevelSettingsBodyState();
}

class _LevelSettingsBodyState extends State<_LevelSettingsBody> {
  late final words = TextEditingController(text: _settings.levelText);
  bool busy = false;

  Group get group => widget.group;
  ServerSettings get _settings => group.settings ?? ServerSettings();

  @override
  void didUpdateWidget(_LevelSettingsBody old) {
    super.didUpdateWidget(old);
    final before = old.group.settings?.levelText ?? '';
    // Saved elsewhere (or on another device): show the new words unless you're editing them.
    if (before != _settings.levelText && words.text == before) words.text = _settings.levelText;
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

  Future<void> _saveRewards(List<LevelReward> rewards) => _save({
    'levelRoles': [for (final r in rewards) r.toJson()],
  });

  Future<void> _addReward() async {
    final me = widget.state.user?.id ?? '';
    final taken = {for (final r in _settings.levelRoles) r.roleId};
    // Roles you could give yourself, not ones the app looks after (platform roles), and not already a reward.
    final roles = [
      for (final r in group.roles)
        if (r.platform == null && !taken.contains(r.id) && group.canManageRole(me, r) && r.permissions.every(group.can)) r,
    ];
    if (roles.isEmpty) {
      showError(context, 'There are no roles left to give. Make one in Server settings → Roles first.');
      return;
    }
    final picked = await showAppDialog<LevelReward>(
      context: context,
      builder: (context) => _RewardDialog(roles: roles),
    );
    if (picked != null) await _saveRewards([..._settings.levelRoles, picked]);
  }

  Future<void> _reset() async {
    final sure = await confirm(
      context,
      title: 'Reset everyone’s levels?',
      message: 'Everyone in ${group.name} goes back to level 0 with no XP. Roles they got as rewards stay.',
      action: 'Reset',
    );
    if (!sure) return;
    try {
      widget.state.setGroup(await widget.state.api.resetLevels(group.id));
      if (mounted) showMessage(context, 'Everyone’s levels were reset');
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = _settings;
    final channelId = s.levelChannelId != null && group.channels.any((c) => c.id == s.levelChannelId)
        ? s.levelChannelId!
        : '';
    final edited = words.text.trim() != s.levelText;
    final canRoles = group.can(ServerPermission.manageRoles);
    final me = widget.state.user?.id ?? '';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsSection('Levels', [
          AppSwitchTile(
            value: s.levelsOn,
            secondary: const Icon(Icons.military_tech_outlined),
            title: const Text('Levels'),
            subtitle: const Text(
              'Members earn XP for writing in the server’s channels (20 XP a message, once a minute) and go up '
              'levels. Everyone can see the leaderboard.',
              style: TextStyle(color: mutedText),
            ),
            onChanged: busy ? null : (on) => _save({'levelsOn': on}),
          ),
          ListTile(
            leading: const Icon(Icons.leaderboard_outlined),
            title: const Text('Leaderboard'),
            trailing: const Icon(Icons.chevron_right, color: mutedText),
            onTap: () => showLeaderboard(context, widget.state, group),
          ),
        ]),
        if (s.levelsOn) ...[
          SettingsSection('Level-up message', [
            AppSwitchTile(
              value: s.levelAnnounce,
              title: const Text('Post a message when someone levels up'),
              onChanged: busy ? null : (on) => _save({'levelAnnounce': on}),
            ),
            if (s.levelAnnounce)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    DropdownButtonFormField<String>(
                      isExpanded: true,
                      borderRadius: BorderRadius.circular(10),
                      dropdownColor: dialogColor.withValues(alpha: 1),
                      key: ValueKey('level-channel-$channelId'),
                      initialValue: channelId,
                      decoration: const InputDecoration(labelText: 'Channel'),
                      items: [
                        const DropdownMenuItem(value: '', child: Text('Where they wrote')),
                        for (final c in group.channels) DropdownMenuItem(value: c.id, child: Text('# ${c.name}', overflow: TextOverflow.ellipsis)),
                      ],
                      onChanged: busy
                          ? null
                          : (id) => _save({'levelChannelId': id == null || id.isEmpty ? null : id}),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: words,
                      maxLength: 300,
                      minLines: 1,
                      maxLines: 3,
                      decoration: const InputDecoration(
                        labelText: 'Message',
                        helperText: '{user} becomes their name, {level} their new level, {server} the server’s name.',
                        helperMaxLines: 2,
                      ),
                      onChanged: (_) => setState(() {}),
                    ),
                    if (edited)
                      Align(
                        alignment: Alignment.centerRight,
                        child: FilledButton(
                          onPressed: busy || words.text.trim().isEmpty
                              ? null
                              : () => _save({'levelText': words.text.trim()}),
                          child: const Text('Save message'),
                        ),
                      ),
                  ],
                ),
              ),
          ]),
          SettingsSection('Role rewards', [
            for (final reward in s.levelRoles)
              if (group.roles.where((r) => r.id == reward.roleId).firstOrNull case final role?)
                ListTile(
                  leading: CircleAvatar(
                    radius: 16,
                    backgroundColor: cardColor,
                    child: Text(
                      '${reward.level}',
                      style: TextStyle(color: accent, fontWeight: FontWeight.w800, fontSize: 13),
                    ),
                  ),
                  title: RoleName.of(role.name, role, style: const TextStyle(fontWeight: FontWeight.w600)),
                  subtitle: Text('Given at level ${reward.level}', style: const TextStyle(color: mutedText)),
                  trailing: canRoles && group.canManageRole(me, role)
                      ? IconButton(
                          tooltip: 'Remove reward',
                          icon: const Icon(Icons.delete_outline),
                          onPressed: busy
                              ? null
                              : () => _saveRewards([
                                  for (final r in s.levelRoles)
                                    if (r.roleId != reward.roleId) r,
                                ]),
                        )
                      : null,
                ),
            if (canRoles)
              ListTile(
                leading: const Icon(Icons.add),
                title: const Text('Add a role reward'),
                subtitle: const Text('Give a role to everyone who reaches a level', style: TextStyle(color: mutedText)),
                onTap: busy ? null : _addReward,
              )
            else if (s.levelRoles.isEmpty)
              const ListTile(
                title: Text('No role rewards yet', style: TextStyle(color: mutedText)),
                subtitle: Text('Someone who can manage roles can add them.', style: TextStyle(color: mutedText)),
              ),
          ]),
        ],
        SettingsSection('Reset', [
          ListTile(
            leading: const Icon(Icons.restart_alt, color: danger),
            title: const Text('Reset everyone’s levels', style: TextStyle(color: danger)),
            subtitle: const Text('Everyone starts again from level 0', style: TextStyle(color: mutedText)),
            onTap: busy ? null : _reset,
          ),
        ]),
      ],
    );
  }
}

/// The word filter: words and phrases the server's messages may not have. A message with one isn't sent, and its
/// writer is told the server doesn't allow it (without the word being repeated back).
class _WordFilterSettings extends StatelessWidget {
  const _WordFilterSettings();

  @override
  Widget build(BuildContext context) => _ManagePage(
    title: 'Word filter',
    permission: ServerPermission.manageServer,
    sections: (state, group) => [_WordFilterBody(key: ValueKey('words-${group.id}'), state: state, group: group)],
  );
}

class _WordFilterBody extends StatefulWidget {
  const _WordFilterBody({super.key, required this.state, required this.group});
  final AppState state;
  final Group group;

  @override
  State<_WordFilterBody> createState() => _WordFilterBodyState();
}

class _WordFilterBodyState extends State<_WordFilterBody> {
  late final words = TextEditingController(text: _saved);
  bool busy = false;

  // The list as saved, one entry on each line (as it's edited).
  String get _saved => (widget.group.settings?.blockedWords ?? const <String>[]).join('\n');
  List<String> get _typed => [
    for (final line in words.text.split('\n'))
      if (line.trim().isNotEmpty) line.trim(),
  ];

  @override
  void didUpdateWidget(_WordFilterBody old) {
    super.didUpdateWidget(old);
    final before = (old.group.settings?.blockedWords ?? const <String>[]).join('\n');
    // Saved elsewhere (or on another device): show the new list unless you're editing it.
    if (before != _saved && words.text.trim() == before) words.text = _saved;
  }

  @override
  void dispose() {
    words.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() => busy = true);
    try {
      final text = words.text;
      final group = await widget.state.api.saveServerSettings(widget.group.id, {'blockedWords': _typed});
      widget.state.setGroup(group);
      if (!mounted) return;
      // The server tidies the list (repeats dropped): show it as kept, unless more was typed since.
      if (words.text == text) words.text = (group.settings?.blockedWords ?? const <String>[]).join('\n');
      showMessage(context, 'Word filter saved');
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final edited = _typed.join('\n') != _saved;
    final count = widget.group.settings?.blockedWords.length ?? 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsSection('Profanity', [
          AppSwitchTile(
            secondary: const Icon(Icons.do_not_disturb_on_outlined),
            title: const Text('Profanity filter'),
            subtitle: const Text(
              'Blocks common swearing and slurs, also when written with numbers or symbols (sh1t, @ss). '
              'Works with your own list below.',
            ),
            value: widget.group.settings?.profanityFilter ?? false,
            onChanged: (on) async {
              try {
                widget.state.setGroup(await widget.state.api.saveServerSettings(widget.group.id, {'profanityFilter': on}));
              } catch (e) {
                if (context.mounted) showError(context, e);
              }
            },
          ),
        ]),
        _FilterPunishSection(state: widget.state, group: widget.group),
        SettingsSection('Blocked words and phrases', [
          ListTile(
            leading: const Icon(Icons.block),
            title: Text(count > 0 ? '$count blocked' : (widget.group.settings?.profanityFilter ?? false) ? 'None of your own' : 'Off'),
            subtitle: const Text(
              'A message (new or edited) with one of these isn’t sent, and its writer is told this server doesn’t '
              'allow it. It applies to everyone here, moderators and the owner too.',
              style: TextStyle(color: mutedText),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: words,
                  minLines: 4,
                  maxLines: 12,
                  keyboardType: TextInputType.multiline,
                  decoration: const InputDecoration(
                    labelText: 'One word or phrase on each line',
                    helperText:
                        'Whole words, any case: “cat” stops “Cat!” but not “category”. Put * at the start or end to '
                        'also stop longer words (“cat*” stops “category” too). Up to 200.',
                    helperMaxLines: 4,
                  ),
                  onChanged: (_) => setState(() {}),
                ),
                if (edited)
                  Align(
                    alignment: Alignment.centerRight,
                    child: Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: FilledButton(onPressed: busy ? null : _save, child: const Text('Save')),
                    ),
                  ),
              ],
            ),
          ),
        ]),
      ],
    );
  }
}

/// What happens to someone who uses a blocked word (the profanity filter or the server's own list): warnings, then
/// mutes (the same length, longer each time or doubling), then a kick or ban; offences forgotten after a while.
class _FilterPunishSection extends StatefulWidget {
  const _FilterPunishSection({required this.state, required this.group});
  final AppState state;
  final Group group;

  @override
  State<_FilterPunishSection> createState() => _FilterPunishSectionState();
}

class _FilterPunishSectionState extends State<_FilterPunishSection> {
  bool busy = false;

  static String _time(int minutes) {
    final (n, unit) = minutes % 1440 == 0
        ? (minutes ~/ 1440, 'day')
        : minutes % 60 == 0
        ? (minutes ~/ 60, 'hour')
        : (minutes, 'minute');
    return '$n $unit${n == 1 ? '' : 's'}';
  }

  Future<void> _save(Map<String, dynamic> change) async {
    setState(() => busy = true);
    try {
      widget.state.setGroup(await widget.state.api.saveServerSettings(widget.group.id, {'filterPunish': change}));
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  // A dropdown of [choices] (value, label), with the saved [value] in it even if it isn't one of them.
  Widget _pick(String label, int value, List<(int, String)> choices, String key, {String Function(int)? name}) {
    final all = [
      ...choices,
      if (!choices.any((c) => c.$1 == value)) (value, name?.call(value) ?? '$value'),
    ]..sort((a, b) => a.$1.compareTo(b.$1));
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      child: DropdownButtonFormField<int>(
        isExpanded: true,
        borderRadius: BorderRadius.circular(10),
        dropdownColor: dialogColor.withValues(alpha: 1),
        key: ValueKey('$key-$value'),
        initialValue: value,
        decoration: InputDecoration(labelText: label),
        items: [for (final (v, text) in all) DropdownMenuItem(value: v, child: Text(text, overflow: TextOverflow.ellipsis))],
        onChanged: busy ? null : (v) => v == null || v == value ? null : _save({key: v}),
      ),
    );
  }

  static const _mutes = [1, 5, 10, 30, 60, 360, 1440, 10080];

  @override
  Widget build(BuildContext context) {
    final p = widget.group.settings?.filterPunish ?? const FilterPunishment();
    final mutes = [for (final m in _mutes) (m, _time(m))];
    return SettingsSection('When someone uses a blocked word', [
      AppSwitchTile(
        secondary: const Icon(Icons.volume_off_outlined),
        title: const Text('Mute them'),
        subtitle: const Text(
          'Off: the message is only refused. On: warnings first, then a mute each time, and a kick or ban if they '
          'keep going. The owner and moderators are never punished.',
        ),
        value: p.mute,
        onChanged: busy ? null : (on) => _save({'mute': on}),
      ),
      if (p.mute) ...[
        _pick('Warnings first', p.warnings, [
          (0, 'None: mute straight away'),
          for (final n in [1, 2, 3, 5]) (n, '$n warning${n == 1 ? '' : 's'}'),
        ], 'warnings'),
        _pick('First mute', p.muteMinutes, mutes, 'muteMinutes', name: _time),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          child: DropdownButtonFormField<String>(
            isExpanded: true,
            borderRadius: BorderRadius.circular(10),
            dropdownColor: dialogColor.withValues(alpha: 1),
            key: ValueKey('growth-${p.growth}'),
            initialValue: p.growth,
            decoration: const InputDecoration(labelText: 'Each mute after that'),
            items: const [
              DropdownMenuItem(value: 'same', child: Text('Same length')),
              DropdownMenuItem(value: 'add', child: Text('Longer each time')),
              DropdownMenuItem(value: 'double', child: Text('Twice as long each time')),
            ],
            onChanged: busy ? null : (v) => v == null || v == p.growth ? null : _save({'growth': v}),
          ),
        ),
        if (p.growth == 'add')
          _pick('Longer by', p.stepMinutes, mutes, 'stepMinutes', name: (m) => '+${_time(m)}'),
        _pick('Then remove them', p.kickAfter, [
          (0, 'Never'),
          for (final n in [1, 2, 3, 5, 10]) (n, 'After $n mute${n == 1 ? '' : 's'}'),
        ], 'kickAfter'),
        if (p.kickAfter > 0)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: DropdownButtonFormField<String>(
              isExpanded: true,
              borderRadius: BorderRadius.circular(10),
              dropdownColor: dialogColor.withValues(alpha: 1),
              key: ValueKey('removal-${p.removal}'),
              initialValue: p.removal,
              decoration: const InputDecoration(labelText: 'Remove by'),
              items: const [
                DropdownMenuItem(value: 'kick', child: Text('Kick (they can join again)')),
                DropdownMenuItem(value: 'ban', child: Text('Ban')),
              ],
              onChanged: busy ? null : (v) => v == null || v == p.removal ? null : _save({'removal': v}),
            ),
          ),
        _pick('Forget offences after', p.resetDays, [
          (1, '1 day without one'),
          (7, '7 days without one'),
          (30, '30 days without one'),
          (0, 'Never'),
        ], 'resetDays', name: (d) => '$d days without one'),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          child: Text(_summary(p), style: const TextStyle(color: mutedText, fontSize: 12.5)),
        ),
      ],
    ]);
  }

  // The settings in a sentence, e.g. "2 warnings, then muted for 10 minutes, 20 minutes, 30 minutes… Kicked after
  // 3 mutes."
  static String _summary(FilterPunishment p) {
    int nth(int n) => switch (p.growth) {
      'double' => p.muteMinutes * (1 << (n - 1).clamp(0, 20)),
      'add' => p.muteMinutes + p.stepMinutes * (n - 1),
      _ => p.muteMinutes,
    }.clamp(1, 28 * 1440);
    final warned = p.warnings == 0
        ? 'Muted straight away'
        : '${p.warnings} warning${p.warnings == 1 ? '' : 's'}, then muted';
    final String lengths;
    if (p.growth == 'same') {
      lengths = '${_time(p.muteMinutes)} each time';
    } else {
      final shown = p.kickAfter > 0 && p.kickAfter <= 3 ? p.kickAfter : 3;
      lengths = [for (var n = 1; n <= shown; n++) _time(nth(n))].join(', ') + (shown == p.kickAfter ? '' : '…');
    }
    final removed = p.kickAfter == 0
        ? ''
        : ' ${p.removal == 'ban' ? 'Banned' : 'Kicked'} at the next one after ${p.kickAfter} '
              'mute${p.kickAfter == 1 ? '' : 's'}.';
    return '$warned for $lengths${lengths.endsWith('…') ? '' : '.'}$removed';
  }
}

/// Picks a level (1 to 500) and a role to give at it.
class _RewardDialog extends StatefulWidget {
  const _RewardDialog({required this.roles});
  final List<Role> roles;

  @override
  State<_RewardDialog> createState() => _RewardDialogState();
}

class _RewardDialogState extends State<_RewardDialog> {
  final level = TextEditingController(text: '5');
  late String roleId = widget.roles.first.id;

  int? get _level {
    final n = int.tryParse(level.text.trim());
    return n != null && n >= 1 && n <= 500 ? n : null;
  }

  @override
  void dispose() {
    level.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final picked = _level;
    return AlertDialog(
      title: const Text('Add a role reward'),
      content: SizedBox(
        width: 360,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: level,
              autofocus: true,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(
                labelText: 'Level',
                errorText: level.text.trim().isEmpty || picked != null ? null : 'From 1 to 500',
              ),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              isExpanded: true,
              borderRadius: BorderRadius.circular(10),
              dropdownColor: dialogColor.withValues(alpha: 1),
              initialValue: roleId,
              decoration: const InputDecoration(labelText: 'Role'),
              items: [
                for (final r in widget.roles)
                  DropdownMenuItem(
                    value: r.id,
                    child: RoleName.of(r.name, r, overflow: TextOverflow.ellipsis),
                  ),
              ],
              onChanged: (id) => setState(() => roleId = id ?? roleId),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(
          onPressed: picked == null ? null : () => Navigator.pop(context, LevelReward(picked, roleId)),
          child: const Text('Add'),
        ),
      ],
    );
  }
}

String _platformLabel(String platform) => switch (platform) {
  'windows' => 'the Windows app',
  'android' => 'the Android app',
  'ios' => 'the iOS app',
  _ => 'the website',
};

/// The server's roles, highest first. Roles you can manage are dragged by their handle to change the order (who is
/// above whom: the member list, names' colours, and who can kick, ban or mute whom); roles above yours stay put.
class _RoleList extends StatefulWidget {
  const _RoleList(this.state, this.group, this.mine);
  final AppState state;
  final Group group;
  final bool Function(int index) mine;

  @override
  State<_RoleList> createState() => _RoleListState();
}

class _RoleListState extends State<_RoleList> {
  /// The order just moved into, shown until the server answers the last move.
  List<Role>? moved;
  int _moves = 0;

  /// The moves are saved one after another, so the server ends with the last one.
  Future<void> _saves = Future.value();

  Future<void> _move(int from, int to) async {
    if (from == to) return;
    final roles = [...moved ?? widget.group.roles];
    roles.insert(to, roles.removeAt(from));
    final move = ++_moves;
    setState(() => moved = roles);
    final state = widget.state, id = widget.group.id;
    final save = _saves.then((_) => state.api.orderRoles(id, [for (final r in roles) r.id]));
    _saves = save.then((_) {}, onError: (Object _) {});
    try {
      state.setGroup(await save);
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted && move == _moves) setState(() => moved = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final roles = moved ?? widget.group.roles;
    final touch = defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS;
    return ReorderableListView(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      buildDefaultDragHandles: false,
      onReorderItem: _move,
      proxyDecorator: (child, _, _) =>
          Material(color: cardColor, elevation: 6, borderRadius: BorderRadius.circular(10), child: child),
      children: [
        for (final (i, role) in roles.indexed)
          Column(
            key: ValueKey(role.id),
            mainAxisSize: MainAxisSize.min,
            children: [
              if (i > 0) const Divider(height: 1, indent: 56),
              _RoleRow(
                widget.state,
                widget.group,
                role,
                canEdit: widget.mine(i),
                moveUp: widget.mine(i) && widget.mine(i - 1) ? () => _move(i, i - 1) : null,
                moveDown: widget.mine(i) && widget.mine(i + 1) ? () => _move(i, i + 1) : null,
                handle: widget.mine(i) && roles.length > 1
                    ? Tooltip(
                        message: 'Drag to move it up or down',
                        child: touch
                            ? ReorderableDelayedDragStartListener(index: i, child: const _DragHandle())
                            : ReorderableDragStartListener(index: i, child: const _DragHandle()),
                      )
                    : null,
              ),
            ],
          ),
      ],
    );
  }
}

class _DragHandle extends StatelessWidget {
  const _DragHandle();

  @override
  Widget build(BuildContext context) => const MouseRegion(
    cursor: SystemMouseCursors.grab,
    child: Padding(padding: EdgeInsets.all(8), child: Icon(Icons.drag_indicator, color: mutedText)),
  );
}

/// A role in the list: its colour, name, whether it's automatic, and a menu to edit, move or delete it.
class _RoleRow extends StatelessWidget {
  const _RoleRow(
    this.state,
    this.group,
    this.role, {
    required this.canEdit,
    this.moveUp,
    this.moveDown,
    this.handle,
  });
  final AppState state;
  final Group group;
  final Role role;
  final bool canEdit;

  /// Null where it can't move that way.
  final VoidCallback? moveUp;
  final VoidCallback? moveDown;

  /// What to drag it by, when it can be moved.
  final Widget? handle;

  @override
  Widget build(BuildContext context) {
    final count = group.members.where((m) => m.roleIds.contains(role.id)).length;
    return ListTile(
      leading: RoleDot.of(role),
      title: Row(
        children: [
          Flexible(child: RoleName.of(role.name, role, style: const TextStyle(fontWeight: FontWeight.w700))),
          if (role.hasIcon) ...[const SizedBox(width: 6), RoleIcon(role, size: 18)],
        ],
      ),
      subtitle: Text(
        [
          count == 1 ? '1 member' : '$count members',
          if (role.permissions.contains(ServerPermission.admin))
            'administrator'
          else if (role.permissions.isNotEmpty)
            role.permissions.length == 1 ? '1 permission' : '${role.permissions.length} permissions',
          if (role.auto) 'given to everyone who joins',
          if (role.platform != null) 'everyone using ${_platformLabel(role.platform!)} · kept up to date automatically',
        ].join(' · '),
        style: const TextStyle(color: mutedText),
      ),
      onTap: canEdit ? () => _edit(context) : null,
      trailing: !canEdit
          ? const Tooltip(
              message: 'Above your highest role',
              child: Icon(Icons.lock_outline, color: mutedText, size: 20),
            )
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                ?handle,
                PopupMenuButton<String>(
              popUpAnimationStyle: popupMotion(context),
              tooltip: 'Role options',
              onSelected: (choice) => switch (choice) {
                'edit' => _edit(context),
                'up' => moveUp?.call(),
                'down' => moveDown?.call(),
                'members' => _pickMembers(context),
                'everyone' => _giveEveryone(context),
                _ => _delete(context),
              },
              itemBuilder: (_) => [
                const PopupMenuItem(
                  value: 'edit',
                  child: ListTile(leading: Icon(Icons.edit_outlined), title: Text('Edit')),
                ),
                // Giving it out from here: platform roles look after themselves, and only roles without permissions
                // you lack can be given.
                if (_canGive) ...[
                  const PopupMenuItem(
                    value: 'members',
                    child: ListTile(leading: Icon(Icons.group_add_outlined), title: Text('Add or remove members')),
                  ),
                  const PopupMenuItem(
                    value: 'everyone',
                    child: ListTile(leading: Icon(Icons.groups_outlined), title: Text('Give to everyone')),
                  ),
                ],
                if (moveUp != null)
                  const PopupMenuItem(
                    value: 'up',
                    child: ListTile(leading: Icon(Icons.arrow_upward), title: Text('Move up')),
                  ),
                if (moveDown != null)
                  const PopupMenuItem(
                    value: 'down',
                    child: ListTile(leading: Icon(Icons.arrow_downward), title: Text('Move down')),
                  ),
                // A platform role goes only when a site admin turns platform roles off.
                if (role.platform == null)
                  const PopupMenuItem(
                    value: 'delete',
                    child: ListTile(
                      leading: Icon(Icons.delete_outline, color: danger),
                      title: Text('Delete', style: TextStyle(color: danger)),
                    ),
                  ),
              ],
            ),
              ],
            ),
    );
  }

  Future<void> _edit(BuildContext context) async {
    RoleChoice? changed;
    while (true) {
      if (!context.mounted) return;
      changed = await editRole(context, group: group, role: role, draft: changed);
      if (changed == null) return;
      try {
        final after = await state.api.updateRole(
          role.id,
          name: changed.name,
          color: changed.color,
          auto: changed.auto,
          permissions: changed.permissions,
          color2: changed.color2,
          animated: changed.animated,
          hidden: changed.hidden,
          plain: changed.plain,
          mentionable: changed.mentionable,
          noLinks: changed.noLinks,
          noEmbeds: changed.noEmbeds,
        );
        state.setGroup(after);
        if (changed.icon != null) state.setGroup(await _saveIcon(state, after, role.id, changed.icon));
        return;
      } catch (e) {
        // It didn't work: the page opens again as it was left.
        if (context.mounted) showError(context, e);
      }
    }
  }

  bool get _canGive => role.platform == null && role.permissions.every(group.can);

  /// The server's members with a tick for who has this role: ticking or unticking gives or takes it. People above you
  /// can't be changed (you yourself can).
  Future<void> _pickMembers(BuildContext context) async {
    final me = state.user?.id ?? '';
    final had = {for (final m in group.members) if (m.roleIds.contains(role.id)) m.id};
    final chosen = {...had};
    final search = TextEditingController();
    final save = await showModalBottomSheet<bool>(
      sheetAnimationStyle: sheetMotion(context),
      context: context,
      isScrollControlled: true,
      builder: (context) => StatefulBuilder(
        builder: (context, setState) {
          final words = search.text.trim().toLowerCase();
          final shown = [
            for (final m in group.members)
              if (words.isEmpty ||
                  m.name.toLowerCase().contains(words) ||
                  m.username.toLowerCase().contains(words) ||
                  (m.nickname?.toLowerCase().contains(words) ?? false))
                m,
          ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
          return SafeArea(
            child: ConstrainedBox(
              constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .8),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
                    child: Row(
                      children: [
                        RoleDot.of(role, size: 18),
                        const SizedBox(width: 10),
                        Flexible(
                          child: RoleName.of(
                            role.name,
                            role,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
                          ),
                        ),
                        const Text(' · members', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                    child: TextField(
                      controller: search,
                      decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Search members'),
                      onChanged: (_) => setState(() {}),
                    ),
                  ),
                  Flexible(
                    child: ListView(
                      shrinkWrap: true,
                      children: [
                        for (final m in shown)
                          CheckboxListTile(
                            value: chosen.contains(m.id),
                            onChanged: m.id != me && !group.outranks(me, m.id)
                                ? null
                                : (on) => setState(() => on == true ? chosen.add(m.id) : chosen.remove(m.id)),
                            secondary: Avatar(m.username, size: 32),
                            title: Align(
                              alignment: Alignment.centerLeft,
                              child: MemberName(
                                m.username,
                                suffix: m.id == group.ownerId ? '  (owner)' : '',
                                group: group,
                                userId: m.id,
                                style: const TextStyle(fontWeight: FontWeight.w600),
                              ),
                            ),
                          ),
                        if (shown.isEmpty)
                          const Padding(
                            padding: EdgeInsets.all(20),
                            child: Text('Nobody matches that.', style: TextStyle(color: mutedText)),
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
          );
        },
      ),
    );
    search.dispose();
    if (save != true) return;
    final add = [for (final id in chosen) if (!had.contains(id)) id];
    final remove = [for (final id in had) if (!chosen.contains(id)) id];
    if (add.isEmpty && remove.isEmpty) return;
    try {
      state.setGroup(await state.api.setRoleMembers(role.id, add: add, remove: remove));
    } catch (e) {
      if (context.mounted) showError(context, e);
    }
  }

  Future<void> _giveEveryone(BuildContext context) async {
    final sure = await confirm(
      context,
      title: 'Give ${role.name} to everyone?',
      message: 'Everyone in the server gets it, except people above you.',
      action: 'Give to everyone',
    );
    if (!sure) return;
    try {
      state.setGroup(await state.api.setRoleMembers(role.id, everyone: true));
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

/// A role's name, colour, whether newcomers get it and its permissions, as chosen in [editRole].
typedef RoleChoice = ({
  String name,
  int color,
  int? color2,
  bool animated,
  bool auto,
  List<String> permissions,
  RoleIconChoice? icon,
  bool hidden,
  bool plain,
  bool mentionable,
  bool noLinks,
  bool noEmbeds,
});

/// A new icon for a role: an emoji, a picture (its bytes and type), or with all three null, none. Null in [RoleChoice]
/// when the icon wasn't changed.
typedef RoleIconChoice = ({String? emoji, Uint8List? bytes, String? type});

/// Puts a role's new icon (if it was changed) on the server; gives the server as it is afterwards.
Future<Group> _saveIcon(AppState state, Group group, String roleId, RoleIconChoice? icon) async {
  if (icon == null) return group;
  if (icon.emoji case final emoji?) return state.api.setRoleEmoji(roleId, emoji);
  if (icon.bytes case final bytes?) return state.api.setRolePicture(roleId, bytes, icon.type ?? 'image/png');
  return state.api.removeRoleIcon(roleId);
}

/// Opens a page for a role's name, colour, whether everyone who joins gets it, and what it lets people do. Null when
/// left without saving. Permissions you don't have yourself can't be switched (the owner has them all). [draft]: what was
/// chosen before, when that couldn't be saved.
Future<RoleChoice?> editRole(
  BuildContext context, {
  required Group group,
  Role? role,
  RoleChoice? draft,
}) => Navigator.push<RoleChoice>(
  context,
  MaterialPageRoute(
    builder: (_) => _RolePage(group: group, role: role, draft: draft),
  ),
);

class _RolePage extends StatefulWidget {
  const _RolePage({required this.group, this.role, this.draft});
  final Group group;
  final Role? role;
  final RoleChoice? draft;

  @override
  State<_RolePage> createState() => _RolePageState();
}

class _RolePageState extends State<_RolePage> {
  late final _draft = widget.draft;
  late final name = TextEditingController(text: _draft?.name ?? widget.role?.name ?? '');
  late var color = _draft?.color ?? widget.role?.color ?? roleColors[3];
  late int? color2 = _draft == null ? widget.role?.color2 : _draft.color2;
  late var animated = _draft?.animated ?? widget.role?.animated ?? false;

  /// Picking the gradient's two colours yourself (shown when the role's gradient isn't one of the presets).
  late var customGradient = color2 != null && !rolePresets.any((p) => p.$2 == color && p.$3 == color2);

  /// The icon as changed here; null while it's as it was.
  late RoleIconChoice? icon = _draft?.icon;
  bool _preparing = false; // a picture was picked for it, and is being made ready

  /// The role as it will look, for the previews: with the icon as changed here.
  Role get _shown => Role(
    widget.role?.id ?? '',
    name.text.trim(),
    color,
    color2: color2,
    animated: animated,
    icon: icon == null ? widget.role?.icon : icon!.emoji,
    iconPicture: icon == null ? widget.role?.iconPicture : null,
  );

  bool get _hasIcon => icon == null ? (widget.role?.hasIcon ?? false) : (icon!.emoji != null || icon!.bytes != null);

  Future<void> _pickIconEmoji() async {
    final emoji = await pickEmoji(context);
    if (emoji != null) setState(() => icon = (emoji: emoji, bytes: null, type: null));
  }

  Future<void> _pickIconPicture() async {
    XFile? file;
    try {
      file = await ImagePicker().pickImage(source: ImageSource.gallery);
    } catch (_) {
      if (mounted) showError(context, 'Couldn’t open your pictures. Check that the app is allowed to see them.');
      return;
    }
    if (file == null || !mounted) return;
    setState(() => _preparing = true);
    try {
      const tooBig = 'That GIF is too big. Role icons can be up to 1 MB.';
      final bytes = await readPicture(file, most: mostForSquareGif(1)) ?? (throw tooBig);
      // GIFs stay animated; anything is made a small square.
      final (Uint8List out, String type) = isGif(bytes)
          ? (await squareGif(bytes, size: 128, maxMb: 1, tooBig: tooBig), 'image/gif')
          : (await squarePicture(bytes, size: 128), 'image/png');
      if (!mounted) return; // the page was closed while the picture was being made ready
      setState(() => icon = (emoji: null, bytes: out, type: type));
    } catch (e) {
      if (mounted) showError(context, e is String ? e : 'That file isn’t a picture the app can read. Try a PNG, JPEG or GIF.');
    } finally {
      if (mounted) setState(() => _preparing = false);
    }
  }
  late var auto = _draft?.auto ?? widget.role?.auto ?? false;
  late var hidden = _draft?.hidden ?? widget.role?.hidden ?? false;
  late var plain = _draft?.plain ?? widget.role?.plain ?? false;
  late var mentionable = _draft?.mentionable ?? widget.role?.mentionable ?? true;
  late var noLinks = _draft?.noLinks ?? widget.role?.noLinks ?? false;
  late var noEmbeds = _draft?.noEmbeds ?? widget.role?.noEmbeds ?? false;
  late final perms = {...?(_draft?.permissions ?? widget.role?.permissions)};

  bool get _new => widget.role == null;

  @override
  void dispose() {
    name.dispose();
    super.dispose();
  }

  void _save() {
    final words = name.text.trim();
    if (words.isEmpty || _preparing) return;
    Navigator.pop(context, (
      name: words,
      color: color,
      color2: color2,
      animated: color2 != null && animated,
      auto: auto,
      permissions: [
        for (final p in ServerPermission.all)
          if (perms.contains(p.$1)) p.$1,
      ],
      icon: icon,
      hidden: hidden,
      plain: plain,
      mentionable: mentionable,
      noLinks: noLinks,
      noEmbeds: noEmbeds,
    ));
  }

  /// A colour to pick: the role's colour, or with [second] its gradient's second colour.
  Widget _swatch(int c, {Widget? child, VoidCallback? onTap, String? label, bool second = false}) {
    final picked = c == (second ? color2 : color);
    return Semantics(
      button: true,
      selected: picked,
      label: label ?? '#${c.toRadixString(16).padLeft(6, '0')}',
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap ?? () => setState(() => second ? color2 = c : color = c),
        child: Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(
            color: roleColor(c),
            shape: BoxShape.circle,
            border: Border.all(color: picked ? Colors.white : Colors.transparent, width: 3),
          ),
          child: child ?? (picked ? Icon(Icons.check, size: 20, color: _inkOn(c)) : null),
        ),
      ),
    );
  }

  /// A second colour that goes with [c] when a gradient is first switched on: its preset partner, or a lighter shade.
  static int _partnerFor(int c) {
    for (final (_, a, b) in rolePresets) {
      if (a == c) return b;
    }
    final hsl = HSLColor.fromColor(roleColor(c));
    return hsl.withHue((hsl.hue + 40) % 360).withLightness((hsl.lightness + .15).clamp(0, .85)).toColor().toARGB32() & 0xFFFFFF;
  }

  @override
  Widget build(BuildContext context) {
    final group = widget.group;
    final custom = !roleColors.contains(color);
    final admin = perms.contains(ServerPermission.admin);
    final ready = name.text.trim().isNotEmpty && !_preparing;
    final words = name.text.trim();
    return SettingsPage(
      title: _new ? 'Create a role' : 'Edit ${widget.role!.name}',
      actions: [
        Padding(
          padding: const EdgeInsets.only(right: 12),
          child: FilledButton(onPressed: ready ? _save : null, child: Text(_new ? 'Create' : 'Save')),
        ),
      ],
      children: [
        // How it looks: a name in the role's colour, as it shows in chats and the member list.
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 4, 4, 20),
          child: Row(
            children: [
              RoleDot(color: color, color2: color2, size: 24),
              const SizedBox(width: 12),
              Flexible(
                child: RoleName(
                  words.isEmpty ? 'New role' : words,
                  color: color,
                  color2: color2,
                  animated: animated,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 24),
                ),
              ),
              if (_hasIcon) ...[const SizedBox(width: 8), RoleIcon(_shown, size: 28, picture: icon?.bytes)],
            ],
          ),
        ),
        SettingsSection('Name', [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
            child: TextField(
              controller: name,
              autofocus: _new,
              maxLength: 32,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(labelText: 'Role name', hintText: 'e.g. Moderator'),
              onChanged: (_) => setState(() {}),
              onSubmitted: (_) => _save(),
            ),
          ),
        ]),
        // One colour, or a gradient: ready-made ones, or your own two colours.
        SettingsSection('Colour · names show in their highest role’s colour', [
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                child: SegmentedButton<bool>(
                  segments: const [
                    ButtonSegment(value: false, icon: Icon(Icons.circle), label: Text('Solid')),
                    ButtonSegment(value: true, icon: Icon(Icons.gradient), label: Text('Gradient')),
                  ],
                  selected: {color2 != null},
                  showSelectedIcon: false,
                  onSelectionChanged: (picked) => setState(() {
                    if (picked.first) {
                      // Starts from the role's colour: its preset if it begins one, else your own gradient from it.
                      color2 = _partnerFor(color);
                      customGradient = !rolePresets.any((p) => p.$2 == color && p.$3 == color2);
                    } else {
                      color2 = null;
                      customGradient = false;
                    }
                  }),
                ),
              ),
              if (color2 == null)
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Wrap(
                    spacing: 12,
                    runSpacing: 12,
                    children: [
                      for (final c in roleColors) _swatch(c),
                      // Any colour: opens a picker. Shows the custom colour once one is chosen.
                      Tooltip(
                        message: 'Custom colour',
                        child: _swatch(
                          custom ? color : 0x2B2D31,
                          label: 'Custom colour',
                          child: Icon(Icons.colorize, size: 18, color: custom ? _inkOn(color) : Colors.white70),
                          onTap: () async {
                            final picked = await pickColor(context, color);
                            if (picked != null) setState(() => color = picked);
                          },
                        ),
                      ),
                    ],
                  ),
                )
              else ...[
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Wrap(
                    spacing: 12,
                    runSpacing: 12,
                    alignment: WrapAlignment.center,
                    children: [
                      for (final (label, a, b) in rolePresets)
                        GradientSwatch(
                          label: label,
                          color: a,
                          color2: b,
                          selected: !customGradient && color == a && color2 == b,
                          onTap: () => setState(() {
                            color = a;
                            color2 = b;
                            customGradient = false;
                          }),
                        ),
                      // Your own gradient: shows the two colours to pick below.
                      GradientSwatch(
                        label: 'Custom gradient',
                        color: customGradient ? color : 0x2B2D31,
                        color2: customGradient ? color2! : 0x2B2D31,
                        selected: customGradient,
                        icon: Icons.colorize,
                        onTap: () => setState(() => customGradient = true),
                      ),
                    ],
                  ),
                ),
                if (customGradient)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                    child: Row(
                      children: [
                        Expanded(
                          child: GradientEnd(label: 'From', color: color, onPicked: (c) => setState(() => color = c)),
                        ),
                        IconButton(
                          tooltip: 'Swap',
                          onPressed: () => setState(() {
                            final first = color;
                            color = color2!;
                            color2 = first;
                          }),
                          icon: const Icon(Icons.swap_horiz),
                        ),
                        Expanded(
                          child: GradientEnd(label: 'To', color: color2!, onPicked: (c) => setState(() => color2 = c)),
                        ),
                      ],
                    ),
                  ),
              ],
            ],
          ),
          if (color2 != null)
            AppSwitchTile(
              value: animated,
              onChanged: (on) => setState(() => animated = on),
              secondary: const Icon(Icons.auto_awesome_outlined),
              title: const Text('Animated'),
              subtitle: const Text('The gradient slowly slides along the name.'),
            ),
        ]),
        SettingsSection('Icon · shows next to the names of people with this role', [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                Container(
                  width: 56,
                  height: 56,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(color: Colors.white.withValues(alpha: .06), borderRadius: BorderRadius.circular(12)),
                  child: _preparing
                      ? const SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2.4))
                      : _hasIcon
                      ? RoleIcon(_shown, size: 36, picture: icon?.bytes)
                      : const Icon(Icons.add_reaction_outlined, color: mutedText),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      OutlinedButton.icon(
                        onPressed: _preparing ? null : _pickIconEmoji,
                        icon: const Icon(Icons.emoji_emotions_outlined),
                        label: const Text('Emoji'),
                      ),
                      OutlinedButton.icon(
                        onPressed: _preparing ? null : _pickIconPicture,
                        icon: const Icon(Icons.image_outlined),
                        label: const Text('Picture'),
                      ),
                      if (_hasIcon)
                        TextButton.icon(
                          style: TextButton.styleFrom(foregroundColor: danger),
                          onPressed: _preparing ? null : () => setState(() => icon = (emoji: null, bytes: null, type: null)),
                          icon: const Icon(Icons.close),
                          label: const Text('Remove'),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ]),
        SettingsSection('Display', [
          AppSwitchTile(
            value: !plain,
            onChanged: (on) => setState(() => plain = !on),
            secondary: const Icon(Icons.palette_outlined),
            title: const Text('Colour names'),
            subtitle: const Text('Off: people with this role keep the colour of their next role down, or none.'),
          ),
          AppSwitchTile(
            value: !hidden,
            onChanged: (on) => setState(() => hidden = !on),
            secondary: const Icon(Icons.badge_outlined),
            title: const Text('Show on profiles'),
            subtitle: const Text('Off: the role isn’t listed on its members’ profiles. It still works as usual.'),
          ),
        ]),
        // Platform roles are pinged only by site admins, so this doesn't apply to them.
        if (widget.role?.platform == null)
          SettingsSection('Mentions', [
            AppSwitchTile(
              value: mentionable,
              onChanged: (on) => setState(() => mentionable = on),
              secondary: const Icon(Icons.alternate_email),
              title: const Text('Anyone can @mention this role'),
              subtitle: const Text(
                'Pings everyone with the role. Off: only people whose role lets them mention @everyone, @here and all '
                'roles can.',
              ),
            ),
          ]),
        SettingsSection('Links', [
          AppSwitchTile(
            value: noLinks,
            onChanged: (on) => setState(() => noLinks = on),
            secondary: const Icon(Icons.link_off),
            title: const Text('Can’t send links'),
            subtitle: const Text('Messages with links are refused. GIFs still work. Not for the owner, admins or moderators.'),
          ),
          AppSwitchTile(
            value: noEmbeds,
            onChanged: (on) => setState(() => noEmbeds = on),
            secondary: const Icon(Icons.visibility_off_outlined),
            title: const Text('No link previews'),
            subtitle: const Text('Their links show without a preview card. Not for the owner, admins or moderators.'),
          ),
        ]),
        SettingsSection('New members', [
          AppSwitchTile(
            value: auto,
            onChanged: (on) => setState(() => auto = on),
            secondary: const Icon(Icons.person_add_alt_1_outlined),
            title: const Text('Give to everyone who joins'),
            subtitle: const Text('New members get this role automatically.'),
          ),
        ]),
        SettingsSection('Permissions', [
          for (final (p, title, about) in ServerPermission.all)
            AppSwitchTile(
              // Administrator turns everything on; the others show as on (and fixed) while it is.
              value: perms.contains(p) || (admin && p != ServerPermission.admin),
              onChanged: !group.can(p) || (admin && p != ServerPermission.admin)
                  ? null
                  : (on) => setState(() => on ? perms.add(p) : perms.remove(p)),
              title: Text(title),
              subtitle: Text(
                group.can(p) ? about : '$about You don’t have this permission, so you can’t give it.',
                style: const TextStyle(fontSize: 12.5),
              ),
            ),
        ]),
        Padding(
          padding: const EdgeInsets.only(bottom: 24),
          child: FilledButton(
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
            onPressed: ready ? _save : null,
            child: Text(_new ? 'Create role' : 'Save changes'),
          ),
        ),
      ],
    );
  }
}

/// A gradient to pick, as a round swatch like the plain colours; its name shows on hover.
class GradientSwatch extends StatelessWidget {
  const GradientSwatch({
    super.key,
    required this.label,
    required this.color,
    required this.color2,
    required this.selected,
    required this.onTap,
    this.icon,
  });
  final String label;
  final int color;
  final int color2;
  final bool selected;
  final VoidCallback onTap;
  final IconData? icon;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: label,
    child: Semantics(
      button: true,
      selected: selected,
      label: label,
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(
            gradient: roleGradient(color, color2),
            shape: BoxShape.circle,
            border: Border.all(color: selected ? Colors.white : Colors.transparent, width: 3),
          ),
          child: icon != null
              ? Icon(icon, size: 18, color: color == color2 ? Colors.white70 : _inkOn(color))
              : selected
              ? Icon(Icons.check, size: 20, color: _inkOn(color))
              : null,
        ),
      ),
    ),
  );
}

/// One end of your own gradient: its colour, tapped to pick another.
class GradientEnd extends StatelessWidget {
  const GradientEnd({super.key, required this.label, required this.color, required this.onPicked});
  final String label;
  final int color;
  final ValueChanged<int> onPicked;

  @override
  Widget build(BuildContext context) => Material(
    color: Colors.white.withValues(alpha: .05),
    borderRadius: BorderRadius.circular(10),
    child: InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: () async {
        final picked = await pickColor(context, color);
        if (picked != null) onPicked(picked);
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Row(
          children: [
            Container(
              width: 28,
              height: 28,
              decoration: BoxDecoration(color: roleColor(color), shape: BoxShape.circle),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label, style: const TextStyle(color: mutedText, fontSize: 12)),
                  Text(
                    '#${color.toRadixString(16).padLeft(6, '0').toUpperCase()}',
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                ],
              ),
            ),
            const Icon(Icons.colorize, size: 18, color: mutedText),
          ],
        ),
      ),
    ),
  );
}

/// Black or white, whichever shows up on this colour.
Color _inkOn(int rgb) => roleColor(rgb).computeLuminance() > .45 ? Colors.black : Colors.white;

/// Pick any colour: hue, saturation and brightness sliders, or type its hex code. Null when cancelled.
Future<int?> pickColor(BuildContext context, int start) {
  var hsv = HSVColor.fromColor(roleColor(start));
  final hex = TextEditingController(text: start.toRadixString(16).padLeft(6, '0').toUpperCase());
  int rgbOf(HSVColor c) => c.toColor().toARGB32() & 0xFFFFFF;
  return showAppDialog<int>(
    context: context,
    builder: (context) => DisposeWith([hex], child: StatefulBuilder(
      builder: (context, setState) {
        void set(HSVColor c) => setState(() {
          hsv = c;
          hex.text = rgbOf(c).toRadixString(16).padLeft(6, '0').toUpperCase();
        });
        Widget slider(String label, double value, double max, List<Color> track, ValueChanged<double> onChanged) => Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: const TextStyle(color: mutedText, fontSize: 13)),
              const SizedBox(height: 6),
              SizedBox(
                height: 28,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    Container(
                      height: 12,
                      margin: const EdgeInsets.symmetric(horizontal: 12),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(6),
                        gradient: LinearGradient(colors: track),
                      ),
                    ),
                    SliderTheme(
                      data: SliderTheme.of(context).copyWith(
                        trackHeight: 0,
                        activeTrackColor: Colors.transparent,
                        inactiveTrackColor: Colors.transparent,
                        thumbColor: Colors.white,
                        overlayColor: Colors.white24,
                      ),
                      child: Slider(value: value, max: max, onChanged: onChanged),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
        return AlertDialog(
          title: const Text('Custom colour'),
          content: SizedBox(
            width: 360,
            // Scrolls: with the keyboard up for the hex code, a phone has no room for all of it.
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 56,
                        height: 56,
                        decoration: BoxDecoration(color: hsv.toColor(), shape: BoxShape.circle),
                      ),
                      const SizedBox(width: 16),
                      Expanded(
                        child: TextField(
                          controller: hex,
                          maxLength: 7,
                          decoration: const InputDecoration(labelText: 'Hex code', prefixText: '#', counterText: ''),
                          onChanged: (text) {
                            final clean = text.replaceAll('#', '').trim();
                            final n = clean.length == 6 ? int.tryParse(clean, radix: 16) : null;
                            if (n != null) setState(() => hsv = HSVColor.fromColor(roleColor(n)));
                          },
                        ),
                      ),
                    ],
                  ),
                  slider('Hue', hsv.hue, 360, [
                    for (var h = 0; h <= 360; h += 60) HSVColor.fromAHSV(1, h.toDouble(), 1, 1).toColor(),
                  ], (v) => set(hsv.withHue(v))),
                  slider('Saturation', hsv.saturation, 1, [
                    hsv.withSaturation(0).toColor(),
                    hsv.withSaturation(1).toColor(),
                  ], (v) => set(hsv.withSaturation(v))),
                  slider('Brightness', hsv.value, 1, [Colors.black, hsv.withValue(1).toColor()], (v) => set(hsv.withValue(v))),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(context, rgbOf(hsv)), child: const Text('Use colour')),
          ],
        );
      },
    )),
  );
}

/// A member, their name in their highest role's colour, and their roles. Tapping lets you pick their roles, if they're
/// below you (or you).
class _MemberRow extends StatelessWidget {
  const _MemberRow(this.state, this.group, this.member, {required this.page});
  final AppState state;
  final Group group;
  final User member;

  /// What's opened for them opens from here: the row itself goes when it's scrolled away or they leave.
  final BuildContext page;

  @override
  Widget build(BuildContext context) {
    final roles = group.rolesOf(member);
    final me = state.user?.id ?? '';
    final canPick = canPickMemberRoles(group, me, member.id);
    final actions = memberActions(group, me, member.id);
    final muted = member.muted;
    return ListTile(
      leading: Avatar(member.username, size: 36),
      title: Align(
        alignment: Alignment.centerLeft,
        child: MemberName(
          member.username,
          suffix: member.id == group.ownerId ? '  (owner)' : '',
          group: group,
          userId: member.id,
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
      ),
      subtitle: roles.isEmpty && !muted
          ? const Text('No roles', style: TextStyle(color: mutedText))
          : Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Wrap(
                spacing: 6,
                runSpacing: 4,
                children: [if (muted) _MutedChip(member.mutedUntil!), for (final r in roles) RoleChip(r)],
              ),
            ),
      trailing: !canPick && actions.isEmpty ? null : const Icon(Icons.more_horiz, color: mutedText),
      onTap: !canPick && actions.isEmpty ? null : () => _manage(page),
    );
  }

  /// What you can do to them: their roles, and the moderation [memberActions] (from the newest copy of the server).
  Future<void> _manage(BuildContext context) async {
    final me = state.user?.id ?? '';
    final canPick = canPickMemberRoles(group, me, member.id);
    final actions = memberActions(group, me, member.id);
    final picked = await showModalBottomSheet<String>(
      sheetAnimationStyle: sheetMotion(context),
      context: context,
      builder: (context) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
                child: Text(member.name, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
              ),
              ListTile(
                leading: const Icon(Icons.person_outline),
                title: const Text('View profile'),
                onTap: () => Navigator.pop(context, 'profile'),
              ),
              if (canPick)
                ListTile(
                  leading: const Icon(Icons.sell_outlined),
                  title: const Text('Roles…'),
                  onTap: () => Navigator.pop(context, 'roles'),
                ),
              for (final a in actions)
                ListTile(
                  leading: Icon(a.icon, color: a.red ? danger : null),
                  title: Text(a.label, style: TextStyle(color: a.red ? danger : null)),
                  onTap: () => Navigator.pop(context, a.action),
                ),
            ],
          ),
        ),
      ),
    );
    if (picked == null || !context.mounted) return;
    switch (picked) {
      case 'profile':
        await personMenu(context, state, member, server: group);
      case 'roles':
        await pickMemberRoles(context, state, group, member.id);
      default:
        await actOnMember(context, state, state.group?.id == group.id ? state.group! : group, member, picked);
    }
  }
}

bool canAssignRole(Group group, String me, Role role) =>
    role.platform == null && group.canManageRole(me, role) && role.permissions.every(group.can);

bool canPickMemberRoles(Group group, String me, String memberId) =>
    group.can(ServerPermission.manageRoles) &&
    group.memberById(memberId) != null &&
    (memberId == me || group.outranks(me, memberId)) &&
    group.roles.any((role) => canAssignRole(group, me, role));

Future<void> pickMemberRoles(BuildContext context, AppState state, Group server, String memberId) async {
  final group = state.group?.id == server.id ? state.group! : server;
  final me = state.user?.id ?? '';
  final member = group.memberById(memberId);
  if (member == null || !canPickMemberRoles(group, me, memberId)) return;
  final chosen = {...member.roleIds};
  final save = await showModalBottomSheet<bool>(
    sheetAnimationStyle: sheetMotion(context),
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
                child: Text('${member.name}’s roles', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
              ),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final r in group.roles)
                      CheckboxListTile(
                        value: chosen.contains(r.id),
                        // Only roles below yours, without permissions you lack, can be given or taken.
                        onChanged: !canAssignRole(group, me, r)
                            ? null
                            : (on) => setState(() => on == true ? chosen.add(r.id) : chosen.remove(r.id)),
                        secondary: RoleDot.of(r, size: 18),
                        title: RoleName.of(r.name, r, style: const TextStyle(fontWeight: FontWeight.w600)),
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
    // Keep unrelated assignments that changed while the sheet was open.
    final latest = state.group?.id == group.id ? state.group! : group;
    final current = latest.memberById(memberId);
    if (current == null) return;
    final original = member.roleIds.toSet();
    final updated = current.roleIds.toSet()
      ..removeAll(original.difference(chosen))
      ..addAll(chosen.difference(original));
    final ids = [for (final role in latest.roles) if (updated.contains(role.id)) role.id];
    state.setGroup(await state.api.setMemberRoles(group.id, memberId, ids));
  } catch (e) {
    if (context.mounted) showError(context, e);
  }
}

/// "Muted until 14:30" in a small pill, in the member list.
class _MutedChip extends StatelessWidget {
  const _MutedChip(this.until);
  final DateTime until;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
    decoration: BoxDecoration(
      color: danger.withValues(alpha: .14),
      borderRadius: BorderRadius.circular(10),
      border: Border.all(color: danger.withValues(alpha: .5)),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Icon(Icons.volume_off_outlined, size: 12, color: danger),
        const SizedBox(width: 4),
        Flexible(
          child: Text(
            'Muted until ${_MuteSettings._until(until)}',
            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: danger),
          ),
        ),
      ],
    ),
  );
}

/// A role's name in a small pill of its colour.
class RoleChip extends StatelessWidget {
  const RoleChip(this.role, {super.key, this.leading});
  final Widget? leading;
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
          leading ?? RoleDot.of(role, size: 8),
          const SizedBox(width: 5),
          // Its icon too (emoji or picture), when it has one.
          if (role.icon != null || role.iconPicture != null) ...[
            RoleIcon(role, size: 14),
            const SizedBox(width: 4),
          ],
          Flexible(
            child: Text(
              role.name,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
            ),
          ),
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
          AppSwitchTile(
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
                    isExpanded: true,
                    borderRadius: BorderRadius.circular(10),
                    dropdownColor: dialogColor.withValues(alpha: 1),
                    key: ValueKey(widget.channelId),
                    initialValue: widget.channelId,
                    decoration: const InputDecoration(labelText: 'Channel'),
                    items: [for (final c in group.channels) DropdownMenuItem(value: c.id, child: Text('# ${c.name}', overflow: TextOverflow.ellipsis))],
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

/// Right-click (or hold) someone in a server: their profile, and the roles you can give or take (they change as you
/// tick them).
Future<void> showMemberMenu(BuildContext context, AppState state, Group group, User person, Offset at) async {
  final me = state.user?.id ?? '';
  final overlay = Overlay.of(context).context.findRenderObject()! as RenderBox;
  // The roles you may hand out: below your own highest, and without permissions you don't have.
  final showRoles = canPickMemberRoles(group, me, person.id);
  var busy = false;

  Future<void> toggle(Role role, bool on) async {
    final g = state.group?.id == group.id ? state.group! : group;
    final member = g.members.where((m) => m.id == person.id).firstOrNull;
    if (member == null || busy) return;
    final chosen = {...member.roleIds};
    on ? chosen.add(role.id) : chosen.remove(role.id);
    busy = true;
    try {
      // Kept in the server's role order.
      state.setGroup(await state.api.setMemberRoles(g.id, person.id, [for (final r in g.roles) if (chosen.contains(r.id)) r.id]));
    } catch (e) {
      if (context.mounted) showError(context, e);
    } finally {
      busy = false;
    }
  }

  final actions = memberActions(group, me, person.id);
  final picked = await showMenu<String>(
    popUpAnimationStyle: popupMotion(context),
    context: context,
    position: RelativeRect.fromRect(at & const Size(1, 1), Offset.zero & overlay.size),
    items: [
      const PopupMenuItem(value: 'profile', child: Text('View profile')),
      if (actions.isNotEmpty) ...[
        const PopupMenuDivider(),
        for (final a in actions)
          PopupMenuItem(
            value: 'act:${a.action}',
            child: Row(
              children: [
                Icon(a.icon, size: 18, color: a.red ? danger : null),
                const SizedBox(width: 10),
                Text(a.label, style: TextStyle(color: a.red ? danger : null)),
              ],
            ),
          ),
      ],
      if (showRoles) ...[
        const PopupMenuDivider(),
        _MenuBlock(
          child: ListenableBuilder(
            listenable: state,
            builder: (context, _) {
              final g = state.group?.id == group.id ? state.group! : group;
              final member = g.members.where((m) => m.id == person.id).firstOrNull;
              return ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 320, minWidth: 220),
                child: ListView(
                  shrinkWrap: true,
                  padding: EdgeInsets.zero,
                  children: [
                    const Padding(
                      padding: EdgeInsets.fromLTRB(16, 4, 16, 4),
                      child: Text(
                        'ROLES',
                        style: TextStyle(color: mutedText, fontWeight: FontWeight.w700, fontSize: 12, letterSpacing: .8),
                      ),
                    ),
                    for (final r in g.roles)
                      CheckboxListTile(
                        dense: true,
                        contentPadding: const EdgeInsets.symmetric(horizontal: 16),
                        controlAffinity: ListTileControlAffinity.trailing,
                        value: member?.roleIds.contains(r.id) ?? false,
                        onChanged: member == null || !canAssignRole(g, me, r) ? null : (on) => toggle(r, on ?? false),
                        title: Row(
                          children: [
                            CircleAvatar(radius: 6, backgroundColor: roleColor(r.color)),
                            const SizedBox(width: 10),
                            Flexible(
                              child: RoleName.of(
                                r.name,
                                r,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontWeight: FontWeight.w600),
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              );
            },
          ),
        ),
      ],
    ],
  );
  if (picked == null || !context.mounted) return;
  if (picked == 'profile') {
    await personMenu(context, state, person, server: group);
  } else if (picked.startsWith('act:')) {
    final fresh = state.group?.id == group.id ? state.group! : group;
    await actOnMember(context, state, fresh, person, picked.substring(4));
  }
}

/// A live block inside a popup menu: not a menu item, so it isn't greyed out and taps don't close the menu.
class _MenuBlock extends PopupMenuEntry<String> {
  const _MenuBlock({required this.child});
  final Widget child;

  @override
  double get height => kMinInteractiveDimension;

  @override
  bool represents(String? value) => false;

  @override
  State<_MenuBlock> createState() => _MenuBlockState();
}

class _MenuBlockState extends State<_MenuBlock> {
  @override
  Widget build(BuildContext context) => widget.child;
}

/// The button on this server's invite cards: its colour and an effect, with a preview.
class _InviteButtonSetting extends StatelessWidget {
  const _InviteButtonSetting(this.state, this.group, this.button);
  final AppState state;
  final Group group;
  final InviteButton button;

  Future<void> _save(BuildContext context, InviteButton changed) async {
    try {
      state.setGroup(await state.api.saveServerSettings(group.id, {'inviteButton': changed.toJson()}));
    } catch (e) {
      if (context.mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 8, 16, 14),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Expanded(child: Text('Preview', style: TextStyle(color: mutedText))),
            InviteActionButton(style: button, label: 'Join', onPressed: () {}),
          ],
        ),
        const SizedBox(height: 14),
        Row(
          children: [
            Expanded(
              child: GradientEnd(
                label: button.color == null ? 'Colour · the app’s accent' : 'Colour',
                color: button.color ?? (accent.toARGB32() & 0xFFFFFF),
                onPicked: (c) => _save(context, InviteButton(color: c, effect: button.effect)),
              ),
            ),
            if (button.color != null) ...[
              const SizedBox(width: 8),
              IconButton(
                tooltip: 'Back to the app’s accent',
                icon: const Icon(Icons.restart_alt),
                onPressed: () => _save(context, InviteButton(effect: button.effect)),
              ),
            ],
          ],
        ),
        const SizedBox(height: 12),
        const Text('Effect', style: TextStyle(color: mutedText, fontSize: 12)),
        const SizedBox(height: 6),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final MapEntry(key: effect, value: name) in InviteButton.effects.entries)
              ChoiceChip(
                label: Text(name),
                selected: button.effect == effect,
                onSelected: (_) => _save(context, InviteButton(color: button.color, effect: effect)),
              ),
          ],
        ),
      ],
    ),
  );
}
