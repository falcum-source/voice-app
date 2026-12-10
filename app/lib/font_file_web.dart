import 'dart:convert';
import 'dart:typed_data';

import 'package:shared_preferences/shared_preferences.dart';

/// The biggest font file the website keeps (the browser's storage holds about 5 MB for the whole site).
const maxOwnFontBytes = 2 << 20;

const _key = 'appearance.ownFontData';

/// The font file you picked, or null for none (or when it can't be read).
Future<Uint8List?> readOwnFont() async {
  try {
    final data = (await SharedPreferences.getInstance()).getString(_key);
    return data == null ? null : base64Decode(data);
  } catch (_) {
    return null;
  }
}

/// Keeps [bytes] as your font file; null deletes it.
Future<void> writeOwnFont(Uint8List? bytes) async {
  final prefs = await SharedPreferences.getInstance();
  if (bytes == null) {
    await prefs.remove(_key);
  } else if (!await prefs.setString(_key, base64Encode(bytes))) {
    throw Exception('The browser has no room for it.');
  }
}
