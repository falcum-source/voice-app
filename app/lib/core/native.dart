import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

typedef _Abi = Pointer<Uint8> Function(Uint32, Pointer<Uint8>, Uint32);
typedef _Call = Pointer<Uint8> Function(int, Pointer<Uint8>, int);

_Call? _load() {
  try {
    if (Platform.isLinux) {
      // The standalone Linux test library needs no Flutter or audio models.
      const path = String.fromEnvironment('DESTINOVA_CORE');
      if (path.isEmpty) return null;
      return DynamicLibrary.open(path).lookupFunction<_Abi, _Call>('destinova_core_v1');
    }
    final lib = Platform.isAndroid ? DynamicLibrary.open('libdestinova_mic.so') : DynamicLibrary.executable();
    return lib.lookupFunction<_Abi, _Call>('destinova_app_v1');
  } on ArgumentError {
    return null; // An older runner or a build without the native library.
  }
}

final _call = _load();

bool get available => _call != null;

Uint32List? run(int op, Uint8List bytes) {
  final call = _call;
  if (call == null) return null;
  final input = call(0, nullptr, bytes.length);
  if (input == nullptr) return null;
  try {
    input.asTypedList(bytes.length).setAll(0, bytes);
    final output = call(op, input, bytes.length);
    if (output == nullptr) return null;
    final size = ByteData.sublistView(output.asTypedList(4)).getUint32(0, Endian.little);
    try {
      return Uint32List.view(Uint8List.fromList((output + 4).asTypedList(size)).buffer);
    } finally {
      call(1, output, size + 4);
    }
  } finally {
    call(1, input, bytes.length);
  }
}
