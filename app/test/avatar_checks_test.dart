// Whether the profile pictures kept on this device are still right is asked about everyone in one request.
@TestOn('vm')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:destinova/api.dart';
import 'package:destinova/avatars.dart';
import 'package:destinova/picture_cache.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as img;

class _Api extends Api {
  _Api() : super('https://pictures.invalid', token: 'me');
  final pictures = <String, (Uint8List, String)>{};
  final asked = <Map<String, String?>>[];
  final fetched = <(String, String?)>[];
  bool old = false, down = false;

  void set(String name, int byte) => pictures[name] = (Uint8List.fromList([byte]), '"$byte"');

  /// First frames of the [pictures] that move, and who was asked for theirs in full.
  final stills = <String, Uint8List>{};
  final whole = <String>[];

  @override
  Future<(Uint8List?, String?)?> avatar(String username, {String? version}) async {
    whole.add(username);
    if (down) throw ApiException.unreachable();
    return pictures[username] ?? (null, null);
  }

  @override
  Future<(Uint8List?, String?, bool)?> avatarStill(String username, {String? version}) async {
    fetched.add((username, version));
    final has = pictures[username], still = stills[username];
    if (has == null) return (null, null, false);
    return has.$2 == version ? null : (still ?? has.$1, has.$2, still != null);
  }

  @override
  Future<Map<String, String?>?> avatarVersions(Map<String, String?> known) async {
    if (old) return null;
    asked.add(Map.of(known));
    if (down) throw ApiException.unreachable();
    return {for (final MapEntry(:key, :value) in known.entries) if (pictures[key]?.$2 != value) key: pictures[key]?.$2};
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final avatars = Avatars.instance;

  const channel = MethodChannel('plugins.flutter.io/path_provider');
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late Directory folder;
  setUpAll(() async => folder = await Directory.systemTemp.createTemp('destinova-test-'));
  setUp(() => messenger.setMockMethodCallHandler(channel, (_) async => folder.path)); // (looked up once)
  tearDown(() {
    avatars
      ..clear()
      ..api = null;
    messenger.setMockMethodCallHandler(channel, null);
  });
  tearDownAll(() => folder.delete(recursive: true));

  Future<void> until(FutureOr<bool> Function() done) async {
    for (var i = 0; i < 2000 && !await done(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(await done(), isTrue);
  }

  test('the pictures on this device are checked together, and only the ones that changed fetched', () async {
    final api = avatars.api = _Api()..set('ann', 1)..set('bob', 2);
    const names = ['Ann', 'bob', 'cid'];

    /// Everyone's picture as the app shows it, once all of them were looked at.
    Future<List<int?>> show() async => [
      for (final picture in await Future.wait(names.map(avatars.still))) picture?.single,
    ];

    /// The app starts again, once what it keeps on the device is written: all there is then is what's kept there.
    Future<void> restart() async {
      Future<bool> written(String name) async {
        final has = api.pictures[name];
        return (await cachedPicture(api.baseUrl, 'avatar:$name'))?.$2 == has?.$2 &&
            (has != null || await cachedPicture(api.baseUrl, 'no avatar:$name') != null);
      }

      for (final name in names) {
        while (!await written(name.toLowerCase())) {
          await Future<void>.delayed(const Duration(milliseconds: 5));
        }
      }
      avatars.clear();
      api.asked.clear();
      api.fetched.clear();
    }

    // Nobody known yet: each is fetched at once, without asking about them first. (In any order: each is fetched as
    // soon as this device was found to have nothing of them.)
    expect(await show(), [1, 2, null]);
    expect(api.asked, isEmpty);
    expect(api.fetched, unorderedEquals([('ann', null), ('bob', null), ('cid', null)]));
    // Still fresh.
    expect(await show(), [1, 2, null]);
    expect(api.fetched, hasLength(3));

    await restart();
    expect(await show(), [1, 2, null]);
    expect(api.asked, [{'ann': '"1"', 'bob': '"2"', 'cid': null}]);
    expect(api.fetched, isEmpty);

    // One changed, one taken down, one new.
    await restart();
    api
      ..set('ann', 11)
      ..set('cid', 3)
      ..pictures.remove('bob');
    expect(await show(), [11, null, 3]);
    expect(api.asked, hasLength(1));
    expect(api.fetched, unorderedEquals([('ann', '"1"'), ('cid', null)]));
    await restart();
    expect(await show(), [11, null, 3]);
    expect(api.asked, [{'ann': '"11"', 'bob': null, 'cid': '"3"'}]);
    expect(api.fetched, isEmpty);

    // Offline, what's here stays. A server from before this is asked about each by itself.
    await restart();
    api.down = true;
    expect(await show(), [11, null, 3]);
    expect(api.fetched, isEmpty);
    await restart();
    api
      ..old = true
      ..set('bob', 22);
    expect(await show(), [11, 22, 3]);
    expect(api.fetched, unorderedEquals([('ann', '"11"'), ('bob', null), ('cid', '"3"')]));

    // Going through a long list, with someone else coming into view at every frame: a few requests, not one each.
    api.old = false;
    final many = [for (var i = 0; i < 40; i++) 'p$i'];
    await Future.wait(many.map(avatars.still));
    for (final name in many) {
      while (await cachedPicture(api.baseUrl, 'no avatar:$name') == null) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
    }
    avatars.clear();
    api.asked.clear();
    final took = Stopwatch()..start(), seen = <Future<Object?>>[];
    for (final name in many) {
      seen.add(avatars.still(name));
      await Future<void>.delayed(const Duration(milliseconds: 25));
    }
    await Future.wait(seen);
    expect(api.asked.length, lessThanOrEqualTo(2 + took.elapsedMilliseconds ~/ 500));
    expect([for (final asked in api.asked) ...asked.keys], unorderedEquals(many));
  });

  Uint8List gif(int red) {
    final clip = img.Image(width: 16, height: 16)..frameDuration = 100;
    img.fill(clip, color: img.ColorRgb8(red, 0, 0));
    for (var i = 1; i < 40; i++) {
      clip.addFrame(img.Image(width: 16, height: 16)..frameDuration = 100);
      img.fill(clip.frames.last, color: img.ColorRgb8(red, i * 5, 0));
    }
    return img.encodeGif(clip);
  }

  test('of a moving picture only the first frame is fetched, and the rest once it plays', () async {
    final moving = gif(10), still = Uint8List.fromList([1, 2, 3]);
    final api = avatars.api = _Api()
      ..pictures['mia'] = (moving, '"m1"')
      ..stills['mia'] = still;
    Future<String?> kept(String key) async => (await cachedPicture(api.baseUrl, key))?.$2;
    expect(await avatars.still('Mia'), still);
    expect(avatars.moves('MIA'), isTrue);
    expect([api.fetched, api.whole], [[('mia', null)], isEmpty]);
    await until(() async => await kept('avatar still:mia') == '"m1"');
    expect(await kept('avatar:mia'), isNull);

    // It plays in two places: fetched once, and kept to play later without fetching it.
    final playing = avatars.playing('mia');
    expect(avatars.playing('Mia'), same(playing));
    await until(() => playing.value != null);
    expect([playing.value, avatars.played('mia'), avatars.of('mia').value, api.whole], [moving, moving, still, ['mia']]);
    await until(() async => await kept('avatar:mia') == '"m1"');
    avatars.forgetUnused();
    expect([avatars.played('mia'), avatars.of('mia').value], [null, null]);
    await until(() => avatars.of('mia').value != null);
    await until(() => avatars.playing('mia').value != null);
    expect([avatars.playing('mia').value, api.whole], [moving, ['mia']]);

    // Another one: what plays is dropped with the still one, also while something shows it, and fetched anew.
    final next = gif(200), shown = avatars.playing('mia');
    void listener() {}
    shown.addListener(listener);
    addTearDown(() => shown.removeListener(listener));
    api
      ..pictures['mia'] = (next, '"m2"')
      ..stills['mia'] = Uint8List.fromList([4]);
    avatars.forgetUnused();
    await until(() => avatars.of('mia').value?.first == 4);
    expect(shown.value, isNull);
    expect(avatars.playing('mia'), same(shown));
    await until(() => shown.value != null);
    expect([shown.value, api.whole], [next, ['mia', 'mia']]);
    // Neither a second download for the picture before it, nor a trace of it.
    await until(() async => await kept('avatar still:mia') == '"m2"' && await kept('avatar:mia') == '"m2"');

    // Now one that keeps still.
    api
      ..pictures['mia'] = (Uint8List.fromList([7]), '"m3"')
      ..stills.remove('mia');
    avatars.forgetUnused();
    await until(() => avatars.of('mia').value?.single == 7);
    expect([avatars.moves('mia'), shown.value], [false, null]);
    await until(() async => await kept('avatar:mia') == '"m3"' && await kept('avatar still:mia') == null);
  });

  test('a moving picture that changed since its first frame came is not played', () async {
    final api = avatars.api = _Api()
      ..pictures['noa'] = (gif(10), '"n1"')
      ..stills['noa'] = Uint8List.fromList([1]);
    expect((await avatars.still('noa'))?.single, 1);
    final next = gif(90);
    api
      ..pictures['noa'] = (next, '"n2"')
      ..stills['noa'] = Uint8List.fromList([2]);
    final playing = avatars.playing('noa'), seen = <Uint8List?>[];
    playing.addListener(() => seen.add(playing.value));
    await until(() => avatars.of('noa').value?.single == 2);
    expect(seen, everyElement(isNull));
    await until(() => avatars.playing('noa').value != null);
    expect(avatars.playing('noa').value, next);
  });

  test('a GIF kept by an older app shows its first frame, and plays, without fetching anything', () async {
    final moving = gif(30);
    final api = avatars.api = _Api()..pictures['old'] = (moving, '"o1"')..stills['old'] = Uint8List.fromList([5]);
    await cachePicture(api.baseUrl, 'avatar:old', moving, version: '"o1"');
    final still = await avatars.still('old');
    expect(img.decodePng(still!)!.getPixel(3, 3).r, 30);
    expect(avatars.moves('old'), isTrue);
    await until(() async => (await cachedPicture(api.baseUrl, 'avatar still:old'))?.$2 == '"o1"');
    avatars.playing('old');
    await until(() => avatars.playing('old').value != null);
    expect([avatars.playing('old').value, api.fetched, api.whole], [moving, isEmpty, isEmpty]);
  });

  test('a server without first frames: the picture itself, as before', () async {
    final moving = gif(30);
    final api = avatars.api = _Api()..pictures['pia'] = (moving, '"p1"');
    avatars.of('pia');
    await until(() => avatars.of('pia').value != null);
    expect([avatars.of('pia').value, avatars.moves('pia')], [moving, false]);
    expect(img.decodePng((await avatars.still('pia'))!)!.getPixel(3, 3).r, 30);
    expect(api.whole, isEmpty);
  });

  test('a new name takes a moving picture along, and a new picture of your own replaces both', () async {
    final moving = gif(30);
    avatars.api = _Api()
      ..pictures['me#1'] = (moving, '"q1"')
      ..stills['me#1'] = Uint8List.fromList([5]);
    await avatars.still('me#1');
    avatars.playing('me#1');
    await until(() => avatars.played('me#1') != null);
    avatars.renamed('Me#1', 'You#1');
    expect([avatars.of('you#1').value?.single, avatars.moves('you#1'), avatars.playing('you#1').value], [5, true, moving]);
    final mine = gif(70);
    avatars.put('You#1', mine);
    expect([avatars.of('you#1').value, avatars.moves('you#1'), avatars.played('you#1')], [mine, false, null]);
    avatars.clear();
    expect([avatars.played('me#1'), avatars.moves('me#1')], [null, false]);
  });

  test('offline, the first frame stays and playing is tried again later, not at every look', () async {
    final api = avatars.api = _Api()..pictures['sue'] = (gif(30), '"s1"')..stills['sue'] = Uint8List.fromList([5]);
    await avatars.still('sue');
    api.down = true;
    for (var i = 0; i < 20; i++) {
      avatars.playing('sue');
      await Future<void>.delayed(const Duration(milliseconds: 2));
    }
    await until(() => api.whole.isNotEmpty);
    expect([avatars.playing('sue').value, avatars.of('sue').value?.single, api.whole.length], [null, 5, 1]);
  });

  test('signing out or a new picture of your own before the answer leaves nothing of it', () async {
    final api = avatars.api = _Api()..set('ann', 1);
    expect((await avatars.still('ann'))?.single, 1);
    avatars.clear();
    final asked = avatars.still('ann');
    avatars.put('ann', Uint8List.fromList([9]));
    await asked;
    expect(avatars.of('ann').value?.single, 9);
    expect(api.fetched.length, lessThanOrEqualTo(2));
  });

  test('a server that does not know this is only asked once', () async {
    final asked = <String>[];
    var status = 200;
    await http.runWithClient(() async {
      final api = Api('https://new.invalid', token: 'me');
      expect(await api.avatarVersions({'ann': '"1"', 'bob': null, 'Zoë#0001': '"3"'}), {'ann': '"2"', 'bob': null});
      expect(await api.avatarVersions({'ann': '"2"'}), {'ann': '"2"', 'bob': null});
      status = 503;
      await expectLater(api.avatarVersions({'ann': '"1"'}), throwsA(isA<ApiException>()));
      status = 404; // Express's own page
      expect(await api.avatarVersions({'ann': '"1"'}), isNull);
      asked.clear();
      expect(await api.avatarVersions({'ann': '"1"'}), isNull);
      expect(asked, isEmpty);
      status = 200;
      api.baseUrl = 'https://other.invalid';
      expect(await api.avatarVersions({'ann': '"1"'}), isNotNull);
    }, () => MockClient((request) async {
      if (request.url.path != '/api/avatars/versions') return http.Response('{}', 200);
      asked.add(request.url.host);
      expect((request.method, request.headers['authorization']), ('POST', 'Bearer me'));
      expect((jsonDecode(request.body) as Map)['versions'], contains('ann'));
      return status == 200
          ? http.Response('{"versions":{"ann":"\\"2\\"","bob":null}}', 200, headers: {'content-type': 'application/json'})
          : http.Response('<pre>Cannot POST /api/avatars/versions</pre>', status, headers: {'content-type': 'text/html'});
    }));
  });
}
