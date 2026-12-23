// A tickets channel: bug reports, feature requests and questions instead of messages. The most voted show first.
// Everyone who can write in the channel opens tickets, votes for them and adds to them with replies; its moderators
// set their status (open, being worked on, done, closed). Each server sets up its own (ticket_settings.dart): its
// types of ticket, private tickets, votes, words above the list, helper roles.
import 'dart:async';

import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb;
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../audio_mode.dart';
import '../chat.dart';
import '../state.dart';
import '../updater.dart';
import '../visible_timer.dart';
import 'theme.dart';
import 'window_active.dart' show windowShown;
import 'ticket_pictures.dart';
import 'ticket_settings.dart';

/// A ticket's type as shown: (name, icon, colour). The server names it (a type taken out shows as "Other"); from an
/// older server, the channel's settings do.
(String, IconData, Color) _kind(Ticket ticket, TicketSettings settings) {
  final type = settings.types.where((t) => t.id == ticket.kind).firstOrNull ??
      TicketSettings.defaultTypes.where((t) => t.id == ticket.kind).firstOrNull;
  final (icon, color) = ticketIcon(ticket.kindIcon ?? type?.icon ?? 'note');
  return (ticket.kindName ?? type?.name ?? 'Other', icon, color);
}

/// (id, name, colour).
const ticketStatuses = [
  ('open', 'Open', Color(0xFF3FB950)),
  ('in_progress', 'In progress', Color(0xFFE3B341)),
  ('done', 'Done', Color(0xFFA371F7)),
  ('closed', 'Closed', Color(0xFF8B949E)),
];

(String, String, Color) _status(String id) =>
    ticketStatuses.firstWhere((s) => s.$1 == id, orElse: () => ticketStatuses.first);

/// The platform a ticket is opened from, so a bug report says where it happened.
String get _platform => kIsWeb
    ? 'Website'
    : isAndroid
    ? 'Android'
    : isIOS
    ? 'iOS'
    : switch (defaultTargetPlatform) {
        TargetPlatform.windows => 'Windows',
        TargetPlatform.macOS => 'Mac',
        TargetPlatform.linux => 'Linux',
        _ => defaultTargetPlatform.name,
      };

bool get _isPhone =>
    !kIsWeb && (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS);

String _ago(DateTime t) {
  final d = DateTime.now().difference(t);
  if (d.inMinutes < 1) return 'just now';
  if (d.inHours < 1) return '${d.inMinutes}m ago';
  if (d.inDays < 1) return '${d.inHours}h ago';
  if (d.inDays < 30) return '${d.inDays}d ago';
  return '${t.day}/${t.month}/${t.year}';
}

/// The channel's tickets, in place of its messages.
class TicketsView extends StatefulWidget {
  const TicketsView(this.state, this.chat, {super.key});
  final AppState state;
  final ChannelChat chat;

  @override
  State<TicketsView> createState() => _TicketsViewState();
}

class _TicketsViewState extends State<TicketsView> {
  TicketList? list;
  Object? error;

  /// Which kind to show (null: every kind), and whether done and closed ones show too.
  String? kind;
  bool showFinished = false;

  /// How the list is ordered: 'top' (most votes, as the server sends it), 'new' or 'old'.
  String sort = 'top';
  bool _loading = false;
  bool _again = false;

  /// How far you had seen the tickets when you opened the list: the ones after it, by others, are tagged "New" while
  /// it stays open (the server counts them as seen as soon as the list loads).
  int? _seenUpTo;

  @override
  void initState() {
    super.initState();
    // The server wakes the channel whenever a ticket in it changes.
    widget.chat.addListener(_load);
    _load();
  }

  @override
  void dispose() {
    widget.chat.removeListener(_load);
    super.dispose();
  }

  Future<void> _load() async {
    if (_loading) {
      _again = true;
      return;
    }
    _loading = true;
    try {
      final fresh = await widget.state.api.tickets(widget.chat.channelId);
      if (mounted) {
        setState(() {
          list = fresh;
          _seenUpTo ??= fresh.seenUpTo;
          error = null;
        });
      }
    } catch (e) {
      if (mounted && list == null) setState(() => error = e);
    } finally {
      _loading = false;
      if (_again && mounted) {
        _again = false;
        unawaited(_load());
      }
    }
  }

  Future<void> _vote(Ticket ticket) async {
    try {
      await widget.state.api.voteTicket(ticket.id, !ticket.voted);
      await _load();
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _setUp() async {
    final list = this.list;
    if (list == null) return;
    final saved = await showTicketSettings(
      context,
      widget.state.api,
      widget.chat.channelId,
      list.settings,
      widget.state.group,
    );
    if (saved == null || !mounted) return;
    if (kind != null && !saved.types.any((t) => t.id == kind)) setState(() => kind = null);
    await _load();
  }

  Future<void> _open() async {
    final settings = list?.settings ?? const TicketSettings();
    final made = await openTicketDialog(context, widget.state, widget.chat.channelId, settings, kind: kind);
    if (made == null || !mounted) return;
    await _load();
    if (mounted) await _show(made);
  }

  Future<void> _show(Ticket ticket) async {
    _prefetch(widget.state.api, ticket.id);
    await Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => TicketScreen(widget.state, ticket.id, preview: ticket, settings: list?.settings),
      ),
    );
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final list = this.list;
    if (list == null) {
      return error == null
          ? const Center(child: CircularProgressIndicator())
          : Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(error.toString(), style: const TextStyle(color: mutedText)),
                  const SizedBox(height: 8),
                  TextButton(onPressed: _load, child: const Text('Try again')),
                ],
              ),
            );
    }
    final settings = list.settings;
    // Without votes, "top" is the most recently active (as the server sends them).
    final finished = list.tickets.where((t) => t.status == 'done' || t.status == 'closed').length;
    final shown = list.tickets
        .where((t) => kind == null || t.kind == kind)
        .where((t) => showFinished || (t.status != 'done' && t.status != 'closed'))
        .toList();
    if (sort == 'new') shown.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    if (sort == 'old') shown.sort((a, b) => a.createdAt.compareTo(b.createdAt));
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
          child: Row(
            children: [
              Expanded(
                // The chips fade out at the right edge instead of being cut off there.
                child: ShaderMask(
                  blendMode: BlendMode.dstIn,
                  shaderCallback: (rect) => LinearGradient(
                    colors: const [Colors.white, Colors.white, Colors.transparent],
                    stops: [0, rect.width <= 40 ? 0 : 1 - 40 / rect.width, 1],
                  ).createShader(rect),
                  child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      _filter('All', null, null),
                      if (settings.types.length > 1)
                        for (final type in settings.types) _filter(type.name, type.id, ticketIcon(type.icon).$1),
                      if (finished > 0)
                        Padding(
                          padding: const EdgeInsets.only(left: 6),
                          child: FilterChip(
                            label: Text('Done & closed ($finished)'),
                            selected: showFinished,
                            onSelected: (v) => setState(() => showFinished = v),
                          ),
                        ),
                      const SizedBox(width: 32),
                    ],
                  ),
                ),
                ),
              ),
              PopupMenuButton<String>(
                popUpAnimationStyle: popupMotion(context),
                tooltip: 'Sort',
                icon: const Icon(Icons.sort),
                initialValue: sort,
                onSelected: (v) => setState(() => sort = v),
                itemBuilder: (_) => [
                  for (final (value, label) in [
                    ('top', settings.votes ? 'Most votes' : 'Recently active'),
                    ('new', 'Newest first'),
                    ('old', 'Oldest first'),
                  ])
                    CheckedPopupMenuItem(value: value, checked: sort == value, child: Text(label)),
                ],
              ),
              if (list.canSetUp)
                IconButton(tooltip: 'Set up tickets', onPressed: _setUp, icon: const Icon(Icons.tune_rounded)),
              if (list.canOpen) ...[
                const SizedBox(width: 8),
                FilledButton.icon(
                  onPressed: _open,
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('New ticket'),
                ),
              ],
            ],
          ),
        ),
        if (settings.intro.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 2, 12, 8),
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(color: cardColor, borderRadius: BorderRadius.circular(12)),
              child: SelectableText(settings.intro, style: const TextStyle(height: 1.35)),
            ),
          ),
        Expanded(
          child: shown.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      list.tickets.isEmpty
                          ? (!list.canOpen
                                ? 'No tickets yet.'
                                : settings.private && !list.canManage
                                ? 'No tickets yet. Only you and the team see the ones you open.'
                                : 'No tickets yet. Open one to get started.')
                          : 'No tickets here.',
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: mutedText),
                    ),
                  ),
                )
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView.builder(
                    padding: const EdgeInsets.fromLTRB(12, 4, 12, 16),
                    itemCount: shown.length,
                    itemBuilder: (context, i) => _TicketRow(
                      shown[i],
                      settings,
                      isNew: _seenUpTo != null && shown[i].number > _seenUpTo! && shown[i].authorId != widget.chat.myId,
                      onTap: () => _show(shown[i]),
                      // On a PC it starts loading as the mouse comes over it, so it's ready (or nearly) on the click.
                      onHover: () => _prefetch(widget.state.api, shown[i].id),
                      onVote: list.canOpen ? () => _vote(shown[i]) : null,
                      votes: settings.votes,
                    ),
                  ),
                ),
        ),
      ],
    );
  }

  Widget _filter(String label, String? id, IconData? icon) => Padding(
    padding: const EdgeInsets.only(right: 6),
    child: ChoiceChip(
      avatar: icon == null ? null : Icon(icon, size: 16),
      label: Text(label),
      selected: kind == id,
      onSelected: (_) => setState(() => kind = id),
    ),
  );
}

/// The vote button: an arrow and the number of votes, filled in once you've voted.
class _VoteButton extends StatelessWidget {
  const _VoteButton(this.ticket, this.onVote);
  final Ticket ticket;
  final VoidCallback? onVote;

  @override
  Widget build(BuildContext context) {
    final color = ticket.voted ? accent : mutedText;
    return Tooltip(
      message: onVote == null ? 'Votes' : (ticket.voted ? 'Take back your vote' : 'Vote for this'),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onVote,
        child: Container(
          width: 52,
          padding: const EdgeInsets.symmetric(vertical: 6),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            color: ticket.voted ? accent.withValues(alpha: .15) : Colors.white.withValues(alpha: .04),
            border: Border.all(color: ticket.voted ? accent.withValues(alpha: .6) : Colors.white12),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.arrow_upward_rounded, size: 18, color: color),
              Text(
                '${ticket.votes}',
                style: TextStyle(fontWeight: FontWeight.w700, color: color),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Badge extends StatelessWidget {
  const _Badge(this.text, this.color, {this.icon});
  final String text;
  final Color color;
  final IconData? icon;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
    decoration: BoxDecoration(color: color.withValues(alpha: .16), borderRadius: BorderRadius.circular(6)),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (icon != null) ...[Icon(icon, size: 13, color: color), const SizedBox(width: 4)],
        Flexible(
          child: Text(
            text,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 12, color: color, fontWeight: FontWeight.w600),
          ),
        ),
      ],
    ),
  );
}

class _TicketRow extends StatelessWidget {
  const _TicketRow(
    this.ticket,
    this.settings, {
    required this.onTap,
    this.onHover,
    this.onVote,
    this.isNew = false,
    this.votes = true,
  });
  final Ticket ticket;
  final TicketSettings settings;
  final bool votes;
  final bool isNew;
  final VoidCallback onTap;
  final VoidCallback? onHover;
  final VoidCallback? onVote;

  @override
  Widget build(BuildContext context) {
    final (kindName, kindIcon, kindColor) = _kind(ticket, settings);
    final (_, statusName, statusColor) = _status(ticket.status);
    final finished = ticket.status == 'done' || ticket.status == 'closed';
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: cardColor,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          onHover: onHover == null ? null : (over) => over ? onHover!() : null,
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Row(
              children: [
                if (votes) ...[_VoteButton(ticket, onVote), const SizedBox(width: 12)],
                Expanded(
                  child: Opacity(
                    opacity: finished ? .6 : 1,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          ticket.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15),
                        ),
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            if (isNew) _Badge('New', accent),
                            _Badge(kindName, kindColor, icon: kindIcon),
                            _Badge(statusName, statusColor),
                            Text(
                              '#${ticket.number} · ${shownName(ticket.authorName)} · ${_ago(ticket.updatedAt)}',
                              style: const TextStyle(fontSize: 12, color: mutedText),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
                if (ticket.pictureCount > 0) ...[
                  const SizedBox(width: 8),
                  const Icon(Icons.image_outlined, size: 16, color: mutedText),
                  const SizedBox(width: 4),
                  Text('${ticket.pictureCount}', style: const TextStyle(color: mutedText)),
                ],
                if (ticket.videoCount > 0) ...[
                  const SizedBox(width: 8),
                  const Icon(Icons.videocam_outlined, size: 16, color: mutedText),
                  const SizedBox(width: 4),
                  Text('${ticket.videoCount}', style: const TextStyle(color: mutedText)),
                ],
                if (ticket.replies > 0) ...[
                  const SizedBox(width: 8),
                  const Icon(Icons.chat_bubble_outline_rounded, size: 16, color: mutedText),
                  const SizedBox(width: 4),
                  Text('${ticket.replies}', style: const TextStyle(color: mutedText)),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// "New ticket": its type (one of the channel's), a title, a description and pictures or videos (screenshots, recordings). The app's version
/// and platform go with it on their own, if the channel takes them. With [editing]: the same form, filled in, to
/// change that ticket.
Future<Ticket?> openTicketDialog(
  BuildContext context,
  AppState state,
  String channelId,
  TicketSettings settings, {
  String? kind,
  Ticket? editing,
}) {
  final title = TextEditingController(text: editing?.title ?? '');
  final body = TextEditingController(text: editing?.body ?? '');
  var chosen = editing?.kind ?? kind ?? settings.types.first.id;
  var sending = false;
  final pictures = TicketPictureDraft(editing?.pictures ?? const []);
  // The channel pictures are uploaded to (unknown when editing a ticket from a server before pictures).
  final channel = editing == null ? channelId : editing.channelId ?? '';
  return showAppDialog<Ticket>(
    context: context,
    builder: (context) => DisposeWith(
      [title, body, pictures],
      child: StatefulBuilder(
        builder: (context, setState) {
          Future<void> send() async {
            if (sending) return;
            if (title.text.trim().length < 3) return showMessage(context, 'Give it a title (at least 3 characters).');
            if (body.text.trim().isEmpty) return showMessage(context, 'Add a description.');
            if (pictures.adding) {
              return showMessage(context, 'Wait a moment: the pictures and videos are still being added.');
            }
            setState(() => sending = true);
            try {
              final uploaded = channel.isEmpty ? null : await pictures.upload(state.api, channel);
              final ticket = editing != null
                  ? await state.api.changeTicket(
                      editing.id,
                      kind: chosen,
                      title: title.text.trim(),
                      body: body.text.trim(),
                      pictureIds: uploaded?.pictures,
                      videoIds: uploaded?.videos,
                    )
                  : await state.api.openTicket(
                      channelId,
                      kind: chosen,
                      title: title.text.trim(),
                      body: body.text.trim(),
                      appVersion: settings.appInfo ? (appVersion.isEmpty ? 'dev' : appVersion) : null,
                      platform: settings.appInfo ? _platform : null,
                      pictureIds: uploaded?.pictures ?? const [],
                      videoIds: uploaded?.videos ?? const [],
                    );
              if (context.mounted) Navigator.pop(context, ticket);
            } catch (e) {
              if (context.mounted) {
                setState(() => sending = false);
                showError(context, e);
              }
            }
          }

          final hint = settings.types.where((t) => t.id == chosen).firstOrNull?.hint ?? '';
          return TicketPictureListener(
            draft: pictures,
            child: AlertDialog(
              title: Text(editing == null ? 'New ticket' : 'Edit ticket #${editing.number}'),
              content: SizedBox(
                width: 480,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (editing == null && settings.intro.isNotEmpty) ...[
                        Text(settings.intro, style: const TextStyle(fontSize: 13, color: mutedText)),
                        const SizedBox(height: 12),
                      ],
                      if (settings.types.length > 1) ...[
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            for (final type in settings.types)
                              Builder(
                                builder: (_) {
                                  final (icon, color) = ticketIcon(type.icon);
                                  return ChoiceChip(
                                    avatar: Icon(icon, size: 16, color: color),
                                    label: Text(type.name),
                                    selected: chosen == type.id,
                                    onSelected: (_) => setState(() => chosen = type.id),
                                  );
                                },
                              ),
                          ],
                        ),
                        const SizedBox(height: 14),
                      ],
                      TextField(
                        controller: title,
                        autofocus: true,
                        maxLength: 120,
                        textCapitalization: TextCapitalization.sentences,
                        decoration: InputDecoration(
                          labelText: 'Title',
                          hintText: switch (chosen) {
                            'bug' => 'Short summary of the problem',
                            'feature' => 'Short summary of the idea',
                            'question' => 'Your question in a few words',
                            _ => 'What it is about',
                          },
                        ),
                      ),
                      const SizedBox(height: 8),
                      TextField(
                        controller: body,
                        minLines: 5,
                        maxLines: 12,
                        maxLength: 5000,
                        textCapitalization: TextCapitalization.sentences,
                        keyboardType: TextInputType.multiline,
                        decoration: InputDecoration(
                          labelText: 'Description',
                          hintText: hint.isEmpty ? null : hint,
                          alignLabelWithHint: true,
                        ),
                      ),
                      if (channel.isNotEmpty) ...[
                        TicketPictureDraftView(pictures, api: state.api),
                        if (!_isPhone)
                          const Padding(
                            padding: EdgeInsets.only(top: 4),
                            child: Text(
                              'Screenshots can be pasted with Ctrl+V.',
                              style: TextStyle(fontSize: 12, color: mutedText),
                            ),
                          ),
                        const SizedBox(height: 10),
                      ],
                      if (editing == null && settings.appInfo)
                        Text(
                          'Sent with it: $appName ${appVersion.isEmpty ? 'dev' : appVersion} on $_platform.',
                          style: const TextStyle(fontSize: 12, color: mutedText),
                        ),
                    ],
                  ),
                ),
              ),
              actions: [
                TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
                FilledButton(onPressed: sending ? null : send, child: Text(editing == null ? 'Open ticket' : 'Save')),
              ],
            ),
          );
        },
      ),
    ),
  );
}

/// One ticket: its description, the replies that build on it, votes, and (for moderators) its status.
// Tickets as last loaded, so one opened again shows at once (and is refreshed), and the loads under way, so hovering
// over a ticket and then opening it fetches it once.
final _tickets = <String, TicketDetail>{};
final _ticketLoads = <String, Future<TicketDetail>>{};

// [fresh]: a new load even if one is under way (after a change, one started before it would show the ticket as it was).
Future<TicketDetail> _fetchTicket(Api api, String id, {bool fresh = false}) {
  if (!fresh && _ticketLoads[id] != null) return _ticketLoads[id]!;
  late final Future<TicketDetail> load;
  load = api
    .ticket(id)
    .then((detail) {
      // The newest 50 are kept, so browsing many tickets doesn't keep them all.
      _tickets.remove(id);
      _tickets[id] = detail;
      while (_tickets.length > 50) {
        _tickets.remove(_tickets.keys.first);
      }
      return detail;
    })
    .whenComplete(() {
      if (identical(_ticketLoads[id], load)) _ticketLoads.remove(id);
    });
  return _ticketLoads[id] = load;
}

// Starts loading a ticket (if it isn't already); a failure shows when it's opened.
void _prefetch(Api api, String id) => unawaited(_fetchTicket(api, id).then((_) {}, onError: (Object _) {}));

// What the list already knows about a ticket, shown while the rest of it loads.
TicketDetail _placeholder(Ticket ticket, TicketSettings? settings) => TicketDetail(
  ticket,
  const [],
  canReply: false,
  canManage: false,
  mine: false,
  settings: settings ?? const TicketSettings(),
);

class TicketScreen extends StatefulWidget {
  const TicketScreen(this.state, this.ticketId, {super.key, this.preview, this.settings});

  /// The channel's settings as the list knows them, used while the ticket loads.
  final TicketSettings? settings;

  /// The ticket as the list shows it: its title, status and author show at once while the rest loads.
  final Ticket? preview;
  final AppState state;
  final String ticketId;

  @override
  State<TicketScreen> createState() => _TicketScreenState();
}

class _TicketScreenState extends State<TicketScreen> {
  TicketDetail? detail;
  Object? error;
  final reply = TextEditingController();
  final replyPictures = TicketPictureDraft();
  bool sending = false;
  late final VisibleTimer _poll;

  Api get api => widget.state.api;

  // Whether [detail] is the whole ticket (not only what the list knew).
  bool loaded = false;

  @override
  void initState() {
    super.initState();
    final known = _tickets[widget.ticketId];
    detail = known ?? (widget.preview == null ? null : _placeholder(widget.preview!, widget.settings));
    loaded = known != null;
    _load();
    // Replies from others show while it's open.
    _poll = VisibleTimer(windowShown, const Duration(seconds: 15), _load, refreshOnResume: true);
  }

  @override
  void dispose() {
    _poll.dispose();
    reply.dispose();
    replyPictures.dispose();
    super.dispose();
  }

  // Goes up with each change made here, so a load started before it doesn't put back the ticket as it was.
  int _changes = 0;

  Future<void> _load({bool fresh = false}) async {
    final changes = _changes;
    try {
      final got = await _fetchTicket(api, widget.ticketId, fresh: fresh);
      if (changes != _changes) return;
      if (mounted) {
        setState(() {
          detail = got;
          loaded = true;
          error = null;
        });
      }
    } on ApiException catch (e) {
      if (e.status == 404) {
        _poll.dispose();
        _tickets.remove(widget.ticketId);
        if (mounted) setState(() => detail = null);
      }
      if (mounted) setState(() => error = e);
    } catch (e) {
      if (mounted && detail == null) setState(() => error = e);
    }
  }

  Future<void> _do(Future<void> Function() action) async {
    try {
      _changes++;
      await action();
      _changes++;
      await _load(fresh: true);
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _send() async {
    final words = reply.text.trim();
    if ((words.isEmpty && replyPictures.isEmpty) || sending) return;
    if (replyPictures.adding) {
      return showMessage(context, 'Wait a moment: the pictures and videos are still being added.');
    }
    final channel = detail?.ticket.channelId;
    final typed = reply.text, pictures = [...replyPictures.added];
    setState(() => sending = true);
    try {
      final uploaded = channel == null ? null : await replyPictures.upload(api, channel, only: pictures);
      await api.replyToTicket(
        widget.ticketId,
        words,
        pictureIds: uploaded?.pictures ?? const [],
        videoIds: uploaded?.videos ?? const [],
      );
      if (!mounted) return;
      // What's been written or added since stays, for the next one.
      final now = reply.text;
      if (now == typed) {
        reply.clear();
      } else if (now.startsWith(typed)) {
        final rest = now.substring(typed.length).trimLeft();
        reply.value = TextEditingValue(text: rest, selection: TextSelection.collapsed(offset: rest.length));
      }
      replyPictures.sent(pictures);
      _changes++;
      await _load(fresh: true);
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => sending = false);
    }
  }

  /// The same form as a new ticket, filled in: its type, title and description.
  Future<void> _edit(Ticket ticket) async {
    final changed = await openTicketDialog(
      context,
      widget.state,
      '',
      detail?.settings ?? const TicketSettings(),
      editing: ticket,
    );
    if (changed == null || !mounted) return;
    _changes++;
    await _load(fresh: true);
  }

  Future<void> _delete(Ticket ticket) async {
    final sure = await showAppDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete ticket?'),
        content: Text('“${ticket.title}” and its replies are deleted for everyone.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: danger),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (sure != true || !mounted) return;
    try {
      await api.deleteTicket(ticket.id);
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final detail = this.detail;
    final ticket = detail?.ticket;
    return Scaffold(
      appBar: AppBar(
        title: Text(ticket == null ? 'Ticket' : 'Ticket #${ticket.number}'),
        actions: [
          if (ticket != null && (detail!.mine || detail.canManage))
            PopupMenuButton<String>(
              popUpAnimationStyle: popupMotion(context),
              onSelected: (choice) => switch (choice) {
                'edit' => _edit(ticket),
                'delete' => _delete(ticket),
                _ => null,
              },
              itemBuilder: (context) => const [
                PopupMenuItem(value: 'edit', child: Text('Edit ticket')),
                PopupMenuItem(
                  value: 'delete',
                  child: Text('Delete ticket', style: TextStyle(color: danger)),
                ),
              ],
            ),
        ],
      ),
      body: ticket == null
          ? Center(
              child: error == null
                  ? const CircularProgressIndicator()
                  : Text(
                      error is ApiException && (error as ApiException).status == 404
                          ? 'This ticket was deleted.'
                          : error.toString(),
                      style: const TextStyle(color: mutedText),
                    ),
            )
          : Column(
              children: [
                Expanded(
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 820),
                      child: ListView(
                        padding: const EdgeInsets.all(16),
                        children: [
                          _head(detail!, ticket),
                          const SizedBox(height: 14),
                          if (!loaded)
                            const Padding(
                              padding: EdgeInsets.symmetric(vertical: 24),
                              child: Center(
                                child: SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2)),
                              ),
                            )
                          else
                            SelectableText(ticket.body ?? '', style: const TextStyle(fontSize: 15, height: 1.4)),
                          if (ticket.pictures.isNotEmpty) ...[
                            const SizedBox(height: 12),
                            TicketPictures(ticket.pictures, api: api, height: 160),
                          ],
                          if (loaded) ...[
                          const SizedBox(height: 20),
                          Text(
                            detail.replies.where((r) => r.kind == null).isEmpty ? 'No replies yet' : 'Replies',
                            style: const TextStyle(fontWeight: FontWeight.w700, color: mutedText),
                          ),
                          const SizedBox(height: 8),
                          for (final r in detail.replies) r.kind == 'status' ? _statusLine(r) : _reply(r),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
                if (detail.canReply) _composer(),
              ],
            ),
    );
  }

  Widget _head(TicketDetail detail, Ticket ticket) {
    final (kindName, kindIcon, kindColor) = _kind(ticket, detail.settings);
    final (_, statusName, statusColor) = _status(ticket.status);
    final canClose = detail.mine && ticket.status != 'closed';
    final canReopen = detail.mine && ticket.status == 'closed';
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (detail.settings.votes) ...[
          _VoteButton(ticket, detail.canReply ? () => _do(() => api.voteTicket(ticket.id, !ticket.voted)) : null),
          const SizedBox(width: 14),
        ],
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SelectableText(ticket.title, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  _Badge(kindName, kindColor, icon: kindIcon),
                  if (detail.canManage)
                    PopupMenuButton<String>(
                      popUpAnimationStyle: popupMotion(context),
                      tooltip: 'Change status',
                      onSelected: (s) => _do(() => api.changeTicket(ticket.id, status: s)),
                      itemBuilder: (context) => [
                        for (final (id, name, color) in ticketStatuses)
                          PopupMenuItem(
                            value: id,
                            child: Row(
                              children: [
                                Icon(Icons.circle, size: 10, color: color),
                                const SizedBox(width: 8),
                                Text(name),
                                if (id == ticket.status) ...[const Spacer(), const Icon(Icons.check, size: 16)],
                              ],
                            ),
                          ),
                      ],
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _Badge(statusName, statusColor),
                          Icon(Icons.arrow_drop_down, size: 18, color: statusColor),
                        ],
                      ),
                    )
                  else
                    _Badge(statusName, statusColor),
                  Text(
                    '#${ticket.number} · opened by ${shownName(ticket.authorName)} ${_ago(ticket.createdAt)}'
                    '${ticket.appVersion == null ? '' : ' · ${ticket.appVersion}'}'
                    '${ticket.platform == null ? '' : ' on ${ticket.platform}'}'
                    '${ticket.editedAt == null ? '' : ' · edited ${_ago(ticket.editedAt!)}'}',
                    style: const TextStyle(fontSize: 12, color: mutedText),
                  ),
                ],
              ),
              if (detail.mine || detail.canManage || canClose || canReopen)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      if (detail.mine || detail.canManage)
                        OutlinedButton.icon(
                          onPressed: () => _edit(ticket),
                          icon: const Icon(Icons.edit_outlined, size: 16),
                          label: const Text('Edit'),
                        ),
                      if (!detail.canManage && (canClose || canReopen))
                        OutlinedButton(
                          onPressed: () => _do(() => api.changeTicket(ticket.id, status: canClose ? 'closed' : 'open')),
                          child: Text(canClose ? 'Close ticket' : 'Open it again'),
                        ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _statusLine(TicketReply r) {
    final (_, name, color) = _status(r.text);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Icon(Icons.circle, size: 10, color: color),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              '${shownName(r.authorName)} set it to $name · ${_ago(r.at)}',
              style: const TextStyle(fontSize: 13, color: mutedText),
            ),
          ),
        ],
      ),
    );
  }

  Widget _reply(TicketReply r) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 6),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Avatar(r.authorName, size: 32),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text: shownName(r.authorName),
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    TextSpan(
                      text: '  ${_ago(r.at)}',
                      style: const TextStyle(fontSize: 12, color: mutedText),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 2),
              if (r.text.isNotEmpty) SelectableText(r.text, style: const TextStyle(height: 1.35)),
              if (r.pictures.isNotEmpty) ...[
                const SizedBox(height: 6),
                TicketPictures(r.pictures, api: api, height: 120),
              ],
            ],
          ),
        ),
      ],
    ),
  );

  Widget _composer() => BottomBarSafeArea(
    child: TicketPictureListener(
      draft: replyPictures,
      child: Container(
        padding: const EdgeInsets.fromLTRB(4, 8, 8, 8),
        decoration: const BoxDecoration(
          border: Border(top: BorderSide(color: Colors.black26)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 0, 0, 0),
              child: TicketPictureDraftView(replyPictures, api: api, button: false),
            ),
            Row(
              children: [
                if (detail?.ticket.channelId != null)
                  ListenableBuilder(
                    listenable: replyPictures,
                    builder: (context, _) => IconButton(
                      tooltip: 'Add pictures or videos',
                      onPressed: replyPictures.adding || replyPictures.full
                          ? null
                          : () => replyPictures.pick(context),
                      icon: const Icon(Icons.add_photo_alternate_outlined),
                    ),
                  ),
                Expanded(
                  // With a keyboard (PC, website), Enter sends and Shift+Enter starts a new line, as in chats.
                  child: CallbackShortcuts(
                    bindings: {
                      if (defaultTargetPlatform != TargetPlatform.android &&
                          defaultTargetPlatform != TargetPlatform.iOS)
                        const SingleActivator(LogicalKeyboardKey.enter): _send,
                    },
                    child: TextField(
                      controller: reply,
                      minLines: 1,
                      maxLines: 6,
                      maxLength: 3000,
                      textCapitalization: TextCapitalization.sentences,
                      decoration: const InputDecoration(
                        hintText: 'Add to this: more details, ideas, or the same problem',
                        counterText: '',
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                IconButton(
                  tooltip: 'Send',
                  onPressed: sending ? null : _send,
                  icon: Icon(Icons.send_rounded, color: accent),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
  );
}
