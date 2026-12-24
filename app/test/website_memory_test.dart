import 'dart:ui' as ui;

import 'package:destinova/memory_trim.dart';
import 'package:destinova/pictures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

void main() {
  testWidgets('a website tab out of view for a while lets go of pictures without drawing a frame', (tester) async {
    final cache = PaintingBinding.instance.imageCache..clear();
    final limit = cache.maximumSizeBytes, freed = ui.Image.onDispose;
    final trim = MemoryTrim.startWebsite();
    addTearDown(() {
      tester.binding.removeObserver(trim);
      ui.Image.onDispose = freed;
      cache.maximumSizeBytes = limit;
      Pictures.instance.forget();
    });
    cache.maximumSizeBytes = 40 << 20;
    Pictures.instance.put('chat', Uint8List(1 << 20));
    final kept = Pictures.instance.keptBytes, asked = MemoryTrim.trimRequests.value;
    final photo = img.encodePng(img.Image(width: 512, height: 512));
    late BuildContext context;
    await tester.pumpWidget(Builder(
      builder: (c) {
        context = c;
        return const SizedBox();
      },
    ));
    Future<void> load(MemoryImage picture) => tester.runAsync(() => precacheImage(picture, context));
    // The last is on screen.
    final pictures = [for (var i = 0; i < 24; i++) MemoryImage(Uint8List.fromList(photo))];
    for (final picture in pictures) {
      await load(picture);
    }
    await tester.pumpWidget(Image(image: pictures.last));
    expect(cache.currentSizeBytes, 24 << 20);

    var gone = 0;
    ui.Image.onDispose = (_) => gone++;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    await tester.binding.delayed(const Duration(seconds: 19));
    expect((cache.currentSizeBytes, gone), (24 << 20, 0));
    await tester.binding.delayed(const Duration(seconds: 1));
    expect(cache.currentSizeBytes, 8 << 20);
    expect(gone, greaterThanOrEqualTo(16));
    expect(cache.statusForKey(pictures.last).keepAlive, isTrue);
    // Nothing that would have to come from the server again, and nothing else that saving memory changes.
    expect(Pictures.instance.keptBytes, kept);
    expect(MemoryTrim.trimRequests.value, asked);
    expect(MemoryTrim.constrained, isFalse);
    expect(MemoryTrim.hiddenPreviews, 0);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    expect(cache.maximumSizeBytes, 40 << 20);
    expect(MemoryTrim.hiddenPreviews, 16 << 20);
    // A look at another tab lets nothing go.
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    await tester.binding.delayed(const Duration(seconds: 15));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.binding.delayed(const Duration(seconds: 15));
    expect(cache.maximumSizeBytes, 40 << 20);
  });

  testWidgets('what the drawing keeps goes with a tab out of view for a while, and is only limited then', (tester) async {
    final limits = <Object?>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.skia, (call) async {
      limits.add(call.arguments);
      return null;
    });
    final pictures = PaintingBinding.instance.imageCache.maximumSizeBytes;
    final trim = MemoryTrim.startWebsite();
    addTearDown(() {
      messenger.setMockMethodCallHandler(SystemChannels.skia, null);
      tester.binding.removeObserver(trim);
      PaintingBinding.instance.imageCache.maximumSizeBytes = pictures;
    });
    // When it drew, how much it was allowed to keep.
    final drawn = <Object?>[];
    await tester.pumpWidget(const SizedBox());
    tester.binding.addPersistentFrameCallback((_) => drawn.add(limits.lastOrNull));

    // A window beside a game, then a look at another tab.
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.binding.delayed(const Duration(seconds: 60));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    await tester.binding.delayed(const Duration(seconds: 19));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.binding.delayed(const Duration(seconds: 60));
    expect(limits, isEmpty);

    drawn.clear();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    await tester.binding.delayed(const Duration(seconds: 20));
    expect(limits, [0]);
    expect(drawn, [0], reason: 'it goes with a frame drawn after that');
    await tester.binding.delayed(const Duration(minutes: 5));
    expect(limits, [0]);
    drawn.clear();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    expect(limits, [0, 256 << 20]);
    await tester.pump();
    expect(drawn, everyElement(256 << 20), reason: 'nothing on screen is drawn without room to keep it');
  });
}
