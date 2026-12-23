// An animation starts from its beginning, however long its first frame took to make.
//
// Every animation's clock is the screen's own. It starts at the frame that builds what is to move (a page, a sheet, a
// panel), and nothing new can be shown until that frame is made. When it took 45 ms, the next picture was already 45 ms
// into the animation, and these are fastest at their start: a page stood half in at once, and only its slow end was
// seen moving.
import 'dart:math' as math;

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

/// Put on the app's binding: while an animation is in its first frames, one that comes late moves the animations on
/// by one ordinary step instead of by all the time that went by. They end that much later.
///
/// Later in an animation a late frame moves it on by the time that passed, as always. And a phone that needs that long
/// for every frame isn't late: what counts is how far apart its frames usually are.
mixin SteadyStarts on SchedulerBinding {
  /// The most an animation can be held back in all.
  static const _most = Duration(milliseconds: 200);

  // What the animations' clock is behind the screen's, how much of it came lately, and when the last of it did.
  Duration _behind = Duration.zero, _held = Duration.zero, _heldAt = Duration.zero;

  // How many frames from now on still count as the first ones of the newest animation.
  int _first = 0;

  // The next to start only carries on with a movement ([GlidesOn]).
  static bool _carriesOn = false;

  /// Something slow goes on that waits with asking for its next frame until that is due (the names that slide, see
  /// window_active.dart). It moves by the animations' clock too, so that can't catch up in between.
  static bool goesOn = false;

  Duration? _last; // the frame before this one
  bool _atOnce = false; // it asked for this one straight away (one held back on purpose, for the caret, isn't late)
  bool _still = true; // nothing moved after it

  // Microseconds from frame to frame when it goes well: first what the screen says, then what is seen. An iPhone tells
  // Flutter only once how fast its screen is, and Low Power Mode halves that; a slow phone never gets there.
  double _said = 0, _usual = 0;

  @override
  int scheduleFrameCallback(FrameCallback callback, {bool rescheduling = false, bool scheduleNewFrame = true}) {
    // A Ticker that starts, which is what every animation runs on: it has asked for its frame by itself already. (A
    // GIF asks here for each of its pictures, and for the frame with it: that's no start.)
    if (!rescheduling && !scheduleNewFrame) {
      // Its clock starts with the next frame, or with this one while that is being built. The one after that is late
      // when building took long, the next when laying it out and painting it for the first time did, and the third
      // when drawing did, as the two before are still on their way to the screen then.
      final building =
          schedulerPhase.index > SchedulerPhase.idle.index &&
          schedulerPhase.index < SchedulerPhase.postFrameCallbacks.index;
      if (!_carriesOn) _first = math.max(_first, building ? 3 : 4);
      _carriesOn = false;
    }
    return super.scheduleFrameCallback(callback, rescheduling: rescheduling, scheduleNewFrame: scheduleNewFrame);
  }

  @override
  void handleBeginFrame(Duration? rawTimeStamp) {
    var at = rawTimeStamp;
    if (at != null) {
      final last = _last;
      _last = at;
      if (_still) {
        _behind = Duration.zero; // nothing moves, so nobody sees the clock catch up
      } else if (_atOnce && last != null) {
        _behind += _lost(at, (at - last).inMicroseconds);
      }
      at -= _behind;
    }
    if (_first > 0) _first--;
    _carriesOn = false;
    super.handleBeginFrame(at);
  }

  /// How much of the [gap] microseconds before the frame at [at] is left out of the animations' time.
  Duration _lost(Duration at, int gap) {
    final says = 1000000 / _refreshRate;
    if (says != _said) _said = _usual = says;
    // With animations turned off on the phone they are only a frame or two long, and are over at once.
    if (_first > 0 && gap >= 1.6 * _usual && !platformDispatcher.accessibilityFeatures.disableAnimations) {
      if (at - _heldAt > const Duration(seconds: 1)) _held = Duration.zero;
      final lost = math.min((gap - _usual).round(), (_most - _held).inMicroseconds);
      if (lost > 0) {
        _heldAt = at;
        _held += Duration(microseconds: lost);
        return Duration(microseconds: lost);
      }
    }
    _usual += (gap.clamp(4000, 50000) - _usual) * .2;
    return Duration.zero;
  }

  double get _refreshRate {
    try {
      final rate = platformDispatcher.views.first.display.refreshRate;
      return rate < 20 ? 60 : rate;
    } catch (_) {
      return 60;
    }
  }

  @override
  void handleDrawFrame() {
    super.handleDrawFrame();
    _atOnce = hasScheduledFrame;
    _still = transientCallbackCount == 0 && !goesOn;
  }
}

/// Put on what lists scroll by. One that glides starts its glide again at nearly every row that comes into view, as each
/// changes how long the list is, and it's making those rows that takes long. And one let go of was following the finger
/// already. Neither is a beginning: held back at each row, a list went slower than it was thrown.
class GlidesOn extends ScrollPhysics {
  const GlidesOn({super.parent});

  @override
  GlidesOn applyTo(ScrollPhysics? ancestor) => GlidesOn(parent: buildParent(ancestor));

  @override
  Simulation? createBallisticSimulation(ScrollMetrics position, double velocity) {
    final glide = super.createBallisticSimulation(position, velocity);
    if (glide != null && position is ScrollPosition && position.isScrollingNotifier.value) {
      SteadyStarts._carriesOn = true;
    }
    return glide;
  }
}
