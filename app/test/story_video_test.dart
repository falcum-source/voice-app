import 'dart:convert';
import 'dart:typed_data';

import 'package:destinova/api.dart';
import 'package:destinova/main.dart' show AppScope;
import 'package:destinova/state.dart';
import 'package:destinova/ui/stories.dart';
import 'package:destinova/ui/story_editor.dart';
import 'package:destinova/ui/theme.dart';
import 'package:destinova/ui/video_view.dart' show videoLengthOf;
import 'package:destinova/ui/window_active.dart' show windowShown;
import 'package:flutter/rendering.dart' show RenderParagraph, debugOnProfilePaint;
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player/video_player.dart';

final _picture = base64Decode('R0lGODlhAQABAIAAAAAAAP///ywAAAAAAQABAAACAUwAOw==');

/// An MP4 that only says it's [milliseconds] long.
Uint8List _mp4(int milliseconds, {bool long = false, String brand = 'isom'}) {
  final bytes = Uint8List(16 + 8 + 48);
  final data = ByteData.sublistView(bytes);
  void box(int at, int length, String type) {
    data.setUint32(at, length);
    bytes.setRange(at + 4, at + 8, type.codeUnits);
  }

  box(0, 16, 'ftyp');
  bytes.setRange(8, 12, brand.codeUnits);
  box(16, 56, 'moov');
  box(24, 48, 'mvhd');
  if (long) {
    bytes[32] = 1;
    data.setUint32(52, 600);
    data.setUint32(60, milliseconds * 600 ~/ 1000);
  } else {
    data.setUint32(44, 600);
    data.setUint32(48, milliseconds * 600 ~/ 1000);
  }
  return bytes;
}

class _Clip extends VideoPlayerController {
  _Clip({int seconds = 20}) : super.networkUrl(Uri.parse('https://example.test/story')) {
    value = VideoPlayerValue(duration: Duration(seconds: seconds), size: const Size(720, 1280), isInitialized: true);
  }
  double volume = -1;
  bool looping = false, disposed = false;
  void at(int milliseconds, {bool buffering = false}) =>
      value = value.copyWith(position: Duration(milliseconds: milliseconds), isBuffering: buffering);
  void finish() => value = value.copyWith(position: value.duration, isPlaying: false, isCompleted: true);
  @override
  Future<void> play() async => value = value.copyWith(isPlaying: true);
  @override
  Future<void> pause() async => value = value.copyWith(isPlaying: false);
  @override
  Future<void> setVolume(double level) async => volume = level;
  @override
  Future<void> setLooping(bool value) async => looping = value;
  @override
  Future<void> dispose() async {
    disposed = true;
    await super.dispose();
  }
}

class _Api extends Api {
  _Api() : super('http://test', token: 'first');
  Uint8List? poster = _picture;
  Uint8List Function()? photo;
  final views = <String>[];
  final posted = <(OutgoingPicture, String?, bool)>[];
  @override
  Future<Uint8List?> storyImage(String id, {void Function(String?)? readLayers}) async {
    readLayers?.call(StoryLayer.encode([StoryLayer('text', 'On top')]));
    return photo?.call() ?? poster;
  }

  @override
  Future<void> viewStory(String id) async => views.add(id);
  @override
  Future<void> postStory(OutgoingPicture picture, {String? layers, bool official = false}) async =>
      posted.add((picture, layers, official));
}

void main() {
  final me = User('me', 'me#0001'), friend = User('ari', 'Ari#0001');
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Story story(User author, String id, {bool video = true}) => Story({
    'author': author.id,
    'username': author.username,
    'id': id,
    'seen': 0,
    if (video) 'video': 1,
    'expires': DateTime.now().add(const Duration(hours: 1)).millisecondsSinceEpoch,
  });

  Future<(AppState, _Api)> row(WidgetTester tester, List<Story> stories) async {
    for (final name in ['FlutterWebRTC.Method', 'FlutterWebRTC.Event', 'destinova/files', 'destinova/desktop']) {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        MethodChannel(name),
        (_) async => name == 'FlutterWebRTC.Method' ? {'sources': <Object?>[]} : null,
      );
    }
    final api = _Api();
    final state = AppState(await SharedPreferences.getInstance(), api)
      ..user = me
      ..stories = stories;
    await tester.pumpWidget(AppScope(
      state: state,
      child: MaterialApp(theme: buildTheme(), home: Scaffold(body: StoryRow(state))),
    ));
    return (state, api);
  }

  Future<void> close(WidgetTester tester, AppState state) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 5));
    state.dispose();
  }

  double bar(WidgetTester tester, [int index = 0]) =>
      tester.widgetList<LinearProgressIndicator>(find.byType(LinearProgressIndicator)).elementAt(index).value!;

  /// Opens Ari's stories; [clips] in the order they're asked for (null: one that can't be played).
  Future<void> watch(WidgetTester tester, List<_Clip?> clips) async {
    final asked = <String>[];
    final real = storyVideoOpener;
    storyVideoOpener = (_, story, wanted) async {
      asked.add(story.id);
      final clip = clips[asked.length - 1];
      if (clip == null) throw StateError('unknown format');
      return clip;
    };
    addTearDown(() => storyVideoOpener = real);
    await tester.tap(find.text('Ari'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }

  test('a video says how long it is, a picture or a broken one doesn’t', () {
    expect(videoLengthOf(_mp4(12500)), const Duration(milliseconds: 12500));
    expect(videoLengthOf(_mp4(45000, long: true, brand: 'qt  ')), const Duration(seconds: 45));
    expect(videoLengthOf(_mp4(0)), isNull);
    expect(videoLengthOf(_mp4(5000).sublist(0, 40)), isNull);
    expect(videoLengthOf(_picture), isNull);
    expect(videoLengthOf(Uint8List.fromList([0x1a, 0x45, 0xdf, 0xa3, ...List.filled(60, 0)])), isNull);
  });

  test('pictures and videos go to their own addresses, and a video streams from a link', () async {
    const base = 'https://stories.invalid';
    final asked = <String>[];
    final api = Api(base, token: 't');
    addTearDown(api.networkChanged);
    await http.runWithClient(() async {
      final picture = OutgoingPicture(_picture, 'image/gif', 1, 1);
      final video = OutgoingPicture(_mp4(2000), 'video/mp4', 720, 1280);
      await api.postStory(picture);
      await api.postStory(picture, official: true);
      await api.postStory(video, layers: 'abc');
      await api.postStory(video, official: true);
      expect(await api.storyVideoLink('a'), '$base/api/stories/a/play?u=me');
      expect(await api.storyVideo('a'), isNotNull);
    }, () => MockClient((request) async {
      if (request.url.path == '/api/probe') {
        return request.headers.containsKey('range')
            ? http.Response('piece', 206)
            : http.Response.bytes(Uint8List(48 * 1024), 200, headers: {'content-type': 'application/octet-stream'});
      }
      asked.add('${request.method} ${request.url.path} ${request.headers['x-story-layers'] ?? '-'}');
      return http.Response(jsonEncode({'id': 'a', 'url': '/api/stories/a/play?u=me'}), 200);
    }));
    expect(asked, [
      'POST /api/stories -',
      'POST /api/destinova/stories -',
      'POST /api/stories/videos abc',
      'POST /api/destinova/stories/videos -',
      'GET /api/stories/a/stream -',
      'GET /api/stories/a/video -',
    ]);
    expect(Story({'id': 'a', 'author': 'b', 'username': 'c', 'expires': 0, 'seen': 0, 'mine': 0}).video, isFalse);
    expect(story(me, 'a').video, isTrue);
  });

  testWidgets('a video story plays with its bar, waits while it loads, and goes on when it ends', (tester) async {
    final (state, api) = await row(tester, [story(friend, 'one'), story(friend, 'two')]);
    final first = _Clip(), second = _Clip(seconds: 10);
    await watch(tester, [first, second]);
    expect(find.byType(VideoPlayer), findsOneWidget);
    expect(find.text('On top'), findsOneWidget);
    expect(first.value.isPlaying, isTrue);
    expect(first.volume, 1);
    // Not watched, and the bar at the start, until it really plays.
    await tester.pump(const Duration(seconds: 3));
    expect(bar(tester), 0);
    expect(api.views, isEmpty);
    first.at(100);
    await tester.pump();
    await tester.pump();
    expect(api.views, ['one']);
    await tester.pump(const Duration(seconds: 5));
    expect(bar(tester), closeTo(.25, .02));
    // Loading: the bar waits, and is put right after.
    first.at(5000, buffering: true);
    await tester.pump(const Duration(seconds: 4));
    expect(bar(tester), closeTo(.25, .02));
    first.at(10000);
    await tester.pump();
    expect(bar(tester), closeTo(.5, .02));
    // Longer than a picture stays: it's still this one.
    await tester.pump(const Duration(seconds: 5));
    expect(first.disposed, isFalse);
    first.finish();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(first.disposed, isTrue);
    second.at(100);
    await tester.pump();
    await tester.pump();
    expect(api.views, ['one', 'two']);
    second.finish();
    await tester.pump();
    await tester.pumpAndSettle();
    expect(second.disposed, isTrue);
    expect(find.text('Send message'), findsNothing);
    await close(tester, state);
  });

  testWidgets('holding a video story pauses it, and its sound can be turned off', (tester) async {
    final (state, _) = await row(tester, [story(friend, 'one'), story(friend, 'two')]);
    final first = _Clip(), second = _Clip();
    await watch(tester, [first, second]);
    first.at(100);
    await tester.pump();
    final finger = await tester.startGesture(tester.getCenter(find.byType(VideoPlayer)));
    await tester.pump(const Duration(seconds: 1));
    expect(first.value.isPlaying, isFalse);
    final held = bar(tester);
    await tester.pump(const Duration(seconds: 5));
    expect(bar(tester), held);
    await finger.up();
    await tester.pump();
    expect(first.value.isPlaying, isTrue);
    // Off for the next one too.
    await tester.tap(find.byTooltip('Mute'));
    await tester.pump();
    expect(first.volume, 0);
    first.finish();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(second.volume, 0);
    await tester.tap(find.byTooltip('Unmute'));
    await tester.pump();
    expect(second.volume, 1);
    // Closing stops it.
    await tester.tap(find.byTooltip('Close'));
    await tester.pump();
    expect(second.value.isPlaying, isFalse);
    await tester.pumpAndSettle();
    expect(second.disposed, isTrue);
    await close(tester, state);
  });

  testWidgets('only the bar of the story on screen moves; the ones before are full, the ones after empty', (tester) async {
    final (state, _) = await row(tester, [for (var i = 0; i < 3; i++) story(friend, 's$i')]);
    final clips = [_Clip(), _Clip(), _Clip()];
    await watch(tester, clips);
    List<double> bars() => [for (var i = 0; i < 3; i++) bar(tester, i)];
    clips[0].at(100);
    await tester.pump();
    await tester.pump(const Duration(seconds: 5));
    expect(bars(), [closeTo(.25, .02), 0, 0]);
    // A frame of it moves that bar alone: nothing else is built or drawn again.
    final built = <Widget>[], drawn = <RenderObject>[];
    debugOnRebuildDirtyWidget = (e, _) => built.add(e.widget);
    debugOnProfilePaint = drawn.add;
    try {
      await tester.pump(const Duration(milliseconds: 100));
    } finally {
      debugOnRebuildDirtyWidget = null;
      debugOnProfilePaint = null;
    }
    expect(built.whereType<LinearProgressIndicator>(), hasLength(1));
    expect(drawn, isNotEmpty);
    expect(drawn.whereType<RenderParagraph>(), isEmpty, reason: 'the names and words on it stay as they are');
    final size = tester.getSize(find.byType(VideoPlayer));
    await tester.tapAt(Offset(size.width * .9, 400));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(bars(), [1, 0, 0]);
    clips[1].at(100);
    await tester.pump();
    await tester.pump(const Duration(seconds: 10));
    expect(bars(), [1, closeTo(.5, .02), 0]);
    await tester.tapAt(Offset(size.width * .1, 400));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(bars(), [0, 0, 0]);
    await close(tester, state);
  });

  testWidgets('a video that can’t be played shows its first frame as long as a picture', (tester) async {
    final (state, api) = await row(tester, [story(friend, 'broken'), story(friend, 'stops'), story(friend, 'photo', video: false)]);
    final stops = _Clip();
    await tester.runAsync(() => precacheImage(MemoryImage(_picture), tester.element(find.byType(StoryRow))));
    await watch(tester, [null, stops]);
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump();
    await tester.pump();
    expect(find.byType(VideoPlayer), findsNothing);
    expect(find.text('On top'), findsOneWidget);
    expect(api.views, ['broken']);
    await tester.pump(const Duration(seconds: 3));
    expect(bar(tester), closeTo(.5, .05));
    await tester.pump(const Duration(seconds: 4));
    await tester.pump(const Duration(milliseconds: 50));
    // One that breaks off part way: the same.
    stops.at(200);
    await tester.pump();
    await tester.pump();
    expect(api.views, ['broken', 'stops']);
    stops.value = const VideoPlayerValue.erroneous('network');
    await tester.pump();
    expect(find.byType(VideoPlayer), findsNothing);
    expect(find.byType(StoryVideo), findsOneWidget);
    await tester.pump(const Duration(seconds: 7));
    await tester.pump();
    expect(find.byType(StoryVideo), findsNothing);
    expect(find.byTooltip('Mute'), findsNothing); // the picture after it has no sound
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    await close(tester, state);
  });

  testWidgets('a picture’s time stands still while the app is in the background', (tester) async {
    final (state, api) = await row(tester, [story(friend, 'one', video: false), story(friend, 'two', video: false)]);
    addTearDown(() => windowShown.value = true);
    await watch(tester, []);
    for (var i = 0; i < 100 && api.views.isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump();
    }
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    final before = bar(tester);
    expect(before, inExclusiveRange(.2, .5));
    windowShown.value = false;
    await tester.pump(const Duration(seconds: 30));
    expect((bar(tester), bar(tester, 1)), (before, 0));
    windowShown.value = true;
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    expect(bar(tester), closeTo(before + 1 / 3, .02));
    // Held while away: it waits for the finger too.
    final finger = await tester.startGesture(tester.getCenter(find.byType(StoryPicture)));
    await tester.pump(const Duration(seconds: 1));
    final held = bar(tester);
    windowShown.value = false;
    windowShown.value = true;
    await tester.pump(const Duration(seconds: 3));
    expect(bar(tester), held);
    await finger.up();
    await tester.pump();
    await tester.pump(const Duration(seconds: 6));
    expect(bar(tester), 1); // on to the next one
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    await close(tester, state);
  });

  testWidgets('a video that stumbles near its end is not cut short', (tester) async {
    final (state, _) = await row(tester, [story(friend, 'one'), story(friend, 'two')]);
    final first = _Clip(seconds: 10), second = _Clip();
    await watch(tester, [first, second]);
    first.at(9000);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1200)); // the bar is done
    first.at(9200); // the video is not: it stuttered
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1000));
    first.at(9500);
    await tester.pump(const Duration(milliseconds: 600)); // longer than the first wait
    expect(first.disposed, isFalse);
    first.finish();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(first.disposed, isTrue);
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    await close(tester, state);
  });

  testWidgets('a big story picture is decoded for the window, and gone once you’ve moved on', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final cache = PaintingBinding.instance.imageCache;
    final (state, api) = await row(tester, [for (final id in ['one', 'two']) story(friend, id, video: false)]);
    // As from the server: other bytes each time it's asked.
    final photo = img.encodeJpg(img.Image(width: 2048, height: 1536));
    api.photo = () => Uint8List.fromList(photo);
    Future<void> shown() async {
      for (var i = 0; i < 100 && (i < 3 || cache.pendingImageCount > 0); i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump();
      }
    }

    cache.clear();
    final before = cache.currentSize;
    await watch(tester, []);
    await shown();
    expect(api.views, ['one']);
    // Twice the 450 pixels the canvas can be wide, and its blurred copy.
    final picture = tester.widgetList<RawImage>(find.descendant(of: find.byType(StoryPicture), matching: find.byType(RawImage))).last;
    expect((picture.image!.width, picture.image!.height), (960, 720));
    expect(cache.currentSize, before + 2);
    expect(cache.currentSizeBytes, lessThan(3 << 20));
    await tester.tapAt(const Offset(900, 400));
    await tester.pump();
    await shown();
    expect(api.views, ['one', 'two']);
    expect(cache.currentSize, before + 2);
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    expect(find.byType(StoryPicture), findsNothing);
    expect(cache.currentSize, before);
    await close(tester, state);
  });

  testWidgets('a chosen video plays in the editor and is shared as it is; a long one is refused', (tester) async {
    final (state, api) = await row(tester, []);
    final realPicker = storyPicturePicker, realClip = storyClipOpener;
    addTearDown(() {
      storyPicturePicker = realPicker;
      storyClipOpener = realClip;
    });
    var next = _mp4(45000);
    final asked = <(bool, bool)>[];
    storyPicturePicker = (_, {bool camera = false, bool video = false}) async {
      asked.add((camera, video));
      return OutgoingPicture(next, videoTypeOf(next)!, 720, 1280);
    };
    final clip = _Clip();
    storyClipOpener = (_) async => clip;
    Future<void> choose(String what) async {
      await tester.tap(find.text('Your story'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(what));
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
    }

    await choose('Choose a picture or video');
    expect(find.textContaining('up to 30 seconds. Choose a shorter one'), findsOneWidget);
    expect(find.byType(StoryEditor), findsNothing);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();

    next = _mp4(30400); // cameras stop a moment late
    await choose('Film a video');
    expect(asked, [(false, false), (true, true)]);
    expect(find.byType(StoryEditor), findsOneWidget);
    expect(find.byType(VideoPlayer), findsOneWidget);
    expect((clip.looping, clip.value.isPlaying), (true, true));
    await tester.tap(find.byTooltip('Share story'));
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    final (sent, layers, official) = api.posted.single;
    expect((sent.type, layers, official), ('video/mp4', null, false));
    expect(sent.bytes, same(next));
    expect(clip.disposed, isTrue);
    await tester.pump(const Duration(seconds: 10));
    await close(tester, state);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets('a video this device can’t play can still be shared', (tester) async {
    final real = storyClipOpener;
    addTearDown(() => storyClipOpener = real);
    storyClipOpener = (_) async => throw StateError('unknown format');
    final video = _mp4(5000, brand: 'qt  ');
    StoryDraft? shared;
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () async => shared = await Navigator.push<StoryDraft>(
            context, MaterialPageRoute(builder: (_) => StoryEditor(OutgoingPicture(video, 'video/quicktime', 720, 1280)))),
          child: const Text('Start'),
        ),
      ),
    ));
    await tester.tap(find.text('Start'));
    await tester.pumpAndSettle();
    expect(find.textContaining('you can still share it'), findsOneWidget);
    await tester.tap(find.byTooltip('Share story'));
    await tester.pumpAndSettle();
    expect(shared?.picture.bytes, same(video));
  });
}
