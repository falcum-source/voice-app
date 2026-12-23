// Why the Android or Windows app last closed unexpectedly (see MainActivity.kt and windows/runner/crash_windows.h):
// looked up at each start. A new one is sent to the server for us to read and kept on the device; on Android it is
// also shown with a "Copy report" button (Windows sends it quietly; see main.dart).
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';
import 'audio_mode.dart' show isAndroid;
import 'ui/theme.dart';
import 'updater.dart' show appVersion;

class CrashReports {
  static const _channel = MethodChannel('destinova/crashes');
  static const savedKey = 'lastCrashReport';
  static const _unsentKey = 'crashReportsUnsent';

  /// Sends [report], and those (the newest three) that couldn't be sent at an earlier start, as there was no connection.
  static Future<void> _send(SharedPreferences prefs, Api api, [Map<String, dynamic>? report]) async {
    var waiting = [...?prefs.getStringList(_unsentKey), if (report != null) jsonEncode(report)];
    if (waiting.length > 3) waiting = waiting.sublist(waiting.length - 3);
    for (final one in [...waiting]) {
      await prefs.setStringList(_unsentKey, waiting);
      try {
        await api.sendCrashReports(jsonDecode(one) as Map<String, dynamic>);
      } catch (e) {
        debugPrint('Crash report not sent: $e');
        // One the server refuses wouldn't be taken the next time either.
        if (e is! ApiException || e.temporary) return;
      }
      waiting.remove(one);
    }
    await prefs.remove(_unsentKey);
  }

  /// The newest unexpected close since the last start, as text to show and copy; null if there was none.
  static Future<String?> check(SharedPreferences prefs, Api api) async {
    final windows = !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;
    if (!isAndroid && !windows) return null;
    final platform = windows ? 'Windows' : 'Android';
    try {
      final now = DateTime.now().millisecondsSinceEpoch;
      // The first time, the last three days (crashes from before this version are still on record).
      final checkedAt = prefs.getInt('crashCheckedAt') ?? now - 3 * 864e5.toInt();
      final found = await _channel.invokeMapMethod<String, dynamic>('since', {'since': checkedAt});
      await prefs.setInt('crashCheckedAt', now);
      final reports = [for (final r in found?['reports'] as List? ?? const []) Map<String, dynamic>.from(r as Map)];
      if (found == null || reports.isEmpty) {
        unawaited(_send(prefs, api));
        return null;
      }
      // A crash while the app was already closing (quit from the tray or the close button) is sent to us, but the
      // person saw it close as they asked, so it isn't shown as "closed unexpectedly".
      final shown = reports.where((r) => r['closing'] != true).toList();
      final device = found['device'] as String?;
      final os = found['os'] as String?;
      unawaited(
        _send(prefs, api, {
          'platform': platform.toLowerCase(),
          'appVersion': appVersion.isEmpty ? 'dev' : appVersion,
          'device': device,
          'os': os,
          'reports': reports,
        }),
      );
      final text = StringBuffer()
        ..writeln('$appName crash report')
        ..writeln('App: ${appVersion.isEmpty ? 'dev' : appVersion} ($platform)')
        ..writeln('${windows ? 'Computer' : 'Phone'}: $device, $os');
      if (shown.isEmpty) return null;
      for (final r in shown) {
        final at = DateTime.fromMillisecondsSinceEpoch((r['at'] as num).toInt());
        final froze = '${r['reason']}'.startsWith('FREEZE');
        text
          ..writeln()
          ..writeln(
            '${froze ? 'Froze' : 'Closed'}: ${at.toIso8601String().substring(0, 19).replaceFirst('T', ' ')} '
            '(${r['reason']})',
          );
        if (r['description'] case final String d) text.writeln('Details: $d');
        if (r['trace'] case final String t when t.isNotEmpty) text.writeln(t.trim());
      }
      final report = text.toString();
      await prefs.setString(savedKey, report);
      return report;
    } catch (e) {
      debugPrint('Crash check failed: $e');
      return null;
    }
  }
}

/// "Destinova closed unexpectedly", with the report and a button to copy it.
Future<void> showCrashReport(BuildContext context, String report, {bool justHappened = true}) => showDialog<void>(
  context: context,
  builder: (context) => AlertDialog(
    scrollable: true,
    title: Text(justHappened ? '$appName closed unexpectedly' : 'Last crash report'),
    content: SizedBox(
      width: 480,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            justHappened
                ? 'The app saved this report on your device and tried to send a copy automatically. '
                      'You can find it again in Settings.'
                : 'If you share this report with support, include what you were doing when the app closed.',
          ),
          const SizedBox(height: 12),
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 200),
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(color: Colors.black26, borderRadius: BorderRadius.circular(8)),
              child: SingleChildScrollView(
                primary: false,
                child: SelectableText(
                  report,
                  style: const TextStyle(fontFamily: 'monospace', fontSize: 11, color: mutedText),
                ),
              ),
            ),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close')),
      FilledButton.icon(
        icon: const Icon(Icons.copy_rounded, size: 18),
        label: const Text('Copy report'),
        onPressed: () async {
          try {
            await Clipboard.setData(ClipboardData(text: report));
          } on PlatformException {
            if (context.mounted && ModalRoute.of(context)?.isCurrent == true) {
              showMessage(context, 'Couldn’t copy the report. Select the text to copy it manually.');
            }
            return;
          }
          if (!context.mounted || ModalRoute.of(context)?.isCurrent != true) return;
          ScaffoldMessenger.maybeOf(context)?.showSnackBar(const SnackBar(content: Text('Report copied.')));
          Navigator.pop(context);
        },
      ),
    ],
  ),
);
