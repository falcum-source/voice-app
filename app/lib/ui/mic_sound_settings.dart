// Voice & audio settings for microphone effects and opening sounds.
import 'package:material_ui/material_ui.dart';

import '../l10n/language.dart';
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
      final longest = labels.values.fold(0, (n, label) => label.length > n ? label.length : n);
      final labelWidth = MediaQuery.textScalerOf(context).scale(13) * (longest * .62 + .5);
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
      labels: {
        EffectProfile.soft: context.l10n.soft,
        EffectProfile.middle: context.l10n.middle,
        EffectProfile.hard: context.l10n.hard,
        EffectProfile.custom: context.l10n.custom,
      },
      value: value,
      onChanged: onChanged,
    ),
    subtitle: Padding(padding: const EdgeInsets.only(top: 6), child: Text(hints[value] ?? context.l10n.customHint)),
  );
}

/// Microphone level (the app's boost): 100% (as it comes) to 500%, in steps of 10%. The Windows app has it in its own
/// 0–500% slider instead (WindowsMicLevelTile).
const _boostScale = LevelScale(min: 1, max: MicProcessing.maxInputVolume, highStep: .1);
Widget micBoostTile(BuildContext context, AppState state, MicProcessing p) => _SliderTile(
  icon: Icons.mic_none_rounded,
  title: context.l10n.micLevel,
  text: context.l10n.micBoost,
  value: _boostScale.position(p.inputVolume),
  min: 0,
  max: _boostScale.divisions.toDouble(),
  divisions: _boostScale.divisions,
  label: '${(p.inputVolume.clamp(1.0, MicProcessing.maxInputVolume) * 100).round()}%',
  onChanged: (at) => state.setMicProcessing(p.copyWith(inputVolume: _boostScale.value(at))),
);

/// Automatic volume, and while it's on, its three settings.
List<Widget> autoVolumeTiles(BuildContext context, AppState state, MicProcessing p) {
  final available = !appMicrophone || p.noiseSuppression;
  return [
    AppSwitchTile(
      value: available && p.autoGain,
      onChanged: available ? (on) => state.setMicProcessing(p.copyWith(autoGain: on)) : null,
      secondary: const Icon(Icons.tune),
      title: Text(context.l10n.automaticVolume),
      subtitle: Text(
        !available
            ? context.l10n.needsNoise
            : appMicrophone
            ? context.l10n.autoApp
            : context.l10n.autoWeb,
      ),
    ),
    if (available && p.autoGain)
      _ProfilePicker(
        value: p.autoGainProfile,
        hints: {
          EffectProfile.soft: context.l10n.softGain,
          EffectProfile.middle: context.l10n.middleGain,
          EffectProfile.hard: context.l10n.hardGain,
        },
        onChanged: (v) => state.setMicProcessing(p.copyWith(autoGainProfile: v)),
      ),
    if (available && p.autoGain && p.autoGainProfile == EffectProfile.custom) ...[
      _SliderTile(
        title: context.l10n.loudness,
        text: context.l10n.loudnessHint,
        value: p.levelTarget,
        min: -30,
        max: -12,
        divisions: 18,
        label: _db(p.levelTarget),
        onChanged: (v) => state.setMicProcessing(p.copyWith(levelTarget: v)),
      ),
      _SliderTile(
        title: context.l10n.maxGain,
        text: context.l10n.maxGainHint,
        value: p.levelMax,
        min: 0,
        max: 24,
        divisions: 24,
        label: _db(p.levelMax),
        onChanged: (v) => state.setMicProcessing(p.copyWith(levelMax: v)),
      ),
      _SliderTile(
        title: context.l10n.gate,
        text: appMicrophone
            ? context.l10n.gateApp
            : context.l10n.gateWeb,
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
Widget equaliserSection(BuildContext context, AppState state, MicProcessing p) => SettingsSection(context.l10n.equaliser, [
  AppSwitchTile(
    value: p.eq,
    onChanged: (on) => state.setMicProcessing(p.copyWith(eq: on)),
    secondary: const Icon(Icons.equalizer),
    title: Text(context.l10n.equaliser),
    subtitle: Text(
      isIOS
          ? context.l10n.eqIos
          : context.l10n.eqHint,
    ),
  ),
  if (p.eq)
    _ProfilePicker(
      value: p.eqProfile,
      hints: {
        EffectProfile.soft: context.l10n.softEq,
        EffectProfile.middle: context.l10n.middleEq,
        EffectProfile.hard: context.l10n.hardEq,
      },
      onChanged: (v) => state.setMicProcessing(p.copyWith(eqProfile: v)),
    ),
  if (p.eq && p.eqProfile == EffectProfile.custom) ...[
    _SliderTile(
      title: context.l10n.low,
      text: context.l10n.lowHint,
      value: p.eqLow,
      min: -12,
      max: 12,
      divisions: 48,
      label: _db(p.eqLow),
      onChanged: (v) => state.setMicProcessing(p.copyWith(eqLow: v)),
    ),
    _SliderTile(
      title: context.l10n.mid,
      text: context.l10n.midHint,
      value: p.eqMid,
      min: -12,
      max: 12,
      divisions: 48,
      label: _db(p.eqMid),
      onChanged: (v) => state.setMicProcessing(p.copyWith(eqMid: v)),
    ),
    _SliderTile(
      title: context.l10n.high,
      text: context.l10n.highHint,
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
            label: Text(context.l10n.restoreEq),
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
Widget compressorSection(BuildContext context, AppState state, MicProcessing p) => SettingsSection(context.l10n.compressor, [
  AppSwitchTile(
    value: p.compressor,
    onChanged: (on) => state.setMicProcessing(p.copyWith(compressor: on)),
    secondary: const Icon(Icons.compress),
    title: Text(context.l10n.compressor),
    subtitle: Text(
      isIOS
          ? context.l10n.compIos
          : context.l10n.compHint,
    ),
  ),
  if (p.compressor)
    _ProfilePicker(
      value: p.compProfile,
      hints: {
        EffectProfile.soft: context.l10n.softComp,
        EffectProfile.middle: context.l10n.middleComp,
        EffectProfile.hard: context.l10n.hardComp,
      },
      onChanged: (v) => state.setMicProcessing(p.copyWith(compProfile: v)),
    ),
  if (p.compressor && p.compProfile == EffectProfile.custom) ...[
    _SliderTile(
      title: context.l10n.compStarts,
      text: context.l10n.compStartsHint,
      value: p.compThreshold,
      min: -40,
      max: -6,
      divisions: 34,
      label: _db(p.compThreshold),
      onChanged: (v) => state.setMicProcessing(p.copyWith(compThreshold: v)),
    ),
    _SliderTile(
      title: context.l10n.strength,
      text: context.l10n.compStrength,
      value: p.compRatio,
      min: 1.5,
      max: 10,
      divisions: 17,
      label: '${p.compRatio.toStringAsFixed(p.compRatio == p.compRatio.roundToDouble() ? 0 : 1)}:1',
      onChanged: (v) => state.setMicProcessing(p.copyWith(compRatio: v)),
    ),
  ],
]);

Widget micSoundsTile(BuildContext context, AppState state) {
  final sounds = state.voice.micSounds;
  return ListTile(
    titleAlignment: ListTileTitleAlignment.top,
    leading: const Icon(Icons.music_note_outlined),
    title: Text(context.l10n.micSounds),
    subtitle: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(switch (sounds) {
          MicSounds.automatic =>
            context.l10n.soundsAuto,
          MicSounds.full => context.l10n.soundsFull,
          MicSounds.off => context.l10n.soundsOff,
        }),
        const SizedBox(height: 10),
        MicChoice<MicSounds>(
          labels: {MicSounds.automatic: context.l10n.auto, MicSounds.full: context.l10n.full, MicSounds.off: context.l10n.off},
          value: sounds,
          onChanged: state.setMicSounds,
        ),
      ],
    ),
  );
}

Widget recommendedMicTile(BuildContext context, AppState state) {
  final recommended = state.usingRecommendedMic;
  return ListTile(
    leading: Icon(recommended ? Icons.check_circle_outline : Icons.restore),
    title: Text(recommended ? context.l10n.usingRecommended : context.l10n.restoreMic),
    subtitle: Text(
      recommended
          ? context.l10n.recommendedHint
          : context.l10n.restoreHint,
    ),
    onTap: recommended ? null : state.restoreMicSettings,
  );
}
