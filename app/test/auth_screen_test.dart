import 'dart:async';

import 'package:destinova/api.dart';
import 'package:destinova/main.dart';
import 'package:destinova/state.dart';
import 'package:destinova/ui/auth_screen.dart';
import 'package:destinova/ui/dialogs.dart';
import 'package:destinova/ui/theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _Api extends Api {
  _Api() : super('https://example.com');
  final requests = <String>[];
  Completer<void>? sending;

  @override
  Future<bool> guestsAllowed() async => allowGuests;
  bool allowGuests = false;

  @override
  Future<void> forgotPassword(String email) async {
    requests.add(email);
    await sending?.future;
  }
}

class _State extends Fake implements AppState {
  @override
  final _Api api = _Api();
  @override
  bool get canChangeServer => api.baseUrl == 'https://destinovacall.com';
  @override
  String get server => api.baseUrl;
  @override
  String? signInNote;
  final names = <String>[];
  final verified = <(String, String, String)>[];
  Completer<bool>? signingUp;
  final guestJoin = Completer<void>();

  @override
  Future<void> joinAsGuest(String username) => guestJoin.future;

  @override
  Future<bool> signUp(String email, String username, String password) async {
    names.add(username);
    return await signingUp?.future ?? true;
  }

  @override
  Future<void> verifySignUp(String email, String code, String password) async {
    verified.add((email, code, password));
  }

  final signs = <(String, String, String?)>[];
  ApiException? failure;
  bool requireFactor = false;

  @override
  Future<void> signIn(String login, String password, {String? factor}) async {
    signs.add((login, password, factor));
    if (failure case final problem?) throw problem;
    if (requireFactor && factor == null) throw ApiException(428, 'Enter your authenticator code.');
  }

  @override
  Future<void> resetPassword(String email, String code, String password, {String? factor}) async {
    verified.add((email, code, password));
  }
}

Future<_State> _show(
  WidgetTester tester, {
  Size size = const Size(1024, 850),
  double scale = 1,
  bool allowGuests = false,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final state = _State();
  state.api.allowGuests = allowGuests;
  await tester.pumpWidget(
    AppScope(
      state: state,
      child: MaterialApp(
        theme: buildTheme(),
        home: MediaQuery(
          data: MediaQueryData(size: size, textScaler: TextScaler.linear(scale)),
          child: const AuthScreen(),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return state;
}

Future<void> _tap(WidgetTester tester, String label) async {
  final target = find.text(label);
  await tester.ensureVisible(target);
  await tester.tap(target);
  await tester.pump();
}

Finder _field(String label) => find.byWidgetPredicate((w) => w is TextField && w.decoration?.labelText == label);

void main() {
  testWidgets('a native connection problem offers the browser, a credential refusal does not', (tester) async {
    final state = await _show(tester, size: const Size(320, 620));
    state.api.baseUrl = 'https://destinovacall.com';
    state.failure = ApiException.unreachable(ConnectionIssue.tls);
    await tester.enterText(_field('Email or name#number'), 'me@example.com');
    await tester.enterText(_field('Password'), 'secret password');
    await _tap(tester, 'Sign in');
    await tester.pumpAndSettle();
    expect(find.textContaining('secure connection'), findsOneWidget);
    expect(find.text('Open in browser'), findsOneWidget);
    state.failure = ApiException(401, 'Wrong email/username or password.');
    await _tap(tester, 'Sign in');
    await tester.pumpAndSettle();
    expect(find.text('Open in browser'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('only accounts with 2FA are asked for a second factor on sign-in', (tester) async {
    final state = await _show(tester, size: const Size(350, 600));
    await tester.enterText(_field('Email or name#number'), 'me@example.com');
    await tester.enterText(_field('Password'), ' secret password ');
    const credentials = ('me@example.com', ' secret password ', null);
    final second = _field('Authenticator or recovery code');
    await _tap(tester, 'Sign in');
    await tester.pumpAndSettle();
    expect(state.signs, [credentials]);
    expect(second, findsNothing);
    state.requireFactor = true;
    await _tap(tester, 'Sign in');
    await tester.pumpAndSettle();
    expect(second, findsOneWidget);
    expect(tester.widget<TextField>(second).focusNode!.hasFocus, isTrue);
    expect(tester.widget<TextField>(second).obscureText, isTrue);
    expect(tester.widget<TextField>(second).autofillHints, contains(AutofillHints.oneTimeCode));
    final reveal = find.byTooltip('Show code');
    await tester.ensureVisible(reveal);
    await tester.pumpAndSettle();
    await tester.tap(reveal);
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(second).obscureText, isFalse);
    expect(tester.widget<TextField>(_field('Password')).obscureText, isTrue);
    await _tap(tester, 'Sign in');
    expect(state.signs.length, 2);
    await tester.enterText(second, ' 003521 ');
    await _tap(tester, 'Sign in');
    await tester.pumpAndSettle();
    expect(state.signs, [credentials, credentials, ('me@example.com', ' secret password ', '003521')]);
    await _tap(tester, 'Forgot password?');
    await tester.pumpAndSettle();
    expect(second, findsNothing);
  });

  testWidgets('joining as a guest only shows progress on the requested action', (tester) async {
    final state = await _show(tester, size: const Size(360, 640), allowGuests: true);
    await _tap(tester, 'Join as guest (test site)');
    await tester.pumpAndSettle();
    await tester.enterText(_field('Name'), 'Alex');
    await tester.pump();
    await _tap(tester, 'Join');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(find.text('Sign in'), findsOneWidget);
    expect(
      find.descendant(of: find.byType(OutlinedButton), matching: find.byType(CircularProgressIndicator)),
      findsOneWidget,
    );
    expect(
      tester.widget<CircularProgressIndicator>(find.byType(CircularProgressIndicator)).semanticsLabel,
      'Joining as guest',
    );
    state.guestJoin.completeError(ApiException(503, 'Retry later'));
    await tester.pumpAndSettle();
    expect(find.text('Retry later'), findsOneWidget);
    expect(find.text('Join as guest (test site)'), findsOneWidget);
  }, variant: const TargetPlatformVariant({TargetPlatform.android, TargetPlatform.iOS}));
  testWidgets('a pending sign-up cannot be edited or replaced and incomplete codes are kept local', (tester) async {
    final state = await _show(tester);
    await _tap(tester, 'New here? Create an account');
    await tester.enterText(_field('Email'), 'ana@example.com');
    await tester.enterText(_field('Name'), 'Ana');
    await tester.enterText(_field('Password'), ' secret password ');
    await tester.tap(find.byType(Checkbox));
    await tester.pumpAndSettle();
    state.signingUp = Completer<bool>();
    await _tap(tester, 'Create account');
    await _tap(tester, 'Have an account? Sign in');
    expect(_field('Email'), findsOneWidget);
    final email = tester.widget<TextField>(_field('Email'));
    expect(email.enabled == false || email.readOnly, isTrue);
    state.signingUp!.complete(true);
    await tester.pumpAndSettle();
    expect(find.text('Check your email'), findsOneWidget);
    await tester.enterText(_field('6-digit code'), '123');
    await _tap(tester, 'Finish');
    expect(state.verified, isEmpty);
    await tester.enterText(_field('6-digit code'), '123 456');
    await _tap(tester, 'Finish');
    expect(state.verified, [('ana@example.com', '123456', ' secret password ')]);
    expect(state.names, ['Ana']);
  });

  testWidgets('resend stays on reset, preserves the new password and only clears an old code on success', (
    tester,
  ) async {
    final state = await _show(tester);
    await tester.enterText(_field('Email or name#number'), 'me@example.com');
    await _tap(tester, 'Forgot password?');
    await _tap(tester, 'Email me a code');
    await tester.pumpAndSettle();
    expect(find.textContaining('encrypted'), findsOneWidget);
    await tester.enterText(_field('6-digit code'), '001122');
    await tester.enterText(_field('New password'), ' my password ');
    state.api.sending = Completer<void>();
    await _tap(tester, 'Send a new code');
    expect(find.text('Choose a new password'), findsOneWidget);
    expect(find.text('Save and sign in'), findsOneWidget);
    expect(
      tester.widget<CircularProgressIndicator>(find.byType(CircularProgressIndicator)).semanticsLabel,
      'Sending a new code',
    );
    state.api.sending!.completeError(ApiException(0, 'Connection lost'));
    await tester.pumpAndSettle();
    expect(find.text('Connection lost'), findsOneWidget);
    expect(find.text('001122'), findsOneWidget);
    state.api.sending = null;
    await _tap(tester, 'Send a new code');
    await tester.pumpAndSettle();
    expect(find.text('001122'), findsNothing);
    expect(tester.widget<TextField>(_field('New password')).controller!.text, ' my password ');
    await tester.enterText(_field('6-digit code'), '003344');
    await tester.testTextInput.receiveAction(TextInputAction.next);
    await tester.pump();
    expect(state.verified, isEmpty);
    await _tap(tester, 'Save and sign in');
    expect(state.verified, [('me@example.com', '003344', ' my password ')]);
    expect(state.api.requests, List.filled(3, 'me@example.com'));
  });

  testWidgets('narrow sign-up works with larger text and warns before making an invalid request', (tester) async {
    final state = await _show(tester, size: const Size(320, 560), scale: 1.4);
    await _tap(tester, 'New here? Create an account');
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byType(Checkbox));
    await tester.tap(find.byType(Checkbox));
    await tester.pumpAndSettle();
    await _tap(tester, 'Create account');
    await tester.pumpAndSettle();
    expect(state.names, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('password prompts keep leading and trailing spaces and disable empty submissions', (tester) async {
    await _show(tester);
    final answer = askText(
      tester.element(find.byType(AuthScreen)),
      title: 'Unlock',
      label: 'Passphrase',
      action: 'Unlock now',
      obscure: true,
    );
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Unlock now')).onPressed, isNull);
    await tester.enterText(_field('Passphrase'), ' spaces matter ');
    await tester.pump();
    await _tap(tester, 'Unlock now');
    expect(await answer, ' spaces matter ');
    await tester.pumpAndSettle();
  });
}
