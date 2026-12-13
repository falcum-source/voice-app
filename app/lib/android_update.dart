// The Android app's updates (see updater.dart). The app opens at once; meanwhile it asks the server whether there's a
// newer version and downloads it quietly. Then it offers to install it. Android only installs an app when the person
// confirms, so Install opens Android's own "update this app?" screen. The very first time, Android also wants the
// person to allow Destinova to install apps: we ask for that once at the first start (Android has no pop-up for it,
// only its settings screen), so it's already on when the first update comes; if not, we ask again at Install.
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'ui/theme.dart';
import 'updater.dart';

const _askedKey = 'installPermissionAsked';

/// Looks for a newer version on [server] and downloads it. Calls [onReady] with it, ready to install. When there's
/// none, and Destinova may not install apps yet, calls [onAskPermission] (once ever), to allow it ahead of time.
Future<void> checkForAndroidUpdate(String server, SharedPreferences prefs,
    void Function(AvailableUpdate update, String path) onReady, void Function() onAskPermission) async {
  if (!canUpdateInBackground) return;
  // The old copy is still there (it installed this one): removing it comes first, updates from the next start.
  if (await oldAndroidAppInstalled()) return;
  try {
    final update = await findUpdate(server);
    if (update == null) {
      // Up to date: a downloaded update has been installed (or was older than this copy).
      await clearDownloadedUpdate();
      if (prefs.getBool(_askedKey) != true && !await canInstallUpdates()) {
        await prefs.setBool(_askedKey, true);
        onAskPermission();
      }
      return;
    }
    final path = await downloadUpdate(update);
    if (path != null) onReady(update, path);
  } catch (e) {
    debugPrint('Update failed: $e'); // tried again at the next start
  }
}

/// At the first start: asks the person to allow Destinova to install its updates, so later ones just need Install.
Future<void> askInstallPermission(BuildContext context) async {
  final openSettings = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Allow updates'),
      content: Text(
        'So $appName can update itself, Android needs your OK once.\n\n'
        'Turn on "Allow permission" (or "Allow from this source"), then come back here.',
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Not now')),
        FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Open settings')),
      ],
    ),
  );
  if (openSettings == true) await _openSettingsAndWait();
}

/// Opens Android's "install unknown apps" setting for Destinova and waits for the person to come back.
Future<void> _openSettingsAndWait() async {
  final back = Completer<void>();
  final listener = AppLifecycleListener(onResume: () {
    if (!back.isCompleted) back.complete();
  });
  try {
    await openInstallSettings();
    await back.future.timeout(const Duration(minutes: 10), onTimeout: () {});
  } finally {
    listener.dispose();
  }
}

/// "Update ready": Install or Later. Later asks again at the next start (the download is kept).
Future<void> showAndroidUpdate(BuildContext context, AvailableUpdate update, String path) async {
  final install = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Update ready'),
      content: Text(
        '$appName ${update.version} is downloaded. Install it now?\n\n'
        'Installing closes $appName for a moment (and ends a call you\'re in).',
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Later')),
        FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Install')),
      ],
    ),
  );
  if (install != true || !context.mounted) return;
  if (await canInstallUpdates()) return runUpdate(path);
  if (!context.mounted) return;

  // The first time: Android wants the person's OK for Destinova to install apps.
  final openSettings = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Allow updates'),
      content: Text(
        'Android asks for your OK once, so $appName can install its own updates.\n\n'
        'Turn on "Allow permission" (or "Allow from this source"), then come back here.',
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Open settings')),
      ],
    ),
  );
  if (openSettings != true) return;
  // Waits for the person to come back from the setting, then installs if they allowed it.
  await _openSettingsAndWait();
  if (await canInstallUpdates()) await runUpdate(path);
}

/// The app's id changed in Dec 2026 (com.falcum.destinova to com.destinovacall.app), so Android took the update from
/// the old copy as a new app and the phone has both. Asks, at each start while the old one is there, to remove it.
Future<void> checkForOldAndroidApp(void Function() onOldApp) async {
  if (await oldAndroidAppInstalled()) onOldApp();
}

/// "Remove the old app": opens its App info page (Uninstall is there) and waits for the person to come back.
Future<void> showRemoveOldApp(BuildContext context) async {
  final remove = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Remove the old app'),
      content: Text(
        'This is the new $appName app. The old one is still on your phone and won\'t get updates anymore.\n\n'
        'Tap Remove, then Uninstall. If you\'re signed out here, sign in again.',
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Later')),
        FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Remove')),
      ],
    ),
  );
  if (remove != true) return;
  await openOldAndroidApp();
}
