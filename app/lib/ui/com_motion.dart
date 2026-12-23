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
    this.color,
  });
  final bool selected;
  final BorderRadius radius;
  final VoidCallback? onTap;
  final Widget child;
  final Color? background;

  /// Round the selected one; null for the app's accent.
  final Color? color;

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
          color: !widget.selected
              ? widget.background ?? surfaceColor
              : widget.color == null
              ? cardColor
              : Color.alphaBlend(widget.color!.withValues(alpha: .14), widget.background ?? surfaceColor),
          shape: RoundedRectangleBorder(
            borderRadius: widget.radius,
            side: BorderSide(color: widget.selected ? widget.color ?? accent : lineColor, width: 1.4),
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
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Appearance.instance,
    builder: (context, _) {
      final look = Appearance.instance;
      final glass = look.glassy;
      final ink = glass ? Colors.white : accentInk;
      final colors = searchColors(accent, look.seasonGlows);
      final shape = wide ? _findShape : Theme.of(context).filledButtonTheme.style!.shape!.resolve(const {})!;
      return RepaintBoundary(
        child: ClipPath(
          clipper: ShapeBorderClipper(shape: shape),
          child: CustomPaint(
            painter: _SearchFlow(
              _clock,
              whileShown(context, _clock),
              glass ? colors : searchTones(colors, ink),
              shape,
              // As see-through as the glass slider says.
              glass ? .46 - .2 * look.glassLevel : null,
            ),
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: _findHeight(wide, tall)),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
                child: DefaultTextStyle.merge(
                  style: _findText(wide, tall).copyWith(color: ink),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(Icons.search_rounded, size: 22, color: ink),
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
    },
  );
}

/// In place of Find a match while a timeout keeps you, or someone in your party, from searching.
class _TimeoutButton extends StatelessWidget {
  const _TimeoutButton(this.label, this.deadline, {this.reason, required this.wide, required this.tall});
  final String label;
  final String? reason;
  final DateTime deadline;
  final bool wide, tall;

  @override
  Widget build(BuildContext context) {
    final s = context.l10n;
    return FilledButton(
      style: FilledButton.styleFrom(
        minimumSize: Size(0, _findHeight(wide, tall)),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
        // A compact one would take the padding away around the two lines.
        visualDensity: VisualDensity.standard,
        shape: wide ? _findShape : null,
        disabledBackgroundColor: danger.withValues(alpha: .16),
        disabledForegroundColor: Colors.white,
      ),
      onPressed: null,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(Icons.timer_off_outlined, color: danger, size: 22),
              const SizedBox(width: 8),
              Flexible(
                child: Text(label, style: _findText(wide, tall), textAlign: TextAlign.center),
              ),
            ],
          ),
          const SizedBox(height: 2),
          _Countdown(deadline, text: (time) => [?reason, s.comTimeLeft(time)].join(' · ')),
        ],
      ),
    );
  }
}

/// The colors that flow while searching: the seasonal theme's own, else the
/// accent and its neighbouring hues. Starts and ends on the same color.
@visibleForTesting
List<Color> searchColors(Color accent, List<Color>? season) {
  if (season != null) return [season[0], season[1], season[0], season[2], season[0]];
  final base = HSLColor.fromColor(accent);
  Color turn(double by) => base.withHue((base.hue + by) % 360).toColor();
  return [accent, turn(42), accent, turn(-26), accent];
}

/// [colors], each kept readable under [ink] whatever accent someone picked.
@visibleForTesting
List<Color> searchTones(List<Color> colors, Color ink) {
  final away = ink.computeLuminance() > .5 ? Colors.black : Colors.white;
  Color readable(Color raw) {
    for (var mix = 0.0; mix < 1; mix += .05) {
      final color = Color.lerp(raw, away, mix)!;
      final a = color.computeLuminance() + .05, b = ink.computeLuminance() + .05;
      if (math.max(a, b) / math.min(a, b) >= 4.5) return color;
    }
    return away;
  }

  return [for (final color in colors) readable(color)];
}

class _SearchFlow extends CustomPainter {
  _SearchFlow(this.clock, Listenable repaint, this.tones, this.shape, this.glass) : super(repaint: repaint);
  final SlowClock clock;
  final List<Color> tones;
  final ShapeBorder shape;

  /// How strong the colors are in the glass look; null for the solid button.
  final double? glass;

  @override
  void paint(Canvas canvas, Size size) {
    // A repeating slant that moves by exactly its own length each turn, so
    // the loop has no seam.
    final length = size.width.clamp(260.0, 1000.0);
    const slant = Offset(.94, .34);
    final from = slant * (length * clock.value);
    ui.Shader flow(double alpha) => ui.Gradient.linear(
      from,
      from + slant * length,
      [for (final tone in tones) tone.withValues(alpha: alpha)],
      const [0, .25, .5, .75, 1],
      TileMode.repeated,
    );
    final area = Offset.zero & size;
    final strength = glass;
    if (strength == null) {
      canvas.drawRect(area, Paint()..shader = flow(1));
      return;
    }
    // Tinted glass: a little shade for the white text, the colors drifting
    // through it, light along the top and a rim in the same colors. No blur
    // of what's behind: the window already does that, and it would cost
    // every frame.
    canvas.drawRect(area, Paint()..color = Colors.black.withValues(alpha: .3));
    canvas.drawRect(area, Paint()..shader = flow(strength));
    canvas.drawRect(
      area,
      Paint()
        ..shader = ui.Gradient.linear(
          area.topCenter,
          area.bottomCenter,
          [Colors.white.withValues(alpha: .2), Colors.white.withValues(alpha: .03), Colors.white.withValues(alpha: 0)],
          const [0, .45, 1],
        ),
    );
    // Half of the stroke falls outside and is clipped away.
    canvas.drawPath(
      shape.getOuterPath(area),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..shader = flow(.85),
    );
  }

  @override
  bool shouldRepaint(_SearchFlow old) =>
      !listEquals(old.tones, tones) || old.shape != shape || old.glass != glass;
}
