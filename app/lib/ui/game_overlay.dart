// The Windows app's in-game overlay (windows/runner/overlay.cpp): who's in your voice call, in a corner of the screen
// over the game, with the green ring on whoever is talking and the muted and deafened marks. It's a see-through window
// of its own that clicks go through, shown while you're in a call and a game (or anything full screen) is in front;
// never over the app itself. Games in exclusive full screen draw over every window: it shows over borderless or
// windowed ones. It's kept out of shared screens and recordings. Settings → Voice & audio → In-game overlay (its on/off
// also on the main Settings page); kept on this device only. "Show as a window" makes it a normal window instead, for
// OBS and other recorders to capture.
//
// Its shortcut ([GameChat]) opens your messages over the game in the same phone-style box as on a stream watched full
// screen (phone_chat_box.dart), in a small window of its own above the game with the keyboard (another view of the same
// app; the main window stays as it is, so Alt+Tab and the taskbar still show the whole app). It closes with its close
// button, the shortcut again or a click back in the game.
//
// While the box has the keyboard, nothing in the main window can take it ([GameChatViews]): opening a server or chat
// in the box opens it in the main window too, whose message box then asked for the keyboard, and Flutter brings a
// window whose view takes the keyboard to the front (the whole app came up over the game).
import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../avatars.dart';
import '../desktop.dart';
import '../l10n/language.dart';
import '../voice.dart';
import 'phone_chat_box.dart';
import 'theme.dart';
import 'window_active.dart';

enum OverlayCorner {
  topLeft,
  topRight,
  bottomLeft,
  bottomRight,

  /// Wherever you dragged it ([GameOverlay.startMoving]).
  custom;

  String label(AppLocalizations strings) => switch (this) {
    topLeft => strings.topLeft,
    topRight => strings.topRight,
    bottomLeft => strings.bottomLeft,
    bottomRight => strings.bottomRight,
    custom => strings.yourSpot,
  };
}

enum OverlaySize {
  small(.8),
  normal(1),
  large(1.25);

  const OverlaySize(this.scale);
  final double scale;

  String label(AppLocalizations strings) => switch (this) {
    small => strings.small,
    normal => strings.normal,
    large => strings.large,
  };
}

/// The most people the overlay draws a row for: of more, the first nine and "+3 more". Must be the same as kMostRows in
/// windows/runner/overlay.cpp.
const _mostRows = 10;

/// Whether the overlay looks the same with [next] as with [previous], so there's nothing to send. Who's in it always
/// counts. Whether someone talks, is muted or deafened only for the people who get a row: not for those in "+3 more",
/// nor, with [onlyTalking], for someone who's silent in both.
@visibleForTesting
bool sameOverlayMembers(List<VoiceMember> previous, List<VoiceMember> next, {bool onlyTalking = false}) {
  if (previous.length != next.length) return false;
  for (var i = 0; i < next.length; i++) {
    final a = previous[i], b = next[i];
    if (a.name != b.name || a.isYou != b.isYou) return false;
    final hidden = onlyTalking ? !a.speaking && !b.speaking : next.length > _mostRows && i >= _mostRows - 1;
    if (!hidden && (a.speaking != b.speaking || a.muted != b.muted || a.deafened != b.deafened)) return false;
  }
  return true;
}

class GameOverlay extends ChangeNotifier {
  GameOverlay._() {
    Desktop.onOverlayPlaced = (x, y) => unawaited(_placed(x, y));
  }
  static final instance = GameOverlay._();

  /// Only the Windows app has it.
  static bool get available => Desktop.available;

  SharedPreferences? _prefs;
  VoiceController? _voice;

  bool get on => _prefs?.getBool('overlayOn') ?? true;
  OverlayCorner get corner => OverlayCorner.values.asNameMap()[_prefs?.getString('overlayCorner')] ?? OverlayCorner.topLeft;
  OverlaySize get size => OverlaySize.values.asNameMap()[_prefs?.getString('overlaySize')] ?? OverlaySize.normal;

  /// Only the people talking, not everyone in the call.
  bool get onlyTalking => _prefs?.getBool('overlayOnlyTalking') ?? false;

  /// Only over games and other full screen windows (off: over any app but this one).
  bool get onlyFullScreen => _prefs?.getBool('overlayOnlyFullScreen') ?? true;

  /// Your own spot ([OverlayCorner.custom]), as shares of the screen's width and height (overlay.h's place_x).
  double get placeX => _prefs?.getDouble('overlayPlaceX') ?? .02;
  double get placeY => _prefs?.getDouble('overlayPlaceY') ?? .3;

  /// Being dragged into place: shown over everything (the app too), with people in it even outside a call.
  bool moving = false;

  void startMoving() {
    if (moving) return;
    moving = true;
    notifyListeners();
    _push();
  }

  void stopMoving() {
    if (!moving) return;
    moving = false;
    notifyListeners();
    _push();
  }

  Future<void> _placed(double x, double y) async {
    await _prefs?.setDouble('overlayPlaceX', x);
    await _prefs?.setDouble('overlayPlaceY', y);
    await setCorner(OverlayCorner.custom);
  }

  /// How see-through it is, 0.3 to 1.
  double get opacity => _prefs?.getDouble('overlayOpacity') ?? .9;

  /// Shown as a normal window instead of over games, so OBS and other recorders can capture it (tester request).
  /// Off by default.
  bool get asWindow => _prefs?.getBool('overlayAsWindow') ?? false;

  /// As a window: a green background for OBS's chroma key, instead of a dark one.
  bool get greenBackground => _prefs?.getBool('overlayGreenBackground') ?? false;

  Future<void> setOn(bool value) => _save(() => _prefs?.setBool('overlayOn', value));
  Future<void> setCorner(OverlayCorner value) => _save(() => _prefs?.setString('overlayCorner', value.name));
  Future<void> setSize(OverlaySize value) => _save(() => _prefs?.setString('overlaySize', value.name));
  Future<void> setOnlyTalking(bool value) => _save(() => _prefs?.setBool('overlayOnlyTalking', value));
  Future<void> setOnlyFullScreen(bool value) => _save(() => _prefs?.setBool('overlayOnlyFullScreen', value));
  Future<void> setOpacity(double value) => _save(() => _prefs?.setDouble('overlayOpacity', value));
  Future<void> setAsWindow(bool value) => _save(() => _prefs?.setBool('overlayAsWindow', value));
  Future<void> setGreenBackground(bool value) => _save(() => _prefs?.setBool('overlayGreenBackground', value));

  Future<void> _save(Future<bool>? Function() write) async {
    final saving = write();
    notifyListeners();
    _push();
    await saving;
  }

  /// Starts following [voice]; once, when the app opens.
  void start(SharedPreferences prefs, VoiceController voice) {
    if (!available || _voice != null) return;
    _prefs = prefs;
    _voice = voice;
    void refresh() {
      if (on) _push(voiceUpdate: true);
    }
    voice.addListener(refresh);
    voice.speakers.addListener(refresh);
    voice.addListener(_pushSharing);
    _push();
  }

  bool _sharing = false;

  /// The overlay, notifications and in-game chat are kept out of capture only while you share your screen: a window
  /// kept out of capture stops NVIDIA ShadowPlay recording (windows/runner/capture_guard.h).
  void _pushSharing() {
    final sharing = _voice?.sharingScreen ?? false;
    if (sharing == _sharing) return;
    _sharing = sharing;
    unawaited(Desktop.shareCapture(sharing));
  }

  List<VoiceMember> _lastMembers = const [];
  String? _lastTitle;
  final _pictureKeys = <String>{}; // current members with an uploaded bitmap
  final _watched = <String, (ValueListenable<Uint8List?>, VoidCallback)>{};

  void _push({bool voiceUpdate = false}) {
    final voice = _voice;
    if (voice == null) return;
    final members = on && voice.connected ? voice.overlayMembers : const <VoiceMember>[];
    final inCall = on && members.isNotEmpty;
    // Being placed outside a call: a few made-up people, so there's something to drag.
    final sample = on && moving && !inCall;
    final active = inCall || sample;
    final title = inCall ? voice.roomName ?? '' : (sample ? 'Voice channel' : '');
    // Preferences, placement and picture callbacks always send their own
    // changes. Ignore unrelated voice events before building any payload.
    // (Being placed, everyone is shown.)
    final talking = onlyTalking && !moving;
    if (voiceUpdate && title == _lastTitle && sameOverlayMembers(_lastMembers, members, onlyTalking: talking)) return;
    _lastMembers = members;
    _lastTitle = title;
    _watchPictures(inCall ? members : const []);
    final rows = [
      if (inCall)
        for (final m in members)
          {
            'name': m.name,
            'picture': _pictureKeys.contains(m.name.toLowerCase()) ? m.name.toLowerCase() : '',
            'color': Avatar.colorFor(m.name).toARGB32(),
            'speaking': m.speaking,
            'muted': m.muted,
            'deafened': m.deafened,
            'you': m.isYou,
          },
      if (sample)
        for (final (name, speaking, muted) in const [('You', true, false), ('Alex', false, false), ('Sam', false, true)])
          {
            'name': name,
            'picture': '',
            'color': Avatar.colorFor(name).toARGB32(),
            'speaking': speaking,
            'muted': muted,
            'deafened': false,
            'you': name == 'You',
          },
    ];
    final args = {
      'on': active,
      'corner': corner.index,
      'size': size.scale,
      'opacity': opacity,
      'onlyTalking': onlyTalking,
      'onlyFullScreen': onlyFullScreen,
      'asWindow': asWindow,
      'greenBackground': greenBackground,
      'placeX': placeX,
      'placeY': placeY,
      'moving': moving && !asWindow,
      'title': title,
      'members': rows,
    };
    unawaited(Desktop.updateOverlay(args));
  }

  /// Follows the profile pictures of the people in the call (and stops following those who left): each is sent to
  /// the overlay (small, as plain pixels) once it's loaded or changed.
  void _watchPictures(List<VoiceMember> members) {
    final names = {for (final m in members) m.name.toLowerCase(): m.name};
    for (final gone in _watched.keys.where((k) => !names.containsKey(k)).toList()) {
      final (picture, listener) = _watched.remove(gone)!;
      picture.removeListener(listener);
      _pictureKeys.remove(gone);
    }
    names.forEach((key, name) {
      if (_watched.containsKey(key)) return;
      final picture = Avatars.instance.of(name);
      void changed() {
        final bytes = picture.value;
        if (bytes == null) {
          if (_pictureKeys.remove(key)) _push();
          return;
        }
        // A late decode must not restore a previous picture or a departed member.
        bool current() => identical(_watched[key]?.$2, changed) && identical(picture.value, bytes);
        unawaited(_sendPicture(key, bytes, current));
      }
      _watched[key] = (picture, changed);
      picture.addListener(changed);
      changed();
    });
  }

  Future<void> _sendPicture(String name, Uint8List bytes, bool Function() current) async {
    try {
      final picture = await decodeOverlayPicture(bytes, current);
      if (picture == null || !current()) return;
      final (width, height, pixels) = picture;
      // Replace the same bitmap when someone changes their avatar.
      await Desktop.overlayPicture(name, width, height, pixels);
      if (!current() || !_pictureKeys.add(name)) return;
      _push();
    } catch (e) {
      debugPrint('Overlay picture for $name: $e');
    }
  }
}

/// Pictures are square. Animated avatars show only their first frame.
@visibleForTesting
Future<(int, int, Uint8List)?> decodeOverlayPicture(Uint8List bytes, bool Function() current) async {
  final codec = await ui.instantiateImageCodec(bytes, targetWidth: 96, targetHeight: 96);
  try {
    if (!current()) return null;
    final image = (await codec.getNextFrame()).image;
    try {
      if (!current()) return null;
      final pixels = await image.toByteData(format: ui.ImageByteFormat.rawStraightRgba);
      if (pixels == null || !current()) return null;
      return (image.width, image.height, Uint8List.sublistView(pixels));
    } finally {
      image.dispose();
    }
  } finally {
    codec.dispose();
  }
}

/// The in-game chat: see the top of this file.
class GameChat extends ChangeNotifier {
  GameChat._() {
    Desktop.onGameChatCloseAsked = () => unawaited(close());
  }
  static final instance = GameChat._();

  /// The box's size at 100% scaling (the same as on a stream).
  static const size = Size(420, 640);

  bool open = false;

  /// The view the box is drawn in (its own window, windows/runner/chat_window.h) while it's open.
  int? viewId;

  /// What's open in the box, kept for next time.
  final place = ChatBoxPlace();

  bool _wanted = false;
  int _change = 0;
  Future<void>? _changes;
  Timer? _focusCheck;
  bool _hadKeyboard = false;

  // While the box is open: the main window has the keyboard (it was clicked; the box opens over another app, so not
  // at first).
  bool _mainHasKeyboard = false;

  /// Whether what's typed now is for the window [context] is in: while the box is open, for the box, unless the
  /// main window was clicked. Both are the same app, so each hears the other's keys.
  static bool keysAreFor(BuildContext context) {
    final chat = instance;
    if (!chat.open) return true;
    return (View.maybeOf(context)?.viewId == chat.viewId) != chat._mainHasKeyboard;
  }

  // A native close must finish before the next open can create a view. Release the completed
  // operation when idle so nothing from a previous window (or sign-in) is retained.
  Future<void> _queue(Future<void> Function() work) {
    final change = (_changes ?? Future<void>.value()).then((_) => work());
    _changes = change;
    return change.whenComplete(() {
      if (_changes == change) _changes = null;
    });
  }

  /// The shortcut: opens the box over the window in front, or closes it. Nothing while the app itself is in front
  /// (it's already there).
  Future<void> toggle() {
    if (!GameOverlay.available) return Future.value();
    if (_wanted) return close();
    _wanted = true;
    final change = ++_change;
    return _queue(() async {
      if (change != _change) return;
      try {
        await _open(change);
      } finally {
        if (change == _change) _wanted = open;
      }
    });
  }

  Future<void> _open(int change) async {
    if (await Desktop.foregroundIsOurs() == true || change != _change) return;
    final binding = WidgetsBinding.instance;
    final engine = binding.platformDispatcher.engineId;
    if (engine == null) return;
    final view = await Desktop.gameChat(
      on: true,
      engine: engine,
      width: size.width.round(),
      height: size.height.round(),
    );
    if (view == null) return;
    // A close (including a sign-out) can arrive while Windows is creating the invisible window.
    if (change != _change) {
      await Desktop.gameChat(on: false);
      return;
    }
    open = true;
    viewId = view;
    _hadKeyboard = false;
    _mainHasKeyboard = false;
    notifyListeners();
    windowActive.addListener(_activeChanged);
    // Show once the box has been drawn. Give it two frames, at most a quarter second.
    Future<void> frame() {
      binding.scheduleForcedFrame();
      return binding.endOfFrame;
    }

    await Future.any([
      () async {
        await frame();
        if (change == _change) await frame();
      }(),
      Future<void>.delayed(const Duration(milliseconds: 250)),
    ]);
    if (change == _change) await Desktop.revealGameChat();
  }

  Future<void> endSession() {
    place
      ..dm = null
      ..servers = false
      ..serverId = null
      ..channelId = null;
    return close();
  }

  Future<void> close() {
    _wanted = false;
    ++_change;
    _focusCheck?.cancel();
    _focusCheck = null;
    return _queue(() async {
      if (open) await _close();
    });
  }

  Future<void> _close() async {
    windowActive.removeListener(_activeChanged);
    // The game gets the keyboard back first: once the box's view goes, Flutter gives its focus to the main window,
    // which brought the main window over the game (or in front on another screen, so the shortcut no longer opened
    // the box).
    await Desktop.handBackGameChat();
    // The box stops being drawn first, then its window and view go.
    open = false;
    viewId = null;
    notifyListeners();
    final binding = WidgetsBinding.instance;
    binding.scheduleFrame();
    await Future.any([binding.endOfFrame, Future<void>.delayed(const Duration(milliseconds: 100))]);
    await Desktop.gameChat(on: false);
  }

  // Clicking back into the game closes it (not the app's own file pickers and dialogs).
  void _activeChanged() {
    _focusCheck?.cancel();
    _focusCheck = null;
    if (windowActive.value) {
      _hadKeyboard = true;
      return;
    }
    if (!_hadKeyboard || !_wanted) return;
    late final Timer timer;
    _focusCheck = timer = Timer(const Duration(milliseconds: 250), () async {
      if (!open || windowActive.value) return;
      final ours = await Desktop.foregroundIsOurs();
      if (timer == _focusCheck && ours == false && !windowActive.value) await close();
    });
  }
}

/// The app's views: the main window's ([app]) and, while the in-game chat is open, the chat's own window ([chat]).
/// Used in place of runApp on Windows.
class GameChatViews extends StatefulWidget {
  const GameChatViews({super.key, required this.app, required this.chat});
  final Widget app;
  final WidgetBuilder chat;

  @override
  State<GameChatViews> createState() => _GameChatViewsState();
}

class _GameChatViewsState extends State<GameChatViews> with WidgetsBindingObserver {
  ui.FlutterView? _chat;

  // Around the main window's widgets: while the box is open and the main window doesn't have the keyboard, none of
  // them can take it (see the top of this file). Set as Windows moves the keyboard, before Flutter's own handling of
  // it (this is added to the binding before the views are), so the main window's message box gets it back as usual
  // when the window is clicked.
  final _mainFocus = FocusNode(canRequestFocus: false, skipTraversal: true);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    GameChat.instance.addListener(_update);
    _chat = _find();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    GameChat.instance.removeListener(_update);
    _mainFocus.dispose();
    super.dispose();
  }

  // Windows gave a window of the app the keyboard, or took it away.
  @override
  void didChangeViewFocus(ui.ViewFocusEvent event) {
    final chat = GameChat.instance;
    if (!chat.open) return;
    if (event.state == ui.ViewFocusState.focused) {
      chat._mainHasKeyboard = event.viewId != chat.viewId;
    } else if (event.viewId != chat.viewId) {
      chat._mainHasKeyboard = false;
    }
    _guardMain();
  }

  void _guardMain() {
    final chat = GameChat.instance;
    _mainFocus.descendantsAreFocusable = !chat.open || chat._mainHasKeyboard;
  }

  ui.FlutterView? _find() {
    final id = GameChat.instance.viewId;
    if (id == null) return null;
    for (final view in WidgetsBinding.instance.platformDispatcher.views) {
      if (view.viewId == id) return view;
    }
    return null;
  }

  void _update() {
    _guardMain();
    final chat = _find();
    if (chat != _chat) setState(() => _chat = chat);
  }

  // A view added or removed.
  @override
  void didChangeMetrics() => _update();

  @override
  Widget build(BuildContext context) {
    final chat = _chat;
    return ViewCollection(
      views: [
        // The main window's, as runApp has it.
        WidgetsBinding.instance.wrapWithDefaultView(
          Focus.withExternalFocusNode(focusNode: _mainFocus, includeSemantics: false, child: widget.app),
        ),
        if (chat != null) View(view: chat, child: Builder(builder: widget.chat)),
      ],
    );
  }
}

/// The in-game chat's box, filling its window.
class GameChatBox extends StatelessWidget {
  const GameChatBox({super.key});

  @override
  Widget build(BuildContext context) {
    final chat = GameChat.instance;
    return Material(
      color: const Color(0xFF111215),
      child: LayoutBuilder(
        builder: (context, size) => PhoneChatBox(
          size: size.biggest,
          place: chat.place,
          small: false,
          fillsWindow: true,
          onMinimize: () => unawaited(chat.close()),
          onRestore: () {},
          onClose: () => unawaited(chat.close()),
          // The top bar moves the window.
          onDragStart: (_) => unawaited(Desktop.dragGameChat()),
        ),
      ),
    );
  }
}
