import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:win32_registry/win32_registry.dart';

/// Whether this app can make its window see-through (the Windows app only).
bool get canSeeThrough => defaultTargetPlatform == TargetPlatform.windows;

// Which Windows this is, from e.g. '"Windows 11 Home" 10.0 (Build 22631)'.
int get _build => int.tryParse(RegExp(r'Build (\d+)').firstMatch(Platform.operatingSystemVersion)?.group(1) ?? '') ?? 0;

bool _on = false;
bool _acrylic = false;
const _glass = MethodChannel('destinova/glass'); // in windows/runner/flutter_window.cpp

/// Whether this PC can choose Windows 11's own acrylic instead of the clear blur (Windows 11 22H2 and later).
bool get canChooseAcrylic => canSeeThrough && _build >= 22523;

/// Turns the see-through window on or off. [acrylic]: Windows 11's own acrylic, as the Start menu has, instead of the
/// clear blur.
///
/// The clear blur is Windows' acrylic blur without the milky layer Windows 11 puts over its own acrylic, so the
/// windows behind stay recognisable; the app's dark tint (see AppBackground) sets how dark it is. Windows 10 gets the
/// plain blur, as its acrylic makes dragging the window stutter. Windows 11's own acrylic looks nearly solid grey, and
/// goes solid when the window isn't the active one.
Future<void> setSeeThrough(bool on, {bool acrylic = false}) async {
  if (!canSeeThrough || (on == _on && acrylic == _acrylic)) return;
  _on = on;
  _acrylic = acrylic;
  final build = _build;
  final (accent, backdrop) = !on
      ? (0, 1)
      : acrylic && build >= 22523
      ? (0, 3)
      : build >= 22000
      ? (4, 1)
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
