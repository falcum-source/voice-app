part of 'com_view.dart';

String _encounter(BuildContext context, Map<String, dynamic> game) {
  final local = MaterialLocalizations.of(context);
  final d = DateTime.fromMillisecondsSinceEpoch(game['at'] as int);
  final size = game['size'];
  return [
    '${size}v$size',
    if (game['map'] != null) game['map'],
    local.formatShortDate(d),
    local.formatTimeOfDay(TimeOfDay.fromDateTime(d)),
  ].join(' · ');
}

/// Reports one of [people]. Pops the report's channel ('' from a server from before those) once it's sent.
class _ReportOpponent extends StatefulWidget {
  const _ReportOpponent(this.api, this.group, this.people, {this.choose = false});
  final Api api;
  final String group;
  final List<ComOpponent> people;

  /// Whether who to report is picked here (from the ticket channel), or known already (from their profile).
  final bool choose;

  @override
  State<_ReportOpponent> createState() => _ReportOpponentState();
}

class _ReportOpponentState extends State<_ReportOpponent> {
  late ComOpponent person = widget.people.first;
  late String game = person.games.first['id'] as String;
  String proof = '';
  String? reason;
  bool busy = false;

  Future<void> _submit() async {
    setState(() => busy = true);
    try {
      final channel = await widget.api.comReport(widget.group, person.player.id, game, proof, reason!);
      Sounds.instance.matchmaking(ComCue.reportSent);
      if (mounted) Navigator.pop(context, channel ?? '');
    } catch (error) {
      if (!mounted) return;
      setState(() => busy = false);
      final s = context.l10n;
      showError(context, switch (error is ApiException ? error.status : 0) {
        409 => s.comDuplicateReport,
        403 => s.comStale,
        _ => s.connectionError,
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.l10n;
    return AlertDialog(
      scrollable: true,
      title: Text(widget.choose ? s.comReportSomeone : '${s.comReportSomeone} · ${person.player.username}'),
      content: SizedBox(
        width: 420,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (widget.choose) ...[
              DropdownButtonFormField<ComOpponent>(
                initialValue: person,
                isExpanded: true,
                decoration: InputDecoration(labelText: s.comReportPlayer),
                items: [
                  for (final p in widget.people)
                    DropdownMenuItem(value: p, child: Text(p.player.username, overflow: TextOverflow.ellipsis)),
                ],
                onChanged: busy
                    ? null
                    : (value) => setState(() {
                        person = value!;
                        game = person.games.first['id'] as String;
                      }),
              ),
              const SizedBox(height: 12),
            ],
            DropdownButtonFormField<String>(
              // Another player has other matches: start over with theirs.
              key: ValueKey(person.player.id),
              initialValue: game,
              isExpanded: true,
              decoration: InputDecoration(labelText: s.comReportMatch),
              items: [
                for (final g in person.games)
                  DropdownMenuItem(
                    value: g['id'] as String,
                    child: Text(_encounter(context, g), overflow: TextOverflow.ellipsis),
                  ),
              ],
              onChanged: busy ? null : (value) => setState(() => game = value!),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              initialValue: reason,
              isExpanded: true,
              decoration: InputDecoration(labelText: s.comReportWhy),
              items: [for (final r in _offences) DropdownMenuItem(value: r, child: Text(_reason(s, r)))],
              onChanged: busy ? null : (value) => setState(() => reason = value),
            ),
            const SizedBox(height: 12),
            Text(s.comProof),
            TextField(
              enabled: !busy,
              minLines: 3,
              maxLines: 6,
              maxLength: 2000,
              onChanged: (value) => setState(() => proof = value.trim()),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: busy ? null : () => Navigator.pop(context), child: Text(s.cancel)),
        FilledButton(onPressed: busy || proof.isEmpty || reason == null ? null : _submit, child: Text(s.send)),
      ],
    );
  }
}

/// COM's reports: every open one for staff, your own for everyone else. As the ticket channel's [page] it also opens
/// new ones.
class _ComTickets extends StatefulWidget {
  const _ComTickets(this.state, this.group, {required this.staff, this.page = false});
  final AppState state;
  final String group;
  final bool staff, page;
  @override
  State<_ComTickets> createState() => _ComTicketsState();
}

class _ComTicketsState extends State<_ComTickets> {
  final rows = <Map<String, dynamic>>[];
  bool loading = false, more = false, failed = false, opening = false;

  /// The report channels there were at the last load: a report opened or closed by someone else changes them.
  String _known = '';
  String get _channels =>
      [for (final c in widget.state.group?.channels ?? const <TextChannel>[]) if (c.isComReport) c.id].join(' ');

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(_ComTickets oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_channels != _known || oldWidget.staff != widget.staff) _load();
  }

  Future<void> _load({int? close, bool append = false}) async {
    if (loading) return;
    _known = _channels;
    setState(() => loading = true);
    try {
      final result = await widget.state.api.comTickets(
        widget.group,
        close: close,
        before: append ? rows.last['id'] as int : null,
      );
      if (!mounted) return;
      if (!append) rows.clear();
      rows.addAll(result);
      more = result.length == 50;
      failed = false;
    } catch (_) {
      rows.clear();
      more = false;
      failed = true;
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  TextChannel? _channelOf(String? id) =>
      id == null ? null : widget.state.group?.channels.where((c) => c.id == id).firstOrNull;

  void _openChat(TextChannel channel) => _openFromCom(context, widget.state, channel);

  Future<void> _report() async {
    if (opening) return;
    setState(() => opening = true);
    try {
      final people = await widget.state.api.comOpponents(widget.group);
      if (!mounted) return;
      if (people.isEmpty) return showMessage(context, context.l10n.comNobodyToReport);
      final sent = await showDialog<String>(
        context: context,
        builder: (_) => _ReportOpponent(widget.state.api, widget.group, people, choose: true),
      );
      if (sent == null || !mounted) return;
      showMessage(context, context.l10n.comReported);
      await widget.state.reloadGroup(quiet: true);
      if (!mounted) return;
      final channel = _channelOf(sent);
      if (channel != null) {
        _openChat(channel);
      } else {
        _load();
      }
    } catch (_) {
      if (mounted) showError(context, context.l10n.connectionError);
    } finally {
      if (mounted) setState(() => opening = false);
    }
  }

  Widget _card(Map<String, dynamic> row) {
    final s = context.l10n;
    final user = widget.state.group?.memberById(row['target'] as String);
    final channel = _channelOf(row['chatId'] as String?);
    final reason = row['reason'] as String?; // null from an app that didn't ask yet
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('#${row['id']} · ${row['username']}', style: const TextStyle(fontWeight: FontWeight.bold)),
            if (widget.staff) Text(s.comTicketBy(row['reporter'] as String)),
            if (row['closed'] == true) Text(s.comReportClosed, style: const TextStyle(color: mutedText)),
            Text(_encounter(context, row['game'] as Map<String, dynamic>)),
            if (reason != null)
              Text(
                _reason(s, reason),
                style: const TextStyle(color: danger, fontWeight: FontWeight.w600),
              ),
            const Divider(),
            SelectableText(row['proof'] as String),
            Wrap(
              children: [
                if (channel != null) TextButton(onPressed: () => _openChat(channel), child: Text(s.comOpenReport)),
                if (widget.staff && user != null)
                  TextButton(
                    onPressed: () => context.findAncestorStateOfType<_ComFrameState>()?._review(user, reason),
                    child: Text(s.comReviewPlayer),
                  ),
                if (widget.staff)
                  TextButton(
                    onPressed: loading ? null : () => _load(close: row['id'] as int),
                    child: Text(s.comCloseReport),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = context.l10n;
    final refresh = IconButton(
      tooltip: MaterialLocalizations.of(context).refreshIndicatorSemanticLabel,
      onPressed: loading ? null : () => _load(),
      icon: const Icon(Icons.refresh),
    );
    final empty = !loading && rows.isEmpty
        ? Text(
            failed
                ? s.comUnavailable
                : widget.staff
                ? s.comNoReports
                : s.comNoOwnReports,
          )
        : null;
    final next = more
        ? TextButton(onPressed: loading ? null : () => _load(append: true), child: Text(s.more))
        : null;
    if (widget.page) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(s.comReportsHint, style: _ComViewState._hint),
          const SizedBox(height: 14),
          Row(
            children: [
              Flexible(
                child: FilledButton.icon(
                  onPressed: opening ? null : _report,
                  icon: const Icon(Icons.flag_outlined, size: 18),
                  label: Text(s.comNewReport),
                ),
              ),
              const SizedBox(width: 6),
              refresh,
            ],
          ),
          const SizedBox(height: 14),
          if (loading && rows.isEmpty) const LinearProgressIndicator(),
          ?empty,
          for (final row in rows) _card(row),
          ?next,
        ],
      );
    }
    return Column(
      children: [
        if (loading) const LinearProgressIndicator(),
        refresh,
        ?empty,
        Expanded(
          child: ListView.builder(
            itemCount: rows.length + (next == null ? 0 : 1),
            itemBuilder: (_, i) => i == rows.length ? next : _card(rows[i]),
          ),
        ),
      ],
    );
  }
}
