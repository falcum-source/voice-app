import 'dart:typed_data';

import 'package:destinova/ui/video_view.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:video_player/video_player.dart';

class _Controller extends VideoPlayerController {
  _Controller() : super.networkUrl(Uri.parse('https://example.test/video')) {
    value = const VideoPlayerValue(
      duration: Duration(seconds: 100),
      size: Size(1280, 720),
      isInitialized: true,
      isPlaying: true,
    );
  }
  final seeks = <Duration>[];
  @override
  Future<void> seekTo(Duration position) async {
    seeks.add(position);
    value = value.copyWith(position: position);
  }

  @override
  Future<void> play() async => value = value.copyWith(isPlaying: true);
  @override
  Future<void> pause() async => value = value.copyWith(isPlaying: false);
}

void main() {
  test('movie metadata after a large media box ignores false track headers inside the video', () {
    final bytes = Uint8List(8192 + 120);
    final data = ByteData.sublistView(bytes);
    void box(int at, int length, String type) {
      data.setUint32(at, length);
      bytes.setRange(at + 4, at + 8, type.codeUnits);
    }

    void track(int at, int width, int height) {
      box(at, 92, 'tkhd');
      data.setInt32(at + 52, 1);
      data.setUint32(at + 84, width << 16);
      data.setUint32(at + 88, height << 16);
    }

    box(0, 16, 'ftyp');
    box(16, 8192 - 16, 'mdat');
    track(100, 33, 44);
    box(8192, 120, 'moov');
    track(8200, 1920, 1080);
    expect(videoSizeOf(bytes), (1080, 1920));
    expect(videoSizeOf(bytes.sublist(0, 8230)), isNull);
    expect(videoSizeOf(Uint8List(3)), isNull);
  });

  Widget view(_Controller player, double width) => MaterialApp(
    home: Material(
      child: Center(
        child: SizedBox(
          width: width,
          height: 190,
          child: ChatVideoPlayer(player, onFullScreen: () {}),
        ),
      ),
    ),
  );

  testWidgets(
    'a drag commits one seek and position ticks leave the video surface in place',
    (tester) async {
      final player = _Controller();
      addTearDown(player.dispose);
      await tester.pumpWidget(view(player, 400));
      final surface = tester.widget<VideoPlayer>(find.byType(VideoPlayer));
      player.value = player.value.copyWith(
        position: const Duration(milliseconds: 100),
      );
      await tester.pump();
      expect(
        tester.widget<VideoPlayer>(find.byType(VideoPlayer)),
        same(surface),
      );
      final scrubber = find.byKey(const ValueKey('video-position'));
      final bar = tester.getRect(scrubber);
      final drag = await tester.startGesture(
        bar.centerLeft + const Offset(4, 0),
      );
      for (final p in [.25, .5, .75]) {
        await drag.moveTo(bar.centerLeft + Offset(bar.width * p, 0));
        await tester.pump();
      }
      expect(player.seeks, isEmpty);
      await tester.pump(const Duration(seconds: 3));
      expect(scrubber, findsOneWidget);
      await drag.up();
      await tester.pump();
      expect(player.seeks, hasLength(1));
      expect(player.seeks.first.inMilliseconds, closeTo(75000, 10));
      await tester.tapAt(bar.center);
      await tester.pump();
      expect(player.seeks.last.inMilliseconds, closeTo(50000, 10));
      player.value = player.value.copyWith(isBuffering: true);
      await tester.pump();
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('Android keeps the screen on only during playback', (tester) async {
    const channel = MethodChannel('destinova/video');
    final events = <Object?>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      events.add(call.arguments);
      return null;
    });
    final player = _Controller();
    addTearDown(player.dispose);
    await tester.pumpWidget(view(player, 400));
    expect(tester.getSize(find.byTooltip('Pause')).width, greaterThanOrEqualTo(48));
    expect(find.byType(Slider), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    await tester.tapAt(tester.getCenter(find.byType(ChatVideoPlayer)));
    await tester.pump();
    expect(player.value.isPlaying, isTrue);
    await player.pause();
    await player.play();
    await tester.pumpWidget(const SizedBox.shrink());
    expect(events, [true, false, true, false]);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('compact controls fit album tiles and phones', (tester) async {
    final player = _Controller();
    addTearDown(player.dispose);
    for (final width in [
      72.0,
      98.0,
      120.0,
      140.0,
      180.0,
      215.0,
      280.0,
      400.0,
    ]) {
      await tester.pumpWidget(view(player, width));
      expect(tester.takeException(), isNull, reason: 'width $width');
      expect(find.byTooltip('Bigger'), findsOneWidget);
    }
    await tester.tap(find.byTooltip('Pause'));
    await tester.pump();
    expect(find.byTooltip('Play'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
