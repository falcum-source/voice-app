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

/// Starts watching for you sharing your screen, and (in the Windows app) for games. Called once when the app starts.
void watchActivity(AppState state) {
  final streams = _StreamWatcher(state);
  state.voice.addListener(streams.check);
  state.addListener(streams.check);
  Timer.periodic(const Duration(seconds: 30), (_) => streams.check());
  if (!Desktop.available) return;
  final watcher = _ActivityWatcher(state);
  Timer.periodic(const Duration(seconds: 15), (_) => watcher.check());
  state.addListener(watcher.settingsChanged);
  unawaited(watcher.check());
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

  String? _sent; // where the server was last told you're live ("room:ID" or "call:ID"; null: it wasn't)
  DateTime _sentAt = DateTime(0);
  bool _sending = false;
  DateTime _notBefore = DateTime(0); // after a failed try: when the next one may go
  String? _live; // where you were live at the last check, and since when
  DateTime _since = DateTime(0);

  DateTime? _stoppedAt; // when your screen was last found no longer shared, in the call it was shared in
  Timer? _lookAgain;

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
    if (_sending) return;
    if (!state.signedIn) {
      _sent = null; // signed out: nothing to tell, and the next account starts clean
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
    // Only this app's own stream is ever taken back: another of your devices may be the one that's live.
    if (where == _sent && (where == null || DateTime.now().difference(_sentAt) < const Duration(minutes: 2))) return;
    if (DateTime.now().isBefore(_notBefore)) return;
    _sending = true;
    var sent = false;
    try {
      final at = where?.indexOf(':') ?? -1;
      await state.api.setStreaming(
        roomId: where != null && where.startsWith('room:') ? where.substring(at + 1) : null,
        callId: where != null && where.startsWith('call:') ? where.substring(at + 1) : null,
      );
      _sent = where;
      _sentAt = DateTime.now();
      sent = true;
    } catch (e) {
      // Offline, or a server from before this: tried again in half a minute, not at every change in the call.
      debugPrint('Streaming: $e');
      _notBefore = DateTime.now().add(const Duration(seconds: 30));
    } finally {
      _sending = false;
    }
    if (sent && _where != where) unawaited(check()); // it changed while that was on its way
  }
}

class _ActivityWatcher {
  _ActivityWatcher(this.state);
  final AppState state;

  Activity? _sent; // what the server was last told (null: nothing)
  DateTime _sentAt = DateTime(0);
  int _missed = 0; // checks in a row without the current one
  final _recent = RecentActivities();
  // Programs (lower-case paths) Windows took for a game while they were in front, full screen: they stay games
  // behind other windows too, for as long as they run.
  final _windowsGames = <String>{};
  bool _checking = false;
  String? _music; // the Spotify window title the server was last told (null: nothing)
  DateTime _musicAt = DateTime(0);
  bool _on = true;
  String _apps = '';

  // Turning it off, signing out or changing the added apps shows at once, not at the next check.
  void settingsChanged() {
    final on = state.shareActivity && state.signedIn;
    final apps = ActivityApp.listToJson(state.activityApps);
    if (on == _on && apps == _apps) return;
    _on = on;
    _apps = apps;
    unawaited(check());
  }

  Future<void> check() async {
    if (_checking) return;
    _checking = true;
    try {
      await _check();
    } catch (e) {
      debugPrint('Activity: $e');
    } finally {
      _checking = false;
    }
  }

  Future<void> _check() async {
    if (state.signedIn) {
      try {
        await _checkMusic();
      } catch (e) {
        debugPrint('Spotify: $e');
      }
    } else {
      _music = null;
    }
    if (!state.signedIn) {
      _sent = null;
      _recent.clear(); // the next account starts clean
      state.setMyActivity(null);
      return;
    }
    if (!state.shareActivity) {
      state.setMyActivity(null);
      return _send(null);
    }
    // What's running that counts: by the name it shows with.
    final found = <String, ({String kind, bool inFront, String path})>{};
    final apps = await Desktop.runningApps();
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
      final name = added?.label ?? game;
      if (name == null) continue;
      final had = found[name];
      found[name] = (
        kind: game != null ? 'playing' : 'using',
        inFront: (had?.inFront ?? false) || app.foreground || app.fullscreen,
        path: had?.path ?? app.path,
      );
    }
    // A game comes before an app you added; within that, the one already shown stays, else the one in front.
    final best = found.values.any((f) => f.kind == 'playing') ? 'playing' : 'using';
    final current = state.myActivity;
    final candidates = found.entries.where((f) => f.value.kind == best).toList();
    Activity? next;
    if (current != null && candidates.any((f) => f.key == current.name && f.value.kind == current.kind)) {
      next = current;
      _missed = 0;
    } else if (candidates.isNotEmpty) {
      final pick = candidates.where((f) => f.value.inFront).firstOrNull ?? candidates.first;
      final since = _recent.sinceFor(pick.key, pick.value.kind, DateTime.now());
      final icon = await appIconPng(pick.value.path, game: isEmulator(pick.value.path) ? pick.key : null);
      next = Activity(pick.key, since, kind: pick.value.kind, icon: icon);
      _missed = 0;
    } else if (current != null && ++_missed < 2) {
      next = current; // a game can close its window for a moment (loading, changing the display mode)
    }
    if (current != null && !identical(next, current)) _recent.ended(current, DateTime.now());
    state.setMyActivity(next);
    await _send(next);
  }

  // What the Spotify app is playing (its window says "Artist - Song"), for "Listening to" on your card: told when it
  // changes and again every minute while it lasts (the server takes it as over after a few minutes without). Whether
  // it shows is the server's (Settings → Privacy & Security → Activity → Spotify), so it's always sent.
  Future<void> _checkMusic() async {
    final title = await Desktop.spotifyTitle();
    if (title == null) return; // an app from before this
    final now = title.contains(' - ') ? title : null;
    if (now == _music && (now == null || DateTime.now().difference(_musicAt) < const Duration(minutes: 1))) return;
    await state.api.setListening(now);
    _music = now;
    _musicAt = DateTime.now();
  }

  // Only when it changed, and again every 3 minutes while it lasts (the server forgets it when it restarts).
  Future<void> _send(Activity? activity) async {
    final same = activity?.name == _sent?.name && activity?.kind == _sent?.kind && activity?.icon == _sent?.icon;
    if (same && (activity == null || DateTime.now().difference(_sentAt) < const Duration(minutes: 3))) return;
    await state.api.setActivity(activity);
    _sent = activity;
    _sentAt = DateTime.now();
  }
}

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

// Programs' icons as PNGs, by path (null: none could be read).
final _icons = <String, Uint8List?>{};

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
  return spacedName(bare
      .replaceAll(RegExp(r'[-_](win64|win32|shipping|x64|dx1[12])', caseSensitive: false), '')
      .replaceAll('_', ' '));
}

// The window's title when it's the folder's name written better ("Baldur's Gate 3" for "Baldurs Gate 3"), else the
// folder's name.
String _nicer(String folder, String title) {
  String letters(String s) => s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
  final name = spacedName(folder.replaceAll('_', ' '));
  if (title.isNotEmpty && letters(title) == letters(name)) return title;
  return name;
}
