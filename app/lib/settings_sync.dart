import 'dart:async';

import 'alerts.dart';
import 'api.dart';
import 'ui/theme.dart';

/// Keeps your settings on your account (`/api/me/settings`), so the website and the apps are the same for you: the
/// look (under `appearance`) and what tells you about new messages and which servers you muted (under
/// `notifications`, see alerts.dart); other keys in the settings object are kept as they are.
/// The device keeps its own copy too (in SharedPreferences), so the app opens with the right look.
class SettingsSync {
  SettingsSync(this.api, this.alerts) {
    Appearance.instance.onUserChange = _changed;
    alerts.onUserChange = _changed;
  }

  final Api api;
  final Alerts alerts;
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
      if (!_changedEarly && look is Map<String, dynamic>) Appearance.instance.applyJson(look);
      if (!_changedEarly && notifications is Map<String, dynamic>) alerts.applyJson(notifications);
      if (_changedEarly || look is! Map<String, dynamic> || notifications is! Map<String, dynamic>) await _upload(session);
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
    _settings = {
      ..._settings,
      'appearance': {if (saved is Map<String, dynamic>) ...saved, ...Appearance.instance.toJson()},
      'notifications': alerts.toJson(),
    };
    try {
      await api.saveSettings(_settings);
    } catch (_) {}
  }
}
