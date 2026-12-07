// The Android app's updates (see updater.dart). The app opens at once; meanwhile it asks the server whether there's a
// newer version and downloads it quietly. Then it offers to install it. Android only installs an app when the person
// confirms, so Install opens Android's own "update this app?" screen. The very first time, Android also wants the
// person to allow Destinova to install apps: we explain that and open the right setting.
import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'ui/theme.dart';
import 'updater.dart';

/// Looks for a newer version on [server] and downloads it. Calls [onReady] with it, ready to install.
Future<void> checkForAndroidUpdate(String server, void Function(AvailableUpdate update, String path) onReady) async {
  if (!canUpdateInBackground) return;
  try {
    final update = await findUpdate(server);
    if (update == null) {
      // Up to date: a downloaded update has been installed (or was older than this copy).
      await clearDownloadedUpdate();
      return;
    }
    final path = await downloadUpdate(update);
    if (path != null) onReady(update, path);
  } catch (e) {
    debugPrint('Update failed: $e'); // tried again at the next start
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
        'Turn on "Allow from this source", then come back here.',
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Open settings')),
      ],
    ),
  );
  if (openSettings != true) return;
  // Waits for the person to come back from the setting, then installs if they allowed it.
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
  if (await canInstallUpdates()) await runUpdate(path);
}
