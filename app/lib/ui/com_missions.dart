part of 'com_view.dart';

// One feed per open COM view. A hover, press, reopen and refresh share an
// outstanding read. Keep reward writes alive if the drawer closes mid-request.
class _MissionFeed extends ChangeNotifier {
  _MissionFeed(this.state, this.groupId) : _session = _scope(state);
  final AppState state;
  final String groupId;
  final Object _session;
  static Object _scope(AppState state) => (state.api.baseUrl, state.api.token, state.user?.id);
  bool get current => _session == _scope(state);

  ComMissions? data;
  bool failed = false, reading = false, claiming = false;
  String? pending;
  bool get writing => pending != null || claiming;
  bool _disposed = false, _reload = false;
  DateTime? _updated;
  bool get busy => writing || reading;

  void prepare() {
    final at = _updated;
    if (at == null || DateTime.now().difference(at).abs() >= const Duration(seconds: 4)) refresh();
  }

  void invalidate({required bool visible}) {
    _updated = null;
    if (!visible) data = null;
    if (busy) {
      _reload = true;
    } else if (visible) {
      refresh();
    }
  }

  void refresh() => unawaited(_request());

  // Remembered on the device, so a level reached in a game is heard the first time you see it here.
  Future<void> _levelUp(int level, {bool claimed = false}) async {
    final prefs = await SharedPreferences.getInstance();
    final key = 'comLevel.${state.user?.id}';
    final known = prefs.getInt(key);
    if (known == level) return;
    await prefs.setInt(key, level);
    if (known == null || level < known) return;
    // Let the claim's own sound land first.
    if (claimed) await Future<void>.delayed(const Duration(milliseconds: 350));
    if (current) Sounds.instance.matchmaking(ComCue.levelUp);
  }

  Future<void> _request({ComReward? reward, ComMission? mission}) async {
    if (_disposed || !current || busy) return;
    claiming = mission != null;
    reading = reward == null && mission == null;
    pending = reward?.id;
    failed = false;
    notifyListeners();
    try {
      final result = await state.api.comMissions(
        groupId,
        mission != null
            ? {'action': 'xp', 'mission': mission.id, 'day': ?mission.day}
            : reward == null
            ? null
            : {'action': reward.claimed ? 'equip' : 'claim', 'reward': reward.id},
      );
      if (!current) return;
      if (reward != null) {
        if (result.profile case final profile?) {
          state.profileCards.myLook = ProfileLook.fromJson(profile);
          state.profileCards.myComCard = result.comCard;
        }
        if (!reward.claimed) {
          Sounds.instance.matchmaking(ComCue.rewardClaimed);
          unawaited(state.loadShop());
        }
      }
      if (!_reload) {
        data = result;
        _updated = DateTime.now();
      }
      unawaited(_levelUp(result.level, claimed: mission != null));
    } catch (_) {
      if (!reading) {
        _updated = null;
        rethrow;
      }
      // Hover, pointer down and release can all precede one open. A fast
      // failure should show Retry instead of starting another two requests.
      _updated = DateTime.now();
      failed = true;
      data = null;
    } finally {
      reading = claiming = false;
      pending = null;
      if (!_disposed && current) {
        if (_reload) {
          _reload = false;
          refresh();
        } else {
          notifyListeners();
        }
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

class _ComMissions extends StatefulWidget {
  _ComMissions(this.feed, this.close) : super(key: ObjectKey(feed));
  final _MissionFeed feed;
  final VoidCallback close;

  @override
  State<_ComMissions> createState() => _ComMissionsState();
}

class _ComMissionsState extends State<_ComMissions> {
  // Keep the card being claimed in view if the player reopens mid-write.
  late final selected = ValueNotifier<String?>(widget.feed.pending);
  bool get busy => widget.feed.busy;
  String _name(ComReward reward) => cardStyleOf(reward.id).name;

  @override
  void dispose() {
    selected.dispose();
    super.dispose();
  }

  Future<void> _act(ComReward reward) async {
    if (busy) return;
    selected.value = reward.id;
    try {
      await widget.feed._request(reward: reward);
    } catch (_) {
      if (mounted && widget.feed.current) showError(context, context.l10n.comMissionUpdateError);
    }
  }

  // Claims soon after each other climb the scale.
  int _step = 0, _claims = 0;
  DateTime? _lastClaim;
  ComMission? _justClaimed;

  Future<void> _claimXp(ComMission mission) async {
    if (busy) return;
    final at = DateTime.now(), last = _lastClaim;
    final streak = last != null && at.difference(last) < const Duration(seconds: 5);
    _step = streak ? math.min(_step + 1, ComCue.xpSteps.length - 1) : 0;
    _lastClaim = at;
    Sounds.instance.matchmaking(ComCue.xpSteps[_step]);
    unawaited(HapticFeedback.mediumImpact());
    setState(() {
      _claims++;
      _justClaimed = mission;
    });
    try {
      await widget.feed._request(mission: mission);
    } catch (_) {
      if (!mounted) return;
      setState(() => _justClaimed = null);
      if (widget.feed.current) showError(context, context.l10n.comClaimXpError);
    }
  }

  @override
  Widget build(BuildContext context) =>
      ListenableBuilder(listenable: widget.feed, builder: (context, _) => _panel(context));

  Future<void> _coverBanner(bool cover) async {
    final state = widget.feed.state, look = state.profileCards.myComLook;
    if (look == null || busy) return;
    try {
      // The card worn in COM: the separate one if there is one, else the profile's.
      if (state.profileCards.myComCard != null) {
        final saved = await state.api.setComCard(widget.feed.groupId, style: look.cardStyle, keepBannerEffect: cover);
        if (!widget.feed.current) return;
        state.profileCards.myComCard = saved;
      } else {
        final saved = await state.api.setCardStyle(look.cardStyle, keepBannerEffect: cover);
        if (!widget.feed.current) return;
        state.profileCards.myLook = saved;
      }
      if (mounted) setState(() {});
    } catch (_) {
      if (mounted && widget.feed.current) showError(context, context.l10n.comMissionUpdateError);
    }
  }

  Widget _panel(BuildContext context) {
    final s = context.l10n;
    final refresh = widget.feed.refresh;
    return Material(
      color: panelColor,
      child: SafeArea(
        bottom: false,
        child: LayoutBuilder(
          builder: (context, space) {
            final wide = space.maxWidth >= 940;
            final inset = wide ? (space.maxWidth * .04).clamp(28.0, 76.0) : 14.0;
            return Column(
              children: [
                Padding(
                  padding: EdgeInsets.fromLTRB(inset, wide ? 20 : 6, inset, wide ? 12 : 6),
                  child: Row(
                    children: [
                      Icon(Icons.military_tech_outlined, color: accent),
                      const SizedBox(width: 10),
                      Expanded(child: Text(s.comMissions, style: _ComViewState._heading)),
                      IconButton(
                        tooltip: MaterialLocalizations.of(context).refreshIndicatorSemanticLabel,
                        icon: const Icon(Icons.refresh),
                        onPressed: busy ? null : refresh,
                      ),
                      IconButton(tooltip: s.close, icon: const Icon(Icons.close_rounded), onPressed: widget.close),
                    ],
                  ),
                ),
                Expanded(
                  child: Builder(
                    builder: (context) {
                      final data = widget.feed.data;
                      if (widget.feed.failed) {
                        return Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(s.comMissionError),
                              TextButton(onPressed: refresh, child: Text(s.retry)),
                            ],
                          ),
                        );
                      }
                      if (data == null) {
                        return const Center(child: CircularProgressIndicator());
                      }
                      final collection = SliverToBoxAdapter(
                        child: ValueListenableBuilder(
                          valueListenable: selected,
                          builder: (_, id, _) =>
                              _collection(data, data.card(id) ?? data.featured),
                        ),
                      );
                      final objectives = _objectives(data);
                      final pad = math.max(inset, (space.maxWidth - (wide ? 1480 : 680)) / 2);
                      return CustomScrollView(
                        primary: false,
                        slivers: [
                          SliverPadding(
                            padding: EdgeInsets.fromLTRB(pad, wide ? 16 : 4, pad, 36 + MediaQuery.paddingOf(context).bottom),
                            sliver: wide
                                ? SliverCrossAxisGroup(
                                    slivers: [
                                      SliverCrossAxisExpanded(flex: 11, sliver: collection),
                                      const SliverConstrainedCrossAxis(maxExtent: 28, sliver: SliverToBoxAdapter()),
                                      SliverCrossAxisExpanded(flex: 10, sliver: objectives),
                                    ],
                                  )
                                : SliverMainAxisGroup(
                                    slivers: [
                                      collection,
                                      const SliverToBoxAdapter(child: SizedBox(height: 24)),
                                      objectives,
                                    ],
                                  ),
                          ),
                        ],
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

  static const _label = TextStyle(color: mutedText, fontSize: 13, fontWeight: FontWeight.w500);
  static const _section = TextStyle(fontWeight: FontWeight.w800, fontSize: 18);
  BoxDecoration get _box => BoxDecoration(
    color: surfaceColor,
    border: Border.all(color: lineColor),
    borderRadius: BorderRadius.circular(18),
  );

  Widget _bar(double value, {double height = 5}) => TweenAnimationBuilder<double>(
    // Show the real values on first paint. Only animate changes to progress.
    tween: Tween(end: value.clamp(0, 1).toDouble()),
    duration: Motion.time(context, 480),
    curve: Motion.resize,
    builder: (_, progress, _) => LinearProgressIndicator(
      color: accent,
      backgroundColor: lineColor,
      minHeight: height,
      value: progress,
      borderRadius: BorderRadius.circular(8),
    ),
  );

  static Widget _previewTransition(Widget child, Animation<double> animation) => FadeTransition(
    opacity: animation,
    child: AnimateAfterTransition(animation: animation, child: child),
  );

  Widget _collection(ComMissions data, ComReward current) {
    final s = context.l10n;
    final next = data.next;
    final previous = data.level == 0 ? 0 : data.rewards[data.level - 1].xp;
    final locked = !current.claimed && !data.reached(current);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          decoration: _box,
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      s.copsLevel('${data.level}'),
                      style: const TextStyle(fontSize: 25, fontWeight: FontWeight.w800),
                    ),
                  ),
                  TweenAnimationBuilder(
                    tween: IntTween(end: data.xp),
                    duration: Motion.time(context, 480),
                    curve: Motion.enter,
                    builder: (_, xp, _) => Text(
                      s.comMissionXp(xp),
                      style: TextStyle(color: accent, fontSize: 17, fontWeight: FontWeight.w800),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              _bar(next == null ? 1 : (data.xp - previous) / (next.xp - previous), height: 8),
              const SizedBox(height: 9),
              Text(next == null ? s.comFinishTrack : s.comNextXp(next.xp - data.xp, next.level), style: _label),
            ],
          ),
        ),
        const SizedBox(height: 24),
        Text(s.comCollection, style: _section),
        const SizedBox(height: 12),
        Container(
          decoration: _box,
          clipBehavior: Clip.antiAlias,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 24, 20, 8),
                child: AnimatedSwitcher(
                  duration: Motion.time(context, 240),
                  transitionBuilder: _previewTransition,
                  switchInCurve: Motion.resize,
                  switchOutCurve: Motion.resize,
                  child: CardOnMyProfile(
                    cardStyleOf(current.id),
                    subtitle: current.title ?? s.copsLevel(current.level.toString()),
                    keepScene: widget.feed.state.profileCards.myComLook?.keepBannerEffect,
                    key: ValueKey(current.id),
                  ),
                ),
              ),
              if (widget.feed.state.profileCards.myComLook case final look?)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: ComBannerChoice(look, _coverBanner),
                ),
              Padding(
                padding: const EdgeInsets.all(16),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(_name(current), style: _section),
                          const SizedBox(height: 4),
                          Text(
                            locked
                                ? current.top != null
                                      ? s.comTopUnlock(current.elo!, current.top!)
                                      : current.elo != null
                                      ? s.comRankUnlock(current.elo!, current.title!)
                                      : s.comUnlockStyle(current.level, current.xp)
                                : current.equipped && current.claimed
                                ? s.comWearing
                                : current.claimed
                                ? s.comStyleOwned
                                : s.comStyleAvailable,
                            style: _label,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    if (locked)
                      const Icon(Icons.lock_outline_rounded, color: mutedText)
                    else if (current.equipped && current.claimed)
                      Icon(Icons.check_circle_rounded, color: accent)
                    else
                      FilledButton(
                        onPressed: busy ? null : () => _act(current),
                        child: Text(current.claimed ? s.comEquipStyle : s.comClaimStyle),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        for (int start = 0; start < data.rewards.length; start += 5)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Row(
              children: [
                for (int i = start; i < start + 5; i++) ...[
                  if (i > start) const SizedBox(width: 6),
                  Expanded(
                    child: i < data.rewards.length
                        ? _tile(data.rewards[i], current == data.rewards[i], data.reached(data.rewards[i]))
                        : const SizedBox.shrink(),
                  ),
                ],
              ],
            ),
          ),
        if (data.ranks.isNotEmpty) ...[
          const SizedBox(height: 18),
          Row(
            children: [
              Expanded(child: Text(s.comEloRanks, style: _section)),
              if (data.peak > 0) Text(s.comBestElo(data.peak), style: _label),
            ],
          ),
          const SizedBox(height: 12),
          Container(
            decoration: _box,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
            child: Column(
              children: [
                for (final rank in data.ranks) ...[
                  if (rank != data.ranks.first) const Divider(height: 1),
                  _rank(data, rank, current == rank),
                ],
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _rank(ComMissions data, ComReward rank, bool active) {
    final reached = data.peak > 0 && data.reached(rank);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 9),
      child: Row(
        children: [
          Opacity(opacity: reached ? 1 : .55, child: ComEmblem(rank.title!, size: 40)),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(rank.title!, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
                const SizedBox(height: 2),
                Text(
                  rank.top != null ? context.l10n.comTopFrom(rank.elo!, rank.top!) : context.l10n.comEloFrom(rank.elo!),
                  style: _label.copyWith(color: reached ? accent : null),
                ),
              ],
            ),
          ),
          if (rank.id.isNotEmpty) SizedBox(width: 74, child: _tile(rank, active, reached)),
        ],
      ),
    );
  }

  Widget _tile(ComReward reward, bool active, bool unlocked) {
    final s = context.l10n;
    final label = s.comStyleView(_name(reward));
    final status = reward.equipped
        ? Icons.check_circle_rounded
        : reward.claimed
        ? Icons.check_rounded
        : unlocked
        ? Icons.redeem_rounded
        : Icons.lock_outline_rounded;
    return Tooltip(
      message: label,
      child: Semantics(
        selected: active,
        button: true,
        child: Material(
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
            side: BorderSide(color: active ? accent : lineColor, width: active ? 2 : 1),
          ),
          child: InkWell(
            onTap: widget.feed.writing || active ? null : () => selected.value = reward.id,
            child: AspectRatio(
              aspectRatio: 1.24,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  RepaintBoundary(
                    child: CustomPaint(painter: ComCardThumbnail(cardStyleOf(reward.id)), isComplex: true),
                  ),
                  if (!active && !unlocked) const ColoredBox(color: Colors.black26),
                  Align(
                    alignment: Alignment.bottomRight,
                    child: Padding(
                      padding: const EdgeInsets.all(4),
                      child: DecoratedBox(
                        decoration: const BoxDecoration(color: Colors.black87, shape: BoxShape.circle),
                        child: Padding(
                          padding: const EdgeInsets.all(4),
                          child: Icon(status, size: 14, color: unlocked && !reward.claimed ? accent : Colors.white),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _objectives(ComMissions data) {
    final s = context.l10n;
    final left = data.nextDaily.difference(DateTime.now());
    final minutes = math.max(1, left.inMinutes);
    return SliverMainAxisGroup(
      slivers: [
        if (data.daily.isNotEmpty) ...[
          _missionList(s.comDaily, s.comDailyReset(minutes ~/ 60, minutes % 60), data.daily),
          const SliverToBoxAdapter(child: SizedBox(height: 16)),
        ],
        _missionList(s.comMilestones, s.comMissionsHelp(data.xpPerTier), data.missions),
      ],
    );
  }

  Widget _missionList(String title, String help, List<ComMission> missions) => DecoratedSliver(
    decoration: _box,
    sliver: SliverPadding(
      padding: const EdgeInsets.symmetric(horizontal: 17, vertical: 7),
      sliver: SliverList.builder(
        itemCount: missions.length + 1,
        itemBuilder: (_, i) => i == 0
            ? Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: _section),
                    const SizedBox(height: 4),
                    Text(help, style: _label),
                  ],
                ),
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [const Divider(height: 1), _mission(missions[i - 1])],
              ),
      ),
    ),
  );

  Widget _mission(ComMission m) {
    final s = context.l10n;
    final (label, icon) = switch (m.id) {
      'games' => (s.comMissionGames, Icons.sports_esports_outlined),
      'wins' => (s.comMissionWins, Icons.emoji_events_outlined),
      'streak' => (s.comMissionStreak, Icons.local_fire_department_outlined),
      'best' => (s.comMissionBest, Icons.gps_fixed_rounded),
      'kills' => (s.comMissionKills, Icons.center_focus_strong_rounded),
      'assists' => (s.comMissionAssists, Icons.handshake_outlined),
      'damage' => (s.comMissionDamage, Icons.bolt_rounded),
      'elo' => (s.comMissionElo, Icons.trending_up_rounded),
      'modes' => (s.comMissionModes, Icons.layers_outlined),
      _ => (m.id, Icons.star_outline),
    };
    final ready = m.claimable > 0, paid = m.done && !ready;
    // The daily missions keep yesterday's until its XP is claimed.
    final old = m.day != null && m.day != DateTime.now().millisecondsSinceEpoch ~/ Duration.millisecondsPerDay;
    final row = Padding(
      padding: const EdgeInsets.symmetric(vertical: 13),
      child: Row(
        children: [
          Icon(icon, size: 22, color: m.done || ready ? accent : mutedText),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text.rich(
                      TextSpan(
                        text: label,
                        style: const TextStyle(fontWeight: FontWeight.w700),
                        children: [if (old) TextSpan(text: '  ${s.comYesterday}', style: _label)],
                      ),
                    ),
                    if (ready)
                      FilledButton(
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(0, 34),
                          padding: const EdgeInsets.symmetric(horizontal: 14),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        // Stays lit while another claim is on its way: greying every button at once would flicker.
                        onPressed: () => _claimXp(m),
                        child: Text(s.comClaimXp(m.claimable)),
                      )
                    else
                      Text.rich(
                        TextSpan(
                          text: s.comProgressCount(m.value, m.target),
                          style: _label.copyWith(color: paid ? accent : mutedText),
                          children: [
                            if (paid)
                              WidgetSpan(
                                alignment: PlaceholderAlignment.middle,
                                child: Padding(
                                  padding: const EdgeInsets.only(left: 8),
                                  child: Icon(Icons.check_circle_rounded, size: 16, color: accent),
                                ),
                              )
                            else
                              TextSpan(
                                text: '   ${s.comXpReward(m.xp)}',
                                style: TextStyle(color: accent, fontWeight: FontWeight.w800),
                              ),
                          ],
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    Expanded(child: _bar(ready ? 1 : m.value / m.target)),
                    if (m.targets.length > 1) ...[
                      const SizedBox(width: 10),
                      Tooltip(
                        message: s.comMissionLevel(m.completed, m.targets.length),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            for (int i = 0; i < m.targets.length; i++)
                              Icon(
                                i < m.completed ? Icons.diamond_rounded : Icons.diamond_outlined,
                                color: i < m.completed ? accent : mutedText,
                                size: 14,
                              ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
    final claimed = _justClaimed;
    if (claimed == null || claimed.id != m.id || claimed.day != m.day) return row;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        row,
        Positioned(right: 4, top: 6, child: _XpBurst(claimed.claimable, key: ValueKey(_claims))),
      ],
    );
  }
}

/// "+100 XP" popping out of a claimed mission and floating away.
class _XpBurst extends StatelessWidget {
  const _XpBurst(this.xp, {super.key});
  final int xp;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: ExcludeSemantics(
      child: TweenAnimationBuilder(
        tween: Tween(begin: 0.0, end: 1.0),
        duration: Motion.time(context, 1000),
        builder: (_, t, child) => t == 1
            ? const SizedBox.shrink()
            : Opacity(
                opacity: t < .55 ? 1 : (1 - t) / .45,
                child: Transform.translate(
                  offset: Offset(0, -34 * Motion.enter.transform(t)),
                  child: Transform.scale(
                    scale: .6 + .6 * Curves.easeOutBack.transform(math.min(1, t * 3.2)),
                    child: child,
                  ),
                ),
              ),
        child: Text(
          context.l10n.comXpReward(xp),
          style: TextStyle(
            color: accent,
            fontSize: 17,
            fontWeight: FontWeight.w900,
            shadows: const [Shadow(color: Colors.black87, blurRadius: 10)],
          ),
        ),
      ),
    ),
  );
}
