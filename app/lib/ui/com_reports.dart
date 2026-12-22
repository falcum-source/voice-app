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

class _ReportOpponent extends StatefulWidget {
  const _ReportOpponent(this.api, this.group, this.player, this.games);
  final Api api;
  final String group;
  final User player;
  final List<Map<String, dynamic>> games;

  @override
  State<_ReportOpponent> createState() => _ReportOpponentState();
}

class _ReportOpponentState extends State<_ReportOpponent> {
  late String game = widget.games.first['id'] as String;
  String proof = '';
  bool busy = false;

  Future<void> _submit() async {
    setState(() => busy = true);
    try {
      await widget.api.comReport(widget.group, widget.player.id, game, proof);
      if (mounted) Navigator.pop(context, true);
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
      title: Text('${s.comReportOpponent} · ${widget.player.username}'),
      content: SizedBox(
        width: 420,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            DropdownButtonFormField<String>(
              initialValue: game,
              isExpanded: true,
              decoration: InputDecoration(labelText: s.comReportMatch),
              items: [
                for (final g in widget.games)
                  DropdownMenuItem(
                    value: g['id'] as String,
                    child: Text(_encounter(context, g), overflow: TextOverflow.ellipsis),
                  ),
              ],
              onChanged: busy ? null : (value) => setState(() => game = value!),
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
        FilledButton(onPressed: busy || proof.isEmpty ? null : _submit, child: Text(s.send)),
      ],
    );
  }
}

class _ComTickets extends StatefulWidget {
  const _ComTickets(this.state, this.group, this.review);
  final AppState state;
  final String group;
  final ValueChanged<User> review;
  @override
  State<_ComTickets> createState() => _ComTicketsState();
}

class _ComTicketsState extends State<_ComTickets> {
  final rows = <Map<String, dynamic>>[];
  bool loading = false, more = false, failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({int? close, bool append = false}) async {
    if (loading) return;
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

  @override
  Widget build(BuildContext context) {
    final s = context.l10n;
    return Column(
      children: [
        if (loading) const LinearProgressIndicator(),
        IconButton(
          tooltip: MaterialLocalizations.of(context).refreshIndicatorSemanticLabel,
          onPressed: loading ? null : () => _load(),
          icon: const Icon(Icons.refresh),
        ),
        if (!loading && rows.isEmpty) Text(failed ? s.comUnavailable : s.comNoReports),
        Expanded(
          child: ListView.builder(
            itemCount: rows.length + (more ? 1 : 0),
            itemBuilder: (_, i) {
              if (i == rows.length) {
                return TextButton(onPressed: loading ? null : () => _load(append: true), child: Text(s.more));
              }
              final row = rows[i];
              final user = widget.state.group?.memberById(row['target'] as String);
              return Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('#${row['id']} · ${row['username']}', style: const TextStyle(fontWeight: FontWeight.bold)),
                      Text(s.comTicketBy(row['reporter'] as String)),
                      Text(_encounter(context, row['game'] as Map<String, dynamic>)),
                      const Divider(),
                      SelectableText(row['proof'] as String),
                      Wrap(
                        children: [
                          if (user != null)
                            TextButton(onPressed: () => widget.review(user), child: Text(s.comReviewPlayer)),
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
            },
          ),
        ),
      ],
    );
  }
}
