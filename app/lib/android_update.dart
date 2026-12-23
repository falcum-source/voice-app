// Android checks for updates after opening. Only ask to allow installation when someone chooses Install.
import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'ui/theme.dart';
import 'updater.dart';

/// [loaded]: the first chats and pictures are in (or it took too long). The update waits for them, as its 60 MB would
/// come in over the same connection.
Future<void> checkForAndroidUpdate(
  String server,
  void Function(AvailableUpdate, String) onReady, {
  required void Function() onOldApp,
  required Future<bool> Function() openedFromNotification,
  Future<void>? loaded,
}) async {
  // Android installed the new app alongside copies from before the package name changed.
  // Don't cover a chat or call opened from a notification. Ask on the next ordinary start.
  if (await oldAndroidAppInstalled()) {
    if (!await openedFromNotification()) onOldApp();
    return;
  }
  if (!canUpdateInBackground) return;
  await loaded;
  try {
    final update = await findUpdate(server);
    if (update == null) {
      // Only a successful check can tell us that a cached update is no longer needed.
      await clearDownloadedUpdate();
      return;
    }
    final path = await downloadUpdate(update);
    if (path != null && !await openedFromNotification()) onReady(update, path);
  } catch (e) {
    debugPrint('Update failed: $e'); // tried again at the next start
  }
}

/// When [state] is done with its first loads ([starting] is false), or after 15 seconds on a connection that doesn't
/// get there.
Future<void> firstLoad(Listenable state, bool Function() starting) async {
  if (!starting()) return;
  final done = Completer<void>();
  void check() {
    if (!starting() && !done.isCompleted) done.complete();
  }
  state.addListener(check);
  try {
    await done.future.timeout(const Duration(seconds: 15), onTimeout: () {});
  } finally {
    state.removeListener(check);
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

/// Opens the old app's own App info page, where the user can choose Uninstall.
Future<void> showRemoveOldApp(BuildContext context) async {
  final remove = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      scrollable: true,
      title: const Text('Remove the old app'),
      content: Text(
        'The old copy of $appName won’t get updates. Make sure you can sign in and open your messages here first.\n\n'
        'When you’re ready, tap Remove, then Uninstall in Android settings.',
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Later')),
        FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Remove')),
      ],
    ),
  );
  if (remove != true) return;
  try {
    await openOldAndroidApp();
  } catch (_) {
    if (!context.mounted) return;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: const Text('Couldn’t open app info'),
        content: const Text('You can keep using this app. If you’re unsure which copy is the old one, leave both installed.'),
        actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('OK'))],
      ),
    );
  }
}
