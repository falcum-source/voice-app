import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:destinova/e2ee.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('attachments use the same authenticated packet across worker and inline paths', () async {
    final pair = await X25519().newKeyPair();
    final public = base64Encode((await pair.extractPublicKey()).bytes);
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({
      'e2ee.key': jsonEncode({'private': base64Encode(await pair.extractPrivateKeyBytes()), 'public': public}),
    });
    final e2ee = E2ee(await SharedPreferences.getInstance());
    addTearDown(e2ee.forget);
    e2ee.send = (method, path, [body]) async {
      if (path == '/api/me/keys') {
        return {
          'key': {'publicKey': public},
        };
      }
      if (path == '/api/me/chat-keys') return {'keys': []};
      return {
        'members': [
          {'id': 'me', 'publicKey': public},
        ],
        'version': body?['version'] ?? 0,
        if (body != null)
          'keys': [
            {'version': 1, 'key': body['keys'][0]['key']},
          ],
      };
    };
    await e2ee.start();
    final key = (await e2ee.keyToSend('chat'))!;
    final aes = AesGcm.with256bits();
    final aad = utf8.encode('destinova:chat');
    for (final n in [0, 65508, 65536, 65537, 135791]) {
      final input = Uint8List(n + 11);
      for (var i = 0; i < input.length; i++) {
        input[i] = i * 31;
      }
      final bytes = Uint8List.sublistView(input, 11);
      final sealed = await e2ee.encryptBytes('chat', key, bytes);
      expect(sealed.length, n + 28);
      final packet = SecretBox.fromConcatenation(sealed, nonceLength: 12, macLength: 16);
      expect(await aes.decrypt(packet, secretKey: key.$1, aad: aad), bytes);
      final reference = await aes.encrypt(bytes, secretKey: key.$1, aad: aad);
      expect(await e2ee.openPicture('chat', key.$2, reference.concatenation()), bytes);
      sealed.last ^= 1;
      expect(await e2ee.openPicture('chat', key.$2, sealed), isNull);
    }
  });
}
