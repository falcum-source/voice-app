import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

import 'api.dart' show ApiException, maxVideoBytes;
import 'pictures.dart' show maxPictureBytes, pictureTooBig, startsAsGif;

/// Pictures pasted (Ctrl+V) or dropped onto the website go to [onPictures], with how many other files came with
/// them, while [wanted] says so. Pasted words win over a picture that comes with them (copying from Word puts both
/// on the clipboard). [onDrop] hears every drop, so a "drop here" sign can go away. Other files go to [onFiles] (to be
/// sent as files) when it's given, else they're only counted. Returns what stops listening.
void Function() listenForBrowserPictures({
  required bool Function() wanted,
  required void Function(List<Future<Uint8List> Function()> pictures, int others) onPictures,
  required void Function() onDrop,
  void Function(List<({String name, int size, Future<Uint8List> Function() read})> files)? onFiles,
}) {
  // Capture File handles while the transfer is available. Read only when the
  // receiving composer has room and is ready to process the next attachment.
  void receive(web.Event event, web.DataTransfer? data, {required bool dropping}) {
    if (!wanted()) return;
    final pictures = <Future<Uint8List> Function()>[];
    final others = <({String name, int size, Future<Uint8List> Function() read})>[];
    var counted = 0;
    final files = data?.files;
    for (var i = 0; i < (files?.length ?? 0); i++) {
      final file = files!.item(i);
      if (file == null) continue;
      Future<Uint8List> read([web.Blob? part]) async => (await (part ?? file).arrayBuffer().toDart).toDart.asUint8List();
      if (file.type.startsWith('video/') && file.size > maxVideoBytes) {
        pictures.add(() async => throw ApiException(413, 'Videos can be up to 250 MB.'));
      } else if (file.type.startsWith('image/') || file.type.startsWith('video/')) {
        pictures.add(() async {
          // As in fileToSend: a GIF too big to send isn't read first.
          if (file.size > maxPictureBytes && startsAsGif(await read(file.slice(0, 12)))) throw pictureTooBig();
          return read();
        });
      } else if (onFiles != null) {
        others.add((name: file.name, size: file.size, read: read));
      } else {
        counted++;
      }
    }
    if (pictures.isEmpty && others.isEmpty && (!dropping || counted == 0)) return;
    event.preventDefault();
    if (pictures.isNotEmpty || counted > 0) onPictures(pictures, counted);
    if (others.isNotEmpty) onFiles?.call(others);
  }

  final paste = ((web.ClipboardEvent event) {
    final data = event.clipboardData;
    if (data == null || data.getData('text/plain').trim().isNotEmpty) return;
    receive(event, data, dropping: false);
  }).toJS;
  final drop = ((web.DragEvent event) {
    onDrop();
    receive(event, event.dataTransfer, dropping: true);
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
