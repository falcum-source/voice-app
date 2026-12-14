import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../airplay_io.dart';
import 'settings_screen.dart' show SettingsSection;
import 'theme.dart' show AppSwitchTile, danger, isTestApp;

class AirPlaySection extends StatefulWidget {
  const AirPlaySection({super.key});

  @override
  State<AirPlaySection> createState() => _AirPlaySectionState();
}

class _AirPlaySectionState extends State<AirPlaySection> {
  Directory? folder;
  AirPlaySession? session;
  bool installed = false;
  bool limitFps = false;
  int height = 0;
  String? busy;
  String? error;

  @override
  void initState() {
    super.initState();
    unawaited(
      _run('Checking installation', () async {
        folder = isTestApp ? bundledReceiver : await receiverDirectory();
        installed = await receiverBinary(folder!).exists();
        if (isTestApp && !installed) error = 'Receiver missing. Reinstall the Windows test build.';
      }),
    );
  }

  @override
  void dispose() {
    final current = session;
    if (current != null) unawaited(current.stop());
    super.dispose();
  }

  Future<void> _run(String action, Future<void> Function() work) async {
    if (busy != null) return;
    setState(() {
      error = null;
      busy = action;
    });
    try {
      await work();
    } catch (e) {
      if (session != null) await _stop();
      error = switch (e) {
        FormatException() => 'Download verification failed. Please try installing again.',
        SocketException() || HttpException() => 'Could not download UxPlay. Check your connection and try again.',
        _ => 'AirPlay could not finish this step. Check disk space and private network access, then try again.',
      };
    } finally {
      if (mounted) setState(() => busy = null);
    }
  }

  Future<void> _install() async {
    final dir = folder ??= await receiverDirectory();
    await installReceiver(dir, (value) {
      if (mounted) {
        setState(() => busy = value == 1 ? 'Verifying and unpacking…' : 'Downloading ${(value * 100).round()}%');
      }
    });
    installed = true;
  }

  Future<void> _start() async {
    final current = await AirPlaySession.start(folder!, bundled: isTestApp, limitFps: limitFps, height: height);
    if (!mounted) {
      current.ready.ignore();
      return current.stop();
    }
    session = current;
    await current.ready;
    unawaited(
      current.process.exitCode.then((_) {
        if (!mounted || current != session) return;
        setState(() {
          session = null;
          error = 'Receiver closed. Start AirPlay again to reconnect.';
        });
      }),
    );
  }

  Future<void> _stop() async {
    final current = session;
    session = null;
    await current?.stop();
  }

  Future<void> _remove() async {
    await folder!.delete(recursive: true);
    installed = false;
  }

  @override
  Widget build(BuildContext context) {
    final active = session != null && busy == null;
    return SettingsSection('AirPlay · No iPad app needed', [
      ListTile(
        leading: const Icon(Icons.airplay_rounded),
        title: Text(busy ?? (active ? 'Destinova is available on this network' : 'Mirror an iPhone or iPad')),
        subtitle: Text(
          active
              ? 'On the same Wi-Fi, open Control Center → Screen Mirroring → Destinova. '
                    'The mirror opens in a separate window. Keep this page open. For audio only, select Destinova in playback controls.'
              : installed
              ? 'Anyone on this network can connect without a PIN while AirPlay is on. Use a trusted network. '
                    'The receiver stops when you leave this page.'
              : isTestApp
              ? 'UxPlay is included with the Windows test installer.'
              : 'Optional UxPlay download for Windows x64 (77 MB, about 193 MB installed). '
                    'Mirror in a separate window over Wi-Fi. Only runs when you start it.',
        ),
      ),
      if (installed)
        ListTile(
          title: const Text('Requested resolution'),
          subtitle: Text(
            active ? 'Stop AirPlay to change resolution.' : 'Auto starts at 1440p with hardware HEVC. '
                'It requests 1080p on reconnect if fast motion had too little data per frame. '
                'Without hardware HEVC, all modes request 1080p. Your device chooses the final format.',
          ),
          trailing: DropdownButton<int>(
            value: height,
            items: [
              for (final h in [0, 1080, 1440, 2160]) DropdownMenuItem(value: h, child: Text(h == 0 ? 'Auto' : '${h}p')),
            ],
            onChanged: busy != null || active ? null : (h) => setState(() => height = h ?? height),
          ),
        ),
      if (installed)
        AppSwitchTile(
          title: const Text('Limit mirroring to 30 fps'),
          subtitle: Text(
            active
                ? 'Stop AirPlay to change the frame rate.'
                : 'Try this for blocky images or blurry text. Leave it off for smoother motion up to 60 fps.',
          ),
          value: limitFps,
          onChanged: busy != null || active ? null : (value) => setState(() => limitFps = value),
        ),
      if (error != null)
        Padding(
          padding: const EdgeInsets.all(12),
          child: Text(error!, style: const TextStyle(color: danger)),
        ),
      if (busy != null)
        const LinearProgressIndicator()
      else
        Padding(
          padding: const EdgeInsets.all(8),
          child: Wrap(
            spacing: 8,
            children: [
              if (!installed && !isTestApp)
                FilledButton(onPressed: () => _run('Downloading…', _install), child: const Text('Install AirPlay'))
              else if (active)
                FilledButton(onPressed: () => _run('Stopping…', _stop), child: const Text('Stop AirPlay'))
              else if (installed) ...[
                FilledButton(onPressed: () => _run('Starting AirPlay…', _start), child: const Text('Start AirPlay')),
                if (!isTestApp) TextButton(onPressed: () => _run('Removing…', _remove), child: const Text('Remove')),
              ],
              TextButton(
                onPressed: () => launchUrl(Uri.parse(receiverRelease)),
                child: const Text('UxPlay source · GPLv3'),
              ),
            ],
          ),
        ),
    ]);
  }
}
