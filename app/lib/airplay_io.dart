// Download only after the user selects Install. This standalone GPL receiver
// runs outside Flutter. The Windows discovery adapter lives in its process.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive_io.dart';
import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';

import 'airplay_stats.dart';
import 'features.dart';

const receiverRelease = 'https://github.com/mbologna/uxplay-windows/releases/tag/v1.0.2%2Bup1.73.7';
const _url = 'https://github.com/mbologna/uxplay-windows/releases/download/v1.0.2%2Bup1.73.7/uxplay-windows.zip';
const _sha = 'b9baf27fca39fdf7ad8f1593b4011fbd765155f2b64ca16758e0523498ee3e02';
const _size = 77372814;

Directory get bundledReceiver => Directory('${File(Platform.resolvedExecutable).parent.path}/airplay');

Future<Directory> receiverDirectory() async =>
    Directory('${(await getApplicationSupportDirectory()).path}/airplay/uxplay-1.73.7-2');

File receiverBinary(Directory dir) => File('${dir.path}/bin/uxplay.exe');

Future<void> unpackReceiver(File zip, Directory destination) async {
  if (await zip.length() != _size || (await sha256.bind(zip.openRead()).first).toString() != _sha) {
    throw const FormatException('AirPlay download did not match the pinned release.');
  }
  await extractFileToDisk(zip.path, destination.path);
  if (!await receiverBinary(destination).exists()) throw const FormatException('Receiver missing.');
}

// Kept apart from installReceiver: a closure made there would carry the progress
// callback (and the settings page behind it) into the isolate, which refuses it.
Future<void> _unpackInBackground(String zip, String destination) =>
    Isolate.run(() => unpackReceiver(File(zip), Directory(destination)));

Future<void> installReceiver(Directory dir, void Function(double) progress) async {
  await dir.parent.create(recursive: true);
  final temp = await dir.parent.createTemp('download-');
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 20);
  try {
    final zip = File('${temp.path}/receiver.zip');
    final unpacked = Directory('${temp.path}/unpacked');
    final request = await client.getUrl(Uri.parse(_url));
    final response = await request.close().timeout(const Duration(seconds: 45));
    if (response.statusCode != 200) throw HttpException('Download returned ${response.statusCode}');
    var received = 0;
    var percent = -1;
    await response
        .timeout(const Duration(seconds: 30))
        .map((bytes) {
          received += bytes.length;
          if (received > _size) throw const FormatException('Unexpected file size.');
          final next = received * 100 ~/ _size;
          if (percent != next) {
            percent = next;
            progress(next / 100);
          }
          return bytes;
        })
        .pipe(zip.openWrite());
    await _unpackInBackground(zip.path, unpacked.path);
    await unpacked.rename(dir.path);
  } finally {
    client.close(force: true);
    await temp.delete(recursive: true);
  }
}

// Ask the bundled runtime what this adapter supports only on explicit start.
// A software-only PC should never be asked to decode a 4K HEVC stream by default.
Future<bool> _hardwareHevc(Directory dir, Map<String, String> environment) async {
  try {
    final probe = await Process.start(
      '${dir.path}/bin/gst-inspect-1.0.exe',
      ['--exists', 'd3d11h265dec'],
      workingDirectory: dir.path,
      environment: environment,
    );
    unawaited(probe.stdout.drain<void>());
    unawaited(probe.stderr.drain<void>());
    final result = await probe.exitCode.timeout(
      const Duration(seconds: 15),
      onTimeout: () {
        probe.kill();
        return -1;
      },
    );
    return result == 0;
  } on ProcessException {
    return false;
  }
}

List<String> receiverArguments({required bool hevc, bool limitFps = false, int height = 0, bool controls = false}) => [
  '-n',
  'Destinova',
  '-nh',
  // Isolate this receiver from any PIN, password or fullscreen settings in ~/.uxplayrc.
  '-rc',
  'destinova.uxplayrc',
  // Close the standalone video window on disconnect so a reconnect gets a fresh one.
  '-nc',
  'no',
  '-nofreeze',
  if (hevc) '-h265',
  '-s',
  switch ((hevc, height)) {
    (false, _) || (true, 1080) => '1920x1080@60',
    (true, 2160) => '3840x2160@60',
    // At the sender's bitrate, 1440p leaves over twice the bits per pixel of 4K.
    _ => '2560x1440@60',
  },
  '-fps',
  limitFps ? '30' : '60',
  // UxPlay substitutes h265parse for HEVC. Count each compressed buffer
  // before parsing. Repeat parameter sets on keyframes for standalone replays.
  '-vp',
  'identity name=destvideo silent=false signal-handoffs=false ! h264parse'
      "${controls ? ' config-interval=-1 ! video/x-h264,stream-format=byte-stream,alignment=au ! identity name=desth264' : ''}",
  if (controls) ...[
    '-as',
    'audio/x-raw,format=S16LE,channels=2,rate=48000,layout=interleaved ! identity name=destpcm ! '
        'volume name=destgain ! audioconvert ! audioresample ! autoaudiosink',
  ],
  '-vs',
  'd3d11videosink',
];

class AirPlaySession {
  AirPlaySession._(this.process);
  final Process process;
  final _ready = Completer<void>();
  Future<void> get ready => _ready.future.timeout(const Duration(seconds: 60));

  static Future<AirPlaySession> start(
    Directory dir, {
    required bool bundled,
    required bool limitFps,
    required int height,
  }) async {
    final exe = receiverBinary(dir);
    final adapter = File('${File(Platform.resolvedExecutable).parent.path}/destinova_discovery.dll');
    if (!bundled) await adapter.copy('${exe.parent.path}/dnssd.dll');
    final cache = await getApplicationSupportDirectory();
    final controls = Features.on('mirror-recorder');
    final environment = {
      if (controls) 'DESTINOVA_MIRROR_CONTROLS': '1',
      // Stream format changes and buffer metadata over stderr only.
      'GST_DEBUG': 'GST_EVENT:4,identity:7',
      'GST_DEBUG_NO_COLOR': '1',
      'GST_REGISTRY': '${cache.path}/airplay-gst-1.73.7.bin',
      'GST_PLUGIN_FEATURE_RANK': 'd3d11h264dec:MAX,d3d11h265dec:MAX',
    };
    final hevc = await _hardwareHevc(dir, environment);
    await File('${cache.path}/destinova.uxplayrc').writeAsString('');
    final args = receiverArguments(
      hevc: hevc,
      controls: controls,
      limitFps: limitFps,
      height: height == 0 ? AirPlayStats.autoHeight : height,
    );
    final process = await Process.start(exe.path, args, workingDirectory: cache.path, environment: environment);
    final session = AirPlaySession._(process);
    final stats = AirPlayStats(
      '${args[args.indexOf('-s') + 1]} Hz, up to ${args[args.indexOf('-fps') + 1]} fps',
      pid: process.pid,
    )..register();
    unawaited(process.exitCode.then((_) => stats.stopped = true));
    unawaited(process.stdout.drain<void>());
    process.stderr
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter())
        .listen(
          (line) {
            stats.readEvent(line);
            if (line == 'DESTINOVA_AIRPLAY_READY' && !session._ready.isCompleted) session._ready.complete();
          },
          onDone: () {
            if (!session._ready.isCompleted) session._ready.completeError(StateError('Discovery failed.'));
          },
        );
    return session;
  }

  Future<void> stop() async {
    // Closing the parent pipe lets the adapter finish pending clip writes.
    await process.stdin.close().catchError((_) {});
    await process.exitCode.timeout(const Duration(seconds: 8), onTimeout: () {
      process.kill();
      return process.exitCode;
    });
  }
}
