// Whether the app is the window you're using. Things that move on their own (sliding role names, GIFs in chats)
// stop while it isn't: each moving frame redraws the whole window, which costs CPU while you're in a game.
import 'dart:async';

import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../desktop.dart';
import '../device_heat.dart';
import 'cursors.dart';
import 'picture_pace.dart';
import 'steady_starts.dart';
import 'theme.dart' show Appearance;
import 'wheel_glide.dart';

/// True while the app is in front with the keyboard (on a phone: open); false behind another window or minimized.
final windowActive = ValueNotifier<bool>(true);

/// True while the app can be seen, even behind another window that has the keyboard; false minimized, hidden or (the
/// Windows app) fully covered by other windows (on a phone: in the background).
final windowShown = ValueNotifier<bool>(true);

/// Android: only a watched stream shows, in the system's small window (picture in picture). It covers all of the app,
/// which Android still calls on screen, so nobody sees what moves in it or what arrives in a chat. (On the iPhone the
/// app is in the background then.)
final inSystemPlayer = ValueNotifier<bool>(false);

AppLifecycleListener? _listener;
AppLifecycleState? _state;

bool get _mobile => defaultTargetPlatform == TargetPlatform.iOS || defaultTargetPlatform == TargetPlatform.android;
bool get _phone => !kIsWeb && _mobile;

// A transparent route (a held message, profile sheet, etc.) leaves the
// underlying route's TickerMode on. Pause just its moving pictures and
// decorative clocks, without rebuilding the chat or muting its controls.
bool _coveredOnAndroid(BuildContext context) =>
    defaultTargetPlatform == TargetPlatform.android && ModalRoute.isCurrentOf(context) == false;

// On the iPhone only the clocks: the chat's GIFs go on moving behind a sheet there.
bool _coveredOnPhone(BuildContext context) => _mobile && ModalRoute.isCurrentOf(context) == false;

// Set by a touch on a phone while the app said it wasn't in front (see [_touched]), until the next real change.
bool _touchedInFront = false;

void _lifecycle(AppLifecycleState state) {
  _state = state;
  if (state == AppLifecycleState.resumed) DeviceHeat.call.noteActivity();
  _touchedInFront = false;
  // The small window was closed, or the phone locked: with it there again, Android says so first.
  if (state == AppLifecycleState.paused) inSystemPlayer.value = false;
  _syncActive();
  _syncShown();
}

// On a phone "inactive" still means on screen (Control Center or the notifications pulled over it, a call banner, a
// system sheet), and iPhones were sometimes left there after one went away: every GIF, the snow and the moving
// profile cards stayed frozen until the app was closed and opened again. Only the background stops them there.
void _syncActive() {
  final state = _state;
  windowActive.value =
      (_touchedInFront ||
          state == null ||
          state == AppLifecycleState.resumed ||
          (_phone && state == AppLifecycleState.inactive)) &&
      !inSystemPlayer.value;
}

void _syncShown() {
  final state = _state;
  windowShown.value =
      (_touchedInFront || state == null || state == AppLifecycleState.resumed || state == AppLifecycleState.inactive) &&
      !Desktop.covered.value &&
      !inSystemPlayer.value;
}

void _syncPlayer() {
  _syncActive();
  _syncShown();
}

// A finger on a phone's screen means the app is in front, whatever the last lifecycle change said: if iOS never sent
// the one back to "resumed", the first touch gets everything moving again.
void _touched(PointerEvent event) {
  if (event is! PointerDownEvent) return;
  DeviceHeat.call.noteActivity();
  if (!_phone || (windowActive.value && windowShown.value)) return;
  final now = WidgetsBinding.instance.lifecycleState;
  if (now != null && now != _state) _state = now;
  _touchedInFront = true;
  inSystemPlayer.value = false; // the small window's touches never come here
  _syncActive();
  _syncShown();
}

/// Keeps [windowActive] and [windowShown] up to date. Called once when the app starts.
void watchWindowActive() {
  if (_listener == null) {
    Desktop.watchCovered();
    Desktop.covered.addListener(_syncShown);
    inSystemPlayer.addListener(_syncPlayer);
  }
  if (_listener == null && _mobile) GestureBinding.instance.pointerRouter.addGlobalRoute(_touched);
  _listener ??= AppLifecycleListener(onStateChange: _lifecycle);
  final now = WidgetsBinding.instance.lifecycleState;
  if (now != null) _lifecycle(now);
}

/// True while a chat's messages are scrolling, and for a moment after ([noteChatScrolled]).
final chatScrolling = ValueNotifier<bool>(false);
Timer? _chatScrollQuiet;

/// A chat's message list moved: pictures that move ([WhileActive] with `stillWhileScrolling`) hold still until it
/// has stopped for a moment. Each GIF frame is decoded on the processor, and on top of drawing the scrolling list
/// (a DM full of GIFs) that took a core or more.
void noteChatScrolled() {
  if (!chatScrolling.value) chatScrolling.value = true;
  _chatScrollQuiet?.cancel();
  _chatScrollQuiet = Timer(const Duration(milliseconds: 250), () => chatScrolling.value = false);
}

/// Animations and GIFs inside [child] only move while the app is the window you're using (or, with "Keep profile
/// pictures moving" on and "Only move while you're in the app" off, while it can be seen at all); with
/// [stillWhileScrolling] also pause during chat scrolling. On Windows,
/// offscreen cached rows pause even when visible rows keep moving. Flutter
/// delivers the first image frame even with TickerMode disabled.
class WhileActive extends StatefulWidget {
  const WhileActive({super.key, required this.child, this.stillWhileScrolling = false, this.decorative = false});
  final Widget child;
  final bool stillWhileScrolling;
  /// Avatars, role pictures and banners can hold a frame while a call is
  /// warming up the device. Leave chat attachments and previews playable.
  final bool decorative;

  @override
  State<WhileActive> createState() => _WhileActiveState();
}

class _WhileActiveState extends State<WhileActive> {
  ScrollPosition? _position;
  bool _visible = true;
  bool _queued = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _watchViewport();
  }

  @override
  void didUpdateWidget(WhileActive old) {
    super.didUpdateWidget(old);
    if (Desktop.available || widget.stillWhileScrolling || old.stillWhileScrolling) _watchViewport();
  }

  void _watchViewport() {
    final position = widget.stillWhileScrolling || Desktop.available ? Scrollable.maybeOf(context)?.position : null;
    if (position != null) MediaQuery.maybeSizeOf(context); // recheck on a window resize
    if (_position != position) {
      _position?.removeListener(_checkSoon);
      chatScrolling.removeListener(_checkSoon);
      _position = position;
      _visible = true;
      if (position != null) {
        position.addListener(_checkSoon);
        chatScrolling.addListener(_checkSoon);
      }
    }
    _checkSoon();
  }

  // Check geometry once after layout, never on every frame of a chat fling.
  void _checkSoon() {
    if (_position == null || _queued || chatScrolling.value) return;
    _queued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _queued = false;
      if (!mounted || _position == null || chatScrolling.value) return;
      final view = Scrollable.maybeOf(context)?.context.findRenderObject();
      final box = context.findRenderObject();
      if (view is! RenderBox || box is! RenderBox || !view.attached || !box.attached ||
          !view.hasSize || !box.hasSize) {
        return;
      }
      final rect = MatrixUtils.transformRect(box.getTransformTo(view), Offset.zero & box.size);
      final visible = rect.overlaps(Offset.zero & view.size);
      if (visible != _visible) setState(() => _visible = visible);
    });
  }

  @override
  void dispose() {
    _position?.removeListener(_checkSoon);
    if (_position != null) chatScrolling.removeListener(_checkSoon);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([
      windowActive,
      windowShown,
      Appearance.picturesMoveBehind,
      if (widget.stillWhileScrolling) chatScrolling,
      if (widget.decorative && _mobile) DeviceHeat.call.activity,
    ]),
    builder: (context, child) => TickerMode(
      enabled:
          _visible && windowShown.value &&
          (windowActive.value || Appearance.picturesMoveBehind.value) &&
          !(widget.decorative && DeviceHeat.call.pausePictures) &&
          (!widget.stillWhileScrolling || !chatScrolling.value) &&
          !_coveredOnAndroid(context),
      child: child!,
    ),
    child: widget.child,
  );
}

/// [clock] while the widget at [context] can be seen, else one that never ticks: a page covered by another one
/// (Flutter turns [TickerMode] off under it) stops being drawn again for [SlowClock]s, which are plain timers that
/// [TickerMode] alone doesn't stop. A server chat with sliding role names under an opened profile or settings page was
/// redrawn 30 times a second for nothing. Depends on [TickerMode], so it's swapped back the moment the page shows.
Listenable whileShown(BuildContext context, SlowClock clock) {
  if (!TickerMode.valuesOf(context).enabled || MediaQuery.disableAnimationsOf(context)) return const _Still();
  if (clock.effect && _coveredOnPhone(context)) return const _Still();
  return clock;
}

class _Still implements Listenable {
  const _Still();
  @override
  void addListener(VoidCallback listener) {}
  @override
  void removeListener(VoidCallback listener) {}
}

/// Reduce decorative redraws after sustained rendering pressure. A single slow
/// navigation or shader compile should never switch the whole app to low rate.
class EffectBudget {
  static final shared = EffectBudget();
  final reduced = ValueNotifier(false);
  int _frames = 0, _slow = 0, _users = 0;

  void watch(VoidCallback sync) {
    reduced.addListener(sync);
    if (_users++ == 0) SchedulerBinding.instance.addTimingsCallback(_measure);
  }

  void unwatch(VoidCallback sync) {
    reduced.removeListener(sync);
    if (--_users == 0) {
      SchedulerBinding.instance.removeTimingsCallback(_measure);
      _frames = _slow = 0;
      reduced.value = false;
    }
  }

  void _measure(List<FrameTiming> timings) {
    for (final t in timings) {
      record(math.max(t.buildDuration.inMicroseconds, t.rasterDuration.inMicroseconds));
    }
  }

  void record(int costUs) {
    // Leave a quarter of a 60 Hz frame for input and transitions on Android.
    // Wait for repeated expensive frames before lowering the effect rate.
    if (costUs > (defaultTargetPlatform == TargetPlatform.android ? 12500 : 16667)) _slow++;
    if (++_frames < (reduced.value ? 96 : 24)) return;
    if (!reduced.value && _slow >= 6) {
      reduced.value = true;
    } else if (reduced.value && _slow <= 2) {
      reduced.value = false;
    }
    _frames = _slow = 0;
  }
}

/// A shared clock for slow, endless animations (sliding role names), from 0 to 1 every [period]. It ticks about a set
/// number of times a second rather than on every screen refresh (144 a second on gaming monitors), only while
/// something shows it and the app is the window you're using, so all of them move together for little CPU. All clocks
/// tick by one [_Beat].
///
/// An [effect] (sliding role names, moving profile cards) only stops behind other windows while "Only move while
/// you're in the app" is on (Settings → Appearance → Effects); turned off, it keeps moving until the app is hidden or
/// fully covered.
class SlowClock extends ChangeNotifier {
  SlowClock(this.period, {this.fps = 30, this.effect = false, this.displaySync = false});
  final Duration period;
  final int fps;
  final bool effect;

  /// As smooth as the screen: a tick at each of its refreshes, in the Android app on a fast screen at every second or
  /// third (90 → 45, 120 → 60, 144 → 48).
  final bool displaySync;
  Ticker? _ticker;
  // By the frames' own time, not when they were drawn: all painters see the same phase, and each step is as long as the
  // frame before it was on screen.
  Duration _elapsed = Duration.zero;
  int? _rate; // ticks a second by the beat, while it does
  int _least = 1; // and never closer together than this many refreshes
  Duration? _seen; // the beat's last frame
  int _users = 0;

  double get value {
    final t = (_elapsed.inMicroseconds % period.inMicroseconds) / period.inMicroseconds;
    // Keep a continuous velocity at the loop seam, with a gentle acceleration
    // through the middle of a rotating frame or sliding gradient.
    return effect ? t - .05 * math.sin(2 * math.pi * t) : t;
  }

  @override
  void addListener(VoidCallback listener) {
    super.addListener(listener);
    if (_users++ == 0) {
      windowActive.addListener(_sync);
      if (effect || displaySync) DeviceHeat.call.activity.addListener(_sync);
      if (effect) {
        EffectBudget.shared.watch(_sync);
        DeviceHeat.state.addListener(_sync);
        chatScrolling.addListener(_sync);
        _lifecycle ??= AppLifecycleListener(onStateChange: (_) => _sync());
        Appearance.instance.addListener(_sync);
        Desktop.covered.addListener(_sync);
      }
      _sync();
    }
  }

  @override
  void removeListener(VoidCallback listener) {
    super.removeListener(listener);
    if (--_users == 0) {
      windowActive.removeListener(_sync);
      if (effect || displaySync) DeviceHeat.call.activity.removeListener(_sync);
      if (effect) {
        EffectBudget.shared.unwatch(_sync);
        DeviceHeat.state.removeListener(_sync);
        chatScrolling.removeListener(_sync);
        _lifecycle?.dispose();
        _lifecycle = null;
        Appearance.instance.removeListener(_sync);
        Desktop.covered.removeListener(_sync);
      }
      _sync();
    }
  }

  AppLifecycleListener? _lifecycle;

  /// On screen, even if another window has focus (an effect with "Only move while you're in the app" off), but not
  /// with other windows over all of it.
  static bool get _shown {
    final state = WidgetsBinding.instance.lifecycleState;
    return (state == null || state == AppLifecycleState.resumed || state == AppLifecycleState.inactive) &&
        !Desktop.covered.value &&
        !inSystemPlayer.value;
  }

  void _sync() {
    final moving = windowActive.value || (effect && !Appearance.instance.effectsOnlyInFront && _shown);
    // Include the display-synchronised avatar decorations, but leave
    // functional clocks (typing, progress) alone. A full-rate Ticker still
    // wakes Flutter on every refresh even when the painter skips frames.
    final inCall = (effect || displaySync) && DeviceHeat.call.active;
    final run = _users > 0 && moving &&
        !(effect && (DeviceHeat.pauseEffects || (_mobile && chatScrolling.value))) &&
        !(inCall && (DeviceHeat.call.idle || DeviceHeat.call.value >= 2));
    final warm = effect && DeviceHeat.state.value >= 1, slow = effect && EffectBudget.shared.reduced.value;
    final reduced = warm || slow;
    final full = displaySync && !reduced && !inCall;
    final android = defaultTargetPlatform == TargetPlatform.android && !kIsWeb;
    if (!run || !full || android) {
      _ticker?.dispose();
      _ticker = null;
    } else if (_ticker == null) {
      final start = _elapsed;
      _ticker = Ticker((elapsed) {
        _elapsed = start + elapsed;
        notifyListeners();
      })..start();
    }
    final rate = !run || _ticker != null
        ? null
        : inCall
        ? math.min(fps, DeviceHeat.call.warm ? 10 : 15)
        : warm && DeviceHeat.hot
        ? math.min(fps, 10)
        : slow
        ? math.min(fps, _mobile ? 30 : 20)
        : displaySync
        ? 60
        : fps;
    // A warm phone moves a card at every second refresh: 60 a second on a screen of 120, 30 on one of 60. Fewer save
    // more, but are seen as jumps: at 20 a second a light that goes around a card takes some 20 points at a time.
    final least = warm ? 2 : 1;
    if (rate == _rate && least == _least) return;
    _rate = rate;
    _least = least;
    if (rate == null) {
      _seen = null;
      _Beat.shared.drop(this);
    } else {
      _Beat.shared.take(this);
    }
  }

  /// For tests: the refreshes are counted as in a browser, by [watch], or with null as in the apps.
  @visibleForTesting
  static void byClock(Stopwatch? watch) => _Beat.shared
    .._watch = watch
    .._ahead = null;

  /// How many refreshes of a screen that has [hz] a second there are from one tick to the next.
  int _every(double hz) => math.max(_least, (hz / _rate! - .05).ceil());

  void _frame(Duration now, {required bool due}) {
    _elapsed += now - (_seen ?? now);
    _seen = now;
    if (due) notifyListeners();
  }
}

/// What the [SlowClock]s tick by: the screen's refreshes, counted by the frames' own time. Each ticks at every so many of
/// them, so its steps are even, and those with the same rate tick in the same frames: names, typing dots and a spinner on
/// screen together draw 30 frames a second, where each with a timer of its own they drew 60.
///
/// (A Dart timer of 60 a second goes off every 16 ms, as it only counts whole ones, where two refreshes at 120 Hz take
/// 16.7. So it crept ahead of the screen, and five times a second a step of two refreshes was shown for one.)
class _Beat {
  static final shared = _Beat();

  // In a browser: the time by its own clock (null in the apps), by how much that's ahead of the frames' own time, and
  // when the next frame was asked for.
  Stopwatch? _watch = kIsWeb ? (Stopwatch()..start()) : null;
  Duration? _ahead;
  Duration _askedAt = Duration.zero;

  final _clocks = <SlowClock>{};
  int _at = 0; // how many refreshes so far
  Duration? _counted; // the frame up to which they are counted
  int? _asked; // the frame it asked for
  Timer? _wait;

  void take(SlowClock clock) {
    _clocks.add(clock);
    SteadyStarts.goesOn = true;
    _ask(); // begins with it, or finds out when it's due now
  }

  void drop(SlowClock clock) {
    _clocks.remove(clock);
    if (_clocks.isNotEmpty) return;
    SteadyStarts.goesOn = false;
    _wait?.cancel();
    if (_asked case final asked?) SchedulerBinding.instance.cancelFrameCallbackWithId(asked);
    _asked = _counted = null;
  }

  double get _hz {
    try {
      final rate = SchedulerBinding.instance.platformDispatcher.views.first.display.refreshRate;
      return rate < 20 ? 60 : rate; // some phones say 0 or 1
    } catch (_) {
      return 60; // no window, or its screen was just unplugged
    }
  }

  void _ask() {
    _wait?.cancel();
    if (_asked != null) return;
    if (_watch case final watch?) _askedAt = watch.elapsed;
    _asked = SchedulerBinding.instance.scheduleFrameCallback(_frame);
  }

  void _frame(Duration now) {
    _asked = null;
    final hz = _hz, before = _at;
    final watch = _watch;
    if (watch != null) {
      now = _inBrowser(watch.elapsed, hz);
    } else {
      // More frames than that may come: a phone may draw some in between.
      final passed = ((now - (_counted ?? now)).inMicroseconds * hz / Duration.microsecondsPerSecond + .4).floor();
      _at += passed;
      if (passed > 0 || _counted == null) _counted = now;
    }
    for (final clock in _clocks.toList()) {
      if (clock._rate == null) continue; // dropped by one before it
      final every = clock._every(hz);
      clock._frame(now, due: _at ~/ every > before ~/ every);
    }
    if (_clocks.isEmpty) return;
    final left = _clocks.map((clock) => clock._every(hz)).map((every) => every - _at % every).reduce(math.min);
    if (left == 1 && watch == null) return _ask();
    // Asked for in time for that refresh and not for the one before, also by a timer that's a little early or late.
    final refresh = Duration.microsecondsPerSecond / hz;
    final wait = watch == null
        ? (left - 1) * refresh + math.max(1050, refresh / 4)
        : left * refresh - (watch.elapsed - _counted!).inMicroseconds;
    _wait?.cancel();
    _wait = Timer(Duration(microseconds: math.max(0, wait.round())), _ask);
  }

  /// Counts the refreshes for a frame in a browser that was drawn [now], and says what time it is for.
  ///
  /// While nothing else moves Chrome doesn't wait for the screen: it answers at once, with the time of the refresh
  /// before. A frame asked for ahead of its refresh was then one too early by its own time, so it was drawn for nothing
  /// and another had to be asked for. So the refreshes are counted by the clock here, and a frame is asked for when it's
  /// due. When its refresh comes after that (something else moves too, or the browser does wait) the count moves, a little
  /// each time, to a quarter ahead of it: asked for near a refresh, it would come now at the one and then at the other.
  Duration _inBrowser(Duration now, double hz) {
    final stamp = SchedulerBinding.instance.currentSystemFrameTimeStamp, ahead = now - stamp;
    // (The two clocks began at different moments. The least one is ahead is in a frame drawn right at its refresh.)
    final least = _ahead = _ahead == null || ahead < _ahead! ? ahead : _ahead!;
    final waited = stamp + least > _askedAt + const Duration(milliseconds: 2);
    if (waited) now = stamp + least;
    final refresh = Duration.microsecondsPerSecond / hz, counted = _counted;
    final passed = counted == null ? 0 : ((now - counted).inMicroseconds / refresh + .1).floor();
    _at += passed;
    var at = counted == null ? now.inMicroseconds.toDouble() : counted.inMicroseconds + passed * refresh;
    if (waited) at += (now.inMicroseconds - refresh / 4 - at).clamp(-1000, 1000);
    _counted = Duration(microseconds: at.round());
    return now;
  }
}

/// For the performance report (performance.dart), Windows app: what asks for the frames the app draws, so a report
/// shows why the app keeps drawing while nothing seems to move. While a report records, [PacedBinding] looks at
/// where a frame was asked from (a sample: at most [_perSecond] a second, so it costs next to nothing) and counts
/// it under a short name: the app's own code that asked ("setState from MembersView._onSpeaking"), or the
/// animation that keeps running and what started it.
class FrameAsks {
  FrameAsks._();

  /// Set by the performance report while it records.
  static bool on = false;
  static const _perSecond = 20;
  static final _clock = Stopwatch()..start();
  static int _next = 0;
  static var _counts = <String, int>{};
  // The animations running, by their frame callback, and what started each.
  static final _started = <Object, String>{};

  /// What asked since the last call, by name, and how often (of the samples taken).
  static Map<String, int> take() {
    final taken = _counts;
    _counts = <String, int>{};
    return taken;
  }

  static bool get _due {
    final now = _clock.elapsedMilliseconds;
    if (now < _next) return false;
    _next = now + 1000 ~/ _perSecond;
    return true;
  }

  static void _count(String what) => _counts[what] = (_counts[what] ?? 0) + 1;

  static void _input(String what) {
    if (on) _count(what);
  }

  static void _asked() {
    if (on && _due) _count(_name(StackTrace.current));
  }

  static void _animation(Object callback, bool again) {
    if (!on) return;
    if (!again) {
      if (_started.length > 400) _started.clear();
      final name = _name(StackTrace.current);
      _started[callback] = 'animation started by $name';
      // A moving picture (GIF, moving banner) asks for each of its frames this way, never "again", so it was missing
      // from the report while it kept the app drawing behind a game.
      if (_due) _count('one frame asked by $name');
    } else if (_due) {
      _count(_started[callback] ?? 'an animation started before the recording');
    }
  }

  // The framework's own steps between what changed and the frame being asked for: they say nothing about who.
  static final _plumbing = RegExp(
    r'FrameAsks\.|PacedBinding\.|SchedulerBinding\.|WidgetsBinding\.|RendererBinding\.|BuildOwner\.|PipelineOwner\.'
    r'|\.markNeeds|Element\.|\.setState$|ChangeNotifier\.notifyListeners|ValueNotifier\.value=|Ticker\.'
    r'|AnimationController\.|_rootRun|_CustomZone\.|_Timer\.|_RawReceivePort|_microtaskLoop|_startMicrotaskLoop'
    r'|new Future|_Future\.|_SyncCompleter|_AsyncCompleter|_completeOnAsyncReturn|_runPendingTimers|_handleMessage',
  );
  static final _frame = RegExp(r'^#\d+\s+(.+?) \((.+?)\)$');

  /// A short name for where [trace] comes from: how the frame was asked for (setState, a repaint, a new layout, an
  /// animation) and the first code of the app's own on the way, or else the framework's first steps.
  @visibleForTesting
  static String nameOf(StackTrace trace) => _name(trace);

  static String _name(StackTrace trace) {
    String? how;
    final own = <String>[];
    final framework = <String>[];
    for (final line in trace.toString().split('\n')) {
      final m = _frame.firstMatch(line.trim());
      if (m == null) continue;
      final function = m.group(1)!;
      final where = m.group(2)!;
      how ??= function.endsWith('.setState')
          ? 'setState'
          : function.contains('.markNeedsPaint')
          ? 'repaint'
          : function.contains('.markNeedsLayout')
          ? 'layout'
          : function.startsWith('Ticker.') || function.startsWith('AnimationController.')
          ? 'animation'
          : null;
      if (_plumbing.hasMatch(function)) continue;
      final flutter = where.startsWith('package:flutter/') || where.startsWith('dart:');
      if (!flutter) {
        final file = RegExp(r'([^/]+\.dart)').firstMatch(where)?.group(1) ?? where;
        if (own.length < 2) own.add('$function ($file)');
      } else if (framework.length < 3) {
        framework.add(function);
      }
      if (own.length == 2) break;
    }
    final from = own.isNotEmpty
        ? own.join(' < ')
        : framework.isNotEmpty
        ? framework.join(' < ')
        : 'the engine';
    return how == null ? from : '$how from $from';
  }
}

/// The Windows app's frames. Flutter draws a new frame whenever something moves, as often as the screen refreshes:
/// 144 or 240 times a second on gaming monitors, and each frame redraws the whole window. Hover and
/// scrolling are paced on the fastest displays. Clicks, drags and keys use full speed. Otherwise frames
/// the app asks for by itself (a loading spinner, a GIF, a toast sliding in, someone typing) come at most
/// [calmFps] times a second, which looks just as smooth for those and uses a fraction of the processor: in even steps
/// for an animation in the window you're using. Behind a game that covers the whole window they come about twice a
/// second. What a click opens starts from its beginning (steady_starts.dart).
class PacedBinding extends WidgetsFlutterBinding with CursorStyleBinding, PicturePaceBinding, SteadyStarts, WheelGlide {
  /// Frames a second when nothing is being touched.
  static const calmFps = 60;

  /// About how many frames a second while a list scrolls: a list scrolling at 120 still looks smooth, and drawing
  /// every one of 240 frames took a whole extra processor core (a DM full of GIFs with the mini player open). It's
  /// always a frame every so many refreshes of the screen, the number that comes closest: every one up to 179 Hz (144
  /// and 165 aren't held back), every second at 180 and 240, every third at 360.
  static const scrollFps = 120;

  /// How long after the last mouse move, scroll or key frames keep coming at full rate.
  static const _inputGrace = Duration(milliseconds: 600);

  /// After a scroll, longer: a list flung with the touchpad glides on for a while, and should glide at full rate.
  static const _scrollGrace = Duration(milliseconds: 2500);
  static const _calmGap = Duration(microseconds: 1000000 ~/ calmFps);

  /// While other windows hide all of this one ([Desktop.covered]) nobody sees the frames, and a game needs the
  /// machine. A few still come, for a program that captures the window (OBS) and for Windows' own small previews of it.
  static const _coveredGap = Duration(milliseconds: 500);

  /// Uses it instead of Flutter's own binding (on Windows only; the website gets Flutter's own with the cursor sets,
  /// see cursors.dart, and phones [PhoneBinding]). Called first thing in main.
  static void ensureInitialized() {
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.windows) {
      PacedBinding._();
    } else if (kIsWeb) {
      CursorBinding();
    } else {
      PhoneBinding();
    }
    WidgetsFlutterBinding.ensureInitialized();
  }

  PacedBinding._() : _clock = Stopwatch()..start();

  @visibleForTesting
  PacedBinding.timedBy(this._clock);

  final Stopwatch _clock;
  Duration _lastFrame = Duration.zero;
  Duration _fullUntil = Duration.zero;
  Duration _hoverUntil = Duration.zero;
  Duration _scrollUntil = Duration.zero;
  Timer? _held;

  /// How often the screen the window is on refreshes each second (read each time: the window can move to another
  /// screen).
  double get _refreshRate {
    final views = platformDispatcher.views;
    if (views.isEmpty) return 60;
    try {
      final rate = views.first.display.refreshRate;
      return rate > 0 ? rate : 60;
    } catch (_) {
      return 60;
    }
  }

  /// How long to hold a frame back for one every [refreshes] refreshes of the screen: until just after the last
  /// refresh it isn't for. A timer goes off up to a millisecond early or late, and whichever it is, the next refresh
  /// after it is the right one. (Held for a fixed time, frames came now one and now two refreshes apart at 144 Hz.)
  static Duration _every(int refreshes, double rate) => refreshes <= 1
      ? Duration.zero
      : Duration(microseconds: (refreshes - 1) * Duration.microsecondsPerSecond ~/ rate + 1050);

  Duration get _scrollGap {
    final rate = _refreshRate;
    return _every((rate / scrollFps).round(), rate);
  }

  /// For an animation when nothing is touched: a frame at every refresh on a 60 or 75 Hz screen, every second at 120,
  /// every third at 144 and 165, every fourth at 240. [_calmGap] ends just when the next refresh of a 60 Hz screen is
  /// due, so most frames missed it and came two apart, and a moving card juddered at 30 to 40 uneven frames a second.
  Duration get _animationGap {
    final rate = _refreshRate;
    return _every(rate <= 76 ? 1 : (rate / (calmFps + .5)).ceil(), rate);
  }

  // Asked for straight after a picture's frame, the next frame of the window comes at the first refresh after
  // [_calmGap] and the timer's own millisecond: 33 ms on a 60 Hz screen, 21 on a 144 Hz one. A picture that's due by
  // then (30 a second on the first, 50 on the second) is shown in it.
  @override
  Duration get shortestHeld {
    final refresh = Duration.microsecondsPerSecond / _refreshRate;
    final next = ((_calmGap.inMicroseconds + 1000) ~/ refresh + 1) * refresh;
    return Duration(microseconds: next.floor() + 1);
  }

  @override
  void initInstances() {
    super.initInstances();
    HardwareKeyboard.instance.addHandler(_onKey);
    Desktop.covered.addListener(_releaseHeld);
  }

  /// Nothing of the app can be seen. Not while the in-game chat is open over the game: its window is a second view
  /// of this same binding (game_overlay.dart) and needs its frames as usual.
  bool get _covered =>
      Desktop.covered.value && lifecycleState != AppLifecycleState.resumed && platformDispatcher.views.length <= 1;

  // What decides on [_covered] can change while a frame is held back for it: that frame is looked at again, so the
  // first one back in front, or of the in-game chat, comes at once. This also hears a view being added or removed.
  @override
  void handleMetricsChanged() {
    super.handleMetricsChanged();
    _releaseHeld();
  }

  @override
  void handleAppLifecycleStateChanged(AppLifecycleState state) {
    super.handleAppLifecycleStateChanged(state);
    _releaseHeld();
  }

  bool _onKey(KeyEvent _) {
    _touched();
    return false;
  }

  @override
  void handlePointerEvent(PointerEvent event) {
    final scrolling =
        event is PointerSignalEvent ||
        event is PointerPanZoomStartEvent ||
        event is PointerPanZoomUpdateEvent ||
        event is PointerPanZoomEndEvent;
    if (FrameAsks.on && !windowActive.value && FrameAsks._due) {
      FrameAsks._input('mouse over the app while it\'s behind another window (${event.runtimeType})');
    }
    // Keep delivering hover events, but don't unlock the monitor's full refresh rate behind a game.
    if (event is PointerHoverEvent && event.kind == PointerDeviceKind.mouse) {
      // Deliver every hit test, but don't let a 1000 Hz mouse run all
      // animations at 333 fps. Clicks, drags and keys retain full speed.
      if (windowActive.value) {
        final now = _clock.elapsed;
        if (now.inMilliseconds + 150 >= _hoverUntil.inMilliseconds) {
          final first = now >= _hoverUntil;
          _hoverUntil = now + const Duration(milliseconds: 160);
          if (first) _releaseHeld();
        }
      }
    } else if (windowActive.value || (event is! PointerHoverEvent && event is! PointerAddedEvent)) {
      _touched(grace: scrolling ? _scrollGrace : _inputGrace, scrolling: scrolling);
    }
    super.handlePointerEvent(event);
  }

  @override
  Stopwatch get wheelTime => _clock;

  @override
  void willGlide() => _touched(grace: _scrollGrace, scrolling: true);

  /// Drops what's left of any wheel glide (wheel_glide.dart), so it can't move a list on after this (e.g. sending a
  /// message brings the chat to the bottom, and the rest of a glide would stop it on the way). On the website too.
  static void stopWheels() {
    if (WidgetsBinding.instance case final WheelGlide binding) binding.stopGliding();
  }

  /// Something you did: a frame held back comes at once, and frames come at full rate for a moment ([scrolling]: at
  /// [scrollFps]).
  void _touched({Duration grace = _inputGrace, bool scrolling = false}) {
    // A short grace doesn't cut a longer one still running (moving the mouse while a list glides).
    final until = _clock.elapsed + grace;
    if (scrolling) {
      if (until > _scrollUntil) _scrollUntil = until;
    } else if (until > _fullUntil) {
      _fullUntil = until;
    }
    _releaseHeld();
  }

  void _releaseHeld() {
    if (_held != null) {
      _held!.cancel();
      _held = null;
      _ask();
    }
  }

  /// How long after the last frame the next may start: none while you use the app (also when what you click opens
  /// while a list still glides), what [scrollFps] says while a list scrolls or the mouse moves, a 60th of a second when
  /// nothing is touched ([_animationGap] for an animation in the window you're using; GIFs, clocks and all that moves
  /// behind another window don't gain by more frames), half a second while the window is fully covered.
  Duration _gap(Duration now) {
    if (_covered) return _coveredGap;
    if (now < _fullUntil) return Duration.zero;
    if (now < _scrollUntil || now < _hoverUntil) return _scrollGap;
    if (_animating && windowActive.value) return _animationGap;
    return _calmGap;
  }

  /// Lets a frame asked for through, now or once [_gap] has passed since the last one.
  void _ask() {
    final now = _clock.elapsed;
    final wait = _gap(now) - (now - _lastFrame);
    if (wait <= Duration.zero) {
      super.scheduleFrame();
      return;
    }
    _held = Timer(wait, () {
      _held = null;
      super.scheduleFrame();
    });
  }

  @override
  void handleBeginFrame(Duration? rawTimeStamp) {
    _lastFrame = _clock.elapsed;
    _animating = false;
    super.handleBeginFrame(rawTimeStamp);
  }

  // An animation asking for its next frame: counted by what started it (FrameAsks), not as a frame asked for below.
  bool _animationAsking = false;

  // An animation wants the next frame: a Ticker, which all of them run on, starts or goes on.
  bool _animating = false;

  @override
  int scheduleFrameCallback(FrameCallback callback, {bool rescheduling = false, bool scheduleNewFrame = true}) {
    FrameAsks._animation(callback, rescheduling);
    _animationAsking = true;
    try {
      return super.scheduleFrameCallback(callback, rescheduling: rescheduling, scheduleNewFrame: scheduleNewFrame);
    } finally {
      _animationAsking = false;
      // A Ticker asks for its frame first and only then comes here, so that one was held back as any other.
      if (!scheduleNewFrame && !_animating) {
        _animating = true;
        _releaseHeld();
      }
    }
  }

  @override
  void scheduleFrame() {
    if (hasScheduledFrame || !framesEnabled || _held != null) return;
    if (!_animationAsking) FrameAsks._asked();
    _ask();
  }
}

/// The phone apps' binding: Flutter's own, with moving pictures drawing one frame for each of theirs
/// (picture_pace.dart), animations that start from their beginning (steady_starts.dart), and on the iPhone fewer frames
/// for the blinking line in a message box.
///
/// That line fades there, in steps of 37 ms, but its animation asks for a frame at every refresh of the screen, 60 or
/// 120 a second, for as long as a box has the keyboard. While it's the only thing that moves, its next frame comes
/// after [_caretGap] instead, soon enough for each step to show. Anything else that asks for a frame (a key, a touch,
/// another animation) gets it at once, as before.
class PhoneBinding extends WidgetsFlutterBinding with PicturePaceBinding, SteadyStarts {
  // Just under two refreshes at 60 Hz and four at 120, so a timer that is a little late doesn't miss that one.
  static const _caretGap = Duration(milliseconds: 28);

  Timer? _caretWait;

  @override
  void scheduleFrame() {
    if (hasScheduledFrame || !framesEnabled) return;
    if (_onlyCaretAsks) {
      _caretWait ??= Timer(_caretGap, () {
        _caretWait = null;
        super.scheduleFrame();
      });
      return;
    }
    _caretWait?.cancel();
    _caretWait = null;
    super.scheduleFrame();
  }

  // An animation asks for its next frame while the current one runs the animations, and is only noted in
  // [transientCallbackCount] after that. So the first to ask may be the only one; when a second asks, the count says so
  // and the frame isn't held back.
  bool get _onlyCaretAsks =>
      defaultTargetPlatform == TargetPlatform.iOS &&
      schedulerPhase == SchedulerPhase.transientCallbacks &&
      transientCallbackCount == 0 &&
      _caretFades;

  // Whether the line in the box with the keyboard is fading now: EditableText's own rule for it
  // (_showBlinkingCursor). If it stands still, the one that asks is another animation, which needs every frame.
  static bool get _caretFades {
    final box = FocusManager.instance.primaryFocus?.context?.findAncestorStateOfType<EditableTextState>();
    return box != null &&
        box.widget.cursorOpacityAnimates &&
        box.widget.showCursor &&
        box.widget.focusNode.hasFocus &&
        box.textEditingValue.selection.isCollapsed &&
        TickerMode.getValuesNotifier(box.context).value.enabled &&
        !box.renderEditable.floatingCursorOn;
  }
}
