// The parts of a message's row that nearly always do nothing: the colour behind it, the squeeze under a finger, the
// tap that highlights it, the time beside it. A chat makes a screenful of rows at once, in the frame you wait for after
// a tap, so each of these is no more than a box or two, and has its animation or its letters made once they show.

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import 'motion.dart';

/// [decoration] behind [child], moving to another one in [duration] as an [AnimatedContainer] does.
class RowBand extends StatefulWidget {
  const RowBand({super.key, required this.decoration, required this.duration, required this.child});
  final BoxDecoration decoration;
  final Duration duration;
  final Widget child;

  @override
  State<RowBand> createState() => _RowBandState();
}

class _RowBandState extends State<RowBand> with SingleTickerProviderStateMixin {
  AnimationController? _controller;
  late BoxDecoration _from = widget.decoration;

  BoxDecoration _at(BoxDecoration to) => switch (_controller) {
    final c? when !c.isCompleted => BoxDecoration.lerp(_from, to, Motion.enter.transform(c.value))!,
    _ => to,
  };

  @override
  void didUpdateWidget(RowBand old) {
    super.didUpdateWidget(old);
    if (old.decoration == widget.decoration) return;
    _from = _at(old.decoration);
    (_controller ??= AnimationController(vsync: this)..addListener(() => setState(() {})))
      ..duration = widget.duration
      ..forward(from: 0);
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final now = _at(widget.decoration);
    // Nothing to see is nothing to draw.
    return DecoratedBox(decoration: now.color?.a == 0 ? const BoxDecoration() : now, child: widget.child);
  }
}

/// While there is an [onTap], a tap anywhere on the row is for that alone: nothing in it takes any.
class RowTap extends StatelessWidget {
  const RowTap({super.key, required this.onTap, required this.child});
  final VoidCallback? onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) => _RowTap(onTap, child: AbsorbPointer(absorbing: onTap != null, child: child));
}

class _RowTap extends SingleChildRenderObjectWidget {
  const _RowTap(this.onTap, {required super.child});
  final VoidCallback? onTap;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderRowTap()..update(onTap, MediaQuery.maybeGestureSettingsOf(context));

  @override
  void updateRenderObject(BuildContext context, _RenderRowTap renderObject) =>
      renderObject.update(onTap, MediaQuery.maybeGestureSettingsOf(context));
}

class _RenderRowTap extends RenderProxyBox {
  VoidCallback? _onTap;
  DeviceGestureSettings? _settings;
  TapGestureRecognizer? _tap;

  void update(VoidCallback? onTap, DeviceGestureSettings? settings) {
    final changed = (onTap == null) != (_onTap == null);
    _onTap = onTap;
    _settings = settings;
    _tap?.gestureSettings = settings;
    if (changed) markNeedsSemanticsUpdate();
  }

  void _tapped() => _onTap?.call();

  @override
  void handleEvent(PointerEvent event, HitTestEntry entry) {
    if (event is! PointerDownEvent || _onTap == null) return;
    (_tap ??= TapGestureRecognizer(debugOwner: this)
          ..onTap = _tapped
          ..gestureSettings = _settings)
        .addPointer(event);
  }

  @override
  void describeSemanticsConfiguration(SemanticsConfiguration config) {
    super.describeSemanticsConfiguration(config);
    if (_onTap != null) config.onTap = _tapped;
  }

  @override
  void dispose() {
    _tap?.dispose();
    super.dispose();
  }
}

/// The time a message was sent, beside it, with [gap] between the two. Only seen while the pointer is over the message
/// ([over]) and that isn't [hidden], but it always has its place.
class RowTime extends LeafRenderObjectWidget {
  const RowTime(
    this.time, {
    super.key,
    required this.style,
    required this.over,
    required this.hidden,
    required this.gap,
  });
  final String time;
  final TextStyle style;
  final ValueNotifier<bool> over;
  final bool Function() hidden;
  final EdgeInsets gap;

  // What a [Text] makes of the style.
  TextStyle _style(BuildContext context) {
    var made = DefaultTextStyle.of(context).style.merge(style);
    if (MediaQuery.boldTextOf(context)) made = made.merge(const TextStyle(fontWeight: FontWeight.bold));
    final height = MediaQuery.maybeLineHeightScaleFactorOverrideOf(context);
    final letters = MediaQuery.maybeLetterSpacingOverrideOf(context);
    final words = MediaQuery.maybeWordSpacingOverrideOf(context);
    if (height == null && letters == null && words == null) return made;
    return made.merge(TextStyle(height: height, letterSpacing: letters, wordSpacing: words));
  }

  ({TextStyle style, TextScaler scaler, TextDirection direction, Locale? locale}) _look(BuildContext context) => (
    style: _style(context),
    scaler: MediaQuery.textScalerOf(context),
    direction: Directionality.of(context),
    locale: Localizations.maybeLocaleOf(context),
  );

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderRowTime(time, _look(context), over: over, hidden: hidden, gap: gap);

  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) => (renderObject as _RenderRowTime)
    ..update(time, _look(context), gap)
    ..follow(over, hidden);
}

typedef _TimeLook = ({TextStyle style, TextScaler scaler, TextDirection direction, Locale? locale});

class _RenderRowTime extends RenderBox with RelayoutWhenSystemFontsChangeMixin {
  _RenderRowTime(this._time, this._look, {required this._over, required this._hidden, required this._gap});
  String _time;
  _TimeLook _look;
  EdgeInsets _gap;

  /// How large each time is, in one look: many messages were sent in the same minute, and all in the same look.
  static final _sizes = () {
    final sizes = <String, Size>{};
    // Heard here and not by the row: a font can also come in while there is none.
    PaintingBinding.instance.systemFonts.addListener(sizes.clear);
    return sizes;
  }();
  static _TimeLook? _sizesIn;

  void update(String time, _TimeLook look, EdgeInsets gap) {
    if (time == _time && look == _look && gap == _gap) return;
    _time = time;
    _look = look;
    _gap = gap;
    markNeedsLayout();
    markNeedsSemanticsUpdate();
  }

  ValueNotifier<bool> _over;
  bool Function() _hidden;
  bool _shown = false;

  void follow(ValueNotifier<bool> over, bool Function() hidden) {
    if (!identical(over, _over)) {
      if (attached) _over.removeListener(_changed);
      _over = over;
      if (attached) _over.addListener(_changed);
    }
    _hidden = hidden;
    _changed();
  }

  void _changed() {
    final shown = _over.value && !_hidden();
    if (shown == _shown) return;
    _shown = shown;
    markNeedsPaint();
    markNeedsSemanticsUpdate();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _over.addListener(_changed);
    _changed();
  }

  @override
  void detach() {
    _over.removeListener(_changed);
    super.detach();
  }

  TextPainter _letters() => TextPainter(
    text: TextSpan(text: _time, style: _look.style),
    textScaler: _look.scaler,
    textDirection: _look.direction,
    locale: _look.locale,
  )..layout();

  Size get _whole {
    if (_look != _sizesIn || _sizes.length > 2000) {
      _sizes.clear();
      _sizesIn = _look;
    }
    final letters = _sizes[_time] ??= () {
      final made = _letters();
      final size = made.size;
      made.dispose();
      return size;
    }();
    return _gap.inflateSize(letters);
  }

  @override
  double computeMinIntrinsicWidth(double height) => _whole.width;
  @override
  double computeMaxIntrinsicWidth(double height) => _whole.width;
  @override
  double computeMinIntrinsicHeight(double width) => _whole.height;
  @override
  double computeMaxIntrinsicHeight(double width) => _whole.height;
  @override
  Size computeDryLayout(BoxConstraints constraints) => constraints.constrain(_whole);
  @override
  void performLayout() => size = constraints.constrain(_whole);

  @override
  void paint(PaintingContext context, Offset offset) {
    if (!_shown) return;
    final letters = _letters();
    letters.paint(context.canvas, offset + _gap.topLeft);
    letters.dispose();
  }

  @override
  void describeSemanticsConfiguration(SemanticsConfiguration config) {
    super.describeSemanticsConfiguration(config);
    if (!_shown) return;
    config
      ..label = _time
      ..textDirection = _look.direction;
  }
}
