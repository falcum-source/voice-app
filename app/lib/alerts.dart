// Telling you something's new: a sound for a ping (an @mention or a reply to you in a server) or a DM, a notification
// when the app isn't in front, the unread number on the Windows taskbar button and in the website's tab, and a
// flashing taskbar button. Do not disturb keeps it all quiet but the number.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:window_manager/window_manager.dart';

import 'api.dart';
import 'desktop.dart';
import 'page_title.dart';
import 'sounds.dart';
import 'ui/theme.dart' show appName, isTestApp;

class Alerts {
  Alerts(this._prefs) {
    notificationsOn = _prefs.getBool('alerts.notifications') ?? !kIsWeb; // the website asks first (see setNotifications)
    Sounds.instance.messageSounds = _prefs.getBool('alerts.messageSounds') ?? true;
    Sounds.instance.voiceSounds = _prefs.getBool('alerts.voiceSounds') ?? true;
    WidgetsBinding.instance.addObserver(_Lifecycle(this));
  }

  final SharedPreferences _prefs;

  /// Notifications from the system (Windows, Android or the browser) while the app isn't in front.
  bool notificationsOn = false;

  /// Opens what a notification was about: `dm:ID` or `group:ID`.
  void Function(String target)? onOpen;

  /// Whether you're in do not disturb (no sounds or notifications then).
  bool Function() quiet = () => false;

  /// The DM or group chat being looked at, if any (its new messages don't need telling about).
  String? Function() openDm = () => null;

  final _plugin = FlutterLocalNotificationsPlugin();
  bool _ready = false;
  int _nextId = 1;

  Map<String, int>? _mentions; // server → its @mentions of you
  Map<String, int>? _unread; // DM or group chat → unread messages
  int _shownCount = -1;
  bool _inFront = true;

  // ---------- Settings ----------

  Future<void> setNotifications(bool on) async {
    if (on) {
      await _start();
      if (!await _askPermission()) on = false;
    }
    notificationsOn = on;
    await _prefs.setBool('alerts.notifications', on);
  }

  Future<void> setMessageSounds(bool on) async {
    Sounds.instance.messageSounds = on;
    await _prefs.setBool('alerts.messageSounds', on);
  }

  Future<void> setVoiceSounds(bool on) async {
    Sounds.instance.voiceSounds = on;
    await _prefs.setBool('alerts.voiceSounds', on);
  }

  /// The sound settings, to keep with your account.
  Map<String, dynamic> get soundSettings => {
    'messages': Sounds.instance.messageSounds,
    'voice': Sounds.instance.voiceSounds,
  };

  void applySoundSettings(Map<String, dynamic> json) {
    if (json['messages'] is bool) unawaited(setMessageSounds(json['messages'] as bool));
    if (json['voice'] is bool) unawaited(setVoiceSounds(json['voice'] as bool));
  }

  // ---------- Starting ----------

  /// Gets notifications ready (asking on Android 13 and later, once, if they're on).
  Future<void> start() async {
    if (notificationsOn) {
      await _start();
      if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) await _askPermission();
    }
  }

  Future<void> _start() async {
    if (_ready) return;
    try {
      await _plugin.initialize(
        settings: InitializationSettings(
          android: const AndroidInitializationSettings('@mipmap/ic_launcher'),
          linux: const LinuxInitializationSettings(defaultActionName: 'Open'),
          windows: WindowsInitializationSettings(
            appName: appName,
            appUserModelId: isTestApp ? 'Falcum.Destinova.Test' : 'Falcum.Destinova',
            guid: isTestApp ? '0d5f2f53-3a51-4f0b-9a57-7e3f3f8c2a14' : '6a0e8a8e-2f3c-4f39-8a3e-5c1b9f0d7e21',
          ),
        ),
        onDidReceiveNotificationResponse: (response) => _opened(response.payload),
      );
      _ready = true;
    } catch (e) {
      debugPrint('Notifications unavailable: $e');
    }
  }

  Future<bool> _askPermission() async {
    try {
      if (kIsWeb) {
        final web = _plugin.resolvePlatformSpecificImplementation<WebFlutterLocalNotificationsPlugin>();
        if (web == null) return false;
        if (web.permissionStatus == WebNotificationPermission.granted) return true;
        return await web.requestNotificationsPermission() ?? false;
      }
      if (defaultTargetPlatform == TargetPlatform.android) {
        return (await Permission.notification.request()).isGranted;
      }
    } catch (e) {
      debugPrint('Notification permission: $e');
    }
    return true;
  }

  void _opened(String? target) {
    if (target == null || target.isEmpty) return;
    if (Desktop.available) {
      unawaited(windowManager.show());
      unawaited(windowManager.focus());
    }
    onOpen?.call(target);
  }

  // ---------- What's new ----------

  /// Your servers were loaded again: a server with more mentions of you than before pings.
  void groupsLoaded(List<GroupSummary> groups) {
    final now = {for (final g in groups) g.id: g.mentions};
    final before = _mentions;
    _mentions = now;
    _updateCount();
    if (before == null) return; // just started: what was already there isn't new
    for (final g in groups) {
      final added = g.mentions - (before[g.id] ?? 0);
      if (added > 0) {
        unawaited(
          _tell(
            ping: true,
            title: g.name,
            body: added == 1 ? 'You were mentioned in ${g.name}' : '$added new mentions in ${g.name}',
            target: 'group:${g.id}',
          ),
        );
      }
    }
  }

  /// Your DMs and group chats were loaded again: one with more unread messages than before gets a sound.
  void dmsLoaded(List<DmChat> dms) {
    final now = {for (final d in dms) d.id: d.unread};
    final before = _unread;
    _unread = now;
    _updateCount();
    if (before == null) return;
    for (final d in dms) {
      if (d.unread > (before[d.id] ?? 0)) {
        unawaited(_tell(ping: false, title: d.title, body: d.lastText ?? 'New message', target: 'dm:${d.id}', dmId: d.id));
      }
    }
  }

  /// Signed out: nothing's unread any more.
  void clear() {
    _mentions = null;
    _unread = null;
    _updateCount();
  }

  int get count {
    var total = 0;
    for (final n in _mentions?.values ?? const <int>[]) {
      total += n;
    }
    for (final n in _unread?.values ?? const <int>[]) {
      total += n;
    }
    return total;
  }

  void _updateCount({bool force = false}) {
    final total = count;
    if (total == _shownCount && !force) return;
    _shownCount = total;
    unawaited(Desktop.badge(total));
    if (kIsWeb) setUnreadInTitle(total);
  }

  /// The website's title is set again when the app's look changes (losing the number), so it's put back.
  void refreshTitle() {
    if (kIsWeb) WidgetsBinding.instance.addPostFrameCallback((_) => _updateCount(force: true));
  }

  Future<bool> _appInFront() async {
    if (kIsWeb) return pageInFront();
    if (Desktop.available) return await Desktop.focused() ?? _inFront;
    return _inFront;
  }

  Future<void> _tell({
    required bool ping,
    required String title,
    required String body,
    required String target,
    String? dmId,
  }) async {
    if (quiet()) return;
    final inFront = await _appInFront();
    // A new message in the chat you're looking at needs no telling.
    if (dmId != null && inFront && openDm() == dmId) return;
    if (ping) {
      Sounds.instance.pinged();
    } else {
      Sounds.instance.message();
    }
    if (inFront) return;
    unawaited(Desktop.flash());
    if (!notificationsOn) return;
    await _start();
    if (!_ready) return;
    try {
      await _plugin.show(
        id: _nextId++,
        title: title,
        body: body,
        payload: target,
        notificationDetails: const NotificationDetails(
          android: AndroidNotificationDetails(
            'messages',
            'Messages and mentions',
            channelDescription: 'New direct messages, and when someone mentions you.',
            importance: Importance.high,
            priority: Priority.high,
            playSound: false, // the app plays its own sound
          ),
          windows: WindowsNotificationDetails(),
        ),
      );
    } catch (e) {
      debugPrint('Couldn’t show a notification: $e');
    }
  }
}

// Whether the phone app is open in front (the PC app asks Windows; the website asks the browser).
class _Lifecycle extends WidgetsBindingObserver {
  _Lifecycle(this.alerts);
  final Alerts alerts;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    alerts._inFront = state == AppLifecycleState.resumed;
  }
}
