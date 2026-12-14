import 'dart:typed_data';

/// Pictures pasted or dropped onto the website (nothing in the apps). Returns what stops listening.
void Function() listenForBrowserPictures({
  required bool Function() wanted,
  required void Function(List<Future<Uint8List> Function()> pictures, int others) onPictures,
  required void Function() onDrop,
  void Function(List<({String name, int size, Future<Uint8List> Function() read})> files)? onFiles,
}) => () {};
