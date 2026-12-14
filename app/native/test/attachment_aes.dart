import 'dart:io';
import 'dart:typed_data';
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:destinova/attachment_aes_io.dart';

void check(bool value) {
  if (!value) throw StateError('attachment mismatch');
}

bool same(List<int>? a, List<int> b) {
  if (a == null || a.length != b.length) return false;
  for (var i = 0; i < b.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

Future<void> main() async {
  final rng = Random(81);
  Uint8List bytes(int len) => Uint8List.fromList(List.generate(len, (_) => rng.nextInt(256)));
  final aes = AesGcm.with256bits();
  final key = bytes(32);
  final sk = SecretKey(key);
  final aad = bytes(41);
  for (final n in [0, 1, 15, 16, 17, 4095, 65536, 65537, 1 << 20, 8 << 20]) {
    final src = Uint8List(n);
    for (int i = 0; i < n; i++) {
      src[i] = rng.nextInt(256);
    }
    final nonce = aes.newNonce();
    final d = Stopwatch()..start();
    final expected = (await aes.encrypt(src, secretKey: sk, nonce: nonce, aad: aad)).concatenation();
    final opened = await aes.decrypt(
      SecretBox.fromConcatenation(expected, nonceLength: 12, macLength: 16, copy: false),
      secretKey: sk,
      aad: aad,
    );
    d.stop();
    final r = Stopwatch()..start();
    final (sealed, cipher) = attachmentAes(key, aad, src, nonce: nonce);
    final (handled, plain) = attachmentAes(key, aad, expected);
    r.stop();
    check(sealed && handled && same(cipher, expected) && same(plain, opened) && same(plain, src));
    void reject(Uint8List k, Uint8List a, Uint8List packet) {
      final (ok, result) = attachmentAes(k, a, packet);
      check(ok && result == null);
    }

    reject(bytes(32), aad, expected);
    reject(key, bytes(41), expected);
    reject(key, aad, Uint8List(27));
    for (final index in [0, 12, expected.length - 1]) {
      expected[index] ^= 1;
      reject(key, aad, expected);
      expected[index] ^= 1;
    }
    stdout.writeln('bytes $n Dart ${d.elapsedMicroseconds}us Rust ${r.elapsedMicroseconds}us');
  }
}
