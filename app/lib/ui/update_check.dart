// "Check for updates" in the Windows tray icon menu (windows/runner/tray.cpp).
import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../state.dart';
import '../updater.dart';
import 'theme.dart';

Future<void> checkForUpdatesNow(BuildContext context, AppState state) => showAppDialog<void>(
  context: context,
  builder: (_) => UpdateCheckDialog(
    check: canAutoUpdate ? () => findUpdate(builtInServer) : null,
    leaveVoice: state.leaveVoiceBeforeExit,
  ),
);

class UpdateCheckDialog extends StatefulWidget {
  const UpdateCheckDialog({
    super.key,
    required this.check,
    required this.leaveVoice,
    this.download = downloadUpdate,
    this.install = runUpdate,
  });

  final Future<AvailableUpdate?> Function()? check;
  final Future<void> Function() leaveVoice;
  final UpdateDownload download;
  final Future<void> Function(String) install;

  @override
  State<UpdateCheckDialog> createState() => _UpdateCheckDialogState();
}

class _UpdateCheckDialogState extends State<UpdateCheckDialog> {
  bool checking = false;
  AvailableUpdate? update;
  bool downloading = false;
  bool launching = false;
  bool failed = false;
  double? progress;

  // A dismissed dialog stays mounted for the exit animation. Never hang up or launch the
  // installer if the person has already chosen Later, pressed Escape or closed the dialog.
  bool get _open => mounted && ModalRoute.of(context)?.isActive == true;

  @override
  void initState() {
    super.initState();
    if (widget.check != null) unawaited(_check());
  }

  Future<void> _check() async {
    if (checking) return;
    setState(() {
      checking = true;
      failed = false;
    });
    try {
      final found = await widget.check!();
      if (_open) setState(() => update = found);
    } catch (e) {
      debugPrint('Update check failed: $e');
      if (_open) setState(() => failed = true);
    } finally {
      if (_open) setState(() => checking = false);
    }
  }

  Future<void> _install(AvailableUpdate update) async {
    if (downloading || launching) return;
    setState(() {
      downloading = true;
      failed = false;
      progress = null;
    });
    try {
      final path = await widget.download(update, (p) {
        if (_open) setState(() => progress = p);
      });
      if (!_open) return;
      if (path != null) {
        setState(() {
          downloading = false;
          launching = true;
        });
        try {
          await widget.leaveVoice().timeout(const Duration(seconds: 4));
        } catch (_) {}
        if (_open) await widget.install(path); // closes the app
        return;
      }
    } catch (e) {
      debugPrint('Update failed: $e');
    }
    if (_open) {
      setState(() {
        downloading = launching = false;
        failed = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final update = this.update;
    final String text;
    if (widget.check == null) {
      text = storeApp
          ? 'The Microsoft Store keeps this copy of $appName up to date.'
          : 'This copy of $appName doesn’t update itself.';
    } else if (checking) {
      text = 'Checking for updates…';
    } else if (failed) {
      text = update == null
          ? 'Couldn’t check for updates. Check your connection and try again.'
          : 'Couldn’t install the update. Try again or get it from the download page.';
    } else if (update == null) {
      text = appVersion.isEmpty ? 'You have the newest version.' : 'You have the newest version ($appVersion).';
    } else if (launching) {
      text = 'Starting the installer…';
    } else if (downloading) {
      text = 'Downloading update ${update.version}…';
    } else {
      text = '$appName ${update.version} is out. Install it now?\n\n'
          'Installing closes $appName for a moment and ends any call you’re in.';
    }
    return PopScope(
      canPop: !launching,
      child: AlertDialog(
        scrollable: true,
        title: const Text('Check for updates'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Semantics(liveRegion: true, child: Text(text)),
            if (checking || downloading || launching) ...[
              const SizedBox(height: 16),
              SizedBox(
                width: 260,
                child: LinearProgressIndicator(
                  value: downloading ? progress : null,
                  color: accent,
                  backgroundColor: cardColor,
                ),
              ),
            ],
          ],
        ),
        actions: [
          if (!launching) ...[
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(update != null ? 'Later' : (checking || failed ? 'Close' : 'OK')),
            ),
            if (update != null && !downloading)
              FilledButton(onPressed: () => _install(update), child: Text(failed ? 'Try again' : 'Install'))
            else if (failed)
              FilledButton(onPressed: _check, child: const Text('Try again')),
          ],
        ],
      ),
    );
  }
}
