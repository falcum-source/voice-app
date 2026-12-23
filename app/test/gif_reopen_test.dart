// GIFs at the end of a chat in the whole app, opened, closed and opened again. (One test: the app's connection for
// pictures stays with the server of the first.)
@TestOn('vm')
library;

import 'dart:convert';
import 'dart:math';

import 'package:destinova/ui/link_card.dart';
import 'package:destinova/ui/theme.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart' show Scaffold;

import 'home_server.dart';

/// Channels that end with [links] GIF links, each with its own number in it.
class _Server extends HomeServer {
  _Server(this.links, {required this.picture}) : super(messages: 20);
  final int links;
  final Uint8List Function(int number) picture;

  late final _all = super.client;
  @override
  MockClient get client => _links;
  late final _links = MockClient((request) async {
    final path = request.url.path;
    if (path == '/api/links/preview') {
      final url = request.url.queryParameters['url']!;
      final image = '/api/links/image?u=${Uri.encodeQueryComponent(url)}&s=1';
      return http.Response(
        jsonEncode({'preview': {'url': url, 'site': 'example.com', 'image': image, 'imageOnly': true}}),
        200,
        headers: {'content-type': 'application/json'},
      );
    }
    if (path == '/api/links/image') {
      final number = RegExp(r'(\d+)\.gif').firstMatch(request.url.queryParameters['u']!)![1]!;
      return http.Response.bytes(picture(int.parse(number)), 200, headers: {'content-type': 'image/gif'});
    }
    final asked = http.Request(request.method, request.url)
      ..headers.addAll(request.headers)
      ..bodyBytes = request.bodyBytes;
    final answer = await http.Response.fromStream(await _all.send(asked));
    final channel = RegExp(r'/channels/c(\d)/messages$').firstMatch(path)?[1];
    if (channel == null || answer.statusCode != 200) return answer;
    final page = jsonDecode(answer.body) as Json;
    final messages = (page['messages'] as List).cast<Json>();
    for (final (i, message) in messages.indexed) {
      message['id'] = 'c$channel-${message['id']}';
      final link = i - messages.length + links;
      if (link >= 0) message['text'] = 'https://example.com/${int.parse(channel) * 10 + link}.gif';
    }
    return http.Response(jsonEncode(page), 200, headers: answer.headers);
  });
}

void main() {
  testWidgets('a chat gone back to has its GIFs at once, the newest one first of all', (tester) async {
    final clip = img.Image(width: 320, height: 180)..frameDuration = 100;
    clip.addFrame(img.fill(img.Image(width: 320, height: 180)..frameDuration = 100, color: img.ColorRgb8(0, 90, 0)));
    final gif = img.encodeGif(clip);
    // As big as one from a phone's own pictures: 9 MB with the decoder's copy and its frames.
    Uint8List picture(int number) => Uint8List(max(4 << 20, gif.length))..setAll(0, gif)..last = number;
    addTearDown(Appearance.instance.reset);
    await withHome(tester, _Server(2, picture: picture), size: const Size(430, 932), whole: true, prefs: {'tutorialPending': false}, (_) async {
      Future<void> settle() async {
        for (var i = 0; i < 60; i++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 4)));
          await tester.pump(const Duration(milliseconds: 16));
        }
      }

      /// Which of the chat's GIFs are there, the newest first.
      List<bool> there() {
        final shown = [
          for (final picture in find.byType(RawImage).evaluate())
            if (picture.findAncestorWidgetOfExactType<LinkCardList>() != null) picture,
        ]..sort((a, b) => tester.getTopLeft(find.byWidget(b.widget)).dy.compareTo(tester.getTopLeft(find.byWidget(a.widget)).dy));
        return [for (final picture in shown) (picture.widget as RawImage).image != null];
      }

      Future<List<bool>> open(String channel) async {
        await tester.tap(find.text(channel).first);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 8));
        final first = there();
        // (decoded in another thread: as long as that takes)
        for (var i = 0; i < 40 && (there().length < 2 || there().contains(false)); i++) {
          await settle();
        }
        expect(there(), [true, true]);
        Navigator.of(tester.element(find.byType(Scaffold).last)).pop();
        await settle();
        return first;
      }

      await settle();
      expect(await open('channel0'), isEmpty);
      expect(await open('channel0'), [true, true]);
      // Through another chat with GIFs: there's room for three of the four.
      expect(await open('channel1'), isEmpty);
      expect(await open('channel0'), [true, false]);
    });
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
}
