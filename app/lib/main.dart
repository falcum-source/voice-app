import 'package:material_ui/material_ui.dart';

import 'package:shared_preferences/shared_preferences.dart';

import 'audio_mode.dart';
import 'state.dart';
import 'updater.dart';
import 'ui/auth_screen.dart';
import 'ui/home_screen.dart';
import 'ui/theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (canAutoUpdate) {
    final server = (await SharedPreferences.getInstance()).getString('server') ?? builtInServer;
    runApp(UpdateScreen(server: server, onUpToDate: start));
  } else {
    await start();
  }
}

Future<void> start() async {
  final state = await AppState.load();
  await startAudioEngine(gameAudio: state.gameAudio);
  runApp(DestinovaApp(state));
}

/// Shown for a moment when the Windows app starts: checks for a newer version and installs it first, like Discord.
class UpdateScreen extends StatefulWidget {
  const UpdateScreen({super.key, required this.server, required this.onUpToDate});
  final String server;
  final Future<void> Function() onUpToDate;
  @override
  State<UpdateScreen> createState() => _UpdateScreenState();
}

class _UpdateScreenState extends State<UpdateScreen> {
  String status = 'Checking for updates…';
  double? progress;

  @override
  void initState() {
    super.initState();
    run();
  }

  Future<void> run() async {
    final update = await findUpdate(widget.server);
    if (update != null) {
      setState(() {
        status = 'Downloading update ${update.version}…';
        progress = 0;
      });
      try {
        await installUpdate(update, (p) {
          if (mounted) setState(() => progress = p);
        });
      } catch (e) {
        // Couldn't update (offline, damaged download…): open this version instead.
        debugPrint('Update failed: $e');
      }
    }
    await widget.onUpToDate();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: buildTheme(),
      home: Scaffold(
        backgroundColor: railColor,
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Image.asset('assets/icon/icon.png', width: 88, height: 88),
              const SizedBox(height: 24),
              Text(status, style: const TextStyle(color: mutedText)),
              const SizedBox(height: 14),
              SizedBox(width: 220, child: LinearProgressIndicator(value: progress, color: accent, backgroundColor: cardColor)),
            ],
          ),
        ),
      ),
    );
  }
}

class DestinovaApp extends StatelessWidget {
  const DestinovaApp(this.state, {super.key});
  final AppState state;

  @override
  Widget build(BuildContext context) {
    return AppScope(
      state: state,
      child: MaterialApp(
        title: appName,
        debugShowCheckedModeBanner: false,
        theme: buildTheme(),
        home: ListenableBuilder(listenable: state, builder: (context, _) => state.signedIn ? const HomeScreen() : const AuthScreen()),
      ),
    );
  }
}

/// Gives every screen access to the app state.
class AppScope extends InheritedWidget {
  const AppScope({super.key, required this.state, required super.child});
  final AppState state;
  static AppState of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<AppScope>()!.state;
  @override
  bool updateShouldNotify(AppScope old) => old.state != state;
}
