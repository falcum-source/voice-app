part of 'com_view.dart';

/// Changes a finished game's result, or voids it. Gives whether anything was saved.
Future<bool> _changeResult(
  BuildContext context,
  AppState state,
  String groupId,
  String matchId, {
  bool voiding = false,
  String? reason,
}) async {
  final saved = await showAppDialog<bool>(
    context: context,
    builder: (_) => Dialog(
      backgroundColor: pageDialogColor,
      insetPadding: const EdgeInsets.all(12),
      child: _ComResultEditor(state, groupId, matchId, voiding: voiding, reason: reason),
    ),
  );
  if (saved == true) state.profileCards.invalidate();
  return saved == true;
}

/// For COM admins: sets the result of a finished game, corrects it, or voids the game. Who won, the score and
/// everyone's stats; then what that does to everyone's Elo, before anything is saved. Pops true once it is.
class _ComResultEditor extends StatefulWidget {
  const _ComResultEditor(this.state, this.groupId, this.matchId, {this.voiding = false, this.reason});
  final AppState state;
  final String groupId, matchId;

  /// Opens on voiding the game, for [reason].
  final bool voiding;
  final String? reason;
  @override
  State<_ComResultEditor> createState() => _ComResultEditorState();
}

class _ComResultEditorState extends State<_ComResultEditor> {
  static const _stats = ['kills', 'deaths', 'assists', 'damage'];
  _Json? game, preview;
  Object? error;
  bool busy = false, left = false;

  /// Nobody won: the game no longer counts for anyone.
  bool voiding = false;
  late String reason = widget.reason ?? 'other';
  String? winner;
  final note = TextEditingController();
  final score = [TextEditingController(), TextEditingController()];
  final fields = <String, List<TextEditingController>>{};

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final c in [note, ...score, ...fields.values.expand((c) => c)]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => error = null);
    try {
      final next = await widget.state.api.comResult(widget.groupId, {'matchId': widget.matchId});
      if (!mounted) return;
      setState(() {
        game = next;
        winner = next['winner'] as String?;
        left = next['left'] == true;
        voiding = widget.voiding && next['rated'] == true;
        for (final (i, n) in (next['scores'] as List).indexed) {
          score[i].text = '$n';
        }
        for (final p in _rows(next['players'])) {
          if (p['id'] == null) continue;
          fields[p['id'] as String] = [for (final key in _stats) TextEditingController(text: '${p[key] ?? ''}')];
        }
      });
    } catch (e) {
      if (mounted) setState(() => error = e);
    }
  }

  String _problem(Object e) {
    final s = context.l10n;
    return switch (e is ApiException ? e.status : 0) {
      400 => s.comInvalid,
      403 => s.comResultForbidden,
      409 => s.comStale,
      _ => s.connectionError,
    };
  }

  _Json get _request {
    if (voiding) return {'matchId': widget.matchId, 'void': true, 'reason': reason, 'note': note.text.trim()};
    final scores = [for (final c in score) int.tryParse(c.text)];
    return {
      'matchId': widget.matchId,
      'winner': winner,
      'left': left,
      // One side left empty is a team without a round.
      'scores': scores.every((n) => n == null) ? <int>[] : [for (final n in scores) n ?? 0],
      'players': [
        for (final MapEntry(key: id, value: row) in fields.entries)
          {'id': id, for (final (i, key) in _stats.indexed) key: int.tryParse(row[i].text)},
      ],
      'note': note.text.trim(),
    };
  }

  Future<void> _submit() async {
    if (busy) return;
    final review = preview;
    setState(() => busy = true);
    try {
      final result = await widget.state.api.comResult(widget.groupId, {
        ..._request,
        if (review != null) 'confirm': review['version'],
      });
      if (!mounted) return;
      if (result['applied'] == true) return Navigator.pop(context, true);
      setState(() => preview = result);
    } catch (e) {
      if (!mounted) return;
      setState(() => preview = null);
      showError(context, _problem(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.l10n;
    final game = this.game, review = preview;
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 900),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                if (review != null)
                  IconButton(
                    tooltip: s.back,
                    onPressed: busy ? null : () => setState(() => preview = null),
                    icon: const Icon(Icons.arrow_back_rounded),
                  ),
                Expanded(
                  child: Text(
                    review != null
                        ? s.comReview
                        : voiding
                        ? s.comVoidGame
                        : s.comResultChange,
                    style: _ComViewState._heading,
                  ),
                ),
                IconButton(
                  tooltip: s.close,
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
            if (busy) const LinearProgressIndicator() else const SizedBox(height: 4),
            Flexible(
              child: game == null
                  ? Padding(
                      padding: const EdgeInsets.all(28),
                      child: Center(
                        heightFactor: 1,
                        child: error == null ? const CircularProgressIndicator() : Text(_problem(error!)),
                      ),
                    )
                  : SingleChildScrollView(
                      key: ValueKey(review == null),
                      primary: false,
                      child: IgnorePointer(ignoring: busy, child: review == null ? _form(s, game) : _review(s, game, review)),
                    ),
            ),
            if (game != null) ...[
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed: busy || winner == null && !voiding ? null : _submit,
                icon: Icon(review == null ? Icons.arrow_forward_rounded : Icons.check_rounded),
                label: Text(review == null ? s.comReview : s.comConfirm),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _heading(String text) => Padding(
    padding: const EdgeInsets.only(top: 18, bottom: 8),
    child: Text(text, style: const TextStyle(fontWeight: FontWeight.w700)),
  );

  Widget _number(TextEditingController controller, String label, int digits, {String? meaning}) => Semantics(
    label: meaning,
    child: TextField(
      controller: controller,
      keyboardType: TextInputType.number,
      inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(digits)],
      decoration: InputDecoration(
        labelText: label,
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 9, vertical: 13),
      ),
    ),
  );

  Widget _form(AppLocalizations s, _Json game) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(['${game['size']}v${game['size']}', ?game['map'], widget.matchId.split('-').first].join(' · '), style: _ComViewState._hint),
      const SizedBox(height: 6),
      Text(
        voiding
            ? s.comVoidHint
            : game['voided'] == true
            ? s.comVoidedHint
            : s.comResultHint,
        style: _ComViewState._hint,
      ),
      _heading(s.comResultWinner),
      Wrap(
        spacing: 8,
        runSpacing: 6,
        children: [
          for (final team in ['A', 'B'])
            ChoiceChip(
              label: Text(_sideName(s, team)),
              selected: !voiding && winner == team,
              onSelected: (_) => setState(() {
                winner = team;
                voiding = false;
              }),
            ),
          if (game['rated'] == true)
            ChoiceChip(
              label: Text(s.comVoidNobody),
              selected: voiding,
              onSelected: (_) => setState(() => voiding = true),
            ),
        ],
      ),
      if (voiding) ...[
        _heading(s.comReason),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            for (final r in _reasons)
              ChoiceChip(
                label: Text(_reason(s, r)),
                selected: reason == r,
                onSelected: (_) => setState(() => reason = r),
              ),
          ],
        ),
      ] else ...[
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(s.comResultLeft),
          subtitle: Text(s.comResultLeftHint, style: _ComViewState._hint),
          value: left,
          onChanged: (value) => setState(() => left = value),
        ),
        _heading(s.comResultScore),
        Row(
          children: [
            Expanded(child: _number(score[0], s.comSideCoalition, 2)),
            const Padding(padding: EdgeInsets.symmetric(horizontal: 12), child: Text('–')),
            Expanded(child: _number(score[1], s.comSideBreach, 2)),
          ],
        ),
        for (final team in ['A', 'B']) ...[
          _heading(_sideName(s, team)),
          for (final p in _rows(game['players']))
            if (p['team'] == team) _player(s, p),
        ],
      ],
      const SizedBox(height: 14),
      TextField(
        controller: note,
        maxLength: 200,
        decoration: InputDecoration(labelText: s.comStaffNote),
      ),
    ],
  );

  Widget _player(AppLocalizations s, _Json p) {
    final row = fields[p['id']];
    final name = Row(
      children: [
        Avatar(p['username'] as String? ?? '?', size: 28),
        const SizedBox(width: 9),
        Expanded(
          child: Text(
            [p['username'] ?? s.comLogDeleted, ?p['gameName']].join(' · '),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
        ),
      ],
    );
    if (row == null) return Padding(padding: const EdgeInsets.symmetric(vertical: 6), child: name);
    final meanings = [s.comScoreKills, s.comScoreDeaths, s.copsAssists, s.comScoreDamage];
    final numbers = Row(
      children: [
        for (final (i, label) in ['K', 'D', 'A', 'DMG'].indexed) ...[
          if (i > 0) const SizedBox(width: 8),
          Expanded(
            flex: i < 3 ? 2 : 3,
            child: Tooltip(message: meanings[i], child: _number(row[i], label, i < 3 ? 3 : 6, meaning: meanings[i])),
          ),
        ],
      ],
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: LayoutBuilder(
        builder: (_, space) => space.maxWidth < 620
            ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [name, const SizedBox(height: 12), numbers])
            : Row(children: [Expanded(child: name), const SizedBox(width: 14), SizedBox(width: 380, child: numbers)]),
      ),
    );
  }

  Widget _review(AppLocalizations s, _Json game, _Json review) {
    final scores = _request['scores'] as List? ?? const [];
    // By the game's own teams: someone whose account is gone gets nothing, so they aren't in the changes.
    final teams = {for (final p in _rows(game['players'])) p['id']: p['team']};
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          voiding
              ? [s.comVoidGame, _reason(s, reason)].join(' · ')
              : [
                  s.comLogWon(_sideName(s, winner!)),
                  if (scores.isNotEmpty) scores.join(' – '),
                  if (left) s.comResultLeft,
                ].join(' · '),
          style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 17),
        ),
        for (final team in ['A', 'B']) ...[
          _heading(_sideName(s, team)),
          for (final c in _rows(review['changes']))
            if (teams[c['id']] == team)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 7),
                child: Row(
                  children: [
                    Expanded(child: Text('${c['username']}', overflow: TextOverflow.ellipsis)),
                    const SizedBox(width: 8),
                    Text(
                      "${c['before']} → ${s.comEloValue('${c['after']}')}",
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                  ],
                ),
              ),
        ],
      ],
    );
  }
}
