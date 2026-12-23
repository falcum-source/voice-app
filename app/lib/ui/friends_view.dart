// Friends: add people by their name and # number (ana#4821), answer requests, and add friends straight into your servers.
import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../l10n/language.dart';
import '../api.dart';
import '../state.dart';
import 'app_links.dart';
import 'chat_view.dart';
import 'custom_emoji.dart' show ServerAvatar;
import 'custom_status.dart';
import 'dialogs.dart';
import 'theme.dart';
import 'swipe_back.dart';

const _sectionStyle = TextStyle(color: mutedText, fontWeight: FontWeight.w700, fontSize: 12, letterSpacing: .8);

class FriendsView extends StatefulWidget {
  const FriendsView(this.state, {super.key, this.showHeader = true});
  final AppState state;
  final bool showHeader;

  @override
  State<FriendsView> createState() => _FriendsViewState();
}

class _FriendsViewState extends State<FriendsView> {
  final username = TextEditingController();
  bool sending = false;
  bool linkOpen = false; // the friend link part, opened by tapping its heading

  @override
  void initState() {
    super.initState();
    widget.state.friendsShown(true);
  }

  @override
  void dispose() {
    widget.state.friendsShown(false);
    username.dispose();
    super.dispose();
  }

  Future<void> send() async {
    if (username.text.trim().isEmpty || sending) return;
    setState(() => sending = true);
    try {
      final message = await widget.state.addFriend(username.text);
      username.clear();
      if (mounted) showMessage(context, message);
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => sending = false);
    }
  }

  Future<void> run(Future<void> Function() action) async {
    try {
      await action();
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    final f = state.friends;
    return RefreshIndicator(
      onRefresh: state.loadFriends,
      child: RowsAhead.list(
        padding: const EdgeInsets.all(16),
        children: [
          if (widget.showHeader) ...[
            Text(context.l10n.friends, style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800)),
            const SizedBox(height: 16),
          ],
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(color: cardColor, borderRadius: BorderRadius.circular(14)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(context.l10n.addFriend, style: _sectionStyle),
                const SizedBox(height: 10),
                LayoutBuilder(
                  builder: (context, box) {
                    final input = TextField(
                      controller: username,
                      autocorrect: false,
                      textInputAction: TextInputAction.send,
                      decoration: InputDecoration(
                        labelText: context.l10n.friendName,
                        hintText: 'ana#4821',
                        prefixIcon: const Icon(Icons.tag),
                      ),
                      onSubmitted: (_) => send(),
                    );
                    final button = FilledButton(
                      onPressed: sending ? null : send,
                      child: sending
                          ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
                          : Text(context.l10n.sendRequest),
                    );
                    if (box.maxWidth < MediaQuery.textScalerOf(context).scale(440)) {
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [input, const SizedBox(height: 10), button],
                      );
                    }
                    return Row(children: [Expanded(child: input), const SizedBox(width: 10), button]);
                  },
                ),
                const SizedBox(height: 12),
                Text(
                  context.l10n.findNumber,
                  style: TextStyle(color: mutedText, fontSize: 13),
                ),
                const SizedBox(height: 4),
                // Closed until wanted: most of the time people add friends by name.
                InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: () => setState(() => linkOpen = !linkOpen),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Row(
                      children: [
                        Expanded(child: Text(context.l10n.friendLink, style: _sectionStyle)),
                        AnimatedRotation(
                          turns: linkOpen ? .5 : 0,
                          duration: Motion.time(context, 150),
                          curve: Motion.enter,
                          child: const Icon(Icons.expand_more, color: mutedText, size: 20),
                        ),
                      ],
                    ),
                  ),
                ),
                MotionSize(
                  child: !linkOpen ? null : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        context.l10n.friendLinkHint,
                        style: TextStyle(color: mutedText, fontSize: 13),
                      ),
                      const SizedBox(height: 10),
                      _FriendLink(state),
                    ],
                  ),
                ),
              ],
            ),
          ),
          if (f.incoming.isNotEmpty) ...[
            const SizedBox(height: 24),
            Text(context.l10n.friendRequests(f.incoming.length.toString()), style: _sectionStyle),
            const SizedBox(height: 4),
            for (final u in f.incoming)
              ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                leading: Avatar(u.username),
                title: Text(u.name),
                subtitle: Text(context.l10n.wantsFriend, style: const TextStyle(color: mutedText)),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton.filledTonal(
                      tooltip: context.l10n.accept,
                      icon: Icon(Icons.check, color: accent),
                      onPressed: () => run(() async {
                        await state.acceptFriend(u.id);
                        if (context.mounted) showMessage(context, 'You and ${u.name} are now friends');
                      }),
                    ),
                    const SizedBox(width: 6),
                    IconButton.filledTonal(
                      tooltip: context.l10n.decline,
                      icon: const Icon(Icons.close, color: danger),
                      onPressed: () => run(() => state.removeFriend(u.id)),
                    ),
                  ],
                ),
                onTap: () => personMenu(context, state, u),
              ),
          ],
          if (f.outgoing.isNotEmpty) ...[
            const SizedBox(height: 24),
            Text(context.l10n.sentRequests(f.outgoing.length.toString()), style: _sectionStyle),
            const SizedBox(height: 4),
            for (final u in f.outgoing)
              ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                leading: Avatar(u.username),
                title: Text(u.name),
                subtitle: Text(context.l10n.pendingFriend, style: const TextStyle(color: mutedText)),
                trailing: TextButton(onPressed: () => run(() => state.removeFriend(u.id)), child: Text(context.l10n.cancel)),
                onTap: () => personMenu(context, state, u),
              ),
          ],
          const SizedBox(height: 24),
          Text(context.l10n.allFriends(f.friends.length.toString()), style: _sectionStyle),
          const SizedBox(height: 4),
          if (f.friends.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 4),
              child: Text(context.l10n.noFriends, style: const TextStyle(color: mutedText)),
            ),
          for (final u in f.friends)
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 4),
              leading: Avatar(u.username, status: state.statusOf(u), statusRing: surfaceColor),
              title: Text(u.name),
              subtitle: state.customStatusOf(u) == null ? null : CustomStatusLine(state.customStatusOf(u)),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: context.l10n.message,
                    icon: const Icon(Icons.chat_bubble_outline_rounded),
                    onPressed: () => run(() async {
                      await state.messageUser(u.id);
                      if (context.mounted && MediaQuery.sizeOf(context).width < 820 && state.chat != null) {
                        final chat = state.chat!;
                        await Navigator.push(
                          context,
                          SwipeBackRoute<void>(builder: (_) => ChatScreen(state, chat)),
                        );
                      }
                    }),
                  ),
                  IconButton(
                    tooltip: context.l10n.addToServer,
                    icon: const Icon(Icons.group_add_outlined),
                    onPressed: () => addToGroup(context, state, u),
                  ),
                  IconButton(
                    tooltip: context.l10n.more,
                    icon: const Icon(Icons.more_vert),
                    onPressed: () => friendMenu(context, state, u),
                  ),
                ],
              ),
              onTap: () => personMenu(context, state, u),
            ),
        ],
      ),
    );
  }
}

/// Picks one of your servers and adds the friend to it.
Future<void> addToGroup(BuildContext context, AppState state, User friend) async {
  if (state.groups.isEmpty) {
    showMessage(context, 'Create a server first (the + button), then add ${friend.name} to it.');
    return;
  }
  final groupId = await showAppDialog<String>(
    context: context,
    builder: (context) => SimpleDialog(
      title: Text('Add ${friend.name} to…'),
      children: [
        for (final g in state.groups)
          SimpleDialogOption(
            onPressed: () => Navigator.pop(context, g.id),
            child: ListTile(leading: ServerAvatar(g.id, g.name, icon: g.icon, size: 36), title: Text(g.name)),
          ),
      ],
    ),
  );
  if (groupId == null) return;
  // The name now: the server may be gone from the list by the time the add is answered.
  final name = state.groups.where((g) => g.id == groupId).firstOrNull?.name;
  try {
    await state.addFriendToGroup(groupId, friend.id);
    if (context.mounted) showMessage(context, '${friend.name} was added to ${name ?? 'the server'}');
  } catch (e) {
    if (context.mounted) showError(context, e);
  }
}

Future<void> friendMenu(BuildContext context, AppState state, User friend) async {
  final choice = await showModalBottomSheet<String>(
    sheetAnimationStyle: sheetMotion(context),
    context: context,
    builder: (context) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            leading: Avatar(friend.username),
            title: Text(friend.name, style: const TextStyle(fontWeight: FontWeight.w700)),
          ),
          const Divider(height: 1),
          ListTile(
            leading: const Icon(Icons.group_add_outlined),
            title: Text(context.l10n.addToServer),
            onTap: () => Navigator.pop(context, 'group'),
          ),
          ListTile(
            leading: const Icon(Icons.person_remove_outlined, color: danger),
            title: Text(context.l10n.removeFriend, style: const TextStyle(color: danger)),
            onTap: () => Navigator.pop(context, 'remove'),
          ),
          ListTile(
            leading: Icon(state.isRestricted(friend.id) ? Icons.visibility_outlined : Icons.visibility_off_outlined),
            title: Text(state.isRestricted(friend.id) ? 'Unrestrict' : 'Restrict'),
            subtitle: state.isRestricted(friend.id) ? null : const Text('They won’t know, and stay your friend'),
            onTap: () => Navigator.pop(context, state.isRestricted(friend.id) ? 'unrestrict' : 'restrict'),
          ),
          ListTile(
            leading: const Icon(Icons.block, color: danger),
            title: const Text('Block', style: TextStyle(color: danger)),
            subtitle: const Text('Also removes them as a friend'),
            onTap: () => Navigator.pop(context, 'block'),
          ),
        ],
      ),
    ),
  );
  if (!context.mounted || choice == null) return;
  try {
    switch (choice) {
      case 'group':
        await addToGroup(context, state, friend);
      case 'remove':
        if (await confirm(
          context,
          title: 'Remove ${friend.name}?',
          message: 'You can send a new request later.',
          action: 'Remove',
        )) {
          await state.removeFriend(friend.id);
        }
      case 'block':
        if (await confirm(
          context,
          title: 'Block ${friend.name}?',
          message: 'You won’t hear them in voice and they can’t send you requests.',
          action: 'Block',
        )) {
          await state.setBlocked(friend.id, true);
        }
      case 'restrict':
        if (await confirmRestrict(context, friend.name)) await state.setRestricted(friend.id, true);
      case 'unrestrict':
        await state.setRestricted(friend.id, false);
    }
  } catch (e) {
    if (context.mounted) showError(context, e);
  }
}

/// The Friends page on phones.
class FriendsScreen extends StatelessWidget {
  const FriendsScreen(this.state, {super.key});
  final AppState state;

  @override
  Widget build(BuildContext context) =>
      Scaffold(appBar: AppBar(title: Text(context.l10n.friends)), body: _SlidingFriends(state));
}

/// The page asks for the newest list as it opens, and the answer comes in the middle of its slide, mostly with someone's
/// new status or game. Building every row again right then made the page stand still and jump: who was shown already
/// stays as they were until it's in its place. An empty list shows its people at once.
class _SlidingFriends extends StatefulWidget {
  const _SlidingFriends(this.state);
  final AppState state;

  @override
  State<_SlidingFriends> createState() => _SlidingFriendsState();
}

class _SlidingFriendsState extends State<_SlidingFriends> {
  bool _filled = false, _behind = false;

  @override
  void initState() {
    super.initState();
    widget.state.addListener(_heard);
    phonePages.addListener(_pageMoved);
  }

  @override
  void dispose() {
    widget.state.removeListener(_heard);
    phonePages.removeListener(_pageMoved);
    super.dispose();
  }

  void _heard() {
    _behind = true;
    if (!_filled || !phonePages.moving) setState(() {});
  }

  void _pageMoved() {
    if (_behind && !phonePages.moving) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final f = widget.state.friends;
    _filled = f.friends.isNotEmpty || f.incoming.isNotEmpty || f.outgoing.isNotEmpty;
    _behind = false;
    return FriendsView(widget.state, showHeader: false);
  }
}

/// Your "add me as a friend" link, with buttons to copy it and to make a new one (the old one stops working).
class _FriendLink extends StatefulWidget {
  const _FriendLink(this.state);
  final AppState state;

  @override
  State<_FriendLink> createState() => _FriendLinkState();
}

class _FriendLinkState extends State<_FriendLink> {
  static String? _code; // kept while the app runs
  static String? _codeOf; // whose link [_code] is (signing in as someone else needs theirs)
  String? error;

  @override
  void initState() {
    super.initState();
    if (_codeOf != widget.state.user?.id) _code = null;
    if (_code == null) unawaited(_load());
  }

  Future<void> _load({bool fresh = false}) async {
    try {
      final owner = widget.state.user?.id;
      final code = await widget.state.api.friendLinkCode(fresh: fresh);
      if (owner != widget.state.user?.id) return;
      _code = code;
      _codeOf = owner;
      if (mounted) setState(() {});
      if (fresh && mounted) showMessage(context, 'New friend link made. The old one doesn’t work anymore.');
    } catch (e) {
      if (!mounted) return;
      setState(() => error = '$e');
      if (fresh) showError(context, e); // the old link still shows, and still works
    }
  }

  @override
  Widget build(BuildContext context) {
    final code = _code;
    if (code == null) {
      return error == null
          ? const SizedBox(height: 52, child: Center(child: CircularProgressIndicator(strokeWidth: 2)))
          : Text(error!, style: const TextStyle(color: danger));
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        CopyLinkBox(link: friendLinkOf(widget.state.api, code)),
        TextButton.icon(
          onPressed: () => _load(fresh: true),
          icon: const Icon(Icons.refresh, size: 18),
          label: const Text('New link (old one stops working)'),
        ),
      ],
    );
  }
}
