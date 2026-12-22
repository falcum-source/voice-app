part of 'com_view.dart';

/// Your friends: who is in a COM match, queue or party, who else is online, then everyone offline.
class _ComFriends extends StatefulWidget {
  const _ComFriends(this.state, this.groupId);
  final AppState state;
  final String groupId;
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

  Widget _row(ComFriend f) {
    final strings = context.l10n;
    final mode = '${f.size}v${f.size}';
    final (icon, label) = switch (f.activity) {
      ComActivity.match => (Icons.sports_esports_outlined, strings.comFriendMatch(mode)),
      ComActivity.queue => (Icons.search_rounded, strings.comFriendQueue(mode)),
      ComActivity.party => (Icons.groups_outlined, strings.comFriendParty('${f.party}')),
      null => (null, null),
    };
    return ListTile(
      key: ValueKey(f.user.id),
      contentPadding: const EdgeInsets.symmetric(horizontal: 17),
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
      padding: const EdgeInsets.only(bottom: 12),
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
