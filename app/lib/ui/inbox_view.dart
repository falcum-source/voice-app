// The inbox: the newest messages that tagged you (by your @name, a role you're in, @everyone / @here) or replied to
// you, in all your servers, read or not. Chips along the top show only one server's. Picking one opens its server
// and channel and scrolls to it.
import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../state.dart';
import 'chat_view.dart' show ChatScreen;
import 'custom_emoji.dart' show ServerAvatar;
import 'swipe_back.dart';
import 'theme.dart';

/// Opens the inbox.
Future<void> showInbox(BuildContext context, AppState state) => showAppDialog<void>(
  context: context,
  builder: (_) => _InboxDialog(state: state, outer: context),
);

/// How many messages for you there are in all your servers (the inbox button's count).
int inboxCount(AppState state) => state.groups.fold(0, (n, g) => n + state.mentionsIn(g));

class _InboxDialog extends StatefulWidget {
  const _InboxDialog({required this.state, required this.outer});
  final AppState state;

  /// Where the inbox was opened from: its navigator opens the message's channel.
  final BuildContext outer;

  @override
  State<_InboxDialog> createState() => _InboxDialogState();
}

class _InboxDialogState extends State<_InboxDialog> {
  /// The server shown (null: all of them).
  String? server;

  List<InboxHit>? hits;
  int? next;
  bool loading = false;
  String? error;

  /// Bumped by each new load, so a slow answer to an older one is dropped.
  int _ticket = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load({bool more = false}) async {
    if (more && (loading || next == null)) return;
    final ticket = ++_ticket;
    setState(() {
      loading = true;
      error = null;
      if (!more) hits = null;
    });
    try {
      final page = await widget.state.api.inbox(groupId: server, beforeSeq: more ? next : null);
      if (!mounted || ticket != _ticket) return;
      setState(() {
        hits = [...?(more ? hits : null), ...page.hits];
        next = page.nextBeforeSeq;
        loading = false;
      });
    } catch (e) {
      if (!mounted || ticket != _ticket) return;
      // What's shown stays, with "Show older" to try again.
      if (more) showError(context, e);
      setState(() {
        if (!more) error = e.toString();
        loading = false;
      });
    }
  }

  void _pick(String? id) {
    if (server == id) return;
    setState(() => server = id);
    unawaited(_load());
  }

  /// Opens the message's server and channel (closing the inbox) and scrolls to it there.
  Future<void> _open(InboxHit hit) async {
    final state = widget.state;
    final outer = widget.outer;
    final navigator = Navigator.of(context);
    final wide = MediaQuery.sizeOf(context).width >= 820;
    navigator.pop();
    try {
      if (state.group?.id != hit.groupId) await state.openGroup(hit.groupId);
    } catch (e) {
      if (outer.mounted) showError(outer, e);
      return;
    }
    final channel = state.group?.channels.where((c) => c.id == hit.channelId).firstOrNull;
    if (channel == null) {
      if (outer.mounted) showMessage(outer, 'You can’t see #${hit.channelName} any more.');
      return;
    }
    // On a phone the channel is its own page: back to the server first, then into the message's channel.
    if (!wide) navigator.popUntil((route) => route.isFirst);
    state.openChannel(channel);
    final target = state.chat;
    if (target == null) return;
    if (!wide) unawaited(navigator.push(SwipeBackRoute<void>(builder: (_) => ChatScreen(state, target))));
    final reached = await target.focusOn(hit.message.id, hit.message.seq);
    if (!reached && outer.mounted) showMessage(outer, 'That message is too far back to scroll to.');
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    return AlertDialog(
      title: const Row(children: [Icon(Icons.alternate_email), SizedBox(width: 8), Text('Inbox')]),
      content: SizedBox(
        width: 520,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Messages that tagged you or replied to you in your servers.',
              style: TextStyle(fontSize: 12, color: mutedText),
            ),
            const SizedBox(height: 10),
            if (state.groups.length > 1)
              SizedBox(
                height: 40,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(
                        label: const Text('All servers'),
                        selected: server == null,
                        onSelected: (_) => _pick(null),
                      ),
                    ),
                    for (final g in state.groups)
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: ChoiceChip(
                          avatar: ServerAvatar(g.id, g.name, icon: g.icon, size: 20),
                          label: Text(g.name),
                          selected: server == g.id,
                          showCheckmark: false,
                          onSelected: (_) => _pick(g.id),
                        ),
                      ),
                  ],
                ),
              ),
            const SizedBox(height: 8),
            Flexible(child: _results()),
          ],
        ),
      ),
      actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close'))],
    );
  }

  Widget _results() {
    final list = hits;
    if (error != null) return Text(error!, style: const TextStyle(color: danger));
    if (list == null) {
      return const SizedBox(height: 80, child: Center(child: CircularProgressIndicator(strokeWidth: 2)));
    }
    if (list.isEmpty) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 16),
        child: Text('Nobody has tagged you yet.', style: TextStyle(color: mutedText)),
      );
    }
    final showServer = server == null;
    return ListView.separated(
      shrinkWrap: true,
      itemCount: list.length + (next != null || loading ? 1 : 0),
      separatorBuilder: (_, _) => const Divider(height: 1),
      itemBuilder: (context, i) {
        if (i == list.length) {
          return Center(
            child: loading
                ? const Padding(padding: EdgeInsets.all(12), child: CircularProgressIndicator(strokeWidth: 2))
                : TextButton(onPressed: () => _load(more: true), child: const Text('Show older')),
          );
        }
        final hit = list[i];
        final m = hit.message;
        final words = m.text.isNotEmpty ? m.text : m.attachmentPreview;
        return ListTile(
          contentPadding: EdgeInsets.zero,
          leading: Avatar(m.username, size: 32),
          title: Text(
            [
              shownName(m.username),
              _when(m.at),
              showServer ? '${hit.groupName} #${hit.channelName}' : '#${hit.channelName}',
            ].join(' · '),
            style: TextStyle(
              fontSize: 13,
              color: hit.unread ? null : mutedText,
              fontWeight: hit.unread ? FontWeight.w700 : null,
            ),
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (hit.reply)
                const Padding(
                  padding: EdgeInsets.only(right: 4, top: 2),
                  child: Tooltip(message: 'Replied to you', child: Icon(Icons.reply, size: 14, color: mutedText)),
                ),
              Expanded(child: Text(words, maxLines: 4, overflow: TextOverflow.ellipsis)),
            ],
          ),
          trailing: hit.unread
              ? Tooltip(
                  message: 'Not read yet',
                  child: Container(
                    width: 10,
                    height: 10,
                    decoration: const BoxDecoration(color: danger, shape: BoxShape.circle),
                  ),
                )
              : null,
          onTap: () => _open(hit),
        );
      },
    );
  }
}

String _two(int n) => n.toString().padLeft(2, '0');
const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/// When it was sent: the time today, else the day and time.
String _when(DateTime t) {
  final now = DateTime.now();
  final clock = '${_two(t.hour)}:${_two(t.minute)}';
  if (t.year == now.year && t.month == now.month && t.day == now.day) return 'Today $clock';
  return '${t.day} ${_months[t.month - 1]}${t.year == now.year ? '' : ' ${t.year}'}, $clock';
}
