// Copying a picture from a chat (Copy in a held message's menu, and on the full picture). It goes on the clipboard as
// a picture (a PNG, which every app and browser takes). An animated GIF on Windows goes as a .gif file instead, so it
// stays animated when pasted (in a chat here, Discord or a folder); elsewhere it's copied as its first frame.
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:pasteboard/pasteboard.dart';

import 'api.dart';
import 'picture_clipboard_stub.dart' if (dart.library.io) 'picture_clipboard_io.dart';
import 'pictures.dart';

/// Puts [bytes] (a picture sent in a chat) on the clipboard.
Future<void> copyPicture(Uint8List bytes) async {
  // The clipboard plugin has no pictures on Linux.
  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.linux) {
    throw ApiException(0, 'Copying pictures isn’t possible here. Save it instead.');
  }
  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.windows && pictureType(bytes) == 'image/gif') {
    await Pasteboard.writeFiles([await copiedGifFile(bytes)]);
    return;
  }
  await Pasteboard.writeImage(await _png(bytes));
}

/// [bytes] as a PNG (a WebP or JPEG, or a GIF's first frame, drawn again).
Future<Uint8List> _png(Uint8List bytes) async {
  if (pictureType(bytes) == 'image/png') return bytes;
  final codec = await ui.instantiateImageCodec(bytes);
  try {
    final image = (await codec.getNextFrame()).image;
    try {
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      if (png == null) throw ApiException(0, 'That picture couldn’t be copied.');
      return png.buffer.asUint8List();
    } finally {
      image.dispose();
    }
  } finally {
    codec.dispose();
  }
}
