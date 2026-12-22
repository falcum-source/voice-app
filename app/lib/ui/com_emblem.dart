import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../api.dart' show ProfileLook;
import '../com.dart';
import '../l10n/language.dart';
import 'theme.dart';

/// The emblem of a COM rank, by the title the server gives it (server/com-missions.mjs). Each has its own outline and
/// colour, so it can be told apart at the size of a line of text. A title this app doesn't know gets a plain shield.
class ComEmblem extends StatelessWidget {
  const ComEmblem(this.title, {super.key, this.size = 24});
  ComEmblem.of(ComRank rank, {super.key, this.size = 24}) : title = rank.placed ? rank.title : '';
  final String title;
  final double size;

  static const titles = ['Recruit', 'Scout', 'Striker', 'Vanguard', 'Ace', 'Elite', 'Legend'];

  static Color colorOf(String? title) => switch (title) {
    'Recruit' => const Color(0xFF9AA5B3),
    'Scout' => const Color(0xFF63C584),
    'Striker' => const Color(0xFFFF9A5C),
    'Vanguard' => const Color(0xFF2BB5C2),
    'Ace' => const Color(0xFFFF4D68),
    'Elite' => const Color(0xFFA67CFF),
    'Legend' => const Color(0xFFFFD65C),
    _ => mutedText,
  };

  /// Draws the emblem around the canvas' origin, for an animation. No [title] is the shield of a player without a rank.
  static void draw(Canvas canvas, String? title, double size) {
    canvas.save();
    canvas.translate(-size / 2, -size / 2);
    if (titles.contains(title)) {
      _Emblem(title!).paint(canvas, Size.square(size));
    } else {
      canvas.scale(size / 48);
      canvas.drawPath(
        Path()
          ..moveTo(24, 5)
          ..lineTo(40, 11)
          ..lineTo(40, 23)
          ..quadraticBezierTo(39, 37, 24, 43)
          ..quadraticBezierTo(9, 37, 8, 23)
          ..lineTo(8, 11)
          ..close(),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeJoin = StrokeJoin.round
          ..strokeWidth = 3.4
          ..color = mutedText,
      );
    }
    canvas.restore();
  }

  @override
  Widget build(BuildContext context) => titles.contains(title)
      ? CustomPaint(size: Size.square(size), painter: _Emblem(title))
      : Icon(Icons.shield_outlined, size: size, color: mutedText);
}

/// Drawn on a 48-unit grid.
class _Emblem extends CustomPainter {
  _Emblem(this.title);
  final String title;

  @override
  bool shouldRepaint(_Emblem old) => old.title != title;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 48);
    final ink = Paint()..isAntiAlias = true;
    void fill(int color, Path path) => canvas.drawPath(
      path,
      ink
        ..style = PaintingStyle.fill
        ..color = Color(color),
    );
    void edge(int color, Path path, double width) => canvas.drawPath(
      path,
      ink
        ..style = PaintingStyle.stroke
        ..strokeJoin = StrokeJoin.round
        ..strokeWidth = width
        ..color = Color(color),
    );
    Path poly(List<double> p) {
      final path = Path()..moveTo(p[0], p[1]);
      for (int i = 2; i < p.length; i += 2) {
        path.lineTo(p[i], p[i + 1]);
      }
      return path..close();
    }

    Path round(double r, [double y = 24]) => Path()..addOval(Rect.fromCircle(center: Offset(24, y), radius: r));
    Path star(int points, double outer, double inner, [double y = 24]) {
      final path = Path();
      for (int i = 0; i < points * 2; i++) {
        final p = Offset(24, y) + Offset.fromDirection(-pi / 2 + i * pi / points, i.isEven ? outer : inner);
        i == 0 ? path.moveTo(p.dx, p.dy) : path.lineTo(p.dx, p.dy);
      }
      return path..close();
    }

    void mirrored(void Function() draw) {
      draw();
      canvas.save();
      canvas.translate(48, 0);
      canvas.scale(-1, 1);
      draw();
      canvas.restore();
    }

    switch (title) {
      case 'Recruit':
        fill(0xFF2B3038, round(20));
        edge(0xFF9AA5B3, round(19), 3);
        fill(0xFFDCE3EB, poly([13, 29, 24, 18, 35, 29, 35, 35, 24, 24, 13, 35]));
      case 'Scout':
        fill(0xFF1C4A2E, poly([24, 1, 47, 24, 24, 47, 1, 24]));
        edge(0xFF63C584, poly([24, 3, 45, 24, 24, 45, 3, 24]), 3);
        fill(0xFFD8FFE2, star(4, 16, 4.6));
        fill(0xFF63C584, poly([24, 8, 24, 24, 27.3, 20.7]));
        fill(0xFF63C584, poly([24, 40, 24, 24, 20.7, 27.3]));
        fill(0xFF1C4A2E, round(2.4));
      case 'Striker':
        final hex = poly([24, 6, 40, 15, 40, 33, 24, 42, 8, 33, 8, 15]);
        fill(0xFF4A2A1C, hex);
        edge(0xFFFF9A5C, hex, 2.6);
        mirrored(() {
          canvas.save();
          canvas.translate(24, 24);
          canvas.rotate(pi / 4);
          fill(0xFFF3F7FB, poly([-2.8, 13, -2.8, -20, 0, -25, 2.8, -20, 2.8, 13]));
          fill(0xFF93A2B3, poly([0, 13, 0, -25, 2.8, -20, 2.8, 13]));
          fill(0xFFFF9A5C, poly([-7, 12, 7, 12, 7, 15.5, -7, 15.5]));
          fill(0xFFFFD0A8, poly([-1.8, 15.5, 1.8, 15.5, 1.8, 23, -1.8, 23]));
          canvas.restore();
        });
      case 'Vanguard':
        Path shield(double s) => Path()
          ..moveTo(24, 24 - 23 * s)
          ..quadraticBezierTo(32, 24 - 18 * s, 24 + 19 * s, 24 - 18 * s)
          ..quadraticBezierTo(24 + 21 * s, 24 + 11 * s, 24, 24 + 23 * s)
          ..quadraticBezierTo(24 - 21 * s, 24 + 11 * s, 24 - 19 * s, 24 - 18 * s)
          ..quadraticBezierTo(16, 24 - 18 * s, 24, 24 - 23 * s)
          ..close();
        fill(0xFFE0A064, shield(1));
        fill(0xFF135A66, shield(.83));
        canvas.save();
        canvas.clipRect(const Rect.fromLTRB(0, 0, 24, 48));
        fill(0xFF2B95A0, shield(.83));
        canvas.restore();
        for (final y in [15.0, 25.0]) {
          fill(0xFFFFE8C8, poly([13, y + 8, 24, y - 1, 35, y + 8, 35, y + 14, 24, y + 5, 13, y + 14]));
        }
      case 'Ace':
        mirrored(() {
          for (final (dy, reach, tip) in [(0.0, 0.0, 9.0), (7.0, 3.0, 19.0), (14.0, 7.0, 28.0)]) {
            fill(0xFFFFFFFF, poly([20, 17 + dy, reach, tip, reach + 5, tip + 9, 20, 26 + dy]));
            edge(0xFFD5546A, poly([20, 17 + dy, reach, tip, reach + 5, tip + 9, 20, 26 + dy]), .9);
          }
        });
        Path spade(double s) => Path()
          ..moveTo(24, 23 - 21 * s)
          ..cubicTo(24 + 4 * s, 23 - 10 * s, 24 + 17 * s, 23 - 4 * s, 24 + 15 * s, 23 + 8 * s)
          ..cubicTo(24 + 13 * s, 23 + 15 * s, 24 + 5 * s, 23 + 14 * s, 24 + 3 * s, 23 + 9 * s)
          ..quadraticBezierTo(24 + 4 * s, 23 + 17 * s, 24 + 9 * s, 23 + 21 * s)
          ..lineTo(24 - 9 * s, 23 + 21 * s)
          ..quadraticBezierTo(24 - 4 * s, 23 + 17 * s, 24 - 3 * s, 23 + 9 * s)
          ..cubicTo(24 - 5 * s, 23 + 14 * s, 24 - 13 * s, 23 + 15 * s, 24 - 15 * s, 23 + 8 * s)
          ..cubicTo(24 - 17 * s, 23 - 4 * s, 24 - 4 * s, 23 - 10 * s, 24, 23 - 21 * s)
          ..close();
        fill(0xFFFFFFFF, spade(1.06));
        fill(0xFFE0213F, spade(.92));
        fill(0xFFFFFFFF, star(5, 6.6, 2.8, 25));
      case 'Elite':
        final crown = poly([6, 38, 2, 13, 13, 23, 24, 4, 35, 23, 46, 13, 42, 38]);
        fill(0xFF6B38D6, crown);
        fill(0xFFA67CFF, poly([6, 38, 2, 13, 13, 23, 13, 38]));
        fill(0xFFA67CFF, poly([13, 23, 24, 4, 24, 38, 13, 38]));
        edge(0xFFE9DAFF, crown, 2);
        fill(0xFFE9DAFF, poly([5, 37, 43, 37, 42, 45, 6, 45]));
        for (final (x, y) in [(2.8, 12.0), (24.0, 4.0), (45.2, 12.0)]) {
          fill(0xFFFFFFFF, Path()..addOval(Rect.fromCircle(center: Offset(x, y), radius: 2.8)));
        }
        fill(0xFFFF7AD0, poly([24, 20, 29, 27, 24, 34, 19, 27]));
        fill(0xFFFFD3F0, poly([24, 20, 24, 27, 19, 27]));
      case 'Legend':
        fill(0x55FFC23D, star(16, 24, 16));
        mirrored(() {
          for (int i = 0; i < 6; i++) {
            final a = .5 * pi + .3 + i * .42;
            final at = const Offset(24, 24) + Offset.fromDirection(a, 18.5);
            canvas.save();
            canvas.translate(at.dx, at.dy);
            canvas.rotate(a + pi / 2 + .35);
            fill(
              i.isEven ? 0xFFFFD65C : 0xFFE09A22,
              Path()
                ..moveTo(-6.5, 0)
                ..quadraticBezierTo(0, -6.5, 7, 0)
                ..quadraticBezierTo(0, 5, -6.5, 0),
            );
            canvas.restore();
          }
        });
        fill(0xFF14296B, round(13.5));
        edge(0xFFFFE9A3, round(13.5), 2);
        fill(0xFFFFFFFF, poly([20.6, 31, 20.6, 7, 24, 1, 27.4, 7, 27.4, 31]));
        fill(0xFFB4C6E8, poly([24, 31, 24, 1, 27.4, 7, 27.4, 31]));
        fill(0xFFFFC23D, poly([14.5, 29, 33.5, 29, 32, 33.5, 16, 33.5]));
        fill(0xFFFFC23D, poly([22, 33.5, 26, 33.5, 26, 42, 24, 45, 22, 42]));
    }
    canvas.restore();
  }
}

/// The two versions of a COM card: its scene over your banner, or your banner in view with the scene below it. Nothing
/// without a banner picture, where the scene always takes that place.
class ComBannerChoice extends StatelessWidget {
  const ComBannerChoice(this.look, this.onChanged, {super.key});
  final ProfileLook look;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    if (look.banner == null) return const SizedBox.shrink();
    final s = context.l10n;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: SegmentedButton<bool>(
        showSelectedIcon: false,
        segments: [
          ButtonSegment(
            value: true,
            icon: const Icon(Icons.landscape_outlined),
            label: Text(s.comCoverBanner, textAlign: TextAlign.center),
          ),
          ButtonSegment(
            value: false,
            icon: const Icon(Icons.image_outlined),
            label: Text(s.comShowBanner, textAlign: TextAlign.center),
          ),
        ],
        selected: {look.keepBannerEffect},
        onSelectionChanged: (choice) => onChanged(choice.first),
      ),
    );
  }
}
