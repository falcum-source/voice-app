import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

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
