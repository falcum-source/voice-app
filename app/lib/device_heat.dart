// Phone heat from iOS ProcessInfo or Android PowerManager, via the
// "destinova/device" channel, and the app's own processor and memory use for the performance report there.
//
// Back off early in calls, before the OS starts throttling. The raw reading
// stays available to diagnostics, even during the recovery interval.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart' show RendererBinding;
import 'package:flutter/scheduler.dart' show SchedulerBinding;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener, AppLifecycleState;

import 'app_usage.dart' show MainThread;
import 'audio_mode.dart' show isAndroid, isIOS;

/// -1 outside a mobile call. Phone browsers have only the inactivity
/// signal. Native calls keep the warm limits for one uninterrupted minute
/// of normal readings to avoid reloading models near the fair threshold.
class PhoneCallHeat extends ValueNotifier<int> {
  PhoneCallHeat(this._source) : super(-1);

  final ValueListenable<int> _source;
  Timer? _recovery;
  bool get active => value >= 0;
  bool get warm => value >= 1;

  // Only optional UI work observes inactivity. A quiet screen must never
  // change microphone processing, video quality or live call controls.
  final _idle = ValueNotifier(false);
  late final activity = Listenable.merge([this, _idle]);
  Timer? _rest;
  bool get idle => _idle.value;
  bool get pausePictures => warm || idle;

  void noteActivity() {
    if (!active) return;
    _idle.value = false;
    _rest?.cancel();
    _rest = Timer(const Duration(seconds: 30), () => _idle.value = true);
  }

  void start() {
    if (active) return;
    _source.addListener(_changed);
    value = _source.value;
    noteActivity();
  }

  void _changed() {
    _recovery?.cancel();
    if (_source.value == 0 && warm) {
      _recovery = Timer(const Duration(minutes: 1), () => value = 0);
      value = 1;
    } else {
      value = _source.value;
    }
  }

  void stop() {
    _source.removeListener(_changed);
    _recovery?.cancel();
    _recovery = null;
    _rest?.cancel();
    _rest = null;
    value = -1;
    _idle.value = false;
  }

  @override
  void dispose() {
    stop();
    _idle.dispose();
    super.dispose();
  }
}

class DeviceHeat {
  DeviceHeat._();

  static const _channel = MethodChannel('destinova/device');

  /// Normalized thermal state: 0 normal, 1 warm (fair), 2 hot (serious), 3 very hot (critical).
  static final state = ValueNotifier<int>(0);
  static final call = PhoneCallHeat(state);

  /// Hot enough that the app does less (see above).
  static bool get hot => state.value >= 2;

  // Keep the Android severe-heat policy. iOS can run light effects at serious heat.
  static bool get pauseEffects => isIOS ? state.value >= 3 : hot;

  /// Both Lighter (0) and Standard (2) run DeepFilterNet alongside RNNoise.
  /// Use Speed (1) on its own from iOS fair or Android light onwards.
  static int micEngine(int selected) => state.value >= 1 || call.warm ? 1 : selected;

  static String nameOf(int s) => const ['normal', 'warm', 'hot', 'very hot'][s.clamp(0, 3)];

  static bool _started = false;

  // PowerManager has seven states. Only severe or worse pauses decorative work.
  static int androidLevel(int status) => switch (status) {
    1 || 2 => 1,
    3 => 2,
    4 || 5 || 6 => 3,
    _ => 0,
  };

  static int? androidReading;
  static int _revision = 0;
  static Timer? _recheck;

  static void _checkLater() {
    _recheck?.cancel();
    if (isIOS && state.value >= 1 && SchedulerBinding.instance.lifecycleState == AppLifecycleState.resumed) {
      _recheck = Timer(const Duration(seconds: 30), _refresh);
    }
  }

  static Future<void> _refresh() async {
    final revision = ++_revision;
    try {
      final level = await _channel.invokeMethod<int>('thermal');
      if (level != null && revision == _revision) _update(level);
    } catch (e) {
      debugPrint('Device heat: $e');
    } finally {
      _checkLater();
    }
  }

  static void _update(int raw) {
    ++_revision;
    final level = isAndroid ? androidLevel(raw) : raw;
    if (isAndroid) androidReading = level;
    state.value = level;
    _checkLater();
  }

  /// Listen for thermal transitions on phones without polling.
  static void start() {
    if ((!isIOS && !isAndroid) || _started) return;
    _started = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'thermal' && call.arguments is int) _update(call.arguments as int);
      if (call.method == 'redraw') redraw();
    });
    AppLifecycleListener(onResume: () {
      if (isIOS) redraw();
      unawaited(_refresh());
    }, onInactive: () => _recheck?.cancel());
    unawaited(_refresh());
  }

  static final _redraws = <Timer>[];

  /// Draws the whole screen again, now and a few times shortly after. Coming back to the app or taking a screenshot
  /// (iOS takes its own picture of the app for both) could leave only the dark background showing until something on
  /// the screen changed: a fresh frame puts everything back.
  static void redraw() {
    void frame() {
      for (final view in RendererBinding.instance.renderViews) {
        view.markNeedsPaint();
      }
      SchedulerBinding.instance.scheduleForcedFrame();
    }

    // Flutter resume and the native activation callback often arrive in the same frame.
    // Keep an immediate repaint and just one set of follow-up frames.
    for (final timer in _redraws) {
      timer.cancel();
    }
    _redraws.clear();
    frame();
    for (final ms in const [150, 600, 1500]) {
      _redraws.add(Timer(Duration(milliseconds: ms), frame));
    }
  }

  /// The app's processor time so far in seconds (user + system), its memory in MB and the thermal state; null where
  /// it can't be read. While a report is [recording] also [MainThread], which iOS only watches as long as it's asked.
  static Future<({double cpuSeconds, double? memoryMb, int thermal, MainThread? main})?> usage({
    bool recording = false,
  }) async {
    if (!isIOS) return null;
    try {
      final revision = _revision;
      final got = await _channel.invokeMapMethod<String, Object?>('usage', recording ? {'recording': true} : null);
      final cpu = got?['cpuSeconds'];
      if (got == null || cpu is! num) return null;
      final thermal = got['thermal'];
      if (thermal is int && revision == _revision && thermal != state.value) _update(thermal);
      final memory = got['memoryMb'];
      return (
        cpuSeconds: cpu.toDouble(),
        memoryMb: memory is num ? memory.toDouble() : null,
        thermal: thermal is int ? thermal : state.value,
        main: MainThread.of(got),
      );
    } catch (e) {
      debugPrint('Device usage: $e');
      return null;
    }
  }

  /// The device's model ("iPad13,8"), for the report.
  static Future<String?> model() async {
    if (!isIOS) return null;
    try {
      return await _channel.invokeMethod<String>('model');
    } catch (_) {
      return null;
    }
  }
}
