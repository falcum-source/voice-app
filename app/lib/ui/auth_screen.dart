import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../main.dart';
import 'theme.dart';

class AuthScreen extends StatefulWidget {
  const AuthScreen({super.key});
  @override
  State<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends State<AuthScreen> {
  bool creating = false;
  bool busy = false;
  bool agreed = false;
  String? error;
  final login = TextEditingController();
  final email = TextEditingController();
  final username = TextEditingController();
  final password = TextEditingController();

  @override
  void dispose() {
    for (final c in [login, email, username, password]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> submit() async {
    final state = AppScope.of(context);
    if (state.server.isEmpty) {
      setState(() => error = 'Set the server address first (tap “Server” below).');
      return;
    }
    if (creating && !agreed) {
      setState(() => error = 'Please agree to the community rules to create an account.');
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    try {
      if (creating) {
        await state.signUp(email.text, username.text, password.text);
      } else {
        await state.signIn(login.text, password.text);
      }
    } on ApiException catch (e) {
      if (mounted) setState(() => error = e.message);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> editServer() async {
    final state = AppScope.of(context);
    final field = TextEditingController(text: state.server);
    final address = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Server'),
        content: TextField(
          controller: field,
          autofocus: true,
          decoration: const InputDecoration(hintText: 'https://voice.example.com'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, field.text), child: const Text('Save')),
        ],
      ),
    );
    if (address != null) await state.setServer(address);
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    return Scaffold(
      backgroundColor: railColor,
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Card(
              color: panelColor,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
              child: Padding(
                padding: const EdgeInsets.all(28),
                child: AutofillGroup(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Icon(Icons.headset_mic_rounded, size: 44, color: accent),
                      const SizedBox(height: 12),
                      Text(
                        creating ? 'Create your account' : 'Welcome back',
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 6),
                      const Text(
                        'Voice chat that doesn’t silence your game.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: mutedText),
                      ),
                      const SizedBox(height: 24),
                      if (creating) ...[
                        TextField(
                          controller: email,
                          keyboardType: TextInputType.emailAddress,
                          autofillHints: const [AutofillHints.email],
                          decoration: const InputDecoration(labelText: 'Email'),
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: username,
                          autofillHints: const [AutofillHints.newUsername],
                          decoration: const InputDecoration(labelText: 'Username'),
                        ),
                      ] else
                        TextField(
                          controller: login,
                          autofillHints: const [AutofillHints.username],
                          decoration: const InputDecoration(labelText: 'Email or username'),
                        ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: password,
                        obscureText: true,
                        autofillHints: [creating ? AutofillHints.newPassword : AutofillHints.password],
                        decoration: const InputDecoration(labelText: 'Password'),
                        onSubmitted: (_) => submit(),
                      ),
                      if (creating)
                        CheckboxListTile(
                          value: agreed,
                          onChanged: (v) => setState(() => agreed = v ?? false),
                          contentPadding: EdgeInsets.zero,
                          controlAffinity: ListTileControlAffinity.leading,
                          title: const Text(
                            'I’m 13 or older and agree to the community rules: no harassment, hate, threats '
                            'or sexual content. Rule-breakers can be reported and removed.',
                            style: TextStyle(fontSize: 13, color: mutedText),
                          ),
                        ),
                      if (error != null) ...[const SizedBox(height: 12), Text(error!, style: const TextStyle(color: danger))],
                      const SizedBox(height: 20),
                      FilledButton(
                        onPressed: busy ? null : submit,
                        child: busy
                            ? const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2))
                            : Text(creating ? 'Create account' : 'Sign in'),
                      ),
                      const SizedBox(height: 8),
                      TextButton(
                        onPressed: () => setState(() {
                          creating = !creating;
                          error = null;
                        }),
                        child: Text(creating ? 'Have an account? Sign in' : 'New here? Create an account'),
                      ),
                      if (state.canChangeServer)
                        TextButton.icon(
                          onPressed: editServer,
                          icon: const Icon(Icons.dns_outlined, size: 16),
                          label: Text(
                            state.server.isEmpty ? 'Server: not set' : 'Server: ${Uri.tryParse(state.server)?.host ?? state.server}',
                            style: const TextStyle(color: mutedText, fontSize: 12),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
