import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_acrylic/flutter_acrylic.dart' as acrylic;
import 'package:window_manager/window_manager.dart';

/// Whether this app can make its window see-through (the Windows app only).
bool get canSeeThrough => defaultTargetPlatform == TargetPlatform.windows;

// Which Windows this is, from e.g. '"Windows 11 Home" 10.0 (Build 22631)'.
int get _build => int.tryParse(RegExp(r'Build (\d+)').firstMatch(Platform.operatingSystemVersion)?.group(1) ?? '') ?? 0;

/// Which glass Windows gives this PC, in words, for the settings page.
String get seeThroughKind {
  final build = _build;
  if (build >= 22523) return 'Your PC uses Windows acrylic: the windows and desktop behind show through, blurred.';
  if (build >= 22000) {
    return 'Your PC uses Mica: only your wallpaper shows through, blurred. Update to Windows 11 22H2 or newer to see the '
        'windows behind too.';
  }
  return 'Your PC uses the Windows 10 blur.';
}

bool _ready = false;
bool _on = false;

/// Turns the see-through window on or off.
///
/// Windows 11 (22H2 and later) gets its own acrylic backdrop, the one the Start menu and Settings use. Older Windows 11
/// gets Mica (the wallpaper, blurred). Windows 10 gets the plain blur behind: its acrylic is the old kind, which
/// makes dragging the window stutter.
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
      await acrylic.Window.setEffect(effect: effect, color: const Color(0x99101114), dark: true);
    } else {
      await acrylic.Window.setEffect(effect: acrylic.WindowEffect.disabled);
      await windowManager.setBackgroundColor(const Color(0xFF111215));
    }
  } catch (e) {
    debugPrint('See-through window: $e');
  }
}
