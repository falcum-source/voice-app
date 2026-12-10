// Alone in a voice room for 5 minutes, you're taken out of voice (VoiceController.aloneLimit). A minute before, a
// popup asks whether you're still there, with the time left; afterwards, one says why you left.
import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../voice.dart';
import 'theme.dart';

/// "Still there?": Stay starts the time again, Leave now hangs up. Closes itself when it's no longer needed (someone
/// joined, you left, or the time ran out).
Future<void> showStillThere(BuildContext context, VoiceController voice) async {
  if (voice.aloneLeaveAt.value == null) return;
  final stay = await showAppDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _StillThere(voice),
  );
  if (stay == true) voice.stayAlone();
  if (stay == false) unawaited(voice.leave());
}

/// Says you were taken out of voice because nobody else was in it.
Future<void> showLeftAlone(BuildContext context) => showAppDialog<void>(
  context: context,
  builder: (context) => AlertDialog(
    title: const Text('You left voice'),
    content: Text('Nobody else was in voice for ${VoiceController.aloneLimit.inMinutes} minutes, so you were taken out.'),
    actions: [FilledButton(onPressed: () => Navigator.pop(context), child: const Text('OK'))],
  ),
);

class _StillThere extends StatefulWidget {
  const _StillThere(this.voice);
  final VoiceController voice;

  @override
  State<_StillThere> createState() => _StillThereState();
}

class _StillThereState extends State<_StillThere> {
  late final Timer _tick;
  bool _closed = false;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}));
    widget.voice.aloneLeaveAt.addListener(_changed);
  }

  void _changed() {
    if (widget.voice.aloneLeaveAt.value == null) _close(null);
  }

  void _close(bool? stay) {
    if (_closed || !mounted) return;
    _closed = true;
    Navigator.pop(context, stay);
  }

  @override
  void dispose() {
    _tick.cancel();
    widget.voice.aloneLeaveAt.removeListener(_changed);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final at = widget.voice.aloneLeaveAt.value;
    final left = at == null ? 0 : at.difference(DateTime.now()).inSeconds.clamp(0, 999);
    return AlertDialog(
      title: const Text('Still there?'),
      content: Text(
        'Nobody else is in voice. You’ll leave in $left ${left == 1 ? 'second' : 'seconds'} unless you stay.',
      ),
      actions: [
        TextButton(onPressed: () => _close(false), child: const Text('Leave now')),
        FilledButton(onPressed: () => _close(true), child: const Text('Stay')),
      ],
    );
  }
}
