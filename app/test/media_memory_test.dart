import 'dart:typed_data';

import 'package:destinova/api.dart' show videoTypeOf;
import 'package:destinova/app_usage.dart';
import 'package:destinova/avatars.dart';
import 'package:destinova/core/pixels.dart';
import 'package:destinova/pictures.dart';
import 'package:destinova/voice_messages.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('desktop icons and video pixels preserve alpha and respect view offsets', () {
    final raw = Uint8List.fromList([99, 1, 2, 3, 4, 55, 66, 77, 0, 123]);
    final frame = fromBgra(1, 2, Uint8List.sublistView(raw, 1));
    expect(frame.toUint8List(), [3, 2, 1, 4, 77, 66, 55, 0]);
    expect(raw[1], 1);
  });

  test('background trimming keeps recent small files within the mobile budget', () {
    final cache = Pictures.instance..forget();
    addTearDown(cache.forget);
    final bytes = Uint8List(1 << 20);
    for (var i = 0; i < 8; i++) {
      cache.put('file$i', bytes);
    }
    cache.trimBackground();
    expect(cache.keptBytes, 4 << 20);
    expect(cache.has('file3'), isFalse);
    expect(cache.has('file7'), isTrue);
    cache.put('large', Uint8List(5 << 20));
    cache.trimBackground();
    expect(cache.keptBytes, 0);
  });

  test('video signatures use the view offset and reject short headers', () {
    final bytes = Uint8List.fromList([0, ...'0000ftypqt  '.codeUnits]);
    final view = Uint8List.sublistView(bytes, 1);
    expect(videoTypeOf(view), 'video/quicktime');
    expect(videoTypeOf(view.sublist(0, 11)), isNull);
    view[8] = 0;
    expect(videoTypeOf(view), 'video/mp4');
    expect(videoTypeOf(Uint8List.fromList([0x1a, 0x45, 0xdf, 0xa3, ...Uint8List(8)])), 'video/webm');
    expect(videoTypeOf(Uint8List(12)), isNull);
  });

  test('private RAM is displayed separately from commit, with a fallback on older systems', () {
    const windows = AppUsage(cores: 16, memoryMb: 657, privateRamMb: 119.1);
    expect(windows.memoryLabel, 'Private RAM: 119.1 MB');
    expect(windows.memoryMb, 657);
    expect(const AppUsage(cores: 4, memoryMb: 123).memoryLabel, 'Memory: 123 MB');
  });

  test('voice downloads respect byte and count limits after replacement', () {
    final player = VoicePlayer.instance;
    addTearDown(player.forgetDownloads);
    player.keep('a', Uint8List(4 << 20));
    player.keep('b', Uint8List(3 << 20));
    expect(player.keptBytes, 3 << 20);
    player.keep('oversized', Uint8List(20 << 20));
    expect(player.keptBytes, 3 << 20);
    player.keep('b', Uint8List(10));
    expect(player.keptBytes, 10);
    for (var i = 0; i < 20; i++) {
      player.keep('voice$i', Uint8List(1));
    }
    expect(player.keptBytes, 20);
    player.forgetDownloads();
    expect(player.keptBytes, 0);
  });

  test('picture totals stay exact through replacement, eviction and pressure', () {
    final pictures = Pictures.instance;
    addTearDown(pictures.forget);
    pictures.put('a', Uint8List.fromList('GIF8'.codeUnits));
    expect(pictures.isGif('a'), isTrue);
    pictures.put('a', Uint8List(42));
    expect(pictures.isGif('a'), isFalse);
    expect(pictures.keptBytes, 42);
    for (var i = 0; i < 80; i++) {
      pictures.put('picture$i', Uint8List(1));
    }
    expect(pictures.keptBytes, 80);
    pictures.forget();
    expect(pictures.keptBytes, 0);
  });

  test('trimming avatars keeps the visible picture and releases the rest', () {
    final avatars = Avatars.instance;
    addTearDown(avatars.clear);
    avatars.put('shown', Uint8List(5));
    avatars.put('unused', Uint8List(10));
    final shown = avatars.of('shown');
    void listener() {}
    shown.addListener(listener);
    addTearDown(() => shown.removeListener(listener));
    avatars.forgetUnused();
    expect(avatars.of('shown'), same(shown));
    expect(shown.value?.length, 5);
    expect(avatars.of('unused').value, isNull);
  });
}
