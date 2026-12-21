// A Critical Ops crosshair code in the chat (sent with /crosshair, or pasted alone): the crosshair drawn at the
// game's own size on a game-like backdrop, with the code to copy.
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:material_ui/material_ui.dart';

import '../cops_crosshair.dart';
import '../l10n/language.dart';
import 'theme.dart';

/// Whether [text] is only a Critical Ops crosshair code: the chat shows the crosshair.
bool isCrosshairCode(String text) => CopsCrosshair.looksLikeCode(text) && CopsCrosshair.parse(text) != null;

class CrosshairCard extends StatelessWidget {
  const CrosshairCard({super.key, required this.code});
  final String code;

  @override
  Widget build(BuildContext context) {
    final crosshair = CopsCrosshair.parse(code);
    if (crosshair == null) return const SizedBox.shrink();
    final trimmed = code.trim();
    // The crosshair at the size it has in the game on this screen (the screen's size in logical pixels).
    final view = View.of(context);
    final pixelRatio = view.devicePixelRatio;
    var scale = 1.0;
    try {
      final display = view.display;
      scale = crosshairGameScale(display.size / (display.devicePixelRatio > 0 ? display.devicePixelRatio : 1));
    } catch (_) {
      // No screen known for this window: one game pixel per pixel.
    }
    return Container(
      width: 260,
      margin: const EdgeInsets.only(top: 4),
      decoration: BoxDecoration(
        color: surfaceColor,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: lineColor),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            height: 170,
            child: Stack(
              fit: StackFit.expand,
              children: [
                const _Backdrop(),
                CustomPaint(painter: _CrosshairPainter(crosshair, scale: scale, pixelRatio: pixelRatio)),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
            child: Row(
              children: [
                const Icon(Icons.gps_fixed, size: 16, color: mutedText),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    context.l10n.copsCrosshair,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
                  ),
                ),
                TextButton.icon(
                  icon: const Icon(Icons.copy, size: 16),
                  label: Text(context.l10n.copsCopy),
                  onPressed: () async {
                    await Clipboard.setData(ClipboardData(text: trimmed));
                    if (context.mounted) showMessage(context, context.l10n.copsCopied);
                  },
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// A dim wall and floor, light enough on top and dark below, so every crosshair colour shows like it would in a match.
class _Backdrop extends StatelessWidget {
  const _Backdrop();

  @override
  Widget build(BuildContext context) => const DecoratedBox(
    decoration: BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [Color(0xFF8C9AA8), Color(0xFF6B7682), Color(0xFF4A4F55), Color(0xFF2E3136)],
        stops: [0, .48, .52, 1],
      ),
    ),
  );
}

/// How many of this screen's (logical) pixels one of the game's pixels is: the game draws its crosshair for a screen
/// 1080 high and scales it with the screen, so this is the size the crosshair has with the game full screen here.
double crosshairGameScale(Size screen) =>
    screen.shortestSide > 0 ? (screen.shortestSide / 1080).clamp(.25, 2.0) : 1.0;

/// Where a crosshair's parts go in a box of [size]: [arms] (up, down, left, right; empty without arms) and [dot]
/// (null without one), each to be drawn [outline] / [dotOutline] wider in the outline colour first.
class CrosshairShape {
  CrosshairShape(CopsCrosshair c, Size size, {required double scale, double pixelRatio = 1}) {
    final centre = size.center(Offset.zero);
    // On screen each slider step is the crosshair size (27%: 0.27) of one of the game's pixels. Drawn at the game's
    // own size ([scale]), or smaller if it wouldn't fit.
    // The gap slider is the whole opening between two facing arms, so each arm starts half of it from the centre.
    final armReach = c.arms ? c.gap / 2 + c.length + c.outline : 0;
    final reach = (armReach + (c.dot ? c.dotSize / 2 + c.dotOutline : 0)) * c.size;
    final fits = reach <= 0 ? scale : size.shortestSide * .45 / reach;
    final step = c.size * (fits < scale ? fits : scale);
    // In whole screen pixels like the game, so a line one or two pixels thick stays sharp; never thinner than one.
    final ratio = pixelRatio > 0 ? pixelRatio : 1.0;
    double whole(double v) => (v * ratio).roundToDouble() / ratio;
    double shown(double v) => v <= 0 ? 0 : (whole(v) < 1 / ratio ? 1 / ratio : whole(v));
    if (c.arms && c.length > 0 && c.thickness > 0) {
      final t = shown(c.thickness * step), length = shown(c.length * step), gap = whole(c.gap * step);
      final left = whole(centre.dx - t / 2), top = whole(centre.dy - t / 2);
      final gapLeft = whole(centre.dx - gap / 2), gapTop = whole(centre.dy - gap / 2);
      arms = [
        Rect.fromLTWH(left, gapTop - length, t, length),
        Rect.fromLTWH(left, gapTop + gap, t, length),
        Rect.fromLTWH(gapLeft - length, top, length, t),
        Rect.fromLTWH(gapLeft + gap, top, length, t),
      ];
      outline = shown(c.outline * step);
    }
    if (c.dot && c.dotSize > 0) {
      final d = shown(c.dotSize * step);
      dot = Rect.fromLTWH(whole(centre.dx - d / 2), whole(centre.dy - d / 2), d, d);
      dotOutline = shown(c.dotOutline * step);
    }
  }

  List<Rect> arms = const [];
  Rect? dot;
  double outline = 0, dotOutline = 0;
}

class _CrosshairPainter extends CustomPainter {
  _CrosshairPainter(this.c, {required this.scale, required this.pixelRatio});
  final CopsCrosshair c;
  final double scale, pixelRatio;

  @override
  void paint(Canvas canvas, Size size) {
    final shape = CrosshairShape(c, size, scale: scale, pixelRatio: pixelRatio);
    if (shape.outline > 0) {
      final paint = Paint()..color = Color(c.outlineColor);
      for (final arm in shape.arms) {
        canvas.drawRect(arm.inflate(shape.outline), paint);
      }
    }
    final paint = Paint()..color = Color(c.color);
    for (final arm in shape.arms) {
      canvas.drawRect(arm, paint);
    }
    final dot = shape.dot;
    if (dot != null) {
      void draw(Rect r, Color colour) =>
          c.roundDot ? canvas.drawOval(r, Paint()..color = colour) : canvas.drawRect(r, Paint()..color = colour);
      if (shape.dotOutline > 0) draw(dot.inflate(shape.dotOutline), Color(c.dotOutlineColor));
      draw(dot, Color(c.dotColor));
    }
  }

  @override
  bool shouldRepaint(_CrosshairPainter old) => old.c != c || old.scale != scale || old.pixelRatio != pixelRatio;
}
