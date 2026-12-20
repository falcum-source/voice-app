// The Windows app's own title bar, in Destinova's colours instead of the plain Windows one:
// logo and name on the left (drag it to move the window, double-click to maximise), and
// minimise / maximise / close on the right.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:window_manager/window_manager.dart';

import '../desktop.dart';
import '../updater.dart' show appVersion;
import 'app_logo.dart';
import 'glass_window.dart';
import 'theme.dart';

bool get hasCustomTitleBar => !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;

/// Hides the standard Windows title bar. Called once, before the first screen.
Future<void> setUpWindow() async {
  if (!hasCustomTitleBar) return;
  await windowManager.ensureInitialized();
  // A backgroundColor here installs a solid accent policy on the window before glass
  // is loaded. Flutter already paints the background before the runner shows it.
  const options = WindowOptions(title: appName, titleBarStyle: TitleBarStyle.hidden);
  // The runner shows the window on the first rendered frame.
  await windowManager.waitUntilReadyToShow(options);
  await windowManager.setResizable(false);
  await windowManager.setMaximizable(false);
}

Future<void> openMainWindow() async {
  await windowManager.setResizable(true);
  await windowManager.setMaximizable(true);
  await windowManager.setMinimumSize(const Size(380, 520));
  await const MethodChannel('destinova/desktop').invokeMethod<void>('openMainWindow');
  // The resize and first show can drop the see-through glass: it goes back on once they're done, and again
  // once the first screens have drawn (the first start's blur broke without it).
  await reapplySeeThrough();
  for (final wait in const [Duration(milliseconds: 500), Duration(seconds: 2)]) {
    Timer(wait, () => unawaited(reapplySeeThrough()));
  }
}

class LauncherControls extends StatelessWidget {
  const LauncherControls({super.key});

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        child: GestureDetector(
          behavior: HitTestBehavior.translucent,
          onPanStart: (_) => windowManager.startDragging(),
          child: const SizedBox(height: 34),
        ),
      ),
      _CaptionButton(icon: Icons.remove, tooltip: 'Minimise', onTap: windowManager.minimize),
      _CaptionButton(icon: Icons.close, tooltip: 'Close', onTap: windowManager.close, hoverColor: danger),
    ],
  );
}

/// Closing the Windows window waits for [beforeClose] (hanging up voice) before the app quits; with "Close to the
/// system tray" on ([CloseToTray]), the close button hides it in the tray instead, and Quit in the tray icon's menu
/// quits.
Future<void> runBeforeWindowCloses(SharedPreferences prefs, Future<void> Function() beforeClose) async {
  if (!hasCustomTitleBar) return;
  final guard = _CloseGuard(beforeClose);
  CloseToTray._prefs = prefs;
  CloseToTray._quit = guard.quit;
  await windowManager.setPreventClose(true);
  windowManager.addListener(guard);
  await CloseToTray._apply();
}

/// "Close to the system tray" (Settings → App settings, Windows app only): on, the close button (and Alt+F4) hides
/// the window in the system tray and the app keeps running (staying in voice); the tray icon brings it back. On
/// unless turned off. Kept on this device only.
class CloseToTray {
  CloseToTray._();
  static const _key = 'closeToTray';
  static SharedPreferences? _prefs;
  static Future<void> Function()? _quit;

  static bool get available => hasCustomTitleBar;
  static bool get on => _prefs?.getBool(_key) ?? true;

  static Future<void> set(bool value) async {
    await _prefs?.setBool(_key, value);
    await _apply();
  }

  /// Check for updates in the tray icon's menu (set once the app has opened; the menu has it from then on).
  static void Function()? _checkUpdates;
  static void setCheckUpdates(void Function() value) {
    _checkUpdates = value;
    unawaited(_apply());
  }

  static Future<void> _apply() => Desktop.setTray(
    on: on,
    tooltip: appName,
    onQuit: () => unawaited(_quit?.call()),
    onCheckUpdates: _checkUpdates,
  );
}

class _CloseGuard with WindowListener {
  _CloseGuard(this.beforeClose);
  final Future<void> Function() beforeClose;
  bool closing = false;

  @override
  Future<void> onWindowClose() async {
    if (CloseToTray.on) {
      await Desktop.hideToTray();
      return;
    }
    await quit();
  }

  Future<void> quit() async {
    if (closing) return;
    closing = true;
    await windowManager.hide();
    try {
      await beforeClose().timeout(const Duration(seconds: 4));
    } catch (_) {}
    await windowManager.destroy();
  }
}

/// Puts the title bar above [child] on Windows; elsewhere returns [child] unchanged.
class WindowFrame extends StatelessWidget {
  const WindowFrame({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!hasCustomTitleBar) return child;
    return OverlayHost(
      child: Column(
        children: [
          // Not while a stream or camera is watched full screen: then all of the screen is the picture's.
          ValueListenableBuilder(
            valueListenable: Desktop.isFullScreen,
            builder: (context, full, _) => full ? const SizedBox.shrink() : const _TitleBar(),
          ),
          Expanded(child: child),
        ],
      ),
    );
  }
}

/// Gives bars placed above the app's pages (the title bar, the website's download bar) a layer for their tooltips
/// to appear on. Without it, hovering a button with a tooltip there breaks the screen.
class OverlayHost extends StatefulWidget {
  const OverlayHost({super.key, required this.child});
  final Widget child;
  @override
  State<OverlayHost> createState() => _OverlayHostState();
}

class _OverlayHostState extends State<OverlayHost> {
  late final OverlayEntry _entry = OverlayEntry(builder: (_) => widget.child);

  @override
  void didUpdateWidget(OverlayHost old) {
    super.didUpdateWidget(old);
    // The entry was built once: rebuild it so changes to the child show (it's below us, so this is allowed here).
    _entry.markNeedsBuild();
  }

  @override
  void dispose() {
    _entry.remove();
    _entry.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Overlay(initialEntries: [_entry]);
}

class _TitleBar extends StatefulWidget {
  const _TitleBar();
  @override
  State<_TitleBar> createState() => _TitleBarState();
}

class _TitleBarState extends State<_TitleBar> with WindowListener {
  bool maximized = false;

  @override
  void initState() {
    super.initState();
    windowManager.addListener(this);
    windowManager.isMaximized().then((m) {
      if (mounted) setState(() => maximized = m);
    });
  }

  @override
  void dispose() {
    windowManager.removeListener(this);
    super.dispose();
  }

  @override
  void onWindowMaximize() => setState(() => maximized = true);
  @override
  void onWindowUnmaximize() => setState(() => maximized = false);

  @override
  Widget build(BuildContext context) {
    return Material(
      color: railColor,
      child: SizedBox(
        height: 34,
        child: Row(
          children: [
            Expanded(
              child: DragToMoveArea(
                child: Row(
                  children: [
                    const SizedBox(width: 12),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: const AppLogo(size: 18),
                    ),
                    const SizedBox(width: 9),
                    const Text(
                      'Destinova',
                      style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Colors.white70, letterSpacing: .3),
                    ),
                    // The test app says so, so it's never mistaken for the normal one.
                    if (isTestApp) ...[
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                        decoration: BoxDecoration(color: const Color(0xFFA78BFA), borderRadius: BorderRadius.circular(4)),
                        child: const Text(
                          'TEST BUILD',
                          style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: Color(0xFF1E1236), letterSpacing: .6),
                        ),
                      ),
                    ],
                    // Which version this is, so testers can always say which one they're on. The test app has it next
                    // to TEST BUILD; the normal app in a label of the same shape.
                    if (appVersion.isNotEmpty)
                      if (isTestApp) ...[
                        const SizedBox(width: 7),
                        const Text(
                          appVersion,
                          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Colors.white54, letterSpacing: .3),
                        ),
                      ] else ...[
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                          decoration: BoxDecoration(color: Colors.white12, borderRadius: BorderRadius.circular(4)),
                          child: const Text(
                            'VERSION $appVersion',
                            style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: Colors.white70, letterSpacing: .6),
                          ),
                        ),
                      ],
                  ],
                ),
              ),
            ),
            _CaptionButton(icon: Icons.remove, tooltip: 'Minimise', onTap: windowManager.minimize),
            _CaptionButton(
              icon: maximized ? Icons.filter_none : Icons.crop_square,
              iconSize: maximized ? 13 : 15,
              tooltip: maximized ? 'Restore' : 'Maximise',
              onTap: () => maximized ? windowManager.unmaximize() : windowManager.maximize(),
            ),
            _CaptionButton(icon: Icons.close, tooltip: 'Close', onTap: windowManager.close, hoverColor: danger),
          ],
        ),
      ),
    );
  }
}

class _CaptionButton extends StatelessWidget {
  const _CaptionButton({required this.icon, required this.tooltip, required this.onTap, this.hoverColor, this.iconSize = 16});
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final Color? hoverColor;
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      waitDuration: const Duration(milliseconds: 600),
      child: InkWell(
        onTap: onTap,
        hoverColor: hoverColor ?? Colors.white10,
        child: SizedBox(width: 46, height: 34, child: Icon(icon, size: iconSize, color: Colors.white70)),
      ),
    );
  }
}
