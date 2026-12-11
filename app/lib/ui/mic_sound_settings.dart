// Voice & audio settings for the microphone's sound chain (native/mic_chain.h): mic boost, automatic volume (an
// expander and a leveller, with a limiter so you never clip), the three-band equaliser and the compressor.
import 'package:material_ui/material_ui.dart';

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

/// The Soft / Middle / Hard / Custom picker for one effect; the sliders show only for Custom.
class _ProfilePicker extends StatelessWidget {
  const _ProfilePicker({required this.value, required this.hints, required this.onChanged});

  final EffectProfile value;
  final Map<EffectProfile, String> hints;
  final ValueChanged<EffectProfile> onChanged;

  @override
  Widget build(BuildContext context) => ListTile(
    leading: const SizedBox(width: 24),
    title: SegmentedButton<EffectProfile>(
      showSelectedIcon: false,
      segments: [for (final p in EffectProfile.values) ButtonSegment(value: p, label: Text(p.label))],
      selected: {value},
      onSelectionChanged: (picked) => onChanged(picked.first),
    ),
    subtitle: Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Text(hints[value] ?? 'Your own settings, below.'),
    ),
  );
}

/// Microphone level (the app's boost): 100% (as it comes) to 500%, in steps of 10%. The Windows app has it in its own
/// 0–500% slider instead (WindowsMicLevelTile).
const _boostScale = LevelScale(min: 1, max: MicProcessing.maxInputVolume, highStep: .1);
Widget micBoostTile(AppState state, MicProcessing p) => _SliderTile(
  icon: Icons.mic_none_rounded,
  title: 'Microphone level',
  text: 'Turns your microphone up if friends hear you too quietly. The limiter keeps loud sounds from distorting.',
  value: _boostScale.position(p.inputVolume),
  min: 0,
  max: _boostScale.divisions.toDouble(),
  divisions: _boostScale.divisions,
  label: '${(p.inputVolume.clamp(1.0, MicProcessing.maxInputVolume) * 100).round()}%',
  onChanged: (at) => state.setMicProcessing(p.copyWith(inputVolume: _boostScale.value(at))),
);

/// Automatic volume, and while it's on, its three settings.
List<Widget> autoVolumeTiles(AppState state, MicProcessing p) => [
  AppSwitchTile(
    value: p.autoGain,
    onChanged: (on) => state.setMicProcessing(p.copyWith(autoGain: on)),
    secondary: const Icon(Icons.tune),
    title: const Text('Automatic volume'),
    subtitle: const Text(
      'Keeps your voice at the same loudness: turns you up when you’re quiet and down when you’re loud, and keeps the '
      'room quiet between your words. A limiter always stops you clipping.',
    ),
  ),
  if (p.autoGain)
    _ProfilePicker(
      value: p.autoGainProfile,
      hints: const {
        EffectProfile.soft: 'Gentle: evens you out a little and only turns quiet rooms down slightly.',
        EffectProfile.middle: 'The standard settings.',
        EffectProfile.hard: 'Strong: keeps you loud and steady, and the room quiet between words.',
      },
      onChanged: (v) => state.setMicProcessing(p.copyWith(autoGainProfile: v)),
    ),
  if (p.autoGain && p.autoGainProfile == EffectProfile.custom) ...[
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
      text: 'Sound quieter than this (room noise, hiss) is turned down further. Raise it if friends hear your room; '
          'lower it if the ends of your words get cut.',
      value: p.gate,
      min: -75,
      max: -35,
      divisions: 40,
      label: _db(p.gate),
      onChanged: (v) => state.setMicProcessing(p.copyWith(gate: v)),
    ),
  ],
];

/// The three-band equaliser.
Widget equaliserSection(AppState state, MicProcessing p) => SettingsSection('Equaliser', [
  AppSwitchTile(
    value: p.eq,
    onChanged: (on) => state.setMicProcessing(p.copyWith(eq: on)),
    secondary: const Icon(Icons.equalizer),
    title: const Text('Equaliser'),
    subtitle: const Text(
      'Shapes how your voice sounds. Middle gives a little less boom and a little more clarity, which suits most '
      'microphones.',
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
    subtitle: const Text(
      'Evens out loud and quiet words, for a fuller, steadier voice, like on a stream. Off by default.',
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
