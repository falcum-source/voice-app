// Someone's profile card, opened by clicking their name or picture anywhere (a server's members, a chat, a voice room):
// their picture on their banner (a picture or colour they chose), their name and bio, when they joined, the servers
// and friends you share, and what you can do: message them, add them as a friend, block or report them. A server's
// owner can also remove or ban them from that server, and a group chat's owner can remove them from it. While they're
// in your call: mute them for you and set how loud they are for you. On a PC, a bar at the bottom sends them a DM
// (Enter) without leaving where you are; a picture, GIF or video pasted there (Ctrl+V) goes with it.
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show TargetPlatform, Uint8List, defaultTargetPlatform, kIsWeb;
import 'package:flutter/rendering.dart' show PipelineOwner, RenderProxyBox;
import 'package:flutter/scheduler.dart' show SchedulerBinding;
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart' show XFile;
import 'package:material_ui/material_ui.dart';
import 'package:pasteboard/pasteboard.dart';
import 'package:url_launcher/url_launcher.dart';

import '../api.dart';
import '../banners.dart';
import '../browser_pictures.dart';
import '../desktop.dart';
import '../l10n/language.dart';
import '../profile_cards.dart';
import '../state.dart';
import '../visible_timer.dart';
import 'card_styles.dart';
import 'chat_view.dart';
import 'com_emblem.dart';
import 'custom_emoji.dart' show ServerAvatar;
import 'custom_status.dart';
import 'dialogs.dart';
import 'profile_banner.dart';
import 'report_dialog.dart';
import 'font_choices.dart' show nameStyleOf;
import 'link_card.dart' show LinkPicture;
import 'media_to_send.dart';
import 'role_name.dart' show RoleName;
import 'screen_share.dart' show LiveBadge;
import 'server_settings.dart' show RoleChip, canAssignRole, canPickMemberRoles, pickMemberRoles;
import 'small_picture.dart';
import 'theme.dart';
import 'stories.dart';
import 'window_active.dart' show windowShown;
import 'voice_view.dart' show PersonVoiceControls;
import 'swipe_back.dart';

/// The colours of the Destinova Admin, Developer, Tester and Supporter badges (on the card, and their switches in Settings → Profile).
const adminBadgeColor = Color(0xFFE5A50A);
const developerBadgeColor = Color(0xFF8B7CF6);
const testerBadgeColor = Color(0xFF2EC4B6);
const supporterBadgeColor = Color(0xFFE8508A);

const _section = TextStyle(color: mutedText, fontWeight: FontWeight.w700, fontSize: 12, letterSpacing: .8);
const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/// Shows the card: a dialog on a PC or tablet, a sheet from the bottom on a phone. With [above] (the box it was opened
/// from, e.g. your bar at the bottom), on a PC or tablet it opens up out of that box instead, sitting just on top of it.
Future<void> showProfile(
  BuildContext context,
  AppState state,
  User person, {
  Group? server,
  DmChat? groupChat,
  Rect? above,
}) async {
  final wide = MediaQuery.sizeOf(context).width >= 820;
  // Begin before the route transition, including when opened from a menu.
  state.profileCards.prepare(person.id, server?.id);
  _ProfileCard cardIn([Animation<double>? fade]) => _ProfileCard(
    state: state,
    person: person,
    server: server,
    groupChat: groupChat,
    sheet: !wide,
    fade: fade,
  );
  final card = cardIn();
  final next = wide && above != null
      ? await _showAbove<_After>(context, above, cardIn)
      : wide
      ? await showAppDialog<_After>(
          context: context,
          builder: (context) {
            final dialog = Dialog(
              clipBehavior: Clip.none,
              insetPadding: const EdgeInsets.all(24),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 380, maxHeight: 640),
                child: card,
              ),
            );
            final animation = ModalRoute.of(context)?.animation;
            if (animation == null || MediaQuery.disableAnimationsOf(context)) return dialog;
            return surfaceMotion(animation, dialog, fade: false);
          },
        )
      : await showModalBottomSheet<_After>(
          sheetAnimationStyle: sheetMotion(context),
          context: context,
          isScrollControlled: true,
          clipBehavior: Clip.none,
          shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(18))),
          // The card paints its own box and frame, so the whole of it moves when it's pulled down.
          backgroundColor: Colors.transparent,
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .85),
          builder: (context) => _PullToClose(child: card),
        );
  if (!context.mounted || next == null) return;
  try {
    switch (next) {
      case _OpenDm(:final text, :final pictures):
        await state.messageUser(person.id);
        // Pictures and videos from the message bar go from the DM itself, so they show there while they upload.
        final chat = state.chat;
        if (pictures.isNotEmpty && chat != null) {
          unawaited(chat.send(text, picture: pictures.first, morePictures: pictures.sublist(1)));
        }
        if (!wide && context.mounted && state.chat != null) {
          // On a phone the DM opens as its own page, from the main screen.
          final navigator = Navigator.of(context);
          navigator.popUntil((route) => route.isFirst);
          final chat = state.chat!;
          await navigator.push(SwipeBackRoute<void>(builder: (_) => ChatScreen(state, chat)));
        }
      case _OpenProfile(:final user):
        await showProfile(context, state, user, server: server, groupChat: groupChat);
      case _OpenServer(:final id):
        if (!wide) Navigator.of(context).popUntil((route) => route.isFirst);
        await state.openGroup(id);
      case _WatchStream(:final live):
        // Joining a call to watch asks first, as clicking a voice room does.
        if (!state.inCallOfStream(live) &&
            state.askBeforeJoining &&
            !await confirmJoinVoice(context, state, live.roomName ?? 'the call')) {
          return;
        }
        if (!context.mounted) return;
        final navigator = Navigator.of(context);
        // Going there can close the page the card was opened from (a DM, when the stream is in a server): what goes
        // wrong is still said, from the app's own window.
        final app = Navigator.of(context, rootNavigator: true).context;
        try {
          if (!wide) navigator.popUntil((route) => route.isFirst);
          await state.watchStream(person.id, live);
          if (!wide && live.callId != null && state.chat != null) {
            // On a phone a DM (with its call) opens as its own page, from the main screen.
            final chat = state.chat!;
            unawaited(navigator.push(SwipeBackRoute<void>(builder: (_) => ChatScreen(state, chat))));
          }
          if (app.mounted && state.voice.error != null) showError(app, state.voice.error!);
        } catch (e) {
          if (app.mounted) showError(app, e);
        }
      case _Action(:final action):
        await _act(context, state, person, action, server: server, groupChat: groupChat);
    }
  } catch (e) {
    if (context.mounted) showError(context, e);
  }
}

/// The card opening upwards out of [from]: its bottom left corner on [from]'s top left, growing up from there. Clicking
/// anywhere else (or Escape) closes it.
Future<T?> _showAbove<T>(BuildContext context, Rect from, Widget Function([Animation<double>? fade]) card) {
  final screen = MediaQuery.sizeOf(context);
  const gap = 6.0, width = 360.0;
  final left = math.max(8.0, math.min(from.left, screen.width - width - 8));
  final bottom = screen.height - from.top + gap;
  final still = MediaQuery.disableAnimationsOf(context);
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Close',
    barrierColor: Colors.transparent,
    transitionDuration: still ? Duration.zero : const Duration(milliseconds: 220),
    // Keep the barrier and screen-sized positioning layer out of the transform.
    transitionBuilder: (_, _, _, child) => child,
    pageBuilder: (context, animation, _) {
      final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(16));
      Widget panel([Animation<double>? fade]) => RepaintBoundary(
        child: Stack(
          fit: StackFit.passthrough,
          clipBehavior: Clip.none,
          children: [
            // Its shadow, which fades as the card does.
            Positioned.fill(
              child: FadeTransition(
                opacity: fade ?? kAlwaysCompleteAnimation,
                child: Material(color: Colors.transparent, elevation: 12, shape: shape),
              ),
            ),
            Material(color: Colors.transparent, clipBehavior: Clip.none, shape: shape, child: card(fade)),
          ],
        ),
      );
      return Stack(
        children: [
          Positioned(
            left: left,
            bottom: bottom,
            width: width,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxHeight: math.max(200.0, math.min(640.0, screen.height - bottom - 16))),
              child: still
                  ? panel()
                  : !Appearance.instance.glassy
                  ? surfaceMotion(animation, panel(), rise: 16, alignment: Alignment.bottomLeft)
                  // Its blur has to stay out of the fade.
                  : surfaceFade(
                      animation,
                      (fade) => surfaceMotion(
                        animation, panel(fade), rise: 16, alignment: Alignment.bottomLeft, fade: false,
                      ),
                    ),
            ),
          ),
        ],
      );
    },
  );
}

/// On a phone, the card's sheet: pulling down when its contents are at the top moves the whole card (frame and glow
/// too) with your finger, and far or fast enough closes it; otherwise it springs back.
class _PullToClose extends StatefulWidget {
  const _PullToClose({required this.child});
  final Widget child;

  @override
  State<_PullToClose> createState() => _PullToCloseState();
}

class _PullToCloseState extends State<_PullToClose> with SingleTickerProviderStateMixin {
  AnimationController? back;
  double pulled = 0, from = 0;
  bool closing = false;

  @override
  void dispose() {
    back?.dispose();
    super.dispose();
  }

  bool _scrolled(ScrollNotification n) {
    if (closing || n.depth != 0) return false;
    if (n is OverscrollNotification && n.dragDetails != null && n.overscroll < 0) {
      back?.stop();
      setState(() => pulled -= n.overscroll);
    } else if (n is OverscrollNotification && n.dragDetails != null && n.overscroll > 0 && pulled > 0) {
      // Pushing back up while pulled, when the contents can't scroll (they fit): the card goes up.
      setState(() => pulled = math.max(0.0, pulled - n.overscroll));
    } else if (n is ScrollUpdateNotification && n.dragDetails != null && pulled > 0 && (n.scrollDelta ?? 0) > 0) {
      // Pushing back up while pulled: the card goes up first, and the contents stay at the top until it's back.
      final used = math.min(pulled, n.scrollDelta!);
      final position = n.context == null ? null : Scrollable.maybeOf(n.context!)?.position;
      position?.correctPixels(position.pixels - used);
      setState(() => pulled -= used);
    } else if (n is ScrollEndNotification && pulled > 0) {
      final speed = n.dragDetails?.velocity.pixelsPerSecond.dy ?? 0;
      if (pulled > 110 || speed > 700) {
        closing = true;
        Navigator.of(context).maybePop();
      } else if (MediaQuery.disableAnimationsOf(context)) {
        setState(() => pulled = 0);
      } else {
        from = pulled;
        final controller = back ??= (AnimationController(vsync: this, duration: const Duration(milliseconds: 220))
          ..addListener(_returnToTop));
        controller.forward(from: 0);
      }
    }
    return false;
  }

  void _returnToTop() => setState(() => pulled = from * (1 - Curves.easeOutCubic.transform(back!.value)));

  @override
  Widget build(BuildContext context) => NotificationListener<ScrollNotification>(
    onNotification: _scrolled,
    child: Transform.translate(
      offset: Offset(0, pulled),
      child: TickerMode(enabled: pulled == 0, child: widget.child),
    ),
  );
}

/// What to do once the card has closed.
sealed class _After {}

class _OpenDm extends _After {
  _OpenDm({this.text = '', this.pictures = const []});
  final String text;
  final List<OutgoingPicture> pictures;
}

class _OpenProfile extends _After {
  _OpenProfile(this.user);
  final User user;
}

class _OpenServer extends _After {
  _OpenServer(this.id);
  final String id;
}

/// Watch on "Streaming now": go to that call and watch their screen.
class _WatchStream extends _After {
  _WatchStream(this.live);
  final Streaming live;
}

class _Action extends _After {
  _Action(this.action);
  final String action;
}

Future<void> _act(BuildContext context, AppState state, User person, String action, {Group? server, DmChat? groupChat}) async {
  final name = person.name;
  switch (action) {
    case 'unfriend':
      if (await confirm(context, title: 'Remove $name?', message: 'You can send a new request later.', action: 'Remove')) {
        await state.removeFriend(person.id);
      }
    case 'block':
      if (await confirm(
        context,
        title: 'Block $name?',
        message: 'You won’t hear them in voice or see their messages, and they can’t message you or send you requests.',
        action: 'Block',
      )) {
        await state.setBlocked(person.id, true);
        if (context.mounted) showMessage(context, '$name blocked');
      }
    case 'unblock':
      await state.setBlocked(person.id, false);
      if (context.mounted) showMessage(context, '$name unblocked');
    case 'restrict':
      if (await confirmRestrict(context, name)) {
        await state.setRestricted(person.id, true);
        if (context.mounted) showMessage(context, '$name restricted');
      }
    case 'unrestrict':
      await state.setRestricted(person.id, false);
      if (context.mounted) showMessage(context, '$name unrestricted');
    case 'report':
      final draft = await askReport(context, title: 'Report $name');
      if (draft == null) return;
      final reportId = await state.api.report(person.id, category: draft.category, details: draft.details, groupId: server?.id);
      final failed = await draft.sendScreenshots(state.api, reportId);
      if (context.mounted &&
          !state.isBlocked(person.id) &&
          await confirm(
            context,
            title: 'Report sent',
            message: '${failed > 0 ? 'Thanks. $failed of your pictures couldn’t be sent, but the report was. ' : 'Thanks. '}'
                'Block $name too?',
            action: 'Block',
          )) {
        await state.setBlocked(person.id, true);
      }
    case 'remove' || 'ban':
      if (server == null) return;
      final ban = action == 'ban';
      if (!await confirm(
        context,
        title: '${ban ? 'Ban' : 'Kick'} $name from ${server.name}?',
        message: ban ? 'They are removed and can’t rejoin, even with a new code.' : 'They can rejoin with an invite code.',
        action: ban ? 'Ban' : 'Kick',
      )) {
        return;
      }
      await state.api.removeMember(server.id, person.id, ban: ban);
      await state.reloadGroup();
    case 'mute':
      if (server == null) return;
      final minutes = await showAppDialog<int>(
        context: context,
        builder: (context) => SimpleDialog(
          title: Text('Mute $name for…'),
          children: [
            for (final (label, minutes) in const [
              ('1 minute', 1),
              ('5 minutes', 5),
              ('10 minutes', 10),
              ('1 hour', 60),
              ('1 day', 24 * 60),
              ('1 week', 7 * 24 * 60),
              ('28 days', 28 * 24 * 60),
            ])
              SimpleDialogOption(onPressed: () => Navigator.pop(context, minutes), child: Text(label)),
          ],
        ),
      );
      if (minutes == null) return;
      await state.api.muteMember(server.id, person.id, minutes);
      await state.reloadGroup();
      if (context.mounted) showMessage(context, '$name can’t write or talk in ${server.name} for now');
    case 'unmute':
      if (server == null) return;
      await state.api.unmuteMember(server.id, person.id);
      await state.reloadGroup();
      if (context.mounted) showMessage(context, '$name can write and talk again');
    case 'disconnect':
      if (server == null) return;
      await state.api.disconnectMember(server.id, person.id);
      if (context.mounted) showMessage(context, '$name was disconnected from voice');
    case 'move':
      if (server == null) return;
      final from = server.rooms.where((r) => r.inVoice.any((u) => u.id == person.id)).firstOrNull;
      final to = await showAppDialog<VoiceRoom>(
        context: context,
        builder: (context) => SimpleDialog(
          title: Text('Move $name to…'),
          children: [
            for (final room in server.rooms)
              if (room.id != from?.id && !room.isCom)
                SimpleDialogOption(
                  onPressed: () => Navigator.pop(context, room),
                  child: Row(
                    children: [
                      const Icon(Icons.volume_up_outlined, size: 18, color: mutedText),
                      const SizedBox(width: 10),
                      Expanded(child: Text(room.name, overflow: TextOverflow.ellipsis)),
                    ],
                  ),
                ),
          ],
        ),
      );
      if (to == null || !context.mounted) return;
      await moveToRoom(context, state, server, person, to);
    case 'nickname':
      if (server == null) return;
      await changeNickname(context, state, server, person);
    case 'removeFromChat':
      if (groupChat == null) return;
      if (await confirm(
        context,
        title: 'Remove $name?',
        message: 'They leave ${groupChat.title} and stop seeing its messages.',
        action: 'Remove',
      )) {
        await state.removeFromDm(groupChat, person.id);
      }
  }
}

/// Something a moderator can do to a member of a server, for menus: [action] goes to [actOnMember].
typedef MemberAction = ({String action, IconData icon, String label, bool red});

/// What you ([me]) can do to [personId] in [server]: mute or unmute, nickname, move, disconnect, kick and ban. Each
/// needs its permission, and (but your own nickname) that they're below you in the server's roles.
List<MemberAction> memberActions(Group server, String me, String personId) {
  final member = server.memberById(personId);
  final above = member != null && personId != me && server.outranks(me, personId);
  final muted = member?.muted ?? false;
  final canMute = above && server.can(ServerPermission.mute);
  final inVoice = server.rooms.any((r) => r.inVoice.any((u) => u.id == personId));
  return [
    if (canMute && muted)
      (action: 'unmute', icon: Icons.volume_up_outlined, label: 'Unmute in ${server.name}', red: false),
    if (canMute && !muted)
      (action: 'mute', icon: Icons.volume_off_outlined, label: 'Mute in ${server.name}…', red: false),
    if (canNickname(server, me, personId))
      (action: 'nickname', icon: Icons.badge_outlined, label: 'Change nickname', red: false),
    if (canMoveIn(server, me, personId)) (action: 'move', icon: Icons.move_down, label: 'Move to…', red: false),
    if (above && inVoice && server.can(ServerPermission.disconnect))
      (action: 'disconnect', icon: Icons.phone_disabled_outlined, label: 'Disconnect from voice', red: false),
    if (above && server.can(ServerPermission.kick))
      (action: 'remove', icon: Icons.person_remove_outlined, label: 'Kick from ${server.name}', red: true),
    if (above && server.can(ServerPermission.ban))
      (action: 'ban', icon: Icons.gavel, label: 'Ban from ${server.name}', red: true),
  ];
}

/// Does one of [memberActions] to [person] in [server] (asking first where it should), and shows what went wrong.
Future<void> actOnMember(BuildContext context, AppState state, Group server, User person, String action) async {
  try {
    await _act(context, state, person, action, server: server);
  } catch (e) {
    if (context.mounted) showError(context, e);
  }
}

/// Moves [person] (in one of [server]'s voice rooms) to [to], and says so.
Future<void> moveToRoom(BuildContext context, AppState state, Group server, User person, VoiceRoom to) async {
  await state.api.moveMember(server.id, person.id, to.id);
  // They show in the new room straight away (the server lists them there too until their app has switched).
  state.showMoved(server.id, person, to.id);
  if (state.group?.id == server.id) await state.reloadGroup(quiet: true);
  if (context.mounted) showMessage(context, '${person.name} was moved to ${to.name}');
}

/// Asks for [person]'s nickname in [server] (your own, or someone's below you with Manage nicknames) and saves it.
/// Left empty, it's cleared and their display name shows there again.
Future<void> changeNickname(BuildContext context, AppState state, Group server, User person) async {
  final mine = person.id == state.user?.id;
  final nickname = await askText(
    context,
    title: mine ? 'Change nickname' : 'Change ${person.name}’s nickname',
    label: 'Nickname in ${server.name} (empty for none)',
    initial: server.nicknameOf(person.username) ?? '',
    action: 'Save',
    allowEmpty: true,
  );
  if (nickname == null) return;
  final fresh = await state.api.setNickname(server.id, person.id, nickname);
  state.setGroup(fresh);
  if (!context.mounted) return;
  final who = mine ? 'Your' : '${person.name}’s';
  showMessage(context, nickname.isEmpty ? '$who nickname was cleared' : '$who nickname is now $nickname');
}

/// Whether you can change [personId]'s nickname in [server]: your own always, someone else's with Manage nicknames
/// when you're above them.
bool canNickname(Group server, String me, String personId) =>
    server.memberById(personId) != null &&
    (personId == me || (server.can(ServerPermission.manageNicknames) && server.outranks(me, personId)));

/// Whether you can move [personId] to another of [server]'s voice rooms: they're in one, there's another, you have
/// Move members and are above them in the server's roles.
bool canMoveIn(Group server, String me, String personId) =>
    personId != me &&
    server.rooms.any((r) => !r.isCom && !r.inVoice.any((u) => u.id == personId)) &&
    server.can(ServerPermission.move) &&
    server.rooms.any((r) => r.inVoice.any((u) => u.id == personId)) &&
    server.memberById(personId) != null &&
    server.outranks(me, personId);

/// The card eases to its new height when the rest of the profile comes in, or something is added to it or goes: it did
/// that in one frame, and its top edge jumped up the screen.
///
/// A sheet that grows is drawn once at its full height and only slides up further from under the edge of the screen.
/// Anywhere else (and to shrink) the card is laid out again at each height on the way, so its bottom edge always shows.
/// That waits until the card has come in: nothing in it is drawn again for every frame of its way in.
class _CardGrowth extends StatefulWidget {
  const _CardGrowth({required this.sheet, required this.child});
  final bool sheet;
  final Widget child;

  @override
  State<_CardGrowth> createState() => _CardGrowthState();
}

class _CardGrowthState extends State<_CardGrowth> with SingleTickerProviderStateMixin {
  late final _growth = AnimationController(vsync: this, duration: const Duration(milliseconds: 160), value: 1);

  @override
  void dispose() {
    _growth.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _GrowingCard(
    growth: _growth,
    opening: MediaQuery.disableAnimationsOf(context) ? null : ModalRoute.of(context)?.animation,
    sheet: widget.sheet,
    child: widget.child,
  );
}

class _GrowingCard extends SingleChildRenderObjectWidget {
  const _GrowingCard({required this.growth, required this.opening, required this.sheet, required super.child});
  final AnimationController growth;

  /// The transition that brings the card in; null with reduced motion.
  final Animation<double>? opening;
  final bool sheet;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderGrowingCard(growth, opening, sheet);

  @override
  void updateRenderObject(BuildContext context, _RenderGrowingCard renderObject) => renderObject.opening = opening;
}

class _RenderGrowingCard extends RenderProxyBox {
  _RenderGrowingCard(this.growth, this._opening, this.sheet);
  final AnimationController growth;
  final bool sheet;

  Animation<double>? get opening => _opening;
  Animation<double>? _opening;
  set opening(Animation<double>? to) {
    if (to == _opening) return;
    if (attached) _opening?.removeStatusListener(_opened);
    _opening = to;
    if (attached) to?.addStatusListener(_opened);
  }

  /// The height the card wants, and the one it had when that last changed.
  double? _full;
  double _from = 0;
  Duration _changedAt = Duration.zero;

  /// Whether the card has to be asked again how tall it wants to be: not when only [growth] has moved on.
  bool _ask = true;
  BoxConstraints? _room;
  bool _layingOut = false;

  /// A new height that came while the card was still coming in.
  bool _waiting = false;

  double get _shown => _full! + (_from - _full!) * (1 - Curves.easeOutCubic.transform(growth.value));

  void _grown() {
    // It's set off from within the layout below, which is already using it.
    if (_layingOut) return;
    if (growth.value == 1) _ask = true;
    super.markNeedsLayout();
  }

  void _opened(AnimationStatus status) {
    if (!_waiting || status != AnimationStatus.completed) return;
    _waiting = false;
    growth.forward(from: 0);
  }

  @override
  void markNeedsLayout() {
    _ask = true;
    super.markNeedsLayout();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    growth.addListener(_grown);
    _opening?.addStatusListener(_opened);
  }

  @override
  void detach() {
    growth.removeListener(_grown);
    _opening?.removeStatusListener(_opened);
    super.detach();
  }

  void _changeTo(double height, {required bool sameRoom}) {
    final before = _full;
    if (before == height) return;
    if (before == null) {
      _full = _from = height;
      return;
    }
    final now = SchedulerBinding.instance.currentFrameTimeStamp;
    // A list in the card that opens or closes has a movement of its own: a new height every frame, followed as it is.
    final alongside = now - _changedAt < const Duration(milliseconds: 40) && (before - _shown).abs() < 8;
    _changedAt = now;
    _waiting = false;
    final opening = _opening;
    // As the card sets off it takes a new height at once: it moves too fast there for it to show.
    if (opening == null || opening.value < .2 || !sameRoom || alongside) {
      _full = _from = height;
      growth.value = 1;
      return;
    }
    _from = _shown;
    _full = height;
    if (opening.isCompleted || (sheet && height > _from)) {
      growth.forward(from: 0);
    } else {
      _waiting = true;
      growth.value = 0;
    }
  }

  @override
  void performLayout() {
    final child = this.child!;
    _layingOut = true;
    if (_ask || constraints != _room) {
      child.layout(constraints, parentUsesSize: true);
      _changeTo(child.size.height, sameRoom: constraints == _room);
      _ask = false;
      _room = constraints;
    }
    _layingOut = false;
    final shown = constraints.constrainHeight(_shown);
    if (shown == _full || (sheet && shown < _full!)) {
      child.layout(constraints, parentUsesSize: true);
    } else {
      child.layout(constraints.copyWith(minHeight: shown, maxHeight: shown), parentUsesSize: true);
    }
    size = constraints.constrain(Size(child.size.width, shown));
  }
}

class _ProfileCard extends StatefulWidget {
  const _ProfileCard({
    required this.state,
    required this.person,
    this.server,
    this.groupChat,
    required this.sheet,
    this.fade,
  });

  /// It lies against the bottom of a phone's screen.
  final bool sheet;

  /// See [StyledCard.fade].
  final Animation<double>? fade;
  final AppState state;
  final User person;
  final Group? server;
  final DmChat? groupChat;

  @override
  State<_ProfileCard> createState() => _ProfileCardState();
}

class _ProfileCardState extends State<_ProfileCard> {
  Profile? profile;
  String? error;
  bool busy = false;
  late final VisibleTimer _activityTimer;

  AppState get state => widget.state;
  bool get isMe => widget.person.id == state.user?.id;

  @override
  void initState() {
    super.initState();
    profile = state.profileCards.peek(widget.person.id, widget.server?.id);
    _load();
    _activityTimer = VisibleTimer(windowShown, const Duration(minutes: 1), () {
      if (busy || profile == null || !(ModalRoute.of(context)?.isCurrent ?? true)) return;
      unawaited(_load(refresh: true));
    }, refreshOnResume: true);
    state.addListener(_changed);
    HardwareKeyboard.instance.addHandler(_pasteKey);
    // The website gets pastes from the browser; the chat under the card leaves them while the card is open.
    _stopBrowserPictures = listenForBrowserPictures(
      wanted: () => _canQuickMessage && !_sending && (ModalRoute.of(context)?.isCurrent ?? true),
      onPictures: (pictures, others) =>
          _addPictures([for (final bytes in pictures) () async => bytesToSend(await bytes())], others),
      onDrop: () {},
    );
  }

  @override
  void dispose() {
    _activityTimer.dispose();
    state.removeListener(_changed);
    HardwareKeyboard.instance.removeHandler(_pasteKey);
    _stopBrowserPictures?.call();
    for (final picture in _attached) {
      picture.discard();
    }
    _message.dispose();
    _messageFocus.dispose();
    super.dispose();
  }

  // A new server snapshot can change these. Status updates and typing
  // should not repeatedly scan a large member list.
  Group? _roleServer;
  int? _level;
  Role? _nameRole;
  List<Role> _visibleRoles = const [];

  void _updateRoles(Group? server) {
    if (identical(server, _roleServer)) return;
    _roleServer = server;
    final member = server?.memberById(widget.person.id);
    final roles = member == null ? const <Role>[] : server!.rolesOf(member);
    _nameRole = roles.where((r) => !r.plain).firstOrNull;
    _visibleRoles = roles.where((r) => !r.hidden).toList();
    _level = server?.levels == true ? member?.level : null;
  }

  bool _removingRole = false;

  Future<void> _removeRole(Group server, Role role) async {
    if (_removingRole) return;
    final id = widget.person.id;
    final member = server.memberById(id);
    if (member == null || !member.roleIds.contains(role.id)) return;
    setState(() => _removingRole = true);
    try {
      final ids = member.roleIds.where((value) => value != role.id).toList();
      state.setGroup(await state.api.setMemberRoles(server.id, id, ids));
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _removingRole = false);
    }
  }

  // Your own card shows the status you just picked.
  void _changed() {
    if (mounted) setState(() {});
  }

  /// Your own card: choose your status, and set your custom status.
  Widget _statusPicker() {
    final status = state.user?.status ?? 'online';
    final custom = state.user == null ? null : state.customStatusOf(state.user!);
    Widget row({required Widget leading, required Widget label, Widget? trailing, bool selected = false, VoidCallback? onTap}) =>
        Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: onTap,
            child: AnimatedContainer(
              duration: Motion.time(context, 150),
              curve: Motion.enter,
              height: 34,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              decoration: BoxDecoration(
                color: selected ? _ink.withValues(alpha: .07) : null,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                children: [
                  SizedBox(width: 16, child: Center(child: leading)),
                  const SizedBox(width: 10),
                  Expanded(child: label),
                  ?trailing,
                ],
              ),
            ),
          ),
        );
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(6),
      decoration: BoxDecoration(color: _boxColor, borderRadius: BorderRadius.circular(12)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Your custom status: tap to set or change it, the cross clears it.
          Container(
            decoration: BoxDecoration(
              color: _ink.withValues(alpha: .04),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: _ink.withValues(alpha: .06)),
            ),
            child: row(
              onTap: () => editCustomStatus(context, state),
              leading: MotionIcon(custom == null ? Icons.add_reaction_outlined : Icons.edit_outlined, size: 15, color: _muted),
              label: custom != null && !custom.expired
                  ? CustomStatusLine(custom, style: const TextStyle(fontSize: 13))
                  : Text(
                      'Set a custom status',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 13, color: _muted),
                    ),
              trailing: custom == null
                  ? null
                  : IconButton(
                      tooltip: 'Clear custom status',
                      visualDensity: VisualDensity.compact,
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints.tightFor(width: 24, height: 24),
                      icon: const Icon(Icons.close, size: 14),
                      onPressed: () async {
                        try {
                          await state.setCustomStatus();
                        } catch (e) {
                          if (mounted) showError(context, e);
                        }
                      },
                    ),
            ),
          ),
          const SizedBox(height: 4),
          for (final (value, hint) in [
            ('online', 'Shows as idle by itself when you’re away for a while'),
            ('idle', 'People see you’re away'),
            ('dnd', context.l10n.dndHint),
            ('offline', 'You look offline to everyone else'),
          ]) ...[
            Tooltip(
              message: hint,
              waitDuration: const Duration(milliseconds: 600),
              child: row(
                selected: value == status,
                onTap: value == status
                    ? null
                    : () async {
                        try {
                          await state.setStatus(value);
                        } catch (e) {
                          if (mounted) showError(context, e);
                        }
                      },
                leading: StatusDot(value, size: 10),
                label: Text(
                  statusLook(value).$2,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: value == status ? FontWeight.w600 : FontWeight.w500,
                    color: value == status ? null : _muted,
                  ),
                ),
                trailing: value == status ? Icon(Icons.check_rounded, size: 16, color: _accent) : null,
              ),
            ),
            // In sight, not only in the tooltip: it's for the whole account, so set on a PC it silences your phone as well.
            if (value == 'dnd' && status == 'dnd')
              Padding(
                padding: const EdgeInsets.fromLTRB(36, 0, 10, 6),
                child: Text(context.l10n.dndHint, style: TextStyle(fontSize: 12, color: _muted)),
              ),
          ],
        ],
      ),
    );
  }

  // The custom status to show under the name: yours as you set it; someone else's from their card once it has loaded.
  CustomStatus? get _customStatus {
    final custom = isMe || profile == null ? state.customStatusOf(widget.person) : profile!.user.customStatus;
    return custom == null || custom.expired ? null : custom;
  }

  int _request = 0;
  Future<void> _load({bool force = false, bool refresh = false}) async {
    final request = ++_request;
    try {
      final loaded = await state.profileCards.load(widget.person.id, widget.server?.id, force: force || refresh);
      if (!mounted || request != _request || identical(loaded, profile)) return;
      setState(() {
        profile = loaded;
        error = null;
      });
    } catch (e) {
      if (!mounted || request != _request) return;
      if (profile != null && !force && !ProfileCards.denied(e)) return;
      setState(() {
        profile = null;
        error = e.toString();
      });
    }
  }

  /// Profile actions run right here and the card shows the new state.
  Future<void> _updateProfile(Future<void> Function() action) async {
    setState(() => busy = true);
    try {
      await action();
      if (mounted) await _load(force: true);
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final person = widget.person;
    final p = profile;
    // Opened from a server: the nickname they go by there, if any, with their own name under it. The open server's
    // newest copy, so a nickname just changed shows at once.
    final server = state.group?.id == widget.server?.id ? state.group : widget.server;
    _updateRoles(server);
    final me = state.user?.id ?? '';
    final canEditRoles = server != null && canPickMemberRoles(server, me, person.id);
    final nickname = server?.nicknameOf(person.username);
    final title = nickname ?? person.name;
    final look = p?.look ?? (isMe ? state.profileCards.myLook : null);
    final style = cardStyleOf(look?.cardStyle);
    final banner = ProfileBanner.colorOf(person.username, look);
    _boxColor = style.box(banner);
    _light = style.light(banner);
    final content = Material(
      type: MaterialType.transparency,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        // While the card eases to a lower height it's taller than all of this: the message bar stays at its bottom edge.
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
      Flexible(
      // No bounce: on a phone, pulling down at the top moves the whole card instead (see _PullToClose).
      child: SingleChildScrollView(
        physics: const ClampingScrollPhysics(),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            // The banner, with the picture overlapping its bottom edge.
            LayoutBuilder(
              builder: (context, box) {
                final bannerHeight = ProfileBanner.heightFor(box.maxWidth);
                Banners.instance.cardWidth = bannerPixels(context, box.maxWidth);
                return SizedBox(
              // Room for the whole picture: 84 + 2 × 5 ring, starting 46 above the banner's bottom edge.
              height: bannerHeight + 52,
              child: Stack(
                children: [
                  CardEffectOver(
                    keepScene: look?.keepBannerEffect ?? false,
                    child: ProfileBanner(userId: person.id, username: person.username, look: look, height: bannerHeight),
                  ),
                  Positioned(
                    left: 18,
                    top: bannerHeight - 46,
                    child: Container(
                      padding: const EdgeInsets.all(5),
                      decoration: BoxDecoration(color: style.top(banner), shape: BoxShape.circle),
                      child: GifsPlay(
                        playing: true,
                        child: Avatar(
                          person.username,
                          size: 84,
                          status: isMe ? state.myStatus : p?.user.status ?? state.statusOf(person),
                          statusRing: style.top(banner),
                        ),
                      ),
                    ),
                  ),
                  if (!isMe && p != null) Positioned(right: 8, top: bannerHeight + 6, child: _moreMenu(p, server)),
                ],
              ),
            );
              },
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // The chips sit on the name's baseline, so they line up with it whatever its font.
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: [
                      // In a server, in their highest role's colours there, as in its member list and chat.
                      Flexible(
                        child: RoleName.of(
                          title,
                          _nameRole,
                          overflow: TextOverflow.ellipsis,
                          // In the font they picked for their name, if they did.
                          style: nameStyleOf(person.username, const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
                        ),
                      ),
                      const SizedBox(width: 8),
                      if (isMe) const _Chip('You'),
                      if (p == null ? state.friends.has(person.id) : p.friend == 'friends') const _Chip('Friend', icon: Icons.check),
                      if (p?.blocked ?? state.isBlocked(person.id)) const _Chip('Blocked', color: danger)
                      else if (p?.restricted ?? state.isRestricted(person.id)) const _Chip('Restricted'),
                      if (widget.server != null && widget.server!.ownerId == person.id)
                        const _Chip('Owner', icon: Icons.star_rounded),

                    ],
                  ),
                  StoryReplay(state, person.id),
                  // Small, under the name: their name with its # number, what people add them with (tap to copy).
                  // The only place it shows.
                  if (nickname != null)
                    Text(person.name, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15)),
                  if (person.username != title)
                    GestureDetector(
                      onTap: () async {
                        try {
                          await Clipboard.setData(ClipboardData(text: person.username));
                          if (context.mounted) showMessage(context, 'Copied ${person.username}');
                        } catch (_) {
                          if (context.mounted) showMessage(context, context.l10n.copyFailed);
                        }
                      },
                      child: Text(person.username, style: TextStyle(color: _muted, fontSize: 13)),
                    ),
                  // Badges they chose to show: one of Destinova's admins (not a server's), a developer, one of the app's
                  // testers, a supporter.
                  if (p != null && p.badges.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    // Small icons only; the badge's name shows on hover (computer) or tap / long press (phone).
                    Wrap(runSpacing: 4, children: [
                      if (p.badges.contains('admin'))
                        const _BadgeIcon('Destinova Admin', icon: Icons.verified_user_rounded, color: adminBadgeColor),
                      if (p.badges.contains('developer'))
                        const _BadgeIcon('Developer', icon: Icons.code_rounded, color: developerBadgeColor),
                      if (p.badges.contains('tester'))
                        const _BadgeIcon('Tester', icon: Icons.science_rounded, color: testerBadgeColor),
                      if (p.badges.contains('supporter'))
                        const _BadgeIcon('Supporter', icon: Icons.favorite_rounded, color: supporterBadgeColor),
                    ]),
                  ],
                  // Their custom status, if they have one.
                  if (_customStatus case final custom?) ...[
                    const SizedBox(height: 6),
                    CustomStatusLine(custom, maxLines: 3, style: const TextStyle(fontSize: 14)),
                  ],
                  const SizedBox(height: 16),
                  if (error != null)
                    Text(error!, style: const TextStyle(color: danger))
                  else if (p == null) ...[
                    if (isMe) ...[_statusPicker(), const SizedBox(height: 12)]
                    else ...[
                      Row(children: [
                        Expanded(child: _placeholder(40)),
                        const SizedBox(width: 10),
                        Expanded(child: _placeholder(40)),
                      ]),
                      const SizedBox(height: 18),
                    ],
                    if (look != null && look.bio.isNotEmpty) ...[
                      _box([
                        Text('ABOUT ME', style: _sectionStyle),
                        const SizedBox(height: 6),
                        SelectableText(look.bio),
                      ]),
                      const SizedBox(height: 12),
                    ],
                    Semantics(label: 'Loading profile', child: _placeholder(66)),
                    const SizedBox(height: 12),
                    _placeholder(88),
                  ] else ...[
                    if (!isMe) ...[_buttons(p), const SizedBox(height: 18)],
                    // In your call: mute them for you and how loud they are for you.
                    if (!isMe)
                      ListenableBuilder(
                        listenable: state.voice,
                        builder: (context, _) => !state.voice.inCallWithMe(person.id)
                            ? const SizedBox.shrink()
                            : Padding(
                                padding: const EdgeInsets.only(bottom: 12),
                                child: _box([
                                  Text('IN YOUR CALL', style: _sectionStyle),
                                  const SizedBox(height: 6),
                                  PersonVoiceControls(
                                    state.voice,
                                    id: person.id,
                                    name: title,
                                    color: Theme.of(context).colorScheme.onSurface,
                                  ),
                                ]),
                              ),
                      ),
                    // Sharing their screen in a call right now, with Watch when it's a call you can join.
                    if ((isMe ? state.myStreaming : p.user.streaming) case final live?) ...[
                      _box([
                        Row(
                          children: [
                            Text('STREAMING NOW', style: _sectionStyle),
                            SizedBox(width: 8),
                            LiveBadge(small: true),
                          ],
                        ),
                        const SizedBox(height: 8),
                        _StreamingNow(
                          live,
                          isMe: isMe,
                          watching: state.inCallOfStream(live) && state.voice.isWatching(person.id),
                          onWatch: isMe || !live.canWatch ? null : () => Navigator.pop(context, _WatchStream(live)),
                        ),
                      ]),
                      const SizedBox(height: 12),
                    ],
                    // Live on a channel they linked (Twitch, YouTube): Watch opens the stream.
                    for (final live in p.user.live) ...[
                      _box([
                        Row(
                          children: [
                            Text('LIVE ON ${live.site.toUpperCase()}', style: _sectionStyle),
                            const SizedBox(width: 8),
                            const LiveBadge(small: true),
                          ],
                        ),
                        const SizedBox(height: 8),
                        _LiveOutside(live, api: state.api),
                      ]),
                      const SizedBox(height: 12),
                    ],
                    // The Twitch and YouTube channels they linked and chose to show: each opens the channel.
                    if (p.channels.isNotEmpty) ...[
                      _box([
                        Text('CHANNELS', style: _sectionStyle),
                        const SizedBox(height: 4),
                        for (final channel in p.channels) _Channel(channel),
                      ]),
                      const SizedBox(height: 12),
                    ],
                    // What they're doing, as their Windows app found it: a game, or an app they added.
                    if ((isMe && Desktop.available ? state.myActivity : p.user.activity) case final playing?) ...[
                      _box([
                        Text(playing.kind == 'using' ? 'RIGHT NOW' : 'PLAYING', style: _sectionStyle),
                        const SizedBox(height: 8),
                        _Playing(playing, userId: person.id, api: state.api),
                      ]),
                      const SizedBox(height: 12),
                    ],
                    if ((isMe && p.canManageHistory) || (p.gameHistory?.isNotEmpty ?? false)) ...[
                      _historyBox(p),
                      const SizedBox(height: 12),
                    ],
                    // What's on their linked Spotify: the song, who it's by, its cover and how far in it is.
                    if (p.user.listening case final music?) ...[
                      _box([
                        Text('LISTENING ON SPOTIFY', style: _sectionStyle),
                        const SizedBox(height: 8),
                        _Listening(music),
                      ]),
                      const SizedBox(height: 12),
                    ],
                    if (isMe) ...[_statusPicker(), const SizedBox(height: 12)],
                    if (p.comRanks.isNotEmpty) ...[
                      _box([
                        Text(context.l10n.comRanks, style: _sectionStyle),
                        const SizedBox(height: 4),
                        for (final rank in p.comRanks)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 4),
                            child: Row(children: [
                              ComEmblem.of(rank, size: 22),
                              const SizedBox(width: 6),
                              Text(rank.mode, style: const TextStyle(fontWeight: FontWeight.w700)),
                              const SizedBox(width: 12),
                              Expanded(child: Text(rank.placed ? rank.title : context.l10n.comUnranked, style: TextStyle(color: rank.placed ? null : _muted))),
                              if (rank.placed) Text(
                                '${rank.rating}  ·  ${context.l10n.comRecord('${rank.losses}', '${rank.wins}')}',
                                style: TextStyle(fontSize: 12, color: _muted),
                              ),
                            ]),
                          ),
                      ]),
                      const SizedBox(height: 12),
                    ],
                    if (p.look.bio.isNotEmpty) ...[
                      _box([
                        Text('ABOUT ME', style: _sectionStyle),
                        const SizedBox(height: 6),
                        SelectableText(p.look.bio),
                      ]),
                      const SizedBox(height: 12),
                    ],
                    _box([
                      Text('MEMBER SINCE', style: _sectionStyle),
                      const SizedBox(height: 6),
                      Text('${p.joinedAt.day} ${_months[p.joinedAt.month - 1]} ${p.joinedAt.year}'),
                      // When they joined the server the card was opened in.
                      if ((p.serverJoinedAt, widget.server) case (final joined?, final server?)) ...[
                        const SizedBox(height: 12),
                        Text('JOINED ${server.name.toUpperCase()}', style: _sectionStyle, maxLines: 1, overflow: TextOverflow.ellipsis),
                        const SizedBox(height: 6),
                        Text('${joined.day} ${_months[joined.month - 1]} ${joined.year}'),
                      ],
                    ]),
                    // You and them: time in calls together and messages in your DM (not on your own card).
                    if (p.callTimeTogether case final together?) ...[
                      const SizedBox(height: 12),
                      _box([
                        Text('YOU AND THEM', style: _sectionStyle),
                        const SizedBox(height: 6),
                        Row(
                          children: [
                            Icon(Icons.headset_mic_rounded, size: 16, color: _muted),
                            const SizedBox(width: 6),
                            Expanded(child: Text('${_callTime(together)} in calls together')),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Row(
                          children: [
                            Icon(Icons.chat_bubble_rounded, size: 16, color: _muted),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                '${_count(p.dmMineCount + p.dmTheirsCount)} DM messages'
                                ' (you ${_count(p.dmMineCount)}, them ${_count(p.dmTheirsCount)})',
                              ),
                            ),
                          ],
                        ),
                      ]),
                    ],
                    // Which app versions they're on: only Destinova's owners and admins get these from the server.
                    if (p.apps case final apps? when apps.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      _box([
                        Text('APP VERSIONS (ADMINS ONLY)', style: _sectionStyle),
                        const SizedBox(height: 6),
                        for (final a in apps)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 2),
                            child: Row(
                              children: [
                                Icon(_platformIcon(a.platform), size: 16, color: _accent),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: SelectableText(
                                    '${_platformName(a.platform)}: ${a.version ?? (a.build == null ? 'unknown' : 'older app')}'
                                    '${a.build != null ? ' (build ${a.build})' : ''}',
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Text(_seenAgo(a.lastAt), style: TextStyle(fontSize: 12, color: Theme.of(context).hintColor)),
                              ],
                            ),
                          ),
                      ]),
                    ],
                    // Their level in the server they were clicked in, when it has levels on.
                    if (_level case final level?) ...[
                      const SizedBox(height: 12),
                      _box([
                        Text('LEVEL', style: _sectionStyle),
                        const SizedBox(height: 6),
                        Row(
                          children: [
                            Icon(Icons.military_tech, size: 18, color: _accent),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                'Level $level in ${widget.server!.name}',
                                style: const TextStyle(fontWeight: FontWeight.w600),
                              ),
                            ),
                          ],
                        ),
                      ]),
                    ],
                    // Their roles in the server they were clicked in (the member list doesn't show them).
                    if (_visibleRoles.isNotEmpty || canEditRoles) ...[
                      const SizedBox(height: 12),
                      _box([
                        Row(children: [
                          Text('ROLES', style: _sectionStyle),
                          if (canEditRoles)
                            IconButton(
                              tooltip: 'Add roles',
                              icon: Icon(Icons.add, size: 18, color: _muted),
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints.tightFor(width: 32, height: 28),
                              onPressed: _removingRole ? null : () => pickMemberRoles(context, state, server, person.id),
                            ),
                        ]),
                        if (_visibleRoles.isNotEmpty) ...[
                          const SizedBox(height: 8),
                          Wrap(spacing: 6, runSpacing: 6, children: [
                            for (final role in _visibleRoles)
                              if (canEditRoles && canAssignRole(server, me, role))
                                _EditableRoleChip(
                                  key: ValueKey(role.id),
                                  role: role,
                                  onRemove: _removingRole ? null : () => _removeRole(server, role),
                                )
                              else
                                RoleChip(role),
                          ]),
                        ],
                      ]),
                    ],
                    if (p.mutualServers.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      MotionSize(
                        child: _box([
                          _dropHeader('MUTUAL SERVERS — ${p.mutualServers.length}', _serversOpen,
                              () => setState(() => _serversOpen = !_serversOpen)),
                          if (_serversOpen) const SizedBox(height: 4),
                          if (_serversOpen)
                          for (final s in p.mutualServers)
                            ListTile(
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              leading: ServerAvatar(s.id, s.name, icon: s.icon, size: 32),
                              title: Text(s.name, overflow: TextOverflow.ellipsis),
                              onTap: () => Navigator.pop(context, _OpenServer(s.id)),
                            ),
                        ]),
                      ),
                    ],
                    if (p.mutualFriends.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      MotionSize(
                        child: _box([
                          _dropHeader('MUTUAL FRIENDS — ${p.mutualFriends.length}', _friendsOpen,
                              () => setState(() => _friendsOpen = !_friendsOpen)),
                          if (_friendsOpen) const SizedBox(height: 4),
                          if (_friendsOpen)
                          for (final f in p.mutualFriends)
                            ListTile(
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              leading: Avatar(f.username, size: 32),
                              title: Text(f.name, overflow: TextOverflow.ellipsis),
                              onTap: () => Navigator.pop(context, _OpenProfile(f)),
                            ),
                        ]),
                      ),
                    ],
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
      ),
      if (_canQuickMessage) _messageBar(title),
        ],
      ),
    );
    final card = RepaintBoundary(child: StyledCard(style: style, banner: banner, fade: widget.fade, child: content));
    return Focus(
      autofocus: true,
      onKeyEvent: _typeIntoMessage,
      // Around the card, not in it: another frame or effect arriving with the rest makes a new card inside.
      child: _CardGrowth(
        sheet: widget.sheet,
        // Its frame, effect and GIFs wait while it slides in or out: drawing the whole scene again for every frame of
        // the slide could cost it frames.
        child: Builder(
          builder: (context) => AnimateAfterTransition(animation: ModalRoute.of(context)!.animation!, child: card),
        ),
      ),
    );
  }

  final _message = TextEditingController();
  bool _sending = false;

  /// The message bar: on a PC (not a phone or tablet), for someone else you haven't blocked.
  bool get _canQuickMessage =>
      !isMe &&
      profile != null &&
      !profile!.blocked &&
      defaultTargetPlatform != TargetPlatform.android &&
      defaultTargetPlatform != TargetPlatform.iOS;

  final _messageFocus = FocusNode();

  /// Under the card, apart from what scrolls: typing anywhere on the card goes straight into it.
  Widget _messageBar(String name) => Container(
    padding: const EdgeInsets.fromLTRB(14, 10, 14, 14),
    decoration: BoxDecoration(
      border: Border(top: BorderSide(color: _ink.withValues(alpha: .06))),
    ),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_attached.isNotEmpty || _preparing) _attachedStrip(),
        _messageField(name),
      ],
    ),
  );

  /// What's been pasted, to go with the message: each can be taken off again.
  Widget _attachedStrip() => SizedBox(
    height: 66,
    child: ListView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.only(top: 6, bottom: 8),
      children: [
        for (final (i, picture) in _attached.indexed)
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: picture.video
                      ? Container(
                          width: 52,
                          height: 52,
                          color: Colors.black,
                          child: const Icon(Icons.play_circle_outline, color: Colors.white, size: 24),
                        )
                      : Image(
                          image: smallPicture(context, picture.bytes, 52),
                          width: 52,
                          height: 52,
                          fit: BoxFit.cover,
                        ),
                ),
                if (!_sending)
                  Positioned(
                    top: -6,
                    right: -6,
                    child: GestureDetector(
                      onTap: () => setState(() => _attached.removeAt(i).discard()),
                      child: Tooltip(
                        message: 'Remove',
                        child: Container(
                          padding: const EdgeInsets.all(2),
                          decoration: BoxDecoration(
                            color: panelColor,
                            shape: BoxShape.circle,
                            border: Border.all(color: _ink.withValues(alpha: .15)),
                          ),
                          child: const Icon(Icons.close, size: 12),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        if (_preparing)
          const SizedBox(
            width: 52,
            height: 52,
            child: Center(child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))),
          ),
      ],
    ),
  );

  Widget _messageField(String name) => ListenableBuilder(
      listenable: _message,
      builder: (context, _) {
        final hasText = _message.text.trim().isNotEmpty || (_attached.isNotEmpty && !_preparing);
        return TextField(
          controller: _message,
          focusNode: _messageFocus,
          // _typeIntoMessage inserts the first character before requesting focus.
          selectAllOnFocus: false,
          enabled: !_sending,
          maxLines: 1,
          textInputAction: TextInputAction.send,
          style: const TextStyle(fontSize: 14),
          decoration: InputDecoration(
            hintText: 'Message @$name',
            hintStyle: TextStyle(fontSize: 14, color: _muted),
            isDense: true,
            filled: true,
            fillColor: Colors.black.withValues(alpha: .22),
            contentPadding: const EdgeInsets.fromLTRB(14, 12, 4, 12),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide(color: _ink.withValues(alpha: .08)),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide(color: _ink.withValues(alpha: .08)),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide(color: _ink.withValues(alpha: .22)),
            ),
            suffixIconConstraints: const BoxConstraints(minWidth: 40, minHeight: 36),
            suffixIcon: _sending
                ? const Padding(
                    padding: EdgeInsets.all(10),
                    child: SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
                  )
                : IconButton(
                    tooltip: 'Send',
                    visualDensity: VisualDensity.compact,
                    icon: Icon(Icons.send_rounded, size: 18, color: hasText ? _accent : _muted),
                    onPressed: hasText ? () => _sendMessage(name) : null,
                  ),
          ),
          onSubmitted: (_) => _sendMessage(name),
        );
      },
    );

  /// A key typed on the card while the message bar isn't focused: put it in the bar and focus it.
  KeyEventResult _typeIntoMessage(FocusNode _, KeyEvent event) {
    if (!_canQuickMessage || _sending || _messageFocus.hasFocus) return KeyEventResult.ignored;
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) return KeyEventResult.ignored;
    final ch = event.character;
    final keys = HardwareKeyboard.instance;
    if (ch == null || ch.isEmpty || ch.codeUnitAt(0) < 32 || ch.codeUnitAt(0) == 127) return KeyEventResult.ignored;
    if (keys.isControlPressed || keys.isMetaPressed || keys.isAltPressed) return KeyEventResult.ignored;
    final text = _message.text + ch;
    _message.value = TextEditingValue(text: text, selection: TextSelection.collapsed(offset: text.length));
    _messageFocus.requestFocus();
    return KeyEventResult.handled;
  }

  /// Enter: sends what's typed to them as a DM, then opens that DM. With pictures or videos, the DM opens and sends
  /// them (and the words) from there.
  Future<void> _sendMessage(String name) async {
    final text = _message.text.trim();
    if (_sending || _preparing) return;
    if (_attached.isNotEmpty) {
      final pictures = [..._attached];
      _attached.clear(); // the DM's now
      Navigator.pop(context, _OpenDm(text: text, pictures: pictures));
      return;
    }
    if (text.isEmpty) return;
    setState(() => _sending = true);
    try {
      await state.sendDm(widget.person.id, text);
      if (!mounted) return;
      Navigator.pop(context, _OpenDm());
    } catch (e) {
      if (mounted) {
        setState(() => _sending = false);
        showError(context, e);
      }
    }
  }

  // ---------- Pasted pictures, GIFs and videos ----------
  static const _maxAttached = 10;
  static final _pictureFile = RegExp(r'\.(png|jpe?g|gif|webp|bmp|mp4|m4v|mov|webm)$', caseSensitive: false);
  final _attached = <OutgoingPicture>[];
  int _preparations = 0;
  bool get _preparing => _preparations > 0;
  void Function()? _stopBrowserPictures;

  /// Ctrl+V anywhere on the card, in the apps (copied words still paste as words).
  bool _pasteKey(KeyEvent event) {
    if (kIsWeb || event is! KeyDownEvent || event.logicalKey != LogicalKeyboardKey.keyV) return false;
    final keys = HardwareKeyboard.instance;
    if (!(keys.isControlPressed || keys.isMetaPressed) || keys.isAltPressed) return false;
    if (!mounted || !_canQuickMessage || _sending || !(ModalRoute.of(context)?.isCurrent ?? true)) return false;
    unawaited(_pasteClipboard());
    return false;
  }

  /// A copied picture, or copied picture and video files, added to the message (as in a chat).
  Future<void> _pasteClipboard() async {
    try {
      final desktop =
          defaultTargetPlatform == TargetPlatform.windows ||
          defaultTargetPlatform == TargetPlatform.macOS ||
          defaultTargetPlatform == TargetPlatform.linux;
      final files = desktop ? await Pasteboard.files() : const <String>[];
      if (files.isNotEmpty) {
        final pictures = files.where(_pictureFile.hasMatch).toList();
        return await _addPictures([for (final path in pictures) () => fileToSend(XFile(path))], files.length - pictures.length);
      }
      final words = (await Clipboard.getData(Clipboard.kTextPlain))?.text ?? '';
      if (words.trim().isNotEmpty) return;
      final image = await Pasteboard.image;
      if (image != null && image.isNotEmpty) await _addPictures([() => bytesToSend(image)], 0);
    } catch (_) {
      // Nothing that can be read as a picture: the paste stays what it was.
    }
  }

  /// Pasted pictures and videos, added to the message (up to [_maxAttached]); [others] is how many other files came.
  Future<void> _addPictures(List<Future<OutgoingPicture> Function()> pictures, int others) async {
    if (!mounted || (pictures.isEmpty && others == 0)) return;
    if (pictures.isEmpty) {
      return showMessage(context, 'Only pictures, GIFs and videos can be sent from here. Open the DM for other files.');
    }
    setState(() => _preparations++);
    var tooMany = false;
    for (final ready in pictures) {
      if (_attached.length >= _maxAttached) {
        tooMany = true;
        break;
      }
      try {
        final picture = await ready();
        if (!mounted) return picture.discard();
        if (_attached.length >= _maxAttached) {
          picture.discard();
          tooMany = true;
          break;
        }
        setState(() => _attached.add(picture));
      } catch (e) {
        if (!mounted) return;
        showError(context, e is ApiException ? e : 'That picture or video couldn’t be opened.');
      }
    }
    if (!mounted) return;
    setState(() => _preparations--);
    if (tooMany) {
      showMessage(context, 'You can send up to $_maxAttached pictures at a time.');
    } else if (others > 0) {
      showMessage(context, 'Only the pictures and videos were added.');
    }
    _messageFocus.requestFocus();
  }

  /// The boxes' colour in the card's style.
  Color _boxColor = railColor;

  /// A white card: dark words on it (see [CardTone]; this state builds above the card, so it can't look that up).
  bool _light = false;
  Color get _muted => _light ? CardTone.lightMuted : mutedText;
  Color get _ink => _light ? CardTone.lightInk : Colors.white;
  Color get _accent => _light ? Color.lerp(accent, Colors.black, .5)! : accent;
  TextStyle get _sectionStyle => _section.copyWith(color: _muted);

  PlayWindow _window = PlayWindow.week;
  bool _allGames = false;

  String _playtime(Duration time) {
    if (time.inMinutes == 0) return '<1 min';
    if (time.inHours == 0) return '${time.inMinutes} min';
    return '${time.inHours} h ${time.inMinutes % 60} min';
  }

  Widget _historyBox(Profile p) {
    final enabled = p.gameHistory != null;
    final games = [
      for (final game in p.gameHistory ?? const <GameTime>[])
        if (game.played[_window]! > Duration.zero) game,
    ];
    final total = games.fold(Duration.zero, (sum, game) => sum + game.played[_window]!);
    return _box([
      Row(children: [
        Expanded(child: Text('GAME HISTORY', style: _sectionStyle)),
        if (isMe)
          Switch(
            value: enabled,
            onChanged: busy ? null : (on) => _updateProfile(() => state.profileCards.setGameHistory(on)),
          ),
      ]),
      if (isMe)
        Text(
          enabled
              ? 'Visible on your profile. Turning this off clears your history.'
              : 'Save and share up to 30 days of game time from Windows on your profile.',
          style: TextStyle(color: _muted, fontSize: 12),
        ),
      if (enabled) ...[
        const SizedBox(height: 8),
        Row(children: [
          for (final window in PlayWindow.values)
            Expanded(
              child: TextButton(
                style: TextButton.styleFrom(
                  padding: EdgeInsets.zero,
                  foregroundColor: _window == window ? _ink : _muted,
                  backgroundColor: _window == window ? _ink.withValues(alpha: .12) : null,
                ),
                onPressed: () => setState(() {
                  _window = window;
                  _allGames = false;
                }),
                child: Text(window.label),
              ),
            ),
        ]),
        const SizedBox(height: 8),
        Text(games.isEmpty ? 'No games recorded in this period.' : '${_playtime(total)} total',
            style: TextStyle(color: _muted, fontSize: 12)),
        for (final game in games.take(_allGames ? games.length : 3))
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Row(children: [
              Icon(Icons.sports_esports_outlined, color: _muted, size: 18),
              const SizedBox(width: 8),
              Expanded(child: Text(game.name, overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: _ink, fontWeight: FontWeight.w600))),
              const SizedBox(width: 6),
              Text(_playtime(game.played[_window]!), style: TextStyle(color: _ink)),
            ]),
          ),
        if (games.length > 3)
          TextButton(
            onPressed: () => setState(() => _allGames = !_allGames),
            child: Text(_allGames ? 'Show less' : 'Show all ${games.length} games',
                style: TextStyle(color: _ink)),
          ),
      ],
    ]);
  }

  // Mutual servers / friends start closed; tapping the header opens the list.
  bool _serversOpen = false;
  bool _friendsOpen = false;

  Widget _dropHeader(String title, bool open, VoidCallback onTap) => InkWell(
    onTap: onTap,
    borderRadius: BorderRadius.circular(6),
    child: Row(
      children: [
        Expanded(child: Text(title, style: _sectionStyle)),
        AnimatedRotation(
          turns: open ? 0.5 : 0,
          duration: Motion.time(context, 150),
          curve: Motion.enter,
          child: Icon(Icons.expand_more, size: 20, color: _muted),
        ),
      ],
    ),
  );

  Widget _placeholder(double height) => Container(
    height: height,
    width: double.infinity,
    decoration: BoxDecoration(color: _boxColor, borderRadius: BorderRadius.circular(12)),
  );

  Widget _box(List<Widget> children) => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(color: _boxColor, borderRadius: BorderRadius.circular(12)),
    // (its own Material: without it, what shows a row is pointed at or pressed is drawn behind the box)
    child: Material(
      type: MaterialType.transparency,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: children),
    ),
  );

  Widget _buttons(Profile p) {
    final Widget friendButton = switch (p.friend) {
      'friends' => OutlinedButton.icon(
        onPressed: busy ? null : () => Navigator.pop(context, _Action('unfriend')),
        icon: const Icon(Icons.person_remove_outlined, size: 18),
        label: const Text('Unfriend'),
      ),
      'incoming' => FilledButton.tonalIcon(
        onPressed: busy ? null : () => _updateProfile(() => state.acceptFriend(widget.person.id)),
        icon: const Icon(Icons.check, size: 18),
        label: const Text('Accept'),
      ),
      'outgoing' => OutlinedButton.icon(
        onPressed: busy ? null : () => _updateProfile(() => state.removeFriend(widget.person.id)),
        icon: const Icon(Icons.hourglass_top, size: 18),
        label: const Text('Requested'),
      ),
      _ => FilledButton.tonalIcon(
        onPressed: busy || p.blocked
            ? null
            : () => _updateProfile(() async {
                final message = await state.addFriend(widget.person.username);
                if (mounted) showMessage(context, message);
              }),
        icon: const Icon(Icons.person_add_alt_1, size: 18),
        label: const Text('Add friend'),
      ),
    };
    return Row(
      children: [
        Expanded(
          child: FilledButton.icon(
            onPressed: p.blocked ? null : () => Navigator.pop(context, _OpenDm()),
            icon: const Icon(Icons.chat_bubble_rounded, size: 18),
            label: const Text('Message'),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(child: friendButton),
      ],
    );
  }

  Widget _moreMenu(Profile p, Group? server) {
    final chat = widget.groupChat;
    final me = state.user?.id ?? '';
    final ownsChat = chat != null && chat.isOwner && chat.members.any((m) => m.id == widget.person.id);
    PopupMenuItem<String> item(String value, IconData icon, String label, {bool red = false}) => PopupMenuItem(
      value: value,
      child: ListTile(
        leading: Icon(icon, color: red ? danger : null),
        title: Text(label, style: TextStyle(color: red ? danger : null)),
      ),
    );
    // In the app's own colours: the menu opens over the app, not on the card (on a white card, the card's dark words
    // would be on the menu's dark background).
    return Theme(
      data: Theme.of(context),
      child: PopupMenuButton<String>(
      popUpAnimationStyle: popupMotion(context),
      tooltip: 'More',
      icon: Icon(Icons.more_horiz, color: _ink),
      onSelected: (action) async {
        if (action == 'roles' && server != null) {
          await pickMemberRoles(context, state, server, widget.person.id);
          return;
        }
        Navigator.pop(context, _Action(action));
      },
      itemBuilder: (_) => [
        if (!p.blocked && p.user.id != me)
          if (p.restricted)
            item('unrestrict', Icons.visibility_outlined, 'Unrestrict')
          else
            item('restrict', Icons.visibility_off_outlined, 'Restrict'),
        if (p.blocked) item('unblock', Icons.volume_up_outlined, 'Unblock') else item('block', Icons.block, 'Block', red: true),
        item('report', Icons.flag_outlined, 'Report', red: true),
        if (ownsChat) item('removeFromChat', Icons.person_remove_outlined, 'Remove from group chat', red: true),
        if (server != null && canPickMemberRoles(server, me, widget.person.id))
          item('roles', Icons.sell_outlined, 'Manage roles'),
        if (server != null)
          for (final a in memberActions(server, me, widget.person.id)) item(a.action, a.icon, a.label, red: a.red),
      ],
      ),
    );
  }
}

class _EditableRoleChip extends StatefulWidget {
  const _EditableRoleChip({super.key, required this.role, required this.onRemove});
  final Role role;
  final VoidCallback? onRemove;

  @override
  State<_EditableRoleChip> createState() => _EditableRoleChipState();
}

class _EditableRoleChipState extends State<_EditableRoleChip> {
  bool hovered = false;

  @override
  Widget build(BuildContext context) => MouseRegion(
    onEnter: (_) => setState(() => hovered = true),
    onExit: (_) => setState(() => hovered = false),
    child: Stack(
      children: [
        RoleChip(widget.role, leading: hovered ? const SizedBox.square(dimension: 8) : null),
        if (hovered)
          Positioned(
            left: 1, top: 0, bottom: 0, width: 24,
            child: IconButton(
              tooltip: 'Remove ${widget.role.name}',
              padding: EdgeInsets.zero,
              icon: const Icon(Icons.close, size: 14),
              onPressed: widget.onRemove,
            ),
          ),
      ],
    ),
  );
}

class _Chip extends StatelessWidget {
  const _Chip(this.label, {this.icon, this.color});
  final String label;
  final IconData? icon;
  final Color? color;

  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.only(right: 6),
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
    decoration: BoxDecoration(color: (color ?? CardTone.accentOf(context)).withValues(alpha: .16), borderRadius: BorderRadius.circular(8)),
    // One line of text (the icon inline, centred on it), so the chip's baseline is its label's.
    child: Text.rich(
      TextSpan(
        children: [
          if (icon != null)
            WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: Padding(
                padding: const EdgeInsets.only(right: 3),
                child: Icon(icon, size: 13, color: color ?? CardTone.accentOf(context)),
              ),
            ),
          TextSpan(text: label),
        ],
      ),
      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: color ?? CardTone.accentOf(context)),
    ),
  );
}

/// A badge on the card as a small icon, with its name in a tooltip (hover, tap or long press).
class _BadgeIcon extends StatelessWidget {
  const _BadgeIcon(this.label, {required this.icon, required this.color});
  final String label;
  final IconData icon;
  final Color color;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(right: 4),
    child: Tooltip(
      message: label,
      triggerMode: TooltipTriggerMode.tap,
      waitDuration: const Duration(milliseconds: 150),
      showDuration: const Duration(seconds: 2),
      child: Semantics(
        label: label,
        child: Container(
          width: 24,
          height: 24,
          decoration: BoxDecoration(color: color.withValues(alpha: .16), borderRadius: BorderRadius.circular(7)),
          child: Icon(icon, size: 15, color: color),
        ),
      ),
    ),
  );
}

/// How long something has been going on since [start]: "Just started", "For 25 min", "For 2 h 5 min".
String _forHowLong(DateTime start) {
  final minutes = DateTime.now().difference(start).inMinutes;
  if (minutes < 1) return 'Just started';
  if (minutes < 60) return 'For $minutes min';
  final hours = minutes ~/ 60;
  return minutes % 60 == 0 ? 'For $hours h' : 'For $hours h ${minutes % 60} min';
}

/// Twitch's and YouTube's own colours, for their streams.
const _twitchColor = Color(0xFF9146FF);
const _youtubeColor = Color(0xFFFF0033);

/// A stream that's live on Twitch or YouTube: its title, the channel and (when the site says) for how long, with
/// Watch, which opens it in the browser (or that site's app).
class _LiveOutside extends StatelessWidget {
  const _LiveOutside(this.live, {required this.api});
  final LiveStream live;
  final Api api;

  void _open() => launchUrl(Uri.parse(live.url), mode: LaunchMode.externalApplication);

  @override
  Widget build(BuildContext context) {
    final color = live.on == 'twitch' ? _twitchColor : _youtubeColor;
    final icon = live.on == 'twitch' ? Icons.live_tv_rounded : Icons.smart_display_rounded;
    final picture = live.picture;
    final under = [
      if (live.channelName.isNotEmpty) live.channelName,
      ?live.game,
      if (live.since case final since?) _forHowLong(since),
    ];
    final row = Row(
      children: [
        // Without the stream's picture (an older server): the site's icon in its place.
        if (picture == null) ...[
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(color: color.withValues(alpha: .18), borderRadius: BorderRadius.circular(10)),
            child: Icon(icon, color: color, size: 24),
          ),
          const SizedBox(width: 12),
        ],
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                live.title ?? 'Live on ${live.site}',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
              ),
              if (under.isNotEmpty)
                Text(
                  under.join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: CardTone.muted(context), fontSize: 12),
                ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(left: 8),
          child: FilledButton.icon(
            onPressed: _open,
            icon: const Icon(Icons.open_in_new_rounded, size: 16),
            label: const Text('Watch'),
            style: FilledButton.styleFrom(
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 12),
            ),
          ),
        ),
      ],
    );
    if (picture == null) return row;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // The stream as it looks now; a tap opens it, like Watch. Behind it (while it loads, or if the site has
        // none): the site's icon.
        Semantics(
          button: true,
          label: 'Watch on ${live.site}',
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              onTap: _open,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: AspectRatio(
                  aspectRatio: 16 / 9,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      ColoredBox(
                        color: color.withValues(alpha: .18),
                        child: Icon(icon, color: color, size: 40),
                      ),
                      LinkPicture(api: api, path: picture),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 10),
        row,
      ],
    );
  }
}

/// A Twitch or YouTube channel someone linked, on their card: the site and the channel's name; a tap opens it in the
/// browser (or that site's app).
class _Channel extends StatelessWidget {
  const _Channel(this.channel);
  final LinkedChannel channel;

  @override
  Widget build(BuildContext context) {
    final color = channel.on == 'twitch' ? _twitchColor : _youtubeColor;
    return Semantics(
      button: true,
      label: 'Open ${channel.name.isEmpty ? 'their channel' : channel.name} on ${channel.site}',
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: () => launchUrl(Uri.parse(channel.url), mode: LaunchMode.externalApplication),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(
            children: [
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(color: color.withValues(alpha: .18), borderRadius: BorderRadius.circular(8)),
                child: Icon(
                  channel.on == 'twitch' ? Icons.live_tv_rounded : Icons.smart_display_rounded,
                  color: color,
                  size: 20,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(channel.site, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
                    if (channel.name.isNotEmpty)
                      Text(
                        channel.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: CardTone.muted(context), fontSize: 12),
                      ),
                  ],
                ),
              ),
              Icon(Icons.open_in_new_rounded, size: 16, color: CardTone.muted(context)),
            ],
          ),
        ),
      ),
    );
  }
}

/// Someone sharing their screen in a call: where (when it's a call you can see) and for how long (counting on while
/// the card is open), with Watch ([onWatch]: null when you can't go and watch, or it's you).
class _StreamingNow extends StatefulWidget {
  const _StreamingNow(this.live, {required this.isMe, required this.watching, required this.onWatch});
  final Streaming live;
  final bool isMe;

  /// You're already watching it.
  final bool watching;
  final VoidCallback? onWatch;

  @override
  State<_StreamingNow> createState() => _StreamingNowState();
}

class _StreamingNowState extends State<_StreamingNow> {
  late final VisibleTimer _tick;

  @override
  void initState() {
    super.initState();
    _tick = VisibleTimer(windowShown, const Duration(seconds: 30), () => setState(() {}), refreshOnResume: true);
  }

  @override
  void dispose() {
    _tick.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final live = widget.live;
    final title =
        live.roomName ??
        (live.callId != null
            ? (widget.isMe ? 'In a call' : 'In your call')
            : (widget.isMe ? 'Sharing your screen' : 'Sharing their screen'));
    final under = [if (live.roomName != null) ?live.serverName, _forHowLong(live.since)].join(' · ');
    return Row(
      children: [
        Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(color: danger.withValues(alpha: .18), borderRadius: BorderRadius.circular(10)),
          child: const Icon(Icons.live_tv_rounded, color: danger, size: 24),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
              ),
              Text(
                under,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: CardTone.muted(context), fontSize: 12),
              ),
            ],
          ),
        ),
        if (widget.watching)
          Padding(
            padding: const EdgeInsets.only(left: 8),
            child: Text('Watching', style: TextStyle(color: CardTone.muted(context), fontSize: 12, fontWeight: FontWeight.w600)),
          )
        else if (widget.onWatch != null)
          Padding(
            padding: const EdgeInsets.only(left: 8),
            child: FilledButton.icon(
              onPressed: widget.onWatch,
              icon: const Icon(Icons.play_arrow_rounded, size: 18),
              label: const Text('Watch'),
              style: FilledButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 12),
              ),
            ),
          ),
      ],
    );
  }
}

/// A song (or podcast episode) playing on someone's Spotify: its cover, title, artist and album, and how far in it is
/// (counting on while the card is open), with a button that opens it in Spotify.
class _Listening extends StatefulWidget {
  const _Listening(this.music);
  final Listening music;

  @override
  State<_Listening> createState() => _ListeningState();
}

class _ListeningState extends State<_Listening> {
  late final VisibleTimer _tick;

  @override
  void initState() {
    super.initState();
    _tick = VisibleTimer(windowShown, const Duration(seconds: 1), () => setState(() {}), refreshOnResume: true);
  }

  @override
  void dispose() {
    _tick.dispose();
    super.dispose();
  }

  static String _time(Duration d) => '${d.inMinutes}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    final music = widget.music;
    final muted = CardTone.muted(context);
    final note = Container(
      width: 56,
      height: 56,
      color: spotifyGreen.withValues(alpha: .18),
      child: const Icon(Icons.music_note_rounded, color: spotifyGreen, size: 28),
    );
    final position = music.position, length = music.duration;
    final under = [?music.artist, if (music.album != null && music.album != music.title) music.album!];
    final open = music.url == null ? null : () => launchUrl(Uri.parse(music.url!), mode: LaunchMode.externalApplication);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: music.image == null
                  ? note
                  : Image.network(
                      music.image!,
                      width: 56,
                      height: 56,
                      fit: BoxFit.cover,
                      filterQuality: FilterQuality.medium,
                      gaplessPlayback: true,
                      errorBuilder: (_, _, _) => note,
                    ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    music.title.isEmpty ? (music.kind == 'episode' ? 'A podcast' : 'A song') : music.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
                  ),
                  for (final line in under)
                    Text(line, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: muted, fontSize: 12)),
                ],
              ),
            ),
            if (open != null)
              Padding(
                padding: const EdgeInsets.only(left: 8),
                child: Tooltip(
                  message: 'Open in Spotify',
                  child: IconButton(
                    onPressed: open,
                    icon: const Icon(Icons.open_in_new_rounded, size: 18),
                    color: spotifyGreen,
                  ),
                ),
              ),
          ],
        ),
        if (position != null && length != null && length > Duration.zero) ...[
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(2),
            child: LinearProgressIndicator(
              value: position.inMilliseconds / length.inMilliseconds,
              minHeight: 4,
              color: spotifyGreen,
              backgroundColor: muted.withValues(alpha: .25),
            ),
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              Text(_time(position), style: TextStyle(color: muted, fontSize: 11)),
              const Spacer(),
              Text(_time(length), style: TextStyle(color: muted, fontSize: 11)),
            ],
          ),
        ],
      ],
    );
  }
}

/// A game someone is playing: its name and how long they've been at it (counting on while the card is open).
class _Playing extends StatefulWidget {
  const _Playing(this.activity, {required this.userId, required this.api});
  final Activity activity;
  final String userId;
  final Api api;

  @override
  State<_Playing> createState() => _PlayingState();
}

class _PlayingState extends State<_Playing> {
  late final VisibleTimer _tick;

  @override
  void initState() {
    super.initState();
    _tick = VisibleTimer(windowShown, const Duration(seconds: 30), () => setState(() {}), refreshOnResume: true);
  }

  @override
  void dispose() {
    _tick.dispose();
    super.dispose();
  }

  String get _for => _forHowLong(widget.activity.since);

  // Someone else's program icon, from the server (yours comes with your activity).
  Future<Uint8List?>? get _icon => activityIconOf(widget.api, widget.userId, widget.activity);

  @override
  Widget build(BuildContext context) {
    final accent = CardTone.accentOf(context);
    final fallback = Container(
      width: 40,
      height: 40,
      decoration: BoxDecoration(color: accent.withValues(alpha: .18), borderRadius: BorderRadius.circular(10)),
      child: Icon(
        widget.activity.kind == 'using' ? Icons.apps_rounded : Icons.sports_esports_rounded,
        color: accent,
        size: 24,
      ),
    );
    Widget iconOf(Uint8List png) => Image.memory(
      png,
      width: 40,
      height: 40,
      filterQuality: FilterQuality.medium,
      gaplessPlayback: true,
      errorBuilder: (_, _, _) => fallback,
    );
    return Row(
      children: [
        if (widget.activity.icon case final mine?)
          iconOf(mine)
        else
          FutureBuilder<Uint8List?>(
            key: ValueKey(widget.activity.iconId),
            future: _icon,
            builder: (context, got) => got.data == null ? fallback : iconOf(got.data!),
          ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                widget.activity.name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
              ),
              Text(_for, style: TextStyle(color: CardTone.muted(context), fontSize: 12)),
            ],
          ),
        ),
      ],
    );
  }
}

IconData _platformIcon(String platform) => switch (platform) {
  'windows' => Icons.desktop_windows,
  'android' => Icons.android,
  'ios' => Icons.phone_iphone,
  _ => Icons.language,
};

String _platformName(String platform) => switch (platform) {
  'windows' => 'Windows',
  'android' => 'Android',
  'ios' => 'iPhone',
  'browser' => 'Website',
  _ => platform,
};

/// When an app was last used: "just now", "5m ago", "3h ago", "2d ago", or the date.
String _seenAgo(DateTime t) {
  final d = DateTime.now().difference(t);
  if (d.inMinutes < 1) return 'just now';
  if (d.inHours < 1) return '${d.inMinutes}m ago';
  if (d.inDays < 1) return '${d.inHours}h ago';
  if (d.inDays < 30) return '${d.inDays}d ago';
  return '${t.day}/${t.month}/${t.year}';
}

/// Time in calls together: "45 min" under an hour, else hours ("1 hour", "12.5 hours", "230 hours").
String _callTime(Duration d) {
  if (d.inMinutes < 60) return '${d.inMinutes} min';
  final hours = d.inMinutes / 60;
  final shown = hours < 100 ? (hours * 10).round() / 10 : hours.round();
  final text = shown == shown.roundToDouble() ? '${shown.round()}' : '$shown';
  return text == '1' ? '1 hour' : '$text hours';
}

/// A count with thousands separated: 12,345.
String _count(int n) => n.toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',');
