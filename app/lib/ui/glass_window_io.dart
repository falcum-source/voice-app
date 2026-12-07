import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_acrylic/flutter_acrylic.dart' as acrylic;
import 'package:window_manager/window_manager.dart';

/// Whether this app can make its window see-through (the Windows app only).
bool get canSeeThrough => defaultTargetPlatform == TargetPlatform.windows;

bool _ready = false;
bool _on = false;

/// Turns the see-through window on or off.
///
/// Every Windows gets the plain blur behind: what's behind stays recognisable, and the app's own dark tint
/// (see AppBackground) decides how dark it is. Windows 11's acrylic and Mica were tried first, but they put their own
/// milky layer on top and ignore the tint: the window got brighter, not clearer.
Future<void> setSeeThrough(bool on) async {
  if (!canSeeThrough || on == _on) return;
  _on = on;
  try {
    if (!_ready) {
      await acrylic.Window.initialize();
      _ready = true;
    }
    if (on) {
      await acrylic.Window.setEffect(effect: acrylic.WindowEffect.aero, color: const Color(0x00000000), dark: true);
    } else {
      await acrylic.Window.setEffect(effect: acrylic.WindowEffect.disabled);
      await windowManager.setBackgroundColor(const Color(0xFF111215));
    }
  } catch (e) {
    debugPrint('See-through window: $e');
  }
}
