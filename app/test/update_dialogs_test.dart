import 'dart:async';

import 'package:destinova/android_update.dart';
import 'package:destinova/main.dart' show UpdateScreen;
import 'package:destinova/ui/theme.dart';
import 'package:destinova/ui/update_check.dart';
import 'package:destinova/updater.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

final _update = AvailableUpdate('0.2.0', Uri.parse('https://example.com/downloads/installer'), 'ab' * 32);

Future<void> _open(WidgetTester tester, void Function(BuildContext) open, {double scale = 1}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: buildTheme(),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(onPressed: () => open(context), child: const Text('Open')),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open'));
  await tester.pumpAndSettle();
}

Future<void> _windows(WidgetTester tester, UpdateCheckDialog child) =>
    _open(tester, (context) => showDialog<void>(context: context, builder: (_) => child));

void main() {
  final windows = TargetPlatformVariant.only(TargetPlatform.windows);
  final android = TargetPlatformVariant.only(TargetPlatform.android);

  testWidgets('a failed manual check offers a retry without claiming the app is current', (tester) async {
    var attempts = 0;
    await _windows(
      tester,
      UpdateCheckDialog(
        check: () async {
          if (attempts++ == 0) throw Exception('Offline');
          return null;
        },
        leaveVoice: () async {},
      ),
    );
    expect(find.textContaining('newest version'), findsNothing);
    expect(find.textContaining('Couldn’t check'), findsOneWidget);
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(attempts, 2);
    expect(find.textContaining('newest version'), findsOneWidget);
  }, variant: windows);

  for (final escape in [false, true]) {
    testWidgets('dismissing a Windows download with ${escape ? 'Escape' : 'Later'} never ends a call', (tester) async {
      final result = Completer<String>();
      final actions = <String>[];
      await _windows(
        tester,
        UpdateCheckDialog(
          check: () async => _update,
          download: (_, progress) {
            progress(0.5);
            return result.future;
          },
          leaveVoice: () async => actions.add('leave'),
          install: (_) async => actions.add('install'),
        ),
      );
      await tester.tap(find.text('Install'));
      await tester.pump();
      expect(find.textContaining('Downloading'), findsOneWidget);
      if (escape) {
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
      } else {
        await tester.tap(find.text('Later'));
        // Finish during the exit animation, while the dialog is still mounted.
      }
      result.complete('/installer');
      await tester.pumpAndSettle();
      expect(actions, isEmpty);
      expect(find.byType(UpdateCheckDialog), findsNothing);
    }, variant: windows);
  }

  testWidgets('a download failure preserves voice and an explicit retry launches only once', (tester) async {
    var attempts = 0;
    final actions = <String>[];
    await _windows(
      tester,
      UpdateCheckDialog(
        check: () async => _update,
        download: (_, _) async => ++attempts == 1 ? null : '/verified',
        leaveVoice: () async => actions.add('leave'),
        install: (path) async => actions.add(path),
      ),
    );
    await tester.tap(find.text('Install'));
    await tester.pumpAndSettle();
    expect(actions, isEmpty);
    await tester.tap(find.text('Try again'));
    await tester.pump();
    expect(actions, ['leave', '/verified']);
    expect(attempts, 2);
  }, variant: windows);

  testWidgets('a stalled Windows startup can be skipped without a late installer closing the app', (tester) async {
    final result = Completer<String>();
    final actions = <String>[];
    await tester.pumpWidget(
      UpdateScreen(
        update: _update,
        downloadPage: Uri.parse('https://example.com/download'),
        download: (_, _) => result.future,
        install: (_) async => actions.add('install'),
        onFailed: () async => actions.add('open'),
      ),
    );
    await tester.pump(const Duration(seconds: 16));
    await tester.tap(find.text('Use this version for now'));
    result.complete('/verified');
    await tester.pump();
    expect(actions, ['open']);
  }, variant: windows);

  const channel = MethodChannel('destinova/updates');
  testWidgets('Android defers the old app prompt when launched from a message or call', (tester) async {
    var checks = 0;
    var prompts = 0;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'oldAppInstalled');
      checks++;
      return true;
    });
    final launch = Completer<bool>();
    Future<void> check(Future<bool> opened) => checkForAndroidUpdate(
      'https://example.test',
      (_, _) => fail('Migration runs before installation'),
      onOldApp: () => prompts++,
      openedFromNotification: () => opened,
    );
    final starting = check(launch.future);
    await tester.pump();
    expect(prompts, 0);
    launch.complete(true);
    await starting;
    expect(prompts, 0);
    await check(Future.value(false));
    expect(prompts, 1);
    expect(checks, 2);
  }, variant: android);

  testWidgets('old app removal works at large font sizes and handles missing Android settings', (tester) async {
    tester.view.physicalSize = const Size(320, 480);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final calls = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      throw PlatformException(code: 'missing');
    });
    await _open(tester, showRemoveOldApp, scale: 1.5);
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Later'));
    await tester.pumpAndSettle();
    expect(calls, isEmpty);
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove'));
    await tester.pumpAndSettle();
    expect(calls, ['openOldApp']);
    expect(find.text('Couldn’t open app info'), findsOneWidget);
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(find.text('Open'), findsOneWidget);
  }, variant: android);

  testWidgets('Android asks for permission only on Install and respects Later and Cancel', (tester) async {
    tester.view.physicalSize = const Size(320, 500);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final calls = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      return false;
    });
    await _open(
      tester,
      (context) => showAndroidUpdate(context, _update, '/apk', install: (path) async => calls.add(path)),
      scale: 1.4,
    );
    await tester.tap(find.text('Later'));
    await tester.pumpAndSettle();
    expect(calls, isEmpty);
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Install'));
    await tester.pumpAndSettle();
    expect(find.text('Allow updates'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(calls, ['canInstall']);
  }, variant: android);

  testWidgets('the Android settings round trip installs only after permission was granted', (tester) async {
    var granted = false;
    var installed = false;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'canInstall') return granted;
      expect(call.method, 'openInstallSettings');
      return null;
    });
    await _open(
      tester,
      (context) => showAndroidUpdate(context, _update, '/apk', install: (_) async => installed = true),
    );
    await tester.tap(find.text('Install'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open settings'));
    await tester.pumpAndSettle();
    expect(installed, isFalse);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    granted = true;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(installed, isTrue);
  }, variant: android);

  testWidgets('Android reports a missing installer and returns to the app', (tester) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (_) async => true);
    await _open(
      tester,
      (context) =>
          showAndroidUpdate(context, _update, '/apk', install: (_) async => throw PlatformException(code: 'missing')),
    );
    await tester.tap(find.text('Install'));
    await tester.pumpAndSettle();
    expect(find.text('Couldn’t open the installer'), findsOneWidget);
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(find.text('Open'), findsOneWidget);
  }, variant: android);
}
