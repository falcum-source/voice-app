// A big favourite GIF is shown in the picker by a small copy the server has of it, wherever that has pixels enough. Picked, the
// message shows that copy until the GIF itself is here, which then takes its place.
import 'dart:async';
import 'dart:typed_data';

import 'package:destinova/api.dart';
import 'package:destinova/main.dart';
import 'package:destinova/state.dart';
import 'package:destinova/ui/gif_picker.dart';
import 'package:destinova/ui/link_card.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';

class _State extends Fake implements AppState {}

Uint8List _gif(int width, int height, int red) {
  img.Image frame(int blue) => img.fill(img.Image(width: width, height: height)..frameDuration = 100, color: img.ColorRgb8(red, 0, blue));
  return img.encodeGif(frame(0)..addFrame(frame(40)));
}

String _link(String name) => 'https://here.test/gif/$name.gif';
String _path(String name) => '/api/links/image?u=${Uri.encodeComponent(_link(name))}&s=x';

class _Api extends Api {
  _Api(this.mine) : super('https://here.test');
  final List<FavouriteGif> mine;
  final asked = <String>[];
  final answers = <String, FutureOr<Uint8List?>>{};

  @override
  Future<FavouriteGifs> favouriteGifs() async => FavouriteGifs(const [], mine);
  @override
  Future<(List<Gif>, int?)> gifs(String query, {int offset = 0}) async => (const <Gif>[], null);
  @override
  Future<void> gifEvent(String event, List<String> ids) async {}
  @override
  Future<LinkPreview?> linkPreview(String url) async =>
      LinkPreview(url: url, site: '', image: _path(url.split('/').last.split('.').first), imageOnly: true);
  @override
  Future<Uint8List?> linkImage(String path) async {
    asked.add(path);
    return answers[path];
  }
}

FavouriteGif _big(String name, {int width = 960, int height = 480}) =>
    FavouriteGif(_link(name), _path(name), name, null, tile: GifTile('${_path(name)}&w=480', width, height));

// Until what's shown has its first frame, which is made outside the test's own time.
Future<void> _drawn(WidgetTester tester) async {
  final last = DateTime.now().add(const Duration(minutes: 1));
  while (tester.widget<RawImage>(find.byType(RawImage)).image == null) {
    if (DateTime.now().isAfter(last)) fail('nothing was drawn');
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
    await tester.pump(const Duration(milliseconds: 10));
  }
}

void main() {
  tearDown(LinkCards.instance.clear);

  test('the copy comes with the favourites, on servers that have one', () {
    final gifs = FavouriteGifs.fromJson({
      'folders': <Object>[],
      'gifs': [
        {'url': _link('a'), 'preview': _path('a'), 'title': '', 'folder': null, 'tile': {'path': '/small', 'width': 960, 'height': 540}},
        {'url': _link('b'), 'preview': _path('b'), 'title': '', 'folder': null},
      ],
    }).gifs;
    expect((gifs[0].tile!.path, gifs[0].tile!.width, gifs[0].tile!.height, gifs[0].preview), ('/small', 960, 540, _path('a')));
    expect(gifs[1].tile, isNull);
  });

  Future<List<String>> open(WidgetTester tester, _Api api, {double ratio = 1, void Function(String)? onPick, Widget? beside}) async {
    tester.view.devicePixelRatio = ratio;
    tester.view.physicalSize = Size(536 * ratio, 700 * ratio);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      AppScope(
        state: _State(),
        child: MaterialApp(home: Scaffold(body: beside ?? GifPanel(api: api, onPick: onPick ?? (_) {}))),
      ),
    );
    await tester.pump();
    if (beside == null && find.byType(LinkPicture).evaluate().isEmpty) {
      await tester.tap(find.text('Favourites'));
      await tester.pump();
      await tester.pump();
    }
    return api.asked;
  }

  for (final (ratio, wide) in [(1.0, true), (1.5, true), (1.75, true), (2.0, false)]) {
    testWidgets('at ${ratio}x a wide GIF is shown ${wide ? 'by its copy' : 'itself: its copy would be soft'}', (tester) async {
      final api = _Api([_big('wide'), _big('square', height: 960), FavouriteGif(_link('small'), _path('small'), '', null)]);
      // Three across, 167 points each and 128 high: a GIF twice as wide as high is 256 across there.
      final asked = await open(tester, api, ratio: ratio);
      expect(tester.getSize(find.byType(LinkPicture).first).width, closeTo(166.7, .1));
      expect(asked, [_path('wide') + (wide ? '&w=480' : ''), '${_path('square')}&w=480', _path('small')]);
    });
  }

  testWidgets('a GIF that is here already is shown itself, and one on screen stays what it was', (tester) async {
    final api = _Api([FavouriteGif(_link('new'), _path('new'), '', null), _big('seen')]);
    api.answers[_path('new')] = _gif(96, 48, 200);
    api.answers[_path('seen')] = _gif(96, 48, 200);
    await LinkCards.instance.picture(api, _path('seen'));
    await open(tester, api);
    expect(api.asked, [_path('seen'), _path('new')]);
    // Its copy was made only now.
    api.mine[0] = _big('new');
    await tester.tap(find.text('GIPHY'));
    await tester.pump();
    await tester.tap(find.text('Favourites'));
    await tester.pump();
    await tester.pump();
    expect(api.asked, [_path('seen'), _path('new')]);
  });

  testWidgets('one picked shows its copy in the message until it is here itself', (tester) async {
    final api = _Api([_big('fun')]);
    final (small, whole) = (_gif(48, 24, 90), _gif(960, 480, 200));
    final coming = Completer<Uint8List?>();
    api.answers['${_path('fun')}&w=480'] = small;
    api.answers[_path('fun')] = coming.future;
    String? sent;
    await open(tester, api, onPick: (url) => sent = url);
    await _drawn(tester);
    await tester.tap(find.byType(LinkPicture));
    expect(sent, _link('fun'));
    expect(api.asked, ['${_path('fun')}&w=480', _path('fun')]); // asked for at once

    await open(tester, api, beside: Align(child: LinkCardList(api: api, text: sent!)));
    await tester.pump();
    final image = find.byType(Image);
    Uint8List shown([Finder? at]) => ((tester.widget<Image>(at ?? image).image as ResizeImage).imageProvider as MemoryImage).bytes;
    expect(shown(), small);
    final place = tester.getRect(image);
    expect(place.size, const Size(400, 200)); // the GIF's own shape, not its copy's size
    await _drawn(tester);
    // It opens itself, not its copy, once it's here.
    await tester.tapAt(place.center);
    await tester.pump();
    expect(image, findsOneWidget);

    final element = tester.element(image);
    coming.complete(whole);
    await tester.pump();
    await tester.pump();
    expect(shown(), whole);
    expect(tester.element(image), same(element)); // drawn over it, with nothing in between
    expect(tester.widget<RawImage>(find.byType(RawImage)).image, isNotNull);
    expect(tester.getRect(image), place);
    expect(api.asked, hasLength(2));
    await tester.tapAt(place.center);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(image, findsNWidgets(2));
    expect(shown(image.last), whole);
  });

  testWidgets('one picked that doesn’t come is not kept as its copy', (tester) async {
    final api = _Api([_big('gone')]);
    api.answers['${_path('gone')}&w=480'] = _gif(48, 24, 90);
    await open(tester, api, onPick: (_) {});
    await tester.tap(find.byType(LinkPicture));
    await tester.pump();
    await open(tester, api, beside: LinkCardList(api: api, text: _link('gone'), orElse: const Text('its link')));
    await tester.pumpAndSettle();
    expect(find.text('its link'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('signed out, nothing of a picked one stays', (tester) async {
    final api = _Api([_big('mine')]);
    api.answers['${_path('mine')}&w=480'] = _gif(48, 24, 90);
    api.answers[_path('mine')] = Completer<Uint8List?>().future;
    await open(tester, api);
    await tester.tap(find.byType(LinkPicture));
    LinkCards.instance.clear();
    await open(tester, api, beside: LinkCardList(api: api, text: _link('mine')));
    await tester.pump();
    expect(find.byType(Image), findsNothing);
  });
}
