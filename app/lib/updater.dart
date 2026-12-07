// Auto-update for the Windows app, like Discord: on every start it asks the server which version is newest
// (/downloads/latest.json, written by each GitHub build). If it's newer than this copy, it downloads the
// installer, checks its fingerprint (SHA-256), runs it silently and closes; the installer reopens the new version.
// The app doesn't wait long for the answer (see main.dart): one that comes late is downloaded in the background and
// offered with a "Restart" bar instead.
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'updater_install_stub.dart' if (dart.library.io) 'updater_install_io.dart' as install;

/// This copy's version, set by the build (for example 0.1.42). Empty in development builds, which never update.
const appVersion = String.fromEnvironment('APP_VERSION');

bool get canAutoUpdate => !kIsWeb && defaultTargetPlatform == TargetPlatform.windows && appVersion.isNotEmpty;

class AvailableUpdate {
  AvailableUpdate(this.version, this.url, this.sha256);
  final String version;
  final Uri url;
  final String sha256;
}

/// True when [a] is a newer version than [b] (numbers compared part by part: 0.1.10 is newer than 0.1.9).
bool isNewer(String a, String b) {
  final x = a.split('.').map((p) => int.tryParse(p) ?? 0).toList();
  final y = b.split('.').map((p) => int.tryParse(p) ?? 0).toList();
  for (var i = 0; i < x.length || i < y.length; i++) {
    final d = (i < x.length ? x[i] : 0) - (i < y.length ? y[i] : 0);
    if (d != 0) return d > 0;
  }
  return false;
}

/// The newer Windows version on [server], or null if this copy is up to date (or the server can't be reached).
Future<AvailableUpdate?> findUpdate(String server) async {
  if (!canAutoUpdate || server.isEmpty) return null;
  try {
    final base = Uri.parse(server.endsWith('/') ? server : '$server/');
    final response = await http.get(base.resolve('downloads/latest.json')).timeout(const Duration(seconds: 6));
    if (response.statusCode != 200) return null;
    final json = jsonDecode(response.body) as Map<String, dynamic>;
    final version = json['version'] as String? ?? '';
    final windows = json['windows'] as Map<String, dynamic>?;
    if (windows == null || !isNewer(version, appVersion)) return null;
    return AvailableUpdate(version, base.resolve(windows['url'] as String), (windows['sha256'] as String).toLowerCase());
  } catch (e) {
    debugPrint('Update check failed: $e');
    return null;
  }
}

/// Downloads the installer (checking its fingerprint). Returns where it was saved, to [runUpdate] it.
Future<String?> downloadUpdate(AvailableUpdate update, [void Function(double progress)? onProgress]) =>
    install.download(update.url, update.sha256, onProgress ?? (_) {});

/// Starts a downloaded installer and closes the app; the installer reopens the new version.
Future<void> runUpdate(String path) => install.run(path);
