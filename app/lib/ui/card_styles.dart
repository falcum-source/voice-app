// Styles people pick for their profile card (Settings > Profile): a background behind the card and, for some, a frame
// around it that glows or slowly turns. Saved by name on the server; a style this app doesn't know shows as Plain.
import 'dart:math';

import 'package:material_ui/material_ui.dart';

import 'theme.dart';

class CardStyle {
  const CardStyle(this.id, this.name, {this.colors, this.frame, this.turning = false, this.glow = false, this.fromBanner = false});
  final String id;
  final String name;

  /// The background, top to bottom; null: the app's own panel colour.
  final List<Color>? colors;

  /// A frame round the card in these colours (going round it); null: none.
  final List<Color>? frame;

  /// The frame's colours slowly go round.
  final bool turning;

  /// The frame glows.
  final bool glow;

  /// The background is made from the person's banner colour.
  final bool fromBanner;

  bool get plain => colors == null && !fromBanner && frame == null;

  /// The background for someone whose banner is [banner]; null for the app's panel colour.
  List<Color>? background(Color banner) => fromBanner
      ? [Color.lerp(banner, Colors.black, .45)!, Color.lerp(banner, Colors.black, .82)!]
      : colors;

  /// The colour behind the profile picture's ring, where the banner ends.
  Color top(Color banner) => background(banner)?.first ?? panelColor;

  /// The colour of the boxes on the card (about me, member since...).
  Color box(Color banner) => background(banner) == null ? railColor : Colors.black.withValues(alpha: .3);
}

const _rainbow = [
  Color(0xFFFF5F6D),
  Color(0xFFFFC371),
  Color(0xFF7CFFB2),
  Color(0xFF5BC0FF),
  Color(0xFFB57BFF),
  Color(0xFFFF5F6D),
];

const cardStyles = [
  CardStyle('plain', 'Plain'),
  CardStyle('banner', 'Banner colour', fromBanner: true),
  CardStyle('midnight', 'Midnight', colors: [Color(0xFF1B2140), Color(0xFF07080F)]),
  CardStyle('sunset', 'Sunset', colors: [Color(0xFF7A2E4A), Color(0xFF2B1236)]),
  CardStyle('ocean', 'Ocean', colors: [Color(0xFF0E4D64), Color(0xFF0A1A2F)]),
  CardStyle('forest', 'Forest', colors: [Color(0xFF1E4D2B), Color(0xFF0B1A10)]),
  CardStyle('sakura', 'Sakura', colors: [Color(0xFF6E3550), Color(0xFF26141F)], frame: [Color(0xFFFFB7D5), Color(0xFFFFE3EF)]),
  CardStyle(
    'gold',
    'Gold',
    colors: [Color(0xFF2A2210), Color(0xFF0F0C06)],
    frame: [Color(0xFFFFE39A), Color(0xFFB8860B), Color(0xFFFFF4CF), Color(0xFFB8860B), Color(0xFFFFE39A)],
    turning: true,
  ),
  CardStyle(
    'neon',
    'Neon',
    colors: [Color(0xFF12051F), Color(0xFF05020A)],
    frame: [Color(0xFF00F0FF), Color(0xFFFF00E5), Color(0xFF00F0FF)],
    turning: true,
    glow: true,
  ),
  CardStyle('holo', 'Holo', colors: [Color(0xFF1C1A2E), Color(0xFF0C0B14)], frame: _rainbow, turning: true, glow: true),
  CardStyle(
    'ember',
    'Ember',
    colors: [Color(0xFF3A1206), Color(0xFF120503)],
    frame: [Color(0xFFFF4500), Color(0xFFFFB347), Color(0xFFFF4500)],
    turning: true,
    glow: true,
  ),
];

/// The style called [id]; Plain for none or one this app doesn't know.
CardStyle cardStyleOf(String? id) => cardStyles.firstWhere((s) => s.id == id, orElse: () => cardStyles.first);

/// A profile card in its style: [child] on the style's background, in its frame. [radius]: the card's corners.
class StyledCard extends StatefulWidget {
  const StyledCard({super.key, required this.style, required this.banner, required this.child, this.radius = 18});
  final CardStyle style;
  final Color banner;
  final Widget child;
  final double radius;

  @override
  State<StyledCard> createState() => _StyledCardState();
}

class _StyledCardState extends State<StyledCard> with SingleTickerProviderStateMixin {
  late final _turn = AnimationController(vsync: this, duration: const Duration(seconds: 6));

  @override
  void initState() {
    super.initState();
    _run();
  }

  @override
  void didUpdateWidget(StyledCard old) {
    super.didUpdateWidget(old);
    _run();
  }

  void _run() {
    if (widget.style.turning && widget.style.frame != null) {
      if (!_turn.isAnimating) _turn.repeat();
    } else {
      _turn.stop();
    }
  }

  @override
  void dispose() {
    _turn.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final style = widget.style;
    final colors = style.background(widget.banner);
    final body = DecoratedBox(
      decoration: BoxDecoration(
        color: colors == null ? panelColor : null,
        gradient: colors == null
            ? null
            : LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: colors),
      ),
      child: widget.child,
    );
    final frame = style.frame;
    if (frame == null) return body;
    return AnimatedBuilder(
      animation: _turn,
      builder: (context, child) => CustomPaint(
        foregroundPainter: _Frame(frame, _turn.value, glow: style.glow, radius: widget.radius),
        child: child,
      ),
      child: body,
    );
  }
}

class _Frame extends CustomPainter {
  _Frame(this.colors, this.turn, {required this.glow, required this.radius});
  final List<Color> colors;
  final double turn;
  final bool glow;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final shader = SweepGradient(
      colors: colors,
      transform: GradientRotation(turn * 2 * pi),
    ).createShader(rect);
    final edge = RRect.fromRectAndRadius(rect.deflate(1.5), Radius.circular(radius));
    if (glow) {
      canvas.drawRRect(
        edge.deflate(2),
        Paint()
          ..shader = shader
          ..style = PaintingStyle.stroke
          ..strokeWidth = 6
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6),
      );
    }
    canvas.drawRRect(
      edge,
      Paint()
        ..shader = shader
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3,
    );
  }

  @override
  bool shouldRepaint(_Frame old) => old.turn != turn || old.colors != colors || old.glow != glow;
}

/// A small sample of a style, to pick it by.
class CardStyleSample extends StatelessWidget {
  const CardStyleSample({super.key, required this.style, required this.banner, required this.selected, required this.onTap});
  final CardStyle style;
  final Color banner;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    selected: selected,
    label: '${style.name} card style',
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: SizedBox(
        width: 92,
        child: Column(
          children: [
            Container(
              height: 64,
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: selected ? accent : Colors.white12, width: selected ? 2.5 : 1),
              ),
              child: StyledCard(
                style: style,
                banner: banner,
                radius: 10,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Container(height: 22, color: banner),
                    const SizedBox(height: 8),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      child: Container(
                        height: 8,
                        decoration: BoxDecoration(color: style.box(banner), borderRadius: BorderRadius.circular(4)),
                      ),
                    ),
                    if (selected) Padding(padding: const EdgeInsets.only(top: 4), child: Icon(Icons.check, size: 14, color: accent)),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 4),
            Text(style.name, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12)),
          ],
        ),
      ),
    ),
  );
}
