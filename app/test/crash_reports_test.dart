import 'dart:async';

import 'package:destinova/api.dart';
import 'package:destinova/crash_reports.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _ReportApi extends Api {
  _ReportApi() : super('https://test.invalid');
  final upload = Completer<void>();
  int attempts = 0;

  @override
  Future<void> sendCrashReports(Map<String, dynamic> body) {
    attempts++;
    return upload.future;
  }
}

void main() {
  testWidgets('Android saves a report offline and never claims a failed upload succeeded', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final api = _ReportApi();
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(const MethodChannel('destinova/crashes'), (call) async {
      expect(call.method, 'since');
      return {
        'device': 'Test phone',
        'os': 'Android 13',
        'reports': [
          {
            'at': DateTime.now().millisecondsSinceEpoch,
            'reason': 'ANR',
            'description': 'Input timed out',
            'trace': 'Synthetic stack\n' * 40,
          },
        ],
      };
    });
    final report = await CrashReports.check(prefs, api);
    expect(report, contains('Input timed out'));
    expect(prefs.getString(CrashReports.savedKey), report);
    expect(api.attempts, 1);
    api.upload.completeError(StateError('Offline'));
    await tester.pump();

    tester.view.physicalSize = const Size(360, 550);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(1.45)),
          child: child!,
        ),
        home: Scaffold(
          body: Builder(
            builder: (context) =>
                TextButton(onPressed: () => showCrashReport(context, report!), child: const Text('Open report')),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open report'));
    await tester.pumpAndSettle();
    expect(find.textContaining('was sent'), findsNothing);
    expect(find.textContaining('saved this report'), findsOneWidget);
    expect(find.text('Close').hitTestable(), findsOneWidget);
    expect(find.text('Copy report').hitTestable(), findsOneWidget);

    bool block = true;
    String? copied;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        if (block) throw PlatformException(code: 'restricted');
        copied = call.arguments['text'] as String;
      }
      return null;
    });
    await tester.tap(find.text('Copy report'));
    await tester.pumpAndSettle();
    expect(copied, isNull);
    expect(find.text('Copy report'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    block = false;
    await tester.tap(find.text('Copy report'));
    await tester.pumpAndSettle();
    expect(copied, report);
    expect(find.text('Copy report'), findsNothing);
    expect(api.attempts, 1);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('a crash report that could not be sent goes at the next start', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    var reports = <Map<String, Object>>[
      {'at': DateTime.now().millisecondsSinceEpoch, 'reason': 'CRASH', 'description': 'first'},
    ];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('destinova/crashes'),
      (call) async => {'device': 'Test phone', 'os': 'Android 13', 'reports': reports},
    );
    final api = _FlakyApi()..failure = ApiException.unreachable();
    expect(await CrashReports.check(prefs, api), contains('first'));
    await tester.pump();
    expect(api.sent, isEmpty);

    // The next start has nothing new, and a connection.
    reports = [];
    api.failure = null;
    expect(await CrashReports.check(prefs, api), isNull);
    await tester.pump();
    expect(api.sent, ['first']);
    await CrashReports.check(prefs, api);
    await tester.pump();
    expect(api.sent, ['first']); // once

    // One the server refuses isn't kept.
    reports = [
      {'at': DateTime.now().millisecondsSinceEpoch, 'reason': 'CRASH', 'description': 'second'},
    ];
    api.failure = ApiException(400, 'No');
    await CrashReports.check(prefs, api);
    await tester.pump();
    reports = [];
    api.failure = null;
    await CrashReports.check(prefs, api);
    await tester.pump();
    expect(api.sent, ['first']);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));
}

class _FlakyApi extends Api {
  _FlakyApi() : super('https://test.invalid');
  ApiException? failure;
  final sent = <String>[];

  @override
  Future<void> sendCrashReports(Map<String, dynamic> body) async {
    if (failure case final failure?) throw failure;
    sent.addAll([for (final r in body['reports'] as List) (r as Map)['description'] as String]);
  }
}
