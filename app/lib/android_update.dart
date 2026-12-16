// Android checks for updates after opening. Only ask to allow installation when someone chooses Install.
import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'ui/theme.dart';
import 'updater.dart';

Future<void> checkForAndroidUpdate(String server, void Function(AvailableUpdate, String) onReady) async {
  if (!canUpdateInBackground) return;
  // The old copy is still there (it installed this one): removing it comes first, updates from the next start.
  if (await oldAndroidAppInstalled()) return;
  try {
    final update = await findUpdate(server);
    if (update == null) {
      // Only a successful check can tell us that a cached update is no longer needed.
      await clearDownloadedUpdate();
      return;
    }
    final path = await downloadUpdate(update);
    if (path != null) onReady(update, path);
  } catch (e) {
    debugPrint('Update failed: $e'); // tried again at the next start
  }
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

/// Later keeps the verified update for the next start. Android asks for final confirmation itself.
Future<void> showAndroidUpdate(
  BuildContext context,
  AvailableUpdate update,
  String path, {
  Future<void> Function(String) install = runUpdate,
}) async {
  final proceed = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      scrollable: true,
      title: const Text('Update ready'),
      content: Text(
        '$appName ${update.version} is downloaded. Install it now?\n\n'
        'Installing closes $appName for a moment and ends any call you’re in.',
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Later')),
        FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Install')),
      ],
    ),
  );
  if (proceed != true || !context.mounted) return;
  try {
    if (!await canInstallUpdates()) {
      if (!context.mounted) return;
      final openSettings = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          scrollable: true,
          title: const Text('Allow updates'),
          content: Text(
            'To install this update, turn on “Allow from this source” for $appName in Android settings. '
            'Then come back to confirm the installation.',
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Open settings')),
          ],
        ),
      );
      if (openSettings != true || !context.mounted) return;
      await _openSettingsAndWait();
      if (!context.mounted || !await canInstallUpdates()) return;
    }
    if (context.mounted) await install(path);
  } catch (e) {
    debugPrint('Could not open the Android installer: $e');
    if (!context.mounted) return;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: const Text('Couldn’t open the installer'),
        content: Text('You can keep using this version. Restart $appName to try the update again.'),
        actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('OK'))],
      ),
    );
  }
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
