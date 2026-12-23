@TestOn('vm')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:destinova/api.dart';
import 'package:destinova/chat.dart';
import 'package:destinova/chat_files_io.dart';
import 'package:destinova/live.dart';
import 'package:destinova/state.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, dynamic> _page(int messages, {String text = 'hello'}) => {
  'channel': {'kind': 'server', 'name': 'general'},
  'messages': [
    for (var i = 1; i <= messages; i++)
      {'seq': i, 'id': 'm$i', 'at': i, 'text': '$text $i', 'userId': 'ana', 'username': 'ana#1234'},
  ],
  'typing': ['ana'],
};

class _Watch extends Fake implements LiveWatch {
  @override
  void follow(String key, Future<String?> Function() refresh, {String? initialMark}) {}
  @override
  void unfollow(String key) {}
}

/// The app's waits, a hundred times shorter: the files are real.
void _quick(String name, Future<void> Function() body) => test(name, () => runZoned(
  body,
  zoneSpecification: ZoneSpecification(
    createTimer: (self, parent, zone, wait, run) => parent.createTimer(zone, wait ~/ 100, run),
  ),
));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory folder;
  late ChatFiles files;
  late SharedPreferences prefs;

  List<File> kept() => folder.existsSync() ? folder.listSync().whereType<File>().toList() : [];
  Future<void> after(int ms) => Zone.root.run(() => Future<void>.delayed(Duration(milliseconds: ms)));

  Future<void> start([Map<String, Object> saved = const {}]) async {
    SharedPreferences.setMockInitialValues(saved);
    prefs = ChatCache.prefs = await SharedPreferences.getInstance();
    ChatCache.files = files;
  }

  setUp(() {
    folder = Directory.systemTemp.createTempSync('chat-files');
    files = ChatFiles(Directory('${folder.path}/chats'));
    folder = Directory('${folder.path}/chats')..createSync();
  });
  tearDown(() async {
    ChatCache.clear();
    ChatCache.prefs = null;
    ChatCache.files = null;
    await after(50); // a write still running
    folder.parent.deleteSync(recursive: true);
  });

  _quick('chats are kept in files, not in the settings, and only the newest', () async {
    await start();
    ChatCache.write('a', _page(45));
    ChatCache.trimMemory();
    expect((ChatCache.read('a')!['messages'] as List).length, 40);
    expect(kept(), isEmpty);
    await after(150);
    ChatCache.trimMemory();
    final saved = ChatCache.read('a')!;
    expect((saved['messages'] as List).map((m) => (m as Map)['seq']), List.generate(40, (i) => i + 6));
    expect(saved['more'], isTrue);
    expect(saved['typing'], isEmpty);
    expect(prefs.getKeys(), isEmpty);
    for (var i = 0; i < 20; i++) {
      ChatCache.write('c$i', _page(1));
      await after(40);
      if (i == 9) ChatCache.write('a', _page(2)); // used again: the newest once more
    }
    await after(150);
    ChatCache.trimMemory();
    expect(kept(), hasLength(20));
    expect(ChatCache.read('a'), isNotNull);
    expect(ChatCache.read('c0'), isNull);
    expect(ChatCache.read('c1'), isNotNull);
    expect(prefs.getKeys(), isEmpty);
  });

  _quick('signing out and deleting leave no file, even in the middle of a write', () async {
    await start();
    ChatCache.write('a', _page(3)); // waiting
    ChatCache.clear();
    await after(100);
    expect(kept(), isEmpty);
    final big = jsonEncode(_page(4000));
    for (var i = 0; i < 40; i++) {
      final writing = files.write('a', big, keep: 20);
      if (i > 0) await after(i ~/ 4);
      i.isEven ? ChatCache.clear() : ChatCache.forget('a');
      expect(files.read('a'), isNull);
      await writing;
      expect(kept(), isEmpty, reason: 'after $i');
    }
    // Written again right after: that one stays.
    unawaited(files.write('a', big, keep: 20));
    ChatCache.clear();
    await files.write('a', 'next', keep: 20);
    expect(files.read('a'), 'next');
    unawaited(files.write('a', 'older', keep: 20));
    await files.write('a', 'newer', keep: 20);
    expect(files.read('a'), 'newer');
    expect(kept(), hasLength(1));
  });

  _quick('a broken file or an emptied cache folder only loses the messages shown first', () async {
    await start();
    final text = jsonEncode(_page(3));
    await files.write('a', text.substring(0, text.length ~/ 2), keep: 20);
    await files.write('b', '[]', keep: 20);
    expect(ChatCache.read('a'), isNull);
    expect(ChatCache.read('b'), isNull);
    expect(ChatCache.read('never'), isNull);
    folder.deleteSync(recursive: true);
    await files.write('a', text, keep: 20);
    expect(ChatCache.read('a'), isNotNull);
    // A half-written file of an app that was closed goes with the next new chat.
    final half = File('${folder.path}/half.json.part')..writeAsStringSync('{');
    await files.write('c', text, keep: 20);
    expect(half.existsSync(), isFalse);
  });

  _quick('whatever a channel id looks like, its file stays in the folder', () async {
    await start();
    for (final id in ['../up', r'..\up', 'a/b', 'con', 'x' * 400, 'é:*?', '']) {
      await files.write(id, jsonEncode({'id': id}), keep: 20);
      expect(ChatCache.read(id), {'id': id});
    }
    expect(kept(), hasLength(7));
    expect(folder.parent.listSync(), hasLength(1));
  });

  _quick('chats kept in the settings by an older version show at once and move to files', () async {
    final old = {
      for (var i = 0; i < 20; i++) 'chatCache.c$i': jsonEncode(_page(2, text: 'old $i')),
      'chatCache.order': [for (var i = 0; i < 20; i++) 'c$i'],
      'other': 'stays',
    };
    await start(old);
    ChatCache.moveOld(wait: const Duration(seconds: 2));
    expect(ChatCache.read('c3'), isNotNull);
    // Written since: neither that one nor its place goes back to the old one.
    await files.write('c4', jsonEncode(_page(1, text: 'new')), keep: 20);
    await files.write('fresh', jsonEncode(_page(1)), keep: 20);
    for (var i = 0; i < 100 && prefs.getKeys().length > 1; i++) {
      await after(50);
    }
    expect(prefs.getKeys(), {'other'});
    expect(kept(), hasLength(20));
    ChatCache.trimMemory();
    expect(((ChatCache.read('c4')!['messages'] as List).single as Map)['text'], 'new 1');
    expect(((ChatCache.read('c19')!['messages'] as List).first as Map)['text'], 'old 19 1');
    expect(ChatCache.read('fresh'), isNotNull);
    expect(ChatCache.read('c0'), isNull); // the oldest made room for it

    await start(old);
    ChatCache.clear();
    ChatCache.files = files;
    ChatCache.moveOld();
    await start(old);
    ChatCache.moveOld(wait: const Duration(seconds: 2));
    await after(70);
    ChatCache.clear(); // signed out halfway
    await after(200);
    expect(prefs.getKeys(), {'other'});
    expect(kept(), isEmpty);
  });

  _quick('a chat opens with its kept messages, before any answer', () async {
    await start();
    await files.write('general', jsonEncode(_page(3)), keep: 20);
    final chat = ChannelChat(
      Api('https://example.test'),
      'general',
      channelName: 'general',
      myId: 'me',
      myName: 'Me',
      live: _Watch(),
    );
    addTearDown(chat.dispose);
    expect(chat.messages.map((m) => m.text), ['hello 1', 'hello 2', 'hello 3']);
  });

  test('they are in the cache folder; without one the settings are used', () async {
    const paths = MethodChannel('plugins.flutter.io/path_provider');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final asked = <String>[];
    messenger.setMockMethodCallHandler(paths, (call) async {
      asked.add(call.method);
      return folder.parent.path;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(paths, null));
    final opened = (await ChatFiles.open())!;
    expect(asked, ['getApplicationCacheDirectory']);
    await opened.write('a', 'page', keep: 20);
    expect(kept(), hasLength(1));
    messenger.setMockMethodCallHandler(paths, null);
    expect(await ChatFiles.open(), isNull);
  });

  test('a file left behind by signing out on Windows goes the next time the app starts', () async {
    const paths = MethodChannel('plugins.flutter.io/path_provider');
    const secrets = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
    const voice = MethodChannel('FlutterWebRTC.Method');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(paths, (call) async => folder.parent.path);
    messenger.setMockMethodCallHandler(secrets, (call) async => throw PlatformException(code: 'locked'));
    messenger.setMockMethodCallHandler(voice, (call) async => call.method == 'getSources' ? {'sources': []} : null);
    addTearDown(() {
      for (final channel in [paths, secrets, voice]) {
        messenger.setMockMethodCallHandler(channel, null);
      }
      debugDefaultTargetPlatformOverride = null;
    });
    SharedPreferences.setMockInitialValues({});
    // A locked iPhone can't read the sign-in either: that isn't signing out.
    for (final (platform, left) in [(TargetPlatform.iOS, 1), (TargetPlatform.windows, 0)]) {
      debugDefaultTargetPlatformOverride = platform;
      await files.write('a', jsonEncode(_page(1)), keep: 20);
      final state = await AppState.load();
      addTearDown(state.dispose);
      expect(state.api.token, isNull);
      expect(ChatCache.files, isNotNull);
      expect(kept(), hasLength(left));
    }
  });
}
