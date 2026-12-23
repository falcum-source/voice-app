import 'dart:async';
import 'dart:ui' as ui;

import 'package:destinova/api.dart';
import 'package:destinova/main.dart';
import 'package:destinova/state.dart';
import 'package:destinova/ui/glass_window_io.dart';
import 'package:destinova/ui/settings_screen.dart';
import 'package:destinova/ui/theme.dart';
import 'package:destinova/ui/window_frame.dart';
import 'package:flutter/rendering.dart' show OffsetLayer, RenderRepaintBoundary;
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
    expect(glassEffect('custom', 22631, blur: .35), 'custom:35');
    expect(glassEffect('custom', 22631, blur: 2), 'custom:100');
    expect(glassEffect('custom', 19045, blur: .35), 'blur');
    expect(isMilkyGlass('custom'), isFalse);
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

  testWidgets('moving the blur slider changes the custom blur without resetting the glass', (tester) async {
    final sent = <(String, String)>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      sent.add((call.method, call.arguments as String));
      return 'ok';
    });
    await setSeeThrough(true, style: 'plain');
    await setCustomBlur(.8);
    expect(sent, [('set', 'plain')]); // another style has no blur to change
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
    // The custom blur's slider, where Windows has it.
    expect(find.text('Custom blur'), findsNothing);
    final build = windowsBuild;
    addTearDown(() => windowsBuild = build);
    windowsBuild = 22000;
    expect(defaultGlassStyle, 'clear');
    windowsBuild = 22631;
    expect(defaultGlassStyle, 'acrylic');
    look.setGlassLevel(1);
    await tester.pump();
    expect(find.text('Blur amount'), findsNothing);
    await tester.ensureVisible(find.text('Custom blur'));
    await tester.tap(find.text('Custom blur'));
    await tester.pump();
    expect(sent.last, 'custom:50');
    final slider = find.descendant(
      of: find.ancestor(of: find.text('Blur amount'), matching: find.byType(Column)).first,
      matching: find.byType(Slider),
    );
    await tester.ensureVisible(slider);
    await tester.pump();
    await tester.tapAt(tester.getTopRight(slider) + Offset(-26, tester.getSize(slider).height / 2));
    await tester.pump();
    expect(sent.last, 'custom:100');
    await tester.pump(const Duration(milliseconds: 300)); // saved once the slider has stopped
    expect(state.prefs.getDouble('appearance.glassBlur'), 1);
    look.setGlassBlur(.2);
    expect(sent.last, 'custom:20');
    look.setGlassDarkness(1);
    expect(look.seeThroughShade, closeTo(.9, .001));
    look.setSeeThroughWindow(false);
    expect(sent.last, 'off');
    expect(railColor.a, 1);
    state.settingsSync.stop();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 5));
  }, variant: windows);

  testWidgets('behind the see-through window only the tint is drawn, and the glows with frosted glass', (tester) async {
    final look = Appearance.instance;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (_) async => null);
    addTearDown(look.reset);
    look
      ..seeThrough = true
      ..setGlassDarkness(.65);
    await tester.pumpWidget(ListenableBuilder(
      listenable: look,
      // ignore: prefer_const_constructors, a new one each time, or it isn't built again
      builder: (_, _) => Directionality(textDirection: TextDirection.ltr, child: AppBackground(child: SizedBox())),
    ));
    final tint = find.byWidgetPredicate((w) => w is ColoredBox && w.color == Colors.black.withValues(alpha: look.seeThroughShade));
    final solid = find.byWidgetPredicate((w) => w is ColoredBox && w.color == const Color(0xFF07080A));
    final glows = find.byWidgetPredicate((w) =>
        w is DecoratedBox && w.decoration is BoxDecoration && (w.decoration as BoxDecoration).gradient is RadialGradient);
    Future<Set<int>> colours() async {
      final layer = tester.binding.renderViews.first.debugLayer! as OffsetLayer;
      final data = await tester.runAsync(() async {
        final image = await layer.toImage(Offset.zero & tester.view.physicalSize);
        final data = await image.toByteData();
        image.dispose();
        return data!;
      });
      return data!.buffer.asUint32List().toSet();
    }

    // No glows: they would be fully transparent, over the whole window, every frame.
    expect(tint, findsOneWidget);
    expect(glows, findsNothing);
    final alpha = (look.seeThroughShade * 255).round();
    expect(await colours(), {alpha << 24}); // (black: only its alpha isn't 0)

    // Turned on and off again in Settings.
    look.setFrosted(true);
    await tester.pump();
    expect(tint, findsOneWidget);
    expect(glows, findsNWidgets(3));
    expect((await colours()).length, greaterThan(10));
    look.setFrosted(false);
    await tester.pump();
    expect(tint, findsOneWidget);
    expect(glows, findsNothing);
    expect(await colours(), {alpha << 24});

    // Frosted glass in a window that isn't see-through.
    look
      ..seeThrough = false
      ..setFrosted(true);
    await tester.pump();
    expect(tint, findsNothing);
    expect(solid, findsOneWidget);
    expect(glows, findsNWidgets(3));
  }, variant: windows);
}
