import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' show PointerDeviceKind;

import 'package:destinova/api.dart';
import 'package:destinova/main.dart';
import 'package:destinova/state.dart';
import 'package:destinova/ui/link_card.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'pump_preview.dart';

class _State extends Fake implements AppState {}

class _Api extends Api {
  _Api(this.bytes, {this.favourites = const []}) : super('http://test');
  final Uint8List? bytes;
  final List<String> favourites;

  @override
  Future<FavouriteGifs> favouriteGifs() async =>
      FavouriteGifs(const [], [for (final url in favourites) FavouriteGif(url, url, '', null)]);

  @override
  Future<LinkPreview?> linkPreview(String url) async =>
      LinkPreview(url: url, site: 'GIPHY', image: '/gif', imageOnly: true);

  @override
  Future<Uint8List?> linkImage(String path) async => bytes;
}

/// A server that signs its pictures' addresses anew at some point: the card given first no longer loads.
class _RestartedApi extends Api {
  _RestartedApi(this.bytes) : super('http://test');
  final Uint8List bytes;
  int cards = 0;

  @override
  Future<LinkPreview?> linkPreview(String url) async =>
      LinkPreview(url: url, site: 'GIPHY', image: cards++ == 0 ? '/gif?s=old' : '/gif?s=new', imageOnly: true);

  @override
  Future<Uint8List?> linkImage(String path) async => path.endsWith('new') ? bytes : null;
}

const _url = 'https://i.giphy.com/media/JIX9t2j0ZTN9S/giphy.gif';

Future<void> _show(WidgetTester tester, Uint8List? bytes) => _showFrom(tester, _Api(bytes));

Future<void> _showFrom(WidgetTester tester, Api api, {int messages = 1}) async {
  await tester.pumpWidget(
    AppScope(
      state: _State(),
      child: MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              for (var i = 0; i < messages; i++) LinkCardList(api: api, text: _url, orElse: const Text(_url)),
            ],
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  if (find.byType(Image).evaluate().isNotEmpty) {
    final image = find.byType(Image).first;
    final provider = tester.widget<Image>(image).image;
    await pumpPreview(tester, provider, allowFailure: true);
    await tester.pumpAndSettle();
  }
}

void main() {
  tearDown(LinkCards.instance.clear);
  final gif = base64Decode(
    'R0lGODdhJQAVAIEAAMgeHgAAAAAAAAAAACwAAAAAJQAVAEAILwABCBxIsKDBgwgTKlzIsKHDhxAjSpxIsaLFixgzatzIsaPHjyBDihxJsqRJkgEBADs=',
  );

  testWidgets('a valid GIF paints without its link', (tester) async {
    await _show(tester, gif);
    expect(tester.widget<RawImage>(find.byType(RawImage)).image, isNotNull);
    expect(find.text(_url), findsNothing);
  });

  testWidgets('a GIF evicted under memory pressure falls back to its link if reloading fails', (tester) async {
    final links = LinkCards.instance;
    addTearDown(() => links.setConstrained(false));
    await _show(tester, gif);
    expect(find.text(_url), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    links.setConstrained(true);
    await links.picture(_Api(Uint8List(4 << 20)), '/other');
    await tester.pump();
    await _show(tester, null);
    expect(find.text(_url), findsOneWidget);
  });

  testWidgets('a GIF whose card is from before the server restarted loads with a new card', (tester) async {
    final api = _RestartedApi(gif);
    await _showFrom(tester, api, messages: 2);
    expect(find.byType(RawImage), findsNWidgets(2));
    expect(tester.widget<RawImage>(find.byType(RawImage).first).image, isNotNull);
    expect(find.text(_url), findsNothing);
    expect(api.cards, 2); // the same GIF twice asks for one new card
  });

  testWidgets('a failed GIF download shows the link', (tester) async {
    await _show(tester, null);
    expect(find.text(_url), findsOneWidget);
  });

  testWidgets('a truncated GIF shows the link', (tester) async {
    await _show(tester, gif.sublist(0, 13));
    expect(find.text(_url), findsOneWidget);
    expect(tester.getSize(find.text(_url)).width, greaterThan(37));
  });

  testWidgets('the next account on the device has its own favourite GIFs', (tester) async {
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    Future<void> hoverFor(Api api) async {
      await mouse.moveTo(const Offset(700, 500));
      await _showFrom(tester, api);
      await mouse.moveTo(tester.getCenter(find.byType(RawImage)));
      await tester.pumpAndSettle();
    }

    await mouse.addPointer(location: const Offset(700, 500));
    await hoverFor(_Api(gif, favourites: [_url]));
    expect(find.byIcon(Icons.star_rounded), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    LinkCards.instance.clear(); // signed out
    await hoverFor(_Api(gif));
    expect(find.byIcon(Icons.star_border_rounded), findsOneWidget);
    LinkCards.instance.clear();
    await hoverFor(_Api(gif, favourites: [_url]));
    expect(find.byIcon(Icons.star_rounded), findsOneWidget);
  });

  test('addresses between marks get their card, hidden ones none', () {
    const a = 'https://example.com/a', b = 'https://example.com/b_c';
    for (final text in ['see **$a**', '_${a}_', '~~$a~~', '__${a}__', '> *$a*', '# **$a**', '>>> More\n- **$a**', a]) {
      expect(LinkCards.linksIn(text), [a], reason: text);
    }
    expect(LinkCards.linksIn('$b **$a** $a'), [b, a]);
    expect(LinkCards.linksIn('**bold** <$a> **<$b>**'), isEmpty);
    expect(LinkCards.linksIn('||$a|| and || $b ||'), isEmpty);
    expect(LinkCards.linksIn('`$a` $b'), [b]);
  });
}
