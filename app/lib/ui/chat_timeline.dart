import 'package:flutter/widgets.dart';

import '../api.dart';

const chatTimeGap = Duration(minutes: 30);

enum _Row { message, time, unread }

/// Index the reversed history once, then construct bubbles only near the viewport.
class ChatTimeline extends StatefulWidget {
  const ChatTimeline({
    super.key,
    required this.messages,
    required this.controller,
    required this.firstUnread,
    required this.divider,
    required this.typing,
    required this.oldest,
    required this.messageBuilder,
    required this.timeBuilder,
  });

  final List<ChatMessage> messages;
  final ScrollController controller;
  final ChatMessage? firstUnread;
  final Widget divider;
  final Widget typing;
  final Widget oldest;
  final Widget Function(int index, Key key) messageBuilder;
  final Widget Function(DateTime time, Key key) timeBuilder;

  @override
  State<ChatTimeline> createState() => _ChatTimelineState();
}

// ChannelChat replaces its history for arrivals, removals and pagination.
// Typing, reactions and status updates leave those row positions intact.
class _ChatTimelineState extends State<ChatTimeline> {
  late _HistoryIndex _index = _HistoryIndex(
    widget.messages,
    widget.firstUnread,
  );

  @override
  void didUpdateWidget(ChatTimeline old) {
    super.didUpdateWidget(old);
    if (!identical(widget.messages, old.messages) ||
        widget.messages.length != _index.length ||
        _index.noticeChanged ||
        !identical(widget.firstUnread, old.firstUnread)) {
      _index = _HistoryIndex(widget.messages, widget.firstUnread);
    }
  }

  @override
  Widget build(BuildContext context) {
    final indexData = _index;
    final rows = indexData.rows;
    final positions = indexData.positions;
    final messages = widget.messages;
    final divider = widget.divider;
    return ListView.builder(
      controller: widget.controller,
      reverse: true,
      padding: const EdgeInsets.only(top: 8, bottom: 4),
      itemCount: rows.length + 2,
      itemBuilder: (context, index) {
        if (index == 0) return widget.typing;
        if (index == rows.length + 1) return widget.oldest;
        final (kind, i) = rows[index - 1];
        final m = messages[i];
        return switch (kind) {
          _Row.message => widget.messageBuilder(i, ValueKey('row:${m.rowId}')),
          _Row.time => widget.timeBuilder(m.at, ValueKey('time:${m.rowId}')),
          _Row.unread => divider,
        };
      },
      // Preserve mounted media players when new messages shift row indices.
      findChildIndexCallback: (key) {
        if (key == divider.key) return indexData.dividerIndex;
        if (key is! ValueKey<String>) return null;
        final value = key.value;
        if (value.startsWith('row:')) return positions[value.substring(4)];
        if (!value.startsWith('time:')) return null;
        final position = positions[value.substring(5)];
        if (position == null ||
            position >= rows.length ||
            rows[position].$1 != _Row.time) {
          return null;
        }
        return position + 1;
      },
    );
  }
}

class _HistoryIndex {
  final rows = <(_Row, int)>[];
  final positions = <String, int>{};
  final int length;
  int? dividerIndex;

  // Deleted notices disappear completely, unlike deleted chat bubbles.
  final _notices = <(ChatMessage, bool)>[];
  bool get noticeChanged =>
      _notices.any((entry) => entry.$1.deleted != entry.$2);

  _HistoryIndex(List<ChatMessage> messages, ChatMessage? firstUnread)
    : length = messages.length {
    // Index zero belongs to the typing indicator. A timestamp, when present,
    // immediately follows its message in reverse order.
    for (var i = messages.length - 1; i >= 0; i--) {
      final m = messages[i];
      if (m.kind != null) {
        _notices.add((m, m.deleted));
        if (m.deleted) continue;
      }
      positions[m.rowId] = rows.length + 1;
      rows.add((_Row.message, i));
      final before = i == 0 ? null : messages[i - 1].at;
      final at = m.at;
      if (before == null ||
          at.difference(before) > chatTimeGap ||
          before.day != at.day ||
          before.month != at.month ||
          before.year != at.year) {
        rows.add((_Row.time, i));
      }
      if (identical(m, firstUnread)) {
        dividerIndex = rows.length + 1;
        rows.add((_Row.unread, i));
      }
    }
  }
}
