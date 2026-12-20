import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:destinova/api.dart';
import 'package:destinova/banners.dart';
import 'package:destinova/chat.dart';
import 'package:destinova/pictures.dart';
import 'package:destinova/ui/card_styles.dart';
import 'package:destinova/ui/link_card.dart';
import 'package:destinova/ui/voice_view.dart';
import 'package:destinova/voice.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Images extends Api {
  _Images() : super('http://test');
  final requests = <Completer<Uint8List?>>[];

  @override
  Future<Uint8List?> linkImage(String path) {
    final request = Completer<Uint8List?>();
    requests.add(request);
    return request.future;
  }
}

class _Voice extends Fake implements VoiceController {
  @override
  bool get connecting => false;
  @override
  bool reconnecting = false;
  @override
  int connectionLevel = 3;
  @override
  int ping = 33;
}

void main() {
  testWidgets('stable voice signal skips redraws and updates after a change', (
    tester,
  ) async {
    final voice = _Voice();
    await tester.pumpWidget(
      MaterialApp(home: Material(child: ConnectionSignal(voice))),
    );
    final label = tester.widget<Text>(find.text('33 ms'));
    await tester.pump(const Duration(seconds: 6));
    expect(tester.widget<Text>(find.text('33 ms')), same(label));
    voice.ping = 400;
    voice.connectionLevel = 1;
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('400 ms'), findsOneWidget);
    expect(find.byIcon(Icons.signal_cellular_alt_1_bar), findsOneWidget);
    voice.reconnecting = true;
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('400 ms'), findsNothing);
    expect(find.byTooltip('Connecting…'), findsOneWidget);
  });

  testWidgets(
    'cover thumbnails decode to the box at device density with room for cropping',
    (tester) async {
      final api = _Images();
      addTearDown(LinkCards.instance.forgetPictures);
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(devicePixelRatio: 2),
            child: Center(
              child: SizedBox.square(
                dimension: 76,
                child: LinkPicture(api: api, path: '/test'),
              ),
            ),
          ),
        ),
      );
      // A 37 by 21 GIF needs 268 pixels across to cover a 152 pixel square.
      api.requests.single.complete(
        base64Decode(
          'R0lGODdhJQAVAIEAAMgeHgAAAAAAAAAAACwAAAAAJQAVAEAILwABCBxIsKDBgwgTKlzIsKHDhxAjSpxIsaLFixgzatzIsaPHjyBDihxJsqRJkgEBADs=',
        ),
      );
      await tester.pump();
      await tester.pump();
      final image = tester.widget<Image>(find.byType(Image));
      expect((image.image as ResizeImage).width, 268);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'rapid channel switches see the latest bounded page, even before persistence',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = ChatCache.prefs = await SharedPreferences.getInstance();
      addTearDown(() {
        ChatCache.clear();
        ChatCache.prefs = null;
      });
      final messages = List.generate(50, (i) => i);
      ChatCache.write('a', {
        'messages': [0],
      });
      ChatCache.write('a', {
        'messages': messages,
        'typing': ['friend'],
      });
      ChatCache.trimMemory();
      expect(ChatCache.read('a')!['messages'], messages.skip(10));
      expect(ChatCache.read('a')!['more'], isTrue);
      expect(ChatCache.read('a')!['typing'], isEmpty);
      expect(prefs.containsKey('chatCache.a'), isFalse);
      await tester.pump(const Duration(seconds: 3));
      expect(prefs.containsKey('chatCache.a'), isTrue);
      for (var i = 0; i < 6; i++) {
        ChatCache.write('c$i', {
          'messages': [i],
        });
      }
      await tester.pump(const Duration(seconds: 3));
      ChatCache.trimMemory();
      expect(ChatCache.read('a')!['messages'], messages.skip(10));
      ChatCache.write('a', {
        'messages': [99],
      });
      ChatCache.forget('a');
      ChatCache.write('b', {
        'messages': [42],
      });
      ChatCache.clear();
      await tester.pump(const Duration(seconds: 4));
      for (final id in ['a', 'b', 'c5']) {
        expect(ChatCache.read(id), isNull);
        expect(prefs.containsKey('chatCache.$id'), isFalse);
      }
    },
  );

  test('late image failures cannot discard a replacement and the byte count stays exact', () async {
    final api = _Images();
    final cache = LinkCards.instance;
    addTearDown(cache.forgetPictures);
    final old = cache.picture(api, 'same');
    cache.forgetPictures();
    final fresh = cache.picture(api, 'same');
    api.requests.first.complete(null);
    await old;
    expect(cache.picture(api, 'same'), same(fresh));
    api.requests.last.complete(Uint8List(123));
    await fresh;
    for (var i = 0; i < 60; i++) {
      final picture = cache.picture(api, 'p$i');
      api.requests.last.complete(Uint8List(2));
      await picture;
    }
    expect(Pictures.linkPictureBytes, 120);
    expect(api.requests.length, 62);
    final gif = Uint8List.fromList([...'GIF89a'.codeUnits, 100, 0, 50, 0]);
    expect(cache.dimensions('p', gif), (100, 50));
    expect(cache.dimensions('p', Uint8List.fromList([...gif]..[6] = 80)), (
      80,
      50,
    ));
    expect(cache.sizeOf('p'), (80, 50));
  });

  test('banner replacement, eviction and pressure respect the byte budget', () {
    final cache = Banners.instance;
    addTearDown(cache.forgetPictures);
    cache.put('a', 'v', Uint8List(5 << 20));
    cache.put('a', 'v', Uint8List(2));
    cache.put('b', 'v', Uint8List(3 << 20));
    expect(cache.ready('a', 'v'), hasLength(2));
    cache.put('c', 'v', Uint8List(4 << 20));
    expect(cache.ready('b', 'v'), isNull);
    expect(cache.ready('a', 'v'), hasLength(2));
    cache.forgetPictures();
    cache.put('x', 'v', Uint8List(5));
    cache.put('y', 'v', Uint8List(5 << 20));
    expect(cache.ready('x', 'v'), hasLength(5));
    cache.put('big', 'v', Uint8List(10 << 20));
    expect(cache.ready('big', 'v'), isNull);
    expect(cache.ready('y', 'v'), hasLength(5 << 20));
  });

  testWidgets(
    'one-shot cards stop rebuilding after landing and restart on style changes',
    (tester) async {
      Widget card(CardDecor decor) => StyledCard(
        style: CardStyle('test', 'test', decor: decor),
        banner: const Color(0xff000000),
        child: const SizedBox.expand(),
      );
      for (final decor in [CardDecor.dice, CardDecor.cards, CardDecor.dice]) {
        await tester.pumpWidget(card(decor));
        await tester.pump(const Duration(milliseconds: 100));
        expect(tester.binding.hasScheduledFrame, isTrue);
        await tester.pump(const Duration(seconds: 3));
        await tester.pump(const Duration(milliseconds: 100));
        final painted = tester.widget<CustomPaint>(
          find.byType(CustomPaint).first,
        );
        await tester.pump(const Duration(milliseconds: 100));
        expect(
          tester.widget<CustomPaint>(find.byType(CustomPaint).first),
          same(painted),
        );
      }
    },
  );
}
