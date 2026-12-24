// Moving pictures (GIFs, moving avatars, banners and emoji) draw one frame of the app for each of theirs.
//
// Flutter decodes a picture's next frame as soon as it has shown one, and draws a frame of the app when that's done,
// only to find that the picture isn't due yet: it then waits, and draws another. Nothing changed in the first one,
// but the whole window was drawn again for it, for every frame of every moving picture. Here the decoded frame is
// handed over when it's due, so only the second is drawn.
//
// Due by the picture's own clock: Flutter counts a frame's time from the refresh that showed it, so each one that came a
// little late made all that follow late too, and a GIF ran at 60 to 96 percent of its speed. Here a frame shows at the
// refresh nearest to when it should (on a 60 Hz screen), and what it's late or early comes off the next.
import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

/// Put on the app's binding: everything Flutter shows as a picture gets its frames when they're due.
mixin PicturePaceBinding on PaintingBinding {
  /// A picture whose frames stay shorter than this gets the next one as soon as it's decoded, as from Flutter: it's
  /// due by the app's next frame anyway, and one asked for only when it is due would come later than that.
  Duration get shortestHeld => const Duration(milliseconds: 20);

  /// In a browser, the time to go by instead of the frames' own (null in the apps). While nothing else moves Chrome
  /// draws a frame at once, with the time of the refresh before. By that time pictures often came too early, so the app
  /// was drawn for nothing and the picture's frame a refresh late.
  Duration? get browserTime => _watch?.elapsed;
  static final _watch = kIsWeb ? (Stopwatch()..start()) : null;

  /// How long the screen shows one frame of the app. On a faster screen than 60 Hz as if it were that: frames of the app
  /// that begin a few milliseconds late would come after the refresh they're for there, and what a screen says isn't
  /// always what it does (a phone saves battery, some say 1 or 0). (Read each time: a window can move to another screen.)
  Duration get _refresh {
    var rate = 0.0;
    try {
      rate = platformDispatcher.views.first.display.refreshRate;
    } catch (_) {
      // No window yet, or its screen isn't known.
    }
    return Duration(microseconds: Duration.microsecondsPerSecond ~/ (rate >= 30 && rate < 60 ? rate : 60));
  }

  @override
  Future<ui.Codec> instantiateImageCodecWithSize(
    ui.ImmutableBuffer buffer, {
    ui.TargetImageSizeCallback? getTargetSize,
  }) async {
    final codec = await super.instantiateImageCodecWithSize(buffer, getTargetSize: getTargetSize);
    return codec.frameCount > 1 ? DueFrames(codec, this) : codec;
  }
}

/// A moving picture's frames, each decoded at once when asked for but handed over only just before the refresh that
/// should show it.
@visibleForTesting
class DueFrames implements ui.Codec {
  DueFrames(this._codec, this._app);
  final ui.Codec _codec;
  final PicturePaceBinding _app;

  // Only whoever asked last gets the next frame. Flutter asks again when a picture that was still starts to move
  // (it scrolled back into view) and forgets it asked before: a frame for each would be decoded for nothing.
  Completer<ui.FrameInfo>? _asked;
  bool _decoding = false;
  ui.FrameInfo? _next;
  Timer? _wait;
  Duration _lasts = Duration.zero; // how long the last frame handed over stays
  Duration? _due; // when it should have been shown, by the app's frame times
  bool _disposed = false;

  @override
  int get frameCount => _codec.frameCount;

  @override
  int get repetitionCount => _codec.repetitionCount;

  @override
  Future<ui.FrameInfo> getNextFrame() {
    final asked = _asked = Completer<ui.FrameInfo>();
    if (_decoding || _next != null) return asked.future; // on its way already
    // Flutter asks in the very frame that shows the one before. Asked at any other moment it's the first, or the
    // picture stood still for a while: as soon as it's decoded, then.
    final asksInFrame = SchedulerBinding.instance.schedulerPhase == SchedulerPhase.transientCallbacks;
    if (asksInFrame && _lasts >= _app.shortestHeld) {
      final shown = _app.browserTime ?? SchedulerBinding.instance.currentFrameTimeStamp;
      // Behind by a whole frame of the picture (a busy moment, or it stood still): it goes on from here.
      var from = _due ?? shown;
      if ((shown - from).abs() >= _lasts) from = shown;
      final due = _due = from + _lasts;
      final refresh = _app._refresh;
      final wait = due - shown - refresh ~/ 2, least = _lasts - refresh; // (sooner, Flutter wouldn't take it)
      _wait = Timer(wait > least ? wait : least, () {
        _wait = null;
        _handOver();
      });
    } else {
      _due = null;
    }
    _decoding = true;
    _codec.getNextFrame().then(_decoded, onError: _failed);
    return asked.future;
  }

  void _decoded(ui.FrameInfo frame) {
    _decoding = false;
    if (_disposed) {
      frame.image.dispose();
      return;
    }
    _next = frame;
    if (_wait == null) _handOver();
  }

  void _failed(Object error, StackTrace stack) {
    _decoding = false;
    _wait?.cancel();
    _wait = null;
    final asked = _asked;
    _asked = null;
    if (!_disposed) asked?.completeError(error, stack);
  }

  void _handOver() {
    final frame = _next, asked = _asked;
    if (frame == null || asked == null) return; // still being decoded
    _next = _asked = null;
    _lasts = frame.duration;
    asked.complete(
      _lasts < _app.shortestHeld ? frame : _EarlyFrame(frame, _app.browserTime == null ? _app._refresh : _lasts),
    );
  }

  @override
  void dispose() {
    _disposed = true;
    _wait?.cancel();
    _wait = null;
    _next?.image.dispose();
    _next = null;
    _codec.dispose();
  }
}

/// A frame that says it lasts [less] than it does: a refresh, and in a browser no time at all. Flutter shows the next one
/// only once this has passed since it showed this one, which may be a little late, and the next one's own refresh a
/// little early.
class _EarlyFrame implements ui.FrameInfo {
  _EarlyFrame(this._frame, Duration less) : duration = _frame.duration - less;
  final ui.FrameInfo _frame;
  @override
  final Duration duration;
  @override
  ui.Image get image => _frame.image;
}
