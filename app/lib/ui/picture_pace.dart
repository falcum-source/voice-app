// Moving pictures (GIFs, moving avatars, banners and emoji) draw one frame of the app for each of theirs.
//
// Flutter decodes a picture's next frame as soon as it has shown one, and draws a frame of the app when that's done,
// only to find that the picture isn't due yet: it then waits, and draws another. Nothing changed in the first one,
// but the whole window was drawn again for it, for every frame of every moving picture. Here the decoded frame is
// handed over when it's due, so only the second is drawn.
import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

/// Put on the app's binding: everything Flutter shows as a picture gets its frames when they're due.
mixin PicturePaceBinding on PaintingBinding {
  /// A picture whose frames stay shorter than this gets the next one as soon as it's decoded, as from Flutter: it's
  /// due by the app's next frame anyway, and one asked for only when it is due would come later than that.
  Duration get shortestHeld => const Duration(milliseconds: 20);

  @override
  Future<ui.Codec> instantiateImageCodecWithSize(
    ui.ImmutableBuffer buffer, {
    ui.TargetImageSizeCallback? getTargetSize,
  }) async {
    final codec = await super.instantiateImageCodecWithSize(buffer, getTargetSize: getTargetSize);
    return codec.frameCount > 1 ? DueFrames(codec, this) : codec;
  }
}

/// A moving picture's frames, each decoded at once when asked for but handed over only once the one shown now has had
/// its time. Flutter still checks the time itself, so a frame that comes a little early waits there as it always did.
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
    final shown = SchedulerBinding.instance.schedulerPhase == SchedulerPhase.transientCallbacks;
    if (shown && _lasts >= _app.shortestHeld) {
      _wait = Timer(_lasts, () {
        _wait = null;
        _handOver();
      });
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
    asked.complete(frame);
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
