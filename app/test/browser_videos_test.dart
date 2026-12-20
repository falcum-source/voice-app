import 'dart:async';
import 'dart:typed_data';

import 'package:destinova/browser_videos.dart';
import 'package:destinova/media_budget.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late BrowserVideos videos;
  late MediaBudget budget;
  late List<String> created, revoked;

  setUp(() {
    budget = MediaBudget(10);
    created = [];
    revoked = [];
    videos = BrowserVideos(
      budget,
      create: (bytes) {
        final url = 'blob:https://video.invalid/${created.length}';
        created.add(url);
        return url;
      },
      revoke: revoked.add,
    );
    addTearDown(videos.clear);
  });

  test('concurrent players share an oversized video until the last player closes', () async {
    var requests = 0;
    final file = Completer<Uint8List>();
    Future<Uint8List> load() {
      requests++;
      return file.future;
    }

    videos.keepSent('upload', Uint8List(20));
    expect(created, isEmpty);
    final first = videos.open('video', load);
    final next = videos.open('video', load);
    file.complete(Uint8List(20));
    final a = (await first)!;
    final b = (await next)!;
    expect(requests, 1);
    expect(created, hasLength(1));
    expect(a.dataSource, b.dataSource);
    await a.dispose();
    await a.dispose();
    budget.resize(0);
    expect(revoked, isEmpty);
    expect(videos.has('video'), isTrue);
    await b.dispose();
    expect(revoked, created);
    expect(videos.has('video'), isFalse);
    expect(budget.bytes, 0);
  });

  test('idle URLs compete with images, but loading and playing a video pins its source', () async {
    videos.keepSent('a', Uint8List(7));
    expect(budget.bytes, 7);
    final player = (await videos.open('a', () => throw StateError('unexpected fetch')))!;
    expect(budget.bytes, 0);
    var dropped = false;
    final owner = Object();
    budget.keep(owner, 'b', Uint8List(8), () => dropped = true);
    expect(revoked, isEmpty);
    await player.dispose();
    expect(dropped, isTrue);
    expect(budget.bytes, 7);
    expect(videos.has('a'), isTrue);
    budget.keep(owner, 'c', Uint8List(5), () {});
    expect(revoked, created);
    expect(budget.bytes, 5);
    expect(videos.has('a'), isFalse);
  });

  test('a previous session cannot revoke or replace a new same-ID video', () async {
    videos.keepSent('a', Uint8List(1));
    final first = (await videos.open('a', () async => null))!;
    final pending = Completer<Uint8List?>();
    final waiting = videos.open('b', () => pending.future);
    videos.clear();
    expect(revoked, [created.first]);
    videos.keepSent('a', Uint8List(2));
    videos.keepSent('b', Uint8List(4));
    pending.complete(Uint8List(9));
    expect(await waiting, isNull);
    await first.dispose();
    expect(budget.bytes, 6);
    expect(revoked, hasLength(1));
    videos.clear();
    expect(budget.bytes, 0);
    expect(revoked, created);
  });

  test('failed loads retry and only six small idle URLs are retained', () async {
    await expectLater(videos.open('0', () => throw StateError('offline')), throwsStateError);
    expect(await videos.open('0', () async => null), isNull);
    final player = (await videos.open('0', () async => Uint8List(1)))!;
    await player.dispose();
    for (var i = 1; i < 10; i++) {
      videos.keepSent('$i', Uint8List(1));
    }
    expect(budget.bytes, 6);
    expect(revoked, created.take(4).toList());
    expect(videos.has('4'), isTrue);
    expect(videos.has('3'), isFalse);
  });
}
