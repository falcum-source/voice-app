// A text channel, texted like the dashboard's family chat (iMessage style): your messages on the right in green,
// everyone else's on the left with their picture, replies, reactions as a small badge on the bubble's bottom corner, "Seen by"
// under your newest message, and who is typing.
// Press and hold a message on a phone (or right-click it on a computer): the chat dims, the message lifts
// out, the reactions spring up above it and its actions (Reply, Copy, Copy image, Edit, Delete) below.
// Dragging the mouse over messages (or Select after holding one) highlights them, to reply to one, or forward or
// delete them together.
import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart'
    show RenderAbstractViewport, RenderMetaData, ScrollDirection, SliverMultiBoxAdaptorParentData;
import 'package:flutter/scheduler.dart' show SchedulerBinding, Ticker;
import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_selector/file_selector.dart' show openFiles;
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pasteboard/pasteboard.dart';
import 'package:permission_handler/permission_handler.dart' show Permission, PermissionActions, PermissionStatusGetters;
import 'package:url_launcher/url_launcher.dart';

import '../l10n/language.dart';
import '../desktop.dart';
import '../api.dart';
import '../avatars.dart';
import '../markdown.dart';
import '../browser_pictures.dart';
import '../chat.dart';
import '../chat_places.dart';
import '../e2ee.dart';
import '../graphics_cache.dart' show LargeBlur;
import '../translate.dart';
import '../main.dart';
import '../picked_files.dart';
import '../picture_clipboard.dart';
import '../pictures.dart';
import '../state.dart';
import '../video_source.dart' show keptToSend;
import '../voice_messages.dart';
import 'app_links.dart';
import 'attachments_view.dart';
import 'chat_preview.dart';
import 'chat_timeline.dart';
import 'dialogs.dart';
import 'gif_picker.dart';
import 'group_turn.dart';
import 'dms_view.dart';
import 'custom_emoji.dart';
import '../emoji_names.dart';
import 'emoji_picker.dart';
import 'chat_rows.dart' show sameChatDay;
import 'com_view.dart';
import 'cops_view.dart';
import 'crosshair_card.dart';
import 'custom_status.dart';
import 'keyboard_panel.dart';
import 'levels_view.dart';
import 'link_card.dart';
import 'media_to_send.dart';
import 'poll_view.dart';
import 'mention_suggestions.dart';
import 'onboarding.dart' show showOnboarding;
import 'message_search.dart' show showMessageSearch, isFindKey, DoubleTapReply;
import 'report_dialog.dart';
import 'server_settings.dart' show showMemberMenu;
import 'home_screen.dart' show ChatSurroundings, MembersButton, channelIcon, channelLabel, openChannel;
import 'font_choices.dart' show nameStyleOf;
import 'role_name.dart';
import 'row_parts.dart';
import 'voice_view.dart' show DmCallPanel, ReturnToCallBar;
import 'snowfall.dart';
import 'stories.dart' show StoryReplyPreview;
import 'small_picture.dart';
import 'theme.dart';
import 'guess_view.dart';
import 'tickets_view.dart';
import 'media_download.dart';
import 'picture_full.dart';
import 'video_view.dart';
import 'window_active.dart';
import 'game_overlay.dart' show GameChat;
import 'settled.dart';

// Bubbles are dark with a thin outline; yours have a tint of the accent colour (green by default).
const _theirBubble = Color(0xFF232428);
const _theirBorder = Color(0xFF2F3136);
Color get _myBubble => Color.alphaBlend(accent.withValues(alpha: .10), const Color(0xFF16171A));
Color get _myBorder => Color.alphaBlend(accent.withValues(alpha: .18), const Color(0xFF222326));

/// A bubble's fill and outline: yours, theirs, or one that @mentions you or replies to you, in the highlight picked in
/// Settings → Appearance (see [highlightDecoration]).
BoxDecoration _bubbleDecoration({required bool mentionsMe, required bool mine, List<BoxShadow>? boxShadow}) =>
    mentionsMe
    ? highlightDecoration(boxShadow: boxShadow)
    : BoxDecoration(
        color: mine ? _myBubble : _theirBubble,
        borderRadius: const BorderRadius.all(Radius.circular(14)),
        border: Border.all(color: mine ? _myBorder : _theirBorder),
        boxShadow: boxShadow,
      );

const _spring = Cubic(.2, 1.25, .35, 1);

/// A phone or tablet (also in a phone's browser): Enter makes a new line there instead of sending.
bool get _touchDevice => defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS;

/// On a phone: the channel as its own page. Leaving it closes the channel.
class ChatScreen extends StatefulWidget {
  const ChatScreen(this.state, this.chat, {super.key});
  final AppState state;
  final ChannelChat chat;

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

/// Whether [chat] is the page on top, with nothing over it (on a phone).
bool chatPageOnTop(ChannelChat chat) =>
    _ChatScreenState._pages.any((p) => p.chat == chat && !p.closing && (ModalRoute.of(p.context)?.isCurrent ?? false));

/// A chat page closes itself once its chat is no longer the open one (a server or a voice room opened, the chat was
/// deleted or you were removed): a closed chat gets no new messages, so it mustn't be left on screen. A page that's
/// under another one closes as soon as you come back to it.
class _ChatScreenState extends State<ChatScreen> {
  bool closing = false;
  late ChannelChat chat = widget.chat; // the same chat opened again (encrypted messages unlocked) takes its place
  static final _pages = <_ChatScreenState>{};

  @override
  void initState() {
    super.initState();
    _pages.add(this);
    widget.state.addListener(_check);
  }

  @override
  void dispose() {
    _pages.remove(this);
    widget.state.removeListener(_check);
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _check(); // also when this page comes back on top
  }

  void _check() {
    final route = ModalRoute.of(context); // and hears when this page comes back on top
    final open = widget.state.chat;
    if (closing || open == chat) return;
    // After the frame: a change can come in the middle of building, or of another page closing.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || closing) return;
      final open = widget.state.chat;
      if (open == chat) return;
      if (open != null && open.channelId == chat.channelId) {
        // (Not on its way out: a page of its own has that one then, and all of the chat would be built twice.)
        if (route?.isActive ?? true) setState(() => chat = open);
        return;
      }
      if (route == null || !route.isCurrent) return;
      closing = true;
      Navigator.of(context).pop();
    });
  }

  // Anything that opens over this page or closes again (a page, a dialog, a menu) builds it, for [_check]: in the very
  // frame that starts to move. The page and the whole chat in it are only made again then when something they show from
  // around them changed; the rest of what they show listens for itself.
  Widget? _page;
  Object? _madeOf;
  final _around = ChatSurroundings();

  @override
  Widget build(BuildContext context) {
    final (state, chat) = (widget.state, this.chat);
    final com = chat.isServer && state.group?.channels.any((c) => c.id == chat.channelId && c.isCom) == true;
    final madeOf = (state, chat, com);
    final changed = _around.changed(state, chat);
    if (_page case final page? when !changed && madeOf == _madeOf) return page;
    _madeOf = madeOf;
    return _page = _build(state, chat, com);
  }

  Widget _build(AppState state, ChannelChat chat, bool com) {
    final view = ChatView(state, chat, showHeader: false, key: ObjectKey(chat));
    final body = Column(
      children: [
        ReturnToCallBar(state, channelId: chat.channelId),
        Expanded(child: com ? _BelowCallBar(state, child: view) : view),
      ],
    );
    return PopScope(
      onPopInvokedWithResult: (popped, _) {
        if (popped && state.chat == chat) state.closeChannel();
      },
      child: Scaffold(
        appBar: com ? null : AppBar(
          titleSpacing: 0,
          title: ListenableBuilder(listenable: chat, builder: (context, _) => _ChannelTitle(chat)),
          actions: [_ChatActions(state, chat)],
        ),
        // COM keeps its contents clear of the status bar and the home indicator itself, so its panels (Chat, Friends,
        // Profile...) reach both edges of the screen.
        body: com ? SafeArea(top: false, bottom: false, child: body) : body,
      ),
    );
  }
}

/// A page without an app bar, under the bar back to your call: that bar takes the space behind the status bar while
/// it shows, so the page only keeps clear of it when there's no call.
class _BelowCallBar extends StatelessWidget {
  const _BelowCallBar(this.state, {required this.child});
  final AppState state;
  final Widget child;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([state, state.voice]),
    child: child,
    builder: (context, child) => TweenAnimationBuilder<double>(
      // In step with the bar opening and closing (MotionSize).
      duration: Motion.time(context, 180),
      curve: Motion.resize,
      tween: Tween(end: ReturnToCallBar.shown(context, state) ? 0 : 1),
      child: child,
      builder: (context, part, child) {
        final media = MediaQuery.of(context);
        return MediaQuery(
          data: media.copyWith(padding: media.padding.copyWith(top: media.padding.top * part)),
          child: child!,
        );
      },
    ),
  );
}

/// # and the name for a server's channel, a group icon for a group chat; in a DM, the other person's picture with
/// their status dot and their custom status under their name.
class _ChannelTitle extends StatelessWidget {
  const _ChannelTitle(this.chat);
  final ChannelChat chat;

  static const _titleStyle = TextStyle(fontWeight: FontWeight.w700, fontSize: 17);

  @override
  Widget build(BuildContext context) {
    if (chat.kind == 'dm') {
      // A DM: the other person's picture with their status dot, and their custom status under their name.
      final state = AppScope.of(context);
      return ListenableBuilder(
        listenable: state,
        builder: (context, _) {
          final me = state.user?.id ?? '';
          final dm = state.dmWith(chat.channelId);
          final other = dm?.other(me);
          if (other == null) return _row(context, null);
          final custom = state.customStatusOf(other);
          return _row(
            context,
            Avatar(other.username, size: 32, status: state.statusOf(other), statusRing: surfaceColor),
            custom: custom,
            activity: other.activity,
            activityOf: other.id,
            streaming: other.streaming != null,
            live: other.live.firstOrNull,
            listening: other.listening,
            person: other.username,
            streak: state.visibleStreak(dm),
            onTap: () => personMenu(context, state, other),
          );
        },
      );
    }
    return _row(context, null);
  }

  /// [person]: in a DM, the other person's username (their name shows in the font they picked for it).
  /// [activity]: what they're playing (or the app they added) right now; shown in place of their custom status.
  /// [activityOf]: whose it is (for the program's icon).
  /// [streaming]: they're sharing their screen right now in a call you can get into; shown before all of that
  /// ("Streaming Hollow Knight" when they're in a game, else "Streaming now").
  /// [live]: a channel they linked is live ("Live on Twitch"), shown when they aren't streaming here.
  /// [listening]: what's on their linked Spotify ("Listening to Song"), shown when they're doing none of that.
  /// [onTap]: in a DM, opens the other person's card from their picture and name (like the Profile button beside it).
  Widget _row(
    BuildContext context,
    Widget? picture, {
    CustomStatus? custom,
    Activity? activity,
    String? activityOf,
    bool streaming = false,
    LiveStream? live,
    Listening? listening,
    String? person,
    int streak = 0,
    VoidCallback? onTap,
  }) {
    final com = chat.isServer
        ? AppScope.of(context).group?.channels.where((c) => c.id == chat.channelId && c.isCom).firstOrNull
        : null;
    final who = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (picture != null)
          picture
        else
          Icon(
            com != null ? channelIcon(com) : switch (chat.kind) {
              'dm' => Icons.alternate_email,
              'group' => Icons.group_rounded,
              _ => Icons.tag,
            },
            color: mutedText,
            size: 22,
          ),
        SizedBox(width: picture != null ? 10 : 6),
        Flexible(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: Text(
                      com == null ? chat.channelName : channelLabel(context, com),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: person == null ? _titleStyle : nameStyleOf(person, _titleStyle),
                    ),
                  ),
                  // Your streak with them (from 3 days in a row), only here and in the DM list.
                  if (streak > 0) ...[const SizedBox(width: 6), StreakFlame(streak, size: 18)],
                ],
              ),
              if (ActivityLine.has(activity, streaming, live, listening))
                ActivityLine(
                  activity: activity,
                  streaming: streaming,
                  live: live,
                  listening: listening,
                  userId: activityOf,
                  api: AppScope.of(context).api,
                )
              else if (custom != null)
                CustomStatusLine(custom),
            ],
          ),
        ),
      ],
    );
    return Row(
      children: [
        Flexible(
          child: onTap == null
              ? who
              : MouseRegion(
                  cursor: SystemMouseCursors.click,
                  child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: onTap, child: who),
                ),
        ),
      ],
    );
  }
}

/// Under a DM's or group chat's header, when its messages aren't end-to-end encrypted: why, and on a device that
/// hasn't unlocked your key, a button to do it with your password.
class _SecurityBar extends StatelessWidget {
  const _SecurityBar(this.state, this.chat);
  final AppState state;
  final ChannelChat chat;

  Future<void> _unlock(BuildContext context) async {
    final password = await askText(
      context,
      title: chat.api.e2ee.accountHasKey ? 'Unlock encrypted messages' : 'Turn on encryption',
      label: 'Password',
      action: 'Unlock',
      obscure: true,
    );
    if (password == null || password.isEmpty) return;
    try {
      final ok = await state.unlockEncryption(password);
      if (!ok && context.mounted) showMessage(context, 'That password isn’t right.');
    } on ApiException catch (e) {
      if (context.mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: chat.api.e2ee,
    builder: (context, _) {
      final e2ee = chat.api.e2ee;
      final status = e2ee.needsPassword ? ChatSecurity.locked : e2ee.security[chat.chatId] ?? ChatSecurity.unknown;
      final (String? line, bool unlock) = switch (status) {
        ChatSecurity.locked => (
          e2ee.accountHasKey
              ? 'Enter your password to read and send encrypted messages on this device.'
              : 'Enter your password once to turn on end-to-end encryption for your messages.',
          true,
        ),
        ChatSecurity.waitingForOthers => (
          'Not end-to-end encrypted yet: encryption starts once everyone here has signed in on the newest version of the app.',
          false,
        ),
        _ => (null, false),
      };
      if (line == null) return const SizedBox.shrink();
      return Container(
        width: double.infinity,
        color: cardColor,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        child: Row(
          children: [
            Icon(unlock ? Icons.lock_rounded : Icons.lock_open_rounded, size: 16, color: mutedText),
            const SizedBox(width: 8),
            Expanded(
              child: Text(line, style: const TextStyle(fontSize: 13, color: mutedText)),
            ),
            if (unlock)
              TextButton(onPressed: () => _unlock(context), child: Text(e2ee.accountHasKey ? 'Unlock' : 'Turn on')),
          ],
        ),
      );
    },
  );
}

/// In the header: a DM's profile card, or a group chat's people and options.
class _ChatActions extends StatelessWidget {
  const _ChatActions(this.state, this.chat);
  final AppState state;
  final ChannelChat chat;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([state, state.voice]),
    builder: (context, _) {
      final pins = IconButton(
        tooltip: context.l10n.pinnedMessages,
        icon: const Icon(Icons.push_pin_outlined),
        onPressed: () => showPins(context, state, chat),
      );
      final search = IconButton(
        tooltip: context.l10n.searchMessages,
        icon: const Icon(Icons.search),
        onPressed: () => showMessageSearch(context, state, chat),
      );
      // On phones, keep the conversation's name and the call button visible. Less frequent actions
      // share a menu, with the same labels and handlers as their desktop buttons.
      final compact = _touchDevice && MediaQuery.sizeOf(context).width < 460;
      Widget actions(Widget primary, [IconButton? extra]) {
        if (!compact) return Row(mainAxisSize: MainAxisSize.min, children: [search, pins, primary, ?extra]);
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            primary,
            PopupMenuButton<VoidCallback>(
              tooltip: context.l10n.moreChat,
              icon: const Icon(Icons.more_vert),
              onSelected: (action) {
                if (context.mounted) action();
              },
              itemBuilder: (_) => [
                for (final option in [search, pins, ?extra])
                  PopupMenuItem(
                    value: option.onPressed,
                    enabled: option.onPressed != null,
                    child: Row(
                      children: [
                        option.icon,
                        const SizedBox(width: 12),
                        Flexible(child: Text(option.tooltip!)),
                      ],
                    ),
                  ),
              ],
            ),
          ],
        );
      }

      if (chat.isServer && state.group?.channels.any((c) => c.id == chat.channelId && (c.isCom || c.isComChat || c.isComReport)) == true) {
        return Row(mainAxisSize: MainAxisSize.min, children: [search, pins]);
      }
      if (chat.isServer) return actions(MembersButton(state));
      final dm = state.listedDm(chat.channelId);
      if (dm == null) return Row(mainAxisSize: MainAxisSize.min, children: [search, pins]);
      final other = dm.other(state.user?.id ?? '');
      final inCall = state.inCallOf(dm);
      final othersInCall = dm.inCall.where((u) => u.id != state.user?.id).length;
      final callButton = inCall
          ? IconButton(
              tooltip: 'Hang up',
              icon: const Icon(Icons.call_end, color: danger),
              onPressed: state.voice.leave,
            )
          : IconButton(
              tooltip: othersInCall > 0 ? 'Join call' : (dm.isGroup ? 'Start a call' : 'Call ${dm.title}'),
              icon: Icon(Icons.call, color: othersInCall > 0 ? speakingGreen : null),
              onPressed: () => state.callDm(dm).then((_) {
                if (context.mounted && state.voice.error != null) showError(context, state.voice.error!);
              }),
            );
      final menuButton = dm.isGroup
          ? IconButton(
              tooltip: 'People and options',
              icon: const Icon(Icons.people_alt_outlined),
              onPressed: () => groupChatMenu(context, state, dm),
            )
          : IconButton(
              tooltip: 'Profile',
              icon: const Icon(Icons.account_circle_outlined),
              onPressed: other == null ? null : () => personMenu(context, state, other),
            );
      return actions(callButton, menuButton);
    },
  );
}

/// Says why [chat] couldn't scroll to a message ([ChannelChat.focusOn] gave false).
void showNotReached(BuildContext context, ChannelChat chat) => showMessage(
  context,
  chat.olderFailed || !chat.loaded ? 'Couldn’t load that message. Try again.' : 'That message is too far back to scroll to.',
);

/// The channel's pinned messages, newest pin first, with Unpin for whoever may.
Future<void> showPins(BuildContext context, AppState state, ChannelChat chat) => showAppDialog<void>(
  context: context,
  builder: (_) => _PinsDialog(state: state, chat: chat, outer: context),
);

class _PinsDialog extends StatefulWidget {
  const _PinsDialog({required this.state, required this.chat, required this.outer});
  final AppState state;
  final ChannelChat chat;

  /// The chat's context: tells there when a pinned message is too far back to reach.
  final BuildContext outer;

  @override
  State<_PinsDialog> createState() => _PinsDialogState();
}

class _PinsDialogState extends State<_PinsDialog> {
  List<ChatMessage>? pins;
  String? error;

  bool get _canUnpin => !widget.chat.isServer || (widget.state.group?.can(ServerPermission.manageMessages) ?? false);

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final loaded = await widget.chat.api.pins(widget.chat.channelId);
      if (mounted) setState(() => pins = loaded);
    } catch (e) {
      if (mounted) setState(() => error = e.toString());
    }
  }

  Future<void> _unpin(ChatMessage m) async {
    try {
      final shown = widget.chat.messageById(m.id, m.seq);
      if (shown != null) {
        await widget.chat.setPinned(shown, false);
      } else {
        await widget.chat.api.pin(m.id, false);
      }
      if (mounted) setState(() => pins = [...?pins]..remove(m));
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  /// Closes the list and scrolls the chat to the pinned message, lighting it up (as a search result does).
  Future<void> _open(ChatMessage m) async {
    final outer = widget.outer;
    final chat = widget.chat;
    Navigator.pop(context);
    final reached = await chat.focusOn(m.id, m.seq);
    if (!reached && outer.mounted) showNotReached(outer, chat);
  }

  @override
  Widget build(BuildContext context) {
    final list = pins;
    return AlertDialog(
      title: Row(children: [const Icon(Icons.push_pin_outlined), const SizedBox(width: 8), Text(context.l10n.pinnedMessages)]),
      content: SizedBox(
        width: 440,
        child: error != null
            ? Text(error!, style: const TextStyle(color: danger))
            : list == null
            ? const SizedBox(height: 80, child: Center(child: CircularProgressIndicator(strokeWidth: 2)))
            : list.isEmpty
            ? const Text(
                'Nothing pinned yet. Hold or right-click a message and choose Pin to keep it here.',
                style: TextStyle(color: mutedText),
              )
            : ListView.separated(
                shrinkWrap: true,
                itemCount: list.length,
                separatorBuilder: (_, _) => const Divider(height: 1),
                itemBuilder: (context, i) {
                  final m = list[i];
                  final words = m.text.isNotEmpty ? plainMarkdown(m.text, keepEmojis: true) : m.attachmentPreview;
                  return ListTile(
                    contentPadding: EdgeInsets.zero,
                    onTap: () => unawaited(_open(m)),
                    leading: Avatar(m.username, size: 32),
                    title: Text(
                      '${widget.chat.isServer ? widget.state.group?.nameOf(m.username) ?? shownName(m.username) : shownName(m.username)}'
                      ' · ${m.at.day}/${m.at.month}/${m.at.year}',
                      style: const TextStyle(fontSize: 13, color: mutedText),
                    ),
                    subtitle: Text.rich(
                      TextSpan(children: withCustomEmojis(words, widget.chat.isServer ? widget.state.group : null, 18, savable: false)),
                      maxLines: 4,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: _canUnpin
                        ? IconButton(tooltip: context.l10n.unpin, icon: const Icon(Icons.close, size: 18), onPressed: () => _unpin(m))
                        : null,
                  );
                },
              ),
      ),
      actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close'))],
    );
  }
}

class ChatView extends StatefulWidget {
  const ChatView(this.state, this.chat, {super.key, this.showHeader = true, this.showCall = true});

  /// Whether a chat is on screen (it takes Ctrl+F; with none, the main screen does).
  static bool get anyOpen => _ChatViewState._open.isNotEmpty;

  /// The search for the newest chat on screen (two thumbs dragged down on a phone), as its Ctrl+F does. False when
  /// no chat is on screen; true (doing nothing) when one is but something covers it, such as a dialog.
  static bool openSearch() {
    final newest = _ChatViewState._newest;
    if (newest == null) return false;
    if (newest.mounted && !newest._isTickets && newest._onTop) {
      unawaited(showMessageSearch(newest.context, newest.widget.state, newest.chat));
    }
    return true;
  }
  final AppState state;
  final ChannelChat chat;
  final bool showHeader;
  /// A DM's call (its people and streams) above the messages; not in the chat box over a stream watched full screen,
  /// where it would fill the box with the stream you're already watching.
  final bool showCall;

  @override
  State<ChatView> createState() => _ChatViewState();
}

/// Tells the chat it's in which page they are on, and each time something opened over that page or closed again. The
/// chat mustn't ask itself ([ModalRoute.of] with its own context, also in a callback): all of it would be built again
/// from then on whenever that happens, in the very frame something starts to move.
class _OnPage extends StatefulWidget {
  const _OnPage({required this.onPage, required this.onChange});
  final ValueChanged<ModalRoute<Object?>?> onPage;
  final VoidCallback onChange;

  @override
  State<_OnPage> createState() => _OnPageState();
}

class _OnPageState extends State<_OnPage> {
  bool _known = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    widget.onPage(ModalRoute.of(context));
    if (_known) widget.onChange();
    _known = true;
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

/// The room the chat has for its message box: whether its buttons go in the + menu, how many lines it grows to, and how
/// tall the emoji panel may get (null: it isn't open).
typedef _ComposerRoom = ({bool compact, int lines, double? panel});

typedef _MessageDraft = ({String text, String? replyId, int? seq, ChatMessage? replyTo, bool? ping});

class _ChatViewState extends State<ChatView> with WidgetsBindingObserver {
  final scroll = ReadingScrollController();
  final input = TextEditingController();
  final focus = FocusNode();
  ChatMessage? replyTo;
  ChatMessage? editing;
  bool _savingEdit = false;
  String? _waitingForReply;
  int? _waitingSeq;
  int _replyTurn = 0;
  bool _lookingUpReply = false;
  String? _replyProblem;

  /// The @ in the reply bar, changed for the reply being written (by its message's id); otherwise Settings →
  /// Notifications says whether replies ping.
  ({String id, bool ping})? _replyPingChoice;
  bool get _replyPing {
    final choice = _replyPingChoice;
    return choice != null && choice.id == replyTo?.id ? choice.ping : widget.state.alerts.replyPing;
  }

  /// The message lifted out by holding it: its place in the chat stays empty meanwhile.
  // Only the lifted row needs to rebuild when the menu opens or closes.
  final heldId = ValueNotifier<String?>(null);

  /// The page that message is held on. Once it's closed another can be held (or dragged over), while the copy of this
  /// one is still on its way back.
  Route<Object>? _heldOn;
  bool get _holding => _heldOn?.isActive ?? false;
  final _showJump = ValueNotifier(false);

  /// Messages highlighted together (by id): by dragging the mouse over them, or with Select after holding one. While
  /// any are, a bar to reply, forward or delete takes the message box's place, and a click on a message adds it or
  /// takes it out.
  final _lit = <String>{};
  bool get _picking => _lit.isNotEmpty;

  /// The message rows on screen, by message id: which one the mouse is over while dragging.
  final _rows = <String, BuildContext>{};

  /// Goes up with every change from above this view: each message is then built again (see [_messageList]).
  int _outside = 0;

  /// Goes up when the open server changed in a way its messages show.
  final _server = GroupTurn();
  final _listBox = GlobalKey();
  final _timeline = GlobalKey<ChatTimelineState>();

  /// The left mouse button went down on the messages (where, and on which message); past a few pixels it's a drag
  /// that highlights every message it passes, on top of the ones highlighted before it. A drag that starts on a
  /// highlighted message takes the highlight off the ones it passes instead.
  ({int pointer, Offset down, String from})? _drag;
  bool _dragging = false;
  bool _dragUnpicks = false;
  Set<String> _litBefore = const {};
  Offset _dragAt = Offset.zero;

  /// Scrolls the messages each frame while a drag is near the top or bottom (see _dragEdge).
  Ticker? _dragScroll;
  Duration _dragScrollLast = Duration.zero;

  /// The message highlighted last by a click: Shift+click highlights from it to the one clicked.
  String? _pickFrom;

  /// The highlighted messages are being deleted or forwarded.
  bool _pickBusy = false;

  /// The "New messages" line (found by its key to scroll to it), and whether the bar at the top about it is done
  /// with: jumped to, closed, or the line scrolled into view.
  final _newLine = GlobalKey();
  bool _newSeen = false;
  bool _jumpingToNew = false;
  late int _reopenedTurn = chat.reopenedTurn;

  /// Pictures picked to send with the next message (up to 10), and whether more are being got ready.
  final attached = <OutgoingPicture>[];

  /// They were never sent.
  void _dropAttached() {
    for (final picture in attached) {
      picture.discard();
    }
    attached.clear();
  }

  int _preparingCount = 0;
  bool get preparing => _preparingCount > 0;

  /// Files picked (or dropped, or pasted) to send with the next message, each as a message of its own.
  final attachedFiles = <OutgoingFile>[];

  /// Records a voice message from the mic button; at 15 minutes it stops and sends what it has.
  late final recorder = VoiceRecorder(onLimit: () => unawaited(_sendRecording()));
  bool _recordWanted = false;

  /// Files are being dragged over the chat: it shows where to drop them.
  bool dropping = false;

  /// The chats open, the newest last: a picture pasted (or dropped on the website) goes to the newest.
  static final _open = <_ChatViewState>[];

  /// The newest chat on screen, in the window that has the keyboard (the in-game chat is a window of its own).
  static _ChatViewState? get _newest {
    for (final chat in _open.reversed) {
      if (chat.mounted && GameChat.keysAreFor(chat.context)) return chat;
    }
    return null;
  }

  final _places = ChatPlaces.instance;
  late String _placeKey;
  late int _placeGeneration;
  int _restoreTurn = 0;
  void Function()? _stopBrowserPictures;

  /// People to @mention for what's typed after the @ before the cursor, most likely first; [picked] is highlighted.
  /// What's being typed could be: people (after @), the server's channels (after #) or its emojis (after :).
  List<Object> suggestions = [];
  int picked = 0;
  int? _mentionAt;
  int? _dismissedAt;

  /// The @, # and : suggestions float just above the typing row (see _composer), over whatever is above it: messages,
  /// attached pictures or the reply banner.
  final _suggestShown = OverlayPortalController()..show();
  final _typingRow = LayerLink();

  /// Slow mode: redraws the message box each second while it counts down to when you can send again.
  Timer? _slowTick;

  /// On a phone or tablet: the emojis ('emoji') or GIFs ('gif') showing where the keyboard was, or null.
  String? _panel;

  /// How tall the keyboard was when last up, so the panel takes its place exactly.
  double _keyboardHeight = 300;
  // The keyboard's height now, for the panel that trades places with it and the call panel above the chat (it gives
  // the message box room while typing); and what it was when the chat was last laid out.
  final _keyboardNow = ValueNotifier<double>(0);
  double _keyboardLaid = 0;
  Timer? _keyboardRests;

  /// The panel built for the room there is, until the chat builds again.
  ({double maximum, Widget panel})? _panelMade;

  /// The chat stands on the keyboard, so it gets shorter by all of it (see [_measureKeyboard]).
  bool _onKeyboard = false;

  /// The panel's own search box is being typed in (the keyboard is up under it): the panel is shorter meanwhile.
  bool _panelSearching = false;
  bool _panelExpanded = false;

  /// How tall the panel is while its handle is being dragged (else null). Only the panel's own box follows it: the
  /// messages and the emojis aren't built again for each move of the finger.
  final _panelDrag = ValueNotifier<double?>(null);

  ChannelChat get chat => widget.chat;

  /// What's typed (and the message being replied to) in each chat not sent yet, kept while you're in another chat
  /// so it's still there when you come back. Also kept on the device (the text and the id of the message replied
  /// to), so it's still there after the app closes, the page reloads or a phone stops the app in the background.
  static final _stored = Expando<Map<String, _MessageDraft>>();
  static const _storedKey = 'chatDrafts';
  static const _storedMax = 100; // how many chats' drafts the device keeps
  static String _draftKey(ChannelChat c) => '${c.myId}/${c.channelId}';
  Timer? _draftTimer;

  /// The drafts kept on the device, read once.
  Map<String, _MessageDraft> get _storedDrafts {
    final prefs = widget.state.prefs;
    final stored = _stored[prefs];
    if (stored != null) return stored;
    final read = <String, _MessageDraft>{};
    try {
      final text = prefs.getString(_storedKey);
      if (text != null) {
        for (final e in (jsonDecode(text) as Map<String, dynamic>).entries) {
          final d = e.value;
          if (d is! Map || d['text'] is! String || d['reply'] is! String? || d['ping'] is! bool?) continue;
          read[e.key] = (
            text: d['text'] as String,
            replyId: d['reply'] as String?,
            seq: d['seq'] is int ? d['seq'] as int : null,
            replyTo: null,
            ping: d['ping'] as bool?,
          );
        }
      }
    } catch (_) {}
    return _stored[prefs] = read;
  }

  void _writeStored() {
    final p = widget.state.prefs;
    final stored = _storedDrafts;
    while (stored.length > _storedMax) {
      stored.remove(stored.keys.first);
    }
    unawaited(
      p
          .setString(_storedKey, jsonEncode({
            for (final e in stored.entries)
              e.key: {'text': e.value.text, 'reply': ?e.value.replyId, 'seq': ?e.value.seq, 'ping': ?e.value.ping},
          }))
          .catchError((Object _) => false),
    );
  }

  /// Keeps what's in the message box for [c] (not a message being changed: that isn't a draft).
  void _keepDraft(ChannelChat c) {
    _draftTimer?.cancel();
    if (editing != null) return;
    final text = _picked.isEmpty
        ? input.text
        : input.text.replaceAllMapped(_emojiOrToken, (m) => _picked[m[1]]?.token ?? m[0]!);
    final replyId = replyTo?.id ?? _waitingForReply;
    final seq = replyTo?.seq ?? _waitingSeq;
    final ping = _replyPingChoice?.id == replyId ? _replyPingChoice?.ping : null;
    final key = _draftKey(c);
    final stored = _storedDrafts;
    final before = stored[key];
    if (text.trim().isEmpty && replyId == null) {
      if (stored.remove(key) != null) _writeStored();
    } else {
      final changed = before?.text != text || before?.replyId != replyId || before?.seq != seq || before?.ping != ping;
      if (!changed && before?.replyTo == replyTo) return;
      stored.remove(key); // the newest last, so the oldest go first when there are too many
      stored[key] = (text: text, replyId: replyId, seq: seq, replyTo: replyTo, ping: ping);
      if (changed) _writeStored();
    }
  }

  /// Keeps the draft on the device a moment after typing stops (not on every key).
  void _keepDraftSoon() {
    _draftTimer?.cancel();
    if (editing != null) return;
    final c = chat;
    _draftTimer = Timer(const Duration(milliseconds: 800), () {
      if (mounted && chat == c) _keepDraft(c);
    });
  }

  /// Puts back what was left in the message box for [c].
  void _restoreDraft(ChannelChat c) {
    _clearReply();
    _picked.clear();
    final draft = _storedDrafts[_draftKey(c)];
    final id = draft?.replyId;
    final ping = draft?.ping;
    _replyPingChoice = id != null && ping != null ? (id: id, ping: ping) : null;
    replyTo = draft?.replyTo;
    _waitingForReply = replyTo == null ? id : null;
    _waitingSeq = replyTo == null ? draft?.seq : null;
    _setDraftText(_namesFor(draft?.text ?? ''));
  }

  /// Resolve a saved reply after loading the channel. Never silently send it as a new message.
  Future<void> _recoverReply(ChannelChat target, String id, int turn) async {
    bool current() => mounted && chat == target && _replyTurn == turn && _waitingForReply == id;
    if (!current()) return;
    try {
      final original = await target.replyMessage(id, _waitingSeq);
      if (!current()) return;
      setState(() {
        _lookingUpReply = false;
        if (original == null) {
          _replyProblem = 'Original message unavailable';
        } else {
          _waitingForReply = null;
          _waitingSeq = null;
          _replyProblem = null;
          replyTo = original;
        }
      });
      _keepDraft(target);
    } catch (_) {
      if (!current()) return;
      setState(() {
        _lookingUpReply = false;
        _replyProblem = 'Couldn’t load the original message';
      });
    }
  }

  void _setDraftText(String text) => input.value = TextEditingValue(
    text: text,
    selection: TextSelection.collapsed(offset: text.length),
  );

  /// The message being replied to, as the chat has it now (say after an edit), or null once it's been deleted.
  ChatMessage? _currentReply(ChatMessage m) {
    final now = chat.messageById(m.id, m.seq);
    if (now != null) return now.deleted ? null : now;
    // Not in the chat: deleted if it falls among the messages loaded (they skip deleted ones), else just older.
    final oldest = chat.messages.where((x) => x.seq > 0).firstOrNull?.seq;
    if (chat.loaded && m.seq > 0 && (!chat.more || (oldest != null && m.seq >= oldest))) return null;
    return m;
  }

  @override
  void initState() {
    super.initState();
    _restoreDraft(chat);
    WidgetsBinding.instance.addObserver(this);
    windowActive.addListener(_activeChanged);
    scroll.addListener(_scrolled);
    var previousText = input.text;
    input.addListener(() {
      // A filtered list starts at its best match, even if the old row still exists.
      if (input.text != previousText) picked = 0;
      previousText = input.text;
      _findMention();
      _keepDraftSoon();
    });
    focus.onKeyEvent = _key;
    // Tapping the message box brings the keyboard back in place of the emoji or GIF panel.
    focus.addListener(() {
      if (focus.hasFocus && _panel != null) _closeForKeyboard();
    });
    HardwareKeyboard.instance.addHandler(_typedAnywhere);
    _open.add(this);
    _stopBrowserPictures = listenForBrowserPictures(
      wanted: () => _newest == this && _onTop,
      onPictures: (pictures, others) =>
          _addPictures([for (final bytes in pictures) () async => bytesToSend(await bytes())], others),
      onDrop: () => setState(() => dropping = false),
      onFiles: (files) => unawaited(_addFiles(files)),
    );
    Desktop.listenForDrops(_droppedAsAdministrator);
    _focusSoon();
    unawaited(_restoreScroll());
  }

  /// Keep an anchor relative to the viewport so relayouts and new messages
  /// don't move the reading position when the same row is still nearby.
  double? _rowTop(String? id) {
    final row = _rows[id];
    final list = _listBox.currentContext?.findRenderObject();
    final box = row != null && row.mounted ? row.findRenderObject() : null;
    if (box is! RenderBox || !box.attached || !box.hasSize ||
        list is! RenderBox || !list.attached || !list.hasSize) {
      return null;
    }
    final top = box.localToGlobal(Offset.zero).dy - list.localToGlobal(Offset.zero).dy;
    return top.isFinite ? top : null;
  }

  void _savePlace({bool anchor = false}) {
    if (_restoring || !scroll.hasClients) return;
    final oldest = chat.messages.where((m) => m.seq > 0).firstOrNull?.seq;
    final pixels = scroll.position.pixels;
    ChatPlace? place;
    if (pixels > ReadingScrollController.atBottom && pixels.isFinite && oldest != null) {
      String? id;
      if (anchor) {
        final list = _listBox.currentContext?.findRenderObject();
        if (list is RenderBox && list.attached && list.hasSize) {
          id = _rowAt(list.localToGlobal(Offset.zero).dy + 16);
        }
      }
      place = (pixels: pixels, oldest: oldest, anchor: id, top: id == null ? 0.0 : (_rowTop(id) ?? 0.0));
    }
    _places.record(ChatCache.prefs, _placeKey, place, _placeGeneration);
  }

  Future<void> _restoreScroll() async {
    final turn = ++_restoreTurn;
    _restoring = false;
    _placeKey = ChatPlaces.key(chat.api.baseUrl, chat.myId, chat.channelId);
    _placeGeneration = _places.generation;
    final place = _places.read(ChatCache.prefs, _placeKey);
    if (place == null) return;
    bool active() => mounted && turn == _restoreTurn && _restoring && chat.focusId == null;
    _restoring = true;
    try {
      for (var i = 0; i < 100 && active() && !chat.loaded; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      int? oldest() => chat.messages.where((m) => m.seq > 0).firstOrNull?.seq;
      for (var i = 0; i < 40 && active() && chat.more && (oldest() ?? 0) > place.oldest; i++) {
        final before = chat.messages.length;
        await chat.loadOlder();
        if (!active() || chat.messages.length == before) break;
      }
      // The list is reversed. More pixels move a row down the screen.
      var near = false;
      for (var i = 0; i < 10 && active(); i++) {
        await WidgetsBinding.instance.endOfFrame;
        if (!active() || !scroll.hasClients) continue;
        final position = scroll.position;
        final top = place.anchor == null ? null : _rowTop(place.anchor);
        final target = top != null
            ? position.pixels + place.top - top
            : near
            ? position.pixels + _wayTo(place.anchor)
            : place.pixels;
        near = true;
        final offset = target.clamp(0.0, position.maxScrollExtent);
        if ((position.pixels - offset).abs() < 1) break;
        scroll.jumpTo(offset);
      }
    } finally {
      if (turn == _restoreTurn) _restoring = false;
    }
  }

  /// About how far message [id] is from the top of the chat, when it isn't built. How far the messages are from the end
  /// is only an estimate once many came in below them.
  double _wayTo(String? id) {
    final list = _listBox.currentContext?.findRenderObject();
    if (id == null || list is! RenderBox || !list.attached || !list.hasSize) return 0;
    final shown = _rowAt(list.localToGlobal(Offset.zero).dy + 16);
    final from = chat.messages.indexWhere((m) => m.id == shown), to = chat.messages.indexWhere((m) => m.id == id);
    if (from < 0 || to < 0) return 0;
    return (from - to) * scroll.position.maxScrollExtent / chat.messages.length;
  }

  int _scrollTurn = 0;
  bool _restoring = false;

  /// A new jump, changing chat or scrolling by hand supersedes an unfinished jump.
  void _cancelScroll() {
    _scrollTurn++;
    _restoring = false;
    if (_jumpingToNew) setState(() => _jumpingToNew = false);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _outside++;
  }

  @override
  void didUpdateWidget(ChatView old) {
    super.didUpdateWidget(old);
    _outside++;
    if (old.chat != widget.chat) {
      _keepDraft(old.chat);
      _newestSeq = null;
      _lastPending = null;
      _arrival = null;
      _arrivedAt = null;
      _lit.clear();
      _pickBusy = false;
      _dragEnd();
      editing = null;
      _savingEdit = false;
      _dropAttached();
      attachedFiles.clear();
      _preparingCount = 0;
      _recordWanted = false;
      unawaited(recorder.cancel());
      _restoreDraft(widget.chat);
      _newSeen = false;
      _reopenedTurn = widget.chat.reopenedTurn;
      _jumpingToNew = false;
      _restoring = false;
      _scrolledTo = null;
      _focusedRow = null;
      _focusedRowId = null;
      _scrollTurn++;
      _showJump.value = false;
      _focusSoon();
      unawaited(_restoreScroll());
    }
  }

  /// The page the chat is on, and whether nothing is open over it (see [_OnPage]).
  ModalRoute<Object?>? _page;
  bool get _onTop => _page?.isCurrent ?? true;
  Timer? _pageRests;

  /// Something opened over the chat (a page, a dialog, a menu), or closed again (see [_OnPage]): whose picture is on
  /// screen is looked up again, once that is still. (One that's a few minutes old is only asked for again then.)
  void _pageChanged() {
    _pageRests?.cancel();
    _pageRests = Timer(const Duration(milliseconds: 600), () {
      if (!mounted || Motion.unseen(context)) return; // (covered: again when it's back)
      for (final m in chat.messages) {
        if (!m.mine && _rows.containsKey(m.id)) Avatars.instance.of(m.username);
      }
    });
  }

  // With a keyboard (PC and website), a channel opens ready to type in. Not on phones, where it would pop the
  // keyboard up over the messages.
  static bool get _hasKeyboard =>
      defaultTargetPlatform != TargetPlatform.android && defaultTargetPlatform != TargetPlatform.iOS;

  void _focusSoon() {
    if (!_hasKeyboard) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _onTop) focus.requestFocus();
    });
  }

  // Typing while nothing else takes the keys (say after clicking a message) types into the message box, as if it
  // had been clicked first.
  bool _typedAnywhere(KeyEvent event) {
    // Typed in the app's other window (the in-game chat over a game, or the main window beside it): not this chat's.
    if (!mounted || !GameChat.keysAreFor(context)) return false;
    // With messages highlighted: Escape lets them go, Delete deletes them.
    if (_picking && event is KeyDownEvent && mounted && _newest == this) {
      final key = event.logicalKey;
      if ((key == LogicalKeyboardKey.escape || key == LogicalKeyboardKey.delete) &&
          _onTop &&
          !_anotherTextBox) {
        if (key == LogicalKeyboardKey.escape) {
          _clearLit();
        } else {
          unawaited(_deletePicked());
        }
        return true;
      }
    }
    if (isFindKey(event) && _hasKeyboard && mounted && !_isTickets) {
      // The search shortcut (Ctrl+F unless changed): the search (the newest chat on screen takes it).
      if (_newest != this || !_onTop) return false;
      unawaited(showMessageSearch(context, widget.state, chat));
      return true;
    }
    if (!_hasKeyboard || event is! KeyDownEvent || focus.hasFocus || !mounted || _isTickets || _savingEdit) return false;
    // The mute and deafen shortcuts mute and deafen; they don't start a message.
    if (context.getInheritedWidgetOfExactType<AppScope>()?.state.voice.isToggleShortcut(event) ?? false) return false;
    if (_isPaste(event)) {
      // Ctrl+V with nothing else taking the keys: a copied picture goes into the message box.
      if (_newest == this && _onTop && !_anotherTextBox) {
        unawaited(_pasteClipboard());
      }
      return false;
    }
    final character = event.character;
    if (character == null || character.isEmpty || character.codeUnitAt(0) < 32 || character.codeUnitAt(0) == 127) {
      return false;
    }
    final keys = HardwareKeyboard.instance;
    if (keys.isControlPressed || keys.isAltPressed || keys.isMetaPressed) return false;
    if (!_onTop || focus.context == null) return false;
    if (_anotherTextBox) return false;
    focus.requestFocus();
    final at = input.selection.isValid ? input.selection : TextSelection.collapsed(offset: input.text.length);
    input.value = TextEditingValue(
      text: input.text.replaceRange(at.start, at.end, character),
      selection: TextSelection.collapsed(offset: at.start + character.length),
    );
    return true;
  }

  // Another text box has the keys (a search, a dialog's field).
  static bool get _anotherTextBox {
    final current = FocusManager.instance.primaryFocus?.context;
    return current != null &&
        (current.widget is EditableText || current.findAncestorWidgetOfExactType<EditableText>() != null);
  }

  static bool _isPaste(KeyEvent event) {
    final keys = HardwareKeyboard.instance;
    return event.logicalKey == LogicalKeyboardKey.keyV &&
        (keys.isControlPressed || keys.isMetaPressed) &&
        !keys.isAltPressed;
  }

  @override
  void dispose() {
    _places.flush(ChatCache.prefs);
    _keepDraft(chat);
    _draftTimer?.cancel();
    _dropAttached();
    _stopBrowserPictures?.call();
    _slowTick?.cancel();
    _pageRests?.cancel();
    _dragScroll?.dispose();
    _open.remove(this);
    HardwareKeyboard.instance.removeHandler(_typedAnywhere);
    WidgetsBinding.instance.removeObserver(this);
    windowActive.removeListener(_activeChanged);
    _showJump.dispose();
    scroll.dispose();
    input.dispose();
    focus.dispose();
    heldId.dispose();
    _keyboardRests?.cancel();
    _keyboardNow.dispose();
    _panelDrag.dispose();
    recorder.dispose();
    super.dispose();
  }

  @override
  void didChangeMetrics() {
    if (!_touchDevice || !mounted) return;
    final view = View.maybeOf(context);
    if (view == null) return;
    final inset = view.viewInsets.bottom / view.devicePixelRatio;
    if (inset == _keyboardNow.value) return;
    // Kept as the keyboard comes up, or once it rests at another height (its suggestions went, the phone was turned).
    // Not while it moves: it passes through every smaller height on its way down.
    _keyboardRests?.cancel();
    if (inset > 150) {
      PanelSlot.keyboardComes = true;
      if (inset > _keyboardHeight) _keyboardHeight = inset;
      _keyboardRests = Timer(const Duration(milliseconds: 200), () {
        if (_panel == null || _panelSearching) _keyboardHeight = inset;
      });
    }
    _keyboardNow.value = inset;
  }

  /// Sees whether the chat reaches down to the keyboard (or, with none, to the bottom of the screen). The chat box
  /// over a stream doesn't: its height isn't made up of what the keyboard leaves it.
  void _measureKeyboard() {
    final view = View.maybeOf(context);
    final box = context.findRenderObject();
    if (view == null || box is! RenderBox || !box.attached || !box.hasSize) return;
    final screen = view.physicalSize.height / view.devicePixelRatio;
    final bottom = box.localToGlobal(Offset(0, box.size.height)).dy;
    _onKeyboard = _keyboardLaid == _keyboardNow.value && (screen - _keyboardLaid - bottom).abs() < 1;
  }

  /// Shows the emojis or GIFs where the keyboard is, and puts the keyboard away.
  void _openPanel(String which) {
    _measureKeyboard();
    setState(() {
      _panel = which;
      _panelExpanded = false;
      _panelSearching = false;
      _panelDrag.value = null;
    });
    focus.unfocus();
  }

  /// Back to the keyboard from the emoji or GIF panel.
  void _backToKeyboard() {
    _closeForKeyboard();
    focus.requestFocus();
  }

  void _closeForKeyboard() {
    _measureKeyboard();
    setState(() => _panel = null);
  }

  // Back in the app: what arrived while you were away is read now.
  void _activeChanged() {
    chat.visibleChanged();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState lifecycle) {
    if (lifecycle != AppLifecycleState.resumed) {
      _places.flush(ChatCache.prefs);
      if (_draftTimer?.isActive ?? false) _keepDraft(chat);
    }
  }

  void _scrolled() {
    // Scrolled (the wheel) while dragging over messages: the drag reaches other messages now.
    if (_dragging) WidgetsBinding.instance.addPostFrameCallback((_) => _dragPick());
    // The list runs from the bottom: the top (older messages) is the far end. On your way there, the next ones are
    // asked for three screens ahead: a hard flick is through one screen before the answer is here.
    final position = scroll.position;
    final ahead = position.userScrollDirection == ScrollDirection.reverse
        ? math.max(600, position.viewportDimension * 3)
        : 600;
    if (position.maxScrollExtent - position.pixels < ahead) unawaited(chat.loadOlder(auto: true));
    _savePlace();
    _showJump.value = scroll.position.pixels > 400;
    _checkNewLine();
  }

  /// The list was laid out, and is [pixels] from its end now. When nobody scrolled, that is because of what came in
  /// under the messages you're reading: the chat opens at them the next time too.
  void _wentAlong(double pixels) {
    _showJump.value = pixels > 400;
    final moved = pixels != _laidAt;
    _laidAt = pixels;
    if (moved && pixels > ReadingScrollController.atBottom && !scroll.position.isScrollingNotifier.value) {
      _savePlace(anchor: true);
    }
  }

  double _laidAt = 0;

  /// Once the "New messages" line has been on screen, the bar about it goes.
  void _checkNewLine() {
    if (_newSeen || !mounted || !scroll.hasClients) return;
    final line = _newLine.currentContext?.findRenderObject();
    if (line == null || !line.attached) return;
    final viewport = RenderAbstractViewport.maybeOf(line);
    if (viewport == null) return;
    // The list runs from the bottom: at 0 the line would sit at the bottom edge of the chat, at 1 at the top.
    final pixels = scroll.position.pixels;
    if (pixels <= viewport.getOffsetToReveal(line, 0).offset && pixels >= viewport.getOffsetToReveal(line, 1).offset) {
      setState(() => _newSeen = true);
    }
  }

  /// Scrolls up to the first message you hadn't read, loading older pages first if it isn't loaded yet.
  Future<void> _jumpToNew() async {
    if (_jumpingToNew) return;
    _cancelScroll();
    final target = chat;
    final turn = _scrollTurn;
    bool current() => mounted && turn == _scrollTurn && chat == target;
    setState(() => _jumpingToNew = true);
    try {
      final loaded = await target.loadUnread();
      if (!mounted || !current() || _newSeen || target.unreadCount == 0) return;
      if (!loaded) {
        showMessage(context, target.olderFailed
            ? 'Couldn’t load earlier messages. Tap Jump to retry.'
            : 'More messages to load. Tap Jump to continue.');
        return;
      }
      // The list only builds what's near the screen, so the line may not exist yet: go up a screen at a time until it
      // does, then bring it near the top, with the new messages under it.
      if (_newLine.currentContext == null && scroll.hasClients) scroll.jumpTo(0);
      for (var i = 0; i < 200 && current() && _newLine.currentContext == null && scroll.hasClients; i++) {
        final position = scroll.position;
        if (position.pixels >= position.maxScrollExtent) break;
        scroll.jumpTo(math.min(position.pixels + position.viewportDimension, position.maxScrollExtent));
        await WidgetsBinding.instance.endOfFrame;
      }
      final line = _newLine.currentContext;
      if (mounted && current() && line != null && line.mounted) {
        await Scrollable.ensureVisible(
          line,
          alignment: .9,
          duration: Motion.time(context, 300),
          curve: Motion.enter,
        );
      }
    } finally {
      if (current()) {
        setState(() => _jumpingToNew = false);
        _checkNewLine();
      }
    }
  }

  /// "12 new messages since 14:05"; "50+ new messages" while the first of them isn't loaded yet.
  String _newText(int count, ChatMessage? first) {
    if (first == null) return '$count+ new messages';
    final since = sameChatDay(first.at, DateTime.now()) ? _clock(first.at) : _when(first.at);
    return '$count new message${count == 1 ? '' : 's'} since $since';
  }

  KeyEventResult _key(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) return KeyEventResult.ignored;
    // While a word is still being composed (Japanese, Chinese, Korean), the keys are the keyboard's own, as in the
    // search: browsers send them here too, and the Enter that puts the word in sent the message.
    final composing = input.value.composing;
    if (!_touchDevice && composing.isValid && !composing.isCollapsed) return KeyEventResult.ignored;
    final key = event.logicalKey;
    // While @, # or : suggestions show: up and down pick one, Enter or Tab puts it in, Escape hides them.
    if (suggestions.isNotEmpty) {
      if (key == LogicalKeyboardKey.arrowDown || key == LogicalKeyboardKey.arrowUp) {
        final step = key == LogicalKeyboardKey.arrowDown ? 1 : -1;
        setState(() => picked = (picked + step) % suggestions.length);
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.enter || key == LogicalKeyboardKey.numpadEnter || key == LogicalKeyboardKey.tab) {
        _accept(suggestions[picked]);
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.escape) {
        setState(() {
          _dismissedAt = _mentionAt;
          suggestions = [];
        });
        return KeyEventResult.handled;
      }
    }
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    // Ctrl+V: words paste as always; a copied picture (and nothing to type) is added to the message.
    if (_isPaste(event)) unawaited(_pasteClipboard());
    // Up in an empty message box: edit your last message, as in other chat apps.
    if (event.logicalKey == LogicalKeyboardKey.arrowUp && input.text.isEmpty && editing == null && attached.isEmpty) {
      final last = chat.messages.reversed.where(_editable).firstOrNull;
      if (last != null) {
        _startEdit(last);
        return KeyEventResult.handled;
      }
    }
    if (event.logicalKey == LogicalKeyboardKey.escape && (editing != null || replyTo != null || _waitingForReply != null)) {
      _cancelCompose();
      return KeyEventResult.handled;
    }
    final enter = event.logicalKey == LogicalKeyboardKey.enter || event.logicalKey == LogicalKeyboardKey.numpadEnter;
    if (enter && !_touchDevice && !HardwareKeyboard.instance.isShiftPressed) {
      unawaited(_submit());
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  /// Puts one of your messages in the message box to change it (Enter saves, Escape stops).
  void _startEdit(ChatMessage message) {
    if (_savingEdit || editing == message) return;
    _keepDraft(chat);
    chat.typingChanged(false);
    setState(() {
      _clearReply();
      editing = message;
      _picked.clear();
      _setDraftText(_namesFor(message.text));
    });
    focus.requestFocus();
  }

  /// Whether a message is one of yours that can be changed.
  // A poll isn't edited: changing its question or options after people voted would change what their votes meant.
  static bool _editable(ChatMessage m) =>
      m.mine && !m.deleted && m.kind == null && m.poll == null && !m.pending && (!m.failed || m.blockedByWordFilter);

  void _clearReply() {
    _replyTurn++;
    _lookingUpReply = false;
    _replyProblem = null;
    _waitingSeq = null;
    replyTo = null;
    _waitingForReply = null;
    _replyPingChoice = null;
  }

  void _finishEditing() {
    editing = null;
    _restoreDraft(chat);
  }

  void _cancelCompose() {
    if (_savingEdit) return;
    setState(editing == null ? _clearReply : _finishEditing);
    _keepDraft(chat);
  }

  void _reply(ChatMessage message) {
    if (_savingEdit) return;
    setState(() {
      if (editing != null) _finishEditing();
      _lit.clear();
      _clearReply();
      replyTo = message;
    });
    _keepDraft(chat);
  }

  /// Picks a GIF and sends it (as its link, which shows as the GIF), answering the message being replied to. On a
  /// phone or tablet the GIFs show where the keyboard was.
  Future<void> _sendGif() async {
    if (_touchDevice) return _openPanel('gif');
    final target = chat;
    final url = await pickGif(context, target.api, server: _group);
    if (url == null || !mounted || chat != target) return;
    await _sendGifUrl(url);
  }

  Future<void> _sendGifUrl(String url) async {
    if (_waitingForReply != null) {
      showMessage(context, 'Wait for the original message or cancel the reply.');
      return;
    }
    final target = chat;
    final session = target.api.token;
    final answering = replyTo;
    final ping = _replyPing;
    setState(_clearReply);
    _keepDraft(target);
    try {
      await target.send(url, replyTo: answering, replyPing: ping);
      if (session == target.api.token) unawaited(target.api.gifEvent('sent', [url]));
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  /// After sending: down to the newest messages. What's left of a mouse wheel glide (or a touchpad still moving) would
  /// stop the slide on the way, so the glide is dropped and, if the slide is cut short anyway, it jumps the rest.
  /// From far up it jumps straight there.
  void _toBottom() {
    _cancelScroll();
    final turn = _scrollTurn;
    _places.record(ChatCache.prefs, _placeKey, null, _placeGeneration);
    if (!scroll.hasClients) return;
    PacedBinding.stopWheels();
    final position = scroll.position;
    if (position.pixels <= 0) return;
    if (MediaQuery.disableAnimationsOf(context) || position.pixels > position.viewportDimension * 3) {
      scroll.jumpTo(0);
      return;
    }
    unawaited(
      scroll.animateTo(0, duration: const Duration(milliseconds: 250), curve: Curves.easeOut).then((_) {
        if (mounted && turn == _scrollTurn && scroll.hasClients && scroll.offset > 0) scroll.jumpTo(0);
      }),
    );
  }

  Future<void> _submit() async {
    if (_savingEdit || chat.unavailable) return;
    final target = chat;
    var words = _withTokens(input.text.trim());
    final editingNow = editing;
    if (words.startsWith('/')) {
      final name = _copsCommand.firstMatch(words)?[1]?.toLowerCase();
      if (name != null) {
        if (!widget.state.copsEnabled) {
          showError(context, context.l10n.enableCriticalOps('/$name'));
          return;
        }
        if (editingNow != null || attached.isNotEmpty || attachedFiles.isNotEmpty) {
          showError(context, context.l10n.commandOnly('/$name'));
          return;
        }
        words = '/$name${words.substring(name.length + 1)}';
      }
    }
    if (editingNow != null) {
      // A refused send has no server message to edit or delete.
      if (editingNow.failed) {
        if (words.isEmpty && editingNow.attachmentPreview.isEmpty) return;
        unawaited(target.retry(editingNow, revisedText: words));
        setState(_finishEditing);
        return;
      }
      // All its words taken out: the same as choosing Delete on it (with its question; Cancel keeps editing). One with
      // a picture, video or file keeps that and only loses its words.
      if (words.isEmpty && editingNow.attachmentPreview.isEmpty) {
        try {
          await _delete(editingNow, _canDeleteForAll(editingNow));
        } catch (e) {
          if (mounted) showError(context, e);
        }
        return;
      }
      setState(() => _savingEdit = true);
      try {
        await target.edit(editingNow, words);
        if (mounted && chat == target) setState(_finishEditing);
      } catch (e) {
        // Keep the edit in the box so it can be fixed or retried.
        if (mounted && chat == target) showError(context, e);
      } finally {
        if (mounted && chat == target) setState(() => _savingEdit = false);
      }
      return;
    }
    if (preparing || _waitingForReply != null) return;
    final pictures = [...attached];
    final files = [...attachedFiles];
    if (words.isEmpty && pictures.isEmpty && files.isEmpty) return;
    // A moderation command runs instead of being sent; if it can't, the words stay to be fixed.
    var command = pictures.isEmpty && files.isEmpty ? _commandIn(words) : null;
    if (command?.name == 'crosshair') {
      // Send just the code. Each recipient controls their own preview.
      final code = words.split(RegExp(r'\s+')).skip(1).where((a) => a.isNotEmpty).firstOrNull;
      if (code == null || !isCrosshairCode(code)) {
        showError(
          context,
          code == null ? context.l10n.crosshairHint : context.l10n.invalidCrosshair,
        );
        return;
      }
      words = code;
      command = null;
    }
    if (command != null) {
      input.clear();
      chat.typingChanged(false);
      if (!await _run(command, words) && mounted && chat == target && input.text.isEmpty && editing == null) {
        input.value = TextEditingValue(
          text: words,
          selection: TextSelection.collapsed(offset: words.length),
        );
      }
      return;
    }
    // Slow mode: nothing new goes until the wait is over (the Send button says how long).
    if (chat.slowModeLeft > Duration.zero) return;
    // The server counts an emoji as 2 characters or more, and a custom one as its whole code, where the box counts 1:
    // too long there, the words stay here to be shortened instead of in a message that can never be sent.
    if (chat.isServer && words.length > 2000) return showError(context, context.l10n.messageTooLong);
    final answering = replyTo;
    final ping = _replyPing;
    input.clear();
    setState(() {
      _picked.clear();
      _clearReply();
      attached.clear();
      attachedFiles.clear();
    });
    _keepDraft(target);
    if (pictures.isNotEmpty || files.isNotEmpty) chat.typingChanged(false);
    _toBottom();
    widget.state.usedEmojis(emojisIn(words));
    // Custom emojis used count as recent too (on this device): the server's own, and those from elsewhere.
    widget.state.noteEmojis([
      for (final m in _emojiOrToken.allMatches(words))
        if (m[1] == null || _group?.emoji(m[0]!) != null) m[0]!,
    ]);
    return target.send(
      words,
      replyTo: answering,
      replyPing: ping,
      picture: pictures.firstOrNull,
      morePictures: pictures.length > 1 ? pictures.sublist(1) : const [],
      file: pictures.isEmpty ? files.firstOrNull : null,
      followingFiles: pictures.isEmpty && files.isNotEmpty ? files.sublist(1) : files,
    );
  }

  // ---------- Files ----------
  static const _maxFiles = 10;

  /// The + button: pictures and videos, any file, or (in a server's channel) a poll. DMs and group chats are
  /// end-to-end encrypted, and a poll wouldn't be.
  Future<void> _attachMenu(BuildContext button, {required bool compact}) async {
    final target = chat;
    final box = button.findRenderObject() as RenderBox?;
    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox?;
    if (box == null || overlay == null) return _pickPictures();
    // Over the button, as a popup menu button's menu opens (moved up to fit, as the button is at the bottom).
    final at = Rect.fromPoints(
      box.localToGlobal(Offset.zero, ancestor: overlay),
      box.localToGlobal(box.size.bottomRight(Offset.zero), ancestor: overlay),
    );
    final choice = await showMenu<String>(
      popUpAnimationStyle: popupMotion(context),
      context: context,
      position: RelativeRect.fromRect(at, Offset.zero & overlay.size),
      items: [
        if (editing == null) ...[
          const PopupMenuItem(
            value: 'pictures',
            child: ListTile(leading: Icon(Icons.photo_library_outlined), title: Text('Pictures and videos')),
          ),
          // Phones (the apps and phone browsers) can take one with the camera; computers have no camera picker.
          if (_touchDevice)
            const PopupMenuItem(
              value: 'camera',
              child: ListTile(leading: Icon(Icons.photo_camera_outlined), title: Text('Take a picture')),
            ),
          const PopupMenuItem(
            value: 'file',
            child: ListTile(leading: Icon(Icons.attach_file), title: Text('File')),
          ),
          if (chat.isServer)
            const PopupMenuItem(
              value: 'poll',
              child: ListTile(leading: Icon(Icons.poll_outlined), title: Text('Poll')),
            ),
        ],
        if (compact) ...[
          const PopupMenuItem(
            value: 'emoji',
            child: ListTile(leading: Icon(Icons.sentiment_satisfied_alt_outlined), title: Text('Emoji')),
          ),
          if (editing == null)
            const PopupMenuItem(
              value: 'gif',
              child: ListTile(leading: Icon(Icons.gif_box_outlined), title: Text('GIF')),
            ),
        ],
      ],
    );
    if (!mounted || chat != target) return;
    if (choice == 'emoji' && _touchDevice) return _openPanel('emoji');
    if (choice == 'emoji') {
      final picked = await pickEmoji(context, group: _group, custom: true);
      if (picked != null && mounted && chat == target) _insertEmoji(picked);
      return;
    }
    if (choice == 'gif') return _sendGif();
    if (choice == 'pictures') await _pickPictures();
    if (choice == 'camera') await _takePicture();
    if (choice == 'file') await _pickFiles();
    if (choice == 'poll' && mounted) await showPollDialog(context, chat);
  }

  Future<void> _pickFiles() async {
    if (!_canAttach()) return;
    final target = chat;
    List<XFile> picked;
    try {
      picked = await openFiles();
    } catch (_) {
      if (mounted) showError(context, 'Couldn’t open your files.');
      return;
    }
    try {
      if (!mounted || chat != target) return;
      await _addFiles([for (final file in picked) (name: file.name, size: null, read: () => _readFile(file))]);
    } finally {
      unawaited(dropPicked([for (final file in picked) file.path]));
    }
  }

  /// A picked or dropped file's bytes; refused straight away when it's too big to send (so it isn't read first).
  static Future<Uint8List> _readFile(XFile file) async {
    if (await file.length() > maxFileBytes) throw ApiException(413, 'Files can be up to 25 MB.');
    return file.readAsBytes();
  }

  /// Files to send as they are (any kind, up to 25 MB each), added to the message box (up to [_maxFiles]).
  Future<void> _addFiles(List<({String name, int? size, Future<Uint8List> Function() read})> files) async {
    if (!mounted || files.isEmpty || !_canAttach()) return;
    final target = chat;
    setState(() => _preparingCount++);
    try {
      for (final file in files) {
        if (attachedFiles.length >= _maxFiles) {
          showMessage(context, 'You can send up to $_maxFiles files at a time.');
          break;
        }
        try {
          if ((file.size ?? 0) > maxFileBytes) throw ApiException(413, 'Files can be up to 25 MB.');
          final bytes = await file.read();
          if (!mounted || chat != target) return;
          if (attachedFiles.length >= _maxFiles) {
            showMessage(context, 'You can send up to $_maxFiles files at a time.');
            break;
          }
          if (bytes.length > maxFileBytes) throw ApiException(413, 'Files can be up to 25 MB.');
          if (bytes.isEmpty) throw ApiException(400, '${file.name} is empty.');
          setState(() => attachedFiles.add(OutgoingFile(bytes, file.name)));
        } catch (e) {
          if (!mounted || chat != target) return;
          showError(context, e is ApiException ? e : '${file.name} couldn’t be opened.');
        }
      }
    } finally {
      if (mounted && chat == target) setState(() => _preparingCount--);
    }
    focus.requestFocus();
  }

  // ---------- Voice messages ----------
  Future<void> _startRecording() async {
    if (_recordWanted || recorder.recording || !_canAttach()) return;
    final target = chat;
    _recordWanted = true;
    final started = await recorder.start();
    if (!mounted || !_recordWanted || chat != target) return;
    if (!started) {
      _recordWanted = false;
      showError(context, 'Couldn’t use your microphone. Check that $appName is allowed to use it.');
      return;
    }
    setState(() {});
  }

  /// Stops recording and sends it (as a reply, when you're replying to someone).
  Future<void> _sendRecording() async {
    if (!recorder.recording) return;
    _recordWanted = false;
    final target = chat;
    OutgoingFile? voice;
    try {
      voice = await recorder.stop();
    } catch (e) {
      if (mounted && chat == target) {
        setState(() {});
        showError(context, e);
      }
      return;
    }
    if (!mounted || chat != target) return;
    setState(() {});
    if (voice == null) return showMessage(context, 'That was too short to send. Hold the mic while you talk.');
    final answering = replyTo;
    final ping = _replyPing;
    setState(_clearReply);
    _keepDraft(target);
    await chat.send('', replyTo: answering, replyPing: ping, file: voice);
  }

  Future<void> _cancelRecording() async {
    _recordWanted = false;
    await recorder.cancel();
    if (mounted) setState(() {});
  }

  // ---------- Pictures ----------
  static const _maxAttached = 10;
  // MKV (OBS's recordings) is WebM's container: it goes as a video too, and the server turns it into MP4 like WebM.
  static final _pictureFile = RegExp(r'\.(png|jpe?g|gif|webp|bmp|mp4|m4v|mov|webm|mkv)$', caseSensitive: false);

  Future<void> _pickPictures() async {
    final target = chat;
    final room = _maxAttached - attached.length;
    if (room <= 0) return showMessage(context, 'You can send up to $_maxAttached pictures at a time.');
    List<XFile> files;
    try {
      // Phones and browsers make big photos smaller here already; preparePicture does the rest. Videos go as they are.
      final picker = ImagePicker();
      files = room == 1
          ? [?await picker.pickMedia(maxWidth: 2048, maxHeight: 2048, imageQuality: 85)]
          : await picker.pickMultipleMedia(limit: room, maxWidth: 2048, maxHeight: 2048, imageQuality: 85);
    } catch (e) {
      if (mounted) showError(context, 'Couldn’t open your pictures and videos.');
      return;
    }
    try {
      if (files.isEmpty || !mounted || chat != target) return;
      await _addPictures([for (final file in files) () => fileToSend(file)], 0);
    } finally {
      unawaited(dropPicked([for (final file in files) file.path]));
    }
  }

  /// The camera: one picture, added to the message like a picked one.
  Future<void> _takePicture() async {
    final target = chat;
    if (attached.length >= _maxAttached) return showMessage(context, 'You can send up to $_maxAttached pictures at a time.');
    // Android refuses the camera to an app that lists the camera permission (for calls) but hasn't been given it.
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android && !(await Permission.camera.request()).isGranted) {
      if (mounted) showError(context, 'Couldn’t open the camera. Check that $appName is allowed to use it.');
      return;
    }
    if (!mounted || chat != target) return;
    XFile? file;
    try {
      file = await ImagePicker().pickImage(source: ImageSource.camera, maxWidth: 2048, maxHeight: 2048, imageQuality: 85);
    } catch (e) {
      if (mounted) showError(context, 'Couldn’t open the camera. Check that $appName is allowed to use it.');
      return;
    }
    if (file == null) return;
    final taken = file;
    try {
      if (!mounted || chat != target) return;
      await _addPictures([() => fileToSend(taken)], 0);
    } finally {
      unawaited(dropPicked([taken.path]));
    }
  }

  /// Whether pictures can go into the message box now (not while editing, nor where you can't write).
  bool _canAttach() {
    if (chat.unavailable) return false;
    final here = _group?.channels.where((c) => c.id == chat.channelId).firstOrNull;
    if (here != null && !here.canSend) return false;
    if (editing != null) {
      showMessage(context, 'Pictures can’t be added while editing a message.');
      return false;
    }
    return true;
  }

  /// Picked, pasted or dropped pictures, added to the message (up to [_maxAttached]); [others] is how many files that
  /// weren't pictures came with them.
  Future<void> _addPictures(List<Future<OutgoingPicture> Function()> pictures, int others) async {
    if (!mounted || (pictures.isEmpty && others == 0) || !_canAttach()) return;
    if (pictures.isEmpty) {
      return showMessage(context, 'Only pictures and videos can be sent here (PNG, JPEG, WebP, GIF, BMP, MP4, MOV or WebM).');
    }
    if (attached.length >= _maxAttached) {
      return showMessage(context, 'You can send up to $_maxAttached pictures at a time.');
    }
    final target = chat;
    setState(() => _preparingCount++);
    var tooMany = false;
    for (final ready in pictures) {
      if (attached.length >= _maxAttached) {
        tooMany = true;
        break;
      }
      try {
        final picture = await ready();
        if (!mounted || chat != target) return picture.discard();
        if (attached.length >= _maxAttached) {
          picture.discard();
          tooMany = true;
          break;
        }
        setState(() => attached.add(picture));
      } catch (e) {
        if (!mounted || chat != target) return;
        showError(context, e is ApiException ? e : 'That picture or video couldn’t be opened.');
      }
    }
    if (!mounted) return;
    setState(() => _preparingCount--);
    if (tooMany) {
      showMessage(context, 'You can send up to $_maxAttached pictures at a time.');
    } else if (others > 0) {
      showMessage(context, 'Only the pictures and videos were added.');
    }
    focus.requestFocus();
  }

  /// Ctrl+V in the apps: a copied picture, or copied picture files (on a computer), are added to the message. Copied
  /// words win: they paste into the message box as always (copying from Word puts a picture on the clipboard too).
  /// The website gets its pastes from the browser instead (see browser_pictures.dart).
  Future<void> _pasteClipboard() async {
    if (kIsWeb) return;
    final target = chat;
    bool current() => mounted && chat == target && _newest == this;
    try {
      final desktop =
          defaultTargetPlatform == TargetPlatform.windows ||
          defaultTargetPlatform == TargetPlatform.macOS ||
          defaultTargetPlatform == TargetPlatform.linux;
      final files = desktop ? await Pasteboard.files() : const <String>[];
      if (!current()) return;
      final pictureFiles = files.where(_pictureFile.hasMatch).toList();
      final otherFiles = files.where((path) => !_pictureFile.hasMatch(path)).toList();
      if (pictureFiles.isNotEmpty || otherFiles.isNotEmpty) {
        if (pictureFiles.isNotEmpty) await _addPictures([for (final path in pictureFiles) () => fileToSend(XFile(path))], 0);
        if (!current()) return;
        await _addFiles([
          for (final path in otherFiles) (name: XFile(path).name, size: null, read: () => _readFile(XFile(path))),
        ]);
        return;
      }
      final words = (await Clipboard.getData(Clipboard.kTextPlain))?.text ?? '';
      if (!current() || words.trim().isNotEmpty) return;
      final image = await Pasteboard.image;
      if (current() && image != null && image.isNotEmpty) await _addPictures([() => bytesToSend(image)], 0);
    } catch (_) {
      // Nothing that can be read as a picture: the paste stays what it was.
    }
  }

  /// Files dropped onto the chat in the apps (the website's drops come from browser_pictures.dart).
  void _dropped(DropDoneDetails details) {
    setState(() => dropping = false);
    if (kIsWeb) return;
    final files = details.files.whereType<DropItemFile>().toList();
    // Folders can't be sent.
    _addDropped(files, details.files.length - files.length);
  }

  /// Files dropped on the Windows app while it runs as administrator (see [Desktop.listenForDrops]): they go to the
  /// newest chat on screen.
  static void _droppedAsAdministrator(List<String> paths) {
    final chat = _newest ?? _open.where((c) => c.mounted).lastOrNull;
    if (chat == null || !chat.mounted || paths.isEmpty) return;
    chat._addDropped([for (final path in paths) XFile(path)], 0);
  }

  /// Dropped files: pictures and videos go in as pictures, anything else as files, like the + button's. The window
  /// then comes in front with the message box ready, so Enter sends them (Explorer, where they came from, kept the
  /// keyboard).
  void _addDropped(List<XFile> files, int skipped) {
    final pictures = <XFile>[], others = <XFile>[];
    for (final file in files) {
      final media = _pictureFile.hasMatch(file.name) || _pictureFile.hasMatch(file.path);
      (media ? pictures : others).add(file);
    }
    if (pictures.isNotEmpty || skipped > 0) {
      unawaited(_addPictures([for (final file in pictures) () => fileToSend(file)], skipped));
    }
    unawaited(_addFiles([for (final file in others) (name: file.name, size: null, read: () => _readFile(file))]));
    // Not from the in-game chat's own window: the main window would cover the game.
    final gameChat = GameChat.instance;
    if (!gameChat.open || View.maybeOf(context)?.viewId != gameChat.viewId) unawaited(Desktop.comeForward());
    focus.requestFocus();
  }

  /// A Gboard-style keyboard sending a picture or GIF (from its clipboard strip or its GIFs) on a phone.
  void _keyboardInserted(KeyboardInsertedContent content) {
    final bytes = content.data;
    if (bytes != null && bytes.isNotEmpty) unawaited(_addPictures([() => bytesToSend(bytes)], 0));
  }

  // ---------- @mentions ----------
  /// Who can be mentioned here: the server's members, or the DM's or group chat's people.
  List<User> get _people {
    final state = widget.state;
    final everyone = chat.isServer
        ? state.group?.members ?? const <User>[]
        : state.listedDm(chat.channelId)?.members ?? const <User>[];
    return everyone; // yourself included: you can @mention yourself
  }

  static final _typedMention = RegExp(r'(?:^|\s)@([A-Za-z0-9_.]*)$');

  /// Looks for an @ being typed just before the cursor, and lists who it could be. The most likely come first: whoever
  /// is typing right now, then whoever sent a message here most recently (both before the roles), then everyone else.
  void _findMention() {
    final selection = input.selection;
    if (_findCommand(selection)) return;
    final match = selection.isValid && selection.isCollapsed && editing == null
        ? _typedMention.firstMatch(input.text.substring(0, selection.baseOffset))
        : null;
    if (match == null) {
      if (!_findChannel(selection)) _findEmoji(selection);
      return;
    }
    final typed = match[1]!.toLowerCase();
    final at = selection.baseOffset - typed.length - 1;
    if (at != _mentionAt) picked = 0;
    _mentionAt = at;
    if (at == _dismissedAt) {
      suggestions = [];
      return;
    }
    // You're listed too, but don't jump to the top just because you talked here last.
    final group = _group;
    final people = _people;
    final me = group != null ? group.memberById(chat.myId) : people.where((p) => p.id == chat.myId).firstOrNull;
    final rank = mentionRanks(chat.messages, chat.typing, me?.username);
    // Roles anyone can @mention (all of them for those who can mention everyone), and @everyone / @here for those
    // allowed. A site admin can also @mention the platform roles (only theirs ping anyone).
    final all = group?.canMentionEveryone ?? false;
    final roles = (group?.roles ?? const <Role>[]).where(
      (r) =>
          (r.platform != null ? widget.state.admin : (all || r.mentionable)) &&
          r.name.toLowerCase().startsWith(typed),
    );
    final pingAll = all
        ? [
            for (final p in _PingAll.both)
              if (p.name.startsWith(typed)) p,
          ]
        : const <_PingAll>[];
    suggestions = mentionSuggestions(
      people: people,
      typed: typed,
      recent: rank,
      group: group,
      pings: pingAll.cast<Object>().followedBy(roles),
    );
    if (picked >= suggestions.length) picked = 0;
  }

  static final _typedChannel = RegExp(r'(?:^|\s)#([^\s#]*)$');

  /// Looks for a # being typed just before the cursor in a server, and lists its text channels it could be: names
  /// starting with what's typed first, then names with it anywhere, in the server's own order.
  bool _findChannel(TextSelection selection) {
    final group = _group;
    final match = group != null && selection.isValid && selection.isCollapsed && editing == null
        ? _typedChannel.firstMatch(input.text.substring(0, selection.baseOffset))
        : null;
    if (match == null) return false;
    final typed = match[1]!.toLowerCase();
    // By what's in the box: on the website a lower-case İ is a character longer.
    final at = selection.baseOffset - match[1]!.length - 1;
    if (at != _mentionAt) picked = 0;
    _mentionAt = at;
    if (at == _dismissedAt) {
      suggestions = [];
      return true;
    }
    final found = group!.channels.where((c) => c.name.toLowerCase().contains(typed)).toList();
    // Stable: the server's order is kept within each group.
    final starting = [for (final c in found) if (c.name.toLowerCase().startsWith(typed)) c];
    suggestions = [
      ...starting,
      for (final c in found) if (!c.name.toLowerCase().startsWith(typed)) c,
    ].take(8).toList();
    if (picked >= suggestions.length) picked = 0;
    return true;
  }

  static final _typedEmoji = RegExp(r'(?:^|\s):([A-Za-z0-9_+\-]{2,32})$');
  static final _finishedEmoji = RegExp(r'(?:^|\s)(:([A-Za-z0-9_+\-]{2,32}):)$');
  static final _emojiByName = {for (final (name, emoji) in emojiNames) name: emoji};

  /// Looks for :na being typed just before the cursor, and lists the emojis it could be: the server's own first, then
  /// the standard ones (:joy:, :wilted_flower:). A whole standard :name: typed out turns into its emoji.
  void _findEmoji(TextSelection selection) {
    final emojis = _group?.emojis ?? const <CustomEmoji>[];
    final before = selection.isValid && selection.isCollapsed ? input.text.substring(0, selection.baseOffset) : null;
    final finished = before == null ? null : _finishedEmoji.firstMatch(before);
    final standard = finished == null ? null : _emojiByName[finished[2]!.toLowerCase()];
    if (finished != null &&
        standard != null &&
        !_picked.containsKey(finished[2]) &&
        !emojis.any((e) => e.name.toLowerCase() == finished[2]!.toLowerCase())) {
      final at = selection.baseOffset - finished[1]!.length;
      final text = input.text.replaceRange(at, selection.baseOffset, standard);
      widget.state.noteEmojis([standard]);
      suggestions = [];
      _mentionAt = null;
      // Changing the text from inside its own listener: after this round of listeners.
      scheduleMicrotask(() {
        if (input.text.substring(0, math.min(input.text.length, selection.baseOffset)) != before) return;
        input.value = TextEditingValue(
          text: text,
          selection: TextSelection.collapsed(offset: at + standard.length),
        );
      });
      return;
    }
    final match = before == null ? null : _typedEmoji.firstMatch(before);
    if (match == null) {
      suggestions = [];
      _mentionAt = null;
      _dismissedAt = null; // nothing being typed any more: a new @ or : at the same place gets its suggestions
      return;
    }
    final typed = match[1]!.toLowerCase();
    final at = selection.baseOffset - typed.length - 1;
    if (at != _mentionAt) picked = 0;
    _mentionAt = at;
    if (at == _dismissedAt) {
      suggestions = [];
      return;
    }
    // The ones you used most recently come first (the server's own and standard ones alike); then names starting with
    // what's typed, then names with a word starting with it; then the server's own before standard ones.
    final state = widget.state;
    int rank(String name) => name.startsWith(typed) ? 0 : (name.contains('_$typed') ? 1 : 2);
    // Yours and your servers' (from elsewhere) after the server's own.
    final ownIds = {for (final e in emojis) e.id};
    final found = <(Object, int, int, int)>[
      for (final e in emojis)
        if (e.name.toLowerCase().contains(typed))
          (e, state.emojiRecency(e.code) ?? 1 << 20, rank(e.name.toLowerCase()), 0),
      for (final e in state.myEmojis.all)
        if (!ownIds.contains(e.id) && e.name.toLowerCase().contains(typed))
          (e, state.emojiRecency(e.token) ?? 1 << 20, rank(e.name.toLowerCase()), 1),
      for (final (name, emoji) in emojiNames)
        if (name.contains(typed)) (_NamedEmoji(name, emoji), state.emojiRecency(emoji) ?? 1 << 20, rank(name), 2),
    ];
    // A standard emoji with several names shows once (by its best name).
    found.sort((a, b) {
      for (final (x, y) in [(a.$2, b.$2), (a.$3, b.$3), (a.$4, b.$4)]) {
        if (x != y) return x.compareTo(y);
      }
      return 0;
    });
    final shown = <String>{};
    final unique = [
      for (final (item, _, _, _) in found)
        if (shown.add(item is _NamedEmoji ? item.emoji : 'custom:${(item as CustomEmoji).id}')) item,
    ];
    suggestions = unique.take(8).toList();
    if (picked >= suggestions.length) picked = 0;
  }

  // ---------- Slow mode ----------
  /// How long until you can send again in this channel; while there's a wait, the box is redrawn each second so the
  /// countdown moves (and Send comes back when it ends).
  Duration _slowWait() {
    final left = chat.slowModeLeft;
    if (left > Duration.zero && _slowTick == null) {
      final step = left.inMilliseconds % 1000;
      _slowTick = Timer(Duration(milliseconds: step == 0 ? 1000 : step), () {
        _slowTick = null;
        if (mounted) setState(() {});
      });
    }
    return left;
  }

  /// A wait as the Send button shows it: "12s", or "4:05" from a minute up.
  static String _waitLabel(Duration left) {
    final seconds = (left.inMilliseconds / 1000).ceil();
    if (seconds < 60) return '${seconds}s';
    return '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
  }

  /// Slow mode's setting as it reads in the message box: 30s, 5m, 1h.
  static String _slowModeLabel(int seconds) =>
      seconds < 60 ? '${seconds}s' : (seconds < 3600 ? '${seconds ~/ 60}m' : '${seconds ~/ 3600}h');

  /// Above the message box in a slow-mode channel: that it's on, and how long until you can send again.
  Widget _slowModeLine(Duration wait) {
    final on = 'Slow mode is on (${_slowModeLabel(chat.slowMode)})';
    final words = chat.slowModeExempt
        ? '$on. It doesn’t apply to you.'
        : wait > Duration.zero
        ? '$on. You can send again in ${_waitLabel(wait)}.'
        : on;
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 8, 16, 0),
      child: Row(
        children: [
          const Icon(Icons.timer_outlined, size: 15, color: mutedText),
          const SizedBox(width: 6),
          Expanded(
            child: Text(words, style: const TextStyle(fontSize: 12, color: mutedText, fontWeight: FontWeight.w600)),
          ),
        ],
      ),
    );
  }

  /// Above the message box in a links-only channel.
  Widget _linksOnlyLine() {
    final words = chat.linksOnlyExempt
        ? 'This channel is for links only. It doesn’t apply to you.'
        : 'This channel is for links only: every message needs a link.';
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 8, 16, 0),
      child: Row(
        children: [
          const Icon(Icons.link, size: 15, color: mutedText),
          const SizedBox(width: 6),
          Expanded(
            child: Text(words, style: const TextStyle(fontSize: 12, color: mutedText, fontWeight: FontWeight.w600)),
          ),
        ],
      ),
    );
  }

  /// In a server where you're muted: until when, in place of "Message #channel".
  String? get _mutedHint {
    final me = _group?.memberById(chat.myId);
    final until = me?.mutedUntil;
    if (me == null || until == null || !me.muted) return null;
    final today = DateUtils.isSameDay(until, DateTime.now());
    return 'You’re muted here until ${today ? '' : '${until.day}/${until.month} '}${_clock(until)}';
  }

  // ---------- Commands (/search, /levels, /kick, /ban, /mute, /unmute, /clear) ----------
  static final _copsCommand = RegExp(r'^/(search|crosshair)(?:\s|$)', caseSensitive: false);

  /// Only list enabled commands and those your roles allow in this chat.
  List<_Command> get _myCommands {
    final group = _group;
    return [
      if (widget.state.copsEnabled) ...[
        _Command('search', context.l10n.playerNameArg, context.l10n.playerLookup, '', Icons.person_search),
        _Command('crosshair', context.l10n.crosshairArg, context.l10n.crosshair, '', Icons.gps_fixed),
      ],
      if (group != null)
        for (final c in _serverCommands)
          if (c.permission.isEmpty ? group.levels : group.can(c.permission)) c,
    ];
  }

  static final _typedCommand = RegExp(r'^/([a-z]*)$');
  static final _typedUnban = RegExp(r'^/unban\s+(@?[A-Za-z0-9_.]*)$');

  /// Who's banned from the open server, for /unban's suggestions: fetched when /unban is typed.
  List<User> _bans = const [];
  String? _bansOf;
  bool _loadingBans = false;

  Future<void> _loadBans(String groupId) async {
    if (_loadingBans) return;
    _loadingBans = true;
    try {
      final bans = await widget.state.api.bans(groupId);
      if (!mounted) return;
      setState(() {
        _bans = bans;
        _bansOf = groupId;
        _findMention();
      });
    } catch (_) {
      // No suggestions then (not asked again for this server); /unban @name still works.
      if (mounted) _bansOf = groupId;
    } finally {
      _loadingBans = false;
    }
  }

  /// After "/unban ": the people banned from this server whose names match what's typed.
  bool _findBanned(TextSelection selection) {
    final group = _group;
    if (group == null ||
        !group.can(ServerPermission.ban) ||
        !selection.isValid ||
        !selection.isCollapsed ||
        editing != null) {
      return false;
    }
    final match = _typedUnban.firstMatch(input.text.substring(0, selection.baseOffset));
    if (match == null) return false;
    if (_bansOf != group.id) {
      _bans = const [];
      unawaited(_loadBans(group.id));
    }
    final typed = match[1]!.replaceFirst('@', '').toLowerCase();
    final at = selection.baseOffset - match[1]!.length;
    if (at != _mentionAt) picked = 0;
    _mentionAt = at;
    if (_dismissedAt == at) {
      suggestions = [];
      return true;
    }
    suggestions = _bans.where((u) => u.username.toLowerCase().contains(typed)).take(6).toList();
    if (picked >= suggestions.length) picked = 0;
    return true;
  }

  /// While a command's name is typed at the start of the message (/, /ba), lists the ones it could be.
  bool _findCommand(TextSelection selection) {
    final match = selection.isValid && selection.isCollapsed && editing == null
        ? _typedCommand.firstMatch(input.text.substring(0, selection.baseOffset))
        : null;
    final mine = match == null ? const <_Command>[] : _myCommands;
    if (mine.isEmpty) return _findBanned(selection);
    if (_mentionAt != 0) picked = 0;
    _mentionAt = 0;
    if (_dismissedAt == 0) {
      suggestions = [];
      return true;
    }
    suggestions = [
      for (final c in mine)
        if (c.name.startsWith(match![1]!)) c,
    ];
    if (picked >= suggestions.length) picked = 0;
    return true;
  }

  /// Puts "/name " at the start of the message, ready for what goes after it.
  void _putCommand(_Command command) {
    final end = input.selection.isValid ? input.selection.baseOffset : input.text.length;
    final start = '/${command.name} ';
    input.value = TextEditingValue(
      text: start + input.text.substring(end).trimLeft(),
      selection: TextSelection.collapsed(offset: start.length),
    );
    focus.requestFocus();
  }

  /// The command [words] runs, if it's one you may use here; anything else is sent as a message.
  _Command? _commandIn(String words) {
    final name = RegExp(r'^/([a-z]+)(?:\s|$)').firstMatch(words)?[1];
    return name == null ? null : _myCommands.where((c) => c.name == name).firstOrNull;
  }

  /// How long a mute is for: 10m, 2h, 1d, 1w (or a number of minutes), from a minute to 28 days.
  static int? _minutesIn(String words) {
    final match = RegExp(
      r'^(\d{1,6})\s*(m|mins?|minutes?|h|hrs?|hours?|d|days?|w|weeks?)?$',
      caseSensitive: false,
    ).firstMatch(words);
    if (match == null) return null;
    final unit = (match[2] ?? 'm').toLowerCase()[0];
    final minutes =
        int.parse(match[1]!) *
        switch (unit) {
          'h' => 60,
          'd' => 24 * 60,
          'w' => 7 * 24 * 60,
          _ => 1,
        };
    return minutes >= 1 && minutes <= 28 * 24 * 60 ? minutes : null;
  }

  /// Runs a command; says what happened, or what's wrong. Gives whether it went through.
  Future<bool> _run(_Command command, String words) async {
    final args = words.split(RegExp(r'\s+')).skip(1).where((a) => a.isNotEmpty).toList();
    if (command.name == 'search') {
      if (args.isEmpty) {
        if (mounted) showError(context, context.l10n.searchPlayerHint);
        return false;
      }
      final player = words.substring('/search'.length).trim().replaceFirst(RegExp(r'^@'), '');
      await showCopsPlayer(context, widget.state, player);
      return true;
    }
    final group = _group;
    if (group == null) return false;
    final api = widget.state.api;
    try {
      if (command.name == 'levels') {
        await showLeaderboard(context, widget.state, group);
        return true;
      }
      if (command.name == 'clear') {
        final count = args.isEmpty ? null : int.tryParse(args.first);
        if (count == null || count < 1 || count > 100) throw 'Say how many messages to clear, from 1 to 100: /clear 20';
        final gone = await api.clearMessages(chat.channelId, count);
        if (mounted) showMessage(context, gone == 1 ? 'Cleared 1 message.' : 'Cleared $gone messages.');
        return true;
      }
      if (args.isEmpty) throw 'Say who: /${command.name} ${command.args}';
      final name = args.first.startsWith('@') ? args.first.substring(1) : args.first;
      if (command.name == 'unban') {
        // Banned people aren't members: they're looked up in the server's bans.
        final banned = (await api.bans(group.id))
            .where((u) => u.username.toLowerCase() == name.toLowerCase() || u.name.toLowerCase() == name.toLowerCase())
            .firstOrNull;
        if (banned == null) throw '$name isn’t banned from ${group.name}.';
        final left = await api.unban(group.id, banned.id);
        if (mounted) {
          setState(() {
            _bans = left;
            _bansOf = group.id;
          });
          showMessage(context, '${banned.username} can join ${group.name} again with an invite.');
        }
        return true;
      }
      final who =
          (group.members.where((m) => m.username.toLowerCase() == name.toLowerCase()).firstOrNull ??
          group.members.where((m) => m.name.toLowerCase() == name.toLowerCase()).firstOrNull ??
          group.members.where((m) => group.nicknameOf(m.username)?.toLowerCase() == name.toLowerCase()).firstOrNull);
      if (who == null) throw 'There’s nobody called $name in this server.';
      if (who.id == chat.myId) throw 'You can’t ${command.name} yourself.';
      if (!group.outranks(chat.myId, who.id)) {
        throw 'You can only ${command.name} people below you in the server’s roles.';
      }
      final String done;
      switch (command.name) {
        case 'kick':
          await api.removeMember(group.id, who.id);
          done = 'Kicked ${who.name}.';
        case 'ban':
          await api.removeMember(group.id, who.id, ban: true);
          done = 'Banned ${who.name}.';
        case 'mute':
          final minutes = args.length > 1 ? _minutesIn(args[1]) : 10;
          if (minutes == null) throw 'Say how long, like 10m, 2h or 1d (up to 28 days).';
          final until = await api.muteMember(group.id, who.id, minutes, channelId: chat.channelId);
          final today = DateUtils.isSameDay(until, DateTime.now());
          done = 'Muted ${who.name} until ${today ? '' : '${until.day}/${until.month} '}${_clock(until)}.';
        case 'unmute':
          if (!who.muted) throw '${who.name} isn’t muted.';
          await api.unmuteMember(group.id, who.id);
          done = '${who.name} can write and talk again.';
        default:
          return false;
      }
      if (mounted) showMessage(context, done);
      return true;
    } catch (e) {
      if (mounted) showError(context, e);
      return false;
    }
  }

  /// The server whose emojis show here: the open one, in its channels.
  Group? get _group => chat.isServer ? widget.state.group : null;

  /// How someone shows in this chat: in a server, the nickname they go by there; else their display name.
  String _nameOf(String username) => _group?.nameOf(username) ?? shownName(username);

  void _accept(Object suggestion) => switch (suggestion) {
    User person => _mention(person.handle),
    Role role => _mention(role.name),
    _PingAll all => _mention(all.name),
    TextChannel channel => _putText('#${channel.name} '),
    CustomEmoji emoji => _putEmoji(emoji),
    _NamedEmoji emoji => _putStandard(emoji.emoji),
    _Command command => _putCommand(command),
    _ => null,
  };

  void _putStandard(String emoji) {
    widget.state.noteEmojis([emoji]);
    _putText(emoji);
  }

  /// Puts [text] in place of the :name being typed.
  void _putText(String text) {
    final at = _mentionAt;
    final end = input.selection.baseOffset;
    if (at == null || end < at) return;
    input.value = TextEditingValue(
      text: input.text.replaceRange(at, end, text),
      selection: TextSelection.collapsed(offset: at + text.length),
    );
    focus.requestFocus();
  }

  /// Puts ":name: " in place of what was typed after the :.
  void _putEmoji(CustomEmoji emoji) {
    _remember(emoji);
    final at = _mentionAt;
    final end = input.selection.baseOffset;
    if (at == null || end < at) return;
    final text = input.text.replaceRange(at, end, '${emoji.code} ');
    input.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: at + emoji.code.length + 1),
    );
    focus.requestFocus();
  }

  /// Puts "@name " in place of what was typed after the @.
  void _mention(String name) {
    final at = _mentionAt;
    final end = input.selection.baseOffset;
    if (at == null || end < at) return;
    final text = input.text.replaceRange(at, end, '@$name ');
    input.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: at + name.length + 2),
    );
    focus.requestFocus();
  }

  /// Adds this reaction (or, if it's already one of yours, takes it off); your other reactions stay. A new reaction
  /// counts as a recently used emoji.
  Future<void> _react(ChatMessage message, String emoji) async {
    // A custom emoji isn't kept with your recent ones on the server (apps from before would show it as words).
    final custom = customEmojiFor(emoji, _group) != null;
    final adding = !message.myReactions.contains(emoji);
    if (adding && !custom) widget.state.usedEmojis([emoji]);
    if (adding && custom) widget.state.noteEmojis([emoji]);
    await chat.react(message, emoji);
  }

  // ---------- Highlighting several messages ----------
  /// Real messages that arrived can be highlighted: not a notice, one still being sent, or one already deleted.
  static bool _pickable(ChatMessage m) => m.kind == null && !m.deleted && !m.pending && !m.failed;

  /// The highlighted messages, oldest first.
  List<ChatMessage> get _litMessages => _lit.isEmpty ? const [] : [
    for (final m in chat.messages)
      if (_lit.contains(m.id) && _pickable(m)) m,
  ];

  /// Ones that are gone meanwhile (deleted by someone, or by you) aren't highlighted any more.
  void _pruneLit() {
    if (_lit.isEmpty) return;
    // Most drags only add to an existing selection. Check those few IDs
    // using the mounted timeline before falling back to a single full scan.
    final rows = chat.messages;
    final timeline = _timeline.currentState;
    if (timeline != null && _lit.every((id) {
      final i = timeline.messageIndex(rows, id);
      return i != null && _pickable(rows[i]);
    })) {
      return;
    }
    final here = {
      for (final m in chat.messages)
        if (_lit.contains(m.id) && _pickable(m)) m.id,
    };
    _lit.removeWhere((id) => !here.contains(id));
    // The last one went: Back leaves the chat again (see build).
    if (_lit.isEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() {});
      });
    }
  }

  void _clearLit() {
    if (_lit.isEmpty || _pickBusy) return;
    setState(_lit.clear);
    _focusSoon();
  }

  /// The messages from one to another (either way round), as their ids.
  Set<String> _between(String a, String b) {
    final messages = chat.messages;
    final timeline = _timeline.currentState;
    int position(String id) => timeline?.messageIndex(messages, id) ?? messages.indexWhere((m) => m.id == id);
    final from = position(a);
    final to = position(b);
    if (from < 0 || to < 0) return const {};
    return {
      for (var i = math.min(from, to); i <= math.max(from, to); i++)
        if (_pickable(messages[i])) messages[i].id,
    };
  }

  /// A click (or tap) on a message while some are highlighted: it joins them or leaves them. With Shift, every
  /// message from the last one clicked up to it joins.
  void _pick(ChatMessage message) {
    if (!_pickable(message) || _pickBusy) return;
    final from = _pickFrom;
    setState(() {
      if (HardwareKeyboard.instance.isShiftPressed && from != null && _lit.contains(from)) {
        _lit.addAll(_between(from, message.id));
      } else if (!_lit.remove(message.id)) {
        _lit.add(message.id);
      }
      _pickFrom = message.id;
    });
    if (!_picking) _focusSoon();
  }

  /// The message row at this height of the window (the nearest one, at most [within] away), by its message's id.
  String? _rowAt(double y, {double within = double.infinity}) {
    String? found;
    var nearest = within;
    for (final MapEntry(key: id, value: row) in _rows.entries) {
      final box = row.mounted ? row.findRenderObject() : null;
      if (box is! RenderBox || !box.attached || !box.hasSize) continue;
      final top = box.localToGlobal(Offset.zero).dy;
      final bottom = top + box.size.height;
      final away = y < top ? top - y : (y > bottom ? y - bottom : 0.0);
      if (away <= nearest) {
        found = id;
        nearest = away;
        if (away == 0) break;
      }
    }
    return found;
  }

  /// The left mouse button went down on the messages: maybe the start of a drag over them.
  void _dragDown(PointerDownEvent event) {
    if (event.kind != PointerDeviceKind.mouse || event.buttons != kPrimaryMouseButton) return;
    if (_drag != null || _holding || _pickBusy || recorder.recording) return;
    final list = _listBox.currentContext?.findRenderObject();
    // Not on the scroll bar along the right edge: that drag scrolls.
    if (list is! RenderBox || event.localPosition.dx > list.size.width - 14) return;
    // Nor on something dragged itself (a video's or voice message's seek bar).
    final hit = HitTestResult();
    WidgetsBinding.instance.hitTestInView(hit, event.position, event.viewId);
    if (hit.path.any((e) => e.target is RenderMetaData && (e.target as RenderMetaData).metaData == DragsItself.mark)) {
      return;
    }
    final from = _rowAt(event.position.dy, within: 24);
    if (from == null) return;
    _drag = (pointer: event.pointer, down: event.position, from: from);
  }

  void _dragMove(PointerMoveEvent event) {
    final drag = _drag;
    if (drag == null || event.pointer != drag.pointer) return;
    if (!_dragging) {
      // Only past where a click stops being a click (and a hold a hold), so neither also happens.
      if ((event.position - drag.down).distance <= kTouchSlop) return;
      _dragging = true;
      _litBefore = {..._lit};
      _dragUnpicks = _lit.contains(drag.from);
      _dragScrollLast = Duration.zero;
      _dragScroll?.dispose();
      _dragScroll = Ticker(_dragEdge)..start();
    }
    _dragAt = event.position;
    _dragPick();
  }

  void _dragEnd([PointerEvent? event]) {
    final drag = _drag;
    if (drag == null || (event != null && event.pointer != drag.pointer)) return;
    _dragScroll?.dispose();
    _dragScroll = null;
    if (_dragging && _lit.contains(drag.from)) _pickFrom = drag.from;
    _drag = null;
    _litBefore = const {};
    _dragging = false;
  }

  /// Highlights every message between where the drag started and where the mouse is now (or takes it off them, for
  /// a drag that started on a highlighted one). Moving back gives the ones left behind back what they had before.
  void _dragPick() {
    final drag = _drag;
    if (drag == null || !_dragging || !mounted) return;
    final to = _rowAt(_dragAt.dy);
    if (to == null) return;
    final passed = _between(drag.from, to);
    final now = _dragUnpicks ? _litBefore.difference(passed) : {..._litBefore, ...passed};
    if (setEquals(now, _lit)) return;
    final first = _lit.isEmpty;
    setState(() {
      _lit
        ..clear()
        ..addAll(now);
    });
    if (first) unawaited(HapticFeedback.selectionClick());
    // The last one was taken off: the message box comes back (see _focusSoon after a click).
    if (_lit.isEmpty) _focusSoon();
  }

  /// While dragging near the top or bottom of the messages (or past it), they scroll along, faster the further.
  /// Each frame, by how long since the last one, so it's smooth whatever the frame rate.
  void _dragEdge(Duration now) {
    final elapsed = _dragScrollLast == Duration.zero ? 16.0 : (now - _dragScrollLast).inMicroseconds / 1000;
    _dragScrollLast = now;
    final list = _listBox.currentContext?.findRenderObject();
    if (!_dragging || list is! RenderBox || !list.hasSize || !scroll.hasClients) return;
    const edge = 44.0;
    final top = list.localToGlobal(Offset.zero).dy;
    final bottom = top + list.size.height;
    // The list runs from the bottom: further up is a higher scroll position.
    final by = _dragAt.dy < top + edge
        ? top + edge - _dragAt.dy
        : (_dragAt.dy > bottom - edge ? bottom - edge - _dragAt.dy : 0.0);
    if (by == 0) return;
    final position = scroll.position;
    // Up to about 2200 pixels a second well past the edge; slowly just inside it.
    final to = (position.pixels + by.clamp(-120.0, 120.0) * .018 * elapsed.clamp(0.0, 50.0)).clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    if (to != position.pixels) scroll.jumpTo(to);
  }

  /// Reply, from the bar: to the one highlighted message.
  void _replyPicked() {
    final message = _litMessages.singleOrNull;
    if (message == null || _pickBusy) return;
    _reply(message);
    // The message box is back on the next frame.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) focus.requestFocus();
    });
  }

  bool _stillHere(ChannelChat source) => mounted && chat == source && source.active;

  /// Forward, from the bar: every highlighted message, oldest first, to one other chat.
  Future<void> _forwardPicked() async {
    final messages = _litMessages;
    if (messages.isEmpty || _pickBusy) return;
    final source = chat;
    final to = await _forwardWhere();
    if (to == null || !_stillHere(source)) return;
    setState(() => _pickBusy = true);
    var sent = 0;
    try {
      for (final message in messages) {
        // The server takes so many messages in ten seconds: past that, wait a little and go on.
        for (var tries = 0; ; tries++) {
          try {
            if (!_stillHere(source)) return;
            await _forwardTo(source, to.$1, message);
            if (!_stillHere(source)) return;
            break;
          } on ApiException catch (e) {
            if (e.status != 429 || tries >= 6) rethrow;
            await Future<void>.delayed(const Duration(seconds: 2));
          }
        }
        sent++;
        _lit.remove(message.id);
        if (mounted) setState(() {});
      }
      if (mounted) showMessage(context, 'Forwarded ${sent == 1 ? '' : '$sent messages '}to ${to.$2}');
    } catch (e) {
      // Some went and one didn't: the rest stay highlighted, to try again.
      if (mounted && chat == source) showError(context, sent == 0 ? e : 'Forwarded $sent of ${messages.length}. $e');
    } finally {
      if (mounted && chat == source) {
        setState(() => _pickBusy = false);
        if (!_picking) _focusSoon();
      }
    }
  }

  /// Delete, from the bar (or the Delete key): every highlighted message, for you or for everyone, after asking.
  Future<void> _deletePicked() async {
    final messages = _litMessages;
    if (messages.isEmpty || _pickBusy) return;
    final count = messages.length;
    final source = chat;
    // Yours (and, for whoever can manage messages in a server, anyone's) can go for everyone.
    final forAll = messages.where(_canDeleteForAll).length;
    final where = '${chat.isServer ? '#' : ''}${chat.channelName}';
    final choice = await showAppDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(count == 1 ? 'Delete this message?' : 'Delete $count messages?'),
        content: Text(
          forAll == count
              ? 'Delete ${count == 1 ? 'it' : 'them'} for everyone in $where, or only remove '
                    '${count == 1 ? 'it' : 'them'} for you. This can’t be undone.'
              : forAll == 0
              ? '${count == 1 ? 'It goes' : 'They go'} away for you; the others in the channel still see '
                    '${count == 1 ? 'it' : 'them'}.'
              : 'Only yours ($forAll of $count) can be deleted for everyone in $where; the rest are only removed '
                    'for you. This can’t be undone.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(context, 'me'), child: const Text('Delete for me')),
          if (forAll > 0)
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: danger),
              onPressed: () => Navigator.pop(context, 'everyone'),
              child: Text(
                forAll < count
                    ? 'Delete yours for everyone'
                    : messages.every((m) => m.mine)
                    ? 'Delete for everyone'
                    : 'Delete for everyone (owner)',
              ),
            ),
        ],
      ),
    );
    if (choice == null || !_stillHere(source)) return;
    setState(() => _pickBusy = true);
    try {
      for (final message in messages) {
        await source.delete(message, forEveryone: choice == 'everyone' && _canDeleteForAll(message));
        if (!_stillHere(source)) return;
        _lit.remove(message.id);
        if (replyTo?.id == message.id) _cancelCompose();
        if (editing?.id == message.id) _cancelCompose();
      }
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted && chat == source) {
        setState(() => _pickBusy = false);
        if (!_picking) _focusSoon();
      }
    }
  }

  /// In the message box's place while messages are highlighted: how many, and what to do with them.
  Widget _pickBar() {
    final count = _lit.length;
    final compact = _compact(context);
    Widget action(IconData icon, String label, VoidCallback? onTap, {Color color = Colors.white, String? why}) {
      final button = compact
          ? IconButton(tooltip: why ?? label, icon: Icon(icon), color: color, onPressed: onTap)
          : TextButton.icon(
              icon: Icon(icon, size: 18),
              label: Text(label),
              style: TextButton.styleFrom(
                foregroundColor: color,
                textStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
              ),
              onPressed: onTap,
            );
      return why == null || compact ? button : Tooltip(message: why, child: button);
    }

    return Container(
      color: panelColor,
      width: double.infinity,
      child: BottomBarSafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(6, 9, 10, 11),
          child: Row(
            children: [
              IconButton(
                tooltip: _hasKeyboard ? 'Stop selecting (Esc)' : 'Stop selecting',
                icon: const Icon(Icons.close),
                onPressed: _pickBusy ? null : _clearLit,
              ),
              const SizedBox(width: 4),
              Expanded(
                child: Text(
                  count == 1 ? '1 message' : '$count messages',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5),
                ),
              ),
              if (_pickBusy)
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 10),
                  child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
                ),
              action(
                Icons.undo_rounded,
                context.l10n.reply,
                count == 1 && !_pickBusy ? _replyPicked : null,
                why: count == 1 ? null : 'A reply answers one message',
              ),
              action(Icons.redo_rounded, context.l10n.forward, _pickBusy ? null : () => unawaited(_forwardPicked())),
              action(
                Icons.delete_outline_rounded,
                context.l10n.delete,
                _pickBusy ? null : () => unawaited(_deletePicked()),
                color: danger,
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ---------- Holding a message ----------
  /// Lifts the message out with your reactions above it and its actions below; with [reactOnly] (the React button),
  /// only the reactions.
  Future<void> _hold(ChatMessage message, GlobalKey bubbleKey, {bool reactOnly = false}) async {
    if (message.pending || message.failed || _holding || _picking || _dragging) return;
    final source = chat;
    final box = bubbleKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.attached) return;
    // Measured from the page layer the held message is shown on, not the window: on a PC the title bar (and on the
    // website the download bar) sits above it, and the message would be lifted out that much lower.
    final navigator = Navigator.of(context);
    final layer = navigator.overlay?.context.findRenderObject() ?? navigator.context.findRenderObject();
    final rect = box.localToGlobal(Offset.zero, ancestor: layer) & box.size;
    unawaited(HapticFeedback.mediumImpact());
    final canDeleteForAll = _canDeleteForAll(message);
    final actions = <_HoldAction>[
      if (!reactOnly) ...[
        if (!message.deleted) _HoldAction.reply,
        if (!message.deleted) _HoldAction.forward,
        if (_pickable(message)) _HoldAction.select,
        if (message.text.isNotEmpty)
          isLoneGifLink(message.text)
              ? _HoldAction.copyGif
              // An invite or friend link shows as its card alone, so this is how to get the link itself.
              : isLoneAppLink(message.text, chat.api)
              ? _HoldAction.copyLink
              : _HoldAction.copy,
        if (hasWordsToTranslate(message) && canTranslateIn(chat))
          chat.translations.value[message.id]?.$1 == message.text ? _HoldAction.hideTranslation : _HoldAction.translate,
        if (_copyablePicture(message)) _HoldAction.copyPicture,
        if (_savableMedia(message).isNotEmpty) _HoldAction.saveMedia,
        if (!message.deleted && (isLoneGifLink(message.text) || _gifPicture(message) != null)) _HoldAction.favouriteGif,
        if (!message.deleted && isGifLink(message.text)) _HoldAction.gifEmoji,
        if (_canPin(message)) message.pinned ? _HoldAction.unpin : _HoldAction.pin,
        // DMs and group chats: shows as unread in the DM list again, from this message on.
        if (!chat.isServer && !message.mine && message.seq > 0) _HoldAction.markUnread,
        if (_editable(message)) _HoldAction.edit,
        _HoldAction.delete,
        if (!message.mine && !message.deleted && message.kind == null) _HoldAction.report,
      ],
    ];
    // Your reactions stay in the bar (to take them off), even if they're not among your recent ones.
    final mine = message.myReactions;
    final recent = widget.state.recentEmojis;
    final extra = [for (final e in mine) if (!recent.contains(e)) e];
    final emojis = extra.isEmpty
        ? recent
        : [...extra, ...recent].take(math.max(recent.length, math.min(extra.length, 5))).toList();
    final still = MediaQuery.disableAnimationsOf(context);
    heldId.value = message.id;
    final route = PageRouteBuilder<Object>(
      opaque: false,
      barrierDismissible: false,
      transitionDuration: still ? Duration.zero : const Duration(milliseconds: 240),
      reverseTransitionDuration: still ? Duration.zero : const Duration(milliseconds: 160),
      pageBuilder: (context, animation, _) => EasedMotion(
        animation: animation,
        builder: (context, pop, _) => _HoldLayer(
          animation: animation,
          pop: pop,
          rect: rect,
          mine: message.mine,
          reactions: message.deleted ? null : mine,
          emojis: emojis,
          actions: actions,
          sent: reactOnly ? null : 'Sent ${_sentWhen(message.at)}',
          seen: reactOnly || !message.mine || message.deleted || message.kind != null ? null : _seenInfo(message),
          bubble: _Bubble(message, chat: chat, lifted: true),
        ),
      ),
    );
    _heldOn = route;
    final picked = await navigator.push(route);
    if (!mounted) return;
    // Restore the original on the frame the lifted copy lands. A pop
    // returns at the start of the reverse, and route.completed is a frame late.
    void landed() {
      if (!mounted || _heldOn != route) return; // another one is held already
      _heldOn = null;
      heldId.value = null;
    }

    final returning = route.animation;
    if (returning != null && returning.status == AnimationStatus.reverse) {
      returning.addStatusListener((status) {
        if (status == AnimationStatus.dismissed) landed();
      });
      // Taken away before it has landed: the original mustn't stay hidden.
      unawaited(route.completed.then((_) => landed()));
    } else {
      landed();
    }
    if (!_stillHere(source)) return;
    try {
      switch (picked) {
        case _seenList:
          _showSeen(message);
        case _moreEmoji:
          final emoji = await pickEmoji(context, group: _group, custom: true);
          if (emoji != null && _stillHere(source)) await _react(message, emoji);
        case String emoji:
          await _react(message, emoji);
        case _HoldAction.reply:
          _reply(message);
          focus.requestFocus();
        case _HoldAction.forward:
          await _forward(message);
        case _HoldAction.select:
          setState(() {
            _lit.add(message.id);
            _pickFrom = message.id;
          });
        case _HoldAction.copy:
        case _HoldAction.copyLink:
        case _HoldAction.copyGif:
          // A GIF is copied as its link: pasted in a chat here (or Discord) it's the same GIF, still moving.
          await Clipboard.setData(ClipboardData(text: message.text.trim()));
          if (mounted) showMessage(context, 'Copied');
        case _HoldAction.translate:
          await _translate(message);
        case _HoldAction.hideTranslation:
          chat.translations.value = {...chat.translations.value}..remove(message.id);
        case _HoldAction.copyPicture:
          final picture = message.shownPicture;
          final bytes = picture == null ? null : await Pictures.instance.load(chat.api, picture);
          if (bytes == null) throw ApiException(0, 'That picture couldn’t be loaded.');
          await copyPicture(bytes);
          if (mounted) showMessage(context, 'Copied');
        case _HoldAction.saveMedia:
          await downloadMedia(context, chat.api, _savableMedia(message));
        case _HoldAction.favouriteGif:
          final picture = _gifPicture(message);
          if (picture == null) {
            await favouriteGifFrom(context, chat.api, message.text.trim());
          } else {
            final bytes = await Pictures.instance.load(chat.api, picture);
            if (bytes == null) throw ApiException(0, 'That GIF couldn’t be loaded.');
            if (mounted) await favouriteGifPicture(context, chat.api, bytes, pictureId: picture.id);
          }
        case _HoldAction.gifEmoji:
          await addGifAsEmoji(context, message.text.trim(), server: _group);
        case _HoldAction.pin:
        case _HoldAction.unpin:
          await chat.setPinned(message, picked == _HoldAction.pin);
          if (mounted) showMessage(context, picked == _HoldAction.pin ? 'Pinned' : 'Unpinned');
        case _HoldAction.markUnread:
          await widget.state.markUnread(message, beside: widget.chat == widget.state.besideChat);
          if (mounted) showMessage(context, 'Marked unread');
        case _HoldAction.edit:
          _startEdit(message);
        case _HoldAction.delete:
          await _delete(message, canDeleteForAll);
        case _HoldAction.report:
          await _report(message);
      }
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  /// Translates [message] into the selected language (by default the device language) and shows it under the message (see translate.dart).
  Future<void> _translate(ChatMessage message) async {
    final id = message.id, text = message.text;
    chat.translations.value = {...chat.translations.value, id: (text, null)};
    try {
      final target = AppLanguage.instance.value?.languageCode ?? translateTarget();
      final translation = await chat.api.translate(text, target);
      if (chat.translations.value[id]?.$1 != text) return; // hidden, or edited, meanwhile
      if (translation.same) {
        chat.translations.value = {...chat.translations.value}..remove(id);
        if (mounted) showMessage(context, context.l10n.alreadyIn(languageName(target)));
        return;
      }
      chat.translations.value = {...chat.translations.value, id: (text, translation)};
    } catch (_) {
      if (chat.translations.value[id]?.$1 == text) chat.translations.value = {...chat.translations.value}..remove(id);
      rethrow;
    }
  }

  /// The message's first picture that's a GIF (sent as a picture, not a link), once loaded; null if none.
  ChatPicture? _gifPicture(ChatMessage message) {
    if (message.deleted) return null;
    for (final part in [message, ...message.more]) {
      final picture = part.shownPicture;
      if (picture != null && !picture.video && Pictures.instance.isGif(picture.id)) return picture;
    }
    return null;
  }

  /// The message's pictures and videos (all of an album) that have arrived, to save; empty if none.
  List<ChatPicture> _savableMedia(ChatMessage message) => message.deleted
      ? const []
      : [for (final part in [message, ...message.more]) ?part.shownPicture];

  /// One picture (not a video, nor an album: each of those is copied from its full view) that's arrived.
  bool _copyablePicture(ChatMessage message) =>
      !message.deleted && message.shownPicture != null && !message.hasVideo && message.more.isEmpty;

  /// Reports someone's message to Destinova's admins. In an encrypted chat the server can't read it, so what this app
  /// shows (the words, and the picture) goes with the report.
  Future<void> _report(ChatMessage message) async {
    final draft = await askReport(context, title: 'Report this message');
    if (draft == null || !mounted) return;
    final api = chat.api;
    final encrypted = message.shownPicture?.enc != null || chat.api.e2ee.security[chat.chatId] == ChatSecurity.encrypted;
    // An encrypted picture is opened first: a message reported as putting a child at risk is hidden (and its picture
    // gone) as soon as the report arrives. A video is too big to go with a report: the admins see the words.
    final picture = message.shownPicture;
    final pictureBytes = encrypted && picture != null && !picture.video
        ? await Pictures.instance.load(api, picture).catchError((Object _) => null)
        : null;
    final (reportId, wantsPicture, hidden) = await api.reportMessage(
      message.id,
      category: draft.category,
      details: draft.details,
      content: encrypted ? message.text : null,
    );
    if (wantsPicture && pictureBytes != null) {
      await api.reportPicture(reportId, pictureBytes).catchError((Object _) {});
    }
    final failed = await draft.sendScreenshots(api, reportId);
    if (!mounted) return;
    final person = _nameOf(message.username);
    if (await confirm(
          context,
          title: 'Report sent',
          message:
              'Thanks. ${hidden ? 'It’s hidden for everyone while an admin looks at it. You' : 'An admin will look at it; you'} '
              'can see what came of it in Settings → Privacy & Security. '
              '${failed > 0 ? '$failed of your pictures couldn’t be sent. ' : ''}Block $person too?',
          action: 'Block',
        ) &&
        mounted) {
      await widget.state.setBlocked(message.userId, true);
    }
  }

  /// In a server, whoever can manage messages pins them; in a DM or group chat, anyone in it.
  bool _canPin(ChatMessage message) =>
      !message.deleted &&
      message.kind == null &&
      message.seq > 0 &&
      (!chat.isServer || (widget.state.group?.can(ServerPermission.manageMessages) ?? false));

  // A server's owner can delete anyone's messages there; in DMs and group chats you delete only your own.
  bool _canDeleteForAll(ChatMessage message) => message.mine || _canManageMessages;

  bool get _canManageMessages =>
      chat.isServer && (widget.state.group?.can(ServerPermission.manageMessages) ?? false);

  /// The channel's pinned messages (from "pinned" in a pin line).
  void _openPins() => unawaited(showPins(context, widget.state, chat));

  /// "pinned" in a pin line: goes to the message that was pinned, lighting it up (as from the pinned messages list).
  /// A line from before the server kept which message (or one too far back) opens the pinned messages instead.
  Future<void> _openPinned(ChatMessage notice) async {
    final id = notice.aboutId;
    if (id == null) {
      _openPins();
      return;
    }
    final reached = await chat.focusOn(id, null);
    if (!reached && mounted) showNotReached(context, chat);
  }

  /// The card of whoever a join, leave or mute line is about (their name in it was tapped).
  /// Whether you can write in this channel (a reply to a join line needs it).
  bool get _canWriteHere {
    if (chat.error == 'This channel was deleted.') return false;
    final here = _group?.channels.where((c) => c.id == chat.channelId).firstOrNull;
    return here == null || here.canSend;
  }

  /// Answers a join line: the message box replies to it, and the reply's ping (ON/OFF beside it) tags whoever joined.
  void _replyToNotice(ChatMessage m) {
    if (_savingEdit) return;
    _reply(m);
    focus.requestFocus();
  }

  void _noticePerson(ChatMessage m) {
    if (m.userId.isEmpty) return;
    if (openComProfile(context, User(m.userId, m.username))) return;
    personMenu(
      context,
      widget.state,
      User(m.userId, m.username),
      server: chat.isServer ? widget.state.group : null,
      groupChat: chat.kind == 'group' ? widget.state.listedDm(chat.channelId) : null,
    );
  }

  /// Deletes a level-up line for everyone (someone who can manage messages), after asking.
  Future<void> _deleteNotice(ChatMessage message) async {
    if (message.deleted || message.pending) return;
    final source = chat;
    unawaited(HapticFeedback.mediumImpact());
    final ok = await confirm(
      context,
      title: 'Delete this message?',
      message: '“${message.text}” goes away for everyone in #${chat.channelName}.',
      action: context.l10n.delete,
    );
    if (!ok || !_stillHere(source)) return;
    try {
      await source.delete(message, forEveryone: true);
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  /// Sends a copy of the message (its words and picture) to another chat: a DM, a group chat or a channel of any of
  /// your servers. It shows there as forwarded.
  Future<void> _forward(ChatMessage message) async {
    final source = chat;
    final to = await _forwardWhere();
    if (to == null || !_stillHere(source)) return;
    await _forwardTo(source, to.$1, message);
    if (mounted && chat == source && source.active) showMessage(context, 'Forwarded to ${to.$2}');
  }

  /// Asks where to forward to: the chat's channel id and its name (null: nowhere after all).
  Future<(String, String)?> _forwardWhere() => showAppDialog<(String, String)>(
    context: context,
    builder: (context) => _ForwardDialog(state: widget.state, from: chat.channelId, myId: chat.myId),
  );

  Future<void> _forwardTo(ChannelChat source, String channelId, ChatMessage message) async {
    final api = source.api;
    void check() {
      if (!source.active) throw ApiException(0, 'This chat is no longer open.');
    }

    // Its pictures and videos (all of an album) are downloaded and sent up again there.
    Future<ChatPicture> resend(ChatPicture sent) async {
      check();
      // A video goes from the file it plays from; else it's in memory like a picture.
      final kept = sent.video && await keptVideoType(api, sent) != null ? await keptToSend(sent.id) : null;
      final bytes = kept != null
          ? null
          : await (sent.video ? api.picture(sent) : Pictures.instance.load(api, sent));
      check();
      if (bytes == null && kept == null) throw ApiException(404, 'That ${sent.video ? 'video' : 'picture'} couldn’t be loaded.');
      // A video keeps the first frame it already has, rather than one made again (which can fail).
      final frame = sent.posterPicture;
      final poster = frame == null ? null : await Pictures.instance.load(api, frame).catchError((Object _) => null);
      final picture = kept != null
          ? OutgoingPicture.file(kept, sent.width, sent.height, poster: poster)
          : OutgoingPicture(
              bytes!,
              sent.video ? videoTypeOf(bytes) ?? 'video/mp4' : pictureType(bytes) ?? 'image/png',
              sent.width,
              sent.height,
              poster: poster,
            );
      return api.uploadPicture(channelId, picture);
    }

    final sent = message.picture;
    final uploaded = sent == null ? null : await resend(sent);
    final more = [
      for (final part in message.more)
        if (part.picture != null) await resend(part.picture!),
    ];
    // A file or voice message is downloaded (and opened, if encrypted) and sent again, as it was.
    final (file, voice) = (message.file, message.voice);
    OutgoingFile? again;
    if (file != null || voice != null) {
      check();
      final bytes = await api.attachment(
        file?.id ?? voice!.id,
        chatId: file?.chatId ?? voice?.chatId,
        enc: file?.enc ?? voice?.enc,
      );
      if (bytes == null) {
        throw ApiException(404, 'That ${file != null ? 'file' : 'voice message'} couldn’t be loaded.');
      }
      again = file != null
          ? OutgoingFile(bytes, file.name, type: file.type)
          : OutgoingFile(bytes, 'voice-message', voice: true, duration: voice!.duration, wave: voice.wave);
    }
    check();
    final (sentFile, sentVoice) = again == null ? (null, null) : await api.uploadFile(channelId, again);
    check();
    await api.sendMessage(
      channelId,
      message.text,
      pictureId: uploaded?.id ?? sentFile?.id ?? sentVoice?.id,
      morePictureIds: uploaded == null ? const [] : [for (final p in more) p.id],
      forwarded: true,
      fallback: again?.fallback,
    );
  }

  Future<void> _delete(ChatMessage message, bool canDeleteForAll) async {
    if (message.failed) {
      if (editing == message) _cancelCompose();
      chat.discard(message);
      return;
    }
    final source = chat;
    final everyoneLabel = message.mine ? 'Delete for everyone' : 'Delete for everyone (owner)';
    final choice = await showAppDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete this message?'),
        content: Text(
          canDeleteForAll && !message.deleted
              ? 'Delete it for everyone in ${chat.isServer ? '#' : ''}${chat.channelName}, or only remove it for you. This can’t be undone.'
              : 'It goes away for you; the others in the channel still see it.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(context, 'me'), child: const Text('Delete for me')),
          if (canDeleteForAll && !message.deleted)
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: danger),
              onPressed: () => Navigator.pop(context, 'everyone'),
              child: Text(everyoneLabel),
            ),
        ],
      ),
    );
    if (choice == null || !_stillHere(source)) return;
    await source.delete(message, forEveryone: choice == 'everyone');
    if (!_stillHere(source)) return;
    if (replyTo?.id == message.id) _cancelCompose();
    if (editing?.id == message.id) _cancelCompose();
  }

  /// The "Seen" row for a message of yours: in a chat of two, when they read it; otherwise how many have.
  _SeenInfo _seenInfo(ChatMessage message) {
    final readers = chat.seenBy(message);
    final people = [for (final r in readers) r.username];
    if (chat.members == 2) {
      if (readers.isEmpty) return const _SeenInfo('Not read yet', []);
      final r = readers.first;
      return _SeenInfo(r.seq == message.seq ? ChannelChat.readAtLabel(r.at) : 'Read', people);
    }
    if (readers.isEmpty) return const _SeenInfo('Not seen yet', []);
    return _SeenInfo('${readers.length} Seen', people, opens: true);
  }

  void _showSeen(ChatMessage message) {
    showModalBottomSheet<void>(
      sheetAnimationStyle: sheetMotion(context),
      context: context,
      isScrollControlled: true,
      builder: (context) => _SeenSheet(message: message, chat: chat, nameOf: _nameOf),
    );
  }

  /// Every reaction on a message: how many of each and who picked them, with a tab per emoji.
  void _showReactions(ChatMessage message) {
    showModalBottomSheet<void>(
      sheetAnimationStyle: sheetMotion(context),
      context: context,
      isScrollControlled: true,
      builder: (context) => _ReactionsSheet(
        message: message,
        chat: chat,
        group: _group,
        nameOf: _nameOf,
        onTakeOff: (emoji) {
          Navigator.pop(context);
          chat.react(message, emoji).catchError((Object e) {
            if (mounted) showError(this.context, e);
          });
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // Back (a phone's button or swipe) with messages highlighted lets them go first, before leaving the chat.
    return PopScope(
      canPop: !_picking,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) _clearLit();
      },
      child: _dropArea(),
    );
  }

  Widget _dropArea() {
    return DropTarget(
      onDragEntered: (_) => setState(() => dropping = true),
      onDragExited: (_) => setState(() => dropping = false),
      onDragDone: _dropped,
      child: Stack(
        children: [
          _OnPage(onPage: (route) => _page = route, onChange: _pageChanged),
          _chat(),
          if (dropping) const Positioned.fill(child: IgnorePointer(child: MotionIn(child: _DropHere()))),
        ],
      ),
    );
  }

  Widget _chat() {
    return ListenableBuilder(
      listenable: chat,
      builder: (context, _) {
        _pruneLit();
        if (_reopenedTurn != chat.reopenedTurn) {
          _reopenedTurn = chat.reopenedTurn;
          _newSeen = false; // the bar about the new messages comes again
        }
        return _chatBody(chat.unread);
      },
    );
  }

  Widget _chatBody(({int count, ChatMessage? first}) unread) {
    // The keyboard, the member list and a call opening above give the conversation another size on every frame. The
    // messages and the message box are made once per build of the chat and kept through that. Only locals: anything
    // that changes in the chat (or the size of the window) runs this again and makes them anew.
    Widget? history;
    Widget historyFor(double width) => _ChatWidth(width: width, child: history ??= _history(unread.first));
    _panelMade = null;
    _ComposerRoom? composerRoom;
    late Widget composer;
    Widget composerFor(_ComposerRoom room) {
      if (composerRoom == room) return composer;
      composerRoom = room;
      return composer = _composerArea(room);
    }

    return Column(
        children: [
          if (widget.showHeader && _comChannel == null)
            Container(
              height: 56,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              decoration: const BoxDecoration(
                border: Border(bottom: BorderSide(color: Colors.black26)),
              ),
              child: Row(
                children: [
                  Expanded(child: _ChannelTitle(chat)),
                  RepaintBoundary(child: _ChatActions(widget.state, chat)),
                ],
              ),
            ),
          if (!chat.isServer && widget.showCall) DmCallPanel(widget.state, chat.channelId, keyboard: _keyboardNow),
          if (!chat.isServer) _SecurityBar(widget.state, chat),
          if (_isComReport && !chat.unavailable)
            ComReportBar(widget.state, chat.channelId, keyboard: _keyboardNow, key: ValueKey('report:${chat.channelId}')),
          if (chat.error != null && chat.loaded)
            Container(
              width: double.infinity,
              color: cardColor,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                children: [
                  Expanded(child: Text(chat.error!, style: const TextStyle(fontSize: 13))),
                  TextButton(onPressed: chat.retryLoading, child: const Text('Retry')),
                ],
              ),
            ),
          // An updates channel, the first time: whether to get a notification for each update.
          if (_updatesChannel?.follow == null && _updatesChannel != null)
            _FollowUpdatesBar(widget.state, _updatesChannel!),
          if (_comChannel != null && !chat.unavailable)
            Expanded(child: ComView(widget.state, widget.state.group!.id, kind: _comChannel!.kind,
                showBack: !widget.showHeader, key: ValueKey(chat.channelId)))
          // A guess-the-rank channel shows its clips as a game (guess_view.dart).
          else if (_isGuess && !chat.unavailable)
            Expanded(child: GuessView(widget.state, chat, key: ValueKey('guess:${chat.channelId}')))
          // A tickets channel shows its tickets instead of messages (tickets_view.dart).
          else if (_isTickets && !chat.unavailable)
            Expanded(child: TicketsView(widget.state, chat, key: ValueKey('tickets:${chat.channelId}')))
          else
            Expanded(child: ContainedLayout(builder: (context, space) {
              // The bar at the top goes by itself when the line is already on screen: a few new messages, or a taller
              // chat (the keyboard went away).
              if (chat.loaded && unread.first != null && !_newSeen) {
                WidgetsBinding.instance.addPostFrameCallback((_) => _checkNewLine());
              }
              return _conversation(space, unread, historyFor, composerFor);
            })),
        ],
      );
  }

  Widget _conversation(
    BoxConstraints space,
    ({int count, ChatMessage? first}) unread,
    Widget Function(double width) historyFor,
    Widget Function(_ComposerRoom room) composerFor,
  ) {
    return Column(
      children: [
            Expanded(
              child: Stack(
                children: [
                  // On a phone, a tap on the chat closes the keyboard (a tap on something that does its own thing,
                  // like a link or a picture, still does just that).
                  if (!chat.loaded && chat.error != null)
                    Center(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.all(16),
                        child: Semantics(
                          liveRegion: true,
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(chat.error!, textAlign: TextAlign.center),
                              if (!chat.unavailable) ...[
                                const SizedBox(height: 8),
                                TextButton.icon(
                                  onPressed: chat.retryLoading,
                                  icon: const Icon(Icons.refresh),
                                  label: const Text('Retry'),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    )
                  else if (!chat.loaded)
                    const ChannelLoading()
                  else
                    historyFor(space.maxWidth),
                  // Keep connection status out of the list layout, so a
                  // brief outage never resizes the viewport or moves messages.
                  // Unread messages when the chat opened: how many, and a way up to the first of them.
                  if (chat.loaded && !_newSeen && unread.count > 0)
                    Positioned(
                      top: 8,
                      left: 12,
                      right: 12,
                      child: Center(
                        child: _NewMessagesBar(
                          text: _newText(unread.count, unread.first),
                          busy: _jumpingToNew,
                          onJump: () => unawaited(_jumpToNew()),
                          onClose: () {
                            _cancelScroll();
                            setState(() => _newSeen = true);
                          },
                        ),
                      ),
                    ),
                  Positioned(
                    right: 16,
                    bottom: 12,
                    child: ValueListenableBuilder<bool>(
                      valueListenable: _showJump,
                      builder: (context, visible, child) => AnimatedSwitcher(
                        duration: Motion.time(context, 200),
                        switchInCurve: _spring,
                        transitionBuilder: _scaleJump,
                        child: visible ? child : null,
                      ),
                      child: FloatingActionButton.small(
                        tooltip: 'Newest messages',
                        backgroundColor: cardColor,
                        foregroundColor: accent,
                        onPressed: _toBottom,
                        child: const Icon(Icons.keyboard_arrow_down),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            if (!chat.unavailable)
              // Keep Send above the keyboard even in landscape. A tall reply or attachment strip can scroll
              // out of the way, without moving the editor when there's room for everything.
              ConstrainedBox(
                constraints: BoxConstraints(maxHeight: space.maxHeight),
                child: SingleChildScrollView(
                  primary: false,
                  reverse: true,
                  child: composerFor(_composerRoom(space)),
                ),
              ),
      ],
    );
  }

  /// The message box, or what takes its place, in [room].
  Widget _composerArea(_ComposerRoom room) {
    // Messages are highlighted: what to do with them, over the message box. The box stays (hidden) and keeps its
    // height, so the messages don't jump under the mouse when the first one is highlighted.
    return Stack(
      alignment: Alignment.bottomCenter,
      children: [
        Visibility(
          visible: !_picking,
          maintainState: true,
          maintainAnimation: true,
          maintainSize: true,
          child: ExcludeFocus(
            excluding: _picking,
            // A message request: accept it before answering (or decline it).
            child: switch (chat.kind == 'dm' ? widget.state.openRequest : null) {
              final request? when request.channelId == chat.channelId => MessageRequestBar(
                widget.state,
                request,
                onAnswered: () => setState(() {}),
              ),
              // A DM with someone you restricted: a line above the composer says so.
              _ when chat.kind == 'dm' && widget.state.openRestricted?.channelId == chat.channelId => Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  RestrictedBar(widget.state, widget.state.openRestricted!),
                  ListenableBuilder(listenable: input, builder: (context, _) => _composer(room)),
                ],
              ),
              // Cursor moves and typing only affect the composer and its suggestions.
              _ => ListenableBuilder(listenable: input, builder: (context, _) => _composer(room)),
            },
          ),
        ),
        if (_picking) ...[
          // Where the box is taller than the bar, the bar's colour fills the rest.
          Positioned.fill(child: ColoredBox(color: panelColor)),
          MotionIn(child: _pickBar()),
        ],
      ],
    );
  }

  TextChannel? get _updatesChannel => chat.isServer
      ? widget.state.group?.channels.where((c) => c.id == chat.channelId && c.kind == 'updates').firstOrNull
      : null;

  TextChannel? get _comChannel => chat.isServer
      ? widget.state.group?.channels.where((c) => c.id == chat.channelId && c.isCom).firstOrNull
      : null;

  bool get _isComReport =>
      chat.isServer && widget.state.group?.channels.any((c) => c.id == chat.channelId && c.isComReport) == true;

  /// These channels have their own view and don't accept message shortcuts.
  bool get _isTickets =>
      chat.isServer &&
      widget.state.group?.channels.any((c) => c.id == chat.channelId && _takesNoMessages(c)) == true;

  // Only animate live arrivals at the bottom. Loading history, scrolling back
  // to a row or replacing a pending send with its receipt must not replay it.
  int? _newestSeq;
  String? _lastPending;

  /// The newest message, when it takes its place bit by bit, and when the last one came in.
  Arrival? _arrival;
  Duration? _arrivedAt;

  /// Whether [m]'s row stays as tall as it is at first: no GIF, card, story or picture of unknown size in it that
  /// changes it once that has loaded.
  bool _staysAsTall(ChatMessage m) =>
      m.storyId == null && m.file?.picture?.width != 0 && !m.text.contains('://') && !isLoneAppLink(m.text, chat.api);

  bool get _isGuess =>
      chat.isServer && widget.state.group?.channels.any((c) => c.id == chat.channelId && c.kind == 'guess') == true;

  Widget _history(ChatMessage? firstUnread) {
    final timeline = _messageList(firstUnread);
    final body = _touchDevice
        ? GestureDetector(behavior: HitTestBehavior.translucent, onTap: () => focus.unfocus(), child: timeline)
        : timeline;
    // Phone routes already slide the whole page with the user's gesture.
    return widget.showHeader ? PanelEntrance(key: ValueKey(chat.channelId), history: true, child: body) : body;
  }

  Widget _messageList(ChatMessage? firstUnread) {
    final messages = chat.messages;
    final previous = _newestSeq;
    final pending = _lastPending;
    final latest = messages.lastOrNull;
    _lastPending = latest != null && latest.pending ? latest.id : null;
    _newestSeq = math.max(previous ?? 0, messages.reversed.where((m) => m.seq > 0).firstOrNull?.seq ?? 0);
    final atBottom =
        !_restoring && scroll.hasClients && scroll.position.pixels <= ReadingScrollController.atBottom;
    // Your newest real message: a notice in your name ("you pinned a message", a call) has no receipt of its own.
    final myNewest = messages.reversed.where((m) => m.mine && !m.deleted && m.kind == null).firstOrNull;
    // Scrolled away and back, a row is made again from this same list: it eases in only the first time.
    var arrived = false;
    // What messages show from around them: names, nicknames and roles, the server's emojis and channels, "yesterday".
    final (state, today) = (widget.state, DateTime.now());
    final group = _group;
    final serverTurn = _server.of(group);
    final kind = group?.channels.where((c) => c.id == chat.channelId).firstOrNull?.kind;
    final around = (
      _outside,
      chat.rowsTurn,
      chat.kind,
      messagesOnly.contains(kind) ? serverTurn : group,
      chat.isServer ? null : state.listedDm(chat.channelId)?.members.map((m) => '${m.id} ${m.username}').join(','),
      state.user,
      state.copsEnabled,
      namesTurn,
      DateTime(today.year, today.month, today.day),
    );
    // A notice ("Welcome sky", a call) is never part of someone's run, so their message after it shows their name.
    bool joined(ChatMessage? a, ChatMessage? b) =>
        a != null &&
        b != null &&
        a.kind == null &&
        b.kind == null &&
        a.userId == b.userId &&
        b.at.difference(a.at) <= chatTimeGap &&
        sameChatDay(a.at, b.at);
    // Someone's message coming in at the end moves the ones above it up as it slides in. Not when more of them came at
    // once or right after each other: those are there straight away.
    if (_arrival != null && _arrival!.rowId != latest?.rowId) {
      _arrival!.finish();
      _arrival = null;
    }
    Arrival? arrival;
    if (previous != null && _newestSeq! > previous) {
      final now = SchedulerBinding.instance.currentFrameTimeStamp;
      final since = now - (_arrivedAt ?? Duration.zero);
      final before = messages.length > 1 ? messages[messages.length - 2] : null;
      if (atBottom &&
          !latest!.mine &&
          latest.kind == null &&
          latest.seq > previous &&
          (before == null || before.seq <= previous) &&
          !identical(latest, firstUnread) &&
          (_arrivedAt == null || since > const Duration(milliseconds: 500)) &&
          _staysAsTall(latest)) {
        // One that joins the run above it takes over the room under that.
        _arrival = arrival = Arrival(latest.rowId, from: joined(before, latest) ? _runEnd : 0);
      }
      _arrivedAt = now;
    }
    Widget buildMessage(int i, Key key) {
      final m = messages[i];
      final prev = i > 0 ? messages[i - 1] : null;
      final next = i < messages.length - 1 ? messages[i + 1] : null;
      final startsRun = !joined(prev, m);
      final endsRun = !joined(m, next);
      if (m.kind != null) {
        // Someone joined or left the server: a line of its own, not a message bubble.
        return _focusable(
          m,
          key,
          m.kind == 'call'
              ? _CallNotice(m, widget.state, chat, key: ValueKey(m.id))
              : m.kind == 'level' && _canManageMessages
              // Whoever can manage messages can delete a level-up line: hold it, or right-click it.
              ? GestureDetector(
                  key: ValueKey(m.id),
                  behavior: HitTestBehavior.opaque,
                  onLongPress: () => _deleteNotice(m),
                  onSecondaryTap: () => _deleteNotice(m),
                  child: _Notice(m, api: chat.api, group: _group, onPerson: _noticePerson, onPins: () => unawaited(_openPinned(m))),
                )
              : _Notice(
                  m,
                  api: chat.api,
                  group: _group,
                  onPerson: _noticePerson,
                  onPins: () => unawaited(_openPinned(m)),
                  // A join line can be answered like a message; with the reply's ping on, it tags whoever joined.
                  onReply: m.kind == 'join' && _canWriteHere && !m.pending ? () => _replyToNotice(m) : null,
                  key: ValueKey(m.id),
                ),
        );
      }
      final arriving = !arrived && atBottom && previous != null && identical(m, latest) &&
          (m.pending ? m.id != pending : !m.mine && m.seq > previous);
      if (arriving) arrived = true;
      final picked = _lit.contains(m.id);
      // Highlighted messages right next to each other share one band, rounded only at its outer corners.
      final pickedAbove = prev != null &&
          prev.kind == null &&
          _lit.contains(prev.id) &&
          !identical(m, firstUnread) &&
          m.at.difference(prev.at) <= chatTimeGap &&
          sameChatDay(prev.at, m.at);
      final pickedBelow = next != null &&
          next.kind == null &&
          _lit.contains(next.id) &&
          !identical(next, firstUnread) &&
          next.at.difference(m.at) <= chatTimeGap &&
          sameChatDay(m.at, next.at);
      final showReceipt = identical(m, myNewest);
      final editable = _editable(m);
      // Everything the row is made from. While it's all the same, the row on screen stays as it is: a message coming
      // in builds itself and the one above it, not every other one too. One still sending is always built again.
      final madeOf = arriving || m.pending || m.failed ? null : (
        around,
        m,
        (m.rowId, startsRun, endsRun, showReceipt, editable),
        (_picking, picked, pickedAbove, pickedBelow),
      );
      if (_rows[m.id] case final on? when madeOf != null && on.mounted) {
        final shown = on.widget as _MessageRow;
        if (shown.madeOf == madeOf) return _focusable(m, key, shown);
      }
      return _focusable(
        m,
        key,
        _MessageRow(
          key: ValueKey(m.rowId),
          madeOf: madeOf,
          message: m,
          chat: chat,
          state: widget.state,
          arriving: arriving,
          arrival: arriving ? arrival : null,
          startsRun: startsRun,
          endsRun: endsRun,
          heldId: heldId,
          rows: _rows,
          picking: _picking,
          picked: picked,
          pickedAbove: pickedAbove,
          pickedBelow: pickedBelow,
          onPick: () => _pick(m),
          showReceipt: showReceipt,
          onHold: _hold,
          onReply: () {
            _reply(m);
            focus.requestFocus();
          },
          onReactions: () => _showReactions(m),
          onReact: (emoji) => _react(m, emoji).catchError((Object e) {
            if (mounted) showError(context, e);
          }),
          onEdit: editable ? () => _startEdit(m) : null,
          onForward: () => _forward(m).catchError((Object e) {
            if (mounted) showError(context, e);
          }),
          onDelete: () => _delete(m, _canDeleteForAll(m)).catchError((Object e) {
            if (mounted) showError(context, e);
          }),
          onReport: () => _report(m).catchError((Object e) {
            if (mounted) showError(context, e);
          }),
        ),
      );
    }

    if (chat.focusId != null && chat.focusTurn != _scrolledTo) {
      final target = chat;
      final focusTurn = _scrolledTo = target.focusTurn;
      final turn = _scrollTurn;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && turn == _scrollTurn && chat == target && target.focusTurn == focusTurn && target.focusId != null) {
          unawaited(_scrollToFocus(target));
        }
      });
    }
    // Dragging the mouse over the messages highlights them (see _dragDown).
    return Listener(
      key: _listBox,
      onPointerSignal: (_) => _cancelScroll(),
      onPointerDown: (event) {
        _cancelScroll();
        _dragDown(event);
      },
      onPointerMove: _dragMove,
      onPointerUp: _dragEnd,
      onPointerCancel: _dragEnd,
      // While the messages scroll, GIFs in them hold still (see noteChatScrolled).
      child: NotificationListener<ScrollNotification>(
        onNotification: (n) {
          if (n.depth != 0) return false;
          if (n is UserScrollNotification || (n is ScrollStartNotification && n.dragDetails != null)) {
            _restoring = false;
          }
          if (n is ScrollUpdateNotification) noteChatScrolled();
          if (n is ScrollEndNotification && !_restoring) {
            // jumpTo can end before the new rows have been laid out.
            final turn = _restoreTurn;
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted && turn == _restoreTurn && scroll.hasClients && !scroll.position.isScrollingNotifier.value) {
                _savePlace(anchor: true);
              }
            });
          }
          return false;
        },
        // The view goes along with the messages when others come in below them, which isn't a scroll.
        child: NotificationListener<ScrollMetricsNotification>(
          onNotification: (n) {
            if (n.depth == 0) _wentAlong(n.metrics.pixels);
            return false;
          },
          child: ChatTimeline(
            key: _timeline,
            controller: scroll,
            messages: messages,
            firstUnread: firstUnread,
            divider: _NewMessagesLine(key: _newLine),
            typing: ValueListenableBuilder<List<String>>(
              valueListenable: chat.typingChanges,
              builder: (_, names, _) => _TypingRow(names, nameOf: _nameOf, arriving: arrival != null),
            ),
            oldest: chat.more || chat.loadingOlder ? _OlderMessages(chat) : _ChannelStart(chat),
            messageBuilder: buildMessage,
            timeBuilder: (at, key) =>
                _TimeLine(at, key: key, arrival: key == ValueKey('time:${arrival?.rowId}') ? arrival : null),
          ),
        ),
      ),
    );
  }

  /// The message picked in a search ([ChannelChat.focusId]): scrolled to once, and lit up while it's focused.
  int? _scrolledTo;
  BuildContext? _focusedRow;
  String? _focusedRowId;

  Widget _focusable(ChatMessage m, Key key, Widget row) => _Focused(
    key: key,
    focused: m.id == chat.focusId,
    onShown: (context) {
      _focusedRow = context;
      _focusedRowId = m.id;
    },
    child: row,
  );

  /// Scrolls up a screen at a time until the focused message has been built (the list only builds what's in or near the
  /// view, and just what's in it while the chat's page slides in: more than a screen could step over the message), then
  /// brings it to the middle.
  /// A row already built (a reply to a message close by) was found in the frame that lit it up: it's scrolled to
  /// straight away, as it isn't built again while scrolling and the search below would run on to the top.
  Future<void> _scrollToFocus(ChannelChat target) async {
    _cancelScroll();
    final id = target.focusId;
    final turn = _scrollTurn;
    final focusTurn = target.focusTurn;
    bool current() => mounted && turn == _scrollTurn && chat == target && target.focusId == id &&
        target.focusTurn == focusTurn && scroll.hasClients;
    final built = _focusedRow;
    if (id != null && _focusedRowId == id && built != null && built.mounted && scroll.hasClients) {
      await Scrollable.ensureVisible(built, alignment: .5, duration: const Duration(milliseconds: 300));
      return;
    }
    _focusedRow = null;
    _focusedRowId = null;
    if (scroll.hasClients) scroll.jumpTo(0);
    for (var i = 0; i < 200 && current(); i++) {
      await WidgetsBinding.instance.endOfFrame;
      if (!current()) return;
      final row = _focusedRow;
      if (row != null && row.mounted && _focusedRowId == id) {
        await Scrollable.ensureVisible(row, alignment: .5, duration: const Duration(milliseconds: 300));
        return;
      }
      final position = scroll.position;
      if (position.pixels >= position.maxScrollExtent) return;
      scroll.jumpTo(math.min(position.pixels + position.viewportDimension, position.maxScrollExtent));
    }
  }

  /// Custom emojis from elsewhere (yours, other servers') picked in this box, by name: the box shows them as :name:,
  /// and they go as <:name:id>.
  final _picked = <String, CustomEmoji>{};

  void _remember(CustomEmoji emoji) {
    if (_group?.emoji(emoji.code)?.id == emoji.id) {
      _picked.remove(emoji.name);
    } else {
      _picked[emoji.name] = emoji;
    }
  }

  /// [picked] as the box shows it: a custom emoji from elsewhere (<:name:id>) as :name: (remembered), anything else as
  /// it is.
  String _named(String picked) {
    final emoji = CustomEmoji.fromToken(picked);
    if (emoji == null) return picked;
    _remember(emoji);
    return emoji.code;
  }

  /// A message's words for the box: its custom emojis from elsewhere as :name:.
  String _namesFor(String text) => text.replaceAllMapped(CustomEmoji.tokenPattern, (m) => _named(m[0]!));

  static final _emojiOrToken = RegExp(r'<:[A-Za-z0-9_]{2,32}:[A-Za-z0-9-]{8,64}>|:([A-Za-z0-9_]{2,32}):');

  /// The box's words as they're sent: each :name: of a custom emoji from elsewhere as <:name:id>: one picked here,
  /// else (when this server has none called that) one of yours or of your servers'.
  String _withTokens(String text) => text.replaceAllMapped(_emojiOrToken, (m) {
    final name = m[1];
    if (name == null) return m[0]!;
    final picked = _picked[name];
    if (picked != null) return picked.token;
    if (_group?.emoji(m[0]!) != null) return m[0]!;
    return widget.state.myEmojis.all.where((e) => e.name == name).firstOrNull?.token ?? m[0]!;
  });

  void _insertEmoji(String picked) {
    if (_savingEdit) return;
    final emoji = _named(picked);
    final value = input.value;
    final at = value.selection.isValid ? value.selection : TextSelection.collapsed(offset: value.text.length);
    final text = value.text.replaceRange(at.start, at.end, emoji);
    input.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: at.start + emoji.length),
    );
    if (editing == null) chat.typingChanged(true);
    // From the panel in the keyboard's place: the keyboard stays away, so more can be picked.
    if (_panel == null) focus.requestFocus();
  }

  /// How tall the panel is, as the keyboard was, when it isn't dragged taller.
  double _compactPanel(double maximum) => math.min(
    maximum,
    _keyboardHeight.clamp(220, math.max(220, MediaQuery.sizeOf(context).height * .55)).toDouble(),
  );

  /// How tall it is at most while its own search box is typed in.
  static const _searchPanel = 230.0;

  double _panelHeight(double maximum) => _panelSearching || _panelExpanded ? maximum : _compactPanel(maximum);

  /// The emojis or GIFs, with a tab for each. [PanelSlot] gives them their height.
  Widget _keyboardPanel(double maximum) {
    final which = editing == null ? _panel! : 'emoji';
    final compact = _compactPanel(maximum);
    final height = _panelHeight(maximum);

    void snap(bool expanded) => setState(() {
      _panelExpanded = expanded;
      _panelDrag.value = null;
    });

    Widget tab(String value, String label, IconData icon) => Padding(
      padding: const EdgeInsets.only(right: 6),
      child: ChoiceChip(
        avatar: Icon(icon, size: 16),
        label: Text(label),
        selected: which == value,
        showCheckmark: false,
        visualDensity: VisualDensity.compact,
        onSelected: (_) => setState(() => _panel = value),
      ),
    );
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onFocusChange: (searching) => setState(() => _panelSearching = searching),
      child: Column(
        children: [
          const Divider(height: 1, color: _theirBorder),
          if (!_panelSearching && maximum > compact)
            Semantics(
              button: true,
              label: _panelExpanded ? 'Collapse picker' : 'Expand picker',
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => snap(!_panelExpanded),
                onVerticalDragUpdate: (details) => _panelDrag.value =
                    ((_panelDrag.value ?? height) - details.delta.dy).clamp(compact, maximum).toDouble(),
                onVerticalDragCancel: () => snap(_panelExpanded),
                onVerticalDragEnd: (details) {
                  final velocity = details.primaryVelocity ?? 0;
                  snap(velocity.abs() > 350
                      ? velocity < 0
                      : (_panelDrag.value ?? height) > (compact + maximum) / 2);
                },
                child: SizedBox(
                  width: double.infinity,
                  height: 28,
                  child: Center(
                    child: Container(
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(color: Theme.of(context).colorScheme.outline, borderRadius: BorderRadius.circular(2)),
                    ),
                  ),
                ),
              ),
            ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              children: [
                tab('emoji', 'Emoji', Icons.sentiment_satisfied_alt_outlined),
                if (editing == null) tab('gif', 'GIFs', Icons.gif_box_outlined),
              ],
            ),
          ),
          Expanded(
            child: MotionIn(
              change: which,
              onMount: false,
              child: which == 'gif'
                  ? GifPanel(
                      key: const ValueKey('gif'),
                      api: chat.api,
                      server: _group,
                      onPick: (url) {
                        setState(() => _panel = null);
                        unawaited(_sendGifUrl(url));
                      },
                    )
                  : EmojiPanel(key: const ValueKey('emoji'), group: _group, onPick: _insertEmoji),
            ),
          ),
        ],
      ),
    );
  }

  Widget _suggestionButton(Object item, {required bool selected, required Widget child}) => Material(
    color: selected ? cardColor : Colors.transparent,
    child: InkWell(
      hoverColor: Colors.transparent,
      onTap: () => _accept(item),
      child: child,
    ),
  );

  Widget _suggestionList() => Container(
    margin: const EdgeInsets.only(bottom: 6),
    constraints: const BoxConstraints(maxWidth: 380),
    padding: const EdgeInsets.symmetric(vertical: 4),
    clipBehavior: Clip.antiAlias,
    decoration: BoxDecoration(
      // Solid even with see-through glass: it sits over messages.
      color: Color.alphaBlend(surfaceColor, const Color(0xFF16181C)),
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: _theirBorder),
      boxShadow: const [BoxShadow(color: Colors.black45, blurRadius: 12, offset: Offset(0, 4))],
    ),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final (i, item) in suggestions.indexed)
          MouseRegion(
            // Rows can move under a stationary mouse as the list grows or shrinks.
            onHover: (event) {
              if (event.delta != Offset.zero && picked != i) setState(() => picked = i);
            },
            child: _suggestionButton(
              item,
              selected: i == picked,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                child: switch (item) {
                  _PingAll all => Row(
                    children: [
                      const SizedBox.square(
                        dimension: 28,
                        child: Center(child: Icon(Icons.campaign_outlined, size: 20, color: mutedText)),
                      ),
                      const SizedBox(width: 10),
                      Text('@${all.name}', style: const TextStyle(fontWeight: FontWeight.w600)),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          all.about,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.end,
                          style: const TextStyle(fontSize: 12, color: mutedText),
                        ),
                      ),
                    ],
                  ),
                  TextChannel channel => Row(
                    children: [
                      SizedBox.square(
                        dimension: 28,
                        child: Center(child: Icon(channelIcon(channel), size: 20, color: mutedText)),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          channel.name,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                      ),
                      if (channel.id == chat.channelId)
                        const Text('here', style: TextStyle(fontSize: 12, color: mutedText)),
                    ],
                  ),
                  _NamedEmoji emoji => Row(
                    children: [
                      SizedBox.square(
                        dimension: 28,
                        child: Center(child: Text(emoji.emoji, style: const TextStyle(fontSize: 22))),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          ':${emoji.name}:',
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                      ),
                    ],
                  ),
                  CustomEmoji emoji => Row(
                    children: [
                      SizedBox.square(dimension: 28, child: Center(child: CustomEmojiImage(emoji, size: 24))),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          emoji.code,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                      ),
                    ],
                  ),
                  _Command command => Row(
                    children: [
                      SizedBox.square(dimension: 28, child: Icon(command.icon, size: 20, color: mutedText)),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text.rich(
                              TextSpan(
                                children: [
                                  TextSpan(
                                    text: '/${command.name} ',
                                    style: const TextStyle(fontWeight: FontWeight.w600),
                                  ),
                                  TextSpan(
                                    text: command.args,
                                    style: const TextStyle(color: mutedText),
                                  ),
                                ],
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                            Text(
                              command.about,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 12, color: mutedText),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  final Role role => Row(
                    children: [
                      SizedBox.square(dimension: 28, child: Center(child: RoleDot.of(role, size: 18))),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: RoleName.of(
                            '@${role.name}',
                            role,
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                        ),
                      ),
                      Builder(
                        builder: (context) {
                          final n = widget.state.group?.members.where((m) => m.roleIds.contains(role.id)).length ?? 0;
                          return Text(
                            n == 1 ? '1 person' : '$n people',
                            style: const TextStyle(fontSize: 12, color: mutedText),
                          );
                        },
                      ),
                    ],
                  ),
                  final User person => Row(
                    children: [
                      Avatar(person.username, size: 28),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: MemberName(
                            person.username,
                            group: chat.isServer ? widget.state.group : null,
                            userId: person.id,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                        ),
                      ),
                      if (chat.typing.contains(person.username))
                        const Text('typing…', style: TextStyle(fontSize: 12, color: mutedText)),
                    ],
                  ),
                  _ => const SizedBox.shrink(),
                },
              ),
            ),
          ),
      ],
    ),
  );

  Widget _attachedStrip() => SizedBox(
    height: 84,
    child: ListView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
      children: [
        for (final (i, picture) in attached.indexed)
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: picture.video
                      ? Container(
                          width: 74,
                          height: 74,
                          color: Colors.black,
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              const Icon(Icons.play_circle_outline, color: Colors.white, size: 28),
                              const SizedBox(height: 2),
                              Text(
                                sizeText(picture.length),
                                style: const TextStyle(color: Colors.white70, fontSize: 11),
                              ),
                            ],
                          ),
                        )
                      : Image(
                          image: smallPicture(context, picture.bytes, 74),
                          width: 74,
                          height: 74,
                          fit: BoxFit.cover,
                        ),
                ),
                Positioned(
                  top: -6,
                  right: -6,
                  child: GestureDetector(
                    onTap: () => setState(() => attached.removeAt(i).discard()),
                    child: Tooltip(
                      message: 'Remove',
                      child: Container(
                        padding: const EdgeInsets.all(3),
                        decoration: BoxDecoration(
                          color: panelColor,
                          shape: BoxShape.circle,
                          border: Border.all(color: _theirBorder),
                        ),
                        child: const Icon(Icons.close, size: 14),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        for (final (i, file) in attachedFiles.indexed)
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: OutgoingFileChip(file, onRemove: () => setState(() => attachedFiles.removeAt(i))),
          ),
        if (preparing)
          Container(
            width: 74,
            height: 74,
            decoration: BoxDecoration(color: surfaceColor, borderRadius: BorderRadius.circular(10)),
            child: const Center(
              child: SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2)),
            ),
          ),
      ],
    ),
  );

  static Widget _scaleJump(Widget child, Animation<double> animation) => ScaleTransition(scale: animation, child: child);

  bool _compact(BuildContext context) => MediaQuery.sizeOf(context).width < 600;

  Widget _sendButton(bool canSend, Duration wait) => AnimatedOpacity(
    opacity: canSend ? 1 : .8,
    duration: Motion.time(context, 150),
    curve: Motion.enter,
    child: SnowLedge(
      radius: 21,
      child: SizedBox(
        height: 42,
        child: FilledButton(
          onPressed: canSend ? _submit : null,
          style: FilledButton.styleFrom(
            backgroundColor: accent,
            foregroundColor: accentInk,
            disabledBackgroundColor: accent,
            disabledForegroundColor: accentInk,
            padding: const EdgeInsets.symmetric(horizontal: 18),
            shape: const StadiumBorder(),
            textStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
          ),
          child: Text(
            editing != null && !editing!.failed
                ? (input.text.trim().isEmpty && editing!.attachmentPreview.isEmpty ? context.l10n.delete : context.l10n.save)
                : (wait > Duration.zero ? _waitLabel(wait) : context.l10n.send),
          ),
        ),
      ),
    ),
  );

  /// The only things the message box takes from the chat's size, so it's made again just when one of them changes.
  /// Anything else it needs from the size has to be added here.
  _ComposerRoom _composerRoom(BoxConstraints space) {
    final lineHeight = MediaQuery.textScalerOf(context).scale(23);
    final keyboard = _keyboardLaid = _keyboardNow.value;
    final underBox = space.maxHeight - lineHeight - 48;
    return (
      // Narrow chat panes and phones put their emoji and GIF buttons in the + menu.
      compact: _compact(context) || space.maxWidth < 430,
      lines: ((space.maxHeight * .55 - 24) / lineHeight).floor().clamp(1, 6),
      // The composer scrolls in landscape. Use its bounded viewport, not
      // the scroll view's unbounded child constraints. While the panel is searched in it is short and over the
      // keyboard; else it takes the keyboard's place, so the room is the same wherever the keyboard is on its way
      // (rounded, as the two don't add up to the last digit in every frame).
      panel: _panel == null
          ? null
          : math.max(
              0.0,
              _panelSearching
                  ? math.min(_searchPanel, underBox)
                  : ((underBox + (_onKeyboard ? keyboard : 0)) * 10).roundToDouble() / 10,
            ),
    );
  }

  Widget _composer(_ComposerRoom room) {
    final (:compact, :lines, :panel) = room;
    // On a cold start the saved draft may be ready before the messages have arrived.
    final waiting = _waitingForReply;
    if (waiting != null && chat.loaded && !_lookingUpReply && _replyProblem == null) {
      final target = chat;
      final turn = _replyTurn;
      _lookingUpReply = true;
      WidgetsBinding.instance.addPostFrameCallback((_) => _recoverReply(target, waiting, turn));
    }
    final original = replyTo;
    if (original != null) {
      replyTo = _currentReply(original);
      if (replyTo == null) {
        _waitingForReply = original.id;
        _waitingSeq = original.seq;
        _replyProblem = 'Original message unavailable';
      }
    }
    // A channel only some roles can write in: no message box, just why.
    final here = _group?.channels.where((c) => c.id == chat.channelId).firstOrNull;
    // Joined while the server has onboarding and haven't gone through it: a button to finish joining.
    final onboardingGroup = _group;
    if (here != null && !here.canSend && onboardingGroup != null && onboardingGroup.onboardingPending && onboardingGroup.hasOnboarding) {
      final group = onboardingGroup;
      return Container(
        color: panelColor,
        width: double.infinity,
        child: BottomBarSafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
            child: Row(
              children: [
                const Icon(Icons.how_to_reg_outlined, size: 18, color: mutedText),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Read ${group.name}’s welcome and rules to start writing.',
                    style: const TextStyle(color: mutedText),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: () => showOnboarding(context, AppScope.of(context), _group ?? group),
                  child: const Text('Finish joining'),
                ),
              ],
            ),
          ),
        ),
      );
    }
    if (here != null && !here.canSend) {
      return Container(
        color: panelColor,
        width: double.infinity,
        child: BottomBarSafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 18),
            child: Row(
              children: [
                const Icon(Icons.lock_outline, size: 18, color: mutedText),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(switch (here.kind) {
                    'announcement' => 'Only people who can manage messages post in #${here.name}.',
                    'rules' => 'Only people who can manage channels write in #${here.name}.',
                    'audit' => 'The audit log fills itself with what moderators do. Nobody can write in it.',
                    _ => 'You can’t send messages in #${here.name}.',
                  }, style: const TextStyle(color: mutedText)),
                ),
              ],
            ),
          ),
        ),
      );
    }
    final banner = _waitingForReply != null
        ? (icon: Icons.reply, title: _replyProblem ?? 'Restoring reply…',
            text: _replyProblem == null ? 'Waiting for messages' : 'Retry or cancel the reply')
        : editing != null
        ? (
            icon: Icons.edit_outlined,
            title: editing!.failed ? 'Editing unsent message' : 'Editing message',
            text: editing!.text,
          )
        : replyTo != null
        ? (
            icon: Icons.reply,
            title: 'Replying to ${replyTo!.mine ? 'yourself' : _nameOf(replyTo!.username)}',
            text: replyTo!.text.isEmpty ? replyTo!.attachmentPreview : replyTo!.text,
          )
        : null;
    final wait = editing == null ? _slowWait() : Duration.zero;
    final canSend = !_savingEdit &&
        _waitingForReply == null &&
        (editing != null || !preparing) &&
        wait == Duration.zero &&
        // Clearing a sent message deletes it. A blocked send still needs text or an attachment.
        (input.text.trim().isNotEmpty ||
            (editing == null ? attached.isNotEmpty || attachedFiles.isNotEmpty : !editing!.failed || editing!.attachmentPreview.isNotEmpty));
    // With nothing to send yet, the send button is the mic. On a phone it stays while you hold it to record; on a
    // computer the recording bar has its own Send button.
    final recording = recorder.recording;
    final mic = editing == null && !preparing && _waitingForReply == null && wait == Duration.zero &&
        (recording ? _touchDevice : !canSend);
    return Container(
      color: panelColor,
      child: BottomBarSafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            MotionSize(
              alignment: Alignment.bottomCenter,
              child: editing == null && (attached.isNotEmpty || attachedFiles.isNotEmpty || preparing) ? _attachedStrip() : null,
            ),
            MotionSize(
              milliseconds: 160,
              alignment: Alignment.center,
              child: banner == null
                  ? const SizedBox(width: double.infinity)
                  : Container(
                      padding: const EdgeInsets.fromLTRB(16, 8, 4, 0),
                      child: Row(
                        children: [
                          Icon(banner.icon, size: 18, color: accent),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  banner.title,
                                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: accent),
                                ),
                                Text.rich(
                                  TextSpan(children: withCustomEmojis(banner.text, _group, 16)),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 13, color: mutedText),
                                ),
                              ],
                            ),
                          ),
                          // In a server, the @ says whether the reply pings the person it answers (tap to change).
                          if (editing == null && replyTo != null && chat.isServer && !replyTo!.mine)
                            Tooltip(
                              message: _replyPing
                                  ? 'Pings ${_nameOf(replyTo!.username)}. Tap to not ping'
                                  : 'Doesn’t ping ${_nameOf(replyTo!.username)}. Tap to ping',
                              child: TextButton.icon(
                                style: TextButton.styleFrom(
                                  visualDensity: VisualDensity.compact,
                                  foregroundColor: _replyPing ? accent : mutedText,
                                ),
                                icon: const Icon(Icons.alternate_email, size: 16),
                                label: Text(_replyPing ? 'ON' : 'OFF', style: const TextStyle(fontWeight: FontWeight.w700)),
                                onPressed: () {
                                  setState(() => _replyPingChoice = (id: replyTo!.id, ping: !_replyPing));
                                  _keepDraft(chat);
                                },
                              ),
                            ),
                          if (_replyProblem != null)
                            IconButton(
                              tooltip: 'Retry restoring reply',
                              onPressed: () {
                                setState(() => _replyProblem = null);
                                _focusSoon();
                              },
                              icon: const Icon(Icons.refresh, size: 18),
                            ),
                          IconButton(
                            tooltip: 'Cancel',
                            visualDensity: VisualDensity.compact,
                            icon: const Icon(Icons.close, size: 18),
                            onPressed: _savingEdit ? null : _cancelCompose,
                          ),
                        ],
                      ),
                    ),
            ),
            if (chat.slowMode > 0 && editing == null) _slowModeLine(wait),
            if (chat.linksOnly) _linksOnlyLine(),
            // Mentions, emojis and commands being typed: a small box floating right above this row, lined up with
            // the message box (past the + button, and the GIF button on a computer), so the chat itself doesn't move.
            LayoutBuilder(
              builder: (context, row) => OverlayPortal(
                controller: _suggestShown,
                overlayChildBuilder: (_) {
                  if (suggestions.isEmpty) return const SizedBox.shrink();
                  final left = compact ? 62.0 : 112.0;
                  return Align(
                    alignment: Alignment.topLeft,
                    child: CompositedTransformFollower(
                      link: _typingRow,
                      showWhenUnlinked: false,
                      targetAnchor: Alignment.topLeft,
                      followerAnchor: Alignment.bottomLeft,
                      offset: Offset(left, 0),
                      child: SizedBox(
                        width: math.max(0, row.maxWidth - left - 12),
                        child: Align(
                          alignment: Alignment.bottomLeft,
                          child: ListenableBuilder(listenable: chat.typingChanges, builder: (_, _) => MotionIn(child: _suggestionList())),
                        ),
                      ),
                    ),
                  );
                },
                child: CompositedTransformTarget(
                  link: _typingRow,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        if (recording)
                          Expanded(
                            child: VoiceRecordingBar(
                              recorder: recorder,
                              onCancel: () => unawaited(_cancelRecording()),
                              onSend: () => unawaited(_sendRecording()),
                            ),
                          ),
                        if (!recording) ...[
                          Builder(
                            builder: (button) => _RoundButton(
                              icon: Icons.add,
                              tooltip: compact
                                  ? 'Pictures, files, emojis and GIFs'
                                  : chat.isServer
                                  ? context.l10n.attachPoll
                                  : context.l10n.attach,
                              onPressed: (editing == null || compact) && !preparing && !_savingEdit
                                  ? () => unawaited(_attachMenu(button, compact: compact))
                                  : null,
                            ),
                          ),
                          const SizedBox(width: 8),
                          // On a phone, the emojis and GIFs are in the + menu, to leave room for typing.
                          if (!compact) ...[
                            _RoundButton(icon: Icons.gif_box_outlined, tooltip: 'GIFs', onPressed: editing == null ? _sendGif : null),
                            const SizedBox(width: 8),
                          ],
                          Expanded(
                            child: SnowLedge(
                              radius: 22,
                              child: Semantics(
                                container: true,
                                child: TextField(
                                controller: input,
                                readOnly: _savingEdit,
                                focusNode: focus,
                                minLines: 1,
                                maxLines: lines,
                                maxLength: 2000,
                                buildCounter: (_, {required currentLength, required isFocused, maxLength}) => null,
                                textCapitalization: TextCapitalization.sentences,
                                keyboardType: TextInputType.multiline,
                                contentInsertionConfiguration: ContentInsertionConfiguration(
                                  allowedMimeTypes: const ['image/png', 'image/jpeg', 'image/gif', 'image/webp'],
                                  onContentInserted: _keyboardInserted,
                                ),
                                // A command isn't a message: nobody sees you "typing" it.
                                onChanged: (value) => chat.typingChanged(
                                  editing == null && value.trim().isNotEmpty && !(value.startsWith('/') && _myCommands.isNotEmpty),
                                ),
                                decoration: InputDecoration(
                                  isDense: true,
                                  // There's only a hint. A label still made its way up, unseen, each time the empty box
                                  // got or lost the keys: just as a dialog opens or closes, laying the box out each frame.
                                  floatingLabelBehavior: FloatingLabelBehavior.never,
                                  hintMaxLines: 1,
                                  hintText:
                                      _mutedHint ??
                                      context.l10n.messageTo('${switch (chat.kind) {
                                        'dm' => '@',
                                        'group' => '',
                                        _ => '#',
                                      }}${chat.channelName}'),
                                  filled: true,
                                  fillColor: surfaceColor,
                                  contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                                  enabledBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(22),
                                    borderSide: const BorderSide(color: _theirBorder),
                                  ),
                                  focusedBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(22),
                                    borderSide: BorderSide(color: accent),
                                  ),
                                ),
                                ),
                              ),
                            ),
                          ),
                        ],
                        // Reserve the final width immediately so typing never shifts the field.
                        // Keep the mic mounted through the transition into recording.
                        MotionIn(
                          key: const ValueKey('composerActions'),
                          change: mic,
                          onMount: false,
                          rise: 0,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (!recording && (!compact || input.text.isEmpty || _panel != null)) ...[
                                const SizedBox(width: 8),
                                if (_touchDevice)
                                  _RoundButton(
                                    icon: _panel == null ? Icons.sentiment_satisfied_alt_outlined : Icons.keyboard_outlined,
                                    tooltip: _panel == null ? context.l10n.emojiGif : context.l10n.keyboard,
                                    onPressed: _panel == null ? () => _openPanel('emoji') : _backToKeyboard,
                                  )
                                else
                                  _EmojiButton(onPick: _insertEmoji, group: _group),
                              ],
                              const SizedBox(width: 8),
                              if (mic)
                                MicButton(
                                  key: const ValueKey('mic'),
                                  recorder: recorder,
                                  onStart: _startRecording,
                                  onSend: () => unawaited(_sendRecording()),
                                  onCancel: () => unawaited(_cancelRecording()),
                                )
                              else if (!recording)
                                _sendButton(canSend, wait),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            ValueListenableBuilder<double?>(
              valueListenable: _panelDrag,
              builder: (context, drag, child) => PanelSlot(
                keyboard: _keyboardNow,
                onKeyboard: _onKeyboard,
                keyboardHeight: _keyboardHeight,
                height: child == null || panel == null
                    ? 0
                    : _panelSearching
                    ? _panelHeight(panel)
                    : drag?.clamp(_compactPanel(panel), panel).toDouble() ?? _panelHeight(panel),
                atOnce: drag != null || _panelSearching && panel != null && panel < _searchPanel,
                searching: _panelSearching,
                typing: focus.hasFocus,
                onBack: () => setState(() => _panel = null),
                child: child,
              ),
              // Kept while only the box's own room changes (its lines, on a phone lying down).
              child: _panel != null && panel != null && !recording
                  ? (_panelMade?.maximum == panel ? _panelMade : _panelMade = (maximum: panel, panel: _keyboardPanel(panel)))!.panel
                  : null,
            ),
          ],
        ),
      ),
    );
  }
}

String _two(int n) => n.toString().padLeft(2, '0');
String _clock(DateTime t) => '${_two(t.hour)}:${_two(t.minute)}';
const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

String _when(DateTime t) {
  final now = DateTime.now();
  if (sameChatDay(t, now)) return 'Today ${_clock(t)}';
  if (ChannelChat.wasYesterday(t, now)) return 'Yesterday ${_clock(t)}';
  if (now.difference(t).inDays < 6) return '${_weekdays[t.weekday - 1]} ${_clock(t)}';
  return '${t.day} ${_months[t.month - 1]}${t.year == now.year ? '' : ' ${t.year}'}, ${_clock(t)}';
}

/// "today at 14:32", "yesterday at 9:05", "Tue 8 Dec at 14:32", "8 Dec 2025 at 14:32": when a held message was sent.
String _sentWhen(DateTime t) {
  final now = DateTime.now();
  if (sameChatDay(t, now)) return 'today at ${_clock(t)}';
  if (ChannelChat.wasYesterday(t, now)) return 'yesterday at ${_clock(t)}';
  final day = '${t.day} ${_months[t.month - 1]}';
  if (t.year != now.year) return '$day ${t.year} at ${_clock(t)}';
  return '${_weekdays[t.weekday - 1]} $day at ${_clock(t)}';
}

/// "edited at 12:44" under an edited message (with the day when it wasn't today).
String _edited(DateTime t) {
  final now = DateTime.now();
  if (sameChatDay(t, now)) return 'edited at ${_clock(t)}';
  if (ChannelChat.wasYesterday(t, now)) return 'edited yesterday at ${_clock(t)}';
  return 'edited ${_when(t)}';
}

/// A message picked in a search: lit up for a moment, and tells the chat where it is so it can scroll to it.
class _Focused extends StatelessWidget {
  const _Focused({super.key, required this.focused, required this.onShown, required this.child});
  final bool focused;
  final void Function(BuildContext) onShown;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (focused) onShown(context);
    return RowBand(
      duration: Motion.time(context, 400),
      decoration: BoxDecoration(color: focused ? accent.withValues(alpha: .18) : Colors.transparent),
      child: child,
    );
  }
}

/// The time, centred between messages, where there was a long gap (as in iMessage).
class _TimeLine extends StatefulWidget {
  const _TimeLine(this.at, {super.key, this.arrival});
  final DateTime at;

  /// The message under it only just came in: they slide in together.
  final Arrival? arrival;

  @override
  State<_TimeLine> createState() => _TimeLineState();
}

class _TimeLineState extends State<_TimeLine> {
  late final _arrival = widget.arrival;

  @override
  Widget build(BuildContext context) {
    final line = Padding(
      padding: const EdgeInsets.only(top: 14, bottom: 6),
      child: Center(
        child: Text(
          _when(widget.at),
          style: const TextStyle(fontSize: 12, color: mutedText, fontWeight: FontWeight.w600),
        ),
      ),
    );
    return switch (_arrival) {
      final arrival? => ArrivingRow(arrival, time: true, child: line),
      _ => line,
    };
  }
}

/// Above the first message you hadn't read when the chat opened; stays while it's open, even once marked read.
class _NewMessagesLine extends StatelessWidget {
  const _NewMessagesLine({super.key});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
    child: Row(
      children: [
        Expanded(child: Container(height: 1, color: danger.withValues(alpha: .7))),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Text(context.l10n.newMessages, style: const TextStyle(fontSize: 12, color: danger, fontWeight: FontWeight.w700)),
        ),
        Expanded(child: Container(height: 1, color: danger.withValues(alpha: .7))),
      ],
    ),
  );
}

/// Floats at the top of a chat opened with unread messages: how many, since when, and Jump up to the first one.
class _NewMessagesBar extends StatelessWidget {
  const _NewMessagesBar({required this.text, required this.busy, required this.onJump, required this.onClose});
  final String text;
  final bool busy;
  final VoidCallback onJump;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) => Material(
    color: cardColor,
    elevation: 4,
    shape: StadiumBorder(side: BorderSide(color: danger.withValues(alpha: .6))),
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      onTap: busy ? null : onJump,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 4, 4, 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Text(text, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13.5)),
            ),
            const SizedBox(width: 10),
            if (busy)
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 12),
                child: SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
              )
            else
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('Jump', style: TextStyle(color: accent, fontWeight: FontWeight.w600, fontSize: 13.5)),
                  Icon(Icons.keyboard_arrow_up, size: 18, color: accent),
                ],
              ),
            IconButton(
              tooltip: 'Close',
              visualDensity: VisualDensity.compact,
              iconSize: 16,
              onPressed: onClose,
              icon: const Icon(Icons.close),
            ),
          ],
        ),
      ),
    ),
  );
}

/// At the top of an updates channel until answered: a notification for each new update, or not. Changed later in the
/// server's menu.
class _FollowUpdatesBar extends StatelessWidget {
  const _FollowUpdatesBar(this.state, this.channel);
  final AppState state;
  final TextChannel channel;

  Future<void> _choose(BuildContext context, bool follow) async {
    try {
      await state.api.followUpdates(channel.id, follow);
      await state.reloadGroup(quiet: true);
      if (context.mounted) {
        showMessage(
          context,
          follow
              ? 'You\'ll get a notification for each new update. Change it in the server\'s menu.'
              : 'No notifications for updates. Turn them on in the server\'s menu.',
        );
      }
    } catch (e) {
      if (context.mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    color: accent.withValues(alpha: .14),
    padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
    child: Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 8,
      runSpacing: 4,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.notifications_active_outlined, size: 18, color: accent),
            const SizedBox(width: 8),
            // Flexible: on a narrow phone the question wraps instead of running off the screen.
            const Flexible(
              child: Text('Want a notification each time there\'s a new update?', style: TextStyle(fontSize: 13.5)),
            ),
          ],
        ),
        TextButton(onPressed: () => _choose(context, false), child: const Text('No thanks')),
        FilledButton(onPressed: () => _choose(context, true), child: const Text('Yes, notify me')),
      ],
    ),
  );
}

/// Destinova's update notes, posted by the server in an updates channel: the first line is the title ("Destinova
/// 0.1.215"), then "## " headings and "- " points. The "Fixed" section is folded into a button ("Bug fixes (12)")
/// that shows the list when pressed, so a long list of fixes doesn't fill the channel.
class _UpdatePost extends StatefulWidget {
  const _UpdatePost(this.message);
  final ChatMessage message;

  @override
  State<_UpdatePost> createState() => _UpdatePostState();
}

/// How an update post's text is read (for tests).
@visibleForTesting
List<({String kind, String text, List<String> details})> updatePostParts(String text) =>
    _UpdatePostState.read(text.split('\n'));

class _UpdatePostState extends State<_UpdatePost> {
  // Which points are pulled down (by their place in the post).
  final _open = <int>{};

  static final _heading = RegExp(r'^#+\s*');
  static final _point = RegExp(r'^[-*] ');
  static final _indented = RegExp(r'^\s+\S');
  static final _detailStart = RegExp(r'^\s+(?:[-*] )?');

  /// Added in green, To test in amber, the rest (Fixed, Removed) in the accent colour.
  static Color _headingColor(String heading) {
    final h = heading.trim().toLowerCase();
    if (h.startsWith('add') || h.startsWith('new')) return const Color(0xFF7EE0A1);
    if (h.contains('test')) return const Color(0xFFFFD27A);
    return accent;
  }

  /// The post's lines after its title: headings, main points with the extra information written under them
  /// (indented lines in the notes), and anything else as it is.
  @visibleForTesting
  static List<({String kind, String text, List<String> details})> read(List<String> lines) {
    final out = <({String kind, String text, List<String> details})>[];
    for (final line in lines.skip(1)) {
      if (line.startsWith('#')) {
        out.add((kind: 'heading', text: line.replaceFirst(_heading, ''), details: const []));
      } else if (_point.hasMatch(line)) {
        out.add((kind: 'point', text: line.replaceFirst(_point, ''), details: <String>[]));
      } else if (_indented.hasMatch(line) && out.isNotEmpty && out.last.kind == 'point') {
        out.last.details.add(line.replaceFirst(_detailStart, ''));
      } else {
        out.add((kind: line.trim().isEmpty ? 'gap' : 'text', text: line, details: const []));
      }
    }
    return out;
  }

  Widget _pointRow(int index, String text, List<String> details) {
    final open = _open.contains(index);
    final row = Padding(
      padding: const EdgeInsets.only(left: 6, top: 3, bottom: 1),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('•  ', style: TextStyle(color: mutedText)),
          Expanded(child: Text(text)),
          if (details.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(left: 6),
              child: AnimatedRotation(
                turns: open ? .5 : 0,
                duration: const Duration(milliseconds: 180),
                child: Icon(Icons.expand_more_rounded, size: 20, color: open ? accent : mutedText),
              ),
            ),
        ],
      ),
    );
    if (details.isEmpty) return row;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          button: true,
          expanded: open,
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => setState(() => open ? _open.remove(index) : _open.add(index)),
              child: row,
            ),
          ),
        ),
        MotionSize(
          alignment: Alignment.topLeft,
          child: !open
              ? null
              : Padding(
                  padding: const EdgeInsets.only(left: 22, right: 26, bottom: 6),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (final detail in details)
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Text(detail, style: const TextStyle(fontSize: 13, color: mutedText)),
                        ),
                    ],
                  ),
                ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final lines = widget.message.text.split('\n');
    final at = widget.message.at;
    final parts = read(lines);
    final withMore = [
      for (var i = 0; i < parts.length; i++)
        if (parts[i].details.isNotEmpty) i,
    ];
    final allOpen = withMore.isNotEmpty && withMore.every(_open.contains);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Align(
        alignment: Alignment.centerLeft,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
            decoration: BoxDecoration(
              color: cardColor,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: accent.withValues(alpha: .45)),
            ),
            child: SelectionArea(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Icons.new_releases_outlined, color: accent, size: 22),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(lines.first, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                      ),
                      Text('${at.day}/${at.month}/${at.year}', style: const TextStyle(fontSize: 11, color: mutedText)),
                    ],
                  ),
                  for (var i = 0; i < parts.length; i++)
                    switch (parts[i].kind) {
                      'heading' => Padding(
                        padding: const EdgeInsets.only(top: 8, bottom: 2),
                        child: Text(
                          parts[i].text,
                          style: TextStyle(fontWeight: FontWeight.w700, color: _headingColor(parts[i].text)),
                        ),
                      ),
                      'point' => _pointRow(i, parts[i].text, parts[i].details),
                      'gap' => const SizedBox(height: 6),
                      _ => Padding(padding: const EdgeInsets.only(top: 2), child: Text(parts[i].text)),
                    },
                  if (withMore.isNotEmpty)
                    Align(
                      alignment: Alignment.centerRight,
                      child: TextButton(
                        onPressed: () => setState(() => allOpen ? _open.clear() : _open.addAll(withMore)),
                        style: TextButton.styleFrom(foregroundColor: accent, visualDensity: VisualDensity.compact),
                        child: Text(allOpen ? 'Hide all details' : 'Show all details'),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A server's notice that someone joined (green arrow in), left (grey arrow out), was muted (red) or pinned or
/// unpinned a message (pushpin), or a line of the audit log.
class _Notice extends StatelessWidget {
  const _Notice(this.message, {required this.api, this.group, this.onPerson, this.onPins, this.onReply, super.key});
  final ChatMessage message;
  final Api api;

  /// Replies to the line (only join lines): a small reply button after its time.
  final VoidCallback? onReply;

  /// Goes to the message the pin line is about (or opens the pinned messages): "pinned" in a pin line can be tapped.
  final VoidCallback? onPins;

  /// Opens the card of whoever the line is about: their name in it can be tapped.
  final void Function(ChatMessage message)? onPerson;

  /// The server it's in, for the nicknames people go by there.
  final Group? group;

  @override
  Widget build(BuildContext context) {
    if (message.kind == 'audit') return _AuditLine(message, api: api, group: group, onPerson: onPerson);
    if (message.kind == 'update') return _UpdatePost(message);
    if (message.kind == 'level') return _LevelUpNotice(message);
    final joined = message.kind == 'join';
    final muted = message.kind == 'mute';
    final pinned = message.kind == 'pin';
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            muted
                ? Icons.volume_off_rounded
                : pinned
                ? Icons.push_pin_rounded
                : (joined ? Icons.login_rounded : Icons.logout_rounded),
            size: 18,
            color: muted ? Colors.redAccent : (pinned ? Colors.amber : (joined ? speakingGreen : mutedText)),
          ),
          const SizedBox(width: 8),
          Flexible(
            child: _text(TextStyle(color: joined || pinned ? Colors.white : mutedText, fontWeight: FontWeight.w600)),
          ),
          const SizedBox(width: 8),
          Text(
            TimeOfDay.fromDateTime(message.at).format(context),
            style: const TextStyle(fontSize: 11, color: mutedText),
          ),
          if (onReply != null) ...[
            const SizedBox(width: 4),
            IconButton(
              tooltip: context.l10n.reply,
              onPressed: onReply,
              icon: const Icon(Icons.reply_rounded, size: 18),
              color: mutedText,
              visualDensity: VisualDensity.compact,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
            ),
          ],
        ],
      ),
    );
  }

  /// The line, with the person's name in it tappable (opens their card). If the name isn't in it (the server's own
  /// words), the whole line opens it.
  Widget _text(TextStyle style) {
    final text = message.text;
    final open = onPerson == null || message.userId.isEmpty ? null : () => onPerson!(message);
    final pinWord = text.contains('unpinned') ? 'unpinned' : 'pinned';
    final pinsAt = message.kind == 'pin' && onPins != null ? text.indexOf(pinWord) : -1;
    if (open == null && pinsAt < 0) return Text(text, textAlign: TextAlign.center, style: style);
    final names = {group?.nameOf(message.username), shownName(message.username), message.username}
        .whereType<String>()
        .where((n) => n.isNotEmpty);
    var at = -1;
    var name = '';
    for (final n in names) {
      at = text.indexOf(n);
      if (at >= 0) {
        name = n;
        break;
      }
    }
    if (open == null) at = -1;
    if (at < 0 && pinsAt < 0) {
      return MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(onTap: open, child: Text(text, textAlign: TextAlign.center, style: style)),
      );
    }
    // The tappable parts, in order: the person's name (their card) and, in a pin line, "pinned" (the pinned messages).
    final parts = <(int, int, VoidCallback, TextStyle)>[
      // (the name in the font they picked for it)
      if (at >= 0) (at, at + name.length, open!, nameStyleOf(message.username, style.copyWith(fontWeight: FontWeight.w800))!),
      if (pinsAt >= 0 && (at < 0 || pinsAt >= at + name.length || pinsAt + pinWord.length <= at))
        (pinsAt, pinsAt + pinWord.length, onPins!, style.copyWith(fontWeight: FontWeight.w800, decoration: TextDecoration.underline)),
    ]..sort((a, b) => a.$1.compareTo(b.$1));
    final spans = <InlineSpan>[];
    var from = 0;
    for (final (start, end, onTap, partStyle) in parts) {
      spans.add(TextSpan(text: text.substring(from, start)));
      spans.add(
        WidgetSpan(
          alignment: PlaceholderAlignment.baseline,
          baseline: TextBaseline.alphabetic,
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onTap,
              child: Text(text.substring(start, end), style: partStyle),
            ),
          ),
        ),
      );
      from = end;
    }
    spans.add(TextSpan(text: text.substring(from)));
    return Text.rich(TextSpan(style: style, children: spans), textAlign: TextAlign.center);
  }
}

/// Someone reached a new level (when the server has levels on).
class _LevelUpNotice extends StatelessWidget {
  const _LevelUpNotice(this.message);
  final ChatMessage message;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
    child: Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Icon(Icons.military_tech, size: 20, color: accent),
        const SizedBox(width: 8),
        Flexible(
          child: Text(
            message.text,
            textAlign: TextAlign.center,
            style: TextStyle(color: accent, fontWeight: FontWeight.w700),
          ),
        ),
        const SizedBox(width: 8),
        Text(
          TimeOfDay.fromDateTime(message.at).format(context),
          style: const TextStyle(fontSize: 11, color: mutedText),
        ),
      ],
    ),
  );
}

/// A line of a server's audit log: who did what, and when.
class _AuditLine extends StatelessWidget {
  const _AuditLine(this.message, {required this.api, this.group, this.onPerson});
  final ChatMessage message;
  final Api api;
  final Group? group;

  /// Opens the card of whoever did it: their name can be tapped.
  final void Function(ChatMessage message)? onPerson;

  InlineSpan _name() {
    final text = group?.nameOf(message.username) ?? shownName(message.username);
    final style = nameStyleOf(message.username, const TextStyle(fontWeight: FontWeight.w700, color: Colors.white));
    final open = onPerson == null || message.userId.isEmpty ? null : () => onPerson!(message);
    if (open == null) return TextSpan(text: text, style: style);
    return WidgetSpan(
      alignment: PlaceholderAlignment.baseline,
      baseline: TextBaseline.alphabetic,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(onTap: open, child: Text(text, style: style)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final at = message.at;
    final now = DateTime.now();
    final today = at.year == now.year && at.month == now.month && at.day == now.day;
    final time = TimeOfDay.fromDateTime(at).format(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.shield_outlined, size: 18, color: accent),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text.rich(
                  TextSpan(
                    children: [
                      _name(),
                      TextSpan(text: ' ${message.text}'),
                    ],
                  ),
                  style: const TextStyle(color: Colors.white70),
                ),
                // A deleted message's picture, kept here for moderators.
                if (message.picture != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 240, maxHeight: 240),
                      child: _PictureView(message, api: api),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          Text(
            today ? time : '${at.day}/${at.month}/${at.year} $time',
            style: const TextStyle(fontSize: 11, color: mutedText),
          ),
        ],
      ),
    );
  }
}

/// A call in a DM or group chat: who started it and when, then how long it lasted (or that nobody answered). While
/// it's still going, a Join button.
class _CallNotice extends StatelessWidget {
  const _CallNotice(this.message, this.state, this.chat, {super.key});
  final ChatMessage message;
  final AppState state;
  final ChannelChat chat;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([state, state.voice]),
    builder: (context, _) {
      final going = message.text == 'started a call';
      final missed = message.text.contains('nobody answered');
      final dm = state.listedDm(chat.channelId);
      // Only the newest call line can be the one still going.
      final newest = identical(chat.messages.lastWhere((m) => m.kind == 'call', orElse: () => message), message);
      final canJoin = going && newest && dm != null && dm.inCall.isNotEmpty && !state.inCallOf(dm);
      final (icon, color) = missed
          ? (Icons.phone_missed_rounded, danger)
          : going && newest
          ? (Icons.phone_in_talk_rounded, speakingGreen)
          : (Icons.call_end_rounded, mutedText);
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 18, color: color),
            const SizedBox(width: 8),
            Flexible(
              child: Text.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text: message.mine ? 'You' : shownName(message.username),
                      style: nameStyleOf(message.username, const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
                    ),
                    TextSpan(text: ' ${message.text}'),
                  ],
                ),
                textAlign: TextAlign.center,
                style: const TextStyle(color: mutedText, fontWeight: FontWeight.w600),
              ),
            ),
            const SizedBox(width: 8),
            Text(
              TimeOfDay.fromDateTime(message.at).format(context),
              style: const TextStyle(fontSize: 11, color: mutedText),
            ),
            if (canJoin) ...[
              const SizedBox(width: 8),
              TextButton.icon(
                style: TextButton.styleFrom(foregroundColor: speakingGreen, visualDensity: VisualDensity.compact),
                onPressed: () => state.callDm(dm),
                icon: const Icon(Icons.call, size: 16),
                label: const Text('Join'),
              ),
            ],
          ],
        ),
      );
    },
  );
}

/// At the very top: what this conversation is.
/// The top of a chat with older messages to load. Once it's in view they're loaded, without waiting for a scroll (a
/// short page may not fill the window, so there's nothing to scroll). The spinner only shows while they load: a
/// spinner left turning redraws the window all the time, which costs CPU.
class _OlderMessages extends StatelessWidget {
  const _OlderMessages(this.chat);
  final ChannelChat chat;

  @override
  Widget build(BuildContext context) {
    if (chat.olderFailed && !chat.loadingOlder) {
      return Center(
        child: TextButton.icon(
          onPressed: () => chat.loadOlder(),
          icon: const Icon(Icons.refresh),
          label: const Text('Retry loading older messages'),
        ),
      );
    }
    if (!chat.loadingOlder) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (context.mounted) unawaited(chat.loadOlder(auto: true));
      });
    }
    return SizedBox(
      height: 56,
      child: chat.loadingOlder ? const Center(child: CircularProgressIndicator(strokeWidth: 2)) : null,
    );
  }
}

class _ChannelStart extends StatelessWidget {
  const _ChannelStart(this.chat);
  final ChannelChat chat;

  @override
  Widget build(BuildContext context) {
    final name = chat.channelName;
    // A DM's title is the other person's shown name; their picture (and its colour) goes by their username, as
    // everywhere else.
    final state = AppScope.of(context);
    final dm = state.listedDm(chat.channelId);
    final pictureName = dm?.other(chat.myId)?.username ?? name;
    final (Widget picture, String title, String line) = switch (chat.kind) {
      'dm' => (Avatar(pictureName, size: 64), name, 'This is the beginning of your direct messages with $name.'),
      'group' => (
        CircleAvatar(
          radius: 32,
          backgroundColor: cardColor,
          child: Icon(Icons.group_rounded, size: 34, color: accent),
        ),
        name,
        'Welcome to the beginning of this group chat.',
      ),
      _ => (
        CircleAvatar(
          radius: 30,
          backgroundColor: cardColor,
          child: Icon(Icons.tag, size: 34, color: accent),
        ),
        'Welcome to #$name',
        'This is the start of the channel.',
      ),
    };
    // In a DM, the picture and the name open the other person's card, like the Profile button in the top bar.
    final other = chat.kind == 'dm' ? dm?.other(chat.myId) : null;
    Widget opensCard(Widget child) => other == null
        ? child
        : MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => personMenu(context, state, other),
              child: child,
            ),
          );
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 32, 20, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          opensCard(
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                picture,
                const SizedBox(height: 12),
                Text(title, style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800)),
              ],
            ),
          ),
          const SizedBox(height: 4),
          Text(line, style: const TextStyle(color: mutedText)),
        ],
      ),
    );
  }
}

/// The room under the last message of someone's run.
const _runEnd = 2.0;

/// One message with everything around it: the sender's name and picture, the bubble, its reactions, the hover bar
/// (with a mouse), and "Seen by" under your newest one.
class _MessageRow extends StatefulWidget {
  const _MessageRow({
    super.key,
    required this.madeOf,
    required this.message,
    required this.chat,
    required this.state,
    required this.arriving,
    this.arrival,
    required this.startsRun,
    required this.endsRun,
    required this.heldId,
    required this.rows,
    required this.picking,
    required this.picked,
    this.pickedAbove = false,
    this.pickedBelow = false,
    required this.onPick,
    required this.showReceipt,
    required this.onHold,
    required this.onReply,
    this.onEdit,
    required this.onReactions,
    required this.onReact,
    required this.onForward,
    required this.onDelete,
    required this.onReport,
  });

  /// Everything it shows that doesn't refresh by itself, to tell whether it has to be built again (null: always).
  final Object? madeOf;
  final ChatMessage message;
  final ChannelChat chat;
  final AppState state;
  final bool arriving;

  /// It takes its place bit by bit as it comes in.
  final Arrival? arrival;
  final bool startsRun;
  final bool endsRun;
  final ValueListenable<String?> heldId;
  bool get hidden => heldId.value == message.id;

  /// The chat's rows on screen by message id: this one adds itself while it's there.
  final Map<String, BuildContext> rows;

  /// Messages are being highlighted: a click anywhere on this one highlights it (or not any more), and does
  /// nothing else. [picked]: it's one of them.
  final bool picking;
  final bool picked;

  /// The message above (or below) is highlighted too: the band carries on into it, so that side isn't rounded.
  final bool pickedAbove;
  final bool pickedBelow;
  final VoidCallback onPick;
  final bool showReceipt;
  final Future<void> Function(ChatMessage, GlobalKey, {bool reactOnly}) onHold;
  final VoidCallback onReply;

  /// Your own message: changes it (null for others' messages).
  final VoidCallback? onEdit;
  final VoidCallback onReactions;

  /// Adds this reaction for you (a tap on one in the badge when you haven't reacted yet).
  final void Function(String emoji) onReact;
  final VoidCallback onForward;
  final VoidCallback onDelete;
  final VoidCallback onReport;

  @override
  State<_MessageRow> createState() => _MessageRowState();
}

// Keep the receipt line in the layout from the first frame. Fast sends
// go straight to Sent, while a slow send still gets explicit feedback.
class _DeliveryLabel extends StatefulWidget {
  const _DeliveryLabel(this.label, {required this.pending});
  final String label;
  final bool pending;

  @override
  State<_DeliveryLabel> createState() => _DeliveryLabelState();
}

class _DeliveryLabelState extends State<_DeliveryLabel> {
  Timer? _delay;

  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(_DeliveryLabel old) {
    super.didUpdateWidget(old);
    if (old.pending != widget.pending) _sync();
  }

  void _sync() {
    _delay?.cancel();
    _delay = widget.pending ? Timer(const Duration(milliseconds: 300), () => setState(() => _delay = null)) : null;
  }

  @override
  void dispose() {
    _delay?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MotionIn(
    change: _delay == null ? widget.label : null,
    onMount: false,
    rise: 0,
    child: Text(
      _delay == null ? widget.label : ' ',
      style: const TextStyle(fontSize: 11.5, color: mutedText, fontWeight: FontWeight.w600),
    ),
  );
}

/// The width of the conversation, for the rows with a picture or video. The list fills the conversation and has no
/// horizontal padding, so it's measured once there instead of with a LayoutBuilder in every message row; the rows
/// that don't ask for it stay as they are when it changes.
class _ChatWidth extends InheritedWidget {
  const _ChatWidth({required this.width, required super.child});
  final double width;

  static double of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_ChatWidth>()?.width ?? double.infinity;

  @override
  bool updateShouldNotify(_ChatWidth old) => old.width != width;
}

enum _BubblePress { idle, squeezing, lifted }

/// A bubble gives a little under a finger that rests on it, and isn't to be seen while it's lifted out of the chat.
class _Squeeze extends StatefulWidget {
  const _Squeeze({required this.press, required this.opacity, required this.child});
  final ValueListenable<_BubblePress> press;
  final double opacity;
  final Widget child;

  @override
  State<_Squeeze> createState() => _SqueezeState();
}

class _SqueezeState extends State<_Squeeze> with SingleTickerProviderStateMixin {
  AnimationController? _controller;
  double _from = 1, _to = 1;

  double get _scale => switch (_controller) {
    final c? => _from + (_to - _from) * Curves.easeOut.transform(c.value),
    _ => _to,
  };

  @override
  void initState() {
    super.initState();
    widget.press.addListener(_changed);
  }

  void _changed() {
    final press = widget.press.value;
    final to = press == _BubblePress.squeezing ? .95 : 1.0;
    if (press == _BubblePress.lifted) {
      _from = _to = 1; // nobody sees it: at once
      _controller?.stop();
    } else if (to != _to) {
      _from = _scale;
      _to = to;
      (_controller ??= AnimationController(vsync: this)..addListener(() => setState(() {})))
        ..duration = Motion.time(context, 260)
        ..forward(from: 0);
    }
    setState(() {});
  }

  @override
  void dispose() {
    widget.press.removeListener(_changed);
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Transform.scale(
    scale: _scale,
    child: Opacity(opacity: widget.press.value == _BubblePress.lifted ? 0 : widget.opacity, child: widget.child),
  );
}

class _MessageRowState extends State<_MessageRow> {

  final bubbleKey = GlobalKey();

  /// The pointer is over the message: only the time beside it and its GIFs follow, not the whole row.
  final hovering = ValueNotifier(false);
  late final press = ValueNotifier(widget.hidden ? _BubblePress.lifted : _BubblePress.idle);
  Timer? squeeze;

  // With a mouse, the quick actions float just above the message's outer top corner (like the dashboard), over
  // everything else, so they stay put while the pointer moves from the message onto them.
  final toolsLink = LayerLink();
  final toolsShown = OverlayPortalController();
  Timer? leaving;

  /// There can be a pointer over it. On a phone only once one has been (a mouse, a trackpad): until then its rows have
  /// no place for the actions, which would be parts to make and a layer to draw for each message.
  bool _pointed = !_touchDevice;

  // Only one message shows its actions at a time: the one the pointer moved onto last. (Each hides after a moment's
  // grace, so without this, moving quickly down a chat left several bars showing at once.)
  static _MessageRowState? _shown;

  @override
  void initState() {
    super.initState();
    widget.rows[widget.message.id] = context;
    widget.heldId.addListener(_holdChanged);
    DoubleTapReply.on.addListener(_doubleTapChanged);
  }

  void _holdChanged() {
    final hidden = widget.hidden;
    if (hidden == (press.value == _BubblePress.lifted)) return;
    press.value = hidden ? _BubblePress.lifted : _BubblePress.idle;
    // Only a mouse hover also changes the timestamp and floating tools.
    if (hovering.value) setState(() {});
  }

  // Double tap to reply was turned on or off in Settings: the row takes double taps again, or stops.
  void _doubleTapChanged() {
    if (mounted) setState(() {});
  }

  @override
  void didUpdateWidget(_MessageRow old) {
    super.didUpdateWidget(old);
    if (old.message.id != widget.message.id || old.heldId != widget.heldId) {
      squeeze?.cancel();
      press.value = widget.hidden ? _BubblePress.lifted : _BubblePress.idle;
    }
    if (old.heldId != widget.heldId) {
      old.heldId.removeListener(_holdChanged);
      widget.heldId.addListener(_holdChanged);
    }
    if (old.message.id != widget.message.id || !identical(old.rows, widget.rows)) {
      if (identical(old.rows[old.message.id], context)) old.rows.remove(old.message.id);
      widget.rows[widget.message.id] = context;
    }
  }

  @override
  void dispose() {
    widget.heldId.removeListener(_holdChanged);
    DoubleTapReply.on.removeListener(_doubleTapChanged);
    squeeze?.cancel();
    press.dispose();
    hovering.dispose();
    leaving?.cancel();
    _wait(false);
    if (_shown == this) _shown = null;
    if (identical(widget.rows[widget.message.id], context)) widget.rows.remove(widget.message.id);
    super.dispose();
  }

  // The messages were scrolled under the pointer, which is over this one now, or a new one moves them up under it: its
  // actions wait until they stand still. Without this, every message that passed built a bar, only for it to be gone a
  // frame or two later.
  static final _moving = [chatScrolling, messagesRising];
  static bool get _still => !_moving.any((m) => m.value);
  bool _waiting = false;

  void _wait(bool on) {
    if (on == _waiting) return;
    _waiting = on;
    for (final m in _moving) {
      on ? m.addListener(_moved) : m.removeListener(_moved);
    }
  }

  void _moved() {
    if (_still && mounted) _hover(true);
  }

  void _hover(bool on) {
    leaving?.cancel();
    _wait(on && !widget.picking && !_still && !toolsShown.isShowing);
    if (_waiting) {
      _shown?._unhover();
      return;
    }
    if (on && widget.picking) return;
    if (on) {
      if (_shown != this) {
        _shown?._unhover();
        _shown = this;
      }
      if (!_pointed) setState(() => _pointed = true);
      hovering.value = true; // before the tools: they check it
      if (!toolsShown.isShowing) toolsShown.show();
      return;
    }
    if (!hovering.value) return;
    // A moment's grace, so moving from the message up onto its actions doesn't hide them.
    leaving = Timer(const Duration(milliseconds: 120), _unhover);
  }

  void _unhover() {
    leaving?.cancel();
    _wait(false);
    if (_shown == this) _shown = null;
    if (!mounted) return;
    hovering.value = false;
    if (toolsShown.isShowing) toolsShown.hide();
  }

  void _press(bool down) {
    squeeze?.cancel();
    if (press.value == _BubblePress.lifted) return;
    if (down) {
      if (MediaQuery.disableAnimationsOf(context)) return;
      squeeze = Timer(const Duration(milliseconds: 120), () {
        if (press.value == _BubblePress.idle) press.value = _BubblePress.squeezing;
      });
    } else {
      press.value = _BubblePress.idle;
    }
  }

  @override
  Widget build(BuildContext context) {
    final row = _build(context);
    if (!_animateEntry) return row;
    if (_arrival case final arrival?) return ArrivingRow(arrival, child: MotionIn(rise: 0, child: row));
    return MotionIn(rise: widget.message.mine ? 0 : 8, child: row);
  }

  // Keep the wrapper stable through rebuilds so playing media stays mounted.
  late final bool _animateEntry = widget.arriving;
  late final _arrival = widget.arrival;

  // It has been here without a reaction: the first one springs in.
  bool _hadNone = false;

  Widget _build(BuildContext context) {
    final m = widget.message;
    final mine = m.mine;
    if (m.reactions.isEmpty) _hadNone = true;
    final width = MediaQuery.sizeOf(context).width;
    // Pictures and videos may take up to 70% of the chat's width (they keep to their own preview size within it).
    final media = (m.hasPicture || m.hasVideo || m.filePicture != null) && !m.deleted;
    final chatWidth = media ? _ChatWidth.of(context) : double.infinity;
    final maxBubble = media && chatWidth.isFinite
        ? chatWidth * .7
        : math.min(width * (width < 600 ? .76 : .6), 560.0);
    final canHold = !m.pending && !m.failed;
    // Double tap to reply (Settings → Shortcuts) is on, and this message can be replied to.
    final doubleTapReplies = DoubleTapReply.on.value && canHold && !m.deleted;

    final bubble = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onLongPressDown: canHold ? (_) => _press(true) : null,
      onLongPressCancel: () => _press(false),
      onLongPressStart: canHold
          ? (_) {
              _press(false);
              widget.onHold(m, bubbleKey);
            }
          : null,
      onLongPressEnd: (_) => _press(false),
      onSecondaryTapUp: canHold ? (_) => widget.onHold(m, bubbleKey) : null,
      // Double-clicking (PC) or double-tapping (phone) a message replies to it, unless that's turned off.
      onDoubleTap: doubleTapReplies ? widget.onReply : null,
      onTap: m.failed ? () => _failedMenu(context) : null,
      // Lifting the finger or mouse always ends the squeeze. When a double click wins, the long press is dropped
      // without its cancel callback, so without this the bubble stayed shrunk after replying.
      child: Listener(
        // Measure outside the squeeze so the lift stays anchored even when
        // the bubble is still scaled down at the long-press threshold.
        key: bubbleKey,
        onPointerUp: (_) => _press(false),
        onPointerCancel: (_) => _press(false),
        child: _Squeeze(
          press: press,
          opacity: m.pending && !widget.showReceipt ? .6 : 1,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: maxBubble),
            child: _Bubble(
              m,
              chat: widget.chat,
              firstReaction: _hadNone,
              onReactions: widget.onReactions,
              onReact: widget.onReact,
            ),
          ),
        ),
      ),
    );

    // The bar sits in the overlay, outside the chat's list, so a wheel or touchpad scroll over it reached nothing and
    // the chat stopped scrolling while the pointer was on the bar. Pass those on to the list.
    Widget tools() => Listener(
      onPointerSignal: (e) => _scrollList(context, e),
      onPointerPanZoomUpdate: (e) => _panList(context, e),
      child: MouseRegion(
        onEnter: (_) => _hover(true),
        onExit: (_) => _hover(false),
        child: Material(
          type: MaterialType.transparency,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 1),
            decoration: BoxDecoration(
              color: const Color(0xFF1B1C20),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: _theirBorder),
              boxShadow: const [BoxShadow(color: Colors.black38, blurRadius: 10, offset: Offset(0, 3))],
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (!m.deleted)
                  _ToolButton(
                    Icons.sentiment_satisfied_outlined,
                    context.l10n.react,
                    () => widget.onHold(m, bubbleKey, reactOnly: true),
                  ),
                if (widget.onEdit != null) _ToolButton(Icons.edit_outlined, context.l10n.edit, widget.onEdit!),
                if (!m.deleted) _ToolButton(Icons.undo_rounded, context.l10n.reply, widget.onReply),
                if (!m.deleted) _ToolButton(Icons.redo_rounded, context.l10n.forward, widget.onForward),
                _ToolButton(Icons.delete_outline_rounded, context.l10n.delete, widget.onDelete),
                if (!m.mine && !m.deleted && m.kind == null) _ToolButton(Icons.flag_outlined, context.l10n.report, widget.onReport),
              ],
            ),
          ),
        ),
      ),
    );
    // When it was sent, beside the message while the pointer is over it.
    final time = RowTime(
      _clock(m.at),
      style: const TextStyle(fontSize: 11.5, color: mutedText),
      over: hovering,
      hidden: () => widget.hidden,
      gap: EdgeInsets.only(left: mine ? 0 : 8, right: mine ? 8 : 0, bottom: 10),
    );

    // While messages are being highlighted, a click anywhere on the row is for that alone: nothing in it (a link,
    // a picture, the swipe to reply) takes it. A highlighted one has a band of the accent colour behind it.
    final row = RowTap(
      onTap: widget.picking ? widget.onPick : null,
      child: RowBand(
        duration: Motion.time(context, 110),
        decoration: BoxDecoration(
          color: accent.withValues(alpha: widget.picked ? .2 : 0),
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(widget.pickedAbove ? 0 : 12),
            bottom: Radius.circular(widget.pickedBelow ? 0 : 12),
          ),
        ),
        child: _SwipeToReply(
          enabled: canHold && !m.deleted && m.kind == null,
          onReply: widget.onReply,
          onEdit: widget.onEdit,
          child: _row(context, m, mine, bubble, time),
        ),
      ),
    );
    if (!_pointed) return row;
    return OverlayPortal(
      controller: toolsShown,
      overlayChildBuilder: (overlay) {
        if (!hovering.value || !canHold || widget.hidden || widget.picking) return const SizedBox.shrink();
        // The bar stays inside the chat's list: it never covers the call panel or anything else above or below
        // the chat. A message right at the top of the list shows its bar below its top edge instead of above it.
        final area = _listArea(overlay);
        final below = area != null && _top(overlay) - _barHeight < area.top;
        final bar = Align(
          alignment: Alignment.topLeft,
          child: CompositedTransformFollower(
            link: toolsLink,
            showWhenUnlinked: false,
            // Under a sender's name, the bar goes beside the name, not over it, so the name can still be
            // clicked.
            targetAnchor: _named
                ? (below ? Alignment.topRight : Alignment.bottomRight)
                : (below ? Alignment.bottomRight : Alignment.topRight),
            followerAnchor: _named
                ? (below ? Alignment.topLeft : Alignment.bottomLeft)
                : (below ? Alignment.topRight : Alignment.bottomRight),
            offset: _named
                ? Offset(10, below ? -3 : 3)
                : Offset(mine ? 0 : 36, below ? -4 : 4),
            child: MotionIn(child: tools()),
          ),
        );
        if (area == null) return bar;
        return Stack(
          children: [
            Positioned.fromRect(
              rect: area,
              child: ClipRect(child: bar),
            ),
          ],
        );
      },
      child: row,
    );
  }

  static const _barHeight = 36.0;

  /// Where the chat's list is, in the overlay's coordinates (null when it can't be found).
  Rect? _listArea(BuildContext overlay) {
    final list = Scrollable.maybeOf(context)?.context.findRenderObject();
    final into = overlay.findRenderObject();
    if (list is! RenderBox || into is! RenderBox || !list.hasSize || !into.hasSize) return null;
    final origin = into.globalToLocal(list.localToGlobal(Offset.zero));
    return origin & list.size;
  }

  /// This message row's top, in the overlay's coordinates.
  double _top(BuildContext overlay) {
    final row = context.findRenderObject();
    final into = overlay.findRenderObject();
    if (row is! RenderBox || into is! RenderBox || !row.hasSize || !_placed(row)) return double.infinity;
    return into.globalToLocal(row.localToGlobal(Offset.zero)).dy;
  }

  /// Whether a row has its place in the chat's list. When a new message moves the rows along, a row can be built
  /// again before the list has placed it, and asking where it is on screen then fails.
  static bool _placed(RenderObject row) {
    for (RenderObject? at = row; at != null; at = at.parent) {
      final data = at.parentData;
      if (data is SliverMultiBoxAdaptorParentData) return data.layoutOffset != null;
    }
    return true;
  }

  /// A mouse wheel notch over the hover bar scrolls the chat, as it would over the message itself.
  void _scrollList(BuildContext context, PointerSignalEvent event) {
    if (event is! PointerScrollEvent) return;
    final list = Scrollable.maybeOf(context);
    if (list == null) return;
    GestureBinding.instance.pointerSignalResolver.register(event, (e) {
      final dy = (e as PointerScrollEvent).scrollDelta.dy;
      list.position.pointerScroll(axisDirectionIsReversed(list.axisDirection) ? -dy : dy);
    });
  }

  /// A touchpad swipe over the hover bar scrolls the chat too (the content follows the fingers).
  void _panList(BuildContext context, PointerPanZoomUpdateEvent event) {
    final list = Scrollable.maybeOf(context);
    if (list == null) return;
    final dy = event.localPanDelta.dy;
    list.position.pointerScroll(axisDirectionIsReversed(list.axisDirection) ? dy : -dy);
  }

  /// Whether the sender's name shows above this message (the hover bar is then placed beside it).
  bool get _named => !widget.message.mine && widget.startsRun && widget.chat.kind != 'dm';

  Widget _row(BuildContext context, ChatMessage m, bool mine, Widget bubble, Widget time) {
    final named = _named;
    final avatar = SizedBox(
      width: 34,
      child: !mine && widget.endsRun
          ? GestureDetector(
              onTapDown: (_) => widget.state.profileCards.prepare(m.userId, widget.chat.isServer ? widget.state.group?.id : null),
              onTap: () => _profile(context, User(m.userId, m.username)),
              onSecondaryTapDown: (d) => _menu(context, User(m.userId, m.username), d.globalPosition),
              child: Avatar(m.username, size: 30),
            )
          : null,
    );
    return MouseRegion(
      onEnter: (_) => _hover(true),
      onExit: (_) => _hover(false),
      child: ValueListenableBuilder(
        valueListenable: hovering,
        builder: (context, over, child) => GifsPlay(playing: over, child: child!),
        child: Padding(
          padding: EdgeInsets.fromLTRB(10, widget.startsRun ? 8 : 2, 10, widget.endsRun ? _runEnd : 0),
          child: Column(
            crossAxisAlignment: mine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
            children: [
              if (named)
                Padding(
                  padding: const EdgeInsets.only(left: 48, bottom: 3),
                  child: GestureDetector(
                    onTapDown: (_) => widget.state.profileCards.prepare(m.userId, widget.chat.isServer ? widget.state.group?.id : null),
                    onTap: () => _profile(context, User(m.userId, m.username)),
                    onSecondaryTapDown: (d) => _menu(context, User(m.userId, m.username), d.globalPosition),
                    // In a server: in their highest role's colours; white without a role.
                    child: _toolsTarget(
                      MemberName(
                        m.username,
                        group: widget.chat.isServer ? widget.state.group : null,
                        userId: m.userId,
                        fallback: Colors.white,
                        style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                      ),
                    ),
                  ),
                ),
              Stack(
                children: [
                  // Double-clicking or double-tapping anywhere along the message's line (the empty space beside it
                  // too) replies to it. Behind the row, so clicks on the bubble and picture stay theirs, undelayed.
                  if (DoubleTapReply.on.value && !m.pending && !m.failed && !m.deleted)
                    Positioned.fill(
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        excludeFromSemantics: true, // (a double tap says nothing there)
                        onDoubleTap: widget.onReply,
                      ),
                    ),
                  Row(
                    mainAxisAlignment: mine ? MainAxisAlignment.end : MainAxisAlignment.start,
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      if (!mine) ...[avatar, const SizedBox(width: 6)],
                      if (mine) time,
                      Flexible(
                        child: named ? bubble : _toolsTarget(bubble),
                      ),
                      if (!mine) time,
                    ],
                  ),
                ],
              ),
              if (widget.showReceipt || m.failed)
                Padding(
                  padding: const EdgeInsets.only(top: 3, right: 4),
                  child: m.failed
                      ? GestureDetector(
                          onTap: () => _failedMenu(context),
                          // Refused by the server (slow mode, the word filter...): its reason, so it's clear why.
                          child: Text(
                            widget.chat.api.queuedSend(widget.chat.channelId, m.sendTag)
                                ? 'Queued. Tap to retry or cancel'
                                : m.blockedByWordFilter
                                ? 'Not sent: ${m.failReason} Tap to edit.'
                                : m.failReason == null ? 'Not sent. Tap to try again' : 'Not sent: ${m.failReason}',
                            textAlign: TextAlign.end,
                            style: const TextStyle(fontSize: 11.5, color: danger, fontWeight: FontWeight.w600),
                          ),
                        )
                      : ListenableBuilder(
                          listenable: widget.chat.receiptChanges,
                          builder: (context, _) {
                            final label = widget.chat.receiptFor(m);
                            return label == null ? const SizedBox.shrink() : _DeliveryLabel(label, pending: m.pending);
                          },
                        ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _toolsTarget(Widget child) => _pointed ? CompositedTransformTarget(link: toolsLink, child: child) : child;

  /// Right-click on someone's name or picture: in a server, a menu with their roles; elsewhere their card.
  Future<void> _menu(BuildContext context, User person, Offset at) {
    final group = widget.state.group;
    if (widget.chat.isServer && group != null) return showMemberMenu(context, widget.state, group, person, at);
    return _profile(context, person);
  }

  /// Their card, with the server (or group chat) this chat is in, so its owner can remove them from there.
  Future<void> _profile(BuildContext context, User person) {
    if (openComProfile(context, person)) return Future.value();
    final state = widget.state;
    final chat = widget.chat;
    return personMenu(
      context,
      state,
      person,
      server: chat.isServer ? state.group : null,
      groupChat: chat.kind == 'group' ? state.listedDm(chat.channelId) : null,
    );
  }

  Future<void> _failedMenu(BuildContext context) async {
    final choice = await showModalBottomSheet<String>(
      sheetAnimationStyle: sheetMotion(context),
      context: context,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (widget.message.blockedByWordFilter && widget.onEdit != null)
              ListTile(
                leading: const Icon(Icons.edit_outlined),
                title: const Text('Edit and try again'),
                onTap: () => Navigator.pop(context, 'edit'),
              )
            else if (widget.message.appealId != null)
              ListTile(
                leading: const Icon(Icons.gavel_rounded),
                title: const Text('Appeal'),
                subtitle: const Text('If the picture check got it wrong, an admin looks at it.'),
                onTap: () => Navigator.pop(context, 'appeal'),
              )
            else
              ListTile(
                leading: const Icon(Icons.refresh),
                title: const Text('Try again'),
                onTap: () => Navigator.pop(context, 'retry'),
              ),
            ListTile(
              leading: const Icon(Icons.delete_outline, color: danger),
              title: Text(context.l10n.delete, style: const TextStyle(color: danger)),
              onTap: () => Navigator.pop(context, 'discard'),
            ),
          ],
        ),
      ),
    );
    if (!mounted) return;
    if (choice == 'edit') widget.onEdit?.call();
    if (choice == 'retry') unawaited(widget.chat.retry(widget.message));
    if (choice == 'discard') widget.onDelete();
    final appealId = widget.message.appealId;
    if (choice == 'appeal' && appealId != null && context.mounted) {
      // Sent: it stays here unsent (its words kept), saying so; once let through, it can be sent again.
      if (await appealRemoval(context, widget.chat.api, appealId)) widget.chat.appealed(widget.message);
    }
  }
}

class _ToolButton extends StatelessWidget {
  const _ToolButton(this.icon, this.tooltip, this.onTap);
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: tooltip,
    preferBelow: false,
    child: InkWell(
      borderRadius: BorderRadius.circular(6),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 5),
        child: Icon(icon, size: 17, color: Colors.white70),
      ),
    ),
  );
}

// The analyzer doesn't know Unicode property classes, but Dart's RegExp does (unicode: true).
final _emojiOnly = RegExp(
  // ignore: valid_regexps
  r'^(?:\p{Extended_Pictographic}|\p{Emoji_Modifier}|[\u{1F1E6}-\u{1F1FF}]|\u200d|\ufe0f|\u20e3|\s)+$',
  unicode: true,
);

/// How many emoji a message of nothing but emoji has (0 when it holds anything else).
int _emojiCount(String text) {
  if (text.isEmpty || !_emojiOnly.hasMatch(text) || RegExp(r'^[\d#*\s]+$').hasMatch(text)) return 0;
  return text.characters.where((c) => c.trim().isNotEmpty).length;
}

/// The bubble: the reply it answers, the words (links can be opened), and the reactions badge on its bottom corner.
/// Under a translated message: the translation (or "Translating…" while it comes), where it's from and "Show original".
class _TranslationNote extends StatelessWidget {
  const _TranslationNote(this.translation, {this.onHide});
  final MessageTranslation? translation;
  final VoidCallback? onHide;

  @override
  Widget build(BuildContext context) {
    final t = translation;
    const small = TextStyle(fontSize: 11.5, color: mutedText);
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 520),
      child: Container(
        margin: const EdgeInsets.only(top: 4),
        padding: const EdgeInsets.fromLTRB(10, 6, 10, 7),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: .06),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: Colors.white12),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.translate_rounded, size: 13, color: mutedText),
                const SizedBox(width: 5),
                Flexible(
                  child: Text(
                    t == null ? context.l10n.translating : context.l10n.translatedFrom(languageName(t.from)),
                    overflow: TextOverflow.ellipsis,
                    style: small,
                  ),
                ),
                if (t != null && onHide != null) ...[
                  const Text('  ·  ', style: small),
                  GestureDetector(
                    onTap: onHide,
                    child: const MouseRegion(
                      cursor: SystemMouseCursors.click,
                      child: Text('Show original', style: TextStyle(fontSize: 11.5, color: Colors.white70, fontWeight: FontWeight.w600)),
                    ),
                  ),
                ],
              ],
            ),
            if (t != null)
              Padding(
                padding: const EdgeInsets.only(top: 3),
                child: SelectableText(t.text, style: const TextStyle(color: Colors.white, fontSize: 14.5)),
              ),
          ],
        ),
      ),
    );
  }
}

const _wordsPadding = EdgeInsets.fromLTRB(12, 7, 12, 7);

class _Bubble extends StatelessWidget {
  const _Bubble(
    this.message, {
    required this.chat,
    this.lifted = false,
    this.firstReaction = false,
    this.onReactions,
    this.onReact,
  });
  final ChatMessage message;
  final ChannelChat chat;
  final bool lifted;

  /// It was here without reactions before: when it has some now, they're new.
  final bool firstReaction;
  final VoidCallback? onReactions;
  final void Function(String emoji)? onReact;

  @override
  Widget build(BuildContext context) {
    final m = message;
    final mine = m.mine;
    // The server's own emojis (:name:) show as their pictures, in its channels only.
    final group = chat.isServer ? AppScope.of(context).group : null;
    final (rest, custom) = withoutCustomEmojis(m.text, group);
    final others = rest.trim().isEmpty ? 0 : _emojiCount(rest.trim());
    final emoji = m.deleted || (others == 0 && rest.trim().isNotEmpty) ? 0 : custom + others;
    final big = emoji > 0 && emoji <= 4 && m.replyTo == null && !m.hasPicture && !m.hasFile && !m.hasVoice;
    final hasLink = m.text.contains('://');
    final gif = hasLink && isLoneGifLink(m.text);
    // A message that @mentions you, or replies to one of yours, stands out.
    final me = AppScope.of(context).user?.id;
    bool mentionsPlatform() {
      if (group == null || me == null) return false;
      final roles = group.memberById(me)?.roleIds;
      return roles != null && group.roles.any(
        (r) => r.platform != null && roles.contains(r.id) && _mentions(m.text, r.name),
      );
    }
    final mentionsMe =
        !mine &&
        !m.deleted &&
        (m.pingedMe ||
            m.replyTo?.mine == true ||
            m.text.contains('@') && (_mentions(m.text, handleName(chat.myName)) || mentionsPlatform()));
    const ink = Colors.white;
    const r = Radius.circular(14);
    // Keep the moving shadow close to the bubble on high-density phones.
    final shadow = !lifted
        ? null
        : defaultTargetPlatform == TargetPlatform.android
        ? const [BoxShadow(color: Colors.black54, blurRadius: 8, offset: Offset(0, 3))]
        : const [BoxShadow(color: Colors.black54, blurRadius: 24, offset: Offset(0, 8))];
    Widget withShadow(Widget child) => DecoratedBox(
      decoration: BoxDecoration(borderRadius: const BorderRadius.all(r), boxShadow: shadow),
      child: child,
    );

    Widget body;
    if (m.deleted) {
      body = Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
        decoration: BoxDecoration(
          borderRadius: const BorderRadius.all(r),
          border: Border.all(color: Colors.white24),
        ),
        child: Text(
          context.l10n.messageDeleted,
          style: TextStyle(color: mutedText, fontStyle: FontStyle.italic),
        ),
      );
    } else if (m.poll != null) {
      // A poll shows as its card; its text is only a stand-in for apps from before polls.
      body = Container(
        padding: const EdgeInsets.fromLTRB(12, 9, 12, 6),
        decoration: BoxDecoration(
          color: mine ? _myBubble : _theirBubble,
          borderRadius: const BorderRadius.all(r),
          border: Border.all(color: mine ? _myBorder : _theirBorder),
          boxShadow: shadow,
        ),
        child: PollCard(m, chat: chat),
      );
    } else if (big) {
      body = Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Text.rich(
          TextSpan(children: withCustomEmojis(m.text, group, emoji == 1 ? 58 : 46)),
          style: TextStyle(fontSize: emoji == 1 ? 48 : 38, height: 1.15),
        ),
      );
    } else if (m.hasVideo && !m.hasFile && !m.hasVoice && m.more.isEmpty) {
      // A video stands on its own, in its own player, never inside a bubble: the reply it answers above it, and any
      // words in a bubble of their own below it.
      final words = m.text.isNotEmpty || m.editedAt != null;
      body = Column(
        crossAxisAlignment: mine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (m.replyTo != null) _ReplyQuote(m.replyTo!, mine: mine, group: group, chat: lifted ? null : chat),
          ChatVideo(m, api: chat.api, key: ValueKey('video:${m.rowId}')),
          if (words)
            Container(
              margin: const EdgeInsets.only(top: 4),
              padding: const EdgeInsets.fromLTRB(12, 7, 12, 7),
              decoration: _bubbleDecoration(mentionsMe: mentionsMe, mine: mine),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (m.text.isNotEmpty) _LinkText(m.text, color: ink, group: group, chat: chat),
                  if (hasLink && !m.pending && !m.noEmbeds) LinkCardList(api: chat.api, text: m.text, keep: chat.isServer),
                  if (m.editedAt != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(_edited(m.editedAt!), style: TextStyle(fontSize: 11, color: ink.withValues(alpha: .6))),
                    ),
                ],
              ),
            ),
        ],
      );
      if (lifted) body = withShadow(body);
    } else if (!m.hasPicture && !m.hasFile && !m.hasVoice && m.more.isEmpty &&
        AppScope.of(context).copsEnabled && isCrosshairCode(m.text)) {
      // A message that's only a Critical Ops crosshair code shows the crosshair (with the code to copy), no bubble.
      body = Column(
        crossAxisAlignment: mine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (m.replyTo != null) _ReplyQuote(m.replyTo!, mine: mine, group: group, chat: lifted ? null : chat),
          CrosshairCard(code: m.text, key: ValueKey(m.text.trim())),
          if (m.editedAt != null)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(_edited(m.editedAt!), style: TextStyle(fontSize: 11, color: ink.withValues(alpha: .6))),
            ),
        ],
      );
      if (lifted) body = withShadow(body);
    } else if (!m.hasPicture && !m.hasFile && !m.hasVoice && m.more.isEmpty && !m.pending && !m.noEmbeds &&
        isLoneAppLink(m.text, chat.api)) {
      // A message that's only an invite or friend link shows its card alone: no link above it, no bubble around it.
      final link = appLinkOf(m.text.trim(), chat.api)!;
      body = Column(
        crossAxisAlignment: mine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (m.replyTo != null) _ReplyQuote(m.replyTo!, mine: mine, group: group, chat: lifted ? null : chat),
          AppLinkCard(state: AppScope.of(context), link: link, bare: true, key: ValueKey(m.text.trim())),
          if (m.editedAt != null)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(_edited(m.editedAt!), style: TextStyle(fontSize: 11, color: ink.withValues(alpha: .6))),
            ),
        ],
      );
      if (lifted) body = withShadow(body);
    } else if (gif && !m.hasPicture && !m.hasFile && !m.hasVoice && m.more.isEmpty && !m.pending) {
      // A message that's only a GIF's link shows the GIF bare, like a picture, without a bubble: the reply it answers
      // above it. The link (in a bubble) shows only if the GIF can't be loaded.
      final decoration = _bubbleDecoration(mentionsMe: mentionsMe, mine: mine);
      body = Column(
        crossAxisAlignment: mine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (m.replyTo != null) _ReplyQuote(m.replyTo!, mine: mine, group: group, chat: lifted ? null : chat),
          LinkCardList(
            api: chat.api,
            text: m.text,
            keep: chat.isServer,
            orElse: Container(
              padding: const EdgeInsets.fromLTRB(12, 7, 12, 7),
              decoration: decoration,
              child: _LinkText(m.text, color: ink, group: group, chat: chat),
            ),
          ),
          if (m.editedAt != null)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(_edited(m.editedAt!), style: TextStyle(fontSize: 11, color: ink.withValues(alpha: .6))),
            ),
        ],
      );
      if (lifted) body = withShadow(body);
    } else if (m.replyTo == null && !hasLink && m.text.isNotEmpty && m.editedAt == null &&
        !m.hasPicture && !m.hasFile && !m.hasVoice && m.more.isEmpty) {
      // Only words, as most are. (What would give it more than that later on, an edit, changes the words as well.)
      body = Container(
        padding: _wordsPadding,
        decoration: _bubbleDecoration(mentionsMe: mentionsMe, mine: mine, boxShadow: shadow),
        child: _LinkText(m.text, color: ink, group: group, chat: chat),
      );
    } else {
      // With a picture, the bubble hugs it (a few pixels around), and the words and the reply get their own padding.
      // A file or voice message sits in the bubble the way a picture does (but always with the bubble around it). A
      // picture sent as a file is a picture here; its card (to download it) shows only if it can't be shown.
      final filePicture = m.filePicture;
      final attachment = m.hasFile && filePicture == null || m.hasVoice;
      final picture = m.hasPicture || filePicture != null || attachment;
      final words = m.text.isNotEmpty || m.editedAt != null;
      const textPad = _wordsPadding;
      // A picture on its own (no words, no reply) shows bare, without a bubble around it.
      final bare = picture && !attachment && !words && m.replyTo == null;
      final pictures = filePicture != null
          ? _PictureView(filePicture, api: chat.api, orElse: ChatFileCard(m, api: chat.api))
          : m.more.isNotEmpty
          ? _Album(m, api: chat.api)
          : (m.hasVideo ? ChatVideo(m, api: chat.api) : _PictureView(m, api: chat.api));
      body = bare
          ? pictures
          : Container(
              padding: picture ? const EdgeInsets.all(3) : textPad,
              decoration: _bubbleDecoration(
                mentionsMe: mentionsMe,
                mine: mine,
                boxShadow: shadow,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (m.replyTo != null)
                    Padding(
                      padding: picture ? const EdgeInsets.fromLTRB(5, 5, 5, 0) : EdgeInsets.zero,
                      child: _ReplyQuote(
                        m.replyTo!,
                        mine: mine,
                        chat: lifted ? null : chat,
                        group: chat.isServer ? AppScope.of(context).group : null,
                      ),
                    ),
                  if (m.hasVoice)
                    ChatVoiceBubble(m, api: chat.api)
                  else if (m.hasFile && filePicture == null)
                    ChatFileCard(m, api: chat.api)
                  else if (picture)
                    pictures,
                  if (words)
                    Padding(
                      padding: picture ? textPad.copyWith(top: 6) : EdgeInsets.zero,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          // A GIF link (from the picker or pasted) shows as the GIF, without its link; the link
                          // shows only if the GIF can't be loaded.
                          if (m.text.isNotEmpty && !gif)
                            _LinkText(m.text, color: ink, group: group, chat: chat),
                          if (hasLink && !m.pending && (!m.noEmbeds || gif))
                            LinkCardList(
                              api: chat.api,
                              text: m.text,
                              keep: chat.isServer,
                              orElse: gif ? _LinkText(m.text, color: ink, group: group, chat: chat) : null,
                            )
                          else if (gif)
                            _LinkText(m.text, color: ink, group: group, chat: chat),
                          if (m.editedAt != null)
                            Padding(
                              padding: const EdgeInsets.only(top: 2),
                              child: Text(_edited(m.editedAt!), style: TextStyle(fontSize: 11, color: ink.withValues(alpha: .6))),
                            ),
                        ],
                      ),
                    ),
                ],
              ),
            );
    }
    // Translated with "Translate": the translation under it (while the message is as it was translated).
    if (hasWordsToTranslate(m)) {
      body = ValueListenableBuilder(
        valueListenable: chat.translations,
        builder: (context, all, body) {
          final kept = all[m.id];
          return Column(
            crossAxisAlignment: mine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              body!,
              if (kept != null && kept.$1 == m.text)
                _TranslationNote(kept.$2, onHide: lifted ? null : () {
                  chat.translations.value = {...chat.translations.value}..remove(m.id);
                }),
            ],
          );
        },
        child: body,
      );
    }
    // A reply to a story: the story above it.
    if (m.storyId case final story? when !m.deleted) {
      body = Column(
        crossAxisAlignment: mine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          StoryReplyPreview(AppScope.of(context), story, mine: mine, opens: !lifted),
          body,
        ],
      );
    }
    // Forwarded from another chat: says so above it, so it isn't taken for the sender's own words.
    if (m.forwarded && !m.deleted) {
      body = Column(
        crossAxisAlignment: mine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(4, 0, 4, 3),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.redo_rounded, size: 14, color: mutedText),
                SizedBox(width: 4),
                Text(
                  'Forwarded',
                  style: TextStyle(fontSize: 12, color: mutedText, fontStyle: FontStyle.italic),
                ),
              ],
            ),
          ),
          body,
        ],
      );
    }
    // Pinned: says so above it.
    if (m.pinned && !m.deleted) {
      body = Column(
        crossAxisAlignment: mine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(4, 0, 4, 3),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.push_pin, size: 13, color: mutedText),
                SizedBox(width: 4),
                Text('Pinned', style: TextStyle(fontSize: 12, color: mutedText)),
              ],
            ),
          ),
          body,
        ],
      );
    }

    if (m.reactions.isEmpty) return body;
    // Reactions sit as a small badge on the bubble's bottom corner, on the side facing the middle (bottom left on your
    // own messages, bottom right on everyone else's), so it stays on the bubble with the words and not above a picture.
    final shown = [for (final r in m.reactions) r.emoji];
    final count = m.reactions.fold(0, (n, r) => n + r.users.length);
    // Tapping one of the emojis you haven't reacted with adds it for you too (you can have several). Tapping one of
    // yours, or anywhere else on the badge, shows who reacted, where you can take yours off; holding or right-clicking
    // the badge always does.
    final myEmojis = m.myReactions;
    final joining = onReact != null;
    Widget emojiIn(String e) {
      final glyph = EmojiGlyph(e, size: 14, group: group);
      if (!joining || myEmojis.contains(e)) return glyph;
      return Tooltip(
        message: 'React with this',
        waitDuration: const Duration(milliseconds: 600),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => onReact!(e),
          child: Padding(padding: const EdgeInsets.symmetric(horizontal: 1), child: glyph),
        ),
      );
    }
    final badge = GestureDetector(
      onTap: onReactions,
      onLongPress: joining ? onReactions : null,
      onSecondaryTap: joining ? onReactions : null,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
        decoration: BoxDecoration(
          color: m.reactions.any((r) => r.mine) ? Color.alphaBlend(accent.withValues(alpha: .22), const Color(0xFF26282B)) : const Color(0xFF33363E),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: surfaceColor, width: 2),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final e in shown.take(3)) emojiIn(e),
            if (count > 1)
              Padding(
                padding: const EdgeInsets.only(left: 3),
                child: Text(
                  '$count',
                  style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: mutedText),
                ),
              ),
          ],
        ),
      ),
    );
    // The room for the badge is inside the Stack (not padding around it): a tap only reaches what's in its bounds.
    return Stack(
        clipBehavior: Clip.none,
        children: [
          Padding(
            padding: EdgeInsets.only(left: mine ? 8 : 0, right: mine ? 0 : 8, bottom: 16),
            child: body,
          ),
          Positioned(
            bottom: -2,
            left: mine ? -4 : null,
            right: mine ? null : -4,
            child: _ReactionPop(change: shown.join() + count.toString(), first: firstReaction, child: badge),
          ),
        ],
    );
  }
}

/// A message's reactions spring in when someone reacts ([change]) while it's there. One that's opened or scrolled to
/// simply has them.
class _ReactionPop extends StatefulWidget {
  const _ReactionPop({required this.change, required this.first, required this.child});
  final String change;

  /// These are the first ones on a message that was already there.
  final bool first;
  final Widget child;

  @override
  State<_ReactionPop> createState() => _ReactionPopState();
}

class _ReactionPopState extends State<_ReactionPop> with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(vsync: this, value: 1);
  late final _scale = _controller.drive(CurveTween(curve: _spring));
  bool _made = false;

  void _pop() {
    _controller.duration = Motion.time(context, 360);
    if (_controller.duration != Duration.zero) _controller.forward(from: 0);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_made && widget.first) _pop();
    _made = true;
  }

  @override
  void didUpdateWidget(_ReactionPop old) {
    super.didUpdateWidget(old);
    if (old.change != widget.change) _pop();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ScaleTransition(scale: _scale, child: widget.child);
}

/// The message a reply answers: who wrote it and its first line, inside the reply's bubble. Tapping it scrolls up to
/// that message and lights it up.
class _ReplyQuote extends StatelessWidget {
  const _ReplyQuote(this.reply, {required this.mine, this.group, this.chat});
  final ReplyPreview reply;
  final bool mine;

  /// The chat to scroll in; null where it can't be tapped (a bubble lifted out by holding it).
  final ChannelChat? chat;

  /// In a server: the replied-to name shows in its role's colours.
  final Group? group;

  Future<void> _open(BuildContext context, ChannelChat chat, String id) async {
    final reached = await chat.focusOn(id, reply.seq);
    if (!reached && context.mounted) showNotReached(context, chat);
  }

  @override
  Widget build(BuildContext context) {
    const ink = Colors.white;
    final chat = this.chat;
    final id = reply.id;
    final quote = _quote(context, ink);
    if (chat == null || id == null || reply.deleted) return quote;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => unawaited(_open(context, chat, id)),
        child: quote,
      ),
    );
  }

  Widget _quote(BuildContext context, Color ink) {
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: .05),
        borderRadius: BorderRadius.circular(6),
        border: Border(left: BorderSide(color: accent, width: 3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          MemberName(
            reply.username == null ? context.l10n.reply : (reply.mine ? context.l10n.you : reply.username!),
            fontOf: reply.username,
            group: group,
            userId: group?.memberByUsername(reply.username)?.id ?? '',
            fallback: ink.withValues(alpha: .85),
            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
          ),
          Text.rich(
            TextSpan(
              children: reply.deleted
                  ? [TextSpan(text: context.l10n.messageDeleted)]
                  : withCustomEmojis(plainMarkdown(reply.text, keepEmojis: true), group, 16),
            ),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 13,
              color: ink.withValues(alpha: .7),
              fontStyle: reply.deleted ? FontStyle.italic : null,
            ),
          ),
        ],
      ),
    );
  }
}

/// Words with web addresses that open when tapped.
class _LinkText extends StatefulWidget {
  const _LinkText(this.text, {required this.color, this.group, required this.chat});
  final String text;
  final Color color;

  /// The chat it's in: tapping an @mention of someone opens their profile card.
  final ChannelChat chat;

  /// Whose own emojis show as pictures.
  final Group? group;

  @override
  State<_LinkText> createState() => _LinkTextState();
}

class _LinkTextState extends State<_LinkText> {
  // Links, @mentions (usernames are letters, numbers, dots and underscores) and #channels.
  static final _links = RegExp(
    r'https?://[^\s<>"]+[^\s<>".,;:!?)\]]|(?<![\w@])@[A-Za-z0-9_.]*[A-Za-z0-9_]|(?<![\w#&/])#[^\s#<>]+',
    caseSensitive: false,
  );
  // Tap handlers for links, tags, #channels and spoilers, kept from one build to the next (by what they're on): a
  // rebuild while a finger or mouse is down (the bubble's squeeze after 120 ms, a new message) used to throw away
  // the one following the press, so the link sometimes didn't open.
  final _taps = <String, TapGestureRecognizer>{};
  final _used = <String>{};

  TapGestureRecognizer _tap(String what, VoidCallback onTap) {
    var key = what;
    for (var n = 1; _used.contains(key); n++) {
      key = '$what#$n';
    }
    _used.add(key);
    return (_taps[key] ??= TapGestureRecognizer())..onTap = onTap;
  }

  @override
  void dispose() {
    for (final t in _taps.values) {
      t.dispose();
    }
    super.dispose();
  }

  /// Spoilers tapped open, by line and spoiler.
  final _revealed = <String>{};

  /// Drop-downs (">>> Title") opened, by their place among the message's blocks.
  final _opened = <int>{};

  @override
  void didUpdateWidget(_LinkText old) {
    super.didUpdateWidget(old);
    if (old.text != widget.text) {
      _revealed.clear();
      _opened.clear();
    }
  }

  @override
  Widget build(BuildContext context) {
    _used.clear();
    final built = _build(context);
    // Drop the ones this build no longer has (the text changed, a spoiler was opened).
    _taps.removeWhere((key, t) {
      if (_used.contains(key)) return false;
      t.dispose();
      return true;
    });
    return built;
  }

  Widget _build(BuildContext context) {
    final style = TextStyle(color: widget.color, fontSize: 14.5, height: 1.3);
    // Markdown (see markdown.dart): bold, italics, code, spoilers, quotes, lists and headings.
    if (!hasMarkdown(widget.text)) return Text.rich(TextSpan(style: style, children: _plain(widget.text)));
    final blocks = parseBlocks(widget.text);
    var lineNo = 0;
    List<InlineSpan> lines(List<MdLine> lines) => [
      for (final (i, line) in lines.indexed) ...[
        if (i > 0) const TextSpan(text: '\n'),
        if (line.bullet != null) TextSpan(text: '${'    ' * line.indent}${line.bullet}  '),
        TextSpan(
          style: switch (line.heading) {
            1 => const TextStyle(fontSize: 21, fontWeight: FontWeight.w800, height: 1.4),
            2 => const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, height: 1.4),
            3 => const TextStyle(fontSize: 16, fontWeight: FontWeight.w700, height: 1.4),
            _ => null,
          },
          children: _inline(line.text, '${lineNo++}'),
        ),
      ],
    ];
    if (blocks.length == 1 && blocks.single is MdWords) {
      return Text.rich(TextSpan(style: style, children: lines((blocks.single as MdWords).lines)));
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final (i, block) in blocks.indexed)
          Padding(
            padding: EdgeInsets.only(top: i == 0 ? 0 : 4),
            child: switch (block) {
              MdWords(lines: final l) => Text.rich(TextSpan(style: style, children: lines(l))),
              MdQuote(lines: final l) => Container(
                padding: const EdgeInsets.only(left: 10),
                decoration: BoxDecoration(
                  border: Border(left: BorderSide(color: widget.color.withValues(alpha: .45), width: 3)),
                ),
                child: Text.rich(TextSpan(style: style, children: lines(l))),
              ),
              MdFold(:final title, lines: final l) => _fold(i, title, l, lines(l), style),
              MdCode(:final code) => Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: .35),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: Colors.white10),
                ),
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Text(code, style: style.merge(_mono).copyWith(fontSize: 13.5)),
                ),
              ),
            },
          ),
      ],
    );
  }

  /// A drop-down: a button like the update posts' "Bug fixes (4)", with its lines under it once pressed. [spans] are
  /// made even while it's shut, so the spoilers after it keep their numbers when it opens.
  Widget _fold(int block, String title, List<MdLine> inside, List<InlineSpan> spans, TextStyle style) {
    final open = _opened.contains(block);
    final points = inside.where((l) => l.bullet != null).length;
    final name = parseInline(title).map((s) => s.text).join();
    final time = Motion.time(context, 240);
    // No box: the title in bold with a turning arrow; what's inside slides open and fades in under a thin line.
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        MouseRegion(
          cursor: inside.isEmpty ? MouseCursor.defer : SystemMouseCursors.click,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: inside.isEmpty ? null : () => setState(() => open ? _opened.remove(block) : _opened.add(block)),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  AnimatedRotation(
                    turns: open ? .25 : 0,
                    duration: time,
                    curve: Curves.easeOutCubic,
                    child: Icon(Icons.chevron_right_rounded, size: 20, color: accent),
                  ),
                  const SizedBox(width: 2),
                  Flexible(
                    child: Text.rich(
                      TextSpan(
                        style: style.copyWith(fontWeight: FontWeight.w800, color: accent),
                        children: [
                          TextSpan(text: name),
                          if (points > 0)
                            TextSpan(
                              text: '  $points',
                              style: TextStyle(fontWeight: FontWeight.w600, color: accent.withValues(alpha: .6)),
                            ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        TweenAnimationBuilder<double>(
          tween: Tween(end: open ? 1 : 0),
          duration: time,
          curve: Curves.easeOutCubic,
          builder: (context, t, child) => t == 0
              ? const SizedBox.shrink()
              : ClipRect(
                  child: Align(
                    alignment: Alignment.topLeft,
                    heightFactor: t,
                    widthFactor: 1,
                    child: Opacity(opacity: t, child: child),
                  ),
                ),
          child: Container(
            margin: const EdgeInsets.only(left: 9, top: 2, bottom: 2),
            padding: const EdgeInsets.only(left: 10),
            decoration: BoxDecoration(
              border: Border(left: BorderSide(color: accent.withValues(alpha: .35), width: 2)),
            ),
            child: Text.rich(TextSpan(style: style, children: spans)),
          ),
        ),
      ],
    );
  }

  static const _mono = TextStyle(fontFamily: 'monospace', fontFamilyFallback: ['Consolas', 'Menlo', 'Courier New']);

  /// One line's styled runs.
  List<InlineSpan> _inline(String text, String line) {
    final spans = <InlineSpan>[];
    for (final run in parseInline(text)) {
      if (run.text.isEmpty) continue;
      final lines = [if (run.underline) TextDecoration.underline, if (run.strike) TextDecoration.lineThrough];
      var style = TextStyle(
        fontWeight: run.bold ? FontWeight.w800 : null,
        fontStyle: run.italic ? FontStyle.italic : null,
        decoration: lines.isEmpty ? null : TextDecoration.combine(lines),
        decorationColor: widget.color,
      );
      if (run.code) {
        style = style
            .merge(_mono)
            .copyWith(fontSize: 13.5, backgroundColor: Colors.black.withValues(alpha: .35));
      }
      final spoiler = run.spoiler == null ? null : '$line:${run.spoiler}';
      if (spoiler != null && !_revealed.contains(spoiler)) {
        // Hidden: a dark bar until tapped.
        final tap = _tap('spoiler:$spoiler', () => setState(() => _revealed.add(spoiler)));
        final bar = Colors.grey.shade800;
        spans.add(
          TextSpan(
            text: run.text,
            recognizer: tap,
            style: style.copyWith(color: bar, backgroundColor: bar),
          ),
        );
        continue;
      }
      if (spoiler != null) style = style.copyWith(backgroundColor: Colors.white.withValues(alpha: .08));
      spans.add(run.code ? TextSpan(text: run.text, style: style) : TextSpan(style: style, children: _plain(run.text)));
    }
    return spans;
  }

  /// Words with their links (tap to open) and @mentions.
  List<InlineSpan> _plain(String text) {
    final spans = <InlineSpan>[];
    var at = 0;
    for (final match in _links.allMatches(text)) {
      if (match.start > at) spans.addAll(_words(text.substring(at, match.start)));
      final url = match[0]!;
      if (url.startsWith('#')) {
        // A #channel of this server (the longest name it starts with, so "#general." links #general); else words.
        final channel = _channelIn(url.substring(1));
        if (channel == null) {
          spans.addAll(_words(url));
        } else {
          final tap = _tap('channel:${channel.id}', () => _openChannel(channel));
          spans.add(
            TextSpan(
              text: '#${channel.name}',
              recognizer: tap,
              mouseCursor: SystemMouseCursors.click,
              style: TextStyle(
                color: accent,
                fontWeight: FontWeight.w700,
                backgroundColor: accent.withValues(alpha: .14),
              ),
            ),
          );
          // The name ends sooner here than it's long when it has an İ: on the website (and the server, which keeps
          // the name) a lower-case one is two characters.
          var end = math.min(channel.name.length + 1, url.length);
          while (end > 1 && url.substring(1, end - 1).toLowerCase().length >= channel.name.length) {
            end--;
          }
          final rest = url.substring(end);
          if (rest.isNotEmpty) spans.addAll(_words(rest));
        }
        at = match.end;
        continue;
      }
      if (url.startsWith('@')) {
        final (known, person) = _tagTarget(AppScope.of(context), widget.chat, url.substring(1));
        if (!known) {
          spans.addAll(_words(url));
          at = match.end;
          continue;
        }
        TapGestureRecognizer? tap;
        if (person != null) {
          tap = _tap('tag:$url', () {
            // As they are now: the message may have been drawn a while ago.
            final (_, now) = _tagTarget(AppScope.of(context), widget.chat, url.substring(1));
            _openMentioned(context, widget.chat, now ?? person);
          });
        }
        spans.add(
          TextSpan(
            text: url,
            recognizer: tap,
            mouseCursor: tap == null ? null : SystemMouseCursors.click,
            style: TextStyle(
              color: accent,
              fontWeight: FontWeight.w700,
              backgroundColor: accent.withValues(alpha: .14),
            ),
          ),
        );
        at = match.end;
        continue;
      }
      // Invite and friend links open here ("Join …?"); other addresses in the browser.
      final tap = _tap('link:$url', () {
        final state = AppScope.of(context);
        final link = appLinkOf(url, state.api);
        if (link != null) {
          unawaited(openAppLink(context, state, link));
        } else {
          unawaited(launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication));
        }
      });
      spans.add(
        TextSpan(
          text: url,
          recognizer: tap,
          style: const TextStyle(decoration: TextDecoration.underline),
        ),
      );
      at = match.end;
    }
    if (at < text.length) spans.addAll(_words(text.substring(at)));
    return spans;
  }

  List<InlineSpan> _words(String words) => withCustomEmojis(words, widget.group, 22);

  /// The server's text channel [after] (what follows a #) names: the longest channel name it starts with, ending
  /// where a word does.
  TextChannel? _channelIn(String after) {
    final chat = widget.chat;
    final group = widget.group;
    if (group == null || !chat.isServer) return null;
    final lower = after.toLowerCase();
    TextChannel? best;
    for (final c in group.channels) {
      final name = c.name.toLowerCase();
      if (name.isEmpty || !lower.startsWith(name)) continue;
      if (lower.length > name.length && RegExp(r'[\w-]').hasMatch(lower[name.length])) continue;
      if (best == null || name.length > best.name.length) best = c;
    }
    return best;
  }

  void _openChannel(TextChannel channel) {
    final state = AppScope.of(context);
    if (state.chat?.channelId == channel.id) return;
    openChannel(context, state, channel);
  }
}

/// Resolve only actual @mentions. A role or group ping can be highlighted
/// without a profile to open. Only chat participants and roles make a tag valid.
(bool, User?) _tagTarget(AppState state, ChannelChat chat, String handle) {
  final h = handle.toLowerCase();
  bool named(User u) => u.handle.toLowerCase() == h;
  final group = chat.isServer ? state.group : null;
  final member = chat.isServer
      ? group?.memberByHandle(h)
      : state.listedDm(chat.channelId)?.members.where(named).firstOrNull;
  if (member != null) return (true, member);
  final known = h == handleName(chat.myName).toLowerCase() ||
      (chat.isServer && (h == 'everyone' || h == 'here' || (group?.roles.any((r) => r.name.toLowerCase() == h) ?? false)));
  if (!known) return (false, null);
  final me = state.user;
  return (true, state.friends.friends.where(named).firstOrNull ?? (me != null && named(me) ? me : null));
}

/// The card of someone @mentioned in [chat], with that server (or group chat) so its owner can remove them there.
void _openMentioned(BuildContext context, ChannelChat chat, User person) {
  if (openComProfile(context, person)) return;
  final state = AppScope.of(context);
  unawaited(
    personMenu(
      context,
      state,
      person,
      server: chat.isServer ? state.group : null,
      groupChat: chat.kind == 'group' ? state.listedDm(chat.channelId) : null,
    ),
  );
}

/// "ana is typing" with three bouncing dots, at the bottom of the chat.
class _TypingRow extends StatefulWidget {
  const _TypingRow(this.names, {this.nameOf = shownName, this.arriving = false});
  final List<String> names;

  /// How each shows: in a server, by the nickname they go by there.
  final String Function(String username) nameOf;

  /// A message is sliding in from now on.
  final bool arriving;

  @override
  State<_TypingRow> createState() => _TypingRowState();
}

class _TypingRowState extends State<_TypingRow> {
  // The bouncing dots: a slow clock shared by every chat (30 frames a second, only while they show), not one frame
  // per screen refresh, as each frame redraws the whole window.
  static final dots = SlowClock(const Duration(milliseconds: 1100));

  // What they typed takes this row's place as it goes: the two move as one.
  bool _makesPlace = false;

  @override
  void didUpdateWidget(_TypingRow old) {
    super.didUpdateWidget(old);
    if (widget.names.isEmpty != old.names.isEmpty) _makesPlace = widget.names.isEmpty && widget.arriving;
  }

  @override
  Widget build(BuildContext context) {
    final names = widget.names;
    final label = switch (names.length) {
      0 => '',
      1 => '${widget.nameOf(names[0])} is typing',
      2 => '${widget.nameOf(names[0])} and ${widget.nameOf(names[1])} are typing',
      _ => 'Several people are typing',
    };
    return MotionSize(
      milliseconds: _makesPlace ? ArrivingRow.milliseconds : 200,
      curve: _makesPlace ? ArrivingRow.curve : Motion.resize,
      alignment: Alignment.bottomLeft,
      child: names.isEmpty
          ? const SizedBox(width: double.infinity)
          : Padding(
              padding: const EdgeInsets.fromLTRB(10, 6, 12, 4),
              child: Row(
                children: [
                  RepaintBoundary(
                    child: DecoratedBox(
                      decoration: BoxDecoration(color: _theirBubble, borderRadius: BorderRadius.circular(16)),
                      child: CustomPaint(
                        size: const Size(57, 27),
                        painter: _TypingDots(whileShown(context, dots), Directionality.of(context)),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      label,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12, color: mutedText),
                    ),
                  ),
                ],
              ),
            ),
    );
  }
}

// A tick changes only the three dots, not the layout of the typing bubble.
class _TypingDots extends CustomPainter {
  _TypingDots(Listenable clock, this.direction) : super(repaint: clock);
  final TextDirection direction;

  @override
  void paint(Canvas canvas, Size size) {
    final phase = _TypingRowState.dots.value * 2 * math.pi;
    final paint = Paint()..color = mutedText;
    for (var i = 0; i < 3; i++) {
      final x = (direction == TextDirection.ltr ? i : 2 - i) * 11 + 17.5;
      final lift = 3 * math.max(0, math.sin(phase - i * .9));
      canvas.drawCircle(Offset(x, 13.5 - lift), 3.5, paint);
    }
  }

  @override
  bool shouldRepaint(_TypingDots old) => direction != old.direction;
}

// ---------- The held message ----------
/// What the + in the reactions bar pops with: open every emoji.
const _moreEmoji = '+';

/// Popped by the "Seen" row of a held message of yours: show who has read it.
const _seenList = '_seen';

/// The "Seen" row at the top of a held message's actions (your own messages): how many have read it, with the
/// pictures of the latest few.
class _SeenInfo {
  const _SeenInfo(this.label, this.people, {this.opens = false});
  final String label;

  /// The latest readers' usernames (at most three shown).
  final List<String> people;

  /// Tapping it lists everyone who has read it.
  final bool opens;
}

/// Every emoji in some text, in order (as the server counts them for your recent ones).
// (Put together from parts: the analyzer doesn't know Unicode emoji properties, which Dart and browsers do.)
final _emojiPattern = RegExp(
  [
    r'\p{Regional_Indicator}{2}',
    r'[0-9#*]\uFE0F?\u20E3',
    r'\p{Extended_Pictographic}[\uFE0F\p{Emoji_Modifier}]*(?:\u200D\p{Extended_Pictographic}[\uFE0F\p{Emoji_Modifier}]*)*',
  ].join('|'),
  unicode: true,
);
List<String> emojisIn(String text) => [for (final m in _emojiPattern.allMatches(text)) m[0]!];

enum _HoldAction {
  reply(Icons.undo_rounded),
  forward(Icons.redo_rounded),
  select(Icons.check_circle_outline_rounded),
  copy(Icons.copy_rounded),
  copyLink(Icons.link_rounded),
  translate(Icons.translate_rounded),
  hideTranslation(Icons.translate_rounded),
  copyGif(Icons.gif_box_outlined),
  copyPicture(Icons.image_outlined),
  saveMedia(Icons.download_rounded),
  favouriteGif(Icons.star_border_rounded),
  gifEmoji(Icons.add_reaction_outlined),
  pin(Icons.push_pin_outlined),
  markUnread(Icons.mark_chat_unread_outlined),
  unpin(Icons.push_pin),
  edit(Icons.edit_outlined),
  delete(Icons.delete_outline),
  report(Icons.flag_outlined);

  const _HoldAction(this.icon);
  String label(AppLocalizations strings) => switch (this) {
    _HoldAction.reply => strings.reply,
    _HoldAction.forward => strings.forward,
    _HoldAction.select => strings.select,
    _HoldAction.copy => strings.copy,
    _HoldAction.copyLink => strings.copyLink,
    _HoldAction.translate => strings.translate,
    _HoldAction.hideTranslation => strings.showOriginal,
    _HoldAction.copyGif => strings.copyGif,
    _HoldAction.copyPicture => strings.copyImage,
    _HoldAction.saveMedia => savesToPhotos ? strings.save : strings.download,
    _HoldAction.favouriteGif => strings.favoriteGif,
    _HoldAction.gifEmoji => strings.asEmoji,
    _HoldAction.pin => strings.pin,
    _HoldAction.markUnread => strings.markUnread,
    _HoldAction.unpin => strings.unpin,
    _HoldAction.edit => strings.edit,
    _HoldAction.delete => strings.delete,
    _HoldAction.report => strings.report,
  };
  final IconData icon;
}

/// Over everything while a message is held: the dimmed, blurred chat; the message where it was; the reactions above
/// it and the actions below (above, near the bottom of the screen). Pops with an emoji or a [_HoldAction].
class _HoldLayer extends StatelessWidget {
  const _HoldLayer({
    required this.animation,
    required this.pop,
    required this.rect,
    required this.mine,
    required this.reactions,
    required this.emojis,
    required this.actions,
    this.sent,
    this.seen,
    required this.bubble,
  });
  final Animation<double> animation;

  /// [animation] as everything here follows it, slowing down into place both ways.
  final Animation<double> pop;
  final Rect rect;
  final bool mine;

  /// Your reactions (empty for none); null when the message can't be reacted to.
  final Set<String>? reactions;

  /// The emoji in the bar (your recent ones), with a + after them for any other.
  final List<String> emojis;
  final List<_HoldAction> actions;

  /// When the message was sent, shown at the top of the actions ("Sent today at 14:32").
  final String? sent;

  /// Who has read it, at the top of the actions (your own messages only).
  final _SeenInfo? seen;
  final Widget bubble;

  static const _barHeight = 52.0;
  static const _sentHeight = 30.0;
  static const _seenHeight = 50.0;
  static const _itemHeight = 46.0;
  static const _menuWidth = 210.0;
  static const _gap = 10.0;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, c) => _build(context, c.biggest));

  /// The bar's emojis spring up one after the other, and go with the bar. Android moves the whole bar as one layer;
  /// picking an emoji still bounces it.
  Widget _springIn(int i, Widget choice) => defaultTargetPlatform == TargetPlatform.android
      ? choice
      : EasedMotion(
          animation: animation,
          curve: Interval(math.min(.06 + i * .04, .36), 1, curve: _spring),
          reverseCurve: const Threshold(0),
          builder: (context, grown, child) =>
              ScaleTransition(scale: grown.drive(Tween<double>(begin: .65, end: 1)), child: child),
          child: choice,
        );

  // [screen]: the page layer's size, which on a PC is the window less its title bar.
  Widget _build(BuildContext context, Size screen) {
    final padding = MediaQuery.paddingOf(context);
    final top0 = padding.top + 12, bottom0 = screen.height - padding.bottom - 12;
    final barH = reactions == null ? 0.0 : _barHeight + _gap;
    final fullMenuH = actions.isEmpty
        ? 0.0
        : actions.length * _itemHeight + (sent == null ? 0 : _sentHeight) + (seen == null ? 0 : _seenHeight + 9) + 12 + _gap;
    final h = rect.height;
    // A short screen (a phone on its side, half a split screen) hasn't room for every action: they scroll there.
    final menuH = math.min(fullMenuH, math.max(bottom0 - top0 - barH - math.min(h, 40), _itemHeight * 2));

    // As on an iPhone: the message stays where it was, with the reactions above and the menu below; near the bottom
    // the menu goes above instead. Only when neither fits does it move (shrinking a very tall one).
    var scale = 1.0, bubbleTop = rect.top, menuAbove = false;
    double barTop, menuTop;
    if (rect.top - barH >= top0 && rect.top + h + menuH <= bottom0) {
      barTop = rect.top - barH;
      menuTop = rect.top + h + _gap;
    } else if (rect.top - barH - menuH >= top0 && rect.top + h <= bottom0) {
      menuAbove = true;
      barTop = rect.top - barH;
      menuTop = barTop - menuH;
    } else {
      scale = math.max(.1, math.min(1, (bottom0 - top0 - barH - menuH) / h));
      final total = barH + h * scale + menuH;
      barTop = math.max(math.min(rect.top - barH, bottom0 - total), top0);
      bubbleTop = barTop + barH;
      menuTop = bubbleTop + h * scale + _gap;
    }
    final width = rect.width * scale;
    final left = mine ? rect.right - width : rect.left;
    double side(double w) => mine
        ? math.max(12, math.min(left + width - w, screen.width - 12 - w))
        : math.min(screen.width - 12 - w, math.max(12, left));

    final springy = Tween<double>(begin: .88, end: 1).animate(pop);
    // Avoid sampling the entire chat and then blurring it again under each moving panel on Android.
    final android = defaultTargetPlatform == TargetPlatform.android;
    // Phones draw the letters and emojis of a panel from their fonts again at every size it passes through, so there
    // the panel is drawn at its own size and that picture grows. (Inside the fade, which then costs no layer of its
    // own.) Not the message: a tall one would need a picture larger than the screen.
    final phone = !kIsWeb && (android || defaultTargetPlatform == TargetPlatform.iOS);
    final asPicture = phone ? FilterQuality.medium : null;
    final barWidth = (emojis.length + 1) * 44.0 + 12;

    return Material(
      type: MaterialType.transparency,
      child: Stack(
        children: [
          // The chat behind, blurred and lightly dimmed. A tap here puts the message back. Its colours are made a
          // little richer (as on an iPhone): a heavy black wash over the blur turned it grey and muddy. It's the only
          // blur here: the panels lie over it, and one of their own would only blur the same chat once more, at every
          // frame, and not until they've faded in, so they changed their look in the last frame.
          Positioned.fill(
            child: GestureDetector(
              onTap: () => Navigator.pop(context),
              child: android
                  ? FadeTransition(opacity: pop, child: const ColoredBox(color: Colors.black54))
                  : AnimatedBuilder(
                    animation: pop,
                    builder: (context, _) => LargeBlur(child: BackdropFilter(
                      filter: ImageFilter.compose(
                        outer: saturate(1 + .6 * pop.value),
                        inner: ImageFilter.blur(
                          sigmaX: 12 * pop.value,
                          sigmaY: 12 * pop.value,
                          tileMode: TileMode.mirror,
                        ),
                      ),
                      child: ColoredBox(color: Colors.black.withValues(alpha: .2 * pop.value)),
                    )),
                  ),
            ),
          ),
          // The message, lifting out with a small pop from where it was.
          // A hair wider than it was, so its words never wrap differently.
          Positioned(
            left: mine ? left - 1 : left,
            top: bubbleTop,
            width: rect.width + 1,
            child: MatrixTransition(
              animation: pop,
              alignment: Alignment.topLeft,
              onTransform: (t) {
                final lift = 1 + .04 * math.sin(math.pi * t.clamp(0, 1));
                final zoom = (scale + (1 - scale) * (1 - t)) * lift;
                return Matrix4.translationValues((rect.left - left) * (1 - t), (rect.top - bubbleTop) * (1 - t), 0)
                  ..scaleByDouble(zoom, zoom, 1, 1);
              },
              child: IgnorePointer(
                child: Align(
                  alignment: mine ? Alignment.topRight : Alignment.topLeft,
                  child: android
                      ? AnimateAfterTransition(animation: animation, child: RepaintBoundary(child: bubble))
                      : bubble,
                ),
              ),
            ),
          ),
          if (reactions != null)
            Positioned(
              left: side(barWidth),
              top: barTop,
              child: FadeTransition(
                opacity: pop,
                child: ScaleTransition(
                  scale: springy,
                  alignment: mine ? Alignment.bottomRight : Alignment.bottomLeft,
                  filterQuality: asPicture,
                  child: Glass(
                    blur: !android,
                    over: true,
                    radius: 26,
                    child: Container(
                      height: _barHeight,
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          for (var i = 0; i <= emojis.length; i++)
                            _springIn(
                              i,
                              _ReactionChoice(
                                emoji: i < emojis.length ? emojis[i] : null,
                                picked: i < emojis.length && reactions!.contains(emojis[i]),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          if (actions.isNotEmpty)
            Positioned(
              left: side(_menuWidth),
              top: menuTop,
              width: _menuWidth,
              height: menuH < fullMenuH ? menuH - _gap : null,
              child: FadeTransition(
                opacity: pop,
                child: ScaleTransition(
                  scale: springy,
                  alignment: Alignment(mine ? 1 : -1, menuAbove ? 1 : -1),
                  filterQuality: asPicture,
                  child: Glass(
                    blur: !android,
                    over: true,
                    radius: 16,
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: ListView(
                      primary: false,
                      shrinkWrap: true,
                      padding: EdgeInsets.zero,
                      addRepaintBoundaries: false,
                      children: [
                        if (sent != null)
                          SizedBox(
                            height: _sentHeight,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 16),
                              child: Align(
                                alignment: Alignment.centerLeft,
                                child: Text(
                                  sent!,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 12.5, color: Colors.white54),
                                ),
                              ),
                            ),
                          ),
                        if (seen != null) ...[
                          _SeenRow(seen!, height: _seenHeight),
                          const Divider(height: 9, thickness: 1, indent: 12, endIndent: 12, color: Colors.white12),
                        ],
                        for (final a in actions)
                          InkWell(
                            onTap: () => Navigator.pop(context, a),
                            child: SizedBox(
                              height: _itemHeight,
                              child: Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 16),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        a.label(context.l10n),
                                        style: TextStyle(
                                          fontSize: 15.5,
                                          color: a == _HoldAction.delete || a == _HoldAction.report
                                              ? danger
                                              : Colors.white,
                                        ),
                                      ),
                                    ),
                                    Icon(
                                      a.icon,
                                      size: 20,
                                      color: a == _HoldAction.delete || a == _HoldAction.report
                                          ? danger
                                          : Colors.white70,
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// "✓✓ 3 Seen" with the latest readers' pictures overlapping on the right; tapping it lists them all.
class _SeenRow extends StatelessWidget {
  const _SeenRow(this.seen, {required this.height});
  final _SeenInfo seen;
  final double height;

  @override
  Widget build(BuildContext context) {
    final shown = seen.people.take(3).toList();
    const size = 24.0, overlap = 9.0;
    final row = SizedBox(
      height: height,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(
          children: [
            Icon(
              seen.people.isEmpty ? Icons.done_rounded : Icons.done_all_rounded,
              size: 19,
              color: Colors.white70,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                seen.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 15, color: seen.people.isEmpty ? Colors.white60 : Colors.white),
              ),
            ),
            if (shown.isNotEmpty)
              SizedBox(
                width: size + (shown.length - 1) * (size - overlap),
                height: size,
                child: Stack(
                  children: [
                    // The newest reader on top, at the right.
                    for (var i = shown.length - 1; i >= 0; i--)
                      Positioned(
                        right: i * (size - overlap),
                        child: Container(
                          decoration: const BoxDecoration(shape: BoxShape.circle, color: Color(0xFF1C1D22)),
                          padding: const EdgeInsets.all(1.5),
                          child: Avatar(shown[i], size: size - 3),
                        ),
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
    if (!seen.opens) return row;
    return InkWell(onTap: () => Navigator.pop(context, _seenList), child: row);
  }
}

/// Everyone who has read a message of yours, the latest first, with when (where it's known for this message).
class _SeenSheet extends StatelessWidget {
  const _SeenSheet({required this.message, required this.chat, required this.nameOf});
  final ChatMessage message;
  final ChannelChat chat;
  final String Function(String username) nameOf;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([chat, chat.receiptChanges]),
      builder: (context, _) {
        final readers = chat.seenBy(message);
        return SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .6),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
                  child: Text(
                    readers.isEmpty ? 'Seen by' : 'Seen by ${readers.length}',
                    style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
                  ),
                ),
                if (readers.isEmpty)
                  const Padding(
                    padding: EdgeInsets.all(24),
                    child: Text('Nobody has seen it yet', textAlign: TextAlign.center, style: TextStyle(color: mutedText)),
                  ),
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    padding: const EdgeInsets.only(bottom: 12),
                    children: [
                      for (final r in readers)
                        ListTile(
                          leading: Avatar(r.username, size: 36),
                          title: Text(nameOf(r.username), maxLines: 1, overflow: TextOverflow.ellipsis),
                          // Their read time is when they read up to where they are now: it's this message's only
                          // while that's still this one.
                          subtitle: r.seq == message.seq && r.at != null
                              ? Text(ChannelChat.readAtLabel(r.at), style: const TextStyle(color: mutedText))
                              : null,
                          trailing: const Icon(Icons.done_all_rounded, size: 18, color: mutedText),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// One emoji in the reactions bar: springs in, and gives a little bounce when picked.
class _ReactionChoice extends StatefulWidget {
  const _ReactionChoice({required this.emoji, required this.picked});

  /// Null for the + that opens every emoji.
  final String? emoji;
  final bool picked;

  @override
  State<_ReactionChoice> createState() => _ReactionChoiceState();
}

class _ReactionChoiceState extends State<_ReactionChoice> with SingleTickerProviderStateMixin {
  AnimationController? bounce;
  bool chosen = false;

  @override
  void dispose() {
    bounce?.dispose();
    super.dispose();
  }

  Future<void> _pick() async {
    if (chosen) return;
    setState(() => chosen = true);
    unawaited(HapticFeedback.selectionClick());
    if (!MediaQuery.disableAnimationsOf(context)) {
      final controller = bounce = AnimationController(vsync: this, duration: const Duration(milliseconds: 260));
      await controller.forward();
    }
    if (mounted) Navigator.pop(context, widget.emoji ?? _moreEmoji);
  }

  @override
  Widget build(BuildContext context) {
    final picked = widget.picked != chosen;
    return AnimatedBuilder(
      animation: bounce ?? kAlwaysDismissedAnimation,
      builder: (context, child) => Transform.scale(
        scale: 1 + .45 * math.sin(math.pi * (bounce?.value ?? 0)),
        child: child,
      ),
      child: Tooltip(
        message: widget.emoji == null ? 'More emoji' : (widget.picked ? 'Take it off' : 'React ${widget.emoji}'),
        child: InkResponse(
          onTap: _pick,
          radius: 22,
          child: Container(
            width: 40,
            height: 40,
            margin: const EdgeInsets.symmetric(horizontal: 2),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: picked ? accent.withValues(alpha: .28) : Colors.transparent,
            ),
            child: widget.emoji == null
                ? const Icon(Icons.add_rounded, size: 26, color: Colors.white)
                : EmojiGlyph(widget.emoji!, size: 26, group: AppScope.of(context).group),
          ),
        ),
      ),
    );
  }
}

/// A round smiley button beside the message box that opens a grid of emoji to add to the message.
class _EmojiButton extends StatefulWidget {
  const _EmojiButton({required this.onPick, this.group});
  final ValueChanged<String> onPick;

  /// Its own emojis come first.
  final Group? group;

  @override
  State<_EmojiButton> createState() => _EmojiButtonState();
}

class _EmojiButtonState extends State<_EmojiButton> {
  final menu = MenuController();

  Future<void> _more() async {
    menu.close();
    final picked = await pickEmoji(context, group: widget.group, custom: true);
    if (picked != null) widget.onPick(picked);
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 42,
      height: 42,
      child: MenuAnchor(
        controller: menu,
        style: MenuStyle(
          // Solid, whatever the look: the messages behind mustn't show through the emojis.
          backgroundColor: WidgetStatePropertyAll(Color.alphaBlend(panelColor, const Color(0xFF111216))),
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
              side: const BorderSide(color: _theirBorder),
            ),
          ),
          padding: const WidgetStatePropertyAll(EdgeInsets.all(8)),
        ),
        menuChildren: [PanelEntrance(child: _QuickEmojis(group: widget.group, onPick: widget.onPick, onMore: _more))],
        builder: (context, controller, _) => _SmoothCircleButton(
          onPressed: () => controller.isOpen ? controller.close() : controller.open(),
          child: const Icon(Icons.sentiment_satisfied_alt_outlined, size: 22, semanticLabel: 'Emojis'),
        ),
      ),
    );
  }
}

/// What the smiley button opens: a search, your favourites, the server's own emojis and the usual ones.
class _QuickEmojis extends StatefulWidget {
  const _QuickEmojis({required this.group, required this.onPick, required this.onMore});
  final Group? group;
  final ValueChanged<String> onPick;
  final VoidCallback onMore;

  @override
  State<_QuickEmojis> createState() => _QuickEmojisState();
}

class _QuickEmojisState extends State<_QuickEmojis> {
  static const _emoji = [
    '😂', '😭', '😍', '🥰', '😊', '😅', '😎', '🤔', //
    '😮', '😢', '😡', '🥲', '😴', '🤯', '🙃', '😏',
    '👍', '👎', '👏', '🙏', '💪', '👀', '🤝', '✌️',
    '❤️', '🔥', '✨', '🎉', '💯', '🎮', '🏆', '💀',
  ];
  final search = TextEditingController();

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  static bool get _touch =>
      defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS;

  Widget _cell(String code, Widget face) => EmojiCell(code: code, onPick: () => widget.onPick(code), child: face);

  Widget _title(String text) => Padding(
    padding: const EdgeInsets.fromLTRB(6, 6, 6, 4),
    child: Text(
      text,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(color: mutedText, fontSize: 12, fontWeight: FontWeight.w600),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final group = widget.group;
    final own = group?.emojis ?? const <CustomEmoji>[];
    return SizedBox(
      width: 8 * 40,
      child: ListenableBuilder(
        listenable: Listenable.merge([state, search]),
        builder: (context, _) {
          final query = search.text.trim();
          final favorites = [
            for (final code in state.favoriteEmojis)
              if (emojiFace(code, group, size: 22) != null) code,
          ];
          final found = query.isEmpty
              ? const <Object>[]
              : searchEmojis(query, group, limit: 40, anywhere: state.myEmojis);
          final mine = state.myEmojis.mine;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(2, 0, 2, 4),
                child: TextField(
                  controller: search,
                  // With a keyboard, typing straight away searches (on phones it would pop the keyboard up).
                  autofocus: !_touch,
                  style: const TextStyle(fontSize: 14),
                  decoration: InputDecoration(
                    isDense: true,
                    floatingLabelBehavior: FloatingLabelBehavior.never,
                    hintText: 'Search emoji',
                    prefixIcon: const Icon(Icons.search, size: 20),
                    suffixIcon: query.isEmpty
                        ? null
                        : IconButton(
                            tooltip: 'Clear',
                            icon: const Icon(Icons.close, size: 18),
                            onPressed: search.clear,
                          ),
                    filled: true,
                    fillColor: surfaceColor.withValues(alpha: 1),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide.none),
                  ),
                ),
              ),
              if (query.isNotEmpty)
                found.isEmpty
                    ? Padding(
                        padding: const EdgeInsets.all(16),
                        child: Text('No emoji called “$query”.', style: const TextStyle(color: mutedText)),
                      )
                    : ConstrainedBox(
                        constraints: const BoxConstraints(maxHeight: 200),
                        child: SingleChildScrollView(
                          child: Wrap(
                            children: [
                              for (final e in found)
                                switch (e) {
                                  CustomEmoji own => _cell(own.code, CustomEmojiImage(own, size: 26)),
                                  _ => _cell(e as String, emojiFace(e, group, size: 22)!),
                                },
                            ],
                          ),
                        ),
                      )
              else ...[
                if (favorites.isNotEmpty) ...[
                  _title('Favourites'),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 120),
                    child: SingleChildScrollView(
                      child: Wrap(
                        children: [for (final code in favorites) _cell(code, emojiFace(code, group, size: 22)!)],
                      ),
                    ),
                  ),
                  const Divider(height: 12),
                ],
                if (own.isNotEmpty) ...[
                  _title(group!.name),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 120),
                    child: SingleChildScrollView(
                      child: Wrap(children: [for (final e in own) _cell(e.code, CustomEmojiImage(e, size: 26))]),
                    ),
                  ),
                  const Divider(height: 12),
                ],
                if (mine.isNotEmpty) ...[
                  _title('Your emojis'),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 120),
                    child: SingleChildScrollView(
                      child: Wrap(children: [for (final e in mine) _cell(e.token, CustomEmojiImage(e, size: 26))]),
                    ),
                  ),
                  const Divider(height: 12),
                ],
                Wrap(children: [for (final e in _emoji) _cell(e, Text(e, style: const TextStyle(fontSize: 22)))]),
              ],
              Row(
                children: [
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(left: 6),
                      child: Text(
                        _touch ? 'Hold an emoji to favourite it' : 'Right-click an emoji to favourite it',
                        style: const TextStyle(color: mutedText, fontSize: 11.5),
                      ),
                    ),
                  ),
                  TextButton.icon(
                    onPressed: widget.onMore,
                    icon: const Icon(Icons.add_reaction_outlined, size: 18),
                    label: const Text('More emoji'),
                  ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Whether [text] @mentions [username].
bool _mentions(String text, String username) => RegExp(
  '(?<![\\w@])@${RegExp.escape(username)}(?![A-Za-z0-9_]|\\.[A-Za-z0-9_])',
  caseSensitive: false,
).hasMatch(text);

/// A picture in a message, sized from its width and height so the chat doesn't jump while it loads. Tap to see it big.
class _PictureView extends StatefulWidget {
  const _PictureView(this.message, {super.key, required this.api, this.tile, this.album = const [], this.orElse});
  final ChatMessage message;
  final Api api;

  /// In an album: its pictures (this one among them), to go from one to the next when it's shown big.
  final List<ChatMessage> album;

  /// In an album: the tile it fills (cropped to fit), instead of its own shape.
  final Size? tile;

  /// Shown instead when it can't be, for a picture sent as a file: only its name said it's a picture, so its bytes are
  /// looked at first (and its size read from them when it isn't known).
  final Widget? orElse;

  @override
  State<_PictureView> createState() => _PictureViewState();
}

class _PictureViewState extends State<_PictureView> {
  bool _waiting = false;
  bool _failed = false; // [_PictureView.orElse] shows instead

  /// The sizes read from pictures sent as files, by id: scrolled back to, their place is right before they're loaded
  /// again, so the chat doesn't jump.
  static final _read = <String, (int, int)>{};

  /// After this frame: something about the picture was only found out while it was being built.
  void _afterFrame(VoidCallback change) => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (mounted) setState(change);
  });

  /// Whether a picture sent as a file, once loaded, can be shown at the size its place has.
  bool _ready(Uint8List? bytes, {required bool placed}) {
    final size = bytes == null ? null : shownFileSize(bytes);
    if (size == null) {
      _afterFrame(() => _failed = true);
      return false;
    }
    if (placed) return true;
    _read[widget.message.picture!.id] = size;
    if (_read.length > 500) _read.remove(_read.keys.first);
    _afterFrame(() {});
    return false;
  }

  void _resumePicture() {
    if (chatScrolling.value) return;
    chatScrolling.removeListener(_resumePicture);
    _waiting = false;
    if (loading == null) setState(() {});
  }

  @override
  void dispose() {
    if (_waiting) chatScrolling.removeListener(_resumePicture);
    _growing?.cancel();
    _likely?.cancel();
    super.dispose();
  }

  Future<Uint8List?>? loading;

  /// How wide a copy it was loaded for, and the one that came later for a bigger place: until then the first one shows.
  int _width = 0;
  Uint8List? _bigger;
  Timer? _growing;

  Future<Uint8List?> _load(int width) {
    final outgoing = widget.message.outgoing;
    if (outgoing != null) return loading ??= keepSettled(Future.value(outgoing.bytes));
    final sent = widget.message.picture!;
    _width = width;
    // One sent as a file is looked at itself first.
    return loading ??= widget.orElse != null
        ? Pictures.instance.load(widget.api, sent)
        : Pictures.instance.preview(widget.api, sent, width);
  }

  /// The window (or the chat in it) was made wider: a wider copy, once that's over.
  void _grow(int width) {
    if (width <= _width) return;
    final before = _width;
    _width = width;
    _growing?.cancel();
    _growing = Timer(const Duration(milliseconds: 250), () async {
      final sent = widget.message.picture!;
      final bytes = await Pictures.instance.preview(widget.api, sent, width);
      if (!mounted || _width != width || widget.message.picture?.id != sent.id) return;
      bytes == null ? _width = before : setState(() => _bigger = bytes);
    });
  }

  /// The mouse is on it, or a finger: it may be opened, so the picture itself starts loading. Not of each one that only
  /// passes under the mouse.
  Timer? _likely;
  void _mayOpen(Uint8List shown, Duration after) {
    _likely?.cancel();
    if (!Pictures.isCopy(shown)) return;
    final sent = widget.message.picture!;
    _likely = Timer(after, () {
      if (!chatScrolling.value) unawaited(Pictures.instance.load(widget.api, sent));
    });
  }

  @override
  void didUpdateWidget(_PictureView old) {
    super.didUpdateWidget(old);
    if (old.api != widget.api || old.message.picture?.id != widget.message.picture?.id ||
        !identical(old.message.outgoing, widget.message.outgoing) && widget.message.outgoing != null) {
      loading = null;
      _failed = false;
      _width = 0;
      _bigger = null;
      _growing?.cancel();
      _likely?.cancel();
    }
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.message, orElse = widget.orElse;
    if (_failed && orElse != null) return orElse;
    final given = m.outgoing != null ? (m.outgoing!.width, m.outgoing!.height) : (m.picture!.width, m.picture!.height);
    // A picture sent as a file before the server kept its size: read from it once it's loaded, a wide place until then.
    final known = given.$1 > 0 && given.$2 > 0 ? given : _read[m.picture?.id];
    final width = (known?.$1 ?? 320).toDouble(), height = (known?.$2 ?? 180).toDouble();
    return LayoutBuilder(
      builder: (context, constraints) {
        // A preview at its own size, at most 400 wide (and 70% of the chat, the bubble's limit) and 320 tall, like a
        // link card. Tap it for the full picture.
        final most = math.min(constraints.maxWidth, 400.0);
        final scale = math.min(1.0, math.min(most / width, 320 / height));
        final size = widget.tile ?? Size(math.max(width * scale, 90), math.max(height * scale, 60));
        final pixels = (math.max(size.width / width, size.height / height) *
                width *
                MediaQuery.devicePixelRatioOf(context))
            .ceil();
        final copy = previewCopy(pixels);
        final available = loading != null || m.outgoing != null || Pictures.instance.hasPreview(m.picture!, copy);
        // Preserve the exact layout during a fling. Rows that leave the
        // viewport before it settles never start a download.
        if (_touchDevice && !available &&
            chatScrolling.value && Scrollable.recommendDeferredLoadingForContext(context)) {
          if (!_waiting) {
            _waiting = true;
            chatScrolling.addListener(_resumePicture);
          }
          return SizedBox.fromSize(size: size, child: const ColoredBox(color: Colors.black26));
        }
        return ClipRRect(
          borderRadius: BorderRadius.circular(widget.tile == null ? 9 : 6),
          child: SizedBox.fromSize(
            size: size,
            child: PreviewBytes(
              key: ValueKey((widget.api, m.picture?.id ?? m.outgoing)),
              available: available,
              load: () => _load(copy),
              builder: (context, snapshot) {
                final bytes = m.outgoing?.bytes ?? _bigger ?? snapshot.data;
                if (orElse != null && (bytes != null || snapshot.connectionState == ConnectionState.done) &&
                    !_ready(bytes, placed: known != null)) {
                  return const ColoredBox(color: Colors.black26);
                }
                if (bytes == null) {
                  return ColoredBox(
                    color: Colors.black26,
                    child: Center(
                      child: snapshot.connectionState == ConnectionState.done
                          ? const Icon(Icons.broken_image_outlined, color: mutedText)
                          : snapshot.connectionState == ConnectionState.none
                          ? null
                          : const SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2)),
                    ),
                  );
                }
                final isCopy = Pictures.isCopy(bytes);
                if (isCopy) _grow(copy);
                final view = GestureDetector(
                  onTapDown: (_) => _mayOpen(bytes, Duration.zero),
                  onTap: () => showPictureFull(
                    context,
                    bytes,
                    api: widget.api,
                    pictureId: m.picture?.id,
                    whole: isCopy ? () => _loadPicture(widget.api, m) : null,
                    size: Size(width, height),
                    gallery: [for (final part in widget.album) _fullItem(widget.api, part)],
                    index: widget.album.indexOf(m),
                  ),
                  child: MouseRegion(
                    cursor: SystemMouseCursors.zoomIn,
                    onEnter: (_) => _mayOpen(bytes, const Duration(milliseconds: 100)),
                    onExit: (_) => _likely?.cancel(),
                    // Decoded only as big as it's shown (it fills [size]), not at the picture's full size: a
                    // full-size photo takes tens of MB of memory each.
                    child: chatPreviewImage(
                      bytes,
                      pixels,
                      fit: BoxFit.cover,
                      errorBuilder: orElse == null ? null : (_, _, _) {
                        _afterFrame(() => _failed = true);
                        return const SizedBox.shrink();
                      },
                    ),
                  ),
                );
                // A GIF sent as a picture gets the star GIF links have, to favourite it.
                final sent = m.picture;
                return sent != null && pictureType(bytes) == 'image/gif'
                    ? GifFavouriteStar.picture(api: widget.api, picture: (sent.id, bytes), child: view)
                    : view;
              },
            ),
          ),
        );
      },
    );
  }
}

/// A picture message's bytes: the one being sent, or the sent one (from the cache or the server).
Future<Uint8List?> _loadPicture(Api api, ChatMessage m) {
  final outgoing = m.outgoing;
  if (outgoing != null) return Future.value(outgoing.bytes);
  final picture = m.picture;
  return picture == null ? Future.value() : Pictures.instance.load(api, picture);
}

/// One of an album's pictures, to show big: until it's here, the copy its tile shows.
PictureFullItem _fullItem(Api api, ChatMessage m) {
  final picture = m.picture;
  return PictureFullItem(
    () => _loadPicture(api, m),
    pictureId: picture?.id,
    small: picture == null ? null : () => Pictures.instance.copyOf(picture.id),
    size: picture == null ? null : Size(picture.width.toDouble(), picture.height.toDouble()),
  );
}

/// Several pictures and videos sent in one message, in a grid of squares (each cropped to fill its square). Each opens big (or plays) as it does on its own.
class _Album extends StatelessWidget {
  const _Album(this.message, {required this.api});
  final ChatMessage message;
  final Api api;

  @override
  Widget build(BuildContext context) {
    final parts = [message, ...message.more];
    final photos = [for (final part in parts) if (!part.hasVideo) part];
    return LayoutBuilder(
      builder: (context, constraints) {
        const gap = 4.0;
        // As wide as a single picture's preview at most (400), within the bubble (70% of the chat).
        final width = math.min(constraints.maxWidth, 400.0);
        // A tidy grid of squares: two across for 2 and 4, three across otherwise.
        final across = parts.length == 2 || parts.length == 4 ? 2 : 3;
        final side = ((width - gap * (across - 1)) / across).floorToDouble();
        return SizedBox(
          width: side * across + gap * (across - 1),
          child: Wrap(
            spacing: gap,
            runSpacing: gap,
            children: [
              for (final (i, part) in parts.indexed)
                if (part.hasVideo)
                  ChatVideo(part, api: api, tile: Size.square(side), key: ValueKey((message.rowId, i)))
                else
                  _PictureView(part, api: api, tile: Size.square(side), album: photos, key: ValueKey((message.rowId, i))),
            ],
          ),
        );
      },
    );
  }

}

/// A round outlined button beside the message box.
class _RoundButton extends StatelessWidget {
  const _RoundButton({required this.icon, required this.tooltip, required this.onPressed});
  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => SnowLedge(
    radius: 21,
    child: Tooltip(
      message: tooltip,
      excludeFromSemantics: true,
      child: _SmoothCircleButton(
        onPressed: onPressed,
        child: Semantics(label: tooltip, child: MotionIcon(icon, size: 22)),
      ),
    ),
  );
}

/// A 42-pixel round button (the composer's +, GIF and emoji buttons) whose fill and ring are painted with a soft
/// one-pixel edge, so the circle looks smooth even where the renderer draws round shapes without antialiasing
/// (they came out jagged on Windows).
class _SmoothCircleButton extends StatelessWidget {
  const _SmoothCircleButton({required this.onPressed, required this.child});
  final VoidCallback? onPressed;
  final Widget child;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 42,
    height: 42,
    child: OutlinedButton(
      onPressed: onPressed,
      clipBehavior: Clip.none,
      style: OutlinedButton.styleFrom(
        padding: EdgeInsets.zero,
        minimumSize: const Size(42, 42),
        shape: const CircleBorder(),
        side: BorderSide.none,
        backgroundColor: Colors.transparent,
        disabledBackgroundColor: Colors.transparent,
        overlayColor: Colors.transparent,
        foregroundColor: accent,
        // Use the button's own states. Listening to a child controller would trigger a rebuild
        // during layout when editing disables the attachment and GIF buttons.
        backgroundBuilder: (context, states, child) {
          final disabled = states.contains(WidgetState.disabled);
          var fill = Colors.white.withValues(alpha: disabled ? .05 : .11);
          if (!disabled && states.contains(WidgetState.pressed)) {
            fill = Color.alphaBlend(Colors.black.withValues(alpha: .14), fill);
          } else if (!disabled && (states.contains(WidgetState.hovered) || states.contains(WidgetState.focused))) {
            fill = Colors.white.withValues(alpha: .18);
          }
          return CustomPaint(
            painter: _SmoothCirclePainter(fill: fill, ring: _theirBorder, ratio: MediaQuery.devicePixelRatioOf(context)),
            child: child,
          );
        },
      ),
      child: child,
    ),
  );
}

class _SmoothCirclePainter extends CustomPainter {
  const _SmoothCirclePainter({required this.fill, required this.ring, required this.ratio});
  final Color fill, ring;
  final double ratio; // device pixels per logical pixel

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final r = size.shortestSide / 2;
    final px = 1 / ratio; // one device pixel
    final outer = r + px; // the gradient reaches a pixel past the edge, so the edge fades over one pixel
    double at(double d) => (d / outer).clamp(0.0, 1.0);
    const ringWidth = 1.0;
    final clear = ring.withValues(alpha: 0);
    // A square painted with a radial gradient: squares need no antialiasing, and the gradient's steps make the
    // circle's edge (and the ring's inner edge) one smooth pixel wide.
    final shader = RadialGradient(
      colors: [fill, fill, ring, ring, clear],
      stops: [0, at(r - ringWidth - px / 2), at(r - ringWidth + px / 2), at(r - px / 2), at(r + px / 2)],
    ).createShader(Rect.fromCircle(center: center, radius: outer));
    canvas.drawRect(Rect.fromCircle(center: center, radius: outer), Paint()..shader = shader);
  }

  @override
  bool shouldRepaint(_SmoothCirclePainter old) => old.fill != fill || old.ring != ring || old.ratio != ratio;
}

/// Channels with something else instead of messages (tickets, clips to guess, matchmaking): the server refuses messages
/// there, whoever may post in them.
bool _takesNoMessages(TextChannel c) => c.kind == 'tickets' || c.kind == 'guess' || c.isCom;

/// Where to forward a message: your DMs and group chats, then the channels of each of your servers (those you can
/// write in), with a search box to find one quickly.
class _ForwardDialog extends StatefulWidget {
  const _ForwardDialog({required this.state, required this.from, required this.myId});
  final AppState state;
  final String from; // the chat it's in now (not offered)
  final String myId;

  @override
  State<_ForwardDialog> createState() => _ForwardDialogState();
}

class _ForwardDialogState extends State<_ForwardDialog> {
  final search = TextEditingController();
  List<Group> servers = [];
  bool loading = true;

  @override
  void initState() {
    super.initState();
    search.addListener(() => setState(() {}));
    unawaited(_load());
  }

  Future<void> _load() async {
    final state = widget.state;
    final loaded = await Future.wait([
      for (final g in state.groups) state.groupFor(g.id).then<Group?>((g) => g).catchError((Object _) => null),
    ]);
    if (!mounted) return;
    setState(() {
      servers = loaded.nonNulls.toList();
      loading = false;
    });
  }

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  bool _matches(String text) {
    final q = search.text.trim().toLowerCase();
    return q.isEmpty || text.toLowerCase().contains(q);
  }

  @override
  Widget build(BuildContext context) {
    final dms = [
      for (final dm in widget.state.dms)
        if (dm.channelId != widget.from && _matches(dm.title)) dm,
    ];
    final newFriends = [
      for (final friend in widget.state.friends.friends)
        if (!widget.state.dms.any((d) => !d.isGroup && d.members.any((m) => m.id == friend.id)) &&
            (_matches(friend.name) || _matches(friend.username)))
          friend,
    ];
    final places = <Widget>[
      if (dms.isNotEmpty || newFriends.isNotEmpty) const _ForwardHeading('Direct messages'),
      for (final dm in dms)
        ListTile(
          leading: DmAvatar(dm, myId: widget.myId, size: 34),
          title: Text(dm.title, overflow: TextOverflow.ellipsis),
          onTap: () => Navigator.pop(context, (dm.channelId, dm.title)),
        ),
      // Friends you haven't messaged yet: their DM starts when you pick them.
      for (final friend in newFriends)
        ListTile(
          leading: Avatar(friend.username, size: 34),
          title: Text(friend.name, overflow: TextOverflow.ellipsis),
          onTap: () async {
            try {
              final dm = await widget.state.dmWithUser(friend.id);
              // Tapped twice, or something else picked while it started: this window is already closing, and a
              // second pop would close the page under it.
              if (context.mounted && (ModalRoute.of(context)?.isCurrent ?? true)) {
                Navigator.pop(context, (dm.channelId, dm.title));
              }
            } catch (e) {
              if (context.mounted) showError(context, e);
            }
          },
        ),
      for (final server in servers)
        ...() {
          final channels = [
            for (final c in server.channels)
              if (c.id != widget.from && c.canSend && !_takesNoMessages(c) && (_matches(c.name) || _matches(server.name))) c,
          ];
          return [
            if (channels.isNotEmpty) _ForwardHeading(server.name),
            for (final c in channels)
              ListTile(
                // The server's picture and name on each channel, so it's clear where it is once its heading has
                // scrolled away (servers often have channels with the same names).
                leading: ServerAvatar(server.id, server.name, icon: server.icon, size: 34),
                // The channel's own icon (# for a normal one, its kind's for tickets, updates and so on), as in the
                // channel list, so two channels with the same name can be told apart.
                title: Row(
                  children: [
                    Icon(channelIcon(c), size: 16, color: mutedText),
                    const SizedBox(width: 4),
                    Expanded(child: Text(c.name, overflow: TextOverflow.ellipsis)),
                  ],
                ),
                subtitle: Text(
                  server.name,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12, color: mutedText),
                ),
                onTap: () => Navigator.pop(context, (c.id, '#${c.name} in ${server.name}')),
              ),
          ];
        }(),
    ];
    return AlertDialog(
      title: const Text('Forward to…'),
      contentPadding: const EdgeInsets.fromLTRB(0, 12, 0, 8),
      content: SizedBox(
        width: 420,
        height: 460,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: TextField(
                controller: search,
                autofocus: true,
                decoration: const InputDecoration(
                  prefixIcon: Icon(Icons.search),
                  floatingLabelBehavior: FloatingLabelBehavior.never,
                  hintText: 'Search people, servers and channels',
                  isDense: true,
                ),
              ),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: places.isEmpty
                  ? Center(
                      child: loading
                          ? const CircularProgressIndicator()
                          : const Text('Nothing found.', style: TextStyle(color: mutedText)),
                    )
                  : ListView(children: places),
            ),
          ],
        ),
      ),
      actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel'))],
    );
  }
}

class _ForwardHeading extends StatelessWidget {
  const _ForwardHeading(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(24, 12, 24, 4),
    child: Text(
      text.toUpperCase(),
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, letterSpacing: .6, color: mutedText),
    ),
  );
}

/// Server commands require [permission], or levels enabled for /levels.
class _Command {
  const _Command(this.name, this.args, this.about, this.permission, this.icon);
  final String name;

  /// What goes after it, as shown in the list.
  final String args;
  final String about;
  final String permission;
  final IconData icon;
}

const _serverCommands = [
  _Command('levels', '', 'See the server’s leaderboard and your level.', '', Icons.military_tech),
  _Command(
    'kick',
    '@member',
    'Remove someone from the server. They can come back with an invite.',
    ServerPermission.kick,
    Icons.logout,
  ),
  _Command('ban', '@member', 'Remove someone and keep them out.', ServerPermission.ban, Icons.gavel),
  _Command(
    'unban',
    '@name',
    'Let someone who was banned join again with an invite.',
    ServerPermission.ban,
    Icons.how_to_reg,
  ),
  _Command(
    'mute',
    '@member [10m, 2h, 1d]',
    'Stop someone writing and talking here for a while (10 minutes unless you say).',
    ServerPermission.mute,
    Icons.volume_off,
  ),
  _Command('unmute', '@member', 'Let someone write and talk again.', ServerPermission.mute, Icons.volume_up),
  _Command(
    'clear',
    'number',
    'Delete the newest messages in this channel for everyone (up to 100).',
    ServerPermission.manageMessages,
    Icons.delete_sweep,
  ),
];

/// @everyone or @here in the @ suggestions (for those who can mention everyone).
class _PingAll {
  const _PingAll(this.name, this.about);
  final String name;
  final String about;
  static const both = [_PingAll('everyone', 'Everyone in the server'), _PingAll('here', 'Everyone online')];
}

class _NamedEmoji {
  const _NamedEmoji(this.name, this.emoji);
  final String name;
  final String emoji;
}

/// Shown over the chat while files are dragged onto it.
class _DropHere extends StatelessWidget {
  const _DropHere();

  @override
  Widget build(BuildContext context) => Container(
    color: Colors.black.withValues(alpha: .55),
    padding: const EdgeInsets.all(16),
    child: Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: accent, width: 2),
        color: panelColor.withValues(alpha: .6),
      ),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.upload_file_rounded, size: 48, color: accent),
            const SizedBox(height: 12),
            const Text('Drop files to send', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
            const SizedBox(height: 4),
            const Text('Pictures, videos or any file, up to 10 at a time', style: TextStyle(color: mutedText)),
          ],
        ),
      ),
    ),
  );
}

/// Swiping a message to the left (with a finger) replies to it, like in iMessage: the message follows the finger a
/// little, a reply arrow shows behind it on the right, and letting go once the arrow is full starts the reply. On your
/// own messages, pulling on further (past the reply) turns the arrow into a pencil, and letting go there edits it
/// instead. A swipe to the right isn't taken, so it still goes back to the channels.
class _SwipeToReply extends StatefulWidget {
  const _SwipeToReply({required this.enabled, required this.onReply, this.onEdit, required this.child});
  final bool enabled;
  final VoidCallback onReply;

  /// Your own message: a longer swipe edits it (null: only replying).
  final VoidCallback? onEdit;
  final Widget child;

  @override
  State<_SwipeToReply> createState() => _SwipeToReplyState();
}

enum _SwipeAction { none, reply, edit }

class _SwipeToReplyState extends State<_SwipeToReply> with SingleTickerProviderStateMixin {
  static const _reach = 64.0; // how far it goes to reply
  static const _editReach = 150.0; // how far it goes to edit (your own messages)
  AnimationController? _back; // once a finger has moved it
  double _offset = 0;
  _SwipeAction _action = _SwipeAction.none;
  double _from = 0;

  AnimationController _makeBack() {
    final back = AnimationController(vsync: this, duration: const Duration(milliseconds: 180));
    return back..addListener(() => setState(() => _offset = _from * (1 - Curves.easeOut.transform(back.value))));
  }

  @override
  void dispose() {
    _back?.dispose();
    super.dispose();
  }

  bool get _canEdit => widget.onEdit != null;

  void _update(DragUpdateDetails d) {
    _back?.stop();
    // Past each step it moves slower, so it feels like pulling against something. (_offset is how far left it is.)
    final drag = _canEdit
        ? (_offset > _editReach
              ? .3
              : _offset > _reach
              ? .7
              : 1)
        : (_offset > _reach ? .3 : 1);
    final raw = math.max(0.0, _offset - d.delta.dx * drag);
    final action = _canEdit && raw >= _editReach
        ? _SwipeAction.edit
        : raw >= _reach
        ? _SwipeAction.reply
        : _SwipeAction.none;
    if (action != _action && action != _SwipeAction.none) HapticFeedback.selectionClick();
    setState(() {
      _offset = math.min(raw, (_canEdit ? _editReach : _reach) * (_canEdit ? 1.2 : 1.4));
      _action = action;
    });
  }

  void _end([DragEndDetails? _]) {
    switch (_action) {
      case _SwipeAction.reply:
        widget.onReply();
      case _SwipeAction.edit:
        widget.onEdit?.call();
      case _SwipeAction.none:
        break;
    }
    _action = _SwipeAction.none;
    _from = _offset;
    (_back ??= _makeBack()).forward(from: 0);
  }

  @override
  Widget build(BuildContext context) {
    final shown = (_offset / _reach).clamp(0.0, 1.0);
    final ready = _action != _SwipeAction.none;
    final editing = _action == _SwipeAction.edit;
    // On your own messages, past the reply the circle follows the message a little, hinting there's more further on.
    final follow = _canEdit && _offset > _reach ? math.min(_offset - _reach, _editReach - _reach) * .35 : 0.0;
    return RawGestureDetector(
      excludeFromSemantics: true, // (a drag of this kind says nothing there)
      gestures: {
        if (widget.enabled) _LeftwardDrag: GestureRecognizerFactoryWithHandlers<_LeftwardDrag>(
          // Fingers only: with a mouse, dragging across messages highlights them.
          () => _LeftwardDrag(supportedDevices: const {PointerDeviceKind.touch, PointerDeviceKind.stylus}),
          (r) => r
            ..onUpdate = _update
            ..onEnd = _end
            ..onCancel = _end,
        ),
      },
      child: Stack(
        alignment: Alignment.centerRight,
        children: [
          if (_offset > 0)
            Positioned(
              right: 12 + follow,
              child: Opacity(
                opacity: shown,
                child: Transform.scale(
                  scale: .6 + .4 * shown,
                  child: AnimatedContainer(
                    duration: Motion.time(context, 140),
                    curve: Motion.enter,
                    padding: const EdgeInsets.all(6),
                    decoration: BoxDecoration(
                      color: ready ? accent : Colors.white.withValues(alpha: .12),
                      shape: BoxShape.circle,
                    ),
                    child: AnimatedSwitcher(
                      duration: Motion.time(context, 140),
                      switchInCurve: Motion.enter,
                      switchOutCurve: Motion.exit,
                      transitionBuilder: (child, animation) => ScaleTransition(scale: animation, child: child),
                      child: Icon(
                        editing ? Icons.edit_rounded : Icons.reply_rounded,
                        key: ValueKey(editing),
                        size: 18,
                        color: ready ? accentInk : Colors.white,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          Transform.translate(offset: Offset(-_offset, 0), child: widget.child),
        ],
      ),
    );
  }
}

/// A sideways drag that only starts to the left: one that starts to the right is let go at once, so the swipe back
/// to the channels (around the whole chat) gets it.
class _LeftwardDrag extends HorizontalDragGestureRecognizer {
  _LeftwardDrag({super.supportedDevices});

  final _moved = <int, double>{};
  bool _accepted = false;

  @override
  void addAllowedPointer(PointerDownEvent event) {
    _moved[event.pointer] = 0;
    super.addAllowedPointer(event);
  }

  @override
  void handleEvent(PointerEvent event) {
    if (!_accepted && event is PointerMoveEvent) {
      final moved = (_moved[event.pointer] ?? 0) + event.delta.dx;
      _moved[event.pointer] = moved;
      if (moved > 4) {
        _moved.remove(event.pointer);
        resolve(GestureDisposition.rejected);
        stopTrackingPointer(event.pointer);
        return;
      }
    }
    super.handleEvent(event);
  }

  @override
  void acceptGesture(int pointer) {
    _accepted = true;
    super.acceptGesture(pointer);
  }

  @override
  void didStopTrackingLastPointer(int pointer) {
    _accepted = false;
    _moved.clear();
    super.didStopTrackingLastPointer(pointer);
  }

  @override
  String get debugDescription => 'leftward drag';
}

/// The sheet a message's reactions badge opens: "All" and a tab per emoji with its count, and below, everyone who
/// reacted with their picture and emoji. Your own can be tapped to take it off.
class _ReactionsSheet extends StatefulWidget {
  const _ReactionsSheet({required this.message, required this.chat, required this.group, required this.nameOf, required this.onTakeOff});
  final ChatMessage message;
  final ChannelChat chat;
  final Group? group;
  final String Function(String) nameOf;
  final void Function(String emoji) onTakeOff;

  @override
  State<_ReactionsSheet> createState() => _ReactionsSheetState();
}

class _ReactionsSheetState extends State<_ReactionsSheet> {
  /// The emoji shown; null for all of them.
  String? only;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.chat,
      builder: (context, _) {
        // A refresh replaces the message: someone's new reaction is on the one the chat has now.
        final message = widget.chat.messageById(widget.message.id, widget.message.seq) ?? widget.message;
        final reactions = [...message.reactions.where((r) => r.users.isNotEmpty)]
          ..sort((a, b) => b.users.length.compareTo(a.users.length));
        if (only != null && !reactions.any((r) => r.emoji == only)) only = null;
        final total = reactions.fold(0, (n, r) => n + r.users.length);
        final people = [
          for (final r in reactions)
            if (only == null || r.emoji == only)
              for (final u in r.users) (user: u, reaction: r),
        ];
        Widget tab({required String? emoji, required int count, required Widget label}) {
          final on = only == emoji;
          return Padding(
            padding: const EdgeInsets.only(right: 8),
            child: Material(
              color: on ? accent.withValues(alpha: .25) : const Color(0xFF33363E),
              shape: StadiumBorder(side: BorderSide(color: on ? accent : Colors.transparent, width: 1.5)),
              child: InkWell(
                customBorder: const StadiumBorder(),
                onTap: () => setState(() => only = emoji),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      label,
                      const SizedBox(width: 6),
                      Text('$count', style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
                    ],
                  ),
                ),
              ),
            ),
          );
        }

        return SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .6),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Padding(
                  padding: EdgeInsets.fromLTRB(20, 16, 20, 10),
                  child: Text('Reactions', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                ),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Row(
                    children: [
                      if (reactions.length > 1)
                        tab(emoji: null, count: total, label: const Text('All', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600))),
                      for (final r in reactions)
                        tab(emoji: r.emoji, count: r.users.length, label: EmojiGlyph(r.emoji, size: 18, group: widget.group, savable: true)),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                if (people.isEmpty)
                  const Padding(
                    padding: EdgeInsets.all(24),
                    child: Text('No reactions', textAlign: TextAlign.center, style: TextStyle(color: mutedText)),
                  ),
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    padding: const EdgeInsets.only(bottom: 12),
                    children: [
                      for (final p in people)
                        ListTile(
                          leading: Avatar(p.user, size: 36),
                          title: Text(widget.nameOf(p.user), maxLines: 1, overflow: TextOverflow.ellipsis),
                          subtitle: p.reaction.mine && p.user == widget.chat.myName
                              ? const Text('Tap to take yours off', style: TextStyle(color: mutedText))
                              : null,
                          trailing: EmojiGlyph(p.reaction.emoji, size: 24, group: widget.group),
                          onTap: p.reaction.mine && p.user == widget.chat.myName
                              ? () => widget.onTakeOff(p.reaction.emoji)
                              : null,
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
