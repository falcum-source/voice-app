part of 'com_view.dart';

/// A finished game's result and scoreboard, as [member] (or you) had it.
void _showGame(BuildContext context, AppState state, ComResult result, {User? member}) => showAppDialog<void>(
  context: context,
  builder: (dialog) => Dialog(
    backgroundColor: pageDialogColor,
    insetPadding: const EdgeInsets.all(8),
    child: _ComRecap(state, result, () => Navigator.pop(dialog), historical: true, member: member),
  ),
);

Widget _pastGame(AppState state, ComResult result, Widget content, {User? member}) {
  if (!const ['win', 'loss', 'missed', 'void', 'reverted'].contains(result.outcome)) return content;
  return Material(
    color: Colors.transparent,
    child: Builder(
      builder: (context) => InkWell(
        borderRadius: BorderRadius.circular(15),
        onTap: () => _showGame(context, state, result, member: member),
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
class _ComRecap extends StatefulWidget {
  const _ComRecap(
    this.state,
    this.result,
    this.exit, {
    this.historical = false,
    this.member,
    this.ranks,
    this.animate = false,
    this.waiting = false,
    this.shown,
    super.key,
  });
  final bool historical;
  final User? member;
  final AppState state;
  final ComResult result;
  final VoidCallback? exit;

  /// Your ranks before and after it, where they're known better than from the Elo.
  final (String?, String?)? ranks;

  /// Play the end of the game, once: [shown] is called as it starts.
  final bool animate;

  /// Hold it at the start until you're back in the app.
  final bool waiting;
  final VoidCallback? shown;

  @override
  State<_ComRecap> createState() => _ComRecapState();
}

class _ComRecapState extends State<_ComRecap> with SingleTickerProviderStateMixin {
  bool get historical => widget.historical;
  User? get member => widget.member;
  AppState get state => widget.state;
  ComResult get result => widget.result;
  VoidCallback? get exit => widget.exit;

  late final RecapScene scene;

  /// Seconds into [scene].
  late final AnimationController clock;
  late bool pending = widget.animate;

  @override
  void initState() {
    super.initState();
    final (before, after) = widget.ranks ?? result.ranks;
    final rating = result.rating ?? 0;
    scene = RecapScene(
      from: rating - (result.delta ?? 0),
      to: rating,
      outcome: result.outcome,
      cheater: result.cheater,
      before: before,
      after: after,
    );
    clock = AnimationController(vsync: this, upperBound: scene.end, value: pending ? 0 : scene.end);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!pending && MediaQuery.disableAnimationsOf(context)) clock.value = scene.end;
    _play();
  }

  @override
  void didUpdateWidget(_ComRecap old) {
    super.didUpdateWidget(old);
    _play();
  }

  void _play() {
    if (!pending || widget.waiting) return;
    pending = false;
    widget.shown?.call();
    if (MediaQuery.disableAnimationsOf(context)) {
      clock.value = scene.end;
    } else {
      clock.animateTo(scene.end, duration: Duration(milliseconds: (scene.end * 1000).round()));
    }
  }

  @override
  void dispose() {
    clock.dispose();
    super.dispose();
  }

  /// How far [clock] is through a part of the animation, 0 to 1.
  double _part(double start, double length, [Curve curve = Curves.easeOutCubic]) =>
      curve.transform(((clock.value - start) / length).clamp(0, 1));

  /// Fades in and rises into place from [start].
  Widget _enter(double start, double rise, Widget child) => AnimatedBuilder(
    animation: clock,
    child: child,
    builder: (_, child) {
      final p = _part(start, .45);
      return IgnorePointer(
        ignoring: p == 0,
        child: Opacity(
          opacity: p,
          child: Transform.translate(offset: Offset(0, rise * (1 - p)), child: child),
        ),
      );
    },
  );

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
                            _enter(scene.cheater ? scene.land + .5 : 1.1, 40, _performance(s, wide)),
                            if (result.scoreboard.isNotEmpty)
                              _enter(scene.done + .25, 12, _scoreboard(context, wide, gap)),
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

  Widget _scoreboard(BuildContext context, bool wide, double gap) {
    final s = context.l10n;
    final mine = result.team ?? 'A';
    final other = switch (mine) {
      'W' => 'L',
      'L' => 'W',
      'A' => 'B',
      _ => 'A',
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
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
    );
  }

  static const _faded = ColorFilter.matrix([
    .51, .42, .07, 0, 0, //
    .21, .72, .07, 0, 0,
    .21, .42, .37, 0, 0,
    0, 0, 0, 1, 0,
  ]);

  Widget _header(AppLocalizations s, bool wide) {
    final title = switch (result.outcome) {
      'win' => s.comVictory,
      'loss' => s.comDefeat,
      'missed' => s.comMissed,
      'reverted' => s.comReverted,
      _ => _closed(s, result),
    };
    final scores = result.firstTeam == 'B' ? result.scores.reversed : result.scores;
    final lost = result.cheater || const ['loss', 'missed'].contains(result.outcome);
    return ClipRRect(
      borderRadius: BorderRadius.circular(18),
      child: Stack(
        alignment: Alignment.center,
        children: [
          if (result.map case final name?)
            Positioned.fill(
              child: AnimatedBuilder(
                animation: clock,
                builder: (_, child) => Transform.scale(scale: 1.18 - .18 * _part(0, 2.2), child: child),
                child: ColorFiltered(
                  colorFilter: lost ? _faded : const ColorFilter.mode(Colors.transparent, BlendMode.dst),
                  child: Image.asset(
                    'assets/com_maps/${name.toLowerCase()}.webp',
                    fit: BoxFit.cover,
                    excludeFromSemantics: true,
                    errorBuilder: (_, _, _) => ColoredBox(color: panelColor),
                  ),
                ),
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
          Positioned.fill(
            child: IgnorePointer(child: CustomPaint(painter: RecapSparks(scene, clock))),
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
                if (result.cheater)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    child: RepaintBoundary(
                      child: CustomPaint(size: Size.square(wide ? 176 : 136), painter: RecapBan(scene, clock)),
                    ),
                  ),
                AnimatedBuilder(
                  animation: clock,
                  builder: (_, child) {
                    final p = _part(scene.land - .16, .16, Curves.linear), after = clock.value - scene.land;
                    final shake = after > 0 && after < .4 ? math.sin(after * 60) * 7 * (1 - after / .4) : 0.0;
                    return Opacity(
                      opacity: p,
                      child: Transform.translate(
                        offset: Offset(scene.slams ? shake : shake * .6, scene.slams ? 0 : -34 * (1 - p)),
                        child: Transform.scale(scale: scene.slams ? 2.1 - 1.1 * p : 1, child: child),
                      ),
                    );
                  },
                  child: Text(
                    title,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: result.cheater ? danger : _tone,
                      fontSize: wide ? 60 : 38,
                      height: 1.1,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ),
                if (result.cheater)
                  _enter(
                    scene.land + .5,
                    10,
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(
                        s.comCheaterHint,
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w700),
                      ),
                    ),
                  ),
                if (_walkout(s, result) case final why?)
                  Text(
                    why,
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w700),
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
                        child: AnimatedBuilder(
                          animation: clock,
                          builder: (_, _) {
                            final p = _part(scene.land + .12, .5);
                            return Text(
                              scores.map((n) => (n * p).round()).join(' – '),
                              semanticsLabel: scores.join(' – '),
                              style: _numbers.copyWith(fontSize: wide ? 38 : 26, color: Colors.white),
                            );
                          },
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

  Widget _stat(String label, int? value, bool wide) => Expanded(
    child: Column(
      mainAxisSize: MainAxisSize.min,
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
  );

  Widget _performance(AppLocalizations s, bool wide) {
    final elo = result.delta != null && result.rating != null
        ? _elo(s, wide)
        : Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(s.comChange, style: _caption),
              Text(s.comNoRating, textAlign: TextAlign.center),
            ],
          );
    final kills = _stat(s.comScoreKills, result.kills, wide), deaths = _stat(s.comScoreDeaths, result.deaths, wide);
    final assists = _stat(s.copsAssists, result.assists, wide), damage = _stat(s.comScoreDamage, result.damage, wide);
    final rounds = _roundStats(s, result);
    final content = Column(
      children: [
        if (_hasStats && wide)
          Row(
            children: [
              kills,
              deaths,
              SizedBox(width: 460, child: elo),
              assists,
              damage,
            ],
          )
        else
          elo,
        if (_hasStats && !wide) ...[
          const Divider(height: 22),
          Row(children: [kills, deaths, assists, damage]),
        ],
        if (_hasStats && rounds != null) ...[
          const SizedBox(height: 8),
          Text(rounds, style: _caption, textAlign: TextAlign.center),
        ],
      ],
    );
    return AnimatedBuilder(
      animation: clock,
      child: content,
      builder: (_, child) {
        // The new badge lights up the card.
        final after = clock.value - scene.hit;
        final glow = scene.rises && after >= 0 ? (1 - after / 1.8).clamp(0.0, 1.0) : 0.0;
        final color = ComEmblem.colorOf(scene.after);
        return Container(
          padding: EdgeInsets.all(wide ? 20 : 12),
          decoration: glow == 0
              ? _surface
              : _surface.copyWith(
                  border: Border.all(color: Color.lerp(lineColor, color, glow)!),
                  boxShadow: [
                    BoxShadow(
                      color: color.withValues(alpha: .45 * glow),
                      blurRadius: 40 * glow,
                    ),
                  ],
                ),
          child: child,
        );
      },
    );
  }

  /// Your badge, Elo and the way to the next rank.
  Widget _elo(AppLocalizations s, bool wide) {
    final change = result.delta!, rating = result.rating!;
    final ranked = scene.after != null;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        RepaintBoundary(
          child: CustomPaint(size: Size.square(wide ? 156 : 124), painter: RecapBadge(scene, clock)),
        ),
        const SizedBox(height: 8),
        AnimatedBuilder(
          animation: clock,
          builder: (_, _) {
            final t = clock.value;
            final title = scene.title(t);
            final color = ComEmblem.colorOf(title);
            final pop = _part(scene.hit + .1, .3, Curves.easeOutBack);
            final delta = _part(RecapScene.counting - .1, .25, Curves.easeOutBack);
            final bar = scene.bar(t);
            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Wrap(
                  alignment: WrapAlignment.center,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 10,
                  children: [
                    Text(
                      title ?? s.comUnranked,
                      style: TextStyle(color: color, fontSize: wide ? 24 : 21, fontWeight: FontWeight.w800),
                    ),
                    if (scene.changed && !historical && t >= scene.hit)
                      Transform.scale(
                        scale: .5 + .5 * pop,
                        child: Opacity(
                          opacity: pop.clamp(0, 1),
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 2),
                            decoration: BoxDecoration(
                              color: scene.rises ? color : danger,
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              scene.first
                                  ? s.comFirstRank
                                  : scene.rises
                                  ? s.comRankUp
                                  : s.comRankDown,
                              style: const TextStyle(
                                color: Color(0xFF111215),
                                fontSize: 14,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
                Wrap(
                  alignment: WrapAlignment.center,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 14,
                  children: [
                    Text(
                      '${scene.rating(t).round()}',
                      semanticsLabel: '$rating',
                      style: _numbers.copyWith(fontSize: wide ? 54 : 44, height: 1.15, fontWeight: FontWeight.w900),
                    ),
                    Transform.scale(
                      scale: .6 + .4 * delta,
                      child: Opacity(
                        opacity: delta.clamp(0, 1),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
                          decoration: BoxDecoration(
                            color: _tone.withValues(alpha: .13),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            s.comEloValue(_signed(change)),
                            style: _numbers.copyWith(
                              color: _tone,
                              fontSize: wide ? 23 : 20,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                if (ranked) ...[
                  const SizedBox(height: 10),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(7),
                    child: SizedBox(
                      height: 12,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          const ColoredBox(color: Color(0x1CFFFFFF)),
                          for (final (width, tone) in [(bar.change, _tone), (bar.solid, color)])
                            FractionallySizedBox(
                              alignment: AlignmentDirectional.centerStart,
                              widthFactor: width,
                              child: ColoredBox(color: tone),
                            ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 5),
                  Row(
                    children: [
                      Text('${bar.low}', style: _caption),
                      const Spacer(),
                      if (bar.low < comRanks.last.elo) Text('${comRankAt(bar.high).rank} ${bar.high}', style: _caption),
                    ],
                  ),
                ],
              ],
            );
          },
        ),
        _enter(
          scene.done,
          0,
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (result.performance case final adjustment?)
                Text(
                  s.comPerformanceElo(
                    _signed(change - adjustment - result.boost - result.shortBonus),
                    _signed(adjustment),
                  ),
                  textAlign: TextAlign.center,
                  style: _caption,
                ),
              if (result.boost > 0)
                Text(s.comBoostElo(_signed(result.boost)), textAlign: TextAlign.center, style: _caption),
              if (result.shortBonus > 0)
                Text(
                  s.comShortBonusElo(_signed(result.shortBonus)),
                  textAlign: TextAlign.center,
                  style: _caption,
                ),
              Text('${rating - change}  →  $rating', style: _numbers.copyWith(color: mutedText, fontSize: 13)),
            ],
          ),
        ),
      ],
    );
  }

  /// An old game is over the page it was opened from, where [openComProfile] doesn't reach.
  void _profile(BuildContext context, User user) {
    final group = state.group?.id;
    if (group != null) showComProfile(context, state, group, user, mode: result.size);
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
                  : () => _profile(context, state.group?.memberById(p.id) ?? User(p.id, p.username)),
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
                                if (p.id == state.user?.id) ...[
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
