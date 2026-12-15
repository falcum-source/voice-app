import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:destinova/e2ee.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('long push previews are independently authenticated, Unicode-safe and fit APNs', () async {
    final e = E2ee(null);
    final key = (SecretKeyData.random(length: 32), 4);
    final short = await e.encryptMessage('dm', key, 'hello');
    expect(short.keys, unorderedEquals(['cipher', 'enc']));
    final text = '🎵' * 950;
    final message = await e.encryptMessage('dm', key, text);
    final preview = message['previewCipher'] as String;
    expect(preview.length, lessThanOrEqualTo(1700));
    expect(message.toString(), isNot(contains('🎵')));
    expect(message['enc'], 4);
    expect(message['cipher'], isNot(preview));
    final aes = AesGcm.with256bits();
    Future<String> open(String field) async {
      final box = SecretBox.fromConcatenation(
        base64Decode(message[field] as String),
        nonceLength: 12,
        macLength: 16,
      );
      return utf8.decode(
        await aes.decrypt(
          box,
          secretKey: key.$1,
          aad: utf8.encode('destinova:dm'),
        ),
      );
    }

    expect(await open('cipher'), text);
    expect(await open('previewCipher'), '${'🎵' * 300}…');
  });
}
