part of 'com_view.dart';

/// What staff time people out for, and what players report them for. Except for the last, the server has preset times.
const _offences = ['teamkill', 'griefing', 'afk', 'toxicity', 'cheating', 'abuse', 'other'];

/// For everything else staff do.
const _reasons = [..._offences, 'correction'];

String _reason(AppLocalizations s, String reason) => switch (reason) {
  'teamkill' => s.comTeamkill,
  'afk' => s.comAfk,
  'toxicity' => s.comToxicity,
  'griefing' => s.comGriefing,
  'cheating' => s.comCheating,
  'abuse' => s.comAbuse,
  'correction' => s.comCorrection,
  'accept' => s.comNotAccepted, // set by the server, never picked by staff
  'left' => s.comLeftReason, // this one too
  _ => s.comOtherReason,
};

/// How long [minutes] are: "30 min", "2 h", "1 d 12 h".
String _span(AppLocalizations s, int minutes) => [
  if (minutes >= 1440) s.comForDays('${minutes ~/ 1440}'),
  if (minutes ~/ 60 % 24 > 0) s.comForHours('${minutes ~/ 60 % 24}'),
  if (minutes % 60 > 0) s.comForMinutes('${minutes % 60}'),
].join(' ');

/// [role]: the COM role a 'revoke' takes away.
String _adminLabel(AppLocalizations s, String key, {Object? role}) => switch (key) {
  'timeout' => s.comRestrict,
  'lift' => s.comLift,
  'ban' => s.comBan,
  'elo' => s.comSetElo,
  'revert' => s.comUndoGame,
  'grant' => s.comGrant,
  'staff' => s.comGrantStaff,
  'revoke' => role == 'staff' ? s.comRemoveStaff : s.comRemoveAdmin,
  _ => s.comInvalid,
};

class _ComAdmin extends StatefulWidget {
  const _ComAdmin(
    this.state,
    this.groupId,
    this.close, {
    this.reported,
    this.offence,
    required this.staff,
    required this.paused,
    required this.setMatchmaking,
  });
  final User? reported;

  /// What [reported] was reported for.
  final String? offence;

  /// COM staff, not an admin: only queue timeouts.
  final bool staff;
  final bool paused;
  final ValueChanged<bool>? setMatchmaking;
  final AppState state;
  final String groupId;
  final VoidCallback close;
  @override
  State<_ComAdmin> createState() => _ComAdminState();
}

class _ComAdminState extends State<_ComAdmin> {
  @override
  void initState() {
    super.initState();
    final user = widget.reported;
    if (user != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _inspect(user);
      });
    }
  }

  User? target;
  String search = '', action = 'timeout', reason = 'toxicity';
  int mode = 5;
  final minutes = TextEditingController(text: '15'), elo = TextEditingController();
  // A time of their own instead of the preset one.
  bool busy = false, reverse = false, custom = false;
  String? matchId;
  Map<String, dynamic>? data, preview;
  final games = <Map<String, dynamic>>[];
  final removed = <String>{};
  bool get owner => widget.state.group?.isOwner == true;
  bool get roleChange => const ['grant', 'staff', 'revoke'].contains(action);

  /// What the role being given or taken can do.
  String _roleInfo(AppLocalizations s) =>
      action == 'staff' || action == 'revoke' && data?['role'] == 'staff' ? s.comStaffInfo : s.comAdminInfo;
  int? get duration => int.tryParse(minutes.text);

  /// How often [target] was timed out for what, and the preset times for it.
  Map<String, dynamic>? _record(String reason) =>
      (data?['offences'] as List? ?? const []).cast<Map<String, dynamic>>().where((o) => o['reason'] == reason).firstOrNull;
  bool get preset => !custom && _record(reason) != null;
  int? get rating => int.tryParse(elo.text);
  bool get valid => switch (action) {
    'timeout' => preset || duration != null && duration! >= 1 && duration! <= 43200,
    'elo' => rating != null && rating! >= 0 && rating! <= 10000,
    'revert' => matchId != null,
    _ => true,
  };
  @override
  void dispose() {
    minutes.dispose();
    elo.dispose();
    super.dispose();
  }

  Future<void> _send(Map<String, dynamic> request, void Function(Map<String, dynamic>) done) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      final result = await widget.state.api.comAdmin(widget.groupId, request);
      if (mounted) setState(() => done(result));
    } catch (error) {
      if (!mounted) return;
      final s = context.l10n;
      final status = error is ApiException ? error.status : 0;
      if (status == 403 || status == 404) {
        target = null;
        data = null;
      }
      preview = null;
      showError(context, switch (status) {
        400 => s.comInvalid,
        403 => s.comForbidden,
        404 => s.comNoMember,
        409 => s.comStale,
        _ => s.connectionError,
      });
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  void _choose(String key) {
    action = key;
    reverse = custom = false;
    matchId = null;
    reason = key == 'timeout' || key == 'ban' ? 'toxicity' : 'correction';
  }

  void _inspect(User user, {bool more = false}) {
    if (!more) {
      games.clear();
      data = null;
      preview = null;
      mode = 5;
      minutes.text = '15';
      elo.clear();
      _choose(user.id == widget.state.user?.id ? 'elo' : 'timeout');
      if (action == 'timeout' && user.id == widget.reported?.id) reason = widget.offence ?? reason;
    }
    _send({'action': 'inspect', 'target': user.id, 'offset': games.length}, (result) {
      target = user;
      data = result;
      games.addAll((result['games'] as List).cast<Map<String, dynamic>>());
    });
  }

  void _submit() {
    final user = target!;
    final version = preview?['version'];
    _send(
      {
        'action': action,
        'target': user.id,
        if (!roleChange) 'reason': reason,
        if (action == 'timeout' && !preset) 'minutes': duration,
        if (action == 'elo') ...{'size': mode, 'rating': rating},
        if (action == 'ban') 'reverse': reverse,
        if (action == 'revert') 'matchId': matchId,
        'confirm': ?version,
      },
      (result) {
        if (result['applied'] != true) {
          preview = result;
          return;
        }
        if (action == 'ban') removed.add(user.id);
        widget.state.profileCards.invalidate();
        target = null;
        preview = null;
        search = '';
        data = null;
        showMessage(context, context.l10n.comApplied);
      },
    );
  }

  String _date(int time) {
    final local = MaterialLocalizations.of(context);
    final d = DateTime.fromMillisecondsSinceEpoch(time);
    return '${local.formatShortDate(d)} · ${local.formatTimeOfDay(TimeOfDay.fromDateTime(d))}';
  }

  @override
  Widget build(BuildContext context) {
    final s = context.l10n;
    final user = target;
    final review = preview;
    return Material(
      color: panelColor,
      child: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 810),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      if (user == null)
                        Icon(Icons.admin_panel_settings_outlined, color: accent)
                      else
                        IconButton(
                          tooltip: s.back,
                          onPressed: busy
                              ? null
                              : () => setState(() {
                                  if (preview != null) {
                                    preview = null;
                                  } else {
                                    target = null;
                                    search = '';
                                  }
                                }),
                          icon: const Icon(Icons.arrow_back_rounded),
                        ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          review != null
                              ? s.comReview
                              : widget.staff
                              ? s.comStaff
                              : s.comAdmin,
                          style: _ComViewState._heading,
                        ),
                      ),
                      IconButton(tooltip: s.close, onPressed: widget.close, icon: const Icon(Icons.close_rounded)),
                    ],
                  ),
                  if (busy) const LinearProgressIndicator() else const SizedBox(height: 4),
                  const SizedBox(height: 10),
                  if (user == null)
                    Expanded(child: _members(s))
                  else ...[
                    Row(
                      children: [
                        InkWell(onTap: () => openComProfile(context, user), child: Avatar(user.username, size: 40)),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(user.username, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 17)),
                        ),
                        if (data?['admin'] == true)
                          Icon(Icons.shield_outlined, color: accent, semanticLabel: s.comAdmin)
                        else if (data?['role'] == 'staff')
                          Tooltip(
                            message: s.comStaff,
                            child: Icon(Icons.support_agent_rounded, color: accent, semanticLabel: s.comStaff),
                          ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Expanded(
                      child: IgnorePointer(ignoring: busy, child: review == null ? _form(s, user) : _review(s, review)),
                    ),
                    const Divider(height: 18),
                    FilledButton.icon(
                      style: review != null && action == 'ban'
                          ? FilledButton.styleFrom(backgroundColor: danger, foregroundColor: Colors.white)
                          : null,
                      onPressed: busy || !valid ? null : _submit,
                      icon: Icon(review == null ? Icons.arrow_forward_rounded : Icons.check_rounded),
                      label: Text(review == null ? s.comReview : s.comConfirm),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _members(AppLocalizations s) {
    final group = widget.state.group!;
    final people = group.members
        .where(
          (u) =>
              !removed.contains(u.id) &&
              (owner || u.id != group.ownerId && u.id != widget.state.user?.id) &&
              (search.isEmpty || u.username.toLowerCase().contains(search) || u.name.toLowerCase().contains(search)),
        )
        .toList();
    // Let the owner controls scroll with the members when a keyboard
    // leaves very little height for the list.
    return CustomScrollView(
      primary: false,
      slivers: [
        SliverToBoxAdapter(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (owner) ...[
                SwitchListTile(
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                    side: BorderSide(color: lineColor),
                  ),
                  tileColor: surfaceColor,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                  title: Text(
                    widget.paused ? s.comPaused : s.comMatchmakingToggle,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  subtitle: Text(widget.paused ? s.comResumeHint : s.comPauseHint, style: _ComViewState._hint),
                  value: !widget.paused,
                  onChanged: busy ? null : widget.setMatchmaking,
                ),
                const SizedBox(height: 16),
                Text(s.comAdminInfo, style: _ComViewState._hint),
                const SizedBox(height: 6),
                Text(s.comStaffInfo, style: _ComViewState._hint),
                const SizedBox(height: 16),
              ],
              TextField(
                decoration: InputDecoration(hintText: s.comSearch, prefixIcon: const Icon(Icons.search)),
                onChanged: (v) => setState(() => search = v.toLowerCase().trim()),
              ),
              const SizedBox(height: 12),
              if (people.isEmpty) Text(s.comNone, style: _ComViewState._hint),
            ],
          ),
        ),
        SliverList.builder(
          itemCount: people.length,
          itemBuilder: (_, i) {
            final p = people[i];
            return ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 6),
              leading: InkWell(onTap: () => openComProfile(context, p), child: Avatar(p.username, size: 34)),
              title: Text(p.username, overflow: TextOverflow.ellipsis),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: busy ? null : () => _inspect(p),
            );
          },
        ),
      ],
    );
  }

  Widget _number(TextEditingController controller, String label) => TextField(
    controller: controller,
    keyboardType: TextInputType.number,
    inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(5)],
    decoration: InputDecoration(labelText: label),
    onChanged: (_) => setState(() {}),
  );

  Widget _form(AppLocalizations s, User user) {
    final info = data!;
    final queues = ComRank.list(info['queues']);
    final self = user.id == widget.state.user?.id;
    final until = info['until'] as int?;
    return ListView(
      key: const ValueKey('form'),
      primary: false,
      children: [
        Wrap(
          spacing: 16,
          runSpacing: 8,
          children: [
            for (final q in queues)
              Text(
                '${q.mode}  ·  ${s.comEloValue('${q.rating}')}',
                style: TextStyle(color: accent, fontWeight: FontWeight.w700),
              ),
          ],
        ),
        if (until != null) ...[
          const SizedBox(height: 10),
          Text('${s.comUntil(_date(until))} · ${_reason(s, info['reason'])}', style: const TextStyle(color: danger)),
        ],
        const Divider(height: 32),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            for (final key in [
              if (!self) ...['timeout', if (until != null) 'lift', if (!widget.staff) 'ban'],
              if (!widget.staff) ...['elo', 'revert'],
              if (!self && owner) ...[
                if (info['role'] != 'staff') 'staff',
                if (info['admin'] != true) 'grant',
                if (info['admin'] == true || info['role'] == 'staff') 'revoke',
              ],
            ])
              ChoiceChip(
                label: Text(_adminLabel(s, key, role: info['role'])),
                selected: key == action,
                onSelected: (_) => setState(() => _choose(key)),
              ),
          ],
        ),
        const SizedBox(height: 22),
        if (action == 'elo') ...[
          Wrap(
            spacing: 8,
            children: [
              for (final q in queues)
                ChoiceChip(
                  label: Text(q.mode),
                  selected: q.size == mode,
                  onSelected: (_) => setState(() {
                    mode = q.size;
                    elo.clear();
                  }),
                ),
            ],
          ),
          const SizedBox(height: 12),
          _number(elo, s.comNewElo),
        ],
        if (roleChange)
          Text(_roleInfo(s), style: _ComViewState._hint)
        else ...[
          if (action == 'ban') Text(s.comBanHint, style: _ComViewState._hint),
          // Only staff's own timeouts are offences.
          if (action == 'lift' && _reasons.contains(info['reason'])) Text(s.comLiftHint, style: _ComViewState._hint),
          const SizedBox(height: 14),
          Text(s.comReason, style: const TextStyle(fontWeight: FontWeight.bold)),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              for (final r in action == 'timeout' ? _offences : _reasons)
                ChoiceChip(
                  label: Text(
                    [
                      _reason(s, r),
                      if (action == 'timeout' && (_record(r)?['count'] ?? 0) > 0) '×${_record(r)!['count']}',
                    ].join(' '),
                  ),
                  selected: reason == r,
                  onSelected: (_) => setState(() {
                    if (reason == r) return;
                    reason = r;
                    reverse = r == 'cheating';
                  }),
                ),
            ],
          ),
        ],
        if (action == 'timeout') ..._time(s),
        if (action == 'ban')
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(s.comReverseAll),
            subtitle: Text(s.comReverseHint, style: _ComViewState._hint),
            value: reverse,
            onChanged: (value) => setState(() => reverse = value),
          ),
        if (action == 'revert') ...[
          const SizedBox(height: 20),
          Text(s.comReverseHint, style: _ComViewState._hint),
          if (games.isEmpty) Padding(padding: const EdgeInsets.only(top: 12), child: Text(s.comNoRated)),
          for (final g in games)
            ListTile(
              contentPadding: EdgeInsets.zero,
              selected: matchId == g['id'],
              title: Text(
                [
                  '${g['size']}v${g['size']}',
                  if (g['map'] != null) g['map'],
                  g['outcome'] == 'win' ? s.comVictory : s.comDefeat,
                  if ((g['scores'] as List?)?.isNotEmpty == true) g['scores'].join(' – '),
                ].join(' · '),
              ),
              subtitle: Text('${_date(g['ended'])} · ${(g['id'] as String).split('-').first}'),
              trailing: Icon(matchId == g['id'] ? Icons.check_circle : Icons.circle_outlined),
              onTap: () => setState(() => matchId = g['id']),
            ),
          if (info['more'] == true) TextButton(onPressed: () => _inspect(user, more: true), child: Text(s.more)),
        ],
        const SizedBox(height: 18),
      ],
    );
  }

  /// The preset time for [reason], longer each time they did it, or one of your own.
  List<Widget> _time(AppLocalizations s) {
    final record = _record(reason);
    final steps = (record?['steps'] as List? ?? const []).cast<int>();
    final count = record?['count'] as int? ?? 0;
    return [
      const SizedBox(height: 20),
      if (record != null) ...[
        if (preset)
          Text(
            '${_span(s, steps[math.min(count, steps.length - 1)])} · ${s.comOffence(count + 1)}',
            style: TextStyle(color: accent, fontSize: 17, fontWeight: FontWeight.w800),
          ),
        const SizedBox(height: 4),
        Text(s.comPresetHint(steps.map((m) => _span(s, m)).join(' → ')), style: _ComViewState._hint),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(s.comCustomTime),
          value: custom,
          onChanged: (value) => setState(() => custom = value),
        ),
      ],
      if (!preset) _number(minutes, s.comMinutes),
    ];
  }

  Widget _review(AppLocalizations s, Map<String, dynamic> review) {
    final changes = review['changes'] as List;
    final given = review['minutes'] as int?, until = data?['until'] as int?;
    return ListView.builder(
      key: const ValueKey('review'),
      primary: false,
      itemCount: changes.length + 1,
      itemBuilder: (_, i) {
        if (i == 0) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                [
                  _adminLabel(s, action, role: data?['role']),
                  if (given != null) _span(s, given),
                  if (!roleChange) _reason(s, reason),
                  if (review['offence'] != null) s.comOffence(review['offence'] as int),
                ].join(' · '),
                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 17),
              ),
              const SizedBox(height: 10),
              if (roleChange) Text(_roleInfo(s), style: _ComViewState._hint),
              if (given != null && until != null && until > DateTime.now().millisecondsSinceEpoch + given * 60000)
                Text(s.comTimeoutStays, style: _ComViewState._hint),
              if (action == 'ban') Text(s.comBanHint, style: _ComViewState._hint),
              if (action == 'ban' || action == 'revert') ...[
                const SizedBox(height: 14),
                Text(
                  s.comReviewCount('${review['games']}'),
                  style: TextStyle(color: accent, fontWeight: FontWeight.bold),
                ),
                if (action == 'revert') Text(matchId!, style: _ComViewState._hint),
              ],
              const Divider(height: 28),
            ],
          );
        }
        final c = changes[i - 1];
        final mode = "${c['size']}v${c['size']}";
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 9),
          child: Row(
            children: [
              Expanded(child: Text('${c['username']} · $mode')),
              const SizedBox(width: 8),
              Text(
                "${c['before']} → ${s.comEloValue('${c['after']}')}",
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
            ],
          ),
        );
      },
    );
  }
}
