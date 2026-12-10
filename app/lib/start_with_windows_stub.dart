/// Whether this app can open itself when Windows starts (the Windows app only).
bool get canStartWithWindows => false;

/// Whether it's set to.
bool startsWithWindows() => false;

/// Turns it on or off; false when Windows wouldn't take it.
bool setStartWithWindows(bool on) => false;

/// Keeps the startup entry pointing at this copy of the app, if it's on.
void refreshStartWithWindows() {}
