import 'dart:async';

import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../recorder.dart';
import 'settings_screen.dart' show SettingsPage, SettingsSection;
import 'theme.dart' show AppSwitchTile, danger;

class RecorderScreen extends StatefulWidget {
  const RecorderScreen({super.key});

  @override
  State<RecorderScreen> createState() => _RecorderScreenState();
}

class _RecorderScreenState extends State<RecorderScreen> {
  final recorder = Recorder.instance;

  @override
  void initState() {
    super.initState();
    unawaited(recorder.run(recorder.check));
  }

  Future<void> _folder() async {
    final path = await getDirectoryPath(confirmButtonText: 'Save recordings here');
    if (mounted && path != null && !recorder.running && !recorder.busy) setState(() => recorder.folder = path);
  }

  Widget _choice<T>(IconData icon, String title, T value, Map<T, String> options, void Function(T) update) {
    return ListTile(
      leading: Icon(icon),
      title: Text(title),
      subtitle: DropdownButton<T>(
        isExpanded: true,
        value: value,
        items: [for (final entry in options.entries) DropdownMenuItem(value: entry.key, child: Text(entry.value))],
        onChanged: recorder.busy || recorder.running
            ? null
            : (next) {
                if (next != null) setState(() => update(next));
              },
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: recorder,
    builder: (_, _) {
      final r = recorder;
      final locked = r.busy || r.running;
      final target = r.window
          ? 'Focus the game, mirror or Destinova window.'
          : 'Move the pointer to the display you want.';
      final audioHint = switch (r.audio) {
        RecordAudio.app => 'Only the focused app and its child processes are included.',
        RecordAudio.pc => 'Includes calls and notifications on the default output.',
        RecordAudio.silent => 'This video will have no sound.',
      };
      return SettingsPage(
        title: 'Screen recorder',
        children: [
          if (!r.installed)
            SettingsSection('Optional download', [
              const ListTile(
                leading: Icon(Icons.videocam_outlined),
                title: Text('Record gameplay or a mirrored screen'),
                subtitle: Text(
                  'Download wcap (66 KB) for Windows x64. Save MP4 files on this PC with hardware encoding. '
                  'Choose which playback audio to include. The recorder does not use your microphone.',
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(12),
                child: Wrap(
                  spacing: 8,
                  children: [
                    FilledButton(
                      onPressed: locked ? null : () => r.run(r.install),
                      child: const Text('Download recorder'),
                    ),
                    TextButton(
                      onPressed: () => launchUrl(Uri.parse('https://github.com/mmozeiko/wcap')),
                      child: const Text('About wcap'),
                    ),
                  ],
                ),
              ),
            ])
          else ...[
            SettingsSection('Recording', [
              _choice(
                Icons.desktop_windows_outlined,
                'Capture',
                r.window,
                const {true: 'Active window', false: 'Entire display'},
                (window) {
                  r.window = window;
                  if (!window && r.audio == RecordAudio.app) r.audio = RecordAudio.silent;
                },
              ),
              _choice(Icons.volume_up_outlined, 'Include audio', r.audio, {
                RecordAudio.silent: 'No sound',
                if (r.window && r.supportsAppAudio) RecordAudio.app: 'Recorded app only',
                RecordAudio.pc: 'All PC playback',
              }, (audio) => r.audio = audio),
              _choice(Icons.speed_rounded, 'Quality', r.quality, {
                for (final q in RecordQuality.values) q: q.label,
              }, (q) => r.quality = q),
              AppSwitchTile(
                title: const Text('Hardware encoding'),
                subtitle: const Text('Reduces CPU use. Turn off if your GPU cannot start recording.'),
                value: r.hardware,
                onChanged: locked ? null : (value) => setState(() => r.hardware = value),
              ),
              ListTile(
                leading: const Icon(Icons.folder_outlined),
                title: const Text('Save to'),
                subtitle: Text(r.folder ?? 'Windows Videos folder'),
                trailing: const Icon(Icons.chevron_right),
                onTap: locked ? null : _folder,
              ),
            ]),
            SettingsSection(r.running ? 'Recorder enabled' : 'How to record', [
              ListTile(
                leading: const Icon(Icons.keyboard_outlined),
                title: const Text('Ctrl + Shift + F9'),
                subtitle: Text(
                  '$target Press the shortcut to start, then again to save. The recording folder opens automatically. $audioHint',
                ),
              ),
              if (!r.running && (!r.window || !r.supportsAppAudio))
                const ListTile(subtitle: Text('To record just one app’s audio, choose Active window on Windows 11.')),
              if (r.running)
                const ListTile(
                  title: Text('The shortcut stays active when you leave this page.'),
                  subtitle: Text(
                    'To change settings, stop recording and right-click wcap in the Windows system tray → Exit.',
                  ),
                )
              else
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: Wrap(
                    spacing: 8,
                    children: [
                      FilledButton(
                        onPressed: locked ? null : () => r.run(r.enable),
                        child: const Text('Enable shortcut'),
                      ),
                      TextButton(
                        onPressed: locked ? null : () => r.run(r.remove),
                        child: const Text('Remove recorder'),
                      ),
                    ],
                  ),
                ),
            ]),
          ],
          if (r.busy) const LinearProgressIndicator(),
          if (r.error != null)
            Padding(
              padding: const EdgeInsets.all(12),
              child: Text(r.error!, style: const TextStyle(color: danger)),
            ),
        ],
      );
    },
  );
}
