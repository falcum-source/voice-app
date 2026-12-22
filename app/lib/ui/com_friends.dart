part of 'com_view.dart';

/// Your friends: who is in a COM match, queue or party, who else is online, then everyone offline.
class _ComFriends extends StatefulWidget {
  const _ComFriends(this.state, this.groupId, this.data, {required this.invite, required this.message});
  final AppState state;
  final String groupId;
  final ComState? data;

  /// Null while another COM action is on its way.
  final void Function(User user)? invite;
  final void Function(DmChat dm) message;
  @override
  State<_ComFriends> createState() => _ComFriendsState();
}

class _ComFriendsState extends State<_ComFriends> {
  List<ComFriend>? friends;
  bool failed = false, _loading = false;
  // Only while the panel is open and the window is showing.
  late final VisibleTimer _timer;

  @override
  void initState() {
    super.initState();
    _load();
    _timer = VisibleTimer(windowShown, const Duration(seconds: 5), _load, refreshOnResume: true);
  }

  @override
  void dispose() {
    _timer.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (_loading) return;
    _loading = true;
    try {
      final next = await widget.state.api.comFriends(widget.groupId);
      if (!mounted) return;
      setState(() {
        friends = next;
        failed = false;
      });
    } catch (_) {
      // Never leave someone shown as in a queue or match that may be long over.
      if (mounted) {
        setState(() {
          friends = null;
          failed = true;
        });
      }
    } finally {
      _loading = false;
    }
  }

  // The friend whose DM is being opened.
  String? _opening;

  Future<void> _message(User user) async {
    if (_opening != null) return;
    setState(() => _opening = user.id);
    try {
      final dm = await widget.state.dmWithUser(user.id);
      if (mounted) widget.message(dm);
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _opening = null);
    }
  }

  /// Whether you can add anyone to your party now: you lead it, there's room and you aren't in a queue or match.
  bool get _canInvite {
    final data = widget.data;
    if (data == null || data.queued != null || data.match != null || data.offer != null) return false;
    if (data.party.isNotEmpty && data.party.first.id != widget.state.user?.id) return false;
    return math.max(1, data.party.length) + data.pending.length < 5;
  }

  Widget? _inviteButton(ComFriend f) {
    final strings = context.l10n;
    if (widget.data?.pending.any((p) => p.id == f.user.id) == true) {
      return IconButton(
        tooltip: strings.comPending,
        icon: const Icon(Icons.schedule_rounded, size: 20),
        onPressed: null,
      );
    }
    // Someone already in a party, queue or match can't be invited.
    if (!f.member || !f.online || f.activity != null || !_canInvite) return null;
    return IconButton(
      tooltip: strings.comInviteParty,
      icon: Icon(Icons.person_add_alt, size: 20, color: accent),
      onPressed: widget.invite == null ? null : () => widget.invite!(f.user),
    );
  }

  Widget _row(ComFriend f) {
    final strings = context.l10n;
    final mode = '${f.size}v${f.size}';
    final (icon, label) = switch (f.activity) {
      ComActivity.match => (
        Icons.sports_esports_outlined,
        [strings.comFriendMatch(mode), if (f.score.length == 2) f.score.join(' – ')].join('  ·  '),
      ),
      ComActivity.queue => (Icons.search_rounded, strings.comFriendQueue(mode)),
      ComActivity.party => (Icons.groups_outlined, strings.comFriendParty('${f.party}')),
      null => (null, null),
    };
    return ListTile(
      key: ValueKey(f.user.id),
      contentPadding: const EdgeInsets.only(left: 17, right: 8),
      leading: Opacity(
        opacity: f.online ? 1 : .5,
        child: Avatar(f.user.username, size: 36, status: f.status),
      ),
      title: Text(
        f.user.name,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(fontWeight: FontWeight.w600, color: f.online ? null : mutedText),
      ),
      subtitle: label == null
          ? null
          : Row(
              children: [
                Icon(icon, size: 15, color: accent),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: accent, fontSize: 13),
                  ),
                ),
              ],
            ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          ?_inviteButton(f),
          IconButton(
            tooltip: strings.message,
            icon: const Icon(Icons.chat_bubble_outline_rounded, size: 20),
            onPressed: _opening == null ? () => _message(f.user) : null,
          ),
        ],
      ),
      // Someone who isn't in the COM server has no COM profile.
      onTap: () {
        if (!f.member || !openComProfile(context, f.user)) showProfile(context, widget.state, f.user);
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final strings = context.l10n;
    final all = friends;
    if (all == null) {
      return Center(
        child: failed
            ? Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(strings.connectionError, textAlign: TextAlign.center, style: _ComViewState._hint),
                  TextButton(onPressed: _load, child: Text(strings.retry)),
                ],
              )
            : const CircularProgressIndicator(),
      );
    }
    if (all.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(strings.comNoFriends, textAlign: TextAlign.center, style: _ComViewState._hint),
        ),
      );
    }
    // In a match first, then queues, then parties. The server sorts by name.
    final active = [
      for (final activity in ComActivity.values) ...all.where((f) => f.activity == activity),
    ];
    final online = all.where((f) => f.online && f.activity == null).toList();
    final offline = all.where((f) => !f.online).toList();
    final rows = <Object>[
      if (active.isNotEmpty) ...[strings.comFriendsActive('${active.length}'), ...active],
      if (online.isNotEmpty) ...[strings.comFriendsOnline('${online.length}'), ...online],
      if (offline.isNotEmpty) ...[strings.comFriendsOffline('${offline.length}'), ...offline],
    ];
    return ListView.builder(
      primary: false,
      padding: EdgeInsets.only(bottom: 12 + MediaQuery.paddingOf(context).bottom),
      itemCount: rows.length,
      itemBuilder: (_, i) => switch (rows[i]) {
        final ComFriend f => _row(f),
        final title => Padding(
          padding: const EdgeInsets.fromLTRB(17, 16, 17, 4),
          child: Text(
            '$title',
            style: const TextStyle(color: mutedText, fontSize: 13, fontWeight: FontWeight.w700),
          ),
        ),
      },
    );
  }
}
