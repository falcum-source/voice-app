// The app's logo (the D with two sound waves on a rounded square) drawn in the appearance's colours: its accent, or
// the seasonal theme's, with the D in the ink used on the accent. The same drawing is the logo in the app (title bar,
// start and download screens) and, through [AppIconSync], the Windows app's window, taskbar and tray icon, its
// shortcuts' icon (Start menu, desktop, pinned taskbar button) and the website's tab icon, so they all change when the
// appearance does. On the iPhone and Android the home-screen icon is one of the preset icons drawn from it
// ([homeIcons]). With the default lime it looks like the logo in assets/icon.
import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../desktop.dart';
import '../page_title.dart';
import '../updater.dart' show storeApp;
import 'glass_window.dart' show canSeeThrough;
import 'theme.dart';

/// How the logo's square looks: solid (the usual), frosted glass (with Settings → Appearance → Frosted glass), or
/// see-through (the Windows app's see-through window: the square lets what's behind it show).
enum LogoLook { solid, frosted, seeThrough }

/// Draws the logo into a [size] square (the drawing is laid out on 1024 units, as the original artwork).
/// [corner] rounds the square (0: square to the edges, as an iPhone icon, which iOS rounds itself). [look]: see
/// [LogoLook]; [clearness] how see-through a see-through square is (the glass level, 0 to 1). [opaque] keeps a frosted
/// square from letting anything through (an iPhone icon can't): it's drawn over glows in the accent's colours instead.
/// [mark] scales the D and its waves around the middle (Android's icons have a margin the phone cuts to its own shape).
void paintAppLogo(
  Canvas canvas,
  double size, {
  required Color accent,
  required Color ink,
  double corner = 225,
  LogoLook look = LogoLook.solid,
  double clearness = .5,
  bool opaque = false,
  bool com = false,
  double mark = 1,
}) {
  canvas.save();
  canvas.scale(size / 1024);
  // The square: lighter at the top left, deeper at the bottom right, as the original's lime.
  final hsl = HSLColor.fromColor(accent);
  final light = Color.lerp(accent, Colors.white, .2)!;
  final deep = hsl.withLightness((hsl.lightness - .12).clamp(0, 1)).withSaturation(hsl.saturation * .83).toColor();
  final square = RRect.fromRectAndRadius(const Rect.fromLTWH(0, 0, 1024, 1024), Radius.circular(corner));
  if (look == LogoLook.solid) {
    canvas.drawRRect(
      square,
      Paint()..shader = ui.Gradient.linear(Offset.zero, const Offset(1024, 1024), [light, accent, deep], [0, .45, 1]),
    );
  } else {
    _paintGlass(canvas, square, accent: accent, look: look, clearness: clearness, opaque: opaque, pixels: size);
    ink = accent; // the D and its waves in the accent on the dark glass
  }
  if (com) {
    _paintCom(canvas, ink, square);
    canvas.restore();
    return;
  }
  canvas.translate(512 * (1 - mark), 512 * (1 - mark));
  canvas.scale(mark);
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

// The mask and enlarged background silhouette from web/icons/com.webp.
void _paintCom(Canvas canvas, Color ink, RRect square) {
  final mask = Path()
    ..moveTo(255, 304)
    ..lineTo(512, 387)
    ..lineTo(769, 304)
    ..lineTo(733, 592)
    ..lineTo(537, 721)
    ..lineTo(537, 584)
    ..lineTo(626, 526)
    ..lineTo(633, 469)
    ..lineTo(512, 508)
    ..lineTo(391, 469)
    ..lineTo(398, 526)
    ..lineTo(487, 584)
    ..lineTo(487, 721)
    ..lineTo(291, 592)
    ..close();
  canvas.save();
  canvas.clipRRect(square);
  canvas.translate(512, 512);
  canvas.scale(2.5);
  canvas.translate(-512, -512);
  canvas.drawPath(mask, Paint()..color = ink.withValues(alpha: .09));
  canvas.restore();
  canvas.drawPath(mask, Paint()..color = ink);
}

// A glass square, as the app's own panels: dark smoky glass faintly tinted with the accent, a soft glow of the accent
// in it, a faint shine across its top and a thin edge. The D is then drawn in the accent (see [paintAppLogo]).
void _paintGlass(
  Canvas canvas,
  RRect square, {
  required Color accent,
  required LogoLook look,
  required double clearness,
  required bool opaque,
  required double pixels,
}) {
  final frosted = look == LogoLook.frosted;
  const all = Rect.fromLTWH(0, 0, 1024, 1024);
  final hsl = HSLColor.fromColor(accent);
  final smoke = hsl.withLightness(.09).withSaturation(hsl.saturation * .35).toColor();
  canvas.save();
  canvas.clipRRect(square);
  if (opaque) canvas.drawRect(all, Paint()..color = const Color(0xFF0B0D0E));
  // The glass: frosted is nearly solid, see-through follows the glass level.
  final alpha = frosted ? (opaque ? 1.0 : .86) : (.85 - .55 * clearness).clamp(.3, .85);
  canvas.drawRect(all, Paint()..color = smoke.withValues(alpha: alpha));
  // The accent glowing faintly through it, from the bottom right, as the glows behind the app's frosted panels.
  const glowCentre = Offset(900, 940);
  canvas.drawCircle(
    glowCentre,
    760,
    Paint()
      ..shader = ui.Gradient.radial(glowCentre, 760, [
        accent.withValues(alpha: frosted ? .34 : .26),
        accent.withValues(alpha: 0),
      ]),
  );
  // The shine.
  canvas.drawRect(
    all,
    Paint()
      ..shader = ui.Gradient.linear(Offset.zero, const Offset(520, 640), [
        Colors.white.withValues(alpha: frosted ? .12 : .09),
        Colors.white.withValues(alpha: 0),
      ]),
  );
  canvas.restore();
  // The edge (left out on the iPhone, where iOS draws its own).
  if (!opaque) {
    // At least a whole pixel, so a small icon's edge stays crisp rather than a blur.
    final width = math.max(1024 / 48, 1024 / pixels);
    canvas.drawRRect(
      square.deflate(width / 2),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = width
        ..shader = ui.Gradient.linear(Offset.zero, const Offset(1024, 1024), [
          Colors.white.withValues(alpha: .32),
          Colors.white.withValues(alpha: .08),
          accent.withValues(alpha: .35),
        ], [0, .55, 1]),
    );
  }
}

/// The look the logo has now: see-through with the Windows app's see-through window, frosted with frosted glass.
LogoLook get appLogoLook {
  final appearance = Appearance.instance;
  if (appearance.seeThrough && canSeeThrough) return LogoLook.seeThrough;
  return appearance.frosted ? LogoLook.frosted : LogoLook.solid;
}

/// The logo at [size], following the appearance (colour and glass look).
class AppLogo extends StatelessWidget {
  const AppLogo({super.key, required this.size}) : _com = false, round = false;
  const AppLogo.com({super.key, required this.size, this.round = false}) : _com = true;
  final bool _com;
  final bool round;
  final double size;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Appearance.instance,
    builder: (context, _) => CustomPaint(
      size: Size.square(size),
      painter: _LogoPainter(accent, accentInk, appLogoLook, Appearance.instance.glassLevel, _com, round),
    ),
  );
}

class _LogoPainter extends CustomPainter {
  _LogoPainter(this.accent, this.ink, this.look, this.clearness, this.com, this.round);
  final bool com;
  final bool round;
  final Color accent;
  final Color ink;
  final LogoLook look;
  final double clearness;

  @override
  void paint(Canvas canvas, Size size) => paintAppLogo(
    canvas,
    size.shortestSide,
    accent: accent,
    ink: ink,
    look: look,
    clearness: clearness,
    com: com,
    corner: round ? 512 : 225,
  );

  @override
  bool shouldRepaint(_LogoPainter old) =>
      old.com != com ||
      old.round != round ||
      old.accent != accent ||
      old.ink != ink ||
      old.look != look ||
      old.clearness != clearness;
}

/// The logo as an image of [size] pixels.
Future<ui.Image> appLogoImage(
  int size, {
  required Color accent,
  required Color ink,
  double corner = 225,
  LogoLook look = LogoLook.solid,
  double clearness = .5,
  bool opaque = false,
  double mark = 1,
}) {
  final recorder = ui.PictureRecorder();
  paintAppLogo(
    Canvas(recorder),
    size.toDouble(),
    accent: accent,
    ink: ink,
    corner: corner,
    look: look,
    clearness: clearness,
    opaque: opaque,
    mark: mark,
  );
  return recorder.endRecording().toImage(size, size);
}

/// The home-screen icons: iOS and Android can only switch between icons built into the app, so there is one for each
/// accent colour and seasonal theme, solid and frosted (iPhone: ios/Runner/Assets.xcassets/AppIcon-Name.appiconset and
/// AppIcon-Name-Frosted.appiconset, Android: an activity-alias each in AndroidManifest.xml, with res/*/ic_launcher_name*;
/// both made by test/app_icons_test.dart). Solid lime is the app's own icon (AppIcon).
/// Any other colour gets the nearest.
final homeIcons = <(String, Color)>[
  ...accentChoices,
  for (final theme in seasonalThemes) (theme.name, theme.accent),
];

/// The iPhone icon's name (as in the Xcode project) for [colour], frosted or not; null for the app's own.
String? iosAppIconName(Color colour, {required bool frosted}) {
  final name = nearestAppIcon(colour);
  if (frosted) return 'AppIcon-$name-Frosted';
  return name == homeIcons.first.$1 ? null : 'AppIcon-$name';
}

/// The Android icon's name for [colour], frosted or not: the end of its activity-alias' name (AndroidManifest.xml,
/// `.Icon<name>`; AppIcon.kt). Solid lime is the app's own icon.
String androidAppIconName(Color colour, {required bool frosted}) =>
    '${nearestAppIcon(colour)}${frosted ? 'Frosted' : ''}';

/// The nearest of [homeIcons] to [colour]: its name.
String nearestAppIcon(Color colour) {
  double distance(Color a, Color b) {
    final dr = a.r - b.r, dg = a.g - b.g, db = a.b - b.b;
    return dr * dr * 2 + dg * dg * 4 + db * db * 3; // the eye sees green differences most, then blue, then red
  }

  var best = homeIcons.first;
  for (final icon in homeIcons) {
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
/// and Android's home-screen icon; the website's tab icon) in the appearance's colours. Started once the appearance is loaded.
class AppIconSync {
  AppIconSync._();
  static String? _shown;
  static Timer? _later;
  static bool _started = false;

  // Sizes Windows picks from for its small and big icons at any display scale.
  static const _windowsSizes = [16, 20, 24, 30, 32, 36, 40, 42, 48, 60, 64, 72, 96, 256];
  // Sizes in the shortcuts' .ico file (Explorer's list, icon and tile views and the taskbar at any display scale).
  static const _shortcutSizes = [16, 20, 24, 30, 32, 36, 40, 42, 48, 60, 64, 72, 96, 128, 256];

  static bool get _iphone => !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  static bool get _android => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static void start() {
    if (_started || !(Desktop.available || kIsWeb || _iphone || _android)) return;
    _started = true;
    Appearance.instance.addListener(_changed);
    // The iPhone: one that failed is tried again when the app comes back to the front.
    if (_iphone) AppLifecycleListener(onResume: () => unawaited(_update()));
    unawaited(_update());
  }

  // What the icons show now: the colour and the look.
  static LogoLook get _look => appLogoLook;

  static String get _key {
    final look = _look;
    final clearness = look == LogoLook.seeThrough ? (Appearance.instance.glassLevel * 20).round() : 0;
    return '${(accent.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}${look == LogoLook.solid ? '' : '-${look.name}$clearness'}';
  }

  // Changes come quickly while a colour or the glass level is being picked: the icon follows once it settles.
  static void _changed() {
    if (_key == _shown) return;
    _later?.cancel();
    _later = Timer(const Duration(milliseconds: 400), () => unawaited(_update()));
  }

  static Future<void> _update() async {
    final colour = accent, ink = accentInk, key = _key, look = _look;
    final clearness = Appearance.instance.glassLevel;
    if (key == _shown) return;
    _shown = key;
    try {
      if (kIsWeb) {
        final image = await appLogoImage(64, accent: colour, ink: ink, look: look, clearness: clearness);
        final png = await image.toByteData(format: ui.ImageByteFormat.png);
        image.dispose();
        if (png != null) setPageIcon(png.buffer.asUint8List());
        return;
      }
      if (_android) {
        // Only noted here: Android switches it once you leave the app (AppIcon.kt).
        await const MethodChannel('destinova/device').invokeMethod<void>(
          'setAppIcon',
          androidAppIconName(colour, frosted: Appearance.instance.frosted),
        );
        return;
      }
      if (_iphone) {
        // iOS shows its own "You have changed the icon" note each time: only when the icon really changes.
        final problem = await const MethodChannel('destinova/device').invokeMethod<String>('setAppIcon', {
          'name': iosAppIconName(colour, frosted: Appearance.instance.frosted),
        });
        if (problem != null) {
          debugPrint('App icon: $problem');
          _shown = null; // tried again at the next change
        }
        return;
      }
      final icons = <({int size, Uint8List pixels})>[];
      for (final size in _windowsSizes) {
        final image = await appLogoImage(size, accent: colour, ink: ink, look: look, clearness: clearness);
        final rgba = await image.toByteData(format: ui.ImageByteFormat.rawStraightRgba);
        image.dispose();
        if (rgba != null) icons.add((size: size, pixels: rgba.buffer.asUint8List()));
      }
      // The default lime is the icon the app already has: Windows keeps its own (sharper, hand-made) one then.
      final lime = colour == defaultAccent && look == LogoLook.solid;
      await Desktop.setAppIcon(lime ? const [] : icons);
      // The taskbar's pinned button (and the Start menu's and desktop's) shows its shortcut's icon, not the window's.
      // Not the Microsoft Store's copy: its tiles come from its package.
      if (!storeApp) {
        Uint8List? ico;
        if (!lime) {
          final pngs = <({int size, Uint8List png})>[];
          for (final size in _shortcutSizes) {
            final image = await appLogoImage(size, accent: colour, ink: ink, look: look, clearness: clearness);
            final png = await image.toByteData(format: ui.ImageByteFormat.png);
            image.dispose();
            if (png != null) pngs.add((size: size, png: png.buffer.asUint8List()));
          }
          ico = icoFile(pngs);
        }
        await Desktop.setShortcutIcon(ico, key);
      }
    } catch (e) {
      debugPrint('App icon: $e');
      _shown = null; // tried again at the next change
    }
  }
}
