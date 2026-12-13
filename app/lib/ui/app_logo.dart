// The app's logo (the D with two sound waves on a rounded square) drawn in the appearance's colours: its accent, or
// the seasonal theme's, with the D in the ink used on the accent. The same drawing is the logo in the app (title bar,
// start and download screens) and, through [AppIconSync], the Windows app's window, taskbar and tray icon, its
// shortcuts' icon (Start menu, desktop, pinned taskbar button) and the website's tab icon, so they all change when the
// appearance does. On the iPhone the home-screen icon is one of the preset icons drawn from it ([iosAppIcons]). With
// the default lime it looks like the logo in assets/icon.
import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../desktop.dart';
import '../page_title.dart';
import '../updater.dart' show storeApp;
import 'theme.dart';

/// Draws the logo into a [size] square (the drawing is laid out on 1024 units, as the original artwork).
/// [corner] rounds the square (0: square to the edges, as an iPhone icon, which iOS rounds itself).
void paintAppLogo(Canvas canvas, double size, {required Color accent, required Color ink, double corner = 225}) {
  canvas.save();
  canvas.scale(size / 1024);
  // The square: lighter at the top left, deeper at the bottom right, as the original's lime.
  final hsl = HSLColor.fromColor(accent);
  final light = Color.lerp(accent, Colors.white, .2)!;
  final deep = hsl.withLightness((hsl.lightness - .12).clamp(0, 1)).withSaturation(hsl.saturation * .83).toColor();
  final square = RRect.fromRectAndRadius(const Rect.fromLTWH(0, 0, 1024, 1024), Radius.circular(corner));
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
Future<ui.Image> appLogoImage(int size, {required Color accent, required Color ink, double corner = 225}) {
  final recorder = ui.PictureRecorder();
  paintAppLogo(Canvas(recorder), size.toDouble(), accent: accent, ink: ink, corner: corner);
  return recorder.endRecording().toImage(size, size);
}

/// The iPhone's home-screen icons: iOS can only switch between icons built into the app, so there is one for each
/// accent colour and seasonal theme (ios/Runner/Assets.xcassets/AppIcon-Name.appiconset, made by
/// test/app_icons_test.dart). Lime is the app's own icon (AppIcon). Any other colour gets the nearest.
final iosAppIcons = <(String, Color)>[
  ...accentChoices,
  for (final theme in seasonalThemes) (theme.name, theme.accent),
];

/// The nearest of [iosAppIcons] to [colour]: its name.
String nearestAppIcon(Color colour) {
  double distance(Color a, Color b) {
    final dr = a.r - b.r, dg = a.g - b.g, db = a.b - b.b;
    return dr * dr * 2 + dg * dg * 4 + db * db * 3; // the eye sees green differences most, then blue, then red
  }

  var best = iosAppIcons.first;
  for (final icon in iosAppIcons) {
    if (distance(icon.$2, colour) < distance(best.$2, colour)) best = icon;
  }
  return best.$1;
}

/// An .ico file holding [pngs] (each a square PNG of its size), as Windows' shortcuts take.
Uint8List icoFile(List<({int size, Uint8List png})> pngs) {
  final header = 6 + 16 * pngs.length;
  final out = Uint8List(header + pngs.fold(0, (total, png) => total + png.png.length));
  final head = ByteData.sublistView(out, 0, header)
    ..setUint16(2, 1, Endian.little) // an icon
    ..setUint16(4, pngs.length, Endian.little);
  var offset = header;
  for (var i = 0; i < pngs.length; i++) {
    final at = 6 + 16 * i, png = pngs[i];
    head
      ..setUint8(at, png.size >= 256 ? 0 : png.size)
      ..setUint8(at + 1, png.size >= 256 ? 0 : png.size)
      ..setUint16(at + 4, 1, Endian.little) // planes
      ..setUint16(at + 6, 32, Endian.little) // bits per pixel
      ..setUint32(at + 8, png.png.length, Endian.little)
      ..setUint32(at + 12, offset, Endian.little);
    offset += png.png.length;
  }
  var at = header;
  for (final png in pngs) {
    out.setAll(at, png.png);
    at += png.png.length;
  }
  return out;
}

/// Keeps the icons outside the app (the Windows app's window, taskbar button, tray icon and shortcuts; the iPhone's
/// home-screen icon; the website's tab icon) in the appearance's colours. Started once the appearance is loaded.
class AppIconSync {
  AppIconSync._();
  static Color? _shown;
  static Timer? _later;
  static bool _started = false;

  // Sizes Windows picks from for its small and big icons at any display scale.
  static const _windowsSizes = [16, 20, 24, 32, 40, 48, 64, 96, 256];
  // Sizes in the shortcuts' .ico file (Explorer's list, icon and tile views and the taskbar at any display scale).
  static const _shortcutSizes = [16, 20, 24, 32, 40, 48, 64, 96, 128, 256];

  static bool get _iphone => !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  static void start() {
    if (_started || !(Desktop.available || kIsWeb || _iphone)) return;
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
      if (_iphone) {
        // iOS shows its own "You have changed the icon" note each time: only when the icon really changes.
        final name = nearestAppIcon(colour);
        await const MethodChannel('destinova/device').invokeMethod<void>('setAppIcon', {
          'name': name == iosAppIcons.first.$1 ? null : 'AppIcon-$name',
        });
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
      final lime = colour == defaultAccent;
      await Desktop.setAppIcon(lime ? const [] : icons);
      // The taskbar's pinned button (and the Start menu's and desktop's) shows its shortcut's icon, not the window's.
      // Not the Microsoft Store's copy: its tiles come from its package.
      if (!storeApp) {
        Uint8List? ico;
        if (!lime) {
          final pngs = <({int size, Uint8List png})>[];
          for (final size in _shortcutSizes) {
            final image = await appLogoImage(size, accent: colour, ink: ink);
            final png = await image.toByteData(format: ui.ImageByteFormat.png);
            image.dispose();
            if (png != null) pngs.add((size: size, png: png.buffer.asUint8List()));
          }
          ico = icoFile(pngs);
        }
        final hex = (colour.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0');
        await Desktop.setShortcutIcon(ico, hex);
      }
    } catch (e) {
      debugPrint('App icon: $e');
    }
  }
}
