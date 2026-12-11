// "Check for updates" in the Windows app's tray icon menu (windows/runner/tray.cpp): asks the server whether there's a
// newer version (the same check as at the first start after Windows starts, updater.dart) and offers to install it now: it downloads, hangs up
// voice, then runs the installer, which reopens the new version.
import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../state.dart';
import '../updater.dart';
import 'theme.dart';

Future<void> checkForUpdatesNow(BuildContext context, AppState state) =>
    showAppDialog<void>(context: context, builder: (_) => _UpdateCheck(state));

class _UpdateCheck extends StatefulWidget {
  const _UpdateCheck(this.state);
  final AppState state;
  @override
  State<_UpdateCheck> createState() => _UpdateCheckState();
}

class _UpdateCheckState extends State<_UpdateCheck> {
  bool checking = canAutoUpdate;
  AvailableUpdate? update;
  bool installing = false;
  bool failed = false;
  double? progress;

  @override
  void initState() {
    super.initState();
    if (checking) unawaited(_check());
  }

  Future<void> _check() async {
    final found = await findUpdate(widget.state.api.baseUrl);
    if (!mounted) return;
    setState(() {
      checking = false;
      update = found;
    });
  }

  Future<void> _install(AvailableUpdate update) async {
    setState(() {
      installing = true;
      failed = false;
      progress = null;
    });
    try {
      final path = await downloadUpdate(update, (p) {
        if (mounted) setState(() => progress = p);
      });
      if (path != null) {
        try {
          await widget.state.leaveVoiceBeforeExit().timeout(const Duration(seconds: 4));
        } catch (_) {}
        await runUpdate(path); // closes the app
        return;
      }
    } catch (e) {
      debugPrint('Update failed: $e');
    }
    if (mounted) {
      setState(() {
        installing = false;
        failed = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final update = this.update;
    final String text;
    if (!canAutoUpdate) {
      text = storeApp
          ? 'The Microsoft Store keeps this copy of $appName up to date.'
          : 'This copy of $appName doesn\'t update itself.';
    } else if (checking) {
      text = 'Checking for updates…';
    } else if (update == null) {
      text = 'You have the newest version${appVersion.isEmpty ? '' : ' ($appVersion)'}.';
    } else if (installing) {
      text = 'Downloading update ${update.version}…';
    } else if (failed) {
      text = 'The update couldn\'t be downloaded. Try again, or get it from the website\'s download page.';
    } else {
      text = '$appName ${update.version} is out. Install it now?\n\n'
          'Installing closes $appName for a moment (and ends a call you\'re in).';
    }
    return AlertDialog(
      title: const Text('Check for updates'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(text),
          if (checking || installing) ...[
            const SizedBox(height: 16),
            SizedBox(
              width: 260,
              child: LinearProgressIndicator(
                value: installing ? progress : null,
                color: accent,
                backgroundColor: cardColor,
              ),
            ),
          ],
        ],
      ),
      actions: [
        if (update != null && !installing) ...[
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Later')),
          FilledButton(onPressed: () => _install(update), child: Text(failed ? 'Try again' : 'Install')),
        ] else if (!installing)
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('OK')),
      ],
    );
  }
}
