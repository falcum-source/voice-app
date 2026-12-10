// Searching messages, from the magnifier in a chat's header: by words, in this channel or the whole server, from
// someone, and since or before a day. Each result shows who wrote it, when, where, and its words with the match
// lit up; picking one opens its channel and scrolls to it.
// End-to-end encrypted DMs and group chats: the server can't read those messages, so it can't search them. They're
// searched here instead, among the ones this chat has loaded (and so opened) on this device, with a note saying so.
import 'dart:async';
import 'dart:math' show max;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../api.dart';
import '../chat.dart';
import '../e2ee.dart';
import '../state.dart';
import '../voice.dart' show ToggleKey;
import 'chat_view.dart' show ChatScreen;
import 'theme.dart';
import 'swipe_back.dart';

/// Opens the search for [chat] (in a server, it can search the whole server too). On a wide screen it drops down
/// from the top right, under the magnifier (or [corner], its top-right corner, when opened with Ctrl+F); on a
/// phone it's a dialog of its own. "@" and a name finds someone and opens your DM with them; with no [chat] open
/// (Ctrl+F on the friends list, a server's voice or member view), the search only finds people.
Future<void> showMessageSearch(BuildContext context, AppState state, ChannelChat? chat, {Offset? corner}) {
  final screen = MediaQuery.sizeOf(context);
  if (screen.width < 820) {
    return showAppDialog<void>(
      context: context,
      builder: (_) => _SearchDialog(state: state, chat: chat, outer: context),
    );
  }
  if (corner == null) {
    // Under the button it was opened from.
    final box = context.findRenderObject() as RenderBox?;
    corner = box != null && box.hasSize
        ? box.localToGlobal(box.size.bottomRight(Offset.zero))
        : Offset(screen.width - 8, 56);
  }
  return showDialog<void>(
    context: context,
    barrierColor: Colors.transparent,
    builder: (_) => _SearchDialog(state: state, chat: chat, outer: context, corner: corner),
  );
}

/// The search's shortcut (Settings → Shortcuts): Ctrl+F unless changed, none once removed. It works while the app
/// is in front (Flutter's key id, with Ctrl 1, Shift 2, Alt 4 held); on a Mac, Cmd counts as Ctrl.
class SearchShortcut {
  static final standard = ToggleKey(LogicalKeyboardKey.keyF.keyId, ToggleKey.ctrl, 'F');
  static final key = ValueNotifier<ToggleKey?>(standard);
  static bool _loaded = false;

  static Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final code = prefs.getInt('searchKey');
      if (code == null) return; // never changed: Ctrl+F
      key.value = code == 0
          ? null
          : ToggleKey(code, prefs.getInt('searchKeyMods') ?? 0, prefs.getString('searchKeyName') ?? 'Key $code');
    } catch (e) {
      debugPrint('Search shortcut: $e');
    }
  }

  /// Sets it ([to] null: no shortcut).
  static Future<void> set(ToggleKey? to) async {
    key.value = to;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt('searchKey', to?.code ?? 0);
      await prefs.setInt('searchKeyMods', to?.mods ?? 0);
      await prefs.setString('searchKeyName', to?.name ?? '');
    } catch (e) {
      debugPrint('Saving the search shortcut: $e');
    }
  }
}

/// The search's shortcut ([SearchShortcut], Ctrl+F unless changed) was pressed.
bool isFindKey(KeyEvent event) {
  final key = SearchShortcut.key.value;
  if (key == null || event is! KeyDownEvent || event.logicalKey.keyId != key.code) return false;
  final keys = HardwareKeyboard.instance;
  final mods =
      (keys.isControlPressed || keys.isMetaPressed ? ToggleKey.ctrl : 0) |
      (keys.isShiftPressed ? ToggleKey.shift : 0) |
      (keys.isAltPressed ? ToggleKey.alt : 0);
  return mods == key.mods;
}

class _SearchDialog extends StatefulWidget {
  const _SearchDialog({required this.state, required this.chat, required this.outer, this.corner});
  final AppState state;
  final ChannelChat? chat;

  /// Where the search hangs from (its top-right corner) on a wide screen; null on a phone (a dialog in the middle).
  final Offset? corner;

  /// Where the search was opened from: its navigator opens the result's channel.
  final BuildContext outer;

  @override
  State<_SearchDialog> createState() => _SearchDialogState();
}

class _SearchDialogState extends State<_SearchDialog> {
  final words = TextEditingController();
  bool wholeServer = false;
  User? from;
  DateTime? since;
  DateTime? before;

  List<SearchHit>? hits;
  bool more = false;
  bool encrypted = false;
  bool loading = false;
  String? error;

  /// The words searched for last, to light up in the results.
  List<String> _searched = const [];

  /// Bumped by each new search, so a slow answer to an older one is dropped.
  int _ticket = 0;

  ChannelChat get chat => widget.chat!;

  /// Finding someone to message, not messages: "@" and a name, or anything typed with no chat open.
  String? get _personQuery {
    final text = words.text.trimLeft();
    if (text.startsWith('@')) return text.substring(1).trim().toLowerCase();
    return widget.chat == null ? text.trim().toLowerCase() : null;
  }

  /// Who "@" can find: your friends, the people in your DMs and group chats, and this server's members.
  List<User> _matches(String query) {
    final state = widget.state;
    final me = state.user?.id;
    final seen = <String>{};
    final all = [
      for (final u in [
        ...state.friends.friends,
        for (final d in state.dms) ...d.members,
        ...?state.group?.members,
      ])
        if (u.id != me && seen.add(u.id)) u,
    ];
    bool has(User u, bool Function(String) test) =>
        test(u.name.toLowerCase()) || test(shownName(u.username).toLowerCase());
    // Names that start with what's typed first, then ones that have it anywhere.
    return [
      ...all.where((u) => has(u, (n) => n.startsWith(query))),
      ...all.where((u) => !has(u, (n) => n.startsWith(query)) && has(u, (n) => n.contains(query))),
    ].take(8).toList();
  }

  /// Opens (or starts) your DM with [person], closing the search.
  Future<void> _message(User person) async {
    final state = widget.state;
    final navigator = Navigator.of(context);
    final wide = MediaQuery.sizeOf(context).width >= 820;
    navigator.pop();
    try {
      await state.messageUser(person.id);
      if (!wide && state.chat != null) {
        // On a phone the DM opens as its own page, from the main screen.
        final opened = state.chat!;
        navigator.popUntil((route) => route.isFirst);
        unawaited(navigator.push(SwipeBackRoute<void>(builder: (_) => ChatScreen(state, opened))));
      }
    } catch (e) {
      if (widget.outer.mounted) showError(widget.outer, e);
    }
  }

  /// The people the results can be from: the server's members, or the DM's or group chat's.
  List<User> get _people {
    if (chat.isServer) return widget.state.group?.members ?? const [];
    return widget.state.dms.where((d) => d.channelId == chat.channelId).firstOrNull?.members ?? const [];
  }

  @override
  void dispose() {
    words.dispose();
    super.dispose();
  }

  bool get _ready => words.text.trim().isNotEmpty || from != null;

  Future<void> _search({bool next = false}) async {
    if (_personQuery != null) {
      // Enter picks the first person found.
      final first = _matches(_personQuery!).firstOrNull;
      if (!next && first != null) unawaited(_message(first));
      return;
    }
    if (!_ready || (next && loading)) return;
    final ticket = ++_ticket;
    setState(() {
      loading = true;
      error = null;
      if (!next) _searched = _wordsOf(words.text);
    });
    try {
      final page = await chat.api.searchMessages(
        channelId: wholeServer ? null : chat.channelId,
        groupId: wholeServer ? widget.state.group?.id : null,
        words: words.text,
        from: from?.id,
        after: since,
        before: before,
        beforeSeq: next ? hits?.lastOrNull?.message.seq : null,
      );
      if (!mounted || ticket != _ticket) return;
      var found = [...?(next ? hits : null), ...page.hits];
      if (!next && !chat.isServer) found = _withLoaded(found);
      setState(() {
        hits = found;
        more = page.more;
        encrypted = encrypted && next || page.encrypted;
        loading = false;
      });
    } catch (e) {
      if (!mounted || ticket != _ticket) return;
      setState(() {
        error = e.toString();
        loading = false;
      });
    }
  }

  /// In a DM or group chat: the server's results, with the loaded messages that match added (encrypted ones are only
  /// readable here), newest first.
  List<SearchHit> _withLoaded(List<SearchHit> found) {
    final have = {for (final h in found) h.message.id};
    final wanted = _wordsOf(words.text).map((w) => w.toLowerCase()).toList();
    final local = [
      for (final m in chat.messages)
        if (m.seq > 0 &&
            !m.deleted &&
            m.kind == null &&
            !have.contains(m.id) &&
            (from == null || m.userId == from!.id) &&
            (since == null || !m.at.isBefore(since!)) &&
            (before == null || m.at.isBefore(before!)) &&
            wanted.every((w) => m.text.toLowerCase().contains(w)))
          SearchHit(m, channelId: chat.channelId, channelName: chat.channelName),
    ];
    if (local.isEmpty) return found;
    return [...found, ...local]..sort((a, b) => b.message.seq.compareTo(a.message.seq));
  }

  Future<void> _pickPerson() async {
    String key(User u) => shownName(u.username).toLowerCase();
    final people = [..._people]..sort((a, b) => key(a).compareTo(key(b)));
    final picked = await showAppDialog<User>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('From'),
        children: [
          SizedBox(
            width: 320,
            height: (people.length * 48.0).clamp(48, 360),
            child: ListView(
              children: [
                for (final p in people)
                  ListTile(
                    leading: Avatar(p.username, size: 28),
                    title: Text(shownName(p.username)),
                    onTap: () => Navigator.pop(context, p),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
    if (picked == null) return;
    setState(() => from = picked);
    unawaited(_search());
  }

  Future<void> _pickDay({required bool isSince}) async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: (isSince ? since : before) ?? now,
      firstDate: DateTime(2024),
      lastDate: DateTime(now.year, now.month, now.day + 1),
    );
    if (picked == null) return;
    // The start of that day here: "since" counts it in, "before" stops just before it.
    final day = DateTime(picked.year, picked.month, picked.day);
    setState(() => isSince ? since = day : before = day);
    if (_ready) unawaited(_search());
  }

  /// Opens the result's channel (closing the search) and scrolls to it there.
  Future<void> _open(SearchHit hit) async {
    final (state, chat) = (widget.state, widget.chat);
    final navigator = Navigator.of(context);
    final wide = MediaQuery.sizeOf(context).width >= 820;
    navigator.pop();
    var target = state.chat;
    if (hit.channelId != chat?.channelId) {
      final channel = state.group?.channels.where((c) => c.id == hit.channelId).firstOrNull;
      if (channel == null) return;
      // On a phone the channel is its own page: back to the server first, then into the result's channel.
      if (!wide) navigator.popUntil((route) => route.isFirst);
      state.openChannel(channel);
      target = state.chat;
      if (!wide && target != null) {
        final opened = target;
        unawaited(navigator.push(SwipeBackRoute<void>(builder: (_) => ChatScreen(state, opened))));
      }
    }
    if (target == null) return;
    final reached = await target.focusOn(hit.message.id, hit.message.seq);
    if (!reached && widget.outer.mounted) showMessage(widget.outer, 'That message is too far back to scroll to.');
  }

  @override
  Widget build(BuildContext context) {
    final list = hits;
    final corner = widget.corner;
    final people = _personQuery;
    final noChat = widget.chat == null;
    final screen = MediaQuery.sizeOf(context);
    return AlertDialog(
      alignment: corner == null ? null : Alignment.topRight,
      insetPadding: corner == null
          ? null
          : EdgeInsets.fromLTRB(16, corner.dy + 4, max(8.0, screen.width - corner.dx), 16),
      contentPadding: corner == null ? null : const EdgeInsets.all(16),
      title: corner != null
          ? null
          : Row(
              children: [
                const Icon(Icons.search),
                const SizedBox(width: 8),
                Text(noChat ? 'Find someone' : 'Search messages'),
              ],
            ),
      content: SizedBox(
        width: corner == null ? 520 : 440,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: words,
              autofocus: true,
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                hintText: noChat
                    ? 'Find someone to message'
                    : chat.isServer && wholeServer
                    ? 'Search the server, or @ someone'
                    : 'Search ${chat.isServer ? '#' : ''}${chat.channelName}, or @ someone',
                prefixIcon: const Icon(Icons.search),
                suffixIcon: IconButton(
                  tooltip: 'Search',
                  icon: const Icon(Icons.arrow_forward),
                  onPressed: _ready && (people == null || _matches(people).isNotEmpty) ? () => _search() : null,
                ),
              ),
              onChanged: (_) => setState(() {}),
              onSubmitted: (_) => _search(),
            ),
            if (people != null) ...[const SizedBox(height: 8), Flexible(child: _peopleList(people))],
            if (people == null) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                if (chat.isServer && widget.state.group != null) ...[
                  ChoiceChip(
                    label: const Text('This channel'),
                    selected: !wholeServer,
                    onSelected: (_) {
                      setState(() => wholeServer = false);
                      if (_ready) unawaited(_search());
                    },
                  ),
                  ChoiceChip(
                    label: const Text('Whole server'),
                    selected: wholeServer,
                    onSelected: (_) {
                      setState(() => wholeServer = true);
                      if (_ready) unawaited(_search());
                    },
                  ),
                ],
                _FilterChip(
                  icon: Icons.person_outline,
                  label: from == null ? 'From anyone' : 'From ${shownName(from!.username)}',
                  set: from != null,
                  onPressed: _pickPerson,
                  onClear: () {
                    setState(() => from = null);
                    if (_ready) unawaited(_search());
                  },
                ),
                _FilterChip(
                  icon: Icons.event_outlined,
                  label: since == null ? 'Since…' : 'Since ${_day(since!)}',
                  set: since != null,
                  onPressed: () => _pickDay(isSince: true),
                  onClear: () {
                    setState(() => since = null);
                    if (_ready) unawaited(_search());
                  },
                ),
                _FilterChip(
                  icon: Icons.event_busy_outlined,
                  label: before == null ? 'Before…' : 'Before ${_day(before!)}',
                  set: before != null,
                  onPressed: () => _pickDay(isSince: false),
                  onClear: () {
                    setState(() => before = null);
                    if (_ready) unawaited(_search());
                  },
                ),
              ],
            ),
            if (!chat.isServer && (encrypted || chat.api.e2ee.security[chat.chatId] == ChatSecurity.encrypted))
              const Padding(
                padding: EdgeInsets.only(top: 10),
                child: Text(
                  'Encrypted messages can only be searched on your device, among the ones loaded in this chat. '
                  'Scroll up in the chat to load older ones.',
                  style: TextStyle(fontSize: 12, color: mutedText),
                ),
              ),
            const SizedBox(height: 8),
            Flexible(child: _results(list)),
            ],
          ],
        ),
      ),
      // Dropped down from the top right, it closes like a menu: a click outside or Esc.
      actions: corner != null
          ? null
          : [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close'))],
    );
  }

  /// The people "@" finds, picked to open your DM with them.
  Widget _peopleList(String query) {
    final found = _matches(query);
    if (found.isEmpty) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 16),
        child: Text('No one found.', style: TextStyle(color: mutedText)),
      );
    }
    return ListView(
      shrinkWrap: true,
      children: [
        for (final (i, u) in found.indexed)
          ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 8),
            // The first is what Enter opens.
            selected: i == 0,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
            leading: Avatar(u.username, size: 32, status: widget.state.statusOf(u)),
            title: Text(u.name, overflow: TextOverflow.ellipsis),
            subtitle: u.name == shownName(u.username)
                ? null
                : Text(shownName(u.username), style: const TextStyle(fontSize: 12, color: mutedText)),
            trailing: const Icon(Icons.chat_bubble_outline, size: 18),
            onTap: () => _message(u),
          ),
      ],
    );
  }

  Widget _results(List<SearchHit>? list) {
    if (error != null) return Text(error!, style: const TextStyle(color: danger));
    if (list == null) {
      return loading
          ? const SizedBox(height: 80, child: Center(child: CircularProgressIndicator(strokeWidth: 2)))
          : const SizedBox.shrink();
    }
    if (list.isEmpty && !loading) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 16),
        child: Text('No messages found.', style: TextStyle(color: mutedText)),
      );
    }
    final showChannel = wholeServer && chat.isServer;
    return ListView.separated(
      shrinkWrap: true,
      itemCount: list.length + (more || loading ? 1 : 0),
      separatorBuilder: (_, _) => const Divider(height: 1),
      itemBuilder: (context, i) {
        if (i == list.length) {
          return Center(
            child: loading
                ? const Padding(padding: EdgeInsets.all(12), child: CircularProgressIndicator(strokeWidth: 2))
                : TextButton(onPressed: () => _search(next: true), child: const Text('Show older results')),
          );
        }
        final hit = list[i];
        final m = hit.message;
        final words = m.text.isNotEmpty ? m.text : (m.hasVideo ? '🎬 Video' : (m.hasPicture ? '📷 Photo' : ''));
        return ListTile(
          contentPadding: EdgeInsets.zero,
          leading: Avatar(m.username, size: 32),
          title: Text(
            [shownName(m.username), _when(m.at), if (showChannel) '#${hit.channelName}'].join(' · '),
            style: const TextStyle(fontSize: 13, color: mutedText),
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: Text.rich(
            TextSpan(children: _lit(words, _searched)),
            maxLines: 4,
            overflow: TextOverflow.ellipsis,
          ),
          onTap: () => _open(hit),
        );
      },
    );
  }
}

/// A filter's chip: tap to choose, × to clear once set.
class _FilterChip extends StatelessWidget {
  const _FilterChip({
    required this.icon,
    required this.label,
    required this.set,
    required this.onPressed,
    required this.onClear,
  });
  final IconData icon;
  final String label;
  final bool set;
  final VoidCallback onPressed;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) => InputChip(
    avatar: Icon(icon, size: 18),
    label: Text(label),
    selected: set,
    showCheckmark: false,
    onPressed: onPressed,
    onDeleted: set ? onClear : null,
  );
}

List<String> _wordsOf(String text) => text.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();

/// [text] with every place one of [words] is (any case) lit up.
List<TextSpan> _lit(String text, List<String> words) {
  final lower = text.toLowerCase();
  final marked = List<bool>.filled(text.length, false);
  for (final word in words) {
    final w = word.toLowerCase();
    // Lower-casing can change a string's length in rare scripts; then nothing is lit rather than the wrong letters.
    if (w.isEmpty || lower.length != text.length) continue;
    for (var at = lower.indexOf(w); at >= 0; at = lower.indexOf(w, at + w.length)) {
      for (var i = at; i < at + w.length; i++) {
        marked[i] = true;
      }
    }
  }
  final spans = <TextSpan>[];
  var start = 0;
  for (var i = 1; i <= text.length; i++) {
    if (i == text.length || marked[i] != marked[start]) {
      final part = text.substring(start, i);
      spans.add(
        marked[start]
            ? TextSpan(
                text: part,
                style: TextStyle(fontWeight: FontWeight.w700, backgroundColor: accent.withValues(alpha: .3)),
              )
            : TextSpan(text: part),
      );
      start = i;
    }
  }
  return spans;
}

String _two(int n) => n.toString().padLeft(2, '0');
const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
String _day(DateTime t) => '${t.day} ${_months[t.month - 1]} ${t.year}';

/// When a result was sent: the time today, else the day and time.
String _when(DateTime t) {
  final now = DateTime.now();
  final clock = '${_two(t.hour)}:${_two(t.minute)}';
  if (t.year == now.year && t.month == now.month && t.day == now.day) return 'Today $clock';
  return '${t.day} ${_months[t.month - 1]}${t.year == now.year ? '' : ' ${t.year}'}, $clock';
}
