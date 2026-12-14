import 'package:destinova/api.dart';
import 'package:destinova/chat.dart';
import 'package:destinova/live.dart';
import 'package:destinova/main.dart';
import 'package:destinova/state.dart';
import 'package:destinova/ui/auth_screen.dart';
import 'package:destinova/ui/chat_view.dart';
import 'package:destinova/ui/motion.dart';
import 'package:destinova/ui/theme.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Offline extends LiveWatch {
  _Offline(super.api);

  @override
  void follow(String key, Future<String?> Function() refresh) {}
}

class _SignedOut extends Fake implements AppState {
  @override
  String get server => '';

  @override
  String? get signInNote => null;

  @override
  bool get canChangeServer => false;
}

void main() {
  testWidgets('changing sign-in steps keeps one form and the entered address', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      AppScope(
        state: _SignedOut(),
        child: MaterialApp(theme: buildTheme(), home: const AuthScreen()),
      ),
    );
    await tester.enterText(find.byType(TextField).first, 'example@domain.test');
    await tester.tap(find.text('Forgot password?'));
    await tester.pump();
    expect(find.byType(TextField), findsOneWidget);
    expect(find.text('Welcome back'), findsNothing);
    await tester.pumpAndSettle();
    expect(find.text('example@domain.test'), findsOneWidget);
    await tester.tap(find.text('Back to sign in'));
    await tester.pumpAndSettle();
    expect(find.text('Welcome back'), findsOneWidget);
    expect(find.text('example@domain.test'), findsOneWidget);
  });

  testWidgets('a pane eases into place once and releases the previous content immediately', (tester) async {
    Widget pane(String name, {bool reduced = false}) => MediaQuery(
      data: MediaQueryData(disableAnimations: reduced),
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
          child: MotionIn(change: name, onMount: false, child: Text(name)),
        ),
      ),
    );
    await tester.pumpWidget(pane('first'));
    final rest = tester.getCenter(find.text('first')).dy;
    await tester.pumpWidget(pane('next'));
    expect(find.text('first'), findsNothing);
    final start = tester.getCenter(find.text('next')).dy;
    expect(start, greaterThan(rest));
    await tester.pump(const Duration(milliseconds: 105));
    final halfway = tester.getCenter(find.text('next')).dy;
    expect(halfway, inExclusiveRange(rest, (rest + start) / 2));
    await tester.pumpWidget(pane('next'));
    expect(tester.getCenter(find.text('next')).dy, halfway);
    await tester.pumpAndSettle();
    expect(tester.getCenter(find.text('next')).dy, rest);
    await tester.pumpWidget(pane('third'));
    await tester.pump(const Duration(milliseconds: 40));
    await tester.pumpWidget(pane('third', reduced: true));
    expect(tester.getCenter(find.text('third')).dy, rest);
    await tester.pumpWidget(pane('fourth', reduced: true));
    expect(tester.getCenter(find.text('fourth')).dy, rest);
  });

  testWidgets('rapid icon and size changes settle and respect reduced motion', (tester) async {
    Widget control(bool active, {bool reduced = false}) => MediaQuery(
      data: MediaQueryData(disableAnimations: reduced),
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
          child: MotionSize(
            child: SizedBox(height: active ? 80 : 40, child: MotionIcon(active ? Icons.mic : Icons.mic_off)),
          ),
        ),
      ),
    );
    await tester.pumpWidget(control(false));
    await tester.pumpWidget(control(true));
    await tester.pump(const Duration(milliseconds: 60));
    expect(tester.getSize(find.byType(MotionSize)).height, inExclusiveRange(40, 80));
    await tester.pumpWidget(control(false));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.mic_off), findsOneWidget);
    expect(find.byIcon(Icons.mic), findsNothing);
    await tester.pumpWidget(control(true, reduced: true));
    await tester.pump(const Duration(milliseconds: 16));
    expect(tester.getSize(find.byType(MotionSize)).height, 80);
    expect(find.byIcon(Icons.mic_off), findsNothing);
    expect(find.byIcon(Icons.mic), findsOneWidget);
  });

  testWidgets('live chat eases in a new message once and keeps the composer focused', (tester) async {
    for (final name in ['FlutterWebRTC.Method', 'FlutterWebRTC.Event', 'destinova/audioRoutes', 'destinova/desktop']) {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        MethodChannel(name),
        (call) async => call.method == 'getSources' ? <String, Object>{'sources': <Object>[]} : null,
      );
    }
    SharedPreferences.setMockInitialValues({});
    final api = Api('http://localhost:1');
    final state = AppState(await SharedPreferences.getInstance(), api)..user = User('me', 'me#0001');
    ChatMessage message(int seq) => ChatMessage(
      id: 'm$seq',
      seq: seq,
      userId: 'other',
      username: 'other#0002',
      mine: false,
      text: 'Line $seq',
      at: DateTime(2026, 1, 1, 12, 0, seq),
    );
    final chat = ChannelChat(api, 'general', channelName: 'general', myId: 'me', myName: 'me#0001', live: _Offline(api))
      ..loaded = true
      ..messages = [message(1)];
    addTearDown(chat.dispose);
    Widget view() => AppScope(
      state: state,
      child: MaterialApp(
        theme: buildTheme(),
        home: Scaffold(body: ChatView(state, chat)),
      ),
    );
    await tester.pumpWidget(view());
    await tester.tap(find.byType(TextField));
    await tester.pump(const Duration(milliseconds: 300));
    final focus = tester.widget<TextField>(find.byType(TextField)).focusNode!;
    expect(focus.hasFocus, isTrue);
    final panes = find.byType(MotionIn).evaluate().length;
    chat.messages = [...chat.messages, message(2)];
    await tester.pumpWidget(view());
    expect(find.byType(MotionIn), findsNWidgets(panes + 1));
    final row = find.text('Line 2', findRichText: true);
    final start = tester.getCenter(row).dy;
    await tester.pump(const Duration(milliseconds: 105));
    await tester.pumpWidget(view());
    final middle = tester.getCenter(row).dy;
    await tester.pump(const Duration(milliseconds: 200));
    final end = tester.getCenter(row).dy;
    expect(middle, inExclusiveRange(end, (start + end) / 2));
    chat.messages = [message(0), ...chat.messages];
    await tester.pumpWidget(view());
    expect(tester.getCenter(row).dy, end);
    expect(focus.hasFocus, isTrue);
    final input = tester.widget<TextField>(find.byType(TextField)).controller!;
    input.text = 'Test draft';
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 75));
    expect(find.text('Send'), findsOneWidget);
    input.clear();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('Send'), findsNothing);
    expect(focus.hasFocus, isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  });
}
