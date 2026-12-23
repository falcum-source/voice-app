import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import '../api.dart';
import '../message_history.dart';
import 'motion.dart';
import 'swipe_back.dart' show RowsAhead;

const chatTimeGap = Duration(minutes: 30);

enum _Row { message, time }

// Store an integer instead of allocating a record for every loaded row.
// Decode only the rows being displayed or removed from the tail.
extension type _Entry._(int _value) {
  _Entry(_Row kind, int index) : this._(index * _Row.values.length + kind.index);
  int get index => _value ~/ _Row.values.length;
  _Row get kind => _Row.values[_value % _Row.values.length];
}

/// Keeps the messages where they are while you read higher up in a chat. The list is measured from its bottom, so a
/// message that comes in there, the typing row or a picture that loads below what you see would push all of it up.
class ReadingScrollController extends ScrollController {
  ReadingScrollController() : super(keepScrollOffset: false);

  /// This close to the bottom you follow the newest messages.
  static const atBottom = 50.0;

  @override
  ScrollPosition createScrollPosition(ScrollPhysics physics, ScrollContext context, ScrollPosition? oldPosition) =>
      _ReadingPosition(physics: physics, context: context, oldPosition: oldPosition);
}

class _ReadingPosition extends ScrollPositionWithSingleContext {
  _ReadingPosition({required super.physics, required super.context, super.oldPosition})
    : super(keepScrollOffset: false);

  /// The rows on screen after the last layout, from the bottom up: how far from the end of the list each was, and
  /// which row of the list it is. The first one still there stays where it is; the others are for when that one is gone
  /// (deleted, or the "New messages" line). And where the view was then.
  var _seen = const <({RenderBox row, double at, int index})>[];
  double _seenFrom = 0;
  RenderSliverMultiBoxAdaptor? _list;
  bool _reading = false;
  bool _toEnd = false;
  double _start = 0;
  int _rounds = 0;

  @override
  void jumpTo(double value) {
    _toEnd = value == 0;
    super.jumpTo(value);
  }

  // The first thing every layout of the list asks. What changed in the chat is built already: the rows know their new
  // number, not yet their place.
  @override
  bool applyViewportDimension(double viewportDimension) {
    // While it slides somewhere (to the newest message, to one you looked for) the way there is already decided.
    _reading = hasPixels && pixels > ReadingScrollController.atBottom && activity is! DrivenScrollActivity;
    if (_reading) {
      _start = pixels;
      _rounds = 0;
      _seen = [
        // Scrolled far from them since: they aren't what you're reading any more.
        if ((pixels - _seenFrom).abs() < viewportDimension)
          for (final s in _seen)
            if (_dataOf(s.row) case final data?) (row: s.row, at: s.at, index: data.index!),
      ];
    } else if (_toEnd) {
      // Down to the newest message from further up. The list would build every row on the way, and stop short of the
      // end when the messages that came in meanwhile are taller than it thought: without a place for the rows it has,
      // it starts again from the end.
      _findList();
      final list = _list;
      if (list?.firstChild case final first? when list!.indexOf(first) > 0) {
        for (RenderBox? row = first; row != null; row = list.childAfter(row)) {
          (row.parentData! as SliverMultiBoxAdaptorParentData).layoutOffset = null;
        }
      }
    }
    _toEnd = false;
    return super.applyViewportDimension(viewportDimension);
  }

  // The list found out that its rows are further from the end than it thought, and moves them and the view alike.
  @override
  void correctBy(double correction) {
    _seen = [for (final s in _seen) (row: s.row, at: s.at + correction, index: s.index)];
    _seenFrom += correction;
    _start += correction;
    _rounds++;
    super.correctBy(correction);
  }

  // The last thing: the rows have their places, and nothing has been painted yet. False lays out the list once more,
  // from where the view is then; a glide goes on from there too.
  @override
  bool applyContentDimensions(double minScrollExtent, double maxScrollExtent) {
    if (_reading && !_follow()) return false;
    if (!super.applyContentDimensions(minScrollExtent, maxScrollExtent)) {
      // The list became shorter than where the view is: it has to go to the end of it, whatever was there before.
      _reading = false;
      return false;
    }
    _remember();
    return true;
  }

  SliverMultiBoxAdaptorParentData? _dataOf(RenderBox row) {
    final data = row.parentData;
    return identical(row.parent, _list) && data is SliverMultiBoxAdaptorParentData && !data.keptAlive ? data : null;
  }

  /// Takes the view along with the row it was on. False until it's there.
  bool _follow() {
    final list = _list;
    if (_seen.isEmpty || list == null) return true;
    double? now, before;
    for (final s in _seen) {
      now = _dataOf(s.row)?.layoutOffset;
      before = s.at;
      if (now != null) break;
    }
    final first = list.firstChild, last = list.lastChild;
    if (now == null && first != null && last != null) {
      // So much came in below it that the list let go of the row: look for it where it must be now.
      final (:row, :at, :index) = _seen.first;
      before = at;
      final (from, to) = (list.indexOf(first), list.indexOf(last));
      if (index < from || index > to) {
        if (++_rounds > 4) return _goTo(_start);
        final low = list.childScrollOffset(first)!, high = list.childScrollOffset(last)!;
        final each = to == from ? 60.0 : (high - low) / (to - from);
        return _goTo(index > to ? high + (index - to) * each : low - (from - index) * each);
      }
      for (RenderBox? child = first; child != null; child = list.childAfter(child)) {
        if (list.indexOf(child) == index) now = list.childScrollOffset(child);
      }
    }
    if (now == null || ++_rounds > 6) return true;
    return _goTo(_start + now - before!);
  }

  /// True when the view was there already.
  bool _goTo(double to) {
    final by = math.max(0.0, to) - pixels;
    if (by.abs() < .01) return true;
    super.correctBy(by);
    return false;
  }

  void _findList() {
    if (_list?.attached == true) return;
    RenderObject? at = context.notificationContext?.findRenderObject();
    while (at != null && at is! RenderSliverMultiBoxAdaptor) {
      RenderObject? inside;
      at.visitChildren((child) => inside ??= child);
      at = inside;
    }
    _list = at as RenderSliverMultiBoxAdaptor?;
  }

  void _remember() {
    _seen = const [];
    if (pixels <= ReadingScrollController.atBottom) return;
    _findList();
    final list = _list;
    if (list == null) return;
    _seenFrom = pixels;
    final seen = <({RenderBox row, double at, int index})>[];
    // One message can be taller than the screen: then its bottom end counts.
    ({RenderBox row, double at, int index})? below;
    for (var row = list.firstChild; row != null && seen.length < 3; row = list.childAfter(row)) {
      final at = list.childScrollOffset(row);
      if (at == null) continue;
      if (at >= pixels + viewportDimension) break;
      final one = (row: row, at: at, index: list.indexOf(row));
      if (at >= pixels) {
        seen.add(one);
      } else {
        below = one;
      }
    }
    _seen = seen.isEmpty && below != null ? [below] : seen;
  }
}

/// A message that came in at the end of the chat, and takes its place there bit by bit (see [ArrivingRow]).
class Arrival extends ChangeNotifier {
  Arrival(this.rowId, {this.from = 0});
  final String rowId;

  /// The height it has at once: what the row above it loses because it's there.
  final double from;

  // How tall it is, and the time above it when it has one.
  double _row = 0;
  double _time = 0;
  bool _over = false;

  /// It has its whole place from now on: something else came in below it.
  void finish() {
    if (_over) return;
    _over = true;
    notifyListeners();
  }
}

/// True while a message that came in moves the ones above it up.
final messagesRising = ValueNotifier<bool>(false);
int _rising = 0;

/// The row of a message that came in, or the time above it ([time]): slides in from under the end of the chat, so the
/// messages above it move up with it instead of jumping a row in one frame.
class ArrivingRow extends StatefulWidget {
  const ArrivingRow(this.arrival, {super.key, this.time = false, required this.child});
  final Arrival arrival;
  final bool time;
  final Widget child;

  /// As long as the fade it comes in with.
  static const milliseconds = 210;
  static const curve = Motion.enter;

  @override
  State<ArrivingRow> createState() => _ArrivingRowState();
}

class _ArrivingRowState extends State<ArrivingRow> with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(vsync: this);
  late final _part = _controller.drive(CurveTween(curve: ArrivingRow.curve));
  bool _started = false;
  bool _rises = false;

  @override
  void initState() {
    super.initState();
    widget.arrival.addListener(_finish);
    _controller.addStatusListener((status) => _rise(status == AnimationStatus.forward));
  }

  void _rise(bool on) {
    if (on == _rises) return;
    _rises = on;
    _rising += on ? 1 : -1;
    if (on) {
      messagesRising.value = true;
    } else {
      // Once this frame is done: it can also end while the list is built or laid out.
      WidgetsBinding.instance.addPostFrameCallback((_) => messagesRising.value = _rising > 0);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final time = Motion.time(context, ArrivingRow.milliseconds);
    // In a chat that isn't on screen it has its place at once.
    if (widget.arrival._over || time == Duration.zero || !TickerMode.valuesOf(context).enabled) {
      _controller.value = 1;
    } else if (!_started) {
      _controller
        ..duration = time
        ..forward();
    }
    _started = true;
  }

  void _finish() => _controller.value = 1;

  @override
  void dispose() {
    // Scrolled away and back, it's simply there. (Without telling: rows also go while the list is laid out.)
    widget.arrival
      ..removeListener(_finish)
      .._over = true;
    _rise(false);
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _ArrivingRoom(widget.arrival, _part, widget.time, child: widget.child);
}

class _ArrivingRoom extends SingleChildRenderObjectWidget {
  const _ArrivingRoom(this.arrival, this.part, this.time, {required super.child});
  final Arrival arrival;
  final Animation<double> part;
  final bool time;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderArrivingRoom(arrival, part, time);

  // They stay the same for as long as the row is there.
  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) {}
}

/// Lays the row out once, and gives it more of its height with every frame: only the list around it is measured again.
class _RenderArrivingRoom extends RenderProxyBox {
  _RenderArrivingRoom(this._arrival, this._part, this._time);
  final Arrival _arrival;
  final Animation<double> _part;
  final bool _time;
  final _clip = LayerHandle<ClipRectLayer>();

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _part.addListener(markNeedsLayout);
  }

  @override
  void detach() {
    _part.removeListener(markNeedsLayout);
    super.detach();
  }

  @override
  void performLayout() {
    final child = this.child!..layout(constraints, parentUsesSize: true);
    final whole = child.size.height;
    // The time and the message come in as one: the time first, then the message under it.
    if (_time) {
      _arrival._time = whole;
    } else {
      _arrival._row = whole;
    }
    final part = _part.value;
    final all = _arrival._time + _arrival._row;
    final shown = _arrival.from + (all - _arrival.from) * part - (_time ? 0 : _arrival._time);
    size = constraints.constrain(Size(child.size.width, part == 1 ? whole : shown.clamp(0, whole).toDouble()));
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (_part.value == 1) {
      _clip.layer = null;
      return super.paint(context, offset);
    }
    if (size.height == 0) return;
    _clip.layer = context.pushClipRect(
      needsCompositing,
      offset,
      Offset.zero & size,
      super.paint,
      oldLayer: _clip.layer,
    );
  }

  @override
  void dispose() {
    _clip.layer = null;
    super.dispose();
  }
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
    // (Made out here: the rows on screen stay as they are when the ones ahead of them are made.)
    final list = SliverChildBuilderDelegate(
      (context, index) {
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
      childCount: oldest + 1,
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
    return RowsAhead(
      builder: (_, ahead) => ListView.custom(
        controller: widget.controller,
        reverse: true,
        scrollCacheExtent: ahead,
        padding: const EdgeInsets.only(top: 8, bottom: 4),
        semanticChildCount: oldest + 1,
        childrenDelegate: list,
      ),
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
