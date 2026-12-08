import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

import 'api.dart' show ApiException, maxVideoBytes;

/// Pictures pasted (Ctrl+V) or dropped onto the website go to [onPictures], with how many other files came with
/// them, while [wanted] says so. Pasted words win over a picture that comes with them (copying from Word puts both
/// on the clipboard). [onDrop] hears every drop, so a "drop here" sign can go away. Other files go to [onFiles] (to be
/// sent as files) when it's given, else they're only counted. Returns what stops listening.
void Function() listenForBrowserPictures({
  required bool Function() wanted,
  required void Function(List<Future<Uint8List>> pictures, int others) onPictures,
  required void Function() onDrop,
  void Function(List<({String name, int size, Future<Uint8List> bytes})> files)? onFiles,
}) {
  final others = <({String name, int size, Future<Uint8List> bytes})>[];
  (List<Future<Uint8List>>, int) picturesIn(web.DataTransfer? data) {
    final pictures = <Future<Uint8List>>[];
    others.clear();
    final files = data?.files;
    for (var i = 0; i < (files?.length ?? 0); i++) {
      final file = files!.item(i);
      if (file == null) continue;
      if (file.type.startsWith('video/') && file.size > maxVideoBytes) {
        pictures.add(Future.error(ApiException(413, 'Videos can be up to 250 MB.')));
      } else if (file.type.startsWith('image/') || file.type.startsWith('video/')) {
        pictures.add(file.arrayBuffer().toDart.then((buffer) => buffer.toDart.asUint8List()));
      } else {
        others.add((
          name: file.name,
          size: file.size,
          // Not read when it's too big to send (the app says so from its size).
          bytes: file.size > 25 * 1024 * 1024
              ? Future.value(Uint8List(0))
              : file.arrayBuffer().toDart.then((buffer) => buffer.toDart.asUint8List()),
        ));
      }
    }
    return (pictures, onFiles == null ? others.length : 0);
  }

  final paste = ((web.ClipboardEvent event) {
    final data = event.clipboardData;
    if (data == null || data.getData('text/plain').trim().isNotEmpty) return;
    final (pictures, counted) = picturesIn(data);
    final files = onFiles == null ? const <({String name, int size, Future<Uint8List> bytes})>[] : [...others];
    if ((pictures.isEmpty && files.isEmpty) || !wanted()) return;
    event.preventDefault();
    if (pictures.isNotEmpty) onPictures(pictures, counted);
    if (files.isNotEmpty) onFiles?.call(files);
  }).toJS;
  final drop = ((web.DragEvent event) {
    onDrop();
    final (pictures, counted) = picturesIn(event.dataTransfer);
    final files = onFiles == null ? const <({String name, int size, Future<Uint8List> bytes})>[] : [...others];
    if ((pictures.isEmpty && counted == 0 && files.isEmpty) || !wanted()) return;
    event.preventDefault();
    if (pictures.isNotEmpty || counted > 0) onPictures(pictures, counted);
    if (files.isNotEmpty) onFiles?.call(files);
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
