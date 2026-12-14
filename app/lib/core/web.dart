import 'dart:js_interop';
import 'dart:typed_data';

@JS('destinovaAppV1')
external JSFunction? get _call;

bool get available => _call != null;

Uint32List? run(int op, Uint8List bytes) {
  final call = _call;
  if (call == null) return null;
  final result = call.callAsFunction(null, op.toJS, bytes.toJS) as JSUint32Array?;
  return result?.toDart;
}
