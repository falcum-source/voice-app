part of 'com_view.dart';

class _ComMissions extends StatefulWidget {
  const _ComMissions(this.state, this.groupId, this.data, this.close);
  final AppState state;
  final String groupId;
  final ComState? data;
  final VoidCallback close;

  @override
  State<_ComMissions> createState() => _ComMissionsState();
}

class _ComMissionsState extends State<_ComMissions> {
  late Future<ComMissions> load = _fetch();
  String? selected;
  bool busy = false, reloadPending = false;
  Future<ComMissions> _fetch() => widget.state.api.comMissions(widget.groupId);

  @override
  void didUpdateWidget(_ComMissions oldWidget) {
    super.didUpdateWidget(oldWidget);
    if ((oldWidget.data?.match != null && widget.data?.match == null) ||
        _ratingsChanged(oldWidget.data?.queues, widget.data?.queues)) {
      if (busy) {
        reloadPending = true;
      } else {
        load = _fetch();
      }
    }
  }

  String _name(ComReward reward) => cardStyleOf(reward.id).name;

  Future<void> _act(ComReward reward) async {
    if (busy) return;
    final s = context.l10n;
    final state = widget.state;
    final api = state.api;
    final session = api.token;
    setState(() {
      busy = true;
      selected = reward.id;
    });
    try {
      final updated = await api.comMissions(widget.groupId, {
        'action': reward.claimed ? 'equip' : 'claim',
        'reward': reward.id,
      });
      if (state.api.token != session) return;
      if (updated.profile case final profile?) {
        state.profileCards.myLook = ProfileLook.fromJson(profile);
      }
      if (!reward.claimed) unawaited(state.loadShop());
      if (mounted) load = Future.value(updated);
    } catch (_) {
      if (mounted) showError(context, s.comMissionUpdateError);
    } finally {
      if (mounted) {
        setState(() {
          busy = false;
          if (reloadPending) load = _fetch();
          reloadPending = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.l10n;
    void refresh() => setState(() => load = _fetch());
    return Material(
      color: panelColor,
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
                child: FutureBuilder<ComMissions>(
                  future: load,
                  builder: (context, snap) {
                    final data = snap.data;
                    if (snap.hasError) {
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
                    final current = data.rewards.where((r) => r.id == selected).firstOrNull ?? data.featured;
                    final collection = _collection(data, current);
                    final objectives = _objectives(data);
                    return SingleChildScrollView(
                      primary: false,
                      padding: EdgeInsets.fromLTRB(inset, wide ? 16 : 4, inset, 36),
                      child: Center(
                        child: ConstrainedBox(
                          constraints: BoxConstraints(maxWidth: wide ? 1480 : 680),
                          child: wide
                              ? Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Expanded(flex: 11, child: collection),
                                    const SizedBox(width: 28),
                                    Expanded(flex: 10, child: objectives),
                                  ],
                                )
                              : Column(
                                  crossAxisAlignment: CrossAxisAlignment.stretch,
                                  children: [collection, const SizedBox(height: 24), objectives],
                                ),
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
    tween: Tween(begin: 0, end: value.clamp(0, 1).toDouble()),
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

  Widget _collection(ComMissions data, ComReward current) {
    final s = context.l10n;
    final next = data.next;
    final previous = data.level == 0 ? 0 : data.rewards[data.level - 1].xp;
    final locked = !current.claimed && data.xp < current.xp;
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
                  Text(
                    s.comMissionXp(data.xp),
                    style: TextStyle(color: accent, fontSize: 17, fontWeight: FontWeight.w800),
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
                  switchInCurve: Motion.resize,
                  switchOutCurve: Motion.resize,
                  child: CardOnMyProfile(
                    cardStyleOf(current.id),
                    subtitle: s.copsLevel(current.level.toString()),
                    key: ValueKey(current.id),
                  ),
                ),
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
                                ? s.comUnlockStyle(current.level, current.xp)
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
        Row(
          children: [
            for (final reward in data.rewards) ...[
              if (reward != data.rewards.first) const SizedBox(width: 6),
              Expanded(child: _tile(reward, current == reward, data.xp >= reward.xp)),
            ],
          ],
        ),
      ],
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
            onTap: busy ? null : () => setState(() => selected = reward.id),
            child: AspectRatio(
              aspectRatio: 1.24,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  StyledCard(
                    style: cardStyleOf(reward.id),
                    banner: panelColor,
                    radius: 8,
                    blur: false,
                    child: const CardEffectOver(keepScene: true, child: SizedBox.expand()),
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
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      decoration: _box,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Text(s.comMissionsHelp(data.xpPerTier), style: _label),
          ),
          for (final m in data.missions) ...[const Divider(height: 1), _mission(m)],
        ],
      ),
    );
  }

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
      'maps' => (s.comMissionMaps, Icons.map_outlined),
      'modes' => (s.comMissionModes, Icons.layers_outlined),
      _ => (m.id, Icons.star_outline),
    };
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 13),
      child: Row(
        children: [
          Icon(icon, size: 22, color: m.done ? accent : mutedText),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    Text(label, style: const TextStyle(fontWeight: FontWeight.w700)),
                    Text(
                      s.comProgressCount(m.value, m.target),
                      style: _label.copyWith(color: m.done ? accent : mutedText),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    Expanded(child: _bar(m.value / m.target)),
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
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
