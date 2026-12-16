// Voice & audio settings for microphone effects and opening sounds.
import 'package:material_ui/material_ui.dart';

import '../audio_mode.dart';
import '../sounds.dart';
import '../state.dart';
import '../voice.dart';
import 'level_scale.dart';
import 'settings_screen.dart' show SettingsSection;
import 'theme.dart' show AppSwitchTile;

String _db(double v) => '${v > 0 ? '+' : ''}${v.toStringAsFixed(v == v.roundToDouble() ? 0 : 1)} dB';

/// A setting with a slider under its explanation.
class _SliderTile extends StatelessWidget {
  const _SliderTile({
    this.icon,
    required this.title,
    this.text,
    required this.value,
    required this.min,
    required this.max,
    required this.divisions,
    required this.label,
    required this.onChanged,
  });

  final IconData? icon;
  final String title;
  final String? text;
  final double value;
  final double min;
  final double max;
  final int divisions;
  final String label;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) => ListTile(
    leading: icon == null ? const SizedBox(width: 24) : Icon(icon),
    title: Text('$title: $label'),
    subtitle: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (text != null) Text(text!),
        Slider(
          value: value.clamp(min, max),
          min: min,
          max: max,
          divisions: divisions,
          label: label,
          onChanged: onChanged,
        ),
      ],
    ),
  );
}

/// Keep the four choices on one row where they fit. Make room for whole
/// words and larger accessibility text without shrinking the user's font.
class MicChoice<T> extends StatelessWidget {
  const MicChoice({super.key, required this.labels, required this.value, required this.onChanged});

  final Map<T, String> labels;
  final T value;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final labelWidth = MediaQuery.textScalerOf(context).scale(13) * (labels.length == 4 ? 4 : 5);
      if (box.maxWidth / labels.length < labelWidth + 4) {
        return Wrap(
          spacing: 6,
          runSpacing: 4,
          children: [
            for (final entry in labels.entries)
              ChoiceChip(
                selected: entry.key == value,
                label: Text(entry.value),
                onSelected: (_) => onChanged(entry.key),
              ),
          ],
        );
      }
      return SegmentedButton<T>(
        showSelectedIcon: false,
        expandedInsets: EdgeInsets.zero,
        style: const ButtonStyle(
          padding: WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 2)),
          minimumSize: WidgetStatePropertyAll(Size(0, 40)),
        ),
        segments: [for (final entry in labels.entries) ButtonSegment(value: entry.key, label: Text(entry.value))],
        selected: {value},
        onSelectionChanged: (picked) => onChanged(picked.first),
      );
    },
  );
}

/// The Soft / Middle / Hard / Custom picker for one effect; the sliders show only for Custom.
class _ProfilePicker extends StatelessWidget {
  const _ProfilePicker({required this.value, required this.hints, required this.onChanged});

  final EffectProfile value;
  final Map<EffectProfile, String> hints;
  final ValueChanged<EffectProfile> onChanged;

  @override
  Widget build(BuildContext context) => ListTile(
    leading: const SizedBox(width: 24),
    title: MicChoice<EffectProfile>(
      labels: {for (final p in EffectProfile.values) p: p.label},
      value: value,
      onChanged: onChanged,
    ),
    subtitle: Padding(padding: const EdgeInsets.only(top: 6), child: Text(hints[value] ?? 'Your own settings, below.')),
  );
}

/// Microphone level (the app's boost): 100% (as it comes) to 500%, in steps of 10%. The Windows app has it in its own
/// 0–500% slider instead (WindowsMicLevelTile).
const _boostScale = LevelScale(min: 1, max: MicProcessing.maxInputVolume, highStep: .1);
Widget micBoostTile(AppState state, MicProcessing p) => _SliderTile(
  icon: Icons.mic_none_rounded,
  title: 'Microphone level',
  text: 'Raises a quiet mic. Turn off automatic volume for a fixed boost. A limiter protects loud sounds.',
  value: _boostScale.position(p.inputVolume),
  min: 0,
  max: _boostScale.divisions.toDouble(),
  divisions: _boostScale.divisions,
  label: '${(p.inputVolume.clamp(1.0, MicProcessing.maxInputVolume) * 100).round()}%',
  onChanged: (at) => state.setMicProcessing(p.copyWith(inputVolume: _boostScale.value(at))),
);

/// Automatic volume, and while it's on, its three settings.
List<Widget> autoVolumeTiles(AppState state, MicProcessing p) {
  final available = !appMicrophone || p.noiseSuppression;
  return [
    AppSwitchTile(
      value: available && p.autoGain,
      onChanged: available ? (on) => state.setMicProcessing(p.copyWith(autoGain: on)) : null,
      secondary: const Icon(Icons.tune),
      title: const Text('Automatic volume'),
      subtitle: Text(
        !available
            ? 'Turn on noise suppression to let the app detect your voice and adjust its volume.'
            : appMicrophone
            ? 'Raises soft speech and softens loud peaks. Pauses won’t turn up background noise.'
            : 'Keeps your voice at a steady volume and turns down the room between words.',
      ),
    ),
    if (available && p.autoGain)
      _ProfilePicker(
        value: p.autoGainProfile,
        hints: const {
          EffectProfile.soft: 'Gentle adjustment for close microphones.',
          EffectProfile.middle: 'Recommended for most voices and microphones.',
          EffectProfile.hard: 'Extra help for very quiet voices or distant microphones.',
        },
        onChanged: (v) => state.setMicProcessing(p.copyWith(autoGainProfile: v)),
      ),
    if (available && p.autoGain && p.autoGainProfile == EffectProfile.custom) ...[
      _SliderTile(
        title: 'Loudness',
        text: 'How loud your voice is kept.',
        value: p.levelTarget,
        min: -30,
        max: -12,
        divisions: 18,
        label: _db(p.levelTarget),
        onChanged: (v) => state.setMicProcessing(p.copyWith(levelTarget: v)),
      ),
      _SliderTile(
        title: 'Most it turns you up',
        text: 'Lower it if your room’s noise comes up when you talk quietly.',
        value: p.levelMax,
        min: 0,
        max: 24,
        divisions: 24,
        label: _db(p.levelMax),
        onChanged: (v) => state.setMicProcessing(p.copyWith(levelMax: v)),
      ),
      _SliderTile(
        title: 'Quiet below',
        text: appMicrophone
            ? 'Sounds below this level won’t raise the volume. Lower it if soft words are missed.'
            : 'Sound quieter than this is turned down further. Lower it if the ends of words get cut.',
        value: p.gate,
        min: -75,
        max: -35,
        divisions: 40,
        label: _db(p.gate),
        onChanged: (v) => state.setMicProcessing(p.copyWith(gate: v)),
      ),
    ],
  ];
}

/// The three-band equaliser.
Widget equaliserSection(AppState state, MicProcessing p) => SettingsSection('Equaliser', [
  AppSwitchTile(
    value: p.eq,
    onChanged: (on) => state.setMicProcessing(p.copyWith(eq: on)),
    secondary: const Icon(Icons.equalizer),
    title: const Text('Equaliser'),
    subtitle: Text(
      isIOS
          ? 'Shapes your voice in Game audio mode with headphones. In call mode Apple handles the sound.'
          : 'Shapes how your voice sounds. Middle reduces boom and adds a little clarity.',
    ),
  ),
  if (p.eq)
    _ProfilePicker(
      value: p.eqProfile,
      hints: const {
        EffectProfile.soft: 'A touch less boom and a touch more clarity.',
        EffectProfile.middle: 'The standard settings: a little less boom, a little more clarity.',
        EffectProfile.hard: 'Much less boom and much clearer, crisper words.',
      },
      onChanged: (v) => state.setMicProcessing(p.copyWith(eqProfile: v)),
    ),
  if (p.eq && p.eqProfile == EffectProfile.custom) ...[
    _SliderTile(
      title: 'Low',
      text: 'Below 200 Hz: boom and rumble. Turn it down if you sound muffled.',
      value: p.eqLow,
      min: -12,
      max: 12,
      divisions: 48,
      label: _db(p.eqLow),
      onChanged: (v) => state.setMicProcessing(p.copyWith(eqLow: v)),
    ),
    _SliderTile(
      title: 'Mid',
      text: 'Around 2.5 kHz: how clear your words are.',
      value: p.eqMid,
      min: -12,
      max: 12,
      divisions: 48,
      label: _db(p.eqMid),
      onChanged: (v) => state.setMicProcessing(p.copyWith(eqMid: v)),
    ),
    _SliderTile(
      title: 'High',
      text: 'Above 6 kHz: crispness. Turn it down if you sound sharp or hissy.',
      value: p.eqHigh,
      min: -12,
      max: 12,
      divisions: 48,
      label: _db(p.eqHigh),
      onChanged: (v) => state.setMicProcessing(p.copyWith(eqHigh: v)),
    ),
    if (p.eqLow != MicProcessing.defaultEqLow ||
        p.eqMid != MicProcessing.defaultEqMid ||
        p.eqHigh != MicProcessing.defaultEqHigh)
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
        child: Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            icon: const Icon(Icons.restart_alt),
            label: const Text('Back to the standard settings'),
            onPressed: () => state.setMicProcessing(
              p.copyWith(
                eqLow: MicProcessing.defaultEqLow,
                eqMid: MicProcessing.defaultEqMid,
                eqHigh: MicProcessing.defaultEqHigh,
              ),
            ),
          ),
        ),
      ),
  ],
]);

/// The compressor.
Widget compressorSection(AppState state, MicProcessing p) => SettingsSection('Compressor', [
  AppSwitchTile(
    value: p.compressor,
    onChanged: (on) => state.setMicProcessing(p.copyWith(compressor: on)),
    secondary: const Icon(Icons.compress),
    title: const Text('Compressor'),
    subtitle: Text(
      isIOS
          ? 'Evens out loud and quiet words in Game audio mode with headphones. In call mode Apple handles the sound.'
          : 'Evens out loud and quiet words for a fuller, steadier voice. Off by default.',
    ),
  ),
  if (p.compressor)
    _ProfilePicker(
      value: p.compProfile,
      hints: const {
        EffectProfile.soft: 'Gentle (2:1): only your loudest words are evened out.',
        EffectProfile.middle: 'The standard settings (3:1).',
        EffectProfile.hard: 'Strong (5:1): a full, flat, radio-like voice.',
      },
      onChanged: (v) => state.setMicProcessing(p.copyWith(compProfile: v)),
    ),
  if (p.compressor && p.compProfile == EffectProfile.custom) ...[
    _SliderTile(
      title: 'Starts at',
      text: 'Sound louder than this is evened out. Lower means more of your voice is.',
      value: p.compThreshold,
      min: -40,
      max: -6,
      divisions: 34,
      label: _db(p.compThreshold),
      onChanged: (v) => state.setMicProcessing(p.copyWith(compThreshold: v)),
    ),
    _SliderTile(
      title: 'Strength',
      text: 'How much it evens out. 2:1 is gentle, 4:1 strong.',
      value: p.compRatio,
      min: 1.5,
      max: 10,
      divisions: 17,
      label: '${p.compRatio.toStringAsFixed(p.compRatio == p.compRatio.roundToDouble() ? 0 : 1)}:1',
      onChanged: (v) => state.setMicProcessing(p.copyWith(compRatio: v)),
    ),
  ],
]);

Widget micSoundsTile(AppState state) {
  final sounds = state.voice.micSounds;
  return ListTile(
    titleAlignment: ListTileTitleAlignment.top,
    leading: const Icon(Icons.music_note_outlined),
    title: const Text('Mic opening sounds'),
    subtitle: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(switch (sounds) {
          MicSounds.automatic =>
            'Short sounds on speakers when you join, unmute or undeafen. Full sounds on headphones.',
          MicSounds.full => 'Always play the full sound. On speakers your mic waits for it to finish.',
          MicSounds.off => 'Start listening for speech without playing a sound when you join, unmute or undeafen.',
        }),
        const SizedBox(height: 10),
        MicChoice<MicSounds>(
          labels: const {MicSounds.automatic: 'Auto', MicSounds.full: 'Full', MicSounds.off: 'Off'},
          value: sounds,
          onChanged: state.setMicSounds,
        ),
      ],
    ),
  );
}

Widget recommendedMicTile(AppState state) {
  final recommended = state.usingRecommendedMic;
  return ListTile(
    leading: Icon(recommended ? Icons.check_circle_outline : Icons.restore),
    title: Text(recommended ? 'Recommended settings in use' : 'Restore recommended settings'),
    subtitle: Text(
      recommended
          ? 'Normal noise suppression and automatic volume are on.'
          : 'Resets mic effects, boost and opening sounds. Your devices and Custom sliders stay saved.',
    ),
    onTap: recommended ? null : state.restoreMicSettings,
  );
}
