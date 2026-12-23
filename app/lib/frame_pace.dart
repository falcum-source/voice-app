// How smoothly things move, for the performance report. A frame can be quick to build and quick to draw and still come
// late: the app's thread was busy with something else, or the two together took longer than the screen gave. What the
// eye sees is the time between two pictures, so that is what's counted here: while something moves (each frame asks
// for the next one at once), a picture that comes later than usual is one that stood still.
//
// What's usual is taken from the frames themselves. The phone says how fast its screen is only once, and Low Power
// Mode on an iPhone halves that without telling.
import 'dart:math';
import 'dart:ui' show FramePhase, FrameTiming;

/// Where one frame's time went, in ms: before the app could start on it (its thread was busy with something else, or
/// the frames before it were still being drawn), the app's own work, and the drawing.
typedef FrameWork = ({double wait, double app, double drawing});

/// A picture that stood still while something moved.
class StillPicture {
  const StillPicture({
    required this.at,
    required this.ms,
    required this.missed,
    required this.frame,
    required this.before,
    this.what,
  });
  final DateTime at;

  /// How long it stood there, and how many refreshes of the screen brought nothing new.
  final double ms;
  final int missed;

  /// The late frame's work and that of the one before it. Either can be what took so long: the next frame waits for
  /// the one before, and sometimes only the one after that comes late.
  final FrameWork frame, before;

  /// What was opening or closing then, or else where in the app it was.
  final String? what;
}

/// How smoothly things moved between two readings.
class Smoothness {
  const Smoothness({
    required this.hz,
    required this.movedMs,
    required this.missed,
    required this.stoodMs,
    required this.longestMs,
  });

  /// Pictures a second when it went well.
  final double hz;

  /// How long something moved, how many refreshes brought nothing new in that time, how long pictures stood still
  /// longer than usual in all, and the longest time between two pictures.
  final double movedMs, stoodMs, longestMs;
  final int missed;

  /// The time stood still for each second that something moved.
  double get stoodPerSecond => movedMs == 0 ? 0 : stoodMs / movedMs * 1000;
}

/// Counts [Smoothness] from what Flutter says about each frame ([add]) and what is noted after it ([note]).
class FramePace {
  /// Up to this many of the longest are kept.
  static const kept = 10;

  // Frames noted and not timed yet: Flutter tells their times up to a second later.
  static const _most = 600;
  final _noted = <int, ({int? after, DateTime at, Object? what})>{};
  int? _last; // the last frame noted, when it asked for the next one at once

  FrameTiming? _timed; // the last one Flutter told of
  final _gaps = <({double ms, DateTime at, Object? what, FrameWork frame, FrameWork before})>[];
  double? _usual;
  double _longestWait = 0;

  /// The pictures that stood still the longest since [reset], the longest first.
  final longest = <StillPicture>[];

  void reset() {
    _noted.clear();
    _last = _timed = _usual = null;
    _gaps.clear();
    _longestWait = 0;
    longest.clear();
  }

  /// Said at the end of each frame: its number, whether another one was asked for already, and what is opening or
  /// closing (only turned into words when it's needed).
  void note(int frame, {required bool goesOn, required DateTime at, Object? what}) {
    if (_noted.length >= _most) _noted.remove(_noted.keys.first);
    _noted[frame] = (after: _last, at: at, what: what);
    _last = goesOn ? frame : null;
  }

  static FrameWork _work(FrameTiming t) => (
    wait: t.vsyncOverhead.inMicroseconds / 1000,
    app: t.buildDuration.inMicroseconds / 1000,
    drawing: t.rasterDuration.inMicroseconds / 1000,
  );

  void add(FrameTiming timing) {
    final before = _timed;
    _timed = timing;
    final work = _work(timing);
    _longestWait = max(_longestWait, work.wait);
    final noted = _noted.remove(timing.frameNumber);
    if (noted == null || before == null || noted.after != before.frameNumber) return;
    int start(FrameTiming t) => t.timestampInMicroseconds(FramePhase.vsyncStart);
    final gap = start(timing) - start(before);
    if (gap <= 0) return;
    _gaps.add((ms: gap / 1000, at: noted.at, what: noted.what, frame: work, before: _work(before)));
  }

  /// The longest a frame had to wait before the app could start on it, since the last [take].
  double get longestWait => _longestWait;

  /// What was counted since the last time; null when nothing moved. The screen refreshes [says] times a second as far
  /// as the phone or computer says, used until enough moved to see it; [place] is where in the app you are.
  Smoothness? take({required double says, String? place}) {
    _longestWait = 0;
    if (_gaps.isEmpty) return null;
    if (_gaps.length >= 10) {
      // The usual time between two pictures: with one in five that quick, the screen can do it.
      final sorted = [for (final gap in _gaps) gap.ms]..sort();
      _usual = sorted[sorted.length ~/ 5];
    }
    final usual = _usual ?? 1000 / says;
    var missed = 0;
    var moved = 0.0, stood = 0.0, most = 0.0;
    for (final gap in _gaps) {
      moved += gap.ms;
      most = max(most, gap.ms);
      if (gap.ms <= 1.5 * usual) continue;
      final refreshes = (gap.ms / usual).round() - 1;
      missed += refreshes;
      stood += gap.ms - usual;
      if (longest.length == kept && longest.last.ms >= gap.ms) continue;
      if (longest.length == kept) longest.removeLast();
      longest
        ..add(StillPicture(
          at: gap.at,
          ms: gap.ms,
          missed: refreshes,
          frame: gap.frame,
          before: gap.before,
          what: gap.what?.toString() ?? (place == null || place.isEmpty ? null : 'on $place'),
        ))
        ..sort((a, b) => b.ms.compareTo(a.ms));
    }
    _gaps.clear();
    return Smoothness(hz: 1000 / usual, movedMs: moved, missed: missed, stoodMs: stood, longestMs: most);
  }
}
