part of 'com_view.dart';

typedef _Json = Map<String, dynamic>;

List<_Json> _rows(Object? value) => (value as List? ?? const []).cast<_Json>();

String _dateTime(BuildContext context, int time) {
  final local = MaterialLocalizations.of(context);
  final d = DateTime.fromMillisecondsSinceEpoch(time);
  return '${local.formatShortDate(d)} · ${local.formatTimeOfDay(TimeOfDay.fromDateTime(d))}';
}

/// "+10 Elo per win · 2× XP": what a boost for everyone gives.
String _boostText(AppLocalizations s, int elo, int xp) =>
    [if (elo > 0) s.comBoostWin('$elo'), if (xp > 1) s.comBoostXp('$xp')].join(' · ');

/// COM's staff channel: the games being played now (with their chat, voice and a way to close them), who is in
/// queue or on a timeout, and a log of everything that happened.
class _ComStaff extends StatefulWidget {
  const _ComStaff(this.state, this.groupId);
  final AppState state;
  final String groupId;
  @override
  State<_ComStaff> createState() => _ComStaffState();
}

class _ComStaffState extends State<_ComStaff> {
  late final VisibleTimer timer;
  _Json? live;
  Object? error, logError;
  final events = <_Json>[];
  bool showLog = false, busy = false, polling = false, more = false, paged = false, loaded = false;

  /// A COM admin, on a server that lets them change the result of a finished game.
  bool canCorrect = false;

  // An answer to an older request never replaces a newer one.
  int liveVersion = 0, logVersion = 0;
  String topic = 'all', search = '';
  String? selected;
  Timer? typing;
  final logScroll = ScrollController();

  @override
  void initState() {
    super.initState();
    timer = VisibleTimer(windowShown, const Duration(seconds: 5), _poll, refreshOnResume: true);
    _poll();
  }

  @override
  void dispose() {
    typing?.cancel();
    timer.dispose();
    logScroll.dispose();
    super.dispose();
  }

  Future<void> _poll() async {
    if (busy || polling) return;
    polling = true;
    try {
      // Someone reading further back keeps their place.
      if (showLog) {
        if (!paged) await _loadLog();
      } else {
        final version = liveVersion;
        final next = await widget.state.api.comStaff(widget.groupId);
        if (mounted && version == liveVersion) _show(next);
      }
    } catch (e) {
      if (mounted && !showLog) setState(() => error = e);
    } finally {
      polling = false;
    }
  }

  void _show(_Json next) => setState(() {
    live = next;
    error = null;
    if (!_rows(next['games']).any((g) => g['id'] == selected)) selected = null;
  });

  Future<void> _loadLog({bool append = false}) async {
    final version = ++logVersion;
    final wasPaged = paged;
    // Not only once it's here: the next poll would load the first page in its place.
    if (append) paged = true;
    try {
      final result = await widget.state.api.comStaffLog(
        widget.groupId,
        topic: topic,
        search: search,
        before: append ? events.last['id'] as int : null,
      );
      if (!mounted || version != logVersion) return;
      setState(() {
        if (!append) events.clear();
        paged = append;
        events.addAll(_rows(result['events']));
        more = result['more'] == true;
        canCorrect = result['canCorrect'] == true;
        loaded = true;
        logError = null;
      });
    } catch (e) {
      if (!mounted || version != logVersion) return;
      setState(() {
        paged = wasPaged;
        logError = e;
      });
    }
  }

  void _filter({String? topic, String? search}) {
    if (logScroll.hasClients) logScroll.jumpTo(0);
    setState(() {
      this.topic = topic ?? this.topic;
      this.search = search ?? this.search;
      events.clear();
      loaded = paged = more = false;
    });
    _loadLog();
  }

  Future<void> _act(_Json request) async {
    if (busy) return;
    liveVersion++;
    setState(() => busy = true);
    try {
      final next = await widget.state.api.comStaff(widget.groupId, request);
      if (mounted) _show(next);
    } catch (e) {
      if (!mounted) return;
      final s = context.l10n;
      showError(context, switch (e is ApiException ? e.status : 0) {
        400 => s.comInvalid,
        403 => s.comForbidden,
        409 => s.comOver,
        _ => s.connectionError,
      });
    } finally {
      if (mounted) setState(() => busy = false);
    }
    if (mounted) _poll();
  }

  Future<void> _close(_Json game) async {
    final note = TextEditingController();
    var reason = 'other';
    final sure = await showAppDialog<bool>(
      context: context,
      builder: (context) => DisposeWith(
        [note],
        child: StatefulBuilder(
          builder: (context, change) {
            final s = context.l10n;
            return AlertDialog(
              scrollable: true,
              title: Text(s.comStaffClose),
              content: SizedBox(
                width: 420,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(s.comStaffCloseHint),
                    const SizedBox(height: 16),
                    Text(s.comReason, style: const TextStyle(fontWeight: FontWeight.bold)),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        for (final r in _reasons)
                          ChoiceChip(
                            label: Text(_reason(s, r)),
                            selected: reason == r,
                            onSelected: (_) => change(() => reason = r),
                          ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    TextField(
                      controller: note,
                      maxLength: 200,
                      decoration: InputDecoration(labelText: s.comStaffNote),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(onPressed: () => Navigator.pop(context), child: Text(s.cancel)),
                FilledButton(
                  style: FilledButton.styleFrom(backgroundColor: danger, foregroundColor: Colors.white),
                  onPressed: () => Navigator.pop(context, true),
                  child: Text(s.comStaffClose),
                ),
              ],
            );
          },
        ),
      ),
    );
    if (sure != true || !mounted) return;
    await _act({'action': 'close', 'matchId': game['id'], 'reason': reason, 'note': note.text.trim()});
  }

  Future<void> _boost() async {
    final request = await showAppDialog<_Json>(context: context, builder: (_) => const _BoostDialog());
    if (request != null && mounted) await _act(request);
  }

  Widget _boostBox(AppLocalizations s, _Json data) {
    final boost = data['boost'] as _Json?;
    return _box(
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (boost == null)
            Text(s.comBoostHelp, style: _ComViewState._hint)
          else ...[
            Text(
              _boostText(s, boost['elo'] as int, boost['xp'] as int),
              style: TextStyle(color: accent, fontWeight: FontWeight.w700),
            ),
            Text(s.comBoostUntil(_date(boost['until'] as int)), style: _ComViewState._hint),
          ],
          const SizedBox(height: 10),
          boost == null
              ? FilledButton(onPressed: busy ? null : _boost, child: Text(s.comBoostStart))
              : OutlinedButton(onPressed: busy ? null : () => _act({'action': 'endBoost'}), child: Text(s.comBoostStop)),
        ],
      ),
    );
  }

  Future<void> _correct(String matchId, {bool voiding = false}) async {
    final saved = await _changeResult(context, widget.state, widget.groupId, matchId, voiding: voiding);
    // The change is the newest entry: back to the top.
    if (saved && mounted) _filter();
  }

  Future<void> _voice(_Json game, _Json room) async {
    final name = room['name'] as String;
    if (widget.state.askBeforeJoining && !await confirmJoinVoice(context, widget.state, name)) return;
    if (!mounted || widget.state.group?.id != widget.groupId) return;
    await widget.state.joinVoice(
      VoiceRoom(room['id'] as String, name, [], const {}, null, 0, game['size'] as int),
      keepChannel: true,
    );
    if (mounted && widget.state.voice.error != null) showError(context, widget.state.voice.error!);
  }

  String _date(int time) => _dateTime(context, time);

  String _name(Object? person) => (person as _Json?)?['username'] as String? ?? context.l10n.comLogDeleted;

  Widget _box(Widget child, {VoidCallback? onTap, Key? key}) => Padding(
    key: key,
    padding: const EdgeInsets.only(bottom: 10),
    child: Material(
      color: surfaceColor,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: lineColor)),
      child: InkWell(onTap: onTap, child: Padding(padding: const EdgeInsets.all(14), child: child)),
    ),
  );

  Widget _title(String text) => Padding(
    padding: const EdgeInsets.only(top: 14, bottom: 8),
    child: Text(text, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
  );

  Widget _person(_Json p, {String? detail, String? trailing}) {
    final name = p['username'] as String?;
    return InkWell(
      onTap: name == null ? null : () => openComProfile(context, User(p['id'] as String, name)),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(
          children: [
            Avatar(name ?? '?', size: 28),
            const SizedBox(width: 9),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    [name ?? context.l10n.comLogDeleted, if (p['gameName'] != null) p['gameName']].join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  if (detail != null && detail.isNotEmpty) Text(detail, style: _ComViewState._hint),
                ],
              ),
            ),
            if (trailing != null) ...[
              const SizedBox(width: 8),
              Text(trailing, style: TextStyle(color: accent, fontWeight: FontWeight.w700, fontSize: 13)),
            ],
          ],
        ),
      ),
    );
  }

  /// Both teams, beside each other where there's room.
  Widget _teams(List<_Json> players, Widget Function(_Json) row) => LayoutBuilder(
    builder: (context, space) {
      final s = context.l10n;
      final teams = [
        for (final team in ['A', 'B'])
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(_sideName(s, team), style: TextStyle(color: accent, fontWeight: FontWeight.w700)),
              for (final p in players)
                if (p['team'] == team) row(p),
            ],
          ),
      ];
      return space.maxWidth < 480
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [teams[0], const SizedBox(height: 10), teams[1]],
            )
          : Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [Expanded(child: teams[0]), const SizedBox(width: 20), Expanded(child: teams[1])],
            );
    },
  );

  String _stage(_Json g) {
    final s = context.l10n;
    final stage = switch (g['stage']) {
      'ready' => s.comStageReady,
      'maps' => s.comStageMaps,
      'room' => s.comStageRoom,
      'joining' => s.comStageJoining,
      _ => s.comStagePlaying,
    };
    final scores = (g['scores'] as List?) ?? const [];
    return [
      stage,
      if (g['seconds'] != null) s.comSeconds('${g['seconds']}'),
      if (g['stage'] == 'playing' && scores.isNotEmpty) scores.join(' – '),
    ].join(' · ');
  }

  String _heading(_Json g) => ['${g['size']}v${g['size']}', ?g['map']].join(' · ');

  @override
  Widget build(BuildContext context) {
    final s = context.l10n;
    final game = _rows(live?['games']).where((g) => g['id'] == selected).firstOrNull;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1120),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  if (game != null && !showLog)
                    IconButton(
                      tooltip: s.back,
                      onPressed: () => setState(() => selected = null),
                      icon: const Icon(Icons.arrow_back_rounded),
                    ),
                  Expanded(
                    child: Text(
                      game != null && !showLog ? _heading(game) : s.comStaffLog,
                      overflow: TextOverflow.ellipsis,
                      style: _ComViewState._heading,
                    ),
                  ),
                ],
              ),
              if (game == null || showLog) ...[
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  children: [
                    for (final log in [false, true])
                      ChoiceChip(
                        label: Text(log ? s.comStaffEvents : s.comStaffLive),
                        selected: showLog == log,
                        onSelected: (_) {
                          if (showLog == log) return;
                          setState(() => showLog = log);
                          if (log) {
                            _filter();
                          } else {
                            _poll();
                          }
                        },
                      ),
                  ],
                ),
              ],
              if (busy) const LinearProgressIndicator() else const SizedBox(height: 4),
              Expanded(
                child: showLog
                    ? _log(s)
                    : live == null
                    ? Center(child: error == null ? const CircularProgressIndicator() : Text(s.connectionError))
                    : game != null
                    ? _game(s, game)
                    : _overview(s, live!),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _overview(AppLocalizations s, _Json data) {
    final games = _rows(data['games']), queue = _rows(data['queue']), timeouts = _rows(data['timeouts']);
    final day = data['day'] as _Json;
    // Its own key: a game opens at its top, however far this list was scrolled.
    return ListView(
      key: const ValueKey('overview'),
      primary: false,
      children: [
        const SizedBox(height: 4),
        Text(
          s.comStaffDay('${day['found']}', '${day['ended']}', '${day['cancelled']}'),
          style: _ComViewState._hint,
        ),
        if (error != null) Text(s.connectionError, style: const TextStyle(color: danger)),
        if (data['paused'] == true) Text(s.comPaused, style: const TextStyle(color: danger)),
        if (data['canBoost'] == true) ...[_title(s.comBoostTitle), _boostBox(s, data)],
        _title('${s.comStaffLive} · ${games.length}'),
        if (games.isEmpty) Text(s.comStaffNoGames, style: _ComViewState._hint),
        for (final g in games)
          _box(
            onTap: () => setState(() => selected = g['id'] as String),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(_heading(g), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
                    ),
                    Text(_stage(g), style: TextStyle(color: accent, fontWeight: FontWeight.w700)),
                    const Icon(Icons.chevron_right_rounded, color: mutedText),
                  ],
                ),
                const SizedBox(height: 4),
                for (final team in ['A', 'B'])
                  Text(
                    '${_sideName(s, team)}: ${[for (final p in _rows(g['players'])) if (p['team'] == team) p['username']].join(', ')}',
                  ),
                const SizedBox(height: 4),
                Text('${_date(g['created'] as int)} · ${_short(g['id'])}', style: _ComViewState._hint),
              ],
            ),
          ),
        _title('${s.comStaffQueue} · ${queue.fold(0, (n, t) => n + _rows(t['players']).length)}'),
        if (queue.isEmpty) Text(s.comStaffNoQueue, style: _ComViewState._hint),
        for (final t in queue)
          _box(
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text([_heading(t), _date(t['started'] as int)].join(' · '), style: _ComViewState._hint),
                for (final p in _rows(t['players'])) _person(p, trailing: s.comEloValue('${p['rating']}')),
              ],
            ),
          ),
        if (timeouts.isNotEmpty) ...[
          _title('${s.comStaffTimeouts} · ${timeouts.length}'),
          _box(
            Column(
              children: [
                for (final p in timeouts)
                  _person(
                    p,
                    detail:
                        '${s.comUntil(_date(p['until'] as int))} · '
                        '${p['reason'] == null ? s.comStaffNoShow : _reason(s, p['reason'] as String)}',
                  ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 20),
      ],
    );
  }

  String _short(Object? id) => '$id'.split('-').first;

  Widget _game(AppLocalizations s, _Json g) {
    final watching = g['watching'] == true, playing = g['playing'] == true;
    final offered = g['stage'] == 'ready' || g['stage'] == 'maps';
    final votes = g['votes'] as _Json;
    final watchers = _rows(g['watchers']);
    final voice = widget.state.voice;
    final details = ListView(
      key: ValueKey(g['id']),
      primary: false,
      children: [
        const SizedBox(height: 4),
        Text(_stage(g), style: TextStyle(color: accent, fontWeight: FontWeight.w700)),
        const SizedBox(height: 4),
        SelectableText('${_date(g['created'] as int)} · ${g['id']}', style: _ComViewState._hint),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            if (!playing && !offered)
              watching
                  ? OutlinedButton.icon(
                      onPressed: busy ? null : () => _act({'action': 'leave', 'matchId': g['id']}),
                      icon: const Icon(Icons.logout_rounded),
                      label: Text(s.comStaffLeaveChat),
                    )
                  : FilledButton.icon(
                      onPressed: busy ? null : () => _act({'action': 'join', 'matchId': g['id']}),
                      icon: const Icon(Icons.chat_bubble_outline_rounded),
                      label: Text(s.comStaffJoinChat),
                    ),
            if (watching)
              for (final room in _rows(g['rooms']))
                OutlinedButton.icon(
                  onPressed: busy ? null : () => _voice(g, room),
                  icon: const Icon(Icons.headset_mic_outlined),
                  label: Text(
                    voice.roomId == room['id']
                        ? s.comVoiceConnected(_sideName(s, room['team'] as String))
                        : s.comVoiceJoin(_sideName(s, room['team'] as String)),
                  ),
                ),
            if (live?['canClose'] == true && (!playing || widget.state.group?.isOwner == true))
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(foregroundColor: danger),
                onPressed: busy ? null : () => _close(g),
                icon: const Icon(Icons.cancel_outlined),
                label: Text(s.comStaffClose),
              ),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          playing
              ? s.comStaffPlaying
              : offered
              ? s.comStaffChatLater
              : watchers.isEmpty
              ? s.comStaffJoinHint
              : s.comStaffInChat(watchers.map(_name).join(', ')),
          style: _ComViewState._hint,
        ),
        const SizedBox(height: 14),
        _box(
          _teams(_rows(g['players']), (p) {
            final joined = p['joined'] as bool?;
            return _person(
              p,
              trailing: '${p['rating']}',
              detail: offered
                  ? p['accepted'] == true
                        ? p['vote'] as String? ?? s.comStaffAccepted
                        : s.comStaffWaiting
                  : joined == null
                  ? null
                  : joined
                  ? s.comStaffInRoom
                  : s.comStaffNotInRoom,
            );
          }),
        ),
        if (_rows(g['maps']).isNotEmpty)
          Text(
            _rows(g['maps']).map((m) => '${m['name']} ${m['votes']}').join(' · '),
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
        if (g['lobby'] != null) ...[
          _RoomDetail(
            widget.state,
            '${g['lobby']}',
            s.comStaffGameRoom,
            canCopy: false,
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
          Text(s.comStaffGameRoomHint, style: _ComViewState._hint),
        ],
        if (!offered && ((votes['a'] as int) > 0 || (votes['b'] as int) > 0)) ...[
          const SizedBox(height: 8),
          Text(s.comStaffVotes('${votes['a']}', '${votes['b']}', '${votes['needed']}')),
        ],
        const SizedBox(height: 20),
      ],
    );
    if (!watching) return details;
    final chat = _Conversation(
      widget.state,
      TextChannel(g['id'] as String, 'match', kind: 'com-chat-match'),
      key: ValueKey(g['id']),
    );
    return LayoutBuilder(
      builder: (context, space) => space.maxWidth >= 820
          ? Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [Expanded(child: details), const VerticalDivider(width: 24), Expanded(child: chat)],
            )
          : Column(
              children: [
                Expanded(flex: 2, child: details),
                const Divider(height: 1),
                Expanded(flex: 3, child: chat),
              ],
            ),
    );
  }

  Widget _log(AppLocalizations s) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const SizedBox(height: 6),
      TextField(
        decoration: InputDecoration(hintText: s.comStaffSearch, prefixIcon: const Icon(Icons.search)),
        inputFormatters: [LengthLimitingTextInputFormatter(64)],
        onChanged: (value) {
          typing?.cancel();
          typing = Timer(const Duration(milliseconds: 350), () {
            if (mounted && value.trim() != search) _filter(search: value.trim());
          });
        },
      ),
      const SizedBox(height: 10),
      Row(
        children: [
          Expanded(
            child: Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                for (final (key, label) in [
                  ('all', s.comStaffAll),
                  ('game', s.comStaffGames),
                  ('staff', s.comStaffActions),
                  ('player', s.comStaffPlayers),
                ])
                  ChoiceChip(
                    label: Text(label),
                    selected: topic == key,
                    onSelected: (_) {
                      if (topic != key) _filter(topic: key);
                    },
                  ),
              ],
            ),
          ),
          IconButton(
            tooltip: MaterialLocalizations.of(context).refreshIndicatorSemanticLabel,
            onPressed: () => _loadLog(),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      const SizedBox(height: 8),
      if (logError != null) Text(s.connectionError, style: const TextStyle(color: danger)),
      Expanded(
        child: !loaded
            ? logError == null
                  ? const Center(child: CircularProgressIndicator())
                  : const SizedBox.shrink()
            : events.isEmpty
            ? Center(child: Text(s.comStaffNoEvents, style: _ComViewState._hint))
            : ListView.builder(
                controller: logScroll,
                itemCount: events.length + (more ? 1 : 0),
                itemBuilder: (_, i) => i == events.length
                    ? TextButton(onPressed: () => _loadLog(append: true), child: Text(s.more))
                    : _event(s, events[i]),
              ),
      ),
    ],
  );

  (IconData, Color, String) _what(AppLocalizations s, _Json e) {
    final kind = e['kind'] as String;
    final target = _name(e['target']);
    return switch (kind) {
      'found' => (Icons.group_add_outlined, accent, s.comLogFound),
      'opened' => (Icons.meeting_room_outlined, accent, s.comLogOpened),
      'started' => (Icons.play_circle_outline, accent, s.comLogStarted),
      'cancelled' => (
        Icons.block_rounded,
        mutedText,
        switch (e['why']) {
          'declined' => s.comLogDeclined(
            _name(_rows(e['players']).where((p) => p['id'] != null && p['id'] == e['by']).firstOrNull),
          ),
          'paused' => s.comLogPaused,
          'restricted' => s.comLogRestricted,
          'rooms' => s.comLogNoRooms,
          'left' => s.comLogLeft,
          'staff' => s.comStaffClosed,
          _ => s.comLogNotAccepted,
        },
      ),
      'ended' => (
        e['why'] == 'won' ? Icons.emoji_events_outlined : Icons.stop_circle_outlined,
        e['why'] == 'won' ? accent : mutedText,
        switch (e['why']) {
          'won' when e['left'] != null => s.comLogWalkout(_sideName(s, e['left'] as String)),
          'won' => s.comLogWon(_sideName(s, e['winner'] as String)),
          'failed' => s.comLogFailed,
          'missed' => s.comLogNoShow,
          'vote' => s.comLogVoted,
          'staff' => s.comStaffClosed,
          'banned' => s.comLogBanned,
          'hacking' => s.comLogHacking(
            _name(_rows(e['players']).where((p) => p['id'] != null && p['id'] == e['cheater']).firstOrNull),
          ),
          'expired' => s.comLogExpired,
          'left' => s.comLogLeft,
          _ => s.comLogUnrated,
        },
      ),
      'result' => (Icons.edit_outlined, accent, s.comLogResult(_sideName(s, e['winner'] as String))),
      // Without someone it was done to: the whole game, not from a player's own page.
      'revert' when e['target'] == null => (Icons.block_rounded, danger, s.comLogVoided),
      'watch' => (Icons.login_rounded, mutedText, s.comLogWatch),
      'unwatch' => (Icons.logout_rounded, mutedText, s.comLogUnwatch),
      'close' => (Icons.cancel_outlined, danger, s.comLogClose),
      'pause' => (Icons.pause_circle_outline, danger, s.comLogPause),
      'resume' => (Icons.play_circle_outline, accent, s.comLogResume),
      'boost' => (Icons.bolt_rounded, accent, s.comLogBoost(_boostText(s, e['elo'] as int, e['xp'] as int))),
      'endBoost' => (Icons.bolt_outlined, mutedText, s.comLogBoostEnd),
      'report' => (Icons.flag_outlined, danger, s.comLogReport(target)),
      'reportClosed' => (Icons.flag_outlined, mutedText, s.comLogReportClosed(target)),
      'account' => (Icons.sports_esports_outlined, mutedText, s.comLogAccount(target, '${e['name']}')),
      'missed' => (
        Icons.person_off_outlined,
        danger,
        e['left'] == true ? s.comLogLeftEarly(target) : s.comLogMissed(target),
      ),
      _ => (Icons.shield_outlined, danger, '${_adminLabel(s, kind, role: e['role'])} · $target'),
    };
  }

  Widget _event(AppLocalizations s, _Json e) {
    final (icon, color, title) = _what(s, e);
    final kind = e['kind'];
    final scores = (e['scores'] as List?) ?? const [];
    final size = e['size'];
    final facts = [
      if (size != null) '${size}v$size',
      ?e['map'],
      if (scores.isNotEmpty) scores.join(' – '),
      if (e['voided'] == true) s.comReverted,
      if (kind == 'elo' && e['rating'] != null) s.comEloValue('${e['rating']}'),
      if (e['minutes'] != null) _span(s, e['minutes'] as int),
      if (e['until'] != null) s.comUntil(_date(e['until'] as int)),
      if (kind == 'result' && e['left'] != null) s.comResultLeft,
      if (e['reason'] != null) _reason(s, e['reason'] as String),
      if (e['offence'] != null) s.comOffence(e['offence'] as int),
      if (e['previous'] != null) s.comLogPrevious('${e['previous']}'),
      if (e['actor'] != null) s.comLogBy(_name(e['actor'])),
    ];
    final players = _rows(e['players']), changes = _rows(e['changes']), waiting = _rows(e['waiting']);
    // Not a game you played in yourself, except for the server's owner.
    final correct = canCorrect &&
        (const ['ended', 'cancelled', 'result'].contains(kind) || kind == 'revert' && e['target'] == null) &&
        e['matchId'] != null &&
        (widget.state.group?.isOwner == true ||
            !players.followedBy(changes).any((p) => p['id'] == widget.state.user?.id));
    final header = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 20, color: color),
        const SizedBox(width: 11),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
              if (facts.isNotEmpty) Text(facts.join(' · ')),
              Text(
                [_date(e['at'] as int), if (e['matchId'] != null) _short(e['matchId'])].join(' · '),
                style: _ComViewState._hint,
              ),
            ],
          ),
        ),
      ],
    );
    return _box(
      key: ValueKey(e['id']),
      players.isEmpty && changes.isEmpty && e['note'] == null
          ? header
          : _Unfold(
              header: header,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (e['note'] != null) SelectableText(e['note'] as String),
                  if (e['matchId'] != null) SelectableText(e['matchId'] as String, style: _ComViewState._hint),
                  if (waiting.isNotEmpty) Text('${s.comStaffWaiting}: ${waiting.map(_name).join(', ')}'),
                  const SizedBox(height: 8),
                  if (players.isNotEmpty)
                    _teams(players, (p) {
                      final delta = p['delta'] as int?;
                      final stats = [p['kills'], p['deaths'], p['assists']];
                      return _person(
                        p,
                        detail: [
                          if (stats.any((n) => n != null)) stats.map((n) => n ?? '–').join(' / '),
                          if (p['damage'] != null) '${s.comScoreDamage} ${p['damage']}',
                        ].join(' · '),
                        trailing: '${p['rating']}${delta == null || delta == 0 ? '' : ' (${delta > 0 ? '+' : ''}$delta)'}',
                      );
                    }),
                  for (final c in changes)
                    _person(c, detail: '${c['size']}v${c['size']}', trailing: '${c['before']} → ${c['after']}'),
                  if (correct) ...[
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        OutlinedButton.icon(
                          onPressed: () => _correct(e['matchId'] as String),
                          icon: const Icon(Icons.edit_outlined),
                          label: Text(s.comResultChange),
                        ),
                        if (e['winner'] != null && e['voided'] != true)
                          OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(foregroundColor: danger),
                            onPressed: () => _correct(e['matchId'] as String, voiding: true),
                            icon: const Icon(Icons.block_rounded),
                            label: Text(s.comVoidGame),
                          ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
    );
  }
}

class _Unfold extends StatefulWidget {
  const _Unfold({required this.header, required this.child});
  final Widget header, child;
  @override
  State<_Unfold> createState() => _UnfoldState();
}

class _UnfoldState extends State<_Unfold> {
  bool open = false;
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Semantics(
        button: true,
        expanded: open,
        child: InkWell(
          onTap: () => setState(() => open = !open),
          child: Row(
            children: [
              Expanded(child: widget.header),
              Icon(open ? Icons.expand_less_rounded : Icons.expand_more_rounded, color: mutedText),
            ],
          ),
        ),
      ),
      if (open) Padding(padding: const EdgeInsets.only(top: 10), child: widget.child),
    ],
  );
}

/// What the boost for everyone gives and how long it lasts. Pops the request.
class _BoostDialog extends StatefulWidget {
  const _BoostDialog();
  @override
  State<_BoostDialog> createState() => _BoostDialogState();
}

class _BoostDialogState extends State<_BoostDialog> {
  static const _presets = [60, 180, 1440, 2880, 10080], _longest = 30 * 1440;
  int elo = 10, xp = 2;
  final minutes = TextEditingController(text: '1440');

  @override
  void dispose() {
    minutes.dispose();
    super.dispose();
  }

  Widget _choices<T>(String title, List<T> values, String Function(T) label, bool Function(T) selected, void Function(T) pick) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: const TextStyle(fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                for (final v in values)
                  ChoiceChip(label: Text(label(v)), selected: selected(v), onSelected: (_) => setState(() => pick(v))),
              ],
            ),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    final s = context.l10n;
    final time = int.tryParse(minutes.text) ?? 0;
    final valid = (elo > 0 || xp > 1) && time >= 1 && time <= _longest;
    return AlertDialog(
      scrollable: true,
      title: Text(s.comBoostTitle),
      content: SizedBox(
        width: 420,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(s.comBoostHelp),
            const SizedBox(height: 16),
            _choices(s.comBoostEloTitle, const [0, 5, 10, 15], (n) => n == 0 ? s.comBoostNone : '+$n', (n) => n == elo, (n) => elo = n),
            _choices(s.comBoostXpTitle, const [1, 2, 3], (n) => n == 1 ? s.comBoostNone : '$n×', (n) => n == xp, (n) => xp = n),
            _choices(s.comBoostTime, _presets, (n) => _span(s, n), (n) => n == time, (n) => minutes.text = '$n'),
            TextField(
              controller: minutes,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(5)],
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(labelText: s.comMinutes, helperText: time > 0 ? _span(s, time) : null),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(s.cancel)),
        FilledButton(
          onPressed: valid ? () => Navigator.pop(context, {'action': 'boost', 'elo': elo, 'xp': xp, 'minutes': time}) : null,
          child: Text(s.comBoostStart),
        ),
      ],
    );
  }
}
