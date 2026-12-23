// "What you're doing": the Windows app looks at the apps with a window open every 15 seconds and, when one is a game
// or an app you added (Settings → Privacy & Security → Activity, with your own text), tells the server with the program's
// icon, so it shows on your profile card ("Hollow Knight, for 25 min"). A game is one of the known ones below,
// anything installed in a game store's library folder (Steam, Epic, Riot, Xbox, GOG, Ubisoft, EA), a phone game in
// Google Play Games (named by its window), or anything Windows itself takes for a game (Game Bar's list of games, or
// full screen with DirectX in front). The phone apps and the website can't see other apps, so they show nothing of
// their own.
//
// "Streaming now": every app (not only Windows) tells the server while you share your screen in a call, so your profile
// card says so, with a Watch button, to the people who can get into that call and to nobody else (Settings → Privacy
// & safety turns it off). A Twitch or YouTube channel linked there shows as live by itself: the server looks.
import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

import 'api.dart';
import 'core/pixels.dart';
import 'desktop.dart';
import 'state.dart';

typedef _Session = (String, String, String);

_Session? _sessionOf(AppState state) => state.signedIn ? (state.api.baseUrl, state.user!.id, state.api.token!) : null;

/// One set of watches for the lifetime of the app, including switches between accounts.
class ActivityWatch {
  ActivityWatch(this.state, {this.now = DateTime.now});
  final AppState state;
  final DateTime Function() now;
  late final _streams = _StreamWatcher(state);
  _ActivityWatcher? _desktop;
  Timer? _streamTimer, _desktopTimer;

  void start() {
    if (_streamTimer != null) return;
    state.voice.addListener(_streams.check);
    state.addListener(_streams.check);
    state.serverUpdate.addListener(_serverUpdate);
    _streamTimer = Timer.periodic(const Duration(seconds: 30), (_) => _streams.check());
    if (!Desktop.available) return;
    final watcher = _desktop = _ActivityWatcher(state, now);
    _poll(watcher);
    state.addListener(watcher.settingsChanged);
    watcher.settingsChanged();
  }

  void _poll(_ActivityWatcher watcher) {
    _desktopTimer = Timer.periodic(const Duration(seconds: 15), (_) => watcher.check());
  }

  void _serverUpdate() {
    if (state.serverUpdate.showing) return;
    // The new server has the saved history, but hasn't yet seen our live activity.
    _streams.reconnect();
    _desktop?.reconnect();
  }

  Future<void> finish() async {
    final watcher = _desktop;
    if (watcher == null || _desktopTimer == null) return;
    _desktopTimer!.cancel();
    _desktopTimer = null;
    await watcher.finish();
    // Leave time for the rest of shutdown, but keep working if an installer fails.
    if (_desktop != null) _poll(watcher);
  }

  void dispose() {
    if (_streamTimer == null) return;
    _streamTimer?.cancel();
    _desktopTimer?.cancel();
    state.voice.removeListener(_streams.check);
    state.removeListener(_streams.check);
    state.serverUpdate.removeListener(_serverUpdate);
    _streams.dispose();
    if (_desktop case final desktop?) {
      state.removeListener(desktop.settingsChanged);
      desktop.dispose();
      _desktop = null;
    }
  }
}

/// An app you added to show when it's running, with the text to show for it (by default its name).
class ActivityApp {
  const ActivityApp(this.path, this.label);

  /// The program's full path, as it was when added (it's found again by its file name, which survives updates).
  final String path;
  final String label;

  String get exe => exeOf(path);

  static ActivityApp? fromJson(Object? json) => json is Map && json['path'] is String && json['label'] is String
      ? ActivityApp(json['path'] as String, json['label'] as String)
      : null;
  Map<String, Object?> toJson() => {'path': path, 'label': label};

  static List<ActivityApp> listFrom(String? saved) {
    try {
      return [for (final a in jsonDecode(saved ?? '[]') as List) ?ActivityApp.fromJson(a)];
    } catch (_) {
      return [];
    }
  }

  static String listToJson(List<ActivityApp> apps) => jsonEncode([for (final a in apps) a.toJson()]);
}

/// A program's file name, lower case ("spotify.exe").
String exeOf(String path) {
  final lower = path.toLowerCase();
  return lower.substring(lower.lastIndexOf(r'\') + 1);
}

/// The name to offer for a running app: its own name for itself, else its file name without ".exe" (with spaces put
/// back: "Zenless Zone Zero" for ZenlessZoneZero.exe).
String appNameOf(RunningApp app) {
  if (app.name.isNotEmpty) return spacedName(app.name);
  final file = app.path.substring(app.path.lastIndexOf(r'\') + 1);
  return spacedName(file.toLowerCase().endsWith('.exe') ? file.substring(0, file.length - 4) : file);
}

/// A name written without spaces in joined-up capitals ("ZenlessZoneZero") with its spaces put back ("Zenless Zone
/// Zero"). Names with spaces, all capitals ("VALORANT") or starting small ("iRacing") stay as they are.
@visibleForTesting
String spacedName(String name) {
  final s = name.trim();
  if (s.contains(' ') || !RegExp(r'^[A-Z]').hasMatch(s)) return s;
  return s.replaceAllMapped(RegExp(r'([a-z])(?=[A-Z])'), (m) => '${m[1]} ');
}

/// Tells the server while you share your screen in a call, and when you stop.
class _StreamWatcher {
  _StreamWatcher(this.state);
  final AppState state;
  _Session? _session;
  bool _disposed = false;

  String? _sent; // where the server was last told you're live ("room:ID" or "call:ID"; null: it wasn't)
  DateTime _sentAt = DateTime(0);
  bool _sending = false;
  bool _uncertain = false; // a response can be lost after the server applied a change
  DateTime _notBefore = DateTime(0); // after a failed try: when the next one may go
  String? _live; // where you were live at the last check, and since when
  DateTime _since = DateTime(0);

  DateTime? _stoppedAt; // when your screen was last found no longer shared, in the call it was shared in
  Timer? _lookAgain;

  void reconnect() {
    _sentAt = _notBefore = DateTime(0);
    unawaited(check());
  }

  void dispose() {
    _disposed = true;
    _lookAgain?.cancel();
  }

  // Where you're live now, as it's sent (null: you aren't, or it's turned off).
  String? get _where {
    final voice = state.voice;
    final id = voice.roomId;
    if (!state.signedIn || !state.shareStreaming || id == null || !voice.connected) return null;
    final call = voice.dmCall ? 'call:$id' : 'room:$id';
    if (voice.sharingScreen) {
      _stoppedAt = null;
      return call;
    }
    // A screen shared again within a few seconds (the app changing its codec or quality) is still the same stream.
    if (call != _live) return null;
    final stopped = _stoppedAt ??= DateTime.now();
    if (DateTime.now().difference(stopped) >= const Duration(seconds: 6)) return null;
    _lookAgain ??= Timer(const Duration(seconds: 7), () {
      _lookAgain = null;
      unawaited(check());
    });
    return call;
  }

  // Runs whenever the call or the settings change (cheap: nothing is sent unless it's different), and twice a minute:
  // the server is told again every 2 minutes while it lasts, as it takes a stream it stops hearing of to be over.
  Future<void> check() async {
    if (_disposed) return;
    final session = _sessionOf(state);
    if (session != _session) {
      _session = session;
      _sent = _live = null;
      _uncertain = false;
      _stoppedAt = null;
      _lookAgain?.cancel();
      _lookAgain = null;
      _notBefore = DateTime(0);
    }
    if (session == null) {
      state.setMyStreaming(null);
      return;
    }
    final where = _where;
    final voice = state.voice;
    if (where != _live) {
      _live = where;
      _since = DateTime.now();
    }
    state.setMyStreaming(
      where == null
          ? null
          : voice.dmCall
          ? Streaming(_since, callId: voice.roomId)
          : Streaming(
              _since,
              serverId: voice.groupId,
              serverName: state.groups.where((g) => g.id == voice.groupId).firstOrNull?.name,
              roomId: voice.roomId,
              roomName: voice.roomName,
            ),
    );
    // Updating our own card notifies listeners and can already have started the request.
    if (_sending || _disposed || session != _sessionOf(state)) return;
    // Only this app's own stream is ever taken back: another of your devices may be the one that's live.
    if (!_uncertain &&
        where == _sent &&
        (where == null || DateTime.now().difference(_sentAt) < const Duration(minutes: 2))) {
      return;
    }
    if (DateTime.now().isBefore(_notBefore)) return;
    _sending = true;
    var sent = false;
    try {
      final at = where?.indexOf(':') ?? -1;
      await state.api.setStreaming(
        roomId: where != null && where.startsWith('room:') ? where.substring(at + 1) : null,
        callId: where != null && where.startsWith('call:') ? where.substring(at + 1) : null,
      );
      if (session == _session) {
        _sent = where;
        _sentAt = DateTime.now();
        _uncertain = false;
        sent = true;
      }
    } catch (e) {
      // Offline, or a server from before this: tried again in half a minute, not at every change in the call.
      debugPrint('Streaming: $e');
      if (session == _session) {
        _uncertain = true;
        _notBefore = DateTime.now().add(const Duration(seconds: 30));
      }
    } finally {
      _sending = false;
    }
    if (!_disposed && (session != _sessionOf(state) || (sent && _where != where))) unawaited(check());
  }
}

class _ActivityWatcher {
  _ActivityWatcher(this.state, this.now);
  final AppState state;
  final DateTime Function() now;

  _Session? _session;
  bool _on = false;
  List<ActivityApp>? _apps;
  int _revision = 0;
  bool _checking = false, _queued = false, _closing = false, _disposed = false;
  Activity? _sent;
  DateTime? _sentAt; // null until a report (including "nothing running") was acknowledged
  Future<Activity?>? _sending;
  DateTime? _lastScan;
  int _missed = 0;
  final _recent = RecentActivities();
  final _rejected = <(String, String)>{};
  // Games Windows recognised in front, full screen, stay games behind other windows too.
  final _windowsGames = <String>{};
  String? _music;
  DateTime? _musicAt;
  Future<void>? _sendingMusic;
  bool _checkingMusic = false;

  void dispose() => _disposed = true;

  void reconnect() {
    _revision++;
    _sentAt = _musicAt = null;
    unawaited(check());
  }

  void settingsChanged() {
    final session = _sessionOf(state);
    final on = session != null && state.shareActivity;
    if (session == _session && on == _on && _apps == state.activityApps) return;
    final switched = session != _session;
    _session = session;
    _on = on;
    _apps = state.activityApps;
    _revision++;
    _rejected.clear();
    if (switched) {
      _sent = null;
      _sentAt = _musicAt = null;
      _music = null;
    }
    if (switched || !on) {
      _recent.clear();
      _windowsGames.clear();
      _missed = 0;
      _lastScan = null;
      state.setMyActivity(null);
    } else if (state.myActivity case Activity(kind: 'using', :final name)) {
      // An explicit removal shouldn't wait for the missing-window grace period.
      if (!state.activityApps.any((a) => _activityName(a.label) == name)) state.setMyActivity(null);
    }
    unawaited(check());
  }

  bool _current(int revision) =>
      !_disposed && !_closing && revision == _revision && _session == _sessionOf(state) && _on == state.shareActivity;

  // Serialize reports, but don't lose a change while a scan, icon or request is in flight.
  Future<void> check() async {
    if (_checking) {
      _queued = true;
      return;
    }
    _checking = true;
    try {
      do {
        _queued = false;
        final session = _session;
        if (_disposed || _closing || session == null || session != _sessionOf(state)) return;
        unawaited(_checkMusic(session));
        try {
          await _check(_revision);
        } catch (e) {
          debugPrint('Activity: $e');
        }
      } while (_queued);
    } finally {
      _checking = false;
    }
  }

  Future<void> _check(int revision) async {
    if (!_on) return _send(null, revision);
    final apps = await Desktop.runningApps();
    if (!_current(revision)) return;
    final at = now();
    final gap = _lastScan == null ? Duration.zero : at.difference(_lastScan!);
    _lastScan = at;
    if (gap >= RecentActivities.keep || gap.isNegative) {
      _recent.clear();
      _windowsGames.clear();
      state.setMyActivity(null);
    }
    // A manually added app and a game can have the same display name.
    final found = <(String, String), ({bool inFront, String path})>{};
    if (apps.isNotEmpty) _windowsGames.retainAll({for (final app in apps) app.path.toLowerCase()});
    for (final app in apps) {
      final path = app.path.toLowerCase();
      if (app.game) _windowsGames.add(path);
      final game = gameName(
        app.path,
        app.title,
        windowsSaysGame: app.game || _windowsGames.contains(path),
        ownName: app.name,
      );
      // An emulator runs every game it has under one program: added, it would give them all the one text.
      final added = game != null && isEmulator(app.path)
          ? null
          : state.activityApps.where((a) => a.exe == exeOf(app.path)).firstOrNull;
      final label = added?.label ?? game;
      if (label == null) continue;
      final name = _activityName(label);
      if (name.isEmpty) continue;
      final key = (name, game == null ? 'using' : 'playing');
      final had = found[key];
      found[key] = (inFront: (had?.inFront ?? false) || app.foreground || app.fullscreen, path: had?.path ?? app.path);
    }
    // Do not republish a name the server rejected on every scan while the same window stays open.
    _rejected.retainAll(found.keys);
    found.removeWhere((key, _) => _rejected.contains(key));
    // Prefer a game to an added app, keeping the current one while it is still running.
    final best = found.keys.any((key) => key.$2 == 'playing') ? 'playing' : 'using';
    final current = state.myActivity;
    final candidates = found.entries.where((f) => f.key.$2 == best).toList();
    Activity? next;
    if (current != null && current.kind == best && found.containsKey((current.name, current.kind))) {
      next = current;
      _missed = 0;
    } else if (candidates.isNotEmpty) {
      final pick = candidates.where((f) => f.value.inFront).firstOrNull ?? candidates.first;
      final (name, kind) = pick.key;
      final icon = await appIconPng(pick.value.path, game: isEmulator(pick.value.path) ? name : null);
      if (!_current(revision)) return;
      next = Activity(name, _recent.sinceFor(name, kind, at), kind: kind, icon: icon);
      _missed = 0;
    } else if (current != null && ++_missed < 2) {
      next = current; // a game can briefly close its window while loading or changing display mode
    }
    if (current != null && !identical(next, current)) _recent.ended(current, at);
    state.setMyActivity(next);
    await _send(next, revision);
  }

  // Repeat a positive report periodically. An acknowledged stop needs no further reports until something changes.
  bool _fresh(DateTime? sent, Duration? repeatAfter) {
    if (sent == null) return false;
    if (repeatAfter == null) return true;
    final age = now().difference(sent);
    return !age.isNegative && age < repeatAfter;
  }

  // Spotify has its own visibility setting. A slow music request must never delay a game or its privacy switch.
  Future<void> _checkMusic(_Session session) async {
    if (_checkingMusic) return;
    _checkingMusic = true;
    try {
      final title = await Desktop.spotifyTitle();
      if (_closing || _disposed || title == null || _sessionOf(state) != session) return;
      final song = title.contains(' - ') ? title : null;
      if (song == _music && _fresh(_musicAt, song == null ? null : const Duration(minutes: 1))) return;
      _music = song;
      _musicAt = null;
      await (_sendingMusic = state.api.setListening(song));
      if (_closing || _disposed || session != _sessionOf(state)) return;
      _musicAt = now();
    } catch (e) {
      debugPrint('Spotify: $e');
    } finally {
      _sendingMusic = null;
      _checkingMusic = false;
    }
  }

  Future<void> _send(Activity? activity, int revision) async {
    if (!_current(revision)) return;
    final same = activity?.name == _sent?.name && activity?.kind == _sent?.kind && activity?.icon == _sent?.icon;
    // The third 15s scan can be slightly early. Don't let a late response defer it to the 60s presence timeout.
    if (same && _fresh(_sentAt, activity == null ? null : const Duration(seconds: 40))) return;
    // A lost response can mean the server applied it. Always reconcile the next scan, even if it's empty.
    _sentAt = null;
    try {
      final accepted = await (_sending = state.api.setActivity(activity));
      if (!_current(revision)) return;
      _sent = activity;
      _sentAt = now();
      // A quick relaunch may rediscover a game the server already knows is running.
      if (activity != null &&
          accepted != null &&
          accepted.kind == activity.kind &&
          accepted.name == activity.name &&
          accepted.since.isBefore(activity.since)) {
        state.setMyActivity(Activity(activity.name, accepted.since, kind: activity.kind, icon: activity.icon));
      }
    } on ApiException catch (error) {
      // A rejected new name must not leave the previous game running on the server.
      if (error.status != 400 || activity == null || !_current(revision)) rethrow;
      _rejected.add((activity.name, activity.kind));
      state.setMyActivity(null);
      await (_sending = state.api.setActivity(null));
      if (!_current(revision)) return;
      _sent = null;
      _sentAt = now();
    } finally {
      _sending = null;
    }
  }

  // Only for a real exit. Keep the wait bounded when offline, and allow the next poll if an installer fails.
  Future<void> finish() async {
    final session = _session;
    if (_closing || _disposed || session == null || session != _sessionOf(state)) return;
    _closing = true;
    _revision++;
    try {
      try {
        await Future.wait<void>([?_sending, ?_sendingMusic]).timeout(const Duration(milliseconds: 600));
      } catch (_) {}
      if (_disposed || session != _sessionOf(state)) return;
      final clearGame = _sentAt == null || _sent != null;
      _sentAt = _musicAt = null;
      await Future.wait<void>([
        if (clearGame) state.api.setActivity(null),
        if (_music != null) state.api.setListening(null),
      ]).timeout(const Duration(seconds: 2));
      if (_disposed || session != _sessionOf(state)) return;
      _sent = null;
      _music = null;
      _sentAt = _musicAt = now();
      state.setMyActivity(null);
    } catch (_) {
      // If the app can't get through, the server ends the interval at its last contact.
    } finally {
      _closing = false;
    }
  }
}

// Match the server's 64-code-point limit even for automatic names from very long program paths.
final _spaces = RegExp(r'[\s\p{Cc}\p{Cf}\p{Zl}\p{Zp}]+', unicode: true);
String _activityName(String label) =>
    String.fromCharCodes(label.replaceAll(_spaces, ' ').trim().runes.take(64)).trimRight();

/// What you were doing a moment ago, and since when: something that shows again within [keep] of when it stopped
/// (a game that was out of sight for a bit, or restarted; an app you added that a game took the place of) counts on
/// from when it first started instead of starting its time over.
@visibleForTesting
class RecentActivities {
  static const keep = Duration(minutes: 5);
  final _ended = <String, ({DateTime since, DateTime at})>{};

  /// [activity] stopped showing at [now].
  void ended(Activity activity, DateTime now) {
    _ended.removeWhere((_, e) => now.difference(e.at) >= keep);
    _ended['${activity.kind}:${activity.name}'] = (since: activity.since, at: now);
  }

  void clear() => _ended.clear();

  /// Since when [name] (of [kind]), found at [now], has been going: [now], or its earlier start if it's back in time.
  DateTime sinceFor(String name, String kind, DateTime now) {
    final before = _ended.remove('$kind:$name');
    return before != null && now.difference(before.at) < keep ? before.since : now;
  }
}

// Programs' icons as PNGs, by path. An unreadable icon can become available on a later launch.
final _icons = <String, Uint8List>{};

/// The icon of the program at [path] as a small PNG (at most 64 pixels, under the server's 20 kB), or null.
/// [game]: the game an emulator at [path] is running, whose icon its window shows (kept per game, not per program).
Future<Uint8List?> appIconPng(String path, {String? game}) async {
  final key = game == null ? path : '$path\n$game';
  if (_icons.containsKey(key)) return _icons[key];
  final got = await Desktop.appIcon(path, 64, window: game != null);
  Uint8List? png;
  try {
    if (got != null) png = await compute(_png, got);
  } catch (_) {}
  if (png == null) return null;
  if (_icons.length > 200) _icons.clear();
  return _icons[key] = png;
}

/// Whether [path] is an emulator that runs phone games in a window of their own, titled with the game's name (Google
/// Play Games on PC: every game runs in its crosvm.exe).
bool isEmulator(String path) {
  final lower = path.toLowerCase();
  return lower.endsWith(r'\crosvm.exe') && lower.contains(r'\google\play games');
}

Uint8List? _png((int, int, Uint8List) icon) {
  final (width, height, pixels) = icon;
  final image = fromBgra(width, height, pixels);
  for (final side in const [64, 48, 32]) {
    final fit = math.max(image.width, image.height) <= side
        ? image
        : img.copyResize(image, width: side, height: side, interpolation: img.Interpolation.average);
    final png = img.encodePng(fit, level: 9);
    if (png.length <= 19000) return png;
  }
  return null;
}

/// Known games by their program's file name (lower case), wherever they're installed.
const _knownGames = {
  'valorant-win64-shipping.exe': 'VALORANT',
  'league of legends.exe': 'League of Legends',
  'cs2.exe': 'Counter-Strike 2',
  'fortniteclient-win64-shipping.exe': 'Fortnite',
  'robloxplayerbeta.exe': 'Roblox',
  'minecraft.windows.exe': 'Minecraft',
  'gta5.exe': 'Grand Theft Auto V',
  'gta5_enhanced.exe': 'Grand Theft Auto V',
  'r5apex.exe': 'Apex Legends',
  'r5apex_dx12.exe': 'Apex Legends',
  'rocketleague.exe': 'Rocket League',
  'overwatch.exe': 'Overwatch 2',
  'dota2.exe': 'Dota 2',
  'eldenring.exe': 'ELDEN RING',
  'tslgame.exe': 'PUBG: BATTLEGROUNDS',
  'destiny2.exe': 'Destiny 2',
  'rainbowsix.exe': 'Rainbow Six Siege',
  'cod.exe': 'Call of Duty',
  'wow.exe': 'World of Warcraft',
  'diablo iv.exe': 'Diablo IV',
  'hearthstone.exe': 'Hearthstone',
  'among us.exe': 'Among Us',
  'deadbydaylight-win64-shipping.exe': 'Dead by Daylight',
  'marvel-win64-shipping.exe': 'Marvel Rivals',
  'eurotrucks2.exe': 'Euro Truck Simulator 2',
  'zenlesszonezero.exe': 'Zenless Zone Zero',
  'genshinimpact.exe': 'Genshin Impact',
  'starrail.exe': 'Honkai: Star Rail',
};

/// Game stores' library folders (lower case, as in a path): a program in a folder inside one is a game, named after
/// that folder (or its window's title, when that's the same name written better).
const _libraries = [
  r'\steamapps\common\',
  r'\epic games\',
  r'\riot games\',
  r'\xboxgames\',
  r'\gog galaxy\games\',
  r'\gog games\',
  r'\ubisoft game launcher\games\',
  r'\ea games\',
];

/// Folders in those libraries that aren't games (the stores' own programs and shared parts).
const _notGames = {
  'steamworks shared',
  'steam controller configs',
  'steamvr',
  'launcher',
  'directxredist',
  'riot client',
};

/// Programs that come with games but aren't the game (launchers, installers, crash reporters, anti-cheat).
final _helpers = RegExp(
  r'launcher|crash|unins|setup|install|update|helper|redist|anticheat|beservice|bootstrap|overlay|cefprocess|'
  r'webview|reporter|socialclub|^steam\.exe$|^epicgames',
);

/// Programs Windows may take for a game (they can run full screen with DirectX) that aren't one.
final _notGamesAnywhere = RegExp(
  r'^(chrome|msedge|firefox|opera|opera_gx|brave|vivaldi|iexplore|explorer|vlc|mpc-hc64|mpc-hc|mpv|'
  r'potplayer(64|mini64)?|'
  r'wmplayer|video\.ui|microsoft\.media\.player|powerpnt|obs64|obs32|discord|destinova|steamwebhelper)\.exe$',
);

/// Whether a game is open, also one played with a controller, which Windows doesn't count as using the computer.
Future<bool> gameRunning() async => [
  for (final app in await Desktop.runningApps())
    ?gameName(app.path, app.title, windowsSaysGame: app.game, ownName: app.name),
].isNotEmpty;

/// The game [path] (a program's full path) is, with its window titled [title]; null when it isn't one.
/// [windowsSaysGame]: Windows itself takes it for a game (Game Bar's list, or full screen with DirectX in front);
/// such a game anywhere else is named by [ownName] (the program's own name for itself), the window's title or its
/// file name.
@visibleForTesting
String? gameName(String path, String title, {bool windowsSaysGame = false, String ownName = ''}) {
  final lower = path.toLowerCase();
  final exe = lower.substring(lower.lastIndexOf(r'\') + 1);
  if (_knownGames[exe] case final known?) return known;
  if ((exe == 'javaw.exe' || exe == 'java.exe') && title.startsWith('Minecraft')) return 'Minecraft';
  // Google Play Games: the window is titled with the game it runs and the player's Play Games name
  // ("Critical Ops: Multiplayer FPS - FarthestMoonlight133"); only the game is shown, never the account.
  if (isEmulator(path)) {
    var shown = title.split('\n').first.trim();
    final cut = shown.lastIndexOf(' - ');
    if (cut > 0) shown = shown.substring(0, cut).trim();
    return shown.isEmpty || shown.length > 60 || shown.toLowerCase().startsWith('google play games') ? null : shown;
  }
  if (_helpers.hasMatch(exe)) return null;
  for (final library in _libraries) {
    final at = lower.indexOf(library);
    if (at < 0) continue;
    final start = at + library.length;
    final end = path.indexOf(r'\', start);
    if (end < 0) break; // the program sits in the library folder itself
    final folder = path.substring(start, end);
    if (_notGames.contains(folder.toLowerCase())) return null;
    return _nicer(folder, title.trim());
  }
  if (!windowsSaysGame || _notGamesAnywhere.hasMatch(exe)) return null;
  // Engines' generic names ("UnityWndClass", "Unreal Engine") aren't the game's: then the file name.
  bool generic(String s) => RegExp(r'unity|unreal|engine|shipping|win64|launcher', caseSensitive: false).hasMatch(s);
  final own = ownName.trim(), shown = title.trim();
  if (own.isNotEmpty && !generic(own)) return spacedName(own);
  if (shown.isNotEmpty && shown.length <= 40 && !generic(shown)) return spacedName(shown);
  final file = path.substring(path.lastIndexOf(r'\') + 1);
  final bare = file.toLowerCase().endsWith('.exe') ? file.substring(0, file.length - 4) : file;
  return spacedName(
    bare.replaceAll(RegExp(r'[-_](win64|win32|shipping|x64|dx1[12])', caseSensitive: false), '').replaceAll('_', ' '),
  );
}

// The window's title when it's the folder's name written better ("Baldur's Gate 3" for "Baldurs Gate 3"), else the
// folder's name.
String _nicer(String folder, String title) {
  String letters(String s) => s.toLowerCase().replaceAll(RegExp(r'[^\p{L}\p{N}]', unicode: true), '');
  final name = spacedName(folder.replaceAll('_', ' '));
  final key = letters(name);
  if (key.isNotEmpty && letters(title) == key) return title;
  return name;
}
