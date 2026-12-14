import 'dart:js_interop';
import 'dart:math';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

export 'gif_palette_stub.dart' show withGifCanvas;

@JS('WebAssembly.compile')
external JSPromise<JSObject> _compile(JSArrayBuffer bytes);

@JS('WebAssembly.Instance')
extension type _Instance._(JSObject _) implements JSObject {
  external _Instance(JSObject module);
  external _Exports get exports;
}

extension type _Exports._(JSObject _) implements JSObject {
  external _Memory get memory;
  external int palette();
  external int input();
  external int output();
  @JS('map_pixels')
  external void mapPixels(int count, int channels);
}

extension type _Memory._(JSObject _) implements JSObject {
  external JSArrayBuffer get buffer;
}

@JS('Uint8Array')
extension type _Bytes._(JSUint8Array _) implements JSUint8Array {
  external _Bytes(JSArrayBuffer buffer, int start, int length);
  external void set(JSUint8Array bytes);
}

// Cache only compiled code. An export's memory is collectible when it ends.
JSObject? _module;
Future<void>? _loading;
Future<void> prepareGifMapper() => _loading ??= _load().timeout(const Duration(milliseconds: 500), onTimeout: () {});

Future<void> _load() async {
  try {
    final response = await web.window.fetch('gif-palette-v1.wasm'.toJS).toDart;
    if (response.ok) _module = await _compile(await response.arrayBuffer().toDart).toDart;
  } catch (_) {
    // Offline, older site or WebAssembly disabled. Use package:image.
  }
}

T withGifMapper<T>(Uint8List palette, T Function(void Function(Uint8List, Uint8List, int)? map) encode) {
  final module = _module;
  if (module == null || palette.length < 765) return encode(null);
  const chunk = 4096;
  final _Exports mapper;
  final _Bytes input, output;
  try {
    mapper = _Instance(module).exports;
    final buffer = mapper.memory.buffer;
    _Bytes(buffer, mapper.palette(), 765).set(Uint8List.sublistView(palette, 0, 765).toJS);
    input = _Bytes(buffer, mapper.input(), chunk * 4);
    output = _Bytes(buffer, mapper.output(), chunk);
  } catch (_) {
    return encode(null);
  }
  return encode((src, dst, channels) {
    if ((channels != 3 && channels != 4) || src.length != dst.length * channels) {
      throw ArgumentError('Expected packed RGB or RGBA pixels.');
    }
    for (var start = 0; start < dst.length; start += chunk) {
      final count = min(chunk, dst.length - start);
      input.set(Uint8List.sublistView(src, start * channels, (start + count) * channels).toJS);
      mapper.mapPixels(count, channels);
      dst.setRange(start, start + count, output.toDart);
    }
  });
}
