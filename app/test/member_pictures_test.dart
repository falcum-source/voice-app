// The pictures in the member list. Building someone's row is what asks for them again: their profile picture once it's a
// few minutes old, and one that couldn't be had. A row that is kept as it was mustn't leave them as they were.
import 'dart:typed_data' show Uint8List;

import 'package:destinova/api.dart' show Api, ApiException;
import 'package:destinova/avatars.dart' show Avatars;
import 'package:destinova/picture_cache.dart' show cachedPicture;
import 'package:destinova/ui/theme.dart' show Appearance;
import 'package:flutter/foundation.dart' show TargetPlatform;
import 'package:flutter/services.dart' show MethodChannel, PlatformException;
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import 'home_server.dart';

/// Everyone has a picture. The one of `u5` moves, which can't be had.
class _Pictures extends Api {
  _Pictures() : super('https://pictures.invalid', token: 'me');
  final asked = <String>[];
  final _png = img.encodePng(img.Image(width: 8, height: 8));

  @override
  Future<(Uint8List?, String?, bool)?> avatarStill(String username, {String? version}) async {
    asked.add(username);
    return (_png, '1', username.startsWith('person5'));
  }

  @override
  Future<(Uint8List?, String?)?> avatar(String username, {String? version}) async => throw ApiException(0, 'Not now.');
}

void main() {
  // No pictures are kept on this device.
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => throw PlatformException(code: 'none'),
    );
    expect(await cachedPicture('https://home.invalid', 'none'), isNull);
  });
  tearDown(() {
    Appearance.picturesAlwaysMove.value = false;
    Avatars.instance
      ..clear()
      ..api = null;
  });

  testWidgets('a member’s row that is kept still asks for their newer picture, and for what it lacks', (tester) async {
    final server = HomeServer();
    server.member('u3')['activity'] = {'kind': 'playing', 'name': 'Chess', 'since': 1700000000000, 'icon': 'chess'};
    server.member('u4')['customStatus'] = {'text': 'Away', 'customEmoji': '<:wave:abcdefgh>'};
    await withHome(tester, server, (state) async {
      /// The rows built when the app says something that isn't about anyone here.
      Future<int> rows() async {
        final counts = await built({'ListTile'}, () async {
          // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
          state.notifyListeners();
          await frames(tester);
        });
        return counts['ListTile'] ?? 0;
      }

      // Everyone's picture is asked about again once it's five minutes old (here because none is known any more).
      final pictures = _Pictures();
      Avatars.instance
        ..clear()
        ..api = pictures;
      expect(await rows(), 2, reason: 'the one with a game’s icon, and the one with an emoji of a server');
      for (var i = 0; pictures.asked.length < 12 && i < 1000; i++) {
        await frames(tester, 1);
        await tester.runAsync(() => Future<void>.delayed(Duration.zero)); // (this device is looked at first)
      }
      expect(pictures.asked, unorderedEquals([for (var i = 0; i < 12; i++) 'person$i#100$i']));

      // This server doesn't have that icon: it's asked for again whenever the row is built.
      server.asked.clear();
      expect(await rows(), 2);
      expect(server.asked, contains('/api/users/u3/activity-icon'));

      // The same for a profile picture that always moves, and a role's own icon.
      Appearance.picturesAlwaysMove.value = true;
      expect(await rows(), 3, reason: 'person5’s moves');
      (server.group['roles'] as List).cast<Json>().first['iconPicture'] = 'v1';
      server.change();
      await frames(tester);
      expect(await rows(), 4, reason: 'person6 has that role');
    });
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
}
