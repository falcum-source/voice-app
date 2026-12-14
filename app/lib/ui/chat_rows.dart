import 'package:flutter/foundation.dart';

import '../api.dart';

const chatTimeGap = Duration(minutes: 30);

bool sameChatDay(DateTime a, DateTime b) => a.year == b.year && a.month == b.month && a.day == b.day;

enum ChatRowKind { message, time, unread }

/// Index for the reversed list. Only visible rows need widgets and action callbacks.
/// ChannelChat replaces its message list on insert, removal and refresh. Edits and
/// reactions don't change the order, so we can reuse the index across those updates.
class ChatRows {
  ChatRows(this.messages, this.firstUnread, Key unreadKey) {
    for (var i = messages.length - 1; i >= 0; i--) {
      final m = messages[i];
      if (m.kind == null || !m.deleted) {
        if (m.mine && !m.deleted && m.kind == null) myNewest ??= m;
        _add(i, ChatRowKind.message, ValueKey('row:${m.id}'));
        final prev = i > 0 ? messages[i - 1] : null;
        if (prev == null || m.at.difference(prev.at) > chatTimeGap || !sameChatDay(prev.at, m.at)) {
          _add(i, ChatRowKind.time, ValueKey('time:${m.id}'));
        }
      }
      if (identical(m, firstUnread)) _add(i, ChatRowKind.unread, unreadKey);
    }
  }

  final List<ChatMessage> messages;
  final ChatMessage? firstUnread;
  ChatMessage? myNewest;
  final rows = <({int index, ChatRowKind kind, Key key})>[];
  final _positions = <Key, int>{};

  void _add(int index, ChatRowKind kind, Key key) {
    rows.add((index: index, kind: kind, key: key));
    // The typing indicator occupies list position zero.
    _positions[key] = rows.length;
  }

  int? positionOf(Key key) => _positions[key];
}
