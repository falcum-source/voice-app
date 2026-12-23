import 'dart:ffi';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart' show AesGcm, SecretBox, SecretBoxAuthenticationError, SecretKey;
import 'package:ffi/ffi.dart';

typedef _Bytes = Pointer<Uint8>;
typedef _Aes = int Function(_Bytes, _Bytes, int, _Bytes, int, int);
typedef _NativeAes = Int32 Function(_Bytes, _Bytes, UintPtr, _Bytes, UintPtr, Int32);

_Aes? _lookup() {
  try {
    final library = Platform.isAndroid ? DynamicLibrary.open('libdestinova_mic.so') : DynamicLibrary.process();
    return library.lookupFunction<_NativeAes, _Aes>('destinova_attachment_aes_v1');
  } on ArgumentError {
    return null;
  }
}

final _native = _lookup();

/// Runs on the attachment worker. A missing backend falls back to Dart.
/// Authentication failures return a handled result with no plaintext.
(bool, Uint8List?) attachmentAes(Uint8List key, List<int> aad, Uint8List input, {List<int>? nonce}) {
  final native = _native;
  if (native == null || key.length != 32 || aad.isEmpty) return (false, null);
  final seal = nonce != null;
  if (seal && nonce.length != 12) return (false, null);
  final size = input.length + (seal ? 28 : 0);
  if (size < 28) return (true, null);
  return using((arena) {
    final secret = arena<Uint8>(32);
    final binding = arena<Uint8>(aad.length);
    final packet = arena<Uint8>(size);
    final keyBytes = secret.asTypedList(32);
    final bytes = packet.asTypedList(size);
    try {
      keyBytes.setAll(0, key);
      binding.asTypedList(aad.length).setAll(0, aad);
      if (seal) bytes.setAll(0, nonce);
      bytes.setAll(seal ? 12 : 0, input);
      final result = native(secret, binding, aad.length, packet, size, seal ? 1 : 0);
      if (!seal && result == 1) return (true, null);
      if (result != 0) return (false, null);
      return (true, seal ? Uint8List.fromList(bytes) : bytes.sublist(12, size - 16));
    } finally {
      keyBytes.fillRange(0, 32, 0);
      bytes.fillRange(0, size, 0);
    }
  });
}

/// Seals (or opens) one file into another on the attachment worker, in the same format, holding it in memory once. The
/// new file is only written once that has worked, so what's opened has passed its check: true then, false when it
/// can't be opened with this key. The job: key, what it's bound to, from, to, and whether to seal.
Future<bool> attachmentAesFile((Uint8List, List<int>, String, String, bool) job) async {
  final (key, aad, from, to, seal) = job;
  final aes = AesGcm.with256bits();
  final done = _nativeFile(key, aad, from, to, seal ? aes.newNonce() : null);
  if (done != null) return done;
  final input = File(from).readAsBytesSync();
  if (seal) {
    final box = await aes.encrypt(input, secretKey: SecretKey(key), aad: aad);
    _write(to, [for (final part in [box.nonce, box.cipherText, box.mac.bytes]) Uint8List.fromList(part)]);
    return true;
  }
  if (input.length < 28) return false;
  try {
    final plain = await aes.decrypt(
      SecretBox.fromConcatenation(input, nonceLength: 12, macLength: 16, copy: false),
      secretKey: SecretKey(key),
      aad: aad,
    );
    _write(to, [plain is Uint8List ? plain : Uint8List.fromList(plain)]);
    return true;
  } on SecretBoxAuthenticationError {
    return false;
  }
}

/// Null where there's no native code for it: then nothing has been written.
bool? _nativeFile(Uint8List key, List<int> aad, String from, String to, List<int>? nonce) {
  final native = _native;
  if (native == null || key.length != 32 || aad.isEmpty) return null;
  final seal = nonce != null;
  return using((arena) {
    final input = File(from).openSync();
    try {
      final length = input.lengthSync();
      final size = length + (seal ? 28 : 0), start = seal ? 12 : 0;
      if (size < 28) return false;
      final secret = arena<Uint8>(32), binding = arena<Uint8>(aad.length), packet = arena<Uint8>(size);
      final keyBytes = secret.asTypedList(32), bytes = packet.asTypedList(size);
      try {
        keyBytes.setAll(0, key);
        binding.asTypedList(aad.length).setAll(0, aad);
        if (seal) bytes.setAll(0, nonce);
        for (var at = 0; at < length;) {
          final got = input.readIntoSync(bytes, start + at, start + math.min(at + _part, length));
          if (got == 0) throw FileSystemException('The file got shorter', from);
          at += got;
        }
        final result = native(secret, binding, aad.length, packet, size, seal ? 1 : 0);
        if (!seal && result == 1) return false;
        if (result != 0) return null;
        _write(to, [seal ? bytes : Uint8List.sublistView(bytes, 12, size - 16)]);
        return true;
      } finally {
        keyBytes.fillRange(0, 32, 0);
        bytes.fillRange(0, size, 0);
      }
    } finally {
      input.closeSync();
    }
  });
}

const _part = 1 << 20;

/// All of it or nothing.
void _write(String path, List<Uint8List> parts) {
  final file = File(path);
  final out = file.openSync(mode: FileMode.write);
  try {
    for (final part in parts) {
      for (var at = 0; at < part.length; at += _part) {
        // A view of each piece: given a range, dart:io can copy all of it first.
        out.writeFromSync(Uint8List.sublistView(part, at, math.min(at + _part, part.length)));
      }
    }
    out.closeSync();
  } catch (_) {
    try {
      out.closeSync();
    } catch (_) {}
    try {
      file.deleteSync();
    } catch (_) {}
    rethrow;
  }
}
