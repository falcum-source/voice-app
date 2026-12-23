// The emoji and GIF panel's place under a chat's message box, on a phone or tablet: it trades places with the keyboard
// without anything above them moving.
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import 'motion.dart';
import 'theme.dart' show bottomBarInset;

/// The place of the emoji and GIF panel, under the message box. With the keyboard up the panel takes the room the
/// keyboard leaves, and gives it back as the keyboard returns, so the box and the messages above them stand still.
/// Without one it opens and closes by itself.
class PanelSlot extends StatefulWidget {
  const PanelSlot({
    super.key,
    required this.keyboard,
    required this.onKeyboard,
    required this.keyboardHeight,
    required this.height,
    required this.atOnce,
    required this.searching,
    required this.typing,
    required this.onBack,
    this.child,
  });

  /// How far the keyboard is up.
  final ValueListenable<double> keyboard;

  /// It takes its room from this chat.
  final bool onKeyboard;

  /// How far it comes up, as far as known.
  final double keyboardHeight;
  final double height;

  /// It's as tall as that in this very frame: it follows the finger, or the keyboard is leaving it no more room.
  final bool atOnce;

  /// The keyboard is up for the panel's own search box: the panel is over it, not behind.
  final bool searching;

  /// The message box has the focus: closing the panel brings the keyboard back.
  final bool typing;

  /// Back closes the panel first, as it would the keyboard.
  final VoidCallback onBack;
  final Widget? child;

  /// False once the box had the focus and no keyboard came (one with real keys, or one that floats over the app).
  static bool keyboardComes = true;

  @override
  State<PanelSlot> createState() => _PanelSlotState();
}

class _PanelSlotState extends State<PanelSlot> with SingleTickerProviderStateMixin {
  static final _none = ValueNotifier<double>(0);
  // (Starting over is a change of status too: then nothing is covered yet.)
  late final _move = AnimationController(vsync: this, value: 1)
    ..addStatusListener((status) => status.isCompleted ? _covered() : null);
  late ValueListenable<double> _keyboard = widget.onKeyboard ? widget.keyboard : _none;

  /// Where the panel's top edge is on its way from and to, as a height: the panel's own or, when it is [_behind] the
  /// keyboard, from the bottom of the screen up. What shows of the panel then is what the keyboard and [_gap] leave.
  double _from = 0;
  double _to = 0;
  bool _behind = false;

  /// What the bar keeps free under the panel now (above the home indicator), and did when the keyboard was last away.
  double _gap = 0;
  double _wholeGap = 0;

  /// The panel, kept while the keyboard comes over it.
  Widget? _panel;
  double _height = 0;
  Timer? _waiting;
  bool get _leaving => widget.child == null && _panel != null;

  bool _made = false;

  double get _top => _PanelRoom.at(_from, _to, _move.value);
  double get _showing => _behind ? math.max(0, _top - _keyboard.value - _gap) : _top;

  @override
  void initState() {
    super.initState();
    _keyboard.addListener(_keyboardMoved);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _measureGap();
    _follow();
    _made = true;
  }

  @override
  void didUpdateWidget(PanelSlot old) {
    super.didUpdateWidget(old);
    final keyboard = widget.onKeyboard ? widget.keyboard : _none;
    if (keyboard != _keyboard) {
      _keyboard.removeListener(_keyboardMoved);
      _keyboard = keyboard..addListener(_keyboardMoved);
    }
    _measureGap();
    if (widget.child == null && old.child != null) {
      if (_behind && widget.typing && widget.onKeyboard && PanelSlot.keyboardComes) {
        // The keyboard is on its way back. The panel stays where it is until it's covered. (Not up to a keyboard that
        // was taller, before the phone was turned.)
        _go(math.min(widget.keyboardHeight, _height + _wholeGap), behind: true);
        _wait(600);
      } else {
        _go(0, behind: false);
        _panel = null;
      }
    }
    _follow();
  }

  void _measureGap() {
    _gap = bottomBarInset(context);
    if (widget.keyboard.value == 0) _wholeGap = _gap;
  }

  /// Takes an open panel to where it belongs.
  void _follow() {
    if (widget.child == null) return;
    _waiting?.cancel();
    _panel = widget.child;
    _height = widget.height;
    _go(_height + (widget.searching ? 0 : _wholeGap), behind: !widget.searching, now: widget.atOnce || !_made);
  }

  void _go(double top, {required bool behind, bool now = false}) {
    if (top == _to && behind == _behind) return;
    final time = Motion.time(context);
    if (!now && time > Duration.zero && behind == _behind && _move.isAnimating && (top - _to).abs() < 24) {
      // The room changes a little with every frame (a call's panel above the chat closing): on from where it is, to
      // be there at the same time.
      final part = Motion.resize.transform(_move.value);
      _from = part > .95 ? top : (_top - top * part) / (1 - part);
      _to = top;
      return;
    }
    final from = behind ? _showing + _keyboard.value + _gap : _showing;
    final still = now || time == Duration.zero || (top - from).abs() < .5;
    _behind = behind;
    _from = still ? top : from;
    _to = top;
    if (still) {
      _move.value = 1;
    } else {
      _move
        ..duration = time
        ..forward(from: 0);
    }
  }

  void _wait(int milliseconds) {
    _waiting?.cancel();
    _waiting = Timer(Duration(milliseconds: milliseconds), () {
      if (!mounted || !_leaving) return;
      // It didn't come, or is smaller than the last time: close what it left uncovered.
      if (_keyboard.value == 0) PanelSlot.keyboardComes = false;
      setState(() => _go(0, behind: false));
      _covered();
    });
  }

  void _keyboardMoved() {
    if (!_leaving || !_behind) return;
    _wait(150);
    _covered();
  }

  // The panel goes once it can't be seen any more.
  void _covered() {
    if (!mounted || !_leaving || _move.isAnimating) return;
    if (_to > (_behind ? _keyboard.value + _gap + .5 : 0)) return;
    _waiting?.cancel();
    setState(() {
      _panel = null;
      _behind = false;
      _from = _to = 0;
    });
  }

  @override
  void dispose() {
    _waiting?.cancel();
    _keyboard.removeListener(_keyboardMoved);
    _move.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _PanelRoom(
    keyboard: _keyboard,
    move: _move,
    from: _from,
    to: _to,
    behind: _behind,
    gap: _gap,
    wholeGap: _wholeGap,
    panelHeight: _height,
    child: _panel == null
        ? null
        : PopScope(
            canPop: _leaving,
            onPopInvokedWithResult: (popped, _) {
              if (!popped) widget.onBack();
            },
            child: IgnorePointer(ignoring: _leaving, child: RepaintBoundary(child: _panel)),
          ),
  );
}

/// Lays out [PanelSlot]'s panel at its own height once, and shows of it what there's room for: moving the box or the
/// keyboard builds nothing and lays out nothing in the panel.
class _PanelRoom extends SingleChildRenderObjectWidget {
  const _PanelRoom({
    required this.keyboard,
    required this.move,
    required this.from,
    required this.to,
    required this.behind,
    required this.gap,
    required this.wholeGap,
    required this.panelHeight,
    super.child,
  });
  final ValueListenable<double> keyboard;
  final Animation<double> move;
  final double from;
  final double to;
  final bool behind;
  final double gap;
  final double wholeGap;
  final double panelHeight;

  static double at(double from, double to, double part) => from + (to - from) * Motion.resize.transform(part);

  @override
  _RenderPanelRoom createRenderObject(BuildContext context) => _RenderPanelRoom(this);

  @override
  void updateRenderObject(BuildContext context, _RenderPanelRoom renderObject) => renderObject.room = this;
}

class _RenderPanelRoom extends RenderShiftedBox {
  _RenderPanelRoom(this._room) : super(null);

  _PanelRoom _room;
  set room(_PanelRoom to) {
    final was = _room;
    if (identical(was, to)) return;
    _room = to;
    if (attached && (was.keyboard != to.keyboard || was.move != to.move)) {
      _unlisten(was);
      _listen(to);
    }
    markNeedsLayout();
  }

  void _listen(_PanelRoom to) {
    to.keyboard.addListener(markNeedsLayout);
    to.move.addListener(markNeedsLayout);
  }

  void _unlisten(_PanelRoom from) {
    from.keyboard.removeListener(markNeedsLayout);
    from.move.removeListener(markNeedsLayout);
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _listen(_room);
  }

  @override
  void detach() {
    _unlisten(_room);
    super.detach();
  }

  double get _top => _PanelRoom.at(_room.from, _room.to, _room.move.value);

  @override
  Size computeDryLayout(covariant BoxConstraints constraints) => constraints.constrain(
    Size(constraints.maxWidth, _room.behind ? math.max(0, _top - _room.keyboard.value - _room.gap) : _top),
  );

  @override
  void performLayout() {
    size = computeDryLayout(constraints);
    final child = this.child;
    if (child == null) return;
    child.layout(BoxConstraints.tightFor(width: size.width, height: _room.panelHeight));
    // The panel stands still at the bottom of the screen: the box above it moves up and down over it, and the
    // keyboard slides over it from below.
    final whole = _room.panelHeight + (_room.behind ? _room.wholeGap : 0);
    (child.parentData! as BoxParentData).offset = Offset(0, _top - whole);
  }

  final _clip = LayerHandle<ClipRectLayer>();

  @override
  void paint(PaintingContext context, Offset offset) {
    if (child == null || size.isEmpty) {
      _clip.layer = null;
      return;
    }
    _clip.layer = context.pushClipRect(needsCompositing, offset, Offset.zero & size, super.paint, oldLayer: _clip.layer);
  }

  @override
  Rect? describeApproximatePaintClip(RenderObject child) => Offset.zero & size;

  @override
  void dispose() {
    _clip.layer = null;
    super.dispose();
  }
}
