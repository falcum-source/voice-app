import 'package:flutter/foundation.dart';

/// Whether this app can make its window see-through (the Windows app only).
bool get canSeeThrough => false;

/// The glass styles this PC can choose from (none here).
List<(String, String, String)> get glassStyles => const [];

/// The style whose blur is chosen with a slider.
const customBlurStyle = 'custom';

/// The glass style used until one is chosen.
String get defaultGlassStyle => 'clear';

/// Whether [style] is drawn by Windows' own milky layer.
bool isMilkyGlass(String style) => false;

/// Turns the see-through window on or off.
Future<void> setSeeThrough(bool on, {String style = 'clear', double blur = .5}) async {}

Future<void> setCustomBlur(double blur) async {}

Future<void> reapplySeeThrough({bool reset = false}) async {}

/// Why Windows won't show the glass on this PC, in words, or null when nothing stops it.
final seeThroughProblem = ValueNotifier<String?>(null);
