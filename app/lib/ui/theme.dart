import 'package:material_ui/material_ui.dart';

import '../avatars.dart';

/// The app's name as people see it.
const appName = 'Destinova';

// The same colours as the dashboard's default look: lime green on near-black greys.
const accent = Color(0xFFC9F569);
const accentInk = Color(0xFF182509); // text and icons on the green
const speakingGreen = Color(0xFFC9F569);
const danger = Color(0xFFF0475A);
const railColor = Color(0xFF111215);
const panelColor = Color(0xFF151619);
const surfaceColor = Color(0xFF191B20);
const cardColor = Color(0xFF22281C);
const mutedText = Color(0xFFB6BBC5);

ThemeData buildTheme() {
  final scheme = ColorScheme.fromSeed(seedColor: accent, brightness: Brightness.dark).copyWith(
    primary: accent,
    onPrimary: accentInk,
    secondaryContainer: cardColor,
    onSecondaryContainer: accent,
    surface: surfaceColor,
    error: danger,
  );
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

/// A round picture: someone's profile picture, or their initials coloured by their name until they set one.
/// Groups ([group] true) always show their initials.
class Avatar extends StatelessWidget {
  const Avatar(this.name, {super.key, this.size = 36, this.speaking = false, this.group = false});
  final String name;
  final double size;
  final bool speaking;
  final bool group;

  static const _colors = [
    Color(0xFF8B5CF6),
    Color(0xFF3B82F6),
    Color(0xFF10B981),
    Color(0xFFF59E0B),
    Color(0xFFEF4444),
    Color(0xFFEC4899),
    Color(0xFF14B8A6),
  ];

  /// The colour someone's picture (and profile card banner) has.
  static Color colorFor(String name) => _colors[name.codeUnits.fold(0, (a, b) => a + b) % _colors.length];

  @override
  Widget build(BuildContext context) {
    final color = colorFor(name);
    final letters = name.trim().isEmpty ? '?' : name.trim().characters.take(2).toString().toUpperCase();
    final initials = CircleAvatar(
      backgroundColor: color,
      child: Text(
        letters,
        style: TextStyle(fontSize: size * 0.34, fontWeight: FontWeight.w700, color: Colors.white),
      ),
    );
    return AnimatedContainer(
      duration: const Duration(milliseconds: 120),
      width: size,
      height: size,
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: speaking ? speakingGreen : Colors.transparent, width: 2.5),
      ),
      child: group || name.trim().isEmpty
          ? initials
          : ValueListenableBuilder(
              valueListenable: Avatars.instance.of(name),
              builder: (context, picture, _) => picture == null
                  ? initials
                  : CircleAvatar(
                      // No colour behind a picture: it would show as a thin ring around its edge.
                      backgroundColor: Colors.transparent,
                      backgroundImage: MemoryImage(picture),
                      onBackgroundImageError: (_, _) {},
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
