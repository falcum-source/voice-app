@TestOn('vm')
library;

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:destinova/api.dart';
import 'package:destinova/main.dart' show AppScope;
import 'package:destinova/sending_video.dart';
import 'package:destinova/state.dart';
import 'package:destinova/ui/stories.dart';
import 'package:destinova/ui/story_editor.dart';
import 'package:destinova/ui/theme.dart';
import 'package:destinova/video_source.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// An MP4 of [seconds], its header after its media ([fill] of it), as a phone films them.
Uint8List _movie(int seconds, int fill, {int bytes = 3 << 20}) {
  Uint8List box(String type, List<int> inside) => Uint8List.fromList([
    ...(ByteData(4)..setUint32(0, 8 + inside.length)).buffer.asUint8List(),
    ...type.codeUnits,
    ...inside,
  ]);
  final header = ByteData(40)
    ..setUint32(12, 600)
    ..setUint32(16, seconds * 600);
  return Uint8List.fromList([
    ...box('ftyp', 'isom0000'.codeUnits),
    ...box('mdat', List.filled(bytes, fill)),
    ...box('moov', box('mvhd', header.buffer.asUint8List())),
  ]);
}

class _Api extends Api {
  _Api() : super('http://test', token: 'first');
  final posted = <({Uint8List bytes, String type, bool file, List<StoryLayer> layers, bool official})>[];

  /// Waits here with a story; says it has one.
  Completer<void>? reached, go;
  bool refuses = false;

  @override
  Future<void> postStory(OutgoingPicture picture, {String? layers, bool official = false}) async {
    reached?.complete();
    await go?.future;
    final file = picture.file;
    final bytes = file == null ? picture.bytes : await file.read();
    if (refuses) throw ApiException(400, 'Not now');
    posted.add((
      bytes: bytes,
      type: picture.type,
      file: file != null,
      layers: StoryLayer.decode(layers),
      official: official,
    ));
  }
}

const _uuid = '0b0f6c1e-93a1-4c57-8d44-5a3cf2b0e1d7';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = binding.defaultBinaryMessenger;
  final first = _movie(20, 1), second = _movie(30, 2), long = _movie(45, 3);
  final phones = TargetPlatformVariant(const {TargetPlatform.android, TargetPlatform.iOS});

  late Directory temporary, elsewhere;
  setUpAll(() async {
    temporary = await Directory.systemTemp.createTemp('story-test-');
    elsewhere = await Directory.systemTemp.createTemp('story-chosen-');
    messenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => temporary.path,
    );
    // Its folders are found once, and not on a widget test's own clock.
    final any = await File('${elsewhere.path}/any.mp4').writeAsBytes(first);
    (await SendingVideo.take(any.path))!.discard();
    await keepVideo('any', first);
    await Future.wait([clearSendingVideos(), clearPlaybackVideos()]);
  });
  tearDownAll(() async {
    await temporary.delete(recursive: true);
    await elsewhere.delete(recursive: true);
  });
  setUp(() => SharedPreferences.setMockInitialValues({}));

  /// Folder by folder: the app may take one away while it's looked through, which ends a listing of everything at once.
  List<FileSystemEntity> inside(Directory folder) {
    try {
      return [
        for (final entry in folder.listSync()) ...[entry, if (entry is Directory) ...inside(entry)],
      ];
    } on PathNotFoundException {
      return const [];
    }
  }

  /// Everything there is among the app's temporary files (but for the profile pictures it keeps).
  List<String> left() => [
    for (final entry in inside(temporary))
      if (entry.path.substring(temporary.path.length + 1) case final name when !name.startsWith('pictures'))
        if (entry is File || name.startsWith(_uuid)) name,
  ];
  List<String> waiting() => [
    for (final name in left())
      if (name.startsWith('destinova-sending')) name,
  ];

  /// Lets the files and the pages go on (their own clock by [step] each time) until [done].
  Future<void> until(
    WidgetTester tester,
    bool Function() done, {
    Duration step = const Duration(milliseconds: 16),
  }) async {
    for (var i = 0; !done(); i++) {
      if (i > 5000) fail('It never happened; left: ${left()}');
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 2)));
      await tester.pump(step);
    }
  }

  late File picked;
  Future<(AppState, _Api)> row(WidgetTester tester) async {
    for (final (name, answer) in [
      ('FlutterWebRTC.Method', {'sources': <Object?>[]}),
      ('FlutterWebRTC.Event', null),
      ('destinova/files', null),
      ('destinova/desktop', null),
      ('flutter.baseflow.com/permissions/methods', {1: 1}), // the camera
    ]) {
      messenger.setMockMethodCallHandler(MethodChannel(name), (_) async => answer);
    }
    messenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/image_picker'),
      (call) async => call.method == 'pickMedia' ? [picked.path] : picked.path,
    );
    final api = _Api()..owner = true;
    final state = AppState(await SharedPreferences.getInstance(), api)
      ..user = User('me', 'me#0001')
      ..stories = [];
    await tester.pumpWidget(AppScope(
      state: state,
      child: MaterialApp(theme: buildTheme(), home: Scaffold(body: StoryRow(state))),
    ));
    return (state, api);
  }

  /// Chooses [bytes] (a copy of the picker's on a phone, the person's own file on a computer), or films or photographs
  /// them.
  Future<void> choose(WidgetTester tester, Uint8List bytes, {String how = 'Choose a picture or video'}) async {
    final phone = debugDefaultTargetPlatformOverride != TargetPlatform.windows;
    picked = File(phone ? '${temporary.path}/$_uuid/clip.mp4' : '${elsewhere.path}/clip.mp4')
      ..createSync(recursive: true)
      ..writeAsBytesSync(bytes);
    if (how == 'Camera') return tester.tap(find.byTooltip(how));
    await until(tester, () => find.byType(StoryEditor).evaluate().isEmpty);
    await tester.tap(find.text('Your story'));
    await until(tester, () => find.text(how).evaluate().isNotEmpty);
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.text(how));
  }

  Future<void> edited(WidgetTester tester) async {
    await until(tester, () => find.byTooltip('Share story').evaluate().isNotEmpty);
    await tester.pump(const Duration(seconds: 1));
  }

  Future<void> close(WidgetTester tester, [AppState? state]) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 40));
    state?.dispose();
  }

  testWidgets(
    'a chosen video is played and sent from one file, and nothing of it is left',
    (tester) async {
      final phone = debugDefaultTargetPlatformOverride != TargetPlatform.windows;
      final (state, api) = await row(tester);
      await choose(tester, first);
      await edited(tester);
      // No player here: it says it can still be shared.
      await until(tester, () => find.textContaining('you can still share it').evaluate().isNotEmpty);
      await until(tester, () => left().length == 1);
      expect(waiting(), hasLength(1));
      expect(picked.existsSync(), !phone);
      if (!phone) picked.writeAsBytesSync([1, 2, 3]); // what's sent stays what was chosen
      // Words and a sticker on top.
      await tester.tap(find.byTooltip('Sticker'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('🔥'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Text'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField), 'On top');
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Preview'));
      await tester.pump();
      await tester.tap(find.byTooltip('Back to editing'));
      await tester.pump();
      await tester.tap(find.byTooltip('Share story'));
      await until(tester, () => api.posted.isNotEmpty && left().isEmpty);
      final story = api.posted.single;
      expect((story.type, story.file, story.official), ('video/mp4', true, false));
      expect(listEquals(story.bytes, first), isTrue);
      expect(story.layers.map((l) => l.text), ['🔥', 'On top']);
      expect(picked.existsSync(), !phone);
      await close(tester, state);
      expect(left(), isEmpty);
    },
    variant: const TargetPlatformVariant({TargetPlatform.android, TargetPlatform.iOS, TargetPlatform.windows}),
  );

  testWidgets('filmed again, only the new one is kept and shared as Destinova', (tester) async {
    final (state, api) = await row(tester);
    await choose(tester, first, how: 'Film a video');
    await edited(tester);
    await until(tester, () => left().length == 1);
    final before = waiting().single;
    // One that's too long, or nothing at all: the first one stays.
    await choose(tester, long, how: 'Camera');
    await until(tester, () => find.textContaining('up to 30 seconds').evaluate().isNotEmpty);
    await until(tester, () => left().length == 1);
    expect(waiting(), [before]);
    await tester.pump(const Duration(seconds: 10));
    await choose(tester, second, how: 'Camera');
    await until(tester, () => left().length == 1 && waiting().single != before);
    await tester.tap(find.text('Share as Destinova'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Share with everyone'));
    await until(tester, () => api.posted.isNotEmpty && left().isEmpty);
    expect(listEquals(api.posted.single.bytes, second), isTrue);
    expect(api.posted.single.official, isTrue);
    await close(tester, state);
  }, variant: phones);

  testWidgets('one filmed again that’s only there once the first is on its way doesn’t take its place', (tester) async {
    final (state, api) = await row(tester);
    await choose(tester, first);
    await edited(tester);
    await until(tester, () => left().length == 1);
    final before = waiting().single;
    final comes = Completer<void>();
    messenger.setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/image_picker'), (_) async {
      await comes.future;
      return picked.path;
    });
    api
      ..reached = Completer()
      ..go = Completer();
    await choose(tester, second, how: 'Camera');
    await tester.tap(find.byTooltip('Share story'));
    await tester.pump();
    comes.complete();
    // The editor is still on its way out: no time goes by on the page's clock.
    await until(tester, () => !picked.existsSync() && left().length == 1, step: Duration.zero);
    expect(find.byType(StoryEditor), findsOneWidget);
    expect(waiting(), [before]);
    api.go!.complete();
    await until(tester, () => api.posted.isNotEmpty && left().isEmpty);
    expect(listEquals(api.posted.single.bytes, first), isTrue);
    await close(tester, state);
  }, variant: phones);

  testWidgets('closed, refused, too long or too big: no file stays', (tester) async {
    final (state, api) = await row(tester);
    final phone = debugDefaultTargetPlatformOverride != TargetPlatform.windows;
    await choose(tester, first);
    await edited(tester);
    await tester.tap(find.byTooltip('Close'));
    await until(tester, () => left().isEmpty && find.byType(StoryEditor).evaluate().isEmpty);

    await choose(tester, long);
    await until(tester, () => find.textContaining('up to 30 seconds').evaluate().isNotEmpty && left().isEmpty);
    expect(find.byType(StoryEditor), findsNothing);
    await tester.pump(const Duration(seconds: 10));

    final big = Uint8List.fromList(first);
    picked = File(phone ? '${temporary.path}/$_uuid/clip.mp4' : '${elsewhere.path}/clip.mp4');
    await choose(tester, big);
    picked.openSync(mode: FileMode.append)
      ..truncateSync(maxVideoBytes + 1)
      ..closeSync();
    await until(tester, () => find.textContaining('up to 250 MB').evaluate().isNotEmpty && left().isEmpty);
    expect(picked.existsSync(), !phone);
    await tester.pump(const Duration(seconds: 10));

    api.refuses = true;
    await choose(tester, first);
    await edited(tester);
    await tester.tap(find.byTooltip('Share story'));
    await until(tester, () => find.text('Not now').evaluate().isNotEmpty && left().isEmpty);
    expect(api.posted, isEmpty);
    await close(tester, state);
  }, variant: const TargetPlatformVariant({TargetPlatform.android, TargetPlatform.windows}));

  testWidgets('the row goes away while it’s got ready, edited or sent: no file stays', (tester) async {
    final (state, api) = await row(tester);
    final page = tester.widget(find.byType(AppScope));
    await choose(tester, first);
    await close(tester);
    await until(tester, () => left().isEmpty);

    await tester.pumpWidget(page);
    await choose(tester, first);
    await edited(tester);
    await close(tester);
    await until(tester, () => left().isEmpty);

    // Already on its way: it still arrives.
    await tester.pumpWidget(page);
    api
      ..reached = Completer()
      ..go = Completer();
    await choose(tester, second);
    await edited(tester);
    await tester.tap(find.byTooltip('Share story'));
    await until(tester, () => api.reached!.isCompleted && left().length == 1);
    await close(tester);
    expect(waiting(), hasLength(1));
    api.go!.complete();
    await until(tester, () => api.posted.isNotEmpty && left().isEmpty);
    expect(listEquals(api.posted.single.bytes, second), isTrue);
    await close(tester, state);
  }, variant: const TargetPlatformVariant({TargetPlatform.android, TargetPlatform.windows}));

  testWidgets('signing out in the editor or while it’s sent stops it and takes its file away', (tester) async {
    final (state, api) = await row(tester);
    Future<void> signOut() async {
      // As the app's own sign-out does.
      api.token = null;
      tester.state<NavigatorState>(find.byType(Navigator)).popUntil((route) => route.isFirst);
      await until(tester, () => find.byType(StoryEditor).evaluate().isEmpty);
      var gone = false;
      unawaited(Future.wait([clearSendingVideos(), clearPlaybackVideos()]).then((_) => gone = true));
      await until(tester, () => gone);
      expect(left(), isEmpty);
      api.token = 'next';
    }

    await choose(tester, first);
    await edited(tester);
    await signOut();
    api
      ..reached = Completer()
      ..go = Completer();
    await choose(tester, first);
    await edited(tester);
    await tester.tap(find.byTooltip('Share story'));
    await until(tester, () => api.reached!.isCompleted);
    await signOut();
    api.go!.complete();
    await until(tester, () => find.textContaining('couldn’t be opened').evaluate().isNotEmpty);
    expect(api.posted, isEmpty);
    await close(tester, state);
    expect(left(), isEmpty);
  }, variant: phones);

  testWidgets('with no room for a file it’s sent from memory, as before', (tester) async {
    final (state, api) = await row(tester);
    final folders = [for (final name in ['sending', 'videos']) '${temporary.path}/destinova-$name'];
    for (final path in folders) {
      Directory(path).deleteSync(recursive: true);
      File(path).createSync();
    }
    await choose(tester, first);
    await edited(tester);
    await tester.tap(find.byTooltip('Share story'));
    await until(tester, () => api.posted.isNotEmpty && left().length == 2);
    expect(api.posted.single.file, isFalse);
    expect(listEquals(api.posted.single.bytes, first), isTrue);
    await close(tester, state);
    for (final path in folders) {
      expect(File(path).lengthSync(), 0);
      File(path).deleteSync();
      Directory(path).createSync();
    }
    expect(left(), isEmpty);
  }, variant: const TargetPlatformVariant({TargetPlatform.android, TargetPlatform.windows}));

  testWidgets('a big photo is made smaller, one taken again too', (tester) async {
    Uint8List photo(int shade) => img.encodeJpg(
      img.fill(img.Image(width: 3000, height: 2250), color: img.ColorRgb8(shade, 90, 200)),
    );
    final one = photo(0), two = photo(255);
    final (state, api) = await row(tester);
    await choose(tester, one);
    await edited(tester);
    await until(tester, () => left().isEmpty);
    await tester.tap(find.byTooltip('Share story'));
    await until(tester, () => api.posted.length == 1);
    await tester.pump(const Duration(seconds: 10));
    await choose(tester, one, how: 'Take a photo');
    await edited(tester);
    await until(tester, () => left().isEmpty);
    Uint8List shown() => tester.widget<StoryPicture>(find.byType(StoryPicture)).bytes;
    final before = shown();
    await choose(tester, two, how: 'Camera');
    await until(tester, () => left().isEmpty && !identical(shown(), before));
    await tester.tap(find.byTooltip('Share story'));
    await until(tester, () => api.posted.length == 2);
    for (final (i, story) in api.posted.indexed) {
      final sent = img.decodeImage(story.bytes)!;
      expect(math.max(sent.width, sent.height), lessThanOrEqualTo(2048));
      expect(sent.getPixel(9, 9).r, closeTo(i * 255, 6));
      expect((story.type.startsWith('image/'), story.file), (true, false));
    }
    await close(tester, state);
    expect(left(), isEmpty);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
}
