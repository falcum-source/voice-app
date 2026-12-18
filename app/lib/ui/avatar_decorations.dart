// Profile picture decorations: something drawn on or around someone's profile picture (a ring, a halo, horns, wings,
// flames, a little creature sitting on it...), to buy in the shop later.
//
// NOT USED ANYWHERE YET: nothing in the app shows a decoration, nobody can pick one and the server doesn't know them.
// They stay private until the owner puts them in the shop. Don't wire this into avatars, profiles, pickers, the shop or
// the server without the owner's OK.
//
// How to add one: add an [AvatarDecor] to [upcomingAvatarDecors] with a unique id and a painter for what goes behind
// the picture ([AvatarDecor.behind], e.g. wings, a glow) and/or in front of it ([AvatarDecor.front], e.g. a crown,
// a ring, sparkles). Both paint on a square [AvatarDecor.spread] times the picture's size, centred on the picture, so
// a decoration can reach outside it. `t` goes from 0 to 1 and round again every [AvatarDecor.period] (always 0 for one
// that doesn't move): loop it so 1 looks the same as 0.
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'gpt1_ink.dart';
import 'window_active.dart';

part 'avatar_upcoming_gpt1.dart';
part 'avatar_decorations_claude1.dart';

/// Paints part of a decoration. [canvas] is [size] (the whole decoration area); [picture] is where the profile picture
/// is in it (a circle in that square); [t] is the animation's place, 0 to 1.
typedef AvatarDecorPainter = void Function(Canvas canvas, Size size, Rect picture, double t);

class AvatarDecor {
  const AvatarDecor(
    this.id,
    this.name, {
    this.behind,
    this.front,
    this.spread = 1.4,
    this.moving = true,
    this.period = const Duration(seconds: 4),
  });

  /// Saved by name later on, like card styles: lowercase with dashes, never reused.
  final String id;
  final String name;
  final AvatarDecorPainter? behind;
  final AvatarDecorPainter? front;

  /// How big the decoration's area is next to the picture (1.4: it reaches 20% of the picture's size past each side).
  final double spread;

  /// Whether it moves; a still one is drawn once.
  final bool moving;

  /// How long one loop takes: a whole number of seconds that 60 divides (2, 3, 4, 5, 6, 10, 12, 15, 20, 30 or 60), so
  /// every decoration follows one shared clock without a jump.
  final Duration period;
}

/// A profile picture with a decoration on and around it. Takes the picture's own size: the decoration draws past it
/// without changing the layout, so it can go round any avatar.
class AvatarDecoration extends StatelessWidget {
  const AvatarDecoration({super.key, required this.decor, required this.size, required this.child});

  /// None: just [child].
  final AvatarDecor? decor;

  /// The picture's size (it's round and [size] wide).
  final double size;
  final Widget child;

  // One clock for every decoration on screen (one turn a minute); it stops while the app is in the background or
  // nothing uses it.
  static final _clock = SlowClock(const Duration(seconds: 60), displaySync: true);

  @override
  Widget build(BuildContext context) {
    final d = decor;
    if (d == null) return SizedBox.square(dimension: size, child: child);
    final moving = d.moving && TickerMode.valuesOf(context).enabled && !MediaQuery.disableAnimationsOf(context);
    final area = size * d.spread;
    final picture = Rect.fromCenter(center: Offset(area / 2, area / 2), width: size, height: size);
    CustomPaint layer(AvatarDecorPainter paint) =>
        CustomPaint(size: Size.square(area), painter: _DecorPainter(paint, picture, d.period, moving ? _clock : null));
    return SizedBox.square(
      dimension: size,
      child: Stack(
        clipBehavior: Clip.none,
        alignment: Alignment.center,
        children: [
          if (d.behind != null)
            Positioned(
              left: (size - area) / 2,
              top: (size - area) / 2,
              child: IgnorePointer(child: layer(d.behind!)),
            ),
          child,
          if (d.front != null)
            Positioned(
              left: (size - area) / 2,
              top: (size - area) / 2,
              child: IgnorePointer(child: layer(d.front!)),
            ),
        ],
      ),
    );
  }
}

class _DecorPainter extends CustomPainter {
  _DecorPainter(this.paintDecor, this.picture, this.period, this.clock) : super(repaint: clock);
  final AvatarDecorPainter paintDecor;
  final Rect picture;
  final Duration period;
  final SlowClock? clock;

  @override
  void paint(Canvas canvas, Size size) {
    var t = 0.0;
    final c = clock;
    if (c != null) {
      // The shared clock turns once a minute; a decoration loops a whole number of times in it.
      t = (c.value * c.period.inMicroseconds / period.inMicroseconds) % 1;
    }
    paintDecor(canvas, size, picture, t);
  }

  @override
  bool shouldRepaint(_DecorPainter old) =>
      old.paintDecor != paintDecor || old.picture != picture || old.period != period;
}

/// The decoration with this id, or null.
AvatarDecor? avatarDecorFor(String? id) {
  for (final d in upcomingAvatarDecors) {
    if (d.id == id) return d;
  }
  return null;
}

/// Private decorations, not shown anywhere yet (see the top of this file). The first ones are simple examples of how
/// a decoration is made.
const upcomingAvatarDecors = <AvatarDecor>[
  AvatarDecor('example-glow-ring', 'Glow ring', behind: _glowRingBehind, front: _glowRingFront),
  AvatarDecor('example-halo', 'Halo', front: _halo, spread: 1.6, period: Duration(seconds: 3)),
  AvatarDecor('example-sparkles', 'Sparkles', front: _sparkles, period: Duration(seconds: 6)),
  AvatarDecor('gpt1-hellfire', 'Hellfire', spread: 1.64, front: _Ornament.paintHellfire, period: Duration(seconds: 4)),
  AvatarDecor('gpt1-grave-lord', 'Grave lord', spread: 1.64, front: _Ornament.paintGraveLord, period: Duration(seconds: 5)),
  AvatarDecor('gpt1-night-flight', 'Night flight', spread: 1.64, front: _Ornament.paintNightFlight, period: Duration(seconds: 6)),
  AvatarDecor('gpt1-sun-king', 'Sun king', spread: 1.64, front: _Ornament.paintSunKing, period: Duration(seconds: 4)),
  AvatarDecor('gpt1-star-fall', 'Star fall', spread: 1.64, front: _Ornament.paintStarFall, period: Duration(seconds: 5)),
  AvatarDecor('gpt1-cupid', 'Cupid', spread: 1.64, front: _Ornament.paintCupid, period: Duration(seconds: 6)),
  AvatarDecor('gpt1-bloom-veil', 'Bloom veil', spread: 1.64, front: _Ornament.paintBloomVeil, period: Duration(seconds: 4)),
  AvatarDecor('gpt1-dream-ears', 'Dream ears', spread: 1.64, front: _Ornament.paintDreamEars, period: Duration(seconds: 5)),
  AvatarDecor('gpt1-fairy-dust', 'Fairy dust', spread: 1.64, front: _Ornament.paintFairyDust, period: Duration(seconds: 6)),
  AvatarDecor('gpt1-tiny-nap', 'Tiny nap', spread: 1.64, front: _Ornament.paintTinyNap, period: Duration(seconds: 4)),
  AvatarDecor('gpt1-target-lock', 'Target lock', spread: 1.64, front: _Ornament.paintTargetLock, period: Duration(seconds: 5)),
  AvatarDecor('gpt1-gold-stack', 'Gold stack', spread: 1.64, front: _Ornament.paintGoldStack, period: Duration(seconds: 6)),
  AvatarDecor('gpt1-jet-boost', 'Jet boost', spread: 1.64, front: _Ornament.paintJetBoost, period: Duration(seconds: 4)),
  AvatarDecor('gpt1-high-rank', 'High rank', spread: 1.64, front: _Ornament.paintHighRank, period: Duration(seconds: 5)),
  AvatarDecor('gpt1-bass-drop', 'Bass drop', spread: 1.64, front: _Ornament.paintBassDrop, period: Duration(seconds: 6)),
  // Batch claude-1 (ids start with claude1-), drawn in avatar_decorations_claude1.dart.
  ..._claude1AvatarDecors,
];

// A soft glow behind the picture and a ring that turns round it.
void _glowRingBehind(Canvas canvas, Size size, Rect picture, double t) {
  final pulse = .75 + .25 * math.sin(2 * math.pi * t);
  canvas.drawCircle(
    picture.center,
    picture.width / 2 + 3,
    Paint()
      ..color = const Color(0xFFB57BFF).withValues(alpha: .55 * pulse)
      ..maskFilter = MaskFilter.blur(BlurStyle.normal, picture.width * .12),
  );
}

void _glowRingFront(Canvas canvas, Size size, Rect picture, double t) {
  final ring = picture.inflate(picture.width * .04);
  canvas.drawArc(
    ring,
    0,
    2 * math.pi,
    false,
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = picture.width * .05
      ..shader = SweepGradient(
        colors: const [Color(0xFF5AA8FF), Color(0xFFB57BFF), Color(0xFFFF6FC8), Color(0xFF5AA8FF)],
        transform: GradientRotation(2 * math.pi * t),
      ).createShader(ring),
  );
}

// A golden ring floating above the picture, bobbing up and down.
void _halo(Canvas canvas, Size size, Rect picture, double t) {
  final y = picture.top - picture.height * (.08 + .03 * math.sin(2 * math.pi * t));
  final halo = Rect.fromCenter(
    center: Offset(picture.center.dx, y),
    width: picture.width * .7,
    height: picture.height * .18,
  );
  canvas.drawOval(
    halo,
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = picture.width * .045
      ..color = const Color(0xFFFFE08A)
      ..maskFilter = MaskFilter.blur(BlurStyle.solid, picture.width * .03),
  );
}

// Little four-pointed stars that twinkle round the picture.
void _sparkles(Canvas canvas, Size size, Rect picture, double t) {
  const count = 6;
  final paint = Paint()..color = Colors.white;
  for (var i = 0; i < count; i++) {
    final angle = 2 * math.pi * i / count + .4;
    final r = picture.width * (.55 + .06 * (i % 2));
    final at = picture.center + Offset(math.cos(angle), math.sin(angle)) * r;
    final glow = math.max(0.0, math.sin(2 * math.pi * (t + i / count)));
    if (glow < .05) continue;
    final s = picture.width * .07 * glow;
    final star = Path()
      ..moveTo(at.dx, at.dy - s)
      ..quadraticBezierTo(at.dx, at.dy, at.dx + s, at.dy)
      ..quadraticBezierTo(at.dx, at.dy, at.dx, at.dy + s)
      ..quadraticBezierTo(at.dx, at.dy, at.dx - s, at.dy)
      ..quadraticBezierTo(at.dx, at.dy, at.dx, at.dy - s)
      ..close();
    canvas.drawPath(star, paint..color = Colors.white.withValues(alpha: glow));
  }
}
