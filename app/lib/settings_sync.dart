import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'alerts.dart';
import 'api.dart';

/// Account settings sync between devices. Appearance stays in local preferences,
/// including when the user signs out.
///
/// Each section is saved on its own: a device only writes the ones changed on it, and takes the others as the
/// account has them. (It used to write all of them at each change, so an app left open put its older server order
/// back over the one you had just made on another device.) The server says when another device saved ([seen]), so
/// open apps follow at once, not only when next opened.
class SettingsSync {
  SettingsSync(this.api, Alerts alerts)
    : notifications = alerts.toJson,
      applyNotifications = alerts.applyJson,
      _resetLocal = alerts.resetChoices {
    alerts.onUserChange = () => _changed(_notifications);
  }

  /// For tests without the app's notification choices.
  @visibleForTesting
  SettingsSync.bare(
    this.api, {
    required this.notifications,
    required this.applyNotifications,
  }) : _resetLocal = (() {});

  void Function(ProfileLook)? onProfile;

  static const _notifications = 'notifications';
  static const _emojis = 'emojis';
  static const _folders = 'serverFolders';
  static const _pins = 'pinnedDms';
  static const _hidden = 'hiddenStreaks';

  final Api api;

  final Map<String, dynamic> Function() notifications;
  final void Function(Map<String, dynamic>) applyNotifications;
  final void Function() _resetLocal;

  /// Your favourite emojis: read from the app's state when saving, and handed to it when the account's arrive.
  List<String> Function() favorites = () => const [];
  void Function(List<String>) applyFavorites = (_) {};

  /// The favourites were changed here: saved to the account soon.
  void favoritesChanged() => _changed(_emojis);

  /// Your server list's order and folders (see server_folders.dart), the same way.
  List<Object> Function() serverFolders = () => const [];
  void Function(Object?) applyServerFolders = (_) {};
  void serverFoldersChanged() => _changed(_folders);

  /// The DMs and group chats you pinned to the top of your messages (their ids), the same way.
  List<String> Function() pinnedDms = () => const [];
  void Function(List<String>) applyPinnedDms = (_) {};
  void pinnedDmsChanged() => _changed(_pins);

  /// DM ids whose streaks you chose to hide.
  List<String> Function() hiddenStreaks = () => const [];
  void Function(List<String>) applyHiddenStreaks = (_) {};
  void hiddenStreaksChanged() => _changed(_hidden);

  /// What has to outlast the app: which sections were changed here and aren't on the account yet, and what the account
  /// had then. A change made offline, or just before the app closed, was otherwise undone by the account's older
  /// settings the next time it opened.
  String? Function() kept = () => null;
  void Function(String?) keep = (_) {};

  /// The account's settings as last fetched or saved.
  Map<String, dynamic> _settings = {};

  /// What was changed on this device and isn't on the account yet, and what of it is being saved right now.
  final _unsaved = <String>{};
  final _saving = <String>{};

  /// Changed in an earlier run of the app, and the account's settings from before the unsaved changes.
  final _earlier = <String>{};
  Map<String, dynamic> _base = {};
  Timer? _save;
  Timer? _retry;
  Future<void> _work = Future.value(); // one fetch or save at a time, in order
  int _session = 0; // goes up on each sign-in and sign-out, so an answer for an earlier account is ignored
  bool _loaded = false; // the account's settings have been fetched
  String? _mark; // the server's mark for the settings (see [seen])

  /// Load account settings and seed missing sections from this device. [first]: the profile and settings that came
  /// with the check of who you are just now, so they aren't asked for again.
  Future<void> start([(ProfileLook, Map<String, dynamic>)? first]) {
    final session = ++_session;
    _loaded = false;
    _settings = {};
    _mark = null;
    _base = {};
    _earlier.clear();
    try {
      final json = jsonDecode(kept() ?? '{}') as Map<String, dynamic>;
      _base = json['account'] as Map<String, dynamic>? ?? {};
      _earlier.addAll([...json['unsaved'] as List? ?? const []].cast<String>());
    } catch (_) {}
    return _queue(session, first);
  }

  void _keep() => keep(
    jsonEncode({
      'account': _base,
      'unsaved': [..._unsaved.union(_saving).union(_earlier)],
    }),
  );

  /// Clear account choices on sign-out.
  void stop() {
    _session++;
    _save?.cancel();
    _retry?.cancel();
    _loaded = false;
    _settings = {};
    _unsaved.clear();
    _saving.clear();
    _earlier.clear();
    _base = {};
    keep(null);
    _mark = null;
    _resetLocal();
  }

  /// The server's mark for your settings, from each answer about calls (see AppState's calls watch): it changes
  /// when a device saves them, and then they're fetched here. Null from a server too old to say.
  void seen(String? mark) {
    if (mark == null || mark == _mark) return;
    final first = _mark == null;
    _mark = mark;
    if (!first) unawaited(_queue(_session)); // the first is from around when [start] fetched them
  }

  void _changed(String key) {
    if (api.token == null) return;
    _unsaved.add(key);
    _keep();
    if (!_loaded) return; // saved once the account's settings arrive (see _sync)
    _save?.cancel();
    final session = _session;
    _save = Timer(const Duration(seconds: 1), () => unawaited(_queue(session)));
  }

  Future<void> _queue(int session, [(ProfileLook, Map<String, dynamic>)? first]) =>
      _work = _work.then((_) => _sync(session, first)).catchError((Object _) {});

  /// Fetches the account's settings, takes on what another device changed, and saves what was changed here.
  Future<void> _sync(int session, (ProfileLook, Map<String, dynamic>)? first) async {
    if (session != _session) return;
    _save?.cancel();
    _retry?.cancel();
    final Map<String, dynamic> fresh;
    try {
      final (profile, settings) = first ?? await api.myProfileAndSettings();
      if (session != _session) return;
      onProfile?.call(profile);
      // Older servers can return a saved appearance. Never echo it on a later save.
      fresh = {...settings}..remove('appearance');
    } catch (_) {
      _later(session); // offline: this device keeps its own for now
      return;
    }
    if (session != _session) return;
    _take(fresh);
    _keep();
    if (_unsaved.isEmpty) return;
    final keys = {..._unsaved};
    _unsaved.clear();
    _saving.addAll(keys);
    final Map<String, dynamic> next;
    try {
      // As the server will give it back, so it compares the same later.
      next = jsonDecode(jsonEncode({...fresh, for (final key in keys) key: _mine(key, fresh[key])})) as Map<String, dynamic>;
    } catch (_) {
      return;
    }
    _settings = next;
    try {
      await api.saveSettings(next, changed: keys);
      if (session == _session) _base = next;
    } on ApiException catch (e) {
      if (session != _session) return;
      // Refused (too big, say): trying the same again won't help. Anything else is tried again.
      if (e.status >= 400 && e.status < 500 && e.status != 429) return;
      _unsaved.addAll(keys);
      _later(session);
    } catch (_) {
      if (session != _session) return;
      _unsaved.addAll(keys);
      _later(session);
    } finally {
      _saving.clear();
      if (session == _session) _keep();
    }
  }

  void _later(int session) {
    _retry?.cancel();
    _retry = Timer(const Duration(seconds: 20), () => unawaited(_queue(session)));
  }

  /// This device's value for [key], to save over the account's ([saved]).
  Object _mine(String key, Object? saved) => switch (key) {
    _notifications => notifications(),
    _emojis => {if (saved is Map<String, dynamic>) ...saved, 'favorites': favorites()},
    _folders => serverFolders(),
    _hidden => hiddenStreaks(),
    _ => pinnedDms(),
  };

  /// The account's settings arrived: what differs from the last time and wasn't changed here meanwhile is taken on.
  /// The first time, what the account doesn't have yet is saved from this device.
  void _take(Map<String, dynamic> fresh) {
    final before = _settings;
    // Another device chose something else since: that's the newer choice.
    _unsaved.addAll(_earlier.where((key) => _same(fresh[key], _base[key])));
    _earlier.clear();
    _base = _settings = fresh;
    bool isNew(String key) => !_unsaved.contains(key) && !_same(fresh[key], before[key]);
    final notificationsNow = fresh[_notifications];
    final emojis = fresh[_emojis];
    final favoritesNow = emojis is Map<String, dynamic> ? emojis['favorites'] : null;
    final folders = fresh[_folders];
    final pins = fresh[_pins];
    final hidden = fresh[_hidden];
    if (notificationsNow is Map<String, dynamic> && isNew(_notifications)) applyNotifications(notificationsNow);
    if (favoritesNow is List && isNew(_emojis)) applyFavorites([for (final e in favoritesNow) if (e is String) e]);
    if (folders is List && isNew(_folders)) applyServerFolders(folders);
    if (pins is List && isNew(_pins)) applyPinnedDms([for (final p in pins) if (p is String) p]);
    if (hidden is List && isNew(_hidden)) applyHiddenStreaks([for (final p in hidden) if (p is String) p]);
    if (_loaded) return;
    _loaded = true;
    if (notificationsNow is! Map<String, dynamic>) _unsaved.add(_notifications);
    if (favoritesNow is! List) _unsaved.add(_emojis);
    if (folders is! List && serverFolders().isNotEmpty) _unsaved.add(_folders);
    if (pins is! List && pinnedDms().isNotEmpty) _unsaved.add(_pins);
    if (hidden is! List && hiddenStreaks().isNotEmpty) _unsaved.add(_hidden);
  }

  static bool _same(Object? a, Object? b) {
    if (a is Map && b is Map) {
      return a.length == b.length && a.keys.every((k) => b.containsKey(k) && _same(a[k], b[k]));
    }
    if (a is List && b is List) {
      if (a.length != b.length) return false;
      for (var i = 0; i < a.length; i++) {
        if (!_same(a[i], b[i])) return false;
      }
      return true;
    }
    return a == b;
  }
}
