// Settings → Performance: how much the app uses right now (with a live graph, also in a window of its own on Windows),
// and recording it for a report that's sent to us by itself (see performance.dart).
import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:material_ui/material_ui.dart';

import '../app_usage.dart';
import '../file_saver.dart';
import '../main.dart';
import '../performance.dart';
import '../stream_out.dart';
import '../webrtc_library.dart';
import 'perf_graph.dart';
import 'perf_graph_window.dart';
import 'settings_screen.dart' show SettingsControl, SettingsPage, SettingsSection;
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

  bool get _share {
    final state = AppScope.of(context);
    final id = state.user?.id;
    return id != null && (state.prefs.getBool(PerformanceRecorder.sharingKey(id)) ?? PerformanceRecorder.sendsByDefault);
  }

  void _start() {
    final state = AppScope.of(context);
    recorder.start(state.voice, api: state.api, share: _share);
    // On Windows the graph opens in its own window, to keep an eye on next to a game.
    if (PerfGraphWindow.available) unawaited(PerfGraphWindow.instance.open(state.voice));
  }

  Future<String?> _export() async {
    final state = AppScope.of(context);
    final session = state.api.token;
    final started = recorder.recordingStarted;
    bool current() => mounted && session == state.api.token && started == recorder.recordingStarted;
    await StreamOut.instance.loadStats();
    if (!current()) return null;
    final text = await recorder.report(state.voice, userGesture: true);
    return current() ? text : null;
  }

  Future<void> _copy() async {
    final text = await _export();
    if (text == null || !mounted) return;
    await Clipboard.setData(ClipboardData(text: text));
    if (mounted) _say('Report copied. Paste it in a ticket or a message to us.');
  }

  Future<void> _save() async {
    final now = DateTime.now();
    String two(int n) => n.toString().padLeft(2, '0');
    final name = 'destinova-performance-${now.year}-${two(now.month)}-${two(now.day)}-${two(now.hour)}${two(now.minute)}.txt';
    final text = await _export();
    if (text == null || !mounted) return;
    final saved = await saveFile(name, 'text/plain', utf8.encode(text));
    if (mounted && saved.message != null) _say(saved.message!);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: recorder,
    builder: (context, _) => SettingsPage(title: 'Performance', builder: _items),
  );

  static String _withTest(String text, String? test) => test == null ? text : '$text\nTo test: $test';

  /// Test Windows apps with trial WebRTC libraries: which one to use, to compare them (see webrtc_library.dart).
  Widget _webrtcLibrary() {
    final now = WebRtcLibrary.inUse;
    final next = WebRtcLibrary.chosen;
    final trials = WebRtcLibrary.trials;
    Widget option(String id, String title, String subtitle) => ListTile(
      leading: Icon(id == next ? Icons.radio_button_checked_rounded : Icons.radio_button_unchecked_rounded),
      title: Text(title + (id == now ? ' · in use now' : '')),
      subtitle: Text(subtitle),
      onTap: id == next
          ? null
          : () async {
              await WebRtcLibrary.choose(id);
              if (mounted) setState(() {});
            },
    );
    return SettingsSection('WebRTC library (test app)', [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
        child: Text(
          'This test app has ${trials.length + 1} versions of the library that sends and plays screens and voice. Each '
          'says what it should fix: try that with it, record a report, and tell us how it went. A change is used when '
          'the app starts again.',
          style: const TextStyle(color: mutedText),
        ),
      ),
      option(WebRtcLibrary.usual, 'Usual', _withTest('Default library', WebRtcLibrary.usualTest)),
      for (var i = 0; i < trials.length; i++)
        option(
          trials[i].id,
          trials[i].name.split(' ').first == 'webrtc-win-motion-1440'
              ? 'Trial · Motion 1440p'
              : trials.length == 1 ? 'Trial' : 'Trial ${i + 1}',
          _withTest(trials[i].name, trials[i].test),
        ),
      if (WebRtcLibrary.fellBack)
        const ListTile(
          dense: true,
          leading: Icon(Icons.warning_amber_rounded, color: danger),
          title: Text('The app didn’t start properly with the trial library last time, so it went back to the usual one.'),
        ),
      if (next != now)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
          child: Align(
            alignment: Alignment.centerLeft,
            child: FilledButton.icon(
              onPressed: () async {
                await AppScope.of(context).prepareForExit();
                await WebRtcLibrary.restart();
              },
              icon: const Icon(Icons.restart_alt_rounded),
              label: const Text('Restart now to switch'),
            ),
          ),
        ),
    ]);
  }

  List<Widget> _items() {
    final state = AppScope.of(context);
    final id = state.user?.id;
    final share = _share;
    final s = recorder.latest;
    final u = s?.usage;
    final recording = recorder.recording;
    final count = recorder.samples.length;
    final started = recorder.recordingStarted;
    final length = started == null ? null : (recorder.recordingStopped ?? DateTime.now()).difference(started);
    return [
      Padding(
        padding: const EdgeInsets.fromLTRB(4, 0, 4, 16),
        child: Text(
          'Readings update every two seconds. Recording continues when you leave this page. '
          'You can copy or save the report after stopping.',
          style: const TextStyle(color: mutedText),
        ),
      ),
      SettingsSection('Recording', [
        if (id != null)
          AppSwitchTile(
            title: const Text('Send performance reports automatically'),
            subtitle: Text(share
                ? 'Destinova receives account-linked diagnostics every minute while recording and when you stop. Reports are encrypted.'
                : 'Recordings stay on this device. Enable to share device, call and stream diagnostics with Destinova.'),
            value: share,
            onChanged: recording ? null : (value) async {
              final saved = await state.prefs.setBool(PerformanceRecorder.sharingKey(id), value);
              if (!mounted) return;
              setState(() {});
              if (!saved) _say('Couldn’t save the setting on this device.');
            },
          ),
        SettingsControl(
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
          control: (_) => FilledButton(
            onPressed: () => recording ? recorder.stop() : _start(),
            child: Text(recording ? 'Stop' : (count == 0 ? 'Start recording' : 'Record again')),
          ),
        ),
        if (count > 0 && (recorder.sentAt != null || recorder.sendError != null))
          ListTile(
            dense: true,
            leading: Icon(
              recorder.sendError == null ? Icons.cloud_done_outlined : Icons.cloud_off_outlined,
              color: recorder.sendError == null ? null : danger,
            ),
            title: Text(
              recorder.sendError == null
                  ? 'Sent to Destinova at ${_clock(recorder.sentAt!)}${recording ? ' (sent again every minute)' : ''}'
                  : 'Couldn’t send it: ${recorder.sendError}',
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
      if (state.voice.canTestSingleConnection)
        SettingsSection('Voice connection', [
          AppSwitchTile(
            title: const Text('Use one WebRTC connection (trial)'),
            subtitle: const Text('Send and receive on one connection to try joining faster. Applies on your next call.'),
            value: state.voice.singleConnection,
            onChanged: (value) async {
              setState(() => state.voice.singleConnection = value);
              final saved = await state.prefs.setBool('testSingleConnection', value);
              if (mounted && !saved) _say('Couldn’t save the setting on this device.');
            },
          ),
        ]),
      if (WebRtcLibrary.trials.isNotEmpty) _webrtcLibrary(),
      SettingsSection('Live graph', [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          child: PerfCharts(samples: recorder.recent),
        ),
        if (PerfGraphWindow.available)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                onPressed: () => unawaited(PerfGraphWindow.instance.open(AppScope.of(context).voice)),
                icon: const Icon(Icons.open_in_new_rounded),
                label: const Text('Open graph in its own window'),
              ),
            ),
          ),
      ]),
      SettingsSection('Right now', [
        if (u == null)
          ListTile(
            leading: const Icon(Icons.memory_rounded),
            title: Text(s == null ? 'Reading…' : 'This device doesn’t tell how much the app uses.'),
            subtitle: s == null || usageProblem == null ? null : Text(usageProblem!),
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
              title: Text(u.memoryLabel),
              subtitle: u.privateRamMb == null && u.gpuMemoryMb == null
                  ? null
                  : Text([
                      if (u.privateRamMb != null) 'Private committed memory: ${u.memoryMb!.round()} MB',
                      if (u.gpuMemoryMb != null) 'Graphics memory: ${u.gpuMemoryMb!.round()} MB',
                    ].join(' · ')),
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

  static String _clock(DateTime t) => '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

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
