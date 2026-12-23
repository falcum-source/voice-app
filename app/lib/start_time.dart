// How long the app took to open, shown in the performance report: until its first screen was drawn, and until your
// servers, chats and friends had loaded. The Windows app counts from the moment Windows started it (--started=, from
// windows/runner/main.cpp); elsewhere from when the app's own code began.

/// The app's last start, measured.
class StartTime {
  StartTime._();

  static DateTime? _processStart;
  static final _sinceDart = Stopwatch();

  /// Until the app's first screen was drawn.
  static Duration? onScreen;

  /// Until what you see after signing in had loaded (or the sign-in screen showed).
  static Duration? loaded;

  /// The Windows app's update check at its first start after the computer starts (the app waits for its answer).
  static Duration? updateCheck;

  /// How much of it the app was ready to open and only waited for the answer.
  static Duration? updateWait;

  /// Called first thing in main.
  static void begin(List<String> args) {
    _sinceDart.start();
    final arg = args.where((a) => a.startsWith('--started=')).firstOrNull;
    final ms = arg == null ? null : int.tryParse(arg.substring('--started='.length));
    if (ms == null) return;
    final started = DateTime.fromMillisecondsSinceEpoch(ms);
    // Only a believable time (a clock set wrong in between would give nonsense).
    final ago = DateTime.now().difference(started);
    if (!ago.isNegative && ago < const Duration(minutes: 1)) _processStart = started;
  }

  static Duration _now() => _processStart == null ? _sinceDart.elapsed : DateTime.now().difference(_processStart!);

  static void shown() => onScreen ??= _now();
  static void ready() => loaded ??= _now();

  /// For the performance report; null before the app has shown.
  static String? describe() {
    final shown = onScreen;
    if (shown == null) return null;
    String s(Duration d) => '${(d.inMilliseconds / 1000).toStringAsFixed(1)} s';
    final from = _processStart == null ? 'from the app\'s code starting' : 'from opening it';
    return 'Last start ($from): on screen ${s(shown)}'
        '${loaded == null ? '' : ', everything loaded ${s(loaded!)}'}'
        '${updateCheck == null ? '' : ' (update check ${s(updateCheck!)}'
            '${updateWait == null ? '' : ', ${s(updateWait!)} of it waiting for the answer'})'}';
  }
}
