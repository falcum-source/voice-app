@TestOn('vm')
library;

import 'dart:io';

import 'package:destinova/picture_cache_io.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('chat pictures are kept apart from profile pictures and go when you sign out', () async {
    final folder = await Directory.systemTemp.createTemp('destinova-test-');
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (_) async => folder.path);
    addTearDown(() async {
      messenger.setMockMethodCallHandler(channel, null);
      await folder.delete(recursive: true);
    });

    // Bytes with a line break in them: only the first line is the version.
    final sent = Uint8List.fromList([1, 10, 2, 3, 10, 255]);
    final avatar = Uint8List.fromList([9, 9, 9]);
    expect(await cachedPicture('https://s', 'chat:a', chat: true), isNull);
    await cachePicture('https://s', 'chat:a', sent, chat: true);
    await cachePicture('https://s', 'avatar:a', avatar, version: 'v1');

    final kept = await cachedPicture('https://s', 'chat:a', chat: true);
    expect(kept?.$1, sent);
    expect(kept?.$2, isNull);
    // Another server's picture with the same id, and the other store, don't answer for it.
    expect(await cachedPicture('https://other', 'chat:a', chat: true), isNull);
    expect(await cachedPicture('https://s', 'chat:a'), isNull);
    expect(await File('${folder.path}/chat-pictures').exists() || await Directory('${folder.path}/chat-pictures').exists(), isTrue);

    await clearChatPictures();
    expect(await cachedPicture('https://s', 'chat:a', chat: true), isNull);
    expect((await cachedPicture('https://s', 'avatar:a'))?.$1, avatar);
    expect((await cachedPicture('https://s', 'avatar:a'))?.$2, 'v1');
  });
}
