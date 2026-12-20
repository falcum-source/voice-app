import 'dart:async';
import 'dart:ui' as ui;

import 'package:destinova/api.dart';
import 'package:destinova/main.dart';
import 'package:destinova/state.dart';
import 'package:destinova/ui/glass_window_io.dart';
import 'package:destinova/ui/settings_screen.dart';
import 'package:destinova/ui/theme.dart';
import 'package:destinova/ui/window_frame.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  final windows = TargetPlatformVariant.only(TargetPlatform.windows);
  const channel = MethodChannel('destinova/glass');

  test('Windows glass selection respects the available backdrops', () {
    expect(glassEffect('clear', 19045), 'blur');
    expect(glassEffect('clear', 22000), 'clear');
    expect(glassEffect('acrylic', 22000), 'clear');
    expect(glassEffect('wallpaper', 22000), 'wallpaper');
    expect(glassEffect('acrylic', 22631), 'acrylic');
    expect(glassEffect('plain', 22631), 'plain');
    expect(isMilkyGlass('acrylic'), isTrue);
    expect(isMilkyGlass('plain'), isFalse);
  });

  testWidgets('native glass status follows Windows policy and recovers without reopening Settings', (tester) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async => 'saver');
    await setSeeThrough(true);
    expect(seeThroughProblem.value, contains('energy saver'));
    Future<void> status(String value) => messenger.handlePlatformMessage(
      channel.name,
      channel.codec.encodeMethodCall(MethodCall('status', value)),
      null,
    );
    await status('disabled');
    expect(seeThroughProblem.value, contains('Transparency effects'));
    await status('contrast');
    expect(seeThroughProblem.value, contains('high contrast'));
    await status('fallback');
    expect(seeThroughProblem.value, contains('Using Clear'));
    await status('ok');
    expect(seeThroughProblem.value, isNull);
    await setSeeThrough(false);
    await status('failed');
    expect(seeThroughProblem.value, isNull);
  }, variant: windows);

  testWidgets('a failed apply retries once and a stale reply cannot undo a new choice', (tester) async {
    final sent = <String>[];
    final lateReply = Completer<String>();
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      sent.add(call.arguments as String);
      if (sent.length == 1) throw PlatformException(code: 'not_ready');
      if (sent.length == 3) return lateReply.future;
      return 'ok';
    });
    await setSeeThrough(true, style: 'plain');
    await tester.pump(const Duration(seconds: 1));
    expect(sent, ['plain', 'plain']);
    expect(seeThroughProblem.value, isNull);
    final first = reapplySeeThrough();
    await setSeeThrough(false);
    lateReply.complete('failed');
    await first;
    await tester.pump(const Duration(seconds: 1));
    await reapplySeeThrough();
    expect(sent, ['plain', 'plain', 'plain', 'off']);
    expect(seeThroughProblem.value, isNull);
  }, variant: windows);

  testWidgets('a persistent native failure never polls and can be retried manually', (tester) async {
    final calls = <String>[];
    var failing = true;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      return failing ? 'failed' : 'ok';
    });
    await setSeeThrough(true);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 5));
    expect(calls, ['set', 'set']);
    expect(seeThroughProblem.value, contains('Refresh glass'));
    failing = false;
    await reapplySeeThrough(reset: true);
    expect(calls, ['set', 'set', 'set']);
    expect(seeThroughProblem.value, isNull);
    await setSeeThrough(false);
  }, variant: windows);

  testWidgets('startup leaves the accent alone and delayed restores follow the latest switch', (tester) async {
    final manager = <String>[];
    final sent = <String>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(const MethodChannel('window_manager'), (call) async {
      manager.add(call.method);
      return false;
    });
    messenger.setMockMethodCallHandler(const MethodChannel('destinova/desktop'), (call) async => null);
    messenger.setMockMethodCallHandler(channel, (call) async {
      sent.add('${call.method} ${call.arguments}');
      return 'ok';
    });
    await setUpWindow();
    expect(manager, isNot(contains('setBackgroundColor')));
    await setSeeThrough(true, style: 'plain');
    await openMainWindow();
    await tester.pump(const Duration(milliseconds: 550));
    expect(sent, ['set plain', 'restore plain', 'restore plain']);
    await setSeeThrough(false);
    await tester.pump(const Duration(seconds: 2));
    expect(sent, ['set plain', 'restore plain', 'restore plain', 'set off']);
  }, variant: windows);

  testWidgets('Clear at 100% leaves the desktop visible through Appearance', (tester) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    for (final name in ['FlutterWebRTC.Method', 'FlutterWebRTC.Event', 'destinova/audioRoutes', 'destinova/desktop']) {
      messenger.setMockMethodCallHandler(
        MethodChannel(name),
        (call) async => call.method == 'getSources' ? <String, Object>{'sources': <Object>[]} : null,
      );
    }
    messenger.setMockMethodCallHandler(const MethodChannel('window_manager'), (call) async => false);
    final sent = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      sent.add(call.arguments as String);
      return 'ok';
    });
    SharedPreferences.setMockInitialValues({
      'appearance.seeThrough': true,
      'appearance.glassStyle': 'clear',
      'appearance.glassLevel': 1.0,
      'appearance.glassDarkness': 0.0,
    });
    final look = Appearance.instance;
    await look.load();
    final state = AppState(await SharedPreferences.getInstance(), Api('https://example.test'));
    tester.view.physicalSize = const Size(1464, 1264);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final key = GlobalKey();
    await tester.pumpWidget(RepaintBoundary(key: key, child: DestinovaApp(state)));
    tester
        .state<NavigatorState>(find.byType(Navigator).first)
        .push(MaterialPageRoute<void>(builder: (_) => const AppearanceSettings()));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    await tester.drag(find.byType(ListView).first, const Offset(0, -1800));
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('How see-through'), findsOneWidget);
    final boundary = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final result = await tester.runAsync(() async {
      final image = await boundary.toImage();
      final pixels = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      image.dispose();
      return pixels!;
    });
    int alpha(int x, int y) => result!.getUint8((1464 * y + x) * 4 + 3);
    // Sample the empty page margin and the title bar, well away from text and buttons.
    expect(alpha(200, 600), inInclusiveRange(16, 20));
    expect(alpha(700, 20), inInclusiveRange(16, 20));
    expect(look.seeThroughShade, closeTo(0, .001));
    await tester.ensureVisible(find.text('No blur'));
    await tester.tap(find.text('No blur'));
    await tester.pump();
    expect(sent.last, 'plain');
    expect(state.prefs.getString('appearance.glassStyle'), 'plain');
    final before = sent.length;
    await tester.ensureVisible(find.text('Refresh glass'));
    await tester.tap(find.text('Refresh glass'));
    await tester.pump();
    expect(sent.length, before + 1);
    expect(sent.last, 'plain');
    look.setGlassDarkness(1);
    expect(look.seeThroughShade, closeTo(.9, .001));
    look.setSeeThroughWindow(false);
    expect(sent.last, 'off');
    expect(railColor.a, 1);
    state.settingsSync.stop();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 5));
  }, variant: windows);
}
