import 'dart:typed_data';

/// Puts "(count)" before the website's tab title (website only).
void setUnreadInTitle(int count) {}

/// Whether the website's tab is open and in front (always true in the apps).
bool pageInFront() => true;

/// The whole browser page full screen, or back (website only).
void setPageFullScreen(bool on) {}

/// Sets the website's tab icon to [png] (website only).
void setPageIcon(Uint8List png) {}

/// The browser's time zone (website only; '' in the apps).
String browserTimeZone() => '';
