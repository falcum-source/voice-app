/// Whether this app can make its window see-through (the Windows app only).
bool get canSeeThrough => false;

/// Turns the see-through window on or off.
Future<void> setSeeThrough(bool on, {bool wallpaper = false}) async {}

/// Whether this PC can choose the lighter wallpaper glass (Mica) instead of acrylic.
bool get canChooseWallpaperGlass => false;

/// Why Windows won't show the glass on this PC, in words, or null when nothing stops it.
String? seeThroughProblem() => null;
