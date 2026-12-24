import 'dart:js_interop';
import 'dart:typed_data';

import 'package:image_picker/image_picker.dart' show XFile;
import 'package:web/web.dart' as web;

/// How [file] starts: the first piece the browser gives of it (XFile's own openRead has it copy the whole file first).
/// Nothing when it doesn't give it that way.
Future<Uint8List> startOf(XFile file) async {
  try {
    final reader = (await web.window.fetch(file.path.toJS).toDart).body!.getReader() as web.ReadableStreamDefaultReader;
    final piece = (await reader.read().toDart).value as JSUint8Array;
    await reader.cancel().toDart;
    return piece.toDart;
  } catch (_) {
    return Uint8List(0);
  }
}

Future<void> dropPicked(Iterable<String> paths) async {}
Future<void> sweepTemporaryFiles() async {}
