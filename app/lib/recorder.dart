import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

enum RecordAudio { app, pc, silent }

enum RecordQuality {
  light('720p · 30 fps', 1280, 720, 30, 4000),
  game('720p · 60 fps', 1280, 720, 60, 6000),
  full('1080p · 60 fps', 1920, 1080, 60, 10000);

  const RecordQuality(this.label, this.width, this.height, this.fps, this.kbps);
  final String label;
  final int width, height, fps, kbps;
}

// wcap packs MOD_CONTROL | MOD_SHIFT into the high byte, VK_F9 into the low byte.
const _shortcut = (6 << 24) | 0x78;

String recordingConfig({
  required bool window,
  required RecordAudio audio,
  required RecordQuality quality,
  bool hardware = true,
  String? folder,
}) {
  if (!window && audio == RecordAudio.app) throw ArgumentError('App audio requires a window.');
  if (folder != null && (folder.length > 220 || folder.contains(RegExp(r'[\r\n\x00]')))) {
    throw const FormatException('Choose a shorter folder path.');
  }
  return [
    '[wcap]',
    'ShortcutWindow=${window ? _shortcut : 0}',
    'ShortcutMonitor=${window ? 0 : _shortcut}',
    'ShortcutRect=0',
    'CaptureAudio=${audio == RecordAudio.silent ? 0 : 1}',
    'ApplicationLocalAudio=${audio == RecordAudio.app ? 1 : 0}',
    'HardwareEncoder=${hardware ? 1 : 0}',
    'VideoMaxWidth=${quality.width}',
    'VideoMaxHeight=${quality.height}',
    'VideoMaxFramerate=${quality.fps}',
    'VideoBitrate=${quality.kbps}',
    if (folder != null) 'OutputFolder=$folder',
    'OpenFolder=1',
    '',
  ].join('\r\n');
}

const _url = 'https://raw.githubusercontent.com/wiki/mmozeiko/wcap/wcap-x64.exe';
const _size = 67072;
bool verifiedRecorder(List<int> bytes) =>
    bytes.length == _size &&
    sha256.convert(bytes).toString() == '4bd124febf537f0f569bd5cb7486ddbb9e664b509f39e421e6949767829b6be6';

bool supportsWindowAudio(String version) {
  final build = RegExp(r'\bBuild\s+(\d+)\b', caseSensitive: false).firstMatch(version)?.group(1);
  return (int.tryParse(build ?? '') ?? 0) >= 22000;
}

// Shared across settings routes. Closing the page must never cut off a recording.
class Recorder extends ChangeNotifier {
  static final instance = Recorder();
  bool installed = false, running = false, busy = false;
  String? error, folder;
  bool window = true, hardware = true;
  RecordQuality quality = RecordQuality.game;
  RecordAudio audio = RecordAudio.silent;

  // Don't offer a per-application recording on older systems where the
  // recorder might capture all system playback instead.
  bool get supportsAppAudio => supportsWindowAudio(Platform.operatingSystemVersion);

  Future<Directory> get _dir async => Directory('${(await getApplicationSupportDirectory()).path}/recorder');
  Future<File> get _exe async => File('${(await _dir).path}/wcap.exe');

  Future<void> run(Future<void> Function() task) async {
    if (busy || running) return;
    busy = true;
    error = null;
    notifyListeners();
    try {
      await task();
    } on FormatException catch (e) {
      error = e.message;
    } catch (_) {
      error =
          'Could not complete the request. Check your connection, folder permissions and whether wcap is already open.';
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  Future<void> check() async {
    final exe = await _exe;
    installed = await _isInstalled(exe);
    if (!installed && await exe.exists()) error = 'Recorder changed. Download it again before recording.';
  }

  Future<bool> _isInstalled(File exe) async =>
      await exe.exists() && await exe.length() == _size && verifiedRecorder(await exe.readAsBytes());

  Future<void> install() async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    try {
      final request = await client.getUrl(Uri.parse(_url));
      final response = await request.close().timeout(const Duration(seconds: 20));
      if (response.statusCode != 200) throw const HttpException('Download failed');
      final bytes = BytesBuilder();
      await for (final chunk in response.timeout(const Duration(seconds: 15))) {
        if (bytes.length + chunk.length > _size) throw const FormatException('Unexpected recorder size.');
        bytes.add(chunk);
      }
      final data = bytes.takeBytes();
      if (!verifiedRecorder(data)) {
        throw const FormatException('The download failed verification. Check for app updates.');
      }
      final dir = await (await _dir).create(recursive: true);
      final temp = File('${dir.path}/wcap.part');
      try {
        await temp.writeAsBytes(data, flush: true);
        await temp.rename((await _exe).path);
      } finally {
        if (await temp.exists()) await temp.delete();
      }
      installed = true;
    } finally {
      client.close(force: true);
    }
  }

  Future<void> remove() async {
    final exe = await _exe;
    if (await exe.exists()) await exe.delete();
    installed = false;
    final ini = File('${exe.parent.path}/wcap.ini');
    if (await ini.exists()) await ini.delete();
  }

  Future<void> enable() async {
    final exe = await _exe;
    if (!await _isInstalled(exe)) {
      installed = false;
      throw const FormatException('Recorder missing or changed. Download it again.');
    }
    if (audio == RecordAudio.app && !supportsAppAudio) throw const FormatException('App audio requires Windows 11.');
    if (folder != null && !await Directory(folder!).exists()) {
      throw const FormatException('Choose an accessible recording folder.');
    }
    final config = recordingConfig(window: window, audio: audio, quality: quality, hardware: hardware, folder: folder);
    // Windows profile APIs need a UTF-16LE BOM for non-ASCII folder names.
    final units = Uint16List.fromList([0xfeff, ...config.codeUnits]);
    final ini = File('${exe.parent.path}/wcap.ini');
    if (ini.path.length >= 260) throw const FormatException('Recorder path too long for Windows.');
    await ini.writeAsBytes(units.buffer.asUint8List(), flush: true);
    final process = await Process.start(exe.path, const [], workingDirectory: exe.parent.path);
    running = true;
    final elapsed = Stopwatch()..start();
    unawaited(
      process.exitCode.then((code) {
        running = false;
        if (code != 0 || elapsed.elapsed.inSeconds < 2) {
          error = 'Recorder closed. Exit any other wcap instance and check that Ctrl + Shift + F9 is available.';
        }
        notifyListeners();
      }),
    );
  }
}
