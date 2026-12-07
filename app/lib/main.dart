import 'package:material_ui/material_ui.dart';

import 'audio_mode.dart';
import 'state.dart';
import 'ui/auth_screen.dart';
import 'ui/home_screen.dart';
import 'ui/theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final state = await AppState.load();
  await startAudioEngine(gameAudio: state.gameAudio);
  runApp(DestinovaApp(state));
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
