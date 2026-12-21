import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../l10n/language.dart';
import '../audio_mode.dart';
import '../phone_audio.dart';
import 'theme.dart';

/// The icon for where sound plays.
IconData phoneAudioIcon(PhoneAudioKind? kind) => switch (kind) {
  PhoneAudioKind.speaker => Icons.volume_up_rounded,
  PhoneAudioKind.earpiece => Icons.phone_in_talk_rounded,
  PhoneAudioKind.wired || PhoneAudioKind.usb => Icons.headphones_rounded,
  PhoneAudioKind.bluetooth => Icons.bluetooth_audio_rounded,
  PhoneAudioKind.car => Icons.directions_car_rounded,
  PhoneAudioKind.airplay => Icons.airplay_rounded,
  PhoneAudioKind.builtin => Icons.mic_rounded,
  _ => Icons.speaker_phone_rounded,
};

/// Phones: choose where sound plays and which microphone is used (see phone_audio.dart). From the call's controls and
/// from Settings → Voice & audio. [microphone] true shows only the microphones (holding mute), false only where sound
/// plays (holding deafen); null both.
Future<void> showPhoneAudioSheet(BuildContext context, {bool? microphone}) => showModalBottomSheet<void>(
  sheetAnimationStyle: sheetMotion(context),
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  builder: (context) => _PhoneAudioSheet(microphone: microphone),
);

class _PhoneAudioSheet extends StatefulWidget {
  const _PhoneAudioSheet({this.microphone});
  final bool? microphone;

  @override
  State<_PhoneAudioSheet> createState() => _PhoneAudioSheetState();
}

class _PhoneAudioSheetState extends State<_PhoneAudioSheet> {
  final audio = PhoneAudio.instance;
  PhoneAudioChoices? choices;
  bool failed = false;
  int _revision = 0;

  @override
  void initState() {
    super.initState();
    // Refreshed when something is plugged in or out, or Bluetooth connects (and after each choice).
    audio.addListener(_load);
    unawaited(_load());
  }

  @override
  void dispose() {
    audio.removeListener(_load);
    super.dispose();
  }

  Future<void> _load() async {
    final revision = ++_revision;
    try {
      final next = await audio.load();
      if (mounted && revision == _revision) setState(() => choices = next);
    } catch (e) {
      debugPrint('Audio devices: $e');
      if (mounted && revision == _revision) setState(() => failed = true);
    }
  }

  Future<void> _do(Future<void> Function() change) async {
    try {
      await change();
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Widget _heading(String text) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 8, 20, 4),
    child: Text(
      text,
      style: const TextStyle(color: mutedText, fontSize: 13, fontWeight: FontWeight.w700),
    ),
  );

  Widget _note(String text) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 2, 20, 8),
    child: Text(text, style: const TextStyle(color: mutedText, fontSize: 12)),
  );

  Widget _option({
    required IconData icon,
    required String title,
    String? subtitle,
    required bool picked,
    required VoidCallback onTap,
  }) => ListTile(
    leading: Icon(icon),
    title: Text(title, overflow: TextOverflow.ellipsis),
    subtitle: subtitle == null ? null : Text(subtitle),
    trailing: picked ? Icon(Icons.check_rounded, color: accent) : null,
    onTap: picked ? null : onTap,
  );

  @override
  Widget build(BuildContext context) {
    final c = choices;
    if (c == null) {
      return SizedBox(
        height: 160,
        child: Center(
          child: failed
              ? Text(context.l10n.devicesError, style: TextStyle(color: mutedText))
              : const SizedBox.square(dimension: 24, child: CircularProgressIndicator(strokeWidth: 2)),
        ),
      );
    }
    final output = audio.output;
    final outputListed = output != null && c.outputs.any((d) => d.id == output.id);
    final input = audio.input;
    final listedInput = c.matchingInput(input);
    final showOutput = widget.microphone != true;
    final showInput = widget.microphone != false;
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.only(bottom: 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (showOutput) ...[
              _heading(context.l10n.soundOn),
              if (c.now != null) _note(context.l10n.nowPlaying(c.now!.name)),
              if (c.outputNote != null) _note(c.outputNote!),
              if (c.canChooseOutput) ...[
                if (output != null && !outputListed)
                  _note(context.l10n.deviceUnavailable(output.name)),
                _option(
                  icon: Icons.auto_awesome_rounded,
                  title: context.l10n.autoDevice,
                  subtitle: context.l10n.autoSpeaker,
                  picked: output == null,
                  onTap: () => _do(() => audio.setOutput(null)),
                ),
                for (final d in c.outputs)
                  _option(
                    icon: phoneAudioIcon(d.kind),
                    title: d.name,
                    picked: outputListed && output.id == d.id,
                    onTap: () => _do(() => audio.setOutput(d)),
                  ),
              ],
              if (c.systemPicker)
                ListTile(
                  leading: const Icon(Icons.airplay_rounded),
                  title: Text(context.l10n.otherDevices),
                  subtitle: Text(context.l10n.appleDevices),
                  onTap: () async {
                    final opened = await audio.showSystemPicker();
                    if (!opened && context.mounted) {
                      showMessage(context, context.l10n.appleDeviceError);
                    }
                  },
                ),
            ],
            if (showOutput && showInput) const Divider(height: 20),
            if (showInput) ...[
              _heading(context.l10n.micUpper),
              if (c.inputNow != null) _note(context.l10n.nowPlaying(c.inputNow!.name)),
              if (c.inputNote != null) _note(c.inputNote!),
              if (input != null && listedInput == null)
                _note(context.l10n.deviceUnavailable(input.name)),
              _option(
                icon: Icons.auto_awesome_rounded,
                title: context.l10n.autoDevice,
                subtitle: context.l10n.autoMic,
                picked: input == null,
                onTap: () => _do(() => audio.setInput(null)),
              ),
              for (final d in c.inputs)
                _option(
                  icon: phoneAudioIcon(d.kind),
                  title: d.name,
                  picked: d == listedInput,
                  onTap: () => _do(() => audio.setInput(d)),
                ),
              if (c.inputs.isEmpty) _note(context.l10n.noOtherMic),
            ],
          ],
        ),
      ),
    );
  }
}

/// Settings → Voice & audio on phones: where sound plays and the microphone, each opening the chooser.
class PhoneAudioTiles extends StatelessWidget {
  const PhoneAudioTiles({super.key});

  @override
  Widget build(BuildContext context) {
    final audio = PhoneAudio.instance;
    return ListenableBuilder(
      listenable: audio,
      builder: (context, _) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            leading: Icon(phoneAudioIcon(audio.output?.kind ?? audio.nowKind)),
            title: Text(context.l10n.speaker),
            subtitle: Text(audio.output?.name ?? context.l10n.autoDevice),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => unawaited(showPhoneAudioSheet(context)),
          ),
          ListTile(
            leading: const Icon(Icons.mic_none_rounded),
            title: Text(context.l10n.microphone),
            subtitle: Text(audio.input?.name ?? context.l10n.autoDevice),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => unawaited(showPhoneAudioSheet(context)),
          ),
        ],
      ),
    );
  }
}

/// A Bluetooth headset (not AirPods or Beats) is connected in voice: use its microphone, or the phone's? Its own puts
/// it in call quality. The answer is kept for that headset ([PhoneAudio.answerBluetoothMic]); closing it without one
/// keeps the phone's microphone, and asks again next time the app starts.
Future<void> askBluetoothMic(BuildContext context, PhoneAudioDevice mic) async {
  final headset = await showAppDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(context.l10n.whichMic),
      content: Text(
        '${context.l10n.bluetoothMic(mic.name, isIOS ? context.l10n.gameLower : '')}\n\n'
        '${context.l10n.phoneMicHint}',
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, true), child: Text(context.l10n.headsetMic)),
        FilledButton(onPressed: () => Navigator.pop(context, false), child: Text(context.l10n.phoneMic)),
      ],
    ),
  );
  if (headset != null) await PhoneAudio.instance.answerBluetoothMic(mic, headset: headset);
}
