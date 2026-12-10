import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:win32_registry/win32_registry.dart';

/// Whether this app can make its window see-through (the Windows app only).
bool get canSeeThrough => defaultTargetPlatform == TargetPlatform.windows;

// Which Windows this is, from e.g. '"Windows 11 Home" 10.0 (Build 22631)'.
int get _build => int.tryParse(RegExp(r'Build (\d+)').firstMatch(Platform.operatingSystemVersion)?.group(1) ?? '') ?? 0;

bool _on = false;
String _style = 'clear';
const _glass = MethodChannel('destinova/glass'); // in windows/runner/flutter_window.cpp
bool _energySaver = false; // Windows' energy saver was on when the glass was last set (it turns transparency off)

/// The glass styles this PC can choose from, as (id, name, description). The first is the default: Windows acrylic
/// where Windows has it (Windows 11 22H2 and later), else Clear.
List<(String, String, String)> get glassStyles => [
  if (canSeeThrough && _build >= 22523)
    ('acrylic', 'Windows acrylic', 'Windows 11\u2019s own frosted glass, as the Start menu has: heavily blurred and milky. '
        'It turns solid grey while another window is in front.'),
  if (canSeeThrough)
    ('clear', 'Clear', 'The windows and desktop behind the app show through, lightly blurred, even while another window '
        'is in front. The slider sets how much.'),
  if (canSeeThrough && _build >= 22000)
    ('wallpaper', 'Wallpaper only', 'Only your desktop wallpaper shows through, not the windows behind. Lighter on your PC.'),
];

/// The glass style used until one is chosen.
String get defaultGlassStyle => glassStyles.isEmpty ? 'clear' : glassStyles.first.$1;

/// Whether [style] is drawn by Windows' own milky layer (acrylic or Mica), which the app can only darken.
bool isMilkyGlass(String style) => style != 'clear';

/// Turns the see-through window on or off, in one of the [glassStyles].
///
/// clear: Windows' acrylic blur set on the window itself (SetWindowCompositionAttribute) with no tint of its own, so
/// what's behind stays recognisable and the app's dark tint (see AppBackground) alone sets how see-through it is. It
/// also stays live while another window is in front. On Windows 11 the window frame must not be stretched over it:
/// DWM then draws the frame over the blur, which looked black except while the window was dragged. Windows 10 gets
/// the plain blur, as its acrylic makes dragging stutter.
/// acrylic / wallpaper: Windows 11's own backdrops (acrylic, Mica). Both have a milky grey layer the app can't remove,
/// and go solid while another window is in front.
Future<void> setSeeThrough(bool on, {String style = 'clear'}) async {
  if (!canSeeThrough || (on == _on && style == _style)) return;
  _on = on;
  _style = style;
  await _send();
}

/// Sends the glass to the window again as it's set now. At startup window_manager (title bar, colour, show, focus)
/// and the first frames can drop what was set before them, so the window opened without its blur until something
/// (e.g. clicking another window) put it back.
Future<void> reapplySeeThrough() async {
  if (canSeeThrough && _on) await _send();
}

Future<void> _send() async {
  final on = _on, style = _style;
  final build = _build;
  final (accent, tint, backdrop, extend) = !on
      ? (0, 0, 1, false)
      : style == 'acrylic' && build >= 22523
      ? (0, 0, 3, true)
      : style == 'wallpaper' && build >= 22000
      ? (0, 0, 2, true)
      : build >= 22000
      ? (4, 0x01000000, 1, false)
      : (3, 0, 1, true);
  try {
    _energySaver =
        await _glass.invokeMethod<bool>('set', {'accent': accent, 'tint': tint, 'backdrop': backdrop, 'extend': extend}) ??
        false;
  } catch (e) {
    debugPrint('See-through window: $e');
  }
}

/// Why Windows won't show the glass on this PC, in words, or null when nothing stops it. Windows draws its glass
/// solid grey when "Transparency effects" are off (also turned off by energy saver).
String? seeThroughProblem() {
  if (!canSeeThrough) return null;
  if (_energySaver) {
    return 'Windows’ energy saver is on, which turns transparency off, so Windows shows the glass as plain grey. '
        'It comes back when energy saver is off (Windows Settings → System → Power & battery).';
  }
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
