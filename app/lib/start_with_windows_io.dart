// The app opens when you sign in to Windows through Windows' own list of startup apps: a value in
// HKCU\...\CurrentVersion\Run holding the path to destinova.exe, so it also shows (and can be turned off) in Task
// Manager → Startup apps and Windows Settings → Apps → Startup. Off until turned on. The installer removes the value
// when the app is uninstalled (installer.iss).
//
// Not in the Microsoft Store's copy (STORE_APP): Windows keeps a packaged app's registry writes to itself, so the
// value would never be seen; the Store's way is a startup task in the package.
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:win32_registry/win32_registry.dart';

import 'updater.dart' show storeApp;

const _run = r'Software\Microsoft\Windows\CurrentVersion\Run';
// Where Task Manager and Windows Settings keep a startup app being switched off: cleared when it's turned on here,
// so turning it on in the app always works.
const _approved = r'Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run';
// The test app installs next to the normal one, so each has its own entry.
const _name = bool.fromEnvironment('TEST_APP') ? 'Destinova Test' : 'Destinova';

/// Whether this app can open itself when Windows starts (the Windows app only, not the Store's copy).
bool get canStartWithWindows => defaultTargetPlatform == TargetPlatform.windows && !storeApp;

// --startup: the window comes to the front once it shows (windows/runner/main.cpp). Windows leaves an app it opens at
// sign-in behind other windows, where the Windows acrylic glass is drawn plain grey.
String get _command => '"${Platform.resolvedExecutable}" --startup';

T? _withKey<T>(String path, T Function(RegistryKey key) body, {required bool write}) {
  try {
    final user = RegistryKey.openCurrentUser(write ? RegistryAccess.readWrite : RegistryAccess.read);
    try {
      final key = write ? user.create(path) : user.open(path);
      try {
        return body(key);
      } finally {
        key.close();
      }
    } finally {
      user.close();
    }
  } catch (e) {
    debugPrint('Start with Windows: $e');
    return null;
  }
}

/// Whether it's set to.
bool startsWithWindows() {
  if (!canStartWithWindows) return false;
  return _withKey(_run, write: false, (key) => key.getString(_name) != null) ?? false;
}

/// Turns it on or off; false when Windows wouldn't take it.
bool setStartWithWindows(bool on) {
  if (!canStartWithWindows) return false;
  final done = _withKey(_run, write: true, (key) {
        if (on) {
          key.setValue(_name, RegistryValue.string(_command));
        } else if (key.getString(_name) != null) {
          key.removeValue(_name);
        }
        return true;
      }) ??
      false;
  if (done && on) {
    _withKey(_approved, write: true, (key) {
      if (key.getValue(_name) != null) key.removeValue(_name);
      return true;
    });
  }
  return done;
}

/// Keeps the startup entry pointing at this copy of the app, if it's on (in case the app was moved).
void refreshStartWithWindows() {
  if (!canStartWithWindows) return;
  _withKey(_run, write: true, (key) {
    final now = key.getString(_name);
    if (now != null && now != _command) key.setValue(_name, RegistryValue.string(_command));
    return true;
  });
}
