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
            InkWell(
              borderRadius: BorderRadius.circular(6),
              onTap: () => showComProfile(
                context,
                widget.state,
                widget.group,
                User(row['target'] as String, row['username'] as String),
                mode: row['game']['size'] as int,
              ),
              child: Text(
                '#${row['id']} · ${row['username']}',
                style: TextStyle(color: accent, fontWeight: FontWeight.bold),
              ),
            ),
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

/// Over a report's conversation: who it's about (a tap opens their COM profile) and how the game went for them (a tap
/// opens its scoreboard). COM admins change that game's result or void it here.
class ComReportBar extends StatefulWidget {
  const ComReportBar(this.state, this.channelId, {required this.keyboard, super.key});
  final AppState state;
  final String channelId;

  /// How tall the on-screen keyboard is: while someone types on a phone, only the player stays.
  final ValueNotifier<double> keyboard;

  @override
  State<ComReportBar> createState() => _ComReportBarState();
}

class _ComReportBarState extends State<ComReportBar> {
  late final String group = widget.state.group!.id;
  ComReport? report;
  bool loading = false, again = true;

  /// The server as of the last load: it changes when a game ends.
  Group? _known;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(ComReportBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (again && !identical(_known, widget.state.group)) _load();
  }

  Future<void> _load() async {
    if (loading) return;
    loading = true;
    _known = widget.state.group;
    try {
      final loaded = await widget.state.api.comReportAbout(group, widget.channelId);
      again = loaded.live;
      if (mounted) setState(() => report = loaded);
    } on ApiException catch (e) {
      // A closed report, or a server from before this: the conversation says it all.
      again = e.status != 404;
    } catch (_) {
      // Offline: with the next change in the server.
    } finally {
      loading = false;
    }
  }

  Future<void> _change(ComReport r, {bool voiding = false}) async {
    final matchId = r.game['id'] as String;
    if (!await _changeResult(context, widget.state, group, matchId, voiding: voiding, reason: r.reason)) return;
    if (!mounted) return;
    showMessage(context, context.l10n.comApplied);
    await _load();
  }

  Widget _actions(ComReport r) {
    final s = context.l10n;
    return Wrap(
      spacing: 4,
      children: [
        TextButton.icon(
          onPressed: () => _change(r),
          icon: const Icon(Icons.edit_outlined, size: 18),
          label: Text(s.comResultChange),
        ),
        if (const ['win', 'loss'].contains(r.result?.outcome))
          TextButton.icon(
            style: TextButton.styleFrom(foregroundColor: danger),
            onPressed: () => _change(r, voiding: true),
            icon: const Icon(Icons.block_rounded, size: 18),
            label: Text(s.comVoidGame),
          ),
      ],
    );
  }

  Widget _player(ComReport r) {
    final s = context.l10n;
    final mine = r.reporter.id == widget.state.user?.id;
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: () => showComProfile(context, widget.state, group, r.target, mode: r.game['size'] as int),
      child: Padding(
        padding: const EdgeInsets.all(6),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Avatar(r.target.username, size: 40),
            const SizedBox(width: 11),
            Flexible(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    [s.comReportedPlayer, if (!mine) s.comTicketBy(shownName(r.reporter.username))].join('  ·  '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: _ComViewState._hint,
                  ),
                  Text(
                    [shownName(r.target.username), ?r.gameName].join('  ·  '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: accent, fontSize: 16, fontWeight: FontWeight.w700),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _game(ComReport r) {
    final s = context.l10n;
    final result = r.result;
    final map = r.game['map'] as String?;
    final hasStats = result != null && [result.kills, result.deaths, result.assists, result.damage].any((n) => n != null);
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: result == null ? null : () => _showGame(context, widget.state, result, member: r.target),
      child: Padding(
        padding: const EdgeInsets.all(6),
        child: Row(
          children: [
            if (map != null) ...[_mapPreview(map, width: 76), const SizedBox(width: 11)],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(_encounter(context, r.game), style: _ComViewState._hint),
                  if (result != null)
                    Text(
                      [
                        _outcome(s, result),
                        ?_walkout(s, result),
                        if (result.scores.isNotEmpty) result.ownScores.join(' – '),
                      ].join('  ·  '),
                      style: TextStyle(color: _outcomeTone(result), fontWeight: FontWeight.w700),
                    ),
                  Text(
                    hasStats
                        ? s.comGameStats(
                            '${result.kills ?? '–'}',
                            '${result.deaths ?? '–'}',
                            '${result.assists ?? '–'}',
                            '${result.damage ?? '–'}',
                          )
                        : r.live
                        ? s.comReportLive
                        : result?.outcome == 'reverted'
                        ? s.comVoidedInfo
                        : s.comStatsMissing,
                    style: _ComViewState._hint,
                  ),
                ],
              ),
            ),
            if (result != null) ...[
              const SizedBox(width: 8),
              Tooltip(message: s.comScoreboard, child: Icon(Icons.leaderboard_outlined, color: accent, size: 20)),
            ],
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final r = report;
    if (r == null) return const SizedBox.shrink();
    return Material(
      color: cardColor,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        child: LayoutBuilder(
          builder: (_, space) => space.maxWidth >= 720
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(flex: 2, child: Align(alignment: AlignmentDirectional.centerStart, child: _player(r))),
                        const SizedBox(width: 12),
                        Expanded(flex: 3, child: _game(r)),
                        if (r.canCorrect && space.maxWidth >= 1100) ...[const SizedBox(width: 12), _actions(r)],
                      ],
                    ),
                    if (r.canCorrect && space.maxWidth < 1100)
                      Align(alignment: AlignmentDirectional.centerEnd, child: _actions(r)),
                  ],
                )
              : ValueListenableBuilder(
                  valueListenable: widget.keyboard,
                  builder: (_, height, _) => Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _player(r),
                      if (height == 0) ...[_game(r), if (r.canCorrect) _actions(r)],
                    ],
                  ),
                ),
        ),
      ),
    );
  }
}
