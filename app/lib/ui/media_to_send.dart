// Pictures and videos picked, pasted or dropped, made ready to send: pictures are made smaller, and a video goes as it
// is (up to 250 MB; the server makes it smaller).
import 'dart:typed_data';

import 'package:image_picker/image_picker.dart' show XFile;

import '../api.dart';
import '../pictures.dart';
import '../sending_video.dart';
import 'video_view.dart';

Never _tooBig() => throw ApiException(413, 'Videos can be up to 250 MB.');

/// One whose [bytes] are here already.
Future<OutgoingPicture> bytesToSend(Uint8List bytes) async {
  final type = videoTypeOf(bytes);
  if (type == null) return preparePicture(bytes);
  if (bytes.length > maxVideoBytes) _tooBig();
  // Its size from its own header (else wide, as most are).
  final (width, height) = videoSizeOf(bytes) ?? (1280, 720);
  return OutgoingPicture(bytes, type, width, height);
}

/// One in a file. A video is sent from a copy in the app's own files (sending_video.dart), a picture from its bytes.
/// Refused straight away when it's bigger than anything that can be sent, or a GIF bigger than a GIF can be, so it isn't
/// read or copied first.
Future<OutgoingPicture> fileToSend(XFile file) async {
  if (await file.length() > maxVideoBytes) _tooBig();
  final video = await SendingVideo.take(file.path);
  if (video == null) return bytesToSend(await readPicture(file) ?? (throw pictureTooBig()));
  final (width, height) = await videoSizeIn(video.length, video.read) ?? (1280, 720);
  return OutgoingPicture.file(video, width, height);
}
