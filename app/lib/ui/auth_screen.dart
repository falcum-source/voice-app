import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../api.dart';
import '../main.dart';
import 'theme.dart';

/// Which step of signing in the screen shows.
enum _Step { signIn, signUp, verify, forgot, reset }

class AuthScreen extends StatefulWidget {
  const AuthScreen({super.key});
  @override
  State<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends State<AuthScreen> {
  _Step step = _Step.signIn;
  bool busy = false;
  bool agreed = false;
  String? error;
  String? notice;
  final login = TextEditingController();
  final email = TextEditingController();
  final username = TextEditingController();
  final password = TextEditingController();
  final code = TextEditingController();

  @override
  void dispose() {
    for (final c in [login, email, username, password, code]) {
      c.dispose();
    }
    super.dispose();
  }

  void go(_Step next, {String? message}) => setState(() {
    step = next;
    error = null;
    notice = message;
    if (next == _Step.verify || next == _Step.reset) code.clear();
    if (next == _Step.reset) password.clear();
  });

  Future<void> submit() async {
    final state = AppScope.of(context);
    if (state.server.isEmpty) {
      setState(() => error = 'Set the server address first (tap “Server” below).');
      return;
    }
    if (step == _Step.signUp && !agreed) {
      setState(() => error = 'Please agree to the community rules to create an account.');
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    try {
      switch (step) {
        case _Step.signIn:
          await state.signIn(login.text, password.text);
        case _Step.signUp:
          final needsCode = await state.signUp(email.text, username.text, password.text);
          if (needsCode) go(_Step.verify, message: 'We emailed a 6-digit code to ${email.text.trim()}. Check your spam folder too.');
        case _Step.verify:
          await state.verifySignUp(email.text, code.text);
        case _Step.forgot:
          await state.api.forgotPassword(email.text);
          go(_Step.reset, message: 'If there’s an account for ${email.text.trim()}, we emailed it a 6-digit code.');
        case _Step.reset:
          await state.resetPassword(email.text, code.text, password.text);
      }
    } on ApiException catch (e) {
      if (mounted) setState(() => error = e.message);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  /// Sends the sign-up again, which emails a new code.
  Future<void> resend() async {
    final previous = step;
    setState(() => step = previous == _Step.verify ? _Step.signUp : _Step.forgot);
    await submit();
    if (mounted && error != null) setState(() => step = previous);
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
    final (title, button) = switch (step) {
      _Step.signIn => ('Welcome back', 'Sign in'),
      _Step.signUp => ('Create your account', 'Create account'),
      _Step.verify => ('Check your email', 'Finish'),
      _Step.forgot => ('Forgot your password?', 'Email me a code'),
      _Step.reset => ('Choose a new password', 'Save and sign in'),
    };
    final codeField = TextField(
      controller: code,
      autofocus: true,
      keyboardType: TextInputType.number,
      autofillHints: const [AutofillHints.oneTimeCode],
      inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)],
      textAlign: TextAlign.center,
      style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w800, letterSpacing: 10),
      decoration: const InputDecoration(labelText: '6-digit code'),
      onSubmitted: (_) => submit(),
    );
    final passwordField = TextField(
      controller: password,
      obscureText: true,
      autofillHints: [step == _Step.signIn ? AutofillHints.password : AutofillHints.newPassword],
      decoration: InputDecoration(labelText: step == _Step.reset ? 'New password' : 'Password'),
      onSubmitted: (_) => submit(),
    );
    final emailField = TextField(
      controller: email,
      keyboardType: TextInputType.emailAddress,
      autofillHints: const [AutofillHints.email],
      decoration: const InputDecoration(labelText: 'Email'),
      onSubmitted: step == _Step.forgot ? (_) => submit() : null,
    );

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
                      Icon(
                        step == _Step.verify || step == _Step.reset ? Icons.mark_email_read_outlined : Icons.headset_mic_rounded,
                        size: 44,
                        color: accent,
                      ),
                      const SizedBox(height: 12),
                      Text(
                        title,
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        notice ??
                            (step == _Step.forgot
                                ? 'Enter your email and we’ll send you a code.'
                                : 'Voice chat that doesn’t silence your game.'),
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: mutedText),
                      ),
                      const SizedBox(height: 24),
                      ...switch (step) {
                        _Step.signIn => [
                          TextField(
                            controller: login,
                            autofillHints: const [AutofillHints.username],
                            decoration: const InputDecoration(labelText: 'Email or username'),
                          ),
                          const SizedBox(height: 12),
                          passwordField,
                        ],
                        _Step.signUp => [
                          emailField,
                          const SizedBox(height: 12),
                          TextField(
                            controller: username,
                            autofillHints: const [AutofillHints.newUsername],
                            decoration: const InputDecoration(labelText: 'Username'),
                          ),
                          const SizedBox(height: 12),
                          passwordField,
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
                        ],
                        _Step.verify => [codeField],
                        _Step.forgot => [emailField],
                        _Step.reset => [codeField, const SizedBox(height: 12), passwordField],
                      },
                      if (error != null) ...[const SizedBox(height: 12), Text(error!, style: const TextStyle(color: danger))],
                      const SizedBox(height: 20),
                      FilledButton(
                        onPressed: busy ? null : submit,
                        child: busy ? const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2)) : Text(button),
                      ),
                      const SizedBox(height: 8),
                      ...switch (step) {
                        _Step.signIn => [
                          TextButton(onPressed: () => go(_Step.signUp), child: const Text('New here? Create an account')),
                          TextButton(
                            onPressed: () {
                              if (login.text.contains('@')) email.text = login.text.trim();
                              go(_Step.forgot);
                            },
                            child: const Text('Forgot password?', style: TextStyle(color: mutedText)),
                          ),
                        ],
                        _Step.signUp => [TextButton(onPressed: () => go(_Step.signIn), child: const Text('Have an account? Sign in'))],
                        _Step.verify || _Step.reset => [
                          TextButton(onPressed: busy ? null : resend, child: const Text('Send a new code')),
                          TextButton(
                            onPressed: () => go(step == _Step.verify ? _Step.signUp : _Step.signIn),
                            child: const Text('Back', style: TextStyle(color: mutedText)),
                          ),
                        ],
                        _Step.forgot => [TextButton(onPressed: () => go(_Step.signIn), child: const Text('Back to sign in'))],
                      },
                      if (kIsWeb && (step == _Step.signIn || step == _Step.signUp)) ...[
                        const SizedBox(height: 12),
                        const Divider(),
                        const SizedBox(height: 8),
                        const Text('Get the app', textAlign: TextAlign.center, style: TextStyle(color: mutedText, fontSize: 12)),
                        const SizedBox(height: 8),
                        Row(children: [
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: () => launchUrl(Uri.base.resolve('/downloads/DestinovaSetup.exe')),
                              icon: const Icon(Icons.desktop_windows_outlined, size: 18),
                              label: const Text('Windows'),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: () => launchUrl(Uri.base.resolve('/downloads/Destinova.apk')),
                              icon: const Icon(Icons.android, size: 18),
                              label: const Text('Android'),
                            ),
                          ),
                        ]),
                      ],
                      if (state.canChangeServer && (step == _Step.signIn || step == _Step.signUp))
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
