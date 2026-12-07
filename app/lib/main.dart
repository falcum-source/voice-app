import 'dart:async';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'package:shared_preferences/shared_preferences.dart';

import 'audio_mode.dart';
import 'sounds.dart';
import 'state.dart';
import 'updater.dart';
import 'web_address.dart';
import 'ui/auth_screen.dart';
import 'ui/call_banner.dart';
import 'ui/download_screen.dart';
import 'ui/home_screen.dart';
import 'ui/theme.dart';
import 'ui/window_frame.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // On the website, right-click opens the app's own menus (a message's reactions and actions, a room's options)
  // instead of the browser's.
  if (kIsWeb) await BrowserContextMenu.disableContextMenu();
  await setUpWindow();
  await Appearance.instance.load();
  if (!canAutoUpdate) return launch(await prepare());
  // The Windows app: asks whether there's a newer version while it gets ready, at the same time. The answer
  // normally comes at once: a newer version is installed first (like Discord), else the app opens. If the server is
  // slow to answer, the app opens anyway, and a newer version found later is downloaded quietly and offered with a
  // "Restart" bar (never closing the app on its own, for example during a call).
  runApp(const UpdateScreen());
  final server = (await SharedPreferences.getInstance()).getString('server') ?? builtInServer;
  var answered = false;
  final checking = findUpdate(server).whenComplete(() => answered = true);
  final preparing = prepare();
  await Future.any([checking, Future<void>.delayed(const Duration(milliseconds: 1500))]);
  if (answered) {
    final update = await checking;
    if (update != null) {
      runApp(UpdateScreen(key: ValueKey(update.version), update: update, onFailed: () async => launch(await preparing)));
      return;
    }
    return launch(await preparing);
  }
  final state = await preparing;
  launch(state);
  final update = await checking;
  if (update == null) return;
  try {
    final path = await downloadUpdate(update);
    if (path != null) state.updateDownloaded(update.version, path);
  } catch (e) {
    debugPrint('Update download failed: $e'); // the next start tries again
  }
}

/// Everything the app needs before it opens (quick: signed in, it opens on what was saved and loads the rest after).
Future<AppState> prepare() async {
  final state = await AppState.load();
  await Sounds.instance.init(); // before the audio engine, whose settings must win
  await startAudioEngine(gameAudio: state.gameAudio);
  return state;
}

void launch(AppState state) {
  hangUpOnExit(state);
  Appearance.instance.addListener(state.alerts.refreshTitle);
  final app = DestinovaApp(state);
  runApp(app);
  // destinovacall.com/download opens straight on the download page, signed in or not.
  if (kIsWeb && Uri.base.path == '/download') {
    WidgetsBinding.instance.addPostFrameCallback((_) => app.openDownloads());
  }
}

/// Shown while the Windows app starts: its icon, and when there's a newer version, its download (then it installs).
class UpdateScreen extends StatefulWidget {
  const UpdateScreen({super.key, this.update, this.onFailed});
  final AvailableUpdate? update;

  /// The update couldn't be installed (offline, damaged download…): open this version instead.
  final Future<void> Function()? onFailed;
  @override
  State<UpdateScreen> createState() => _UpdateScreenState();
}

class _UpdateScreenState extends State<UpdateScreen> {
  double? progress;

  @override
  void initState() {
    super.initState();
    if (widget.update != null) unawaited(run(widget.update!));
  }

  Future<void> run(AvailableUpdate update) async {
    setState(() => progress = 0);
    try {
      final path = await downloadUpdate(update, (p) {
        if (mounted) setState(() => progress = p);
      });
      if (path != null) await runUpdate(path);
    } catch (e) {
      debugPrint('Update failed: $e');
    }
    await widget.onFailed?.call();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: buildTheme(),
      builder: (context, child) => WindowFrame(child: child!),
      home: Scaffold(
        backgroundColor: railColor,
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Image.asset('assets/icon/icon_rounded.png', width: 88, height: 88),
              if (widget.update case final update?) ...[
                const SizedBox(height: 24),
                Text('Downloading update ${update.version}…', style: const TextStyle(color: mutedText)),
                const SizedBox(height: 14),
                SizedBox(
                  width: 220,
                  child: LinearProgressIndicator(value: progress, color: accent, backgroundColor: cardColor),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class DestinovaApp extends StatelessWidget {
  DestinovaApp(this.state, {super.key});
  final AppState state;
  final _navigator = GlobalKey<NavigatorState>();

  /// Opens the download page, with its own address (…/download) in the address bar while it's open, to share.
  void openDownloads() {
    replaceWebAddress('/download');
    _navigator.currentState
        ?.push(MaterialPageRoute<void>(builder: (_) => const DownloadScreen()))
        .whenComplete(() => replaceWebAddress('/'));
  }

  Widget _withCalls(Widget page) => Stack(children: [page, IncomingCallBanner(state)]);

  @override
  Widget build(BuildContext context) {
    return AppScope(
      state: state,
      child: _Restyle(builder: (context) => MaterialApp(
        title: appName,
        navigatorKey: _navigator,
        debugShowCheckedModeBanner: false,
        theme: buildTheme(),
        // On the website, a bar along the top offers the apps until it's closed.
        // The "… is calling" popup sits above every page.
        builder: (context, child) => _sized(context, AppBackground(child: !kIsWeb
            ? WindowFrame(
                child: ListenableBuilder(
                  listenable: state,
                  builder: (context, _) => Column(
                    children: [
                      // A newer version, downloaded in the background: installs when you restart.
                      if (state.updateReady case final version?)
                        UpdateBar(version: version, onRestart: state.restartToUpdate),
                      Expanded(child: _withCalls(child!)),
                    ],
                  ),
                ),
              )
            : ListenableBuilder(
                listenable: state,
                builder: (context, _) => OverlayHost(child: Column(
                  children: [
                    if (!state.downloadBarClosed)
                      DownloadBar(
                        onOpen: openDownloads,
                        onClose: state.closeDownloadBar,
                      ),
                    Expanded(child: _withCalls(child!)),
                  ],
                )),
              ))),
        home: ListenableBuilder(
          listenable: state,
          builder: (context, _) => state.signedIn ? const HomeScreen() : const AuthScreen(),
        ),
      )),
    );
  }

  // The text size chosen in Settings → Appearance, on top of the one set for the whole phone or PC.
  static Widget _sized(BuildContext context, Widget child) {
    final scale = Appearance.instance.textScale;
    if (scale == 1) return child;
    final media = MediaQuery.of(context);
    return MediaQuery(
      data: media.copyWith(textScaler: TextScaler.linear(media.textScaler.scale(16) / 16 * scale)),
      child: child,
    );
  }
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
  }

  @override
  void dispose() {
    Appearance.instance.removeListener(_changed);
    super.dispose();
  }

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
class AppScope extends InheritedWidget {
  const AppScope({super.key, required this.state, required super.child});
  final AppState state;
  static AppState of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<AppScope>()!.state;
  @override
  bool updateShouldNotify(AppScope old) => old.state != state;
}

/// Hangs up voice when the app closes, so you don't stay in the room for everyone else:
/// the Windows close button, quitting on Mac/Linux, and the phone app being closed.
void hangUpOnExit(AppState state) {
  unawaited(runBeforeWindowCloses(state.leaveVoiceBeforeExit));
  AppLifecycleListener(
    onExitRequested: () async {
      await state.leaveVoiceBeforeExit();
      return AppExitResponse.exit;
    },
    onDetach: () => unawaited(state.leaveVoiceBeforeExit()),
  );
}
