/// Whether this app can make its window see-through (the Windows app only).
bool get canSeeThrough => false;

/// Turns the see-through window on or off.
Future<void> setSeeThrough(bool on) async {}

/// Which glass Windows gives this PC, in words, for the settings page.
String get seeThroughKind => '';
