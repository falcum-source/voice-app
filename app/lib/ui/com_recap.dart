part of 'com_view.dart';

Widget _pastGame(AppState state, ComResult result, Widget content, {User? member}) {
  if (!const ['win', 'loss', 'missed', 'void', 'reverted'].contains(result.outcome)) return content;
  return Material(
    color: Colors.transparent,
    child: Builder(
      builder: (context) => InkWell(
        borderRadius: BorderRadius.circular(15),
        onTap: () => showDialog<void>(
          context: context,
          builder: (dialog) => Dialog(
            backgroundColor: panelColor,
            insetPadding: const EdgeInsets.all(8),
            child: _ComRecap(state, result, () => Navigator.pop(dialog), historical: true, member: member),
          ),
        ),
        child: LayoutBuilder(
          builder: (_, space) {
            final map = result.map;
            final narrow = space.maxWidth < 480;
            return Row(
              children: [
                if (map != null && !narrow) ...[_mapPreview(map, width: 132), const SizedBox(width: 14)],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (map != null && narrow)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Align(alignment: Alignment.centerLeft, child: _mapPreview(map, width: 116)),
                        ),
                      content,
                    ],
                  ),
                ),
                const Icon(Icons.chevron_right, color: mutedText),
              ],
            );
          },
        ),
      ),
    ),
  );
}

/// The final room is gone by this point. Use the match snapshot for scores,
/// player stats and Elo, even if a later rating adjustment arrives on a poll.
class _ComRecap extends StatelessWidget {
  const _ComRecap(this.state, this.result, this.exit, {this.historical = false, this.member, super.key});
  final bool historical;
  final User? member;
  final AppState state;
  final ComResult result;
  final VoidCallback? exit;

  static const _numbers = TextStyle(fontWeight: FontWeight.w700, fontFeatures: [FontFeature.tabularFigures()]);
  static const _caption = TextStyle(color: mutedText, fontSize: 13, fontWeight: FontWeight.w600);
  static String _signed(int value) => value > 0 ? '+$value' : '$value';
  Color get _tone => switch (result.outcome) {
    'win' => accent,
    'loss' || 'missed' => danger,
    _ => mutedText,
  };
  bool get _hasStats =>
      [result.kills, result.deaths, result.assists, result.damage].any((value) => value != null) ||
      result.scoreboard.any((p) => p.kills != null || p.deaths != null || p.assists != null || p.damage != null);

  @override
  Widget build(BuildContext context) {
    final s = context.l10n;
    final mine = result.team ?? 'A';
    final other = switch (mine) {
      'W' => 'L',
      'L' => 'W',
      'A' => 'B',
      _ => 'A',
    };
    return LayoutBuilder(
      builder: (context, space) {
        final wide = space.maxWidth >= 1000;
        final gap = wide ? 20.0 : 12.0;
        return SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1320),
              child: MotionIn(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: SingleChildScrollView(
                        primary: false,
                        padding: EdgeInsets.fromLTRB(gap, gap, gap, 4),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            _header(s, wide),
                            SizedBox(height: gap),
                            _performance(s, wide),
                            if (result.scoreboard.isNotEmpty) ...[
                              SizedBox(height: gap),
                              Text(s.comScoreboard, style: _ComViewState._heading),
                              if (!_hasStats) Text(s.comStatsMissing, style: _caption),
                              const SizedBox(height: 10),
                              if (wide)
                                Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Expanded(child: _team(context, mine)),
                                    SizedBox(width: gap),
                                    Expanded(child: _team(context, other)),
                                  ],
                                )
                              else ...[
                                _team(context, mine),
                                SizedBox(height: gap),
                                _team(context, other),
                              ],
                            ],
                          ],
                        ),
                      ),
                    ),
                    Padding(
                      padding: EdgeInsets.all(gap),
                      child: SizedBox(
                        width: wide ? 380 : 320,
                        height: wide ? 56 : 48,
                        child: FilledButton.icon(
                          onPressed: exit,
                          icon: const Icon(Icons.exit_to_app_rounded),
                          label: Text(
                            historical ? MaterialLocalizations.of(context).closeButtonTooltip : s.comExitResults,
                            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _header(AppLocalizations s, bool wide) {
    final title = switch (result.outcome) {
      'win' => s.comVictory,
      'loss' => s.comDefeat,
      'missed' => s.comMissed,
      'reverted' => s.comReverted,
      _ => result.staff ? s.comStaffClosed : s.comVoid,
    };
    final scores = result.firstTeam == 'B' ? result.scores.reversed : result.scores;
    return ClipRRect(
      borderRadius: BorderRadius.circular(18),
      child: Stack(
        alignment: Alignment.center,
        children: [
          if (result.map case final name?)
            Positioned.fill(
              child: Image.asset(
                'assets/com_maps/${name.toLowerCase()}.webp',
                fit: BoxFit.cover,
                excludeFromSemantics: true,
                errorBuilder: (_, _, _) => ColoredBox(color: panelColor),
              ),
            ),
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  stops: const [0, .54, 1],
                  colors: [Colors.black45, Colors.black.withValues(alpha: .72), panelColor.withValues(alpha: .97)],
                ),
              ),
            ),
          ),
          Padding(
            padding: EdgeInsets.symmetric(vertical: wide ? 32 : 20, horizontal: 12),
            child: Column(
              children: [
                Text(
                  [
                    if (member != null) shownName(member!.username),
                    '${result.size}v${result.size}',
                    ?result.mode,
                    ?result.map,
                  ].join('  ·  '),
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 8),
                Text(
                  title,
                  textAlign: TextAlign.center,
                  style: TextStyle(color: _tone, fontSize: wide ? 48 : 30, height: 1.1, fontWeight: FontWeight.w900),
                ),
                if (scores.length == 2) ...[
                  const SizedBox(height: 10),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      if (result.firstTeam != null)
                        Expanded(
                          child: Text(
                            s.comSideCoalition,
                            textAlign: TextAlign.end,
                            style: TextStyle(
                              color: result.team == 'A' ? accent : Colors.white,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      Padding(
                        padding: EdgeInsets.symmetric(horizontal: wide ? 32 : 14),
                        child: Text(
                          scores.join(' – '),
                          style: _numbers.copyWith(fontSize: wide ? 38 : 26, color: Colors.white),
                        ),
                      ),
                      if (result.firstTeam != null)
                        Expanded(
                          child: Text(
                            s.comSideBreach,
                            style: TextStyle(
                              color: result.team == 'B' ? accent : Colors.white,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  BoxDecoration get _surface => BoxDecoration(
    gradient: LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [Color.alphaBlend(Colors.white.withValues(alpha: .035), surfaceColor), surfaceColor],
    ),
    border: Border.all(color: lineColor),
    borderRadius: BorderRadius.circular(15),
  );

  Widget _performance(AppLocalizations s, bool wide) {
    final change = result.delta;
    final rating = result.rating;
    final elo = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(s.comChange, style: _caption),
        if (change != null && rating != null) ...[
          Text(
            s.comEloValue(_signed(change)),
            style: _numbers.copyWith(color: _tone, fontSize: wide ? 30 : 24),
          ),
          if (result.performance case final adjustment?)
            Text(
              s.comPerformanceElo(_signed(change - adjustment), _signed(adjustment)),
              textAlign: TextAlign.center,
              style: _caption,
            ),
          Text('${rating - change}  →  $rating', style: _numbers.copyWith(color: mutedText, fontSize: 13)),
        ] else
          Text(s.comNoRating, textAlign: TextAlign.center),
      ],
    );
    final stats = Column(
      children: [
        Row(
          children: [
            for (final (label, value) in [
              (s.comScoreKills, result.kills),
              (s.comScoreDeaths, result.deaths),
              (s.copsAssists, result.assists),
              (s.comScoreDamage, result.damage),
            ])
              Expanded(
                child: Column(
                  children: [
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(label, style: _caption),
                    ),
                    const SizedBox(height: 4),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text('${value ?? '–'}', style: _numbers.copyWith(fontSize: wide ? 28 : 20)),
                    ),
                  ],
                ),
              ),
          ],
        ),
        if (_roundStats(s, result) case final line?) ...[
          const SizedBox(height: 8),
          Text(line, style: _caption, textAlign: TextAlign.center),
        ],
      ],
    );
    return Container(
      padding: EdgeInsets.all(wide ? 20 : 12),
      decoration: _surface,
      child: !_hasStats
          ? elo
          : wide
          ? Row(
              children: [
                Expanded(child: elo),
                Container(color: lineColor, width: 1, height: 56),
                Expanded(flex: 3, child: stats),
              ],
            )
          : Column(children: [elo, const Divider(height: 22), stats]),
    );
  }

  Widget _team(BuildContext context, String side) {
    final s = context.l10n;
    final players = result.scoreboard.where((p) => p.player.team == side).toList()
      ..sort((a, b) => (b.kills ?? -1).compareTo(a.kills ?? -1));
    return LayoutBuilder(
      builder: (_, space) {
        final compact = space.maxWidth < 450;
        Widget line([ComScoreRow? row]) {
          final p = row?.player;
          final me = p != null && p.id == (member?.id ?? state.user?.id);
          final labels = [s.comScoreKills, s.comScoreDeaths, s.copsAssists, s.comScoreDamage, s.comChange];
          final values = [row?.kills, row?.deaths, row?.assists, row?.damage, row?.delta];
          final short = ['K', 'D', 'A', 'DMG', 'Elo'];
          return Material(
            color: me ? accent.withValues(alpha: .1) : Colors.transparent,
            child: InkWell(
              onTap: p == null
                  ? null
                  : () => openComProfile(
                      context,
                      state.group?.memberById(p.id) ?? User(p.id, p.username),
                      mode: result.size,
                    ),
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: compact ? 9 : 16, vertical: row == null ? 8 : 12),
                child: Row(
                  children: [
                    Expanded(
                      flex: 8,
                      child: p == null
                          ? Text(s.comScorePlayer, style: _caption)
                          : Row(
                              children: [
                                if (!compact) ...[Avatar(p.username, size: 30), const SizedBox(width: 9)],
                                Flexible(
                                  child: Text(
                                    p.gameName ?? shownName(p.username),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: compact ? 13 : 15,
                                      fontWeight: FontWeight.w700,
                                      color: me ? accent : null,
                                    ),
                                  ),
                                ),
                                if (me) ...[
                                  const SizedBox(width: 5),
                                  Text(s.you, style: _caption.copyWith(fontSize: 11)),
                                ],
                              ],
                            ),
                    ),
                    for (int i = 0; i < labels.length; i++)
                      Expanded(
                        flex: i < 3 ? 2 : 3,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 2),
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerRight,
                            child: row == null
                                ? Tooltip(
                                    message: labels[i],
                                    child: Text(short[i], style: _caption),
                                  )
                                : Text(
                                    i == 4 ? _signed(row.delta) : '${values[i] ?? '–'}',
                                    style: _numbers.copyWith(
                                      fontSize: compact ? 13 : 15,
                                      color: i != 4 || row.delta == 0
                                          ? null
                                          : row.delta < 0
                                          ? danger
                                          : accent,
                                    ),
                                  ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          );
        }

        final mine = result.team == side;
        return Container(
          decoration: _surface,
          clipBehavior: Clip.antiAlias,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: EdgeInsets.fromLTRB(compact ? 9 : 16, 14, 12, 4),
                child: Text(switch (side) {
                  'W' => s.comVictory,
                  'L' => s.comDefeat,
                  _ => _sideLabel(s, side, member == null ? result.team : null),
                }, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: mine ? accent : null)),
              ),
              line(),
              for (final (i, row) in players.indexed) ...[const Divider(height: 1), _ComReveal(i, line(row))],
            ],
          ),
        );
      },
    );
  }
}
