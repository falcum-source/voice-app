import 'dart:io';

import 'package:destinova/api.dart';
import 'package:destinova/ui/gif_picker.dart';
import 'package:destinova/ui/window_active.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart' show Material, MaterialApp;

class _Giphy extends Api {
  _Giphy(this.from) : super('https://gifs.example.test');
  final String from;
  FavouriteGifs mine = FavouriteGifs.empty;

  Gif gif(String of, int i) => Gif('$of$i', 'GIF', 'https://media.giphy.com/media/$of$i/giphy.gif', '$from/$of$i');

  @override
  Future<(List<Gif>, int?)> gifs(String query, {int offset = 0}) async => (
    [for (var i = offset; i < offset + 24; i++) gif(query.isEmpty ? 'trending' : query, i)],
    offset < 200 ? offset + 24 : null,
  );
  @override
  Future<void> gifEvent(String event, List<String> ids) async {}
  @override
  Future<FavouriteGifs> favouriteGifs() async => mine;
}

void main() {
  tearDown(() => windowActive.value = true);

  testWidgets('GIPHY GIFs seen in the picker go once out of view, all but the ones it opens with', (tester) async {
    HttpOverrides.global = null;
    final moving = img.Image(width: 60, height: 45)..frameDuration = 100;
    moving.addFrame(img.Image(width: 60, height: 45)..frameDuration = 100);
    final file = img.encodeGif(moving);
    final asked = <String>[];
    late HttpServer server;
    await tester.runAsync(() async {
      server = await HttpServer.bind('127.0.0.1', 0);
      server.listen((request) async {
        asked.add(request.uri.path.substring(1));
        request.response.contentLength = file.length;
        request.response.add(file);
        await request.response.close();
      });
    });
    final api = _Giphy('http://127.0.0.1:${server.port}');
    final cache = PaintingBinding.instance.imageCache..clear();
    addTearDown(cache.clear);

    Future<void> settle() async {
      for (var i = 0; i < 100 && (i < 8 || cache.pendingImageCount > 0); i++) {
        await tester.pump(const Duration(milliseconds: 20));
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
      }
    }

    Future<void> open() async {
      await tester.pumpWidget(MaterialApp(home: Material(child: GifPanel(api: api, onPick: (_) {}))));
      await settle();
    }

    Future<void> close() async {
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    }

    ScrollPosition grid() => tester.state<ScrollableState>(find.descendant(of: find.byType(GridView), matching: find.byType(Scrollable))).position;
    int blank() => tester.widgetList<RawImage>(find.descendant(of: find.byType(GridView), matching: find.byType(RawImage))).where((image) => image.image == null).length;

    // Six pages of trending ones, and back up by a page.
    await open();
    final opensWith = asked.toSet();
    while (asked.length < 6 * 24) {
      grid().jumpTo(grid().pixels + 300);
      await settle();
    }
    final sixPages = cache.currentSize;
    final shown = find.byType(RawImage, skipOffstage: false).evaluate().length;
    asked.clear();
    for (var i = 0; i < 3; i++) {
      grid().jumpTo(grid().pixels - 300);
      await tester.pump();
      expect(blank(), 0);
      await settle();
    }
    expect(asked, isEmpty);

    await close();
    expect(cache.currentSize, lessThanOrEqualTo(24));
    expect(cache.liveImageCount, 0);
    // Meanwhile: the first page, the last two scrolled past and the ones shown.
    expect(sixPages, lessThanOrEqualTo(24 + 48 + shown));

    // The next time it opens with them at once.
    await open();
    expect(asked, isEmpty);
    expect(blank(), 0);
    expect(opensWith, isNotEmpty);

    // A search away from them and back again: also still there.
    await tester.tap(find.text('Happy'));
    await tester.pump(const Duration(milliseconds: 400));
    await settle();
    expect(asked, everyElement(startsWith('Happy')));
    asked.clear();
    await tester.tap(find.text('Trending'));
    await tester.pump(const Duration(milliseconds: 400));
    await settle();
    expect(asked, isEmpty);

    // Last on your favourites: the picker opens on those again, so they stay instead.
    api.mine = FavouriteGifs(const [], [
      for (var i = 0; i < 60; i++) FavouriteGif(api.gif('mine', i).url, api.gif('mine', i).preview, '', null),
    ]);
    await close();
    await open();
    await tester.tap(find.text('Favourites'));
    await settle();
    expect(asked, isNotEmpty);
    await close();
    expect(cache.currentSize, lessThanOrEqualTo(48));
    asked.clear();
    await open();
    expect(asked.toSet().intersection({for (var i = 0; i < 24; i++) 'mine$i'}), isEmpty);
    await tester.tap(find.text('GIPHY'));
    await settle();
    await close();
    expect(cache.currentSize, lessThanOrEqualTo(24));

    // Also with animations off, where Flutter counts them as still in use once the window has lost the focus.
    tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await open();
    await tester.tap(find.text('Happy'));
    await tester.pump(const Duration(milliseconds: 400));
    await settle();
    windowActive.value = false;
    await settle();
    await close();
    expect(cache.liveImageCount, 0);
    await tester.pump(const Duration(seconds: 16));
    await tester.runAsync(() => server.close(force: true));
  });
}
