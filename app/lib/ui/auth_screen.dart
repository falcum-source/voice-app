import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../api.dart';
import '../main.dart';
import 'dialogs.dart';
import 'password_field.dart';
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
  final factor = TextEditingController();
  bool needsFactor = false;

  final _linkTaps = <String, TapGestureRecognizer>{};

  /// Whether the server lets people join as a guest (the test site), and for which server address that was asked.
  bool guests = false;
  String? _guestsAskedOf;

  void _askGuests(String server) {
    if (server.isEmpty || server == _guestsAskedOf) return;
    _guestsAskedOf = server;
    guests = false;
    AppScope.of(context).api.guestsAllowed().then(
      (allowed) {
        if (mounted && _guestsAskedOf == server) setState(() => guests = allowed);
      },
      onError: (Object _) {
        if (_guestsAskedOf == server) _guestsAskedOf = null;
      },
    );
  }

  /// Joins as a guest: asks only for a name.
  Future<void> joinAsGuest() async {
    if (busy) return;
    final name = await askText(context, title: 'Join as guest', label: 'Name', action: 'Join');
    if (name == null || !mounted) return;
    final state = AppScope.of(context);
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await state.joinAsGuest(name);
    } on ApiException catch (e) {
      if (mounted) setState(() => error = e.message);
    } catch (_) {
      if (mounted) setState(() => error = 'Something went wrong. Check your connection and the server address, then try again.');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final state = AppScope.of(context);
    _askGuests(state.server);
    if (state.signInNote != null) {
      notice = state.signInNote;
      state.signInNote = null;
    }
  }

  @override
  void dispose() {
    for (final c in [login, email, username, password, code, factor]) {
      c.dispose();
    }
    for (final tap in _linkTaps.values) {
      tap.dispose();
    }
    super.dispose();
  }

  /// Words that open one of the website's pages (the privacy policy or terms of use) in the browser.
  TextSpan _link(String words, String path) => TextSpan(
    text: words,
    style: TextStyle(color: accent, decoration: TextDecoration.underline, decorationColor: accent),
    recognizer: _linkTaps[path] ??= TapGestureRecognizer()
      ..onTap = () => launchUrl(AppScope.of(context).api.page(path), mode: LaunchMode.externalApplication),
  );

  void go(_Step next, {String? message}) => setState(() {
    step = next;
    needsFactor = false;
    factor.clear();
    error = null;
    notice = message;
    if (next == _Step.verify || next == _Step.reset) code.clear();
    if (next == _Step.reset) password.clear();
  });

  Future<void> submit() async {
    // Enter in a field submits too, also while the button is greyed out: don't send twice.
    if (busy) return;
    final state = AppScope.of(context);
    if (state.server.isEmpty) {
      setState(() => error = 'Set the server address first (tap “Server” below).');
      return;
    }
    if (step == _Step.signUp && !agreed) {
      setState(() => error = 'Please agree to the terms of use to create an account.');
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    try {
      switch (step) {
        case _Step.signIn:
          await state.signIn(login.text, password.text, factor: needsFactor ? factor.text.trim() : null);
        case _Step.signUp:
          final needsCode = await state.signUp(email.text, username.text, password.text);
          if (needsCode) {
            go(_Step.verify, message: 'We emailed a 6-digit code to ${email.text.trim()}. Check your spam folder too.');
          }
        case _Step.verify:
          await state.verifySignUp(email.text, code.text, password.text);
        case _Step.forgot:
          await state.api.forgotPassword(email.text);
          go(_Step.reset, message: 'If there’s an account for ${email.text.trim()}, we emailed it a 6-digit code.');
        case _Step.reset:
          await state.resetPassword(email.text, code.text, password.text, factor: needsFactor ? factor.text.trim() : null);
      }
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          if (e.status == 428 && (step == _Step.signIn || step == _Step.reset)) {
            needsFactor = true;
            notice = e.message;
            factor.clear();
          } else {
            error = e.message;
          }
        });
      }
    } catch (_) {
      // No answer from the server, or one that couldn't be read.
      if (mounted) setState(() => error = 'Something went wrong. Check your connection and the server address, then try again.');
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
    final address = await showAppDialog<String>(
      context: context,
      builder: (context) => DisposeWith([field], child: AlertDialog(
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
      )),
    );
    if (address != null) await state.setServer(address);
    if (mounted) setState(() => _askGuests(state.server));
  }

  Widget _card({required Widget child}) => Card(
    color: panelColor,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
    child: MotionSize(
      alignment: Alignment.center,
      child: MotionIn(change: step, onMount: false, child: child),
    ),
  );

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
    final passwordField = PasswordField(
      controller: password,
      autofillHints: [step == _Step.signIn ? AutofillHints.password : AutofillHints.newPassword],
      label: step == _Step.reset ? 'New password' : 'Password',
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
            child: _card(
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
                            decoration: const InputDecoration(labelText: 'Email or name#number'),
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
                            decoration: const InputDecoration(
                              labelText: 'Name',
                              helperText: 'What people see. You get a # number too (like name#4821): friends add you with it.',
                              helperMaxLines: 2,
                            ),
                          ),
                          const SizedBox(height: 12),
                          passwordField,
                          CheckboxListTile(
                            value: agreed,
                            onChanged: (v) => setState(() => agreed = v ?? false),
                            contentPadding: EdgeInsets.zero,
                            controlAffinity: ListTileControlAffinity.leading,
                            title: Text.rich(
                              TextSpan(
                                style: const TextStyle(fontSize: 13, color: mutedText),
                                children: [
                                  const TextSpan(
                                    text:
                                        'I’m 13 or older (with a parent’s permission if my country requires it) and '
                                        'agree to the ',
                                  ),
                                  _link('terms of use', '/terms'),
                                  const TextSpan(
                                    text:
                                        ', including the community rules: no harassment, hate, threats or sexual '
                                        'content. I’ve read the ',
                                  ),
                                  _link('privacy policy', '/privacy'),
                                  const TextSpan(text: '.'),
                                ],
                              ),
                            ),
                          ),
                        ],
                        _Step.verify => [codeField],
                        _Step.forgot => [emailField],
                        _Step.reset => [codeField, const SizedBox(height: 12), passwordField],
                      },
                      if (needsFactor) ...[
                        const SizedBox(height: 12),
                        TextField(
                          controller: factor,
                          obscureText: true,
                          autofocus: true,
                          autocorrect: false,
                          enableSuggestions: false,
                          decoration: const InputDecoration(
                            labelText: 'Authenticator or recovery code',
                            helperText: 'A recovery code turns off two-factor sign-in. Set it up again after signing in.',
                            helperMaxLines: 3,
                          ),
                          onSubmitted: (_) => submit(),
                        ),
                      ],
                      if (error != null) ...[const SizedBox(height: 12), Text(error!, style: const TextStyle(color: danger))],
                      const SizedBox(height: 20),
                      FilledButton(
                        onPressed: busy ? null : submit,
                        child: busy
                            ? const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2))
                            : Text(button),
                      ),
                      if (guests && (step == _Step.signIn || step == _Step.signUp)) ...[
                        const SizedBox(height: 8),
                        OutlinedButton(onPressed: busy ? null : joinAsGuest, child: const Text('Join as guest (test site)')),
                      ],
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
                        _Step.signUp => [
                          TextButton(onPressed: () => go(_Step.signIn), child: const Text('Have an account? Sign in')),
                        ],
                        _Step.verify || _Step.reset => [
                          TextButton(onPressed: busy ? null : resend, child: const Text('Send a new code')),
                          TextButton(
                            onPressed: () => go(step == _Step.verify ? _Step.signUp : _Step.signIn),
                            child: const Text('Back', style: TextStyle(color: mutedText)),
                          ),
                        ],
                        _Step.forgot => [TextButton(onPressed: () => go(_Step.signIn), child: const Text('Back to sign in'))],
                      },
                      Text.rich(
                        TextSpan(
                          style: const TextStyle(fontSize: 12, color: mutedText),
                          children: [_link('Privacy policy', '/privacy'), const TextSpan(text: '  ·  '), _link('Terms of use', '/terms')],
                        ),
                        textAlign: TextAlign.center,
                      ),
                      if (state.canChangeServer && (step == _Step.signIn || step == _Step.signUp))
                        TextButton.icon(
                          onPressed: editServer,
                          icon: const Icon(Icons.dns_outlined, size: 16),
                          label: Text(
                            state.server.isEmpty
                                ? 'Server: not set'
                                : 'Server: ${Uri.tryParse(state.server)?.host ?? state.server}',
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
