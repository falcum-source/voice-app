import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../api.dart';
import '../main.dart';
import 'app_logo.dart';
import 'dialogs.dart';
import 'password_field.dart';
import 'theme.dart';

/// Which step of signing in the screen shows.
enum _Step { signIn, signUp, verify, forgot, reset }

enum _Request { submit, resend, guest }

class AuthScreen extends StatefulWidget {
  const AuthScreen({super.key});
  @override
  State<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends State<AuthScreen> {
  _Step step = _Step.signIn;
  _Request? _request;
  bool get busy => _request != null;

  Widget _actionLabel(_Request action, String label, {String? progress}) => _request == action
      ? Semantics(
          liveRegion: true,
          child: SizedBox.square(
            dimension: 20,
            child: CircularProgressIndicator(strokeWidth: 2, semanticsLabel: progress ?? label),
          ),
        )
      : Text(label);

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
  final _codeFocus = FocusNode();
  final _factorFocus = FocusNode();
  final _errorKey = GlobalKey();

  final _linkTaps = <String, TapGestureRecognizer>{};

  /// Whether the server lets people join as a guest (the test site), and for which server address that was asked.
  bool guests = false;
  String? _guestsAskedOf;

  void _askGuests(String server) {
    if (server == _guestsAskedOf) return;
    _guestsAskedOf = server;
    guests = false;
    if (server.isEmpty) return;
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
    if (name == null || !mounted || busy) return;
    final state = AppScope.of(context);
    setState(() {
      _request = _Request.guest;
      error = null;
    });
    try {
      await state.joinAsGuest(name);
    } on ApiException catch (e) {
      if (mounted) _showError(e.message);
    } catch (_) {
      if (mounted) _showError('Something went wrong. Check your connection and the server address, then try again.');
    } finally {
      if (mounted) setState(() => _request = null);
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
    _codeFocus.dispose();
    _factorFocus.dispose();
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

  void go(_Step next, {String? message}) {
    // Keep the sign-up password through verification, and the new password through a code resend.
    // Never carry it into a different form.
    if (next != step && next != _Step.verify && step != _Step.verify) password.clear();
    code.clear();
    needsFactor = false;
    factor.clear();
    setState(() {
      step = next;
      error = null;
      notice = message;
    });
    if (next == _Step.verify || next == _Step.reset) _codeFocus.requestFocus();
  }

  void _showError(String message) {
    setState(() => error = message);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final target = _errorKey.currentContext;
      if (target != null) Scrollable.ensureVisible(target, alignment: .5);
    });
  }

  // Match the server before spending an email or a code attempt on an incomplete form.
  String? _validate(_Step action) {
    if (action == _Step.signIn) {
      if (login.text.trim().isEmpty) return 'Enter your email or username.';
      if (password.text.isEmpty) return 'Enter your password.';
    }
    if (action == _Step.signUp || action == _Step.forgot) {
      final address = email.text.trim();
      if (address.length > 254 || !RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(address)) {
        return 'Enter a valid email address.';
      }
    }
    if (action == _Step.signUp && !RegExp(r'^[A-Za-z0-9_.]{2,24}$').hasMatch(username.text.trim())) {
      return 'Use 2 to 24 letters, numbers, dots or underscores for your name.';
    }
    if ((action == _Step.verify || action == _Step.reset) && code.text.length != 6) {
      return 'Enter all 6 digits of the code.';
    }
    if ((action == _Step.signUp || action == _Step.reset) && (password.text.length < 8 || password.text.length > 200)) {
      return 'Use 8 to 200 characters for your password.';
    }
    if (needsFactor && (action == _Step.signIn || action == _Step.reset) && factor.text.trim().isEmpty) {
      return 'Enter your authenticator code or recovery code.';
    }
    if (action == _Step.signUp && !agreed) return 'Please agree to the terms of use to create an account.';
    return null;
  }

  Future<void> submit({bool resend = false}) async {
    // Enter in a field submits too, also while the button is greyed out: don't send twice.
    if (busy) return;
    final state = AppScope.of(context);
    if (state.server.isEmpty) {
      _showError('Set the server address first (tap “Server” below).');
      return;
    }
    // A resend repeats the request without taking the person back to the previous form.
    final action = resend ? (step == _Step.verify ? _Step.signUp : _Step.forgot) : step;
    final issue = _validate(action);
    if (issue != null) {
      _showError(issue);
      return;
    }
    setState(() {
      _request = resend ? _Request.resend : _Request.submit;
      error = null;
    });
    try {
      switch (action) {
        case _Step.signIn:
          await state.signIn(login.text.trim(), password.text, factor: needsFactor ? factor.text.trim() : null);
        case _Step.signUp:
          final needsCode = await state.signUp(email.text.trim(), username.text.trim(), password.text);
          if (mounted && needsCode) {
            go(_Step.verify, message: 'We emailed a 6-digit code to ${email.text.trim()}. Check your spam folder too.');
          }
        case _Step.verify:
          await state.verifySignUp(email.text.trim(), code.text, password.text);
        case _Step.forgot:
          await state.api.forgotPassword(email.text.trim());
          if (mounted) go(_Step.reset, message: 'If there’s an account for ${email.text.trim()}, we emailed it a 6-digit code.');
        case _Step.reset:
          await state.resetPassword(email.text.trim(), code.text, password.text, factor: needsFactor ? factor.text.trim() : null);
      }
    } on ApiException catch (e) {
      if (!mounted) return;
      if (e.status == 428 && (step == _Step.signIn || step == _Step.reset)) {
        setState(() {
          needsFactor = true;
          notice = e.message;
          factor.clear();
        });
        _factorFocus.requestFocus();
      } else {
        _showError(e.message);
      }
    } catch (_) {
      // No answer from the server, or one that couldn't be read.
      if (mounted) _showError('Something went wrong. Check your connection and the server address, then try again.');
    } finally {
      if (mounted) setState(() => _request = null);
    }
  }

  Future<void> editServer() async {
    final state = AppScope.of(context);
    final field = TextEditingController(text: state.server);
    final address = await showAppDialog<String>(
      context: context,
      builder: (context) => DisposeWith(
        [field],
        child: ValueListenableBuilder(
          valueListenable: field,
          builder: (context, value, _) {
            final clean = serverAddress(value.text);
            void save() {
              if (clean != null) Navigator.pop(context, clean);
            }
            return AlertDialog(
              scrollable: true,
              title: const Text('Server'),
              content: TextField(
                controller: field,
                autofocus: true,
                autocorrect: false,
                keyboardType: TextInputType.url,
                onSubmitted: (_) => save(),
                decoration: InputDecoration(
                  labelText: 'Server address',
                  hintText: 'https://voice.example.com',
                  errorText: clean == null && value.text.isNotEmpty ? 'Enter a valid server address.' : null,
                ),
              ),
              actions: [
                TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
                FilledButton(onPressed: clean == null ? null : save, child: const Text('Save')),
              ],
            );
          },
        ),
      ),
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
    final narrow = MediaQuery.sizeOf(context).width < 420;
    final (title, button) = switch (step) {
      _Step.signIn => ('Welcome back', 'Sign in'),
      _Step.signUp => ('Create your account', 'Create account'),
      _Step.verify => ('Check your email', 'Finish'),
      _Step.forgot => ('Forgot your password?', 'Email me a code'),
      _Step.reset => ('Choose a new password', 'Save and sign in'),
    };
    final codeField = TextField(
      key: const ValueKey('code'),
      controller: code,
      readOnly: busy,
      focusNode: _codeFocus,
      keyboardType: TextInputType.number,
      textInputAction: step == _Step.reset ? TextInputAction.next : TextInputAction.done,
      autofillHints: const [AutofillHints.oneTimeCode],
      inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)],
      textAlign: TextAlign.center,
      style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800, letterSpacing: 6),
      decoration: const InputDecoration(labelText: '6-digit code'),
      onSubmitted: step == _Step.verify ? (_) => submit() : null,
    );
    final passwordField = PasswordField(
      key: ValueKey(step),
      controller: password,
      readOnly: busy,
      helperText: step == _Step.signIn ? null : 'Use 8 to 200 characters.',
      autofillHints: [step == _Step.signIn ? AutofillHints.password : AutofillHints.newPassword],
      label: step == _Step.reset ? 'New password' : 'Password',
      onSubmitted: (_) => submit(),
    );
    final emailField = TextField(
      key: const ValueKey('email'),
      controller: email,
      readOnly: busy,
      autocorrect: false,
      keyboardType: TextInputType.emailAddress,
      textInputAction: step == _Step.forgot ? TextInputAction.done : TextInputAction.next,
      autofillHints: const [AutofillHints.email],
      decoration: const InputDecoration(labelText: 'Email'),
      onSubmitted: step == _Step.forgot ? (_) => submit() : null,
    );

    return Scaffold(
      backgroundColor: railColor,
      body: Center(
        child: SingleChildScrollView(
          padding: EdgeInsets.all(narrow ? 12 : 24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: _card(
              child: Padding(
                padding: EdgeInsets.all(narrow ? 18 : 28),
                child: AutofillGroup(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (step == _Step.verify || step == _Step.reset)
                        Icon(Icons.mark_email_read_outlined, size: 44, color: accent)
                      else
                        Center(child: Semantics(label: appName, image: true, child: const AppLogo(size: 44))),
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
                            readOnly: busy,
                            autocorrect: false,
                            textInputAction: TextInputAction.next,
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
                            readOnly: busy,
                            autocorrect: false,
                            textInputAction: TextInputAction.next,
                            autofillHints: const [AutofillHints.newUsername],
                            decoration: const InputDecoration(
                              labelText: 'Name',
                              helperText: 'Friends can add you by name and number, like Alex#4821.',
                              helperMaxLines: 5,
                            ),
                          ),
                          const SizedBox(height: 12),
                          passwordField,
                          CheckboxListTile(
                            value: agreed,
                            onChanged: busy ? null : (v) => setState(() => agreed = v ?? false),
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
                        _Step.reset => [
                          codeField,
                          const SizedBox(height: 12),
                          passwordField,
                          const SizedBox(height: 16),
                          const Text(
                            'Resetting your password signs you out on other devices. You won’t be able to read older encrypted messages.',
                            style: TextStyle(color: mutedText),
                          ),
                        ],
                      },
                      if (needsFactor) ...[
                        const SizedBox(height: 12),
                        TextField(
                          controller: factor,
                          focusNode: _factorFocus,
                          readOnly: busy,
                          obscureText: true,
                          autocorrect: false,
                          enableSuggestions: false,
                          autofillHints: const [AutofillHints.oneTimeCode],
                          decoration: const InputDecoration(
                            labelText: 'Authenticator or recovery code',
                            helperText: 'Using your recovery code turns off 2FA. Set it up again in Privacy & Security.',
                            helperMaxLines: 5,
                          ),
                          onSubmitted: (_) => submit(),
                        ),
                      ],
                      if (error != null) ...[
                        const SizedBox(height: 12),
                        Semantics(key: _errorKey, liveRegion: true, child: Text(error!, style: const TextStyle(color: danger))),
                      ],
                      const SizedBox(height: 20),
                      FilledButton(
                        onPressed: busy ? null : submit,
                        style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
                        child: _actionLabel(_Request.submit, button),
                      ),
                      if (guests && (step == _Step.signIn || step == _Step.signUp)) ...[
                        const SizedBox(height: 8),
                        OutlinedButton(
                          onPressed: busy ? null : joinAsGuest,
                          style: OutlinedButton.styleFrom(minimumSize: const Size(0, 44)),
                          child: _actionLabel(_Request.guest, 'Join as guest (test site)', progress: 'Joining as guest'),
                        ),
                      ],
                      const SizedBox(height: 8),
                      ...switch (step) {
                        _Step.signIn => [
                          TextButton(onPressed: busy ? null : () => go(_Step.signUp), child: const Text('New here? Create an account')),
                          TextButton(
                            onPressed: busy ? null : () {
                              if (login.text.contains('@')) email.text = login.text.trim();
                              go(_Step.forgot);
                            },
                            child: const Text('Forgot password?', style: TextStyle(color: mutedText)),
                          ),
                        ],
                        _Step.signUp => [
                          TextButton(onPressed: busy ? null : () => go(_Step.signIn), child: const Text('Have an account? Sign in')),
                        ],
                        _Step.verify || _Step.reset => [
                          TextButton(
                            onPressed: busy ? null : () => submit(resend: true),
                            child: _actionLabel(_Request.resend, 'Send a new code', progress: 'Sending a new code'),
                          ),
                          TextButton(
                            onPressed: busy ? null : () => go(step == _Step.verify ? _Step.signUp : _Step.forgot),
                            child: const Text('Back', style: TextStyle(color: mutedText)),
                          ),
                        ],
                        _Step.forgot => [TextButton(onPressed: busy ? null : () => go(_Step.signIn), child: const Text('Back to sign in'))],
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
                          onPressed: busy ? null : editServer,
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
