import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:destinova/e2ee.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('encrypted attachment views round-trip in both workers and reject modified tags', () async {
    final pair = await X25519().newKeyPair();
    final public = base64.encode((await pair.extractPublicKey()).bytes);
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({
      'e2ee.key': jsonEncode({'private': base64.encode(await pair.extractPrivateKeyBytes()), 'public': public}),
    });
    final encryption = E2ee(await SharedPreferences.getInstance());
    addTearDown(encryption.forget);
    encryption.send = (method, path, [body]) async {
      if (path == '/api/me/keys') {
        return {
          'key': {'publicKey': public},
        };
      }
      if (path == '/api/me/chat-keys') return {};
      return {
        'members': [
          {'id': 'me', 'publicKey': public},
        ],
        'version': body == null ? 0 : 1,
        if (body != null)
          'keys': [
            {'version': 1, 'key': body['keys'][0]['key']},
          ],
      };
    };
    await encryption.start();
    final key = (await encryption.keyToSend('chat'))!;
    for (final n in [65536, 262145]) {
      final source = Uint8List(n + 11);
      for (var i = 0; i < source.length; i++) {
        source[i] = i % 251;
      }
      final bytes = Uint8List.sublistView(source, 7, 7 + n);
      final sealed = await encryption.encryptBytes('chat', key, bytes);
      expect(sealed.length, n + 28);
      final opened = await encryption.openPicture('chat', key.$2, sealed);
      expect(opened, bytes);
      sealed.last ^= 1;
      expect(await encryption.openPicture('chat', key.$2, sealed), isNull);
    }
  });
}
