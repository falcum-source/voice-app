import 'dart:async';

import 'package:destinova/avatars.dart';
import 'package:destinova/desktop.dart';
import 'package:destinova/memory_trim.dart';
import 'package:destinova/pictures.dart';
import 'package:destinova/ui/chat_preview.dart';
import 'package:destinova/ui/custom_emoji.dart';
import 'package:destinova/ui/small_picture.dart';
import 'package:destinova/ui/window_active.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

void main() {
  final windows = TargetPlatformVariant.only(TargetPlatform.windows);

  testWidgets('large previews share a decode until their last listener leaves', (tester) async {
    await tester.pumpWidget(const SizedBox());
    final context = tester.element(find.byType(SizedBox));
    final gif = img.encodeGif(img.Image(width: 128, height: 512));
    final large = Uint8List(128 << 10)..setAll(0, img.encodePng(img.Image(width: 100, height: 100)));
    final thumbnail = smallPicture(context, large, 40);
    expect(thumbnail.width, (40 * MediaQuery.devicePixelRatioOf(context)).ceil());
    final cache = PaintingBinding.instance.imageCache;
    await tester.runAsync(() async {
      for (final provider in [
        thumbnail,
        smallPicture(context, gif, 30),
        previewProvider(large, 100, animated: false),
      ]) {
        const config = ImageConfiguration.empty;
        final key = await provider.obtainKey(config);
        final ready = Completer<void>();
        final first = provider.resolve(config);
        final second = provider.resolve(config);
        final a = ImageStreamListener((info, sync) {
          info.dispose();
          if (!ready.isCompleted) ready.complete();
        }, onError: ready.completeError);
        final b = ImageStreamListener((info, sync) => info.dispose());
        first.addListener(a);
        second.addListener(b);
        await ready.future.timeout(const Duration(seconds: 5));
        expect(first.completer, same(second.completer));
        first.removeListener(a);
        expect(cache.statusForKey(key).live, isTrue);
        second.removeListener(b);
        expect(cache.statusForKey(key).untracked, isTrue);
      }
      final animated = img.Image(width: 256, height: 1024)
        ..addFrame(img.Image(width: 256, height: 1024)..setPixelRgb(4, 4, 0, 180, 255));
      final tall = img.encodeGif(animated);
      expect(pictureSizeOf(await stillOf(tall)), (128, 512));
      expect(pictureSizeOf(tall), (256, 1024));
    });
    await tester.pump();
  }, variant: windows);

  testWidgets('a failed or cancelled preview does not block the rest of the grid or stop GIF playback', (tester) async {
    final png = img.encodePng(img.Image(width: 64, height: 64));
    final animation = img.Image(width: 16, height: 16)..frameDuration = 40;
    animation.addFrame(img.Image(width: 16, height: 16)
      ..frameDuration = 40
      ..setPixelRgb(4, 4, 0, 180, 255));
    final images = [
      for (int i = 0; i < 4; i++) Uint8List(70 << 10),
      for (int i = 0; i < 6; i++) Uint8List(70 << 10)..setAll(0, png),
      img.encodeGif(animation),
    ];
    final frames = List.filled(images.length, 0);
    final failed = <int>{};
    final remove = <VoidCallback>[];
    final cache = PaintingBinding.instance.imageCache;
    await tester.runAsync(() async {
      for (int i = 0; i < images.length; i++) {
        final stream = previewProvider(images[i], 32, animated: i == images.length - 1).resolve(ImageConfiguration.empty);
        final listener = ImageStreamListener((info, _) {
          info.dispose();
          frames[i]++;
        }, onError: (_, _) => failed.add(i));
        stream.addListener(listener);
        remove.add(() => stream.removeListener(listener));
      }
      remove[4]();
      cache.clear();
    });
    for (var i = 0; i < 100 && (frames.last < 2 || frames[9] == 0); ++i) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 15)));
      await tester.pump(const Duration(milliseconds: 60));
    }
    for (var i = 0; i < remove.length; i++) {
      if (i != 4) remove[i]();
    }
    await tester.pump(const Duration(milliseconds: 200));
    expect(failed, {0, 1, 2, 3});
    expect(frames.sublist(4, 10), [0, 1, 1, 1, 1, 1]);
    expect(frames.last, greaterThanOrEqualTo(2));
    expect(cache.pendingImageCount, 0);
    expect(cache.liveImageCount, 0);
  }, variant: windows);

  testWidgets(
    'Windows trims only after sustained hiding and restores media budgets',
    (tester) async {
      final cache = PaintingBinding.instance.imageCache;
      final old = cache.maximumSizeBytes;
      final oldCount = cache.maximumSize;
      final pictures = Pictures.instance;
      final before = MemoryTrim.trimRequests.value;
      watchWindowActive();
      MemoryTrim.start();
      addTearDown(() {
        Desktop.covered.value = false;
        pictures.forget();
        iconPictures.clear();
        cache.maximumSize = oldCount;
        cache.maximumSizeBytes = old;
      });
      expect(cache.maximumSizeBytes, 24 << 20);
      expect(cache.maximumSize, 256);
      final file = Uint8List(1 << 20);
      for (var i = 0; i < 30; i++) {
        pictures.put('photo$i', file);
        await iconPictures.load('emoji:$i', () async => file);
      }
      expect(pictures.keptBytes, 20 << 20);
      expect(iconPictures.keptBytes, 12 << 20);
      final pending = Completer<Uint8List?>();
      final last = iconPictures.load('role:1', () => pending.future);
      final lifecycle = tester.binding.handleAppLifecycleStateChanged;
      lifecycle(AppLifecycleState.inactive);
      await tester.pump(const Duration(seconds: 21));
      expect(MemoryTrim.trimRequests.value, before);
      Desktop.covered.value = true;
      await tester.pump(const Duration(seconds: 19));
      Desktop.covered.value = false;
      await tester.pump(const Duration(seconds: 2));
      expect(MemoryTrim.trimRequests.value, before);
      Desktop.covered.value = true;
      await tester.pump(const Duration(seconds: 20));
      expect(MemoryTrim.trimRequests.value, before + 1);
      expect(cache.maximumSizeBytes, 8 << 20);
      expect(cache.maximumSize, 80);
      expect(iconPictures.keptBytes, 4 << 20);
      pending.complete(file);
      await last;
      expect(iconPictures.keptBytes, 4 << 20);
      expect(await iconPictures.load('emoji:29', () async => null), same(file));
      expect(await iconPictures.load('emoji:0', () async => null), isNull);
      expect(pictures.keptBytes, 4 << 20);
      expect(pictures.has('photo29'), isTrue);
      lifecycle(AppLifecycleState.hidden);
      Desktop.covered.value = false;
      await tester.pump(const Duration(seconds: 21));
      expect(MemoryTrim.trimRequests.value, before + 1);
      expect(MemoryTrim.constrained, isTrue);
      lifecycle(AppLifecycleState.inactive);
      lifecycle(AppLifecycleState.resumed);
      expect(cache.maximumSizeBytes, 24 << 20);
      expect(cache.maximumSize, 256);
      expect(MemoryTrim.constrained, isFalse);
      await iconPictures.load('server:x', () async => file);
      expect(iconPictures.keptBytes, 5 << 20);
      pictures.put('new', file);
      expect(pictures.keptBytes, 5 << 20);
      lifecycle(AppLifecycleState.inactive);
      lifecycle(AppLifecycleState.hidden);
      await tester.pump(const Duration(seconds: 20));
      expect(MemoryTrim.trimRequests.value, before + 2);
      lifecycle(AppLifecycleState.inactive);
      lifecycle(AppLifecycleState.resumed);
      expect(cache.maximumSizeBytes, 24 << 20);
    },
    variant: windows,
  );
}
