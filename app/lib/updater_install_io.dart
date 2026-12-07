import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

/// Downloads the installer to the temp folder and checks it is exactly the file the server announced. Returns where
/// it was saved.
Future<String?> download(Uri url, String sha256Expected, void Function(double progress) onProgress) async {
  final client = http.Client();
  final file = File('${Directory.systemTemp.path}${Platform.pathSeparator}DestinovaSetup-update.exe');
  try {
    final response = await client.send(http.Request('GET', url)).timeout(const Duration(seconds: 20));
    if (response.statusCode != 200) throw HttpException('Download answered ${response.statusCode}');
    final total = response.contentLength ?? 0;
    final sink = file.openWrite();
    var received = 0;
    final digest = await sha256.bind(response.stream.map((chunk) {
      sink.add(chunk);
      received += chunk.length;
      if (total > 0) onProgress(received / total);
      return chunk;
    })).first.timeout(const Duration(minutes: 5));
    await sink.close();
    if (digest.toString() != sha256Expected) throw const FileSystemException('The downloaded update was damaged');
    return file.path;
  } finally {
    client.close();
  }
}

/// Runs a downloaded installer silently and closes this copy so it can be replaced. The installer reopens Destinova
/// when it's done.
Future<void> run(String path) async {
  await Process.start(path, ['/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART', '/CLOSEAPPLICATIONS'],
      mode: ProcessStartMode.detached);
  exit(0);
}
