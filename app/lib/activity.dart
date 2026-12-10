// "What you're playing": the Windows app looks at the apps with a window open every 15 seconds and, when one is a game,
// tells the server, so it shows on your profile card ("Playing Hollow Knight, for 25 min"). A game is one of the known
// ones below, or anything installed in a game store's library folder (Steam, Epic, Riot, Xbox, GOG, Ubisoft, EA).
// Turned off in Settings → Privacy & safety. The phone apps and the website can't see other apps, so they show nothing.
import 'dart:async';

import 'package:flutter/foundation.dart';

import 'api.dart';
import 'desktop.dart';
import 'state.dart';

/// Starts watching for games. Called once when the app starts (does nothing outside the Windows app).
void watchActivity(AppState state) {
  if (!Desktop.available) return;
  final watcher = _ActivityWatcher(state);
  Timer.periodic(const Duration(seconds: 15), (_) => watcher.check());
  state.addListener(watcher.settingsChanged);
  unawaited(watcher.check());
}

class _ActivityWatcher {
  _ActivityWatcher(this.state);
  final AppState state;

  Activity? _sent; // what the server was last told (null: nothing)
  DateTime _sentAt = DateTime(0);
  int _missed = 0; // checks in a row without the current game
  bool _checking = false;
  bool _on = true;

  // Turning it off (or signing out) clears it at once, not at the next check.
  void settingsChanged() {
    final on = state.shareActivity && state.signedIn;
    if (on == _on) return;
    _on = on;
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
    if (!state.signedIn) {
      _sent = null;
      state.setMyActivity(null);
      return;
    }
    if (!state.shareActivity) {
      state.setMyActivity(null);
      return _send(null);
    }
    final games = <String, bool>{}; // name → in front or full screen
    for (final app in await Desktop.runningApps()) {
      final name = gameName(app.path, app.title);
      if (name != null) games[name] = (games[name] ?? false) || app.foreground || app.fullscreen;
    }
    final current = state.myActivity;
    Activity? next;
    if (current != null && games.containsKey(current.name)) {
      next = current; // still playing: stays, whatever else opened
      _missed = 0;
    } else if (games.isNotEmpty) {
      final name = games.entries.where((g) => g.value).firstOrNull?.key ?? games.keys.first;
      next = Activity(name, DateTime.now());
      _missed = 0;
    } else if (current != null && ++_missed < 2) {
      next = current; // a game can close its window for a moment (loading, changing the display mode)
    }
    state.setMyActivity(next);
    await _send(next);
  }

  // Only when it changed, and again every 3 minutes while playing (the server forgets it when it restarts).
  Future<void> _send(Activity? activity) async {
    final same = activity?.name == _sent?.name;
    if (same && (activity == null || DateTime.now().difference(_sentAt) < const Duration(minutes: 3))) return;
    await state.api.setActivity(activity);
    _sent = activity;
    _sentAt = DateTime.now();
  }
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

/// The game [path] (a program's full path) is, with its window titled [title]; null when it isn't one.
@visibleForTesting
String? gameName(String path, String title) {
  final lower = path.toLowerCase();
  final exe = lower.substring(lower.lastIndexOf(r'\') + 1);
  if (_knownGames[exe] case final known?) return known;
  if ((exe == 'javaw.exe' || exe == 'java.exe') && title.startsWith('Minecraft')) return 'Minecraft';
  if (_helpers.hasMatch(exe)) return null;
  for (final library in _libraries) {
    final at = lower.indexOf(library);
    if (at < 0) continue;
    final start = at + library.length;
    final end = path.indexOf(r'\', start);
    if (end < 0) return null; // the program sits in the library folder itself
    final folder = path.substring(start, end);
    if (_notGames.contains(folder.toLowerCase())) return null;
    return _nicer(folder, title.trim());
  }
  return null;
}

// The window's title when it's the folder's name written better ("Baldur's Gate 3" for "Baldurs Gate 3"), else the
// folder's name.
String _nicer(String folder, String title) {
  String letters(String s) => s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
  final name = folder.replaceAll('_', ' ').trim();
  if (title.isNotEmpty && letters(title) == letters(name)) return title;
  return name;
}
