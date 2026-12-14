import 'package:material_ui/material_ui.dart';

/// Fast feedback for controls, a little more time for changes in layout.
abstract final class Motion {
  static const enter = Curves.easeOutCubic;
  static const exit = Curves.easeInCubic;
  static const resize = Curves.easeInOutCubic;

  static Duration time(BuildContext context, [int milliseconds = 180]) =>
      MediaQuery.disableAnimationsOf(context) ? Duration.zero : Duration(milliseconds: milliseconds);
}

/// Animate just the incoming content. Keeping an outgoing chat or form alive
/// would also keep its focus, media players and listeners alive.
class MotionIn extends StatefulWidget {
  const MotionIn({super.key, this.change, this.onMount = true, this.fade = true, required this.child});

  final Object? change;
  final bool onMount;
  final bool fade;
  final Widget child;

  @override
  State<MotionIn> createState() => _MotionInState();
}

class _MotionInState extends State<MotionIn> with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(vsync: this, value: 1);
  late final _progress = _controller.drive(CurveTween(curve: Motion.enter));
  bool _first = true;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _controller.duration = Motion.time(context, 210);
    if (_controller.duration == Duration.zero) {
      _controller.value = 1;
    } else if (_first && widget.onMount) {
      _controller.forward(from: 0);
    }
    _first = false;
  }

  @override
  void didUpdateWidget(MotionIn oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.change != oldWidget.change && _controller.duration != Duration.zero) {
      _controller.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _progress,
    builder: (context, child) => Transform.translate(offset: Offset(0, 8 * (1 - _progress.value)), child: child),
    child: FadeTransition(
      opacity: widget.fade ? _progress.drive(Tween(begin: .55, end: 1.0)) : kAlwaysCompleteAnimation,
      child: widget.child,
    ),
  );
}

/// Keep a stable slot for content that expands, collapses or changes size.
class MotionSize extends StatelessWidget {
  const MotionSize({
    super.key,
    this.alignment = Alignment.topCenter,
    this.milliseconds = 180,
    this.curve = Motion.resize,
    this.enabled = true,
    this.child,
  });

  final AlignmentGeometry alignment;
  final int milliseconds;
  final Curve curve;
  final bool enabled;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    // A zero-duration AnimatedSize calls markNeedsLayout inside its own layout.
    // Keep the subtree mounted (including focused fields) and finish next frame.
    final reduced = !enabled || MediaQuery.disableAnimationsOf(context);
    return AnimatedSize(
      duration: Duration(milliseconds: reduced ? 1 : milliseconds),
      curve: curve,
      alignment: alignment,
      child: child ?? const SizedBox.shrink(),
    );
  }
}

/// Only the glyph changes. The enclosing button retains its hit area,
/// keyboard focus and gestures, including a long press already in progress.
class MotionIcon extends StatelessWidget {
  const MotionIcon(this.icon, {super.key, this.size, this.color});

  final IconData icon;
  final double? size;
  final Color? color;

  static Widget _transition(Widget child, Animation<double> animation) => FadeTransition(
    opacity: animation,
    child: ScaleTransition(scale: animation.drive(Tween(begin: .78, end: 1.0)), child: child),
  );

  @override
  Widget build(BuildContext context) {
    final glyph = Icon(icon, key: ValueKey(icon), size: size, color: color);
    if (MediaQuery.disableAnimationsOf(context)) return glyph;
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 160),
      reverseDuration: const Duration(milliseconds: 110),
      switchInCurve: Motion.enter,
      switchOutCurve: Motion.exit,
      transitionBuilder: _transition,
      child: glyph,
    );
  }
}

/// Rounded Material surfaces otherwise switch their fill instantly.
/// Keep the ink and contents in place as selection changes.
class MotionSurface extends StatelessWidget {
  const MotionSurface({
    super.key,
    required this.color,
    this.shape = const RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(8))),
    required this.child,
  });

  final Color color;
  final ShapeBorder shape;
  final Widget child;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<Color?>(
    duration: Motion.time(context, 150),
    curve: Motion.enter,
    tween: ColorTween(end: color),
    builder: (context, fill, child) => Material(color: fill, shape: shape, child: child),
    child: child,
  );
}
