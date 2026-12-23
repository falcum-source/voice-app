// What the app was doing around each performance reading, so a report says why the processor or memory went up, not
// only that it did: where you were in the app, what you were doing (mouse, wheel, typing), how long frames took and
// where (the app's own work or drawing), what's on screen that costs (blurs, pictures), the pictures held in memory
// and what came from the server. Collected only while the performance page shows or a recording runs; how smoothly
// things moved (frame_pace.dart) and what was opening then only while one runs.
import 'dart:math';
import 'dart:ui' show FrameTiming, PlatformDispatcher;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'frame_pace.dart';

/// One reading's worth of context.
class PerfContext {
  const PerfContext({
    this.place,
    this.onScreen = const [],
    this.elements = 0,
    this.blurs = 0,
    this.pictures = 0,
    this.walkMs,
    this.moves = 0,
    this.wheel = 0,
    this.clicks = 0,
    this.keys = 0,
    this.frameMs,
    this.worstFrameMs,
    this.buildMs,
    this.rasterMs,
    this.slowFrames = 0,
    this.smoothness,
    this.longestWaitMs,
    this.pictureCacheMb,
    this.livePictures,
    this.requests = 0,
    this.receivedKb = 0,
    this.slowestRequest,
    this.biggestRequest,
    this.stall,
    this.longStall = false,
  });

  /// Where you were (from the app's state: "server Foo, #general") and the screens, dialogs and pickers showing.
  final String? place;
  final List<String> onScreen;

  /// Widgets on screen, blurs among them (each redrawn with what's behind it every frame), and pictures.
  final int elements;
  final int blurs;
  final int pictures;

  /// How long looking through the screen took (this report's own cost); null when something moved: then what was seen
  /// the time before is said again, so looking doesn't make a picture come late.
  final double? walkMs;

  /// Input since the reading before: mouse moves (or finger drags), wheel or trackpad scrolls, clicks or taps, keys.
  final int moves;
  final int wheel;
  final int clicks;
  final int keys;

  /// Frames since the reading before: average and worst time from start to on screen, the average time of the app's
  /// own work (build, layout, paint: the UI thread) and of drawing (the raster thread), and how many missed the
  /// screen's refresh.
  final double? frameMs;
  final double? worstFrameMs;
  final double? buildMs;
  final double? rasterMs;
  final int slowFrames;

  /// How smoothly things moved; null when nothing did, on the website and while nothing is recorded.
  final Smoothness? smoothness;

  /// The longest a frame waited before the app could start on it ([FrameWork]); null as above.
  final double? longestWaitMs;

  /// Decoded pictures held for reuse, and pictures in use on screen.
  final double? pictureCacheMb;
  final int? livePictures;

  /// Requests to the server since the reading before, what came back, and the slowest and biggest (path, ms, KB).
  final int requests;
  final int receivedKb;
  final ({String path, int ms, int kb})? slowestRequest;
  final ({String path, int ms, int kb})? biggestRequest;

  /// The worst stall since the reading before (see [PerfContextCollector.stallMs]), described.
  final String? stall;

  /// Whether it was one of [PerfContextCollector.longStallMs] or more.
  final bool longStall;

  bool get hadInput => moves + wheel + clicks + keys > 0;
}

/// Collects [PerfContext] between readings.
class PerfContextCollector {
  PerfContextCollector._();
  static final instance = PerfContextCollector._();

  /// Says where you are in the app ("server Foo, #general"), set by the home screen.
  static String Function()? where;

  /// A frame that took this long from start to on screen is a stall you'd notice: the worst of each reading goes in
  /// the report's "What happened", with where it was. On a phone, where pages slide and follow the finger, from two
  /// refreshes of a 60 Hz screen on; a slow phone would have one in each reading then, so under [longStallMs] only one
  /// that took twice as long as the other frames.
  static double get stallMs => _phone ? 32 : longStallMs;
  static const longStallMs = 100.0;
  static bool get _phone =>
      !kIsWeb && (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS);
  String? _stall;
  double _stallMs = 0;

  bool _running = false;

  int _moves = 0, _wheel = 0, _clicks = 0, _keys = 0;
  int _frames = 0, _slow = 0;
  double _total = 0, _build = 0, _raster = 0, _worst = 0;
  int _requests = 0, _bytes = 0;
  ({String path, int ms, int kb})? _slowest, _biggest;

  void start() {
    if (_running) return;
    _running = true;
    GestureBinding.instance.pointerRouter.addGlobalRoute(_pointer);
    HardwareKeyboard.instance.addHandler(_key);
    SchedulerBinding.instance.addTimingsCallback(_timings);
    _reset();
  }

  void stop() {
    if (!_running) return;
    _running = false;
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_pointer);
    HardwareKeyboard.instance.removeHandler(_key);
    SchedulerBinding.instance.removeTimingsCallback(_timings);
  }

  /// How smoothly things moved in the recording that runs, or in the last one ([FramePace.longest]).
  final pace = FramePace();
  bool _pacing = false, _noting = false;
  _Opening? _opening;

  /// Whether a recording runs: only then each frame is noted for [PerfContext.smoothness].
  set recording(bool on) {
    if (on == _pacing) return;
    _pacing = on;
    _opening = null;
    if (!on) return;
    pace.reset();
    _look = null;
    // (The website doesn't number its frames, so what's noted can't be told apart there.)
    if (_noting || kIsWeb) return;
    _noting = true;
    SchedulerBinding.instance.addPostFrameCallback(_noteFrame);
  }

  // After each frame. Asks for none itself, and ends with the recording.
  void _noteFrame(Duration _) {
    if (!_pacing) {
      _noting = false;
      return;
    }
    final binding = SchedulerBinding.instance;
    // Not when the app is left or put behind another window: its next frame can be minutes away then.
    final inFront = (binding.lifecycleState ?? AppLifecycleState.resumed) == AppLifecycleState.resumed;
    if (_opening case final opening?) {
      if (opening.since.elapsedMilliseconds > 1000) _opening = null;
      opening.since.start(); // from its first frame on, however long that took
    }
    pace.note(
      binding.platformDispatcher.frameData.frameNumber,
      goesOn: inFront && binding.hasScheduledFrame,
      at: DateTime.now(),
      what: _opening,
    );
    binding.addPostFrameCallback(_noteFrame);
  }

  void _reset() {
    _moves = _wheel = _clicks = _keys = 0;
    _frames = _slow = 0;
    _total = _build = _raster = _worst = 0;
    _requests = _bytes = 0;
    _slowest = _biggest = null;
    _stall = null;
    _stallMs = 0;
  }

  void _pointer(PointerEvent e) {
    if (e is PointerMoveEvent || e is PointerHoverEvent) {
      _moves++;
    } else if (e is PointerScrollEvent || e is PointerPanZoomUpdateEvent) {
      _wheel++;
    } else if (e is PointerDownEvent) {
      _clicks++;
    }
  }

  bool _key(KeyEvent e) {
    if (e is KeyDownEvent || e is KeyRepeatEvent) _keys++;
    return false; // only counting: every key still goes where it was going
  }

  void _timings(List<FrameTiming> timings) {
    final display = PlatformDispatcher.instance.displays.firstOrNull;
    final hz = display == null || display.refreshRate < 20 ? 60.0 : display.refreshRate;
    final budget = 1000 / hz;
    for (final t in timings) {
      final total = t.totalSpan.inMicroseconds / 1000;
      final build = t.buildDuration.inMicroseconds / 1000;
      final raster = t.rasterDuration.inMicroseconds / 1000;
      _frames++;
      _total += total;
      _build += build;
      _raster += raster;
      _worst = max(_worst, total);
      if (_pacing) pace.add(t);
      if (build > budget || raster > budget) _slow++;
      if (total >= stallMs && total > _stallMs) {
        _stallMs = total;
        final where = _placeLine();
        _stall =
            'Slow frame: ${total.round()} ms (app ${build.round()} ms, drawing ${raster.round()} ms)'
            '${where == null || where.isEmpty ? '' : ' on $where'}';
      }
    }
  }

  /// A request to the server ended: [path] (its query is left out of the report), how long it took and how much
  /// came back. One the server holds on purpose ([waits]) is counted, but never as the slowest: it took its 25
  /// seconds in every reading, and hid the request that really was slow.
  void request(String path, int ms, int bytes) {
    if (!_running) return;
    _requests++;
    _bytes += bytes;
    final kb = (bytes / 1024).round();
    final entry = (path: _tidy(path), ms: ms, kb: kb);
    if (!waits(path) && (_slowest == null || ms > _slowest!.ms)) _slowest = entry;
    if (_biggest == null || bytes > _biggest!.kb * 1024) _biggest = entry;
  }

  /// Whether the server holds the answer to [path] until there's news (up to 25 seconds; see api.dart): the wait for
  /// anything new (/api/live), and the ones for a change since a mark (a server, calls ringing, a room's sounds).
  /// With an empty mark those answer at once.
  static bool waits(String path) => path.startsWith('/api/live?') || _marked.hasMatch(path);
  static final _marked = RegExp(r'[?&]mark=[^&]');

  /// A path without its query (search words stay out of the report) and with long ids shortened.
  static String _tidy(String path) {
    final bare = path.split('?').first;
    return bare.replaceAllMapped(RegExp(r'[0-9a-fA-F-]{16,}'), (_) => '…');
  }

  String? _lastScreens;
  String? _placeLine() {
    final place = _safeWhere();
    final screens = _lastScreens;
    if (place == null) return screens;
    return screens == null || screens.isEmpty ? place : '$place ($screens)';
  }

  static String? _safeWhere() {
    try {
      return where?.call();
    } catch (_) {
      return null;
    }
  }

  _Look? _look; // the last look through the screen

  /// Looks through the screen for what's on it.
  static _Look _lookThrough() {
    final walk = Stopwatch()..start();
    final screens = <String>[];
    var elements = 0, blurs = 0, pictures = 0;
    void visit(Element e) {
      elements++;
      final w = e.widget;
      if (w is Offstage && w.offstage) return;
      if (w is Visibility && !w.visible) return;
      if (w is BackdropFilter) blurs++;
      if (w is RawImage) pictures++;
      final name = _nameOf(w);
      if (name != null && !screens.contains(name)) screens.add(name);
      e.debugVisitOnstageChildren(visit);
    }

    try {
      final root = WidgetsBinding.instance.rootElement;
      if (root != null) visit(root);
    } catch (_) {}
    return (
      screens: screens.take(10).toList(),
      elements: elements,
      blurs: blurs,
      pictures: pictures,
      ms: walk.elapsedMicroseconds / 1000,
    );
  }

  /// The context since the reading before, and starts counting again.
  PerfContext take() {
    // Looking through every widget takes a few ms on a phone, enough to make a moving page stand still. So not while
    // something moves, but never twice in a row: a spinner can turn for minutes.
    final before = _look;
    final moving = _pacing && before != null && SchedulerBinding.instance.transientCallbackCount > 0;
    final look = moving ? before : _lookThrough();
    _look = moving ? null : look;
    _lastScreens = look.screens.join(', ');

    final longestWait = pace.longestWait;
    final display = PlatformDispatcher.instance.displays.firstOrNull;
    final place = _safeWhere();
    final smoothness = !_pacing
        ? null
        : pace.take(says: display == null || display.refreshRate < 20 ? 60 : display.refreshRate, place: place);
    if (_stallMs < longStallMs && _frames > 1 && _stallMs < 2 * (_total - _stallMs) / (_frames - 1)) _stall = null;

    final cache = PaintingBinding.instance.imageCache;
    final c = PerfContext(
      place: place,
      onScreen: look.screens,
      elements: look.elements,
      blurs: look.blurs,
      pictures: look.pictures,
      walkMs: moving ? null : look.ms,
      moves: _moves,
      wheel: _wheel,
      clicks: _clicks,
      keys: _keys,
      frameMs: _frames == 0 ? null : _total / _frames,
      worstFrameMs: _frames == 0 ? null : _worst,
      buildMs: _frames == 0 ? null : _build / _frames,
      rasterMs: _frames == 0 ? null : _raster / _frames,
      slowFrames: _slow,
      smoothness: smoothness,
      longestWaitMs: _pacing && !kIsWeb && _frames > 0 ? longestWait : null,
      pictureCacheMb: cache.currentSizeBytes / (1024 * 1024),
      livePictures: cache.liveImageCount,
      requests: _requests,
      receivedKb: (_bytes / 1024).round(),
      slowestRequest: _slowest,
      biggestRequest: _biggest,
      stall: _stall,
      longStall: _stallMs >= longStallMs,
    );
    _reset();
    return c;
  }

  // Screens, dialogs, pickers and panels by their widget's name (the app's own and Flutter's menus and sheets),
  // not every small widget.
  static const _endings = [
    'Screen',
    'View',
    'Picker',
    'Dialog',
    'Sheet',
    'Search',
    'Settings',
    'Page',
    'Panel',
    'Menu',
    'Player',
    'Framer',
    'Popup',
  ];
  static const _flutters = {
    'ListView',
    'GridView',
    'PageView',
    'ScrollView',
    'CustomScrollView',
    'SingleChildScrollView',
    'NestedScrollView',
    'TabBarView',
    'ReorderableListView',
    'TwoDimensionalScrollView',
    'Dialog',
    'AlertDialog',
    'SimpleDialog',
    'BottomSheet',
    'AnimatedSwitcherView',
    'SliverView',
    'View',
    'RawView',
    'RawGestureDetectorView',
  };

  // Each widget type's screen name (null for most). There are thousands of widgets on screen but far fewer types, and
  // a type's name never changes.
  static final _names = <Type, String?>{};
  static String? _nameOf(Widget w) =>
      _names.putIfAbsent(w.runtimeType, () => _screenName(w.runtimeType.toString()));

  static String? _screenName(String type) {
    final generic = type.indexOf('<');
    final name = (generic < 0 ? type : type.substring(0, generic)).replaceFirst(RegExp('^_+'), '');
    if (name.isEmpty || _flutters.contains(name)) return null;
    for (final end in _endings) {
      if (name.endsWith(end) && name.length > end.length) return name;
    }
    return null;
  }
}

typedef _Look = ({List<String> screens, int elements, int blurs, int pictures, double ms});

/// A page, sheet, dialog or menu that opens or closes: "opening UserProfileView (page)".
class _Opening {
  _Opening(this.does, this.kind, this.name);
  final String does, kind;
  String? name;
  final since = Stopwatch();

  @override
  String toString() => name == null ? '$does a $kind' : '$does $name ($kind)';
}

/// Put on the app's navigator: tells the report which page, sheet, dialog or menu opens or closes, so it can say what
/// the frames that came late were for. Does nothing while no recording runs.
class OpeningsObserver extends NavigatorObserver {
  // No route in the app has a name of its own: it's the screen in it, which is there once it's built.
  static final _routeNames = Expando<String>();

  // Around what a sheet or menu shows, the same for all of them.
  static const _around = {'ModalBottomSheet', 'PopupMenu', 'DisplayFeatureSubScreen'};

  static String? _nameOf(Route<dynamic> route) {
    final known = _routeNames[route];
    if (known != null || route is! ModalRoute) return known;
    var looked = 0;
    String? name;
    void visit(Element e) {
      if (name != null || ++looked > 400) return;
      final found = PerfContextCollector._nameOf(e.widget);
      if (found != null && !_around.contains(found)) {
        name = found;
      } else {
        e.visitChildren(visit);
      }
    }

    final context = route.subtreeContext;
    if (context is Element) context.visitChildren(visit);
    return _routeNames[route] = name;
  }

  static String _kindOf(Route<dynamic> route) {
    if (route is PageRoute) return 'page';
    final type = '${route.runtimeType}';
    for (final kind in const ['Sheet', 'Dialog', 'Menu']) {
      if (type.contains(kind)) return kind.toLowerCase();
    }
    return 'popup';
  }

  void _note(String does, Route<dynamic>? route) {
    final collector = PerfContextCollector.instance;
    if (!collector._pacing || route == null) return;
    final opening = _Opening(does, _kindOf(route), null);
    collector._opening = opening;
    if (does == 'closing') {
      opening.name = _nameOf(route);
    } else {
      SchedulerBinding.instance.addPostFrameCallback((_) => opening.name = _nameOf(route));
    }
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) => _note('opening', route);

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) => _note('opening', newRoute);

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) => _note('closing', route);
}
