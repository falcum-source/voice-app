// The app's logo (the D with two sound waves on a rounded square) drawn in the appearance's colours: its accent, or
// the seasonal theme's, with the D in the ink used on the accent. The same drawing is the logo in the app (title bar,
// start and download screens) and, through [AppIconSync], the Windows app's window, taskbar and tray icon and the
// website's tab icon, so they all change when the appearance does. With the default lime it looks like the logo in
// assets/icon.
import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../desktop.dart';
import '../page_title.dart';
import 'theme.dart';

/// Draws the logo into a [size] square (the drawing is laid out on 1024 units, as the original artwork).
void paintAppLogo(Canvas canvas, double size, {required Color accent, required Color ink}) {
  canvas.save();
  canvas.scale(size / 1024);
  // The square: lighter at the top left, deeper at the bottom right, as the original's lime.
  final hsl = HSLColor.fromColor(accent);
  final light = Color.lerp(accent, Colors.white, .2)!;
  final deep = hsl.withLightness((hsl.lightness - .12).clamp(0, 1)).withSaturation(hsl.saturation * .83).toColor();
  final square = RRect.fromRectAndRadius(const Rect.fromLTWH(0, 0, 1024, 1024), const Radius.circular(225));
  canvas.drawRRect(
    square,
    Paint()..shader = ui.Gradient.linear(Offset.zero, const Offset(1024, 1024), [light, accent, deep], [0, .45, 1]),
  );
  // The D: a straight back with rounded corners and a half circle around (410, 512).
  const centre = Offset(410, 512);
  final d = Path()
    ..moveTo(330, 256)
    ..lineTo(410, 256)
    ..arcTo(Rect.fromCircle(center: centre, radius: 256), -math.pi / 2, math.pi, false)
    ..lineTo(330, 768)
    ..arcToPoint(const Offset(276, 714), radius: const Radius.circular(54))
    ..lineTo(276, 310)
    ..arcToPoint(const Offset(330, 256), radius: const Radius.circular(54))
    ..close()
    ..moveTo(368, 348)
    ..lineTo(410, 348)
    ..arcTo(Rect.fromCircle(center: centre, radius: 164), -math.pi / 2, math.pi, false)
    ..lineTo(368, 676)
    ..close();
  d.fillType = PathFillType.evenOdd;
  canvas.drawPath(d, Paint()..color = ink);
  // The two waves, 80 degrees of a ring each, the outer one fainter.
  const sweep = 80 * math.pi / 180;
  for (final (radius, width, alpha) in [(334.0, 58.0, .92), (442.0, 56.0, .62)]) {
    canvas.drawArc(
      Rect.fromCircle(center: centre, radius: radius),
      -sweep / 2,
      sweep,
      false,
      Paint()
        ..color = ink.withValues(alpha: alpha)
        ..style = PaintingStyle.stroke
        ..strokeWidth = width
        ..strokeCap = StrokeCap.butt,
    );
  }
  canvas.restore();
}

/// The logo at [size], following the appearance.
class AppLogo extends StatelessWidget {
  const AppLogo({super.key, required this.size});
  final double size;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Appearance.instance,
    builder: (context, _) => CustomPaint(size: Size.square(size), painter: _LogoPainter(accent, accentInk)),
  );
}

class _LogoPainter extends CustomPainter {
  _LogoPainter(this.accent, this.ink);
  final Color accent;
  final Color ink;

  @override
  void paint(Canvas canvas, Size size) => paintAppLogo(canvas, size.shortestSide, accent: accent, ink: ink);

  @override
  bool shouldRepaint(_LogoPainter old) => old.accent != accent || old.ink != ink;
}

/// The logo as an image of [size] pixels.
Future<ui.Image> appLogoImage(int size, {required Color accent, required Color ink}) {
  final recorder = ui.PictureRecorder();
  paintAppLogo(Canvas(recorder), size.toDouble(), accent: accent, ink: ink);
  return recorder.endRecording().toImage(size, size);
}

/// Keeps the icons outside the app (the Windows app's window, taskbar button and tray icon; the website's tab icon)
/// in the appearance's colours. Started once the appearance is loaded.
class AppIconSync {
  AppIconSync._();
  static Color? _shown;
  static Timer? _later;
  static bool _started = false;

  // Sizes Windows picks from for its small and big icons at any display scale.
  static const _windowsSizes = [16, 20, 24, 32, 40, 48, 64, 96, 256];

  static void start() {
    if (_started || !(Desktop.available || kIsWeb)) return;
    _started = true;
    Appearance.instance.addListener(_changed);
    unawaited(_update());
  }

  // Changes come quickly while a colour is being picked: the icon follows once it settles.
  static void _changed() {
    if (accent == _shown) return;
    _later?.cancel();
    _later = Timer(const Duration(milliseconds: 400), () => unawaited(_update()));
  }

  static Future<void> _update() async {
    final colour = accent, ink = accentInk;
    if (colour == _shown) return;
    _shown = colour;
    try {
      if (kIsWeb) {
        final image = await appLogoImage(64, accent: colour, ink: ink);
        final png = await image.toByteData(format: ui.ImageByteFormat.png);
        image.dispose();
        if (png != null) setPageIcon(png.buffer.asUint8List());
        return;
      }
      final icons = <({int size, Uint8List pixels})>[];
      for (final size in _windowsSizes) {
        final image = await appLogoImage(size, accent: colour, ink: ink);
        final rgba = await image.toByteData(format: ui.ImageByteFormat.rawStraightRgba);
        image.dispose();
        if (rgba != null) icons.add((size: size, pixels: rgba.buffer.asUint8List()));
      }
      // The default lime is the icon the app already has: Windows keeps its own (sharper, hand-made) one then.
      await Desktop.setAppIcon(colour == defaultAccent ? const [] : icons);
    } catch (e) {
      debugPrint('App icon: $e');
    }
  }
}
