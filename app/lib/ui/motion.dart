import 'dart:async';

import 'package:material_ui/material_ui.dart';

/// How a surface comes in: it sets off at once and slows down into its place.
const surfaceCurve = Cubic(.2, .7, .25, 1);

/// How it goes: it sets off at once too. Backwards along [surfaceCurve] it hardly moved for the first half of the time,
/// as if the tap hadn't been seen, and then went all at once.
const surfaceExit = Curves.easeInCubic;

/// Hands [builder] the [animation] along [curve] while it opens and along [reverseCurve] while it closes. One that's
/// closed before it has opened goes back the way it came, so nothing jumps.
///
/// The curve has to know which way the animation started out, so it listens to it: it's kept here and let go of with
/// the widget, never made in a build or a route's transition builder.
class EasedMotion extends StatefulWidget {
  const EasedMotion({
    super.key,
    required this.animation,
    this.curve = surfaceCurve,
    this.reverseCurve = surfaceExit,
    required this.builder,
    this.child,
  });
  final Animation<double> animation;
  final Curve curve;
  final Curve reverseCurve;
  final Widget Function(BuildContext context, Animation<double> eased, Widget? child) builder;
  final Widget? child;

  @override
  State<EasedMotion> createState() => _EasedMotionState();
}

class _EasedMotionState extends State<EasedMotion> {
  late CurvedAnimation _eased = _ease();

  CurvedAnimation _ease() =>
      CurvedAnimation(parent: widget.animation, curve: widget.curve, reverseCurve: widget.reverseCurve);

  @override
  void didUpdateWidget(EasedMotion old) {
    super.didUpdateWidget(old);
    if (old.animation != widget.animation) {
      _eased.dispose();
      _eased = _ease();
      return;
    }
    // The same one: it keeps knowing which way it started out.
    _eased.curve = widget.curve;
    _eased.reverseCurve = widget.reverseCurve;
  }

  @override
  void dispose() {
    _eased.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _eased, widget.child);
}

/// Let the route move a stable child before starting its GIFs and effects.
/// Only rebuild the gate when the transition starts or finishes.
class AnimateAfterTransition extends StatusTransitionWidget {
  const AnimateAfterTransition({super.key, required super.animation, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => TickerMode(enabled: animation.isCompleted, child: child);
}

AnimationStyle popupMotion(BuildContext context) => MediaQuery.disableAnimationsOf(context)
    ? AnimationStyle.noAnimation
    : const AnimationStyle(
        duration: Duration(milliseconds: 170),
        curve: Curves.easeOutQuad,
        reverseCurve: Curves.easeInQuad,
      );

AnimationStyle sheetMotion(BuildContext context) => MediaQuery.disableAnimationsOf(context)
    ? AnimationStyle.noAnimation
    : const AnimationStyle(
        duration: Duration(milliseconds: 240),
        reverseDuration: Duration(milliseconds: 180),
        curve: surfaceCurve,
        reverseCurve: Curves.easeInQuad,
      );

/// Animate paint only. The dialog keeps its final dimensions and hit testing
/// follows the transform. Material dialogs already supply their own fade.
///
/// With [filterQuality] the panel is drawn at its own size and that picture is
/// scaled while it moves. Phones keep a copy of every letter and emoji for each
/// size it is drawn at, so a panel full of them would otherwise store them all
/// again for every step. It takes a layer as large as all the panel paints and
/// a live blur in it can't see what's behind. At rest it isn't used.
Widget surfaceMotion(
  Animation<double> animation,
  Widget child, {
  double rise = 10,
  Alignment alignment = Alignment.center,
  bool fade = true,
  FilterQuality? filterQuality,
}) {
  final panel = EasedMotion(
    animation: animation,
    builder: (context, eased, child) => MatrixTransition(
      animation: eased,
      alignment: alignment,
      filterQuality: filterQuality,
      onTransform: (progress) {
        final remaining = 1 - progress;
        final scale = 1 - .035 * remaining;
        return Matrix4.translationValues(0, rise * remaining, 0)..scaleByDouble(scale, scale, 1, 1);
      },
      child: child,
    ),
    child: child,
  );
  return fade ? surfaceFade(animation, (eased) => FadeTransition(opacity: eased, child: panel)) : panel;
}

/// The fade of [surfaceMotion], for a panel that fades its parts itself (with `fade: false` there): a live blur sees
/// nothing of what's behind it from inside a fade.
Widget surfaceFade(Animation<double> animation, Widget Function(Animation<double> eased) builder) => EasedMotion(
  animation: animation,
  curve: const Interval(0, .8, curve: Curves.easeOut),
  reverseCurve: Curves.easeInQuad,
  builder: (_, eased, _) => builder(eased),
);

/// One entrance per mounted panel. Keep its child mounted during updates.
/// In a channel only the incoming timeline gets this effect. No outgoing
/// history, composer, focus node or video controller is kept for a crossfade.
class PanelEntrance extends StatelessWidget {
  const PanelEntrance({super.key, required this.child, this.history = false});
  final Widget child;
  final bool history;

  @override
  Widget build(BuildContext context) {
    final still = MediaQuery.disableAnimationsOf(context);
    return TweenAnimationBuilder<double>(
      duration: still ? Duration.zero : const Duration(milliseconds: 150),
      curve: surfaceCurve,
      tween: Tween(begin: still ? 1.0 : 0.0, end: 1.0),
      child: child,
      builder: (context, progress, child) {
        final t = still ? 1.0 : progress;
        if (history) return Opacity(opacity: .72 + .28 * t, child: child);
        return Transform.translate(
          offset: Offset(0, 6 * (1 - t)),
          child: Opacity(opacity: t, child: child),
        );
      },
    );
  }
}

/// Fast cache hits shouldn't flash a spinner for a frame.
class ChannelLoading extends StatefulWidget {
  const ChannelLoading({super.key});

  @override
  State<ChannelLoading> createState() => _ChannelLoadingState();
}

class _ChannelLoadingState extends State<ChannelLoading> {
  Timer? _delay;

  @override
  void initState() {
    super.initState();
    _delay = Timer(const Duration(milliseconds: 140), () => setState(() => _delay = null));
  }

  @override
  void dispose() {
    _delay?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      _delay == null ? const Center(child: CircularProgressIndicator()) : const SizedBox.shrink();
}

/// Only show persistent interruptions. This overlay never moves the composer.
class ReconnectNotice extends StatefulWidget {
  const ReconnectNotice({super.key});

  @override
  State<ReconnectNotice> createState() => _ReconnectNoticeState();
}

class _ReconnectNoticeState extends State<ReconnectNotice> {
  late final Timer _delay;

  @override
  void initState() {
    super.initState();
    _delay = Timer(const Duration(milliseconds: 500), () => setState(() {}));
  }

  @override
  void dispose() {
    _delay.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _delay.isActive
      ? const SizedBox.shrink()
      : Align(
          alignment: Alignment.centerLeft,
          child: Semantics(
            liveRegion: true,
            child: const DecoratedBox(
              decoration: BoxDecoration(color: Color(0xEC25272B), borderRadius: BorderRadius.all(Radius.circular(12))),
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                child: Text('Reconnecting…', style: TextStyle(fontSize: 13, color: Colors.white)),
              ),
            ),
          ),
        );
}

/// Fast feedback for controls, a little more time for changes in layout.
abstract final class Motion {
  static const enter = Curves.easeOutCubic;
  static const exit = Curves.easeInCubic;
  static const resize = Curves.easeInOutCubic;

  static Duration time(BuildContext context, [int milliseconds = 180]) =>
      MediaQuery.disableAnimationsOf(context) ? Duration.zero : Duration(milliseconds: milliseconds);

  /// Under another page: what changes there is best shown as it ends up. Its motion would wait, and take its first and
  /// last step as that page slides away. (Looked at, not listened to: what asks isn't built again for it.)
  static bool unseen(BuildContext context) => !TickerMode.getValuesNotifier(context).value.enabled;

  /// [time], for a change that can come under another page ([unseen]): none there.
  static Duration seen(BuildContext context, [int milliseconds = 180]) =>
      unseen(context) ? Duration.zero : time(context, milliseconds);
}

/// A [LayoutBuilder] that fills the room it has, for one with a lot in it. Anything that's built again below a plain one
/// has that laid out again too, and where its size isn't settled from above, all of the page around it: a countdown, a
/// cursor or one icon changing painted the whole page again each time. Here it stays with what changed: the size is
/// fixed, so the layout stops at it, and the boundary outside keeps the page's own painting out of it, the one inside
/// what is in here out of that.
class ContainedLayout extends StatelessWidget {
  const ContainedLayout({super.key, required this.builder});
  final LayoutWidgetBuilder builder;

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: SizedBox.expand(
      child: LayoutBuilder(builder: (context, space) => RepaintBoundary(child: builder(context, space))),
    ),
  );
}

/// Animate just the incoming content. Keeping an outgoing chat or form alive
/// would also keep its focus, media players and listeners alive.
class MotionIn extends StatefulWidget {
  const MotionIn({super.key, this.change, this.onMount = true, this.fade = true, this.rise = 8, required this.child});

  final Object? change;
  final bool onMount;
  final double rise;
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
    if (widget.change != oldWidget.change && _controller.duration != Duration.zero && !Motion.unseen(context)) {
      _controller.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  // (Moving it paints what it's in again: not the page around it.)
  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: AnimatedBuilder(
      animation: _progress,
      builder: (context, child) => Transform.translate(offset: Offset(0, widget.rise * (1 - _progress.value)), child: child),
      child: FadeTransition(
        opacity: widget.fade ? _progress.drive(Tween(begin: .55, end: 1.0)) : kAlwaysCompleteAnimation,
        child: widget.child,
      ),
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
    duration: Motion.seen(context, 150),
    curve: Motion.enter,
    tween: ColorTween(end: color),
    builder: (context, fill, child) => Material(color: fill, shape: shape, child: child),
    child: child,
  );
}
