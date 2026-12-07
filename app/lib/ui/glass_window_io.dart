import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:win32_registry/win32_registry.dart';

/// Whether this app can make its window see-through (the Windows app only).
bool get canSeeThrough => defaultTargetPlatform == TargetPlatform.windows;

// Which Windows this is, from e.g. '"Windows 11 Home" 10.0 (Build 22631)'.
int get _build => int.tryParse(RegExp(r'Build (\d+)').firstMatch(Platform.operatingSystemVersion)?.group(1) ?? '') ?? 0;

bool _on = false;
bool _wallpaper = false;
const _glass = MethodChannel('destinova/glass'); // in windows/runner/flutter_window.cpp

/// Whether this PC can choose the lighter wallpaper glass (Mica) instead of acrylic (Windows 11 22H2 and later).
bool get canChooseWallpaperGlass => canSeeThrough && _build >= 22523;

/// Turns the see-through window on or off. [wallpaper]: Windows 11's Mica, which shows only the desktop wallpaper,
/// blurred, instead of acrylic, which shows the windows behind too.
///
/// Windows 11 22H2 and later get the acrylic backdrop the Start menu uses (or Mica); older Windows 11 only has Mica;
/// Windows 10 gets the plain blur. The blur Windows 10 sets on a window (SetWindowCompositionAttribute) isn't used on
/// Windows 11: there it is drawn only while the window is dragged, and the window looks black the rest of the time.
/// Mica is lighter on the PC than acrylic: Windows blurs the wallpaper once instead of whatever moves behind the app.
/// The app's dark tint (see AppBackground) sets how dark the glass is.
Future<void> setSeeThrough(bool on, {bool wallpaper = false}) async {
  if (!canSeeThrough || (on == _on && wallpaper == _wallpaper)) return;
  _on = on;
  _wallpaper = wallpaper;
  final build = _build;
  final (accent, backdrop) = !on
      ? (0, 1)
      : build >= 22523
      ? (0, wallpaper ? 2 : 3)
      : build >= 22000
      ? (0, 2)
      : (3, 1);
  try {
    await _glass.invokeMethod('set', {'accent': accent, 'tint': 0x10000000, 'backdrop': backdrop});
  } catch (e) {
    debugPrint('See-through window: $e');
  }
}

/// Why Windows won't show the glass on this PC, in words, or null when nothing stops it. Windows draws its glass
/// solid grey when "Transparency effects" are off (also turned off by energy saver).
String? seeThroughProblem() {
  if (!canSeeThrough) return null;
  try {
    final key = RegistryKey.openCurrentUser();
    try {
      final on = key.getInt(
        'EnableTransparency',
        path: r'Software\Microsoft\Windows\CurrentVersion\Themes\Personalize',
      );
      if (on != 0) return null;
    } finally {
      key.close();
    }
  } catch (_) {
    return null;
  }
  return 'Windows’ transparency effects are off, so Windows shows the glass as plain grey. Turn them on in '
      'Windows Settings → Personalization → Colors → Transparency effects (energy saver also turns them off).';
}
