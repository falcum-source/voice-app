part of 'com_view.dart';

enum _Panel { notifications, chat }

/// Keep the queue and its heartbeat mounted while reading messages or invites.
class _ComFrame extends StatefulWidget {
  const _ComFrame(this.state, this.data, this.busy, this.reply, this.body);
  final AppState state;
  final ComState? data;
  final bool busy;
  final void Function(String action, String id) reply;
  final Widget Function(Widget? controls, VoidCallback matchChat, bool wide) body;

  @override
  State<_ComFrame> createState() => _ComFrameState();
}

class _ComFrameState extends State<_ComFrame> {
  _Panel? panel;
  String? selected;
  ComInvite? toast;
  // Switching between Play, History and Leaderboards mustn't replay an invite.
  static final _seen = Expando<Set<(String, int)>>();

  @override
  void didUpdateWidget(_ComFrame oldWidget) {
    super.didUpdateWidget(oldWidget);
    final current = widget.data;
    if (current == null || current == oldWidget.data) return;
    final seen = _seen[widget.state] ??= {};
    final keys = current.invites.map((i) => i.key).toSet();
    seen.retainAll(keys);
    if (!keys.contains(toast?.key)) toast = null;
    final fresh = current.invites.where((i) => !seen.contains(i.key)).firstOrNull;
    if (fresh != null && panel != _Panel.notifications) toast = fresh;
    seen.addAll(keys);
    final previous = oldWidget.data?.match?.chatId;
    if (previous != current.match?.chatId) {
      // Don't move an active conversation (or a draft) to a different audience.
      if (previous != null && previous == selected && panel == _Panel.chat) panel = null;
      if (panel != _Panel.chat) selected = current.match?.chatId;
    }
  }

  void _open(_Panel? next, {String? channel}) => setState(() {
    panel = next;
    if (next == _Panel.notifications) toast = null;
    if (channel != null) selected = channel;
    if (next == _Panel.chat && selected == null) {
      selected =
          widget.data?.match?.chatId ??
          widget.state.group?.channels.where((c) => c.kind == 'com-chat-global').firstOrNull?.id;
    }
  });

  Widget _button(_Panel target, IconData icon, String label, int count) {
    final active = panel == target;
    return IconButton(
      tooltip: label,
      onPressed: () => _open(active ? null : target),
      style: IconButton.styleFrom(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        backgroundColor: active ? accent.withValues(alpha: .13) : null,
        foregroundColor: active ? accent : mutedText,
      ),
      icon: Badge.count(count: count, isLabelVisible: count > 0, backgroundColor: danger, child: Icon(icon, size: 22)),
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
            Avatar(from.username, size: 36, status: widget.state.statusOf(User(from.id, from.username))),
            const SizedBox(width: 11),
            Expanded(
              child: Text(
                context.l10n.comInvitedYou(from.username),
                style: const TextStyle(fontWeight: FontWeight.w600),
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

  Widget _sidebar(List<TextChannel> chats) {
    final strings = context.l10n;
    final inbox = panel == _Panel.notifications;
    final invites = widget.data?.invites ?? const [];
    final channel = chats.where((c) => c.id == selected).firstOrNull ?? chats.firstOrNull;
    String label(TextChannel c) => switch (c.kind) {
      'com-chat-match' => strings.comMatchChat,
      'com-chat-eu' => strings.comEurope,
      'com-chat-na' => strings.comNorthAmerica,
      'com-chat-sa' => strings.comSouthAmerica,
      'com-chat-tr' => strings.comTurkey,
      'com-chat-asia' => strings.comAsia,
      _ => strings.comGlobal,
    };
    return Material(
      color: panelColor,
      child: DecoratedBox(
        decoration: const BoxDecoration(
          border: Border(left: BorderSide(color: lineColor)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(17, 10, 8, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      inbox ? strings.notifications : strings.comChat,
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
              if (invites.isEmpty)
                Expanded(
                  child: Center(child: Text(strings.comInboxEmpty, style: _ComViewState._hint)),
                )
              else
                Expanded(
                  child: ListView.separated(
                    itemCount: invites.length,
                    itemBuilder: (_, i) => _invite(invites[i]),
                    separatorBuilder: (_, _) => const Divider(height: 1),
                  ),
                ),
            ] else if (channel != null) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
                child: PopupMenuButton<String>(
                  tooltip: strings.comServerChat,
                  position: PopupMenuPosition.under,
                  onSelected: (id) => setState(() => selected = id),
                  itemBuilder: (_) => [
                    for (final c in chats) ...[
                      if (c.kind == 'com-chat-eu') ...[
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
                            else if (c.unread > 0)
                              Badge.count(count: c.unread),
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
              const Divider(height: 1),
              Expanded(child: _Conversation(widget.state, channel, key: ValueKey(channel.id))),
            ] else
              Center(child: Text(strings.comUnavailable)),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final strings = context.l10n;
    final matchId = widget.data?.match?.chatId;
    final channels = widget.state.group?.channels ?? const <TextChannel>[];
    final chats = [
      if (matchId != null)
        channels.where((c) => c.id == matchId).firstOrNull ?? TextChannel(matchId, 'match', kind: 'com-chat-match'),
      for (final c in channels)
        if (c.isComChat && c.kind != 'com-chat-match') c,
    ];
    final notifications = _button(
      _Panel.notifications,
      Icons.notifications_none_rounded,
      strings.notifications,
      widget.data?.invites.length ?? 0,
    );
    final chat = _button(
      _Panel.chat,
      Icons.chat_bubble_outline_rounded,
      strings.comChat,
      chats.fold<int>(
        0,
        (n, c) => n + (panel == _Panel.chat && c.id == (selected ?? chats.firstOrNull?.id) ? 0 : c.unread),
      ),
    );
    final desktop = MediaQuery.sizeOf(context).width >= 820;
    return LayoutBuilder(
      builder: (context, space) {
        final rail = desktop && space.maxWidth >= 545;
        final dock = rail && space.maxWidth >= 1000;
        final sidebarWidth = math.min(space.maxWidth - (rail ? 58 : 0), desktop ? 366.0 : space.maxWidth);
        final side = panel == null ? null : SizedBox(width: sidebarWidth, child: _sidebar(chats));
        final bodyWidth = space.maxWidth - (rail ? 58 : 0) - (dock && side != null ? sidebarWidth : 0);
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
                        widget.body(
                          rail ? null : Row(mainAxisSize: MainAxisSize.min, children: [notifications, chat]),
                          () => _open(_Panel.chat, channel: matchId),
                          desktop && bodyWidth >= 720,
                        ),
                        if (!dock && side != null) ...[
                          GestureDetector(
                            onTap: () => _open(null),
                            child: const ColoredBox(color: Colors.black45),
                          ),
                          Align(alignment: Alignment.centerRight, child: side),
                        ],
                      ],
                    ),
                  ),
                  if (dock && side != null) side,
                  if (rail)
                    Container(
                      width: 58,
                      decoration: BoxDecoration(
                        color: panelColor,
                        border: const Border(left: BorderSide(color: lineColor)),
                      ),
                      child: Column(
                        children: [const SizedBox(height: 15), notifications, const SizedBox(height: 9), chat],
                      ),
                    ),
                ],
              ),
              if (desktop && toast != null && space.maxWidth > 350)
                Positioned(
                  right: rail ? 72 : 14,
                  bottom: 16,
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

class _ConversationState extends State<_Conversation> {
  late final chat = ChannelChat(
    widget.state.api,
    widget.channel.id,
    channelName: widget.channel.name,
    myId: widget.state.user!.id,
    myName: widget.state.user!.username,
    live: widget.state.live,
  );
  @override
  void dispose() {
    chat.markRead();
    chat.dispose();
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
        color: surfaceColor,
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
