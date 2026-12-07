import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../audio_mode.dart';
import '../main.dart';
import '../updater.dart';
import 'dialogs.dart';
import 'theme.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    return ListenableBuilder(
      listenable: state,
      builder: (context, _) => Scaffold(
        appBar: AppBar(title: const Text('Settings')),
        body: ListView(
          padding: const EdgeInsets.symmetric(vertical: 8),
          children: [
            const _Heading('Voice'),
            SwitchListTile(
              value: state.gameAudio,
              onChanged: (on) async {
                await state.setGameAudio(on);
                if (context.mounted && isAndroid) showMessage(context, 'Close and reopen the app for this to take effect.');
                if (context.mounted && isIOS && state.voice.connected) showMessage(context, 'Takes effect the next time you join a room.');
              },
              secondary: const Icon(Icons.sports_esports_outlined),
              title: const Text('Game audio mode'),
              subtitle: Text(
                isPhone
                    ? 'Your game’s sound keeps playing at full volume while you’re in voice. Use headphones, or friends may hear your game.'
                    : kIsWeb
                    ? 'Only changes anything in the phone apps.'
                    : 'Only changes anything in the phone apps. On Windows, also set Sound settings › Communications to “Do nothing”.',
              ),
              isThreeLine: true,
            ),
            SwitchListTile(
              value: state.voice.processing.noiseSuppression,
              onChanged: (on) => state.setMicProcessing(state.voice.processing.copyWith(noiseSuppression: on)),
              secondary: const Icon(Icons.graphic_eq),
              title: const Text('Noise suppression'),
              subtitle: const Text('Filters out background noise like fans, keyboards, hiss and hum.'),
            ),
            SwitchListTile(
              value: state.voice.processing.echoCancellation,
              onChanged: (on) => state.setMicProcessing(state.voice.processing.copyWith(echoCancellation: on)),
              secondary: const Icon(Icons.surround_sound_outlined),
              title: const Text('Echo cancellation'),
              subtitle: const Text('Stops friends hearing themselves through your speakers. Leave on unless you use headphones.'),
            ),
            SwitchListTile(
              value: state.voice.processing.autoGain,
              onChanged: (on) => state.setMicProcessing(state.voice.processing.copyWith(autoGain: on)),
              secondary: const Icon(Icons.tune),
              title: const Text('Automatic mic volume'),
              subtitle: const Text('Evens out how loud you sound. Turn off if friends hear hiss when you’re quiet.'),
            ),
            const _Heading('Safety'),
            ListTile(
              leading: const Icon(Icons.block),
              title: const Text('Blocked people'),
              subtitle: Text(state.blocked.isEmpty ? 'No one' : state.blocked.map((u) => u.username).join(', ')),
            ),
            for (final person in state.blocked)
              ListTile(
                contentPadding: const EdgeInsets.only(left: 72, right: 16),
                leading: Avatar(person.username, size: 30),
                title: Text(person.username),
                trailing: TextButton(
                  onPressed: () => state.setBlocked(person.id, false).catchError((Object e) {
                    if (context.mounted) showError(context, e);
                  }),
                  child: const Text('Unblock'),
                ),
              ),
            const _Heading('Account'),
            ListTile(
              leading: const Icon(Icons.person_outline),
              title: Text(state.user?.username ?? ''),
              subtitle: Text(state.user?.email ?? ''),
            ),
            if (state.canChangeServer)
              ListTile(leading: const Icon(Icons.dns_outlined), title: const Text('Server'), subtitle: Text(state.server)),
            ListTile(
              leading: const Icon(Icons.logout),
              title: const Text('Sign out'),
              onTap: () async {
                Navigator.pop(context);
                await state.signOut();
              },
            ),
            ListTile(
              leading: const Icon(Icons.delete_forever_outlined, color: danger),
              title: const Text('Delete account', style: TextStyle(color: danger)),
              subtitle: const Text('Removes your account, and deletes the servers you own.'),
              onTap: () => _deleteAccount(context),
            ),
            const SizedBox(height: 24),
            Center(
              child: Text('$appName ${appVersion.isEmpty ? 'dev' : appVersion}', style: const TextStyle(color: mutedText, fontSize: 12)),
            ),
            const SizedBox(height: 24),
          ],
        ),
      ),
    );
  }

  Future<void> _deleteAccount(BuildContext context) async {
    final state = AppScope.of(context);
    if (!await confirm(
      context,
      title: 'Delete your account?',
      message: 'This can’t be undone. Servers you own are deleted for everyone.',
      action: 'Continue',
    )) {
      return;
    }
    if (!context.mounted) return;
    final password = await askText(context, title: 'Enter your password', label: 'Password', action: 'Delete account', obscure: true);
    if (password == null) return;
    try {
      await state.deleteAccount(password);
      if (context.mounted) Navigator.pop(context);
    } on ApiException catch (e) {
      if (context.mounted) showError(context, e);
    }
  }
}

class _Heading extends StatelessWidget {
  const _Heading(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 20, 16, 6),
    child: Text(
      text.toUpperCase(),
      style: const TextStyle(color: mutedText, fontWeight: FontWeight.w700, fontSize: 12, letterSpacing: .8),
    ),
  );
}
