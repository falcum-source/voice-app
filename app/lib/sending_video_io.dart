import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show TargetPlatform, defaultTargetPlatform;
import 'package:path_provider/path_provider.dart';

import 'api.dart' show ApiException, videoTypeOf;
import 'picked_files_io.dart' show isPickedCopy;
import 'playback_files.dart';

// This run's files start with this. On a computer the live and the test app share the folder: what the other one is
// sending is left alone.
final _run = List.generate(4, (_) => Random.secure().nextInt(1 << 16).toRadixString(16).padLeft(4, '0')).join();
final _files = PlaybackFiles(_folder, RegExp('^$_run-\\d+\\.(mp4|mov|webm|sealed)\$'));
var _made = 0;

/// Signing out: the videos that were being sent, or were about to be, go.
Future<void> clearSendingVideos() => _files.clear();

Future<Directory>? _opened;
Future<Directory> _folder() => _opened ??= () async {
  try {
    final folder = Directory('${(await getTemporaryDirectory()).path}${Platform.pathSeparator}destinova-sending');
    if (await FileSystemEntity.isLink(folder.path)) throw const FileSystemException('Invalid folder for sending');
    await folder.create(recursive: true);
    await _sweep(folder).catchError((Object _) {});
    return folder;
  } catch (_) {
    _opened = null; // tried again next time
    rethrow;
  }
}();

/// Deletes what an app that was closed in the middle of sending left behind. On a phone nothing else can be using it; on
/// a computer the other copy of the app may be, so it goes after a day.
Future<void> _sweep(Directory folder) async {
  final phone = defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS;
  final before = DateTime.now().subtract(const Duration(days: 1));
  final left = RegExp(r'^[0-9a-f]{16}-\d+\.(mp4|mov|webm|sealed)$');
  await for (final entry in folder.list(followLinks: false)) {
    final name = entry.uri.pathSegments.last;
    if (entry is! File || !left.hasMatch(name) || name.startsWith(_run)) continue;
    try {
      if (phone || (await entry.lastModified()).isBefore(before)) await entry.delete();
    } catch (_) {}
  }
}

Future<void> sweepSendingVideos() async {
  final temporary = await getTemporaryDirectory();
  final folder = Directory('${temporary.path}${Platform.pathSeparator}destinova-sending');
  if (await folder.exists()) await _sweep(folder);
}

class SendingVideo {
  SendingVideo._(this._file, this.type, this.length, this._in) : _session = _in.session;

  /// A video already on this device ([file], in the folder of [folder]), to send again: it stays there.
  SendingVideo.kept(File file, String type, int length, PlaybackFiles folder) : this._(file, type, length, folder);

  final File _file;
  final PlaybackFiles _in;
  final int _session;
  bool _own = false;

  /// video/mp4, video/quicktime or video/webm.
  final String type;
  final int length;

  /// Where it is, for Windows' or the phone's own code.
  String get path => _file.path;

  // Whatever forgets one without discarding it: its file goes when the memory does.
  static final _forgotten = Finalizer<String>((path) => File(path).delete().ignore());

  static Future<SendingVideo> _ours(File file, String type) async {
    // A copy can have the date of the video it's from; here it's how long it has been waiting.
    await file.setLastModified(DateTime.now()).catchError((Object _) {});
    final video = SendingVideo._(file, type, await file.length(), _files).._own = true;
    _forgotten.attach(video, file.path, detach: video);
    return video;
  }

  static Future<File> _next(String ending) async =>
      File('${(await _folder()).path}${Platform.pathSeparator}$_run-${_made++}.$ending');

  /// The video in the file at [path], in a file of the app's own: what's sent stays what was chosen. The copy a phone's
  /// picker or camera made becomes it; the person's own file is copied. Null when it isn't a video, or can't be copied
  /// (a full disk): then its bytes are sent.
  static Future<SendingVideo?> take(String path) async {
    File? file;
    try {
      final head = await File(path).openRead(0, 12).fold(BytesBuilder(), (all, part) => all..add(part));
      final type = videoTypeOf(head.takeBytes());
      if (type == null) return null;
      return await _files.access(_files.session, () async {
        file = await _next(switch (type) { 'video/quicktime' => 'mov', 'video/webm' => 'webm', _ => 'mp4' });
        final moved = await isPickedCopy(path) &&
            await File(path).rename(file!.path).then((_) => true, onError: (Object _) => false);
        if (!moved) await copyInParts(File(path), file!);
        return _ours(file!, type);
      });
    } catch (_) {
      await file?.delete().catchError((Object _) => file!);
      return null;
    }
  }

  /// Its bytes from [from] up to [to] (all of it when not given).
  Future<Uint8List> read([int from = 0, int? to]) async {
    Uint8List? bytes;
    try {
      bytes = await _in.access(_session, () async {
        if (from == 0 && to == null) return _file.readAsBytes();
        // Opened for each piece: Windows couldn't delete or move a file that's open.
        final open = await _file.open();
        try {
          await open.setPosition(from);
          return await open.read(to! - from);
        } finally {
          await open.close();
        }
      });
    } catch (_) {}
    if (bytes == null || bytes.length != (to ?? length) - from) {
      throw ApiException(0, 'That picture or video couldn’t be opened.');
    }
    return bytes;
  }

  /// It scrambled by [seal] (from one file to another) for an end-to-end encrypted chat, to discard once it's sent. Null
  /// when that can't be done with files.
  Future<SendingVideo?> sealed(Future<bool> Function(String from, String to) seal) async {
    File? file;
    try {
      final made = await _in.access(_session, () async {
        file = await _next('sealed');
        return await seal(path, file!.path) ? await _ours(file!, 'application/octet-stream') : null;
      });
      if (made != null) return made;
    } catch (_) {}
    await file?.delete().catchError((Object _) => file!);
    return null;
  }

  /// Moves it to [to] now that it's sent.
  Future<File> moveTo(String to) async {
    final moved = await _file.rename(to);
    _own = false;
    _forgotten.detach(this);
    return moved;
  }

  /// It isn't needed any more: sent, taken off the message, or the message was given up.
  void discard() {
    if (!_own) return;
    _own = false;
    _forgotten.detach(this);
    unawaited(_delete());
  }

  Future<void> _delete() async {
    for (final wait in const [0, 2, 30]) {
      if (wait > 0) await Future<void>.delayed(Duration(seconds: wait));
      try {
        await _file.delete();
        return;
      } catch (_) {
        // Windows can't while it's being read (its first frame, a last piece): a moment later. Else the next run does.
        if (!await _file.exists()) return;
      }
    }
  }
}
