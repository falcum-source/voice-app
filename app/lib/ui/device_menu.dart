import 'dart:async';

import 'package:livekit_client/livekit_client.dart' show MediaDevice;
import 'package:material_ui/material_ui.dart';

import '../l10n/language.dart';
import '../audio_mode.dart';
import '../main.dart' show AppScope;
import 'phone_audio_sheet.dart';
import 'settings_screen.dart';
import 'theme.dart';

/// Chooses the microphone ([input]) or the speakers or headphones. Holding mute (or deafen), right-clicking it, or the
/// small arrow beside it in the bar at the bottom left opens it. On a PC or in a browser: a menu, as in Settings. In
/// the phone app: the phone's sheet, with only the microphones (or only where sound plays). A phone's browser lists no
/// devices, so there [builder] gets no way to open it.
class DeviceMenu extends StatefulWidget {
  const DeviceMenu({super.key, required this.input, required this.builder});
  final bool input;

  /// What opens it (the button, and the arrow if any), given what opens or closes it (null when there is nothing to
  /// choose).
  final Widget Function(BuildContext context, VoidCallback? toggle) builder;

  /// The small arrow beside mute (or deafen) that opens it.
  static Widget arrow(BuildContext context, {required bool input, required VoidCallback? toggle}) => Tooltip(
    message: input ? context.l10n.chooseMic : context.l10n.chooseSpeaker,
    child: InkWell(
      borderRadius: BorderRadius.circular(6),
      onTap: toggle,
      child: const SizedBox(width: 16, height: 32, child: Icon(Icons.expand_more, size: 16, color: mutedText)),
    ),
  );

  @override
  State<DeviceMenu> createState() => _DeviceMenuState();
}

class _DeviceMenuState extends State<DeviceMenu> {
  final menu = MenuController();

  /// The devices, fetched each time the menu opens (one may have been plugged in since).
  Future<List<MediaDevice>>? devices;

  @override
  Widget build(BuildContext context) {
    final input = widget.input;
    if (isPhone) {
      return widget.builder(context, () => unawaited(showPhoneAudioSheet(context, microphone: input)));
    }
    if (onPhone) return widget.builder(context, null);
    final state = AppScope.of(context);
    final voice = state.voice;
    final chosen = input ? voice.inputId : voice.outputId;
    Widget option(MediaDevice? device, String name) {
      final picked = device?.deviceId == chosen;
      return MenuItemButton(
        leadingIcon: Icon(picked ? Icons.check : null, size: 18, color: accent),
        onPressed: picked
            ? null
            : () => state.setAudioDevice(input: input, device: device).catchError((Object e) {
                if (context.mounted) showError(context, e);
              }),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 260),
          child: Text(name, overflow: TextOverflow.ellipsis),
        ),
      );
    }

    return MenuAnchor(
      controller: menu,
      onOpen: () => setState(() {
        devices = voice.devices(input: input);
      }),
      // Frosted, not see-through: the menu's own colour is clear in the see-through window, so the chat behind
      // showed through the device names. The panel blurs what's behind it under a dark tint instead.
      style: MenuStyle(
        backgroundColor: const WidgetStatePropertyAll(Colors.transparent),
        shadowColor: const WidgetStatePropertyAll(Colors.black54),
        padding: const WidgetStatePropertyAll(EdgeInsets.zero),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
            side: const BorderSide(color: lineColor),
          ),
        ),
      ),
      menuChildren: [
        PanelEntrance(
          child: _FrostedMenu(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 8, 14, 4),
                child: Text(
                  input ? context.l10n.microphone : context.l10n.speakers,
                  style: const TextStyle(color: mutedText, fontSize: 12, fontWeight: FontWeight.w600),
                ),
              ),
              FutureBuilder(
                future: devices,
                builder: (context, list) {
                  if (!list.hasData && !list.hasError) {
                    return const Padding(
                      padding: EdgeInsets.all(16),
                      child: SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2)),
                    );
                  }
                  final found = list.data ?? const <MediaDevice>[];
                  return Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      option(null, context.l10n.systemDefault),
                      for (final d in found) option(d, d.label.isEmpty ? context.l10n.unnamedDevice : d.label),
                      if (found.isEmpty && !input)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(14, 4, 14, 8),
                          child: Text(
                            context.l10n.noSelection,
                            style: TextStyle(color: mutedText, fontSize: 12),
                          ),
                        ),
                    ],
                  );
                },
              ),
              const Divider(height: 8),
              MenuItemButton(
                leadingIcon: const Icon(Icons.settings_outlined, size: 18),
                onPressed: () =>
                    Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const SettingsScreen())),
                child: Text(context.l10n.voiceSettings),
              ),
            ],
          ),
        ),
      ],
      builder: (context, controller, _) =>
          widget.builder(context, () => controller.isOpen ? controller.close() : controller.open()),
    );
  }
}

/// A menu's items on frosted glass: what's behind is blurred under a dark, nearly solid tint, so the words stay
/// readable over the chat even in the see-through window.
class _FrostedMenu extends StatelessWidget {
  const _FrostedMenu({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(10),
    child: BackdropFilter(
      enabled: Appearance.instance.glassy,
      filter: popupBlur(context, mobileSigma: 24),
      child: ColoredBox(
        color: const Color(0xFF1E2026).withValues(alpha: Appearance.instance.glassy ? .78 : 1),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: children,
          ),
        ),
      ),
    ),
  );
}
