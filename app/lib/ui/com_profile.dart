part of 'com_view.dart';

/// The queue stays mounted under this panel. Load private history and standings
/// on demand, independently of matchmaking's four-second heartbeat.
class _ComProfile extends StatefulWidget {
  const _ComProfile(this.state, this.groupId, this.data, this.mode, this.close, {this.member, this.sliding, super.key});
  final User? member;

  /// How far it is in as a page of its own that slides in on a phone. Its banner and card start to move once it's there,
  /// as they do inside COM: each step of them is a new picture to draw. (All else shows and turns as ever.)
  final Animation<double>? sliding;
  final AppState state;
  final String groupId;
  final ComState? data;
  final int mode;
  final VoidCallback close;

  @override
  State<_ComProfile> createState() => _ComProfileState();
}

class _ComProfileState extends State<_ComProfile> {
  late int mode = widget.data?.match?.size ?? widget.data?.queued ?? widget.mode;
  late Future<ComMemberStats> memberStats = _memberStats();
  Future<ComMemberStats> _memberStats() => widget.state.api.comProfile(widget.groupId, widget.member!.id);
  Future<List<ComResult>> _history() =>
      widget.member == null ? widget.state.api.comHistory(widget.groupId) : memberStats.then((m) => m.history);
  late Future<List<ComResult>> history = _history();
  final places = <int, Future<List<ComStanding>>>{};
  bool expanded = false;
  int revision = 0;

  void _reload() {
    revision++;
    places.clear();
    if (widget.member != null) memberStats = _memberStats();
    history = _history()..ignore();
  }

  @override
  void didUpdateWidget(_ComProfile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.member != null) return;
    if ((oldWidget.data?.match != null && widget.data?.match == null) ||
        _ratingsChanged(oldWidget.data?.queues, widget.data?.queues)) {
      _reload();
    }
  }

  static const _label = TextStyle(color: mutedText, fontSize: 13, fontWeight: FontWeight.w500);
  static const _title = TextStyle(fontSize: 18, fontWeight: FontWeight.w800);
  static const _figures = TextStyle(
    fontSize: 23,
    fontWeight: FontWeight.w800,
    fontFeatures: [FontFeature.tabularFigures()],
  );

  Widget _box(Widget child, {double padding = 18}) => Builder(
    builder: (context) => Container(
      padding: EdgeInsets.all(padding),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        color: _BannerTone.box(context),
        border: Border.all(color: _BannerTone.line(context)),
      ),
      child: child,
    ),
  );

  @override
  Widget build(BuildContext context) {
    if (widget.member == null) return _content(null);
    return FutureBuilder<ComMemberStats>(
      future: memberStats,
      builder: (context, snap) {
        if (snap.hasData) return _content(snap.requireData);
        return Material(
          color: panelColor,
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (snap.hasError) ...[
                  Text(context.l10n.comUnavailable),
                  TextButton(onPressed: () => setState(_reload), child: Text(context.l10n.retry)),
                ] else
                  const CircularProgressIndicator(),
                TextButton(onPressed: widget.close, child: Text(context.l10n.close)),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _still(Widget moving) => switch (widget.sliding) {
    final sliding? => AnimateAfterTransition(animation: sliding, child: moving),
    _ => moving,
  };

  Widget _content(ComMemberStats? peer) {
    final s = context.l10n;
    final user = widget.member ?? widget.state.user;
    final data = peer?.data ?? widget.data;
    final q = data?.queues.where((q) => q.size == mode).firstOrNull;
    final gameName = data?.gameName ?? data?.match?.players.where((p) => p.id == user?.id).firstOrNull?.gameName;
    return Material(
      color: panelColor,
      child: SafeArea(
        bottom: false,
        child: LayoutBuilder(
          builder: (context, space) {
            final wide = space.maxWidth >= 940;
            final gap = wide ? 22.0 : 14.0;
            final inset = wide ? (space.maxWidth * .04).clamp(28.0, 76.0) : 14.0;
            Widget? account(Color tone) => gameName == null
                ? null
                : _box(
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(s.criticalOpsAccount, style: _title),
                        const SizedBox(height: 8),
                        Text(
                          gameName,
                          style: TextStyle(color: tone, fontSize: 17, fontWeight: FontWeight.w700),
                        ),
                        const SizedBox(height: 10),
                        CopsPlayerDetails(widget.state, gameName, lifetimeOnly: true, key: ValueKey(gameName)),
                      ],
                    ),
                  );
            return Column(
              children: [
                Padding(
                  padding: EdgeInsets.fromLTRB(inset, wide ? 20 : 6, inset, wide ? 12 : 6),
                  child: Row(
                    children: [
                      Icon(Icons.person_outline_rounded, color: accent),
                      const SizedBox(width: 10),
                      Expanded(child: Text(s.profile, style: _ComViewState._heading)),
                      if (peer != null && peer.encounters.isNotEmpty)
                        IconButton(
                          tooltip: s.comReportSomeone,
                          icon: const Icon(Icons.flag_outlined),
                          onPressed: () async {
                            final sent = await showDialog<String>(
                              context: context,
                              builder: (_) => _ReportOpponent(widget.state.api, widget.groupId, [
                                ComOpponent(widget.member!, peer.encounters),
                              ]),
                            );
                            if (context.mounted && sent != null) showMessage(context, s.comReported);
                          },
                        ),
                      IconButton(
                        tooltip: MaterialLocalizations.of(context).refreshIndicatorSemanticLabel,
                        icon: const Icon(Icons.refresh),
                        onPressed: () => setState(_reload),
                      ),
                      IconButton(tooltip: s.close, icon: const Icon(Icons.close_rounded), onPressed: widget.close),
                    ],
                  ),
                ),
                Expanded(
                  child: user == null || data == null || q == null
                      ? Center(child: Text(s.comUnavailable))
                      : _ComPlayer(
                          widget.state,
                          user,
                          widget.groupId,
                          version: (widget.data?.appearanceVersions[user.id], revision),
                          builder: (context, profile, settled) {
                            final mine = user.id == widget.state.user?.id;
                            final banner = _bannerFor(widget.state, user, profile);
                            final official = account(banner.accent);
                            final dashboard = _dashboard(data, q, user, gap, peer);
                            final card = Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                _still(_Identity(widget.state, user, profile, compact: !wide)),
                                if (mine) ...[
                                  SizedBox(height: gap),
                                  _box(
                                    _ComCardChoice(
                                      widget.state,
                                      widget.groupId,
                                      () => setState(() => revision++),
                                      key: ValueKey(revision),
                                    ),
                                  ),
                                ],
                                if (official != null) ...[SizedBox(height: gap), official],
                              ],
                            );
                            return _BannerTone(
                              banner,
                              child: SingleChildScrollView(
                                primary: false,
                                padding: EdgeInsets.only(bottom: 36 + MediaQuery.paddingOf(context).bottom),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.stretch,
                                  children: [
                                    _still(
                                      _ComHero(
                                        widget.state,
                                        user,
                                        profile,
                                        banner,
                                        rank: q,
                                        gameName: gameName,
                                        inset: inset,
                                        wide: wide,
                                        settled: settled,
                                        onChange: mine && settled ? () => _pickBanner(profile, data.christmas) : null,
                                      ),
                                    ),
                                    SizedBox(height: wide ? 26 : 18),
                                    Center(
                                      child: ConstrainedBox(
                                        constraints: BoxConstraints(maxWidth: (wide ? 1480 : 700) + inset * 2),
                                        child: Padding(
                                          padding: EdgeInsets.symmetric(horizontal: inset),
                                          child: Flex(
                                            direction: wide ? Axis.horizontal : Axis.vertical,
                                            crossAxisAlignment: wide
                                                ? CrossAxisAlignment.start
                                                : CrossAxisAlignment.stretch,
                                            children: [
                                              if (wide) Expanded(child: dashboard) else dashboard,
                                              SizedBox(width: gap, height: gap),
                                              SizedBox(
                                                width: wide ? (space.maxWidth * .27).clamp(270.0, 352.0) : null,
                                                child: card,
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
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
          },
        ),
      ),
    );
  }

  Future<void> _pickBanner(Profile? profile, ComChristmas? christmas) async {
    final saved = await showAppDialog<bool>(
      context: context,
      builder: (_) => _ComBannerPicker(widget.state, widget.groupId, profile, christmas),
    );
    if (mounted && saved == true) setState(() => revision++);
  }

  Widget _dashboard(ComState data, ComRank q, User user, double gap, ComMemberStats? peer) {
    final s = context.l10n;
    final total = q.wins + q.losses;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            for (final item in data.queues) ...[
              if (item != data.queues.first) const SizedBox(width: 8),
              Expanded(child: _mode(item)),
            ],
          ],
        ),
        SizedBox(height: gap),
        _box(
          LayoutBuilder(
            builder: (_, space) {
              final place = peer?.places[q.size];
              final standing = peer != null
                  ? _metric(s.comBoards, place == null ? '–' : '#$place')
                  : q.placed
                  ? FutureBuilder<List<ComStanding>>(
                      key: ValueKey(q.size),
                      future: places.putIfAbsent(
                        q.size,
                        () => widget.state.api.comLeaderboard(widget.groupId, q.size, self: true),
                      ),
                      builder: (_, snapshot) {
                        final row = snapshot.data?.where((r) => r.id == user.id).firstOrNull;
                        return _metric(s.comBoards, row == null ? '–' : '#${row.place}');
                      },
                    )
                  : _metric(s.comBoards, '–');
              return _grid(space.maxWidth, [
                _metric(s.comMatches, '$total'),
                _metric(
                  s.comWinRate,
                  total == 0 ? '–' : '${(100 * q.wins / total).toStringAsFixed(1)}%',
                  highlight: true,
                ),
                _metric(s.copsRecord, '${q.wins} / ${q.losses}'),
                standing,
              ]);
            },
          ),
        ),
        SizedBox(height: gap),
        FutureBuilder<List<ComResult>>(
          future: history,
          builder: (_, snapshot) {
            if (snapshot.hasError) {
              return _box(
                Column(
                  children: [
                    Text(s.comUnavailable),
                    TextButton(onPressed: () => setState(_reload), child: Text(s.retry)),
                  ],
                ),
              );
            }
            if (!snapshot.hasData) return const LinearProgressIndicator();
            final recent = snapshot.data!.where((r) => r.size == mode).toList();
            final rated = recent.where((r) => r.rating != null && r.outcome != 'void').toList();
            final games = recent.where((r) => r.outcome == 'win' || r.outcome == 'loss').toList();
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _box(_EloChart(rated, mine: peer == null, key: ValueKey((mode, history)))),
                SizedBox(height: gap),
                if (games.isNotEmpty) ...[_box(_combat(games)), SizedBox(height: gap)],
                _box(
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(s.comRecent, style: _title),
                      const SizedBox(height: 5),
                      Text(s.comSample, style: _label),
                      if (recent.isEmpty)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 18),
                          child: Text(peer == null ? s.comRecentEmpty : s.comMemberRecentEmpty),
                        )
                      else ...[
                        const SizedBox(height: 12),
                        for (final (i, row) in recent.take(expanded ? recent.length : 5).indexed) ...[
                          const Divider(height: 1),
                          if (i < 5) _ComReveal(i, _row(row), key: ValueKey((mode, i))) else _row(row),
                        ],
                        if (!expanded && recent.length > 5)
                          TextButton(onPressed: () => setState(() => expanded = true), child: Text(s.comMore)),
                      ],
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ],
    );
  }

  Widget _mode(ComRank q) {
    final selected = q.size == mode;
    final s = context.l10n;
    return Builder(
      builder: (context) {
        final tone = _BannerTone.of(context);
        return _ComChoice(
          selected: selected,
          color: tone,
          background: _BannerTone.box(context),
          radius: BorderRadius.circular(14),
          onTap: () => setState(() {
            mode = q.size;
            expanded = false;
          }),
          child: LayoutBuilder(
            builder: (_, space) {
              final roomy = space.maxWidth >= 144;
              return Padding(
                padding: EdgeInsets.all(roomy ? 16 : 9),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: Text(q.mode, style: _title.copyWith(fontSize: roomy ? 24 : 18)),
                          ),
                        ),
                        if (roomy)
                          MotionIcon(
                            selected ? Icons.check_circle_rounded : Icons.radio_button_unchecked,
                            size: 18,
                            color: selected ? tone : mutedText,
                          ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Row(
                        children: [
                          ComEmblem.of(q, size: roomy ? 24 : 18),
                          const SizedBox(width: 6),
                          Text(q.placed ? q.title : s.comUnranked, style: _label),
                        ],
                      ),
                    ),
                    const SizedBox(height: 2),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        s.comEloValue('${q.rating}'),
                        style: _figures.copyWith(color: selected ? tone : null, fontSize: roomy ? 22 : 17),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        );
      },
    );
  }

  Widget _grid(double width, List<Widget> cells) {
    final columns = width < 450 || MediaQuery.textScalerOf(context).scale(14) > 20
        ? 2
        : cells.length > 4 && width < 820
        ? 4
        : cells.length;
    return Wrap(
      runSpacing: 16,
      children: [for (final cell in cells) SizedBox(width: width / columns, child: cell)],
    );
  }

  Widget _metric(String label, String value, {bool highlight = false}) => Padding(
    padding: const EdgeInsets.only(right: 6),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: _label),
        const SizedBox(height: 4),
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Builder(
            builder: (context) =>
                Text(value, style: _figures.copyWith(color: highlight ? _BannerTone.of(context) : null)),
          ),
        ),
      ],
    ),
  );

  Widget _combat(List<ComResult> games) {
    final s = context.l10n;
    // Some rooms return only scores, or omit one stat. Each average uses
    // just the matches that supplied that number, including genuine zeroes.
    final known = games.where((r) => [r.kills, r.deaths, r.assists, r.damage].any((n) => n != null)).toList();
    String average(int? Function(ComResult) stat) {
      final values = known.map(stat).whereType<int>().toList();
      return values.isEmpty ? '–' : (values.reduce((a, b) => a + b) / values.length).toStringAsFixed(1);
    }

    final paired = known.where((r) => r.kills != null && r.deaths != null);
    final kills = paired.fold(0, (n, r) => n + r.kills!);
    final deaths = paired.fold(0, (n, r) => n + r.deaths!);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(s.comCombat, style: _title),
        const SizedBox(height: 6),
        if (known.isEmpty)
          Text(s.comUnavailableStats, style: _label)
        else ...[
          Text('${s.comRecorded}  ·  ${known.length} / ${games.length}', style: _label),
          const SizedBox(height: 16),
          LayoutBuilder(
            builder: (_, space) => _grid(space.maxWidth, [
              _metric(s.comKdRatio, deaths == 0 ? '–' : (kills / deaths).toStringAsFixed(2), highlight: true),
              _metric(s.comAvgKills, average((r) => r.kills)),
              _metric(s.comAvgDeaths, average((r) => r.deaths)),
              _metric(s.comAvgAssists, average((r) => r.assists)),
              _metric(s.comAvgDamage, average((r) => r.damage)),
              _metric(s.comRoundDamage, ComResult.perRound(known, (r) => r.damage, 1)),
              _metric(s.comRoundKills, ComResult.perRound(known, (r) => r.kills, 2)),
            ]),
          ),
        ],
      ],
    );
  }

  Widget _row(ComResult r) => _pastGame(widget.state, r, _summary(r), member: widget.member);

  Widget _summary(ComResult r) {
    final s = context.l10n;
    final locale = MaterialLocalizations.of(context);
    final tone = _outcomeTone(r);
    final stats = [r.kills, r.deaths, r.assists, r.damage];
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 14),
      child: Row(
        children: [
          Container(
            height: 38,
            width: 3,
            decoration: BoxDecoration(color: tone, borderRadius: BorderRadius.circular(4)),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  [
                    _outcome(s, r),
                    ?_walkout(s, r),
                    if (r.scores.isNotEmpty) r.scores.join(' – '),
                    ?r.map,
                  ].join('  ·  '),
                  style: TextStyle(color: tone, fontWeight: FontWeight.w700),
                ),
                if (stats.any((n) => n != null))
                  Text(
                    s.comGameStats(
                      '${r.kills ?? '–'}',
                      '${r.deaths ?? '–'}',
                      '${r.assists ?? '–'}',
                      '${r.damage ?? '–'}',
                    ),
                    style: _label,
                  ),
                if (_roundStats(s, r) case final line?) Text(line, style: _label),
                if (r.ended != null)
                  Text(locale.formatShortDate(DateTime.fromMillisecondsSinceEpoch(r.ended!)), style: _label),
              ],
            ),
          ),
          const SizedBox(width: 8),
          if (r.rating != null)
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 112),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(s.comEloValue('${r.rating}'), style: const TextStyle(fontWeight: FontWeight.w700)),
                  if (r.delta != null) Text(_signed(r.delta!), style: TextStyle(color: tone)),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

Color _outcomeTone(ComResult r) => switch (r.outcome) {
  'win' => accent,
  'loss' || 'missed' => danger,
  _ => mutedText,
};

String _outcome(AppLocalizations s, ComResult r) => switch (r.outcome) {
  'reverted' => s.comReverted,
  'refund' => s.comRefund,
  'adjusted' => s.comAdjusted,
  'win' => s.comVictory,
  'loss' => s.comDefeat,
  'missed' => s.comMissed,
  _ => _closed(s, r),
};

/// What a game that ended without a winner is called.
String _closed(AppLocalizations s, ComResult r) => r.cheater
    ? s.comCheaterBanned
    : r.staff
    ? s.comStaffClosed
    : s.comVoid;

/// Why a game ended before its last round, if a team walked out of it, or that this player left it by themselves.
String? _walkout(AppLocalizations s, ComResult r) => r.leaver
    ? (r.outcome == 'win' ? s.comLeftNoElo : s.comLeftEarly)
    : !r.left
    ? null
    : r.outcome == 'win'
    ? s.comOpponentsLeft
    : r.outcome == 'loss'
    ? s.comLeftEarly
    : null;

String _signed(int value) => '${value > 0 ? '+' : ''}$value';

/// The player card they wear in COM.
class _Identity extends StatelessWidget {
  const _Identity(this.state, this.user, this.profile, {required this.compact});
  final AppState state;
  final User user;
  final Profile? profile;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final s = context.l10n;
    final look = _comLook(state, user, profile);
    final style = cardStyleOf(look?.cardStyle);
    final banner = ProfileBanner.colorOf(user.username, look);
    final joined = profile?.serverJoinedAt;
    final size = compact ? 56.0 : 80.0;
    return StyledCard(
      style: style,
      banner: banner,
      blur: false,
      child: Builder(
        builder: (context) {
          final muted = _ComProfileState._label.copyWith(color: CardTone.muted(context));
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              LayoutBuilder(
                builder: (_, space) {
                  final height = compact ? 86.0 : ProfileBanner.heightFor(space.maxWidth);
                  return SizedBox(
                    height: height + size / 2 + 5,
                    child: Stack(
                      children: [
                        CardEffectOver(
                          keepScene: look?.keepBannerEffect ?? false,
                          child: ProfileBanner(userId: user.id, username: user.username, look: look, height: height),
                        ),
                        Positioned(
                          left: 16,
                          bottom: 0,
                          child: Container(
                            decoration: BoxDecoration(color: style.top(banner), shape: BoxShape.circle),
                            padding: const EdgeInsets.all(4),
                            child: Avatar(
                              user.username,
                              size: size,
                              status: state.statusOf(user),
                              statusRing: style.top(banner),
                            ),
                          ),
                        ),
                        Positioned(
                          right: 8,
                          bottom: 0,
                          child: IconButton.filledTonal(
                            tooltip: s.comPlayerCard,
                            icon: const Icon(Icons.open_in_new, size: 18),
                            onPressed: () => showProfile(context, state, user, server: state.group),
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(19, 9, 19, 19),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      state.group?.nicknameOf(user.username) ?? user.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: nameStyleOf(user.username, const TextStyle(fontSize: 24, fontWeight: FontWeight.w800)),
                    ),
                    Text(user.username, style: muted),
                    if (look != null && look.bio.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      Text(look.bio, maxLines: 3, overflow: TextOverflow.ellipsis),
                    ],
                    if (joined != null) ...[
                      const SizedBox(height: 12),
                      Text(
                        '${s.comJoinedOn}  ·  ${MaterialLocalizations.of(context).formatShortDate(joined.toLocal())}',
                        style: muted,
                      ),
                    ],
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Your player card's own style in COM, apart from your profile's card.
class _ComCardChoice extends StatefulWidget {
  const _ComCardChoice(this.state, this.groupId, this.onChanged, {super.key});
  final AppState state;
  final String groupId;
  final VoidCallback onChanged;
  @override
  State<_ComCardChoice> createState() => _ComCardChoiceState();
}

class _ComCardChoiceState extends State<_ComCardChoice> {
  late final cards = widget.state.profileCards;
  late final Future<Profile> loaded = cards.load(widget.state.user!.id, widget.groupId);
  bool busy = false;

  Future<void> _save({String? style, bool? cover, bool same = false}) async {
    if (busy) return;
    final session = (widget.state.api.token, widget.state.user?.id);
    setState(() => busy = true);
    try {
      final saved = await widget.state.api.setComCard(
        widget.groupId,
        style: style,
        keepBannerEffect: cover,
        same: same,
      );
      if (session != (widget.state.api.token, widget.state.user?.id)) return;
      cards.myComCard = saved;
      if (mounted) widget.onChanged();
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _pick(ProfileLook look) async {
    final picked = await customiseCard(
      context,
      start: look.cardStyle,
      banner: ProfileBanner.colorOf(widget.state.user!.username, look),
      keepScene: look.keepBannerEffect,
    );
    if (mounted && picked != look.cardStyle) await _save(style: picked, cover: look.keepBannerEffect);
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: loaded,
    builder: (context, _) {
      final s = context.l10n;
      final look = cards.myComLook;
      final own = cards.myComCard != null;
      final decor = cardStyleOf(look?.cardStyle).decor;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(s.comCardStyle, style: _ComProfileState._title),
          const SizedBox(height: 5),
          Text(own ? s.comCardStyleOwn : s.comCardStyleSame, style: _ComProfileState._label),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: busy || look == null ? null : () => _pick(look),
            icon: const Icon(Icons.palette_outlined),
            label: Text(s.comCardStylePick),
          ),
          if (own && look != null) ...[
            if (decor.coversBanner)
              ComBannerChoice(look, (cover) => _save(style: look.cardStyle, cover: cover))
            else if (decor.scene)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(s.keepBannerEffect),
                value: look.keepBannerEffect,
                onChanged: busy ? null : (on) => _save(style: look.cardStyle, cover: on),
              ),
            const SizedBox(height: 4),
            TextButton(onPressed: busy ? null : () => _save(same: true), child: Text(s.comCardStyleReset)),
          ],
        ],
      );
    },
  );
}

class _EloChart extends StatefulWidget {
  const _EloChart(this.results, {required this.mine, super.key});
  final bool mine;
  final List<ComResult> results;
  @override
  State<_EloChart> createState() => _EloChartState();
}

class _EloChartState extends State<_EloChart> {
  int? selected;
  @override
  Widget build(BuildContext context) {
    final s = context.l10n;
    final rows = widget.results.reversed.toList();
    final values = <int>[
      if (rows.isNotEmpty && rows.first.delta != null) rows.first.rating! - rows.first.delta!,
      for (final r in rows) r.rating!,
    ];
    final last = values.length - 1;
    final index = (selected ?? last).clamp(0, math.max(0, last)).toInt();
    final rowIndex = index - (values.length - rows.length);
    final point = rowIndex >= 0 && rows.isNotEmpty ? rows[rowIndex] : null;
    final date = point?.ended == null ? null : DateTime.fromMillisecondsSinceEpoch(point!.ended!);
    final locale = MaterialLocalizations.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(s.comEloTrend, style: _ComProfileState._title),
        const SizedBox(height: 14),
        if (values.length < 2)
          Text(widget.mine ? s.comRatingEmpty : s.comMemberRatingEmpty, style: _ComProfileState._label)
        else ...[
          Wrap(
            spacing: 10,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                s.comEloValue('${values[index]}'),
                style: _ComProfileState._figures.copyWith(color: _BannerTone.of(context)),
              ),
              if (point?.delta case final delta?)
                Text(
                  _signed(delta),
                  style: TextStyle(color: delta < 0 ? danger : _BannerTone.of(context), fontWeight: FontWeight.w700),
                ),
              if (date != null)
                Text(
                  '${locale.formatShortDate(date)}  ·  ${locale.formatTimeOfDay(TimeOfDay.fromDateTime(date))}',
                  style: _ComProfileState._label,
                ),
            ],
          ),
          const SizedBox(height: 12),
          LayoutBuilder(
            builder: (context, space) {
              void pick(Offset offset) {
                final target = ((offset.dx - 8) * last / math.max(1, space.maxWidth - 16)).round().clamp(0, last);
                if (selected != target) setState(() => selected = target);
              }

              return Semantics(
                key: const ValueKey('com-elo-plot'),
                label: s.comEloTrend,
                value: s.comEloValue('${values[index]}'),
                increasedValue: index < last ? s.comEloValue('${values[index + 1]}') : null,
                decreasedValue: index > 0 ? s.comEloValue('${values[index - 1]}') : null,
                onIncrease: index < last ? () => setState(() => selected = index + 1) : null,
                onDecrease: index > 0 ? () => setState(() => selected = index - 1) : null,
                child: MouseRegion(
                  cursor: SystemMouseCursors.precise,
                  onHover: (e) => pick(e.localPosition),
                  onExit: (_) => setState(() => selected = null),
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTapDown: (e) => pick(e.localPosition),
                    onHorizontalDragUpdate: (e) => pick(e.localPosition),
                    child: CustomPaint(
                      size: Size(space.maxWidth, space.maxWidth > 680 ? 185 : 132),
                      painter: _TrendPainter(values, index, _BannerTone.of(context)),
                    ),
                  ),
                ),
              );
            },
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 20,
            runSpacing: 6,
            children: [
              Text('${s.comChange}  ${_signed(values.last - values.first)}', style: _ComProfileState._label),
              Text('${s.comTopElo}  ${values.reduce(math.max)}', style: _ComProfileState._label),
            ],
          ),
        ],
      ],
    );
  }
}

class _TrendPainter extends CustomPainter {
  const _TrendPainter(this.values, this.index, this.color);
  final List<int> values;
  final int index;
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    const inset = 8.0;
    final min = values.reduce(math.min);
    final max = values.reduce(math.max);
    final range = math.max(32, max - min);
    final grid = Paint()..color = lineColor;
    final line = Path();
    Offset focus = Offset.zero;
    for (var i = 0; i <= 4; i++) {
      final y = inset + (size.height - 2 * inset) * i / 4;
      canvas.drawLine(Offset(inset, y), Offset(size.width - inset, y), grid);
    }
    for (var i = 0; i < values.length; i++) {
      final x = inset + (size.width - 2 * inset) * i / (values.length - 1);
      final y = size.height / 2 - (values[i] - (max + min) / 2) / range * (size.height - 2 * inset);
      if (i == index) focus = Offset(x, y);
      if (i == 0) {
        line.moveTo(x, y);
      } else {
        line.lineTo(x, y);
      }
    }
    final area = Path.from(line)
      ..lineTo(size.width - inset, size.height)
      ..lineTo(inset, size.height)
      ..close();
    canvas.drawPath(
      area,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [color.withValues(alpha: .28), color.withValues(alpha: 0)],
        ).createShader(Offset.zero & size),
    );
    canvas.drawPath(
      line,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeJoin = StrokeJoin.round
        ..strokeWidth = 2.5
        ..color = color,
    );
    canvas.drawLine(Offset(focus.dx, 0), Offset(focus.dx, size.height), Paint()..color = color.withValues(alpha: .35));
    canvas.drawCircle(focus, 8, Paint()..color = color.withValues(alpha: .23));
    canvas.drawCircle(focus, 4, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_TrendPainter old) => old.index != index || old.color != color || !listEquals(old.values, values);
}
