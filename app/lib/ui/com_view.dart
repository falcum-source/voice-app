import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../com.dart';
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
  String? summary;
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
      summary = delta == 0
          ? 'Match closed · No rank change'
          : '${after.mode} · ${delta > 0 ? "Victory  +" : "Defeat  "}$delta · ${after.title}  ${after.rating}';
      state.profileCards.invalidate();
    } else if (next.queued != null || next.match != null) {
      summary = null;
    } else if (old?.queued != null && !busy) {
      summary = 'Search ended. Join again when you’re ready.';
    }
    deadline = next.secondsLeft == null ? null : DateTime.now().add(Duration(seconds: next.secondsLeft!));
    setState(() {
      data = next;
      error = null;
    });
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
      if (mounted) showError(context, e);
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
          title: const Text('Share your custom game'),
          scrollable: true,
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('Create the room in Critical Ops first. Only these two teams will see the details.'),
              const SizedBox(height: 16),
              TextField(
                controller: name,
                autofocus: true,
                maxLength: 40,
                textInputAction: TextInputAction.next,
                decoration: const InputDecoration(labelText: 'Room name or code'),
              ),
              TextField(
                controller: pass,
                maxLength: 32,
                autocorrect: false,
                decoration: const InputDecoration(labelText: 'Room password (optional)'),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
            ValueListenableBuilder(
              valueListenable: name,
              builder: (_, value, _) => FilledButton(
                onPressed: value.text.trim().isEmpty
                    ? null
                    : () => Navigator.pop(context, (value.text.trim(), pass.text.trim())),
                child: const Text('Share room'),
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
                        const Text('Critical Ops Matchmaking', style: TextStyle(color: mutedText, fontSize: 13)),
                      ],
                    ),
                  ),
                  if (group != null)
                    IconButton.filledTonal(
                      tooltip: 'Invite people to COM',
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
                      child: Text(error.toString(), style: const TextStyle(color: danger)),
                    ),
                    TextButton(onPressed: _refresh, child: const Text('Retry')),
                  ],
                ),
              if (current == null && error == null) const Center(child: CircularProgressIndicator()),
              if (match != null)
                ..._game(match)
              else if (current != null) ...[
                if (summary != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 14),
                    child: Text(summary!, style: TextStyle(color: accent)),
                  ),
                if (searching != null) _searching(current, searching),
                if (group != null) ..._party(current, group),
                if (searching == null) ...[
                  const SizedBox(height: 6),
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      const Text('Find a match', style: _heading),
                      Text('$total queued', style: _hint),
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
                  const Text(
                    'Each mode has its own COM Elo. Both captains confirm the result before your profile rank changes.',
                    style: _hint,
                  ),
                ] else
                  Text('$total queued across all modes', style: _hint),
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
            title: const Text('Invite to party'),
            insetPadding: const EdgeInsets.all(14),
            content: SizedBox(
              width: 350,
              height: 340,
              child: Column(
                children: [
                  TextField(
                    decoration: const InputDecoration(hintText: 'Search COM members', prefixIcon: Icon(Icons.search)),
                    onChanged: (value) => update(() => filter = value.trim().toLowerCase()),
                  ),
                  const SizedBox(height: 8),
                  Expanded(
                    child: found.isEmpty
                        ? Center(
                            child: Text(
                              candidates.isEmpty
                                  ? 'Invite a friend to COM first using the button next to the logo.'
                                  : 'No matching members.',
                            ),
                          )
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
            actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close'))],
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
          Text('${invite.username} invited you to a party', style: const TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: 8),
          Wrap(
            spacing: 10,
            children: [
              FilledButton(
                onPressed: busy ? null : () => _act('accept', other: invite.id),
                child: const Text('Accept'),
              ),
              TextButton(
                onPressed: busy ? null : () => _act('decline', other: invite.id),
                child: const Text('Decline'),
              ),
            ],
          ),
        ], tone: accent),
      _panel([
        Row(
          children: [
            Expanded(
              child: Text(
                'Party  ·  ${members.length}/5',
                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
              ),
            ),
            if (lead && !searching && members.length + current.pending.length < 5)
              TextButton.icon(
                icon: const Icon(Icons.add, size: 18),
                label: const Text('Invite'),
                onPressed: busy ? null : () => _invite(group, current),
              ),
            if (current.party.isNotEmpty && !searching)
              IconButton(
                tooltip: lead ? 'Disband party' : 'Leave party',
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
                    child: Text(p.id == me?.id ? 'You' : shownName(p.username), overflow: TextOverflow.ellipsis),
                  ),
                  if (i == 0)
                    Padding(
                      padding: const EdgeInsets.only(left: 5),
                      child: Icon(Icons.star_rounded, color: accent, size: 16, semanticLabel: 'Leader'),
                    ),
                ],
              ),
          ],
        ),
        if (!lead && !searching)
          const Padding(
            padding: EdgeInsets.only(top: 10),
            child: Text('Your party leader starts the search.', style: _hint),
          ),
        for (final p in current.pending)
          Row(
            children: [
              Expanded(
                child: Text('Invited ${p.username}', style: _hint, overflow: TextOverflow.ellipsis),
              ),
              IconButton(
                tooltip: 'Cancel invitation',
                icon: const Icon(Icons.close, size: 17),
                onPressed: busy ? null : () => _act('revoke', other: p.id),
              ),
            ],
          ),
        if (current.pending.isNotEmpty)
          const Text(
            'Friends can accept in #matchmaking for two minutes. Starting a search cancels pending invites.',
            style: _hint,
          ),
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
      child: Text(tooMany ? 'Party too big' : 'Join ${q.mode}'),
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
                    if (!wide) button,
                  ],
                ),
                SizedBox(height: wide ? 16 : 4),
                Row(
                  children: [
                    Icon(Icons.shield_outlined, size: 15, color: tone),
                    const SizedBox(width: 5),
                    Expanded(
                      child: Text(
                        '${q.title} · ${q.rating} Elo',
                        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                      ),
                    ),
                  ],
                ),
                SizedBox(height: wide ? 24 : 12),
                _meter(q, tone),
                const SizedBox(height: 6),
                Text('${q.waiting} queued · ${q.size * 2} per match', style: _hint),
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
          Expanded(child: Text('Searching ${q.mode}', style: _heading)),
          if (deadline != null) _Countdown(deadline!),
        ],
      ),
      const SizedBox(height: 18),
      Semantics(
        liveRegion: true,
        child: Text(
          '${q.waiting} in queue',
          style: TextStyle(color: accent, fontSize: 30, fontWeight: FontWeight.w800),
        ),
      ),
      const SizedBox(height: 10),
      _meter(q, accent),
      const SizedBox(height: 8),
      Text(
        needed > 0 ? '$needed more needed for ${q.size * 2} players' : 'Finding two balanced teams of ${q.size}',
        style: _hint,
      ),
      const SizedBox(height: 12),
      Text(
        current.range == null ? 'All Elo ratings open' : 'Search range  ±${current.range} Elo',
        style: const TextStyle(fontWeight: FontWeight.w700),
      ),
      const Text('The range widens as you wait. Keep this channel open. Search stops after 5 minutes.', style: _hint),
      const SizedBox(height: 14),
      OutlinedButton(onPressed: busy ? null : () => _act('leave'), child: const Text('Leave queue')),
    ], tone: accent);
  }

  List<Widget> _game(ComMatch m) {
    final host = m.players.firstWhere((p) => p.captain && p.team == 'A');
    final mine = m.team == 'A' ? m.voteA : m.voteB;
    String result(String? v) => v == null
        ? 'Pending'
        : v == 'void'
        ? 'No contest'
        : 'Team $v';
    return [
      Text('${m.size}v${m.size} · You’re on Team ${m.team}', style: _heading),
      const SizedBox(height: 12),
      ListenableBuilder(
        listenable: state.voice,
        builder: (context, _) {
          final connected = state.voice.connected && state.voice.roomId == m.roomId;
          return FilledButton.icon(
            icon: Icon(connected ? Icons.graphic_eq : Icons.headset_mic_outlined),
            label: Text(connected ? 'In Team ${m.team} voice' : 'Join Team ${m.team} voice'),
            onPressed: connected || state.voice.connecting ? null : () => _voice(m),
          );
        },
      ),
      const SizedBox(height: 14),
      _panel([
        const Text('Critical Ops room', style: TextStyle(fontWeight: FontWeight.w700)),
        const SizedBox(height: 6),
        if (m.lobby != null) ...[
          const Text('Open Custom Games in Critical Ops and join this room.', style: _hint),
          _copy('Room', m.lobby!),
          if (m.password != null) _copy('Password', m.password!),
        ] else if (m.host) ...[
          const Text(
            'You’re hosting. Create a private custom game for both teams, then share its details here.',
            style: _hint,
          ),
          const SizedBox(height: 12),
          OutlinedButton(onPressed: busy ? null : () => _publish(m), child: const Text('Share room details')),
        ] else
          Text('Waiting for ${shownName(host.username)} to share the custom game.', style: _hint),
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
                    title: 'Cancel this match?',
                    message: 'Both teams will leave the match. Ranks stay the same.',
                    action: 'Cancel match',
                  )) {
                    await _act('cancel', game: m);
                  }
                },
          child: const Text('Cancel match'),
        )
      else
        _panel([
          const Text('Match result', style: TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          Text('A captain · ${result(m.voteA)}     B captain · ${result(m.voteB)}', style: _hint),
          const SizedBox(height: 8),
          Text(
            m.voteA != null && m.voteB != null
                ? 'Captains disagree. Check the result and correct your pick. Ranks stay unchanged until both agree.'
                : 'Both captains must choose the same winner. Pick No contest for a draw or cancelled game.',
            style: _hint,
          ),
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
    Text('Team $team${team == m.team ? "  ·  Your side" : ""}', style: const TextStyle(fontWeight: FontWeight.w700)),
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
            if (p.captain) const Text('Captain', style: _hint),
          ],
        ),
      ),
  ], tone: team == m.team ? accent : null);

  Widget _copy(String label, String value) => Row(
    children: [
      Expanded(child: SelectableText('$label  ·  $value')),
      IconButton(
        tooltip: 'Copy $label',
        icon: const Icon(Icons.copy_rounded, size: 18),
        onPressed: () async {
          await Clipboard.setData(ClipboardData(text: value));
          if (mounted) showMessage(context, '$label copied');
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
