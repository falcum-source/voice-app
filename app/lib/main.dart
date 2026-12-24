import 'dart:async';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import 'android_update.dart';
import 'audio_mode.dart';
import 'phone_audio.dart';
import 'background_warning.dart';
import 'calm.dart';
import 'crash_reports.dart';
import 'device_heat.dart';
import 'freeze_watch.dart';
import 'graphics_cache.dart';
import 'incoming_links.dart';
import 'idle.dart';
import 'l10n/flutter_texts.dart';
import 'l10n/language.dart';
import 'perf_context.dart' show OpeningsObserver;
import 'picked_files.dart';
import 'quiet_update.dart';
import 'sound_files.dart';
import 'sounds.dart';
import 'start_time.dart';
import 'start_with_windows.dart';
import 'state.dart';
import 'updater.dart';
import 'voice_library.dart';
import 'web_address.dart';
import 'webrtc_library.dart';
import 'ui/pc_pip.dart';
import 'ui/alone_popup.dart';
import 'ui/app_logo.dart';
import 'ui/app_links.dart' show OpenInAppBar, offerStartLinkInApp;
import 'ui/auth_screen.dart';
import 'ui/beta_cards_view.dart' show showBetaThanks;
import 'ui/call_banner.dart';
import 'ui/screen_share.dart' show FullScreenControls;
import 'ui/server_update_banner.dart';
import 'ui/message_search.dart' show DoubleTapReply;
import 'ui/download_screen.dart';
import 'ui/game_overlay.dart';
import 'ui/home_screen.dart';
import 'ui/middle_click_scroll.dart';
import 'ui/mini_player.dart';
import 'ui/snowfall.dart';
import 'memory_trim.dart';
import 'ui/phone_audio_sheet.dart' as phone_sheet;
import 'ui/theme.dart';
import 'ui/update_check.dart';
import 'ui/voice_view.dart' show openCurrentCall;
import 'ui/cursors.dart';
import 'ui/launch_wave.dart';
import 'ui/window_active.dart';
import 'ui/window_frame.dart';

Future<void> main(List<String> args) async {
  StartTime.begin(args);
  // Windows: frames the app draws by itself come at most 60 times a second, not at the screen's 144 or 240.
  PacedBinding.ensureInitialized();
  // Pictures already drawn are kept decoded for when they show again; Flutter keeps up to 100 MB of them. Less is
  // plenty (they're decoded at the size they're shown), and the app's memory stays lower.
  PaintingBinding.instance.imageCache.maximumSizeBytes = 40 << 20;
  // Windows: the drawing's own cache kept smaller too (graphics_cache.dart).
  GraphicsCache.start();
  // Invite and friend links that opened the app (kept until the home screen takes them, see incoming_links.dart).
  IncomingLinks.instance.start(server: builtInServer);
  // Phones: how hot the device is; the app does less while it's hot (device_heat.dart).
  DeviceHeat.start();
  // Windows and phones adjust media caches for visibility and memory pressure.
  MemoryTrim.start();
  // The chimes play from the same files in every run (sound_files.dart).
  keepSoundFiles();
  // Installers must come from the release channel baked into this copy. A custom chat server
  // selected on the sign-in screen only provides the chat API.
  const server = builtInServer;
  StartCheck? check;
  // On the website, right-click opens the app's own menus (a message's reactions and actions, a room's options)
  // instead of the browser's.
  // Start the shared preferences read during platform setup. Appearance still
  // applies window effects only after the native window is ready.
  await Future.wait<void>([
    if (kIsWeb) BrowserContextMenu.disableContextMenu(),
    setUpWindow(),
    SharedPreferences.getInstance().then(AppLanguage.instance.load),
    // The Windows app looks for an update only on its first start after the computer starts (or someone signs in to
    // Windows), not each time it's closed and opened again; Check for updates in the tray icon's menu does it any time.
    // Asked before anything else, as the app waits for the answer.
    if (hasCustomTitleBar && canAutoUpdate)
      SharedPreferences.getInstance().then((prefs) {
        if (firstStartThisSession(prefs, args)) check = StartCheck(() => findUpdate(server));
      }),
  ]);
  await Appearance.instance.load();
  // The Windows app's window and tray icon, and the website's tab icon, in the appearance's colours (app_logo.dart).
  AppIconSync.start();
  // The Windows app and the website: the cursor set picked in Settings (cursors.dart).
  await CursorStyle.instance.load();
  if (!hasCustomTitleBar) return launch(await prepare());
  final asked = check;
  // The Windows app: gets ready while it waits for whether there's a newer version. A newer version is installed first
  // (like Discord); otherwise the app opens as soon as the answer comes.
  runApp(UpdateScreen(checking: asked != null));
  final preparing = prepare();
  if (asked == null) return launch(await preparing);
  asked.opensAfter(preparing);
  AvailableUpdate? update;
  try {
    update = await asked.answer;
    await recordUpdateCheck(await SharedPreferences.getInstance(), args);
    // The installer that brought this version isn't needed any more.
    if (update == null) unawaited(clearDownloadedUpdate());
  } catch (e) {
    debugPrint('Update check failed: $e');
  }
  StartTime.updateCheck = asked.took;
  StartTime.updateWait = asked.waited;
  if (update != null) {
    // The website's download page, for when the update gets stuck.
    final site = Uri.parse(server.endsWith('/') ? server : '$server/').resolve('/download');
    runApp(UpdateScreen(
      key: ValueKey(update.version),
      update: update,
      downloadPage: site,
      onFailed: () async => launch(await preparing),
    ));
    return;
  }
  return launch(await preparing);
}

/// Everything the app needs before it opens (quick: signed in, it opens on what was saved and loads the rest after).
Future<AppState> prepare() async {
  final state = await AppState.load();
  FullScreenControls.init(state.prefs);
  DoubleTapReply.init(state.prefs);
  VoiceLibrary.gameAudio = state.gameAudio;
  Future<void> engine() async {
    // Independent players. Both must finish before WebRTC sets the audio mode.
    await Future.wait([Sounds.instance.init(), state.roomSounds.init()]);
    // The Windows app starts it with the voice library, when voice is first needed (voice_library.dart).
    if (VoiceLibrary.loaded) await startAudioEngine(gameAudio: state.gameAudio);
  }
  if (isPhone) {
    // Alerts must be ready for incoming calls. Room sounds can initialize
    // alongside the first frame, WebRTC once the app has opened (and no page
    // moves). Joining and warm-up await both.
    gameAudioAtStart = state.gameAudio;
    await Sounds.instance.init();
    audioEngineReady = () async {
      await state.roomSounds.init();
      await untilOpened(() => state.opening || Calm.moving);
      await startAudioEngine(gameAudio: gameAudioAtStart);
      state.voice.followDevices();
    }();
  } else if (kIsWeb) {
    await engine();
  } else {
    // Computers: the app shows first and the voice engine (loading WebRTC, its audio devices and threads) gets ready
    // straight after; joining voice waits for it (audioEngineReady).
    final ready = Completer<void>();
    audioEngineReady = ready.future;
    // After the first frame, or in 2 seconds if none comes (an app started hidden, in the tray).
    var started = false;
    void start() {
      if (started) return;
      started = true;
      unawaited(engine().whenComplete(ready.complete));
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => start());
    Timer(const Duration(seconds: 2), start);
  }
  return state;
}

Future<void> launch(AppState state) async {
  if (hasCustomTitleBar) await openMainWindow();
  hangUpOnExit(state);
  watchWindowActive();
  watchIdle(state);
  state.activityWatch.start();
  Appearance.instance.addListener(state.alerts.refreshTitle);
  final app = DestinovaApp(state);
  if (GameOverlay.available) {
    // Windows: the main window's view, and the in-game chat's own window while it's open.
    runWidget(GameChatViews(app: app, chat: (_) => GameChatApp(state)));
  } else {
    runApp(app);
  }
  // How long the app took to open (performance report): its first screen, then what you see once signed in.
  WidgetsBinding.instance.addPostFrameCallback((_) {
    StartTime.shown();
    if (!state.starting) return StartTime.ready();
    void loaded() {
      if (state.starting) return;
      state.removeListener(loaded);
      StartTime.ready();
    }
    state.addListener(loaded);
  });
  // A test Windows app started with its trial WebRTC library: it got this far, so the next start may use it again.
  Timer(const Duration(seconds: 10), WebRtcLibrary.confirmStarted);
  // Copies of chosen videos and other leftovers of earlier runs go once the app isn't busy opening any more.
  if (!kIsWeb) Timer(const Duration(minutes: 1), sweepTemporaryFiles);
  // Windows: if it's set to open when Windows starts, the entry points at this copy of the app.
  refreshStartWithWindows();
  // Windows: "Check for updates" in the tray icon's menu.
  if (hasCustomTitleBar) CloseToTray.setCheckUpdates(app.checkForUpdates);
  // Windows: fetches an update while nobody is at the computer, for the next start to install.
  fetchUpdatesQuietly(state);
  // Windows: who's in your call, over the game you're playing.
  GameOverlay.instance.start(state.prefs, state.voice);
  // Windows: its shortcut opens your messages over the game.
  state.voice.onChatKey = () {
    if (state.signedIn) unawaited(GameChat.instance.toggle());
  };
  // Alone in voice for 5 minutes: "Still there?" a minute before, and why you left afterwards.
  state.voice
    ..onAloneWarning = app.askStillThere
    ..onLeftAlone = app.tellLeftAlone;
  // Phones: a Bluetooth headset (not AirPods) in voice asks whether to use its microphone or the phone's.
  if (isPhone) PhoneAudio.instance.onBluetoothMicQuestion = app.askBluetoothMic;
  // Android: says so when voice stopped in the background because Android limits the app there.
  watchBackgroundLimits(state, app.showBackgroundLimitWarning);
  // Windows: a freeze is written down with where it was stuck (freeze_watch.dart), sent like a crash.
  FreezeWatch.start();
  // Android and Windows: if the app closed unexpectedly last time, sends the report to us and keeps it (Settings, "Last
  // crash report"). Android says so with the report to copy; Windows sends it quietly, as a restart or shutdown of the
  // computer can look like a crash there.
  unawaited(CrashReports.check(state.prefs, state.api).then((report) {
    if (report != null && defaultTargetPlatform != TargetPlatform.windows) app.showCrash(report);
  }));
  // Android only asks for permission to install updates when the person chooses Install.
  unawaited(checkForAndroidUpdate(
    builtInServer,
    app.showUpdate,
    onOldApp: app.askToRemoveOldApp,
    openedFromNotification: () async => await state.alerts.openedFromNotification() || await state.push.openedFromNotification(),
    loaded: canUpdateInBackground ? firstLoad(state, () => state.starting) : null,
  ));
  // The website opened with an invite or friend link on a Windows PC: offers it to the Windows app, like Discord.
  if (kIsWeb) offerStartLinkInApp();
  // destinovacall.com/download opens straight on the download page, signed in or not.
  if (kIsWeb && Uri.base.path == '/download') {
    WidgetsBinding.instance.addPostFrameCallback((_) => app.openDownloads());
  }
}

/// Shown while the Windows app starts: its icon, and when there's a newer version, its download (then it installs).
class UpdateScreen extends StatelessWidget {
  const UpdateScreen({
    super.key,
    this.checking = false,
    this.update,
    this.downloadPage,
    this.onFailed,
    this.download = downloadUpdate,
    this.install = runUpdate,
  });
  final UpdateDownload download;
  final Future<void> Function(String) install;
  final bool checking;
  final AvailableUpdate? update;

  /// The website's download page (destinovacall.com/download), offered when the update gets stuck.
  final Uri? downloadPage;

  /// The update couldn't be installed (offline, damaged download…): open this version instead.
  final Future<void> Function()? onFailed;

  // Keep the theme, glass and seasonal effects outside download progress rebuilds.
  @override
  Widget build(BuildContext context) => _Restyle(
    builder: (_) => MaterialApp(
      locale: AppLanguage.instance.value,
      supportedLocales: AppLanguage.names.keys,
      localizationsDelegates: localizationsDelegates,
      debugShowCheckedModeBanner: false,
      theme: buildTheme(),
      themeAnimationCurve: Motion.resize,
      scrollBehavior: const AppScrollBehavior(),
      builder: (context, child) => DestinovaApp._sized(
        context,
        SeasonalOverlay(child: AppBackground(child: child!)),
      ),
      home: _LauncherBody(this),
    ),
  );
}

class _LauncherBody extends StatefulWidget {
  const _LauncherBody(this.screen);
  final UpdateScreen screen;

  @override
  State<_LauncherBody> createState() => _LauncherBodyState();
}

class _LauncherBodyState extends State<_LauncherBody> {
  UpdateScreen get screen => widget.screen;
  double? progress;

  /// The download hasn't moved for a while (or gave up): says to get the update from the website instead.
  bool stuck = false;

  /// The download gave up: the person chooses between the website and this version.
  bool failed = false;
  bool continuing = false;
  bool installing = false;
  Timer? _watch;
  double? _seen;

  @override
  void initState() {
    super.initState();
    if (screen.update != null) {
      unawaited(run(screen.update!));
      // Every 15 seconds: no new bytes since the last look means it's stuck (some networks stall big downloads).
      _watch = Timer.periodic(const Duration(seconds: 15), (_) {
        if (!mounted) return;
        if (progress == _seen && !stuck) setState(() => stuck = true);
        _seen = progress;
      });
    }
  }

  @override
  void dispose() {
    _watch?.cancel();
    super.dispose();
  }

  Future<void> _continue() async {
    if (!mounted || continuing || installing) return;
    _watch?.cancel();
    setState(() => continuing = true);
    await screen.onFailed?.call();
  }

  Future<void> run(AvailableUpdate update) async {
    // Keep the stall detector precise, but rebuild only for visible changes.
    try {
      final path = await screen.download(update, (p) {
        if (!mounted || continuing) return;
        final changed = (progress == null || (progress! * 100).floor() != (p * 100).floor());
        progress = p;
        if (changed || stuck) setState(() => stuck = false);
      });
      if (!mounted || continuing) return;
      if (path != null) {
        _watch?.cancel();
        setState(() {
          installing = true;
          stuck = false;
        });
        await WidgetsBinding.instance.endOfFrame;
        await screen.install(path);
        return;
      }
    } catch (e) {
      debugPrint('Update failed: $e');
    }
    _watch?.cancel();
    if (!mounted || continuing) return;
    installing = false;
    if (screen.downloadPage == null) return _continue();
    setState(() => failed = stuck = true);
  }

  Future<void> _openWebsite() async {
    try {
      if (await launchUrl(screen.downloadPage!, mode: LaunchMode.externalApplication)) return;
    } catch (_) {}
    if (mounted) setState(() => openFailed = true);
  }

  bool openFailed = false;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: railColor,
      body: Stack(
        children: [
          Positioned.fill(
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 36),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (!stuck) ...[
                      const AppLogo(size: 66),
                      const SizedBox(height: 16),
                    ],
                    const Text(appName, style: TextStyle(fontSize: 23, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 12),
                    if (!failed) LaunchWave(progress: installing ? 1 : progress),
                    const SizedBox(height: 10),
                    Text(
                      continuing ? context.l10n.openingApp(appName) : failed ? context.l10n.updateFailed
                        : installing ? context.l10n.installUpdate
                        : screen.update != null ? context.l10n.fetchUpdate(screen.update!.version)
                        : screen.checking ? context.l10n.checkUpdates : context.l10n.launching,
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: mutedText),
                    ),
                    if (!continuing && !failed && !installing && progress != null)
                      Text('${(progress! * 100).floor()}%', style: TextStyle(color: accent)),
                    if (stuck && !continuing && !installing && screen.downloadPage != null) ...[
                      const SizedBox(height: 22),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 380),
                        child: SelectableText(
                          openFailed ? '${context.l10n.copyAddress}\n${screen.downloadPage}'
                              : failed ? context.l10n.updateOptions
                              : context.l10n.updateStuck(appName),
                          textAlign: TextAlign.center,
                        ),
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 10,
                        runSpacing: 10,
                        alignment: WrapAlignment.center,
                        children: [
                          FilledButton.icon(
                            onPressed: _openWebsite,
                            icon: const Icon(Icons.open_in_new, size: 18),
                            label: Text(context.l10n.downloadPage),
                          ),
                          if (screen.onFailed != null)
                            OutlinedButton(onPressed: _continue, child: Text(context.l10n.keepVersion)),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
          const Align(alignment: Alignment.topCenter, child: LauncherControls()),
        ],
      ),
    );
  }
}

class DestinovaApp extends StatelessWidget {
  DestinovaApp(this.state, {super.key}) {
    state.onSessionEnded = () {
      if (GameOverlay.available) unawaited(GameChat.instance.endSession());
      _navigator.currentState?.popUntil((route) => route.isFirst);
    };
    state.onBetaThanks = _thankBetaTester;
    state.onNotice = (title, message) => _popUp(
      (context) => showAppDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(title),
          content: message.isEmpty ? null : SelectableText(message),
          actions: [FilledButton(onPressed: () => Navigator.pop(context), child: const Text('OK'))],
        ),
      ),
    );
  }
  final AppState state;
  final _navigator = GlobalKey<NavigatorState>();
  final _observers = <NavigatorObserver>[OpeningsObserver(), Calm()];

  /// Opens a popup after the next frame, and asks for that frame: nothing else may be drawing one.
  void _popUp(Future<void> Function(BuildContext context) show) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final context = _navigator.currentState?.overlay?.context;
      if (context != null) unawaited(show(context));
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  /// Beta testers: "Thanks for testing", with their free cards (state.betaThanksDue). False while there's no page to
  /// show it on yet (it's asked again when the shop next loads).
  bool _thankBetaTester() {
    if (_navigator.currentState?.overlay?.context == null) return false;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final context = _navigator.currentState?.overlay?.context;
      if (context != null) unawaited(showBetaThanks(context));
    });
    WidgetsBinding.instance.ensureVisualUpdate();
    return true;
  }

  void showCrash(String report) => WidgetsBinding.instance.addPostFrameCallback((_) {
    final context = _navigator.currentState?.overlay?.context;
    if (context != null) unawaited(showCrashReport(context, report));
  });

  void showUpdate(AvailableUpdate update, String path) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final context = _navigator.currentState?.overlay?.context;
      if (context != null) unawaited(showAndroidUpdate(context, update, path));
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  /// Windows: "Check for updates" from the tray icon's menu (one at a time).
  void checkForUpdates() {
    final context = _navigator.currentState?.overlay?.context;
    if (context == null || _checkingUpdates) return;
    _checkingUpdates = true;
    unawaited(checkForUpdatesNow(context, state).whenComplete(() => _checkingUpdates = false));
  }

  static bool _checkingUpdates = false;

  void askStillThere() => _popUp((context) => showStillThere(context, state.voice));

  void askBluetoothMic(PhoneAudioDevice mic) => WidgetsBinding.instance.addPostFrameCallback((_) {
    final context = _navigator.currentState?.overlay?.context;
    if (context != null) unawaited(phone_sheet.askBluetoothMic(context, mic));
  });

  void tellLeftAlone() => _popUp(showLeftAlone);

  void showBackgroundLimitWarning() => WidgetsBinding.instance.addPostFrameCallback((_) {
    final context = _navigator.currentState?.overlay?.context;
    if (context != null) unawaited(askToLiftBackgroundLimit(context));
  });

  void askToRemoveOldApp() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final context = _navigator.currentState?.overlay?.context;
      if (context != null) unawaited(showRemoveOldApp(context));
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  /// Opens the download page, with its own address (…/download) in the address bar while it's open, to share.
  void openDownloads() {
    replaceWebAddress('/download');
    _navigator.currentState
        ?.push(MaterialPageRoute<void>(builder: (_) => const DownloadScreen()))
        .whenComplete(() => replaceWebAddress('/app'));
  }

  // Over every page: the stream you watch while you're away from the call (draggable), and "… is calling".
  Widget _withCalls(Widget page) =>
      Stack(children: [
        page,
        MiniPlayer(state, onOpen: _openCall),
        IncomingCallBanner(state),
        ServerUpdateBanner(state.serverUpdate),
      ]);

  /// Back to the call from anywhere: pages opened on top close first.
  void _openCall() {
    final navigator = _navigator.currentState;
    if (navigator == null) return;
    navigator.popUntil((route) => route.isFirst);
    final context = navigator.context;
    if (context.mounted) openCurrentCall(context, state);
  }

  @override
  Widget build(BuildContext context) {
    SeasonalOverlay.sharingScreen = () => state.voice.sharingScreen;
    pagesOverlay = () => _navigator.currentState?.overlay;
    return AppScope(
      state: state,
      child: _Restyle(builder: (context) => MaterialApp(
        title: appName,
        navigatorKey: _navigator,
        navigatorObservers: _observers,
        locale: AppLanguage.instance.value,
        supportedLocales: AppLanguage.names.keys,
        localizationsDelegates: localizationsDelegates,
        debugShowCheckedModeBanner: false,
        theme: buildTheme(),
        themeAnimationCurve: Motion.resize,
        scrollBehavior: const AppScrollBehavior(),
        // On the website, a bar along the top offers the apps until it's closed.
        // The "… is calling" popup sits above every page.
        // Nothing flies from one page to the next here, but Flutter looks for what could whenever a page opens or closes:
        // through all of both pages, in the frame you wait for after a tap. And it built a new page out of sight first,
        // which left painting it to the next frame, the first one that moves.
        builder: (context, child) => HeroControllerScope.none(child: _sized(context, MiddleClickScroll(child: SeasonalOverlay(child: AppBackground(child: !kIsWeb
            ? PcPipHost(state, child: WindowFrame(child: _withCalls(child!)))
            : ListenableBuilder(
                listenable: state,
                builder: (context, _) => OverlayHost(child: Column(
                  children: [
                    const MotionSize(child: OpenInAppBar()),
                    MotionSize(
                      child: state.downloadBarClosed
                          ? null
                          : DownloadBar(onOpen: openDownloads, onClose: state.closeDownloadBar),
                    ),
                    Expanded(child: _withCalls(child!)),
                  ],
                )),
              )))))),
        home: ListenableBuilder(
          listenable: state,
          builder: (context, _) {
            if (state.signedIn || (!state.starting && !state.reconnecting)) {
              return MotionIn(
                change: state.signedIn,
                onMount: false,
                fade: !Appearance.instance.glassy,
                child: state.signedIn ? const HomeScreen() : const AuthScreen(),
              );
            }
            // A saved session with no cached profile: give feedback immediately
            // instead of leaving the startup screen up for a network timeout.
            return Scaffold(
              body: SafeArea(
                child: Center(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const AppLogo(size: 48),
                        const SizedBox(height: 20),
                        if (state.reconnecting) ...[
                          Text(state.connectionHint ?? context.l10n.unreachable, textAlign: TextAlign.center),
                          const SizedBox(height: 12),
                          FilledButton.icon(
                            onPressed: state.retryConnection,
                            icon: const Icon(Icons.refresh),
                            label: Text(context.l10n.retry),
                          ),
                          TextButton(onPressed: state.signOut, child: Text(context.l10n.signOut)),
                        ] else
                          CircularProgressIndicator(semanticsLabel: context.l10n.restoring),
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      )),
    );
  }

  // The text size chosen in Settings → Appearance, on top of the one set for the whole phone or PC.
  // Preserve the system's reduced-motion preference when effects are allowed.
  static Widget _sized(BuildContext context, Widget child) => ValueListenableBuilder<int>(
    valueListenable: DeviceHeat.state,
    child: child,
    builder: (context, _, child) {
      final scale = Appearance.instance.textScale;
      final hot = DeviceHeat.pauseEffects;
      // Keep the same widget tree when heat changes so the current page keeps its state.
      final media = MediaQuery.of(context);
      return MediaQuery(
        data: media.copyWith(
          textScaler: scale == 1 ? null : TextScaler.linear(media.textScaler.scale(16) / 16 * scale),
          disableAnimations: hot ? true : null,
        ),
        child: child!,
      );
    },
  );
}

/// Builds the app again whenever its appearance changes, every screen included: their colours come from the
/// variables in theme.dart, which only take effect when a widget builds.
class _Restyle extends StatefulWidget {
  const _Restyle({required this.builder});
  final WidgetBuilder builder;
  @override
  State<_Restyle> createState() => _RestyleState();
}

class _RestyleState extends State<_Restyle> {
  @override
  void initState() {
    super.initState();
    Appearance.instance.addListener(_changed);
    AppLanguage.instance.addListener(_languageChanged);
  }

  @override
  void dispose() {
    Appearance.instance.removeListener(_changed);
    AppLanguage.instance.removeListener(_languageChanged);
    super.dispose();
  }

  // MaterialApp updates every route that depends on Localizations.
  void _languageChanged() => setState(() {});

  void _changed() {
    setState(() {});
    void rebuild(Element element) {
      element.markNeedsBuild();
      element.visitChildren(rebuild);
    }
    (context as Element).visitChildren(rebuild);
  }

  @override
  Widget build(BuildContext context) => widget.builder(context);
}

/// Gives every screen access to the app state.
/// The in-game chat's own window (ui/game_overlay.dart): the same app (its state, look and text size), only its box.
class GameChatApp extends StatelessWidget {
  const GameChatApp(this.state, {super.key});
  final AppState state;

  @override
  Widget build(BuildContext context) => AppScope(
    state: state,
    child: _Restyle(builder: (context) => MaterialApp(
      locale: AppLanguage.instance.value,
      supportedLocales: AppLanguage.names.keys,
      localizationsDelegates: localizationsDelegates,
      debugShowCheckedModeBanner: false,
      theme: buildTheme(),
      themeAnimationCurve: Motion.resize,
      scrollBehavior: const AppScrollBehavior(),
      builder: (context, child) => DestinovaApp._sized(context, child!),
      home: const GameChatBox(),
    )),
  );
}

class AppScope extends InheritedWidget {
  const AppScope({super.key, required this.state, required super.child});
  final AppState state;
  static AppState of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<AppScope>()!.state;
  @override
  bool updateShouldNotify(AppScope old) => old.state != state;
}

/// End activity and hang up when the app quits. Hiding in the Windows tray keeps both running.
void hangUpOnExit(AppState state) {
  unawaited(runBeforeWindowCloses(state.prefs, state.prepareForExit));
  AppLifecycleListener(
    onExitRequested: () async {
      await state.prepareForExit();
      return AppExitResponse.exit;
    },
    onDetach: () => unawaited(state.prepareForExit()),
  );
  // iPhone and iPad: the app's window was closed (swiped away, or iPadOS closed it); the app quits once this answers
  // (ios/Runner/SceneDelegate.swift).
  if (isIOS) {
    const MethodChannel('destinova/closing').setMethodCallHandler((call) async {
      if (call.method == 'closing') await state.prepareForExit();
      return true;
    });
  }
}
