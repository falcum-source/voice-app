import 'dart:io';

import 'package:destinova/airplay_io.dart';
import 'package:destinova/airplay_stats.dart';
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
      expect(
        args,
        containsAllInOrder(['-vp', 'identity name=destvideo silent=false signal-handoffs=false ! h264parse']),
      );
      expect(args.contains('-h265'), hevc);
      expect(args, contains(hevc ? '2560x1440@60' : '1920x1080@60'));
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

  test('mirror controls tap parsed keyframes and stereo samples before playback gain', () {
    final args = receiverArguments(hevc: true, controls: true);
    expect(args[args.indexOf('-vp') + 1], contains('h264parse config-interval=-1 ! video/x-h264,stream-format=byte-stream,alignment=au ! identity name=desth264'));
    expect(args[args.indexOf('-as') + 1], contains('format=S16LE,channels=2,rate=48000,layout=interleaved ! identity name=destpcm ! volume name=destgain'));
    expect(receiverArguments(hevc: true), isNot(contains('-as')));
  });

  test('30 fps keeps the same resolution and codec choices', () {
    for (final hevc in [true, false]) {
      final original = receiverArguments(hevc: hevc);
      original[original.indexOf('-fps') + 1] = '30';
      expect(receiverArguments(hevc: hevc, limitFps: true), original);
    }
  });

  test('only encoded video caps contribute to AirPlay reports', () {
    final stats = AirPlayStats('up to 30 fps');
    stats.readEvent('creating caps event video/x-raw, width=(int)1920, height=(int)1080');
    expect(stats.summary, contains('unknown'));
    stats.readEvent('creating caps event video/x-h264, width=(int)1440, height=(int)1080, codec_data=(buffer)abc');
    expect(stats.summary, endsWith('H.264 1440x1080.'));
    stats.readEvent('creating caps event video/x-h265, height=(int)2048, width=(int)1536');
    expect(stats.summary, endsWith('H.265 1536x2048.'));
    expect(stats.summary, isNot(contains('codec_data')));
    stats.stopped = true;
    expect(stats.summary, startsWith('Stopped.'));
    expect(stats.summary, endsWith('H.265 1536x2048.'));
  });

  test('compressed video counts use receiver timestamps and only complete seconds', () {
    final stats = AirPlayStats('60 fps');
    void buffer(String time, int bytes, {String name = 'destvideo'}) {
      stats.readEvent(
        '$time 25392 0x7f362c000b70 TRACE identity gstidentity.c:726:'
        'gst_identity_update_last_message_for_buffer:<$name> chain   ******* ($name:sink) ($bytes bytes, dts: none)',
      );
    }

    buffer('0:00:59.600000000', 500000);
    buffer('0:01:00.000000000', 500000);
    buffer('0:01:00.100000000', 1000000, name: 'audio');
    expect(stats.bitrate, contains('unavailable'));
    buffer('0:01:00.600000000', 250000);
    expect(stats.bitrate, contains('8.000 last, 8.000 average, 8.000 peak'));
    buffer('0:01:01.600000000', 125000);
    stats.stopped = true;
    expect(stats.bitrate, contains('2.000 last, 5.000 average, 8.000 peak over 2 s'));
  });

  test('whole seconds with no frames count as zero between received video buffers', () {
    final stats = AirPlayStats('30 fps');
    stats.readEvent('0:00:00.000000000 TRACE chain   ******* (destvideo:sink) (250000 bytes, dts: none)');
    stats.readEvent('0:00:02.500000000 TRACE chain   ******* (destvideo:sink) (999999 bytes, dts: none)');
    expect(stats.bitrate, contains('0.000 last, 1.000 average, 2.000 peak over 2 s'));
  });

  test('resolution requests respect the hardware fallback', () {
    for (final height in [1080, 1440, 2160]) {
      final args = receiverArguments(hevc: true, height: height);
      expect(args, contains('${height * 16 ~/ 9}x$height@60'));
      expect(receiverArguments(hevc: false, height: height), contains('1920x1080@60'));
    }
  });

  test('Auto steps down on sustained low bitrate motion, never on a pause', () {
    int height(int fps, int bytes, int seconds) {
      final run = AirPlayStats('test');
      for (var second = 0; second <= seconds; second++) {
        for (var i = 0; i < fps; i++) {
          run.readEvent('0:00:0$second.100000000 TRACE chain  ******* (destvideo:sink) ($bytes bytes, dts: none)');
        }
      }
      return run.nextHeight;
    }

    expect(height(60, 20000, 4), 1440);
    expect(height(60, 20000, 5), 1080);
    expect(height(60, 45000, 5), 1440);
    expect(height(12, 1000, 5), 1440);
  });

  test('a 30 fps restart preserves the 60 fps run and separate measured rates', () {
    for (final limit in [60, 30]) {
      final run = AirPlayStats('up to $limit fps', pid: limit)..register();
      expect(AirPlayStats.active, same(run));
      for (var i = 0; i < limit - 1; i++) {
        run.readEvent('0:00:00.100000000 TRACE chain  ******* (destvideo:sink) (12500 bytes, dts: none)');
      }
      run.readEvent('0:00:01.100000000 TRACE chain  ******* (destvideo:sink) (100 bytes, dts: none)');
      run.sample('CPU', limit / 10);
      run.stopped = true;
      expect(AirPlayStats.active, isNull);
    }
    final report = StringBuffer();
    AirPlayStats.writeReport(report);
    expect(
      report.toString(),
      stringContainsInOrder([
        'up to 60 fps',
        '59.0 average',
        '5.900/59',
        'CPU 6.00',
        'up to 30 fps',
        '29.0 average',
        '2.900/29',
        'CPU 3.00',
      ]),
    );
  });

  test('history caps long gaps and older sessions', () {
    for (var i = 0; i < 9; i++) {
      final run = AirPlayStats('run $i')..register();
      run.readEvent('0:00:00.000000000 TRACE chain  ******* (destvideo:sink) (12500 bytes, dts: none)');
      run.readEvent('1:00:00.000000000 TRACE chain  ******* (destvideo:sink) (100 bytes, dts: none)');
      run.stopped = true;
    }
    final report = StringBuffer();
    AirPlayStats.writeReport(report);
    expect(report.toString(), isNot(contains('run 0')));
    expect('from +3540s'.allMatches(report.toString()).length, 8);
    expect('0/0'.allMatches(report.toString()).length, 480);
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
