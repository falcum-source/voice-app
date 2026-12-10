// A test Windows app can carry a second WebRTC library to compare with the usual one (see
// windows/runner/webrtc_library.h): Settings → Performance picks one, used from the next start, and the performance
// report says which one ran. Elsewhere there's only the usual one.
import 'webrtc_library_io.dart' if (dart.library.js_interop) 'webrtc_library_web.dart' as impl;

class WebRtcLibrary {
  WebRtcLibrary._();

  /// The trial library's name (its release and the commit it was built from), or null when this app has none.
  static String? get trialName => impl.trialName();

  /// What the trial (or the usual) library should fix, so testers know what to try with it; null when not given.
  static String? testNote({required bool trial}) => impl.testNote(trial: trial);

  /// What this start uses: the trial library, or the usual one.
  static bool get trialInUse => impl.inUse() == 'trial';

  /// The trial library was chosen, but the last start with it didn't finish (or it wouldn't load), so this start went
  /// back to the usual one.
  static bool get fellBack => impl.inUse() == 'usual-fallback';

  /// What the next start uses.
  static bool get trialChosen => impl.chosen() == 'trial' || impl.chosen() == 'trial-starting';

  static Future<void> choose({required bool trial}) => impl.choose(trial ? 'trial' : 'usual');

  /// Closes the app and opens it again, so a new choice is used.
  static Future<void> restart() => impl.restart();

  /// Once the app is up with the trial library: it started fine, so the next start may use it again.
  static Future<void> confirmStarted() async {
    if (impl.chosen() == 'trial-starting' && trialInUse) await impl.choose('trial');
  }

  /// For the performance report: which library ran, or null when there's no choice.
  static String? get reportLine {
    final name = trialName;
    if (name == null) return null;
    if (trialInUse) return 'trial ($name)';
    return fellBack ? 'usual (the trial library was chosen but didn\'t start)' : 'usual';
  }
}
