import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../l10n/language.dart';
import '../api.dart';
import '../audio_mode.dart';
import '../phone_audio.dart' show PhoneAudio;
import '../state.dart';
import '../track_volume.dart' show maxPersonVolume;
import '../visible_timer.dart';
import '../voice.dart' show SharedScreen, StreamHealth, StreamLevel, VoiceController, VoiceMember;
import 'camera.dart';
import 'phone_audio_sheet.dart';
import 'chat_view.dart' show ChatScreen;
import 'device_menu.dart';
import 'dialogs.dart';
import 'performance_view.dart';
import 'soundboard_bar.dart';
import 'home_screen.dart' show MembersButton;
import 'level_scale.dart';
import 'profile_card.dart' show MemberAction, actOnMember, memberActions;
import 'role_name.dart';
import 'screen_share.dart';
import 'theme.dart';
import 'window_active.dart' show windowActive;
import 'resize_edge.dart';
import 'swipe_back.dart';

Future<void> _watchTogether(BuildContext context, AppState state) async {
  final voice = state.voice;
  if (!voice.connected || voice.roomId == null) return;
  try {
    final url = await state.api.watchTogether(voice.roomId!, dmCall: voice.dmCall);
    if (!context.mounted) return;
    await showDialog<void>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('Watch together'),
        content: const Text(
          'Everyone in the call can open this player in their browser. '
          'The first person to load a YouTube link controls playback. Stay in the call to keep watching.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog), child: Text(context.l10n.cancel)),
          TextButton(
            onPressed: () async {
              Navigator.pop(dialog);
              try {
                if (await launchUrl(url, mode: LaunchMode.externalApplication)) return;
              } catch (_) {
                // Browser or device refused to open the player.
              }
              if (context.mounted) showError(context, 'Couldn’t open the player. Allow pop-ups and try again.');
            },
            child: const Text('Open player'),
          ),
        ],
      ),
    );
  } catch (e) {
    if (context.mounted) showError(context, e);
  }
}

/// The room you're talking in: everyone as a tile that lights up when they speak, and the call controls.
class VoiceView extends StatefulWidget {
  const VoiceView(this.state, {super.key, this.showHeader = true});
  final AppState state;
  final bool showHeader;

  @override
  State<VoiceView> createState() => _VoiceViewState();
}

/// Speaker events arrive for the whole room. Keep the same widget for a person
/// whose ring didn't change, including their video renderer and gesture handlers.
class SpeakerBuilder extends StatefulWidget {
  const SpeakerBuilder(this.voice, this.id, this.builder, {super.key});
  final VoiceController voice;
  final String id;
  final Widget Function(bool speaking) builder;

  @override
  State<SpeakerBuilder> createState() => _SpeakerBuilderState();
}

class _SpeakerBuilderState extends State<SpeakerBuilder> {
  late bool _speaking;
  Listenable? _events;
  Timer? _release;

  void _changed() {
    final speaking = widget.voice.speakingNow(widget.id);
    // (not for a microphone switched off or a talk key let go: nothing follows that)
    if (!speaking && onPhone && _speaking && !widget.voice.silent(widget.id)) {
      // Bridge short pauses without a repeating timer or a full-rate fade.
      // Repeated reports about other speakers mustn't extend this hold.
      _release ??= Timer(const Duration(milliseconds: 450), () {
        _release = null;
        if (!widget.voice.speakingNow(widget.id)) setState(() => _speaking = false);
      });
      return;
    }
    _release?.cancel();
    _release = null;
    if (_speaking != speaking) setState(() => _speaking = speaking);
  }

  @override
  Widget build(BuildContext context) {
    // Speaking is status information, even when animations are disabled.
    final events = TickerMode.valuesOf(context).enabled ? widget.voice.speakers : null;
    if (!identical(events, _events)) {
      _events?.removeListener(_changed);
      _events = events?..addListener(_changed);
    }
    // A rebuild can mean a mute, a new participant or a covered page.
    _release?.cancel();
    _release = null;
    _speaking = widget.voice.speakingNow(widget.id);
    return widget.builder(_speaking);
  }

  @override
  void dispose() {
    _release?.cancel();
    _events?.removeListener(_changed);
    super.dispose();
  }
}

/// Everyone's part of a call view, as it was last made: while it shows the same, the same one is handed out again and
/// Flutter leaves it alone. The call and the app say something changed for every little thing, mostly about one person
/// or nobody here. The language, the appearance and the size still reach the parts, as they ask for those themselves.
class _KeptPeople {
  final _parts = <String, (Object, Widget)>{};

  /// [id]'s part: made again when [shows], a record of all it's made from, differs from last time.
  Widget of(String id, Object shows, Widget Function() make) {
    final kept = _parts[id];
    if (kept != null && kept.$1 == shows) return kept.$2;
    final made = make();
    _parts[id] = (shows, made);
    return made;
  }

  /// Lets go of whoever isn't here any more.
  void only(Iterable<String> ids) {
    final here = ids.toSet();
    _parts.removeWhere((id, _) => !here.contains(id));
  }
}

class _VoiceViewState extends State<VoiceView> {
  AppState get state => widget.state;
  bool get showHeader => widget.showHeader;

  // Pause the quiet-speaker check while a route covers the call.
  late final VoiceController _voice;
  bool _counted = false;

  final _tiles = _KeptPeople(), _row = _KeptPeople();

  // The server whose room this is (null in a DM's call): names in their role's colours, with its icon, and the
  // nicknames people go by there. The turn, and the server the parts are made with, stay the same for as long as only
  // other things about it change (a part from an hour ago would else keep that hour's whole member list in memory).
  Group? _server;
  int _serverTurn = 0;
  Group? _newest; // compared with it last

  void _readServer() {
    final group = !_voice.dmCall && state.group?.id == _voice.groupId ? state.group : null;
    if (identical(group, _newest)) return;
    final shown = _server;
    if (group == null || shown == null || !group.sameInChat(shown)) {
      _serverTurn++;
      _server = group;
    }
    _newest = group;
  }

  // What someone's part does and shows. Both are kept (see [_KeptPeople]), so what can change meanwhile is looked up at
  // the tap.
  // Someone's camera opens bigger; otherwise their profile.
  void _open(VoiceMember m) => m.camera != null
      ? openCamera(context, _voice, m)
      : personMenu(
          context,
          state,
          User(m.id, m.name),
          server: state.group?.id == _voice.groupId ? state.group : null,
        );

  void Function(Offset at)? _menuOf(VoiceMember m) =>
      m.isYou ? null : (at) => showVoicePersonMenu(context, state, at, id: m.id, name: m.name);

  Widget _tile(VoiceMember m, bool speaking) {
    final blocked = state.isBlocked(m.id), mutedForYou = !m.isYou && _voice.isMutedForMe(m.id);
    final shows = (
      (m.name, namesTurn, _serverTurn),
      (speaking, m.muted, m.deafened, m.sharing, blocked, mutedForYou),
      (m.camera, m.isYou, m.mirrorCamera),
    );
    return _tiles.of(m.id, shows, () => _MemberTile(
      name: m.name,
      id: m.id,
      group: _server,
      speaking: speaking,
      muted: m.muted,
      deafened: m.deafened,
      sharing: m.sharing,
      blocked: blocked,
      mutedForYou: mutedForYou,
      camera: m.camera == null
          ? null
          : CameraPicture(
              m.camera!,
              mirror: m.isYou && m.mirrorCamera,
              onSwitch: m.isYou && onPhone ? _voice.switchCamera : null,
            ),
      onMenu: _menuOf(m),
      onTap: () => _open(m),
    ));
  }

  Widget _inRow(VoiceMember m, bool speaking) {
    final shows = (
      (m.name, namesTurn, _serverTurn),
      (speaking, m.muted, m.sharing),
      (m.camera, m.isYou, m.mirrorCamera),
    );
    return _row.of(m.id, shows, () => _RowPerson(
      m,
      group: _server,
      speaking: speaking,
      onTap: () => _open(m),
      onMenu: _menuOf(m),
    ));
  }

  @override
  void initState() {
    super.initState();
    _voice = state.voice;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final shown = TickerMode.valuesOf(context).enabled;
    if (shown == _counted) return;
    _counted = shown;
    shown ? _voice.callViewOpened() : _voice.callViewClosed();
  }

  @override
  void dispose() {
    if (_counted) _voice.callViewClosed();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: screenFillsCallPanel,
    builder: (context, _) => _build(context),
  );

  Widget _build(BuildContext context) {
    final voice = state.voice;
    final members = voice.members;
    _readServer();
    _tiles.only(members.map((m) => m.id));
    _row.only(members.map((m) => m.id));
    // As in a DM's call panel: the stream you watch (someone's before your own) has its fill, full screen and stop
    // buttons in the call's row; filling the room, the people, soundboard and buttons hide and the call's buttons come
    // in a bar over the stream that slides away.
    final shared = voice.screens;
    final watching = shared.any((s) => s.isYou ? voice.watchingOwnScreen : voice.isWatching(s.id));
    final docked =
        shared.where((s) => !s.isYou && voice.isWatching(s.id)).firstOrNull ??
        (voice.watchingOwnScreen ? shared.where((s) => s.isYou).firstOrNull : null);
    final filled = watching && !voice.connecting && screenFillsCallPanel.value;
    // Watching nothing any more: the next stream starts back in the room as usual.
    if (!watching && screenFillsCallPanel.value) {
      WidgetsBinding.instance.addPostFrameCallback((_) => screenFillsCallPanel.value = false);
    }
    return Column(
      children: [
        if (showHeader)
          Container(
            height: 56,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            decoration: const BoxDecoration(
              border: Border(bottom: BorderSide(color: Colors.black26)),
            ),
            child: Row(
              children: [
                const Icon(Icons.volume_up_rounded, color: mutedText),
                const SizedBox(width: 8),
                Text(voice.roomName ?? '', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                const Spacer(),
                if (state.gameAudio && isPhone) const GameAudioChip(),
                if (state.group != null && voice.groupId == state.group!.id) MembersButton(state),
              ],
            ),
          ),
        if (voice.reconnecting)
          const MaterialBanner(
            content: Text('Connection dropped. Reconnecting…'),
            actions: [SizedBox()],
            leading: Icon(Icons.wifi_off),
          ),
        Expanded(
          child: voice.connecting
              ? const Center(child: CircularProgressIndicator())
              : filled
              ? CallDock(
                  voice,
                  title: voice.roomName ?? context.l10n.call,
                  stream: docked == null || docked.isYou ? null : docked,
                  closeLabel: 'Back to the call',
                  closeIcon: Icons.close_fullscreen_rounded,
                  onClose: () => screenFillsCallPanel.value = false,
                  onFullScreen: docked == null ? null : () => openScreen(context, voice, docked),
                  child: SharedScreens(voice, inCallPanel: true, docked: docked),
                )
              : showsScreens(voice)
              // You're sharing, or watching someone's screen: it fills the space, with everyone in a row underneath.
              ? Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                  child: Column(
                    children: [
                      // Its fill, full screen and close buttons are in the call's row, not on the stream.
                      Expanded(child: SharedScreens(voice, inCallPanel: true, docked: docked, closeInRow: true)),
                      const SizedBox(height: 12),
                      SizedBox(
                        height: 92,
                        child: ListView(
                          scrollDirection: Axis.horizontal,
                          children: [
                            // (by person, so someone leaving doesn't hand everyone after them, and their picture, on)
                            for (final m in members)
                              SpeakerBuilder(voice, m.id, (speaking) => _inRow(m, speaking), key: ValueKey(m.id)),
                          ],
                        ),
                      ),
                    ],
                  ),
                )
              : Column(
                  children: [
                    // Someone's sharing: Watch shows it.
                    Padding(padding: const EdgeInsets.fromLTRB(16, 16, 16, 0), child: ScreenOffers(voice)),
                    Expanded(
                      child: LayoutBuilder(
                        builder: (context, size) => GridView.extent(
                          padding: const EdgeInsets.all(16),
                          maxCrossAxisExtent: size.maxWidth < 500 ? size.maxWidth / 2 : 220,
                          mainAxisSpacing: 12,
                          crossAxisSpacing: 12,
                          childAspectRatio: 1.15,
                          children: [
                            for (final m in members)
                              SpeakerBuilder(voice, m.id, (speaking) => _tile(m, speaking), key: ValueKey(m.id)),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
        ),
        if (voice.connected && !filled && voice.roomId != null)
          TextButton.icon(
            icon: const Icon(Icons.smart_display_rounded),
            label: const Text('Watch together · YouTube'),
            onPressed: () => _watchTogether(context, state),
          ),
        // A server's room: its soundboard (see room_sounds.dart).
        if (voice.connected && !voice.dmCall && !filled) SoundboardBar(state.roomSounds),
        if (!filled)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
            // Made a little smaller on a narrow phone rather than running off its edge.
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CallControls(voice),
                  // The stream you watch: fill the room with it, full screen or stop watching, at the far right.
                  // Not on phones: those buttons are on the stream itself (a tap shows them), with no filling.
                  if (watching && docked != null && !touchStreams) ...[
                    Container(
                      width: 1,
                      height: 36,
                      margin: const EdgeInsets.symmetric(horizontal: 16),
                      color: Colors.white.withValues(alpha: .1),
                    ),
                    _RoundButton(
                      icon: Icons.open_in_full_rounded,
                      label: 'Fill the call',
                      onTap: () => screenFillsCallPanel.value = true,
                    ),
                    const SizedBox(width: 16),
                    _RoundButton(
                      icon: Icons.fullscreen_rounded,
                      label: context.l10n.fullScreen,
                      onTap: () => openScreen(context, voice, docked),
                    ),
                    const SizedBox(width: 16),
                    _RoundButton(
                      icon: Icons.close_rounded,
                      label: docked.isYou ? 'Hide your stream' : 'Stop watching',
                      onTap: () => docked.isYou ? voice.setWatchingOwnScreen(false) : voice.stopWatching(docked.id),
                    ),
                  ],
                ],
              ),
            ),
          ),
      ],
    );
  }
}

/// Someone in the row under a stream: their round picture (or camera), and their name.
class _RowPerson extends StatelessWidget {
  const _RowPerson(this.member, {this.group, required this.speaking, required this.onTap, this.onMenu});
  final VoiceMember member;

  /// The server, in its room: the nickname they go by there, if any.
  final Group? group;
  final bool speaking;
  final VoidCallback onTap;
  final void Function(Offset at)? onMenu;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(right: 14),
    child: GestureDetector(
      onTap: onTap,
      onSecondaryTapDown: onMenu == null ? null : (d) => onMenu!(d.globalPosition),
      child: SizedBox(
        width: 72,
        child: Column(
          children: [
            member.camera != null
                ? CameraBubble(member, size: 52, speaking: speaking)
                : Avatar(member.name, size: 52, speaking: speaking),
            const SizedBox(height: 6),
            if (member.sharing) ...[const LiveBadge(small: true), const SizedBox(height: 2)],
            Text(
              group?.nameOf(member.name) ?? shownName(member.name),
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: member.muted ? mutedText : null,
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class _MemberTile extends StatelessWidget {
  const _MemberTile({
    required this.name,
    required this.id,
    this.group,
    required this.speaking,
    required this.muted,
    this.deafened = false,
    this.sharing = false,
    required this.blocked,
    this.mutedForYou = false,
    this.camera,
    this.onTap,
    this.onMenu,
  });

  /// Their camera's picture, shown filling the tile in place of their round picture.
  final Widget? camera;
  final bool deafened;
  final bool sharing;
  final String name;
  final String id;
  final Group? group;
  final bool speaking;
  final bool muted;
  final bool blocked;

  /// You muted them for yourself.
  final bool mutedForYou;
  final VoidCallback? onTap;

  /// Right-click or press and hold: their volume (at the pointer).
  final void Function(Offset at)? onMenu;

  @override
  Widget build(BuildContext context) {
    return SpeakingFade(
      speaking: speaking,
      builder: (context, t, child) => Material(
        // The fade is [SpeakingFade]'s: Material's own of each new border ran on for 200 ms after it.
        animationDuration: Duration.zero,
        color: cardColor,
        // The camera picture is cut to the tile's rounded corners.
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: speakingGreen.withValues(alpha: t), width: 2),
        ),
        child: child,
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        onSecondaryTapDown: onMenu == null ? null : (d) => onMenu!(d.globalPosition),
        child: Stack(
          children: [
            Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Opacity(
                    opacity: blocked ? .35 : 1,
                    child: Avatar(name, size: 64, speaking: speaking),
                  ),
                  const SizedBox(height: 10),
                  MemberName(
                    name,
                    group: group,
                    userId: id,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  if (blocked) const Text('Blocked', style: TextStyle(color: danger, fontSize: 12)),
                ],
              ),
            ),
            // Their camera covers their picture and name, with the name over it instead.
            if (camera != null) ...[
              Positioned.fill(child: camera!),
              Positioned(
                left: 8,
                right: 34,
                bottom: 8,
                child: Align(alignment: Alignment.centerLeft, child: CameraName(name)),
              ),
            ],
            if (sharing) const Positioned(left: 10, top: 10, child: LiveBadge()),
            if (mutedForYou)
              const Positioned(
                right: 10,
                top: 10,
                child: Tooltip(message: 'Muted for you', child: Icon(Icons.volume_off_rounded, size: 18, color: danger)),
              ),
            if (deafened)
              const Positioned(right: 10, bottom: 10, child: Icon(Icons.headset_off, size: 18, color: danger))
            else if (muted)
              const Positioned(right: 10, bottom: 10, child: Icon(Icons.mic_off, size: 18, color: danger)),
          ],
        ),
      ),
    );
  }
}

/// The call's buttons: mute, deafen, (phones) where sound plays, camera, share your screen, leave. Under the call,
/// and in the bar at the side or bottom of a stream watched full screen (screen_share.dart).
class CallControls extends StatelessWidget {
  const CallControls(this.voice, {super.key, this.vertical = false});
  final VoiceController voice;
  /// One above the other (the bar at the side of a stream watched full screen).
  final bool vertical;

  SizedBox get gap => vertical ? const SizedBox(height: 10) : const SizedBox(width: 16);

  @override
  Widget build(BuildContext context) => Flex(
    direction: vertical ? Axis.vertical : Axis.horizontal,
    mainAxisSize: MainAxisSize.min,
    mainAxisAlignment: MainAxisAlignment.center,
    children: [
      DeviceMenu(
        input: true,
        builder: (context, toggle) => _RoundButton(
          icon: voice.micLive ? Icons.mic : Icons.mic_off,
          label: voice.serverMuted
              ? context.l10n.modMute
              : voice.micLive
              ? context.l10n.mute
              : context.l10n.unmute,
          active: !(voice.micLive),
          onTap: voice.toggleMic,
          onHold: toggle,
        ),
      ),
      gap,
      DeviceMenu(
        input: false,
        builder: (context, toggle) => _RoundButton(
          icon: voice.deafened ? Icons.headset_off : Icons.headset,
          label: voice.deafened ? context.l10n.undeafen : context.l10n.deafen,
          active: voice.deafened,
          onTap: voice.toggleDeafen,
          onHold: toggle,
        ),
      ),
      // Phones: speaker, earpiece, headphones or Bluetooth, and the microphone.
      if (isPhone) ...[
        gap,
        const _AudioRouteButton(),
      ],
      if (voice.connected) ...[
        gap,
        _CameraButton(voice),
      ],
      if (VoiceController.canShareScreen && voice.connected) ...[
        gap,
        _ShareButton(voice),
      ],
      gap,
      _RoundButton(
        icon: Icons.call_end,
        label: context.l10n.leave,
        color: danger,
        // On phones the voice page closes by itself once you've left.
        onTap: voice.leave,
      ),
    ],
  );
}

/// Shares your screen. While you're live: a menu above the button to stop, or to change the stream's settings
/// (on phones it stops straight away; see [toggleScreenShare]).
class _ShareButton extends StatelessWidget {
  const _ShareButton(this.voice, {this.small = false});
  final VoiceController voice;
  final bool small;

  @override
  Widget build(BuildContext context) => _RoundButton(
    small: small,
    icon: voice.sharingScreen ? Icons.stop_screen_share_rounded : Icons.screen_share_rounded,
    label: !voice.sharingScreen
        ? context.l10n.shareScreen
        : VoiceController.choosesWhatToShare
        ? context.l10n.changeStream
        : context.l10n.stopShare,
    active: voice.sharingScreen,
    // This button's own context: the menu opens from it.
    onTap: () => toggleScreenShare(context, voice),
  );
}

/// Turns your camera on or off (a moderator's mute keeps it off; tapping then says why).
class _CameraButton extends StatelessWidget {
  const _CameraButton(this.voice, {this.small = false});
  final VoiceController voice;
  final bool small;

  @override
  Widget build(BuildContext context) => _RoundButton(
    small: small,
    icon: voice.cameraOn ? Icons.videocam_rounded : Icons.videocam_off_rounded,
    label: voice.serverMuted
        ? context.l10n.modCamera
        : voice.cameraOn
        ? context.l10n.cameraOff
        : context.l10n.cameraOn,
    active: voice.cameraOn,
    onTap: () => toggleCamera(context, voice),
  );
}

/// Phones: where sound plays (its icon) and the microphone, chosen in a sheet (phone_audio_sheet.dart).
class _AudioRouteButton extends StatelessWidget {
  const _AudioRouteButton({this.small = false});
  final bool small;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: PhoneAudio.instance,
    builder: (context, _) => _RoundButton(
      small: small,
      icon: phoneAudioIcon(PhoneAudio.instance.nowKind ?? PhoneAudio.instance.output?.kind),
      label: context.l10n.audioRoutes,
      onTap: () => unawaited(showPhoneAudioSheet(context)),
    ),
  );
}

class _RoundButton extends StatelessWidget {
  const _RoundButton({
    required this.icon,
    required this.label,
    required this.onTap,
    this.active = false,
    this.color,
    this.small = false,
    this.onHold,
  });
  final bool small;
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  /// Holding it, or right-clicking it (mute and deafen: choose the microphone or the speakers).
  final VoidCallback? onHold;
  final bool active;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: label,
      child: MotionSurface(
        color: color ?? (active ? Colors.white : cardColor),
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          onLongPress: onHold,
          onSecondaryTap: onHold,
          child: Padding(
            padding: EdgeInsets.all(small ? 11 : 16),
            child: MotionIcon(
              icon,
              size: small ? 22 : 26,
              color: color != null
                  ? Colors.white
                  : active
                  ? danger
                  : Colors.white,
            ),
          ),
        ),
      ),
    );
  }
}

/// The voice room as its own page on phones.
class VoiceScreen extends StatelessWidget {
  const VoiceScreen(this.state, {super.key});
  final AppState state;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([state, state.voice]),
      builder: (context, _) {
        if (!state.voice.connected && !state.voice.connecting) {
          // This page, not whatever is on top of it (a profile, a full-screen share), and only once.
          final route = ModalRoute.of(context);
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!context.mounted || route == null || !route.isActive || route.isFirst) return;
            if (route.isCurrent) {
              Navigator.pop(context);
            } else {
              Navigator.removeRoute(context, route);
            }
          });
        }
        return Scaffold(
          appBar: AppBar(
            title: Row(
              children: [
                const Icon(Icons.volume_up_rounded, color: mutedText, size: 20),
                const SizedBox(width: 8),
                Flexible(child: Text(state.voice.roomName ?? '', overflow: TextOverflow.ellipsis)),
              ],
            ),
            actions: [
              if (state.gameAudio && isPhone) const Padding(padding: EdgeInsets.only(right: 8), child: GameAudioChip()),
            ],
          ),
          body: SafeArea(top: false, child: VoiceView(state, showHeader: false)),
        );
      },
    );
  }
}

/// Goes to the call you're in: on a PC or tablet in the main area; on a phone, a DM's call opens its chat (with the
/// call at the top) and a server's room opens as its own page.
void openCurrentCall(BuildContext context, AppState state) {
  final voice = state.voice;
  if (MediaQuery.sizeOf(context).width >= 820) {
    unawaited(state.openCall());
    return;
  }
  // From the main screen: pages opened on top (another chat) close first, as only one chat is open at a time.
  final navigator = Navigator.of(context);
  navigator.popUntil((route) => route.isFirst);
  if (voice.dmCall) {
    final dm = state.dms.where((d) => d.id == voice.groupId).firstOrNull;
    if (dm == null) return;
    state.openDmChat(dm);
    final chat = state.chat!;
    navigator.push(SwipeBackRoute<void>(builder: (_) => ChatScreen(state, chat)));
  } else {
    navigator.push(PhonePageRoute<void>(builder: (_) => VoiceScreen(state), onWide: () => unawaited(state.openCall())));
  }
}

/// Where you're talking, e.g. "Lobby · Squad" or "Call with ben".
String _callPlace(AppState state) {
  final voice = state.voice;
  if (voice.dmCall) return 'Call with ${voice.roomName ?? ''}';
  final groupName = state.groups.where((g) => g.id == voice.groupId).firstOrNull?.name ?? '';
  return '${voice.roomName ?? ''}${groupName.isEmpty ? '' : ' · $groupName'}';
}

/// The colour for how good a connection is (see [VoiceController.connectionLevel]): green when great, through yellow
/// and orange, to red when it's lost; grey while unknown.
Color connectionColor(int? level) => switch (level) {
  3 => speakingGreen,
  2 => const Color(0xFFD4D94A),
  1 => Colors.orange,
  0 => danger,
  _ => mutedText,
};

String _connectionWords(int? level) => switch (level) {
  3 => 'Great connection',
  2 => 'Good connection',
  1 => 'Weak connection',
  0 => 'Connection lost',
  _ => 'Checking connection',
};

/// Signal bars for how good your connection to the voice server is, with the ping, in its colour; refreshes itself.
class ConnectionSignal extends StatefulWidget {
  const ConnectionSignal(this.voice, {super.key, this.showPing = true, this.size = 18});
  final VoiceController voice;
  final bool showPing;
  final double size;

  @override
  State<ConnectionSignal> createState() => _ConnectionSignalState();
}

class _ConnectionSignalState extends State<ConnectionSignal> {
  // Keep the existing sampling interval, but only schedule a frame when
  // the bars, label or tooltip actually change.
  late final _tick = VisibleTimer(windowActive, const Duration(seconds: 2), () {
    if (_signal != _drawn) setState(() {});
  });
  (bool, int?, int?)? _drawn;

  (bool, int?, int?) get _signal {
    final voice = widget.voice;
    if (voice.connecting || voice.reconnecting) return (true, null, null);
    return (false, voice.connectionLevel, voice.ping);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _tick.shown = TickerMode.valuesOf(context).enabled;
  }

  @override
  void dispose() {
    _tick.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final (waiting, level, ping) = _signal;
    _drawn = (waiting, level, ping);
    final color = waiting ? Colors.amber : connectionColor(level);
    final icon = switch (level) {
      3 || null => Icons.signal_cellular_alt,
      2 => Icons.signal_cellular_alt_2_bar,
      1 => Icons.signal_cellular_alt_1_bar,
      _ => Icons.signal_cellular_connected_no_internet_0_bar,
    };
    return Tooltip(
      message: waiting ? context.l10n.connecting : '${_connectionWords(level)}${ping == null ? '' : ' · ping $ping ms'}',
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: widget.size, color: color),
          if (widget.showPing && ping != null && !waiting) ...[
            const SizedBox(width: 3),
            Text(
              '$ping ms',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: color,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// The "you're in voice" strip above your name: where, how long, how good your connection is (and its ping), LIVE
/// while you share your screen, and a tap takes you there.
class VoiceStatusCard extends StatelessWidget {
  const VoiceStatusCard(this.state, {super.key});
  final AppState state;

  @override
  Widget build(BuildContext context) =>
      ListenableBuilder(listenable: state.voice, builder: (context, _) => _build(context));

  Widget _build(BuildContext context) {
    final voice = state.voice;
    final waiting = voice.connecting || voice.reconnecting;
    final status = voice.connecting
        ? context.l10n.connecting
        : voice.reconnecting
        ? context.l10n.reconnecting
        : voice.dmCall
        ? context.l10n.inCall
        : context.l10n.inVoice;
    return Material(
      color: railColor,
      child: InkWell(
        onTap: () => openCurrentCall(context, state),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          voice.dmCall ? Icons.phone_in_talk_rounded : Icons.volume_up_rounded,
                          size: 16,
                          color: waiting ? Colors.amber : speakingGreen,
                        ),
                        const SizedBox(width: 6),
                        Flexible(
                          child: MotionIn(
                            change: status,
                            onMount: false,
                            child: Text(
                              status,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 13,
                                color: waiting ? Colors.amber : speakingGreen,
                              ),
                            ),
                          ),
                        ),
                        // You're sharing your screen.
                        if (voice.sharingScreen) ...[const SizedBox(width: 6), const LiveBadge(small: true)],
                        const SizedBox(width: 8),
                        ConnectionSignal(voice, size: 16),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            _callPlace(state),
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 12, color: mutedText),
                          ),
                        ),
                        if (voice.since != null && !waiting) ...[
                          const Text(' · ', style: TextStyle(fontSize: 12, color: mutedText)),
                          Elapsed(voice.since!, style: const TextStyle(fontSize: 12, color: mutedText)),
                        ],
                      ],
                    ),
                    if (voice.sharingScreen) StreamViewersRow(voice),
                  ],
                ),
              ),
              if (voice.sharingScreen)
                // The menu to stop or change the stream opens from this button.
                Builder(
                  builder: (context) => IconButton(
                    tooltip: VoiceController.choosesWhatToShare ? context.l10n.changeStream : context.l10n.stopStream,
                    onPressed: () => toggleScreenShare(context, voice),
                    icon: const Icon(Icons.stop_screen_share_outlined, color: danger),
                  ),
                )
              else if (VoiceController.canShareScreen && voice.connected)
                IconButton(
                  tooltip: context.l10n.startStream,
                  onPressed: () => toggleScreenShare(context, voice),
                  icon: const Icon(Icons.screen_share_outlined),
                ),
              IconButton(
                tooltip: context.l10n.leaveVoice,
                onPressed: voice.leave,
                icon: const Icon(Icons.call_end, color: danger),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

Color _streamColor(StreamLevel? level) => switch (level) {
  StreamLevel.good => speakingGreen,
  StreamLevel.fair => Colors.amber,
  StreamLevel.poor => danger,
  _ => mutedText,
};

String _mbps(double kbps) => '${(kbps / 1000).toStringAsFixed(1)} Mbit/s';

/// On the call page's "You're live" bar: how your stream is doing (a coloured dot, frame rate,
/// bitrate). Tap it for the details and what helps.
class StreamHealthRow extends StatelessWidget {
  const StreamHealthRow(this.voice, {super.key});
  final VoiceController voice;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<StreamHealth?>(
    valueListenable: voice.screenHealth,
    builder: (context, health, _) {
      final text = health == null
          ? 'Stream: checking…'
          : [
              'Stream: ${health.label}',
              if (health.level != StreamLevel.waiting && health.fps != null) '${health.fps!.round()} fps',
              if (health.level != StreamLevel.waiting && health.kbps != null) _mbps(health.kbps!),
            ].join(' · ');
      return Padding(
        padding: const EdgeInsets.only(top: 2),
        child: InkWell(
          borderRadius: BorderRadius.circular(6),
          onTap: () => showStreamHealth(context, voice),
          child: Row(
            children: [
              Icon(Icons.circle, size: 9, color: _streamColor(health?.level)),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  text,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, color: _streamColor(health?.level)),
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}

/// Under the call's place while you share your screen: how many in the call are watching it (their names on hover).
/// How the stream itself is doing shows on the call page (see [StreamHealthRow]).
class StreamViewersRow extends StatelessWidget {
  const StreamViewersRow(this.voice, {super.key});
  final VoiceController voice;

  @override
  Widget build(BuildContext context) {
    final viewers = voice.yourViewers;
    final text = switch (viewers.length) {
      0 => 'No one watching yet',
      1 => '1 watching',
      final n => '$n watching',
    };
    final color = viewers.isEmpty ? mutedText : speakingGreen;
    return Padding(
      padding: const EdgeInsets.only(top: 2),
      child: Tooltip(
        message: viewers.isEmpty ? 'No one in the call is watching your stream' : viewers.join(', '),
        child: Row(
          children: [
            Icon(Icons.visibility_rounded, size: 13, color: color),
            const SizedBox(width: 5),
            Flexible(
              child: Text(text, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: color)),
            ),
          ],
        ),
      ),
    );
  }
}

// Just the readings from the sender, so a user can copy them without including
// the call, the source title, graphics driver, addresses or anyone's name.
String _startupReading(int seconds, StreamHealth h) => [
  seconds == 0 ? 'Start' : '+${seconds}s',
  if (h.codec != null) h.codec!,
  if (h.width != null && h.height != null) '${h.width} × ${h.height}',
  if (h.fps != null) '${h.fps!.round()} fps',
  if (h.capturedFps case final capture?) '${capture.round()} fps captured',
  if (h.kbps != null) '${_mbps(h.kbps!)} sent',
  if (h.requestedKbps != null) '${_mbps(h.requestedKbps!)} target',
  if (h.targetKbps != null) '${_mbps(h.targetKbps!.toDouble())} limit',
  if (h.heldBack == 'upload') 'Upload limited',
  if (h.heldBack == 'computer') 'CPU limited',
].join(' · ');

class _StartupReadings extends StatefulWidget {
  const _StartupReadings(this.text);
  final String text;

  @override
  State<_StartupReadings> createState() => _StartupReadingsState();
}

class _StartupReadingsState extends State<_StartupReadings> {
  bool? _copied;

  @override
  void didUpdateWidget(_StartupReadings oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.text != oldWidget.text) _copied = null;
  }

  Future<void> _copy() async {
    final text = widget.text;
    try {
      await Clipboard.setData(ClipboardData(text: text));
      if (mounted && widget.text == text) setState(() => _copied = true);
    } catch (_) {
      if (mounted) setState(() => _copied = false);
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      TextButton.icon(
        onPressed: _copy,
        icon: Icon(_copied == true ? Icons.check_rounded : Icons.copy, size: 18),
        label: Text(_copied == true ? 'Copied' : 'Copy readings'),
      ),
      if (_copied == false)
        const Text('Couldn’t copy. Select the readings below to copy them manually.', style: TextStyle(color: mutedText)),
      // Expose the text itself to screen readers, not a disabled text field.
      SelectionArea(child: Text(widget.text, style: const TextStyle(fontSize: 13))),
    ],
  );
}

/// Your stream's details, kept up to date while open: what's sent, whether it keeps up, and what helps.
Future<void> showStreamHealth(BuildContext context, VoiceController voice) => showAppDialog<void>(
  context: context,
  builder: (context) => ValueListenableBuilder<StreamHealth?>(
    valueListenable: voice.screenHealth,
    builder: (context, health, _) {
      Widget line(String label, String value) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(flex: 3, child: Text(label, style: const TextStyle(color: mutedText))),
            const SizedBox(width: 10),
            Expanded(flex: 5, child: Text(value)),
          ],
        ),
      );
      final h = health;
      final sending = h != null && h.level != StreamLevel.waiting;
      final startup = voice.screenStartup.samples;
      return AlertDialog(
        scrollable: true,
        insetPadding: const EdgeInsets.all(16),
        title: Row(
          children: [
            Icon(Icons.circle, size: 14, color: _streamColor(h?.level)),
            const SizedBox(width: 10),
            Expanded(child: Text(h == null ? 'Checking your stream…' : h.label)),
          ],
        ),
        content: SizedBox(
          width: 380,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (h == null)
                const Text('The first check comes a few seconds after you go live.', style: TextStyle(color: mutedText)),
              if (sending) ...[
                line('Picture', '${h.width ?? '?'}x${h.height ?? '?'}'),
                if (h.codec case final codec?) line('Video codec', codec),
                line('Frame rate', '${h.fps?.round() ?? '?'} of ${h.targetFps} fps'),
                if (h.capturedFps case final capture?) line('Capture', '${capture.round()} fps'),
                if (h.kbps != null)
                  line('Bitrate', '${_mbps(h.kbps!)} now${h.targetKbps == null ? '' : ', limit ${_mbps(h.targetKbps!.toDouble())}'}'),
                if (h.requestedKbps case final target?) line('WebRTC target', _mbps(target)),
                line(
                  'Encoded on',
                  switch (h.onGraphicsCard) {
                    true => 'Graphics card',
                    false => 'Processor',
                    null => '?',
                  },
                ),
                line(
                  'Held back by',
                  switch (h.heldBack) {
                    'upload' => 'Your upload',
                    'computer' => 'Your computer',
                    _ => 'No limit reported',
                  },
                ),
                if (h.encoderTotals case final counts?)
                  line(
                    'Encoder totals',
                    '${counts.reductions} rate ${counts.reductions == 1 ? 'reduction' : 'reductions'}, '
                    '${counts.skipped} ${counts.skipped == 1 ? 'frame' : 'frames'} skipped',
                  ),
              ],
              if (h?.advice case final advice?) ...[const SizedBox(height: 12), Text(advice)],
              const SizedBox(height: 12),
              const Text(
                'Movement needs more bitrate than a still picture. The stream is checked every 5 seconds.',
                style: TextStyle(color: mutedText, fontSize: 12),
              ),
              if (startup.isNotEmpty)
                ExpansionTile(
                  key: const ValueKey('stream-startup'),
                  tilePadding: EdgeInsets.zero,
                  title: const Text('First minute'),
                  expandedCrossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Time starts at the first reading. WebRTC can adjust its target below the limit.',
                      style: TextStyle(color: mutedText, fontSize: 12),
                    ),
                    _StartupReadings(startup.map((s) => _startupReading(s.seconds, s.health)).join('\n\n')),
                  ],
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.pop(context);
              Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const PerformanceScreen()));
            },
            child: const Text('Performance details'),
          ),
          TextButton(
            onPressed: () {
              Navigator.pop(context);
              voice.setScreenShare(false);
            },
            style: TextButton.styleFrom(foregroundColor: danger),
            child: Text(context.l10n.stopStream),
          ),
          TextButton(onPressed: () => Navigator.pop(context), child: Text(context.l10n.close)),
        ],
      );
    },
  ),
);

/// How long since [since], as 4:05 or 1:02:09, ticking every second.
class Elapsed extends StatefulWidget {
  const Elapsed(this.since, {super.key, this.style});
  final DateTime since;
  final TextStyle? style;

  @override
  State<Elapsed> createState() => _ElapsedState();
}

class _ElapsedState extends State<Elapsed> {
  // Not while nobody can see it (the app in the background, or a page over it): each second draws a frame.
  late final _tick = VisibleTimer(windowActive, const Duration(seconds: 1), () => setState(() {}));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _tick.shown = TickerMode.valuesOf(context).enabled;
  }

  @override
  void dispose() {
    _tick.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final d = DateTime.now().difference(widget.since);
    String two(int n) => n.toString().padLeft(2, '0');
    final h = d.inHours;
    final text = h > 0
        ? '$h:${two(d.inMinutes % 60)}:${two(d.inSeconds % 60)}'
        : '${d.inMinutes}:${two(d.inSeconds % 60)}';
    return Text(text, style: widget.style?.copyWith(fontFeatures: const [FontFeature.tabularFigures()]));
  }
}

/// On a phone, at the top of a page while you're in a call somewhere else: where, and a tap takes you back.
class ReturnToCallBar extends StatelessWidget {
  const ReturnToCallBar(this.state, {super.key, this.channelId});
  final AppState state;

  /// The page's own chat: no bar when the call is this DM's (its call is shown in the chat).
  final String? channelId;

  static bool shown(BuildContext context, AppState state, {String? channelId}) {
    final voice = state.voice;
    final here = voice.dmCall && state.dms.any((d) => d.id == voice.groupId && d.channelId == channelId);
    return (voice.connected || voice.connecting) && !here && MediaQuery.sizeOf(context).width < 820;
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([state, state.voice]),
    builder: (context, _) {
      final voice = state.voice;
      return MotionSize(
        alignment: Alignment.center,
        child: !shown(context, state, channelId: channelId)
            ? const SizedBox(width: double.infinity)
            : Material(
                color: speakingGreen.withValues(alpha: .18),
                child: InkWell(
                  onTap: () => openCurrentCall(context, state),
                  child: Padding(
                    // On a page without an app bar (COM) its colour reaches under the status bar.
                    padding: EdgeInsets.fromLTRB(16, 8 + MediaQuery.paddingOf(context).top, 16, 8),
                    child: Row(
                      children: [
                        Icon(
                          voice.dmCall ? Icons.phone_in_talk_rounded : Icons.volume_up_rounded,
                          size: 18,
                          color: speakingGreen,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            _callPlace(state),
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
                          ),
                        ),
                        if (voice.sharingScreen) ...[const LiveBadge(small: true), const SizedBox(width: 8)],
                        if (voice.since != null)
                          Elapsed(voice.since!, style: const TextStyle(fontSize: 12, color: mutedText)),
                        const SizedBox(width: 4),
                        const Icon(Icons.chevron_right, size: 18, color: mutedText),
                      ],
                    ),
                  ),
                ),
              ),
      );
    },
  );
}

/// At the top of a DM or group chat while its call is going: who's in it (lighting up as they talk), how long you've
/// been in it, and the call's buttons; or, if you're not in it, who is and a Join button.
class DmCallPanel extends StatefulWidget {
  const DmCallPanel(this.state, this.channelId, {super.key, this.keyboard});
  final AppState state;
  final String channelId;

  /// How tall the on-screen keyboard is now (a phone or iPad), from the chat below: the scaffold takes it out of
  /// MediaQuery there, so nothing would rebuild the panel when it comes up.
  final ValueNotifier<double>? keyboard;

  @override
  State<DmCallPanel> createState() => _DmCallPanelState();
}

class _DmCallPanelState extends State<DmCallPanel> {
  AppState get state => widget.state;
  String get channelId => widget.channelId;
  ValueNotifier<double>? get keyboard => widget.keyboard;

  final _people = _KeptPeople();

  /// One person: kept while they show the same (see [_KeptPeople]).
  Widget _person(_CallPerson p, {required bool inIt, VoiceMember? camera, double cameraHeight = 0, bool speaking = false}) {
    final voice = state.voice;
    final blocked = state.isBlocked(p.id), mutedForYou = inIt && voice.isMutedForMe(p.id);
    final menu = voice.connected && inIt && p.id != state.user?.id;
    final shows = (
      (p, namesTurn, speaking, blocked, mutedForYou, menu),
      camera == null ? null : (camera.camera, camera.isYou, camera.mirrorCamera, cameraHeight),
    );
    return _people.of(p.id, shows, () => _CallPersonPart(
      p,
      key: ValueKey(p.id),
      voice: voice,
      camera: camera,
      cameraHeight: cameraHeight,
      speaking: speaking,
      blocked: blocked,
      mutedForYou: mutedForYou,
      // Someone's camera opens bigger; otherwise their profile (with mute and volume while they're in your call).
      onTap: () => camera != null
          ? openCamera(context, voice, camera)
          : personMenu(
              context,
              state,
              User(p.id, p.name),
              server: state.group?.id == voice.groupId ? state.group : null,
            ),
      // Right-click or hold someone in your call to mute them for you or set their volume.
      onMenu: menu ? (at) => showVoicePersonMenu(context, state, at, id: p.id, name: p.name) : null,
    ));
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([state, state.voice]),
    builder: (context, _) {
      final dm = state.dms.where((d) => d.channelId == channelId).firstOrNull;
      final inIt = dm != null && state.inCallOf(dm);
      final show = dm != null && (inIt || dm.inCall.isNotEmpty);
      if (!show) _people.only(const []);
      // An idle DM has no reason to follow the keyboard animation or another call's speakers.
      if (!show && state.dmCallHeight != null && !(state.voice.dmCall && (state.voice.connected || state.voice.connecting))) {
        WidgetsBinding.instance.addPostFrameCallback((_) => state.setDmCallHeight(null));
      }
      return MotionSize(
        enabled: !state.resizingDmCall,
        milliseconds: 200,
        curve: Curves.easeOut,
        child: !show
            ? const SizedBox(width: double.infinity)
            : !inIt
            ? _panel(context, dm, false)
            : ListenableBuilder(
                listenable: screenFillsCallPanel,
                builder: (context, _) => _panel(context, dm, true),
              ),
      );
    },
  );

  Widget _panel(BuildContext context, DmChat dm, bool inIt) {
    final voice = state.voice;
    const no = false;
    final members = inIt ? voice.members : const <VoiceMember>[];
    final people = !inIt
        ? [
            for (final u in dm.inCall)
              (id: u.id, name: u.username, muted: no, deafened: no, sharing: no),
          ]
        : voice.connected
        ? [
            for (final m in members)
              (id: m.id, name: m.name, muted: m.muted, deafened: m.deafened, sharing: m.sharing),
          ]
        : [
            (id: state.user?.id ?? '', name: state.user?.username ?? '', muted: no, deafened: no, sharing: no),
            for (final u in dm.inCall)
              if (u.id != state.user?.id) (id: u.id, name: u.username, muted: no, deafened: no, sharing: no),
          ];
    _people.only(people.map((p) => p.id));
    // Who in the call has their camera on: their picture shows in place of their round one.
    final cameras = {
      if (inIt)
        for (final m in members)
          if (m.camera != null) m.id: m,
    };
    // Dragged taller or shorter at its bottom edge (double-click: back to fitting what's in it). With a height set,
    // the shared screens (or, without them, the people and their cameras) take the room. The height is only for
    // this call: the next one starts at the standard size again (AppState resets it when you join or leave; here
    // for a call you only looked at, once it's over).
    final screenHeight = MediaQuery.sizeOf(context).height;
    final shared = inIt ? voice.screens : const <SharedScreen>[];
    final screens = shared.isNotEmpty;
    // A screen you watch (yours too) gets at least the room it has without a height set, on top of the people and
    // the buttons (about 260): a height saved while nobody was live would leave it a thin strip.
    final watching = screens && shared.any((s) => s.isYou ? voice.watchingOwnScreen : voice.isWatching(s.id));
    final minHeight = watching
        ? (screenHeight * .45).clamp(180.0, 520.0) + 260
        : screens
        ? 260.0
        : 170.0;
    // A height dragged while watching a stream is the stream's: not watching, the panel fits what's in it again.
    final height0 = watching || !state.dmCallHeightForStream
        ? state.dmCallHeight?.clamp(minHeight, (screenHeight * .8).clamp(minHeight, double.infinity))
        : null;
    // The stream filling the panel alone (its button on the stream): the panel keeps its height, and the stream
    // takes the room of the people and the buttons too.
    final filled = watching && screenFillsCallPanel.value;
    // The stream whose sound, full screen and way back are in the sliding bar then (someone's before your own).
    final docked =
        shared.where((s) => !s.isYou && voice.isWatching(s.id)).firstOrNull ??
        (voice.watchingOwnScreen ? shared.where((s) => s.isYou).firstOrNull : null);
    // Watching nothing any more: the next stream starts back in the panel as usual.
    if (inIt && !watching && screenFillsCallPanel.value) {
      WidgetsBinding.instance.addPostFrameCallback((_) => screenFillsCallPanel.value = false);
    }
    final height1 = filled ? (height0 ?? minHeight) : height0;
    // Keep the controls, elapsed timer and device menus intact while the
    // keyboard moves. Only panel and camera geometry depends on the inset.
    final controls = filled ? null : Column(mainAxisSize: MainAxisSize.min, children: [
            if (inIt)
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (voice.connecting || voice.reconnecting)
                    Text(
                      voice.connecting ? context.l10n.connecting : context.l10n.reconnecting,
                      style: const TextStyle(color: Colors.amber, fontWeight: FontWeight.w600),
                    )
                  else ...[
                    const Icon(Icons.phone_in_talk_rounded, size: 16, color: speakingGreen),
                    const SizedBox(width: 6),
                    const Text(
                      'In call',
                      style: TextStyle(color: speakingGreen, fontWeight: FontWeight.w700),
                    ),
                    if (voice.since != null) ...[
                      const Text('  ·  ', style: TextStyle(color: mutedText)),
                      Elapsed(voice.since!, style: const TextStyle(color: mutedText)),
                    ],
                    const SizedBox(width: 10),
                    ConnectionSignal(voice, size: 16),
                  ],
                ],
              )
            else
              Text(
                people.length == 1
                    ? '${shownName(people.first.name)} is in a call'
                    : '${people.length} people are in a call',
                style: const TextStyle(color: mutedText),
              ),
            const SizedBox(height: 10),
            if (inIt)
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    DeviceMenu(
                      input: true,
                      builder: (context, toggle) => _RoundButton(
                        small: true,
                        icon: voice.micLive ? Icons.mic : Icons.mic_off,
                        label: voice.serverMuted
                            ? context.l10n.modMute
                            : voice.micLive
                            ? context.l10n.mute
                            : context.l10n.unmute,
                        active: !(voice.micLive),
                        onTap: voice.toggleMic,
                        onHold: toggle,
                      ),
                    ),
                    const SizedBox(width: 12),
                    DeviceMenu(
                      input: false,
                      builder: (context, toggle) => _RoundButton(
                        small: true,
                        icon: voice.deafened ? Icons.headset_off : Icons.headset,
                        label: voice.deafened ? context.l10n.undeafen : context.l10n.deafen,
                        active: voice.deafened,
                        onTap: voice.toggleDeafen,
                        onHold: toggle,
                      ),
                    ),
                    if (isPhone) ...[const SizedBox(width: 12), const _AudioRouteButton(small: true)],
                    if (voice.connected) ...[const SizedBox(width: 12), _CameraButton(voice, small: true)],
                    if (voice.connected && voice.roomId != null) ...[
                      const SizedBox(width: 12),
                      _RoundButton(
                        small: true,
                        icon: Icons.smart_display_rounded,
                        label: 'Watch together · YouTube',
                        onTap: () => _watchTogether(context, state),
                      ),
                    ],
                    if (VoiceController.canShareScreen && voice.connected) ...[
                      const SizedBox(width: 12),
                      _ShareButton(voice, small: true),
                    ],
                    const SizedBox(width: 12),
                    _RoundButton(
                      small: true,
                      icon: Icons.call_end,
                      label: context.l10n.hangUp,
                      color: danger,
                      onTap: voice.leave,
                    ),
                    // The stream you watch: fill the panel with it, full screen (as in the sliding bar
                    // once it fills the panel) or stop watching, at the far right.
                    if (watching && docked != null && !touchStreams) ...[
                      Container(
                        width: 1,
                        height: 30,
                        margin: const EdgeInsets.symmetric(horizontal: 12),
                        color: Colors.white.withValues(alpha: .1),
                      ),
                      _RoundButton(
                        small: true,
                        icon: Icons.open_in_full_rounded,
                        label: 'Fill the call panel',
                        onTap: () => screenFillsCallPanel.value = true,
                      ),
                      const SizedBox(width: 12),
                      _RoundButton(
                        small: true,
                        icon: Icons.fullscreen_rounded,
                        label: context.l10n.fullScreen,
                        onTap: () => openScreen(context, voice, docked),
                      ),
                      const SizedBox(width: 12),
                      _RoundButton(
                        small: true,
                        icon: Icons.close_rounded,
                        label: docked.isYou ? 'Hide your stream' : 'Stop watching',
                        onTap: () =>
                            docked.isYou ? voice.setWatchingOwnScreen(false) : voice.stopWatching(docked.id),
                      ),
                    ],
                  ],
                ),
              )
            else
              FilledButton.icon(
                style: FilledButton.styleFrom(backgroundColor: speakingGreen, foregroundColor: Colors.black),
                onPressed: () => state.callDm(dm).then((_) {
                  if (context.mounted && state.voice.error != null) showError(context, state.voice.error!);
                }),
                icon: const Icon(Icons.call),
                label: Text(context.l10n.joinCall),
              ),
    ]);
    Widget layout(BuildContext context, Widget? controls) {
    // The on-screen keyboard up (a phone or iPad, typing a message): the panel keeps to under half of the room above
    // it, so the message box and what's being sent (picked pictures) stay in sight. The panel's own minimum, and a
    // stream's usual height, are for the whole screen: on an iPad they took all the room and pushed the message box
    // under the keyboard.
    final keyboardHeight = inIt ? keyboard?.value ?? 0.0 : 0.0;
    final typing = keyboardHeight > 0;
    final typingHeight = ((screenHeight - keyboardHeight) * .45).clamp(150.0, double.infinity);
    final height = typing && (height1 != null || watching)
        ? math.min(height1 ?? double.infinity, typingHeight)
        : height1;
    // With screens shown they take the room, not the cameras. Screens nobody watches are only a bar each.
    final cameraHeight = height == null || watching
        ? 120.0
        : (height - 150 - (screens ? 56.0 * shared.length : 0)).clamp(90.0, 480.0);
    final people0 = Wrap(
      alignment: WrapAlignment.center,
      spacing: 18,
      runSpacing: 10,
      children: [
        for (final p in people)
          if (inIt)
            SpeakerBuilder(
              voice,
              p.id,
              (speaking) => _person(p, inIt: true, camera: cameras[p.id], cameraHeight: cameraHeight, speaking: speaking),
              key: ValueKey(p.id),
            )
          else
            _person(p, inIt: false),
      ],
    );
    return ResizeEdge(
      axis: Axis.vertical,
      onResize: (h) => state.setDmCallHeight(
        h.clamp(minHeight, (screenHeight * .8).clamp(minHeight, double.infinity)),
        resizing: true,
        forStream: watching,
      ),
      onDone: () => state.setDmCallHeight(state.dmCallHeight),
      onReset: () => state.setDmCallHeight(null),
      child: Container(
        width: double.infinity,
        height: height,
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
        decoration: BoxDecoration(
          color: railColor,
          border: const Border(bottom: BorderSide(color: Colors.black26)),
        ),
        child: filled
            // The call's buttons are hidden here, so they come in a bar over the stream that slides away
            // (as in full screen); its close button puts the panel back.
            ? CallDock(
                voice,
                title: context.l10n.call,
                stream: docked == null || docked.isYou ? null : docked,
                closeLabel: 'Back to the call panel',
                closeIcon: Icons.close_fullscreen_rounded,
                onClose: () => screenFillsCallPanel.value = false,
                onFullScreen: docked == null ? null : () => openScreen(context, voice, docked),
                child: SharedScreens(voice, inCallPanel: true, docked: docked),
              )
            : Column(
          children: [
            // Screens shared in this call: one you watch (yours too) is big and takes the room.
            if (watching && height != null)
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  // Its fill, full screen, close and sound buttons are in the call's row, not on the stream.
                  child: SharedScreens(voice, inCallPanel: true, docked: docked, closeInRow: true),
                ),
              )
            else if (watching)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: SizedBox(
                  height: (screenHeight * .45).clamp(180.0, 520.0),
                  child: SharedScreens(voice, inCallPanel: true, docked: docked, closeInRow: true),
                ),
              )
            // Watching none: only the notes (yours, and Watch for each other), as tall as they are, so
            // the room goes to the people and no empty space is kept for a stream.
            else if (screens)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: SharedScreens(voice, inCallPanel: true),
              ),
            if (height != null && !watching)
              Expanded(
                child: Center(child: SingleChildScrollView(child: people0)),
              )
            // Typing over a stream: the stream and the call's buttons keep the little room there is.
            else if (!(typing && watching))
              people0,
            const SizedBox(height: 10),
            controls!,
          ],
        ),
      ),
    );
    }
    if (!inIt || keyboard == null || (height1 == null && !watching)) return layout(context, controls);
    return ListenableBuilder(listenable: keyboard!, builder: layout, child: controls);

  }
}

typedef _CallPerson = ({String id, String name, bool muted, bool deafened, bool sharing});

/// One person in [DmCallPanel]: their round picture, or their camera ([cameraHeight] tall) while it's on.
class _CallPersonPart extends StatelessWidget {
  const _CallPersonPart(
    this.p, {
    super.key,
    required this.voice,
    this.camera,
    required this.cameraHeight,
    required this.speaking,
    required this.blocked,
    required this.mutedForYou,
    required this.onTap,
    this.onMenu,
  });
  final _CallPerson p;
  final VoiceController voice;
  final VoiceMember? camera;
  final double cameraHeight;
  final bool speaking, blocked, mutedForYou;
  final VoidCallback onTap;
  final void Function(Offset at)? onMenu;

  @override
  Widget build(BuildContext context) => GestureDetector(
    onTap: onTap,
    onSecondaryTapDown: onMenu == null ? null : (d) => onMenu!(d.globalPosition),
    onLongPressStart: onMenu == null ? null : (d) => onMenu!(d.globalPosition),
    child: SizedBox(
      width: camera != null ? cameraHeight * 4 / 3 : 72,
      child: Column(
        children: [
          Stack(
            clipBehavior: Clip.none,
            children: [
              Opacity(
                opacity: blocked ? .35 : 1,
                child: camera == null
                    ? Avatar(p.name, size: 56, speaking: speaking)
                    : _CallCamera(voice, camera!, speaking: speaking, height: cameraHeight),
              ),
              if (p.muted || p.deafened)
                Positioned(
                  right: -4,
                  bottom: -4,
                  child: CircleAvatar(
                    radius: 11,
                    backgroundColor: railColor,
                    child: MotionIcon(p.deafened ? Icons.headset_off : Icons.mic_off, size: 14, color: danger),
                  ),
                ),
              if (p.sharing) const Positioned(left: -6, top: -4, child: LiveBadge(small: true)),
              if (mutedForYou)
                Positioned(
                  right: -4,
                  top: -4,
                  child: CircleAvatar(
                    radius: 11,
                    backgroundColor: railColor,
                    child: const Icon(Icons.volume_off_rounded, size: 14, color: danger),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 6),
          SpeakingFade(
            speaking: speaking,
            builder: (context, t, _) => Text(
              shownName(p.name),
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: Color.lerp(
                  DefaultTextStyle.of(context).style.color ?? Theme.of(context).colorScheme.onSurface,
                  speakingGreen,
                  t,
                ),
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

/// Someone's camera in a DM or group call, in place of their round picture: wider, ringed green while they talk.
class _CallCamera extends StatelessWidget {
  const _CallCamera(this.voice, this.member, {required this.speaking, this.height = 120});
  final bool speaking;
  final VoiceController voice;
  final VoiceMember member;
  final double height;

  @override
  Widget build(BuildContext context) => SpeakingFade(
    speaking: speaking,
    builder: (context, t, child) => Container(
      width: height * 4 / 3,
      height: height,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: speakingGreen.withValues(alpha: t), width: 2),
      ),
      child: child,
    ),
    child: ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: CameraPicture(
        member.camera!,
        mirror: member.isYou && member.mirrorCamera,
        onSwitch: member.isYou && onPhone ? voice.switchCamera : null,
      ),
    ),
  );
}

class GameAudioChip extends StatelessWidget {
  const GameAudioChip({super.key});
  @override
  Widget build(BuildContext context) {
    final chip = Chip(
      avatar: Icon(Icons.sports_esports, size: 16),
      label: Text(context.l10n.inGame),
      visualDensity: VisualDensity.compact,
    );
    if (!isIOS) return chip;
    // iPhone: game audio only while headphones are in (audio_mode.dart).
    return ValueListenableBuilder<bool>(
      valueListenable: iphoneGameAudio,
      builder: (context, on, _) => on ? chip : const SizedBox.shrink(),
    );
  }
}

/// Muting someone for yourself and how loud they are for you: in their right-click menu in the call and on their
/// profile card while they're in your call.
class PersonVoiceControls extends StatelessWidget {
  const PersonVoiceControls(this.voice, {super.key, required this.id, required this.name, this.color = Colors.white});

  /// 0 to 100% in steps of 1% (a little over half the slider), then up to 500% in steps of 5%.
  static const _scale = LevelScale(max: maxPersonVolume);
  final VoiceController voice;
  final String id;
  final String name;
  final Color color;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: voice,
    builder: (context, _) {
      final muted = voice.isMutedForMe(id);
      final volume = voice.volumeOf(id);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Volume for $name',
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontWeight: FontWeight.w600, color: color),
                ),
              ),
              Text(muted ? 'Muted' : '${(volume * 100).round()}%', style: TextStyle(color: muted ? danger : mutedText)),
            ],
          ),
          Row(
            children: [
              IconButton(
                tooltip: muted ? 'Unmute for me' : 'Mute for me',
                visualDensity: VisualDensity.compact,
                onPressed: () => voice.setMutedForMe(id, !muted),
                icon: Icon(
                  muted || volume == 0 ? Icons.volume_off_rounded : Icons.volume_up_rounded,
                  size: 20,
                  color: muted ? danger : mutedText,
                ),
              ),
              Expanded(
                child: Opacity(
                  opacity: muted ? .4 : 1,
                  child: Slider(
                    value: _scale.position(volume),
                    max: _scale.divisions.toDouble(),
                    divisions: _scale.divisions,
                    // Moving the volume while muted unmutes them.
                    onChanged: (at) {
                      if (muted) voice.setMutedForMe(id, false);
                      voice.setVolume(id, _scale.value(at));
                    },
                  ),
                ),
              ),
            ],
          ),
        ],
      );
    },
  );
}

/// Right-click (or press and hold) on someone in your call: mute them for you, how loud they are for you, their
/// profile, and (in a server, as your roles allow) muting them in the server, moving them or disconnecting them.
Future<void> showVoicePersonMenu(
  BuildContext context,
  AppState state,
  Offset at, {
  required String id,
  required String name,
}) async {
  final voice = state.voice;
  final overlay = Overlay.of(context).context.findRenderObject()! as RenderBox;
  final muted = voice.isMutedForMe(id);
  final server = state.group?.id == voice.groupId ? state.group : null;
  final actions = server == null
      ? const <MemberAction>[]
      : memberActions(server, state.user?.id ?? '', id)
          .where((a) => const {'mute', 'unmute', 'move', 'disconnect'}.contains(a.action))
          .toList();
  // A group chat's call: its owner can take people out of it (they stay in the chat).
  final ownCallChat = voice.dmCall
      ? state.dms.where((d) => d.id == voice.groupId && d.isGroup && d.isOwner).firstOrNull
      : null;
  final picked = await showMenu<String>(
    popUpAnimationStyle: popupMotion(context),
    context: context,
    position: RelativeRect.fromRect(at & const Size(1, 1), Offset.zero & overlay.size),
    items: [
      PopupMenuItem<String>(
        enabled: false,
        child: SizedBox(width: 240, child: PersonVoiceControls(voice, id: id, name: name)),
      ),
      PopupMenuItem(
        value: 'mute',
        child: Row(
          children: [
            MotionIcon(muted ? Icons.volume_up_rounded : Icons.volume_off_rounded, size: 18),
            const SizedBox(width: 10),
            Text(muted ? 'Unmute for me' : 'Mute for me'),
          ],
        ),
      ),
      const PopupMenuItem(value: 'reset', child: Text('Reset volume')),
      const PopupMenuItem(value: 'profile', child: Text('View profile')),
      if (actions.isNotEmpty || ownCallChat != null) ...[
        const PopupMenuDivider(),
        if (ownCallChat != null)
          const PopupMenuItem(
            value: 'callDisconnect',
            child: Row(
              children: [Icon(Icons.phone_disabled_outlined, size: 18), SizedBox(width: 10), Text('Disconnect from call')],
            ),
          ),
        for (final a in actions)
          PopupMenuItem(
            value: 'act:${a.action}',
            child: Row(
              children: [Icon(a.icon, size: 18), const SizedBox(width: 10), Text(a.label)],
            ),
          ),
      ],
    ],
  );
  if (!context.mounted) return;
  if (picked != null && picked.startsWith('act:') && server != null) {
    await actOnMember(context, state, server, User(id, name), picked.substring(4));
  }
  if (picked == 'callDisconnect' && ownCallChat != null) {
    try {
      await state.api.disconnectFromCall(ownCallChat.id, id);
      if (context.mounted) showMessage(context, '$name was disconnected from the call');
    } catch (e) {
      if (context.mounted) showError(context, e);
    }
  }
  if (picked == 'mute') voice.setMutedForMe(id, !voice.isMutedForMe(id));
  if (picked == 'reset') voice.setVolume(id, 1);
  if (picked == 'profile' && context.mounted) {
    await personMenu(context, state, User(id, name), server: state.group?.id == voice.groupId ? state.group : null);
  }
}
