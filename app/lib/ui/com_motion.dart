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

double _findHeight(bool wide, bool tall) => tall
    ? 74
    : wide
    ? 56
    : 48;

const _findShape = BeveledRectangleBorder(
  borderRadius: BorderRadius.only(topRight: Radius.circular(16), bottomLeft: Radius.circular(16)),
);

TextStyle _findText(bool wide, bool tall) => TextStyle(
  fontSize: tall
      ? 21
      : wide
      ? 18
      : 16,
  fontWeight: FontWeight.w800,
  letterSpacing: wide ? .7 : 0,
);

/// Find a match while it searches: the same button, with a gradient flowing
/// through it until a match is found or the search ends.
class _SearchingButton extends StatelessWidget {
  const _SearchingButton(this.label, {required this.wide, required this.tall, this.deadline});
  final String label;
  final bool wide, tall;
  final DateTime? deadline;

  // One clock, so the flow carries on from the pressed button into the panel.
  static final _clock = SlowClock(const Duration(milliseconds: 4200), effect: true, displaySync: true);

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: ClipPath(
      clipper: ShapeBorderClipper(
        shape: wide ? _findShape : Theme.of(context).filledButtonTheme.style!.shape!.resolve(const {})!,
      ),
      child: CustomPaint(
        painter: _SearchFlow(_clock, whileShown(context, _clock), searchTones(accent, accentInk)),
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: _findHeight(wide, tall)),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
            child: DefaultTextStyle.merge(
              style: _findText(wide, tall).copyWith(color: accentInk),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.search_rounded, size: 22, color: accentInk),
                  const SizedBox(width: 8),
                  Flexible(child: Text(label, textAlign: TextAlign.center)),
                  if (deadline != null) ...[const SizedBox(width: 12), _Countdown(deadline!)],
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

/// The accent and its neighbouring hues, each kept readable under [ink]
/// whatever accent someone picked. Starts and ends on the same color.
@visibleForTesting
List<Color> searchTones(Color accent, Color ink) {
  final base = HSLColor.fromColor(accent);
  final away = ink.computeLuminance() > .5 ? Colors.black : Colors.white;
  Color tone(double turn) {
    final raw = base.withHue((base.hue + turn) % 360).toColor();
    for (var mix = 0.0; mix < 1; mix += .05) {
      final color = Color.lerp(raw, away, mix)!;
      final a = color.computeLuminance() + .05, b = ink.computeLuminance() + .05;
      if (math.max(a, b) / math.min(a, b) >= 4.5) return color;
    }
    return away;
  }

  final middle = tone(0);
  return [middle, tone(42), middle, tone(-26), middle];
}

class _SearchFlow extends CustomPainter {
  _SearchFlow(this.clock, Listenable repaint, this.tones) : super(repaint: repaint);
  final SlowClock clock;
  final List<Color> tones;

  @override
  void paint(Canvas canvas, Size size) {
    // A repeating slant that moves by exactly its own length each turn, so
    // the loop has no seam.
    final length = size.width.clamp(260.0, 1000.0);
    const slant = Offset(.94, .34);
    final from = slant * (length * clock.value);
    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..shader = ui.Gradient.linear(
          from,
          from + slant * length,
          tones,
          const [0, .25, .5, .75, 1],
          TileMode.repeated,
        ),
    );
  }

  @override
  bool shouldRepaint(_SearchFlow old) => !listEquals(old.tones, tones);
}
