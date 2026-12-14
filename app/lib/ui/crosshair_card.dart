// A Critical Ops crosshair code in the chat (sent with /crosshair, or pasted alone): the crosshair drawn on a
// game-like backdrop, with the code to copy.
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:material_ui/material_ui.dart';

import '../cops_crosshair.dart';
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
                CustomPaint(painter: _CrosshairPainter(crosshair)),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
            child: Row(
              children: [
                const Icon(Icons.gps_fixed, size: 16, color: mutedText),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    'Critical Ops crosshair',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
                  ),
                ),
                TextButton.icon(
                  icon: const Icon(Icons.copy, size: 16),
                  label: const Text('Copy code'),
                  onPressed: () async {
                    await Clipboard.setData(ClipboardData(text: trimmed));
                    if (context.mounted) showMessage(context, 'Crosshair code copied. Paste it in Settings > Crosshair.');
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

class _CrosshairPainter extends CustomPainter {
  _CrosshairPainter(this.c);
  final CopsCrosshair c;

  @override
  void paint(Canvas canvas, Size size) {
    final centre = size.center(Offset.zero);
    final reach = c.gap + c.length + 1;
    // Twice the game's size when it fits, smaller when it's a big one.
    final scale = (size.shortestSide * .42 / (reach < 1 ? 1 : reach)).clamp(.5, 2.0);
    final t = c.thickness * scale;
    final gap = c.gap * scale;
    final length = c.length * scale;
    final outline = c.outline ? 1.0 * scale : 0.0;

    final arms = <Rect>[
      if (length > 0) ...[
        if (!c.tStyle) Rect.fromLTRB(centre.dx - t / 2, centre.dy - gap - length, centre.dx + t / 2, centre.dy - gap),
        Rect.fromLTRB(centre.dx - t / 2, centre.dy + gap, centre.dx + t / 2, centre.dy + gap + length),
        Rect.fromLTRB(centre.dx - gap - length, centre.dy - t / 2, centre.dx - gap, centre.dy + t / 2),
        Rect.fromLTRB(centre.dx + gap, centre.dy - t / 2, centre.dx + gap + length, centre.dy + t / 2),
      ],
    ];
    final outlinePaint = Paint()..color = Color(c.outlineColor).withValues(alpha: c.outlineOpacity);
    final armPaint = Paint()..color = Color(c.color);
    if (outline > 0) {
      for (final arm in arms) {
        canvas.drawRect(arm.inflate(outline), outlinePaint);
      }
    }
    for (final arm in arms) {
      canvas.drawRect(arm, armPaint);
    }
    if (c.dot && c.dotSize > 0) {
      final half = c.dotSize * scale / 2;
      final dot = Rect.fromCenter(center: centre, width: half * 2, height: half * 2);
      if (outline > 0) {
        canvas.drawRect(
          dot.inflate(outline),
          Paint()..color = Color(c.dotOutlineColor).withValues(alpha: c.outlineOpacity),
        );
      }
      canvas.drawRect(dot, Paint()..color = Color(c.dotColor));
    }
  }

  @override
  bool shouldRepaint(_CrosshairPainter old) => old.c != c;
}
