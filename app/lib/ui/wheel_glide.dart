// A smooth mouse wheel, for the Windows app and the website.
//
// Flutter moves a list a whole notch (about 60 pixels, 100 in a browser) in one frame, which looks jumpy. Here a notch
// glides instead: each frame passes on part of what's left (quickly at first, then easing out, about a fifth of a second
// in all), and notches that come while it glides add to it, so spinning the wheel fast goes further. Touchpads already
// glide (they come as pan/zoom, or in many small steps in a browser). With Ctrl held the wheel zooms, so it's left as it
// is, and so it is with animations turned off on the computer.
//
// Spinning the wheel fast comes as flicks: a few notches at once, then a pause while the finger goes back up. With
// a short glide the list stopped in each pause and shot off again at the next flick (stop-start stutter). So while
// notches keep coming the glide grows longer, up to [_easeFast], carrying the list on through the pauses at
// an even speed; a single notch still glides quickly, and stopping the wheel stops the list soon after.
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

const _ease = 0.055; // seconds: how quickly a notch is used up (the time to go ~63% of the way)
const _easeFast = 0.16; // the longest, while spinning fast
const _easeStep = 0.025; // added for each notch that comes soon after the one before
const _streak = Duration(milliseconds: 280); // notches this close together are one spin

/// Put on the app's binding.
mixin WheelGlide on GestureBinding, SchedulerBinding {
  /// Tells how far apart the notches are.
  Stopwatch get wheelTime;

  final _wheels = <int, _Wheel>{};
  bool _gliding = false;
  Duration? _last;

  /// Drops what's left of any glide, so it can't move a list on after this.
  void stopGliding() {
    for (final wheel in _wheels.values) {
      wheel.left = Offset.zero;
    }
  }

  /// Whether [event] is a notch of a wheel that should glide; anything else is passed on as it is.
  @protected
  bool glides(PointerScrollEvent event) =>
      event.kind == PointerDeviceKind.mouse &&
      !HardwareKeyboard.instance.isControlPressed &&
      !platformDispatcher.accessibilityFeatures.disableAnimations;

  /// A step of a glide is about to be passed on.
  @protected
  void willGlide() {}

  @override
  void handlePointerEvent(PointerEvent event) {
    if (event is PointerScrollEvent && glides(event)) {
      _turned(event);
    } else {
      super.handlePointerEvent(event);
    }
  }

  void _turned(PointerScrollEvent event) {
    final wheel = _wheels.putIfAbsent(event.device, _Wheel.new);
    final left = wheel.left;
    // The other way, or over somewhere else: start again from this notch.
    final turned = left.dx * event.scrollDelta.dx < 0 || left.dy * event.scrollDelta.dy < 0;
    final moved = wheel.event != null && (wheel.event!.position - event.position).distance > 40;
    final now = wheelTime.elapsed;
    final before = wheel.event?.scrollDelta ?? Offset.zero; // the last notch, even once its glide is over
    final back = before.dx * event.scrollDelta.dx < 0 || before.dy * event.scrollDelta.dy < 0;
    final spinning = !turned && !back && !moved && wheel.last != null && now - wheel.last! < _streak;
    wheel.ease = spinning ? math.min(_easeFast, wheel.ease + _easeStep) : _ease;
    wheel.last = now;
    wheel.left = turned || moved ? event.scrollDelta : left + event.scrollDelta;
    wheel.event = event;
    if (!_gliding) {
      _gliding = true;
      _last = null;
      scheduleFrameCallback(_glide);
    }
  }

  void _glide(Duration now) {
    // The first frame after a notch moves by one 144th of a second's share, so it starts at once.
    final dt = _last == null ? 1 / 144 : (now - _last!).inMicroseconds / 1e6;
    _last = now;
    var gliding = false;
    for (final wheel in _wheels.values.toList()) {
      if (wheel.left == Offset.zero) continue;
      final share = 1 - math.exp(-dt.clamp(0, 0.1) / wheel.ease);
      var step = wheel.left * share;
      if ((wheel.left - step).distance < 0.5) step = wheel.left; // the last bit
      wheel.left -= step;
      final from = wheel.event!;
      if (wheel.left != Offset.zero) gliding = true;
      if (step == Offset.zero) continue;
      willGlide();
      super.handlePointerEvent(
        PointerScrollEvent(
          viewId: from.viewId,
          timeStamp: from.timeStamp,
          kind: from.kind,
          device: from.device,
          position: from.position,
          scrollDelta: step,
          embedderId: from.embedderId,
        ),
      );
    }
    if (!gliding) {
      _gliding = false;
    } else {
      scheduleFrameCallback(_glide);
    }
  }
}

/// A mouse wheel's notches still to glide through: what's left to scroll, the last notch (where it was, and when),
/// and how long the glide is now (longer while the wheel spins fast).
class _Wheel {
  Offset left = Offset.zero;
  PointerScrollEvent? event;
  Duration? last;
  double ease = _ease;
}
