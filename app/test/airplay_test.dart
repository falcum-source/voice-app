import 'dart:io';

import 'package:destinova/airplay_io.dart';
import 'package:destinova/ui/airplay_section.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final root = Directory.systemTemp.createTempSync('receiver-test-');
  const channel = MethodChannel('plugins.flutter.io/path_provider');
  setUpAll(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      (_) async => root.path,
    );
  });
  tearDownAll(() => root.deleteSync(recursive: true));

  test('both codecs use a fresh window without PIN or password pairing', () {
    for (final hevc in [true, false]) {
      final args = receiverArguments(hevc: hevc);
      expect(args.contains('-h265'), hevc);
      expect(args, contains(hevc ? '3840x2160@60' : '1920x1080@60'));
      expect(args.where((arg) => arg.startsWith('-pin') || arg == '-pw' || arg == '-reg' || arg == '-fs'), isEmpty);
      expect(
        args,
        containsAllInOrder([
          '-rc',
          'destinova.uxplayrc',
          '-nc',
          'no',
          '-nofreeze',
          '-fps',
          '60',
          '-vs',
          'd3d11videosink',
        ]),
      );
    }
  });

  final archive = Platform.environment['AIRPLAY_TEST_ZIP'];
  if (archive != null) {
    test('verified UxPlay package extracts with executable and video plugin', () async {
      final destination = Directory('${root.path}/unpacked');
      await unpackReceiver(File(archive), destination);
      expect(receiverBinary(destination).existsSync(), isTrue);
      expect(File('${destination.path}/lib/gstreamer-1.0/libgstd3d11.dll').existsSync(), isTrue);
    });
  }

  test('a corrupt download never installs', () async {
    final file = File('${root.path}/bad.zip')..writeAsStringSync('bad');
    final destination = Directory('${root.path}/bad');
    await expectLater(unpackReceiver(file, destination), throwsFormatException);
    expect(destination.existsSync(), isFalse);
  });

  testWidgets('opening settings does not install AirPlay', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: AirPlaySection())));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await tester.pump();
    expect(find.text('Install AirPlay'), const bool.fromEnvironment('TEST_APP') ? findsNothing : findsOneWidget);
    expect(find.text('Start AirPlay'), findsNothing);
    expect(Directory('${root.path}/airplay').existsSync(), isFalse);
  });
}
