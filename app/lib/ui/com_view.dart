import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../com.dart';
import '../l10n/language.dart';
import '../state.dart';
import '../visible_timer.dart';
import 'dialogs.dart';
import 'home_screen.dart' show showInvite;
import 'theme.dart';
import 'window_active.dart' show windowShown;

class ComView extends StatefulWidget {
  const ComView(this.state, this.groupId, {super.key});
  final AppState state;
  final String groupId;

  @override
  State<ComView> createState() => _ComViewState();
}

class _ComViewState extends State<ComView> {
  late final VisibleTimer timer;
  ComState? data;
  Object? error;
  String Function(AppLocalizations)? summary;
  bool busy = false, polling = false;
  int revision = 0;
  DateTime? deadline;
  AppState get state => widget.state;

  @override
  void initState() {
    super.initState();
    _refresh();
    timer = VisibleTimer(windowShown, const Duration(seconds: 4), _refresh, refreshOnResume: true);
  }

  @override
  void dispose() {
    timer.dispose();
    super.dispose();
  }

  // A slow poll must never replace a newer join, leave or match result.
  Future<void> _refresh() async {
    if (busy || polling) return;
    polling = true;
    final version = revision;
    try {
      final active = data?.queued != null || data?.party.isNotEmpty == true;
      final status = await state.api.matchmaking(widget.groupId, active ? {'action': 'pulse'} : null);
      if (mounted && version == revision) _apply(status);
    } catch (e) {
      if (mounted && version == revision) setState(() => error = e);
    } finally {
      polling = false;
    }
  }

  void _apply(ComState next) {
    final old = data;
    final ended = old?.match;
    if (old != null && ended != null && next.match == null) {
      final before = old.queues.firstWhere((q) => q.size == ended.size);
      final after = next.queues.firstWhere((q) => q.size == ended.size);
      final delta = after.rating - before.rating;
      summary = (strings) {
        if (delta == 0) return strings.comClosed;
        final result = delta > 0 ? '${strings.comVictory}  +' : '${strings.comDefeat}  ';
        return '${after.mode} · $result$delta · ${after.title}  ${after.rating}';
      };
      state.profileCards.invalidate();
    } else if (next.queued != null || next.match != null) {
      summary = null;
    } else if (old?.queued != null && !busy) {
      summary = (strings) => strings.comEnded;
    }
    deadline = next.secondsLeft == null ? null : DateTime.now().add(Duration(seconds: next.secondsLeft!));
    setState(() {
      data = next;
      error = null;
    });
  }

  // Match known API messages without altering protocol values or custom text.
  String _errorText(Object error) {
    if (error is! ApiException) return error.toString();
    final strings = context.l10n;
    if (error.connectionFailed) return strings.connectionError;
    return switch (error.message) {
      'COM is unavailable here.' => strings.comUnavailable,
      'You’re muted in this server.' => strings.comMuted,
      'Choose 5v5, 2v2 or 1v1.' => strings.comMode,
      'Leave your current queue or finish the match first.' => strings.comFinish,
      'Only your party leader can start a search.' => strings.comOnlyLeader,
      'Your party is too large for this queue.' => strings.comLarge,
      'A party member is unavailable.' => strings.comMember,
      'A match already started.' => strings.comStarted,
      'This match has ended.' => strings.comOver,
      'Only the captains can do that.' => strings.comCaptains,
      'Only the host can share the room once.' => strings.comOnlyHost,
      'Choose a match result.' => strings.comPick,
      'Leave the queue or finish the match before changing parties.' => strings.comBeforeChange,
      'Choose another player.' => strings.comOther,
      'That player isn’t available for a party.' => strings.comUnavailablePlayer,
      'A party holds up to five players.' => strings.comCapacity,
      'Cancel a pending invitation first.' => strings.comCancelPending,
      'That invitation has expired.' => strings.comExpired,
      _ => error.message,
    };
  }

  Future<void> _act(
    String action, {
    int? size,
    ComMatch? game,
    String? vote,
    String? lobby,
    String? password,
    String? other,
  }) async {
    if (!mounted || busy) return;
    revision++;
    setState(() => busy = true);
    try {
      final next = await state.api.matchmaking(widget.groupId, {
        'action': action,
        'other': ?other,
        'size': ?size,
        'matchId': ?game?.id,
        'vote': ?vote,
        'lobby': ?lobby,
        'password': ?password,
      });
      if (mounted) _apply(next);
    } catch (e) {
      if (mounted) showError(context, _errorText(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _voice(ComMatch game) async {
    if (state.askBeforeJoining && !await confirmJoinVoice(context, state, game.roomName)) return;
    if (!mounted || state.group?.id != widget.groupId || data?.match?.id != game.id) return;
    final room = VoiceRoom(game.roomId, game.roomName, [], const {}, null, 0, game.size);
    await state.joinVoice(room, keepChannel: true);
    if (mounted && state.voice.error != null) showError(context, state.voice.error!);
  }

  Future<void> _publish(ComMatch game) async {
    final name = TextEditingController(), pass = TextEditingController();
    final details = await showAppDialog<(String, String)>(
      context: context,
      builder: (context) => DisposeWith(
        [name, pass],
        child: AlertDialog(
          title: Text(context.l10n.comShare),
          scrollable: true,
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(context.l10n.comShareHint),
              const SizedBox(height: 16),
              TextField(
                controller: name,
                autofocus: true,
                maxLength: 40,
                textInputAction: TextInputAction.next,
                decoration: InputDecoration(labelText: context.l10n.comCode),
              ),
              TextField(
                controller: pass,
                maxLength: 32,
                autocorrect: false,
                decoration: InputDecoration(labelText: context.l10n.comPassword),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: Text(context.l10n.cancel)),
            ValueListenableBuilder(
              valueListenable: name,
              builder: (_, value, _) => FilledButton(
                onPressed: value.text.trim().isEmpty
                    ? null
                    : () => Navigator.pop(context, (value.text.trim(), pass.text.trim())),
                child: Text(context.l10n.comShareRoom),
              ),
            ),
          ],
        ),
      ),
    );
    if (details != null) await _act('lobby', game: game, lobby: details.$1, password: details.$2);
  }

  @override
  Widget build(BuildContext context) {
    final current = data;
    final group = state.group;
    final match = current?.match;
    final searching = current?.queues.where((q) => q.size == current.queued).firstOrNull;
    final total = current?.queues.fold(0, (n, q) => n + q.waiting) ?? 0;
    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Container(
                    width: 46,
                    height: 46,
                    decoration: BoxDecoration(color: accent, borderRadius: BorderRadius.circular(13)),
                    child: Icon(Icons.gps_fixed, color: accentInk, size: 30),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'COM',
                          style: TextStyle(
                            color: accent,
                            fontSize: 26,
                            height: 1.1,
                            letterSpacing: 1.5,
                            fontWeight: FontWeight.w900,
                            fontStyle: FontStyle.italic,
                          ),
                        ),
                        Text(context.l10n.comMatchmaking, style: const TextStyle(color: mutedText, fontSize: 13)),
                      ],
                    ),
                  ),
                  if (group != null)
                    IconButton.filledTonal(
                      tooltip: context.l10n.comInvite,
                      icon: const Icon(Icons.person_add_alt),
                      onPressed: () => showInvite(context, state, group),
                    ),
                ],
              ),
              const SizedBox(height: 22),
              if (error != null)
                Row(
                  children: [
                    Expanded(
                      child: Text(_errorText(error!), style: const TextStyle(color: danger)),
                    ),
                    TextButton(onPressed: _refresh, child: Text(context.l10n.retry)),
                  ],
                ),
              if (current == null && error == null) const Center(child: CircularProgressIndicator()),
              if (match != null)
                ..._game(match)
              else if (current != null) ...[
                if (summary != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 14),
                    child: Text(summary!(context.l10n), style: TextStyle(color: accent)),
                  ),
                if (searching != null) _searching(current, searching),
                if (group != null) ..._party(current, group),
                if (searching == null) ...[
                  const SizedBox(height: 6),
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(context.l10n.comFind, style: _heading),
                      Text(context.l10n.comQueued('$total'), style: _hint),
                    ],
                  ),
                  const SizedBox(height: 12),
                  LayoutBuilder(
                    builder: (_, space) {
                      final wide = space.maxWidth >= 605;
                      return Wrap(
                        spacing: 12,
                        runSpacing: 12,
                        children: [
                          for (final q in current.queues)
                            SizedBox(
                              width: wide ? (space.maxWidth - 24) / 3 : space.maxWidth,
                              child: _queue(q, current, wide),
                            ),
                        ],
                      );
                    },
                  ),
                  const SizedBox(height: 16),
                  Text(context.l10n.comElo, style: _hint),
                ] else
                  Text(context.l10n.comTotal('$total'), style: _hint),
              ],
            ],
          ),
        ),
      ),
    );
  }

  static const _heading = TextStyle(fontSize: 20, fontWeight: FontWeight.w700);
  static const _hint = TextStyle(color: mutedText, height: 1.4, fontSize: 13);

  Widget _panel(List<Widget> children, {Color? tone}) => Container(
    margin: const EdgeInsets.only(bottom: 12),
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: tone == null ? surfaceColor : Color.alphaBlend(tone.withValues(alpha: .06), surfaceColor),
      borderRadius: BorderRadius.circular(15),
      border: Border.all(color: tone?.withValues(alpha: .48) ?? lineColor),
    ),
    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
  );

  bool _leader(ComState current) => current.party.isEmpty || current.party.first.id == state.user?.id;

  Future<void> _invite(Group group, ComState current) async {
    final exclude = {
      state.user?.id,
      for (final p in [...current.party, ...current.pending]) p.id,
    };
    final candidates = group.members.where((p) => !exclude.contains(p.id) && !state.isBlocked(p.id)).toList();
    String filter = '';
    final other = await showAppDialog<String>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) {
          final found = candidates.where((p) => p.username.toLowerCase().contains(filter)).toList();
          return AlertDialog(
            title: Text(context.l10n.comInviteParty),
            insetPadding: const EdgeInsets.all(14),
            content: SizedBox(
              width: 350,
              height: 340,
              child: Column(
                children: [
                  TextField(
                    decoration: InputDecoration(hintText: context.l10n.comSearch, prefixIcon: const Icon(Icons.search)),
                    onChanged: (value) => update(() => filter = value.trim().toLowerCase()),
                  ),
                  const SizedBox(height: 8),
                  Expanded(
                    child: found.isEmpty
                        ? Center(child: Text(candidates.isEmpty ? context.l10n.comFirst : context.l10n.comNone))
                        : ListView.builder(
                            itemCount: found.length,
                            itemBuilder: (_, i) {
                              final p = found[i];
                              return ListTile(
                                contentPadding: EdgeInsets.zero,
                                leading: Avatar(p.username, size: 32, status: state.statusOf(p)),
                                title: Text(p.username, overflow: TextOverflow.ellipsis),
                                trailing: Icon(Icons.person_add_alt, color: accent),
                                onTap: () => Navigator.pop(context, p.id),
                              );
                            },
                          ),
                  ),
                ],
              ),
            ),
            actions: [TextButton(onPressed: () => Navigator.pop(context), child: Text(context.l10n.close))],
          );
        },
      ),
    );
    if (other != null) await _act('invite', other: other);
  }

  List<Widget> _party(ComState current, Group group) {
    final lead = _leader(current);
    final me = state.user;
    final members = current.party.isEmpty && me != null ? [(id: me.id, username: me.username)] : current.party;
    final searching = current.queued != null;
    return [
      for (final invite in current.invites)
        _panel([
          Text(context.l10n.comInvitedYou(invite.username), style: const TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: 8),
          Wrap(
            spacing: 10,
            children: [
              FilledButton(
                onPressed: busy ? null : () => _act('accept', other: invite.id),
                child: Text(context.l10n.accept),
              ),
              TextButton(
                onPressed: busy ? null : () => _act('decline', other: invite.id),
                child: Text(context.l10n.decline),
              ),
            ],
          ),
        ], tone: accent),
      _panel([
        Row(
          children: [
            Expanded(
              child: Text(
                context.l10n.comParty('${members.length}'),
                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
              ),
            ),
            if (lead && !searching && members.length + current.pending.length < 5)
              TextButton.icon(
                icon: const Icon(Icons.add, size: 18),
                label: Text(context.l10n.comAdd),
                onPressed: busy ? null : () => _invite(group, current),
              ),
            if (current.party.isNotEmpty && !searching)
              IconButton(
                tooltip: lead ? context.l10n.comDisband : context.l10n.comLeave,
                icon: const Icon(Icons.logout, size: 19),
                onPressed: busy ? null : () => _act('depart'),
              ),
          ],
        ),
        const SizedBox(height: 4),
        Wrap(
          spacing: 14,
          runSpacing: 8,
          children: [
            for (final (i, p) in members.indexed)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Avatar(p.username, size: 29),
                  const SizedBox(width: 7),
                  Flexible(
                    child: Text(
                      p.id == me?.id ? context.l10n.you : shownName(p.username),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (i == 0)
                    Padding(
                      padding: const EdgeInsets.only(left: 5),
                      child: Icon(Icons.star_rounded, color: accent, size: 16, semanticLabel: context.l10n.comLeader),
                    ),
                ],
              ),
          ],
        ),
        if (!lead && !searching)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Text(context.l10n.comLeaderStarts, style: _hint),
          ),
        for (final p in current.pending)
          Row(
            children: [
              Expanded(
                child: Text(context.l10n.comInvited(p.username), style: _hint, overflow: TextOverflow.ellipsis),
              ),
              IconButton(
                tooltip: context.l10n.comRevoke,
                icon: const Icon(Icons.close, size: 17),
                onPressed: busy ? null : () => _act('revoke', other: p.id),
              ),
            ],
          ),
        if (current.pending.isNotEmpty) Text(context.l10n.comDuration, style: _hint),
      ]),
    ];
  }

  Widget _meter(ComRank q, Color tone) => Row(
    children: [
      for (var i = 0; i < q.size * 2; i++)
        Expanded(
          child: Container(
            margin: EdgeInsets.only(right: i == q.size - 1 ? 8 : 3),
            height: 5,
            decoration: BoxDecoration(
              color: i < q.waiting ? tone : Colors.white12,
              borderRadius: BorderRadius.circular(3),
            ),
          ),
        ),
    ],
  );

  Widget _queue(ComRank q, ComState current, bool wide) {
    final tone = switch (q.size) {
      5 => accent,
      2 => const Color(0xff84d3ff),
      _ => const Color(0xffc7acff),
    };
    final tooMany = q.size < current.party.length;
    final button = FilledButton(
      style: FilledButton.styleFrom(
        backgroundColor: tone,
        foregroundColor: const Color(0xff12151b),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
      onPressed: busy || tooMany || !_leader(current) ? null : () => _act('join', size: q.size),
      child: Text(tooMany ? context.l10n.comTooBig : context.l10n.comJoin(q.mode)),
    );
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(17),
        border: Border.all(color: tone.withValues(alpha: .28)),
        gradient: LinearGradient(
          begin: Alignment.topRight,
          end: Alignment.bottomLeft,
          colors: [Color.alphaBlend(tone.withValues(alpha: .15), surfaceColor), surfaceColor],
        ),
      ),
      child: Stack(
        children: [
          Positioned(
            top: -18,
            right: -14,
            child: CustomPaint(size: const Size(135, 135), painter: _Radar(tone, q.size)),
          ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        q.mode,
                        style: TextStyle(
                          fontSize: wide ? 37 : 29,
                          height: 1.1,
                          color: tone,
                          fontWeight: FontWeight.w900,
                          fontStyle: FontStyle.italic,
                        ),
                      ),
                    ),
                    if (!wide) Flexible(child: button),
                  ],
                ),
                SizedBox(height: wide ? 16 : 4),
                Row(
                  children: [
                    Icon(Icons.shield_outlined, size: 15, color: tone),
                    const SizedBox(width: 5),
                    Expanded(
                      child: Text(
                        context.l10n.comRating('${q.rating}', q.placed ? q.title : context.l10n.comUnranked),
                        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                      ),
                    ),
                  ],
                ),
                SizedBox(height: wide ? 24 : 12),
                _meter(q, tone),
                const SizedBox(height: 6),
                Text(context.l10n.comModeStats('${q.waiting}', '${q.size * 2}'), style: _hint),
                if (wide) ...[const SizedBox(height: 12), button],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _searching(ComState current, ComRank q) {
    final needed = 2 * q.size - q.waiting;
    return _panel([
      Row(
        children: [
          Icon(Icons.radar, color: accent),
          const SizedBox(width: 8),
          Expanded(child: Text(context.l10n.comSearching(q.mode), style: _heading)),
          if (deadline != null) _Countdown(deadline!),
        ],
      ),
      const SizedBox(height: 18),
      Semantics(
        liveRegion: true,
        child: Text(
          context.l10n.comCount('${q.waiting}'),
          style: TextStyle(color: accent, fontSize: 30, fontWeight: FontWeight.w800),
        ),
      ),
      const SizedBox(height: 10),
      _meter(q, accent),
      const SizedBox(height: 8),
      Text(
        needed > 0 ? context.l10n.comNeeded('$needed', '${q.size * 2}') : context.l10n.comBalanced('${q.size}'),
        style: _hint,
      ),
      const SizedBox(height: 12),
      Text(
        current.range == null ? context.l10n.comOpen : context.l10n.comRange('${current.range}'),
        style: const TextStyle(fontWeight: FontWeight.w700),
      ),
      Text(context.l10n.comRangeHint, style: _hint),
      const SizedBox(height: 14),
      OutlinedButton(onPressed: busy ? null : () => _act('leave'), child: Text(context.l10n.comLeaveQueue)),
    ], tone: accent);
  }

  List<Widget> _game(ComMatch m) {
    final host = m.players.firstWhere((p) => p.captain && p.team == 'A');
    final mine = m.team == 'A' ? m.voteA : m.voteB;
    String result(String? v) => v == null
        ? context.l10n.comPending
        : v == 'void'
        ? context.l10n.comVoid
        : context.l10n.comTeam(v);
    return [
      Text(context.l10n.comOnTeam('${m.size}v${m.size}', m.team), style: _heading),
      const SizedBox(height: 12),
      ListenableBuilder(
        listenable: state.voice,
        builder: (context, _) {
          final connected = state.voice.connected && state.voice.roomId == m.roomId;
          return FilledButton.icon(
            icon: Icon(connected ? Icons.graphic_eq : Icons.headset_mic_outlined),
            label: Text(connected ? context.l10n.comInVoice(m.team) : context.l10n.comJoinVoice(m.team)),
            onPressed: connected || state.voice.connecting ? null : () => _voice(m),
          );
        },
      ),
      const SizedBox(height: 14),
      _panel([
        Text(context.l10n.comRoom, style: const TextStyle(fontWeight: FontWeight.w700)),
        const SizedBox(height: 6),
        if (m.lobby != null) ...[
          Text(context.l10n.comCustom, style: _hint),
          _copy(m.lobby!),
          if (m.password != null) _copy(m.password!, password: true),
        ] else if (m.host) ...[
          Text(context.l10n.comHost, style: _hint),
          const SizedBox(height: 12),
          OutlinedButton(onPressed: busy ? null : () => _publish(m), child: Text(context.l10n.comShareDetails)),
        ] else
          Text(context.l10n.comWait(shownName(host.username)), style: _hint),
      ]),
      LayoutBuilder(
        builder: (_, space) => space.maxWidth >= 450
            ? Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: _team(m, 'A')),
                  const SizedBox(width: 12),
                  Expanded(child: _team(m, 'B')),
                ],
              )
            : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [_team(m, 'A'), _team(m, 'B')]),
      ),
      if (m.lobby == null)
        TextButton(
          onPressed: busy
              ? null
              : () async {
                  if (await confirm(
                    context,
                    title: context.l10n.comCancelTitle,
                    message: context.l10n.comCancelHint,
                    action: context.l10n.comCancel,
                  )) {
                    await _act('cancel', game: m);
                  }
                },
          child: Text(context.l10n.comCancel),
        )
      else
        _panel([
          Text(context.l10n.comResult, style: const TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          Text(context.l10n.comVotes(result(m.voteA), result(m.voteB)), style: _hint),
          const SizedBox(height: 8),
          Text(m.voteA != null && m.voteB != null ? context.l10n.comDisagree : context.l10n.comChoose, style: _hint),
          if (m.captain) ...[
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                for (final vote in ['A', 'B', 'void'])
                  ChoiceChip(
                    label: Text(result(vote)),
                    selected: mine == vote,
                    onSelected: busy ? null : (_) => _act('vote', game: m, vote: vote),
                  ),
              ],
            ),
          ],
        ]),
    ];
  }

  Widget _team(ComMatch m, String team) => _panel([
    Text(
      team == m.team ? context.l10n.comMyTeam(team) : context.l10n.comTeam(team),
      style: const TextStyle(fontWeight: FontWeight.w700),
    ),
    const SizedBox(height: 6),
    for (final p in m.players.where((player) => player.team == team))
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          children: [
            Expanded(
              child: Text(
                p.username,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: p.id == state.user?.id ? accent : null),
              ),
            ),
            if (p.captain) Text(context.l10n.comCaptain, style: _hint),
          ],
        ),
      ),
  ], tone: team == m.team ? accent : null);

  Widget _copy(String value, {bool password = false}) => Row(
    children: [
      Expanded(child: SelectableText('${password ? context.l10n.password : context.l10n.comRoomLabel}  ·  $value')),
      IconButton(
        tooltip: password ? context.l10n.comCopyPass : context.l10n.comCopyRoom,
        icon: const Icon(Icons.copy_rounded, size: 18),
        onPressed: () async {
          await Clipboard.setData(ClipboardData(text: value));
          if (mounted) showMessage(context, password ? context.l10n.comPassCopied : context.l10n.comRoomCopied);
        },
      ),
    ],
  );
}

class _Countdown extends StatefulWidget {
  const _Countdown(this.deadline);
  final DateTime deadline;
  @override
  State<_Countdown> createState() => _CountdownState();
}

class _CountdownState extends State<_Countdown> {
  late final clock = VisibleTimer(windowShown, const Duration(seconds: 1), () => setState(() {}));

  @override
  void initState() {
    super.initState();
    clock.shown = true;
  }

  @override
  void dispose() {
    clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = math.max(0, (widget.deadline.difference(DateTime.now()).inMilliseconds / 1000).ceil());
    return Text(
      '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}',
      style: const TextStyle(fontFeatures: [FontFeature.tabularFigures()], fontWeight: FontWeight.w600),
    );
  }
}

// A different formation on each queue card, drawn in the mode's accent.
class _Radar extends CustomPainter {
  _Radar(this.tone, this.size);
  final Color tone;
  final int size;
  @override
  void paint(Canvas canvas, Size bounds) {
    final c = bounds.center(Offset.zero);
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..color = tone.withValues(alpha: .15);
    for (final radius in [18.0, 36.0, 54.0]) {
      canvas.drawCircle(c, radius, line);
    }
    canvas.drawLine(c - const Offset(63, 0), c + const Offset(63, 0), line);
    canvas.drawLine(c - const Offset(0, 63), c + const Offset(0, 63), line);
    canvas.drawLine(c, c + const Offset(41, -35), line);
    final dot = Paint()..color = tone.withValues(alpha: .58);
    for (final offset in const [
      Offset(0, -13),
      Offset(12, -5),
      Offset(-12, -5),
      Offset(24, 3),
      Offset(-24, 3),
    ].take(size)) {
      canvas.drawCircle(c + offset, 2.8, dot);
    }
  }

  @override
  bool shouldRepaint(_Radar oldDelegate) => oldDelegate.tone != tone || oldDelegate.size != size;
}
