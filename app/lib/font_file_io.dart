import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';

/// The biggest font file the app keeps.
const maxOwnFontBytes = 8 << 20;

Future<File> _file() async =>
    File('${(await getApplicationSupportDirectory()).path}${Platform.pathSeparator}own-font.bin');

/// The font file you picked, or null for none (or when it can't be read).
Future<Uint8List?> readOwnFont() async {
  try {
    final file = await _file();
    return await file.exists() ? await file.readAsBytes() : null;
  } catch (_) {
    return null;
  }
}

/// Keeps [bytes] as your font file; null deletes it.
Future<void> writeOwnFont(Uint8List? bytes) async {
  final file = await _file();
  if (bytes == null) {
    if (await file.exists()) await file.delete();
    return;
  }
  await file.parent.create(recursive: true);
  await file.writeAsBytes(bytes, flush: true);
}
