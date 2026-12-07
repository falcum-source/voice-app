import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_acrylic/flutter_acrylic.dart' as acrylic;
import 'package:win32_registry/win32_registry.dart';
import 'package:window_manager/window_manager.dart';

/// Whether this app can make its window see-through (the Windows app only).
bool get canSeeThrough => defaultTargetPlatform == TargetPlatform.windows;

// Which Windows this is, from e.g. '"Windows 11 Home" 10.0 (Build 22631)'.
int get _build => int.tryParse(RegExp(r'Build (\d+)').firstMatch(Platform.operatingSystemVersion)?.group(1) ?? '') ?? 0;

bool _ready = false;
bool _on = false;

/// Turns the see-through window on or off.
///
/// Windows 11 22H2 and later get the acrylic backdrop the Start menu uses; older Windows 11 gets Mica (the wallpaper,
/// blurred); Windows 10 the plain blur behind. The plain blur is not used on Windows 11: there it's drawn only while
/// the window is being dragged, and the window looks solid the rest of the time. The app puts a black tint on top
/// (see AppBackground) so Windows' own milky layer doesn't make it bright, and the slider sets how dark it is.
Future<void> setSeeThrough(bool on) async {
  if (!canSeeThrough || on == _on) return;
  _on = on;
  try {
    if (!_ready) {
      await acrylic.Window.initialize();
      _ready = true;
    }
    if (on) {
      final build = _build;
      final effect = build >= 22523
          ? acrylic.WindowEffect.acrylic
          : build >= 22000
          ? acrylic.WindowEffect.mica
          : acrylic.WindowEffect.aero;
      await acrylic.Window.setEffect(effect: effect, color: const Color(0x00000000), dark: true);
    } else {
      await acrylic.Window.setEffect(effect: acrylic.WindowEffect.disabled);
      await windowManager.setBackgroundColor(const Color(0xFF111215));
    }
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
