// Voice & audio settings for how your microphone goes out: push to talk (the key, and a short release delay), and in
// the Windows app the microphone's own level in Windows.
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../audio_mode.dart' show onPhone;
import '../desktop.dart';
import '../voice.dart';
import 'level_scale.dart';
import 'message_search.dart' show SearchShortcut, DoubleTapReply;
import 'settings_screen.dart' show SettingsSection;
import 'theme.dart';

/// Input mode (voice activity or push to talk), and with push to talk its key and release delay.
Widget pushToTalkSection(BuildContext context, VoiceController voice) {
  final key = voice.talkKey;
  return SettingsSection('Input mode', [
    ListTile(
      leading: const Icon(Icons.record_voice_over_outlined),
      title: const Text('Input mode'),
      subtitle: Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              voice.pushToTalk
                  ? 'Push to talk: friends only hear you while you hold your shortcut.'
                  : 'Voice activity: friends hear you whenever you’re not muted.',
            ),
            const SizedBox(height: 10),
            SegmentedButton<bool>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: false, label: Text('Voice activity')),
                ButtonSegment(value: true, label: Text('Push to talk')),
              ],
              selected: {voice.pushToTalk},
              onSelectionChanged: (picked) async {
                await voice.setPushToTalk(on: picked.first);
                // Push to talk needs a key: ask for one straight away.
                if (picked.first && voice.talkKey == null && context.mounted) await _recordKey(context, voice);
              },
            ),
          ],
        ),
      ),
    ),
    if (voice.pushToTalk) ...[
      ListTile(
        leading: const Icon(Icons.keyboard_outlined),
        title: const Text('Shortcut'),
        subtitle: Text(
          VoiceController.talkKeyWorksInBackground
              ? 'Hold it to talk. Works while a game is in front too.'
              : kIsWeb
              ? 'Hold it to talk. Only works while this tab is in front: a browser can’t hear keys pressed in a game. '
                    'Use the Windows app for that.'
              : 'Hold it to talk while the app is in front.',
        ),
        trailing: OutlinedButton(onPressed: () => _recordKey(context, voice), child: Text(key?.name ?? 'Set a key')),
        isThreeLine: kIsWeb,
      ),
      AppSwitchTile(
        value: voice.talkReleaseDelay,
        onChanged: (on) => voice.setPushToTalk(releaseDelay: on),
        secondary: const Icon(Icons.timer_outlined),
        title: const Text('Release delay'),
        subtitle: const Text(
          'Keeps sending for a fifth of a second after you let go, so your last word isn’t cut off.',
        ),
      ),
    ],
  ]);
}

/// Waits for the next key (or, in the Windows app, mouse button) and makes it the push to talk shortcut.
Future<void> _recordKey(BuildContext context, VoiceController voice) async {
  TalkKey? picked;
  if (Desktop.available) {
    // Windows hears the key itself (mouse side buttons too); the dialog only says what to do.
    final dialog = showAppDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (context) => const _PressAKey(mouseToo: true),
    );
    final got = await Desktop.captureKey();
    if (context.mounted) Navigator.of(context, rootNavigator: true).pop();
    await dialog;
    if (got != null) picked = TalkKey(got.$1, got.$3);
  } else {
    final got = await showAppDialog<ToggleKey>(context: context, builder: (context) => const _PressAKey(mouseToo: false));
    if (got != null) picked = TalkKey(got.code, got.name);
  }
  if (picked != null) await voice.setPushToTalk(key: picked);
}

/// Shortcuts that mute and deafen you (each press toggles). Not on phones.
Widget toggleKeysSection(BuildContext context, VoiceController voice) {
  Widget tile({required bool deafen}) {
    final key = deafen ? voice.deafenKey : voice.muteKey;
    return ListTile(
      leading: Icon(deafen ? Icons.headset_off_outlined : Icons.mic_off_outlined),
      title: Text(deafen ? 'Deafen' : 'Mute'),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          OutlinedButton(
            onPressed: () => _recordToggleKey(context, voice, deafen: deafen),
            child: Text(key?.label ?? 'Set a key'),
          ),
          if (key != null)
            IconButton(
              tooltip: 'Remove shortcut',
              onPressed: () => voice.setToggleKey(deafen: deafen, key: null),
              icon: const Icon(Icons.close),
            ),
        ],
      ),
    );
  }

  return SettingsSection('Mute and deafen', [
    ListTile(
      leading: const Icon(Icons.keyboard_outlined),
      title: const Text('Mute and deafen shortcuts'),
      subtitle: Text(
        VoiceController.talkKeyWorksInBackground
            ? 'Press one to turn it on or off. Works while a game is in front too. A key with Ctrl, Shift or Alt '
                  'held is best, so it doesn’t get in the way of typing.'
            : kIsWeb
            ? 'Press one to turn it on or off. Only works while this tab is in front: a browser can’t hear keys '
                  'pressed in a game. Use the Windows app for that.'
            : 'Press one to turn it on or off while the app is in front.',
      ),
    ),
    tile(deafen: false),
    tile(deafen: true),
  ]);
}

/// The Windows app's shortcut that opens your messages over a game (game_overlay.dart's GameChat), and closes them.
Widget gameChatKeyTile(BuildContext context, VoiceController voice) => ListenableBuilder(
  listenable: voice,
  builder: (context, _) {
    final key = voice.chatKey;
    return ListTile(
      leading: const Icon(Icons.chat_bubble_outline_rounded),
      title: const Text('Messages over a game'),
      subtitle: const Text('Opens your messages in a small box over the game you’re playing. Press it again to close.'),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          OutlinedButton(
            onPressed: () async {
              final dialog = showAppDialog<void>(
                context: context,
                barrierDismissible: false,
                builder: (context) => const _PressAKey(mouseToo: true, combo: true),
              );
              final got = await Desktop.captureKey(combo: true);
              if (context.mounted) Navigator.of(context, rootNavigator: true).pop();
              await dialog;
              if (got == null) return;
              final picked = ToggleKey(got.$1, got.$2, got.$3);
              // The same shortcut can't also mute or deafen.
              for (final deafen in [false, true]) {
                final other = deafen ? voice.deafenKey : voice.muteKey;
                if (other != null && other.code == picked.code && other.mods == picked.mods) {
                  await voice.setToggleKey(deafen: deafen, key: null);
                }
              }
              await voice.setChatKey(picked);
            },
            child: Text(key?.label ?? 'Set a key'),
          ),
          if (key != null)
            IconButton(
              tooltip: 'Remove shortcut',
              onPressed: () => voice.setChatKey(null),
              icon: const Icon(Icons.close),
            ),
        ],
      ),
    );
  },
);

/// The shortcut that opens the search (Ctrl+F unless changed): messages in the open chat, or "@" and a name to
/// message someone. Only while the app is in front.
Widget searchKeySection(BuildContext context, VoiceController voice) => SettingsSection('Search', [
  ValueListenableBuilder<ToggleKey?>(
    valueListenable: SearchShortcut.key,
    builder: (context, key, _) => ListTile(
      leading: const Icon(Icons.search),
      title: const Text('Search'),
      subtitle: const Text('Searches the open chat, or type @ and a name to message someone.'),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          OutlinedButton(
            onPressed: () async {
              voice.pickingKey = true;
              try {
                final picked = await showAppDialog<ToggleKey>(
                  context: context,
                  builder: (context) => const _PressAKey(mouseToo: false, combo: true),
                );
                if (picked != null) await SearchShortcut.set(picked);
              } finally {
                voice.pickingKey = false;
              }
            },
            child: Text(key?.label ?? 'Set a key'),
          ),
          if (key != null)
            IconButton(
              tooltip: 'Remove shortcut',
              onPressed: () => SearchShortcut.set(null),
              icon: const Icon(Icons.close),
            )
          else
            IconButton(
              tooltip: 'Back to Ctrl+F',
              onPressed: () => SearchShortcut.set(SearchShortcut.standard),
              icon: const Icon(Icons.restart_alt),
            ),
        ],
      ),
    ),
  ),
]);

/// Double-clicking (PC) or double-tapping (phone) a message replies to it: shown here so people know, with a switch
/// to turn it off.
Widget doubleTapReplySection() => SettingsSection('Messages', [
  ValueListenableBuilder<bool>(
    valueListenable: DoubleTapReply.on,
    builder: (context, on, _) => AppSwitchTile(
      value: on,
      onChanged: DoubleTapReply.set,
      secondary: const Icon(Icons.undo_rounded),
      title: Text(onPhone ? 'Double tap to reply' : 'Double click to reply'),
      subtitle: Text(
        onPhone ? 'Double-tap a message to reply to it.' : 'Double-click a message to reply to it.',
      ),
    ),
  ),
]);

/// Waits for the next key (with Ctrl, Shift or Alt held, if any) and makes it the mute or deafen shortcut.
Future<void> _recordToggleKey(BuildContext context, VoiceController voice, {required bool deafen}) async {
  ToggleKey? picked;
  if (Desktop.available) {
    final dialog = showAppDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (context) => const _PressAKey(mouseToo: true, combo: true),
    );
    final got = await Desktop.captureKey(combo: true);
    if (context.mounted) Navigator.of(context, rootNavigator: true).pop();
    await dialog;
    if (got != null) picked = ToggleKey(got.$1, got.$2, got.$3);
  } else {
    voice.pickingKey = true;
    try {
      picked = await showAppDialog<ToggleKey>(
        context: context,
        builder: (context) => const _PressAKey(mouseToo: false, combo: true),
      );
    } finally {
      voice.pickingKey = false;
    }
  }
  if (picked == null) return;
  // The same shortcut can't do both.
  final other = deafen ? voice.muteKey : voice.deafenKey;
  if (other != null && other.code == picked.code && other.mods == picked.mods) {
    await voice.setToggleKey(deafen: !deafen, key: null);
  }
  final chat = voice.chatKey;
  if (chat != null && chat.code == picked.code && chat.mods == picked.mods) await voice.setChatKey(null);
  await voice.setToggleKey(deafen: deafen, key: picked);
}

class _PressAKey extends StatelessWidget {
  const _PressAKey({required this.mouseToo, this.combo = false});
  final bool mouseToo;

  /// A mute or deafen shortcut: Ctrl, Shift and Alt are held with a key, not keys of their own.
  final bool combo;

  static final _modifiers = {
    LogicalKeyboardKey.controlLeft,
    LogicalKeyboardKey.controlRight,
    LogicalKeyboardKey.shiftLeft,
    LogicalKeyboardKey.shiftRight,
    LogicalKeyboardKey.altLeft,
    LogicalKeyboardKey.altRight,
    LogicalKeyboardKey.metaLeft,
    LogicalKeyboardKey.metaRight,
  };

  static String _name(LogicalKeyboardKey key) {
    if (key == LogicalKeyboardKey.space) return 'Space';
    final label = key.keyLabel.trim();
    if (label.isNotEmpty) return label;
    return key.debugName ?? 'Key ${key.keyId}';
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Press a key'),
    content: Focus(
      autofocus: true,
      // In the Windows app the key is caught by Windows itself, so this only listens elsewhere.
      onKeyEvent: mouseToo
          ? null
          : (node, event) {
              if (event is! KeyDownEvent) return KeyEventResult.handled;
              if (combo && _modifiers.contains(event.logicalKey)) return KeyEventResult.handled;
              final keyboard = HardwareKeyboard.instance;
              final mods = !combo
                  ? 0
                  : (keyboard.isControlPressed ? ToggleKey.ctrl : 0) |
                        (keyboard.isShiftPressed ? ToggleKey.shift : 0) |
                        (keyboard.isAltPressed ? ToggleKey.alt : 0);
              if (event.logicalKey == LogicalKeyboardKey.escape && mods == 0) {
                Navigator.pop(context);
              } else {
                Navigator.pop(context, ToggleKey(event.logicalKey.keyId, mods, _name(event.logicalKey)));
              }
              return KeyEventResult.handled;
            },
      child: Text(
        combo
            ? (mouseToo
                  ? 'Press the key (with Ctrl, Shift or Alt if you like) or mouse button. Esc cancels.'
                  : 'Press the key, with Ctrl, Shift or Alt if you like. Esc cancels.')
            : mouseToo
            ? 'Press the key or mouse button to hold while you talk. Esc cancels.'
            : 'Press the key to hold while you talk. Esc cancels.',
        style: const TextStyle(color: mutedText),
      ),
    ),
  );
}

/// The Windows app's one microphone slider, 0–500%. Up to 100% (the slider's first third, in steps of 5%) it's the
/// microphone's own level in Windows (the same as Sound settings → your microphone → Volume, so other apps get it
/// too), with the app's boost at 100%; above (steps of 10%) Windows stays at 100% and the app's own boost goes up
/// (only Destinova, with the limiter after it). If Windows' level can't be read, it's the boost alone (100–500%), as
/// on the other platforms.
class WindowsMicLevelTile extends StatefulWidget {
  const WindowsMicLevelTile({super.key, required this.deviceName, required this.boost, required this.onBoost});

  /// The chosen microphone's name; null for Windows' default one.
  final String? deviceName;

  /// The app's mic boost (MicProcessing.inputVolume), 1 to 5.
  final double boost;
  final ValueChanged<double> onBoost;

  @override
  State<WindowsMicLevelTile> createState() => _WindowsMicLevelTileState();
}

class _WindowsMicLevelTileState extends State<WindowsMicLevelTile> {
  double? _level;
  bool _read = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(WindowsMicLevelTile old) {
    super.didUpdateWidget(old);
    if (old.deviceName != widget.deviceName) _load();
  }

  Future<void> _load() async {
    final level = await Desktop.micLevel(widget.deviceName);
    if (mounted) {
      setState(() {
        _level = level;
        _read = true;
      });
    }
  }

  static const _most = MicProcessing.maxInputVolume;
  static const _whole = LevelScale(max: _most, lowStep: .05, highStep: .1);
  static const _boostOnly = LevelScale(min: 1, max: _most, highStep: .1);

  void _set(double v) {
    final level = v.clamp(0.0, 1.0);
    final boost = v.clamp(1.0, _most);
    if (_level != null && (level - _level!).abs() > 0.001) {
      setState(() => _level = level);
      Desktop.setMicLevel(widget.deviceName, level);
    }
    if ((boost - widget.boost).abs() > 0.001) widget.onBoost(boost);
  }

  @override
  Widget build(BuildContext context) {
    final level = _level;
    final boost = widget.boost.clamp(1.0, _most);
    // Windows below 100% is the lower part; at 100% the boost is the upper part.
    final value = level == null ? boost : (level < 0.995 ? level : boost);
    final scale = level == null ? _boostOnly : _whole;
    final percent = (value * 100).round();
    return ListTile(
      leading: const Icon(Icons.mic_none_rounded),
      title: Text(_read ? 'Microphone level: $percent%' : 'Microphone level'),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            level == null && _read
                ? 'Couldn’t read this microphone’s level from Windows, so this only turns you up in Destinova '
                      '(100–500%). The limiter keeps loud sounds from distorting.'
                : 'How loud friends hear you. Up to 100% this is your microphone’s level in Windows, so other apps '
                      'use it too. Above 100% it turns you up in Destinova only, and the limiter keeps loud sounds '
                      'from distorting.',
          ),
          if (_read)
            Slider(
              value: scale.position(value),
              max: scale.divisions.toDouble(),
              divisions: scale.divisions,
              label: '$percent%',
              onChanged: (at) => _set(scale.value(at)),
            ),
        ],
      ),
    );
  }
}

/// Windows turns other apps' sound down (80% by default) when a call starts. The app asks it not to for its own
/// calls, but some sound drivers and Windows versions don't listen; this changes Windows' own setting (Sound control
/// panel, Communications tab), and turning it off puts back what was there before.
class WindowsDuckingTile extends StatefulWidget {
  const WindowsDuckingTile({super.key});

  @override
  State<WindowsDuckingTile> createState() => _WindowsDuckingTileState();
}

class _WindowsDuckingTileState extends State<WindowsDuckingTile> {
  static const _before = 'windowsDuckingBefore';
  int? _setting;

  @override
  void initState() {
    super.initState();
    Desktop.windowsDucking().then((s) {
      if (mounted) setState(() => _setting = s);
    });
  }

  Future<void> _set(bool fullVolume) async {
    final prefs = await SharedPreferences.getInstance();
    final int next;
    if (fullVolume) {
      if (_setting != null && _setting != 3) await prefs.setInt(_before, _setting!);
      next = 3;
    } else {
      next = prefs.getInt(_before) ?? 1;
    }
    if (await Desktop.setWindowsDucking(next) && mounted) setState(() => _setting = next);
  }

  @override
  Widget build(BuildContext context) {
    final setting = _setting;
    if (setting == null) return const SizedBox.shrink();
    return AppSwitchTile(
      value: setting == 3,
      onChanged: _set,
      secondary: const Icon(Icons.volume_up_outlined),
      title: const Text('Keep other sounds at full volume'),
      subtitle: const Text(
        'Stops Windows turning your game and music down when you join voice. This changes Windows’ own setting '
        '(Sound, Communications), so it applies to other call apps too. Takes effect from your next call.',
      ),
      isThreeLine: true,
    );
  }
}
