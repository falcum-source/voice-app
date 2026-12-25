// What the app knows: who's signed in, their servers (the API's "groups"), the open server and text channel, their DMs
// and group chats, friends, settings, and who they've blocked.
import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show WidgetsBinding;
import 'package:livekit_client/livekit_client.dart' show MediaDevice;
import 'package:shared_preferences/shared_preferences.dart';

import 'activity.dart' show ActivityApp, ActivityWatch;
import 'alerts.dart';
import 'mobile_store.dart';
import 'audio_mode.dart';
import 'api.dart';
import 'call_activity.dart';
import 'live.dart';
import 'memory_trim.dart';
import 'sending_video.dart';
import 'server_folders.dart';
import 'settings_sync.dart';
import 'avatars.dart';
import 'banners.dart';
import 'calm.dart';
import 'chat.dart';
import 'chat_files.dart';
import 'chat_places.dart';
import 'com_watch.dart';
import 'desktop.dart';
import 'beta_claims.dart';
import 'card_access.dart';
import 'features.dart';
import 'device_secrets.dart';
import 'picture_cache.dart';
import 'pictures.dart';
import 'push.dart';
import 'pending_logout.dart';
import 'profile_cards.dart';
import 'room_sounds.dart';
import 'save_soon.dart';
import 'server_update.dart';
import 'soundboard.dart';
import 'sounds.dart';
import 'video_source.dart' show clearPlaybackVideos;
import 'voice_files.dart' show clearPlaybackVoice;
import 'voice.dart';
import 'voice_messages.dart';
import 'ui/card_styles.dart' show cardRegistry;
import 'ui/link_card.dart' show LinkCards;
import 'ui/custom_emoji.dart' show iconPictures;
import 'ui/font_choices.dart' show loadNameFonts;
import 'ui/swipe_back.dart' show phonePages;
import 'ui/window_active.dart' show windowActive, windowShown;

/// The server the phone and PC apps talk to. A different one can be set when building:
/// flutter build apk --dart-define=API_URL=https://test.example.com
const builtInServer = String.fromEnvironment('API_URL', defaultValue: 'https://destinovacall.com');

class AppState extends ChangeNotifier {
  AppState(this._prefs, this.api, {this._connectivity}) {
    // Phones in the background: polls slow down (see [_phoneAway]); coming back, everything catches up at once. On a
    // computer some do while the window is out of sight (see [_unseen]).
    LiveWatch.away = () => _unseen;
    windowActive.addListener(_backInFront);
    windowShown.addListener(_shownOrHidden);
    // Both phone platforms report the current connection first. Later changes can happen with the app
    // still open. Keep the normal retries too, since having Wi-Fi doesn't guarantee internet access.
    _networks = _connectivity?.onConnectivityChanged.listen((routes) {
      if (!_networkChanged(routes) || routes.contains(ConnectivityResult.none) || _phoneAway) return;
      if (reconnecting) return retryConnection();
      if (signedIn && !starting) _refreshAfterResume();
    }, onError: (Object _) {});
    Features.keys.addListener(_thankBetaTester);
    api.onServerUpdating = serverUpdate.started;
    api.onSignedOut = () {
      signInNote = 'Your session expired. Sign in again to continue.';
      unawaited(_forget());
    };
    voice.onJoined = (roomId, initial) async {
      final session = api.token;
      final since = voice.since;
      try {
        if (voice.dmCall) {
          await api.joinedCall(roomId);
        } else {
          await api.joinedVoice(roomId, initial: initial);
        }
      } catch (_) {
        // If a combined request was lost, restore the separate state
        // update, using the current mute settings for this same call.
        if (initial != null && session == api.token && voice.connected &&
            voice.roomId == roomId && voice.since == since && !voice.dmCall) {
          voice.onAnnounce?.call(roomId, micOff: !voice.micOn || voice.serverMuted, deafened: voice.deafened);
        }
      }
      if (session == api.token) await loadDms(poll: true).catchError((Object _) {});
    };
    // A room picked and left again (or swapped for another) before its connection was up: the server is told, so
    // you don't stay listed in it next to the room you're really in.
    voice.onJoinDropped = (roomId, {required dmCall}) => unawaited(
      api.droppedVoice(roomId, call: dmCall).catchError((Object _) {}).then((_) {
        unawaited(loadDms().catchError((Object _) {}));
        return reloadGroup(quiet: true);
      }),
    );
    voice.onStayAlone = (roomId) => unawaited(api.stayInVoice(roomId).catchError((Object _) {}));
    // Muted or deafened in a server's room: everyone with the server open sees it (a DM call shows only to those in it).
    voice.onAnnounce = (roomId, {required micOff, required deafened}) {
      if (!voice.dmCall) unawaited(api.voiceState(roomId, micOff: micOff, deafened: deafened).catchError((Object _) {}));
    };
    voice.onLeft = (id, {required switching, required dmCall}) async {
      final session = api.token;
      // Target just this room. The device-wide sweep is for startup and
      // shutdown, where we don't know which calls the app left behind.
      if (!switching) await api.droppedVoice(id, call: dmCall).catchError((Object _) {});
      if (session != api.token || !signedIn) return;
      unawaited(loadDms(poll: true).catchError((Object _) {}));
      await reloadGroup(quiet: true).catchError((Object _) {});
      // A Windows rejoin otherwise needs another pass round trip. Only
      // prepare the room if it is still visible, joinable and unlimited.
      if (!Desktop.available || switching || dmCall || session != api.token ||
          showFriends || !windowActive.value || MemoryTrim.constrained || voice.connected || voice.connecting) {
        return;
      }
      final room = group?.rooms.where((r) => r.id == id).firstOrNull;
      if (room != null && room.canJoin && room.userLimit == 0) {
        unawaited(voice.warmUp(api, [id]));
      }
    };
    // The soundboard of the server voice room you're in plays while you're connected (not in DM calls), not when deafened.
    Sounds.instance.inCall = () => voice.connected || voice.connecting;
    voice.addListener(() {
      roomSounds.follow(voice.connected && !voice.dmCall ? voice.roomId : null);
      roomSounds.deafened = voice.deafened;
      // Each call starts with its panel at the standard size: a height dragged in one call isn't kept for the next.
      final call = voice.dmCall && (voice.connected || voice.connecting) ? voice.roomId : null;
      if (call != _dmCallIn) {
        _dmCallIn = call;
        dmCallHeight = null;
        dmCallHeightForStream = false;
        resizingDmCall = false;
      }
      // Joining a call that's ringing for you from its chat (not with Answer): it stops ringing at once.
      if (call != null && incomingCalls.any((c) => c.chatId == call)) {
        incomingCalls = incomingCalls.where((c) => c.chatId != call).toList();
        notifyListeners();
      }
    });
    // iPhone: the call on the lock screen and in the Dynamic Island (call_activity.dart).
    CallActivity.follow(voice, () {
      if (voice.dmCall) {
        // A one-to-one call shows the other person's picture.
        final dm = dms.where((d) => d.id == voice.roomId).firstOrNull;
        final me = user?.id;
        final other = dm == null || dm.isGroup || me == null ? null : dm.other(me)?.username;
        return (room: voice.roomName ?? '', server: '', picture: other);
      }
      final server = groups.where((g) => g.id == voice.groupId).firstOrNull?.name ?? '';
      return (room: voice.roomName ?? '', server: server, picture: null);
    });
    Avatars.instance.api = api;
    push = Push(api)
      ..onOpen = _openFromNotification
      ..onWaiting = _tapWaits;
    alerts = Alerts(_prefs)
      ..quiet = (() => user?.status == 'dnd')
      ..openDm = (() => (openDm ?? _besideDm)?.id)
      ..onOpen = _openFromNotification
      ..onCallButton = _callButton
      ..emojiPicture = api.emojiImage
      ..serverEmoji = ((serverId, code) =>
          myEmojis.servers.where((s) => s.id == serverId).firstOrNull?.emojis.where((e) => e.code == code).firstOrNull ??
          (group?.id == serverId ? group?.emoji(code) : null))
      ..pushActive = (() => push.active)
      ..onDismiss = push.read
      ..onNotificationsChanged = ((on) => unawaited(push.set(on && signedIn)));
    settingsSync = SettingsSync(api, alerts)
      ..kept = (() => _prefs.getString('settingsUnsaved'))
      ..keep = ((text) => unawaited(text == null ? _prefs.remove('settingsUnsaved') : _prefs.setString('settingsUnsaved', text)))
      ..onProfile = profileCards.syncLook
      ..favorites = (() => favoriteEmojis)
      ..applyFavorites = _applyFavorites
      ..serverFolders = (() => serverLayout.toJson())
      ..applyServerFolders = _applyServerLayout
      ..pinnedDms = (() => pinnedDms)
      ..applyPinnedDms = _applyPinnedDms
      ..hiddenStreaks = (() => _hiddenStreaks.toList())
      ..applyHiddenStreaks = _applyHiddenStreaks;
    alerts.addListener(notifyListeners); // muting a server shows on its icon
    // Being in a voice channel or call shows on the Windows app's taskbar button.
    voice.addListener(() => alerts.inCall = voice.connected);
  }

  /// Sounds, notifications and the unread badge (see alerts.dart).
  late final Alerts alerts;

  /// iPhone push notifications through Apple (see push.dart).
  late final Push push;

  /// Your COM search while COM isn't open (com_watch.dart).
  late final comWatch = ComWatch(api, alerts, push);

  /// The phone opens a notification's chat as a page. On launch the tap can arrive before either
  /// the home screen or the chat list. Keep the latest one until both are ready for this account.
  void Function(String target)? _showFromNotification;
  void Function(String target)? get showFromNotification => _showFromNotification;
  set showFromNotification(void Function(String target)? show) {
    if (_showFromNotification == show) return;
    _showFromNotification = show;
    if (show != null && _pendingNotification != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _deliverNotification());
      WidgetsBinding.instance.ensureVisualUpdate();
    }
  }

  ({String target, bool? answer})? _pendingNotification;

  void _openFromNotification(String target, {bool? answer}) {
    if (api.token == null || !(target.startsWith('dm:') || target.startsWith('group:'))) return;
    if (answer ?? false) wantAudioEngine(); // a call answered with the app closed: ready by the time the call is there
    _pendingNotification = (target: target, answer: answer);
    _deliverNotification();
    if (_resuming && _pendingNotification != null && answer != false) _askForTap(target);
  }

  // As the app opens, a tapped notification's chat came last: after who you are, all your DMs and, for a mention, the
  // server once more. What it needs is asked for along with who you are instead, and so are your DMs at every start
  // (see [resumeSession]). Each answer is used once, by the sign-in that asked for it.
  String? _askedForTap;
  AskedEarly<(Group, String, String)>? _tapServer;
  AskedEarly<DmInbox>? _earlyDms;
  bool _checked = false; // the server has said who you are since [resumeSession] began

  void _tapWaits(String target) {
    if (!_resuming && !_checked) return; // signing in: once your chats are there
    _askForTap(target);
    // A mention only needs its server, so it doesn't wait for your DMs as [resumeSession] does otherwise.
    if (_checked && target.startsWith('group:')) unawaited(push.ready());
  }

  void _askForTap(String target) {
    if (target == _askedForTap) return;
    _askedForTap = target;
    final parts = target.split(':');
    if (parts.length < 2) return;
    final id = parts[1];
    if (parts.first == 'group') {
      _tapServer = AskedEarly(api.token, id, _fetchGroup(id));
      if (parts.length > 3) api.askMessagesEarly(parts[2]); // (a found match opens Play, which has none)
    } else if (parts.first == 'dm') {
      if (!_checked) _askDmsEarly();
      if (_dmChannels[id] case final channel?) api.askMessagesEarly(channel);
    }
  }

  /// Asks for your DMs before the app knows that its saved sign-in still stands. They're read once your keys are open,
  /// and the first [loadDms] after that takes them.
  void _askDmsEarly() => _earlyDms ??= AskedEarly(api.token, '', api.dmsAfter(_unlocking ?? Future.value()));

  void _forgetTap() {
    _askedForTap = null;
    _tapServer = null;
    _earlyDms = null;
    _checked = false;
  }

  /// The channel of each of your newest DMs, by its id: a tapped notification names the DM, and its messages are asked
  /// for by channel before the list is there. So are those of the DM a computer opens on (see [_askLastChat]).
  late Map<String, String> _dmChannels = () {
    try {
      return (jsonDecode(_prefs.getString('saved.dmChannels') ?? '{}') as Map).cast<String, String>();
    } catch (_) {
      return <String, String>{};
    }
  }();

  void _keepDmChannels() {
    if (kIsWeb) return;
    final now = {for (final d in dms.take(50)) d.id: d.channelId};
    if (mapEquals(now, _dmChannels)) return;
    _dmChannels = now;
    unawaited(_prefs.setString('saved.dmChannels', jsonEncode(now)));
  }

  void _callButton(String chatId, bool answer) => _openFromNotification('dm:$chatId', answer: answer);

  void _deliverNotification({bool freshDms = false}) {
    final pending = _pendingNotification;
    final show = _showFromNotification;
    if (pending == null || show == null || !signedIn || (starting && !_checked) || _sessionRetry != null) return;
    if (pending.answer != null && _callsMark.isEmpty) return;
    final target = pending.target;
    final id = target.substring(target.indexOf(':') + 1);
    final call = incomingCalls.where((c) => c.chatId == id).firstOrNull;
    if (pending.answer != null && (call == null || !pending.answer!)) {
      _pendingNotification = null;
      if (call != null) unawaited(declineCall(call));
      return;
    }
    if (target.startsWith('dm:') && !dms.any((d) => d.id == id)) {
      if (starting) return; // your DMs are still coming: tried again with them, and once the app has opened
      // The push can be the first message in a new conversation, before the next poll.
      if (freshDms) {
        _pendingNotification = null;
      } else {
        unawaited(loadDms().catchError((Object _) {}));
      }
      return;
    }
    _pendingNotification = null;
    show(target);
    if (pending.answer == true && call != null) unawaited(answerCall(call).catchError((Object _) {}));
  }

  /// Opens a notification's DM ('dm:…') or server ('group:…').
  void openTarget(String target, {void Function(TextChannel)? showChannel}) {
    if (target.startsWith('dm:')) {
      final dm = dms.where((d) => d.id == target.substring(3)).firstOrNull;
      if (dm != null) openDmChat(dm);
    } else if (target.startsWith('group:')) {
      _openingTarget = _openServerTarget(target.split(':'), showChannel ?? openChannel);
    }
  }

  /// The server [openTarget] is opening, until it's there or can't be: an app still opening shows your last one only
  /// if that one can't be (see [_refreshGroups]).
  Future<void>? _openingTarget;
  int _targets = 0;

  Future<void> _openServerTarget(List<String> parts, void Function(TextChannel) show) async {
    final turn = ++_targets;
    try {
      await (parts.length == 2 ? openGroup(parts[1]) : _openMention(parts, show));
    } catch (_) {
    } finally {
      if (turn == _targets) _openingTarget = null;
    }
  }

  Future<void> _openMention(List<String> parts, void Function(TextChannel) show) async {
    final session = api.token;
    final id = parts[1];
    TextChannel? channelIn(Group g) => g.channels.where((c) => c.id == parts[2]).firstOrNull;
    _opening = id;
    try {
      final early = _takeTapServer(id);
      final onScreen = group?.id == id && !showFriends;
      final known = onScreen ? group : _seen[id];
      if (early == null && known != null && channelIn(known) != null) {
        // The server at hand has the channel: shown at once, as when you open that server from the list. It's followed
        // from here on, so if the channel has gone, or isn't for you any more, it closes.
        if (!onScreen) await _show(known, restoreChannel: false);
      } else {
        // Verify current channel visibility before following an old notification.
        if (early == null && parts.length > 3) api.askMessagesEarly(parts[2]);
        final (fresh, mark, _) = await _orAsk(early, () => _fetchGroup(id));
        if (_opening != id || session != api.token) return;
        await _show(fresh, mark: mark, restoreChannel: false);
      }
      if (_opening != id || session != api.token || group?.id != id || showFriends) return;
      final channel = channelIn(group!);
      if (channel == null) return;
      show(channel);
      if (parts.length == 4 && chat?.channelId == channel.id) unawaited(chat!.focusOn(parts[3], null));
    } finally {
      if (_opening == id && session == api.token) _opening = null;
    }
  }

  static EffectProfile _effectProfile(SharedPreferences prefs, String key, Object own, Object? middle,
      {Object? legacyMiddle}) {
    final saved = prefs.getString(key);
    if (saved != null) return EffectProfile.parse(saved);
    return own == middle || own == legacyMiddle ? EffectProfile.middle : EffectProfile.custom;
  }

  static MicProcessing savedMicProcessing(SharedPreferences prefs, {required bool echoCancellation}) {
    final defaults = MicProcessing.recommended(echoCancellation: echoCancellation);
    // Keep explicit choices, including the old noise suppression switch. Use speech-aware
    // volume unless the user already chose a setting for it. Ignore the old WebRTC gain switch.
    final strength = prefs.getInt('noiseStrength') ?? ((prefs.getBool('noiseSuppression') ?? true) ? 2 : 0);
    final engine = prefs.getInt('noiseEngine');
    final own = defaults.copyWith(
      noiseStrength: strength >= 0 && strength <= 3 ? strength : defaults.noiseStrength,
      noiseEngine: canChooseNoiseEngine && engine != null && engine >= 0 && engine <= 2 ? engine : defaults.noiseEngine,
      autoGain: prefs.getBool('autoGain.v2') ?? defaults.autoGain,
      // The browser's input volume went from 0% to 200%; the boost goes from 100%.
      inputVolume: (prefs.getDouble('micVolume') ?? 1).clamp(1.0, MicProcessing.maxInputVolume),
      levelTarget: prefs.getDouble('micLevelTarget') ?? -20,
      levelMax: prefs.getDouble('micLevelMax') ?? defaults.levelMax,
      gate: prefs.getDouble('micGate') ?? -55,
      eq: prefs.getBool('micEq') ?? true,
      eqLow: prefs.getDouble('micEqLow') ?? MicProcessing.defaultEqLow,
      eqMid: prefs.getDouble('micEqMid') ?? MicProcessing.defaultEqMid,
      eqHigh: prefs.getDouble('micEqHigh') ?? MicProcessing.defaultEqHigh,
      compressor: prefs.getBool('micCompressor') ?? false,
      compThreshold: prefs.getDouble('micCompThreshold') ?? -24,
      compRatio: prefs.getDouble('micCompRatio') ?? 3,
    );
    // Before there were strengths, everyone had their own settings: the standard ones are Middle, changed ones Custom.
    return own.copyWith(
      // Older versions saved every slider together, even when changing
      // only the EQ. Recognize their exact default on iOS too.
      autoGainProfile: _effectProfile(
        prefs,
        'micLevelProfile',
        (own.levelTarget, own.levelMax, own.gate),
        MicProcessing.recommendedAutoGain,
        legacyMiddle: (-20.0, 12.0, -55.0),
      ),
      eqProfile: _effectProfile(prefs, 'micEqProfile', (own.eqLow, own.eqMid, own.eqHigh),
          MicProcessing.eqProfiles[EffectProfile.middle]),
      compProfile: _effectProfile(prefs, 'micCompProfile', (own.compThreshold, own.compRatio),
          MicProcessing.compProfiles[EffectProfile.middle]),
    );
  }

  static Future<AppState> load() async {
    final chats = ChatFiles.open();
    final prefs = await SharedPreferences.getInstance();
    final server = kIsWeb ? Uri.base.origin : (prefs.getString('server') ?? builtInServer);
    final migrated = await DeviceSecrets.migrate(prefs);
    final token = migrated ? await DeviceSecrets.read('token') : null;
    final state = AppState(prefs, Api(server, token: token, device: _deviceId(prefs), prefs: prefs),
        connectivity: !kIsWeb && onPhone ? Connectivity() : null);
    if (!migrated) {
      state.signInNote = 'Could not move your old sign-in or key to protected storage. Unlock your device and restart '
          'to retry. Signing in again removes the old local copies.';
    }
    if (!kIsWeb && onPhone) unawaited(state._pendingLogout.retry());
    unawaited(state.alerts.start());
    ChatCache.prefs = prefs;
    ChatCache.files = await chats;
    // Signed out: a file Windows couldn't delete then (a virus scanner had it open) goes now. Not on phones, where the
    // sign-in can't be read either while the phone is locked.
    if (token == null && defaultTargetPlatform == TargetPlatform.windows) ChatCache.files?.clear();
    ChatCache.moveOld();
    MemoryTrim.trimRequests.addListener(state._trimInactive);
    state.gameAudio = prefs.getBool('gameAudio') ?? true;
    // Hidden for now (showIphoneFixes): none is used, and the saved ones stay saved.
    iphoneFixesOn = showIphoneFixes ? (prefs.getStringList('iphoneFixes') ?? const []).toSet() : <String>{};
    state.askBeforeJoining = prefs.getBool('askBeforeJoining') ?? true;
    state.shareActivity = prefs.getBool('shareActivity') ?? true;
    state.shareStreaming = prefs.getBool('shareStreaming') ?? true;
    state.activityApps = ActivityApp.listFrom(prefs.getString('activityApps'));
    state.emojiHistory = prefs.getStringList('emojiHistory') ?? [];
    state.favoriteEmojis = prefs.getStringList('favoriteEmojis') ?? [];
    state._hiddenStreaks = prefs.getStringList('hiddenStreaks')?.toSet() ?? {};
    state.pinnedDms = prefs.getStringList('pinnedDms') ?? [];
    state.seenFriendRequests = (prefs.getStringList('friendRequestsSeen') ?? const []).toSet();
    try {
      state.serverLayout = ServerLayout.fromJson(jsonDecode(prefs.getString('serverFolders') ?? '[]'));
    } catch (_) {}
    state.voice.windowsEcho = prefs.getBool('windowsEcho') ?? true;
    state.voice.micSounds = MicSounds.values.asNameMap()[prefs.getString('micSounds')] ?? MicSounds.automatic;
    state.voice.processing = savedMicProcessing(
      prefs,
      echoCancellation: Desktop.available ? state.voice.windowsEcho : !state.voice.headphones,
    );
    state.downloadBarClosed = prefs.getBool('downloadBarClosed') ?? false;
    state.showMembers = prefs.getBool('showMembers') ?? true;
    state.channelsWidth = prefs.getDouble('channelsWidth');
    if (prefs.containsKey('dmCallHeight')) unawaited(prefs.remove('dmCallHeight'));
    state.voice.inputId = prefs.getString('micDevice');
    state.voice.cameraId = prefs.getString('cameraDevice');
    // How loud each person plays for you, by user id.
    try {
      state.voice.volumes = {
        for (final e in (jsonDecode(prefs.getString('userVolumes') ?? '{}') as Map<String, dynamic>).entries)
          e.key: (e.value as num).toDouble(),
      };
    } catch (_) {}
    state.voice.onVolumesChanged = (volumes) => saveSoon('userVolumes', () => prefs.setString('userVolumes', jsonEncode(volumes)));
    // How loud each person's shared screen plays for you.
    try {
      state.voice.streamVolumes = {
        for (final e in (jsonDecode(prefs.getString('streamVolumes') ?? '{}') as Map<String, dynamic>).entries)
          e.key: (e.value as num).toDouble(),
      };
    } catch (_) {}
    state.voice.onStreamVolumesChanged = (volumes) => saveSoon('streamVolumes', () => prefs.setString('streamVolumes', jsonEncode(volumes)));
    // People you muted for yourself in voice.
    state.voice.mutedForMe = (prefs.getStringList('mutedForMe') ?? const []).toSet();
    state.voice.onMutedForMeChanged = (ids) => prefs.setStringList('mutedForMe', ids.toList());
    state.voice.voiceVolume = prefs.getDouble('voiceVolume') ?? VoiceController.defaultVoiceVolume;
    state.voice.onVoiceVolumeChanged = (volume) => saveSoon('voiceVolume', () => prefs.setDouble('voiceVolume', volume));
    state.voice.outputId = prefs.getString('speakerDevice');
    state.roomSounds.soundboard.volume = prefs.getDouble('soundboardVolume') ?? Soundboard.defaultVolume;
    state.roomSounds.soundboard.onVolumeChanged = (volume) => saveSoon('soundboardVolume', () => prefs.setDouble('soundboardVolume', volume));
    final window = WidgetsBinding.instance.platformDispatcher.views.firstOrNull;
    if (window != null) {
      final width = window.physicalSize.width / window.devicePixelRatio;
      state._wideLayout = width >= 820;
      // The Windows app is still in its small first window (main.dart), and a phone may not have told its size yet.
      state._layoutKnown = width > 0 && !Desktop.available;
    }
    if (state.api.token != null) {
      // Opened before: the app shows straight away with who you are and your servers as they were last time, while
      // it checks with the server and loads the rest (a loading animation where things are still coming).
      state._savedSignIn();
      unawaited(state.resumeSession());
    }
    return state;
  }

  /// What was saved last time (see [_save]): enough to show the app before the server answers.
  void _savedSignIn() {
    try {
      final me = _prefs.getString('saved.me');
      if (me == null) return;
      user = User.fromJson(jsonDecode(me) as Map<String, dynamic>);
      admin = _prefs.getBool('saved.admin') ?? false;
      groups = [
        for (final g in jsonDecode(_prefs.getString('saved.groups') ?? '[]') as List)
          GroupSummary.fromJson(g as Map<String, dynamic>),
      ];
      final last = _prefs.getString('lastView');
      showFriends = last != null && last != 'server';
      if (last != null && last.startsWith('dm:')) _lastDmId = last.substring(3);
    } catch (_) {
      user = null;
      admin = false;
      groups = [];
    }
  }

  /// Keeps who you are and your servers for the next time the app opens.
  void _save() {
    final me = user;
    if (me == null) return;
    final profile = jsonEncode(me.toJson());
    final list = jsonEncode([for (final g in groups) g.toJson()]);
    if (_prefs.getString('saved.me') != profile) unawaited(_prefs.setString('saved.me', profile));
    if (_prefs.getBool('saved.admin') != admin) unawaited(_prefs.setBool('saved.admin', admin));
    if (_prefs.getString('saved.groups') != list) unawaited(_prefs.setString('saved.groups', list));
  }

  SharedPreferences get prefs => _prefs;

  /// Why you were signed out, shown once on the sign-in screen (taken by it).
  String? signInNote;

  /// True while the app, opened signed in, is still loading your servers, chats and friends.
  bool starting = false;

  /// Whether something the app opens on is still on its way: your server and DMs, a tapped notification's chat, the
  /// newest messages of the chat on screen.
  bool get opening =>
      signedIn &&
      !reconnecting &&
      (starting || _dmsShown == 0 || _openingTarget != null || (chat?.coming ?? false));

  Timer? _sessionRetry;
  Timer? _groupRetry;
  int _retrySeconds = 3;
  bool _resuming = false;

  bool get reconnecting => _sessionRetry != null || _groupRetry != null;
  String? _connectionHint;
  String? get connectionHint => reconnecting ? _connectionHint : null;

  void retryConnection() {
    if (_sessionRetry != null) {
      unawaited(resumeSession());
    } else if (_groupRetry != null) {
      unawaited(_retryGroupsNow());
    }
  }

  Timer _retryTimer(Object error) {
    _connectionHint = error is ApiException && error.connectionFailed ? error.message : null;
    final seconds = _retrySeconds;
    _retrySeconds = min(30, seconds * 2);
    return Timer(Duration(seconds: seconds), retryConnection);
  }

  /// Opening the app signed in: checks the sign-in and loads everything.
  Future<void> resumeSession() async {
    final session = api.token;
    if (_resuming || session == null) return;
    _resuming = true;
    _sessionRetry?.cancel();
    _sessionRetry = null;
    _forgetTap();
    starting = true;
    notifyListeners();
    try {
      // At the same time, so the app opens sooner: who you are, and this device's encryption key (kept from signing
      // in). Only the DMs wait for the key.
      _openKeys(api.e2ee.start());
      // And your servers, with the one you had open: nothing of them is used until the answer about you says this
      // sign-in still stands.
      final early = _askEarly();
      // And the chat of a notification that opened the app. (Not waited for: the phone may be slow to say, or never do.)
      if (_pendingNotification case final waiting? when waiting.answer != false) _askForTap(waiting.target);
      unawaited(push.launchTarget().then((tap) {
        if (session != api.token) return;
        if (tap != null) {
          _tapWaits(tap);
        } else {
          _askLastChat(early?.openId);
        }
      }));
      _savedStatus = null;
      _savedWords = false;
      final asking = api.meAndAdmin();
      // And your DMs, used like the servers. (Last, so that the server isn't busy with them before it says who you are.)
      if (user != null) _askDmsEarly();
      final (me, isAdmin, look) = await asking;
      if (api.token != session) return;
      // (What you chose here since that was asked is newer than what it says.)
      final here = user;
      user = me;
      if (_savingStatus > 0 || _savedStatus != null) user = user!.withStatus(here?.status ?? 'online');
      if (_savedWords) user = user!.withCustomStatus(here?.customStatus);
      _savedStatus ??= me.status;
      admin = isAdmin;
      _checked = true;
      voice.setScreenAdmin(admin);
      unawaited(settingsSync.start(look));
      unawaited(loadShop());
      if (starting) notifyListeners();
      // On the website each page load is a new device (see _deviceId), so it has no call to clear: the app doesn't
      // wait for this (it asks the voice server about every room you're in, which can take a few seconds).
      // The apps don't wait for it either now: joining voice does (VoiceController.startCleared), and the server only
      // takes out calls from before it was asked.
      final clearing = clearLeftoverVoice();
      if (!kIsWeb) voice.startCleared = clearing;
      unawaited(clearing);
      unawaited(_loadOnce(loadBlocked));
      unawaited(_loadOnce(loadFriends));
      unawaited(_loadOnce(loadRecentEmojis));
      unawaited(_loadOnce(loadMyEmojis));
      final dmsLoaded = loadDms().catchError((Object _) {});
      _watchCalls();
      // Push notifications (iPhone); one tapped while the app was closed opens its chat once the chats are here.
      unawaited(_syncPhoneNotifications(session, first: true));
      unawaited(dmsLoaded.then((_) {
        if (session == api.token) push.ready();
      }));
      // A tapped mention opens now, in place of what was open last: it only needs its server, not your DMs.
      if (_askedForTap?.startsWith('group:') ?? false) unawaited(push.ready());
      _deliverNotification();
      await _restoreView(dmsLoaded, early).catchError((Object error) => _retryGroups(session, error));
      unawaited(dmsLoaded.then((_) => _loadNameFonts()));
    } catch (error) {
      if (session != api.token) return;
      if (error is ApiException && error.status == 401) {
        signInNote = 'Your session expired. Sign in again to continue.';
        await _forget();
        return;
      }
      // Offline at startup. Keep the saved account and retry the entire
      // setup, including calls, messages and the device's encryption key.
      _sessionRetry = _retryTimer(error);
    } finally {
      _resuming = false;
      if (session == api.token) {
        starting = false;
        notifyListeners();
        _deliverNotification();
      }
    }
  }

  /// Asks for your servers, and for the one that opens first, before the app knows that its saved sign-in still
  /// stands: they then come together instead of one after the other. Null when nothing of them was saved last time.
  _EarlyAnswers? _askEarly() {
    if (user == null) return null;
    final view = _prefs.getString('lastView');
    final last = _prefs.getString('lastGroup');
    final opens = (view == null || view == 'server') && groups.any((g) => g.id == last) ? last : null;
    return _EarlyAnswers(
      asked: ++_groupsAsked,
      groups: api.groups()..ignore(),
      openId: opens,
      open: opens == null ? null : (_fetchGroup(opens)..ignore()),
    );
  }

  /// And on a PC or tablet, for the newest messages of the chat that [_openLastChat] opens then, in [server] or your DMs:
  /// what's new in it is there as it opens, instead of a moment after. Only for one that opens for sure, as far as this
  /// device can tell: not in a narrow window, for a notification that was tapped, or in a server with COM.
  void _askLastChat(String? server) {
    if (user == null || chat != null || _checked || _askedForTap != null || _pendingNotification != null) return;
    // (The Windows app's window isn't there yet: it opens as wide as it was.)
    if (!(_layoutKnown ? wideLayout : _prefs.getBool('saved.wide') ?? false)) return;
    final view = _prefs.getString('lastView') ?? '';
    final channel = view.startsWith('dm:')
        ? _dmChannels[view.substring(3)]
        : server != null && _prefs.getString('saved.opensLast') == server
        ? _prefs.getString('lastChannel.$server')
        : null;
    if (channel != null) api.askMessagesEarly(channel);
  }

  Future<(Group, String, String)>? _takeTapServer(String id) {
    final early = _tapServer;
    if (early == null || early.id != id) return null;
    _tapServer = null;
    return early.fits(api.token, id) ? early.answer : null;
  }

  /// The answer to an early request, or to [ask] when there's none or it failed.
  Future<T> _orAsk<T>(Future<T>? early, Future<T> Function() ask) async {
    final session = api.token;
    if (early != null) {
      try {
        return await early;
      } catch (_) {
        if (session != api.token) rethrow; // signed out meanwhile: nothing more to ask
      }
    }
    return ask();
  }

  /// Your encryption keys being opened, until that ends one way or the other. Only the DMs wait for it (see [loadDms]
  /// and [_startDm]), servers and channels don't need it. If protected storage is unavailable, the DM unlock prompt can
  /// recover the key with the password without ending the session.
  Future<void>? _unlocking;
  Future<void>? _dmsAfterUnlock;

  void _openKeys(Future<void> opening) {
    final unlocking = _unlocking = opening.catchError((Object _) {});
    _dmsAfterUnlock = null;
    unawaited(unlocking.whenComplete(() {
      if (identical(_unlocking, unlocking)) _unlocking = null;
    }));
  }

  /// A random id for this install, kept between launches. On the website each page load gets its own, so two tabs
  /// don't clear each other's calls.
  static String _deviceId(SharedPreferences prefs) {
    final random = Random.secure();
    String fresh() => List.generate(24, (_) => random.nextInt(36).toRadixString(36)).join();
    if (kIsWeb) return fresh();
    final saved = prefs.getString('device');
    if (saved != null) return saved;
    final made = fresh();
    unawaited(prefs.setString('device', made));
    return made;
  }

  /// The app has just opened, so it isn't in voice: if a closed or crashed app left you showing in a room from this
  /// device, the server takes you out.
  Future<void> clearLeftoverVoice() async {
    if (voice.connected || voice.connecting) return;
    try {
      await api.leaveVoice().timeout(const Duration(seconds: 4));
    } catch (_) {}
  }

  Future<void>? _finishing;

  /// The window and the app can both ask to quit. Both should wait for the last game interval and call.
  Future<void> prepareForExit() {
    saveWaiting();
    ChatPlaces.instance.flush(_prefs);
    return _finishing ??= Future.wait<void>([activityWatch.finish(), _leaveVoiceBeforeExit()]).whenComplete(() {
      _finishing = null;
    });
  }

  Future<void> _leaveVoiceBeforeExit() async {
    if (!voice.connected && !voice.connecting) return;
    try {
      await voice.leave().timeout(const Duration(seconds: 2));
    } catch (_) {}
    try {
      await api.leaveVoice().timeout(const Duration(seconds: 2));
    } catch (_) {}
  }

  final SharedPreferences _prefs;
  final Api api;
  late final SettingsSync settingsSync;
  final voice = VoiceController();

  /// The soundboard of the voice room you're in (see room_sounds.dart).
  late final roomSounds = RoomSoundsController(api);
  User? user;

  /// Whether you're one of Destinova's admins: Settings then has the moderation queue.
  bool admin = false;

  int _screenAdminRequest = 0;

  /// A sign-in check can fail or the account can be promoted while signed in.
  /// Only a response for the current session can change screen sharing access.
  Future<void> refreshScreenAdmin() async {
    if (!Desktop.available || !signedIn) return;
    final session = api.token;
    final request = ++_screenAdminRequest;
    bool confirmed;
    try {
      confirmed = await api.isAdmin();
    } on ApiException catch (e) {
      if (e.status != 401 && e.status != 403) return;
      confirmed = false;
    } catch (_) {
      return;
    }
    if (session != api.token || request != _screenAdminRequest) return;
    if (admin == confirmed && voice.canUpscaleScreen == confirmed) return;
    admin = confirmed;
    voice.setScreenAdmin(confirmed);
    notifyListeners();
  }

  late final profileCards = ProfileCards(api, () => (user?.id, admin));

  /// The shop as it stands for you (see shop_view.dart); null when it doesn't show for you, which is everyone but
  /// Destinova's admins for now, and then nothing is held back (every style, 1440p).
  ShopInfo? shop;

  // Subscribers can request links even if the shop closes. The server rechecks at submission and approval.
  DateTime? _supporterUntil;
  Timer? _supporterRefresh;
  bool get hasSupporter => _supporterUntil?.isAfter(DateTime.now()) == true;

  void _updateSupporter(DateTime? until) {
    _supporterUntil = until;
    _supporterRefresh?.cancel();
    if (until == null || !hasSupporter) return;
    // Browser timers cannot handle a whole month in one go.
    final remaining = until.difference(DateTime.now());
    const limit = Duration(days: 20);
    _supporterRefresh = Timer(remaining > limit ? limit : remaining + const Duration(seconds: 1), loadShop);
  }

  /// A member (bought or given by an admin): no "Powered by Destinova" on what they stream and record (stream_out.dart).
  bool noWatermark = false;

  /// The sign-in the app last sent its card styles for (see loadShop).
  String? _cardsSent;

  // The shop as asked for last, and the one shown: an older answer that comes in later isn't put over a newer one.
  int _shopAsked = 0, _shopTaken = 0;

  /// Loads the shop again (after signing in, and when it's opened).
  Future<void> loadShop() async {
    final session = api.token;
    final asked = ++_shopAsked;
    try {
      final json = await api.shopJson();
      if (session != api.token || _disposed) return;
      if (asked >= _shopTaken) _takeShop(json, asked);
    } catch (error) {
      if (session == api.token) _loadLater(loadShop, error);
      return;
    }
    // The owners' app tells the server which card styles it has, so a new batch is held back from everyone else
    // (server/card-catalog.mjs) as soon as the owner opens an app that has it. Once per sign-in.
    if (CardAccess.now.value.manage && _cardsSent != session) {
      _cardsSent = session;
      unawaited(api.registerCards(cardRegistry()).then((_) {}, onError: (Object _) => _cardsSent = null));
    }
    if (shop != null && (!MobileStore.play || shop?.playAccount != null)) {
      MobileStore.start(session: session, send: (proof, subscription) async {
        if (session != api.token) throw ApiException(401, 'Please sign in again.');
        final json = await api.storePurchase(proof, play: MobileStore.play, subscription: subscription);
        if (session == api.token) _takeShop(json);
      });
    }
  }

  /// Puts in GET /api/shop's answer (or one like it).
  void _takeShop(Map<String, dynamic> json, [int? asked]) {
    _shopTaken = asked ?? ++_shopAsked;
    shop = ShopInfo.maybe(json);
    final until = json['supporterUntil'];
    _updateSupporter(until is num ? DateTime.fromMillisecondsSinceEpoch(until.toInt()) : null);
    noWatermark = json['noWatermark'] == true;
    CardAccess.take(json['cards']);
    BetaClaims.take(json['beta']);
    notifyListeners();
    _thankBetaTester();
  }

  /// Shows "Thanks for testing" (the app sets it: ui/beta_cards_view.dart's showBetaThanks); gives whether it showed.
  bool Function()? onBetaThanks;

  /// Whether to thank them for testing now: a tester with the free cards on (the 'beta-claims' switch) who hasn't
  /// used any yet and wasn't told on this device.
  bool get betaThanksDue {
    final me = user;
    final beta = BetaClaims.now.value;
    return me != null &&
        !tutorialPending && // the welcome tour first (see tutorialDone)
        beta != null &&
        Features.on(betaClaimsFeature) &&
        beta.claims > 0 &&
        beta.left >= beta.claims &&
        beta.claimed.isEmpty &&
        _prefs.getBool('betaThanks.${me.id}') != true;
  }

  /// Once per account on this device, when the free cards first come on for them (after the shop loads, or when the
  /// switch is turned on while the app is open).
  void _thankBetaTester() {
    if (!betaThanksDue) return;
    final id = user!.id;
    if (onBetaThanks?.call() == true) unawaited(_prefs.setBool('betaThanks.$id', true));
  }

  /// Whether to show them the [banner] they got in COM: once per account on this device.
  bool comGiftDue(String banner) => user != null && _prefs.getBool('comGift.${user!.id}.$banner') != true;
  void comGiftShown(String banner) => unawaited(_prefs.setBool('comGift.${user!.id}.$banner', true));

  /// Beta testers: claims a card for good (see beta_claims.dart): free for a beta-only one, else one of your free cards.
  Future<void> betaClaim(String style) async {
    final session = api.token;
    final json = await api.betaClaim(style);
    if (session == api.token) _takeShop(json);
  }

  /// Puts in what the shop says now (after a claim, a purchase...).
  void setShop(ShopInfo? info) {
    shop = info;
    _updateSupporter(info?.supporterUntil);
    if (info != null) noWatermark = info.noWatermark;
    notifyListeners();
  }
  List<GroupSummary> groups = [];
  Group? group;
  List<User> blocked = [];

  /// People you restricted (Privacy & Security): their DMs go to [dmRestricted], and they can't see your status.
  List<User> restricted = [];
  int _friendRequest = 0, _friendsShownThrough = 0;
  Friends _friends = Friends.empty();
  Friends get friends => _friends;
  set friends(Friends value) {
    _friends = value;
    _friendsShownThrough = ++_friendRequest;
    _friendsAnswer = null;
    _noteFriendRequests();
  }

  /// Whose friend requests have been looked at (their ids): the Home button counts only the others, so its number
  /// goes once the Friends page has shown them, while the Friends row goes on counting them all until they're
  /// answered. Kept on this device.
  Set<String> seenFriendRequests = {};

  /// Friend requests not looked at yet: the Home button's number.
  int get newFriendRequests => _friends.incoming.where((u) => !seenFriendRequests.contains(u.id)).length;

  // Requests showing on the Friends page are looked at; ones answered or taken back are forgotten, so the same
  // person asking again counts again. True if the Home button's number changed.
  bool _noteFriendRequests() {
    final waiting = {for (final u in _friends.incoming) u.id};
    final seen = _friendsOnScreen > 0 ? waiting : seenFriendRequests.intersection(waiting);
    if (setEquals(seen, seenFriendRequests)) return false;
    final before = newFriendRequests;
    seenFriendRequests = seen;
    unawaited(_prefs.setStringList('friendRequestsSeen', seen.toList()..sort()));
    return newFriendRequests != before;
  }

  /// The text channel that's open, if any: a server's channel, a DM or a group chat.
  ChannelChat? chat;

  List<Story> stories = [];

  /// The stories have come in once: one that's not in [stories] is gone.
  bool storiesLoaded = false;
  final _watched = <String>{};
  Timer? _storyExpiry;

  bool watched(Story story) => story.seen || _watched.contains(story.id);

  Future<void> markWatched(Story story) async {
    // Your own count too, so your bubble's ring goes grey once you've seen them (the viewers list leaves you out).
    if (watched(story)) return;
    final session = api.token;
    await api.viewStory(story.id);
    if (_disposed || session != api.token) return;
    _watched.add(story.id);
    notifyListeners();
  }

  /// Takes one of your own stories down for everyone, before its 24 hours are over.
  Future<void> deleteStory(Story story) async {
    final session = api.token;
    await api.deleteStory(story.id);
    if (_disposed || session != api.token) return;
    _updateStories(stories.where((s) => s.id != story.id).toList());
    notifyListeners();
    // A list asked for just before can still come back with it: ask again.
    unawaited(loadDms().catchError((Object _) {}));
  }

  void _updateStories(List<Story> loaded) {
    _storyExpiry?.cancel();
    storiesLoaded = true;
    stories = loaded.where((s) => s.active).toList();
    _watched.retainAll(stories.map((s) => s.id));
    if (stories.isEmpty) return;
    // The server returns the oldest first.
    _storyExpiry = Timer(stories.first.expires.difference(DateTime.now()), () {
      _updateStories(stories);
      notifyListeners();
    });
  }

  /// Your DMs and group chats, newest first.
  List<DmChat> dms = [];

  /// Message requests: DMs from people who aren't your friends, waiting until you accept them (Privacy & Security).
  /// They're kept apart from [dms], so they don't count as unread or make a sound.
  List<DmChat> dmRequests = [];

  /// DMs with people you restricted: kept apart from [dms] (no unread count, sound or notification) and opened from
  /// Privacy & Security. The other person isn't told.
  List<DmChat> dmRestricted = [];

  /// The DM or group chat with this channel, a message request or a restricted DM included.
  DmChat? dmWith(String channelId) =>
      dms.where((d) => d.channelId == channelId).firstOrNull ??
      dmRequests.where((d) => d.channelId == channelId).firstOrNull ??
      dmRestricted.where((d) => d.channelId == channelId).firstOrNull;

  /// The DM or group chat with this channel in your DMs, or a restricted one (not a message request).
  DmChat? listedDm(String channelId) =>
      dms.where((d) => d.channelId == channelId).firstOrNull ??
      dmRestricted.where((d) => d.channelId == channelId).firstOrNull;

  /// The restricted DM open in [chat], if it's one.
  DmChat? get openRestricted =>
      chat == null ? null : dmRestricted.where((d) => d.channelId == chat!.channelId).firstOrNull;

  /// The message request open in [chat], if it's one.
  DmChat? get openRequest => chat == null ? null : dmRequests.where((d) => d.channelId == chat!.channelId).firstOrNull;

  /// Accepts or declines a message request; a declined one closes.
  Future<void> answerDmRequest(DmChat dm, {required bool accept}) async {
    await api.answerDmRequest(dm.id, accept: accept);
    dmRequests = [for (final d in dmRequests) if (d.id != dm.id) d];
    if (accept) {
      _remember(dm.read());
    } else if (chat?.channelId == dm.channelId) {
      closeChannel(notify: false);
    }
    notifyListeners();
    unawaited(loadDms().catchError((Object _) {}));
  }

  /// The 5 emoji in your reactions bar: the ones you used last (reacting, or in messages), newest first, topped up
  /// with the usual ones until you've used 5. Kept on the server, so every device shows the same.
  List<String> recentEmojis = defaultEmojis;
  static const defaultEmojis = ['❤️', '👍', '😂', '😮', '😢'];

  /// Your own emojis and those of the servers you're in (usable anywhere, see custom_emoji.dart).
  MyEmojis myEmojis = const MyEmojis();

  Future<void> loadMyEmojis() async {
    final session = api.token;
    final loaded = await api.myEmojis();
    // Asked for each time the emoji picker opens, and mostly the same: then the chat behind it isn't built again while
    // it slides in.
    if (session == api.token && !loaded.sameAs(myEmojis)) setMyEmojis(loaded);
  }

  void setMyEmojis(MyEmojis emojis) {
    myEmojis = emojis;
    notifyListeners();
  }

  Future<void> loadRecentEmojis() async {
    final session = api.token;
    final loaded = await api.recentEmojis();
    if (session != api.token) return;
    _setRecent(loaded);
    notifyListeners();
  }

  /// Puts emoji you just used at the front (the server records them too).
  void usedEmojis(Iterable<String> emojis) {
    if (emojis.isEmpty) return;
    noteEmojis(emojis);
    _setRecent([...emojis.toList().reversed, ...recentEmojis]);
    notifyListeners();
  }

  /// The emojis you used on this device (standard ones, and servers' own as :name:), newest first, up to 60: the
  /// ones you use most come first when you type a :.
  List<String> emojiHistory = [];

  void noteEmojis(Iterable<String> used) {
    if (used.isEmpty) return;
    final before = emojiHistory;
    emojiHistory = [
      ...{...used.toList().reversed, ...before},
    ].take(60).toList();
    if (!listEquals(emojiHistory, before)) unawaited(_prefs.setStringList('emojiHistory', emojiHistory));
  }

  /// Your favourite emojis (standard ones, and servers' own as :name:), in the order you added them. Kept on your
  /// account, so every device has the same ones.
  List<String> favoriteEmojis = [];
  static const maxFavoriteEmojis = 64;
  bool isFavoriteEmoji(String emoji) => favoriteEmojis.contains(emoji);

  /// Adds [emoji] to your favourites, or takes it off. Gives whether it's a favourite now.
  bool toggleFavoriteEmoji(String emoji) {
    final adding = !isFavoriteEmoji(emoji);
    if (adding && favoriteEmojis.length >= maxFavoriteEmojis) {
      throw 'You can have up to $maxFavoriteEmojis favourite emojis. Take one off first.';
    }
    _applyFavorites(adding ? [...favoriteEmojis, emoji] : [...favoriteEmojis.where((e) => e != emoji)]);
    settingsSync.favoritesChanged();
    return adding;
  }

  /// Your order of the server list and its folders (see server_folders.dart). Kept on your account.
  ServerLayout serverLayout = ServerLayout();

  /// The server list as it shows.
  List<RailEntry> get rail => serverLayout.arrange(groups);

  /// Moves a server (its id) or a folder (`folder:<id>`) in the server list.
  void moveInRail(String dragged, RailDrop drop) {
    final next = serverLayout.moved(groups, dragged, drop);
    if (next == null) return;
    // A folder emptied by the move is gone: so is its picture.
    final kept = {for (final f in next.items.whereType<ServerFolder>()) f.id};
    for (final f in serverLayout.items.whereType<ServerFolder>()) {
      if (f.picture != null && !kept.contains(f.id)) unawaited(api.removeFolderPicture(f.id).catchError((Object _) {}));
    }
    serverLayout = next;
    serverFoldersChanged();
  }

  /// A folder was changed (named, coloured, opened...) or the list moved: saved here and to your account.
  void serverFoldersChanged() {
    unawaited(_prefs.setString('serverFolders', jsonEncode(serverLayout.toJson())));
    settingsSync.serverFoldersChanged();
    notifyListeners();
  }

  /// Takes a folder away; its servers stay where it was.
  void removeServerFolder(String folderId) {
    final f = serverLayout.folder(folderId);
    final next = serverLayout.withoutFolder(folderId);
    if (next == null) return;
    if (f?.picture != null) unawaited(api.removeFolderPicture(folderId).catchError((Object _) {}));
    serverLayout = next;
    serverFoldersChanged();
  }

  void _applyServerLayout(Object? json) {
    serverLayout = ServerLayout.fromJson(json);
    unawaited(_prefs.setString('serverFolders', jsonEncode(serverLayout.toJson())));
    notifyListeners();
  }

  /// The DMs and group chats (their ids) you pinned to the top of your messages, newest pin first. Kept on your
  /// account, so every device has the same ones.
  List<String> pinnedDms = [];
  static const maxPinnedDms = 50;
  bool isDmPinned(DmChat dm) => pinnedDms.contains(dm.id);

  /// Pins [dm] to the top of your messages, or unpins it. Gives whether it's pinned now.
  bool togglePinDm(DmChat dm) {
    final adding = !isDmPinned(dm);
    if (adding && pinnedDms.length >= maxPinnedDms) throw 'You can pin up to $maxPinnedDms chats. Unpin one first.';
    _applyPinnedDms(adding ? [dm.id, ...pinnedDms] : [...pinnedDms.where((id) => id != dm.id)]);
    settingsSync.pinnedDmsChanged();
    return adding;
  }

  /// The pinned conversations you're still in, newest pin first.
  List<DmChat> get pinnedDmChats => [for (final id in pinnedDms) ?dms.where((d) => d.id == id).firstOrNull];

  /// Shared display order for the DM list and unread bubbles.
  (List<DmChat>, List<DmChat>) get dmSections {
    final pinned = pinnedDmChats;
    final rest = pinned.isEmpty ? dms : dms.where((d) => !isDmPinned(d)).toList();
    return (pinned, rest);
  }

  Set<String> _hiddenStreaks = {};

  bool isStreakHidden(DmChat dm) => _hiddenStreaks.contains(dm.id);

  int visibleStreak(DmChat? dm) => dm == null || isStreakHidden(dm) ? 0 : dm.streak;

  void setStreakHidden(DmChat dm, bool hidden) {
    final ids = {..._hiddenStreaks};
    if (hidden) {
      ids.add(dm.id);
    } else {
      ids.remove(dm.id);
    }
    _applyHiddenStreaks(ids.toList());
    settingsSync.hiddenStreaksChanged();
  }

  void _applyHiddenStreaks(List<String> ids) {
    _hiddenStreaks = ids.toSet();
    unawaited(_prefs.setStringList('hiddenStreaks', ids));
    notifyListeners();
  }

  void _applyPinnedDms(List<String> ids) {
    pinnedDms = [...ids.toSet()].take(maxPinnedDms).toList();
    unawaited(_prefs.setStringList('pinnedDms', pinnedDms));
    notifyListeners();
  }

  void _applyFavorites(List<String> emojis) {
    favoriteEmojis = [...emojis.toSet()].take(maxFavoriteEmojis).toList();
    unawaited(_prefs.setStringList('favoriteEmojis', favoriteEmojis));
    notifyListeners();
  }

  /// How recently [emoji] was used: 0 the newest; null if it hasn't been.
  int? emojiRecency(String emoji) {
    final here = emojiHistory.indexOf(emoji);
    if (here >= 0) return here;
    final elsewhere = recentEmojis.indexOf(emoji); // used on another device
    return elsewhere >= 0 ? 60 + elsewhere : null;
  }

  void _setRecent(List<String> used) => recentEmojis = [
    ...{...used, ...defaultEmojis},
  ].take(5).toList();

  /// The DM or group chat that's open (its chat is [chat]).
  DmChat? get openDm => chat == null || chat!.isServer ? null : dms.where((d) => d.channelId == chat!.channelId).firstOrNull;

  /// A DM open beside the page you're on (COM's side panel), while [chat] stays the page's own.
  ChannelChat? besideChat;
  DmChat? get _besideDm =>
      besideChat == null ? null : dms.where((d) => d.channelId == besideChat!.channelId).firstOrNull;

  /// A server's red count: messages for you (@mentions and replies) across its channels. For the server on screen it's
  /// added up from its channels as last loaded, leaving out the channel you're reading.
  int mentionsIn(GroupSummary g) {
    final open = group;
    if (open == null || open.id != g.id) return g.mentions;
    return open.channels.fold(0, (n, c) => n + (c.id == chat?.channelId ? 0 : c.mentions));
  }

  /// Whether anything is unread anywhere: a server, a DM or a group chat (what "Mark all as read" clears).
  bool get anyUnread => anyDmUnread || anyServerUnread;
  bool get anyServerUnread => groups.any((g) => g.unread || mentionsIn(g) > 0);
  bool get anyDmUnread => dmUnread > 0;

  /// Marks every server channel, DM and group chat read at once ([only] 'servers' or 'dms' for just those), then
  /// loads the lists again without their dots.
  Future<void> markAllRead({String? only}) async {
    await api.readAll(only: only);
    await Future.wait([refreshGroups(), loadDms()]);
    if (group != null) await reloadGroup(quiet: true);
  }

  int get dmUnread => dms.fold(0, (n, d) => n + (_readingNow(d.channelId) ? 0 : d.unread));

  /// The open chat, unless you marked it unread (then it counts as unread in the lists while still open).
  bool _readingNow(String channelId) =>
      (channelId == chat?.channelId && !chat!.markedUnread) ||
      (channelId == besideChat?.channelId && !besideChat!.markedUnread);
  bool readingNow(String channelId) => _readingNow(channelId);

  /// Mark unread from [message] on in the open DM or group chat: it shows as unread in the DM list, without a sound.
  /// ([beside]: in [besideChat].)
  Future<void> markUnread(ChatMessage message, {bool beside = false}) async {
    final open = beside ? besideChat : chat;
    if (open == null) return;
    final dm = dms.where((d) => d.channelId == open.channelId).firstOrNull;
    if (dm == null) {
      await open.markUnread(message);
    } else {
      await alerts.markUnread(dm, () => open.markUnread(message));
    }
    _dmReadTicket.remove(open.channelId);
    if (dm != null) _readDms.remove(dm.id);
    notifyListeners();
    await loadDms();
  }
  Timer? _dmPoll;

  /// True while the Friends page is open instead of a group (PC/tablet layout).
  bool showFriends = false;
  bool gameAudio = true;

  // The commands share one switch per account on this device. Keep the
  // existing list format so older installs can read changes to the switch.
  static const _copsCommands = ['search', 'crosshair'];
  bool get copsEnabled {
    final id = user?.id;
    if (id == null) return false;
    final saved = _prefs.get('criticalOps.$id');
    return saved is List && _copsCommands.any(saved.contains);
  }

  void setCopsEnabled(bool on) {
    final id = user?.id;
    if (id == null || on == copsEnabled) return;
    unawaited(_prefs.setStringList('criticalOps.$id', on ? _copsCommands : const []));
    notifyListeners();
  }

  /// Asks "Join …?" before joining a voice room. Turned off by "Don't ask again" there, or in Voice & audio settings.
  bool askBeforeJoining = true;

  /// Covers the Critical Ops room and its password in COM, for people who stream their screen (ui/com_streamer.dart).
  /// Kept on this device: the one you stream from.
  late final streamerMode = ValueNotifier(_prefs.getBool('streamerMode') ?? false);

  void setStreamerMode(bool on) {
    streamerMode.value = on;
    unawaited(_prefs.setBool('streamerMode', on));
  }

  /// Set by the home screen: true when the PC/tablet layout (chat beside the lists) is showing.
  bool get wideLayout => _wideLayout;
  bool _wideLayout = false;
  bool _layoutKnown = false;

  set wideLayout(bool wide) {
    _wideLayout = wide;
    if (Desktop.available && _prefs.getBool('saved.wide') != wide) unawaited(_prefs.setBool('saved.wide', wide));
    if (_layoutKnown) return;
    _layoutKnown = true;
    // Your server or the DMs can be there before the home screen is, which then opens your last chat.
    if (wide && _openingTarget == null) scheduleMicrotask(_openLastChat); // (not while it's being built)
  }

  /// The member list on the right of a server (PC/tablet), opened and closed with the members button.
  bool showMembers = true;

  Future<void> toggleMembers() async {
    showMembers = !showMembers;
    _notifyRest(); // (a list that changed while it was closed looks at [rev] itself)
    await _prefs.setBool('showMembers', showMembers);
  }

  /// The width of the channels / DMs column (PC/tablet), dragged at its right edge; null for the default.
  double? channelsWidth;

  /// The height of the call panel at the top of a DM or group chat, dragged at its bottom edge; null to fit what's in
  /// it (the standard size). Only for the call that's going: not saved, and back to null when you join or leave a
  /// call. [resizingDmCall] is true while it's being dragged (it then follows the mouse without animating).
  double? dmCallHeight;
  bool resizingDmCall = false;

  /// Whether [dmCallHeight] was dragged while you watched a stream: it's then the stream's size, so the panel fits
  /// what's in it again once you stop watching (no empty room where the stream was) and takes the height back when
  /// you watch again.
  bool dmCallHeightForStream = false;

  /// The DM call you're in (its conversation's id), to tell when a new one starts.
  String? _dmCallIn;

  void setChannelsWidth(double? width) {
    channelsWidth = width;
    _notifyRest();
  }

  void setDmCallHeight(double? height, {bool resizing = false, bool? forStream}) {
    dmCallHeight = height;
    resizingDmCall = resizing;
    if (forStream != null || height == null) dmCallHeightForStream = height != null && forStream!;
    _notifyRest();
  }

  /// Keeps the dragged sizes for next time (after a drag, or a double-click back to the default).
  Future<void> saveLayoutSizes() async {
    final w = channelsWidth;
    await (w == null ? _prefs.remove('channelsWidth') : _prefs.setDouble('channelsWidth', w));
  }

  /// On a tablet (too narrow for the chat with the member list beside it), the member list slides over the chat
  /// instead. Opened with the members button each time; not kept, so the chat isn't covered next time.
  bool membersOver = false;

  void toggleMembersOver([bool? open]) {
    membersOver = open ?? !membersOver;
    _notifyRest();
  }

  /// The website's "Get the app" bar stays away once closed.
  bool downloadBarClosed = false;
  Timer? _poll;
  bool _pollGroups = false;
  bool _pollFriends = false;

  bool get signedIn => user != null && api.token != null;
  String get server => api.baseUrl;
  bool get canChangeServer => !kIsWeb;

  Future<void> setServer(String address) async {
    final clean = serverAddress(address);
    if (clean == null) throw ApiException(0, 'Enter a valid server address.');
    api.baseUrl = clean;
    Avatars.instance.clear();
    await _prefs.setString('server', clean);
    notifyListeners();
  }

  // The password is also what unlocks your end-to-end encryption key (it never leaves this device for that; see
  // e2ee.dart), so each way of signing in hands it on.
  Future<void> signIn(String login, String password, {String? factor}) =>
      _signedIn(api.signIn(login, password, factor: factor), password);

  /// True when an emailed code is needed to finish ([verifySignUp]).
  Future<bool> signUp(String email, String username, String password) async {
    final session = await api.signUp(email, username, password);
    if (session == null) return true;
    await _newAccount(() => _signedIn(Future.value(session), password));
    return false;
  }

  /// A new account sees the welcome tour and community guidelines when Destinova opens ([showTutorial]). Kept until
  /// it's finished, so closing the app half-way shows it again.
  bool get tutorialPending => _prefs.getBool('tutorialPending') ?? false;

  Future<void> tutorialDone() async {
    await _prefs.setBool('tutorialPending', false);
    _thankBetaTester();
  }

  Future<void> _newAccount(Future<void> Function() signingIn) async {
    await _prefs.setBool('tutorialPending', true);
    try {
      await signingIn();
    } catch (_) {
      if (!signedIn) await _prefs.setBool('tutorialPending', false);
      rethrow;
    }
  }

  /// Joins as a guest (test site): only a name. The password is made up here and not shown, so signing out loses
  /// the account.
  Future<void> joinAsGuest(String username) {
    final random = Random.secure();
    final password = base64Url.encode(List.generate(24, (_) => random.nextInt(256)));
    return _newAccount(() => _signedIn(api.joinAsGuest(username, password), password));
  }

  Future<void> verifySignUp(String email, String code, String password) =>
      _newAccount(() => _signedIn(api.verifySignUp(email, code), password));
  Future<void> resetPassword(String email, String code, String password, {String? factor}) =>
      _signedIn(api.resetPassword(email, code, password, factor: factor), password);

  /// Unlocks encrypted messages on this device with your password (when signed in from before encryption, or the key
  /// was made on another device). False when the password isn't right.
  Future<bool> unlockEncryption(String password) async {
    final ok = await api.e2ee.unlockWith(password);
    if (ok) {
      // Messages that couldn't be opened before can be now.
      ChatCache.clear();
      await loadDms().catchError((Object _) {});
      final dm = openDm;
      if (dm != null) {
        closeChannel(notify: false);
        openDmChat(dm);
      }
    }
    return ok;
  }

  Future<void> _signedIn(Future<(String, User)> request, String password) async {
    final (token, me) = await request;
    api.token = token;
    user = me;
    _savedStatus = me.status;
    if (api.deletionCancelled) {
      api.deletionCancelled = false;
      onNotice?.call('Welcome back', 'Your account won’t be deleted. Everything is as you left it.');
    }
    // A new sign-in supersedes any incomplete migration.
    for (final name in ['e2ee.key', 'token']) {
      if (_prefs.containsKey(name)) await _prefs.remove(name);
    }
    if (token != api.token) return;
    await DeviceSecrets.save('token', token);
    if (token != api.token) return;
    // Working out your key from the password takes about a second: your servers don't wait for it, only your DMs do.
    _openKeys(api.e2ee.start(password: password));
    var confirmed = false;
    (ProfileLook, Map<String, dynamic>)? look;
    try {
      (_, confirmed, look) = await api.meAndAdmin();
    } catch (_) {}
    if (api.token != token) return;
    unawaited(settingsSync.start(look));
    admin = confirmed;
    voice.setScreenAdmin(admin);
    starting = true;
    unawaited(loadShop());
    notifyListeners();
    final clearing = clearLeftoverVoice();
    if (!kIsWeb) voice.startCleared = clearing;
    unawaited(clearing);
    final dmsLoaded = loadDms().catchError((Object _) {});
    // Each list loads on its own: one that fails (a slow or dropped connection right after signing in) mustn't
    // leave the others empty, and the servers are tried again until they come.
    await Future.wait([
      refreshGroups(openFirst: true).catchError((Object error) => _retryGroups(token, error)),
      _loadOnce(loadBlocked),
      _loadOnce(loadFriends),
      _loadOnce(loadRecentEmojis),
      _loadOnce(loadMyEmojis),
    ]);
    if (token != api.token) return;
    starting = false;
    notifyListeners();
    _watchCalls();
    // Push notifications (iPhone): gives the server this phone's token. One tapped opens its chat once the chats are
    // here.
    unawaited(_syncPhoneNotifications(token, first: true));
    await dmsLoaded;
    if (token != api.token) return;
    _deliverNotification();
    unawaited(push.ready());
    _loadNameFonts();
  }

  /// The fonts people picked for their names, once your server and chats are here: a page that opens later has them, and
  /// isn't held up by its first one coming in halfway. The website only downloads the ones it shows.
  void _loadNameFonts() {
    if (!kIsWeb && !MemoryTrim.constrained) unawaited(loadNameFonts(nameFontsInUse));
  }

  Future<void> _syncPhoneNotifications(String session, {bool first = false}) async {
    if (!onPhone || kIsWeb) return;
    await alerts.checkPhonePermission(askOnce: first);
    if (session == api.token) await push.set(alerts.notificationsOn);
  }

  /// Your servers didn't load: tries again every few seconds until they do (or you sign out).
  void _retryGroups(String session, Object error) {
    if (session != api.token || _groupRetry != null) return;
    _groupRetry = _retryTimer(error);
    notifyListeners();
  }

  Future<void> _retryGroupsNow() async {
    final session = api.token;
    if (session == null) return;
    _groupRetry?.cancel();
    _groupRetry = null;
    notifyListeners();
    try {
      await refreshGroups(openFirst: true);
    } catch (error) {
      _retryGroups(session, error);
    }
  }

  Future<void> signOutEverywhere(String password) async {
    final session = api.token;
    await api.signOutEverywhere(password);
    if (api.token != session) return;
    live.stop();
    await _forget();
  }

  late final _pendingLogout = PendingLogout(_prefs);

  Future<void> signOut() async {
    final session = api.token;
    final server = api.baseUrl;
    // What keeps checking the server stops first, so nothing still asks with the old sign-in once it's ended.
    _stopPolls();
    live.stop();
    try {
      await api.signOut();
    } catch (_) {
      if (!kIsWeb && onPhone && session != null && session == api.token) {
        try {
          await _pendingLogout.remember(server, session);
        } catch (_) {
          signInNote = 'Could not finish signing out online. Use Sign out everywhere on another device.';
        }
      }
    }
    if (session != api.token) return;
    await _prefs.setBool('tutorialPending', false); // the next account to sign in here isn't new
    if (session != api.token) return;
    await _forget();
  }

  /// The app on a phone, not in front (in a call or on Android it keeps running): the DM list is checked every
  /// minute instead of every 8 s, and the other servers' unread dots not at all. A DM change, a ping or a call still
  /// arrives at once (the server wakes the calls watch for each), so notifications are as quick as before. Polls every
  /// few seconds kept the phone's radio from ever resting.
  static bool get _phoneAway => !kIsWeb && onPhone && !windowActive.value;

  /// Nobody can see the app: a phone's is in the background, or a computer's (or the website's tab) is minimised, in
  /// the tray or fully covered by other windows, like behind a game. The DM list is then checked every minute too, and
  /// a quiet wait only fetches the calls again (see [LiveWatch.away]). New messages, pings and calls still come at once.
  static bool get _unseen => _phoneAway || (!onPhone && !windowShown.value);

  // Group and friend lists share one clock. On current servers the live
  // subscription supplies changes while the phone is away.
  bool get _needFriends => _pollFriends && (api.lastFriends == null || (!_phoneAway && _friendsOnScreen > 0));

  void _syncListPoll() {
    if (!signedIn || ((!_pollGroups || _phoneAway) && !_needFriends)) {
      _poll?.cancel();
      _poll = null;
      return;
    }
    _poll ??= Timer.periodic(const Duration(seconds: 15), (_) {
      if (!signedIn) return;
      if (_pollGroups && !_phoneAway) unawaited(refreshGroups(poll: true).catchError((Object _) {}));
      if (_needFriends) unawaited(loadFriends(poll: true).catchError((Object _) {}));
    });
  }

  void _scheduleDms() {
    _dmPoll?.cancel();
    // (A computer keeps to 8 s with a server too old to announce every change.)
    final slow = _phoneAway || (_unseen && api.lastFriends != null && api.lastPings != null);
    _dmPoll = Timer(slow ? const Duration(minutes: 1) : const Duration(seconds: 8), () {
      _dmPoll = null;
      if (signedIn) unawaited(loadDms(poll: true).catchError((Object _) {}));
    });
  }

  final Connectivity? _connectivity;
  StreamSubscription<List<ConnectivityResult>>? _networks;
  List<ConnectivityResult>? _routes;

  bool _networkChanged(List<ConnectivityResult> routes) {
    final before = _routes;
    _routes = routes;
    if (before == null || listEquals(before, routes)) return false;
    api.networkChanged();
    return true;
  }

  // iOS can skip network events in the background. Recheck without delaying the foreground refresh.
  Future<void> _checkNetwork(Connectivity connectivity) async {
    final before = _routes;
    try {
      final routes = await connectivity.checkConnectivity();
      if (!_disposed && identical(before, _routes)) _networkChanged(routes);
    } catch (_) {
      // The app can still use the network without a connectivity report.
    }
  }

  void _backInFront() {
    if (!kIsWeb && onPhone && windowActive.value) unawaited(_pendingLogout.retry());
    if (windowActive.value && onPhone) {
      api.refreshConnection();
      if (_connectivity case final connectivity?) unawaited(_checkNetwork(connectivity));
    }
    if (windowActive.value && reconnecting) return retryConnection();
    if (!onPhone || !signedIn) return;
    _syncListPoll();
    if (_phoneAway) {
      _fetchingGroups.clear(); // one the phone sleeps through may never be answered: a tap later doesn't wait for it
      if (_dmPoll != null) _scheduleDms();
      return;
    }
    unawaited(_syncPhoneNotifications(api.token!));
    _refreshAfterResume();
  }

  // Runs for as long as a quiet wait can last after a computer's window went out of sight.
  Timer? _justHidden;

  /// A computer's window (or the website's tab) went out of sight, or can be seen again. That happens at every switch
  /// between full-size windows, so coming back only checks the DMs; the open server and chat are fetched again only if
  /// their regular check may have been skipped meanwhile.
  void _shownOrHidden() {
    if (onPhone) return; // see [_backInFront]
    final checking = _dmPoll != null;
    if (checking) _scheduleDms(); // at its new pace
    final briefly = _justHidden?.isActive ?? false;
    _justHidden?.cancel();
    _justHidden = null;
    if (!windowShown.value) {
      if (checking) _justHidden = Timer(const Duration(seconds: 25), () {});
      return;
    }
    // (Starting, or trying to: everything is on its way already.)
    if (!signedIn || starting || _sessionRetry != null) return;
    if (!briefly) live.reconnect();
    unawaited(loadDms(poll: true).catchError((Object _) {}));
  }

  void _refreshAfterResume() {
    // A previous wait can be stuck on the old network even when no chat is open.
    live.reconnect();
    if (_friendsOnScreen > 0) unawaited(loadFriends(poll: true).catchError((Object _) {}));
    unawaited(loadDms(poll: true).catchError((Object _) {}));
    if (_pollGroups) unawaited(refreshGroups(poll: true).catchError((Object _) {}));
  }

  final _unloaded = <Future<void> Function()>{};
  Timer? _loadAgain;

  /// Runs [load], for what's only fetched as you sign in or open the app (no poll asks for it again): who you blocked,
  /// your friends, your emojis, the shop. A dropped request would otherwise leave it out, a blocked person heard in
  /// calls again, until the app is next opened.
  Future<void> _loadOnce(Future<void> Function() load) async {
    final session = api.token;
    try {
      await load();
    } catch (error) {
      if (session == api.token) _loadLater(load, error);
    }
  }

  void _loadLater(Future<void> Function() load, Object error) {
    if (_disposed || !signedIn || error is! ApiException || !error.temporary) return;
    _unloaded.add(load);
    _loadAgain ??= Timer(const Duration(seconds: 15), () {
      _loadAgain = null;
      final again = _unloaded.toList();
      _unloaded.clear();
      for (final load in again) {
        unawaited(_loadOnce(load));
      }
    });
  }

  void _stopPolls() {
    _loadAgain?.cancel();
    _loadAgain = null;
    _unloaded.clear();
    _sessionRetry?.cancel();
    _sessionRetry = null;
    _groupRetry?.cancel();
    _groupRetry = null;
    _retrySeconds = 3;
    _poll?.cancel();
    _poll = null;
    _pollGroups = _pollFriends = false;
    _dmPoll?.cancel();
    _dmPoll = null;
    _justHidden?.cancel();
    _justHidden = null;
  }

  bool _disposed = false;

  /// Goes up each time this says something changed. The home screen is also built again for everything in a call: by
  /// this it knows which parts of it have nothing new to show.
  int rev = 0;

  @override
  void notifyListeners() {
    rev++;
    super.notifyListeners();
  }

  /// Says that only something changed that the server list, your DMs and your friends don't show, so they stay as
  /// they are ([rev]).
  void _notifyRest() => super.notifyListeners();

  @override
  void dispose() {
    _disposed = true;
    _supporterRefresh?.cancel();
    activityWatch.dispose();
    _storyExpiry?.cancel();
    _screenAdminRequest++;
    _stopPolls();
    windowActive.removeListener(_backInFront);
    _chatBehind?.cancel();
    windowShown.removeListener(_shownOrHidden);
    unawaited(_networks?.cancel());
    Features.keys.removeListener(_thankBetaTester);
    MemoryTrim.trimRequests.removeListener(_trimInactive);
    live.stop();
    comWatch.dispose();
    serverUpdate.dispose();
    super.dispose();
  }

  /// Closes the account (deleted for good after 7 days, unless you sign in again before then) and signs out.
  Future<void> deleteAccount(String password, {String? factor}) async {
    final (:deleteAt, :restoreEmail) = await api.deleteAccount(password, factor: factor);
    await _forget();
    final day = deleteAt == null ? null : '${deleteAt.day}/${deleteAt.month}/${deleteAt.year}';
    onNotice?.call(
      deleteAt == null ? 'Your account is deleted' : 'Your account is closed',
      [
        if (day != null) 'It will be deleted for good on $day. Sign in before then to bring it back as it was.',
        if (day == null && restoreEmail != null && restoreEmail.isNotEmpty)
          'Deleted it by mistake? Email $restoreEmail within 7 days and we can bring it back.',
      ].join(' '),
    );
  }

  /// Shows a short message with an OK button (set by DestinovaApp), e.g. after deleting the account.
  void Function(String title, String message)? onNotice;

  /// Sets your profile picture to [bytes] (a PNG or GIF, see preparePicture), or removes it when null.
  Future<void> setPicture(Uint8List? bytes, {String type = 'image/png'}) async {
    if (bytes == null) {
      await api.removeAvatar();
    } else {
      await api.setAvatar(bytes, type);
    }
    Avatars.instance.put(user!.username, bytes);
    notifyListeners();
  }

  /// Switches to a saved look ([ProfileSave]): its picture ([avatar], already fetched for its tile; null for none)
  /// and banner ([banner]) become yours again. Gives your profile as it is now.
  Future<ProfileLook> useProfileSave(String id, {Uint8List? avatar, Uint8List? banner}) async {
    final look = await api.useProfileSave(id);
    profileCards.myLook = look;
    Avatars.instance.put(user!.username, avatar);
    if (look.banner case final version? when banner != null) Banners.instance.put(user!.id, version, banner);
    notifyListeners();
    return look;
  }

  /// A new username for you (name, and the 4 numbers after the # if [tag] is given). Your picture moves with you
  /// (it's looked up by your username, which changes with it).
  Future<void> setName(String name, {String? tag}) async {
    final before = user;
    if (before == null) return;
    final now = await api.setName(name, tag: tag);
    // As it is by now: a status chosen meanwhile stays.
    final mine = user;
    if (mine == null || mine.id != before.id) return;
    if (now.username != before.username) {
      Avatars.instance.renamed(before.username, now.username);
    }
    user = User(
      now.id,
      now.username,
      email: now.email ?? mine.email,
      status: mine.status,
      displayName: now.displayName,
      customStatus: mine.customStatus,
    );
    _save();
    notifyListeners();
  }

  /// The name people see (empty: none, the name part of your username shows).
  Future<void> setDisplayName(String displayName) async {
    final before = user;
    if (before == null) return;
    final now = await api.setDisplayName(displayName);
    // As it is by now: a status chosen meanwhile stays.
    final mine = user;
    if (mine == null || mine.id != before.id) return;
    user = User(
      now.id,
      now.username,
      email: now.email ?? mine.email,
      status: mine.status,
      displayName: now.displayName,
      customStatus: mine.customStatus,
    );
    _save();
    notifyListeners();
  }

  /// The font your name shows in for everyone (an id from font_choices.dart's nameFonts), or null for the app's own.
  Future<void> setNameFont(String? font) async {
    await api.setNameFont(font); // (the answer names you, so nameFontOf picks it up)
    _save();
    notifyListeners();
  }

  // The status the server has, as far as known: what it took of yours since it was last asked who you are, else what it
  // said then (null: not yet). How many you chose are on their way, and whether it took your own words since.
  String? _savedStatus;
  int _savingStatus = 0;
  bool _savedWords = false;

  /// Your status: 'online', 'idle', 'dnd' (do not disturb) or 'offline' (you look offline to everyone else).
  Future<void> setStatus(String status) async {
    final before = user;
    if (before == null) return;
    _savingStatus++;
    user = before.withStatus(status);
    away = false; // the server takes choosing a status as being back
    notifyListeners();
    try {
      await api.setStatus(status);
      if (user?.id == before.id) _savedStatus = status;
    } catch (_) {
      // Only the status goes back, not a name changed meanwhile, and not over a status chosen (or an account signed in
      // to) since.
      final now = user;
      if (now?.id == before.id && now!.status == status) {
        user = now.withStatus(_savedStatus ?? before.status ?? 'online');
        notifyListeners();
      }
      rethrow;
    } finally {
      _savingStatus--;
    }
  }

  /// Whether the app has told the server you've stepped away (see idle.dart): others then see you as idle while your
  /// chosen status is online. Your chosen status doesn't change.
  bool away = false;
  DateTime? _awaySent;

  /// The status others see you with: idle while you're away with online chosen, else the one you chose.
  String get myStatus {
    final chosen = user?.status ?? 'online';
    return away && chosen == 'online' ? 'idle' : chosen;
  }

  /// Tells the server you've stepped away or are back. Being away is said again every few minutes, as the server
  /// forgets it if the app went quiet in between (a PC asleep).
  Future<void> setAway(bool value) async {
    if (!signedIn) return;
    final again = value && away && DateTime.now().difference(_awaySent ?? DateTime(0)) > const Duration(minutes: 5);
    if (value == away && !again) return;
    away = value;
    _awaySent = DateTime.now();
    notifyListeners();
    try {
      await api.setAway(value);
    } catch (_) {
      // Not heard: as before, so the next check (or the next touch of a key or the mouse) tries again.
      if (away == value) away = !value;
      _awaySent = null;
      notifyListeners();
    }
  }

  Future<void>? _customSent;

  /// Your custom status (no emoji and no text clears it), clearing itself after [clearAfter] if given.
  Future<void> setCustomStatus({String? emoji, String text = '', Duration? clearAfter}) async {
    if (user == null) return;
    // One after the other: two on their way at once can get there, or be answered, the other way round.
    final session = api.token, before = _customSent, sent = Completer<void>();
    _customSent = sent.future;
    try {
      await before;
      if (session != api.token) return;
      final now = await api.setCustomStatus(emoji: emoji, text: text, clearAfter: clearAfter);
      user = user?.withCustomStatus(now);
      _savedWords = true;
      _save();
      notifyListeners();
    } finally {
      sent.complete();
    }
  }

  /// Closes pages belonging to the previous account, even on an expired session.
  VoidCallback? onSessionEnded;
  Future<void>? _forgetting;

  Future<void> _forget() => _forgetting ??= _clearSession().whenComplete(() => _forgetting = null);

  Future<void> _clearSession() async {
    // Hanging up can take a while: if you've signed in again by then (as yourself or someone else), that sign-in
    // stays.
    final session = api.token;
    _stopPolls();
    unawaited(VoicePlayer.instance.stop().catchError((Object _) {}));
    VoicePlayer.instance.forgetDownloads();
    await voice.leave();
    if (api.token != session) return;
    settingsSync.stop();
    comWatch.stop();
    push.signedOut();
    profileCards.clear();
    ChatCache.clear();
    Pictures.instance.forget();
    iconPictures.clear();
    LinkCards.instance.clear();
    unawaited(clearChatPictures());
    unawaited(clearPlaybackVideos());
    unawaited(clearSendingVideos());
    unawaited(clearPlaybackVoice());
    _pendingNotification = null;
    _callsMark = '';
    starting = false;
    admin = false;
    api.owner = false;
    Features.clear();
    CardAccess.clear();
    BetaClaims.clear();
    _cardsSent = null;
    voice.setScreenAdmin(admin);
    shop = null;
    _updateSupporter(null);
    noWatermark = false;
    _stopPolls();
    dms = [];
    _updateStories([]);
    dmRequests = [];
    myEmojis = const MyEmojis();
    closeChannel(notify: false);
    voice.forgetSession();
    api.token = null;
    _unlocking = _dmsAfterUnlock = null; // the next account doesn't wait for this one's keys
    user = null;
    groups = [];
    group = null;
    _seen.clear();
    _groupsAnswer = _dmsAnswer = _friendsAnswer = null;
    api.lastFriends = null; // (the next account's friends can have changed just as often)
    _fetchingGroups.clear();
    _forgetTap();
    _openingTarget = null;
    _dmChannels = {};
    _dmReadTicket.clear();
    _channelsLeft.clear();
    _moved.clear();
    _lastMoveId = null;
    _readDms.clear();
    _readDmsUntil.clear();
    _opening = null;
    _watchedGroup = null;
    live.stop();
    incomingCalls = [];
    blocked = [];
    restricted = [];
    dmRestricted = [];
    voice.blocked = {};
    friends = Friends.empty();
    _statuses.clear();
    _statusTurn.clear();
    _customStatuses.clear();
    away = false;
    recentEmojis = defaultEmojis;
    // The next account brings its own favourites (and mustn't be given these).
    favoriteEmojis = [];
    unawaited(_prefs.remove('favoriteEmojis'));
    serverLayout = ServerLayout();
    unawaited(_prefs.remove('serverFolders'));
    _hiddenStreaks.clear();
    unawaited(_prefs.remove('hiddenStreaks'));
    pinnedDms = [];
    unawaited(_prefs.remove('pinnedDms'));
    showFriends = false;
    _lastDmId = null;
    alerts.clear();
    Avatars.instance.clear();
    final clearing = Future.wait<void>([
      DeviceSecrets.save('token', null),
      for (final key in [
        'token',
        'lastView',
        'lastGroup',
        'lastDm',
        'saved.me',
        'saved.admin',
        'saved.groups',
        'saved.sidebar',
        'saved.dmChannels',
        'saved.opensLast',
        'tutorialPending',
      ])
        _prefs.remove(key),
    ]);
    onSessionEnded?.call();
    notifyListeners();
    await clearing;
  }

  Future<void> closeDownloadBar() async {
    downloadBarClosed = true;
    notifyListeners();
    await _prefs.setBool('downloadBarClosed', true);
  }

  /// The Windows app's echo cancellation switch.
  Future<void> setWindowsEcho(bool on) async {
    final applying = voice.setWindowsEcho(on);
    notifyListeners();
    await _prefs.setBool('windowsEcho', on);
    await applying;
  }

  Future<void> setMicSounds(MicSounds sounds) async {
    voice.micSounds = sounds;
    notifyListeners();
    await _prefs.setString('micSounds', sounds.name);
  }

  // Restore the active profiles, leaving the sliders in Custom and the system devices alone.
  MicProcessing get recommendedMic {
    final own = voice.processing;
    return MicProcessing.recommended(echoCancellation: Desktop.available || !voice.headphones).copyWith(
      levelTarget: own.levelTarget,
      levelMax: own.levelMax,
      gate: own.gate,
      eqLow: own.eqLow,
      eqMid: own.eqMid,
      eqHigh: own.eqHigh,
      compThreshold: own.compThreshold,
      compRatio: own.compRatio,
    );
  }

  bool get usingRecommendedMic {
    final own = voice.processing;
    final recommended = recommendedMic;
    return voice.micSounds == MicSounds.automatic &&
        own.noiseStrength == recommended.noiseStrength &&
        own.noiseEngine == recommended.noiseEngine &&
        own.echoCancellation == recommended.echoCancellation &&
        own.autoGainProfile == recommended.autoGainProfile &&
        own.eqProfile == recommended.eqProfile &&
        own.compProfile == recommended.compProfile &&
        mapEquals(own.chain, recommended.chain);
  }

  Future<void> restoreMicSettings() async {
    if (voice.micSounds != MicSounds.automatic) unawaited(setMicSounds(MicSounds.automatic));
    if (Desktop.available) {
      voice.windowsEcho = true;
      unawaited(_prefs.setBool('windowsEcho', true));
    }
    await setMicProcessing(recommendedMic);
  }

  Future<void> setMicProcessing(MicProcessing next) async {
    // The switch moves at once; reopening the microphone with the new settings (in a call) can take a while, or hang.
    final before = voice.processing;
    final applying = voice.setProcessing(next);
    notifyListeners();
    // Windows writes the preferences file synchronously. A drag needs one
    // write per changed value. Schedule all changes before the first await so
    // a slow write from an earlier adjustment can't undo a later one.
    await Future.wait<void>([
      if (before.noiseStrength != next.noiseStrength) _prefs.setInt('noiseStrength', next.noiseStrength),
      if (before.noiseSuppression != next.noiseSuppression) _prefs.setBool('noiseSuppression', next.noiseSuppression),
      if (canChooseNoiseEngine && before.noiseEngine != next.noiseEngine) _prefs.setInt('noiseEngine', next.noiseEngine),
      if (before.autoGain != next.autoGain) _prefs.setBool('autoGain.v2', next.autoGain),
      if (before.inputVolume != next.inputVolume) _prefs.setDouble('micVolume', next.inputVolume),
      if (before.levelTarget != next.levelTarget) _prefs.setDouble('micLevelTarget', next.levelTarget),
      if (before.levelMax != next.levelMax) _prefs.setDouble('micLevelMax', next.levelMax),
      if (before.gate != next.gate) _prefs.setDouble('micGate', next.gate),
      if (before.eq != next.eq) _prefs.setBool('micEq', next.eq),
      if (before.eqLow != next.eqLow) _prefs.setDouble('micEqLow', next.eqLow),
      if (before.eqMid != next.eqMid) _prefs.setDouble('micEqMid', next.eqMid),
      if (before.eqHigh != next.eqHigh) _prefs.setDouble('micEqHigh', next.eqHigh),
      if (before.compressor != next.compressor) _prefs.setBool('micCompressor', next.compressor),
      if (before.compThreshold != next.compThreshold) _prefs.setDouble('micCompThreshold', next.compThreshold),
      if (before.compRatio != next.compRatio) _prefs.setDouble('micCompRatio', next.compRatio),
      if (before.autoGainProfile != next.autoGainProfile) _prefs.setString('micLevelProfile', next.autoGainProfile.name),
      if (before.eqProfile != next.eqProfile) _prefs.setString('micEqProfile', next.eqProfile.name),
      if (before.compProfile != next.compProfile) _prefs.setString('micCompProfile', next.compProfile.name),
      applying.timeout(const Duration(seconds: 10), onTimeout: () {}),
    ]);
  }

  /// The name of the picked microphone ([input]) or speakers/headphones, or null for the system's default.
  String? audioDeviceName({required bool input}) => _prefs.getString(input ? 'micDeviceName' : 'speakerDeviceName');

  /// Picks the microphone ([input]) or the speakers/headphones; null goes back to the system's default.
  Future<void> setAudioDevice({required bool input, MediaDevice? device}) async {
    await voice.setDevice(input: input, device: device);
    final (id, name) = input ? ('micDevice', 'micDeviceName') : ('speakerDevice', 'speakerDeviceName');
    if (device == null) {
      await _prefs.remove(id);
      await _prefs.remove(name);
    } else {
      await _prefs.setString(id, device.deviceId);
      await _prefs.setString(name, device.label.isEmpty ? 'Unnamed device' : device.label);
    }
    notifyListeners();
  }

  /// The name of the picked camera, or null for the system's default.
  String? get cameraDeviceName => _prefs.getString('cameraDeviceName');

  /// Picks the camera for calls; null goes back to the system's default.
  Future<void> setCameraDevice(MediaDevice? device) async {
    await voice.setCameraDevice(device);
    if (device == null) {
      await _prefs.remove('cameraDevice');
      await _prefs.remove('cameraDeviceName');
    } else {
      await _prefs.setString('cameraDevice', device.deviceId);
      await _prefs.setString('cameraDeviceName', device.label.isEmpty ? 'Unnamed camera' : device.label);
    }
    notifyListeners();
  }

  Future<void> setAskBeforeJoining(bool on) async {
    askBeforeJoining = on;
    await _prefs.setBool('askBeforeJoining', on);
    notifyListeners();
  }

  /// Turns one of the iPhone sound fixes on or off (audio_mode.dart). The ones on the mic's sound apply at once.
  Future<void> setIphoneFix(String id, bool on) async {
    iphoneFixesOn = {...iphoneFixesOn.where((f) => f != id), if (on) id};
    await _prefs.setStringList('iphoneFixes', iphoneFixesOn.toList()..sort());
    voice.iphoneFixesChanged();
    await sendIphoneFixes();
    notifyListeners();
  }

  late final activityWatch = ActivityWatch(this);

  /// Windows app: whether others see what you're playing (activity.dart).
  bool shareActivity = true;

  Future<void> setShareActivity(bool on) async {
    shareActivity = on;
    notifyListeners();
    await _prefs.setBool('shareActivity', on);
  }

  /// Windows app: apps you added to show when they're running, with your own text (activity.dart).
  List<ActivityApp> activityApps = [];

  Future<void> setActivityApps(List<ActivityApp> apps) async {
    activityApps = apps;
    notifyListeners();
    await _prefs.setString('activityApps', ActivityApp.listToJson(apps));
  }

  /// What you're doing now, as activity.dart found it (null: nothing, or not shared).
  Activity? myActivity;

  void setMyActivity(Activity? activity) {
    if (activity?.name == myActivity?.name &&
        activity?.kind == myActivity?.kind &&
        activity?.since == myActivity?.since &&
        activity?.iconId == myActivity?.iconId &&
        activity?.icon == myActivity?.icon) {
      return;
    }
    myActivity = activity;
    notifyListeners();
  }

  /// Whether others see "Streaming now" on your profile card while you share your screen (activity.dart).
  bool shareStreaming = true;

  Future<void> setShareStreaming(bool on) async {
    shareStreaming = on;
    notifyListeners();
    await _prefs.setBool('shareStreaming', on);
  }

  /// You sharing your screen right now, as others see it (null: you aren't, or it's not shown).
  Streaming? myStreaming;

  void setMyStreaming(Streaming? streaming) {
    if (streaming?.roomId == myStreaming?.roomId &&
        streaming?.callId == myStreaming?.callId &&
        (streaming == null) == (myStreaming == null)) {
      return;
    }
    myStreaming = streaming;
    notifyListeners();
  }

  /// Whether you're already in the call [live] is in.
  bool inCallOfStream(Streaming live) {
    final id = live.callId ?? live.roomId;
    return id != null &&
        voice.roomId == id &&
        voice.dmCall == (live.callId != null) &&
        (voice.connected || voice.connecting);
  }

  /// Goes to where [userId] shares their screen ([live], from their profile card: a server's voice room or a DM's
  /// call), joins that call if you aren't in it, and watches their screen once it's there.
  Future<void> watchStream(String userId, Streaming live) async {
    if (live.callId case final id?) {
      var dm = dms.where((d) => d.id == id).firstOrNull;
      if (dm == null) {
        await loadDms().catchError((Object _) {});
        dm = dms.where((d) => d.id == id).firstOrNull;
      }
      if (dm == null) return;
      openDmChat(dm);
      if (!inCallOf(dm)) {
        // Only a call that's still going: joining one that ended would start it again and ring everyone.
        if (dm.inCall.isEmpty) throw ApiException(409, 'That call has ended.');
        await callDm(dm);
      }
    } else {
      final serverId = live.serverId;
      if (serverId == null || live.roomId == null) return;
      if (group?.id != serverId || showFriends) await openGroup(serverId);
      final room = group?.id == serverId ? group!.rooms.where((r) => r.id == live.roomId).firstOrNull : null;
      if (room == null) return;
      if (inCallOfStream(live)) {
        closeChannel(); // the room's call view shows where a channel would
      } else {
        await joinVoice(room);
      }
    }
    if (voice.error == null) voice.watchSoon(userId);
  }

  Future<void> setGameAudio(bool on) async {
    gameAudio = on;
    await _prefs.setBool('gameAudio', on);
    notifyListeners();
  }

  int _groupsAsked = 0;
  int _groupsShown = 0;
  // The last answers to the regular checks, with the sign-in they were for (see refreshGroups).
  (String?, String)? _groupsAnswer, _dmsAnswer, _friendsAnswer;

  Future<void> refreshGroups({bool openFirst = false, bool poll = false}) =>
      _refreshGroups(openFirst: openFirst, poll: poll);

  /// [quiet]: only drawn when something about a server differs from what's shown.
  Future<void> _refreshGroups({
    bool openFirst = false,
    bool poll = false,
    bool quiet = false,
    _EarlyAnswers? early,
  }) async {
    // Asked again since (you made or joined a server while the app was starting): the early answer lacks that.
    if (early != null && early.asked != _groupsAsked) early = null;
    // Two checks can overlap (the regular one and one woken by a ping): an older answer that comes back last is
    // dropped, so it can't undo a newer one's mentions and throw the ping sounds off.
    final ticket = ++_groupsAsked;
    final session = api.token;
    final (loaded, raw) = await _orAsk(early?.groups, api.groups);
    if (ticket < _groupsShown || api.token != session) return; // or it's for an account since signed out
    _groupsShown = ticket;
    if (_groupRetry != null) {
      _groupRetry?.cancel();
      _groupRetry = null;
      _retrySeconds = 3;
      poll = quiet = false;
    }
    final answer = (session, raw);
    final same = answer == _groupsAnswer;
    _groupsAnswer = answer;
    // The regular check, finding nothing new, leaves the app as it is: redrawing all of it every few seconds for
    // nothing made phones stutter.
    if (poll && same) {
      alerts.groupsLoaded(loaded);
      return;
    }
    // The open server's channels show their own counts: when its count or dot changed (someone pinged you in another
    // of its channels), they're loaded now instead of at the open server's next 25-second check.
    final openId = group?.id;
    final before = groups.where((g) => g.id == openId).firstOrNull;
    final after = loaded.where((g) => g.id == openId).firstOrNull;
    final openChanged = before != null && after != null && (before.mentions != after.mentions || before.unread != after.unread);
    quiet = quiet && loaded.length == groups.length && loaded.indexed.every((s) => s.$2.sameAs(groups[s.$1]));
    groups = loaded;
    _pollGroups = true;
    _syncListPoll();
    _save();
    alerts.groupsLoaded(groups);
    if (openChanged) unawaited(reloadGroup(quiet: true).catchError((Object _) {}));
    final joined = {for (final g in groups) g.id};
    _seen.removeWhere((id, _) => !joined.contains(id));
    final last = _prefs.getString('lastGroup');
    if (group != null && !joined.contains(group!.id)) {
      _unwatchGroup();
      group = null;
      if (chat?.isServer ?? false) closeChannel(notify: false);
      quiet = false;
    }
    if (!quiet) notifyListeners();
    while (openFirst && api.token == session && !showFriends && group == null && chat == null && groups.isNotEmpty) {
      if (_openingTarget case final target?) {
        // A tapped notification's server. Only if that can't be opened (any more) is it your last one after all.
        await target;
        if (!identical(target, _openingTarget)) continue;
      } else if (_opening == null) {
        await _openGroup(groups.firstWhere((g) => g.id == last, orElse: () => groups.first).id, early: early);
        if (_openingTarget != null) continue; // tapped meanwhile
      }
      break;
    }
    // Start speculative work after the selected server and its channel.
    if (api.token == session) unawaited(_prefetchGroups());
  }

  /// After a restart or page refresh: opens what you had open, a DM or group chat (on a phone, Home with your DMs),
  /// Home, or else your last server.
  Future<void> _restoreView(Future<void> dmsLoaded, _EarlyAnswers? early) async {
    final session = api.token;
    final last = _prefs.getString('lastView');
    if (last == null || last == 'server') return _refreshGroups(openFirst: true, early: early);
    showFriends = true;
    notifyListeners();
    await _refreshGroups(early: early);
    if (!last.startsWith('dm:') || (_layoutKnown && !wideLayout)) return;
    // Startup already requested the latest DM list while loading the servers.
    await dmsLoaded;
    if (session != api.token) return;
    // Keep the retry for a failed initial request or a newly added chat.
    if (dms.every((d) => d.id != last.substring(3))) await loadDms().catchError((Object _) {});
    await _openingTarget; // a tapped notification's server
    if (session == api.token && wideLayout && showFriends) _openLastChat();
  }

  /// On a PC or tablet: the channel you had open last in the server on screen (or its first one; COM always opens on
  /// Play), or the DM Home was left on. Unless you've opened something else meanwhile.
  void _openLastChat() {
    if (!signedIn || chat != null) return;
    if (showFriends) {
      final last = _prefs.getString('lastView');
      final dm = dms.where((d) => 'dm:${d.id}' == last).firstOrNull;
      if (dm != null) openDmChat(dm);
    } else if (group case final g? when g.channels.isNotEmpty) {
      final last = _prefs.getString('lastChannel.${g.id}');
      openChannel(
        g.channels.where((c) => c.kind == 'com').firstOrNull ??
            g.channels.firstWhere((c) => c.id == last && !c.isComChat, orElse: () => g.channels.first),
      );
    }
  }

  /// Groups already loaded, so switching back to one shows it at once while a fresh copy loads.
  final Map<String, Group> _seen = {};
  static int get _groupLimit => MemoryTrim.constrained ? 3 : (onPhone ? 8 : 24);

  // Fetch one full directory at a time. Stop starting new background
  // requests after a large server, even if the group count is still low.
  static const _memberTarget = 3000;
  bool get _prefetchFull => _seen.length >= _groupLimit ||
      _seen.values.fold<int>(0, (total, g) => total + g.members.length) >= _memberTarget;

  void _trimInactive() {
    api.trimPolls();
    _seen.removeWhere((id, _) => id != group?.id && id != voice.groupId);
    profileCards.invalidate();
  }

  // Full server details can include thousands of members. Keep the current
  // server and voice room's group warm while cycling through recent servers.
  void _rememberGroup(Group fresh) {
    _keepRead(fresh);
    _seen.remove(fresh.id);
    _seen[fresh.id] = fresh;
    while (_seen.length > _groupLimit) {
      final oldest = _seen.keys.firstWhere((id) => id != group?.id && id != voice.groupId);
      _seen.remove(oldest);
    }
    // Keep whole servers, newest first. The last one may cross the target.
    // Never truncate a directory or discard the current server or call.
    var members = 0;
    for (final g in _seen.values.toList(growable: false).reversed) {
      if (members >= _memberTarget && g.id != group?.id && g.id != voice.groupId) {
        _seen.remove(g.id);
      } else {
        members += g.members.length;
      }
    }
  }

  /// A server of yours, as last loaded (fetched if it hasn't been yet).
  Future<Group> groupFor(String id) async {
    if (group?.id == id) return group!;
    return _seen[id] ?? (await _fetchGroup(id)).$1;
  }

  // Opening a server, background prefetch and the forward dialog can all
  // request the same details. Share the request, never across sessions.
  final _fetchingGroups = <(String?, String), Future<(Group, String, String)>>{};

  Future<(Group, String, String)> _fetchGroup(String id) {
    final key = (api.token, id);
    return _fetchingGroups.putIfAbsent(key, () => api.groupWhenChanged(id, '').then((result) {
      result.$1.cameAs(result.$3);
      if (api.token == key.$1 && !_seen.containsKey(id) && groups.any((g) => g.id == id)) {
        _rememberGroup(result.$1);
      }
      return result;
    }).whenComplete(() {
      _fetchingGroups.remove(key);
    }));
  }

  String? _opening;
  bool _prefetching = false;

  // Preserve only sidebar geometry. Never treat a previous session's channel
  // names or permissions as authoritative while restoring access.
  (int, int)? get savedSidebar {
    if (!starting || showFriends) return null;
    final id = _prefs.getString('lastGroup');
    final saved = _prefs.getStringList('saved.sidebar');
    if (saved == null || saved.length != 3 || saved.first != id || !groups.any((g) => g.id == id)) return null;
    final channels = int.tryParse(saved[1]);
    final rooms = int.tryParse(saved[2]);
    if (channels == null || rooms == null) return null;
    return (channels.clamp(0, 12), rooms.clamp(0, 6));
  }

  /// Opens a group and keeps who's-in-voice fresh every few seconds while it's open.
  Future<void> openGroup(String id) => _openGroup(id);

  Future<void> _openGroup(String id, {_EarlyAnswers? early}) async {
    final session = api.token;
    _opening = id;
    try {
      // (Before the copy in [_seen], which the same answer has put there: that has no mark to wait on from, so the
      // server would be fetched and drawn again.)
      final asked = _takeTapServer(id) ?? (early?.openId == id ? early?.open : null);
      final cached = asked == null ? _seen[id] : null;
      if (cached != null) {
        await _show(cached);
        return;
      }
      final (fresh, mark, _) = await _orAsk(asked, () => _fetchGroup(id));
      if (_opening != id || session != api.token) return;
      await _show(fresh, mark: mark);
    } finally {
      if (_opening == id && session == api.token) _opening = null;
    }
  }

  Future<void> _show(Group g, {String? mark, bool restoreChannel = true}) async {
    // (Asked for as a notification was tapped: what's here can be from after that.)
    if (_seen[g.id] case final seen? when g.isBefore(seen)) (g, mark) = (seen, seen.mark);
    // A DM, or another server's channel, closes when a server opens.
    if (group?.id != g.id || !(chat?.isServer ?? true)) closeChannel(notify: false);
    final left = group;
    group = g;
    _groupShown = api.serversAsked;
    _rememberGroup(g);
    if (left != null && left.id != g.id) _leftGroup(left);
    showFriends = false;
    if (restoreChannel && wideLayout && chat == null && g.channels.isNotEmpty) {
      _openLastChat();
    } else {
      notifyListeners();
    }
    // Prefer occupied rooms. A limited room needs a fresh pass when joining.
    if (!_phoneAway && !MemoryTrim.constrained) {
      final joinable = g.rooms.where((r) => r.userLimit == 0 && r.canJoin);
      final likely = [
        for (final room in joinable) if (room.inVoice.isNotEmpty) room.id,
        for (final room in joinable) if (room.inVoice.isEmpty) room.id,
      ];
      unawaited(voice.warmUp(api, likely.take(onPhone ? 2 : 4)));
    }
    _pollGroups = true;
    _syncListPoll();
    _watchGroup(g.id, mark: mark);
    // Launch both writes before yielding. A later selection must own the poll
    // and the saved view, even if a platform write takes several frames.
    final sidebar = [g.id, min(g.channels.length, 12).toString(), min(g.rooms.length, 6).toString()];
    // Whether it opens on the channel you had open last (see [_openLastChat]): one with COM opens on Play.
    final opensLast = g.channels.any((c) => c.isCom || c.isComChat) ? '' : g.id;
    await Future.wait([
      if (_prefs.getString('lastGroup') != g.id) _prefs.setString('lastGroup', g.id),
      _keepView('server'),
      if (!listEquals(_prefs.getStringList('saved.sidebar'), sidebar)) _prefs.setStringList('saved.sidebar', sidebar),
      if ((wideLayout || Desktop.available) && _prefs.getString('saved.opensLast') != opensLast)
        _prefs.setString('saved.opensLast', opensLast),
    ]);
  }

  /// One waiting request for everything open (see live.dart).
  late final live = LiveWatch(api);

  /// "Updating Destinova…" while the server restarts for an update (see server_update.dart).
  late final serverUpdate = ServerUpdateNotice(api.ping);
  String? _watchedGroup;

  /// Keeps the open group up to date as things happen: the server answers as soon as someone joins or leaves voice
  /// (or rooms and members change), and otherwise every 25 seconds, which also catches calls that ended by a crash.
  void _watchGroup(String id, {String? mark}) {
    _unwatchGroup();
    final session = api.token;
    _watchedGroup = id;
    live.followFrom('group:$id', mark, () async {
      if (group?.id != id || !signedIn) return null;
      try {
        // (Without that, a tapped notification can be asking for it already: the same answer does. Should it have
        // changed since, the wait from its mark ends at once.)
        final announced = live.announced;
        Future<(Group, String, String)> ask() => announced ? api.groupUpdate(id) : _fetchGroup(id);
        bool open() => group?.id == id && session == api.token;
        var (fresh, mark, raw) = await ask();
        if (!open()) return null;
        // Not while a dialog, a sheet or Settings is on its way in or out: the channels under it can be built again all
        // at once. (Under the phone layout's own pages they wait by themselves.)
        if (!group!.isStill(raw) && Calm.moving && !phonePages.moving) {
          final shown = group!, changes = shown.changes;
          await Calm.still();
          // Something in it was changed here meanwhile, which this answer may not have yet.
          if (open() && (!identical(group, shown) || shown.changes != changes)) (fresh, mark, raw) = await ask();
          if (!open()) return null;
        }
        _groupCame(fresh, raw);
        unawaited(_checkGroup(id));
        // (What's shown can be a later answer than this one: then it's followed from there. When that is what a change
        // of yours gave, it doesn't say from where, and this one can have what others changed after that: it's asked for
        // again at once.)
        final now = group;
        return now?.mark ?? (now != null && fresh.isBefore(now) ? '' : mark);
      } on ApiException catch (e) {
        if (e.status == 404 && session == api.token) await _groupGone(id);
        return null;
      }
    });
  }

  // The server that's being checked now.
  String? _checking;

  /// A change in a big server comes on its own (see [Api.groupUpdate]). When it has done so for a while, all of the
  /// server is asked for too, for what nobody is told about: after the change is shown, which neither waits for this
  /// nor fails with it.
  Future<void> _checkGroup(String id) async {
    if (_checking == id || !api.wholeDue(id)) return;
    final session = api.token;
    _checking = id;
    try {
      final (fresh, _, raw) = await api.groupWhenChanged(id, '');
      if (session == api.token && group?.id == id) _groupCame(fresh, raw);
    } on ApiException catch (e) {
      if (e.status == 404 && session == api.token) await _groupGone(id);
    } catch (_) {
    } finally {
      if (_checking == id) _checking = null;
    }
  }

  Future<void> _groupGone(String id) async {
    _seen.remove(id);
    if (group?.id != id) return;
    _unwatchGroup();
    group = null;
    if (chat?.isServer ?? false) closeChannel(notify: false);
    groups = groups.where((g) => g.id != id).toList();
    notifyListeners();
    await refreshGroups(openFirst: !showFriends).catchError((Object _) {});
  }

  void _unwatchGroup() {
    final id = _watchedGroup;
    _watchedGroup = null;
    if (id != null) live.unfollow('group:$id');
  }

  /// Loads the groups not opened yet in the background, one at a time, so the first switch to them is quick too.
  Future<void> _prefetchGroups() async {
    if (_prefetching || _disposed || _phoneAway || MemoryTrim.constrained || _prefetchFull) return;
    final session = api.token;
    _prefetching = true;
    try {
      final last = _prefs.getString('lastGroup');
      final order = [
        for (final g in groups) if (g.id == last) g,
        for (final g in groups) if (g.id != last && g.mentions > 0) g,
        for (final g in groups) if (g.id != last && g.mentions == 0) g,
      ];
      for (final g in order) {
        if (_disposed || !signedIn || session != api.token || _phoneAway || MemoryTrim.constrained || _prefetchFull) break;
        if (_seen.containsKey(g.id)) continue;
        try {
          await _fetchGroup(g.id);
        } catch (_) {}
      }
    } finally {
      _prefetching = false;
    }
  }

  void closeGroup() {
    _opening = null;
    _unwatchGroup();
    final left = group;
    group = null;
    closeChannel(notify: false);
    if (left != null) _leftGroup(left);
    notifyListeners();
  }

  /// A server you've just switched away from: its dot in the server list (which only shows once it's no longer open)
  /// goes at once if none of its channels has anything unread left, rather than showing what the last check said
  /// until the next one; a fresh check follows to be sure.
  void _leftGroup(Group left) {
    final i = groups.indexWhere((s) => s.id == left.id);
    if (i >= 0 && groups[i].unread && left.channels.every((c) => c.unread == 0)) {
      final old = groups[i];
      groups = [...groups]..[i] = GroupSummary(old.id, old.name, old.isOwner, voice: old.voice, icon: old.icon);
    }
    // After the read the channel just sent (a moment's head start), the server's own answer.
    final telling = [for (final c in left.channels) ?_channelsLeft[c.id]?.telling];
    unawaited(() async {
      await Future.wait([Future<void>.delayed(const Duration(seconds: 1)), ...telling]);
      if (signedIn) await _refreshGroups(quiet: true).catchError((Object _) {});
    }());
  }

  /// The text channel last opened in the server on screen (a phone's list shows it as the one you're in).
  String? get lastChannelId => group == null ? null : _prefs.getString('lastChannel.${group!.id}');

  /// Opens one of the server's text channels.
  void openChannel(TextChannel channel) {
    _opening = null;
    if (lastChannelId != channel.id && (group?.channels.any((c) => c.id == channel.id) ?? false)) {
      unawaited(_prefs.setString('lastChannel.${group!.id}', channel.id));
    }
    if (chat?.channelId == channel.id) return;
    _leaveChat();
    chat = ChannelChat(
      api,
      channel.id,
      channelName: channel.name,
      myId: user!.id,
      myName: user!.username,
      live: live,
    );
    showFriends = false;
    notifyListeners();
  }

  int _dmsAsked = 0;
  int _dmsShown = 0;
  // Until the server receives our read receipt, a poll may still include the messages we just read. From when the DM is
  // opened (with its newest message then, and how many it counted) until after it's left ([_allRead]).
  final _readDms = <String, (int?, int)>{};
  static const _allRead = 0x7fffffff;
  // The last list that can be from before that, once the server has heard it.
  final _readDmsUntil = <String, int>{};

  DmChat _applyDmRead(DmChat dm) {
    final read = _readDms[dm.id];
    if (read == null) return dm;
    if (dm.unread > 0 && dm.lastAt == read.$1 && dm.unread <= read.$2) {
      if (read.$2 != _allRead) _readDms[dm.id] = (dm.lastAt, dm.unread); // what it counts now, should it show again
      return dm.read();
    }
    _readDms.remove(dm.id);
    return dm;
  }

  bool _samePreviews(List<DmChat> chats, List<DmChat> previous) {
    if (identical(chats, previous)) return true;
    if (chats.length != previous.length) return false;
    for (var i = 0; i < chats.length; i++) {
      if (chats[i].id != previous[i].id || chats[i].lastText != previous[i].lastText) return false;
    }
    return true;
  }

  /// A DM or group chat you just left after reading it, with the last DM list asked for by then: a list asked for
  /// earlier (still on its way) may still count what you read there, so that count isn't shown.
  final Map<String, int> _dmReadTicket = {};

  Timer? _chatBehind;
  (String, int)? _caughtUp;

  /// The list has a newer message than the open chat: usually the chat is just getting it too. When it still isn't there
  /// a moment later, its wait on the server is stuck (a dead connection can look alive for 40 seconds): it's asked again.
  void _catchUpChat(List<DmChat> loaded) {
    final open = chat;
    final at = open == null || open.isServer ? null : loaded.where((d) => d.channelId == open.channelId).firstOrNull?.lastAt;
    bool behind() => (open!.newestAt?.millisecondsSinceEpoch ?? at!) < at!;
    // Once per message: one the chat never shows mustn't have it asked for again and again.
    if (at == null || !behind() || _caughtUp == (open!.channelId, at)) return;
    _caughtUp = (open.channelId, at);
    _chatBehind?.cancel();
    _chatBehind = Timer(const Duration(milliseconds: 1500), () {
      if (identical(chat, open) && open.active && behind()) live.retry('channel:${open.channelId}');
    });
  }

  /// Loads your DMs and group chats, and keeps them (and their unread counts) fresh every 8 seconds.
  Future<void> loadDms({bool poll = false}) async {
    // Not once signed out: a load that comes late (hanging up while signing out) mustn't start the poll again.
    if (!signedIn) return;
    // A real-time update resets the deadline instead of waking again a
    // moment later. Background phones have only one timer per idle minute.
    _scheduleDms();
    if (_unlocking case final unlocking?) {
      // Before your keys are open every message would show as unreadable. Whoever asks meanwhile (a tapped
      // notification, a call, opening Home) gets the one load that follows.
      final session = api.token;
      return _dmsAfterUnlock ??= unlocking.then((_) async {
        if (session != api.token) return;
        _dmsAfterUnlock = null;
        await loadDms();
      });
    }
    // Loads overlap (the poll, a call or message waking the app, opening Home): an older answer that comes back last
    // is dropped, so it can't put back older unread counts (and play a new message's sound a second time).
    final ticket = ++_dmsAsked, turn = ++_peopleAsked;
    final session = api.token;
    final early = _earlyDms;
    _earlyDms = null;
    final (loaded, requests, raw, restrictedDms, loadedStories) =
        await _orAsk(early != null && early.fits(session, '') ? early.answer : null, api.dms);
    // A check nobody waits for, with a list to see already: not in the middle of a page's slide.
    if (poll && dms.isNotEmpty && _pendingNotification == null && Calm.moving) {
      (Object, Object, Object, Object, Object?) now() => (dms, dmRequests, dmRestricted, stories, _pendingNotification);
      final before = now();
      await Calm.still();
      // One was read, left, begun or answered here meanwhile, a story taken down, or a notification tapped (maybe for a
      // new one): this answer may not have that yet.
      if (api.token == session && ticket >= _dmsShown && now() != before) return loadDms(poll: true);
    }
    if (ticket < _dmsShown || api.token != session) return;
    _dmsShown = ticket;
    _catchUpChat(loaded);
    final answer = (session, raw);
    final same = answer == _dmsAnswer;
    _dmsAnswer = answer;
    // The encrypted response can be unchanged even though a key arrived and opened a preview.
    if (poll && same && _readDmsUntil.isEmpty && _samePreviews(loaded, dms) && _samePreviews(requests, dmRequests) && _samePreviews(restrictedDms, dmRestricted)) {
      alerts.dmsLoaded(dms);
      _deliverNotification(freshDms: true);
      // (The friends list can have shown someone's status from before this in the meantime.)
      if (_noteStatuses([for (final d in dms) ...d.members], turn)) notifyListeners();
      return;
    }
    _readDmsUntil.removeWhere((id, asked) {
      if (asked >= ticket) return false;
      _readDms.remove(id);
      return true;
    });
    if (_readDms.isNotEmpty) {
      final shown = loaded.map((d) => d.id).toSet();
      _readDms.removeWhere((id, _) => !shown.contains(id));
    }
    _dmReadTicket.removeWhere((_, asked) => asked < ticket);
    // (A new list: api.dms keeps the one it gave for the next same answer.)
    dms = _dmReadTicket.isEmpty && _readDms.isEmpty
        ? loaded
        : [for (final d in loaded) d.unread > 0 && _dmReadTicket.containsKey(d.channelId) ? d.read() : _applyDmRead(d)];
    // A DM you just left shows as read, which isn't what this says: the next answer is applied, even if it's the same.
    if (loaded.any((d) => d.unread > 0 && _dmReadTicket.containsKey(d.channelId))) _dmsAnswer = (session, '');
    _keepDmChannels();
    dmRequests = requests;
    dmRestricted = restrictedDms;
    _updateStories(loadedStories);
    alerts.dmsLoaded(dms);
    _deliverNotification(freshDms: true);
    _noteStatuses([for (final d in dms) ...d.members], turn);
    final open = chat;
    if (open != null && !open.isServer) {
      final dm = dmWith(open.channelId);
      if (dm == null) {
        closeChannel(notify: false); // removed from the group chat
      } else {
        open.channelName = dm.title;
      }
    }
    notifyListeners();
  }

  /// Your DMs' first list hasn't come yet: not the moment to say you have none.
  bool get dmsComing => signedIn && _dmsAnswer?.$1 != api.token;

  // ---------- Calls in DMs and group chats ----------

  /// Calls ringing for you right now ("… is calling"). The ringtone plays while there's one (see alerts.dart).
  List<IncomingCall> get incomingCalls => _incomingCalls;
  List<IncomingCall> _incomingCalls = [];
  set incomingCalls(List<IncomingCall> calls) {
    _incomingCalls = calls;
    alerts.calling(calls.isNotEmpty);
    unawaited(alerts.callsRinging(calls)); // outside the app: a notification with Answer and Decline
  }
  String _callsMark = '';

  /// Follows calls to you: the server answers the moment someone calls, answers or hangs up.
  void _watchCalls() {
    final session = api.token;
    _callsMark = '';
    live.follow('calls', () async {
      if (!signedIn || session != api.token) return null;
      final pingsBefore = api.lastPings;
      final callsBefore = api.lastCalls;
      final friendsBefore = api.lastFriends, friendsCame = _friendsAnswer != null;
      final (calls, next) = await api.incomingCalls('');
      if (!signedIn || api.token != session) return null;
      unawaited(comWatch.refresh().catchError((Object _) {})); // a match may have been found
      if (friendsBefore != api.lastFriends) _syncListPoll();
      final changed = _callsMark.isNotEmpty && next != _callsMark;
      // Someone pinged you in a server: the mentions are fetched now (with their sound), not at the next check. (As a
      // poll: this says so too when the server has restarted, or after a while, and then nothing has changed. The
      // servers that were let go while the phone was away are fetched ahead again either way.)
      if (pingsBefore != null && api.lastPings != pingsBefore) {
        unawaited(refreshGroups(poll: true).then((_) => _prefetchGroups()).catchError((Object _) {}));
      }
      _followMove(api.lastMove);
      settingsSync.seen(api.lastSettings);
      // (The first answer doesn't say whether they did since the list came: it can have come long before this was asked,
      // as you signed in or with this lost at first.)
      final friendsChanged = api.lastFriends != friendsBefore && (friendsBefore != null || friendsCame);
      if (friendsChanged) {
        // (It's said once: a dropped request would leave a new friend request out until something else changes.)
        unawaited(loadFriends(poll: true).catchError((Object error) {
          if (session == api.token) _loadLater(loadFriends, error);
        }));
      }
      // While you're in a call, a call to that same conversation isn't shown as ringing.
      final ringing = calls.where((c) => !(voice.dmCall && voice.roomId == c.chatId)).toList();
      // Mostly nothing new (checked every 25 seconds): then nothing is redrawn.
      if (api.lastCalls != callsBefore || ringing.length != incomingCalls.length) {
        incomingCalls = ringing;
        notifyListeners();
      }
      _callsMark = next;
      if (_pendingNotification?.answer != null) _deliverNotification();
      if (changed) {
        // Someone's status may have changed too: the friends list catches up with the DMs at once. (As a poll: an
        // answer the same as before, a change that wasn't about your DMs, redraws nothing.)
        unawaited(loadDms(poll: true).catchError((Object _) {}));
        // A friend's status too: while the friends list shows (or with a server too old to say when your friends
        // change), it catches up at once.
        if (!friendsChanged && (api.lastFriends == null || (!_phoneAway && _friendsOnScreen > 0))) {
          unawaited(loadFriends(poll: true).catchError((Object _) {}));
        }
      }
      return next;
    });
  }

  /// The last move seen (each is followed once).
  String? _lastMoveId;

  /// A moderator moved you to another voice room: if you're still in the room they moved you from, this leaves it and
  /// joins the new one. The text channel you have open stays open.
  void _followMove(VoiceMove? move) {
    if (move == null || move.id == _lastMoveId) return;
    _lastMoveId = move.id;
    // In any of that server's rooms but the new one: moved again before the first move was through, `from` is where
    // the server last sent you, which may not be the room you're in yet.
    final here = !voice.dmCall &&
        voice.groupId == move.groupId &&
        voice.roomId != move.roomId &&
        (voice.connected || voice.connecting);
    if (!here) return;
    // A fresh pass: it says you were moved, so you may stay if you couldn't join that room yourself.
    voice.dropPass(move.roomId);
    unawaited(() async {
      try {
        await voice.join(api, groupId: move.groupId, roomId: move.roomId, roomName: move.roomName, gameAudio: gameAudio);
        if (group?.id == move.groupId) await reloadGroup(quiet: true);
      } catch (_) {}
    }());
  }

  /// Whether you're in this DM's or group chat's call.
  bool inCallOf(DmChat dm) => voice.dmCall && voice.roomId == dm.id && (voice.connected || voice.connecting);

  /// Starts (or joins) the call in a DM or group chat. Starting it rings the others.
  Future<void> callDm(DmChat dm) async {
    await voice.join(
      api,
      groupId: dm.id,
      roomId: dm.id,
      roomName: dm.title,
      gameAudio: gameAudio,
      loadPass: () => api.callPass(dm.id),
      dmCall: true,
    );
  }

  /// Picks up: opens the conversation and joins its call.
  Future<void> answerCall(IncomingCall call) async {
    var dm = dms.where((d) => d.id == call.chatId).firstOrNull;
    if (dm == null) {
      await loadDms(); // when it can't, it goes on ringing, to try again
      dm = dms.where((d) => d.id == call.chatId).firstOrNull;
    }
    incomingCalls = incomingCalls.where((c) => c.chatId != call.chatId).toList();
    notifyListeners();
    if (dm == null) return;
    openDmChat(dm);
    await callDm(dm);
  }

  Future<void> declineCall(IncomingCall call) async {
    incomingCalls = incomingCalls.where((c) => c.chatId != call.chatId).toList();
    notifyListeners();
    await api.declineCall(call.chatId).catchError((Object _) {});
  }

  /// On a PC or tablet: goes to the call you're in, its DM or group chat, or its server's voice room.
  Future<void> openCall() async {
    final id = voice.groupId;
    if (id == null) return;
    if (voice.dmCall) {
      final dm = dms.where((d) => d.id == id).firstOrNull;
      if (dm != null) openDmChat(dm);
      return;
    }
    if (group?.id != id || showFriends) await openGroup(id);
    if (voice.groupId == id) closeChannel(); // the room's call view shows where a channel would
  }

  /// The DM or group chat last open in Home, so going back to Home from a server reopens it.
  String? _lastDmId;

  /// The DM or group chat last opened on this device, kept after going to Friends or a server and across app starts:
  /// a phone's swipe into the chat on Home's list opens it again (as a server's last channel is for its list).
  String? get lastOpenedDmId => _prefs.getString('lastDm');

  /// What to open the app on next time.
  Future<void> _keepView(String view) async {
    if (_prefs.getString('lastView') != view) await _prefs.setString('lastView', view);
  }

  /// Opens a DM or group chat (in Home, next to Friends).
  void openDmChat(DmChat dm) {
    _opening = null;
    showFriends = true;
    _lastDmId = dm.id;
    unawaited(_keepView('dm:${dm.id}'));
    if (lastOpenedDmId != dm.id) unawaited(_prefs.setString('lastDm', dm.id));
    _dmOpened(dm);
    if (chat?.channelId != dm.channelId) {
      _leaveChat();
      chat = _dmChat(dm);
    } else {
      chat!.readAgain(); // its count has just gone here, so the server has to hear it too
    }
    notifyListeners();
  }

  ChannelChat _dmChat(DmChat dm) => ChannelChat(
    api,
    dm.channelId,
    channelName: dm.title,
    myId: user!.id,
    myName: user!.username,
    kind: dm.isGroup ? 'group' : 'dm',
    live: live,
  );

  void _dmOpened(DmChat dm) {
    api.e2ee.remember(dm.channelId, dm.id);
    // Opening it reads it: its count (and its picture under Home in the left bar) goes at once, not at the next poll.
    final current = dms.where((d) => d.id == dm.id).firstOrNull;
    if (current != null && current.unread > 0) {
      _readDms[dm.id] = (current.lastAt, current.unread);
      _readDmsUntil.remove(dm.id);
    }
    alerts.readDm(dm.id);
    dms = [for (final d in dms) d.id == dm.id && d.unread > 0 ? d.read() : d];
    dmRestricted = [for (final d in dmRestricted) d.id == dm.id && d.unread > 0 ? d.read() : d];
    push.read('dm:${dm.id}');
  }

  /// Your DM with someone (started if needed), to open beside the page you're on with [openBeside].
  Future<DmChat> dmWithUser(String userId) => _startDm([userId]);

  /// Opens a DM as [besideChat], leaving the page (and [chat]) as it is. Whoever shows it closes it with [closeBeside].
  ChannelChat openBeside(DmChat dm) {
    _dmOpened(dm);
    final opened = besideChat = _dmChat(dm);
    // Called while the panel is being built.
    scheduleMicrotask(notifyListeners);
    return opened;
  }

  void closeBeside(ChannelChat open) {
    if (besideChat == open) besideChat = null;
    _leaveDm(open);
    // Still unread: its number shows again. (Called while the panel is being taken away.)
    if ((dmWith(open.channelId)?.unread ?? 0) > 0) scheduleMicrotask(notifyListeners);
  }

  Future<DmChat> _startDm(List<String> users, {String? name, bool group = false}) async {
    final session = api.token;
    void checkSession() {
      if (!signedIn || session != api.token) throw ApiException(0, 'Your sign-in has changed. Please try again.');
    }

    if (_unlocking case final unlocking?) {
      await unlocking; // to read its last message, and to send to it
      checkSession();
    }
    final dm = await api.startDm(users, name: name, group: group);
    checkSession();
    _remember(dm);
    return dm;
  }

  /// Your DM with someone (started if needed), opened.
  Future<DmChat> messageUser(String userId) async {
    final dm = await _startDm([userId]);
    openDmChat(dm);
    return dm;
  }

  /// Sends [text] to someone in your DM with them (started if needed), without opening it: the profile card's
  /// message bar, and replies to a story ([storyId]).
  Future<void> sendDm(String userId, String text, {String? storyId}) async {
    final dm = await _startDm([userId]);
    await api.sendMessage(dm.channelId, text, storyId: storyId);
    notifyListeners();
  }

  Future<DmChat> startGroupChat(List<String> userIds, {String? name}) async {
    final dm = await _startDm(userIds, name: name, group: true);
    openDmChat(dm);
    return dm;
  }

  void _remember(DmChat dm) {
    // A DM with someone you restricted stays in Restricted.
    if (!dm.isGroup && dm.members.any((m) => m.id != user?.id && isRestricted(m.id))) {
      dmRestricted = [dm, ...dmRestricted.where((d) => d.id != dm.id)];
      return;
    }
    dms = [dm, ...dms.where((d) => d.id != dm.id)];
  }

  /// Leave a group chat (your id) or, as its owner, remove someone.
  Future<void> removeFromDm(DmChat dm, String userId) async {
    await api.removeFromDm(dm.id, userId);
    if (userId == user?.id) {
      dms = dms.where((d) => d.id != dm.id).toList();
      if (chat?.channelId == dm.channelId) closeChannel(notify: false);
    }
    await loadDms();
  }

  /// Closes a DM or group chat (it leaves the list until a new message comes) or, with [delete], also deletes its
  /// messages for you (and what this device kept of them).
  Future<void> closeDm(DmChat dm, {bool delete = false}) async {
    await (delete ? api.deleteDm(dm.id) : api.closeDm(dm.id));
    dms = dms.where((d) => d.id != dm.id).toList();
    if (chat?.channelId == dm.channelId) closeChannel(notify: false);
    if (delete) ChatCache.forget(dm.channelId);
    if (_lastDmId == dm.id) _lastDmId = null;
    if (lastOpenedDmId == dm.id) unawaited(_prefs.remove('lastDm'));
    notifyListeners();
    await loadDms();
  }

  /// Closes the open chat. A server channel you were reading has nothing new for you anymore, so its dot and count
  /// go at once, without waiting for the server's list to refresh.
  void _leaveChat() {
    final open = chat;
    if (open == null) return;
    if (!open.isServer) return _leaveDm(open);
    // What arrived while you were looking is read: the server hears it now (not only at the chat's next page).
    open.markRead();
    final left = _channelsLeft[open.channelId] = _LeftChannel(open.tellingRead);
    void known() {
      left.asked = api.serversAsked;
      if (left.unsure && (group?.channels.any((c) => c.id == open.channelId) ?? false)) unawaited(reloadGroup(quiet: true));
    }

    if (left.telling case final telling?) {
      unawaited(telling.then((_) => known()));
    } else {
      known();
    }
    open.dispose();
    for (final g in {group, ..._seen.values}.nonNulls) {
      final i = g.channels.indexWhere((c) => c.id == open.channelId);
      if (i < 0 || g.channels[i].unread == 0 && g.channels[i].mentions == 0) continue;
      g.channels[i] = g.channels[i].read();
      g.changedHere(); // a new message can bring back the answer from before this
    }
  }

  /// The channels you just left, by id, until their server was asked for once more.
  final _channelsLeft = <String, _LeftChannel>{};

  /// [fresh] can be from before the server heard that you read a channel you left since: its dot doesn't come back for
  /// that. There may just be something new in it too, so the server is then asked again, once it knows.
  void _keepRead(Group fresh) {
    if (_channelsLeft.isEmpty) return;
    var again = false;
    for (final (i, channel) in fresh.channels.indexed) {
      final left = _channelsLeft[channel.id];
      if (left == null) continue;
      final known = left.asked;
      if (known != null && (fresh.asked ?? known + 1) > known) {
        _channelsLeft.remove(channel.id);
      } else if (channel.unread > 0 || channel.mentions > 0) {
        fresh.channels[i] = channel.read();
        fresh.changedHere();
        left.unsure = true;
        again = again || known != null;
      }
    }
    if (again && group?.id == fresh.id) unawaited(reloadGroup(quiet: true));
  }

  void _leaveDm(ChannelChat open) {
    open.markRead();
    final dm = dmWith(open.channelId);
    // What it counted as you opened it, which hid that (null once a list has said something else, or you've read it).
    final hidden = switch (_readDms[dm?.id]) { (_, final count) when count != _allRead => count, _ => null };
    if (dm != null && (hidden ?? dm.unread) > 0 && !open.readUpTo(dm.lastAt ?? 0)) {
      // Left before its newest message came, or while you were away: the server goes on counting it, so this does too.
      if (hidden != null) {
        _readDms.remove(dm.id);
        dms = [for (final d in dms) d.id == dm.id ? d.withUnread(hidden) : d];
        alerts.stillUnread(dm.id, hidden);
      }
      return open.dispose();
    }
    final seen = open.visible && !open.markedUnread, telling = open.tellingRead;
    // A list asked for before the server has heard that you read this (or couldn't be told) can go on counting it: as
    // long as there's nothing newer in the DM, that isn't shown.
    if (dm != null && (hidden != null || (seen && telling != null))) {
      final read = _readDms[dm.id] = (open.newestAt?.millisecondsSinceEpoch, _allRead);
      void heard() {
        if (_readDms[dm.id] == read) _readDmsUntil[dm.id] = _dmsAsked;
      }

      telling == null ? heard() : unawaited(telling.then((_) => heard()));
    }
    open.dispose();
    // The DM's count in the list goes at once instead of flashing until the list's next check.
    if (!seen) return;
    _dmReadTicket[open.channelId] = _dmsAsked;
    if (dms.every((d) => d.channelId != open.channelId || d.unread == 0)) return;
    dms = [for (final d in dms) d.channelId == open.channelId ? d.read() : d];
    // The server may well go on counting it (a message the chat hadn't shown yet): its next answer is applied, also
    // when it says the same as the last one.
    _dmsAnswer = (_dmsAnswer?.$1, '');
  }

  void closeChannel({bool notify = true}) {
    _leaveChat();
    chat = null;
    if (notify) notifyListeners();
  }

  /// [quiet]: something about the open server changed that isn't its members (or that everyone in it is told about), like
  /// what's for you in one of its channels. Of a big server only what changed comes then, not everyone in it.
  Future<void> reloadGroup({bool quiet = false}) async {
    final id = group?.id;
    if (id == null) return;
    final session = api.token;
    try {
      final (fresh, _, raw) = await (quiet ? api.groupUpdate(id) : api.groupWhenChanged(id, ''));
      if (session != api.token || group?.id != id) return;
      // (What changed, you joined a room, say, usually came through _watchGroup already.)
      _groupCame(fresh, raw);
      unawaited(_checkGroup(id));
    } on ApiException catch (e) {
      if (session != api.token) return;
      if (e.status == 404) {
        await _groupGone(id);
      } else if (!quiet) {
        rethrow;
      }
    } catch (_) {
      if (!quiet) rethrow;
    }
  }

  /// Shows a server as the server just sent it back after a change.
  /// (It came without its text, so the next answer is applied whatever it is.)
  void setGroup(Group fresh) {
    // What came to the screen since that change was asked for can have something newer, whichever was asked for first:
    // only the server knows how it is with both.
    final overtaken = group?.id == fresh.id && _groupShown >= (fresh.asked ?? _groupShown + 1);
    _applyGroup(fresh.id, fresh);
    if (overtaken) unawaited(reloadGroup(quiet: true));
  }

  // How many times servers had been asked for when what's shown of the open one came.
  int _groupShown = 0;

  final Map<String, ({String roomId, DateTime at})> _moved = {};

  /// The room you just moved [userId] to, for the few seconds their app takes to switch (null otherwise). Your own
  /// room's list comes from the call itself, so it uses this to show them in it, or not in it, straight away.
  String? movedTo(String userId) {
    final move = _moved[userId];
    if (move == null) return null;
    if (DateTime.now().difference(move.at) < moveShown) return move.roomId;
    _moved.remove(userId);
    return null;
  }

  @visibleForTesting
  static Duration moveShown = const Duration(seconds: 15);

  /// When [movedTo] next changes by itself; null if nobody was just moved.
  DateTime? get moveEnds {
    final now = DateTime.now();
    DateTime? first;
    for (final move in _moved.values) {
      final end = move.at.add(moveShown);
      if (end.isAfter(now) && (first == null || end.isBefore(first))) first = end;
    }
    return first;
  }

  /// Someone was just moved to another voice room: shows them there at once, before the server has them in it (their
  /// app still has to leave the old room and join the new one). The next update from the server replaces this.
  void showMoved(String groupId, User person, String roomId) {
    _moved[person.id] = (roomId: roomId, at: DateTime.now());
    final shown = _seen[groupId];
    if (shown == null || !shown.rooms.any((r) => r.id == roomId)) return;
    for (final room in shown.rooms) {
      room.inVoice.removeWhere((u) => u.id == person.id);
      if (room.id == roomId) room.inVoice.add(person);
    }
    shown.changedHere(); // so the server's next answer replaces this even if it hasn't changed
    notifyListeners();
  }

  /// What the server just said about the open one, and how it came ([raw]). It's asked in several ways, also at once,
  /// and answers can overtake each other: one from before what's on screen leaves that as it is. So does one with
  /// nothing new, which is what the check every 25 seconds mostly finds, and the first one after coming back to a
  /// server: the whole window would be drawn for it, that first time while its channels still slide in.
  void _groupCame(Group fresh, String raw) {
    if (group!.givesWayTo(fresh, raw)) _applyGroup(fresh.id, fresh..cameAs(raw));
  }

  void _applyGroup(String id, Group fresh) {
    int mentions() => groups.where((g) => g.id == id).fold(0, (n, g) => n + mentionsIn(g));
    final list = groups, reading = chat, counted = mentions();
    _rememberGroup(fresh);
    if (group?.id == id) {
      group = fresh;
      _groupShown = api.serversAsked;
    }
    // A new name or icon shows in the server list too.
    final i = groups.indexWhere((g) => g.id == id);
    if (i >= 0 && (groups[i].icon != fresh.icon || groups[i].name != fresh.name)) {
      final old = groups[i];
      groups = [...groups]
        ..[i] = GroupSummary(
          old.id,
          fresh.name,
          old.isOwner,
          unread: old.unread,
          mentions: old.mentions,
          voice: old.voice,
          icon: fresh.icon,
        );
    }
    final open = chat;
    // Only a channel of this server can have been deleted from it (DMs and group chats aren't in it).
    if (open != null && open.isServer && group?.id == id) {
      final channel = fresh.channels.where((c) => c.id == open.channelId).firstOrNull;
      if (channel == null) {
        closeChannel(notify: false);
      } else {
        open.channelName = channel.name;
      }
    }
    // Mostly someone's status or who's in a room. The server list only shows the server's name, icon and count.
    if (identical(groups, list) && identical(chat, reading) && mentions() == counted) {
      _notifyRest();
    } else {
      notifyListeners();
    }
  }

  Future<void> createGroup(String name) async {
    final made = await api.createGroup(name);
    await refreshGroups();
    await openGroup(made.id);
  }

  /// Makes a server from a Discord server template link and opens it. Gives what was brought over, in words.
  Future<String> importDiscordServer(String link) async {
    final (made, imported) = await api.importDiscordServer(link);
    await refreshGroups();
    await openGroup(made.id);
    int n(String key, [Map<String, dynamic>? from]) => ((from ?? imported)[key] as num?)?.toInt() ?? 0;
    String count(int number, String one) => '$number $one${number == 1 ? '' : 's'}';
    final skipped = (imported['skipped'] as Map?)?.cast<String, dynamic>() ?? {};
    final left = [
      if (n('channels', skipped) > 0) count(n('channels', skipped), 'channel'),
      if (n('rooms', skipped) > 0) count(n('rooms', skipped), 'voice room'),
      if (n('roles', skipped) > 0) count(n('roles', skipped), 'role'),
    ];
    return 'Imported ${made.name}: ${count(n('channels'), 'channel')}, ${count(n('rooms'), 'voice room')} and '
        '${count(n('roles'), 'role')}.${left.isEmpty ? '' : ' Left out (over the limit): ${left.join(', ')}.'}';
  }

  /// The invite may name a particular channel. Return it so the caller can open its
  /// own page on a phone as well as selecting it on a wider screen.
  Future<TextChannel?> joinGroup(String code) async {
    final session = api.token;
    final (joined, channelId) = await api.joinGroup(code);
    if (session != api.token) return null;
    await refreshGroups();
    if (session != api.token) return null;
    await openGroup(joined.id);
    if (channelId == null || group?.id != joined.id || session != api.token) return null;
    return group!.channels.where((c) => c.id == channelId).firstOrNull;
  }

  Future<void> leaveOrDeleteGroup(Group g) async {
    if (voice.groupId == g.id) await voice.leave();
    if (g.isOwner) {
      await api.deleteGroup(g.id);
    } else {
      await api.leaveGroup(g.id);
    }
    if (group?.id == g.id) return _groupGone(g.id);
    await refreshGroups(); // you've opened another one meanwhile: it stays
  }

  Future<void> joinVoice(VoiceRoom room, {bool keepChannel = false}) async {
    final g = group;
    if (g == null) return;
    final previous = chat;
    // A room with a people limit: a fresh pass, so a full room is refused with a clear message.
    if (room.userLimit > 0) voice.dropPass(room.id);
    await voice.join(api, groupId: g.id, roomId: room.id, roomName: room.name, gameAudio: gameAudio);
    if (!keepChannel && voice.connected && voice.roomId == room.id && group?.id == g.id && !showFriends && chat == previous) {
      closeChannel();
    }
    unawaited(reloadGroup(quiet: true));
  }

  int _blockedAsked = 0, _blockedShown = 0;

  Future<void> loadBlocked() async {
    final session = api.token;
    final ticket = ++_blockedAsked;
    final [loaded, restrictedNow] = await Future.wait([
      api.blocked(),
      // A server from before restricting has no list of them: none.
      api.restricted().catchError((Object error) => error is ApiException && error.temporary ? throw error : <User>[]),
    ]);
    // (One asked for since can be here already: this may lack who you blocked in between, and they'd be heard again.)
    if (api.token != session || ticket < _blockedShown) return;
    _blockedShown = ticket;
    blocked = loaded;
    restricted = restrictedNow;
    voice.blocked = blocked.map((u) => u.id).toSet();
    notifyListeners();
  }

  bool isBlocked(String id) => blocked.any((u) => u.id == id);

  bool isRestricted(String id) => restricted.any((u) => u.id == id);

  /// Restricts or unrestricts someone: their DM moves to (or out of) Restricted at once.
  Future<void> setRestricted(String id, bool restrict) async {
    if (restrict) {
      await api.restrict(id);
    } else {
      await api.unrestrict(id);
    }
    profileCards.invalidate();
    await _loadOnce(loadBlocked);
    await loadDms();
  }

  /// Your restricted DM with this person, if you have one.
  DmChat? restrictedDmWith(String userId) =>
      dmRestricted.where((d) => !d.isGroup && d.members.any((m) => m.id == userId)).firstOrNull;

  Future<void> setBlocked(String id, bool block) async {
    if (block) {
      await api.block(id);
    } else {
      await api.unblock(id);
    }
    profileCards.invalidate();
    await _loadOnce(loadBlocked);
    await loadFriends();
  }

  int _friendsOnScreen = 0;

  /// The friends list came on screen (or went): while it shows, it's checked every 15 seconds (for who's online).
  void friendsShown(bool on) {
    _friendsOnScreen = max(0, _friendsOnScreen + (on ? 1 : -1));
    _syncListPoll();
    // Its requests are in sight now: the Home button stops counting them. (Told right after, not now: the page says
    // it's on screen while it's being built.)
    if (on && _noteFriendRequests()) {
      scheduleMicrotask(() {
        if (!_disposed) notifyListeners();
      });
    }
    if (on && _friendsOnScreen == 1 && signedIn) unawaited(loadFriends(poll: true).catchError((Object _) {}));
  }

  /// Loads friends and requests. The server says when they change (new requests, accepted, removed: see _watchCalls),
  /// so they're only checked every 15 seconds while the friends list is on screen, or with a server too old to say.
  Future<void> loadFriends({bool poll = false}) async {
    if (!signedIn) return; // as in loadDms
    _pollFriends = true;
    _syncListPoll();
    final session = api.token;
    final ticket = ++_friendRequest, turn = ++_peopleAsked;
    final (loaded, raw) = await api.friends();
    if (api.token != session || ticket < _friendsShownThrough) return;
    _friendsShownThrough = ticket;
    final answer = (session, raw);
    final same = answer == _friendsAnswer;
    if (poll && same) {
      if (_noteStatuses(friends.friends, turn)) notifyListeners();
      return;
    }
    _friends = loaded;
    _noteFriendRequests();
    _friendsAnswer = answer;
    _noteStatuses(friends.friends, turn);
    notifyListeners();
  }

  // The newest status seen for each person, from whichever list was asked for last (DMs or friends: one can overtake the
  // other), so both lists show the same dot instead of each its own older copy.
  final _statuses = <String, String>{};
  final _statusTurn = <String, int>{};
  int _peopleAsked = 0;

  /// Whether anyone's is another one now.
  bool _noteStatuses(Iterable<User> users, int turn) {
    var changed = false;
    (String?, String?, DateTime?) shown(String id) => (_statuses[id], _customStatuses[id]?.label, _customStatuses[id]?.until);
    for (final u in users) {
      if ((_statusTurn[u.id] ?? 0) > turn) continue;
      _statusTurn[u.id] = turn;
      final before = shown(u.id);
      if (u.status case final status?) _statuses[u.id] = status;
      _customStatuses[u.id] = u.customStatus;
      changed = changed || shown(u.id) != before;
    }
    return changed;
  }

  /// [user]'s status: the newest one seen anywhere.
  String? statusOf(User user) => user.id == this.user?.id ? myStatus : _statuses[user.id] ?? user.status;

  // The same for custom statuses (null: they have none).
  final _customStatuses = <String, CustomStatus?>{};

  /// [user]'s custom status, if they have one now: yours as you set it, anyone else's the newest seen.
  CustomStatus? customStatusOf(User user) {
    final custom = user.id == this.user?.id
        ? this.user?.customStatus
        : _customStatuses.containsKey(user.id)
        ? _customStatuses[user.id]
        : user.customStatus;
    return custom == null || custom.expired ? null : custom;
  }

  /// The Home button: back in Home from a server, on a PC or tablet, it reopens the DM you had open there;
  /// otherwise (or when already in Home) it opens the Friends page.
  void openHome() {
    final dm = _lastDmId == null ? null : dms.where((d) => d.id == _lastDmId).firstOrNull;
    if (!showFriends && wideLayout && dm != null) {
      openDmChat(dm);
      unawaited(loadDms(poll: true).catchError((Object _) {}));
      return;
    }
    openFriends();
  }

  /// Home: Friends and your DMs. Opens the Friends page (closing any open chat).
  void openFriends() {
    _lastDmId = null;
    _opening = null;
    // Back from a server: its dot in the server list shows again, so it's put right at once (see _leftGroup), not
    // left as the last check said until the next one.
    final left = showFriends ? null : group;
    showFriends = true;
    unawaited(_keepView('home'));
    closeChannel(notify: false);
    if (left != null) _leftGroup(left);
    unawaited(loadDms(poll: true).catchError((Object _) {}));
    notifyListeners();
    unawaited(loadFriends(poll: true).catchError((Object _) {}));
  }

  /// Sends a friend request and returns what to tell the user.
  Future<String> addFriend(String username) async {
    final (fresh, message) = await api.addFriend(username);
    friends = fresh;
    profileCards.invalidate();
    notifyListeners();
    return message;
  }

  /// Sends a friend request through someone's friend link (…/add/CODE).
  Future<String> addByFriendLink(String code) async {
    final (fresh, message) = await api.addByFriendLink(code);
    friends = fresh;
    profileCards.invalidate();
    notifyListeners();
    return message;
  }

  Future<void> acceptFriend(String id) async {
    friends = await api.acceptFriend(id);
    profileCards.invalidate();
    notifyListeners();
  }

  Future<void> removeFriend(String id) async {
    friends = await api.removeFriend(id);
    profileCards.invalidate();
    notifyListeners();
  }

  Future<void> addFriendToGroup(String groupId, String userId) async {
    await api.addToGroup(groupId, userId);
    if (group?.id == groupId) await reloadGroup(quiet: true);
  }
}

/// A channel you left (see [AppState._keepRead]).
class _LeftChannel {
  _LeftChannel(this.telling);

  /// Until its server knows what you've read in it (null: it did already).
  final Future<void>? telling;

  /// How many times servers had been asked for when its server knew what you had read in it: an answer to one of those
  /// can be from before that. Null while it's still being told.
  int? asked;

  /// Whether an answer from before it knew had something new in it.
  bool unsure = false;
}

/// What [AppState.resumeSession] asks for beside who you are (see [AppState._askEarly]). Handed on from there rather
/// than kept, so it can only serve that one start, with that sign-in.
class _EarlyAnswers {
  _EarlyAnswers({required this.asked, required this.groups, required this.openId, required this.open});
  final int asked; // its turn among the requests for your servers
  final Future<(List<GroupSummary>, String)> groups;
  final String? openId;
  final Future<(Group, String, String)>? open; // the server [openId]
}
