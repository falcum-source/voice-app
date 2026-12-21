import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../l10n/language.dart';
import '../api.dart';
import '../main.dart';
import 'app_logo.dart';
import 'dialogs.dart';
import 'password_field.dart';
import 'language_picker.dart';
import 'theme.dart';

/// Which step of signing in the screen shows.
enum _Step { signIn, signUp, verify, forgot, reset }

enum _Request { submit, resend, guest }

// Resolve status text at display time so changing language preserves the
// current form and the server response, including any errors.
typedef _AuthText = String Function(AppLocalizations);

_AuthText _serverText(String message) => (strings) => switch (message) {
  'Wrong email/username or password.' => strings.wrongLogin,
  'There is already an account with that email. Sign in, or reset your password.' => strings.accountExists,
  'That code has expired. Ask for a new one.' => strings.expiredCode,
  'That code isn’t right.' => strings.wrongCode,
  'Enter your authenticator code or recovery code.' => strings.needFactor,
  'We couldn’t send the email. Check the address and try again.' => strings.sendMailError,
  'Enter a valid email address.' => strings.invalidEmail,
  _ => message,
};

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
  _AuthText? error;
  bool _offerBrowser = false;
  _AuthText? notice;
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
    final name = await askText(context, title: context.l10n.joinGuest, label: context.l10n.name, action: context.l10n.join);
    if (name == null || !mounted || busy) return;
    final state = AppScope.of(context);
    setState(() {
      _request = _Request.guest;
      error = null;
    });
    try {
      await state.joinAsGuest(name);
    } on ApiException catch (e) {
      if (mounted) _apiError(e);
    } catch (_) {
      if (mounted) _showError((strings) => strings.authError);
    } finally {
      if (mounted) setState(() => _request = null);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final state = AppScope.of(context);
    _askGuests(state.server);
    if (state.signInNote case final note?) {
      notice = _serverText(note);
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

  void go(_Step next, {_AuthText? message}) {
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

  void _apiError(ApiException e) {
    final issue = e.issue;
    if (issue == null) return _showError(_serverText(e.message));
    _showError((s) => switch (issue) {
      ConnectionIssue.timeout => s.authTimeout,
      ConnectionIssue.dns => s.authDns,
      ConnectionIssue.tls => s.authTls,
      ConnectionIssue.unexpected => s.authUnexpected,
      ConnectionIssue.offline => s.authOffline,
      ConnectionIssue.switched => s.authSwitched,
    }, offerBrowser: true);
  }

  Future<void> _openBrowser(Uri address) async {
    try {
      if (await launchUrl(address, mode: LaunchMode.externalApplication)) return;
    } catch (_) {
      // A device without a default browser can still show the address.
    }
    if (mounted) _showError((s) => s.webAppError(address.toString()));
  }

  void _showError(_AuthText message, {bool offerBrowser = false}) {
    setState(() {
      error = message;
      _offerBrowser = offerBrowser;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final target = _errorKey.currentContext;
      if (target != null) Scrollable.ensureVisible(target, alignment: .5);
    });
  }

  // Match the server before spending an email or a code attempt on an incomplete form.
  _AuthText? _validate(_Step action) {
    if (action == _Step.signIn) {
      if (login.text.trim().isEmpty) return (strings) => strings.needLogin;
      if (password.text.isEmpty) return (strings) => strings.needPassword;
    }
    if (action == _Step.signUp || action == _Step.forgot) {
      final address = email.text.trim();
      if (address.length > 254 || !RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(address)) {
        return (strings) => strings.invalidEmail;
      }
    }
    if (action == _Step.signUp && !RegExp(r'^[A-Za-z0-9_.]{2,24}$').hasMatch(username.text.trim())) {
      return (strings) => strings.invalidName;
    }
    if ((action == _Step.verify || action == _Step.reset) && code.text.length != 6) {
      return (strings) => strings.invalidCode;
    }
    if ((action == _Step.signUp || action == _Step.reset) && (password.text.length < 8 || password.text.length > 200)) {
      return (strings) => strings.invalidPassword;
    }
    if (needsFactor && (action == _Step.signIn || action == _Step.reset) && factor.text.trim().isEmpty) {
      return (strings) => strings.needFactor;
    }
    if (action == _Step.signUp && !agreed) return (strings) => strings.needTerms;
    return null;
  }

  Future<void> submit({bool resend = false}) async {
    // Enter in a field submits too, also while the button is greyed out: don't send twice.
    if (busy) return;
    final state = AppScope.of(context);
    if (state.server.isEmpty) {
      _showError((strings) => strings.setServer);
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
            go(_Step.verify, message: (strings) => strings.verifySent(email.text.trim()));
          }
        case _Step.verify:
          await state.verifySignUp(email.text.trim(), code.text, password.text);
        case _Step.forgot:
          await state.api.forgotPassword(email.text.trim());
          if (mounted) go(_Step.reset, message: (strings) => strings.resetSent(email.text.trim()));
        case _Step.reset:
          await state.resetPassword(email.text.trim(), code.text, password.text, factor: needsFactor ? factor.text.trim() : null);
      }
    } on ApiException catch (e) {
      if (!mounted) return;
      if (e.status == 428 && (step == _Step.signIn || step == _Step.reset)) {
        setState(() {
          needsFactor = true;
          notice = _serverText(e.message);
          factor.clear();
        });
        _factorFocus.requestFocus();
      } else {
        _apiError(e);
      }
    } catch (_) {
      // No answer from the server, or one that couldn't be read.
      if (mounted) _showError((strings) => strings.authError);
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
              title: Text(context.l10n.server),
              content: TextField(
                controller: field,
                autofocus: true,
                autocorrect: false,
                keyboardType: TextInputType.url,
                onSubmitted: (_) => save(),
                decoration: InputDecoration(
                  labelText: context.l10n.serverAddress,
                  hintText: 'https://voice.example.com',
                  errorText: clean == null && value.text.isNotEmpty ? context.l10n.invalidServer : null,
                ),
              ),
              actions: [
                TextButton(onPressed: () => Navigator.pop(context), child: Text(context.l10n.cancel)),
                FilledButton(onPressed: clean == null ? null : save, child: Text(context.l10n.save)),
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
    final strings = context.l10n;
    final narrow = MediaQuery.sizeOf(context).width < 420;
    final (title, button) = switch (step) {
      _Step.signIn => (strings.welcomeBack, strings.signIn),
      _Step.signUp => (strings.signUpTitle, strings.createAccount),
      _Step.verify => (strings.checkEmail, strings.finish),
      _Step.forgot => (strings.forgotTitle, strings.sendCode),
      _Step.reset => (strings.choosePassword, strings.saveSignIn),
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
      decoration: InputDecoration(labelText: strings.codeLabel),
      onSubmitted: step == _Step.verify ? (_) => submit() : null,
    );
    final passwordField = PasswordField(
      key: ValueKey(step),
      controller: password,
      readOnly: busy,
      helperText: step == _Step.signIn ? null : strings.passwordLength,
      autofillHints: [step == _Step.signIn ? AutofillHints.password : AutofillHints.newPassword],
      label: step == _Step.reset ? strings.newPassword : strings.password,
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
      decoration: InputDecoration(labelText: strings.email),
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
                        notice?.call(strings) ??
                            (step == _Step.forgot
                                ? strings.forgotHint
                                : strings.tagline),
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
                            decoration: InputDecoration(labelText: strings.loginLabel),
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
                            decoration: InputDecoration(
                              labelText: strings.name,
                              helperText: strings.nameHint,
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
                                  TextSpan(text: strings.ageConsent),
                                  _link(strings.termsLink, '/terms'),
                                  TextSpan(text: strings.rulesConsent),
                                  _link(strings.privacyLink, '/privacy'),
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
                          Text(
                            strings.resetWarning,
                            style: TextStyle(color: mutedText),
                          ),
                        ],
                      },
                      if (needsFactor) ...[
                        const SizedBox(height: 12),
                        PasswordField(
                          key: const ValueKey('factor'),
                          controller: factor,
                          focusNode: _factorFocus,
                          readOnly: busy,
                          autofillHints: const [AutofillHints.oneTimeCode],
                          label: strings.factorLabel,
                          helperText: strings.factorHint,
                          onSubmitted: (_) => submit(),
                        ),
                      ],
                      if (error != null) ...[
                        const SizedBox(height: 12),
                        Semantics(key: _errorKey, liveRegion: true, child: Text(error!(strings), style: const TextStyle(color: danger))),
                        if (_offerBrowser && state.canChangeServer &&
                            (state.server == 'https://destinovacall.com' || state.server == 'https://test.destinovacall.com'))
                          TextButton.icon(
                            onPressed: () => _openBrowser(state.api.page('/app')),
                            icon: const Icon(Icons.open_in_new, size: 16),
                            label: Text(strings.openWebApp),
                          ),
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
                          child: _actionLabel(_Request.guest, strings.guestTest, progress: strings.guestProgress),
                        ),
                      ],
                      const SizedBox(height: 8),
                      ...switch (step) {
                        _Step.signIn => [
                          TextButton(onPressed: busy ? null : () => go(_Step.signUp), child: Text(strings.newHere)),
                          TextButton(
                            onPressed: busy ? null : () {
                              if (login.text.contains('@')) email.text = login.text.trim();
                              go(_Step.forgot);
                            },
                            child: Text(strings.forgotPassword, style: TextStyle(color: mutedText)),
                          ),
                        ],
                        _Step.signUp => [
                          TextButton(onPressed: busy ? null : () => go(_Step.signIn), child: Text(strings.hasAccount)),
                        ],
                        _Step.verify || _Step.reset => [
                          TextButton(
                            onPressed: busy ? null : () => submit(resend: true),
                            child: _actionLabel(_Request.resend, strings.resendCode, progress: strings.sendingCode),
                          ),
                          TextButton(
                            onPressed: busy ? null : () => go(step == _Step.verify ? _Step.signUp : _Step.forgot),
                            child: Text(strings.back, style: TextStyle(color: mutedText)),
                          ),
                        ],
                        _Step.forgot => [TextButton(onPressed: busy ? null : () => go(_Step.signIn), child: Text(strings.backSignIn))],
                      },
                      Text.rich(
                        TextSpan(
                          style: const TextStyle(fontSize: 12, color: mutedText),
                          children: [_link(strings.privacyPolicy, '/privacy'), const TextSpan(text: '  ·  '), _link(strings.terms, '/terms')],
                        ),
                        textAlign: TextAlign.center,
                      ),
                      const LanguagePicker(compact: true),
                      if (state.canChangeServer && (step == _Step.signIn || step == _Step.signUp))
                        TextButton.icon(
                          onPressed: busy ? null : editServer,
                          icon: const Icon(Icons.dns_outlined, size: 16),
                          label: Text(
                            state.server.isEmpty
                                ? strings.noServer
                                : '${strings.server}: ${Uri.tryParse(state.server)?.host ?? state.server}',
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
