// Whether the profile pictures kept on this device are still right is asked about everyone in one request.
@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:destinova/api.dart';
import 'package:destinova/avatars.dart';
import 'package:destinova/picture_cache.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _Api extends Api {
  _Api() : super('https://pictures.invalid', token: 'me');
  final pictures = <String, (Uint8List, String)>{};
  final asked = <Map<String, String?>>[];
  final fetched = <(String, String?)>[];
  bool old = false, down = false;

  void set(String name, int byte) => pictures[name] = (Uint8List.fromList([byte]), '"$byte"');

  @override
  Future<(Uint8List?, String?)?> avatar(String username, {String? version}) async {
    fetched.add((username, version));
    final has = pictures[username];
    return has == null ? (null, null) : has.$2 == version ? null : has;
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

  test('the pictures on this device are checked together, and only the ones that changed fetched', () async {
    final folder = await Directory.systemTemp.createTemp('destinova-test-');
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (_) async => folder.path);
    addTearDown(() async {
      avatars
        ..clear()
        ..api = null;
      messenger.setMockMethodCallHandler(channel, null);
      await folder.delete(recursive: true);
    });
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

  test('signing out or a new picture of your own before the answer leaves nothing of it', () async {
    final api = avatars.api = _Api()..set('ann', 1);
    addTearDown(() => avatars
      ..clear()
      ..api = null);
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
