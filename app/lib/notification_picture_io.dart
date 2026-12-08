import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';

var _count = 0;

/// [bytes] (a PNG or JPEG) written to a new temporary file, for a notification; null if it couldn't be.
Future<String?> notificationPictureFile(Uint8List bytes) async {
  try {
    final folder = Directory('${(await getTemporaryDirectory()).path}${Platform.pathSeparator}notification-pictures');
    await folder.create(recursive: true);
    final jpeg = bytes.length > 2 && bytes[0] == 0xff && bytes[1] == 0xd8;
    final name = '${DateTime.now().microsecondsSinceEpoch}-${_count++}.${jpeg ? 'jpg' : 'png'}';
    final file = File('${folder.path}${Platform.pathSeparator}$name');
    await file.writeAsBytes(bytes, flush: true);
    return file.path;
  } catch (_) {
    return null;
  }
}
