// A test Windows app can carry trial WebRTC libraries to compare with the usual one (see
// windows/runner/webrtc_library.h): Settings → Performance picks one, used from the next start, and the performance
// report says which one ran. Elsewhere there's only the usual one.
import 'webrtc_library_io.dart' if (dart.library.js_interop) 'webrtc_library_web.dart' as impl;

/// A trial library in this test app: [id] is the choice ("trial", "trial-2", ...), [name] its release and the commit
/// it was built from, [test] what it should fix (so testers know what to try with it), when given.
class TrialLibrary {
  const TrialLibrary(this.id, this.name, this.test);
  final String id;
  final String name;
  final String? test;
}

class WebRtcLibrary {
  WebRtcLibrary._();

  static const usual = 'usual';

  /// The trial libraries this app has; empty when it has none.
  static List<TrialLibrary> get trials => impl.trials();

  /// What the usual library should fix, when given.
  static String? get usualTest => impl.usualTestNote();

  /// What this start uses: a trial library's id, or [usual].
  static String get inUse {
    final now = impl.inUse();
    return trials.any((t) => t.id == now) ? now : usual;
  }

  /// A trial library was chosen, but the last start with it didn't finish (or it wouldn't load), so this start went
  /// back to the usual one.
  static bool get fellBack => impl.inUse() == 'usual-fallback';

  /// What the next start uses.
  static String get chosen {
    var c = impl.chosen();
    if (c.endsWith('-starting')) c = c.substring(0, c.length - '-starting'.length);
    return trials.any((t) => t.id == c) ? c : usual;
  }

  static Future<void> choose(String id) => impl.choose(id);

  /// Closes the app and opens it again, so a new choice is used.
  static Future<void> restart() => impl.restart();

  /// Once the app is up with a trial library: it started fine, so the next start may use it again.
  static Future<void> confirmStarted() async {
    final now = inUse;
    if (now != usual && impl.chosen() == '$now-starting') await impl.choose(now);
  }

  /// For the performance report: which library ran, or null when there's no choice.
  static String? get reportLine {
    if (trials.isEmpty) return null;
    final now = inUse;
    for (final t in trials) {
      if (t.id == now) return 'trial (${t.name})${t.test == null ? '' : ', to test: ${t.test}'}';
    }
    return fellBack ? 'usual (the trial library was chosen but didn\'t start)' : 'usual';
  }
}
