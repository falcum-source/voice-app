// Settings → Performance: how much the app uses right now, and recording it for a report (see performance.dart).
import 'dart:convert';

import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:material_ui/material_ui.dart';

import '../app_usage.dart';
import '../file_saver.dart';
import '../main.dart';
import '../performance.dart';
import 'settings_screen.dart' show SettingsPage, SettingsSection;
import 'theme.dart';

class PerformanceScreen extends StatefulWidget {
  const PerformanceScreen({super.key});

  @override
  State<PerformanceScreen> createState() => _PerformanceScreenState();
}

class _PerformanceScreenState extends State<PerformanceScreen> {
  final recorder = PerformanceRecorder.instance;
  bool _shown = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_shown) {
      _shown = true;
      recorder.show(AppScope.of(context).voice);
    }
  }

  @override
  void dispose() {
    recorder.hide();
    super.dispose();
  }

  void _say(String text) => ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(text)));

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: recorder.report(AppScope.of(context).voice)));
    _say('Report copied. Paste it in a ticket or a message to us.');
  }

  Future<void> _save() async {
    final now = DateTime.now();
    String two(int n) => n.toString().padLeft(2, '0');
    final name = 'destinova-performance-${now.year}-${two(now.month)}-${two(now.day)}-${two(now.hour)}${two(now.minute)}.txt';
    final saved = await saveFile(name, 'text/plain', utf8.encode(recorder.report(AppScope.of(context).voice)));
    if (saved.message != null) _say(saved.message!);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: recorder,
    builder: (context, _) => SettingsPage(title: 'Performance', builder: _items),
  );

  List<Widget> _items() {
    final s = recorder.latest;
    final u = s?.usage;
    final recording = recorder.recording;
    final count = recorder.samples.length;
    final started = recorder.recordingStarted;
    final length = started == null ? null : (recorder.recordingStopped ?? DateTime.now()).difference(started);
    return [
      const Padding(
        padding: EdgeInsets.fromLTRB(4, 0, 4, 16),
        child: Text(
          'How much Destinova uses, updated every 2 seconds. To send us a report: start recording, share your screen '
          'or watch a stream for a minute or two, then stop and copy or save the report. Recording goes on when you '
          'leave this page.',
          style: TextStyle(color: mutedText),
        ),
      ),
      SettingsSection('Recording', [
        ListTile(
          leading: Icon(
            recording ? Icons.fiber_manual_record_rounded : Icons.radio_button_unchecked,
            color: recording ? danger : null,
          ),
          title: Text(
            recording
                ? 'Recording · ${_length(length)} · $count readings'
                : count == 0
                ? 'Not recording'
                : 'Recorded ${_length(length)} · $count readings',
          ),
          trailing: FilledButton(
            onPressed: () => recording ? recorder.stop() : recorder.start(AppScope.of(context).voice),
            child: Text(recording ? 'Stop' : (count == 0 ? 'Start recording' : 'Record again')),
          ),
        ),
        if (count > 0)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(onPressed: _copy, icon: const Icon(Icons.copy_rounded), label: const Text('Copy report')),
                OutlinedButton.icon(onPressed: _save, icon: const Icon(Icons.save_alt_rounded), label: const Text('Save report')),
                TextButton(onPressed: recorder.clear, child: const Text('Clear')),
              ],
            ),
          ),
      ]),
      SettingsSection('Right now', [
        if (u == null)
          ListTile(
            leading: const Icon(Icons.memory_rounded),
            title: Text(s == null ? 'Reading…' : 'This device doesn’t tell how much the app uses.'),
          )
        else ...[
          ListTile(
            leading: const Icon(Icons.memory_rounded),
            title: Text('Processor: ${_pct(u.cpuOfOneCore)} of one core'),
            subtitle: Text(
              '${_pct(u.cpu)} of the whole processor (${u.cores} cores), as Task Manager shows it'
              '${u.systemCpu == null ? '' : '. Whole computer: ${_pct(u.systemCpu)}'}',
            ),
          ),
          if (u.gpu.isNotEmpty)
            ListTile(
              leading: const Icon(Icons.videogame_asset_outlined),
              title: Text('Graphics card: ${_pct(u.gpuBusiest)}'),
              subtitle: Text(_engineText(u)),
            ),
          if (u.memoryMb != null)
            ListTile(
              leading: const Icon(Icons.developer_board_rounded),
              title: Text('Memory: ${u.memoryMb!.round()} MB'),
              subtitle: u.gpuMemoryMb == null ? null : Text('Graphics memory: ${u.gpuMemoryMb!.round()} MB'),
            ),
        ],
      ]),
      if (s != null && (s.sent.isNotEmpty || s.watched.isNotEmpty))
        SettingsSection('In the call', [
          if (s.captured case final c?)
            ListTile(
              leading: const Icon(Icons.screen_share_outlined),
              title: Text('Capturing ${c.width ?? '?'}x${c.height ?? '?'} at ${c.fps?.round() ?? '?'} fps'),
            ),
          for (final c in s.sent)
            ListTile(
              leading: const Icon(Icons.upload_rounded),
              title: Text(PerformanceRecorder.copyLine(c)),
              subtitle: c.encoder == null ? null : Text(c.encoder!, style: const TextStyle(fontSize: 12)),
            ),
          for (final w in s.watched)
            ListTile(
              leading: const Icon(Icons.download_rounded),
              title: Text(PerformanceRecorder.streamLine(w)),
              subtitle: w.decoder == null ? null : Text(w.decoder!, style: const TextStyle(fontSize: 12)),
            ),
        ]),
      if (recorder.machine case final m?)
        if (m.processor != null || m.graphicsCards.isNotEmpty)
          SettingsSection('This computer', [
            if (m.processor != null)
              ListTile(leading: const Icon(Icons.memory_rounded), title: Text(m.processor!)),
            for (final card in m.graphicsCards)
              ListTile(leading: const Icon(Icons.videogame_asset_outlined), title: Text(card)),
          ]),
    ];
  }

  static String _pct(double? v) => v == null ? '–' : '${v.round()}%';

  static String _length(Duration? d) {
    if (d == null) return '0 s';
    return d.inMinutes == 0 ? '${d.inSeconds} s' : '${d.inMinutes} min ${d.inSeconds % 60} s';
  }

  // "3D 22%, encoding 25%, decoding 0%, copying 3%" (busiest engine of each kind).
  static String _engineText(AppUsage u) {
    const names = {'3D': 'drawing (3D)', 'VideoEncode': 'encoding', 'VideoDecode': 'decoding', 'Copy': 'copying'};
    return [
      for (final e in names.entries)
        if (u.gpuEngine(e.key) != null) '${e.value} ${_pct(u.gpuEngine(e.key))}',
    ].join(', ');
  }
}
