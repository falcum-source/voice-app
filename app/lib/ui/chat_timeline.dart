import 'package:flutter/widgets.dart';

import '../api.dart';
import '../message_history.dart';

const chatTimeGap = Duration(minutes: 30);

enum _Row { message, time }

// Store an integer instead of allocating a record for every loaded row.
// Decode only the rows being displayed or removed from the tail.
extension type _Entry._(int _value) {
  _Entry(_Row kind, int index) : this._(index * _Row.values.length + kind.index);
  int get index => _value ~/ _Row.values.length;
  _Row get kind => _Row.values[_value % _Row.values.length];
}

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
  ChatTimelineState createState() => ChatTimelineState();
}

// ChannelChat replaces its history for arrivals, removals and pagination.
// Typing, reactions and status updates leave those row positions intact.
class ChatTimelineState extends State<ChatTimeline> {
  late _HistoryIndex _index = _HistoryIndex(widget.messages);

  /// An optional hint for the parent while selecting messages. A network
  /// update may precede the next build, and a local row key can differ
  /// from the server ID. Always check against the latest message list.
  int? messageIndex(List<ChatMessage> current, String id) {
    final at = _index._positions[id];
    if (at == null) return null;
    final i = _index.rows[at].index;
    return i < current.length && current[i].id == id ? i : null;
  }

  @override
  void didUpdateWidget(ChatTimeline oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.messages.length != _index.length || _index.noticeChanged) {
      _index = _HistoryIndex(widget.messages);
    } else if (!identical(widget.messages, oldWidget.messages)) {
      _index = _index.replaceTail(oldWidget.messages, widget.messages);
    }
  }

  @override
  Widget build(BuildContext context) {
    final indexData = _index;
    final rows = indexData.rows;
    final messages = widget.messages;
    final divider = widget.divider;
    final dividerIndex = indexData.dividerIndex(messages, widget.firstUnread);
    final oldest = rows.length + (dividerIndex == null ? 1 : 2);
    return ListView.builder(
      controller: widget.controller,
      reverse: true,
      padding: const EdgeInsets.only(top: 8, bottom: 4),
      itemCount: oldest + 1,
      itemBuilder: (context, index) {
        if (index == 0) return widget.typing;
        if (index == oldest) return widget.oldest;
        if (index == dividerIndex) return divider;
        final shifted = dividerIndex != null && index > dividerIndex;
        final row = rows[rows.length - index + (shifted ? 1 : 0)];
        final i = row.index;
        final m = messages[i];
        return switch (row.kind) {
          _Row.message => widget.messageBuilder(i, ValueKey('row:${m.rowId}')),
          _Row.time => widget.timeBuilder(m.at, ValueKey('time:${m.rowId}')),
        };
      },
      // Preserve mounted media players when new messages shift row indices.
      findChildIndexCallback: (key) {
        if (key == divider.key) return dividerIndex;
        if (key is! ValueKey<String>) return null;
        final value = key.value;
        if (value.startsWith('row:')) return indexData.indexOf(value.substring(4), dividerIndex);
        if (value.startsWith('time:')) return indexData.indexOf(value.substring(5), dividerIndex, time: true);
        return null;
      },
    );
  }
}

class _HistoryIndex {
  // Store rows oldest first. A new message shifts every reversed list index,
  // but leaves the positions and timestamps of older messages intact.
  final rows = <_Entry>[];
  final _positions = <String, int>{};
  int length = 0;
  bool _hasTime(int position) => position > 0 && rows[position - 1].kind == _Row.time;

  // The first keystroke clears the divider. Keep it out of the stored rows
  // so moving or removing it never rebuilds the history. In the reversed
  // view it comes after the message and its optional time heading.
  int? dividerIndex(List<ChatMessage> messages, ChatMessage? first) {
    if (first == null) return null;
    final position = _positions[first.rowId];
    if (position == null || !identical(messages[rows[position].index], first)) return null;
    return rows.length - position + (_hasTime(position) ? 2 : 1);
  }

  int? indexOf(String id, int? divider, {bool time = false}) {
    final position = _positions[id];
    if (position == null || (time && !_hasTime(position))) return null;
    // Index zero in the reversed list belongs to the typing indicator.
    final index = rows.length - position + (time ? 1 : 0);
    return divider != null && index >= divider ? index + 1 : index;
  }

  // Deleted notices disappear completely, unlike deleted chat bubbles.
  final _notices = <(ChatMessage, bool, int)>[];
  bool get noticeChanged =>
      _notices.any((entry) => entry.$1.deleted != entry.$2);

  _HistoryIndex(List<ChatMessage> messages) {
    _append(messages);
  }

  _HistoryIndex replaceTail(List<ChatMessage> old, List<ChatMessage> messages) {
    var keep = sharedMessagePrefix(old, messages);
    while (keep < length && keep < messages.length && identical(old[keep], messages[keep])) {
      keep++;
    }
    // Pagination, a jump or a replacement of most of the history.
    if (keep == 0 || keep < length ~/ 2) return _HistoryIndex(messages);
    while (rows.isNotEmpty && rows.last.index >= keep) {
      final row = rows.removeLast();
      if (row.kind == _Row.message) _positions.remove(old[row.index].rowId);
    }
    while (_notices.isNotEmpty && _notices.last.$3 >= keep) {
      _notices.removeLast();
    }
    length = keep;
    _append(messages);
    return this;
  }

  // Accessing day/month/year makes the VM retain all calendar parts on
  // each DateTime. Use the offset at each instant so a DST change or a UTC
  // timestamp still gets the same local date as the displayed time.
  static int _day(DateTime at) {
    final local = at.millisecondsSinceEpoch + at.timeZoneOffset.inMilliseconds;
    return local - local % Duration.millisecondsPerDay;
  }

  void _append(List<ChatMessage> messages) {
    var before = length == 0 ? null : messages[length - 1].at;
    var previousDay = before == null ? null : _day(before);
    for (var i = length; i < messages.length; i++) {
      final m = messages[i];
      final at = m.at;
      final day = _day(at);
      final showTime = before == null || day != previousDay || at.difference(before) > chatTimeGap;
      before = at;
      previousDay = day;
      if (m.kind != null) {
        _notices.add((m, m.deleted, i));
        if (m.deleted) continue;
      }
      if (showTime) {
        rows.add(_Entry(_Row.time, i));
      }
      _positions[m.rowId] = rows.length;
      rows.add(_Entry(_Row.message, i));
    }
    length = messages.length;
  }
}
