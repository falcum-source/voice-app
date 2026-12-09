// iPhone, "Tune to my voice": records about 15 seconds of your microphone in a call (talking, a quiet moment, a few
// taps on the phone), then picks the noise suppression's strength, the gate's levels, the low cut and, for a quiet
// voice, a mic boost (native/mic_tune.h, run in ios/Runner/MicCleanup.m). The recording never leaves the phone and is
// thrown away once it's tuned. Friends hear you as usual while it records.
import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../audio_mode.dart';
import '../state.dart';

/// The Settings tile: what's tuned now, tune (again), or back to the standard settings.
class MicTuneTile extends StatelessWidget {
  const MicTuneTile({super.key, required this.state});

  final AppState state;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<MicTune?>(
      valueListenable: phoneMicTune,
      builder: (context, tune, _) => ListTile(
        leading: const Icon(Icons.auto_fix_high_outlined),
        title: Text(tune == null ? 'Tune to my voice' : 'Tuned to your voice'),
        subtitle: Text(
          tune == null
              ? 'In a call with headphones: talk for 15 seconds and the noise suppression adjusts itself to your voice '
                    'and room.'
              : 'Opens for sound above ${tune.open.round()} dB, low cut at ${tune.lowCut.round()} Hz. Tap to tune again.',
        ),
        isThreeLine: true,
        trailing: tune == null
            ? const Icon(Icons.chevron_right)
            : TextButton(onPressed: () => state.setMicTune(null), child: const Text('Standard')),
        onTap: () => _start(context),
      ),
    );
  }

  void _start(BuildContext context) {
    final messenger = ScaffoldMessenger.of(context);
    if (!state.voice.connected) {
      messenger.showSnackBar(
        const SnackBar(content: Text('Join a voice channel first: it tunes on your microphone in the call.')),
      );
      return;
    }
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => MicTuneDialog(state: state),
    );
  }
}

enum _Step { starting, recording, tuning, done, failed }

class MicTuneDialog extends StatefulWidget {
  const MicTuneDialog({super.key, required this.state});

  final AppState state;

  @override
  State<MicTuneDialog> createState() => _MicTuneDialogState();
}

class _MicTuneDialogState extends State<MicTuneDialog> {
  static const _length = 15.0; // seconds
  static const _least = 8.0; // "Done" before the end, from here

  _Step _step = _Step.starting;
  double _seconds = 0;
  double _level = -100;
  String _problem = '';
  MicTune? _tune;
  Timer? _timer;
  int _silentTicks = 0;

  @override
  void initState() {
    super.initState();
    _begin();
  }

  @override
  void dispose() {
    _timer?.cancel();
    if (_step == _Step.recording || _step == _Step.starting) unawaited(cancelMicTune());
    super.dispose();
  }

  Future<void> _begin() async {
    final started = await startMicTune();
    if (!mounted) return;
    if (started != 'recording') {
      setState(() {
        _step = _Step.failed;
        _problem = started == 'callMode'
            ? 'Tuning works with headphones in. Without them Apple’s own call processing cleans up your voice, and '
                  'Apple’s Voice Isolation (below) is the setting to try.'
            : 'The microphone couldn’t be recorded. Try again in a moment.';
      });
      return;
    }
    setState(() {
      _step = _Step.recording;
      _seconds = 0;
      _silentTicks = 0;
    });
    _timer = Timer.periodic(const Duration(milliseconds: 200), (_) => _poll());
  }

  Future<void> _poll() async {
    final status = await micTuneStatus();
    if (!mounted || _step != _Step.recording) return;
    _silentTicks = status.seconds == 0 ? _silentTicks + 1 : 0;
    setState(() {
      _seconds = status.seconds;
      _level = status.level;
    });
    if (status.seconds >= _length || (!status.recording && status.seconds > 0)) unawaited(_finish());
  }

  Future<void> _finish() async {
    _timer?.cancel();
    if (_step != _Step.recording) return;
    setState(() => _step = _Step.tuning);
    final tune = await finishMicTune();
    if (!mounted) return;
    setState(() {
      if (tune == null) {
        _step = _Step.failed;
        _problem = 'Tuning didn’t work. Try again in a moment.';
      } else if (tune.error != 0) {
        _step = _Step.failed;
        _problem = switch (tune.error) {
          2 => 'There wasn’t enough talking in it. Try again and talk a bit more (unmuted).',
          3 => 'There was no quiet moment in it. Try again and stop talking for a few seconds.',
          _ => 'That was too short. Try again and keep going a bit longer.',
        };
      } else {
        _step = _Step.done;
        _tune = tune;
      }
    });
  }

  Future<void> _use() async {
    final tune = _tune;
    if (tune == null) return;
    final state = widget.state;
    final processing = state.voice.processing;
    await state.setMicTune(tune);
    // Strength, and a boost only when the voice came in quiet (and never lower than one already set).
    await state.setMicProcessing(
      processing.copyWith(
        noiseStrength: tune.strength,
        inputVolume: tune.boost > processing.inputVolume + 0.05 ? tune.boost : processing.inputVolume,
      ),
    );
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Tune to my voice'),
      content: SizedBox(width: 360, child: _content(context)),
      actions: switch (_step) {
        _Step.starting || _Step.tuning => const [],
        _Step.recording => [
          TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
          FilledButton(onPressed: _seconds >= _least ? _finish : null, child: const Text('Done')),
        ],
        _Step.failed => [
          TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Close')),
          if (!_problem.startsWith('Tuning works with headphones'))
            FilledButton(
              onPressed: () {
                setState(() => _step = _Step.starting);
                _begin();
              },
              child: const Text('Try again'),
            ),
        ],
        _Step.done => [
          TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Don’t use')),
          FilledButton(onPressed: _use, child: const Text('Use it')),
        ],
      },
    );
  }

  Widget _content(BuildContext context) {
    switch (_step) {
      case _Step.starting:
      case _Step.tuning:
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 8),
            const CircularProgressIndicator(),
            const SizedBox(height: 16),
            Text(_step == _Step.tuning ? 'Trying every setting on your recording…' : 'Starting…'),
          ],
        );
      case _Step.recording:
        // The level from -70 dB (nothing) to -10 dB (loud).
        final level = ((_level + 70) / 60).clamp(0.0, 1.0);
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Talk the way you do in a game, for about 15 seconds. Somewhere in it, stop for a few seconds and tap '
              'or rub the phone a couple of times.\n\nFriends hear you as usual. The recording stays on your phone '
              'and is deleted once it’s tuned.',
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                const Icon(Icons.mic, size: 18),
                const SizedBox(width: 8),
                Expanded(child: LinearProgressIndicator(value: level, minHeight: 6)),
              ],
            ),
            const SizedBox(height: 12),
            LinearProgressIndicator(value: (_seconds / _length).clamp(0.0, 1.0)),
            const SizedBox(height: 6),
            Text(
              _silentTicks >= 15
                  ? 'Nothing coming in yet. Is your microphone muted?'
                  : '${_seconds.floor()} of ${_length.round()} seconds',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        );
      case _Step.failed:
        return Text(_problem);
      case _Step.done:
        final t = _tune!;
        final strength = switch (t.strength) {
          1 => 'Light',
          3 => 'Strong',
          _ => 'Normal',
        };
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Your voice came in at ${t.voice.round()} dB, the room at ${t.room.round()} dB'
              '${t.tapBlocks > 0 ? ', taps and knocks at ${t.taps.round()} dB' : ''}.',
            ),
            const SizedBox(height: 12),
            Text('Noise suppression: $strength'),
            Text('Opens for sound above ${t.open.round()} dB'),
            Text('Low cut: ${t.lowCut.round()} Hz'),
            if (t.boost > widget.state.voice.processing.inputVolume + 0.05)
              Text('Mic boost: ${(t.boost * 100).round()}% (you came in quiet)'),
            const SizedBox(height: 12),
            Text(
              'On your recording this keeps ${(t.kept * 100).round()}% of your words and lets '
              '${(t.noiseOut * 100).round()}% of the noise through.',
            ),
            if (t.tapBlocks == 0) ...[
              const SizedBox(height: 8),
              Text(
                'No taps were heard, so it’s tuned for your voice and room only.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ],
        );
    }
  }
}
