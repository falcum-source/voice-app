// Your DMs, and your servers' channels, in a small box shaped like a phone: on a stream watched full screen
// (screen_share.dart), and in the Windows app over a game, opened with its shortcut (game_overlay.dart).
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../api.dart' show DmChat;
import '../main.dart' show AppScope;
import '../state.dart' show AppState;
import 'chat_view.dart' show ChatView;
import 'custom_emoji.dart' show ServerAvatar;
import 'dms_view.dart' show DmAvatar, DmList, newMessage;
import 'home_screen.dart' show channelIcon;
import 'theme.dart';

/// What's open in a [PhoneChatBox], kept by its owner so it's still open when the box comes back: the DM, or the
/// Servers tab, the server picked there (its channels listed) and the channel open from it.
class ChatBoxPlace {
  DmChat? dm;
  bool servers = false;
  String? serverId;
  String? channelId;
}

class PhoneChatBox extends StatefulWidget {
  const PhoneChatBox({
    super.key,
    required this.size,
    required this.place,
    required this.small,
    required this.onMinimize,
    required this.onRestore,
    required this.onClose,
    this.onDrag,
    this.onDragStart,
    this.fillsWindow = false,
  });

  final Size size;
  final ChatBoxPlace place;

  /// Shrunk to a pill: who you're texting, and unread messages ([onRestore] when tapped).
  final bool small;

  /// Minimize (and Escape).
  final VoidCallback onMinimize;
  final VoidCallback onRestore;
  final VoidCallback onClose;

  /// Its top bar (or pill) dragged.
  final GestureDragUpdateCallback? onDrag;
  final GestureDragStartCallback? onDragStart;

  /// The whole window is the box (over a game): square edges, no shadow.
  final bool fillsWindow;

  @override
  State<PhoneChatBox> createState() => _PhoneChatBoxState();
}

class _PhoneChatBoxState extends State<PhoneChatBox> {
  String? _loadingServer;

  Future<void> _openServer(AppState state, String id) async {
    setState(() {
      widget.place
        ..serverId = id
        ..channelId = null;
      _loadingServer = id;
    });
    try {
      await state.openGroup(id);
    } catch (_) {
      // The selected server stays in the box with a Retry button, or Back to the server list.
    } finally {
      if (mounted && _loadingServer == id) setState(() => _loadingServer = null);
    }
  }

  Widget _missingServer(AppState state, String id) {
    if (_loadingServer == id) return const Center(child: CircularProgressIndicator());
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('Couldn’t open this server.', textAlign: TextAlign.center),
            const SizedBox(height: 8),
            FilledButton(onPressed: () => _openServer(state, id), child: const Text('Retry')),
          ],
        ),
      ),
    );
  }

  // Your DMs in a small box shaped like a phone, in a corner over the stream: your conversations, and one opened in
  // it (Back to the list). Opening one opens it in the app too, so it's there once full screen closes. Minimize
  // shrinks it to a pill (who you're texting, and unread messages); tapping that brings the box back.
  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final box = widget.size;
    final place = widget.place;
    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.escape): widget.onMinimize},
      child: ListenableBuilder(
        listenable: state,
        builder: (context, _) {
          final chat = state.chat;
          final dm = place.dm;
          // A DM, or a server's text channel, open in the box (while it's still the one open in the app).
          final dmChat = dm != null && chat != null && chat.channelId == dm.channelId ? chat : null;
          final channelChat = dmChat == null && place.channelId != null && chat?.channelId == place.channelId ? chat : null;
          final group = state.group?.id == place.serverId ? state.group : null;
          final channel = channelChat == null ? null : group?.channels.where((c) => c.id == place.channelId).firstOrNull;
          final pickingChannel = dmChat == null && channelChat == null && place.servers && place.serverId != null;
          if (widget.small) {
            return _chatPill(
              state,
              dmChat != null
                  ? DmAvatar(dm!, myId: state.user?.id ?? '', size: 28)
                  : channelChat != null && group != null
                  ? ServerAvatar(group.id, group.name, icon: group.icon, size: 28)
                  : null,
              dmChat != null
                  ? dm!.title
                  : channelChat != null
                  ? '#${channel?.name ?? channelChat.channelName}'
                  : place.servers
                  ? 'Servers'
                  : 'Messages',
            );
          }
          // The top bar: Back and what's open, or the tabs; then Minimize and Close.
          final List<Widget> top;
          if (dmChat != null) {
            top = [
              IconButton(
                tooltip: 'All messages',
                icon: const Icon(Icons.arrow_back_rounded),
                onPressed: () => setState(() => place.dm = null),
              ),
              DmAvatar(dm!, myId: state.user?.id ?? '', size: 28),
              const SizedBox(width: 8),
              Expanded(child: _boxTitle(dm.title)),
            ];
          } else if (channelChat != null || pickingChannel) {
            top = [
              IconButton(
                tooltip: channelChat != null ? 'All channels' : 'All servers',
                icon: const Icon(Icons.arrow_back_rounded),
                onPressed: () => setState(() => channelChat != null ? place.channelId = null : place.serverId = null),
              ),
              if (group != null) ...[
                ServerAvatar(group.id, group.name, icon: group.icon, size: 28),
                const SizedBox(width: 8),
              ],
              Expanded(
                child: _boxTitle(
                  channelChat != null ? '#${channel?.name ?? channelChat.channelName}' : (group?.name ?? (_loadingServer == null ? 'Server' : 'Loading…')),
                ),
              ),
            ];
          } else {
            top = [
              const SizedBox(width: 8),
              _tab('Messages', !place.servers, () => setState(() => place.servers = false)),
              _tab('Servers', place.servers, () => setState(() => place.servers = true)),
              const Spacer(),
              if (!place.servers)
                IconButton(
                  tooltip: 'New message or group chat',
                  icon: const Icon(Icons.edit_square, size: 20),
                  onPressed: () => newMessage(context, state),
                ),
            ];
          }
          final Widget body;
          if (dmChat != null) {
            body = ChatView(state, dmChat, showHeader: false, showCall: false, key: ObjectKey(dmChat));
          } else if (channelChat != null) {
            body = ChatView(state, channelChat, showHeader: false, showCall: false, key: ObjectKey(channelChat));
          } else if (pickingChannel) {
            body = group == null
                ? _missingServer(state,place.serverId!)
                : group.channels.isEmpty
                ? const Center(child: Text('No text channels here.',style: TextStyle(color:mutedText)))
                : ListView(
                    padding: const EdgeInsets.all(8),
                    children: [
                      for (final c in group.channels)
                        _boxRow(
                          leading: Icon(channelIcon(c), color: mutedText, size: 20),
                          title: c.name,
                          unread: c.mentions > 0 ? c.mentions : 0,
                          bold: c.unread > 0,
                          onTap: () {
                            state.openChannel(c);
                            setState(() => place.channelId = c.id);
                          },
                        ),
                    ],
                  );
          } else if (place.servers) {
            body = state.groups.isEmpty
                ? const Center(
                    child: Text("You're not in any servers yet.", style: TextStyle(color: mutedText)),
                  )
                : ListView(
                    padding: const EdgeInsets.all(8),
                    children: [
                      // In the server list's order (folders' servers in their place).
                      for (final g in state.rail.expand((e) => e.servers))
                        _boxRow(
                          leading: ServerAvatar(g.id, g.name, icon: g.icon, size: 34),
                          title: g.name,
                          unread: g.mentions,
                          bold: g.unread,
                          onTap: () => _openServer(state,g.id),
                        ),
                    ],
                  );
          } else {
            body = DmList(
              state,
              showHeader: false,
              onOpen: (dm) {
                state.openDmChat(dm);
                setState(() => place.dm = dm);
              },
            );
          }
          return Container(
            width: box.width,
            height: box.height,
            decoration: BoxDecoration(
              color: const Color(0xF0111215),
              // Filling a window of its own (over a game) it has the window's edges, not a phone's.
              border: widget.fillsWindow ? null : Border.all(color: Colors.white.withValues(alpha: .12), width: 1.5),
              borderRadius: widget.fillsWindow ? null : BorderRadius.circular(28),
              boxShadow: widget.fillsWindow
                  ? null
                  : const [BoxShadow(color: Colors.black54, blurRadius: 24, offset: Offset(0, 8))],
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Its top bar moves the box around the stream.
                MouseRegion(
                  cursor: SystemMouseCursors.move,
                  child: GestureDetector(
                    onPanStart: widget.onDragStart,
                    onPanUpdate: widget.onDrag,
                    child: Container(
                      height: 56,
                      padding: const EdgeInsets.only(left: 6, right: 4, top: 4),
                      decoration: BoxDecoration(
                        border: Border(bottom: BorderSide(color: Colors.white.withValues(alpha: .08))),
                      ),
                      child: Row(
                        children: [
                          ...top,
                          IconButton(
                            tooltip: 'Minimize',
                            icon: const Icon(Icons.minimize_rounded),
                            onPressed: widget.onMinimize,
                          ),
                          IconButton(
                            tooltip: 'Close',
                            icon: const Icon(Icons.close_rounded),
                            onPressed: widget.onClose,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                Expanded(
                  child: MotionIn(
                    change: (place.servers, place.serverId, dmChat?.channelId, channelChat?.channelId),
                    onMount: false,
                    child: body,
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _boxTitle(String text) =>
      Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700));

  // Messages or Servers at the top of the box.
  Widget _tab(String label, bool on, VoidCallback onTap) {
    final compact = widget.size.width < 400 || MediaQuery.textScalerOf(context).scale(14) > 15;
    if (compact) {
      return Semantics(
        label: label,
        button: true,
        selected: on,
        onTap: onTap,
        excludeSemantics: true,
        child: IconButton(
        tooltip: label,
        isSelected: on,
        onPressed: onTap,
        style: IconButton.styleFrom(backgroundColor:on ? cardColor : null, foregroundColor:on ? Colors.white : mutedText),
        icon: Icon(label == 'Messages' ? Icons.chat_bubble_outline_rounded : Icons.dns_outlined),
      ));
    }
    return Padding(
    padding: const EdgeInsets.only(right: 4),
    child: MotionSurface(
      color: on ? cardColor : Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          child: Text(
            label,
            style: TextStyle(fontWeight: FontWeight.w700, color: on ? Colors.white : mutedText),
          ),
        ),
      ),
    ),
    );
  }

  // A server or channel in the box's lists: its picture or sign, name (bold while unread) and @mentions.
  Widget _boxRow({
    required Widget leading,
    required String title,
    required int unread,
    required bool bold,
    required VoidCallback onTap,
  }) => Material(
    color: Colors.transparent,
    borderRadius: BorderRadius.circular(8),
    child: InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
        child: Row(
          children: [
            leading,
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontWeight: bold ? FontWeight.w700 : FontWeight.w500,
                  color: bold ? Colors.white : mutedText,
                ),
              ),
            ),
            if (unread > 0)
              Badge(label: Text(unread > 99 ? '99+' : '$unread'), backgroundColor: danger, textColor: Colors.white),
          ],
        ),
      ),
    ),
  );

  // The chat box minimized: what's open in it (or Messages, Servers), and how many DMs you haven't read.
  Widget _chatPill(AppState state, Widget? picture, String title) {
    final unread = state.dmUnread;
    // Dragged, it moves (with the box it opens into); tapped, it opens.
    return GestureDetector(
      onPanStart: widget.onDragStart,
      onPanUpdate: widget.onDrag,
      child: Material(
        color: const Color(0xF0111215),
        shape: StadiumBorder(side: BorderSide(color: Colors.white.withValues(alpha: .12), width: 1.5)),
        elevation: 6,
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: widget.onRestore,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(8, 6, 4, 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                picture ?? const Padding(padding: EdgeInsets.all(4), child: Icon(Icons.chat_bubble_rounded, size: 20)),
                const SizedBox(width: 8),
                Flexible(child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 180),
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                )),
                if (unread > 0) ...[
                  const SizedBox(width: 8),
                  Badge(label: Text(unread > 99 ? '99+' : '$unread'), backgroundColor: danger, textColor: Colors.white),
                ],
                IconButton(
                  tooltip: 'Close',
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.close_rounded, size: 18),
                  onPressed: widget.onClose,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
