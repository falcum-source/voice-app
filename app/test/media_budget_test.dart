import 'dart:async';
import 'dart:typed_data';

import 'package:destinova/api.dart';
import 'package:destinova/avatars.dart';
import 'package:destinova/banners.dart';
import 'package:destinova/media_budget.dart';
import 'package:destinova/pictures.dart';
import 'package:destinova/ui/custom_emoji.dart';
import 'package:destinova/ui/link_card.dart';
import 'package:destinova/voice_messages.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

class _Images extends Api {
  _Images() : super('https://memory.invalid');
  final requests = <Completer<Uint8List?>>[];

  @override
  Future<Uint8List?> picture(ChatPicture picture) {
    final request = Completer<Uint8List?>();
    requests.add(request);
    return request.future;
  }

  @override
  Future<Uint8List?> linkImage(String path) async => Uint8List(1000000);
}

void main() {
  test('recency, replacement, buffer views and clearing one owner keep exact byte totals', () {
    final budget = MediaBudget(10);
    final first = Object(), second = Object();
    final dropped = <String>[];
    void keep(Object owner, String key, int size) =>
        budget.keep(owner, key, Uint8List(size), () => dropped.add(key));

    keep(first, 'a', 3);
    keep(second, 'a', 3);
    keep(first, 'b', 4);
    budget.touch(second, 'a');
    keep(first, 'b', 3);
    expect(budget.bytes, 9);
    keep(second, 'c', 4);
    expect(dropped, ['a']);
    expect(budget.bytes, 10);
    budget.clear(first);
    expect(budget.bytes, 7);
    budget.keep(first, 'view', Uint8List.sublistView(Uint8List(100), 0, 1), () => dropped.add('view'));
    expect(dropped, ['a', 'view']);
    expect(budget.bytes, 7);
    budget.resize(4);
    expect(dropped, ['a', 'view', 'a']);
    expect(budget.bytes, 4);
    budget.remove(second, 'c');
    budget.remove(second, 'c');
    expect(budget.bytes, 0);
  });

  void clear() {
    Avatars.instance.clear();
    Banners.instance.forgetPictures();
    Pictures.instance.forget();
    LinkCards.instance.clear();
    VoicePlayer.instance.forgetDownloads();
    iconPictures.clear();
  }

  test('all six download caches share one limit while visible avatars stay usable', () async {
    final api = _Images();
    final avatars = Avatars.instance;
    clear();
    addTearDown(clear);
    final shown = avatars.of('shown');
    void visible() {}
    shown.addListener(visible);
    addTearDown(() => shown.removeListener(visible));
    avatars.put('shown', Uint8List(1000000));
    avatars.put('other', Uint8List(1000000));
    final other = avatars.of('other');
    Banners.instance.put('one', 'v', Uint8List(1000000));
    Pictures.instance.put('photo', Uint8List(1000000));
    await LinkCards.instance.picture(api, 'card');
    VoicePlayer.instance.keep('audio', Uint8List(1000000));
    await iconPictures.load('icon', () async => Uint8List(1000000));
    expect(retainedMedia.bytes, 6000000);
    expect(retainedMedia.limit + decodedImageBytes, 10000000);
    expect(avatars.of('other'), same(other));
    Pictures.instance.put('new', Uint8List(1000000));
    expect(Banners.instance.ready('one', 'v'), isNull);
    expect(other.value, hasLength(1000000));
    expect(shown.value, hasLength(1000000));
    expect(retainedMedia.bytes, 6000000);
    shown.removeListener(visible);
    expect(Pictures.instance.has('photo'), isFalse);
    expect(shown.value, hasLength(1000000));
    shown.addListener(visible);
    expect(retainedMedia.bytes, 5000000);
    clear();
    expect(retainedMedia.bytes, 0);
    expect(shown.value, isNull);
  });

  test('oversized GIFs still display, stale downloads cannot undo replacements and clearing releases files', () async {
    final api = _Images();
    final pictures = Pictures.instance;
    clear();
    addTearDown(clear);
    final photo = ChatPicture('one', 5, 5);
    final old = pictures.load(api, photo);
    expect(pictures.load(api, photo), same(old));
    pictures.put('one', Uint8List(15));
    api.requests.single.complete(Uint8List(30));
    await old;
    expect(pictures.keptBytes, 15);
    expect(retainedMedia.bytes, 15);
    final large = Uint8List(6000001)..setAll(0, 'GIF89a'.codeUnits);
    final displayed = pictures.load(api, ChatPicture('big', 1, 1));
    api.requests.last.complete(large);
    expect(await displayed, same(large));
    expect(pictures.isGif('big'), isTrue);
    expect(pictures.has('big'), isFalse);
    expect(retainedMedia.bytes, 15);
    final lateFile = pictures.load(api, ChatPicture('late', 1, 1));
    pictures.forget();
    api.requests.last.complete(Uint8List(60));
    await lateFile;
    expect(retainedMedia.bytes, 0);
  });

  testWidgets('a mounted icon survives eviction and rebuild, and a new session fetches it again', (tester) async {
    final api = _Images();
    clear();
    addTearDown(clear);
    // Keep platform cache directory discovery inside the widget test clock.
    // A missing directory makes both sessions rely on the supplied fetch.
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => null,
    );
    var loads = 0;
    Widget icon() => iconPicture(
      api, 'same',
      () async {
        loads++;
        return Uint8List(1000000);
      },
      builder: (context, result) => SizedBox(key: ValueKey(result.data?.length)),
    );
    await tester.pumpWidget(icon());
    await tester.pump();
    expect(loads, 1);
    expect(iconPictures.keptBytes, 1000000);
    Pictures.instance.put('photo', Uint8List(5500000));
    expect(iconPictures.keptBytes, 0);
    await tester.pumpWidget(icon());
    expect(find.byKey(const ValueKey<int?>(1000000)), findsOneWidget);
    expect(loads, 1);
    iconPictures.forgetDownloads();
    await tester.pumpWidget(icon());
    expect(find.byKey(const ValueKey<int?>(1000000)), findsOneWidget);
    expect(loads, 1);
    iconPictures.clear();
    await tester.pumpWidget(icon());
    await tester.pump();
    expect(loads, 2);
    await tester.pumpWidget(const SizedBox());
  });
}
