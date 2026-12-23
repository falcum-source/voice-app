import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import 'update_patch.dart';

/// Android's side of installing an update (MainActivity.kt).
const _android = MethodChannel('destinova/updates');

/// Where the update is saved. Android: the app's cache, in the folder MainActivity.kt may hand to Android's installer
/// (res/xml/update_paths.xml).
Future<File> _file() async {
  if (Platform.isAndroid) return File('${(await getTemporaryDirectory()).path}/updates/Destinova-update.apk');
  const test = bool.fromEnvironment('TEST_APP');
  final name = test ? 'DestinovaTestSetup-update.exe' : 'DestinovaSetup-update.exe';
  return File('${Directory.systemTemp.path}${Platform.pathSeparator}$name');
}

Future<String> _sha256Of(File file) async => (await sha256.bind(file.openRead()).first).toString();

/// Downloads the update and checks it is exactly the file the server announced. Returns where it was saved.
/// One downloaded earlier (the person tapped "Later") is used again. One still coming in is waited for: it goes on
/// after its window was closed, and two of them would write to the same file.
/// [stop] ends it with what there is kept for the next time, unless someone waits for it by then who gave none.
Future<String?> download(
  Uri url,
  String sha256Expected,
  void Function(double progress) onProgress, {
  Future<void>? stop,
}) =>
    shareDownload(sha256Expected, onProgress,
        (onProgress, stop) async => downloadApart(await _file(), url, sha256Expected, onProgress,
            stop: stop, installed: await _installedApk()),
        stop: stop);

/// Android: the installed app's APK, which a new one has most of its bytes from (update_patch.dart). Null when Android
/// has it in several files.
Future<File?> _installedApk() async {
  if (!Platform.isAndroid) return null;
  try {
    final path = await _android.invokeMethod<String>('apkPath');
    return path == null ? null : File(path);
  } catch (_) {
    return null;
  }
}

/// Whether a whole update is saved. Which one, only its fingerprint can tell.
Future<bool> isSaved() async => (await _file()).exists();

/// [downloadTo] on a thread of its own: some 60 MB coming in and being checked held up the app's own, which on Android
/// is loading the first chats then.
/// Windows' temp folder is open to every program, so there the file is checked as it is on the disk, right before it's
/// run. Android's is the app's own.
@visibleForTesting
Future<String> downloadApart(
  File file,
  Uri url,
  String sha256Expected,
  void Function(double) onProgress, {
  Future<void>? stop,
  File? installed,
}) async {
  final reports = ReceivePort();
  reports.listen((report) {
    if (report is SendPort) {
      stop?.then((_) => report.send(null));
    } else {
      onProgress(report as double);
    }
  });
  try {
    return await _apart(file.path, url, sha256Expected, reports.sendPort,
        readBack: Platform.isWindows, installed: installed?.path);
  } finally {
    reports.close();
  }
}

/// Apart from [downloadApart], so that nothing of the app's own is sent along.
Future<String> _apart(
  String path,
  Uri url,
  String sha256Expected,
  SendPort reports, {
  required bool readBack,
  required String? installed,
}) =>
    Isolate.run(() async {
      final stop = Completer<void>();
      final stops = ReceivePort()..listen((_) => stop.complete());
      reports.send(stops.sendPort);
      try {
        return await downloadTo(
          File(path), url, sha256Expected, spaced(reports.send),
          readBack: readBack,
          stop: stop.future,
          installed: installed == null ? null : File(installed),
        );
      } finally {
        stops.close();
      }
    }, debugName: 'update');

/// Passes on each whole percent, and on a slow line what came in at least every second: the start's window takes a
/// number that stays the same for a download that's stuck.
@visibleForTesting
void Function(double) spaced(void Function(double) report) {
  final since = Stopwatch()..start();
  int? percent;
  return (progress) {
    final now = (progress * 100).floor();
    if (now == percent && since.elapsedMilliseconds < 1000) return;
    percent = now;
    since.reset();
    report(progress);
  };
}

final _running = <String, _Running>{};

class _Running {
  final listeners = <void Function(double)>[];
  final stop = Completer<void>();
  bool wanted = false; // by someone who doesn't stop it
  late final Future<String> done;
  double? progress;
}

/// Runs [start] for [fingerprint], or joins the one already running for it.
@visibleForTesting
Future<String> shareDownload(
  String fingerprint,
  void Function(double) onProgress,
  Future<String> Function(void Function(double) onProgress, Future<void> stop) start, {
  Future<void>? stop,
}) {
  var running = _running[fingerprint];
  if (running != null && running.stop.isCompleted) {
    // Just being stopped, as nobody waited for it: it goes on as soon as that's done.
    Future<String> again() => shareDownload(fingerprint, onProgress, start, stop: stop);
    return running.done.then((_) => again(), onError: (_) => again());
  }
  if (running == null) {
    final started = running = _running[fingerprint] = _Running();
    started.done = start((progress) {
      started.progress = progress;
      for (final listener in started.listeners) {
        listener(progress);
      }
    }, started.stop.future).whenComplete(() => _running.remove(fingerprint));
  }
  final joined = running;
  if (stop == null) {
    joined.wanted = true;
  } else {
    stop.then((_) {
      if (!joined.wanted && !joined.stop.isCompleted) joined.stop.complete();
    });
  }
  running.listeners.add(onProgress);
  if (running.progress case final progress?) onProgress(progress);
  return running.done;
}

/// A broken download goes on after these waits, one for each try in a row that brought nothing new; then it gives up.
const _waits = [Duration(seconds: 1), Duration(seconds: 2), Duration(seconds: 4)];

/// Keep the last complete installer until its replacement has been fully written and verified.
/// What came in is kept beside it when the connection breaks or the app is closed, and the next try asks only for the
/// rest. A file never gets the installer's name before all of it matched the fingerprint, which is worked out as it
/// comes in, or with [readBack] from the file on the disk.
/// [installed]: the app's own APK, for a new one that has most of its bytes.
Future<String> downloadTo(
  File file,
  Uri url,
  String sha256Expected,
  void Function(double) onProgress, {
  List<Duration> waits = _waits,
  bool readBack = false,
  Future<void>? stop,
  File? installed,
}) async {
  if (await file.exists() && await _sha256Of(file) == sha256Expected) return file.path;
  await file.parent.create(recursive: true);
  final part = await _Part.open(file, sha256Expected, readBack: readBack);
  final client = http.Client();
  final elapsed = Stopwatch()..start();
  // The most there has been of it, and the tries in a row since that didn't add to it.
  var most = part.length;
  var tries = 0;
  var answered = false;
  // Held bytes of more than one connection: a wrong fingerprint can then mean they don't belong together.
  var pieced = false;
  var startedOver = false;
  var stopped = false;
  stop?.then((_) {
    stopped = true;
    client.close(); // an answer being waited for ends now
  });
  Future<void> firstAnswer() async {
    if (!answered) await _clearParts(file, keep: part);
    answered = true;
  }

  Future<void> take(List<int> bytes, int total) async {
    if (stopped) throw const _Refused('Download stopped');
    if (elapsed.elapsed > const Duration(minutes: 10)) throw const _Refused('Download timed out');
    await part.add(bytes);
    if (total > 0) onProgress((part.length / total).clamp(0, 1));
  }

  try {
    // Only what changed since the installed app, unless that went wrong for this one before.
    var patch = installed == null || await part.onlyWhole.exists() ? null : ApkPatch(installed, url, client);
    var patched = false;
    // All of it is there when the app was closed just before the file got its name.
    var complete = part.length > 0 && await part.matches(sha256Expected);
    while (!complete) {
      try {
        if (stopped) throw const _Refused('Download stopped');
        if (patch != null) {
          await patch.addTo(part.length, (bytes, total) async {
            await firstAnswer();
            patched = true;
            await take(bytes, total);
          });
          complete = await part.matches(sha256Expected);
          if (complete) break;
          // Something in the installed app has the same length and checksum but other bytes after all.
          patch = null;
          most = 0;
          await part.wantWhole();
          continue;
        }
        final request = http.Request('GET', url);
        if (part.length > 0) request.headers.addAll({'range': 'bytes=${part.length}-', 'accept-encoding': 'identity'});
        final response = await client.send(request).timeout(Duration(seconds: answered ? 10 : 20));
        final status = response.statusCode;
        final continues = status == 206 && _startsAt(part.length, response);
        if (part.length > 0 && !startedOver && (status == 416 || (status == 206 && !continues))) {
          // What's here isn't the beginning of the file there.
          response.stream.listen(null).cancel().ignore();
          startedOver = true;
          most = 0;
          await part.clear();
          continue;
        }
        if (status != 200 && !continues) throw _Refused('Download answered $status');
        await firstAnswer();
        pieced = continues;
        if (!continues) await part.clear(); // the whole file, also from a server that can't send only the rest
        final length = response.contentLength;
        final total = length == null ? 0 : part.length + length;
        await for (final chunk in response.stream.timeout(const Duration(seconds: 30))) {
          await take(chunk, total);
        }
        if (part.length < total) throw const HttpException('Connection closed while receiving data');
      } catch (e) {
        final patching = patch != null;
        if (patching && (e is CannotPatch || (!answered && !stopped))) {
          debugPrint('$e');
          patch = null; // all of the rest then, from where it is
          continue;
        }
        // The first connection failing is said at once, and trying again doesn't help a full disk.
        if (!answered || stopped || e is _Refused || e is FileSystemException) rethrow;
        tries = part.length > most ? 0 : tries + 1;
        most = math.max(most, part.length);
        if (tries >= waits.length) {
          if (!patching) rethrow;
          patch = null;
          tries = 0;
          continue;
        }
        await Future.any([Future<void>.delayed(waits[tries]), ?stop]);
        continue;
      }
      complete = await part.matches(sha256Expected);
      if (complete) break;
      if (!pieced || startedOver) {
        await part.delete();
        throw const FileSystemException('The downloaded update was damaged');
      }
      startedOver = true;
      most = 0;
      await (patched ? part.wantWhole() : part.clear());
    }
    await part.close();
    final whole = await part.file.rename(file.path);
    await part.forget();
    return whole.path;
  } finally {
    client.close();
    await part.close();
  }
}

/// An answer that asking again won't change.
class _Refused extends HttpException {
  const _Refused(super.message);
}

/// Whether [response] is the rest of the file from byte [start] on, to its end.
bool _startsAt(int start, http.StreamedResponse response) {
  final range = RegExp(r'^bytes (\d+)-(\d+)/(\d+)$').firstMatch(response.headers['content-range']?.trim() ?? '');
  if (range == null) return false;
  final [from, last, total] = [for (var i = 1; i <= 3; i++) int.tryParse(range[i]!) ?? -1];
  final length = response.contentLength;
  return start > 0 && from == start && last >= from && last + 1 == total && (length == null || length == total - from);
}

/// What there is of an update that's still coming in, in a file beside it with its fingerprint in the name. Open from
/// the first byte to the last, so no other program (a virus scanner) can come between two connections.
class _Part {
  _Part(this.file, this.onlyWhole, {required this.readBack});
  File file;

  /// There when the installed app's bytes were no use for this update, so the next start doesn't try them again.
  final File onlyWhole;
  final bool readBack;
  RandomAccessFile? _out;
  int length = 0;

  /// The fingerprint as far as the file has come. None with [readBack], or when the first part was here already.
  ByteConversionSink? _hash;
  String? _hashed;

  static Future<_Part> open(File update, String fingerprint, {required bool readBack}) async {
    final name = '${update.path}.${fingerprint.substring(0, 16)}';
    final part = _Part(File('$name.part'), File('$name.whole.part'), readBack: readBack);
    if (!await part.file.exists()) return part;
    try {
      part._out = await part.file.open(mode: FileMode.append);
      part.length = await part._out!.length();
    } on FileSystemException {
      // Another program is in it: a new file, from the start.
      await part.close();
      part.file = File('$name.${DateTime.now().microsecondsSinceEpoch}.part');
    }
    return part;
  }

  Future<void> add(List<int> bytes) async {
    try {
      final out = _out ??= await file.open(mode: FileMode.write);
      await out.writeFrom(bytes);
      if (length == 0 && !readBack) {
        _hash = sha256.startChunkedConversion(ChunkedConversionSink.withCallback((all) => _hashed = '${all.single}'));
      }
      _hash?.add(bytes);
      length += bytes.length;
    } on FileSystemException {
      await delete(); // a full disk gets its room back
      rethrow;
    }
  }

  Future<bool> matches(String sha256Expected) async {
    final hash = _hash;
    if (hash == null) return await _sha256Of(file) == sha256Expected;
    _hash = null;
    hash.close();
    return _hashed == sha256Expected;
  }

  /// Back to nothing.
  Future<void> clear() async {
    length = 0;
    _hash = null;
    await _out?.truncate(0);
    await _out?.setPosition(0);
  }

  /// Back to nothing, and only fetched from now on.
  Future<void> wantWhole() async {
    await clear();
    try {
      await onlyWhole.create();
    } on FileSystemException {
      // Only tried again for nothing.
    }
  }

  /// The update has its name now.
  Future<void> forget() async {
    try {
      if (await onlyWhole.exists()) await onlyWhole.delete();
    } on FileSystemException {
      // It goes with the next download.
    }
  }

  Future<void> close() async {
    final out = _out;
    _out = null;
    await out?.close();
  }

  Future<void> delete() async {
    try {
      await close();
      if (await file.exists()) await file.delete();
    } on FileSystemException {
      // It goes with the next download.
    }
  }
}

/// Deletes what's left of downloads that no longer matter: parts of other updates than [keep] beside [update], and
/// the folders versions from before those left when they were closed in the middle of one. Such a folder still being
/// written by another copy of the app is newer than an hour.
Future<void> _clearParts(File update, {_Part? keep}) async {
  final name = update.path.split(Platform.pathSeparator).last;
  final parts = RegExp('^${RegExp.escape(name)}\\.[0-9a-f]{16}(\\.\\d+|\\.whole)?\\.part\$');
  final kept = {
    for (final file in [?keep?.file, ?keep?.onlyWhole]) file.path.split(Platform.pathSeparator).last,
  };
  try {
    await for (final entry in update.parent.list()) {
      try {
        final entryName = entry.path.split(Platform.pathSeparator).last;
        if (entry is File) {
          if (parts.hasMatch(entryName) && !kept.contains(entryName)) await entry.delete();
          continue;
        }
        if (entry is! Directory || !entryName.startsWith('destinova-')) continue;
        final part = File('${entry.path}${Platform.pathSeparator}download');
        if (await part.exists() && DateTime.now().difference(await part.lastModified()) > const Duration(hours: 1)) {
          await entry.delete(recursive: true);
        }
      } on FileSystemException {
        // In use: the next time.
      }
    }
  } on FileSystemException {
    // Tidying up must never keep the update from coming in.
  }
}

/// Windows: runs a downloaded installer silently and closes this copy so it can be replaced. The installer reopens
/// Destinova when it's done.
/// A silent install that fails (a file still in use) shows nothing and reopens nothing, and the next start finds the
/// same update again: that time the installer runs with its window, so it can finish or say what's wrong. Its log is
/// kept beside it (DestinovaSetup-update.log) either way.
/// Android: opens Android's "update this app?" screen. Android closes the app when the update is installed.
Future<void> run(String path) async {
  if (Platform.isAndroid) {
    await _android.invokeMethod<void>('install', {'path': path});
    return;
  }
  final installer = File(path);
  final attempt = File('$path.attempt');
  final stamp = '${await installer.length()}:${(await installer.lastModified()).millisecondsSinceEpoch}';
  var tried = false;
  try {
    tried = await attempt.exists() && (await attempt.readAsString()).trim() == stamp;
  } catch (_) {}
  try {
    await attempt.writeAsString(stamp, flush: true);
  } catch (_) {}
  final log = '/LOG=${path.replaceAll(RegExp(r'\.exe$', caseSensitive: false), '')}.log';
  await Process.start(
    path,
    [
      if (tried) '/SP-' else ...['/VERYSILENT', '/SUPPRESSMSGBOXES'],
      '/NORESTART',
      '/CLOSEAPPLICATIONS',
      '/FORCECLOSEAPPLICATIONS',
      log,
    ],
    mode: ProcessStartMode.detached,
  );
  _endNow();
}

/// Ends this copy at once. exit() runs every library's shutdown first (the voice libraries' threads among them),
/// which can hang with no window left, keeping the app's files in use so the installer can't replace them.
Never _endNow() {
  try {
    final kernel = DynamicLibrary.open('kernel32.dll');
    final current = kernel.lookupFunction<IntPtr Function(), int Function()>('GetCurrentProcess');
    final terminate =
        kernel.lookupFunction<Int32 Function(IntPtr, Uint32), int Function(int, int)>('TerminateProcess');
    terminate(current(), 0);
  } catch (_) {}
  exit(0);
}

/// Deletes a downloaded update that's no longer needed, and what's left of ones that never came in whole.
Future<void> clear() async {
  if (_running.isNotEmpty) return;
  try {
    await clearFor(await _file());
  } catch (_) {}
}

@visibleForTesting
Future<void> clearFor(File update) async {
  for (final file in [update, File('${update.path}.attempt')]) {
    try {
      if (await file.exists()) await file.delete();
    } on FileSystemException {
      // The installer that just ran can still be closing: the next time.
    }
  }
  await _clearParts(update);
}

/// Android: whether the person has allowed Destinova to install apps (its updates). Asked once, in Android's settings.
Future<bool> canInstall() async => await _android.invokeMethod<bool>('canInstall') ?? false;

/// Android: opens the setting that allows Destinova to install its updates.
Future<void> openInstallSettings() => _android.invokeMethod<void>('openInstallSettings');

/// Android: whether the copy from before the app id changed (com.falcum.destinova) is still on the phone.
Future<bool> oldAppInstalled() async => await _android.invokeMethod<bool>('oldAppInstalled') ?? false;

/// Android: opens that old copy's App info page, where Uninstall is.
Future<void> openOldApp() => _android.invokeMethod<void>('openOldApp');
