// Telling you something's new: a sound and a notification (when the app isn't in front) for a DM, a group chat
// message, an @mention or a reply to you in a server, each as you chose in Settings → Notifications (by default a
// sound for each); the ringtone while someone calls you, and a notification with Answer and Decline while the app isn't
// in front (the Windows app's own banner, Windows' own or Android's); the unread number on the Windows taskbar button and in the website's
// tab, and a flashing taskbar button. Servers you muted stay quiet and out of the number. Do not disturb keeps it all
// quiet but the number. Your choices and muted servers follow your account (see settings_sync.dart); whether this
// device shows notifications at all is kept on the device.
import 'markdown.dart';

import 'dart:async';
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:window_manager/window_manager.dart';

import 'api.dart';
import 'avatars.dart';
import 'image_resources.dart';
import 'ui/custom_emoji.dart' show customEmojisAsNames;
import 'ui/gif_picker.dart' show isLoneGifLink;
import 'desktop.dart';
import 'notification_picture.dart';
import 'page_title.dart';
import 'sounds.dart';
import 'ui/theme.dart' show Avatar, appName, isTestApp;

/// What can tell you something: a message in a DM or a group chat, or in a server an @mention of you or a reply to you.
enum AlertKind {
  dm('Direct messages', 'Someone sends you a message in a DM.'),
  groupChat('Group chats', 'A new message in a group chat you’re in.'),
  mention('@mentions', 'Someone @mentions you in a server.'),
  reply('Replies', 'Someone replies to one of your messages in a server.');

  const AlertKind(this.label, this.description);
  final String label;
  final String description;
}

/// For one [AlertKind]: whether it plays a sound, and whether it shows a notification.
class AlertChoice {
  const AlertChoice({required this.sound, required this.notify});
  final bool sound;
  final bool notify;

  Map<String, dynamic> toJson() => {'sound': sound, 'notify': notify};
}

const _defaultChoices = {
  AlertKind.dm: AlertChoice(sound: true, notify: true),
  AlertKind.groupChat: AlertChoice(sound: true, notify: true),
  AlertKind.mention: AlertChoice(sound: true, notify: true),
  AlertKind.reply: AlertChoice(sound: true, notify: true),
};

class Alerts extends ChangeNotifier {
  Alerts(this._prefs) {
    notificationsOn =
        _prefs.getBool('alerts.notifications') ?? !kIsWeb; // the website asks first (see setNotifications)
    Sounds.instance.voiceSounds = _prefs.getBool('alerts.voiceSounds') ?? true;
    Sounds.instance.ringSound = _prefs.getBool('alerts.ringSound') ?? true;
    Sounds.instance.setAlertVolume(_prefs.getDouble('alerts.soundVolume') ?? 1);
    try {
      _applyJson(jsonDecode(_prefs.getString('alerts.choices') ?? '{}') as Map<String, dynamic>);
    } catch (_) {}
    // Before there were choices, one switch turned all message sounds off.
    if (_prefs.getBool('alerts.messageSounds') == false && _prefs.getString('alerts.choices') == null) {
      for (final kind in AlertKind.values) {
        _choices[kind] = AlertChoice(sound: false, notify: _choices[kind]!.notify);
      }
    }
    WidgetsBinding.instance.addObserver(_Lifecycle(this));
  }

  final SharedPreferences _prefs;

  final _choices = Map<AlertKind, AlertChoice>.of(_defaultChoices);
  final _muted = <String>{};

  /// Called when a choice that follows your account changes (to save it there).
  void Function()? onUserChange;

  /// Notifications from the system (Windows, Android or the browser) while the app isn't in front.
  bool notificationsOn = false;

  /// Whether your replies in servers ping the person they answer, to begin with (the @ in the reply bar changes it
  /// for one reply). Follows your account.
  bool replyPing = true;

  void setReplyPing(bool on) {
    if (replyPing == on) return;
    replyPing = on;
    _changed();
  }

  /// The Windows app: notifications in the app's own style, a card sliding down at the top of the screen like a
  /// phone's (windows/runner/banner.cpp), instead of Windows' own. On unless turned off; kept on this device.
  bool get ownBanners => Desktop.available && (_prefs.getBool('alerts.ownBanners') ?? true);

  Future<void> setOwnBanners(bool on) async {
    await _prefs.setBool('alerts.ownBanners', on);
    notifyListeners();
  }

  /// Opens what a notification was about: `dm:ID` or `group:ID`.
  void Function(String target)? onOpen;

  /// A custom emoji's picture (its file, by id), for the app's own notifications on Windows.
  Future<Uint8List?> Function(String emojiId)? emojiPicture;

  /// The server [serverId]'s own emoji written [code] (:name:), if it has one.
  CustomEmoji? Function(String serverId, String code)? serverEmoji;

  /// Answer ([answer] true) or Decline was pressed on the notification of a call to you in the chat [chatId].
  void Function(String chatId, bool answer)? onCallButton;

  /// A chat was read ('dm:…', 'mention:…', 'update:…'): the iPhone also takes its pushes for it away (push.dart).
  void Function(String about)? onDismiss;

  /// The iPhone gets push notifications from the server (see push.dart): while the app isn't in front, it then shows
  /// and sounds nothing itself, so nothing comes twice.
  bool Function() pushActive = () => false;

  /// "Push notifications" was turned on or off on this device.
  void Function(bool on)? onNotificationsChanged;

  /// Whether you're in do not disturb (no sounds or notifications then).
  bool Function() quiet = () => false;

  /// The DM or group chat being looked at, if any (its new messages don't need telling about).
  String? Function() openDm = () => null;

  final _plugin = FlutterLocalNotificationsPlugin();
  bool _ready = false;
  int _nextId = 1;
  // The notifications showing, by what they're about (`mention:ID`, `update:ID` or `dm:ID`): taken away once it's
  // been read (here or on another device), so a ping you've checked doesn't stay in the notification list.
  final _showing = <String, List<int>>{};

  Map<String, int>? _mentions; // server → its @mentions of you and replies to you
  Map<String, int>? _tags; // server → its @mentions of you
  Map<String, int>? _updates; // server → its updates channels you follow with an unread update
  Map<String, int>? _unread; // DM or group chat → unread messages

  /// DMs and group chats you marked unread yourself: their count going up next isn't a new message.
  final Set<String> _markedUnread = {};
  void markedUnread(String dmId) => _markedUnread.add(dmId);
  int _shownCount = -1;
  bool _shownInCall = false;
  bool _inFront = true;

  /// Whether you're in a voice channel or call: shown on the Windows app's taskbar button with the unread number.
  bool get inCall => _inCall;
  bool _inCall = false;
  set inCall(bool value) {
    if (value == _inCall) return;
    _inCall = value;
    _updateCount();
  }
  // Back in the app after it was in the background (a phone's, or a hidden window): the next load of your servers
  // and of your chats brings what came while you were away, which you're about to see, so it makes no sound. Only
  // for a while, in case a load doesn't come.
  bool _away = false;
  DateTime? _catchUpUntil;
  bool _groupsCatchUp = false, _dmsCatchUp = false;

  void _cameBack() {
    _catchUpUntil = DateTime.now().add(const Duration(seconds: 20));
    _groupsCatchUp = _dmsCatchUp = true;
  }

  bool get _catchingUp => _catchUpUntil != null && DateTime.now().isBefore(_catchUpUntil!);

  // ---------- Settings ----------

  Future<void> setNotifications(bool on) async {
    if (on) {
      await _start();
      if (!await _askPermission()) on = false;
    }
    notificationsOn = on;
    await _prefs.setBool('alerts.notifications', on);
    onNotificationsChanged?.call(on);
  }

  AlertChoice choice(AlertKind kind) => _choices[kind]!;

  void setChoice(AlertKind kind, {bool? sound, bool? notify}) {
    final now = _choices[kind]!;
    _choices[kind] = AlertChoice(sound: sound ?? now.sound, notify: notify ?? now.notify);
    _changed();
  }

  Future<void> setVoiceSounds(bool on) async {
    Sounds.instance.voiceSounds = on;
    await _prefs.setBool('alerts.voiceSounds', on);
    _changed();
  }

  /// Whether a call to you rings.
  Future<void> setRingSound(bool on) async {
    Sounds.instance.ringSound = on;
    await _prefs.setBool('alerts.ringSound', on);
    _changed();
  }

  /// Someone's calling you ([on]) or no longer is: the ringtone plays meanwhile, unless you're in do not disturb.
  void calling(bool on) => Sounds.instance.calling(on && !quiet());

  /// How loud message, mention and call sounds are, from 0.1 to 1. Saved by [saveSoundVolume] once the slider is let go.
  double get soundVolume => Sounds.instance.alertVolume;
  void setSoundVolume(double volume) {
    Sounds.instance.setAlertVolume(volume);
    notifyListeners();
  }

  void saveSoundVolume() {
    unawaited(_prefs.setDouble('alerts.soundVolume', Sounds.instance.alertVolume));
    _changed();
  }

  /// Muted servers, DMs and group chats (by id): no sounds or notifications from them, and they don't count in the
  /// unread number. A muted DM's calls still ring. The server leaves them out of iPhone pushes too (push.mjs).
  bool isMuted(String groupId) => _muted.contains(groupId);
  Set<String> get muted => Set.unmodifiable(_muted);

  void setMuted(String groupId, bool mute) {
    if (mute ? !_muted.add(groupId) : !_muted.remove(groupId)) return;
    _changed();
  }

  void _changed() {
    unawaited(_prefs.setString('alerts.choices', jsonEncode(toJson())));
    _updateCount();
    notifyListeners();
    onUserChange?.call();
  }

  /// The choices that follow your account (`notifications` in its settings).
  Map<String, dynamic> toJson() => {
    'choices': {for (final kind in AlertKind.values) kind.name: _choices[kind]!.toJson()},
    'muted': _muted.toList(),
    'voice': Sounds.instance.voiceSounds,
    'ring': Sounds.instance.ringSound,
    'volume': Sounds.instance.alertVolume,
    'replyPing': replyPing,
  };

  /// Takes on the choices saved on your account.
  void applyJson(Map<String, dynamic> json) {
    _applyJson(json);
    unawaited(_prefs.setString('alerts.choices', jsonEncode(toJson())));
    unawaited(_prefs.setBool('alerts.voiceSounds', Sounds.instance.voiceSounds));
    unawaited(_prefs.setBool('alerts.ringSound', Sounds.instance.ringSound));
    unawaited(_prefs.setDouble('alerts.soundVolume', Sounds.instance.alertVolume));
    _updateCount();
    notifyListeners();
  }

  void _applyJson(Map<String, dynamic> json) {
    final choices = json['choices'];
    if (choices is Map) {
      for (final kind in AlertKind.values) {
        final c = choices[kind.name];
        if (c is! Map) continue;
        final now = _defaultChoices[kind]!;
        _choices[kind] = AlertChoice(
          sound: c['sound'] is bool ? c['sound'] as bool : now.sound,
          notify: c['notify'] is bool ? c['notify'] as bool : now.notify,
        );
      }
    }
    final muted = json['muted'];
    if (muted is List) {
      _muted
        ..clear()
        ..addAll(muted.whereType<String>());
    }
    if (json['voice'] is bool) Sounds.instance.voiceSounds = json['voice'] as bool;
    if (json['ring'] is bool) Sounds.instance.ringSound = json['ring'] as bool;
    if (json['volume'] is num) Sounds.instance.setAlertVolume((json['volume'] as num).toDouble());
    if (json['replyPing'] is bool) replyPing = json['replyPing'] as bool;
  }

  /// Signed out: the next account starts from the defaults (its own come from its settings).
  void resetChoices() {
    _choices
      ..clear()
      ..addAll(_defaultChoices);
    _muted.clear();
    replyPing = true;
    Sounds.instance.voiceSounds = true;
    Sounds.instance.ringSound = true;
    Sounds.instance.setAlertVolume(1);
    unawaited(_prefs.remove('alerts.choices'));
    unawaited(_prefs.remove('alerts.voiceSounds'));
    unawaited(_prefs.remove('alerts.ringSound'));
    unawaited(_prefs.remove('alerts.soundVolume'));
    notifyListeners();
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
          iOS: const DarwinInitializationSettings(),
          linux: const LinuxInitializationSettings(defaultActionName: 'Open'),
          windows: WindowsInitializationSettings(
            appName: appName,
            appUserModelId: isTestApp ? 'Falcum.Destinova.Test' : 'Falcum.Destinova',
            guid: isTestApp ? '0d5f2f53-3a51-4f0b-9a57-7e3f3f8c2a14' : '6a0e8a8e-2f3c-4f39-8a3e-5c1b9f0d7e21',
          ),
        ),
        // A button (a call's Answer or Decline) gives its own id; the notification itself, its payload.
        onDidReceiveNotificationResponse: (response) =>
            _opened(response.actionId?.isNotEmpty == true ? response.actionId : response.payload),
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
    // A call's Answer or Decline: Decline leaves the window where it is (behind the game, say).
    final call = RegExp(r'^call-(answer|decline):(.+)$').firstMatch(target);
    if (call != null) {
      final answer = call[1] == 'answer';
      _callGone(call[2]!);
      if (answer && Desktop.available) {
        unawaited(windowManager.show());
        unawaited(windowManager.focus());
      }
      onCallButton?.call(call[2]!, answer);
      return;
    }
    if (Desktop.available) {
      unawaited(windowManager.show());
      unawaited(windowManager.focus());
    }
    onOpen?.call(target);
  }

  // ---------- Calls ----------

  // The calls to you known to be ringing (by chat), and those that got a notification, so each shows once and goes
  // when it stops ringing.
  final _ringing = <String>{};
  final _callNotified = <String>{};
  // The call whose card the Windows app's own banner shows: a message doesn't take its place meanwhile.
  String? _callBanner;

  /// The calls ringing for you now: while the app isn't in front, each new one gets a notification with Answer and
  /// Decline (the in-app card shows it otherwise, see call_banner.dart). One that stops ringing takes it away.
  Future<void> callsRinging(List<IncomingCall> calls) async {
    final ids = {for (final c in calls) c.chatId};
    for (final id in _ringing.difference(ids).toList()) {
      _ringing.remove(id);
      _callGone(id);
    }
    final fresh = [for (final c in calls) if (_ringing.add(c.chatId)) c];
    // The website keeps its "started a call" message notification; the iPhone, its push.
    if (fresh.isEmpty || kIsWeb || quiet() || !notificationsOn) return;
    final inFront = await _appInFront();
    if (inFront || pushActive()) return;
    unawaited(Desktop.flash());
    for (final c in fresh) {
      if (_ringing.contains(c.chatId)) await _callNotice(c);
    }
  }

  // Takes a call's notification away (it stopped ringing, or was answered or declined).
  void _callGone(String chatId) {
    _callNotified.remove(chatId);
    if (_callBanner == chatId) _callBanner = null;
    _dismiss('call:$chatId');
  }

  Future<void> _callNotice(IncomingCall c) async {
    final who = shownName(c.fromName);
    final answer = 'call-answer:${c.chatId}', decline = 'call-decline:${c.chatId}';
    _callNotified.add(c.chatId);
    if (ownBanners) {
      _callBanner = c.chatId;
      await _banner(
        title: who,
        text: c.isGroup ? 'is calling the group' : 'is calling you',
        target: 'dm:${c.chatId}',
        about: 'call:${c.chatId}',
        from: c.fromName,
        conversation: c.isGroup ? c.title : null,
        answer: answer,
        decline: decline,
      );
      return;
    }
    await _start();
    if (!_ready) return;
    Uint8List? picture;
    if (defaultTargetPlatform == TargetPlatform.android) {
      try {
        picture = await Avatars.instance.still(c.fromName);
      } catch (_) {}
    }
    final id = _nextId++;
    (_showing['call:${c.chatId}'] ??= []).add(id);
    try {
      await _plugin.show(
        id: id,
        title: '$who is calling',
        body: c.isGroup ? c.title : 'Incoming call',
        payload: 'dm:${c.chatId}',
        notificationDetails: NotificationDetails(
          android: AndroidNotificationDetails(
            'calls',
            'Calls',
            channelDescription: 'Someone calling you, with Answer and Decline.',
            importance: Importance.max,
            priority: Priority.max,
            playSound: false, // the app plays its own ringtone
            category: AndroidNotificationCategory.call,
            ongoing: true,
            autoCancel: false,
            timeoutAfter: 90000, // taken away when it stops ringing; this in case that's missed
            largeIcon: picture == null ? null : ByteArrayAndroidBitmap(picture),
            actions: [
              // Both open the app: Android runs a button that doesn't in an isolate of its own, without your sign-in.
              AndroidNotificationAction(
                decline,
                'Decline',
                showsUserInterface: true,
                titleColor: const ui.Color(0xFFED4245),
              ),
              AndroidNotificationAction(
                answer,
                'Answer',
                showsUserInterface: true,
                titleColor: const ui.Color(0xFF3BA55C),
              ),
            ],
          ),
          windows: WindowsNotificationDetails(
            scenario: WindowsNotificationScenario.incomingCall,
            audio: WindowsNotificationAudio.silent(), // the app plays its own ringtone
            actions: [
              WindowsAction(content: 'Decline', arguments: decline, buttonStyle: WindowsButtonStyle.critical),
              WindowsAction(content: 'Answer', arguments: answer, buttonStyle: WindowsButtonStyle.success),
            ],
          ),
        ),
      );
    } catch (e) {
      debugPrint('Couldn’t show a call notification: $e');
    }
  }

  // ---------- What's new ----------

  /// Your servers were loaded again: a server with more mentions of you (or replies to you) than before pings, as you
  /// chose, unless you muted it.
  void groupsLoaded(List<GroupSummary> groups) {
    final before = _mentions;
    final tagsBefore = _tags ?? const <String, int>{};
    final updatesBefore = _updates ?? const <String, int>{};
    _updates = {for (final g in groups) g.id: g.updates};
    _mentions = {for (final g in groups) g.id: g.mentions};
    _tags = {for (final g in groups) g.id: g.tags};
    _updateCount();
    for (final g in groups) {
      if (g.mentions == 0) _dismiss('mention:${g.id}');
      if (g.updates == 0) _dismiss('update:${g.id}');
    }
    final catchUp = _groupsCatchUp && _catchingUp;
    _groupsCatchUp = false;
    if (before == null || catchUp) return; // just started or back: what was already there isn't new
    for (final g in groups) {
      if (isMuted(g.id)) continue;
      // A new update in an updates channel you follow (the server counts one until you've read it, so no pile-up).
      if (g.updates > (updatesBefore[g.id] ?? 0)) {
        unawaited(
          _tell(
            ping: true,
            sound: true,
            notify: true,
            title: g.name,
            body: '$appName has a new update: see what\'s new and what to test.',
            target: 'group:${g.id}',
            about: 'update:${g.id}',
          ),
        );
      }
      final added = g.mentions - (before[g.id] ?? 0);
      if (added <= 0) continue;
      final tagged = (g.tags - (tagsBefore[g.id] ?? 0)).clamp(0, added);
      final replies = added - tagged;
      final mention = choice(AlertKind.mention);
      final reply = choice(AlertKind.reply);
      final sound = (tagged > 0 && mention.sound) || (replies > 0 && reply.sound);
      final notify = (tagged > 0 && mention.notify) || (replies > 0 && reply.notify);
      final summary = tagged == 0
          ? (replies == 1 ? 'Someone replied to you in ${g.name}' : '$replies new replies to you in ${g.name}')
          : (added == 1 ? 'You were mentioned in ${g.name}' : '$added new mentions in ${g.name}');
      // Older servers may omit the channel or send only the counts.
      final channel = g.latestChannel;
      final place = channel == null ? g.name : '${g.name} · #$channel';
      final from = g.latestFrom;
      final latest = g.latestText?.trim() ?? '';
      final words = latest.isEmpty ? '' : sentText(latest);
      final who = from == null ? null : g.latestFromName ?? shownName(from);
      final hasPreview = who != null && words.isNotEmpty;
      unawaited(
        _tell(
          ping: true,
          sound: sound,
          notify: notify,
          title: hasPreview ? '$who ${tagged > 0 ? 'tagged you' : 'replied to you'}' : place,
          conversation: hasPreview ? place : null,
          body: hasPreview ? words : summary,
          target: 'group:${g.id}',
          about: 'mention:${g.id}',
          from: hasPreview ? from : null,
          serverId: g.id,
        ),
      );
    }
  }

  /// Your DMs and group chats were loaded again: one with more unread messages than before gets a sound.
  void dmsLoaded(List<DmChat> dms) {
    final now = {for (final d in dms) d.id: d.unread};
    final before = _unread;
    _unread = now;
    _updateCount();
    for (final d in dms) {
      if (d.unread == 0) _dismiss('dm:${d.id}');
    }
    final catchUp = _dmsCatchUp && _catchingUp;
    _dmsCatchUp = false;
    if (before == null || catchUp) {
      _markedUnread.clear();
      return; // just started or back: what was already there isn't new
    }
    for (final d in dms) {
      if (_markedUnread.remove(d.id)) continue;
      if (isMuted(d.id)) continue;
      if (d.unread > (before[d.id] ?? 0)) {
        final c = choice(d.isGroup ? AlertKind.groupChat : AlertKind.dm);
        // Who sent it, with their name and picture; in a group chat, the chat's name goes with it.
        final from = d.lastMine ? null : d.lastFrom;
        // A call starting ("started a call"): the ringtone is its sound, without the message sound on top.
        final rings = d.lastKind == 'call' && Sounds.instance.ringSound;
        unawaited(
          _tell(
            ping: false,
            sound: c.sound && !rings,
            // A call with its own notification (Answer and Decline) doesn't get a message one as well.
            notify: c.notify && !(d.lastKind == 'call' && _callNotified.contains(d.id)),
            title: from == null ? d.title : d.lastFromName ?? shownName(from),
            body: sentText(d.lastText ?? 'New message'),
            target: 'dm:${d.id}',
            dmId: d.id,
            from: from,
            conversation: d.isGroup ? d.title : null,
          ),
        );
      }
    }
  }

  /// Signed out: nothing's unread any more.
  void clear() {
    _mentions = null;
    _tags = null;
    _updates = null;
    _unread = null;
    _updateCount();
    for (final about in _showing.keys.toList()) {
      _dismiss(about);
    }
  }

  /// Takes away the notifications about [about] (it's been read).
  void _dismiss(String about) {
    onDismiss?.call(about);
    if (Desktop.available) unawaited(Desktop.hideBanner(about));
    final ids = _showing.remove(about);
    if (ids == null || !_ready) return;
    for (final id in ids) {
      unawaited(_plugin.cancel(id: id).catchError((Object e) => debugPrint('Couldn’t take a notification away: $e')));
    }
  }

  int get count {
    var total = 0;
    for (final MapEntry(key: id, value: n) in _mentions?.entries ?? const <MapEntry<String, int>>[]) {
      if (!isMuted(id)) total += n;
    }
    for (final MapEntry(key: id, value: n) in _unread?.entries ?? const <MapEntry<String, int>>[]) {
      if (!isMuted(id)) total += n;
    }
    return total;
  }

  Timer? _badgeAgain;

  void _updateCount({bool force = false}) {
    // Windows can drop the badge (when it remakes the taskbar button), so it's put on again now and then.
    _badgeAgain ??= Desktop.available
        ? Timer.periodic(const Duration(seconds: 30), (_) => _updateCount(force: true))
        : null;
    final total = count;
    if (total == _shownCount && _inCall == _shownInCall && !force) return;
    _shownCount = total;
    _shownInCall = _inCall;
    unawaited(Desktop.badge(total, inCall: _inCall));
    if (kIsWeb) setUnreadInTitle(total);
  }

  /// The website's title is set again when the app's look changes (losing the number), so it's put back.
  void refreshTitle() {
    if (kIsWeb) WidgetsBinding.instance.addPostFrameCallback((_) => _updateCount(force: true));
  }

  /// Whether the app is in front right now, without asking the system (the website asks the browser).
  bool _lookingNow() => kIsWeb ? pageInFront() : _inFront;

  Future<bool> _appInFront() async {
    if (kIsWeb) return pageInFront();
    if (Desktop.available) return await Desktop.focused() ?? _inFront;
    return _inFront;
  }

  Future<void> _tell({
    required bool ping,
    required bool sound,
    required bool notify,
    required String title,
    required String body,
    required String target,
    String? about,
    String? dmId,
    String? from,
    String? conversation,
    String? serverId,
  }) async {
    if (quiet() || (!sound && !notify)) return;
    // Whether you're looking at the app is taken from what the app already knows (as the open chat does to mark
    // messages read), so the sound plays at once. Asking Windows first waited behind the window's own work while you
    // alt-tabbed away, and the message's sound came late; it also sometimes disagreed with the chat, which then
    // stayed unread without a sound.
    final looking = _lookingNow();
    // A new message in the chat you're looking at needs no telling.
    if (dmId != null && looking && openDm() == dmId) return;
    // In the background on an iPhone with push: the push from the server tells you instead.
    if (!looking && pushActive()) return;
    if (sound) {
      if (ping) {
        Sounds.instance.pinged();
      } else {
        Sounds.instance.message();
      }
    }
    if (looking && await _appInFront()) return;
    unawaited(Desktop.flash());
    if (!notify || !notificationsOn) return;
    if (ownBanners) {
      if (_callBanner != null) return; // a call's card is up: it stays
      await _banner(
        title: title,
        // Custom emojis kept as written: the card shows their pictures.
        text: plainMarkdown(body, keepEmojis: true),
        target: target,
        about: about ?? target,
        from: from,
        conversation: conversation,
        serverId: serverId,
      );
      return;
    }
    await _start();
    if (!_ready) return;
    final text = plainMarkdown(body);
    // On phones: the sender's profile picture (Android shows it as a conversation, the iPhone beside the words).
    final phone =
        !kIsWeb && (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS);
    Uint8List? picture;
    if (phone && from != null) {
      try {
        picture = await Avatars.instance.still(from);
      } catch (_) {}
    }
    final pictureFile = picture != null && defaultTargetPlatform == TargetPlatform.iOS
        ? await notificationPictureFile(picture)
        : null;
    final sender = from == null
        ? null
        : Person(key: from, name: title, icon: picture == null ? null : ByteArrayAndroidIcon(picture));
    final id = _nextId++;
    (_showing[about ?? target] ??= []).add(id);
    try {
      await _plugin.show(
        id: id,
        // Native Windows toasts have no separate conversation line.
        title: !phone && conversation != null ? '$title · $conversation' : title,
        body: text,
        payload: target,
        notificationDetails: NotificationDetails(
          android: AndroidNotificationDetails(
            'messages',
            'Messages and mentions',
            channelDescription: 'New direct messages, and when someone mentions you.',
            importance: Importance.high,
            priority: Priority.high,
            playSound: false, // the app plays its own sound
            category: sender == null ? null : AndroidNotificationCategory.message,
            largeIcon: picture == null ? null : ByteArrayAndroidBitmap(picture),
            styleInformation: sender == null
                ? null
                : MessagingStyleInformation(
                    const Person(name: 'You'),
                    conversationTitle: conversation,
                    groupConversation: conversation != null,
                    messages: [Message(text, DateTime.now(), sender)],
                  ),
          ),
          iOS: DarwinNotificationDetails(
            subtitle: conversation,
            threadIdentifier: target,
            presentSound: false, // the app plays its own sound
            attachments: pictureFile == null ? null : [DarwinNotificationAttachment(pictureFile)],
          ),
          windows: const WindowsNotificationDetails(),
        ),
      );
    } catch (e) {
      debugPrint('Couldn’t show a notification: $e');
    }
  }

  // The app's own notification at the top of the screen (see [ownBanners]), with the sender's picture.
  Future<void> _banner({
    required String title,
    required String text,
    required String target,
    required String about,
    String? from,
    String? conversation,
    String? serverId,
    String answer = '',
    String decline = '',
  }) async {
    Uint8List? rgba;
    var (width, height) = (0, 0);
    if (from != null) {
      try {
        final still = await Avatars.instance.still(from);
        if (still != null) {
          final codec = await ui.instantiateImageCodec(still, targetWidth: 96, targetHeight: 96);
          final image = await takeFirstFrame(codec);
          try {
            final pixels = await image.toByteData(format: ui.ImageByteFormat.rawStraightRgba);
            (width, height) = (image.width, image.height);
            rgba = pixels == null ? null : Uint8List.sublistView(pixels);
          } finally {
            image.dispose();
          }
        }
      } catch (_) {}
    }
    final (shown, emojis) = await _emojiPictures(text, serverId);
    await Desktop.showBanner(
      title: title,
      subtitle: conversation ?? '',
      text: shown,
      emojis: emojis,
      target: target,
      about: about,
      color: Avatar.colorFor(from ?? title).toARGB32(),
      rgba: rgba,
      width: width,
      height: height,
      answer: answer,
      decline: decline,
      onClick: _opened,
    );
  }

  /// [text] for the app's own notification: each custom emoji (<:name:id>, or :name: one of [serverId]'s own) as
  /// U+FFFC, with its picture in the list in the same order. One whose picture can't be had shows as :name:.
  Future<(String, List<BannerEmoji>)> _emojiPictures(String text, String? serverId) async {
    final fetch = emojiPicture;
    final codes = RegExp(r'<:[A-Za-z0-9_]{2,32}:[A-Za-z0-9-]{8,64}>|:[A-Za-z0-9_]{2,32}:').allMatches(text).toList();
    if (fetch == null || codes.isEmpty) return (customEmojisAsNames(text), const <BannerEmoji>[]);
    Future<BannerEmoji?> picture(String code) async {
      final emoji = CustomEmoji.fromToken(code) ?? (serverId == null ? null : serverEmoji?.call(serverId, code));
      if (emoji == null) return null;
      try {
        final bytes = await fetch(emoji.id);
        if (bytes == null) return null;
        final codec = await ui.instantiateImageCodec(bytes, targetHeight: 48); // its first frame, if it moves
        final image = (await codec.getNextFrame()).image;
        final pixels = await image.toByteData(format: ui.ImageByteFormat.rawStraightRgba);
        final got = (rgba: pixels?.buffer.asUint8List(), width: image.width, height: image.height);
        image.dispose();
        codec.dispose();
        final rgba = got.rgba;
        return rgba == null ? null : (rgba: rgba, width: got.width, height: got.height);
      } catch (_) {
        return null;
      }
    }

    // At most 30 pictures (the card shows 3 lines anyway).
    final pictures = await Future.wait([for (final m in codes.take(30)) picture(m[0]!)]);
    final emojis = <BannerEmoji>[];
    final out = StringBuffer();
    var at = 0;
    for (var i = 0; i < codes.length; i++) {
      final m = codes[i];
      out.write(text.substring(at, m.start));
      final got = i < pictures.length ? pictures[i] : null;
      if (got != null) {
        out.write('￼');
        emojis.add(got);
      } else {
        out.write(customEmojisAsNames(m[0]!));
      }
      at = m.end;
    }
    out.write(text.substring(at));
    return (out.toString(), emojis);
  }
}

// Whether the phone app is open in front (the PC app asks Windows; the website asks the browser).
class _Lifecycle extends WidgetsBindingObserver {
  _Lifecycle(this.alerts);
  final Alerts alerts;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    alerts._inFront = state == AppLifecycleState.resumed;
    if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) {
      alerts._away = true;
    } else if (state == AppLifecycleState.resumed && alerts._away) {
      alerts._away = false;
      alerts._cameBack();
    }
  }
}

/// A message's words for its notification: one that's only a picture, video, GIF, file or voice message (its preview,
/// "📷 Photo", or only a GIF's link) says what was sent, as the iPhone's pushes do: "📷 Sent an image".
String sentText(String text) {
  final t = text.trim();
  if (t.isEmpty) return 'New message';
  if (isLoneGifLink(t)) return '📷 Sent a GIF';
  final photos = RegExp(r'^📷 (\d+) photos$').firstMatch(t);
  if (photos != null) return '📷 Sent ${photos[1]} images';
  return const {
        '📷 Photo': '📷 Sent an image',
        '🎬 Video': '🎬 Sent a video',
        '📷 GIF': '📷 Sent a GIF',
        '📎 File': '📎 Sent a file',
        '🎤 Voice message': '🎤 Sent a voice message',
      }[t] ??
      text;
}
