import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Whether this app can make its window see-through (the Windows app only).
bool get canSeeThrough => defaultTargetPlatform == TargetPlatform.windows;

// e.g. '"Windows 11 Home" 10.0 (Build 22631)'.
@visibleForTesting
int windowsBuild = int.tryParse(RegExp(r'Build (\d+)').firstMatch(Platform.operatingSystemVersion)?.group(1) ?? '') ?? 0;

/// The first available style is the default.
List<(String, String, String)> get glassStyles => [
  if (canSeeThrough && windowsBuild >= 22523)
    (
      'acrylic',
      'Windows acrylic',
      'Windows 11’s frosted glass. If Windows can’t keep it active, Destinova uses '
          'Clear to keep the background visible.',
    ),
  if (canSeeThrough)
    (
      'clear',
      'Clear',
      'The windows and desktop behind the app show through, lightly blurred. The slider sets how much.',
    ),
  // Named and explained in the app's language where it's shown (settings_screen.dart).
  if (canSeeThrough && windowsBuild >= 22000) (customBlurStyle, 'Custom blur', ''),
  if (canSeeThrough && windowsBuild >= 22000)
    (
      'wallpaper',
      'Wallpaper only',
      'Only your desktop wallpaper shows through, not the windows behind. Lighter on your PC.',
    ),
  if (canSeeThrough)
    (
      'plain',
      'No blur',
      'Shows what’s behind Destinova without the Windows blur. Text behind the window may be readable.',
    ),
];

/// The style whose blur is chosen with a slider (app/windows/runner/glass_pane.h).
const customBlurStyle = 'custom';

String get defaultGlassStyle => glassStyles.isEmpty ? 'clear' : glassStyles.first.$1;

bool isMilkyGlass(String style) => style == 'acrylic' || style == 'wallpaper';

/// What the Windows side is asked for. [blur] (0 to 1) only counts for the custom blur, as 'custom:0' to 'custom:100'.
/// Windows 10's blur stutters less during dragging, but goes black on Windows 11.
@visibleForTesting
String glassEffect(String style, int build, {double blur = .5}) => switch (style) {
  'acrylic' when build >= 22523 => 'acrylic',
  'wallpaper' when build >= 22000 => 'wallpaper',
  'plain' => 'plain',
  customBlurStyle when build >= 22000 => 'custom:${(blur.clamp(0, 1) * 100).round()}',
  _ => build >= 22000 ? 'clear' : 'blur',
};

// Native restores can change the status while the settings page is already open.
final seeThroughProblem = ValueNotifier<String?>(null);
const _glass = MethodChannel('destinova/glass');
String _effect = 'off';
int _revision = 0;
Timer? _retry;

void _updateStatus(String? status) {
  seeThroughProblem.value = _effect == 'off'
      ? null
      : switch (status) {
          'ok' => null,
          'saver' =>
            'Windows energy saver can turn off glass. Turn it off in Windows Settings → System → Power & battery.',
          'disabled' => 'Turn on Transparency effects in Windows Settings → Personalization → Colors.',
          'contrast' => 'Windows can hide glass while a high contrast theme is active.',
          'remote' => 'Remote Desktop can hide Windows transparency effects.',
          'fallback' => 'Windows couldn’t apply acrylic. Using Clear until acrylic is available again.',
          _ => 'Windows couldn’t apply this glass style. Try Refresh glass or choose another style.',
        };
}

/// Keep the latest request even when the channel isn't ready yet. Re-selecting a style
/// must be able to repair a failed apply, and a delayed retry must never turn glass back on.
Future<void> setSeeThrough(bool on, {String style = 'clear', double blur = .5}) async {
  if (!canSeeThrough) return;
  if (_revision == 0) {
    _glass.setMethodCallHandler((call) async {
      if (call.method == 'status') _updateStatus(call.arguments as String?);
    });
  }
  _effect = on ? glassEffect(style, windowsBuild, blur: blur) : 'off';
  if (!on) seeThroughProblem.value = null;
  await _send();
}

/// Changes only how strong the custom blur is, while its slider moves: the glass stays on the window as it is.
Future<void> setCustomBlur(double blur) async {
  if (!canSeeThrough || !_effect.startsWith('$customBlurStyle:')) return;
  final effect = glassEffect(customBlurStyle, windowsBuild, blur: blur);
  if (effect == _effect) return;
  _effect = effect;
  await _send(reset: false);
}

Future<void> reapplySeeThrough({bool reset = false}) async {
  if (canSeeThrough && _effect != 'off') await _send(reset: reset);
}

Future<void> _send({bool retry = true, bool reset = true}) async {
  _retry?.cancel();
  final revision = ++_revision;
  String? status;
  try {
    status = await _glass.invokeMethod<String>(reset ? 'set' : 'restore', _effect);
  } catch (e) {
    debugPrint('See-through window: $e');
  }
  if (revision != _revision) return;
  _updateStatus(status);
  if (retry && (status == null || status == 'failed' || status == 'fallback')) {
    _retry = Timer(const Duration(milliseconds: 350), () => unawaited(_send(retry: false)));
  }
}
