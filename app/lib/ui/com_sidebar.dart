part of 'com_view.dart';

enum _Panel { profile, notifications, friends, dm, chat, missions, admin }

/// Keep the queue and its heartbeat mounted while reading messages or invites.
class _ComFrame extends StatefulWidget {
  const _ComFrame(
    this.state,
    this.groupId,
    this.data,
    this.mode,
    this.busy,
    this.reply,
    this.setMatchmaking,
    this.body,
  );
  final AppState state;
  final String groupId;
  final ComState? data;
  final int mode;
  final bool busy;
  final void Function(String action, String id) reply;
  final ValueChanged<bool> setMatchmaking;
  final Widget Function(Widget? controls, VoidCallback matchChat, bool wide) body;

  @override
  State<_ComFrame> createState() => _ComFrameState();
}

class _ComFrameState extends State<_ComFrame> with SingleTickerProviderStateMixin {
  late final _slide = AnimationController(vsync: this);
  late final _progress = _slide.drive(CurveTween(curve: Motion.resize));
  late final _offset = _progress.drive(Tween(begin: const Offset(1, 0), end: Offset.zero));
  late _MissionFeed _missions = _MissionFeed(widget.state, widget.groupId);
  // An unrelated count, invite or heartbeat must not rebuild the collection.
  late _ComMissions _collection = _ComMissions(_missions, () => _open(null));
  // Opening a full panel can reuse the page underneath it. Drop the
  // reference as soon as the parent updates or the layout changes.
  ({BoxConstraints space, Widget child})? _background;
  _Panel? panel;
  bool _full(_Panel? p) => p == _Panel.profile || p == _Panel.admin || p == _Panel.missions;
  bool closing = false;
  String? selected;
  User? member;

  /// What [member] was reported for, when the management page opens from a report.
  String? offence;
  // A friend's DM, shown here so that reading it doesn't leave the queue or party.
  DmChat? dm;
  int? profileMode;
  String? _read, _dismissed;
  bool _reading = false;
  // The state the party's chat was last on screen with: what it calls new has been read since.
  ComState? _partySeen;
  final _readInvites = <(String, int)>{};
  ComRoomNotice? get _notice {
    final item = widget.data?.roomNotice;
    return item?.id == _dismissed ? null : item;
  }

  bool get _unreadRoom {
    final notice = _notice;
    return notice != null && !notice.seen && notice.id != _read;
  }

  List<ComInvite> get _unreadInvites => [
    for (final i in widget.data?.invites ?? const <ComInvite>[])
      if (!i.seen && !_readInvites.contains(i.key)) i,
  ];

  Future<void> _readInbox() async {
    final id = _unreadRoom ? _notice?.id : null;
    final invites = _unreadInvites.take(100).toList();
    if (_reading || (id == null && invites.isEmpty)) return;
    _reading = true;
    try {
      // Only acknowledge the exact items on screen. Never replace live queue
      // or match data with the receipt response.
      await widget.state.api.matchmaking(widget.groupId, {
        'action': 'readNotifications',
        'matchId': ?id,
        if (invites.isNotEmpty) 'invites': [for (final i in invites) i.receipt],
      });
      if (mounted) {
        setState(() {
          if (id != null) _read = id;
          _readInvites.addAll(invites.map((i) => i.key));
        });
      }
    } catch (_) {
      // Retry with the next successful refresh while Notifications is open.
    } finally {
      _reading = false;
    }
  }

  Future<void> _shown(ComInvite invite) async {
    try {
      await widget.state.api.matchmaking(widget.groupId, {
        'action': 'inviteShown',
        'invites': [invite.receipt],
      });
    } catch (_) {
      // The local toast is still suppressed for this session.
    }
  }

  Future<void> _dismiss(ComRoomNotice notice) async {
    try {
      await widget.state.api.matchmaking(widget.groupId, {'action': 'dismissRoomNotice', 'matchId': notice.id});
      if (mounted) setState(() => _dismissed = notice.id);
    } catch (_) {
      if (mounted) showError(context, context.l10n.connectionError);
    }
  }

  ComInvite? toast;
  // Switching between Play, History and Leaderboards mustn't replay an invite.
  static final _seen = Expando<Set<(String, int)>>();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _background = null;
    _slide.duration = Motion.time(context, 280);
    _slide.reverseDuration = Motion.time(context, 224);
    if (_slide.duration == Duration.zero) {
      if (closing) panel = null;
      closing = false;
      _slide.value = panel == null ? 0 : 1;
    }
  }

  @override
  void dispose() {
    _missions.dispose();
    _slide.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(_ComFrame oldWidget) {
    super.didUpdateWidget(oldWidget);
    _background = null;
    final current = widget.data;
    final previousData = oldWidget.data;
    final me = widget.state.user?.id;
    final showingMissions = panel == _Panel.missions && !closing;
    if (!_missions.current || oldWidget.state != widget.state || oldWidget.groupId != widget.groupId) {
      _missions.dispose();
      _missions = _MissionFeed(widget.state, widget.groupId);
      _collection = _ComMissions(_missions, () => _open(null));
      if (showingMissions) _missions.prepare();
    } else if ((previousData?.match != null && current?.match == null) ||
        _ratingsChanged(previousData?.queues, current?.queues)) {
      // Read them after a game even while closed: the button shows how many have XP to claim.
      _missions.invalidate(visible: true);
    } else if (previousData != null && previousData.appearanceVersions[me] != current?.appearanceVersions[me]) {
      _missions.invalidate(visible: showingMissions);
    }
    final previousParty = previousData?.partyChatId;
    if (previousParty != null && previousParty != current?.partyChatId && selected == previousParty) {
      selected = null;
      if (panel == _Panel.chat) {
        panel = null;
        closing = false;
        _slide.reset();
      }
    }
    if (current == null || current == oldWidget.data) return;
    if (panel == _Panel.notifications && !closing) _readInbox();
    final seen = _seen[widget.state] ??= {};
    final keys = current.invites.map((i) => i.key).toSet();
    seen.retainAll(keys);
    _readInvites.retainAll(keys);
    if (!current.invites.any((i) => i.key == toast?.key && !i.seen)) toast = null;
    final fresh = current.invites.where((i) => !i.shown && !i.seen && !seen.contains(i.key)).firstOrNull;
    if (fresh != null && panel != _Panel.notifications && MediaQuery.sizeOf(context).width >= 820) {
      toast = fresh;
      _shown(fresh);
    }
    seen.addAll(keys);
    if (current.result?.showRecap == true && current.result?.matchId != oldWidget.data?.result?.matchId) {
      // A scoreboard replaces the room, even with Profile or a chat open.
      _open(null);
    }
    final previous = oldWidget.data?.match?.chatId;
    if (panel == _Panel.admin && !current.canManage) _open(null);
    if (_full(panel) && current.match != null && oldWidget.data?.match?.id != current.match!.id) {
      // Bring the room and its join deadline into view immediately.
      _open(null);
    }
    if (previous != current.match?.chatId) {
      // Don't move an active conversation (or a draft) to a different audience.
      if (previous != null && previous == selected && panel == _Panel.chat) {
        panel = null;
        closing = false;
        _slide.reset();
      }
      if (panel != _Panel.chat) selected = current.match?.chatId;
    }
  }

  void _open(_Panel? next, {String? channel, User? player, int? mode}) => setState(() {
    if (next == null) {
      if (closing || panel == null) return;
      closing = true;
      // Reverse from the current position. Reopening cancels the pending dismissal.
      _slide.reverse().then((_) {
        if (mounted && closing) {
          setState(() {
            panel = null;
            closing = false;
          });
        }
      });
      return;
    }
    closing = false;
    if (next == _Panel.missions) _missions.prepare();
    if (!_slide.isCompleted) _slide.forward();
    if (_slide.isCompleted && panel != next && (_full(next) || _full(panel))) {
      _slide.forward(from: 0);
    }
    if (next == _Panel.profile) {
      member = player == null || player.id == widget.state.user?.id
          ? null
          : widget.state.group?.memberById(player.id) ?? player;
      profileMode = mode;
      toast = null;
    }
    if (next == _Panel.admin) member = player;
    if (player == null) offence = null;
    panel = next;
    if (next == _Panel.notifications) {
      toast = null;
      _readInbox();
    }
    if (channel != null) selected = channel;
    if (next == _Panel.chat && selected == null) {
      selected =
          widget.data?.match?.chatId ??
          widget.state.group?.channels.where((c) => c.kind == 'com-chat-global').firstOrNull?.id;
    }
  });

  /// Someone a report is about: the management page for COM admins and staff, ready to time them out for [reason],
  /// else their profile.
  void _review(User user, String? reason) {
    if (widget.data?.canManage == true) {
      offence = reason;
      _open(_Panel.admin, player: user);
    } else {
      showProfile(context, widget.state, user, server: widget.state.group);
    }
  }

  /// What a chat's red number counts: every new message in your party's, else only those for you (an @mention or a
  /// reply), as the regional chats are always busy.
  int _news(TextChannel c) => c.kind != 'com-chat-party'
      ? c.mentions
      : identical(widget.data, _partySeen)
      ? 0
      : widget.data?.partyUnread ?? 0;

  Widget _button(_Panel target, IconData icon, String label, int count) {
    final active = panel == target && !closing;
    return IconButton(
      tooltip: label,
      onPressed: () => _open(active && !(target == _Panel.profile && member != null) ? null : target),
      style: IconButton.styleFrom(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        backgroundColor: active ? accent.withValues(alpha: .13) : null,
        foregroundColor: active ? accent : mutedText,
      ),
      icon: target == _Panel.profile && widget.state.user != null && MediaQuery.sizeOf(context).width >= 820
          ? Avatar(widget.state.user!.username, size: 29)
          : Badge.count(count: count, maxCount: 99, isLabelVisible: count > 0, backgroundColor: danger, child: Icon(icon, size: 22)),
    );
  }

  Widget _invite(ComInvite from, {Widget? timer}) => Padding(
    padding: const EdgeInsets.all(14),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            InkWell(
              onTap: () => _open(_Panel.profile, player: User(from.id, from.username)),
              child: Avatar(from.username, size: 36, status: widget.state.statusOf(User(from.id, from.username))),
            ),
            const SizedBox(width: 11),
            Expanded(
              child: InkWell(
                onTap: () => _open(_Panel.profile, player: User(from.id, from.username)),
                child: Text(
                  context.l10n.comInvitedYou(from.username),
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
            ),
            if (timer != null) ...[
              const SizedBox(width: 6),
              timer,
              IconButton(
                tooltip: context.l10n.close,
                icon: const Icon(Icons.close, size: 17),
                onPressed: () => setState(() => toast = null),
              ),
            ],
          ],
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 10,
          runSpacing: 4,
          children: [
            FilledButton(
              onPressed: widget.busy ? null : () => widget.reply('accept', from.id),
              child: Text(context.l10n.accept),
            ),
            TextButton(
              onPressed: widget.busy ? null : () => widget.reply('decline', from.id),
              child: Text(context.l10n.decline),
            ),
          ],
        ),
      ],
    ),
  );

  Widget _roomNotice(ComRoomNotice notice) {
    final locale = MaterialLocalizations.of(context);
    final read = notice.seen || _read == notice.id;
    final date = notice.ended == null ? null : DateTime.fromMillisecondsSinceEpoch(notice.ended!);
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            read ? Icons.done_all_rounded : Icons.meeting_room_outlined,
            color: read ? mutedText : accent,
            size: 22,
            semanticLabel: read ? context.l10n.comNoticeRead : null,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${notice.mode}  ·  ${context.l10n.comRoom}', style: const TextStyle(fontWeight: FontWeight.w700)),
                const SizedBox(height: 5),
                Text(context.l10n.comAutoFail, style: read ? const TextStyle(color: mutedText) : null),
                if (date != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    '${locale.formatShortDate(date)}  ·  ${locale.formatTimeOfDay(TimeOfDay.fromDateTime(date))}',
                    style: _ComViewState._hint,
                  ),
                ],
              ],
            ),
          ),
          IconButton(
            tooltip: context.l10n.comDismissNotice,
            onPressed: () => _dismiss(notice),
            icon: const Icon(Icons.close_rounded, size: 17),
          ),
        ],
      ),
    );
  }

  Widget _sidebar(List<TextChannel> chats, {required bool floating}) {
    final strings = context.l10n;
    final inbox = panel == _Panel.notifications;
    final direct = panel == _Panel.dm ? dm : null;
    final invites = widget.data?.invites ?? const [];
    final notice = _notice;
    final channel = chats.where((c) => c.id == selected).firstOrNull ?? chats.firstOrNull;
    String label(TextChannel c) => switch (c.kind) {
      'com-tickets' => strings.comTicketsChannel,
      'com-chat-party' => strings.comPartyChat,
      'com-chat-match' => strings.comMatchChat,
      'com-chat-eu' => strings.comEurope,
      'com-chat-na' => strings.comNorthAmerica,
      'com-chat-sa' => strings.comSouthAmerica,
      'com-chat-tr' => strings.comTurkey,
      'com-chat-asia' => strings.comAsia,
      _ => strings.comGlobal,
    };
    return Material(
      // Overlaid panels need a readable backing even on the clearest glass setting.
      color: Appearance.instance.glassy ? dialogColor : panelColor,
      elevation: floating ? 7 : 0,
      shadowColor: Colors.black38,
      clipBehavior: Clip.antiAlias,
      borderRadius: BorderRadius.circular(floating ? 18 : 0),
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(floating ? 18 : 0),
          border: floating ? Border.all(color: lineColor) : const Border(left: BorderSide(color: lineColor)),
        ),
        // The message box and the lists keep clear of the home indicator themselves.
        child: SafeArea(
          bottom: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(17, 10, 8, 8),
                child: Row(
                  children: [
                    if (direct != null)
                      IconButton(
                        tooltip: strings.back,
                        icon: const Icon(Icons.arrow_back_rounded, size: 20),
                        onPressed: () => _open(_Panel.friends),
                      ),
                    Expanded(
                      child: Text(
                        direct != null
                            ? direct.title
                            : inbox
                            ? strings.notifications
                            : panel == _Panel.friends
                            ? strings.friends
                            : strings.comChat,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                      ),
                    ),
                    IconButton(
                      tooltip: strings.close,
                      icon: const Icon(Icons.close_rounded, size: 20),
                      onPressed: () => _open(null),
                    ),
                  ],
                ),
              ),
              if (inbox) ...[
                const Divider(height: 1),
                if (invites.isEmpty && notice == null)
                  Expanded(
                    child: Center(child: Text(strings.comNoNotifications, style: _ComViewState._hint)),
                  )
                else
                  Expanded(
                    child: ListView.separated(
                      primary: false,
                      itemCount: invites.length + (notice == null ? 0 : 1),
                      itemBuilder: (_, i) => i < invites.length ? _invite(invites[i]) : _roomNotice(notice!),
                      separatorBuilder: (_, _) => const Divider(height: 1),
                    ),
                  ),
              ] else if (panel == _Panel.friends) ...[
                const Divider(height: 1),
                Expanded(
                  child: _ComFriends(
                    widget.state,
                    widget.groupId,
                    widget.data,
                    invite: widget.busy ? null : (user) => widget.reply('invite', user.id),
                    message: (chat) {
                      dm = chat;
                      _open(_Panel.dm);
                    },
                  ),
                ),
              ] else if (direct != null) ...[
                const Divider(height: 1),
                Expanded(child: _DirectMessages(widget.state, direct, key: ValueKey(direct.id))),
              ] else if (channel != null) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
                  child: PopupMenuButton<String>(
                    tooltip: strings.comServerChat,
                    position: PopupMenuPosition.under,
                    onSelected: (id) {
                      if (id == widget.data?.partyChatId || chats.any((c) => c.id == id && c.kind != 'com-chat-party')) {
                        setState(() => selected = id);
                      }
                    },
                    itemBuilder: (_) => [
                      for (final c in chats) ...[
                        if (c.kind == 'com-chat-eu') ...[
                          if (widget.data?.partyChatId == null)
                            PopupMenuItem(enabled: false, child: Text(strings.comPartyChat)),
                          const PopupMenuDivider(),
                          PopupMenuItem(
                            enabled: false,
                            height: 32,
                            child: Text(strings.comServerChat, style: _ComViewState._hint),
                          ),
                        ],
                        PopupMenuItem(
                          value: c.id,
                          child: Row(
                            children: [
                              Expanded(child: Text(label(c))),
                              if (c.id == channel.id)
                                Icon(Icons.check_rounded, color: accent, size: 18)
                              else if (_news(c) > 0)
                                Badge.count(count: _news(c), maxCount: 99, backgroundColor: danger),
                            ],
                          ),
                        ),
                      ],
                    ],
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                      decoration: BoxDecoration(
                        color: surfaceColor,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: lineColor),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            channel.kind == 'com-chat-global'
                                ? Icons.public_rounded
                                : channel.kind == 'com-chat-party'
                                ? Icons.groups_rounded
                                : channel.kind == 'com-chat-match'
                                ? Icons.sports_esports_outlined
                                : Icons.dns_outlined,
                            color: accent,
                            size: 18,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(label(channel), style: const TextStyle(fontWeight: FontWeight.w700)),
                          ),
                          const Icon(Icons.expand_more_rounded, size: 19, color: mutedText),
                        ],
                      ),
                    ),
                  ),
                ),
                // Also there during a match, when the party itself isn't on the page.
                if (channel.kind == 'com-chat-party' && widget.data?.partyVoiceId != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
                    child: _PartyVoice(widget.state, widget.groupId, widget.data!.partyVoiceId!),
                  ),
                const Divider(height: 1),
                Expanded(
                  child: channel.kind == 'com-tickets'
                      ? _ComTickets(widget.state, widget.groupId, staff: true)
                      : _Conversation(widget.state, channel, key: ValueKey(channel.id)),
                ),
              ] else
                Center(child: Text(strings.comUnavailable)),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final strings = context.l10n;
    final matchId = widget.data?.match?.chatId;
    final partyId = widget.data?.partyChatId;
    final channels = widget.state.group?.channels ?? const <TextChannel>[];
    final chats = [
      if (matchId != null)
        channels.where((c) => c.id == matchId).firstOrNull ?? TextChannel(matchId, 'match', kind: 'com-chat-match'),
      for (final c in channels) ...[
        if (c.isComChat && c.kind != 'com-chat-match' && c.kind != 'com-chat-party') c,
        if (c.kind == 'com-chat-global' && partyId != null)
          channels.where((c) => c.id == partyId).firstOrNull ?? TextChannel(partyId, 'party', kind: 'com-chat-party'),
      ],
      if (widget.data?.canReview == true) TextChannel('#tickets', strings.comTicketsChannel, kind: 'com-tickets'),
    ];
    final admin = widget.data?.canManage == true
        ? _button(
            _Panel.admin,
            Icons.admin_panel_settings_outlined,
            widget.data!.isAdmin ? strings.comAdmin : strings.comStaff,
            0,
          )
        : null;
    final profile = _button(_Panel.profile, Icons.person_outline, strings.profile, 0);
    final missions = MouseRegion(
      onEnter: (_) {
        if (panel != _Panel.missions) _missions.prepare();
      },
      child: Listener(
        onPointerDown: (_) {
          if (panel != _Panel.missions) _missions.prepare();
        },
        child: ListenableBuilder(
          listenable: _missions,
          builder: (_, _) => _button(
            _Panel.missions,
            Icons.military_tech_outlined,
            strings.comMissions,
            panel == _Panel.missions ? 0 : _missions.data?.claimable ?? 0,
          ),
        ),
      ),
    );
    final notifications = _button(
      _Panel.notifications,
      Icons.notifications_none_rounded,
      strings.notifications,
      _unreadInvites.length + (_unreadRoom ? 1 : 0),
    );
    final friends = _button(_Panel.friends, Icons.people_outline_rounded, strings.friends, 0);
    final reading = panel == _Panel.chat ? selected ?? chats.firstOrNull?.id : null;
    if (partyId != null && reading == partyId) _partySeen = widget.data;
    final chat = _button(
      _Panel.chat,
      Icons.chat_bubble_outline_rounded,
      strings.comChat,
      chats.fold<int>(0, (n, c) => n + (c.id == reading ? 0 : _news(c))),
    );
    final desktop = MediaQuery.sizeOf(context).width >= 820;
    return LayoutBuilder(
      builder: (context, space) {
        final rail = desktop && space.maxWidth >= 545;
        final full = _full(panel);
        final floating = rail && panel == _Panel.chat;
        final bodyWidth = space.maxWidth - (rail ? 58 : 0);
        final sidebarWidth = math.min(bodyWidth, desktop && !full ? (floating ? 390.0 : 366.0) : bodyWidth);
        if (!full || _background?.space != space) {
          _background = (
            space: space,
            // Only the page's contents keep clear of the status bar and the home indicator. The panels' colour
            // reaches under both.
            child: SafeArea(
              child: widget.body(
                rail
                    ? null
                    : Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [profile, notifications, friends, chat, missions, ?admin],
                      ),
                () => _open(_Panel.chat, channel: matchId),
                desktop && bodyWidth >= 720,
              ),
            ),
          );
        }
        // Slide a fixed-size layer. Resizing here laid out the drawer again
        // on every tick, while all of the incoming and outgoing cards moved.
        final side = panel == null
            ? null
            : SlideTransition(
                position: _offset,
                child: IgnorePointer(
                  ignoring: closing,
                  child: ExcludeFocus(
                    excluding: closing,
                    child: SizedBox(
                      width: sidebarWidth,
                      child: RepaintBoundary(
                        child: full
                            ? AnimateAfterTransition(
                                animation: _slide,
                                child: panel == _Panel.admin
                                    ? _ComAdmin(
                                        widget.state,
                                        widget.groupId,
                                        () => _open(null),
                                        reported: member,
                                        offence: offence,
                                        staff: widget.data?.isAdmin != true,
                                        paused: widget.data?.paused == true,
                                        setMatchmaking: widget.busy ? null : widget.setMatchmaking,
                                      )
                                    : panel == _Panel.missions
                                    ? _collection
                                    : _ComProfile(
                                        widget.state,
                                        widget.groupId,
                                        widget.data,
                                        profileMode ?? widget.mode,
                                        () => _open(null),
                                        member: member,
                                        key: ValueKey(member?.id),
                                      ),
                              )
                            : TweenAnimationBuilder<double>(
                                key: ValueKey(panel),
                                duration: Motion.time(context, 180),
                                curve: Motion.resize,
                                tween: Tween(begin: 0, end: 1),
                                builder: (_, value, child) => Opacity(opacity: value, child: child),
                                child: floating
                                    ? SafeArea(
                                        minimum: const EdgeInsets.all(12),
                                        child: _sidebar(chats, floating: true),
                                      )
                                    : _sidebar(chats, floating: false),
                              ),
                      ),
                    ),
                  ),
                ),
              );
        return PopScope(
          canPop: panel == null,
          onPopInvokedWithResult: (popped, _) {
            if (!popped && panel != null) _open(null);
          },
          child: Stack(
            fit: StackFit.expand,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        FadeTransition(
                          opacity: full ? ReverseAnimation(_progress) : kAlwaysCompleteAnimation,
                          child: ExcludeFocus(
                            excluding: side != null,
                            child: TickerMode(
                              enabled: !full,
                              child: RepaintBoundary(child: _background!.child),
                            ),
                          ),
                        ),
                        if (side != null) ...[
                          GestureDetector(
                            onTap: () => _open(null),
                            child: FadeTransition(
                              opacity: _progress,
                              child: ColoredBox(
                                color: rail && (panel == _Panel.notifications || panel == _Panel.friends || panel == _Panel.dm)
                                    ? Colors.transparent
                                    : floating
                                    ? Colors.black12
                                    : Colors.black45,
                              ),
                            ),
                          ),
                          ClipRect(
                            child: Align(alignment: Alignment.topRight, child: side),
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (rail)
                    Container(
                      width: 58,
                      decoration: BoxDecoration(
                        color: panelColor,
                        border: const Border(left: BorderSide(color: lineColor)),
                      ),
                      child: SafeArea(
                        child: SingleChildScrollView(
                          primary: false,
                          child: Column(
                            children: [
                              const SizedBox(height: 12),
                              profile,
                              const SizedBox(height: 12),
                              notifications,
                              const SizedBox(height: 9),
                              friends,
                              const SizedBox(height: 9),
                              chat,
                              const SizedBox(height: 9),
                              missions,
                              if (admin != null) ...[const SizedBox(height: 9), admin],
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              if (desktop && toast != null && space.maxWidth > 350)
                Positioned(
                  right: rail ? 72 : 14,
                  bottom: 16 + MediaQuery.paddingOf(context).bottom,
                  width: math.min(376, space.maxWidth - 90),
                  child: _InviteToast(
                    key: ValueKey(toast!.key),
                    duration: Duration(milliseconds: math.min(10000, toast!.remainingMs)),
                    close: () => setState(() => toast = null),
                    card: (timer) => _invite(toast!, timer: timer),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _Conversation extends StatefulWidget {
  const _Conversation(this.state, this.channel, {super.key});
  final AppState state;
  final TextChannel channel;
  @override
  State<_Conversation> createState() => _ConversationState();
}

// The chat often stays open beside Play for a whole game while its player is in Critical Ops, on their phone or in
// another window. What arrives then isn't seen until they're back: they touched the mouse or keyboard lately (on a
// phone the chat fills the screen, which turns itself off), and no other page or the in-game chat is in front.
class _ConversationState extends State<_Conversation> {
  late final chat = ChannelChat(
    widget.state.api,
    widget.channel.id,
    channelName: widget.channel.name,
    myId: widget.state.user!.id,
    myName: widget.state.user!.username,
    live: widget.state.live,
  )..watched = () => _here && _onTop && GameChat.keysAreFor(context);
  final _pc = defaultTargetPlatform != TargetPlatform.android && defaultTargetPlatform != TargetPlatform.iOS;
  bool _here = true, _touched = true, _onTop = true;
  Timer? _away;

  @override
  void initState() {
    super.initState();
    if (!_pc) return;
    WidgetsBinding.instance.pointerRouter.addGlobalRoute(_pointer);
    HardwareKeyboard.instance.addHandler(_key);
    // Away after 20 to 40 seconds without either.
    _away = Timer.periodic(const Duration(seconds: 20), (_) {
      _here = _touched;
      _touched = false;
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _onTop = ModalRoute.isCurrentOf(context) ?? true;
    chat.markRead();
  }

  // A click also counts when they were here already: it may have come from the in-game chat's window.
  void _pointer(PointerEvent event) => _back(event is PointerDownEvent);
  bool _key(KeyEvent _) {
    _back();
    return false;
  }

  void _back([bool click = false]) {
    _touched = true;
    if (_here && !click) return;
    _here = true;
    chat.markRead();
  }

  @override
  void deactivate() {
    chat.markRead();
    super.deactivate();
  }

  @override
  void dispose() {
    if (_pc) {
      _away?.cancel();
      WidgetsBinding.instance.pointerRouter.removeGlobalRoute(_pointer);
      HardwareKeyboard.instance.removeHandler(_key);
    }
    chat.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      ChatView(widget.state, chat, showHeader: false, showCall: false, key: ObjectKey(chat));
}

class _DirectMessages extends StatefulWidget {
  const _DirectMessages(this.state, this.dm, {super.key});
  final AppState state;
  final DmChat dm;
  @override
  State<_DirectMessages> createState() => _DirectMessagesState();
}

class _DirectMessagesState extends State<_DirectMessages> {
  late final ChannelChat chat;

  @override
  void initState() {
    super.initState();
    chat = widget.state.openBeside(widget.dm);
  }

  @override
  void dispose() {
    widget.state.closeBeside(chat);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      ChatView(widget.state, chat, showHeader: false, showCall: false, key: ObjectKey(chat));
}

class _InviteToast extends StatefulWidget {
  const _InviteToast({super.key, required this.duration, required this.close, required this.card});
  final Duration duration;
  final VoidCallback close;
  final Widget Function(Widget timer) card;
  @override
  State<_InviteToast> createState() => _InviteToastState();
}

class _InviteToastState extends State<_InviteToast> with SingleTickerProviderStateMixin {
  late final clock = AnimationController(
    vsync: this,
    duration: widget.duration,
    animationBehavior: AnimationBehavior.preserve,
  );
  @override
  void initState() {
    super.initState();
    clock.forward().then((_) {
      if (mounted) widget.close();
    });
  }

  @override
  void dispose() {
    clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final animate = Motion.time(context, 250) != Duration.zero;
    return AnimatedBuilder(
      animation: clock,
      child: Material(
        elevation: 14,
        clipBehavior: Clip.antiAlias,
        color: dialogColor,
        shape: RoundedRectangleBorder(
          side: BorderSide(color: accent.withValues(alpha: .5)),
          borderRadius: BorderRadius.circular(16),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            widget.card(
              AnimatedBuilder(
                animation: clock,
                builder: (_, _) => Text(
                  context.l10n.comSeconds('${((1 - clock.value) * clock.duration!.inMilliseconds / 1000).ceil()}'),
                  style: TextStyle(
                    color: accent,
                    fontWeight: FontWeight.w700,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ),
            AnimatedBuilder(
              animation: clock,
              builder: (_, _) => LinearProgressIndicator(
                minHeight: 3,
                value: 1 - clock.value,
                backgroundColor: lineColor,
                color: accent,
              ),
            ),
          ],
        ),
      ),
      builder: (_, child) {
        final opacity = animate
            ? Curves.easeOutCubic.transform((math.min(clock.value, 1 - clock.value) * 36).clamp(0, 1))
            : 1.0;
        return Transform.translate(
          offset: Offset(28 * (1 - opacity), 10 * (1 - opacity)),
          child: Opacity(opacity: opacity, child: child),
        );
      },
    );
  }
}
