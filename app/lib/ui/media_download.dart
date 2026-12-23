// Saving pictures and videos sent in a chat: from holding the message (all of an album at once), and from a picture
// or video shown big. Where they go is up to the device (file_saver: a phone's photos, a computer's folder of your
// choosing, the browser's downloads).
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../file_saver.dart';
import '../pictures.dart';
import '../video_source.dart';
import 'theme.dart';

/// What the button says: on a phone they go into its photos, elsewhere they're downloaded.
bool get savesToPhotos =>
    !kIsWeb && (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS);

String get saveMediaLabel => savesToPhotos ? 'Save' : 'Download';

/// Saves [parts] (pictures and videos that have arrived), saying how it went.
Future<void> downloadMedia(BuildContext context, Api api, List<ChatPicture> parts) async {
  if (parts.isEmpty) return;
  final videos = parts.where((p) => p.video).length;
  // A video (or several pictures) takes a moment to download: say it's on its way.
  if (videos > 0 || parts.length > 2) {
    showMessage(context, videos > 0 ? 'Downloading…' : 'Downloading ${parts.length}…');
  }
  final stamp = _stamp(DateTime.now());
  try {
    final message = await saveMedia(parts.length, (i) async {
      final part = parts[i];
      Future<Uint8List> fetch() async =>
          await (part.video ? api.picture(part) : Pictures.instance.load(api, part)) ??
          (throw ApiException(404, 'That ${part.video ? 'video' : 'picture'} is gone.'));
      final kept = part.video ? await keptVideoType(api, part) : null;
      final bytes = kept == null ? await fetch() : null;
      final type = kept ?? (part.video ? videoTypeOf(bytes!) ?? 'video/mp4' : pictureType(bytes!)) ?? 'image/png';
      final name = parts.length == 1 ? 'Destinova $stamp' : 'Destinova $stamp-${i + 1}';
      return (
        name: '$name.${_endings[type] ?? type.split('/').last}',
        type: type,
        kept: kept == null ? null : part.id,
        bytes: () async => bytes ?? await fetch(),
      );
    });
    if (message != null && context.mounted) showMessage(context, message);
  } catch (e) {
    if (context.mounted) {
      showError(context, e is ApiException || e is String ? e : 'That couldn’t be saved.');
    }
  }
}

/// The type of [video] once it's in a file on this device, to be copied from there: it was played or sent here, or it can
/// be downloaded to one. Null where it has to be held in memory (the website, or a network that cuts connections).
Future<String?> keptVideoType(Api api, ChatPicture video) async {
  String? found;
  Future<bool> look() => withKeptVideo(video.id, (_, type) async => found = type).catchError((Object _) => false);
  if (await look() || kIsWeb) return found;
  if (video.enc != null) {
    final sealed = api.sealedVideo(video);
    if (sealed == null) return null;
    try {
      await fetchSealed(video.id, () => api.picture(video), sealed);
    } catch (_) {
      return null; // what's wrong is said when its bytes are asked for
    }
    await look();
    return found;
  }
  final link = await api.videoLink(video.id);
  if (link != null && await fetchVideo(video.id, link)) await look();
  return found;
}

/// Saves a picture already shown (its [bytes]), saying how it went.
Future<void> downloadPicture(BuildContext context, Uint8List bytes) async {
  final type = pictureType(bytes) ?? 'image/png';
  try {
    final message = await saveMedia(
      1,
      (_) async => (
        name: 'Destinova ${_stamp(DateTime.now())}.${_endings[type]}',
        type: type,
        kept: null,
        bytes: () async => bytes,
      ),
    );
    if (message != null && context.mounted) showMessage(context, message);
  } catch (e) {
    if (context.mounted) showError(context, e is String ? e : 'That picture couldn’t be saved.');
  }
}

const _endings = {
  'image/jpeg': 'jpg',
  'image/png': 'png',
  'image/gif': 'gif',
  'image/webp': 'webp',
  'video/mp4': 'mp4',
  'video/quicktime': 'mov',
  'video/webm': 'webm',
};

/// "2026-12-10 14.03.22": a file name's date and time (no colons, which Windows doesn't take in names).
String _stamp(DateTime t) {
  String two(int n) => n.toString().padLeft(2, '0');
  return '${t.year}-${two(t.month)}-${two(t.day)} ${two(t.hour)}.${two(t.minute)}.${two(t.second)}';
}
