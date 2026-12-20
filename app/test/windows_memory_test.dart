import 'dart:async';

import 'package:destinova/api.dart';
import 'package:destinova/avatars.dart';
import 'package:destinova/banners.dart';
import 'package:destinova/desktop.dart';
import 'package:destinova/graphics_cache.dart';
import 'package:destinova/media_budget.dart';
import 'package:destinova/memory_trim.dart';
import 'package:destinova/pictures.dart';
import 'package:destinova/ui/chat_preview.dart';
import 'package:destinova/ui/custom_emoji.dart';
import 'package:destinova/ui/link_card.dart';
import 'package:destinova/ui/screen_share.dart' show watchedVideo;
import 'package:destinova/ui/small_picture.dart';
import 'package:destinova/ui/window_active.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

class _MediaApi extends Api {
  _MediaApi() : super('https://media.example.test');
  final pending = Completer<Uint8List?>();
  final avatars = <Completer<(Uint8List?, String?)?>>[];
  final started = [Completer<void>(), Completer<void>()];
  @override
  Future<Uint8List?> linkImage(String path) async => path == 'pending' ? pending.future : Uint8List(250000);
  @override
  Future<(Uint8List?, String?)?> avatar(String username, {String? version}) {
    final request = Completer<(Uint8List?, String?)?>();
    started[avatars.length].complete();
    avatars.add(request);
    return request.future;
  }
}

void main() {
  final windows = TargetPlatformVariant.only(TargetPlatform.windows);
  const clients = TargetPlatformVariant({TargetPlatform.windows, TargetPlatform.android, TargetPlatform.iOS});

  TestWidgetsFlutterBinding.ensureInitialized();
  test('a late avatar response cannot displace a second request after eviction', () async {
    final api = _MediaApi();
    final avatars = Avatars.instance..api = api;
    addTearDown(() {
      avatars.api = null;
      avatars.clear();
    });
    final old = avatars.of('user');
    await api.started.first.future.timeout(const Duration(seconds: 5));
    avatars.forgetUnused();
    final next = avatars.of('user');
    await api.started.last.future.timeout(const Duration(seconds: 5));
    expect(api.avatars, hasLength(2));
    api.avatars.first.complete((Uint8List(9), 'old'));
    await Future<void>.delayed(Duration.zero);
    expect(old.value, isNull);
    expect(avatars.of('user'), same(next));
    final fresh = Uint8List(12);
    api.avatars.last.complete((fresh, 'new'));
    await Future<void>.delayed(Duration.zero);
    expect(next.value, same(fresh));
    expect(api.avatars, hasLength(2));
  });

  test('a background notification can use an avatar larger than the idle cache', () async {
    final api = _MediaApi();
    final avatars = Avatars.instance..api = api;
    final limit = retainedMedia.limit;
    addTearDown(() {
      avatars.api = null;
      avatars.clear();
      retainedMedia.resize(limit);
    });
    retainedMedia.resize(2000000);
    final still = avatars.still('from');
    await api.started.first.future.timeout(const Duration(seconds: 5));
    final bytes = Uint8List(2500000);
    api.avatars.single.complete((bytes, 'new'));
    expect(await still, same(bytes));
    expect(retainedMedia.bytes, 0);
    avatars.api = null;
    expect(avatars.of('from').value, isNull);
  });

  testWidgets('Skia budget tracks resize, hide and restore without growing past 64 MiB', (tester) async {
    final sent = <int>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.skia, (call) async {
      expect(call.method, 'Skia.setResourceCacheMaxBytes');
      sent.add(call.arguments as int);
      return null;
    });
    addTearDown(tester.view.resetPhysicalSize);
    tester.view.physicalSize = const Size(1024, 720);
    GraphicsCache.start();
    tester.view.physicalSize = const Size(3840, 2160);
    tester.view.physicalSize = const Size(7680, 4320);
    final lifecycle = tester.binding.handleAppLifecycleStateChanged;
    lifecycle(AppLifecycleState.inactive);
    lifecycle(AppLifecycleState.hidden);
    tester.view.physicalSize = const Size(1920, 1080);
    lifecycle(AppLifecycleState.inactive);
    lifecycle(AppLifecycleState.resumed);
    await tester.pump();
    expect(sent, [24 << 20, 64 << 20, 0, 1920 * 1080 * 16]);
  }, variant: windows);

  testWidgets('large previews share a decode until their last listener leaves', (tester) async {
    await tester.pumpWidget(const SizedBox());
    final context = tester.element(find.byType(SizedBox));
    final gif = Uint8List(128 << 10)..setAll(0, img.encodeGif(img.Image(width: 128, height: 512)));
    final large = Uint8List(128 << 10)..setAll(0, img.encodePng(img.Image(width: 100, height: 100)));
    final thumbnail = smallPicture(context, large, 40);
    expect(thumbnail.width, (40 * MediaQuery.devicePixelRatioOf(context)).ceil());
    final cache = PaintingBinding.instance.imageCache;
    await tester.runAsync(() async {
      for (final provider in [
        thumbnail,
        smallPicture(context, gif, 30),
        if (Desktop.available) smallPicture(context, img.encodeGif(img.Image(width: 16, height: 16)), 30),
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
  }, variant: clients);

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
  }, variant: clients);

  testWidgets(
    'Windows trims only after sustained hiding and restores media budgets',
    (tester) async {
      final cache = PaintingBinding.instance.imageCache;
      final old = cache.maximumSizeBytes;
      final oldCount = cache.maximumSize;
      final pictures = Pictures.instance;
      final api = _MediaApi();
      final links = LinkCards.instance;
      final banners = Banners.instance;
      final before = MemoryTrim.trimRequests.value;
      watchWindowActive();
      MemoryTrim.start();
      final renderer = GlobalKey();
      await tester.pumpWidget(watchedVideo(SizedBox.expand(key: renderer)));
      final original = renderer.currentContext!;
      addTearDown(() {
        Desktop.covered.value = false;
        pictures.forget();
        links.clear();
        banners.forgetPictures();
        iconPictures.clear();
        cache.maximumSize = oldCount;
        cache.maximumSizeBytes = old;
      });
      expect(cache.maximumSizeBytes, 4000000);
      expect(cache.maximumSize, 256);
      // Four kinds of download compete for the same space. At 250 kB each,
      // six rounds fit while active and only the last two survive hiding.
      final file = Uint8List(250000);
      for (var i = 0; i < 30; i++) {
        pictures.put('photo$i', Uint8List(250000));
        await iconPictures.load('emoji:$i', () async => i == 29 ? file : Uint8List(250000));
        banners.put('user$i', 'v', Uint8List(250000));
        await links.picture(api, 'link$i');
      }
      final pendingLink = links.picture(api, 'pending');
      expect(pictures.keptBytes, 1500000);
      expect(iconPictures.keptBytes, 1500000);
      expect(retainedMedia.bytes, 6000000);
      expect(retainedMedia.bytes + cache.maximumSizeBytes, 10000000);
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
      expect(renderer.currentContext, same(original));
      expect(MemoryTrim.trimRequests.value, before);
      Desktop.covered.value = true;
      await tester.pump(const Duration(seconds: 20));
      expect(renderer.currentContext, isNull);
      expect(MemoryTrim.trimRequests.value, before + 1);
      expect(cache.maximumSizeBytes, 2000000);
      expect(cache.maximumSize, 80);
      expect(banners.ready('user27', 'v'), isNull);
      expect(retainedMedia.bytes, 2000000);
      expect(banners.ready('user28', 'v'), hasLength(250000));
      expect(Pictures.linkPictureBytes, 500000);
      final huge = Uint8List(3000000);
      api.pending.complete(huge);
      expect(await pendingLink, same(huge));
      expect(Pictures.linkPictureBytes, 500000);
      banners.put('large', 'v', huge);
      expect(banners.ready('large', 'v'), isNull);
      expect(banners.ready('user28', 'v'), hasLength(250000));
      expect(await iconPictures.load('large', () async => huge), same(huge));
      expect(iconPictures.keptBytes, 500000);
      pending.complete(Uint8List(250000));
      await last;
      expect(iconPictures.keptBytes, 750000);
      expect(retainedMedia.bytes, 2000000);
      expect(await iconPictures.load('emoji:29', () async => null), same(file));
      expect(await iconPictures.load('emoji:0', () async => null), isNull);
      expect(pictures.keptBytes, 250000);
      expect(pictures.has('photo28'), isFalse);
      expect(pictures.has('photo29'), isTrue);
      lifecycle(AppLifecycleState.hidden);
      Desktop.covered.value = false;
      await tester.pump(const Duration(seconds: 21));
      expect(MemoryTrim.trimRequests.value, before + 1);
      expect(MemoryTrim.constrained, isTrue);
      lifecycle(AppLifecycleState.inactive);
      lifecycle(AppLifecycleState.resumed);
      await tester.pump();
      expect(renderer.currentContext, isNotNull);
      expect(renderer.currentContext, isNot(same(original)));
      expect(cache.maximumSizeBytes, 4000000);
      expect(cache.maximumSize, 256);
      expect(MemoryTrim.constrained, isFalse);
      banners.put('large', 'v', huge);
      expect(banners.ready('large', 'v'), same(huge));
      await links.picture(api, 'new');
      expect(Pictures.linkPictureBytes, 750000);
      await iconPictures.load('server:x', () async => file);
      expect(iconPictures.keptBytes, 1000000);
      pictures.put('new', file);
      expect(pictures.keptBytes, 500000);
      expect(retainedMedia.bytes, 5750000);
      lifecycle(AppLifecycleState.inactive);
      lifecycle(AppLifecycleState.hidden);
      await tester.pump(const Duration(seconds: 20));
      expect(MemoryTrim.trimRequests.value, before + 2);
      lifecycle(AppLifecycleState.inactive);
      lifecycle(AppLifecycleState.resumed);
      expect(cache.maximumSizeBytes, 4000000);
    },
    variant: windows,
  );
}
