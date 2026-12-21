part of 'com_view.dart';

/// Stagger only short lists. Keep the final layout throughout and never
/// schedule timers or replay an entrance for a countdown or queue poll.
class _ComReveal extends StatelessWidget {
  const _ComReveal(this.index, this.child, {super.key});
  final int index;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final delay = 30 * index;
    final total = delay + 190;
    final still = MediaQuery.disableAnimationsOf(context);
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: still ? 1 : 0, end: 1),
      duration: Motion.time(context, total),
      curve: Interval(delay / total, 1, curve: Motion.enter),
      child: child,
      builder: (_, progress, child) {
        final t = still ? 1.0 : progress;
        return Transform.translate(
          offset: Offset(0, 7 * (1 - t)),
          child: Opacity(opacity: t, child: child),
        );
      },
    );
  }
}

/// One press treatment for mode selectors and ballots. Keep the tap target
/// and keyboard focus stable even while the artwork recedes.
class _ComChoice extends StatefulWidget {
  const _ComChoice({
    required this.selected,
    required this.radius,
    required this.onTap,
    required this.child,
    this.background,
  });
  final bool selected;
  final BorderRadius radius;
  final VoidCallback? onTap;
  final Widget child;
  final Color? background;

  @override
  State<_ComChoice> createState() => _ComChoiceState();
}

class _ComChoiceState extends State<_ComChoice> {
  bool pressed = false;

  @override
  Widget build(BuildContext context) {
    final down = pressed && widget.onTap != null && !MediaQuery.disableAnimationsOf(context);
    return Semantics(
      selected: widget.selected,
      button: true,
      child: AnimatedScale(
        scale: down ? .97 : 1,
        duration: Motion.time(context, down ? 80 : 140),
        curve: Motion.enter,
        child: MotionSurface(
          color: widget.selected ? cardColor : widget.background ?? surfaceColor,
          shape: RoundedRectangleBorder(
            borderRadius: widget.radius,
            side: BorderSide(color: widget.selected ? accent : lineColor, width: 1.4),
          ),
          child: InkWell(
            borderRadius: widget.radius,
            onTap: widget.onTap,
            onHighlightChanged: (value) => setState(() => pressed = value),
            child: widget.child,
          ),
        ),
      ),
    );
  }
}
