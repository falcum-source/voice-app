import 'dart:js_interop';
import 'dart:typed_data';

import 'package:audioplayers/audioplayers.dart';
import 'package:web/web.dart' as web;

// The page's blobs of the voice messages played lately, by id.
final _urls = <String, String>{};

Future<void> clearPlaybackVoice() async {
  for (final url in _urls.values) {
    web.URL.revokeObjectURL(url);
  }
  _urls.clear();
}

/// The website records into a blob of its own (see VoiceRecorder): there's no file to name.
Future<String> recordingPath({bool wav = false}) async => '';

/// A finished recording's bytes, from the blob address the recorder gave (null when there's none).
Future<Uint8List?> readRecording(String? path) async {
  if (path == null || path.isEmpty) return null;
  try {
    final response = await web.window.fetch(path.toJS).toDart;
    final buffer = await response.arrayBuffer().toDart;
    return buffer.toDart.asUint8List();
  } catch (_) {
    return null;
  } finally {
    web.URL.revokeObjectURL(path);
  }
}

/// Throws away a recording that won't be sent.
Future<void> dropRecording(String? path) async {
  if (path != null && path.isNotEmpty) web.URL.revokeObjectURL(path);
}

/// Something the player can play voice message [id] from: a blob in the page, made from its [bytes].
Future<Source> voiceSource(String id, Uint8List bytes) async {
  var url = _urls[id];
  if (url == null) {
    final type = bytes.length >= 4 && String.fromCharCodes(bytes.sublist(0, 4)) == 'RIFF' ? 'audio/wav' : 'audio/mp4';
    url = web.URL.createObjectURL(web.Blob([bytes.toJS].toJS, web.BlobPropertyBag(type: type)));
    _urls[id] = url;
    while (_urls.length > 10) {
      web.URL.revokeObjectURL(_urls.remove(_urls.keys.first)!);
    }
  }
  return UrlSource(url);
}
