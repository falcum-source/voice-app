import 'package:material_ui/material_ui.dart';

/// Working name. Change it here, in the store listings and in the app id when the real name is picked.
const appName = 'Partyline';

const accent = Color(0xFF8B5CF6);
const speakingGreen = Color(0xFF3BD67F);
const danger = Color(0xFFF0475A);
const railColor = Color(0xFF0E0F14);
const panelColor = Color(0xFF16171D);
const surfaceColor = Color(0xFF1D1E26);
const cardColor = Color(0xFF262833);
const mutedText = Color(0xFF9A9DAE);

ThemeData buildTheme() {
  final scheme = ColorScheme.fromSeed(
    seedColor: accent,
    brightness: Brightness.dark,
  ).copyWith(primary: accent, onPrimary: Colors.white, surface: surfaceColor, error: danger);
  return ThemeData(
    colorScheme: scheme,
    scaffoldBackgroundColor: surfaceColor,
    canvasColor: panelColor,
    dividerColor: Colors.white10,
    appBarTheme: const AppBarTheme(backgroundColor: panelColor, elevation: 0, centerTitle: false),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: railColor,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide.none),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(0, 48),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
    ),
    snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating),
  );
}

/// A round picture with someone's initials, coloured by their name.
class Avatar extends StatelessWidget {
  const Avatar(this.name, {super.key, this.size = 36, this.speaking = false});
  final String name;
  final double size;
  final bool speaking;

  static const _colors = [
    Color(0xFF8B5CF6),
    Color(0xFF3B82F6),
    Color(0xFF10B981),
    Color(0xFFF59E0B),
    Color(0xFFEF4444),
    Color(0xFFEC4899),
    Color(0xFF14B8A6),
  ];

  @override
  Widget build(BuildContext context) {
    final color = _colors[name.codeUnits.fold(0, (a, b) => a + b) % _colors.length];
    final letters = name.trim().isEmpty ? '?' : name.trim().characters.take(2).toString().toUpperCase();
    return AnimatedContainer(
      duration: const Duration(milliseconds: 120),
      width: size,
      height: size,
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: speaking ? speakingGreen : Colors.transparent, width: 2.5),
      ),
      child: CircleAvatar(
        backgroundColor: color,
        child: Text(
          letters,
          style: TextStyle(fontSize: size * 0.34, fontWeight: FontWeight.w700, color: Colors.white),
        ),
      ),
    );
  }
}

void showError(BuildContext context, Object error) {
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error.toString()), backgroundColor: danger));
}

void showMessage(BuildContext context, String message) {
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
}
