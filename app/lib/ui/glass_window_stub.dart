/// Whether this app can make its window see-through (the Windows app only).
bool get canSeeThrough => false;

/// Turns the see-through window on or off.
Future<void> setSeeThrough(bool on, {bool acrylic = false}) async {}

/// Whether this PC can choose Windows 11's own acrylic instead of the clear blur.
bool get canChooseAcrylic => false;

/// Why Windows won't show the glass on this PC, in words, or null when nothing stops it.
String? seeThroughProblem() => null;
