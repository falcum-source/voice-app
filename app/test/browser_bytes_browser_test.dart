@TestOn('browser')
library;

import 'dart:convert';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:cryptography/dart.dart';
import 'package:destinova/browser_bytes.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:web/web.dart' as web;

void main() {
  final key = List.generate(32, (i) => i * 5 & 255), aad = utf8.encode('destinova:chat');
  final bytes = Uint8List.fromList(List.generate(70001, (i) => (i * 7 + (i >> 12)) & 255));
  // What the apps use where there's no AES of the device's own.
  final app = DartAesGcm.with256bits();

  test('what the browser scrambles is exactly what the apps do, and each opens the other’s', () async {
    final nonce = app.newNonce();
    final box = await app.encrypt(bytes, secretKey: SecretKey(key), nonce: nonce, aad: aad);
    expect(await sealInBrowser(key, aad, nonce, bytes), box.concatenation());
    final opened = await openInBrowser(key, aad, box.concatenation());
    expect(opened.done, isTrue);
    expect(opened.bytes, bytes);
  });

  test('one that was changed, or is for another chat or key, isn’t opened', () async {
    final packet = (await sealInBrowser(key, aad, app.newNonce(), bytes))!;
    for (final at in [0, 100, packet.length - 1]) {
      expect(await openInBrowser(key, aad, Uint8List.fromList(packet)..[at] ^= 1), (done: true, bytes: null));
    }
    expect(await openInBrowser(key, utf8.encode('destinova:other'), packet), (done: true, bytes: null));
    expect(await openInBrowser(List.filled(32, 1), aad, packet), (done: true, bytes: null));
  });

  test('a download comes as it is, and a failed connection is one that uploads go on after', () async {
    final url = web.URL.createObjectURL(web.Blob([bytes.toJS].toJS));
    final got = await fetchBytes('GET', Uri.parse(url), {}, null, const Duration(seconds: 20));
    web.URL.revokeObjectURL(url);
    expect((got.statusCode, got.bodyBytes.length), (200, bytes.length));
    expect(got.bodyBytes, bytes);
    await expectLater(
      fetchBytes('PUT', Uri.parse('http://localhost:1/x'), {}, Uint8List.sublistView(bytes, 5, 90), const Duration(seconds: 20)),
      throwsA(isA<http.ClientException>()),
    );
  });
}
