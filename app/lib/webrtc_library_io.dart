// The Windows app's choice of WebRTC library (see webrtc_library.dart and windows/runner/webrtc_library.h): the trial
// library in webrtc-trial\ next to the app, the choice in webrtc-library.txt there, and what this start did in the
// DESTINOVA_WEBRTC environment variable the app sets for itself before Flutter starts.
import 'dart:io';

import 'desktop.dart';

String get _folder => File(Platform.resolvedExecutable).parent.path;

File get _choiceFile => File('$_folder${Platform.pathSeparator}webrtc-library.txt');

String? _name;
bool _looked = false;

String? trialName() {
  if (!Platform.isWindows) return null;
  if (_looked) return _name;
  _looked = true;
  final dir = '$_folder${Platform.pathSeparator}webrtc-trial${Platform.pathSeparator}';
  try {
    if (!File('${dir}libwebrtc.dll').existsSync()) return null;
    final name = File('${dir}name.txt');
    _name = name.existsSync() ? name.readAsStringSync().trim() : 'trial library';
    if (_name!.isEmpty) _name = 'trial library';
  } catch (_) {
    _name = null;
  }
  return _name;
}

String inUse() => Platform.isWindows ? (Platform.environment['DESTINOVA_WEBRTC'] ?? 'usual') : 'usual';

String chosen() {
  try {
    return _choiceFile.readAsStringSync().trim();
  } catch (_) {
    return 'usual';
  }
}

Future<void> choose(String choice) async {
  if (trialName() == null) return;
  await _choiceFile.writeAsString(choice, flush: true);
}

Future<void> restart() async {
  // Its icon leaves the tray now.
  await Desktop.quitting();
  // --restart: the new copy waits for this one to close instead of handing over to it (windows/runner/main.cpp).
  await Process.start(Platform.resolvedExecutable, const ['--restart'], mode: ProcessStartMode.detached);
  exit(0);
}
