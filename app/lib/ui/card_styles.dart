// Styles people pick for their profile card (Settings > Profile): a background behind the card and, for some, a frame
// around it that glows or slowly turns. Saved by name on the server; a style this app doesn't know shows as Plain.
import 'dart:math';
import 'dart:ui' show ImageFilter;

import 'package:material_ui/material_ui.dart';

import 'theme.dart';

/// Something drawn over a card, moving: snow falling, or a string of lights twinkling along the top.
enum CardDecor { none, snow, lights }

class CardStyle {
  const CardStyle(this.id, this.name, {this.colors, this.frame, this.turning = false, this.glow = false, this.fromBanner = false, this.decor = CardDecor.none});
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

  /// Drawn over the card.
  final CardDecor decor;

  /// Whether anything on the card moves.
  bool get moving => (turning && frame != null) || decor != CardDecor.none;

  bool get plain => colors == null && !fromBanner && frame == null && decor == CardDecor.none;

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
  // Christmas.
  CardStyle(
    'christmas',
    'Christmas',
    colors: [Color(0xFF8E1B24), Color(0xFF2A0709)],
    frame: [Color(0xFFFFD36B), Color(0xFFB8860B), Color(0xFFFFF1C4), Color(0xFFB8860B), Color(0xFFFFD36B)],
    turning: true,
    decor: CardDecor.lights,
  ),
  CardStyle(
    'evergreen',
    'Evergreen',
    colors: [Color(0xFF1F5A34), Color(0xFF07160C)],
    frame: [Color(0xFFE53935), Color(0xFFFFD36B), Color(0xFFE53935)],
    turning: true,
    glow: true,
    decor: CardDecor.snow,
  ),
  CardStyle(
    'candy-cane',
    'Candy cane',
    colors: [Color(0xFF3A1016), Color(0xFF12060A)],
    frame: [..._candy, ..._candy, ..._candy, ..._candy, ..._candy, ..._candy, Color(0xFFE8263A)],
    turning: true,
  ),
  CardStyle(
    'gingerbread',
    'Gingerbread',
    colors: [Color(0xFF6B3E1E), Color(0xFF26140A)],
    frame: [Color(0xFFFFFFFF), Color(0xFFF3E6D8), Color(0xFFFFFFFF)],
    decor: CardDecor.lights,
  ),
  // Winter.
  CardStyle('snowfall', 'Snowfall', colors: [Color(0xFF233A63), Color(0xFF0A1122)], decor: CardDecor.snow),
  CardStyle(
    'frost',
    'Frost',
    colors: [Color(0xFF3F6E8C), Color(0xFF101E2B)],
    frame: [Color(0xFFBFEFFF), Color(0xFFFFFFFF), Color(0xFF7FCBEA), Color(0xFFFFFFFF), Color(0xFFBFEFFF)],
    turning: true,
    glow: true,
    decor: CardDecor.snow,
  ),
  CardStyle(
    'aurora',
    'Aurora',
    colors: [Color(0xFF0B2A2E), Color(0xFF060A14)],
    frame: [Color(0xFF3DFFB0), Color(0xFF2FC4FF), Color(0xFFA66BFF), Color(0xFF2FC4FF), Color(0xFF3DFFB0)],
    turning: true,
    glow: true,
  ),
];

const _candy = [Color(0xFFE8263A), Color(0xFFE8263A), Color(0xFFFFFFFF), Color(0xFFFFFFFF)];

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
    if (widget.style.moving) {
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
    final box = DecoratedBox(
      decoration: BoxDecoration(
        color: colors == null ? panelColor : null,
        gradient: colors == null
            ? null
            : LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: colors),
      ),
      child: widget.child,
    );
    // With a see-through theme the card's colours let what's behind show through: blur it, so text under the card
    // can't be read through it.
    final body = ClipRect(
      child: BackdropFilter(filter: ImageFilter.blur(sigmaX: 30, sigmaY: 30), child: box),
    );
    final frame = style.frame;
    if (frame == null && style.decor == CardDecor.none) return body;
    return AnimatedBuilder(
      animation: _turn,
      builder: (context, child) => CustomPaint(
        foregroundPainter: _Frame(
          frame,
          style.turning ? _turn.value : 0,
          glow: style.glow,
          radius: widget.radius,
          decor: style.decor,
          time: _turn.value,
        ),
        child: child,
      ),
      child: body,
    );
  }
}

class _Frame extends CustomPainter {
  _Frame(this.colors, this.turn, {required this.glow, required this.radius, this.decor = CardDecor.none, this.time = 0});
  final List<Color>? colors;
  final double turn;
  final bool glow;
  final double radius;
  final CardDecor decor;

  /// Where the card's loop is, 0 to 1 (it repeats every few seconds).
  final double time;

  static const _bulbs = [Color(0xFFFF4D4D), Color(0xFF4DFF88), Color(0xFFFFD84D), Color(0xFF4DB8FF)];

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.save();
    canvas.clipRRect(RRect.fromRectAndRadius(rect, Radius.circular(radius)));
    switch (decor) {
      case CardDecor.snow:
        _snow(canvas, size);
      case CardDecor.lights:
        _lights(canvas, size);
      case CardDecor.none:
        break;
    }
    canvas.restore();
    final colors = this.colors;
    if (colors == null) return;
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

  /// Flakes falling, each swaying a little; they come round again where they started, so the loop doesn't jump.
  void _snow(Canvas canvas, Size size) {
    final scale = (size.width / 360).clamp(.35, 1.4).toDouble();
    final count = (size.width * size.height / 2600).clamp(10, 90).round();
    final random = Random(7);
    final paint = Paint();
    for (var i = 0; i < count; i++) {
      final x0 = random.nextDouble(), y0 = random.nextDouble(), phase = random.nextDouble();
      final speed = 1 + random.nextInt(2); // times down the card per loop
      final r = (1 + random.nextDouble() * 1.8) * scale;
      final y = ((y0 + time * speed) % 1) * (size.height + 10) - 5;
      final x = x0 * size.width + sin((time * speed + phase) * 2 * pi) * 6 * scale;
      paint.color = Colors.white.withValues(alpha: .35 + .35 * (r / (2.8 * scale)));
      canvas.drawCircle(Offset(x, y), r, paint);
    }
  }

  /// A string of coloured bulbs hanging along the top, twinkling.
  void _lights(Canvas canvas, Size size) {
    final scale = (size.width / 360).clamp(.3, 1.4).toDouble();
    final gap = 30 * scale;
    final count = (size.width / gap).floor() + 1;
    final sag = 7 * scale, top = 6 * scale;
    double wireY(double x) => top + sin((x / gap) * pi).abs() * sag;
    final wire = Path()..moveTo(0, wireY(0));
    for (var x = 2.0; x <= size.width; x += 2) {
      wire.lineTo(x, wireY(x));
    }
    canvas.drawPath(
      wire,
      Paint()
        ..color = const Color(0xFF1C2B1C)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4 * scale,
    );
    for (var i = 0; i < count; i++) {
      final x = (i + .5) * gap;
      if (x > size.width) break;
      final at = Offset(x, wireY(x) + 5 * scale);
      final color = _bulbs[i % _bulbs.length];
      final bright = .55 + .45 * (.5 + .5 * sin((time * 3 + i * .37) * 2 * pi));
      canvas.drawCircle(
        at,
        9 * scale,
        Paint()
          ..color = color.withValues(alpha: .45 * bright)
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, 6 * scale),
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromCenter(center: at, width: 5.5 * scale, height: 8 * scale), Radius.circular(3 * scale)),
        Paint()..color = Color.lerp(color.withValues(alpha: 1), Colors.white, .25 * bright)!.withValues(alpha: .6 + .4 * bright),
      );
    }
  }

  @override
  bool shouldRepaint(_Frame old) =>
      old.turn != turn || old.time != time || old.colors != colors || old.glow != glow || old.decor != decor;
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
