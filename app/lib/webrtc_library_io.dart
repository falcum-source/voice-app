// The Windows app's choice of WebRTC library (see webrtc_library.dart and windows/runner/webrtc_library.h): the trial
// libraries in webrtc-trial\, webrtc-trial-2\, ... next to the app, the choice in webrtc-library.txt there, and what this
// start did in the DESTINOVA_WEBRTC environment variable the app sets for itself before Flutter starts.
import 'dart:io';

import 'webrtc_library.dart' show TrialLibrary;

String get _folder => File(Platform.resolvedExecutable).parent.path;

File get _choiceFile => File('$_folder${Platform.pathSeparator}webrtc-library.txt');

String? _read(String path) {
  try {
    final text = File(path).readAsStringSync().trim();
    return text.isEmpty ? null : text;
  } catch (_) {
    return null;
  }
}

List<TrialLibrary>? _trials;

List<TrialLibrary> trials() {
  if (_trials != null) return _trials!;
  final found = <TrialLibrary>[];
  if (Platform.isWindows) {
    final sep = Platform.pathSeparator;
    for (var i = 1; i <= 9; i++) {
      final id = i == 1 ? 'trial' : 'trial-$i';
      final dir = '$_folder${sep}webrtc-$id$sep';
      try {
        if (!File('${dir}libwebrtc.dll').existsSync()) continue;
      } catch (_) {
        continue;
      }
      found.add(TrialLibrary(id, _read('${dir}name.txt') ?? 'trial library', _read('${dir}test.txt')));
    }
  }
  return _trials = found;
}

/// What the usual library should fix (webrtc-usual-test.txt; see add-webrtc-trial.ps1).
String? usualTestNote() => Platform.isWindows ? _read('$_folder${Platform.pathSeparator}webrtc-usual-test.txt') : null;

String inUse() => Platform.isWindows ? (Platform.environment['DESTINOVA_WEBRTC'] ?? 'usual') : 'usual';

String chosen() => _read(_choiceFile.path) ?? 'usual';

Future<void> choose(String choice) async {
  if (trials().isEmpty) return;
  await _choiceFile.writeAsString(choice, flush: true);
}

Future<void> restart() async {
  // --restart: the new copy waits for this one to close instead of handing over to it (windows/runner/main.cpp).
  await Process.start(Platform.resolvedExecutable, const ['--restart'], mode: ProcessStartMode.detached);
  exit(0);
}
