import 'dart:typed_data';

import 'package:destinova/app_usage.dart';
import 'package:destinova/avatars.dart';
import 'package:destinova/pictures.dart';
import 'package:destinova/voice_messages.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('private RAM is displayed separately from commit, with a fallback on older systems', () {
    const windows = AppUsage(cores: 16, memoryMb: 657, privateRamMb: 119.1);
    expect(windows.memoryLabel, 'Private RAM: 119.1 MB');
    expect(windows.memoryMb, 657);
    expect(const AppUsage(cores: 4, memoryMb: 123).memoryLabel, 'Memory: 123 MB');
  });

  test('voice downloads respect byte and count limits after replacement', () {
    final player = VoicePlayer.instance;
    addTearDown(player.forgetDownloads);
    player.keep('a', Uint8List(20 << 20));
    player.keep('b', Uint8List(13 << 20));
    expect(player.keptBytes, 13 << 20);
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
