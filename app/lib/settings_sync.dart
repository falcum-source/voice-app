import 'dart:async';

import 'alerts.dart';
import 'api.dart';
import 'ui/theme.dart';

/// Keeps your settings on your account (`/api/me/settings`), so the website and the apps are the same for you: the
/// look (under `appearance`) and what tells you about new messages and which servers you muted (under
/// `notifications`, see alerts.dart), your favourite emojis (under `emojis`) and your server list's order and folders
/// (under `serverFolders`) and the chats you pinned in Home (under `pinnedDms`); other keys in the settings object
/// are kept as they are.
/// The device keeps its own copy too (in SharedPreferences), so the app opens with the right look.
class SettingsSync {
  SettingsSync(this.api, this.alerts) {
    Appearance.instance.onUserChange = _changed;
    alerts.onUserChange = _changed;
  }

  final Api api;
  final Alerts alerts;

  /// Your favourite emojis: read from the app's state when saving, and handed to it when the account's arrive.
  List<String> Function() favorites = () => const [];
  void Function(List<String>) applyFavorites = (_) {};

  /// The favourites were changed here: saved to the account soon.
  void favoritesChanged() => _changed();

  /// Your server list's order and folders (see server_folders.dart), the same way.
  List<Object> Function() serverFolders = () => const [];
  void Function(Object?) applyServerFolders = (_) {};
  void serverFoldersChanged() => _changed();

  /// The DMs and group chats you pinned to the top of your messages (their ids), the same way.
  List<String> Function() pinnedDms = () => const [];
  void Function(List<String>) applyPinnedDms = (_) {};
  void pinnedDmsChanged() => _changed();
  Map<String, dynamic> _settings = {};
  Timer? _save;
  int _session = 0; // goes up on each sign-in and sign-out, so an answer for an earlier account is ignored
  bool _loaded = false; // the account's settings have been fetched
  bool _changedEarly = false; // the look or notifications were changed before they were

  /// Just signed in (or opened signed in): take on the account's look and notification choices, or, if it has none
  /// yet, save this device's to it.
  Future<void> start() async {
    final session = ++_session;
    _loaded = false;
    _changedEarly = false;
    try {
      final (_, settings) = await api.myProfileAndSettings();
      if (session != _session) return;
      _settings = settings;
      _loaded = true;
      final look = settings['appearance'];
      final notifications = settings['notifications'];
      final saved = settings['emojis'];
      final favorites = saved is Map<String, dynamic> ? saved['favorites'] : null;
      if (!_changedEarly && look is Map<String, dynamic>) Appearance.instance.applyJson(look);
      if (!_changedEarly && notifications is Map<String, dynamic>) alerts.applyJson(notifications);
      if (!_changedEarly && favorites is List) applyFavorites([for (final e in favorites) if (e is String) e]);
      final folders = settings['serverFolders'];
      if (!_changedEarly && folders is List) applyServerFolders(folders);
      final pins = settings['pinnedDms'];
      if (!_changedEarly && pins is List) applyPinnedDms([for (final p in pins) if (p is String) p]);
      if (_changedEarly || look is! Map<String, dynamic> || notifications is! Map<String, dynamic> || favorites is! List) {
        await _upload(session);
      }
    } catch (_) {
      // Offline: keep the device's look; the next sign-in or app start tries again.
    }
  }

  /// Signed out: the look goes back to the defaults here (not on the account), so the next account starts clean.
  void stop() {
    _session++;
    _save?.cancel();
    _loaded = false;
    _settings = {};
    Appearance.instance.resetLocal();
    alerts.resetChoices();
  }

  void _changed() {
    if (api.token == null) return;
    if (!_loaded) {
      _changedEarly = true; // saved once the account's settings arrive (see start)
      return;
    }
    _save?.cancel();
    final session = _session;
    _save = Timer(const Duration(seconds: 1), () => unawaited(_upload(session)));
  }

  Future<void> _upload(int session) async {
    try {
      // Fetched again first, so a setting another device saved meanwhile isn't lost.
      final (_, fresh) = await api.myProfileAndSettings();
      if (session != _session) return;
      _settings = fresh;
    } catch (_) {}
    if (session != _session) return;
    final saved = _settings['appearance'];
    final emojis = _settings['emojis'];
    _settings = {
      ..._settings,
      'appearance': {if (saved is Map<String, dynamic>) ...saved, ...Appearance.instance.toJson()},
      'notifications': alerts.toJson(),
      'emojis': {if (emojis is Map<String, dynamic>) ...emojis, 'favorites': favorites()},
      'serverFolders': serverFolders(),
      'pinnedDms': pinnedDms(),
    };
    try {
      await api.saveSettings(_settings);
    } catch (_) {}
  }
}
