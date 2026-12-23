@TestOn('vm')
library;

import 'dart:async';
import 'dart:io';

import 'package:destinova/picked_files_io.dart';
import 'package:destinova/sound_files_io.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _run = '0b0f6c1e-93a1-4c57-8d44-5a3cf2b0e1d7';
const _usual = ['join', 'leave', 'mute', 'unmute', 'message', 'ping', 'stream_start', 'stream_end'];

/// A file another program has open, on Windows.
class _Locked extends Fake implements File {
  _Locked(this._file);
  final File _file;
  @override
  String get path => _file.path;
  @override
  Uri get uri => _file.uri;
  @override
  Future<bool> exists() => _file.exists();
  @override
  Future<int> length() => _file.length();
  @override
  Future<Uint8List> readAsBytes() async => throw FileSystemException('In use', path);
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temporary;
  setUp(() async {
    temporary = await Directory.systemTemp.createTemp('sound-files-');
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => temporary.path,
    );
  });
  tearDown(() async {
    debugDefaultTargetPlatformOverride = null;
    await temporary.delete(recursive: true);
  });

  final assets = [for (final name in _usual) 'sounds/$name.wav'];
  File kept(String name) => File('${temporary.path}/destinova-sounds/sounds/$name.wav');
  File file(String path, {bool old = true}) {
    final made = File('${temporary.path}/$path')
      ..createSync(recursive: true)
      ..writeAsStringSync('sound');
    if (old) made.setLastModifiedSync(DateTime.now().subtract(const Duration(days: 2)));
    return made;
  }

  /// Folders can't be given a time from Dart.
  void age(String path) => Process.runSync('touch', ['-d', '2 days ago', '${temporary.path}/$path']);

  test('every run plays the same files, written once', () async {
    await SoundFiles().loadAll(assets);
    final then = DateTime.now().subtract(const Duration(hours: 1));
    for (final name in _usual) {
      expect(kept(name).readAsBytesSync(), File('assets/sounds/$name.wav').readAsBytesSync());
      kept(name).setLastModifiedSync(then);
    }
    final written = kept('join').lastModifiedSync();
    for (var run = 0; run < 2; run++) {
      final cache = SoundFiles();
      expect(await cache.loadAll(assets), [for (final name in _usual) kept(name).uri]);
      expect(await cache.loadPath('sounds/join.wav'), kept('join').path);
    }
    expect(temporary.listSync().single.path, endsWith('destinova-sounds'));
    expect(kept('join').parent.listSync(), hasLength(_usual.length)); // nothing half written stays
    expect([for (final name in _usual) kept(name).lastModifiedSync()], everyElement(written));
  });

  test('another sound of the same length, or half of one, is replaced', () async {
    final mute = File('assets/sounds/mute.wav').readAsBytesSync();
    await SoundFiles().loadAll(assets);
    expect(kept('unmute').lengthSync(), mute.length);
    kept('unmute').writeAsBytesSync(mute);
    kept('join').writeAsBytesSync(mute.sublist(0, 100));
    await SoundFiles().loadAll(assets);
    for (final name in _usual) {
      expect(kept(name).readAsBytesSync(), File('assets/sounds/$name.wav').readAsBytesSync());
    }
  });

  test('two players asking for a sound at once get it whole', () async {
    final cache = SoundFiles();
    final both = await Future.wait([cache.load('sounds/ring.wav'), cache.load('sounds/ring.wav')]);
    expect(both.toSet(), {kept('ring').uri});
    expect(kept('ring').readAsBytesSync(), File('assets/sounds/ring.wav').readAsBytesSync());
    // The phone empties the app's cache when it's short of room.
    temporary.listSync().single.deleteSync(recursive: true);
    await cache.load('sounds/ring.wav');
    expect(kept('ring').existsSync(), isTrue);
  });

  test('a sound still plays when its file can’t be written', () async {
    // Something else has the name (on Windows, the other app can have the file open).
    Directory('${kept('join').path}/x').createSync(recursive: true);
    final cache = SoundFiles();
    final uri = await cache.load('sounds/join.wav');
    expect(uri, isNot(kept('join').uri));
    expect(File.fromUri(uri).readAsBytesSync(), File('assets/sounds/join.wav').readAsBytesSync());
    expect(await cache.load('sounds/join.wav'), uri);
  });

  test('a sound still plays when its file can’t be read', () async {
    await SoundFiles().loadAll(['sounds/join.wav']);
    final path = kept('join').path;
    final uri = await IOOverrides.runZoned(
      () => SoundFiles().load('sounds/join.wav'),
      createFile: (asked) {
        final real = Zone.root.run(() => File(asked));
        return asked == path ? _Locked(real) : real;
      },
    );
    expect(File.fromUri(uri).readAsBytesSync(), File('assets/sounds/join.wav').readAsBytesSync());
  });

  for (final platform in [TargetPlatform.windows, TargetPlatform.iOS]) {
    test('what single runs left goes after a day, and nothing of another app’s ($platform)', () async {
      debugDefaultTargetPlatformOverride = platform;
      String id(int n) => _run.replaceFirst('0', '$n');
      final left = [file('${id(0)}/sounds/join.wav'), file('${id(1)}/sounds/com_win.mp3')];
      file('${id(1)}/sounds/ping.wav');
      final stay = [
        file('${id(2)}/sounds/join.wav'), // from today
        file('${id(3)}/sounds/other.wav'),
        file('${id(4)}/sounds/join.wav'),
        file('${id(4)}/data.bin'),
        file('${id(5)}/music/join.wav'),
        file('${id(6)}/sounds/more/join.wav'),
        file('${id(7)}/sounds/join.wav', old: false),
        file('sounds-of-mine/sounds/join.wav'),
        file('${_run.toUpperCase()}/sounds/join.wav'),
        file('${_run.replaceFirst('-4', '-1')}/sounds/join.wav'), // not a name the player package makes
        file('destinova-sounds/sounds/join.wav'),
        file('destinova-sounds/sounds/ring.wav.12.part', old: false),
      ];
      final cut = file('destinova-sounds/sounds/join.wav.12.part');
      final link = Link('${temporary.path}/${id(8)}')..createSync('${temporary.path}/sounds-of-mine');
      for (final folder in temporary.listSync(followLinks: false).whereType<Directory>()) {
        final name = folder.uri.pathSegments.where((s) => s.isNotEmpty).last;
        if (name == id(2)) continue;
        for (final inside in folder.listSync().whereType<Directory>()) {
          age('$name/${inside.uri.pathSegments.where((s) => s.isNotEmpty).last}');
        }
        age(name);
      }
      await sweepTemporaryFiles();
      expect(left.map((f) => f.parent.parent.existsSync()), everyElement(isFalse));
      expect(cut.existsSync(), isFalse);
      expect([for (final f in stay) if (!f.existsSync()) f.path], isEmpty);
      expect(link.existsSync(), isTrue);
    });
  }
}
