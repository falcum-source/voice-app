@TestOn('vm')
library;

import 'dart:io';

import 'package:destinova/picked_files_io.dart';
import 'package:destinova/ui/stories.dart';
import 'package:destinova/ui/ticket_pictures.dart';
import 'package:destinova/video_source_io.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _uuid = '0b0f6c1e-93a1-4c57-8d44-5a3cf2b0e1d7';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const paths = MethodChannel('plugins.flutter.io/path_provider');
  const picker = MethodChannel('plugins.flutter.io/image_picker');
  final messenger = binding.defaultBinaryMessenger;
  final video = Uint8List.fromList([0, 0, 0, 16, ...'ftypisom'.codeUnits, ...List.filled(40, 0)]);

  late Directory temporary, elsewhere;
  setUpAll(() async {
    temporary = await Directory.systemTemp.createTemp('picked-test-');
    elsewhere = await Directory.systemTemp.createTemp('picked-other-');
    messenger.setMockMethodCallHandler(paths, (_) async => temporary.path);
  });
  tearDownAll(() async {
    await temporary.delete(recursive: true);
    await elsewhere.delete(recursive: true);
  });
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    messenger.setMockMethodCallHandler(picker, null);
  });

  File file(String path, {bool old = false}) {
    final made = File(path)
      ..createSync(recursive: true)
      ..writeAsBytesSync(video);
    if (old) made.setLastModifiedSync(DateTime.now().subtract(const Duration(days: 2)));
    return made;
  }

  test('only the phone’s own copy of a chosen video goes, never the file itself', () async {
    final copy = file('${temporary.path}/$_uuid/clip.mp4'), small = file('${temporary.path}/scaled_photo.jpg');
    final original = file('${elsewhere.path}/clip.mp4');
    final all = [copy.path, small.path, original.path, '${temporary.path}/gone.mp4'];
    for (final computer in [TargetPlatform.windows, TargetPlatform.linux, TargetPlatform.macOS]) {
      debugDefaultTargetPlatformOverride = computer;
      await dropPicked(all);
      expect(copy.existsSync() && small.existsSync() && original.existsSync(), isTrue);
    }
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    await dropPicked(all);
    expect(copy.parent.existsSync() || small.existsSync(), isFalse);
    expect(original.existsSync(), isTrue);
    // An iPhone's are in the system's temporary folder, not in one of their own.
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    final picked = file('${elsewhere.path}/image_picker_1.mov');
    await dropPicked([picked.path]);
    expect(picked.existsSync(), isFalse);
    expect(elsewhere.existsSync(), isTrue);
  });

  test('what earlier runs left behind goes after a day', () async {
    String at(String name) => '${temporary.path}/$name';
    final left = [
      file(at('scaled_a.jpg'), old: true),
      file(at('${_uuid}7182.mp4'), old: true),
      file(at('first-frame-1765000000000000.mov'), old: true),
      file(at('saving/Destinova 2026-12-01.mp4'), old: true),
    ];
    // One being sent when the app was closed: nothing else on a phone can be using it.
    final cut = file(at('destinova-sending/0123456789abcdef-0.mp4'));
    final folder = Directory(at(_uuid));
    file('${folder.path}/clip.mp4');
    final stay = [
      file(at('scaled_new.jpg')),
      file(at('${_uuid}99.jpg')),
      file(at('first-frame-1766000000000000.mov')),
      file(at('saving/now.mp4')),
      file(at('updates/Destinova-update.apk'), old: true),
      file(at('first-frame-notes.mov'), old: true),
      file(at('destinova-voice/note.m4a'), old: true),
    ];
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    await sweepTemporaryFiles();
    // The temporary folder of a computer is everyone's: only what's surely ours goes.
    expect(left.map((f) => f.existsSync()), [true, true, false, true]);
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    await sweepTemporaryFiles();
    expect(left.map((f) => f.existsSync()), everyElement(isFalse));
    expect(cut.existsSync(), isFalse);
    expect(folder.existsSync(), isTrue); // chosen just now
    await Process.run('touch', ['-d', '2 days ago', folder.path]);
    await sweepTemporaryFiles();
    expect(folder.existsSync(), isFalse);
    expect(stay.map((f) => f.existsSync()), everyElement(isTrue));
    for (final f in stay) {
      f.deleteSync();
    }
  });

  testWidgets('a chosen video’s copy goes once it’s read, also when it isn’t used', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: SizedBox())));
    final context = tester.element(find.byType(SizedBox));
    late List<File> picked;
    messenger.setMockMethodCallHandler(picker, (_) async => [for (final f in picked) f.path]);
    Future<void> gone() async {
      while (picked.any((f) => f.parent.existsSync())) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
    }

    await tester.runAsync(() async {
      final draft = TicketPictureDraft();
      picked = [for (var i = 0; i < 3; i++) file('${temporary.path}/${_uuid.replaceFirst('0', '$i')}/clip.mp4')];
      await draft.pick(context);
      expect(draft.added, hasLength(2)); // the most videos there can be
      expect(await draft.added.first.file!.read(), video);
      await gone();
      final sending = Directory('${temporary.path}/destinova-sending');
      expect(sending.listSync(), hasLength(2));
      draft.dispose();
      while (sending.listSync().isNotEmpty) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }

      picked = [file('${temporary.path}/$_uuid/story.mp4')];
      final story = await pickStoryPicture(context);
      expect(await story!.file!.read(), video);
      await gone();
      story.discard();
      while (sending.listSync().isNotEmpty) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      // Too big: refused, and its copy goes too.
      picked = [file('${temporary.path}/$_uuid/long.mp4')];
      final long = picked.single.openSync(mode: FileMode.append);
      long
        ..truncateSync(300 << 20)
        ..closeSync();
      expect(await pickStoryPicture(context), isNull);
      await gone();
    });
    await tester.pump(const Duration(seconds: 10));
  });

  test('no more is kept than fits, the ones not played for longest go first', () async {
    addTearDown(() => keepBytes = 1500 << 20);
    final folder = Directory('${temporary.path}/destinova-videos');
    List<String> kept() => [for (final f in folder.listSync()) f.uri.pathSegments.last.split('.').first]..sort();
    void age(String id, int hours) =>
        File('${folder.path}/$id.mp4').setLastModifiedSync(DateTime.now().subtract(Duration(hours: hours)));
    // Left by an app that was closed in the middle.
    file('${folder.path}/cut.mp4.part');
    // What a story's editor played it from, in versions before it played the file it's sent from.
    file('${folder.path}/story-new-1798024817829-0.mp4');
    keepBytes = video.length * 3;
    await keepVideo('a', video);
    expect(kept(), ['a']);
    age('a', 9);
    await keepVideo('b', video);
    age('b', 8);
    await keepVideo('c', video);
    age('c', 7);
    expect(kept(), ['a', 'b', 'c']);
    // Played again: now the last to go.
    final player = await videoController('a', () async => fail('it’s here'));
    await player!.dispose();
    // One on its way isn't touched.
    final writing = file('${folder.path}/d.mp4.part', old: true);
    await keepVideo('e', video);
    expect(kept(), ['a', 'c', 'd', 'e']);
    writing.deleteSync();
    await keepVideo('f', video);
    expect(kept(), ['a', 'e', 'f']);
    // One bigger than all of it is still played.
    keepBytes = 10;
    await keepVideo('g', video);
    expect(kept(), ['g']);
    expect(await hasKeptVideo('g'), isTrue);
    await clearPlaybackVideos();
    expect(kept(), isEmpty);
  });
}
