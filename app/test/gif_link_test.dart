import 'dart:convert';
import 'dart:typed_data';

import 'package:destinova/api.dart';
import 'package:destinova/main.dart';
import 'package:destinova/state.dart';
import 'package:destinova/ui/link_card.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _State extends Fake implements AppState {}

class _Api extends Api {
  _Api(this.bytes) : super('http://test');
  final Uint8List? bytes;

  @override
  Future<LinkPreview?> linkPreview(String url) async =>
      LinkPreview(url: url, site: 'GIPHY', image: '/gif', imageOnly: true);

  @override
  Future<Uint8List?> linkImage(String path) async => bytes;
}

const _url = 'https://i.giphy.com/media/JIX9t2j0ZTN9S/giphy.gif';

Future<void> _show(WidgetTester tester, Uint8List? bytes) async {
  await tester.pumpWidget(
    AppScope(
      state: _State(),
      child: MaterialApp(
        home: Scaffold(
          body: LinkCardList(
            api: _Api(bytes),
            text: _url,
            orElse: const Text(_url),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  if (find.byType(Image).evaluate().isNotEmpty) {
    final image = find.byType(Image);
    final provider = tester.widget<Image>(image).image;
    await tester.runAsync(
      () => precacheImage(provider, tester.element(image), onError: (_, _) {}),
    );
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

  testWidgets('a failed GIF download shows the link', (tester) async {
    await _show(tester, null);
    expect(find.text(_url), findsOneWidget);
  });

  testWidgets('a truncated GIF shows the link', (tester) async {
    await _show(tester, gif.sublist(0, 13));
    expect(find.text(_url), findsOneWidget);
    expect(tester.getSize(find.text(_url)).width, greaterThan(37));
  });
}
