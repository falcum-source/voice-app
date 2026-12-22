import 'dart:ffi';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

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
/// One downloaded earlier (the person tapped "Later") is used again.
Future<String?> download(Uri url, String sha256Expected, void Function(double progress) onProgress) async =>
    downloadTo(await _file(), url, sha256Expected, onProgress);

/// Keep the last complete installer until its replacement has been fully written and verified.
/// A temporary directory beside it also keeps two downloads from writing to the same file.
Future<String> downloadTo(File file, Uri url, String sha256Expected, void Function(double) onProgress) async {
  if (await file.exists() && await _sha256Of(file) == sha256Expected) return file.path;
  await file.parent.create(recursive: true);
  final client = http.Client();
  Directory? staging;
  try {
    final response = await client.send(http.Request('GET', url)).timeout(const Duration(seconds: 20));
    if (response.statusCode != 200) throw HttpException('Download answered ${response.statusCode}');
    await _clearParts(file.parent);
    staging = await file.parent.createTemp('destinova-');
    final pending = File('${staging.path}${Platform.pathSeparator}download');
    final total = response.contentLength ?? 0;
    var received = 0;
    final elapsed = Stopwatch()..start();
    await response.stream.timeout(const Duration(seconds: 30)).map((chunk) {
      if (elapsed.elapsed > const Duration(minutes: 10)) throw const HttpException('Download timed out');
      received += chunk.length;
      if (total > 0) onProgress((received / total).clamp(0, 1));
      return chunk;
    }).pipe(pending.openWrite());
    if (await _sha256Of(pending) != sha256Expected) {
      throw const FileSystemException('The downloaded update was damaged');
    }
    await pending.rename(file.path);
    return file.path;
  } finally {
    client.close();
    if (staging != null) {
      try {
        await staging.delete(recursive: true);
      } on FileSystemException {
        // A temporary cache file should never prevent a verified update from starting.
      }
    }
  }
}

/// The app closed in the middle of a download (by Android, or a restart) leaves the part it had, up to the size of the
/// whole app, each time. One still being written by another copy of the app is newer than this.
Future<void> _clearParts(Directory folder) async {
  try {
    await for (final entry in folder.list()) {
      if (entry is! Directory || !entry.path.split(Platform.pathSeparator).last.startsWith('destinova-')) continue;
      final part = File('${entry.path}${Platform.pathSeparator}download');
      if (await part.exists() && DateTime.now().difference(await part.lastModified()) > const Duration(hours: 1)) {
        await entry.delete(recursive: true);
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

/// Deletes a downloaded update that's no longer needed.
Future<void> clear() async {
  try {
    final file = await _file();
    if (await file.exists()) await file.delete();
  } catch (_) {}
}

/// Android: whether the person has allowed Destinova to install apps (its updates). Asked once, in Android's settings.
Future<bool> canInstall() async => await _android.invokeMethod<bool>('canInstall') ?? false;

/// Android: opens the setting that allows Destinova to install its updates.
Future<void> openInstallSettings() => _android.invokeMethod<void>('openInstallSettings');

/// Android: whether the copy from before the app id changed (com.falcum.destinova) is still on the phone.
Future<bool> oldAppInstalled() async => await _android.invokeMethod<bool>('oldAppInstalled') ?? false;

/// Android: opens that old copy's App info page, where Uninstall is.
Future<void> openOldApp() => _android.invokeMethod<void>('openOldApp');
