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
const dialogColor = Color(0xFF1E2026); // dialogs, menus and sheets
const lineColor = Color(0x14FFFFFF); // thin borders around them

ThemeData buildTheme() {
  final scheme = ColorScheme.fromSeed(seedColor: accent, brightness: Brightness.dark).copyWith(
    primary: accent,
    onPrimary: accentInk,
    secondaryContainer: cardColor,
    onSecondaryContainer: accent,
    surface: surfaceColor,
    error: danger,
    // Plain dark greys for dialogs, menus and sheets, like the rest of the app (the default is tinted olive green).
    surfaceTint: Colors.transparent,
    surfaceContainerLowest: railColor,
    surfaceContainerLow: panelColor,
    surfaceContainer: surfaceColor,
    surfaceContainerHigh: dialogColor,
    surfaceContainerHighest: const Color(0xFF262930),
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
    dialogTheme: DialogThemeData(
      backgroundColor: dialogColor,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: const BorderSide(color: lineColor)),
      titleTextStyle: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: Colors.white),
      barrierColor: Colors.black.withValues(alpha: .6),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: dialogColor,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10), side: const BorderSide(color: lineColor)),
    ),
    bottomSheetTheme: const BottomSheetThemeData(backgroundColor: dialogColor, surfaceTintColor: Colors.transparent),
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
                  : PlayGifsOnHover(
                      child: Builder(
                        builder: (context) {
                          // Not a CircleAvatar: it fades from one picture to the next, so a GIF starting to move
                          // would blend in from its still frame. This swaps at once.
                          Widget show(ImageProvider image) => ClipOval(
                            child: Image(
                              image: image,
                              fit: BoxFit.cover,
                              gaplessPlayback: true,
                              errorBuilder: (_, _, _) => initials,
                            ),
                          );
                          // A moving picture (GIF) only moves while [GifsPlay] says so; otherwise its first frame shows.
                          if (!isGif(picture) || GifsPlay.of(context)) return show(MemoryImage(picture));
                          // Forget the playing GIF, so next time it plays from the start rather than where it stopped.
                          MemoryImage(picture).evict();
                          final still = stillReady(picture);
                          if (still != null) return show(MemoryImage(still));
                          return FutureBuilder(
                            future: stillOf(picture),
                            builder: (context, s) =>
                                s.hasData ? show(MemoryImage(s.data!)) : CircleAvatar(backgroundColor: color),
                          );
                        },
                      ),
                    ),
            ),
    );
  }
}

/// Whether moving profile pictures (GIFs) inside play: on in a profile card, and while the mouse is over a message,
/// someone in a list, your own bar or the picture itself (see [PlayGifsOnHover]). Off everywhere else.
class GifsPlay extends InheritedWidget {
  const GifsPlay({super.key, required this.playing, required super.child});
  final bool playing;

  static bool of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<GifsPlay>()?.playing ?? false;

  @override
  bool updateShouldNotify(GifsPlay old) => old.playing != playing;
}

/// Plays the moving pictures inside while the mouse is over it (or while something around it already plays them).
class PlayGifsOnHover extends StatefulWidget {
  const PlayGifsOnHover({super.key, required this.child});
  final Widget child;

  @override
  State<PlayGifsOnHover> createState() => _PlayGifsOnHoverState();
}

class _PlayGifsOnHoverState extends State<PlayGifsOnHover> {
  bool hovered = false;

  @override
  Widget build(BuildContext context) => MouseRegion(
    onEnter: (_) => setState(() => hovered = true),
    onExit: (_) => setState(() => hovered = false),
    child: GifsPlay(playing: hovered || GifsPlay.of(context), child: widget.child),
  );
}

void showError(BuildContext context, Object error) {
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error.toString()), backgroundColor: danger));
}

void showMessage(BuildContext context, String message) {
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
}
