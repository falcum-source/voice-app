// Home: Friends and your DMs and group chats, kept apart from servers (like Discord). A DM is with one person; a group
// chat is a few friends together. Both are texted exactly like a server's channels.
import 'dart:async';
import 'package:material_ui/material_ui.dart';

import '../l10n/language.dart';
import '../main.dart';
import '../api.dart';
import '../markdown.dart';
import '../state.dart';
import 'chat_view.dart';
import 'custom_emoji.dart' show withCustomEmojis;
import 'custom_status.dart';
import 'font_choices.dart' show nameStyleOf;
import 'dialogs.dart';
import 'home_screen.dart' show openFriendsScreen;
import 'inbox_view.dart';
import 'message_search.dart' show showMessageSearch, SearchShortcut;
import 'theme.dart';
import 'stories.dart';
import 'swipe_back.dart';
import 'role_name.dart' show StreakFlame;

const _section = TextStyle(color: mutedText, fontWeight: FontWeight.w700, fontSize: 12, letterSpacing: .8);
bool _isWide(BuildContext context) => MediaQuery.sizeOf(context).width >= 820;

/// Opens a DM: beside the list on a PC or tablet, as its own page on a phone.
void openDm(BuildContext context, AppState state, DmChat dm) {
  state.openDmChat(dm);
  if (!_isWide(context)) {
    rememberChat((c) => openDm(c, state, dm), () => state.showFriends && state.dmWith(dm.channelId) != null);
    final chat = state.chat!; // taken now: the page's builder runs again later, when this may be another or none
    Navigator.push(context, SwipeBackRoute<void>(builder: (_) => ChatScreen(state, chat)));
  }
}

/// The search bar in Home's header: as wide as the room it has. Pressed, it first widens smoothly over the whole
/// header ([onOpen] runs that), then the search opens growing out of it; closed, it shrinks back.
class _HomeSearchBar extends StatelessWidget {
  const _HomeSearchBar(this.onOpen);
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: SearchShortcut.key,
    builder: (context, key, _) {
      final tip = key == null ? context.l10n.search : '${context.l10n.search} (${key.label})';
      return LayoutBuilder(
        builder: (context, box) {
          if (box.maxWidth < 96) {
            return IconButton(tooltip: tip, onPressed: onOpen, icon: const Icon(Icons.search));
          }
          return Tooltip(
            message: tip,
            child: Material(
              color: Colors.black26,
              borderRadius: BorderRadius.circular(8),
              child: InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: onOpen,
                child: SizedBox(
                  height: 32,
                  child: Padding(
                    padding: EdgeInsets.symmetric(horizontal: 10),
                    child: Row(
                      children: [
                        Icon(Icons.search, size: 18, color: mutedText),
                        SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            context.l10n.search,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: mutedText, fontSize: 13),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      );
    },
  );
}

/// Home's header: its title, the search bar and the inbox. While the search is open the bar spans the whole header
/// (the title and the inbox slide out of its way).
class _HomeHeader extends StatefulWidget {
  const _HomeHeader(this.state);
  final AppState state;

  @override
  State<_HomeHeader> createState() => _HomeHeaderState();
}

class _HomeHeaderState extends State<_HomeHeader> with SingleTickerProviderStateMixin {
  late final _wide = AnimationController(vsync: this, duration: const Duration(milliseconds: 200));
  late final _t = CurvedAnimation(parent: _wide, curve: Curves.easeOutCubic, reverseCurve: Curves.easeInCubic);
  final _barKey = GlobalKey();
  bool _opening = false;

  @override
  void dispose() {
    _t.dispose();
    _wide.dispose();
    super.dispose();
  }

  Future<void> _open() async {
    if (_opening) return;
    _opening = true;
    try {
      final still = MediaQuery.disableAnimationsOf(context);
      if (still) {
        _wide.value = 1;
        await WidgetsBinding.instance.endOfFrame;
      } else {
        await _wide.forward();
      }
      if (!mounted) return;
      final bar = _barKey.currentContext?.findRenderObject();
      final from = bar is RenderBox && bar.hasSize ? bar.localToGlobal(Offset.zero) & bar.size : null;
      // The search opens right here, growing out of this bar, rather than in the middle as Ctrl+F's does.
      await showMessageSearch(context, widget.state, _isWide(context) ? widget.state.chat : null, from: from);
      if (!mounted) return;
      if (still) {
        _wide.value = 0;
      } else {
        await _wide.reverse();
      }
    } finally {
      _opening = false;
    }
  }

  /// [child] squeezed to nothing and faded out as the bar widens over it.
  Widget _giveWay(Widget child, Alignment alignment) => ClipRect(
    child: Align(
      alignment: alignment,
      widthFactor: 1 - _t.value,
      child: Opacity(opacity: (1 - _t.value).clamp(0, 1).toDouble(), child: child),
    ),
  );

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _t,
    builder: (context, _) => Container(
      height: 56,
      padding: EdgeInsets.only(left: 16 - 8 * _t.value, right: 8),
      alignment: Alignment.centerLeft,
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: Colors.black26)),
      ),
      child: Row(
        children: [
          _giveWay(
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: Text(context.l10n.home, maxLines: 1, style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
            ),
            Alignment.centerLeft,
          ),
          // The search the shortcut (Ctrl+F) and the two-thumb swipe open, for those who'd rather click: a bar as
          // wide as there's room for, only its icon in a narrow column.
          Expanded(
            child: Align(
              alignment: Alignment.centerRight,
              child: KeyedSubtree(key: _barKey, child: _HomeSearchBar(_open)),
            ),
          ),
          // The inbox: messages that tagged you in your servers. No count here: the Home button and the servers
          // already show them, and two would be too many.
          _giveWay(
            IconButton(
              tooltip: context.l10n.inboxHint,
              onPressed: () => showInbox(context, widget.state),
              icon: const Icon(Icons.alternate_email),
            ),
            Alignment.centerRight,
          ),
        ],
      ),
    ),
  );
}

/// The middle column in Home (PC/tablet): Friends, then your conversations.
class HomeSidebar extends StatelessWidget {
  const HomeSidebar(this.state, {super.key});
  final AppState state;

  @override
  Widget build(BuildContext context) {
    final onFriends = state.showFriends && state.chat == null;
    final requests = state.friends.incoming.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _HomeHeader(state),
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 10, 8, 4),
          child: MotionSurface(
            color: onFriends ? cardColor : Colors.transparent,
            child: ListTile(
              dense: true,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
              leading: Icon(Icons.people_alt_rounded, color: onFriends ? Colors.white : mutedText),
              title: Text(
                context.l10n.friends,
                style: TextStyle(fontWeight: FontWeight.w600, color: onFriends ? Colors.white : mutedText),
              ),
              trailing: requests == 0 ? null : Badge(label: Text('$requests')),
              onTap: () {
                state.openFriends();
                if (!_isWide(context)) openFriendsScreen(context, state);
              },
            ),
          ),
        ),
        Expanded(child: DmList(state)),
      ],
    );
  }
}

/// "Direct messages" with a + for a new one, then each conversation.
class DmList extends StatelessWidget {
  const DmList(this.state, {super.key, this.showHeader = true, this.onOpen});
  final AppState state;
  final bool showHeader;
  /// Tapping a conversation (none: [openDm]); the chat panel on a stream watched full screen opens it in itself.
  final void Function(DmChat dm)? onOpen;

  @override
  Widget build(BuildContext context) {
    final dms = state.dms;
    final (pinned, rest) = state.dmSections;
    return RefreshIndicator(
      onRefresh: state.loadDms,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(8, 8, 8, 12),
        children: [
          StoryRow(state),
          if (showHeader)
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 4, 0, 4),
              child: Row(
                children: [
                  Expanded(child: Text(context.l10n.dmTitle, style: _section)),
                  IconButton(
                    tooltip: context.l10n.newDm,
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.add, size: 18, color: mutedText),
                    onPressed: () => newMessage(context, state),
                  ),
                ],
              ),
            ),
          if (dms.isEmpty && !state.dmsComing)
            Padding(
              padding: const EdgeInsets.all(8),
              child: Text(
                context.l10n.noDm,
                style: TextStyle(color: mutedText, fontSize: 13),
              ),
            ),
          // Message requests (from people who aren't friends, when you've chosen that in Privacy & Security), above.
          if (state.dmRequests.isNotEmpty) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 6, 0, 4),
              child: Text('MESSAGE REQUESTS — ${state.dmRequests.length}', style: _section),
            ),
            for (final dm in state.dmRequests) DmTile(state, dm, onOpen: onOpen),
            if (pinned.isEmpty)
              Padding(padding: const EdgeInsets.fromLTRB(8, 6, 0, 4), child: Text(context.l10n.messagesTitle, style: _section)),
          ],
          // Pinned chats stay at the top (hold or right-click one to pin it).
          if (pinned.isNotEmpty) ...[
            Padding(padding: const EdgeInsets.fromLTRB(8, 6, 0, 4), child: Text(context.l10n.pinnedTitle, style: _section)),
            for (final dm in pinned) DmTile(state, dm, onOpen: onOpen),
            if (rest.isNotEmpty)
              Padding(padding: const EdgeInsets.fromLTRB(8, 6, 0, 4), child: Text(context.l10n.messagesTitle, style: _section)),
          ],
          for (final dm in rest) DmTile(state, dm, onOpen: onOpen),
        ],
      ),
    );
  }
}

/// In place of the message box in a message request: who it's from, and Accept or Decline.
class MessageRequestBar extends StatefulWidget {
  const MessageRequestBar(this.state, this.dm, {super.key, this.onAnswered});
  final AppState state;
  final DmChat dm;
  final VoidCallback? onAnswered;

  @override
  State<MessageRequestBar> createState() => _MessageRequestBarState();
}

class _MessageRequestBarState extends State<MessageRequestBar> {
  bool busy = false;

  Future<void> _answer(bool accept) async {
    final state = widget.state;
    if (!accept &&
        !await confirm(
          context,
          title: 'Decline ${widget.dm.title}’s message?',
          message: 'It goes from your messages, and they can’t message or call you here unless you become friends.',
          action: 'Decline',
        )) {
      return;
    }
    setState(() => busy = true);
    try {
      await state.answerDmRequest(widget.dm, accept: accept);
      widget.onAnswered?.call();
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Container(
    color: panelColor,
    width: double.infinity,
    child: SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '${widget.dm.title} isn’t your friend and wants to message you. Accept to reply and let them call you.',
              textAlign: TextAlign.center,
              style: const TextStyle(color: mutedText),
            ),
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                OutlinedButton(onPressed: busy ? null : () => _answer(false), child: const Text('Decline')),
                const SizedBox(width: 12),
                FilledButton(onPressed: busy ? null : () => _answer(true), child: const Text('Accept')),
              ],
            ),
          ],
        ),
      ),
    ),
  );
}

/// Above the composer in a DM with someone you restricted: they don't know, and it's undone here.
class RestrictedBar extends StatefulWidget {
  const RestrictedBar(this.state, this.dm, {super.key});
  final AppState state;
  final DmChat dm;

  @override
  State<RestrictedBar> createState() => _RestrictedBarState();
}

class _RestrictedBarState extends State<RestrictedBar> {
  bool busy = false;

  Future<void> _unrestrict() async {
    final other = widget.dm.other(widget.state.user?.id ?? '');
    if (other == null) return;
    setState(() => busy = true);
    try {
      await widget.state.setRestricted(other.id, false);
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Container(
    color: panelColor,
    width: double.infinity,
    padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
    child: Row(
      children: [
        const Icon(Icons.visibility_off_outlined, size: 18, color: mutedText),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            'You restricted ${widget.dm.title}. They don’t know, and can’t see when you’re online or have read this.',
            style: const TextStyle(color: mutedText, fontSize: 13),
          ),
        ),
        TextButton(onPressed: busy ? null : _unrestrict, child: const Text('Unrestrict')),
      ],
    ),
  );
}

/// The emoji a message without words starts with in the list ("📷 Photo", see `preview` in server/chat.mjs), and the
/// icon drawn in its place.
const _attachmentSigns = {
  '📷': Icons.photo_camera_rounded,
  '🎬': Icons.videocam_rounded,
  '📎': Icons.attach_file_rounded,
  '🎤': Icons.mic_rounded,
};

/// A conversation in the list: their picture (or the group's), its name, the newest message and how many are unread.
class DmTile extends StatelessWidget {
  const DmTile(this.state, this.dm, {super.key, this.onOpen});
  final AppState state;
  final DmChat dm;
  /// Tapping it (none: [openDm]).
  final void Function(DmChat dm)? onOpen;

  /// Hold or right-click: a group chat's options, or Pin/Unpin for a DM. Message requests have none.
  void _tileMenu(BuildContext context) {
    if (state.dmRequests.any((d) => d.id == dm.id)) return;
    if (dm.isGroup) {
      groupChatMenu(context, state, dm);
    } else {
      dmMenu(context, state, dm);
    }
  }

  /// The newest line is a call's: a phone and, in italics, "Started call" while it's going, "In call" once you're in
  /// it, and "Call ended" afterwards.
  Widget _callPreview(Color color) => ListenableBuilder(
    listenable: state.voice,
    builder: (context, _) {
      final going = dm.lastText == 'started a call';
      final words = !going
          ? 'Call ended'
          : state.inCallOf(dm)
          ? 'In call'
          : 'Started call';
      return Row(
        children: [
          Icon(going ? Icons.phone_in_talk_rounded : Icons.call_end_rounded, size: 13, color: going ? speakingGreen : color),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              words,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12.5, color: color, fontStyle: FontStyle.italic),
            ),
          ),
        ],
      );
    },
  );

  @override
  Widget build(BuildContext context) {
    final open = state.chat?.channelId == dm.channelId;
    final unread = state.readingNow(dm.channelId) ? 0 : dm.unread;
    final me = state.user?.id ?? '';
    final from = dm.lastText == null
        ? ''
        : dm.lastMine
        ? 'You: '
        : dm.isGroup
        ? '${shownName(dm.lastFrom ?? '')}: '
        : '';
    final words = dm.lastText == null
        ? (dm.isGroup ? '${dm.members.length} people' : 'Say hi!')
        : plainMarkdown(dm.lastText!, keepEmojis: true);
    // A picture, video, file or voice message without words ("📷 Photo"): its sign is drawn as an icon, as an emoji
    // sits lower than the words beside it.
    final sign = dm.lastText == null
        ? null
        : _attachmentSigns.entries.where((e) => words.startsWith('${e.key} ')).firstOrNull;
    final previewColor = unread > 0 ? Colors.white : mutedText;
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: PlayGifsOnHover(
        child: MotionSurface(
        color: open ? cardColor : Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: () => onOpen != null ? onOpen!(dm) : openDm(context, state, dm),
          onSecondaryTap: () => _tileMenu(context),
          onLongPress: () => _tileMenu(context),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
            child: Row(
              children: [
                DmAvatar(dm, myId: me, showStatus: true),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // In a DM, the other person's custom status, small after their name.
                      Row(
                        children: [
                          Flexible(
                            // (a person's name in the font they picked for it)
                            child: Text(
                              dm.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: nameStyleOf(
                                dm.isGroup ? '' : dm.other(me)?.username ?? '',
                                TextStyle(
                                  fontWeight: unread > 0 ? FontWeight.w800 : FontWeight.w600,
                                  color: open || unread > 0 ? Colors.white : Colors.white70,
                                ),
                              ),
                            ),
                          ),
                          // Your streak with them: days in a row you've both talked here (from 3).
                          if (state.visibleStreak(dm) > 0) ...[const SizedBox(width: 4), StreakFlame(dm.streak, size: 15)],
                          if (dm.isGroup ? null : dm.other(me) case final other?)
                            if (state.customStatusOf(other) case final custom?) ...[
                              const SizedBox(width: 6),
                              Flexible(child: CustomStatusLine(custom)),
                            ],
                        ],
                      ),
                      if (dm.lastKind == 'call' && dm.lastText != null)
                        _callPreview(previewColor)
                      else
                        Text.rich(
                          TextSpan(
                            children: [
                              TextSpan(text: from),
                              if (sign != null)
                                WidgetSpan(
                                  alignment: PlaceholderAlignment.middle,
                                  child: Padding(
                                    padding: const EdgeInsets.only(right: 4),
                                    child: Icon(sign.value, size: 13, color: previewColor),
                                  ),
                                ),
                              // Custom emojis as their pictures.
                              ...withCustomEmojis(
                                sign == null ? words : words.substring(sign.key.length + 1),
                                null,
                                15,
                                savable: false,
                                // Moving ones play while you point at the conversation, like the profile pictures.
                                onlyMovesWhenPlaying: true,
                              ),
                            ],
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 12.5, color: previewColor),
                        ),
                    ],
                  ),
                ),
                if (state.isDmPinned(dm))
                  const Padding(
                    padding: EdgeInsets.only(left: 6),
                    child: Icon(Icons.push_pin, size: 14, color: mutedText),
                  ),
                if (state.alerts.isMuted(dm.id))
                  const Padding(
                    padding: EdgeInsets.only(left: 6),
                    child: Tooltip(message: 'Muted', child: Icon(Icons.notifications_off, size: 14, color: mutedText)),
                  ),
                // A call is going on in this conversation.
                if (dm.inCall.isNotEmpty)
                  const Padding(
                    padding: EdgeInsets.only(left: 6),
                    child: Icon(Icons.call, size: 16, color: speakingGreen),
                  ),
                if (unread > 0)
                  Container(
                    margin: const EdgeInsets.only(left: 6),
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                    decoration: BoxDecoration(
                      color: state.alerts.isMuted(dm.id) ? Colors.white24 : danger,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      unread > 99 ? '99+' : '$unread',
                      style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Colors.white),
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

/// The other person's picture in a DM; a group picture in a group chat.
class DmAvatar extends StatelessWidget {
  const DmAvatar(this.dm, {super.key, required this.myId, this.size = 36, this.showStatus = false});
  final DmChat dm;
  final String myId;
  final double size;

  /// In a DM, the other person's status as a dot on their picture.
  final bool showStatus;

  @override
  Widget build(BuildContext context) {
    if (!dm.isGroup) {
      final other = dm.other(myId);
      return Avatar(other?.username ?? dm.title, size: size, status: showStatus && other != null ? AppScope.of(context).statusOf(other) : null);
    }
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(color: Avatar.colorFor(dm.title), shape: BoxShape.circle),
      child: Icon(Icons.group_rounded, color: Colors.white, size: size * .56),
    );
  }
}

/// On a phone: the list of conversations as its own page.
class MessagesScreen extends StatelessWidget {
  const MessagesScreen(this.state, {super.key});
  final AppState state;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(context.l10n.messages),
      actions: [
        IconButton(
          tooltip: context.l10n.newDm,
          icon: const Icon(Icons.edit_square),
          onPressed: () => newMessage(context, state),
        ),
      ],
    ),
    body: ListenableBuilder(listenable: state, builder: (context, _) => DmList(state, showHeader: false)),
  );
}

void openMessagesScreen(BuildContext context, AppState state) {
  state.loadDms().catchError((Object _) {});
  Navigator.push(context, MaterialPageRoute<void>(builder: (_) => MessagesScreen(state)));
}

/// People in a group chat, you included (the server's MAX_GROUP_CHAT).
const maxGroupChat = 30;

/// One friend's row in the new message picker.
const _pickRowHeight = 52.0;

/// Pick friends: one starts (or opens) your DM with them; two or more start a group chat, which can have a name. The
/// list leaves out friends you already have a DM with (that DM is in the list beside it); searching finds any friend.
Future<void> newMessage(BuildContext context, AppState state) async {
  final friends = state.friends.friends;
  if (friends.isEmpty) {
    showMessage(context, 'Add some friends first, then message them here.');
    return;
  }
  final me = state.user?.id;
  final haveDm = {
    for (final dm in state.dms)
      if (!dm.isGroup) ...dm.members.where((m) => m.id != me).map((m) => m.id),
  };
  final picked = <String>{};
  final name = TextEditingController();
  final search = TextEditingController();
  final go = await showAppDialog<bool>(
    context: context,
    builder: (context) => DisposeWith([name, search], child: StatefulBuilder(
      builder: (context, setLocal) {
        final words = search.text.trim().toLowerCase();
        bool matches(User f) =>
            f.name.toLowerCase().contains(words) || f.username.toLowerCase().contains(words);
        final shown = [
          for (final f in friends)
            if (picked.contains(f.id) || (words.isEmpty ? !haveDm.contains(f.id) : matches(f))) f,
        ];
        return AlertDialog(
          title: Text(context.l10n.newMessage),
          content: SizedBox(
            width: 360,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  picked.length < 2
                      ? 'Pick a friend to DM, or a few for a group chat (up to ${maxGroupChat - 1}).'
                      : 'A group chat with ${picked.length} friends (up to ${maxGroupChat - 1}).',
                  style: const TextStyle(color: mutedText),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: search,
                  autofocus: true,
                  decoration: InputDecoration(
                    isDense: true,
                    prefixIcon: const Icon(Icons.search, size: 20),
                    floatingLabelBehavior: FloatingLabelBehavior.never,
                    hintText: context.l10n.searchFriends,
                  ),
                  onChanged: (_) => setLocal(() {}),
                ),
                const SizedBox(height: 4),
                // Room for 5 people (the rest scroll); the same height while searching, so the dialog doesn't jump.
                Flexible(
                  child: SizedBox(
                    height: 5 * _pickRowHeight,
                    child: shown.isEmpty
                      ? Padding(
                          padding: const EdgeInsets.symmetric(vertical: 16),
                          child: Text(
                            words.isEmpty
                                ? 'You have a DM with all your friends already: search to find someone for a group chat.'
                                : 'No friend by that name.',
                            style: const TextStyle(color: mutedText),
                          ),
                        )
                      : ListView(
                          itemExtent: _pickRowHeight,
                          children: [
                            for (final f in shown)
                              CheckboxListTile(
                                contentPadding: EdgeInsets.zero,
                                value: picked.contains(f.id),
                                secondary: Avatar(f.username, size: 32),
                                title: Text(f.name),
                                onChanged: (on) => setLocal(() {
                                  if (on != true) {
                                    picked.remove(f.id);
                                  } else if (picked.length < maxGroupChat - 1) {
                                    picked.add(f.id);
                                  } else {
                                    showMessage(context, 'A group chat can have up to $maxGroupChat people, you included.');
                                  }
                                }),
                              ),
                          ],
                        ),
                  ),
                ),
                if (picked.length > 1) ...[
                  const SizedBox(height: 8),
                  TextField(
                    controller: name,
                    decoration: const InputDecoration(labelText: 'Group chat name (optional)'),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: Text(context.l10n.cancel)),
            FilledButton(
              onPressed: picked.isEmpty ? null : () => Navigator.pop(context, true),
              child: Text(picked.length > 1 ? 'Create group chat' : 'Message'),
            ),
          ],
        );
      },
    )),
  );
  final groupName = name.text.trim(); // read now: the controller goes with the dialog
  if (go != true || !context.mounted) return;
  try {
    if (picked.length == 1) {
      await state.messageUser(picked.single);
    } else {
      await state.startGroupChat(picked.toList(), name: groupName.isEmpty ? null : groupName);
    }
    if (context.mounted && !_isWide(context) && state.chat != null) {
      final chat = state.chat!;
      await Navigator.push(context, SwipeBackRoute<void>(builder: (_) => ChatScreen(state, chat)));
    }
  } catch (e) {
    if (context.mounted) showError(context, e);
  }
}

/// A DM's options (hold or right-click it in the list): pin it to the top, or see who it's with.
Future<void> dmMenu(BuildContext context, AppState state, DmChat dm) async {
  final me = state.user?.id ?? '';
  final other = dm.other(me);
  final hidden = state.isStreakHidden(dm);
  final pinned = state.isDmPinned(dm);
  final choice = await showModalBottomSheet<String>(
    isScrollControlled: true,
    sheetAnimationStyle: sheetMotion(context),
    context: context,
    builder: (context) => SafeArea(
      child: ListView(
        shrinkWrap: true,
        children: [
          ListTile(
            leading: DmAvatar(dm, myId: me, size: 40),
            title: Text(dm.title, style: const TextStyle(fontWeight: FontWeight.w700)),
          ),
          const Divider(height: 1),
          ListTile(
            leading: Icon(pinned ? Icons.push_pin : Icons.push_pin_outlined),
            title: Text(pinned ? 'Unpin' : 'Pin to the top'),
            onTap: () => Navigator.pop(context, 'pin'),
          ),
          _muteTile(context, state, dm),
          if (dm.streak > 0 || hidden)
            ListTile(
              leading: const Icon(Icons.local_fire_department_outlined),
              title: Text(hidden ? 'Show streak' : 'Hide streak'),
              subtitle: const Text('Only affects what you see. Your streak keeps counting.'),
              onTap: () => Navigator.pop(context, 'streak'),
            ),
          if (other != null)
            ListTile(
              leading: const Icon(Icons.person_outline),
              title: const Text('Profile'),
              onTap: () => Navigator.pop(context, 'profile'),
            ),
          if (other != null && !state.isRestricted(other.id))
            ListTile(
              leading: const Icon(Icons.visibility_off_outlined),
              title: const Text('Restrict'),
              subtitle: const Text('Their messages go to Restricted, and they won’t know'),
              onTap: () => Navigator.pop(context, 'restrict'),
            ),
          ListTile(
            leading: const Icon(Icons.close_rounded),
            title: const Text('Close DM'),
            onTap: () => Navigator.pop(context, 'close'),
          ),
          ListTile(
            leading: const Icon(Icons.delete_outline, color: danger),
            title: const Text('Delete conversation', style: TextStyle(color: danger)),
            onTap: () => Navigator.pop(context, 'delete'),
          ),
        ],
      ),
    ),
  );
  if (!context.mounted || choice == null) return;
  try {
    switch (choice) {
      case 'pin':
        state.togglePinDm(dm);
      case 'streak':
        state.setStreakHidden(dm, !hidden);
      case 'mute':
        _toggleMute(context, state, dm);
      case 'profile':
        if (other != null) await personMenu(context, state, other);
      case 'restrict':
        if (other != null && await confirmRestrict(context, other.name)) await state.setRestricted(other.id, true);
      case 'close':
        await _closeDm(context, state, dm);
      case 'delete':
        if (await confirm(
          context,
          title: 'Delete your conversation with ${dm.title}?',
          message:
              'All its messages will be deleted for you, on all your devices. This can’t be undone. '
              '${dm.title} keeps their copy, and isn’t told.',
          action: 'Delete',
        )) {
          if (context.mounted) await _closeDm(context, state, dm, delete: true);
        }
    }
  } catch (e) {
    if (context.mounted) showError(context, e);
  }
}

/// Mute or Unmute in a DM's or group chat's menu: no sounds or notifications from it (calls still ring).
Widget _muteTile(BuildContext context, AppState state, DmChat dm) {
  final muted = state.alerts.isMuted(dm.id);
  return ListTile(
    leading: Icon(muted ? Icons.notifications_active_outlined : Icons.notifications_off_outlined),
    title: Text(muted ? 'Unmute' : 'Mute'),
    subtitle: muted ? null : const Text('No sounds or notifications from it', style: TextStyle(color: mutedText)),
    onTap: () => Navigator.pop(context, 'mute'),
  );
}

void _toggleMute(BuildContext context, AppState state, DmChat dm) {
  final mute = !state.alerts.isMuted(dm.id);
  state.alerts.setMuted(dm.id, mute);
  showMessage(context, mute ? '${dm.title} muted: no sounds or notifications from it' : '${dm.title} unmuted');
}

/// Closes [dm] (or deletes it for you), leaving the open chat on a phone.
Future<void> _closeDm(BuildContext context, AppState state, DmChat dm, {bool delete = false}) async {
  final wasOpen = state.chat?.channelId == dm.channelId;
  await state.closeDm(dm, delete: delete);
  if (!context.mounted) return;
  if (wasOpen && !_isWide(context)) Navigator.of(context).popUntil((route) => route.isFirst);
  showMessage(context, delete ? 'Conversation deleted' : 'Closed. It comes back when there’s a new message.');
}

/// A group chat's people and options: tap someone for their card; add friends, rename, or leave.
Future<void> groupChatMenu(BuildContext context, AppState state, DmChat dm) async {
  final me = state.user?.id;
  final choice = await showModalBottomSheet<Object>(
    sheetAnimationStyle: sheetMotion(context),
    context: context,
    isScrollControlled: true,
    builder: (context) => SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .8),
        child: ListView(
          shrinkWrap: true,
          children: [
            ListTile(
              leading: DmAvatar(dm, myId: me ?? '', size: 40),
              title: Text(dm.title, style: const TextStyle(fontWeight: FontWeight.w700)),
              subtitle: Text('${dm.members.length} people', style: const TextStyle(color: mutedText)),
            ),
            const Divider(height: 1),
            ListTile(
              leading: Icon(state.isDmPinned(dm) ? Icons.push_pin : Icons.push_pin_outlined),
              title: Text(state.isDmPinned(dm) ? 'Unpin' : 'Pin to the top'),
              onTap: () => Navigator.pop(context, 'pin'),
            ),
            _muteTile(context, state, dm),
            ListTile(
              leading: const Icon(Icons.person_add_alt_1_outlined),
              title: const Text('Add friends'),
              onTap: () => Navigator.pop(context, 'add'),
            ),
            ListTile(
              leading: const Icon(Icons.edit_outlined),
              title: const Text('Rename group chat'),
              onTap: () => Navigator.pop(context, 'rename'),
            ),
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 12, 16, 4),
              child: Text('PEOPLE', style: _section),
            ),
            for (final m in dm.members)
              ListTile(
                leading: Avatar(m.username, size: 34),
                title: Text(m.name + (m.id == me ? ' (you)' : '')),
                trailing: m.id == dm.ownerId ? Icon(Icons.star_rounded, color: accent, size: 18) : null,
                onTap: m.id == me ? null : () => Navigator.pop(context, m),
              ),
            const Divider(height: 1),
            ListTile(
              leading: const Icon(Icons.close_rounded),
              title: const Text('Close group chat'),
              subtitle: const Text('Hides it from your list until there’s a new message', style: TextStyle(color: mutedText)),
              onTap: () => Navigator.pop(context, 'close'),
            ),
            ListTile(
              leading: const Icon(Icons.logout, color: danger),
              title: const Text('Leave group chat', style: TextStyle(color: danger)),
              onTap: () => Navigator.pop(context, 'leave'),
            ),
          ],
        ),
      ),
    ),
  );
  if (!context.mounted || choice == null) return;
  try {
    switch (choice) {
      case User person:
        await personMenu(context, state, person, groupChat: dm);
      case 'pin':
        state.togglePinDm(dm);
      case 'mute':
        _toggleMute(context, state, dm);
      case 'add':
        final candidates = state.friends.friends.where((f) => !dm.members.any((m) => m.id == f.id)).toList();
        if (candidates.isEmpty) {
          showMessage(context, 'All your friends are in this group chat already.');
          return;
        }
        final pick = await showAppDialog<User>(
          context: context,
          builder: (context) => SimpleDialog(
            title: Text('Add to ${dm.title}'),
            children: [
              for (final f in candidates)
                SimpleDialogOption(
                  onPressed: () => Navigator.pop(context, f),
                  child: ListTile(leading: Avatar(f.username, size: 32), title: Text(f.name)),
                ),
            ],
          ),
        );
        if (pick == null) return;
        await state.api.addToDm(dm.id, pick.id);
        await state.loadDms();
        if (context.mounted) showMessage(context, '${pick.name} was added');
      case 'rename':
        final name = await askText(
          context,
          title: 'Rename group chat',
          label: 'Name (empty shows everyone’s names)',
          initial: dm.name ?? '',
          action: 'Save',
          allowEmpty: true,
        );
        if (name == null) return;
        await state.api.renameDm(dm.id, name);
        await state.loadDms();
      case 'close':
        await _closeDm(context, state, dm);
      case 'leave':
        if (context.mounted &&
            await confirm(
              context,
              title: 'Leave ${dm.title}?',
              message: 'You won’t see its messages anymore unless someone adds you back.',
              action: 'Leave',
            )) {
          await state.removeFromDm(dm, me!);
          if (context.mounted && !_isWide(context)) Navigator.of(context).popUntil((route) => route.isFirst);
        }
    }
  } catch (e) {
    if (context.mounted) showError(context, e);
  }
}
