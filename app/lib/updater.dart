// Auto-update for the apps. When they start (the Windows app: only its first start since Windows started, see
// [firstStartThisSession]) they ask the server which version is newest (/downloads/latest.json,
// written by each GitHub build) and download a newer one, checking its fingerprint (SHA-256). Signed in to the
// built-in server, they send their sign-in with it: a live release is held for the owners, admins and chosen people
// until the owner greenlights it, and the server answers each with the build they may have (server/releases.mjs).
//   - Windows, like Discord: runs the installer silently and closes; the installer reopens the new version. The app
//     gets ready while it waits for the answer (see main.dart), so it opens as soon as the answer comes.
//     While nobody is at the computer the running app fetches it already (quiet_update.dart), so that start only has
//     to check and install it.
//   - Android: the app opens at once and checks in the background (see android_update.dart). Android doesn't let an
//     app replace itself unasked, so once the update is downloaded the person taps Install, and Android asks them to
//     confirm.
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'device_secrets.dart';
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

/// Check until a successful lookup in this Windows session. Older runners
/// without a sign-in ID and boot timestamp always check.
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
  return !same;
}

/// A failed lookup must leave the next launch eligible to retry.
Future<void> recordUpdateCheck(SharedPreferences prefs, List<String> args) async {
  final arg = args.where((a) => a.startsWith('--session=')).firstOrNull;
  if (arg != null) await prefs.setString('updateCheckSession', arg.substring('--session='.length));
}

/// The check at the Windows app's start, asked before the window is even there, and how long it took.
class StartCheck {
  StartCheck(Future<AvailableUpdate?> Function() find) {
    answer = find().whenComplete(_time.stop);
    // It can fail before anyone waits for it. Whoever does is still told.
    answer.ignore();
  }

  late final Future<AvailableUpdate?> answer;
  final _time = Stopwatch()..start();
  Duration? _ready;

  /// [ready]: everything else the app needs before it opens.
  void opensAfter(Future<void> ready) => ready.then((_) => _ready = _time.elapsed).ignore();

  Duration get took => _time.elapsed;

  /// How much of it the app only waited for the answer.
  Duration get waited => _ready == null ? Duration.zero : took - _ready!;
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

/// Returns null for a current or unmanaged copy. A failed check is different: keep any cached
/// installer, and let a person who asked for a check retry it.
Future<AvailableUpdate?> findUpdate(String server) async {
  if (!(canAutoUpdate || canUpdateInBackground)) return null;
  return fetchUpdate(
    server,
    android: canUpdateInBackground,
    currentVersion: appVersion,
    currentBuild: appBuild,
    token: await _signInFor(server),
  );
}

/// The saved sign-in, if it's for [server] (not a chat server chosen on the sign-in screen); null otherwise or if it
/// can't be read (then the update check gets what everyone gets).
Future<String?> _signInFor(String server) async {
  try {
    final prefs = await SharedPreferences.getInstance();
    final chosen = prefs.getString('server');
    if (chosen != null && chosen != server) return null;
    // One from before protected storage is only moved there while the app gets ready, which may be after this.
    return prefs.getString('token') ?? await DeviceSecrets.read('token');
  } catch (_) {
    return null;
  }
}

Future<AvailableUpdate?> fetchUpdate(
  String server, {
  required bool android,
  required String currentVersion,
  required int currentBuild,
  String? token,
}) async {
  final base = Uri.parse(server.endsWith('/') ? server : '$server/');
  final client = http.Client();
  try {
    final response = await client
        .get(base.resolve('downloads/latest.json'), headers: {if (token != null) 'authorization': 'Bearer $token'})
        .timeout(const Duration(seconds: 6));
    if (response.statusCode != 200) throw http.ClientException('Update check failed (${response.statusCode})');
    final json = jsonDecode(response.body);
    if (json is! Map) throw const FormatException('Invalid update information');
    // Android has its own version: a build can leave Android out. The top-level version is Windows'.
    final entry = json[android ? 'android' : 'windows'];
    if (entry is! Map) throw const FormatException('Missing platform information');
    final about = android ? entry : json;
    final version = about['version'];
    final build = about['build'];
    final hash = entry['sha256'];
    final location = entry['url'];
    if (version is! String || !RegExp(r'^\d+(?:\.\d+)*$').hasMatch(version) ||
        (build != null && (build is! int || build < 1)) ||
        hash is! String || !RegExp(r'^[a-fA-F0-9]{64}$').hasMatch(hash) ||
        location is! String || location.trim().isEmpty) {
      throw const FormatException('Invalid platform information');
    }
    final url = base.resolve(location);
    if (url.host.isEmpty || url.userInfo.isNotEmpty ||
        !(url.scheme == 'https' || (url.scheme == 'http' && url.origin == base.origin))) {
      throw const FormatException('Invalid update URL');
    }
    final newer = build is int && currentBuild > 0 ? build > currentBuild : isNewer(version, currentVersion);
    if (!newer) return null;
    final name = about['name'];
    return AvailableUpdate(name is String && name.trim().isNotEmpty ? name : version, url, hash.toLowerCase());
  } finally {
    client.close();
  }
}

typedef UpdateDownload = Future<String?> Function(AvailableUpdate update, void Function(double progress) onProgress);

/// Downloads the installer or APK (checking its fingerprint; one already downloaded is used again). Returns where it was saved, to [runUpdate] it.
Future<String?> downloadUpdate(AvailableUpdate update, [void Function(double progress)? onProgress]) =>
    install.download(update.url, update.sha256, onProgress ?? (_) {});

/// The same with nobody waiting for it (quiet_update.dart): [stop] ends it until the next time, unless someone wants
/// the update meanwhile ("Check for updates"), who then gets this download.
Future<String?> downloadQuietly(AvailableUpdate update, Future<void> stop) =>
    install.download(update.url, update.sha256, (_) {}, stop: stop);

/// Whether a whole update is saved here (not which one).
Future<bool> updateSaved() => install.isSaved();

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

/// Deletes a downloaded update once it's no longer needed (it's installed).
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
