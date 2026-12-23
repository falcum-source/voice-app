// The Windows app fetches an update while nobody is at the computer, so the next start after signing in to Windows, which
// installs it, doesn't have to download it first (updater.dart).
// It only fetches: it shows nothing and never runs the installer. That start still asks the server which build this person
// may have (one held or withdrawn since then isn't installed) and checks the saved file's whole fingerprint.
import 'dart:async';
import 'dart:io' show FileSystemException;

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'activity.dart';
import 'airplay_stats.dart';
import 'desktop.dart';
import 'phone_link.dart';
import 'state.dart';
import 'updater.dart';

/// Starts it for the Windows app that updates itself. Called once when the app has opened.
void fetchUpdatesQuietly(AppState state) {
  if (!canAutoUpdate) return;
  final voice = state.voice;
  // In a call (sharing your screen is always in one), your phone's or iPad's screen shown here, or a game.
  bool busy() =>
      voice.connected ||
      voice.connecting ||
      PhoneLink.instance.state != 'off' ||
      AirPlayStats.active != null ||
      state.myActivity?.kind == 'playing';
  QuietUpdate(
    state.prefs,
    changes: voice,
    busy: busy,
    quiet: () async => !busy() && await nobodyHere(Desktop.quietMoment) && !await gameRunning(),
  ).start();
}

/// Nobody has used the mouse or keyboard for 5 minutes, nothing covers the screen (a game, a film, a presentation) and
/// the connection isn't a metered one.
@visibleForTesting
Future<bool> nobodyHere(Future<({Duration idle, bool fullScreen, bool? metered})?> Function() read) async {
  for (var i = 0; i < 5; i++) {
    final moment = await read();
    if (moment == null || moment.idle < const Duration(minutes: 5) || moment.fullScreen) return false;
    if (moment.metered case final metered?) return !metered;
    await Future<void>.delayed(const Duration(seconds: 1)); // Windows is still finding out
  }
  return false;
}

class QuietUpdate {
  QuietUpdate(
    this._prefs, {
    required this.quiet,
    required this.busy,
    required this.changes,
    this.find = _find,
    this.download = downloadQuietly,
    this.saved = updateSaved,
    this.now = DateTime.now,
  });

  final SharedPreferences _prefs;

  /// Nobody is at the computer. Looked at now and then.
  final Future<bool> Function() quiet;

  /// The app itself is in use (a call), known at once: [changes] says when it may have changed.
  final bool Function() busy;
  final Listenable changes;
  final Future<AvailableUpdate?> Function() find;
  final Future<String?> Function(AvailableUpdate update, Future<void> stop) download;
  final Future<bool> Function() saved;
  final DateTime Function() now;

  static Future<AvailableUpdate?> _find() => findUpdate(builtInServer);

  // Several live builds can come in a day: the newest version is asked for every 6 hours at most, and one new build
  // fetched a day.
  static const _askEvery = Duration(hours: 6);
  static const _fetchEvery = Duration(hours: 24);

  /// Someone came back, or the connection broke: it goes on the next quiet time, this often until it's asked again.
  static const _tries = 4;

  static const _asked = 'quietUpdateAsked'; // when
  static const _begun = 'quietUpdateBegun'; // the build last begun (its fingerprint), and when
  static const _begunAt = 'quietUpdateBegunAt';
  static const _whole = 'quietUpdateWhole'; // the build that came in, so it isn't read and checked again each time

  AvailableUpdate? _update;
  int _left = 0;
  bool _looking = false;

  void start() => Timer.periodic(const Duration(minutes: 10), (_) => look());

  bool _passed(String key, Duration time) {
    final at = _prefs.getInt(key);
    if (at == null) return true;
    final since = now().difference(DateTime.fromMillisecondsSinceEpoch(at));
    return since >= time || since.isNegative; // the clock was set back
  }

  Future<void> _stamp(String key) => _prefs.setInt(key, now().millisecondsSinceEpoch);

  @visibleForTesting
  Future<void> look() async {
    if (_looking) return;
    _looking = true;
    try {
      if ((_left == 0 && !_passed(_asked, _askEvery)) || busy() || !await quiet()) return;
      if (_passed(_asked, _askEvery)) {
        _update = null;
        _left = 0;
        await _stamp(_asked);
        _update = await find();
        _left = _update == null ? 0 : _tries;
      }
      final update = _update;
      if (update == null || _left == 0) return;
      _left--;
      if (await _fetch(update)) _left = 0;
    } catch (e) {
      debugPrint('Quiet update: $e'); // the next time, or at the next start as always
    } finally {
      _looking = false;
    }
  }

  /// False when there's more of it to fetch another time.
  Future<bool> _fetch(AvailableUpdate update) async {
    final whole = _prefs.getString(_whole) == update.sha256;
    if (whole && await saved()) return true;
    // One that came in but isn't here (damaged, or a virus scanner took it) has to come in all over: once a day as well.
    if (whole || _prefs.getString(_begun) != update.sha256) {
      if (!_passed(_begunAt, _fetchEvery)) return true;
      await _prefs.remove(_whole);
      await _prefs.setString(_begun, update.sha256);
      await _stamp(_begunAt);
    }
    final stop = Completer<void>();
    void end() {
      if (!stop.isCompleted) stop.complete();
    }

    void changed() {
      if (busy()) end();
    }

    changes.addListener(changed);
    final watch = Timer.periodic(const Duration(seconds: 5), (_) async {
      if (!await quiet()) end();
    });
    try {
      changed();
      if (await download(update, stop.future) == null) return true;
      await _prefs.setString(_whole, update.sha256);
      return true;
    } on FileSystemException catch (e) {
      debugPrint('Quiet update: $e'); // damaged, or no room for it: what came in is gone
      await _prefs.setString(_whole, update.sha256);
      return true;
    } finally {
      watch.cancel();
      changes.removeListener(changed);
    }
  }
}
