// The Windows app's reach outside its window (see windows/runner/desktop.cpp): the unread number and being in a
// voice channel on its taskbar button, flashing it, push to talk heard even while a game has the keyboard, and the
// microphone's level in Windows.
// Everywhere else these do nothing.
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// An app with a window open (windows/runner/games.cpp): [name] is the program's own name for itself ("" if it has
/// none); [game] is true when Windows itself takes it for a game (Game Bar's list of games, or it runs full screen with
/// DirectX in front).
/// A custom emoji's picture in a notification (see [Desktop.showBanner]): red green blue alpha, top row first.
typedef BannerEmoji = ({Uint8List rgba, int width, int height});

typedef RunningApp = ({String path, String title, bool foreground, bool fullscreen, String name, bool game});

class Desktop {
  Desktop._();

  static const _channel = MethodChannel('destinova/desktop');

  /// Whether this is the Windows app, which has all of this.
  static bool get available => !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;

  static void Function(bool down)? _onPushToTalk;
  static void Function(int which)? _onToggleKey;
  static void Function()? _onPerfGraphClosed;
  static void Function()? _onTrayQuit;
  static void Function()? _onTrayCheckUpdates;
  static void Function(String target)? _onBannerClicked;
  static void Function(List<String> paths)? _onFilesDropped;

  /// True while other windows hide all of the app's window (checked while another window is in use).
  static final covered = ValueNotifier<bool>(false);

  /// Starts hearing [covered].
  static void watchCovered() {
    if (available) _listen();
  }

  /// The in-game chat's window asked to close (Alt+F4 in it).
  static void Function()? onGameChatCloseAsked;

  /// The in-game overlay was dragged to a new spot while being placed (its x and y as shares of the screen; see
  /// overlay.h's place_x).
  static void Function(double x, double y)? onOverlayPlaced;

  // What the Windows side sends: push to talk going down or up, the performance graph window closed.
  static void _listen() => _channel.setMethodCallHandler((call) async {
    if (call.method == 'pushToTalk') _onPushToTalk?.call(call.arguments == true);
    if (call.method == 'toggleKey') _onToggleKey?.call((call.arguments as num?)?.toInt() ?? -1);
    if (call.method == 'perfGraphClosed') _onPerfGraphClosed?.call();
    if (call.method == 'trayQuit') _onTrayQuit?.call();
    if (call.method == 'trayCheckUpdates') _onTrayCheckUpdates?.call();
    if (call.method == 'bannerClicked' && call.arguments is String) _onBannerClicked?.call(call.arguments as String);
    if (call.method == 'gameChatCloseAsked') onGameChatCloseAsked?.call();
    if (call.method == 'windowCovered') covered.value = call.arguments == true;
    if (call.method == 'overlayPlaced' && call.arguments is List && (call.arguments as List).length == 2) {
      final [x, y] = call.arguments as List;
      if (x is num && y is num) onOverlayPlaced?.call(x.toDouble(), y.toDouble());
    }
    if (call.method == 'filesDropped' && call.arguments is List) {
      _onFilesDropped?.call([for (final path in call.arguments as List) if (path is String) path]);
    }
  });

  static Future<T?> _call<T>(String method, [Map<String, Object?>? args]) async {
    if (!available) return null;
    try {
      return await _channel.invokeMethod<T>(method, args);
    } catch (e) {
      debugPrint('Desktop $method: $e');
      return null;
    }
  }

  /// The size in pixels of the window a window source ([id], from the screen sharing list) shares; null when unknown.
  /// [needsAdmin]: its app runs as administrator and this one doesn't, so Windows won't let its window be shared.
  static Future<({int width, int height, bool needsAdmin})?> windowSize(String id) async {
    final handle = int.tryParse(id);
    if (handle == null) return null;
    final size = await _call<List<Object?>>('windowSize', {'id': handle});
    if (size == null || size.length < 2) return null;
    return (
      width: (size[0] as num).toInt(),
      height: (size[1] as num).toInt(),
      needsAdmin: size.length > 2 && size[2] == true,
    );
  }

  static int _badgeChange = 0;
  static int _screenChange = 0;

  /// Shows [count] in a red dot on the taskbar button (none for 0). [inCall]: you're in a voice channel or call,
  /// shown as a green dot with headphones (a green ring round the red dot when there's unread too).
  static Future<void> badge(int count, {bool inCall = false}) async {
    final change = ++_badgeChange;
    final problem = await _call<String>('badge', {'count': count, 'inCall': inCall});
    if (change != _badgeChange) return;
    badgeProblem = problem == null || problem.isEmpty ? null : problem;
  }

  /// Why Windows didn't show the last badge, if it didn't (shown in Settings → Notifications).
  static String? badgeProblem;

  /// The window covering the whole monitor, taskbar included, or back as it was.
  static Future<void> fullScreen(bool on) async {
    if (!available) return;
    final change = ++_screenChange;
    try {
      await _channel.invokeMethod<void>('fullScreen', {'on': on});
      // The title bar follows the last successful request, even if Windows replied out of order.
      if (change == _screenChange) isFullScreen.value = on;
    } catch (e) {
      debugPrint('Desktop fullScreen: $e');
    }
  }

  /// Whether the window is full screen now (see [fullScreen]).
  static final isFullScreen = ValueNotifier(false);

  /// Flashes the taskbar button until the window is opened (not while it's in front).
  static Future<void> flash() => _call('flash');

  /// Files dropped on the window while the app runs as administrator, which Windows keeps from desktop_drop (see
  /// AcceptDropsAsAdministrator in windows/runner/flutter_window.cpp): [onDrop] gets their paths.
  static void listenForDrops(void Function(List<String> paths) onDrop) {
    if (!available) return;
    _onFilesDropped = onDrop;
    _listen();
  }

  /// Brings the window in front with the keyboard, even from the app that had it (Explorer, after dropping files
  /// from it), so Enter goes to the message box.
  static Future<void> comeForward() => _call('comeForward');

  /// Whether the window is in front (null where that can't be told).
  static Future<bool?> focused() => _call<bool>('focused');

  /// Listens for [key] (a Windows key code; 0 for none) anywhere in Windows: [onChange] hears it go down and up.
  /// With [held], also that it's down already.
  static Future<void> setPushToTalkKey(int key, void Function(bool down)? onChange, {bool held = false}) async {
    if (!available) return;
    _onPushToTalk = onChange;
    _listen();
    await _call('pushToTalkKey', {'key': key, 'held': held});
  }

  /// The mute and deafen shortcuts (each a Windows key code | modifiers << 16, Ctrl 1, Shift 2, Alt 4; 0 for none),
  /// heard anywhere in Windows: [onPress] hears 0 for mute, 1 for deafen, 2 for [chat] (the in-game chat's).
  static Future<void> setToggleKeys(int mute, int deafen, void Function(int which)? onPress, {int chat = 0}) async {
    if (!available) return;
    _onToggleKey = onPress;
    _listen();
    await _call('toggleKeys', {'mute': mute, 'deafen': deafen, 'chat': chat});
  }

  /// A notification in the app's own style at the top of the screen (windows/runner/banner.cpp), in place of the one
  /// showing: [title] who it's from, [subtitle] where ("" for a DM), [text] the message, the sender's picture
  /// ([rgba], [width] x [height]; none: a circle of [color] with the title's first letter). Clicking it gives
  /// [target] to [onClick]; [hideBanner] with its [about] takes it away. Each U+FFFC in [text] is the next of
  /// [emojis] (custom emojis' pictures). A call ringing for you has [answer] and
  /// [decline]: its Answer and Decline buttons give those to [onClick] instead, and it stays while the call rings.
  static Future<void> showBanner({
    required String title,
    required String subtitle,
    required String text,
    required String target,
    required String about,
    required int color,
    Uint8List? rgba,
    int width = 0,
    int height = 0,
    String answer = '',
    String decline = '',
    List<BannerEmoji> emojis = const [],
    required void Function(String target) onClick,
  }) async {
    if (!available) return;
    _onBannerClicked = onClick;
    _listen();
    await _call('bannerShow', {
      'title': title,
      'subtitle': subtitle,
      'text': text,
      'target': target,
      'about': about,
      'color': color,
      'pixels': ?rgba,
      'width': width,
      'height': height,
      'answer': answer,
      'decline': decline,
      if (emojis.isNotEmpty) 'emojis': [for (final e in emojis) {'pixels': e.rgba, 'width': e.width, 'height': e.height}],
    });
  }

  static Future<void> hideBanner(String about) => _call('bannerHide', {'about': about});

  /// Shows the in-game chat's box once it's drawn (see [gameChat]), in front with the keyboard.
  static Future<void> revealGameChat() => _call('gameChatReveal');

  /// Whether the window in front is one of this app's (its own dialogs and file pickers count); null where unknown.
  static Future<bool?> foregroundIsOurs() => _call<bool>('foregroundOurs');

  /// The in-game chat (lib/ui/game_overlay.dart), in a window of its own (windows/runner/chat_window.h): [on] makes
  /// it ([width] x [height] at 100% scaling, over the window in front, invisible until [revealGameChat]) with a new
  /// view of this app in it ([engine]: `PlatformDispatcher.engineId`), and gives the view's id; null when it couldn't.
  /// Off closes it (stop drawing its view first) and gives the game the keyboard back.
  static Future<int?> gameChat({required bool on, int engine = 0, int width = 0, int height = 0}) async {
    _listen();
    final view = await _call<int>('gameChat', {'on': on, 'engine': engine, 'width': width, 'height': height});
    return view == null || view < 0 ? null : view;
  }

  /// Gives the game the keyboard back from the in-game chat's box (if the box has it), before the box stops being
  /// drawn: Flutter then moves its focus to the main window, which would otherwise come forward over the game.
  static Future<void> handBackGameChat() => _call('gameChatHandBack');

  /// Moves the in-game chat's window with the mouse (from its top bar, while the button is down).
  static Future<void> dragGameChat() => _call('gameChatDrag');

  /// Puts the app's icon in the system tray ([tooltip] when hovered) or takes it away (windows/runner/tray.cpp).
  /// Clicking it brings the window back; [onQuit] hears Quit in its menu, [onCheckUpdates] Check for updates (the
  /// menu has it only when given; the window comes forward first).
  static Future<void> setTray({
    required bool on,
    required String tooltip,
    void Function()? onQuit,
    void Function()? onCheckUpdates,
  }) async {
    if (!available) return;
    _onTrayQuit = onQuit;
    _onTrayCheckUpdates = onCheckUpdates;
    _listen();
    await _call('tray', {'on': on, 'tooltip': tooltip, 'checkUpdates': onCheckUpdates != null});
  }

  /// The window's icon (title, taskbar button, Alt+Tab) and the tray icon, drawn by the app (ui/app_logo.dart) in
  /// several sizes of straight RGBA pixels; Windows picks the best for each place. Empty: the app's own icon again.
  static Future<void> setAppIcon(List<({int size, Uint8List pixels})> icons) => _call('setAppIcon', {
    'sizes': [for (final icon in icons) icon.size],
    'pixels': [for (final icon in icons) icon.pixels],
  });

  /// The icon of the app's shortcuts (Start menu, desktop and the pinned taskbar button, which shows its shortcut's
  /// icon, not the window's): [ico] an .ico file's bytes, kept under [name] (the colour); null: the installed icon.
  static Future<void> setShortcutIcon(Uint8List? ico, String name) =>
      _call('setShortcutIcon', {'ico': ?ico, 'name': name});

  /// Hides the window into the system tray (the icon is put there if it isn't yet).
  static Future<void> hideToTray() => _call('hideToTray');

  /// Opens the performance graph's own window (windows/runner/perf_graph.cpp), or brings it forward; [onClosed]
  /// hears when it's closed.
  static Future<void> openPerfGraph(void Function() onClosed) async {
    if (!available) return;
    _onPerfGraphClosed = onClosed;
    _listen();
    await _call('perfGraphOpen');
  }

  static Future<void> closePerfGraph() => _call('perfGraphClose');

  /// What the graph window shows: [readings] oldest first, 5 numbers each (app processor, whole computer, graphics
  /// card 3D, encoding, decoding, in percent; -1 when unknown); [status] and [detail] are the text above the charts.
  static Future<void> updatePerfGraph({
    required Float64List readings,
    required bool hasGpu,
    required String status,
    required String detail,
  }) => _call('perfGraphUpdate', {'readings': readings, 'hasGpu': hasGpu, 'status': status, 'detail': detail});

  /// What the in-game overlay shows (windows/runner/overlay.cpp, see lib/ui/game_overlay.dart): on, corner (0 top
  /// left, 1 top right, 2 bottom left, 3 bottom right), size, opacity, onlyTalking, onlyFullScreen, asWindow,
  /// greenBackground, placeX, placeY (corner 4: your own spot), moving (being dragged into place), title and members (each name, picture, color, speaking, muted, deafened, you).
  static Future<void> updateOverlay(Map<String, Object?> args) => _call('overlayUpdate', args);

  /// Whether you're sharing your screen: the overlay, notifications and in-game chat are kept out of capture only
  /// then (windows/runner/capture_guard.h).
  static Future<void> shareCapture(bool sharing) => _call('shareCapture', {'sharing': sharing});

  /// A picture for the overlay, under [key]: [rgba] is [width] x [height], red green blue alpha, top row first.
  static Future<void> overlayPicture(String key, int width, int height, Uint8List rgba) =>
      _call('overlayPicture', {'key': key, 'width': width, 'height': height, 'pixels': rgba});

  /// Waits for the next key or mouse button pressed (Escape cancels): its code, the modifiers held with it (Ctrl 1,
  /// Shift 2, Alt 4) and its name. With [combo], Ctrl, Shift and Alt alone don't count: they're held with a key.
  static Future<(int, int, String)?> captureKey({bool combo = false}) async {
    final got = await _call<Map<Object?, Object?>>('captureKey', {'combo': combo ? 1 : 0});
    final key = (got?['key'] as num?)?.toInt() ?? 0;
    if (key == 0) return null;
    return (key, (got?['mods'] as num?)?.toInt() ?? 0, got?['name'] as String? ?? 'Key $key');
  }

  /// The level of the microphone named [name] in Windows (the default one if none has that name), 0 to 1.
  static Future<double?> micLevel(String? name) async {
    final level = await _call<double>('micLevel', {'name': name ?? ''});
    return level == null || level < 0 ? null : level;
  }

  /// Keeps Windows from turning other apps' sound down while in a voice channel (call before joining).
  static Future<void> dontDuckOtherSounds() => _call('dontDuck');

  /// In a call: runs the app at full speed also while a full-screen game covers its window ([on]), and leaves that to
  /// Windows again after it. Windows 11 otherwise slows covered programs down, and their clock with them.
  static Future<void> fullSpeed(bool on) => _call('fullSpeed', {'on': on});

  /// The id of Windows' default microphone ([input]) or sound output (as the voice engine lists its devices), null
  /// where there's none. The voice engine would otherwise use Windows' *communications* devices (see voice.dart).
  static Future<String?> defaultDeviceId({required bool input}) async {
    final id = await _call<String>('defaultDeviceId', {'input': input ? 1 : 0});
    return id == null || id.isEmpty ? null : id;
  }

  /// The sound output with the id [id] (as the voice engine lists it; null: Windows' default): its form factor as
  /// Windows knows it (3 headphones, 5 headset, 1 speakers, ...; -1 unknown) and its name. Null where it can't be read.
  static Future<(int, String)?> outputDevice(String? id) async {
    final got = await _call<Map<Object?, Object?>>('outputDevice', {'id': id ?? ''});
    if (got == null) return null;
    return ((got['formFactor'] as num?)?.toInt() ?? -1, got['name'] as String? ?? '');
  }

  static Future<Map<String, (int, int)>> textureCounts() async {
    if (!available) return {};
    try {
      final counts = await const MethodChannel('FlutterWebRTC.Method').invokeMapMethod<String, dynamic>('destinovaTextureCounts');
      return {
        for (final entry in counts?.entries ?? const <MapEntry<String, dynamic>>[])
          if (entry.value case [final int received, final int copied]) entry.key: (received, copied),
      };
    } on MissingPluginException {
      return {};
    } on PlatformException {
      return {};
    }
  }

  /// A watched stream is shown small, [width] wide (0: none any more), on a screen of [ratio] pixels a unit: see
  /// ui/small_video.dart.
  static Future<void> smallVideo(double width, double ratio) async {
    if (!available || !width.isFinite) return;
    try {
      await const MethodChannel('FlutterWebRTC.Method')
          .invokeMethod<void>('destinovaSmallVideo', {'pixels': (width * ratio).ceil(), 'box': width.ceil()});
    } on MissingPluginException {
      return; // before the voice engine is there, and in tests
    } on PlatformException {
      return;
    }
  }

  static Future<void> screenSharpen(bool on, {required bool gentle}) =>
      _call('screenSharpen', {'on': on, 'gentle': gentle});

  static Future<void> screenUpscale(bool on) => _call('screenUpscale', {'on': on});

  /// The sound output the call plays on ([id] as the voice engine lists it; null: Windows' default). A whole shared
  /// screen sends the sound of the apps playing there, not this app's (native/flutter_webrtc), so mixers such as
  /// Elgato Wave Link that play your microphone and the call back on another device aren't heard twice.
  static Future<void> screenSoundDevice(String? id) => _call('screenSoundDevice', {'id': id ?? ''});

  /// How your shared screen's pictures are taken, over the last few seconds (native/libwebrtc's screen_loop.h; for the
  /// performance report), null when none is shared.
  static Future<String?> screenCaptureStatus() async {
    final status = await _call<String>('screenCaptureStatus');
    return status == null || status.isEmpty ? null : status;
  }

  /// What a shared screen's sound takes now (which apps; for the performance report), null when none is shared.
  static Future<String?> screenSoundStatus() async {
    final status = await _call<String>('screenSoundStatus');
    return status == null || status.isEmpty ? null : status;
  }

  /// For the performance report: what's playing on each sound output, with each program's own volume; null where
  /// nothing is.
  static Future<String?> soundSessions() async {
    final sessions = await _call<String>('soundSessions');
    return sessions == null || sessions.isEmpty ? null : sessions;
  }

  /// Each time Windows turned other sounds down for a call (or back up) since last asked, and which program did it.
  static Future<List<String>> soundLog() async {
    final lines = await _call<List<Object?>>('soundLog');
    return [for (final line in lines ?? const <Object?>[]) '$line'];
  }

  /// "Run as administrator" (windows/runner/admin.h): [on] the setting, [now] whether the app runs as administrator
  /// right now, [possible] whether this Windows account can open it that way itself. Null where it can't be read.
  static Future<({bool on, bool now, bool possible})?> runAsAdmin() async {
    final state = await _call<Map<Object?, Object?>>('runAsAdmin');
    if (state == null) return null;
    return (on: state['on'] == true, now: state['now'] == true, possible: state['possible'] == true);
  }

  /// Turns it on or off, for the next time the app opens; false when Windows wouldn't take it.
  static Future<bool> setRunAsAdmin(bool on) async => await _call<bool>('setRunAsAdmin', {'on': on}) ?? false;

  /// Windows' own "Communications" setting (what it does to other sounds when a call starts): 0 mutes them, 1 makes
  /// them 80% quieter (Windows' default), 2 50% quieter, 3 does nothing. Null where it can't be read.
  static Future<int?> windowsDucking() => _call<int>('windowsDucking');

  static Future<bool> setWindowsDucking(int setting) async =>
      await _call<bool>('setWindowsDucking', {'setting': setting}) ?? false;

  static Future<bool> setMicLevel(String? name, double level) async =>
      await _call<bool>('setMicLevel', {'name': name ?? '', 'level': level}) ?? false;

  /// How much the app uses now (windows/runner/usage.cpp): read every 2 seconds while asked for. Keys: ready, cpu
  /// (of the whole processor), systemCpu, cores, memoryMb, gpuMemoryMb, gpu (a list of {adapter, engine, percent}).
  /// Throws when the Windows side failed (so the report can say why there are no numbers).
  static Future<Map<Object?, Object?>?> usage({int? receiverPid}) async => available
      ? await _channel.invokeMethod<Map<Object?, Object?>>('usage', {
          'receiverPid': ?receiverPid,
        })
      : null;

  /// Where the app's processor time (per thread) and memory go (windows/runner/usage.cpp, ReadUsageDetail): dearer
  /// than [usage], so only asked for while the performance report records. Null where that can't be read.
  /// Starts the voice plugins (voice_library.dart); the first call only.
  static Future<void> loadVoice() async {
    if (!available) return;
    await _channel.invokeMethod<void>('loadVoice');
  }

  static Future<Map<Object?, Object?>?> usageDetail() async {
    if (!available) return null;
    try {
      return await _channel.invokeMethod<Map<Object?, Object?>>('usageDetail');
    } catch (_) {
      return null;
    }
  }

  /// The Spotify app's window title while it plays a song ("Artist - Song"; windows/runner/games.cpp), else "" (or
  /// null from an app from before this).
  static Future<String?> spotifyTitle() => _call<String>('spotifyTitle');

  /// The other apps with a window open (windows/runner/games.cpp): each one's program path, window title, whether it's
  /// in front or covers its whole screen, and its own name for itself ("" if none). Empty where that can't be read.
  static Future<List<RunningApp>> runningApps() async {
    final got = await _call<List<Object?>>('runningApps');
    return [
      for (final a in got ?? const [])
        if (a is Map)
          (
            path: a['path'] as String? ?? '',
            title: a['title'] as String? ?? '',
            foreground: a['foreground'] == true,
            fullscreen: a['fullscreen'] == true,
            name: a['name'] as String? ?? '',
            game: a['game'] == true,
          ),
    ];
  }

  /// Whether nobody is at the computer (windows/runner/quiet.cpp): how long ago the mouse or keyboard was last used in
  /// any program, whether something covers the screen, and whether the connection is a metered one (null: not known
  /// yet, ask again in a second). Null where that can't be read.
  static Future<({Duration idle, bool fullScreen, bool? metered})?> quietMoment() async {
    final got = await _call<Map<Object?, Object?>>('quietMoment');
    if (got case {'idle': final int idle, 'fullScreen': final bool fullScreen, 'metered': final int metered}) {
      return (idle: Duration(seconds: idle), fullScreen: fullScreen, metered: metered < 0 ? null : metered == 1);
    }
    return null;
  }

  /// The icon of the program at [path], about [size] pixels: its width, height and pixels (blue, green, red, alpha, top
  /// row first). Null when it has none. [window]: the icon its open window shows comes first (an emulator's window
  /// shows the game's icon).
  static Future<(int, int, Uint8List)?> appIcon(String path, int size, {bool window = false}) async {
    final got = await _call<Map<Object?, Object?>>('appIcon', {'path': path, 'size': size, 'window': window});
    final (width, height, pixels) = (got?['width'], got?['height'], got?['pixels']);
    if (width is int && height is int && pixels is Uint8List && width > 0 && pixels.length >= width * height * 4) {
      return (width, height, pixels);
    }
    return null;
  }

  /// The fonts installed on this computer, by family name (windows/runner/fonts.cpp). Empty where they can't be listed.
  static Future<List<String>> installedFonts() async => [
    ...?(await _call<List<Object?>>('installedFonts'))?.whereType<String>(),
  ];

  /// The processor's name and the graphics cards' ({processor, graphicsCards}).
  static Future<Map<Object?, Object?>?> machine() => _call<Map<Object?, Object?>>('machine');
}
