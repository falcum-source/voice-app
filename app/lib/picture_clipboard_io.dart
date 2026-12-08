import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';

/// Saves a GIF being copied with the app's temporary files (where it stays until the next one is copied, so it can
/// still be pasted) and returns its path.
Future<String> copiedGifFile(Uint8List bytes) async {
  final folder = Directory('${(await getTemporaryDirectory()).path}/copied');
  if (await folder.exists()) await folder.delete(recursive: true).catchError((Object _) => folder);
  await folder.create(recursive: true);
  final file = File('${folder.path}/GIF ${DateTime.now().millisecondsSinceEpoch}.gif');
  await file.writeAsBytes(bytes, flush: true);
  return file.path;
}
