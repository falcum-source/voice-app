// Auto-update for the apps. When they start (the Windows app: only its first start since Windows started, see
// [firstStartThisSession]) they ask the server which version is newest (/downloads/latest.json,
// written by each GitHub build) and download a newer one, checking its fingerprint (SHA-256).
//   - Windows, like Discord: runs the installer silently and closes; the installer reopens the new version. The app
//     gets ready while it waits for the answer (see main.dart), so it opens as soon as the answer comes.
//   - Android: the app opens at once and checks in the background (see android_update.dart). Android doesn't let an
//     app replace itself unasked, so once the update is downloaded the person taps Install, and Android asks them to
//     confirm.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'updater_install_stub.dart' if (dart.library.io) 'updater_install_io.dart' as install;
import 'webrtc_library.dart';

/// This copy's version, set by the build: the release it is (0.1.3), or for a test build the release it leads up to
/// (0.1.4-test.240). Empty in development builds, which never update.
const appVersion = String.fromEnvironment('APP_VERSION');

/// The build's number, which goes up with every build: what decides whether the site's app is newer. 0 in builds from
/// before release numbers (they compared [appVersion], then 0.1.(build)).
const appBuild = int.fromEnvironment('APP_BUILD');

/// A store's copy (STORE_APP): the Microsoft Store's (the "store" job in build.yml) or Google Play's (the "play" job).
/// The store updates it, so it never runs the site's installer or downloads the site's APK (Google Play doesn't allow
/// an app to update itself any other way).
const storeApp = bool.fromEnvironment('STORE_APP');

bool get canAutoUpdate =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.windows && appVersion.isNotEmpty && !storeApp;

/// The Android app updates itself too, but in the background, after it has opened.
bool get canUpdateInBackground =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.android && appVersion.isNotEmpty && !storeApp;

/// Windows: whether this is the app's first start in this Windows session (since the computer started or someone
/// signed in), from the `--session=<sign-in id>:<boot time>` the runner passes (main.cpp). Only then does the app look
/// for an update as it opens. Remembers this session, so the next start in it says no. Without the argument (an older
/// runner), always yes.
bool firstStartThisSession(SharedPreferences prefs, List<String> args) {
  const key = 'updateCheckSession';
  final argument = args.where((a) => a.startsWith('--session=')).firstOrNull;
  if (argument == null) return true;
  final parts = argument.substring('--session='.length).split(':');
  if (parts.length != 2) return true;
  final logon = parts[0];
  final boot = int.tryParse(parts[1]);
  final saved = (prefs.getString(key) ?? '').split(':');
  final savedBoot = saved.length == 2 ? int.tryParse(saved[1]) : null;
  // The boot time is worked out from the clock, so it can move by a few seconds (or more after the clock is set).
  final same = logon.isNotEmpty && saved[0] == logon && boot != null && savedBoot != null &&
      (boot - savedBoot).abs() < 300;
  if (same) return false;
  unawaited(prefs.setString(key, '$logon:${boot ?? 0}'));
  return true;
}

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

/// The newer version of this app on [server], or null if this copy is up to date (or the server can't be reached).
Future<AvailableUpdate?> findUpdate(String server) async {
  if (!(canAutoUpdate || canUpdateInBackground) || server.isEmpty) return null;
  try {
    final base = Uri.parse(server.endsWith('/') ? server : '$server/');
    final response = await http.get(base.resolve('downloads/latest.json')).timeout(const Duration(seconds: 6));
    if (response.statusCode != 200) return null;
    final json = jsonDecode(response.body) as Map<String, dynamic>;
    // Android has its own version: a build can leave Android out. "version" at the top is the Windows app's.
    final android = canUpdateInBackground;
    final entry = json[android ? 'android' : 'windows'] as Map<String, dynamic>?;
    final version = (android ? (entry?['version']) : json['version']) as String? ?? '';
    final about = android ? entry : json; // where the build number and name are
    final build = (about?['build'] as num?)?.toInt();
    final name = about?['name'] as String? ?? version;
    final sha256 = entry?['sha256'] as String?;
    final newer = build != null && appBuild > 0 ? build > appBuild : isNewer(version, appVersion);
    if (entry == null || sha256 == null || !newer) return null;
    return AvailableUpdate(name, base.resolve(entry['url'] as String), sha256.toLowerCase());
  } catch (e) {
    debugPrint('Update check failed: $e');
    return null;
  }
}

/// Downloads the installer or APK (checking its fingerprint; one already downloaded is used again). Returns where it was saved, to [runUpdate] it.
Future<String?> downloadUpdate(AvailableUpdate update, [void Function(double progress)? onProgress]) =>
    install.download(update.url, update.sha256, onProgress ?? (_) {});

/// Windows: starts a downloaded installer and closes the app; the installer reopens the new version.
/// Android: opens Android's own "update this app?" screen for the downloaded APK.
/// A test Windows app started with a trial WebRTC library keeps it: an update found at start closes the app before
/// [WebRtcLibrary.confirmStarted] has run, and the new version would otherwise take that as a failed start and go back
/// to the usual library.
Future<void> runUpdate(String path) async {
  try {
    await WebRtcLibrary.confirmStarted();
  } catch (_) {}
  await install.run(path);
}

/// Android: deletes a downloaded APK once it's no longer needed (the update is installed).
Future<void> clearDownloadedUpdate() => install.clear();

/// Android: whether the person has allowed Destinova to install its updates (asked once, in Android's settings).
Future<bool> canInstallUpdates() => install.canInstall();

/// Android: opens the setting that allows Destinova to install its updates.
Future<void> openInstallSettings() => install.openInstallSettings();

/// Android: whether the copy from before the app id changed (com.falcum.destinova) is still on the phone. It installed
/// this one as its update, so the phone has both.
Future<bool> oldAndroidAppInstalled() async {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return false;
  try {
    return await install.oldAppInstalled();
  } catch (_) {
    return false;
  }
}

/// Android: opens the old copy's App info page, where Uninstall is.
Future<void> openOldAndroidApp() => install.openOldApp();
