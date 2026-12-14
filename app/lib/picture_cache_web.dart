import 'dart:typed_data';

/// The website keeps nothing itself.
Future<(Uint8List, String?)?> cachedPicture(String server, String key, {bool chat = false}) async => null;
Future<void> cachePicture(String server, String key, Uint8List bytes, {String? version, bool chat = false}) async {}
Future<void> uncachePicture(String server, String key, {bool chat = false}) async {}
Future<void> clearChatPictures() async {}
