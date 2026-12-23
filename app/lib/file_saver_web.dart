import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

/// What came of saving a file: where it went (null when you cancelled), and what to tell you.
typedef SavedFile = ({String? path, String? message, bool canOpen});

/// A picture or video to save: its file name, its type and its bytes ([kept]: see file_saver_io.dart, never here).
typedef MediaFile = ({String name, String type, String? kept, Future<Uint8List> Function() bytes});

/// Hands [bytes] to the browser as a download named [name]; the browser saves it where it saves downloads.
Future<SavedFile> saveFile(String name, String type, Uint8List bytes) async {
  // Plain bytes, whatever the file says it is: the browser then always saves it, and never opens it in the page.
  final url = web.URL.createObjectURL(
    web.Blob([bytes.toJS].toJS, web.BlobPropertyBag(type: 'application/octet-stream')),
  );
  final link = web.document.createElement('a') as web.HTMLAnchorElement
    ..href = url
    ..download = name
    ..style.display = 'none';
  web.document.body?.append(link);
  link.click();
  link.remove();
  // The browser has started reading it by now; the blob can go a little later.
  Timer(const Duration(minutes: 1), () => web.URL.revokeObjectURL(url));
  return (path: name, message: null, canOpen: false);
}

/// The website can't open files it downloaded.
Future<void> openSavedFile(String path) async {}

/// Pictures and videos from a chat, each fetched by [load] in turn and handed to the browser as a download. The
/// browser shows them as it saves them, so there's nothing to tell you.
Future<String?> saveMedia(int count, Future<MediaFile> Function(int index) load) async {
  for (var i = 0; i < count; i++) {
    final file = await load(i);
    await saveFile(file.name, file.type, await file.bytes());
  }
  return null;
}
