import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

import 'api.dart' show ApiException;

/// Pictures pasted (Ctrl+V) or dropped onto the website go to [onPictures], with how many other files came with
/// them, while [wanted] says so. Pasted words win over a picture that comes with them (copying from Word puts both
/// on the clipboard). [onDrop] hears every drop, so a "drop here" sign can go away. Returns what stops listening.
void Function() listenForBrowserPictures({
  required bool Function() wanted,
  required void Function(List<Future<Uint8List>> pictures, int others) onPictures,
  required void Function() onDrop,
}) {
  (List<Future<Uint8List>>, int) picturesIn(web.DataTransfer? data) {
    final pictures = <Future<Uint8List>>[];
    var others = 0;
    final files = data?.files;
    for (var i = 0; i < (files?.length ?? 0); i++) {
      final file = files!.item(i);
      if (file == null) continue;
      if (file.type.startsWith('video/') && file.size > 25 * 1024 * 1024) {
        pictures.add(Future.error(ApiException(413, 'Videos can be up to 25 MB.')));
      } else if (file.type.startsWith('image/') || file.type.startsWith('video/')) {
        pictures.add(file.arrayBuffer().toDart.then((buffer) => buffer.toDart.asUint8List()));
      } else {
        others++;
      }
    }
    return (pictures, others);
  }

  final paste = ((web.ClipboardEvent event) {
    final data = event.clipboardData;
    if (data == null || data.getData('text/plain').trim().isNotEmpty) return;
    final (pictures, others) = picturesIn(data);
    if (pictures.isEmpty || !wanted()) return;
    event.preventDefault();
    onPictures(pictures, others);
  }).toJS;
  final drop = ((web.DragEvent event) {
    onDrop();
    final (pictures, others) = picturesIn(event.dataTransfer);
    if ((pictures.isEmpty && others == 0) || !wanted()) return;
    event.preventDefault();
    onPictures(pictures, others);
  }).toJS;
  final options = web.AddEventListenerOptions(capture: true);
  web.window.addEventListener('paste', paste, options);
  web.window.addEventListener('drop', drop, options);
  return () {
    final options = web.EventListenerOptions(capture: true);
    web.window.removeEventListener('paste', paste, options);
    web.window.removeEventListener('drop', drop, options);
  };
}
